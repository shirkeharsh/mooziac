using System.Buffers.Binary;
using System.IO;
using System.Net.Security;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;

namespace Mooziac.Services.Cast;

public sealed record CastDeviceInfo(string Name, string Host, int Port = 8009);

/// <summary>
/// Clean-room Cast V2 LAN client for Windows.
/// Connects over TLS port 8009 to any Chromecast device on local Wi-Fi and launches
/// the Default Media Receiver (CC1AD845).
/// </summary>
public sealed class MooziacCastClient
{
    private static readonly Lazy<MooziacCastClient> Lazy = new(() => new MooziacCastClient());
    public static MooziacCastClient Shared => Lazy.Value;

    private const string DefaultReceiver = "CC1AD845";
    private const string NsConn = "urn:x-cast:com.google.cast.tp.connection";
    private const string NsHeartbeat = "urn:x-cast:com.google.cast.tp.heartbeat";
    private const string NsReceiver = "urn:x-cast:com.google.cast.receiver";
    private const string NsMedia = "urn:x-cast:com.google.cast.media";

    public bool IsConnected { get; private set; }
    public bool IsPlaying { get; private set; }
    public string StatusText { get; private set; } = "Idle";
    public CastDeviceInfo? ConnectedDevice { get; private set; }
    public event Action? StateChanged;

    private TcpClient? _tcp;
    private SslStream? _ssl;
    private CancellationTokenSource? _cts;
    private readonly SemaphoreSlim _writeLock = new(1, 1);
    private string? _transportId;
    private int? _mediaSessionId;
    private int _reqId = 1;
    private Action? _pendingLoad;

    private MooziacCastClient() { }

    public async Task CastAsync(CastDeviceInfo device, string mediaUrl, string mimeType, string title, string artist, string artworkUrl)
    {
        if (IsConnected && ConnectedDevice?.Host == device.Host && _transportId is not null)
        {
            await SendLoadAsync(mediaUrl, mimeType, title, artist, artworkUrl);
            return;
        }

        Disconnect();
        StatusText = $"Connecting to {device.Name}...";
        Notify();

        try
        {
            var tcp = new TcpClient();
            await tcp.ConnectAsync(device.Host, device.Port);
            var ssl = new SslStream(tcp.GetStream(), false, (_, _, _, _) => true);
            await ssl.AuthenticateAsClientAsync(device.Host);

            _tcp = tcp;
            _ssl = ssl;
            _cts = new CancellationTokenSource();
            IsConnected = true;
            ConnectedDevice = device;
            StatusText = "Launching receiver...";
            Notify();

            _pendingLoad = () => _ = SendLoadAsync(mediaUrl, mimeType, title, artist, artworkUrl);
            await SendMessageAsync("sender-0", "receiver-0", NsConn, new { type = "CONNECT" });
            await SendMessageAsync("sender-0", "receiver-0", NsReceiver, new { type = "LAUNCH", appId = DefaultReceiver, requestId = _reqId++ });

            var token = _cts.Token;
            _ = Task.Run(() => ReadLoopAsync(ssl, token), token);
            _ = Task.Run(() => HeartbeatLoopAsync(token), token);
        }
        catch (Exception ex)
        {
            Disconnect();
            StatusText = $"Failed: {ex.Message}";
            Notify();
        }
    }

    public async Task TogglePlayPauseAsync()
    {
        if (_transportId is null || _mediaSessionId is null) return;
        await SendMessageAsync("sender-0", _transportId, NsMedia, new
        {
            type = IsPlaying ? "PAUSE" : "PLAY",
            mediaSessionId = _mediaSessionId.Value,
            requestId = _reqId++
        });
    }

    public void Disconnect()
    {
        try { _cts?.Cancel(); } catch { }
        _cts = null;
        try { _ssl?.Dispose(); } catch { }
        _ssl = null;
        try { _tcp?.Dispose(); } catch { }
        _tcp = null;
        IsConnected = false;
        IsPlaying = false;
        ConnectedDevice = null;
        _transportId = null;
        _mediaSessionId = null;
        _pendingLoad = null;
        StatusText = "Idle";
        Notify();
    }

    private async Task SendLoadAsync(string mediaUrl, string mimeType, string title, string artist, string artworkUrl)
    {
        if (_transportId is null) return;
        var metadata = new Dictionary<string, object>
        {
            ["metadataType"] = 3,
            ["title"] = title,
            ["artist"] = artist
        };
        if (artworkUrl.StartsWith("http", StringComparison.OrdinalIgnoreCase))
            metadata["images"] = new[] { new { url = artworkUrl } };

        await SendMessageAsync("sender-0", _transportId, NsMedia, new
        {
            type = "LOAD",
            autoplay = true,
            requestId = _reqId++,
            media = new
            {
                contentId = mediaUrl,
                contentType = mimeType,
                streamType = "BUFFERED",
                metadata
            }
        });
    }

    private async Task HeartbeatLoopAsync(CancellationToken ct)
    {
        try
        {
            while (!ct.IsCancellationRequested)
            {
                await Task.Delay(5000, ct);
                await SendMessageAsync("sender-0", "receiver-0", NsHeartbeat, new { type = "PING" });
            }
        }
        catch { }
    }

    private async Task ReadLoopAsync(SslStream ssl, CancellationToken ct)
    {
        try
        {
            var lenBuf = new byte[4];
            while (!ct.IsCancellationRequested)
            {
                if (!await ReadExactAsync(ssl, lenBuf, 4, ct)) break;
                int len = BinaryPrimitives.ReadInt32BigEndian(lenBuf);
                if (len <= 0 || len > 1_048_576) break;
                var frame = new byte[len];
                if (!await ReadExactAsync(ssl, frame, len, ct)) break;

                if (DecodeCastPayload(frame) is not (string ns, string json)) continue;
                using var doc = JsonDocument.Parse(json);
                var root = doc.RootElement;
                string type = root.TryGetProperty("type", out var tp) ? tp.GetString() ?? "" : "";

                if (ns == NsHeartbeat && type == "PING")
                {
                    await SendMessageAsync("sender-0", "receiver-0", NsHeartbeat, new { type = "PONG" });
                }
                else if (ns == NsReceiver && type == "RECEIVER_STATUS" &&
                         root.TryGetProperty("status", out var statusObj) &&
                         statusObj.TryGetProperty("applications", out var apps) &&
                         apps.GetArrayLength() > 0)
                {
                    var app = apps[0];
                    if (app.TryGetProperty("appId", out var aid) && aid.GetString() == DefaultReceiver &&
                        app.TryGetProperty("transportId", out var tidEl))
                    {
                        string tid = tidEl.GetString() ?? "";
                        if (!string.IsNullOrEmpty(tid) && tid != _transportId)
                        {
                            _transportId = tid;
                            await SendMessageAsync("sender-0", tid, NsConn, new { type = "CONNECT" });
                            var load = _pendingLoad;
                            _pendingLoad = null;
                            load?.Invoke();
                        }
                    }
                }
                else if (ns == NsMedia && type == "MEDIA_STATUS" &&
                         root.TryGetProperty("status", out var arr) && arr.GetArrayLength() > 0)
                {
                    var st = arr[0];
                    if (st.TryGetProperty("mediaSessionId", out var msId))
                        _mediaSessionId = msId.GetInt32();
                    string ps = st.TryGetProperty("playerState", out var psEl) ? psEl.GetString() ?? "" : "";
                    IsPlaying = ps is "PLAYING" or "BUFFERING";
                    StatusText = string.IsNullOrEmpty(ps) ? "Connected" : ps;
                    Notify();
                }
            }
        }
        catch { }
        finally { Disconnect(); }
    }

    private static async Task<bool> ReadExactAsync(Stream s, byte[] buf, int count, CancellationToken ct)
    {
        int read = 0;
        while (read < count)
        {
            int n = await s.ReadAsync(buf.AsMemory(read, count - read), ct);
            if (n <= 0) return false;
            read += n;
        }
        return true;
    }

    private async Task SendMessageAsync(string src, string dst, string ns, object payloadObj)
    {
        var ssl = _ssl;
        if (ssl is null) return;
        string json = JsonSerializer.Serialize(payloadObj);
        byte[] pb = EncodeCastMessage(src, dst, ns, json);
        var frame = new byte[4 + pb.Length];
        BinaryPrimitives.WriteInt32BigEndian(frame.AsSpan(0, 4), pb.Length);
        Buffer.BlockCopy(pb, 0, frame, 4, pb.Length);
        await _writeLock.WaitAsync();
        try
        {
            await ssl.WriteAsync(frame);
            await ssl.FlushAsync();
        }
        catch { }
        finally { _writeLock.Release(); }
    }

    private static byte[] EncodeCastMessage(string src, string dst, string ns, string payload)
    {
        using var ms = new MemoryStream();
        void Varint(int v)
        {
            uint x = (uint)v;
            while (x >= 0x80) { ms.WriteByte((byte)((x & 0x7F) | 0x80)); x >>= 7; }
            ms.WriteByte((byte)x);
        }
        void Str(int field, string s)
        {
            byte[] b = Encoding.UTF8.GetBytes(s);
            Varint((field << 3) | 2);
            Varint(b.Length);
            ms.Write(b, 0, b.Length);
        }
        Varint(1 << 3); Varint(0);
        Str(2, src); Str(3, dst); Str(4, ns);
        Varint(5 << 3); Varint(0);
        Str(6, payload);
        return ms.ToArray();
    }

    private static (string Ns, string Payload)? DecodeCastPayload(byte[] bytes)
    {
        int i = 0;
        string ns = "", payload = "";
        int ReadVarint()
        {
            int res = 0, shift = 0;
            while (i < bytes.Length)
            {
                int b = bytes[i++];
                res |= (b & 0x7F) << shift;
                if ((b & 0x80) == 0) break;
                shift += 7;
            }
            return res;
        }
        while (i < bytes.Length)
        {
            int tag = ReadVarint();
            int field = tag >> 3;
            int wire = tag & 7;
            if (wire == 0) { ReadVarint(); }
            else if (wire == 2)
            {
                int len = ReadVarint();
                if (i + len > bytes.Length) return null;
                string str = Encoding.UTF8.GetString(bytes, i, len);
                i += len;
                if (field == 4) ns = str;
                else if (field == 6) payload = str;
            }
            else return null;
        }
        return !string.IsNullOrEmpty(ns) && !string.IsNullOrEmpty(payload) ? (ns, payload) : null;
    }

    private void Notify() => StateChanged?.Invoke();
}
