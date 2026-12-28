using System.Runtime.InteropServices;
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
/// On-demand BotGuard PoToken generator ported directly from LastWave-Desktop
/// (ephemeral_webview_broker.rs + challenge_parser.rs):
/// - Uses Google's jnn-pa Waa RPC endpoints (Create + GenerateIT) with X-Goog-Api-Key
/// - Descrambles outer[1] via (byte + 97) & 0xFF
/// - Uses off-screen SW_SHOWNOACTIVATE window (zero focus stealing, zero UI freeze)
/// - Applies 15m backoff on ANY failure so track clicks never spawn repeated WebView2 windows
/// - Honors GenerateIT lifetime TTL and disposes WebView2 immediately afterward
/// </summary>
public sealed class PoTokenGenerator
{
    public static PoTokenGenerator Shared { get; } = new();

    private const string CreateUrl = "https://jnn-pa.googleapis.com/$rpc/google.internal.waa.v1.Waa/Create";
    private const string GenerateItUrl = "https://jnn-pa.googleapis.com/$rpc/google.internal.waa.v1.Waa/GenerateIT";
    private const string RequestKey = "O43z0dpjhgX20SCx4KAo";
    private const string JnnApiKey = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw";
    private static readonly TimeSpan GenTimeout = TimeSpan.FromSeconds(15);
    private static readonly TimeSpan FailureBackoff = TimeSpan.FromMinutes(15);
    private const int SW_SHOWNOACTIVATE = 4;

    [DllImport("user32.dll")]
    private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(10) };
    private readonly SemaphoreSlim _genLock = new(1, 1);
    private string? _cachedVisitorData;
    private string? _cachedStreamingPot;
    private DateTimeOffset _expiresAt = DateTimeOffset.MinValue;
    private DateTimeOffset _backoffUntil = DateTimeOffset.MinValue;

    private PoTokenGenerator() { }

    public void ClearCache()
    {
        _cachedVisitorData = null;
        _cachedStreamingPot = null;
        _expiresAt = DateTimeOffset.MinValue;
        _backoffUntil = DateTimeOffset.MinValue;
    }

    private void RecordFailureBackoff()
    {
        _backoffUntil = DateTimeOffset.UtcNow.Add(FailureBackoff);
    }

    public async Task<string?> GetStreamingPoTokenAsync(string visitorData, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(visitorData))
            return null;

        if (DateTimeOffset.UtcNow < _backoffUntil)
            return null;

        if (_cachedVisitorData == visitorData && !string.IsNullOrEmpty(_cachedStreamingPot) && DateTimeOffset.UtcNow < _expiresAt)
            return _cachedStreamingPot;

        if (!WebViewEnvironmentProvider.IsRuntimeAvailable(out _))
            return null;

        if (!await _genLock.WaitAsync(TimeSpan.FromMilliseconds(50), ct).ConfigureAwait(false))
            return null;

        try
        {
            if (DateTimeOffset.UtcNow < _backoffUntil)
                return null;
            if (_cachedVisitorData == visitorData && !string.IsNullOrEmpty(_cachedStreamingPot) && DateTimeOffset.UtcNow < _expiresAt)
                return _cachedStreamingPot;

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(GenTimeout);

            string? challengeJson = await FetchBotGuardChallengeAsync(timeoutCts.Token).ConfigureAwait(false);
            if (string.IsNullOrEmpty(challengeJson))
            {
                RecordFailureBackoff();
                return null;
            }

            var minted = await MintViaTempWebViewAsync(challengeJson, visitorData, timeoutCts.Token).ConfigureAwait(false);
            if (minted is not null && !string.IsNullOrWhiteSpace(minted.Value.Token))
            {
                int ttlSec = Math.Clamp(minted.Value.LifetimeSec - 300, 60, 86400);
                _cachedVisitorData = visitorData;
                _cachedStreamingPot = minted.Value.Token;
                _expiresAt = DateTimeOffset.UtcNow.AddSeconds(ttlSec);
                _backoffUntil = DateTimeOffset.MinValue;
                BridgeIssueLogger.Shared.Info("POTOKEN", $"Minted PoToken via jnn-pa (len={minted.Value.Token.Length}, ttl={ttlSec}s)");
                return minted.Value.Token;
            }

            RecordFailureBackoff();
            return null;
        }
        catch (OperationCanceledException)
        {
            RecordFailureBackoff();
            BridgeIssueLogger.Shared.Warn("POTOKEN", "PoToken generation timed out — cooling down 15m");
            return null;
        }
        catch (Exception ex)
        {
            RecordFailureBackoff();
            BridgeIssueLogger.Shared.Warn("POTOKEN", $"PoToken generation failed: {ex.Message} — cooling down 15m");
            return null;
        }
        finally
        {
            _genLock.Release();
        }
    }

    private async Task<string?> PostJsonArrayAsync(string url, string[] body, CancellationToken ct)
    {
        string payload = JsonSerializer.Serialize(body);
        using var req = new HttpRequestMessage(HttpMethod.Post, url)
        {
            Content = new StringContent(payload, Encoding.UTF8, "application/json+protobuf")
        };
        req.Headers.TryAddWithoutValidation("X-Goog-Api-Key", JnnApiKey);
        req.Headers.TryAddWithoutValidation("Origin", "https://www.youtube.com");
        req.Headers.TryAddWithoutValidation("Referer", "https://www.youtube.com/");

        using var resp = await _http.SendAsync(req, ct).ConfigureAwait(false);
        string text = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
        if (!resp.IsSuccessStatusCode)
        {
            string snippet = text.Length > 120 ? text[..120] : text;
            BridgeIssueLogger.Shared.Warn("POTOKEN", $"jnn-pa HTTP {(int)resp.StatusCode}: {snippet}");
            return null;
        }
        return string.IsNullOrEmpty(text) ? null : text;
    }

    private async Task<string?> FetchBotGuardChallengeAsync(CancellationToken ct)
    {
        string? raw = await PostJsonArrayAsync(CreateUrl, [RequestKey], ct).ConfigureAwait(false);
        if (string.IsNullOrEmpty(raw)) return null;

        try
        {
            using var outerDoc = JsonDocument.Parse(raw);
            var outer = outerDoc.RootElement;
            if (outer.ValueKind != JsonValueKind.Array || outer.GetArrayLength() == 0)
                return null;

            JsonElement challengeEl;
            JsonDocument? descrambledDoc = null;
            if (outer.GetArrayLength() > 1 && outer[1].ValueKind == JsonValueKind.String)
            {
                string descrambled = Descramble(outer[1].GetString()!);
                descrambledDoc = JsonDocument.Parse(descrambled);
                challengeEl = descrambledDoc.RootElement;
            }
            else
            {
                challengeEl = outer[0];
            }

            using (descrambledDoc)
            {
                if (challengeEl.ValueKind != JsonValueKind.Array || challengeEl.GetArrayLength() < 6)
                    return null;

                string? interpreterJs = FirstStringInArray(challengeEl[1]);
                string? interpreterUrl = FirstStringInArray(challengeEl[2]);
                string? program = challengeEl[4].ValueKind == JsonValueKind.String ? challengeEl[4].GetString() : null;
                string? globalName = challengeEl[5].ValueKind == JsonValueKind.String ? challengeEl[5].GetString() : null;

                if (string.IsNullOrEmpty(program) || string.IsNullOrEmpty(globalName))
                    return null;

                if (string.IsNullOrEmpty(interpreterJs) && !string.IsNullOrEmpty(interpreterUrl))
                {
                    string fetchUrl = interpreterUrl.StartsWith("//") ? "https:" + interpreterUrl : interpreterUrl;
                    try { interpreterJs = await _http.GetStringAsync(fetchUrl, ct).ConfigureAwait(false); }
                    catch { }
                }

                if (string.IsNullOrEmpty(interpreterJs))
                {
                    BridgeIssueLogger.Shared.Warn("POTOKEN", "jnn-pa Create returned no interpreter JS");
                    return null;
                }

                return JsonSerializer.Serialize(new
                {
                    program,
                    globalName,
                    interpreterJavascript = new
                    {
                        privateDoNotAccessOrElseSafeScriptWrappedValue = interpreterJs,
                        privateDoNotAccessOrElseTrustedResourceUrlWrappedValue = interpreterUrl
                    }
                });
            }
        }
        catch (Exception ex)
        {
            BridgeIssueLogger.Shared.Warn("POTOKEN", $"Parse Create challenge failed: {ex.Message}");
            return null;
        }
    }

    private static string? FirstStringInArray(JsonElement el)
    {
        if (el.ValueKind != JsonValueKind.Array) return null;
        foreach (var item in el.EnumerateArray())
        {
            if (item.ValueKind == JsonValueKind.String)
                return item.GetString();
        }
        return null;
    }

    private static byte[] DecodeLenientBase64(string b64)
    {
        var sb = new StringBuilder(b64.Length + 4);
        foreach (char c in b64)
        {
            if (c == '-') sb.Append('+');
            else if (c == '_') sb.Append('/');
            else if (c == '.') sb.Append('=');
            else if (char.IsAsciiLetterOrDigit(c) || c == '+' || c == '/' || c == '=') sb.Append(c);
        }
        int pad = (4 - (sb.Length % 4)) % 4;
        for (int i = 0; i < pad; i++) sb.Append('=');
        return Convert.FromBase64String(sb.ToString());
    }

    private static string Descramble(string b64)
    {
        byte[] bytes = DecodeLenientBase64(b64);
        for (int i = 0; i < bytes.Length; i++)
            bytes[i] = unchecked((byte)(bytes[i] + 97));
        return Encoding.UTF8.GetString(bytes);
    }

    private Task<(string Token, int LifetimeSec)?> MintViaTempWebViewAsync(string challengeJson, string visitorData, CancellationToken ct)
    {
        var tcs = new TaskCompletionSource<(string Token, int LifetimeSec)?>(TaskCreationOptions.RunContinuationsAsynchronously);
        using var reg = ct.Register(() => tcs.TrySetResult(null));

        NowPlayingManager.Shared.Enqueue(async () =>
        {
            Window? win = null;
            WebView2? wv = null;
            try
            {
                wv = new WebView2 { Width = 2, Height = 2 };
                win = new Window { Content = wv };
                var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(win);
                var appWin = Microsoft.UI.Windowing.AppWindow.GetFromWindowId(Microsoft.UI.Win32Interop.GetWindowIdFromWindow(hwnd));
                appWin.IsShownInSwitchers = false;
                appWin.MoveAndResize(new Windows.Graphics.RectInt32(-32000, -32000, 2, 2));
                // Show off-screen WITHOUT activating so it never steals focus or stutters the UI.
                ShowWindow(hwnd, SW_SHOWNOACTIVATE);

                var env = await WebViewEnvironmentProvider.GetSharedEnvironmentAsync();
                await wv.EnsureCoreWebView2Async(env);

                var core = wv.CoreWebView2;
                var navDone = new TaskCompletionSource<bool>();
                core.NavigationCompleted += (_, _) => navDone.TrySetResult(true);

                TaskCompletionSource<string>? pendingMsg = null;
                core.WebMessageReceived += (_, args) =>
                {
                    try { pendingMsg?.TrySetResult(args.TryGetWebMessageAsString()); }
                    catch { pendingMsg?.TrySetResult("{}"); }
                };

                core.NavigateToString(PoTokenHtml);
                await navDone.Task.WaitAsync(ct);

                pendingMsg = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
                string script = $$"""
                (async function() {
                    try {
                        const res = await runBotGuard({{challengeJson}});
                        window.__lastBgRes = res;
                        window.chrome.webview.postMessage(JSON.stringify({
                            ok: true,
                            snapshot: typeof res.botguardResponse === 'string' ? res.botguardResponse : JSON.stringify(res.botguardResponse)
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
                    tcs.TrySetResult(null);
                    return;
                }

                string? itRaw = await PostJsonArrayAsync(GenerateItUrl, [RequestKey, bgResp], ct);
                if (string.IsNullOrEmpty(itRaw))
                {
                    tcs.TrySetResult(null);
                    return;
                }

                using var itDoc = JsonDocument.Parse(itRaw);
                if (itDoc.RootElement.ValueKind != JsonValueKind.Array || itDoc.RootElement.GetArrayLength() < 2)
                {
                    tcs.TrySetResult(null);
                    return;
                }
                string itB64 = itDoc.RootElement[0].GetString() ?? "";
                int lifetimeSec = itDoc.RootElement[1].ValueKind == JsonValueKind.Number
                    ? itDoc.RootElement[1].GetInt32()
                    : 3600;
                if (string.IsNullOrEmpty(itB64))
                {
                    tcs.TrySetResult(null);
                    return;
                }

                string safeVisitor = JsonSerializer.Serialize(visitorData);
                pendingMsg = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
                string mintScript = $$"""
                (async function() {
                    try {
                        const itBytes = Uint8Array.from(atob({{JsonSerializer.Serialize(itB64)}}), c => c.charCodeAt(0));
                        const idBytes = new TextEncoder().encode({{safeVisitor}});
                        const res = window.__lastBgRes || await runBotGuard({{challengeJson}});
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
                    && mintDoc.RootElement.TryGetProperty("pot", out var potProp)
                    && potProp.GetString() is { Length: > 0 } potStr)
                {
                    tcs.TrySetResult((potStr, lifetimeSec));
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
