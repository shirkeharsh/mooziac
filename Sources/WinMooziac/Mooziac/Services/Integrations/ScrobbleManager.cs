using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Mooziac.Core.Models;
using Mooziac.Core.Services.Scrobbling;
using Mooziac.Core.Settings;
using Mooziac.Services.Playback;

namespace Mooziac.Services.Integrations;

/// <summary>
/// Manages Last.fm (Cloudflare proxy mooziac.pages.dev/api/lastfm + direct) and ListenBrainz scrobbling
/// with Windows DPAPI credential encryption and a 14-day durable offline retry queue.
/// Mirrors ScrobbleManager.swift & ScrobbleServices.swift.
/// </summary>
public sealed class ScrobbleManager : IDisposable
{
    private static readonly Lazy<ScrobbleManager> LazyInstance = new(() => new ScrobbleManager());
    public static ScrobbleManager Shared => LazyInstance.Value;

    private const string LastFmProxyEndpoint = "https://mooziac.pages.dev/api/lastfm";
    private const string LastFmDirectEndpoint = "https://ws.audioscrobbler.com/2.0/";
    private const string ListenBrainzSubmitUrl = "https://api.listenbrainz.org/1/submit-listens";

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(15) };
    private readonly PeriodicTimer _timer = new(TimeSpan.FromSeconds(1));
    private readonly CancellationTokenSource _cts = new();

    private List<PendingScrobble> _pending = [];
    private bool _isFlushing;
    private int _tickCount;

    private string _sessionKey = "";
    private long _sessionStartedAt;
    private double _sessionListened;
    private bool _sessionScrobbled;
    private bool _sessionNowPlayingSent;
    private double _lastObservedPosition;
    private double _lastTickMonotonic;

    public event Action? StateChanged;

    private ScrobbleManager() { }

    public void Start()
    {
        _pending = LoadPending();
        _lastTickMonotonic = PlaybackState.CurrentMonotonicSeconds();
        _ = RunLoopAsync();
        _ = FlushPendingAsync();
    }

    public bool IsEnabled(ScrobbleProvider provider) =>
        SettingsService.Shared.Read(d => d.ScrobbleEnabled.TryGetValue(provider.ToStorageKey(), out bool v) && v);

    public void SetEnabled(ScrobbleProvider provider, bool enabled)
    {
        SettingsService.Shared.Update(d => d.ScrobbleEnabled[provider.ToStorageKey()] = enabled);
        if (!enabled) ResetSession();
        StateChanged?.Invoke();
    }

    public bool IsConnected(ScrobbleProvider provider) => !string.IsNullOrEmpty(ReadCredential(provider));

    public string? GetUsername(ScrobbleProvider provider) =>
        SettingsService.Shared.Read(d => d.ScrobbleUsername.TryGetValue(provider.ToStorageKey(), out string? u) ? u : null);

    public void SaveCredentials(ScrobbleProvider provider, string username, string secretToken)
    {
        string key = provider.ToStorageKey();
        string encrypted = ProtectString(secretToken);
        SettingsService.Shared.Update(d =>
        {
            d.ScrobbleUsername[key] = username;
            d.ScrobbleCredential[key] = encrypted;
            d.ScrobbleEnabled[key] = true;
        });
        StateChanged?.Invoke();
    }

    public async Task<(string Token, string AuthUrl)> BeginLastFmAuthAsync()
    {
        var json = await CallLastFmAsync(new Dictionary<string, string>
        {
            ["method"] = "auth.getToken"
        }, post: false);

        string token = json.TryGetProperty("token", out var tk) ? tk.GetString() ?? "" : "";
        if (string.IsNullOrEmpty(token))
            throw new InvalidOperationException("Last.fm did not return an auth token.");

        return (token, GetLastFmAuthUrl(token));
    }

    public static string GetLastFmAuthUrl(string token)
    {
        string? localKey = SettingsService.Shared.Read(d => d.LastfmApiKey);
        string? localSecret = SettingsService.Shared.Read(d => d.LastfmSecret);
        if (!string.IsNullOrEmpty(localKey) && !string.IsNullOrEmpty(localSecret))
            return $"https://www.last.fm/api/auth/?api_key={Uri.EscapeDataString(localKey)}&token={Uri.EscapeDataString(token)}";

        return $"{LastFmProxyEndpoint}?action=auth&token={Uri.EscapeDataString(token)}";
    }

    public async Task<string> CompleteLastFmAuthAsync(string token)
    {
        var json = await CallLastFmAsync(new Dictionary<string, string>
        {
            ["method"] = "auth.getSession",
            ["token"] = token
        }, post: false);

        if (json.TryGetProperty("session", out var session) &&
            session.TryGetProperty("name", out var nameEl) &&
            session.TryGetProperty("key", out var keyEl))
        {
            string name = nameEl.GetString() ?? "Last.fm User";
            string key = keyEl.GetString() ?? "";
            if (!string.IsNullOrEmpty(key))
            {
                SaveCredentials(ScrobbleProvider.LastFm, name, key);
                return name;
            }
        }
        throw new InvalidOperationException("Last.fm did not return a valid session.");
    }

    public async Task<string> ConnectListenBrainzAsync(string token)
    {
        string trimmed = (token ?? string.Empty).Trim();
        if (string.IsNullOrEmpty(trimmed))
            throw new InvalidOperationException("Enter a ListenBrainz token.");

        using var req = new HttpRequestMessage(HttpMethod.Get, "https://api.listenbrainz.org/1/validate-token");
        req.Headers.UserAgent.ParseAdd("Mooziac/1.2.9 (https://github.com/shirkeharsh/mooziac)");
        req.Headers.TryAddWithoutValidation("Authorization", $"Token {trimmed}");

        using var resp = await _http.SendAsync(req, _cts.Token);
        if ((int)resp.StatusCode == 401)
            throw new InvalidOperationException("ListenBrainz token is invalid or revoked.");

        string body = await resp.Content.ReadAsStringAsync(_cts.Token);
        using var doc = JsonDocument.Parse(body);
        var root = doc.RootElement;
        bool valid = root.TryGetProperty("valid", out var vEl) && vEl.ValueKind == JsonValueKind.True;
        string? userName = root.TryGetProperty("user_name", out var uEl) ? uEl.GetString() : null;

        if (!valid || string.IsNullOrWhiteSpace(userName))
            throw new InvalidOperationException("ListenBrainz token was rejected.");

        SaveCredentials(ScrobbleProvider.ListenBrainz, userName, trimmed);
        return userName;
    }

    public void Disconnect(ScrobbleProvider provider)
    {
        string key = provider.ToStorageKey();
        SettingsService.Shared.Update(d =>
        {
            d.ScrobbleUsername.Remove(key);
            d.ScrobbleCredential.Remove(key);
            d.ScrobbleEnabled[key] = false;
        });
        StateChanged?.Invoke();
    }

    private string? ReadCredential(ScrobbleProvider provider)
    {
        string? raw = SettingsService.Shared.Read(d =>
            d.ScrobbleCredential.TryGetValue(provider.ToStorageKey(), out string? val) ? val : null);
        return string.IsNullOrEmpty(raw) ? null : UnprotectString(raw);
    }

    private async Task RunLoopAsync()
    {
        try
        {
            while (await _timer.WaitForNextTickAsync(_cts.Token))
                Tick();
        }
        catch (OperationCanceledException) { }
    }

    private void Tick()
    {
        double nowMono = PlaybackState.CurrentMonotonicSeconds();
        double dt = Math.Clamp(nowMono - _lastTickMonotonic, 0.0, 2.5);
        _lastTickMonotonic = nowMono;

        var st = NowPlayingManager.Shared.CurrentState;
        if (st.IsAd || !st.IsPlaying) return;

        var meta = ScrobbleRules.CleanedMetadata(st.Title, st.Artist);
        if (meta is null) return;

        string trackSig = $"{meta.Value.Title}|{meta.Value.Artist}|{st.TrackId}";
        double pos = st.GetAccurateTime();

        if (trackSig != _sessionKey || (pos + 2.0 < _lastObservedPosition && pos < 5.0 && _sessionListened > 15.0))
        {
            ResetSession();
            _sessionKey = trackSig;
            _sessionStartedAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        }

        _lastObservedPosition = pos;
        _sessionListened += dt;

        if (!_sessionNowPlayingSent && _sessionListened >= 3.0)
        {
            _sessionNowPlayingSent = true;
            var track = new ScrobbleTrack(meta.Value.Title, meta.Value.Artist, st.Album, (int)Math.Round(st.Duration), _sessionStartedAt);
            _ = SendNowPlayingAsync(track);
        }

        double? required = ScrobbleRules.RequiredListenTime(st.Duration);
        if (!_sessionScrobbled && required.HasValue && _sessionListened >= required.Value)
        {
            _sessionScrobbled = true;
            var track = new ScrobbleTrack(meta.Value.Title, meta.Value.Artist, st.Album, (int)Math.Round(st.Duration), _sessionStartedAt);
            EnqueueScrobble(track);
        }

        _tickCount++;
        if (_tickCount % 60 == 0 && _pending.Count > 0)
            _ = FlushPendingAsync();
    }

    private void ResetSession()
    {
        _sessionKey = "";
        _sessionListened = 0;
        _sessionScrobbled = false;
        _sessionNowPlayingSent = false;
        _lastObservedPosition = 0;
    }

    private async Task SendNowPlayingAsync(ScrobbleTrack track)
    {
        foreach (var provider in Enum.GetValues<ScrobbleProvider>())
        {
            if (!IsEnabled(provider)) continue;
            string? cred = ReadCredential(provider);
            if (string.IsNullOrEmpty(cred)) continue;

            try
            {
                if (provider == ScrobbleProvider.LastFm)
                {
                    var p = new Dictionary<string, string>
                    {
                        ["method"] = "track.updateNowPlaying",
                        ["artist"] = track.Artist,
                        ["track"] = track.Title,
                        ["sk"] = cred
                    };
                    if (!string.IsNullOrEmpty(track.Album)) p["album"] = track.Album;
                    if (track.DurationSeconds > 0) p["duration"] = track.DurationSeconds.ToString();
                    await CallLastFmAsync(p, post: true);
                }
                else
                {
                    await SubmitListenBrainzAsync(cred, track, playingNow: true);
                }
            }
            catch { }
        }
    }

    private void EnqueueScrobble(ScrobbleTrack track)
    {
        long minTime = DateTimeOffset.UtcNow.ToUnixTimeSeconds() - (14 * 24 * 3600);
        foreach (var provider in Enum.GetValues<ScrobbleProvider>())
        {
            if (!IsEnabled(provider) || !IsConnected(provider)) continue;
            _pending.Add(new PendingScrobble(provider.ToStorageKey(), track.Title, track.Artist, track.Album, track.DurationSeconds, track.StartedAtUnix));
        }

        _pending = _pending.Where(p => p.StartedAtUnix >= minTime).TakeLast(500).ToList();
        SavePending();
        _ = FlushPendingAsync();
    }

    public async Task FlushPendingAsync()
    {
        if (_isFlushing || _pending.Count == 0) return;
        _isFlushing = true;
        try
        {
            var remaining = new List<PendingScrobble>();
            foreach (var item in _pending)
            {
                var provider = item.Provider == "listenbrainz" ? ScrobbleProvider.ListenBrainz : ScrobbleProvider.LastFm;
                string? cred = ReadCredential(provider);
                if (string.IsNullOrEmpty(cred)) continue;

                var track = new ScrobbleTrack(item.Title, item.Artist, item.Album, item.DurationSeconds, item.StartedAtUnix);
                try
                {
                    if (provider == ScrobbleProvider.LastFm)
                    {
                        var p = new Dictionary<string, string>
                        {
                            ["method"] = "track.scrobble",
                            ["artist"] = track.Artist,
                            ["track"] = track.Title,
                            ["timestamp"] = track.StartedAtUnix.ToString(),
                            ["sk"] = cred
                        };
                        if (!string.IsNullOrEmpty(track.Album)) p["album"] = track.Album;
                        if (track.DurationSeconds > 0) p["duration"] = track.DurationSeconds.ToString();
                        await CallLastFmAsync(p, post: true);
                    }
                    else
                    {
                        await SubmitListenBrainzAsync(cred, track, playingNow: false);
                    }
                }
                catch
                {
                    remaining.Add(item);
                }
            }
            _pending = remaining;
            SavePending();
        }
        finally
        {
            _isFlushing = false;
        }
    }

    private async Task<JsonElement> CallLastFmAsync(Dictionary<string, string> parameters, bool post)
    {
        string? localKey = SettingsService.Shared.Read(d => d.LastfmApiKey);
        string? localSecret = SettingsService.Shared.Read(d => d.LastfmSecret);
        bool direct = !string.IsNullOrEmpty(localKey) && !string.IsNullOrEmpty(localSecret);

        if (direct)
        {
            parameters["api_key"] = localKey!;
            parameters["api_sig"] = ScrobbleRules.ComputeLastFmSignature(parameters, localSecret!);
        }
        parameters["format"] = "json";

        string endpoint = direct ? LastFmDirectEndpoint : LastFmProxyEndpoint;
        using var req = new HttpRequestMessage(post ? HttpMethod.Post : HttpMethod.Get,
            post ? endpoint : endpoint + "?" + BuildQuery(parameters));
        req.Headers.UserAgent.ParseAdd("Mooziac/1.2.9 (https://github.com/shirkeharsh/mooziac)");
        if (post)
            req.Content = new FormUrlEncodedContent(parameters);

        using var resp = await _http.SendAsync(req, _cts.Token);
        string body = await resp.Content.ReadAsStringAsync(_cts.Token);
        if (!string.IsNullOrWhiteSpace(body))
        {
            using var doc = JsonDocument.Parse(body);
            var root = doc.RootElement;
            if (root.TryGetProperty("error", out var errEl) && errEl.ValueKind == JsonValueKind.Number)
            {
                int code = errEl.GetInt32();
                string msg = root.TryGetProperty("message", out var mEl) ? mEl.GetString() ?? "" : "";
                if (code == 14) throw new InvalidOperationException("NotAuthorizedYet");
                throw new InvalidOperationException(string.IsNullOrEmpty(msg) ? $"Last.fm error {code}" : msg);
            }
            resp.EnsureSuccessStatusCode();
            return root.Clone();
        }
        resp.EnsureSuccessStatusCode();
        throw new InvalidOperationException("Empty response from Last.fm.");
    }

    private async Task SubmitListenBrainzAsync(string token, ScrobbleTrack track, bool playingNow)
    {
        var metadata = new Dictionary<string, object>
        {
            ["artist_name"] = track.Artist,
            ["track_name"] = track.Title,
            ["additional_info"] = track.DurationSeconds > 0
                ? new Dictionary<string, object> { ["media_player"] = "Mooziac", ["submission_client"] = "Mooziac", ["duration_ms"] = track.DurationSeconds * 1000 }
                : new Dictionary<string, object> { ["media_player"] = "Mooziac", ["submission_client"] = "Mooziac" }
        };
        if (!string.IsNullOrEmpty(track.Album))
            metadata["release_name"] = track.Album;

        var listen = new Dictionary<string, object> { ["track_metadata"] = metadata };
        if (!playingNow)
            listen["listened_at"] = track.StartedAtUnix;

        var payload = new
        {
            listen_type = playingNow ? "playing_now" : "single",
            payload = new[] { listen }
        };

        using var req = new HttpRequestMessage(HttpMethod.Post, ListenBrainzSubmitUrl);
        req.Headers.TryAddWithoutValidation("Authorization", $"Token {token}");
        req.Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json");
        using var resp = await _http.SendAsync(req, _cts.Token);
        resp.EnsureSuccessStatusCode();
    }

    private static string BuildQuery(IDictionary<string, string> p) =>
        string.Join("&", p.OrderBy(k => k.Key).Select(kv => $"{Uri.EscapeDataString(kv.Key)}={Uri.EscapeDataString(kv.Value)}"));

    private List<PendingScrobble> LoadPending()
    {
        try
        {
            string json = SettingsService.Shared.Read(d => d.ScrobblePendingJson);
            return JsonSerializer.Deserialize<List<PendingScrobble>>(json) ?? [];
        }
        catch { return []; }
    }

    private void SavePending()
    {
        string json = JsonSerializer.Serialize(_pending);
        SettingsService.Shared.Update(d => d.ScrobblePendingJson = json);
    }

    private static string ProtectString(string plain)
    {
        try
        {
            byte[] cipher = ProtectedData.Protect(Encoding.UTF8.GetBytes(plain), null, DataProtectionScope.CurrentUser);
            return "dpapi:" + Convert.ToBase64String(cipher);
        }
        catch { return plain; }
    }

    private static string UnprotectString(string stored)
    {
        if (!stored.StartsWith("dpapi:", StringComparison.Ordinal)) return stored;
        try
        {
            byte[] bytes = Convert.FromBase64String(stored["dpapi:".Length..]);
            return Encoding.UTF8.GetString(ProtectedData.Unprotect(bytes, null, DataProtectionScope.CurrentUser));
        }
        catch { return string.Empty; }
    }

    public void Dispose()
    {
        _cts.Cancel();
        _timer.Dispose();
    }
}
