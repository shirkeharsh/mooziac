using System.Buffers.Binary;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Mooziac.Core.Services.Bridge;
using Mooziac.Core.Settings;
using Mooziac.Services.Audio;
using Mooziac.Services.Bridge;
using Mooziac.Services.Playback;

namespace Mooziac.Services.Connect;

/// <summary>
/// Clean-room Mooziac Connect LAN server for Windows.
/// - Broadcasts discovery beacon on UDP 47829 every 2s when enabled.
/// - Listens on TCP 47828 for length-prefixed AES-256-GCM frames (key = SHA-256("mooziac-connect-v1:" + pin)).
/// - Pushes live playback state and executes remote controls from paired Android devices.
/// </summary>
public sealed class MooziacConnectServer
{
    public const int ControlPort = 47828;
    public const int DiscoveryPort = 47829;
    private const int NonceSize = 12;
    private const int TagSize = 16;

    private static readonly Lazy<MooziacConnectServer> LazyInstance = new(() => new MooziacConnectServer());
    public static MooziacConnectServer Shared => LazyInstance.Value;

    private readonly object _lock = new();
    private readonly List<TcpClient> _clients = [];
    private readonly SemaphoreSlim _writeLock = new(1, 1);
    private TcpListener? _listener;
    private UdpClient? _beacon;
    private CancellationTokenSource? _cts;
    /// A handoff whose seek is still waiting for the new video to load (UI thread only).
    private static (string VideoId, double PositionSec, bool ShouldPlay)? _pendingTransfer;

    public bool IsRunning { get; private set; }
    public string Pin { get; private set; } = GeneratePin();
    public string DeviceName { get; } = Environment.MachineName;
    public int ConnectedCount { get { lock (_lock) return _clients.Count; } }
    public event Action? StatusChanged;

    public static string GeneratePin() => RandomNumberGenerator.GetInt32(100000, 1000000).ToString();

    public void RegeneratePin()
    {
        Pin = GeneratePin();
        DisconnectAllClients();
        StatusChanged?.Invoke();
    }

    public string GetLocalIp()
    {
        try
        {
            using var s = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, 0);
            s.Connect("8.8.8.8", 65530);
            if (s.LocalEndPoint is IPEndPoint ep) return ep.Address.ToString();
        }
        catch { }
        return "127.0.0.1";
    }

    public void SetEnabled(bool enabled)
    {
        if (enabled) Start();
        else Stop();
    }

    public void Start()
    {
        if (IsRunning) return;
        try
        {
            _cts = new CancellationTokenSource();
            _listener = new TcpListener(IPAddress.Any, ControlPort);
            _listener.Server.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
            _listener.Start();
            _beacon = new UdpClient();
            _beacon.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
            _beacon.EnableBroadcast = true;
            IsRunning = true;
            Program.LogStartup($"MooziacConnectServer started on {GetLocalIp()}:{ControlPort} (UDP beacon {DiscoveryPort}, ZeroPIN={SettingsService.Shared.Read(d => d.ConnectZeroPinLan)})");
            _ = AcceptLoopAsync(_cts.Token);
            _ = BeaconLoopAsync(_cts.Token);
            _ = BroadcastStateLoopAsync(_cts.Token);
            StatusChanged?.Invoke();
        }
        catch (Exception ex)
        {
            Program.LogStartup($"MooziacConnectServer.Start failed: {ex.Message}");
            Stop();
        }
    }

    public void Stop()
    {
        IsRunning = false;
        try { _cts?.Cancel(); } catch { }
        try { _listener?.Stop(); } catch { }
        try { _beacon?.Close(); } catch { }
        _listener = null;
        _beacon = null;
        DisconnectAllClients();
        StatusChanged?.Invoke();
    }

    public void DisconnectAllClients()
    {
        lock (_lock)
        {
            foreach (var c in _clients) { try { c.Close(); } catch { } }
            _clients.Clear();
        }
    }

    private byte[] DeriveKey() =>
        SHA256.HashData(Encoding.UTF8.GetBytes($"mooziac-connect-v1:{Pin}"));

    private byte[] EncryptFrame(string json)
    {
        byte[] key = DeriveKey();
        byte[] plaintext = Encoding.UTF8.GetBytes(json);
        byte[] nonce = RandomNumberGenerator.GetBytes(NonceSize);
        byte[] cipher = new byte[plaintext.Length];
        byte[] tag = new byte[TagSize];

        using var gcm = new AesGcm(key, TagSize);
        gcm.Encrypt(nonce, plaintext, cipher, tag);

        byte[] frame = new byte[4 + NonceSize + cipher.Length + TagSize];
        BinaryPrimitives.WriteUInt32BigEndian(frame.AsSpan(0, 4), (uint)(NonceSize + cipher.Length + TagSize));
        nonce.CopyTo(frame, 4);
        cipher.CopyTo(frame, 4 + NonceSize);
        tag.CopyTo(frame, 4 + NonceSize + cipher.Length);
        return frame;
    }

    private string? DecryptPayload(byte[] payload)
    {
        if (payload.Length < NonceSize + TagSize) return null;
        byte[] key = DeriveKey();
        int cipherLen = payload.Length - NonceSize - TagSize;
        byte[] plain = new byte[cipherLen];
        try
        {
            using var gcm = new AesGcm(key, TagSize);
            gcm.Decrypt(
                payload.AsSpan(0, NonceSize),
                payload.AsSpan(NonceSize, cipherLen),
                payload.AsSpan(NonceSize + cipherLen, TagSize),
                plain);
            return Encoding.UTF8.GetString(plain);
        }
        catch (CryptographicException)
        {
            return null;
        }
    }

    private async Task AcceptLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested && _listener is not null)
        {
            try
            {
                var client = await _listener.AcceptTcpClientAsync(ct).ConfigureAwait(false);
                _ = HandleClientAsync(client, ct);
            }
            catch { break; }
        }
    }

    private async Task HandleClientAsync(TcpClient client, CancellationToken ct)
    {
        bool authenticated = false;
        try
        {
            using var stream = client.GetStream();
            byte[] lenBuf = new byte[4];
            while (!ct.IsCancellationRequested)
            {
                if (!await ReadExactAsync(stream, lenBuf, ct).ConfigureAwait(false)) break;
                uint frameLen = BinaryPrimitives.ReadUInt32BigEndian(lenBuf);
                if (frameLen < NonceSize + TagSize || frameLen > 65536) break;

                byte[] payload = new byte[frameLen];
                if (!await ReadExactAsync(stream, payload, ct).ConfigureAwait(false)) break;

                string? json = DecryptPayload(payload);
                if (json is null) break; // Wrong PIN / tampered frame

                if (!authenticated)
                {
                    authenticated = true;
                    lock (_lock) _clients.Add(client);
                    Program.LogStartup($"MooziacConnectServer client authenticated: {client.Client.RemoteEndPoint}");
                    StatusChanged?.Invoke();
                    await SendStateToAsync(stream, ct).ConfigureAwait(false);
                }

                HandleCommand(json);
            }
        }
        catch { }
        finally
        {
            if (authenticated)
            {
                lock (_lock) _clients.Remove(client);
                StatusChanged?.Invoke();
            }
            try { client.Close(); } catch { }
        }
    }

    private static async Task<bool> ReadExactAsync(NetworkStream stream, byte[] buffer, CancellationToken ct)
    {
        int offset = 0;
        while (offset < buffer.Length)
        {
            int read = await stream.ReadAsync(buffer.AsMemory(offset), ct).ConfigureAwait(false);
            if (read <= 0) return false;
            offset += read;
        }
        return true;
    }

    private static void HandleCommand(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            string action = root.TryGetProperty("action", out var a) ? a.GetString() ?? "" : "";
            double? numericValue = root.TryGetProperty("value", out var v) && v.TryGetDouble(out double d) ? d : null;
            string vid = root.TryGetProperty("videoId", out var vp) ? vp.GetString() ?? "" : "";
            string title = root.TryGetProperty("title", out var tp) ? tp.GetString() ?? "" : "";
            string artist = root.TryGetProperty("artist", out var ap) ? ap.GetString() ?? "" : "";
            string artworkUrl = root.TryGetProperty("artworkUrl", out var awp) ? awp.GetString() ?? "" : "";
            bool hasIsPlaying = root.TryGetProperty("isPlaying", out var ipp) && (ipp.ValueKind == JsonValueKind.True || ipp.ValueKind == JsonValueKind.False);
            bool isPlayingArg = hasIsPlaying ? ipp.GetBoolean() : true;
            double? posMsArg = root.TryGetProperty("positionMs", out var pmp) && pmp.TryGetDouble(out double pmd) ? pmd : null;
            double? volArg = root.TryGetProperty("volume", out var volp) && volp.TryGetDouble(out double vold) ? vold : null;
            string sourceKey = root.TryGetProperty("source", out var sp) ? sp.GetString() ?? "" : "";

            // Always marshal onto the WinUI UI thread so CoreWebView2, SMTC, and UI observers never hit RPC_E_WRONG_THREAD.
            NowPlayingManager.Shared.Enqueue(() =>
            {
                var np = NowPlayingManager.Shared;
                switch (action)
                {
                    case "play":
                        if (_pendingTransfer is { } ptPlay)
                            _pendingTransfer = (ptPlay.VideoId, ptPlay.PositionSec, true);
                        if (!np.CurrentState.IsPlaying) np.Play();
                        break;
                    case "pause":
                        if (_pendingTransfer is { } ptPause)
                            _pendingTransfer = (ptPause.VideoId, ptPause.PositionSec, false);
                        if (np.CurrentState.IsPlaying) np.Pause();
                        break;
                    case "toggle":
                        np.TogglePlayPause();
                        break;
                    case "next":
                        np.NextTrack();
                        break;
                    case "prev":
                        np.PreviousTrack();
                        break;
                    case "seek":
                        _pendingTransfer = null;
                        if (numericValue is double sec)
                            np.Seek(Math.Max(0, sec));
                        break;
                    case "volume":
                        if (numericValue is double vol)
                            AppVolumeManager.Shared.SetEffectiveVolume((float)Math.Clamp(vol, 0.0, 1.0));
                        break;
                    case "play_video":
                        if (!string.IsNullOrEmpty(vid))
                            _ = np.PlayOnlineVideoIdAsync(vid, title, artist, artworkUrl, autoplay: true);
                        break;
                    case "transfer_playback":
                        if (!string.IsNullOrEmpty(vid))
                        {
                            double posSec = (posMsArg ?? 0.0) / 1000.0;
                            if (volArg is double tVol)
                                AppVolumeManager.Shared.SetEffectiveVolume((float)Math.Clamp(tVol, 0.0, 1.0));
                            _ = np.PlayOnlineVideoIdAsync(vid, title, artist, artworkUrl, autoplay: isPlayingArg);
                            if (posSec > 0.5)
                            {
                                _pendingTransfer = (vid, posSec, isPlayingArg);
                                SeekWhenLoaded(vid, 0);
                            }
                            else
                            {
                                _pendingTransfer = null;
                            }
                        }
                        break;
                    case "switch_source":
                        if (!string.IsNullOrEmpty(sourceKey))
                            _ = BridgePlayerEngine.Shared.SwitchStreamSourceAsync(sourceKey);
                        break;
                }
            });
        }
        catch { }
    }

    /// <summary>Seeks once the transferred video is really loaded instead of after a fixed delay.</summary>
    private static void SeekWhenLoaded(string videoId, int attempt)
    {
        _ = Task.Run(async () =>
        {
            await Task.Delay(300).ConfigureAwait(false);
            NowPlayingManager.Shared.Enqueue(() =>
            {
                if (_pendingTransfer is not { } pending || pending.VideoId != videoId)
                    return;

                var np = NowPlayingManager.Shared;
                var st = np.CurrentState;
                if (st.VideoId != videoId)
                {
                    _pendingTransfer = null;
                    return;
                }

                bool loaded = attempt >= 3 && st.Duration > pending.PositionSec && (st.IsPlaying || !pending.ShouldPlay);
                if (loaded || attempt >= 25)
                {
                    np.Seek(pending.PositionSec);
                    if (!pending.ShouldPlay)
                        np.Pause();
                    _pendingTransfer = null;
                }
                else
                {
                    SeekWhenLoaded(videoId, attempt + 1);
                }
            });
        });
    }

    private async Task BeaconLoopAsync(CancellationToken ct)
    {
        var globalBroadcastEp = new IPEndPoint(IPAddress.Broadcast, DiscoveryPort);
        while (!ct.IsCancellationRequested && _beacon is not null)
        {
            try
            {
                bool advertisePin = SettingsService.Shared.Read(d => d.ConnectZeroPinLan);
                string beaconJson = JsonSerializer.Serialize(new
                {
                    app = "mooziac-connect",
                    v = 1,
                    name = DeviceName,
                    os = "Windows",
                    port = ControlPort,
                    pin = advertisePin ? Pin : ""
                });
                byte[] bytes = Encoding.UTF8.GetBytes(beaconJson);
                try { await _beacon.SendAsync(bytes, bytes.Length, globalBroadcastEp).ConfigureAwait(false); } catch { }

                // Also send subnet-directed broadcasts on every active IPv4 interface
                // (fixes laptops with WSL/Hyper-V/VPN virtual adapters dropping 255.255.255.255).
                foreach (var targetIp in GetDirectedBroadcastAddresses())
                {
                    try
                    {
                        await _beacon.SendAsync(bytes, bytes.Length, new IPEndPoint(targetIp, DiscoveryPort)).ConfigureAwait(false);
                    }
                    catch { }
                }
            }
            catch { }
            try { await Task.Delay(2000, ct).ConfigureAwait(false); } catch { break; }
        }
    }

    private static List<IPAddress> GetDirectedBroadcastAddresses()
    {
        var list = new List<IPAddress>();
        try
        {
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType is NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel) continue;
                foreach (var ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    var ipBytes = ua.Address.GetAddressBytes();
                    var maskBytes = ua.IPv4Mask?.GetAddressBytes();
                    if (maskBytes is null || maskBytes.Length != 4) continue;
                    byte[] bcast = new byte[4];
                    for (int i = 0; i < 4; i++) bcast[i] = (byte)(ipBytes[i] | ~maskBytes[i]);
                    var addr = new IPAddress(bcast);
                    if (!list.Contains(addr)) list.Add(addr);
                }
            }
        }
        catch { }
        return list;
    }

    private async Task BroadcastStateLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            TcpClient[] snapshot;
            lock (_lock) snapshot = [.. _clients];
            if (snapshot.Length > 0)
            {
                byte[] frame = EncryptFrame(BuildStateJson());
                await _writeLock.WaitAsync(ct).ConfigureAwait(false);
                try
                {
                    foreach (var c in snapshot)
                    {
                        try
                        {
                            if (c.Connected)
                                await c.GetStream().WriteAsync(frame, ct).ConfigureAwait(false);
                        }
                        catch { }
                    }
                }
                finally
                {
                    _writeLock.Release();
                }
            }
            try { await Task.Delay(1000, ct).ConfigureAwait(false); } catch { break; }
        }
    }

    private async Task SendStateToAsync(NetworkStream stream, CancellationToken ct)
    {
        byte[] frame = EncryptFrame(BuildStateJson());
        await _writeLock.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            await stream.WriteAsync(frame, ct).ConfigureAwait(false);
        }
        finally
        {
            _writeLock.Release();
        }
    }

    private string BuildStateJson()
    {
        var st = NowPlayingManager.Shared.CurrentState;
        float vol = 1.0f;
        try { vol = Math.Clamp(AppVolumeManager.Shared.GetEffectiveVolume(), 0.0f, 1.0f); } catch { }
        bool isPlaying = st.IsPlaying;
        long posMs = (long)Math.Max(0, st.CurrentTime * 1000);
        long durMs = (long)Math.Max(0, st.Duration * 1000);
        // While loading a handoff, report the target instead of 0 or the previous song's timing (matches macOS).
        if (_pendingTransfer is { } pending && pending.VideoId == st.VideoId)
        {
            posMs = (long)Math.Max(0, pending.PositionSec * 1000);
            durMs = 0;
            isPlaying = pending.ShouldPlay;
        }
        var activeStream = BridgePlayerEngine.Shared.ActiveStream;
        bool addonsEnabled = AddonStreamProvider.Shared.IsEnabled;
        var enabledAddons = addonsEnabled
            ? AddonStreamProvider.Shared.Addons
                .Where(a => a.Enabled)
                .Select(a => new { id = a.Id, name = a.Name })
                .ToArray()
            : [];
        int effKbps = activeStream is not null
            ? (int)Math.Round(activeStream.ActualKbps > 0 ? activeStream.ActualKbps : activeStream.BitrateKbps)
            : 0;
        return JsonSerializer.Serialize(new
        {
            type = "state",
            name = DeviceName,
            os = "Windows",
            title = st.Title ?? "",
            artist = st.Artist ?? "",
            artworkUrl = st.ArtworkUrl ?? "",
            videoId = st.VideoId ?? "",
            isPlaying,
            positionMs = posMs,
            durationMs = durMs,
            volume = Math.Round(vol, 3),
            addons = enabledAddons,
            addonsEnabled,
            jioSaavnEnabled = StreamBridgeResolver.Shared.IsJioSaavnEnabled,
            routingMode = StreamBridgeResolver.Shared.RoutingMode.ToStorageString(),
            activeSource = activeStream?.ActiveSourceDisplayName ?? "",
            activeSourceBadge = activeStream?.Provider.Badge() ?? "",
            activeAddonId = activeStream?.Provider == StreamProviderKind.Addon ? (activeStream.AddonId ?? "") : "",
            sampleRateHz = activeStream?.SampleRateHz ?? 0,
            bitDepth = activeStream?.BitDepth ?? 0,
            bitrateKbps = effKbps,
            mimeType = activeStream?.MimeType ?? "",
            isLossless = activeStream?.IsLossless ?? false,
            qualityLabel = activeStream?.QualityTier ?? ""
        });
    }
}
