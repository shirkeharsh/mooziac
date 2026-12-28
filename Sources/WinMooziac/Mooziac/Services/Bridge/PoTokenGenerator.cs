using System.Text;
using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Mooziac.Core.Services.Bridge;
using Mooziac.Services.Playback;
using Mooziac.Services.Web;

namespace Mooziac.Services.Bridge;

/// <summary>
/// On-demand BotGuard PoToken generator for logged-out InnerTube playback,
/// mirroring Android's RoidMooziac/core/stream/potoken (PoTokenGenerator.kt + PoTokenPage.kt).
/// Uses a temporary hidden WebView2 ONLY when a PoToken is requested, caches the minted
/// streaming token by visitorData, and closes/disposes WebView2 immediately afterward.
/// </summary>
public sealed class PoTokenGenerator
{
    public static PoTokenGenerator Shared { get; } = new();

    private const string WebApiKey = "AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8";
    private const string RequestKey = "O43z0dpjhgX20SCx4KAo";
    private static readonly TimeSpan TokenTtl = TimeSpan.FromHours(6);
    private static readonly TimeSpan GenTimeout = TimeSpan.FromSeconds(18);

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(8) };
    private readonly SemaphoreSlim _genLock = new(1, 1);
    private string? _cachedVisitorData;
    private string? _cachedStreamingPot;
    private DateTimeOffset _expiresAt = DateTimeOffset.MinValue;
    private bool _disabledDueToFailure;

    private PoTokenGenerator() { }

    public void ClearCache()
    {
        _cachedVisitorData = null;
        _cachedStreamingPot = null;
        _expiresAt = DateTimeOffset.MinValue;
        _disabledDueToFailure = false;
    }

    /// <summary>
    /// Returns a PoToken string for the given visitorData/sessionId (or null if unavailable/failed).
    /// Safe to call from any thread; marshals temporary WebView2 creation onto the UI thread.
    /// </summary>
    public async Task<string?> GetStreamingPoTokenAsync(string visitorData, CancellationToken ct = default)
    {
        if (_disabledDueToFailure || string.IsNullOrWhiteSpace(visitorData))
            return null;

        if (_cachedVisitorData == "__UNAVAILABLE__" && DateTimeOffset.UtcNow < _expiresAt)
            return null;
        if (_cachedVisitorData == visitorData && !string.IsNullOrEmpty(_cachedStreamingPot) && DateTimeOffset.UtcNow < _expiresAt)
            return _cachedStreamingPot;

        if (!WebViewEnvironmentProvider.IsRuntimeAvailable(out _))
            return null;

        await _genLock.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            if (_cachedVisitorData == visitorData && !string.IsNullOrEmpty(_cachedStreamingPot) && DateTimeOffset.UtcNow < _expiresAt)
                return _cachedStreamingPot;

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(GenTimeout);

            var challenge = await FetchBotGuardChallengeAsync(timeoutCts.Token).ConfigureAwait(false);
            if (challenge is null)
                return null;

            string? token = await MintViaTempWebViewAsync(challenge.Value, visitorData, timeoutCts.Token).ConfigureAwait(false);
            if (!string.IsNullOrWhiteSpace(token))
            {
                _cachedVisitorData = visitorData;
                _cachedStreamingPot = token;
                _expiresAt = DateTimeOffset.UtcNow.Add(TokenTtl);
                BridgeIssueLogger.Shared.Info("POTOKEN", "Minted streaming PoToken for logged-out InnerTube session");
            }
            return token;
        }
        catch (OperationCanceledException)
        {
            BridgeIssueLogger.Shared.Warn("POTOKEN", "PoToken generation timed out");
            return null;
        }
        catch (Exception ex)
        {
            BridgeIssueLogger.Shared.Warn("POTOKEN", $"PoToken generation failed: {ex.Message}");
            return null;
        }
        finally
        {
            _genLock.Release();
        }
    }

    private async Task<(string ChallengeJson, string IntegrityTokenBase64)?> FetchBotGuardChallengeAsync(CancellationToken ct)
    {
        string createUrl = $"https://www.youtube.com/youtubei/v1/att/get?prettyPrint=false&key={WebApiKey}";
        var createBody = new
        {
            context = new
            {
                client = new { clientName = "WEB", clientVersion = "2.20250317.01.00", hl = "en", gl = "US" }
            },
            engagementType = "ENGAGEMENT_TYPE_UNBOUND"
        };

        using var req = new HttpRequestMessage(HttpMethod.Post, createUrl)
        {
            Content = new StringContent(JsonSerializer.Serialize(createBody), Encoding.UTF8, "application/json")
        };
        req.Headers.TryAddWithoutValidation("Origin", "https://www.youtube.com");
        req.Headers.TryAddWithoutValidation("Referer", "https://www.youtube.com/");

        using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
        if (!resp.IsSuccessStatusCode)
        {
            BridgeIssueLogger.Shared.Warn("POTOKEN", $"att/get HTTP {(int)resp.StatusCode}");
            return null;
        }

        string json = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        using var doc = JsonDocument.Parse(json);
        if (!doc.RootElement.TryGetProperty("bgChallenge", out var bg))
        {
            BridgeIssueLogger.Shared.Warn("POTOKEN", "att/get missing bgChallenge");
            return null;
        }

        string challengeJson = bg.GetRawText();
        string integrityPlaceholder = bg.TryGetProperty("program", out var p) ? p.GetString() ?? "" : "";
        bool hasInlineJs = (bg.TryGetProperty("interpreterJavascript", out var ij)
                && ij.TryGetProperty("privateDoNotAccessOrElseSafeScriptWrappedValue", out var sv)
                && !string.IsNullOrEmpty(sv.GetString()))
            || (bg.TryGetProperty("interpreterScript", out var isc) && !string.IsNullOrEmpty(isc.GetString()));

        if (!hasInlineJs && bg.TryGetProperty("interpreterUrl", out var iu))
        {
            string? jsUrl = iu.ValueKind == JsonValueKind.Object && iu.TryGetProperty("privateDoNotAccessOrElseTrustedResourceUrlWrappedValue", out var uv)
                ? uv.GetString()
                : iu.GetString();
            if (!string.IsNullOrWhiteSpace(jsUrl))
            {
                if (jsUrl.StartsWith("//")) jsUrl = "https:" + jsUrl;
                try
                {
                    string fetchedJs = await _http.GetStringAsync(jsUrl, ct).ConfigureAwait(false);
                    var dict = JsonSerializer.Deserialize<Dictionary<string, object?>>(challengeJson) ?? [];
                    dict["interpreterJavascript"] = new { privateDoNotAccessOrElseSafeScriptWrappedValue = fetchedJs };
                    challengeJson = JsonSerializer.Serialize(dict);
                    hasInlineJs = !string.IsNullOrEmpty(fetchedJs);
                }
                catch { }
            }
        }

        if (!hasInlineJs)
        {
            // Back off so we don't spawn a temp WebView2 on every song click when Google omits inline JS.
            _expiresAt = DateTimeOffset.UtcNow.AddMinutes(15);
            _cachedVisitorData = "__UNAVAILABLE__";
            BridgeIssueLogger.Shared.Warn("POTOKEN", "att/get returned no usable BotGuard JS — cooling down 15m");
            return null;
        }
        return string.IsNullOrEmpty(challengeJson) ? null : (challengeJson, integrityPlaceholder);
    }

    private static Task<string?> MintViaTempWebViewAsync((string ChallengeJson, string Program) challenge, string visitorData, CancellationToken ct)
    {
        var tcs = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        using var reg = ct.Register(() => tcs.TrySetResult(null));

        NowPlayingManager.Shared.Enqueue(async () =>
        {
            Window? win = null;
            WebView2? wv = null;
            try
            {
                wv = new WebView2 { Width = 1, Height = 1 };
                win = new Window { Content = wv };
                var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(win);
                var appWin = Microsoft.UI.Windowing.AppWindow.GetFromWindowId(Microsoft.UI.Win32Interop.GetWindowIdFromWindow(hwnd));
                appWin.IsShownInSwitchers = false;
                appWin.MoveAndResize(new Windows.Graphics.RectInt32(-32000, -32000, 10, 10));
                win.Activate();

                var env = await WebViewEnvironmentProvider.GetSharedEnvironmentAsync();
                await wv.EnsureCoreWebView2Async(env);

                var core = wv.CoreWebView2;
                var navDone = new TaskCompletionSource<bool>();
                core.NavigationCompleted += (_, _) => navDone.TrySetResult(true);

                // WebView2 ExecuteScriptAsync does NOT await JS Promises — use postMessage for async BotGuard results.
                TaskCompletionSource<string>? pendingMsg = null;
                core.WebMessageReceived += (_, args) =>
                {
                    try { pendingMsg?.TrySetResult(args.TryGetWebMessageAsString()); }
                    catch { pendingMsg?.TrySetResult("{}"); }
                };

                core.NavigateToString(PoTokenHtml);
                await navDone.Task;

                pendingMsg = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
                string safeVisitor = JsonSerializer.Serialize(visitorData);
                string script = $$"""
                (async function() {
                    try {
                        const res = await runBotGuard({{challenge.ChallengeJson}});
                        window.__lastBgRes = res;
                        window.chrome.webview.postMessage(JSON.stringify({
                            ok: true,
                            snapshot: res.botguardResponse,
                            hasFactory: !!(res.webPoSignalOutput && typeof res.webPoSignalOutput[0] === 'function')
                        }));
                    } catch (e) {
                        window.chrome.webview.postMessage(JSON.stringify({ ok: false, err: String(e) }));
                    }
                })();
                """;

                await core.ExecuteScriptAsync(script);
                string inner = await pendingMsg.Task.WaitAsync(ct);
                using var resultDoc = JsonDocument.Parse(inner);
                if (!resultDoc.RootElement.TryGetProperty("ok", out var okProp) || !okProp.GetBoolean())
                {
                    string err = resultDoc.RootElement.TryGetProperty("err", out var ep) ? ep.GetString() ?? "" : "unknown";
                    BridgeIssueLogger.Shared.Warn("POTOKEN", $"BotGuard JS failed: {err}");
                    tcs.TrySetResult(null);
                    return;
                }

                string bgResp = resultDoc.RootElement.TryGetProperty("snapshot", out var sn) ? sn.GetString() ?? "" : "";
                if (string.IsNullOrEmpty(bgResp))
                {
                    BridgeIssueLogger.Shared.Warn("POTOKEN", "BotGuard returned empty snapshot");
                    tcs.TrySetResult(null);
                    return;
                }

                using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(8) };
                string itUrl = "https://www.youtube.com/api/jnn/v1/GenerateIT?prettyPrint=false";
                using var itReq = new HttpRequestMessage(HttpMethod.Post, itUrl)
                {
                    Content = new StringContent(JsonSerializer.Serialize(new[] { RequestKey, bgResp }), Encoding.UTF8, "application/json")
                };
                itReq.Headers.TryAddWithoutValidation("Origin", "https://www.youtube.com");
                itReq.Headers.TryAddWithoutValidation("Referer", "https://www.youtube.com/");
                itReq.Headers.TryAddWithoutValidation("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36");
                itReq.Headers.TryAddWithoutValidation("Content-Type", "application/json+protobuf");
                using var itResp = await http.SendAsync(itReq, ct);
                if (!itResp.IsSuccessStatusCode)
                {
                    if ((int)itResp.StatusCode == 403)
                    {
                        Shared._expiresAt = DateTimeOffset.UtcNow.AddMinutes(15);
                        Shared._cachedVisitorData = "__UNAVAILABLE__";
                    }
                    BridgeIssueLogger.Shared.Warn("POTOKEN", $"GenerateIT HTTP {(int)itResp.StatusCode}");
                    tcs.TrySetResult(null);
                    return;
                }

                string itJson = await itResp.Content.ReadAsStringAsync(ct);
                using var itDoc = JsonDocument.Parse(itJson);
                string itB64 = itDoc.RootElement.ValueKind == JsonValueKind.Array && itDoc.RootElement.GetArrayLength() > 0
                    ? itDoc.RootElement[0].GetString() ?? ""
                    : "";
                if (string.IsNullOrEmpty(itB64))
                {
                    BridgeIssueLogger.Shared.Warn("POTOKEN", "GenerateIT returned empty integrity token");
                    tcs.TrySetResult(null);
                    return;
                }

                pendingMsg = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
                string mintScript = $$"""
                (async function() {
                    try {
                        const itBytes = Uint8Array.from(atob({{JsonSerializer.Serialize(itB64)}}), c => c.charCodeAt(0));
                        const idBytes = new TextEncoder().encode({{safeVisitor}});
                        const res = window.__lastBgRes || await runBotGuard({{challenge.ChallengeJson}});
                        await createPoTokenMinter(res.webPoSignalOutput, itBytes);
                        const pot = await obtainPoToken(idBytes);
                        let bin = '';
                        for (let i = 0; i < pot.length; i++) bin += String.fromCharCode(pot[i]);
                        window.chrome.webview.postMessage(JSON.stringify({ ok: true, pot: btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '') }));
                    } catch (e) {
                        window.chrome.webview.postMessage(JSON.stringify({ ok: false, err: String(e) }));
                    }
                })();
                """;

                await core.ExecuteScriptAsync(mintScript);
                string mintInner = await pendingMsg.Task.WaitAsync(ct);
                using var mintDoc = JsonDocument.Parse(mintInner);
                if (mintDoc.RootElement.TryGetProperty("ok", out var mOk) && mOk.GetBoolean()
                    && mintDoc.RootElement.TryGetProperty("pot", out var potProp))
                {
                    tcs.TrySetResult(potProp.GetString());
                    return;
                }
                string mErr = mintDoc.RootElement.TryGetProperty("err", out var me) ? me.GetString() ?? "" : "unknown";
                BridgeIssueLogger.Shared.Warn("POTOKEN", $"mint JS failed: {mErr}");
                tcs.TrySetResult(null);
            }
            catch (Exception ex)
            {
                BridgeIssueLogger.Shared.Warn("POTOKEN", $"Temp WebView2 failed: {ex.GetType().Name}: {ex.Message}");
                tcs.TrySetResult(null);
            }
            finally
            {
                try { wv?.Close(); } catch { }
                try { win?.Close(); } catch { }
            }
        });

        return tcs.Task;
    }

    private const string PoTokenHtml = """
<!DOCTYPE html>
<html lang="en"><head><title></title><script>
var bgVmFunctions = null;
var bgVm = null;
var bgProgram = null;
var poTokenMinter = null;
function loadBotGuard(challengeData) {
  bgVm = window[challengeData.globalName];
  bgProgram = challengeData.program;
  bgVmFunctions = null;
  if (!bgVm) throw new Error('[BotGuardClient]: VM not found');
  if (!bgVm.a) throw new Error('[BotGuardClient]: Could not load program');
  var cb = function (asyncSnapshotFunction, shutdownFunction, passEventFunction, checkCameraFunction) {
    bgVmFunctions = { asyncSnapshotFunction, shutdownFunction, passEventFunction, checkCameraFunction };
  };
  bgVm.a(bgProgram, cb, true, undefined, function () {}, [ [], [] ]);
  return new Promise(function (resolve, reject) {
    var attempts = 0;
    var timer = setInterval(function () {
      if (bgVmFunctions && bgVmFunctions.asyncSnapshotFunction) {
        clearInterval(timer);
        resolve({ vmFunctions: bgVmFunctions, vm: bgVm, program: bgProgram });
      } else if (++attempts >= 10000) {
        clearInterval(timer);
        reject(new Error('[BotGuardClient]: Timeout waiting for asyncSnapshotFunction'));
      }
    }, 1);
  });
}
function snapshot(botguard, args) {
  return new Promise(function (resolve, reject) {
    if (!botguard.vmFunctions || !botguard.vmFunctions.asyncSnapshotFunction)
      return reject(new Error('[BotGuardClient]: Async snapshot function not found'));
    try {
      botguard.vmFunctions.asyncSnapshotFunction(
        function (response) { resolve(response); },
        [args.contentBinding, args.signedTimestamp, args.webPoSignalOutput, args.skipPrivacyBuffer]
      );
    } catch (e) { reject(new Error('[BotGuardClient]: Snapshot failed: ' + e.message)); }
  });
}
function runBotGuard(challengeData) {
  var js = (challengeData.interpreterJavascript && challengeData.interpreterJavascript.privateDoNotAccessOrElseSafeScriptWrappedValue)
    || challengeData.interpreterScript
    || '';
  if (!js) throw new Error('[BotGuardClient]: No interpreter JS');
  new Function(js)();
  var webPoSignalOutput = [];
  return loadBotGuard({ globalName: challengeData.globalName, program: challengeData.program })
    .then(function (bg) { return snapshot(bg, { webPoSignalOutput }); })
    .then(function (botguardResponse) { return { webPoSignalOutput, botguardResponse }; });
}
async function createPoTokenMinter(webPoSignalOutput, integrityToken) {
  var getMinter = webPoSignalOutput[0];
  if (typeof getMinter !== 'function') throw new Error('PMD:NotFunction');
  var minterResult = getMinter(integrityToken);
  poTokenMinter = (minterResult && typeof minterResult.then === 'function') ? await minterResult : minterResult;
  if (typeof poTokenMinter !== 'function') throw new Error('APF:NotFunction');
}
async function obtainPoToken(identifier) {
  if (typeof poTokenMinter !== 'function') throw new Error('MNT:NotInit');
  var mintResult = poTokenMinter(identifier);
  var result = (mintResult && typeof mintResult.then === 'function') ? await mintResult : mintResult;
  if (!(result instanceof Uint8Array)) throw new Error('ODM:Invalid');
  return result;
}
</script></head><body></body></html>
""";
}
