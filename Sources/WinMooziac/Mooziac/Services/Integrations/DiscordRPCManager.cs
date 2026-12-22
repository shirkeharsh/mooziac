using System.Buffers.Binary;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using Mooziac.Core.Models;
using Mooziac.Core.Settings;
using Mooziac.Services.Playback;

namespace Mooziac.Services.Integrations;

/// <summary>
/// Discord Rich Presence client over Windows named pipes (\\.\pipe\discord-ipc-0..9)
/// with handshake, SET_ACTIVITY timestamps, privacy toggles, and exponential backoff.
/// Mirrors DiscordRPCManager.swift.
/// </summary>
public sealed class DiscordRPCManager : IDisposable
{
    private static readonly Lazy<DiscordRPCManager> LazyInstance = new(() => new DiscordRPCManager());
    public static DiscordRPCManager Shared => LazyInstance.Value;

    private const string ClientId = "1537169013174435870";

    private readonly SemaphoreSlim _ioLock = new(1, 1);
    private readonly CancellationTokenSource _shutdownCts = new();
    private readonly object _debounceLock = new();
    private NamedPipeClientStream? _pipe;
    private bool _isConnected;
    private int _backoffSec = 4;
    private string _lastSent = "";
    private string _currentTrackKey = "";
    private string _lastSentTrackKey = "";
    private string _lastSentFlags = "";
    private long _lastSentEndMs;
    private long _lastSentAtMs;
    private int _fallbackLevel; // 0 = full, 1 = drop assets/buttons (keep timestamps), 2 = title/artist only
    private PlaybackState? _pendingState;
    private bool _debounceRunning;

    public bool IsConnected => _isConnected;

    public bool IsEnabled
    {
        get => SettingsService.Shared.Read(d => d.DiscordRpcEnabled);
        set
        {
            SettingsService.Shared.Update(d => d.DiscordRpcEnabled = value);
            if (value)
            {
                _backoffSec = 4;
                _ = Task.Run(() => UpdatePresenceAsync(NowPlayingManager.Shared.CurrentState, force: true));
            }
            else
            {
                _ = Task.Run(ClearPresenceAndDisconnectAsync);
            }
        }
    }

    public bool IsBrandingHidden
    {
        get => SettingsService.Shared.Read(d => d.DiscordHideBranding);
        set { SettingsService.Shared.Update(d => d.DiscordHideBranding = value); RefreshPresence(); }
    }

    public bool IsListenButtonHidden
    {
        get => SettingsService.Shared.Read(d => d.DiscordHideListenButton);
        set { SettingsService.Shared.Update(d => d.DiscordHideListenButton = value); RefreshPresence(); }
    }

    public bool IsTimestampsHidden
    {
        get => SettingsService.Shared.Read(d => d.DiscordHideTimestamps);
        set { SettingsService.Shared.Update(d => d.DiscordHideTimestamps = value); RefreshPresence(); }
    }

    private DiscordRPCManager()
    {
        NowPlayingManager.Shared.DiscordPresenceUpdateRequested += SchedulePresenceUpdate;
        _ = Task.Run(ReconnectLoopAsync);
    }

    public void RefreshPresence() => _ = UpdatePresenceAsync(NowPlayingManager.Shared.CurrentState, force: true);

    private void SchedulePresenceUpdate(PlaybackState state)
    {
        // Always update immediately when clearing/pausing or changing tracks; coalesce rapid seeks.
        string trackKey = BuildTrackKey(state);
        bool urgent = !state.IsPlaying ||
                      string.IsNullOrEmpty(state.Title) ||
                      state.Title == "Not Playing" ||
                      state.IsAd ||
                      trackKey != _lastSentTrackKey;

        long nowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        if (urgent || (nowMs - Interlocked.Read(ref _lastSentAtMs)) >= 1200)
        {
            lock (_debounceLock) _pendingState = null;
            _ = UpdatePresenceAsync(state, force: urgent);
            return;
        }

        bool startDebouncer = false;
        lock (_debounceLock)
        {
            _pendingState = state;
            if (!_debounceRunning)
            {
                _debounceRunning = true;
                startDebouncer = true;
            }
        }

        if (startDebouncer)
        {
            _ = Task.Run(async () =>
            {
                try
                {
                    await Task.Delay(450, _shutdownCts.Token);
                    while (!_shutdownCts.IsCancellationRequested)
                    {
                        PlaybackState? next;
                        lock (_debounceLock)
                        {
                            next = _pendingState;
                            _pendingState = null;
                            if (next is null)
                            {
                                _debounceRunning = false;
                                return;
                            }
                        }
                        await UpdatePresenceAsync(next, force: false);
                        await Task.Delay(450, _shutdownCts.Token);
                    }
                }
                catch (OperationCanceledException) { }
                finally
                {
                    lock (_debounceLock) _debounceRunning = false;
                }
            });
        }
    }

    private static string BuildTrackKey(PlaybackState s) => $"{s.TrackId}|{s.Title}|{s.Artist}";

    private async Task ReconnectLoopAsync()
    {
        while (!_shutdownCts.IsCancellationRequested)
        {
            if (IsEnabled)
            {
                try
                {
                    bool wasConnected = _isConnected;
                    await UpdatePresenceAsync(NowPlayingManager.Shared.CurrentState, force: !wasConnected);
                }
                catch (Exception ex) { Program.LogStartup($"Discord RPC update failed: {ex.Message}"); }
            }

            try { await Task.Delay(TimeSpan.FromSeconds(_isConnected ? 15 : _backoffSec), _shutdownCts.Token); }
            catch (OperationCanceledException) { break; }
        }
    }

    private async Task<bool> TryConnectAsync()
    {
        await _ioLock.WaitAsync();
        try
        {
            if (_isConnected && _pipe is { IsConnected: true }) return true;
            ClosePipeLocked();

            for (int idx = 0; idx < 10; idx++)
            {
                try
                {
                    var pipe = new NamedPipeClientStream(".", $"discord-ipc-{idx}", PipeDirection.InOut, PipeOptions.Asynchronous);
                    await pipe.ConnectAsync(250, _shutdownCts.Token);
                    string handshake = JsonSerializer.Serialize(new { v = 1, client_id = ClientId });
                    await WriteFrameAsync(pipe, 0, handshake);
                    using var timeout = CancellationTokenSource.CreateLinkedTokenSource(_shutdownCts.Token);
                    timeout.CancelAfter(TimeSpan.FromSeconds(3));
                    var (_, reply) = await ReadFrameAsync(pipe, timeout.Token);
                    if (!reply.Contains("READY"))
                    {
                        Program.LogStartup($"Discord RPC handshake refused: {reply}");
                        pipe.Dispose();
                        continue;
                    }

                    _pipe = pipe;
                    _isConnected = true;
                    _backoffSec = 4;
                    Program.LogStartup($"Discord RPC connected on discord-ipc-{idx}");
                    _ = Task.Run(() => ReadLoopAsync(pipe));
                    return true;
                }
                catch
                {
                    // Try next pipe slot
                }
            }

            _backoffSec = Math.Min(60, _backoffSec * 2);
            return false;
        }
        finally
        {
            _ioLock.Release();
        }
    }

    public async Task UpdatePresenceAsync(PlaybackState state, bool force = false)
    {
        if (!IsEnabled) return;
        if (!state.IsPlaying || string.IsNullOrEmpty(state.Title) || state.Title == "Not Playing" || state.IsAd)
        {
            await ClearPresenceAsync();
            return;
        }

        if (!_isConnected && !await TryConnectAsync()) return;

        await _ioLock.WaitAsync();
        try
        {
            if (_pipe is null || !_pipe.IsConnected) { _isConnected = false; return; }

            string trackKey = BuildTrackKey(state);
            if (trackKey != _currentTrackKey)
            {
                _currentTrackKey = trackKey;
                Volatile.Write(ref _fallbackLevel, 0);
            }

            int fallbackLevel = Volatile.Read(ref _fallbackLevel);
            string flags = $"{IsBrandingHidden}|{IsListenButtonHidden}|{IsTimestampsHidden}|{fallbackLevel}|{state.ArtworkUrl}|{state.VideoId}";
            long nowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            long? startMs = null;
            long? endMs = null;

            if (fallbackLevel < 2 && !IsTimestampsHidden && state.IsPlaying)
            {
                double rawPos = state.GetAccurateTime();
                double dur = state.Duration;
                if (double.IsFinite(rawPos) && double.IsFinite(dur) && dur > 0.0)
                {
                    double clampedPos = Math.Clamp(rawPos, 0.0, dur);
                    double remaining = Math.Max(0.0, dur - clampedPos);
                    double rate = double.IsFinite(state.PlaybackRate) && state.PlaybackRate > 0.05 ? state.PlaybackRate : 1.0;
                    long sMs = nowMs - (long)Math.Round((clampedPos / rate) * 1000.0);
                    long eMs = nowMs + (long)Math.Round((remaining / rate) * 1000.0);
                    if (sMs > 0 && eMs >= sMs)
                    {
                        startMs = sMs;
                        endMs = eMs;
                    }
                }
            }

            // Skip redundant heartbeats when track, flags, and projected end time haven't drifted.
            long effectiveEnd = endMs ?? -1;
            if (!force &&
                trackKey == _lastSentTrackKey &&
                flags == _lastSentFlags &&
                Math.Abs(effectiveEnd - _lastSentEndMs) < 2000 &&
                (nowMs - Interlocked.Read(ref _lastSentAtMs)) < 60_000)
            {
                return;
            }

            var activity = new Dictionary<string, object?>
            {
                ["type"] = 2, // Listening
                ["details"] = Fit(state.Title),
                ["state"] = Fit(string.IsNullOrEmpty(state.Artist) ? "YouTube Music" : $"by {state.Artist}")
            };

            if (startMs is { } tsStart && endMs is { } tsEnd)
            {
                activity["timestamps"] = new { start = tsStart, end = tsEnd };
            }

            if (fallbackLevel == 0 && !IsBrandingHidden)
            {
                activity["assets"] = new
                {
                    large_image = state.ArtworkUrl is { Length: > 0 and <= 256 } art && art.StartsWith("http", StringComparison.OrdinalIgnoreCase)
                        ? art : "mooziac",
                    large_text = Fit(string.IsNullOrEmpty(state.Album) ? "Mooziac" : state.Album)
                };
            }

            if (fallbackLevel == 0 && !IsListenButtonHidden && !string.IsNullOrEmpty(state.VideoId) && state.EngineMode == PlaybackEngineMode.Online)
            {
                activity["buttons"] = new[]
                {
                    new { label = "Listen on YTM", url = $"https://music.youtube.com/watch?v={state.VideoId}" }
                };
            }

            var payload = new
            {
                cmd = "SET_ACTIVITY",
                args = new
                {
                    pid = Environment.ProcessId,
                    activity
                },
                nonce = Guid.NewGuid().ToString()
            };

            _lastSent = JsonSerializer.Serialize(payload);
            await WriteFrameAsync(_pipe, 1, _lastSent);

            _lastSentTrackKey = trackKey;
            _lastSentFlags = flags;
            _lastSentEndMs = effectiveEnd;
            Interlocked.Exchange(ref _lastSentAtMs, nowMs);
        }
        catch
        {
            ClosePipeLocked();
        }
        finally
        {
            _ioLock.Release();
        }
    }

    private async Task ClearPresenceAsync()
    {
        if (!_isConnected) return;
        await _ioLock.WaitAsync();
        try
        {
            if (_pipe is not null && _pipe.IsConnected)
            {
                var payload = new { cmd = "SET_ACTIVITY", args = new { pid = Environment.ProcessId }, nonce = Guid.NewGuid().ToString() };
                await WriteFrameAsync(_pipe, 1, JsonSerializer.Serialize(payload));
            }
            _lastSentTrackKey = "";
            _lastSentFlags = "";
            _lastSentEndMs = 0;
            Interlocked.Exchange(ref _lastSentAtMs, 0);
        }
        catch { ClosePipeLocked(); }
        finally { _ioLock.Release(); }
    }

    private async Task ClearPresenceAndDisconnectAsync()
    {
        await ClearPresenceAsync();
        await _ioLock.WaitAsync();
        try { ClosePipeLocked(); }
        finally { _ioLock.Release(); }
    }

    private static async Task WriteFrameAsync(Stream s, uint opcode, string json)
    {
        byte[] body = Encoding.UTF8.GetBytes(json);
        byte[] header = new byte[8];
        BinaryPrimitives.WriteUInt32LittleEndian(header.AsSpan(0, 4), opcode);
        BinaryPrimitives.WriteUInt32LittleEndian(header.AsSpan(4, 4), (uint)body.Length);
        await s.WriteAsync(header);
        await s.WriteAsync(body);
        await s.FlushAsync();
    }

    private static string Fit(string text) =>
        text.Length > 128 ? text[..128] : text.PadRight(2);

    private static async Task<(uint Opcode, string Json)> ReadFrameAsync(Stream s, CancellationToken ct)
    {
        byte[] header = new byte[8];
        await s.ReadExactlyAsync(header, ct);
        uint opcode = BinaryPrimitives.ReadUInt32LittleEndian(header.AsSpan(0, 4));
        int len = (int)BinaryPrimitives.ReadUInt32LittleEndian(header.AsSpan(4, 4));
        if (len < 0 || len > 65536) throw new InvalidDataException("Bad Discord frame");
        byte[] body = new byte[len];
        await s.ReadExactlyAsync(body, ct);
        return (opcode, Encoding.UTF8.GetString(body));
    }

    // Discord answers every command. Unread replies would eventually block the pipe.
    private async Task ReadLoopAsync(NamedPipeClientStream pipe)
    {
        try
        {
            while (!_shutdownCts.IsCancellationRequested)
            {
                var (opcode, json) = await ReadFrameAsync(pipe, _shutdownCts.Token);
                if (opcode == 2) { Program.LogStartup($"Discord RPC closed: {json}"); break; }
                if (opcode == 3)
                {
                    await _ioLock.WaitAsync();
                    try { await WriteFrameAsync(pipe, 4, json); }
                    finally { _ioLock.Release(); }
                }
                else if (json.Contains("\"evt\":\"ERROR\""))
                {
                    Program.LogStartup($"Discord RPC error: {json}");
                    Program.LogStartup($"Discord RPC rejected payload: {_lastSent}");
                    int prev = Volatile.Read(ref _fallbackLevel);
                    if (prev < 2)
                    {
                        // First drop assets/buttons (preserving progress bar timestamps), then drop timestamps only if still rejected.
                        Interlocked.CompareExchange(ref _fallbackLevel, prev + 1, prev);
                        _ = Task.Run(() => UpdatePresenceAsync(NowPlayingManager.Shared.CurrentState, force: true));
                    }
                }
            }
        }
        catch
        {
            // Pipe closed; the reconnect loop retries.
        }

        await _ioLock.WaitAsync();
        try { if (ReferenceEquals(_pipe, pipe)) ClosePipeLocked(); }
        finally { _ioLock.Release(); }
    }

    private void ClosePipeLocked()
    {
        _isConnected = false;
        _lastSentTrackKey = "";
        _lastSentFlags = "";
        _lastSentEndMs = 0;
        Interlocked.Exchange(ref _lastSentAtMs, 0);
        try { _pipe?.Dispose(); } catch { }
        _pipe = null;
    }

    public void Dispose()
    {
        _shutdownCts.Cancel();
        ClosePipeLocked();
    }
}
