using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using Mooziac.Core.Services.Bridge;

namespace Mooziac.Services.Audio;

/// <summary>
/// Native libmpv audio engine ported directly from LastWave-Desktop (playback_service.rs).
/// Supports FLAC 24-bit/192kHz, Opus/WebM, AAC/M4A, ALAC, MP3, OGG, HLS, HTTP auto-reconnect,
/// disk demuxer buffering, live ffmpeg lavfi EQ filters, and clean WASAPI output.
/// Gracefully reports IsAvailable = false if libmpv-2.dll is not present (NAudio fallback).
/// </summary>
public sealed class MpvAudioEngine : IDisposable
{
    public static MpvAudioEngine Shared { get; } = new();

    private const int MpvEventNone = 0;
    private const int MpvEventShutdown = 1;
    private const int MpvEventLogMessage = 2;
    private const int MpvEventEndFile = 7;
    private const int MpvEndFileReasonEof = 0;
    private const int MpvEndFileReasonError = 4;

    [StructLayout(LayoutKind.Sequential)]
    private struct RawMpvEventLogMessage
    {
        public IntPtr Prefix;
        public IntPtr Level;
        public IntPtr Text;
        public int LogLevel;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RawMpvEvent
    {
        public int EventId;
        public int Error;
        public ulong ReplyUserdata;
        public IntPtr Data;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RawMpvEventEndFile
    {
        public int Reason;
        public int Error;
        public long PlaylistEntryId;
        public long PlaylistInsertId;
        public int PlaylistInsertNumEntries;
    }

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate IntPtr FnMpvCreate();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int FnMpvInitialize(IntPtr ctx);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void FnMpvTerminateDestroy(IntPtr ctx);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int FnMpvSetPropertyString(IntPtr ctx, IntPtr name, IntPtr value);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate IntPtr FnMpvGetPropertyString(IntPtr ctx, IntPtr name);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void FnMpvFree(IntPtr ptr);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int FnMpvCommand(IntPtr ctx, IntPtr[] args);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate IntPtr FnMpvWaitEvent(IntPtr ctx, double timeout);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void FnMpvWakeup(IntPtr ctx);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int FnMpvRequestLogMessages(IntPtr ctx, IntPtr minLevel);

    private readonly object _lock = new();
    private IntPtr _libHandle;
    private IntPtr _ctx;
    private Thread? _eventThread;
    private volatile bool _running;
    private bool _initAttempted;
    private int _downloadStarted;
    private int _loadGen;
    private long _cachedPosBits = BitConverter.DoubleToInt64Bits(0.0);
    private long _cachedDurBits = BitConverter.DoubleToInt64Bits(0.0);
    private double _lastPosPollSec;
    private int _pollInFlight;
    public int AudioSampleRateHz { get; private set; }
    public int AudioChannels { get; private set; }
    public int AudioBitrateKbps { get; private set; }
    public string AudioCodecName { get; private set; } = "";
    private readonly global::System.Threading.Channels.Channel<Action> _cmdChannel =
        global::System.Threading.Channels.Channel.CreateUnbounded<Action>(new() { SingleReader = true, SingleWriter = false });
    private Thread? _cmdThread;

    private FnMpvCreate? _mpvCreate;
    private FnMpvInitialize? _mpvInitialize;
    private FnMpvTerminateDestroy? _mpvTerminateDestroy;
    private FnMpvSetPropertyString? _mpvSetProp;
    private FnMpvGetPropertyString? _mpvGetProp;
    private FnMpvFree? _mpvFree;
    private FnMpvCommand? _mpvCommand;
    private FnMpvWaitEvent? _mpvWaitEvent;
    private FnMpvWakeup? _mpvWakeup;
    private FnMpvRequestLogMessages? _mpvRequestLogMessages;

    public bool IsAvailable { get; private set; }
    public string LoadedFrom { get; private set; } = "";

    public event Action<int>? TrackEnded;
    public event Action<int, int>? PlaybackError;

    private MpvAudioEngine() { }

    public bool EnsureInitialized()
    {
        lock (_lock)
        {
            if (IsAvailable && _ctx != IntPtr.Zero) return true;
            if (_initAttempted) return false;
            _initAttempted = true;

            if (!TryLoadLibrary(out _libHandle, out string loadedPath))
            {
                _initAttempted = false; // allow retry once background bootstrap finishes
                BridgeIssueLogger.Shared.Info("MPV", "libmpv-2.dll not found — starting one-time background download (falling back to NAudio temporarily)");
                StartBackgroundDownloadIfMissing();
                return false;
            }

            try
            {
                _mpvCreate = GetFn<FnMpvCreate>("mpv_create");
                _mpvInitialize = GetFn<FnMpvInitialize>("mpv_initialize");
                _mpvTerminateDestroy = GetFn<FnMpvTerminateDestroy>("mpv_terminate_destroy");
                _mpvSetProp = GetFn<FnMpvSetPropertyString>("mpv_set_property_string");
                _mpvGetProp = GetFn<FnMpvGetPropertyString>("mpv_get_property_string");
                _mpvFree = GetFn<FnMpvFree>("mpv_free");
                _mpvCommand = GetFn<FnMpvCommand>("mpv_command");
                _mpvWaitEvent = GetFn<FnMpvWaitEvent>("mpv_wait_event");
                _mpvWakeup = GetFn<FnMpvWakeup>("mpv_wakeup");
                _mpvRequestLogMessages = GetFn<FnMpvRequestLogMessages>("mpv_request_log_messages");

                _ctx = _mpvCreate();
                if (_ctx == IntPtr.Zero)
                {
                    BridgeIssueLogger.Shared.Error("MPV", "mpv_create returned null");
                    return false;
                }

                // Exact LastWave-Desktop audio deck options (playback_service.rs:523-565)
                SetPropUnsafe("vid", "no");
                SetPropUnsafe("vo", "null");
                SetPropUnsafe("title", "Mooziac");
                SetPropUnsafe("audio-display", "no");
                SetPropUnsafe("cover-art-auto", "no");
                SetPropUnsafe("osc", "no");
                SetPropUnsafe("osd-level", "0");
                SetPropUnsafe("sub-auto", "no");
                SetPropUnsafe("sid", "no");
                SetPropUnsafe("load-scripts", "no");
                SetPropUnsafe("ytdl", "no");
                SetPropUnsafe("config", "no");
                SetPropUnsafe("save-position-on-quit", "no");
                SetPropUnsafe("terminal", "no");
                SetPropUnsafe("input-default-bindings", "no");
                SetPropUnsafe("input-vo-keyboard", "no");

                SetPropUnsafe("gapless-audio", "yes");
                SetPropUnsafe("cache", "yes");
                SetPropUnsafe("cache-on-disk", "yes");
                string cacheDir = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "Mooziac", "mpv-cache");
                try { Directory.CreateDirectory(cacheDir); } catch { }
                SetPropUnsafe("cache-dir", cacheDir);
                SetPropUnsafe("demuxer-max-bytes", "64MiB");
                SetPropUnsafe("demuxer-max-back-bytes", "16MiB");
                SetPropUnsafe("demuxer-donate-buffer", "no");
                SetPropUnsafe("cache-secs", "10");
                SetPropUnsafe("demuxer-readahead-secs", "8");
                SetPropUnsafe("cache-pause-wait", "1");
                SetPropUnsafe("ad-lavc-threads", "1");
                SetPropUnsafe("audio-buffer", "0.35");
                SetPropUnsafe("stream-lavf-o", "timeout=15000000,reconnect=1,reconnect_streamed=1,reconnect_delay_max=5");
                SetPropUnsafe("ao", "wasapi,winmm");
                SetPropUnsafe("audio-device", "auto");
                SetPropUnsafe("mute", "no");
                SetPropUnsafe("keep-open", "no");

                try
                {
                    IntPtr lvl = Marshal.StringToCoTaskMemUTF8("error");
                    try { _mpvRequestLogMessages?.Invoke(_ctx, lvl); }
                    finally { Marshal.FreeCoTaskMem(lvl); }
                }
                catch { }

                int rc = _mpvInitialize(_ctx);
                if (rc < 0)
                {
                    BridgeIssueLogger.Shared.Error("MPV", $"mpv_initialize failed (rc={rc})");
                    _mpvTerminateDestroy(_ctx);
                    _ctx = IntPtr.Zero;
                    return false;
                }

                LoadedFrom = loadedPath;
                IsAvailable = true;
                _running = true;
                _cmdThread = new Thread(CommandLoop) { IsBackground = true, Name = "Mooziac-libmpv-cmd" };
                _cmdThread.Start();
                _eventThread = new Thread(EventLoop) { IsBackground = true, Name = "Mooziac-libmpv-events" };
                _eventThread.Start();
                BridgeIssueLogger.Shared.Info("MPV", $"Initialized libmpv from {loadedPath}");
                return true;
            }
            catch (Exception ex)
            {
                BridgeIssueLogger.Shared.Error("MPV", $"Init failed: {ex.GetType().Name}: {ex.Message}");
                if (_ctx != IntPtr.Zero)
                {
                    try { _mpvTerminateDestroy?.Invoke(_ctx); } catch { }
                    _ctx = IntPtr.Zero;
                }
                return false;
            }
        }
    }

    private T GetFn<T>(string name) where T : Delegate
    {
        IntPtr sym = NativeLibrary.GetExport(_libHandle, name);
        return Marshal.GetDelegateForFunctionPointer<T>(sym);
    }

    private static string CachedLibDir =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Mooziac", "lib");

    private static string CachedLibPath => Path.Combine(CachedLibDir, "libmpv-2.dll");

    private void StartBackgroundDownloadIfMissing()
    {
        if (Interlocked.CompareExchange(ref _downloadStarted, 1, 0) != 0) return;
        _ = Task.Run(async () =>
        {
            string tmpPath = CachedLibPath + ".tmp";
            string[] urls =
            [
                "https://github.com/shirkeharsh/mooziac/releases/latest/download/libmpv-2.dll",
                "https://github.com/shirkeharsh/mooziac/releases/download/v2.0.0/libmpv-2.dll"
            ];
            try
            {
                Directory.CreateDirectory(CachedLibDir);
                using var http = new HttpClient { Timeout = TimeSpan.FromMinutes(10) };
                http.DefaultRequestHeaders.UserAgent.ParseAdd("Mooziac-Windows/2.0.0");

                foreach (string url in urls)
                {
                    try
                    {
                        BridgeIssueLogger.Shared.Info("MPV", $"Downloading libmpv-2.dll from {url}");
                        using var resp = await http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
                        if (!resp.IsSuccessStatusCode)
                        {
                            BridgeIssueLogger.Shared.Warn("MPV", $"libmpv-2.dll download HTTP {(int)resp.StatusCode} from {url}");
                            continue;
                        }

                        if (File.Exists(tmpPath)) File.Delete(tmpPath);
                        await using (var remote = await resp.Content.ReadAsStreamAsync().ConfigureAwait(false))
                        await using (var fs = new FileStream(tmpPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536, useAsync: true))
                        {
                            await remote.CopyToAsync(fs).ConfigureAwait(false);
                        }

                        var fi = new FileInfo(tmpPath);
                        if (!fi.Exists || fi.Length < 50_000_000 || !HasPeHeader(tmpPath))
                        {
                            BridgeIssueLogger.Shared.Warn("MPV", $"Downloaded libmpv-2.dll invalid (size={fi.Length})");
                            try { File.Delete(tmpPath); } catch { }
                            continue;
                        }

                        File.Move(tmpPath, CachedLibPath, overwrite: true);
                        BridgeIssueLogger.Shared.Info("MPV", $"Downloaded libmpv-2.dll ({fi.Length / (1024 * 1024)} MB) to {CachedLibPath}");
                        EnsureInitialized();
                        return;
                    }
                    catch (Exception ex)
                    {
                        BridgeIssueLogger.Shared.Warn("MPV", $"libmpv-2.dll download attempt failed: {ex.GetType().Name}: {ex.Message}");
                        try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
                    }
                }
            }
            catch (Exception ex)
            {
                BridgeIssueLogger.Shared.Error("MPV", $"libmpv-2.dll bootstrap error: {ex.GetType().Name}: {ex.Message}");
            }
        });
    }

    private static bool HasPeHeader(string path)
    {
        try
        {
            Span<byte> hdr = stackalloc byte[2];
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            return fs.Read(hdr) == 2 && hdr[0] == (byte)'M' && hdr[1] == (byte)'Z';
        }
        catch { return false; }
    }

    private static bool TryLoadLibrary(out IntPtr handle, out string loadedPath)
    {
        handle = IntPtr.Zero;
        loadedPath = "";
        string[] names = ["libmpv-2.dll", "mpv-2.dll", "mpv-1.dll"];
        var roots = new List<string>();
        try { if (Path.GetDirectoryName(Environment.ProcessPath) is { } p) roots.Add(p); } catch { }
        try { roots.Add(AppContext.BaseDirectory); } catch { }
        try { roots.Add(CachedLibDir); } catch { }
        try { roots.Add(@"C:\Program Files\Mooziac"); } catch { }

        foreach (string root in roots.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            foreach (string sub in new[] { "", "libmpv", "resources\\libmpv" })
            {
                string dir = string.IsNullOrEmpty(sub) ? root : Path.Combine(root, sub);
                foreach (string name in names)
                {
                    string candidate = Path.Combine(dir, name);
                    if (File.Exists(candidate) && NativeLibrary.TryLoad(candidate, out handle))
                    {
                        loadedPath = candidate;
                        return true;
                    }
                }
            }
        }
        return false;
    }

    public int LoadFile(string pathOrUrl, bool autoplay, IReadOnlyDictionary<string, string>? headers = null)
    {
        int gen = Interlocked.Increment(ref _loadGen);
        Volatile.Write(ref _cachedPosBits, BitConverter.DoubleToInt64Bits(0.0));
        Volatile.Write(ref _cachedDurBits, BitConverter.DoubleToInt64Bits(0.0));
        string? ua = null;
        string headerFields = "";
        if (headers is not null && headers.Count > 0)
        {
            var extra = new List<string>();
            foreach (var kv in headers)
            {
                if (string.IsNullOrWhiteSpace(kv.Key) || string.IsNullOrWhiteSpace(kv.Value)) continue;
                if (kv.Key.Equals("User-Agent", StringComparison.OrdinalIgnoreCase))
                    ua = kv.Value;
                else
                    extra.Add($"{kv.Key}: {kv.Value}");
            }
            if (extra.Count > 0)
                headerFields = string.Join(",", extra);
        }
        EnqueueCommand(() =>
        {
            if (gen != Volatile.Read(ref _loadGen)) return; // superseded by newer skip
            if (!EnsureInitialized()) return;
            lock (_lock)
            {
                if (gen != Volatile.Read(ref _loadGen)) return;
                SetPropUnsafe("user-agent", !string.IsNullOrWhiteSpace(ua) ? ua : "libmpv");
                SetPropUnsafe("http-header-fields", headerFields);
                SetPropUnsafe("pause", autoplay ? "no" : "yes");
                CommandUnsafe("loadfile", pathOrUrl, "replace");
            }
        });
        return gen;
    }

    public void Play() => EnqueueCommand(() =>
    {
        lock (_lock) { if (_ctx != IntPtr.Zero) SetPropUnsafe("pause", "no"); }
    });

    public void Pause() => EnqueueCommand(() =>
    {
        lock (_lock) { if (_ctx != IntPtr.Zero) SetPropUnsafe("pause", "yes"); }
    });

    public void Stop()
    {
        Interlocked.Increment(ref _loadGen);
        Volatile.Write(ref _cachedPosBits, BitConverter.DoubleToInt64Bits(0.0));
        Volatile.Write(ref _cachedDurBits, BitConverter.DoubleToInt64Bits(0.0));
        EnqueueCommand(() =>
        {
            lock (_lock) { if (_ctx != IntPtr.Zero) CommandUnsafe("stop"); }
        });
    }

    public void Seek(double seconds)
    {
        double clamped = Math.Max(0.0, seconds);
        Volatile.Write(ref _cachedPosBits, BitConverter.DoubleToInt64Bits(clamped));
        EnqueueCommand(() =>
        {
            lock (_lock)
            {
                if (_ctx != IntPtr.Zero)
                    CommandUnsafe("seek", clamped.ToString("F3", CultureInfo.InvariantCulture), "absolute");
            }
        });
    }

    public void SetVolume(float volume01)
    {
        // libmpv applies a cubic perceptual curve ((vol/100)^3); convert linear gain so low sliders stay audible.
        float clamped = Math.Clamp(volume01, 0f, 1f);
        double pct = Math.Cbrt(clamped) * 100.0;
        EnqueueCommand(() =>
        {
            lock (_lock)
            {
                if (_ctx != IntPtr.Zero)
                    SetPropUnsafe("volume", pct.ToString("F1", CultureInfo.InvariantCulture));
            }
        });
    }

    public double GetPosition()
    {
        SchedulePositionPoll();
        return BitConverter.Int64BitsToDouble(Volatile.Read(ref _cachedPosBits));
    }

    public double GetDuration()
    {
        SchedulePositionPoll();
        return BitConverter.Int64BitsToDouble(Volatile.Read(ref _cachedDurBits));
    }

    private void EnqueueCommand(Action work) => _cmdChannel.Writer.TryWrite(work);

    private void SchedulePositionPoll()
    {
        double now = global::System.Diagnostics.Stopwatch.GetTimestamp() / (double)global::System.Diagnostics.Stopwatch.Frequency;
        if (now - Volatile.Read(ref _lastPosPollSec) < 0.12) return;
        if (Interlocked.CompareExchange(ref _pollInFlight, 1, 0) != 0) return;
        Volatile.Write(ref _lastPosPollSec, now);
        _ = Task.Run(() =>
        {
            try
            {
                double pos = GetDoubleProp("time-pos");
                double dur = GetDoubleProp("duration");
                Volatile.Write(ref _cachedPosBits, BitConverter.DoubleToInt64Bits(pos));
                Volatile.Write(ref _cachedDurBits, BitConverter.DoubleToInt64Bits(dur));
                double sr = GetDoubleProp("audio-params/samplerate");
                double ch = GetDoubleProp("audio-params/channel-count");
                double br = GetDoubleProp("audio-bitrate");
                if (sr > 0) AudioSampleRateHz = (int)Math.Round(sr);
                if (ch > 0) AudioChannels = (int)Math.Round(ch);
                if (br > 0) AudioBitrateKbps = (int)Math.Round(br / 1000.0);
                string? codec;
                lock (_lock) { codec = (_ctx != IntPtr.Zero && _mpvGetProp is not null && _mpvFree is not null) ? GetPropUnsafe("audio-codec-name") : null; }
                if (!string.IsNullOrWhiteSpace(codec)) AudioCodecName = codec.ToUpperInvariant();
            }
            finally
            {
                Interlocked.Exchange(ref _pollInFlight, 0);
            }
        });
    }

    private void CommandLoop()
    {
        var reader = _cmdChannel.Reader;
        while (_running)
        {
            try
            {
                if (!reader.WaitToReadAsync().AsTask().GetAwaiter().GetResult()) break;
                while (reader.TryRead(out var action))
                {
                    if (!_running) break;
                    try { action(); } catch (Exception ex) { BridgeIssueLogger.Shared.Warn("MPV", $"Command failed: {ex.Message}"); }
                }
            }
            catch { break; }
        }
    }

    public void ApplyEqualizer(
        bool enabled,
        float preampDb,
        float[] freqs,
        float[] gains,
        float speed = 1.0f,
        bool linkPitch = false,
        float pitchShiftSemitones = 0.0f,
        float bassBoostDb = 0.0f,
        float reverbMix = 0.0f,
        float muffleAmount = 0.0f,
        bool eightDEnabled = false,
        float eightDSpeed = 0.14f)
    {
        float[] gCopy = (float[])gains.Clone();
        float[] fCopy = (float[])freqs.Clone();
        EnqueueCommand(() =>
        {
            lock (_lock)
            {
                if (_ctx == IntPtr.Zero) return;
                SetPropUnsafe("speed", Math.Clamp(speed, 0.5f, 2.0f).ToString("F2", CultureInfo.InvariantCulture));
                SetPropUnsafe("audio-pitch-correction", linkPitch ? "no" : "yes");

                var parts = new List<string>();
                if (enabled)
                {
                    if (Math.Abs(preampDb) > 0.05f)
                        parts.Add($"volume=volume={preampDb.ToString("F2", CultureInfo.InvariantCulture)}dB");
                    for (int i = 0; i < Math.Min(fCopy.Length, gCopy.Length); i++)
                    {
                        if (Math.Abs(gCopy[i]) < 0.05f) continue;
                        string f = fCopy[i].ToString("F0", CultureInfo.InvariantCulture);
                        string g = gCopy[i].ToString("F2", CultureInfo.InvariantCulture);
                        parts.Add($"equalizer=f={f}:t=q:w=1.41:g={g}");
                    }
                }
                if (bassBoostDb > 0.1f)
                    parts.Add($"bass=g={bassBoostDb.ToString("F1", CultureInfo.InvariantCulture)}:f=60:w=0.707");
                if (muffleAmount > 0.01f)
                {
                    double cutoff = 18000.0 * Math.Pow(420.0 / 18000.0, Math.Clamp(muffleAmount, 0f, 1f));
                    parts.Add($"lowpass=f={cutoff.ToString("F0", CultureInfo.InvariantCulture)}");
                }
                if (reverbMix > 0.01f)
                {
                    double wet = Math.Clamp(reverbMix * 0.45, 0.05, 0.55);
                    parts.Add($"aecho=0.8:0.88:60|110:{wet.ToString("F2", CultureInfo.InvariantCulture)}|{(wet * 0.65).ToString("F2", CultureInfo.InvariantCulture)}");
                }
                if (eightDEnabled)
                {
                    double hz = Math.Clamp(eightDSpeed, 0.05f, 0.5f);
                    parts.Add($"apulsator=mode=sine:hz={hz.ToString("F2", CultureInfo.InvariantCulture)}:amount=0.88");
                }
                if (!linkPitch && Math.Abs(pitchShiftSemitones) > 0.05f)
                {
                    double sr = AudioSampleRateHz > 8000 ? AudioSampleRateHz : 48000.0;
                    double ratio = Math.Clamp(Math.Pow(2.0, pitchShiftSemitones / 12.0), 0.5, 2.0);
                    double inv = Math.Clamp(1.0 / ratio, 0.5, 2.0);
                    parts.Add($"asetrate={(sr * ratio).ToString("F0", CultureInfo.InvariantCulture)},aresample={sr.ToString("F0", CultureInfo.InvariantCulture)},atempo={inv.ToString("F4", CultureInfo.InvariantCulture)}");
                }
                SetPropUnsafe("af", parts.Count > 0 ? $"lavfi=[{string.Join(",", parts)}]" : "");
            }
        });
    }

    private double GetDoubleProp(string name)
    {
        string? raw;
        lock (_lock)
        {
            if (_ctx == IntPtr.Zero || _mpvGetProp is null || _mpvFree is null) return 0.0;
            raw = GetPropUnsafe(name);
        }
        return double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out double v) && double.IsFinite(v) && v >= 0
            ? v
            : 0.0;
    }

    private void SetPropUnsafe(string name, string value)
    {
        if (_ctx == IntPtr.Zero || _mpvSetProp is null) return;
        IntPtr k = Marshal.StringToCoTaskMemUTF8(name);
        IntPtr v = Marshal.StringToCoTaskMemUTF8(value);
        try { _mpvSetProp(_ctx, k, v); }
        finally { Marshal.FreeCoTaskMem(k); Marshal.FreeCoTaskMem(v); }
    }

    private string? GetPropUnsafe(string name)
    {
        if (_ctx == IntPtr.Zero || _mpvGetProp is null || _mpvFree is null) return null;
        IntPtr k = Marshal.StringToCoTaskMemUTF8(name);
        try
        {
            IntPtr p = _mpvGetProp(_ctx, k);
            if (p == IntPtr.Zero) return null;
            try { return Marshal.PtrToStringUTF8(p); }
            finally { _mpvFree(p); }
        }
        finally { Marshal.FreeCoTaskMem(k); }
    }

    private void CommandUnsafe(params string[] args)
    {
        if (_ctx == IntPtr.Zero || _mpvCommand is null) return;
        IntPtr[] ptrs = new IntPtr[args.Length + 1];
        try
        {
            for (int i = 0; i < args.Length; i++)
                ptrs[i] = Marshal.StringToCoTaskMemUTF8(args[i]);
            ptrs[args.Length] = IntPtr.Zero;
            _mpvCommand(_ctx, ptrs);
        }
        finally
        {
            for (int i = 0; i < args.Length; i++)
                if (ptrs[i] != IntPtr.Zero) Marshal.FreeCoTaskMem(ptrs[i]);
        }
    }

    private void EventLoop()
    {
        while (_running)
        {
            IntPtr evPtr;
            try
            {
                IntPtr ctx = _ctx;
                if (ctx == IntPtr.Zero || _mpvWaitEvent is null) break;
                evPtr = _mpvWaitEvent(ctx, 0.25);
            }
            catch { break; }

            if (evPtr == IntPtr.Zero) continue;
            var ev = Marshal.PtrToStructure<RawMpvEvent>(evPtr);
            if (ev.EventId == MpvEventNone) continue;
            if (ev.EventId == MpvEventShutdown) break;
            if (ev.EventId == MpvEventLogMessage && ev.Data != IntPtr.Zero)
            {
                var log = Marshal.PtrToStructure<RawMpvEventLogMessage>(ev.Data);
                string prefix = Marshal.PtrToStringUTF8(log.Prefix) ?? "mpv";
                string text = (Marshal.PtrToStringUTF8(log.Text) ?? "").Trim();
                if (!string.IsNullOrEmpty(text))
                {
                    // Avoid flooding logs with signed query parameters.
                    int qIdx = text.IndexOf('?');
                    if (qIdx > 0 && text.Length - qIdx > 120)
                        text = text[..qIdx] + "?…";
                    BridgeIssueLogger.Shared.Error("MPV_LOG", $"[{prefix}] {text}");
                }
                continue;
            }
            if (ev.EventId == MpvEventEndFile && ev.Data != IntPtr.Zero)
            {
                var end = Marshal.PtrToStructure<RawMpvEventEndFile>(ev.Data);
                int gen = Volatile.Read(ref _loadGen);
                if (end.Reason == MpvEndFileReasonEof)
                    TrackEnded?.Invoke(gen);
                else if (end.Reason == MpvEndFileReasonError)
                    PlaybackError?.Invoke(gen, end.Error);
            }
        }
    }

    public void Dispose()
    {
        _running = false;
        _cmdChannel.Writer.TryComplete();
        lock (_lock)
        {
            if (_ctx != IntPtr.Zero)
            {
                try { _mpvWakeup?.Invoke(_ctx); } catch { }
                try { _mpvTerminateDestroy?.Invoke(_ctx); } catch { }
                _ctx = IntPtr.Zero;
            }
            IsAvailable = false;
        }
    }
}
