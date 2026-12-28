using System.Runtime.InteropServices.WindowsRuntime;
using System.Security.Cryptography;
using System.Text;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Mooziac.Core.Models;
using Mooziac.Core.Settings;
using Mooziac.Core.UI;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Mooziac.Services.UI;

public sealed record LoadedArtworkResult(
    ImageSource ImageSource,
    AmbientThemeColors AmbientColors,
    bool IsDefaultPlaceholder);

public sealed record DecodedArtwork(
    byte[] BgraPixels,
    int Width,
    int Height,
    AmbientThemeColors AmbientColors);

/// <summary>
/// Loads remote HTTP artwork, local TagLib/sidecar artwork, crops 4:3 YouTube thumbnails to 1:1 center-square,
/// caches thumbnails on disk (%LOCALAPPDATA%\Mooziac\Cache\Thumbnails), and extracts 12x12 ambient themes.
/// Mirrors AppArtworkHelper.swift & ArtworkTheme.swift.
/// </summary>
public sealed class AppArtworkHelper
{
    private static readonly Lazy<AppArtworkHelper> LazyInstance = new(() => new AppArtworkHelper());
    public static AppArtworkHelper Shared => LazyInstance.Value;

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(15) };
    private readonly Dictionary<string, (byte[] BgraPixels, int Width, int Height, AmbientThemeColors Theme, long Bytes)> _memCache = new();
    private readonly LinkedList<string> _lruOrder = new();
    private readonly object _cacheLock = new();
    private readonly Dictionary<string, Task<DecodedArtwork?>> _inFlight = new(StringComparer.Ordinal);
    private readonly object _inFlightLock = new();
    private long _memCacheBytes;
    private const int MaxCacheEntries = 180;
    private const long MaxCacheBytes = 64L * 1024 * 1024; // 64 MB cap matching macOS LiquidGlassDockWindowController

    private (byte[] BgraPixels, int Width, int Height)? _defaultRaw;
    private DispatcherQueue? _uiDispatcher;

    public string ThumbnailCacheDirectory { get; }

    private AppArtworkHelper()
    {
        _http.DefaultRequestHeaders.UserAgent.ParseAdd("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36");
        _http.DefaultRequestHeaders.Accept.ParseAdd("image/jpeg, image/png, image/*;q=0.5");
        ThumbnailCacheDirectory = Path.Combine(SettingsService.DefaultDataDirectory, "Cache", "Thumbnails");
        try { Directory.CreateDirectory(ThumbnailCacheDirectory); } catch { }
    }

    public void SetUiDispatcher(DispatcherQueue? dispatcher)
    {
        if (dispatcher is not null)
            _uiDispatcher = dispatcher;
    }

    public static string? EnsureAssetFile(string fileName)
    {
        string diskPath = Path.Combine(AppContext.BaseDirectory, "Assets", fileName);
        if (File.Exists(diskPath)) return diskPath;

        string cachePath = Path.Combine(SettingsService.DefaultDataDirectory, "Cache", "Assets", fileName);
        if (File.Exists(cachePath)) return cachePath;

        try
        {
            var asm = global::System.Reflection.Assembly.GetExecutingAssembly();
            using var stream = asm.GetManifestResourceStream($"Mooziac.Assets.{fileName}");
            if (stream is null) return null;
            Directory.CreateDirectory(Path.GetDirectoryName(cachePath)!);
            using var fs = File.Create(cachePath);
            stream.CopyTo(fs);
            return cachePath;
        }
        catch { return null; }
    }

    public static ImageSource GetDefaultAssetImageSource()
    {
        string? path = EnsureAssetFile("MOOZIAC.png") ?? EnsureAssetFile("AppIcon.png");
        return path is not null ? new BitmapImage(new Uri(path)) : new BitmapImage();
    }

    public static string? ResolveLaunchArtworkPath() =>
        EnsureAssetFile("launch_transparent.png") ?? EnsureAssetFile("MOOZIAC.png");

    public async Task<LoadedArtworkResult> LoadArtworkAsync(
        string? urlOrPath,
        string? localFilePath = null,
        CancellationToken ct = default,
        string? fallbackVideoId = null)
    {
        var callerDispatcher = DispatcherQueue.GetForCurrentThread();
        if (callerDispatcher is not null && _uiDispatcher is null)
            _uiDispatcher = callerDispatcher;

        var decoded = await DecodeArtworkAsync(urlOrPath, localFilePath, fallbackVideoId, ct).ConfigureAwait(false);
        return await MaterializeOnUiThreadAsync(decoded).ConfigureAwait(false);
    }

    public async Task<DecodedArtwork?> DecodeArtworkAsync(
        string? urlOrPath,
        string? localFilePath = null,
        string? fallbackVideoId = null,
        CancellationToken ct = default)
    {
        string normalizedUrl = NormalizeRemoteUrl(urlOrPath);
        string cacheKey = !string.IsNullOrEmpty(normalizedUrl)
            ? normalizedUrl
            : (!string.IsNullOrEmpty(localFilePath) ? localFilePath : (fallbackVideoId ?? ""));
        if (string.IsNullOrWhiteSpace(cacheKey))
            return null;

        lock (_cacheLock)
        {
            if (_memCache.TryGetValue(cacheKey, out var cached))
                return new DecodedArtwork(cached.BgraPixels, cached.Width, cached.Height, cached.Theme);
        }

        // In-flight request deduplication so multiple visible cards share a single download/decode.
        Task<DecodedArtwork?>? sharedTask = null;
        bool isOwner = false;
        lock (_inFlightLock)
        {
            if (_inFlight.TryGetValue(cacheKey, out var existing))
                sharedTask = existing;
            else
            {
                isOwner = true;
                sharedTask = DecodeArtworkCoreAsync(cacheKey, urlOrPath, normalizedUrl, localFilePath, fallbackVideoId, ct);
                _inFlight[cacheKey] = sharedTask;
            }
        }

        try
        {
            return await sharedTask.ConfigureAwait(false);
        }
        finally
        {
            if (isOwner)
            {
                lock (_inFlightLock) _inFlight.Remove(cacheKey);
            }
        }
    }

    private async Task<DecodedArtwork?> DecodeArtworkCoreAsync(
        string cacheKey,
        string? urlOrPath,
        string normalizedUrl,
        string? localFilePath,
        string? fallbackVideoId,
        CancellationToken ct)
    {
        byte[]? rawBytes = null;
        string diskPath = Path.Combine(ThumbnailCacheDirectory, Sha256Hex(cacheKey) + ".img");

        try
        {
            if (File.Exists(diskPath))
            {
                rawBytes = await File.ReadAllBytesAsync(diskPath, ct).ConfigureAwait(false);
            }
            else if (!string.IsNullOrEmpty(normalizedUrl) &&
                     (normalizedUrl.StartsWith("http://", StringComparison.OrdinalIgnoreCase) ||
                      normalizedUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase)))
            {
                rawBytes = await TryFetchBytesAsync(normalizedUrl, ct).ConfigureAwait(false);
                if ((rawBytes is null || rawBytes.Length == 0) && !string.IsNullOrEmpty(fallbackVideoId))
                {
                    // 16:9 HD fallback chain matching macOS (maxresdefault -> sddefault -> hqdefault).
                    foreach (string variant in new[] { "maxresdefault.jpg", "sddefault.jpg", "hqdefault.jpg" })
                    {
                        string candidate = $"https://i.ytimg.com/vi/{fallbackVideoId}/{variant}";
                        if (string.Equals(normalizedUrl, candidate, StringComparison.OrdinalIgnoreCase)) continue;
                        rawBytes = await TryFetchBytesAsync(candidate, ct).ConfigureAwait(false);
                        if (rawBytes is { Length: > 0 }) break;
                    }
                }

                if (rawBytes is { Length: > 0 })
                    _ = Task.Run(() => { try { File.WriteAllBytes(diskPath, rawBytes); } catch { } });
            }
            else
            {
                string? candidateFile = !string.IsNullOrEmpty(localFilePath) ? localFilePath : urlOrPath;
                if (candidateFile is not null && Uri.TryCreate(candidateFile, UriKind.Absolute, out var uri) && uri.IsFile)
                    candidateFile = uri.LocalPath;

                if (!string.IsNullOrEmpty(candidateFile) && File.Exists(candidateFile))
                {
                    rawBytes = ExtractEmbeddedOrSidecarBytes(candidateFile);
                }

                if ((rawBytes is null || rawBytes.Length == 0) && !string.IsNullOrEmpty(fallbackVideoId))
                {
                    string hq = $"https://i.ytimg.com/vi/{fallbackVideoId}/hqdefault.jpg";
                    rawBytes = await TryFetchBytesAsync(hq, ct).ConfigureAwait(false);
                    if (rawBytes is { Length: > 0 })
                        _ = Task.Run(() => { try { File.WriteAllBytes(diskPath, rawBytes); } catch { } });
                }
            }
        }
        catch
        {
            rawBytes = null;
        }

        if (rawBytes is null || rawBytes.Length == 0)
            return null;

        var decoded = await DecodeAndCropSquareBgraAsync(rawBytes, 256).ConfigureAwait(false);
        if (decoded is null)
        {
            // Evict unreadable/webp cache entry and retry reliable JPEG YouTube thumbnail
            try { if (File.Exists(diskPath)) File.Delete(diskPath); } catch { }
            if (!string.IsNullOrEmpty(fallbackVideoId))
            {
                string hq = $"https://i.ytimg.com/vi/{fallbackVideoId}/hqdefault.jpg";
                if (!string.Equals(normalizedUrl, hq, StringComparison.OrdinalIgnoreCase))
                {
                    var fallbackBytes = await TryFetchBytesAsync(hq, ct).ConfigureAwait(false);
                    if (fallbackBytes is { Length: > 0 })
                    {
                        decoded = await DecodeAndCropSquareBgraAsync(fallbackBytes, 256).ConfigureAwait(false);
                        if (decoded is not null)
                            _ = Task.Run(() => { try { File.WriteAllBytes(diskPath, fallbackBytes); } catch { } });
                    }
                }
            }
        }
        if (decoded is null)
            return null;

        var (bgra, w, h) = decoded.Value;
        var theme = ArtworkColorMath.ExtractAmbientTheme(bgra, w, h, isBgra: true);

        lock (_cacheLock)
        {
            long entryBytes = bgra.LongLength;
            while ((_memCache.Count >= MaxCacheEntries || _memCacheBytes + entryBytes > MaxCacheBytes) && _lruOrder.First is { } oldest)
            {
                if (_memCache.TryGetValue(oldest.Value, out var evicted))
                {
                    _memCacheBytes = Math.Max(0, _memCacheBytes - evicted.Bytes);
                    _memCache.Remove(oldest.Value);
                }
                _lruOrder.RemoveFirst();
            }
            if (_memCache.TryGetValue(cacheKey, out var prev))
                _memCacheBytes = Math.Max(0, _memCacheBytes - prev.Bytes);
            _memCache[cacheKey] = (bgra, w, h, theme, entryBytes);
            _memCacheBytes += entryBytes;
            _lruOrder.AddLast(cacheKey);
        }

        return new DecodedArtwork(bgra, w, h, theme);
    }

    private async Task<byte[]?> TryFetchBytesAsync(string url, CancellationToken ct)
    {
        try
        {
            using var resp = await _http.GetAsync(url, ct).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;
            return await resp.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false);
        }
        catch
        {
            return null;
        }
    }

    private static string NormalizeRemoteUrl(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return string.Empty;
        string s = raw.Trim();
        if (s.StartsWith("//", StringComparison.Ordinal))
            s = "https:" + s;

        // Avoid WebP YouTube thumbnail URLs so WIC BitmapDecoder on clean Windows installs always decodes JPEG
        if (Uri.TryCreate(s, UriKind.Absolute, out var uri) &&
            uri.Host.EndsWith("ytimg.com", StringComparison.OrdinalIgnoreCase))
        {
            var segs = uri.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
            if (segs.Length >= 2 && string.Equals(segs[0], "vi_webp", StringComparison.OrdinalIgnoreCase))
            {
                string vid = segs[1];
                if (!string.IsNullOrEmpty(vid))
                    return $"https://i.ytimg.com/vi/{vid}/hqdefault.jpg";
            }
        }

        return s;
    }

    private async Task<LoadedArtworkResult> MaterializeOnUiThreadAsync(DecodedArtwork? decoded)
    {
        if (decoded is null && _defaultRaw is null)
        {
            string? path = ResolveLaunchArtworkPath();
            if (path is not null && File.Exists(path))
            {
                byte[] bytes = await File.ReadAllBytesAsync(path).ConfigureAwait(false);
                _defaultRaw = await DecodeAndCropSquareBgraAsync(bytes, 128).ConfigureAwait(false);
            }
        }

        var fallbackTheme = ArtworkColorMath.ComputeThemeFromDominant(ArtworkColorMath.FallbackBlue);
        var dispatcher = _uiDispatcher ?? DispatcherQueue.GetForCurrentThread();

        LoadedArtworkResult CreateResultOnCurrentThread()
        {
            if (decoded is not null)
            {
                var wb = CreateWriteableBitmap(decoded.BgraPixels, decoded.Width, decoded.Height);
                return new LoadedArtworkResult(wb, decoded.AmbientColors, false);
            }
            if (_defaultRaw is { } raw)
            {
                return new LoadedArtworkResult(CreateWriteableBitmap(raw.BgraPixels, raw.Width, raw.Height), fallbackTheme, true);
            }
            return new LoadedArtworkResult(GetDefaultAssetImageSource(), fallbackTheme, true);
        }

        if (dispatcher is null || dispatcher.HasThreadAccess)
            return CreateResultOnCurrentThread();

        var tcs = new TaskCompletionSource<LoadedArtworkResult>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!dispatcher.TryEnqueue(() =>
        {
            try { tcs.TrySetResult(CreateResultOnCurrentThread()); }
            catch (Exception ex) { tcs.TrySetException(ex); }
        }))
        {
            tcs.TrySetResult(CreateResultOnCurrentThread());
        }
        return await tcs.Task.ConfigureAwait(false);
    }

    public async Task<LoadedArtworkResult> LoadArtworkForLocalTrackAsync(LocalTrack track, CancellationToken ct = default)
    {
        return await LoadArtworkAsync(track.ArtworkPath, track.FilePath, ct, track.YtVideoId);
    }

    private static byte[]? ExtractEmbeddedOrSidecarBytes(string mediaFilePath)
    {
        string ext = Path.GetExtension(mediaFilePath).ToLowerInvariant();
        if (ext is ".jpg" or ".jpeg" or ".png" or ".webp" or ".bmp")
            return File.ReadAllBytes(mediaFilePath);

        try
        {
            using var tagFile = TagLib.File.Create(mediaFilePath);
            var pics = tagFile.Tag.Pictures;
            if (pics is { Length: > 0 } && pics[0].Data?.Data is { Length: > 0 } emb)
                return emb;
        }
        catch { }

        string? dir = Path.GetDirectoryName(mediaFilePath);
        string baseName = Path.GetFileNameWithoutExtension(mediaFilePath);
        if (!string.IsNullOrEmpty(dir))
        {
            string[] sidecars =
            [
                Path.Combine(dir, baseName + ".jpg"),
                Path.Combine(dir, baseName + ".png"),
                Path.Combine(dir, "cover.jpg"),
                Path.Combine(dir, "folder.jpg")
            ];
            foreach (string s in sidecars)
            {
                if (File.Exists(s))
                    return File.ReadAllBytes(s);
            }
        }
        return null;
    }

    private static async Task<(byte[] BgraPixels, int Width, int Height)?> DecodeAndCropSquareBgraAsync(byte[] rawBytes, int maxSide)
    {
        try
        {
            using var ms = new MemoryStream(rawBytes);
            using var ras = ms.AsRandomAccessStream();
            var decoder = await BitmapDecoder.CreateAsync(ras);

            int pw = (int)decoder.PixelWidth;
            int ph = (int)decoder.PixelHeight;
            if (pw <= 0 || ph <= 0) return null;

            int minDim = Math.Min(pw, ph);
            double scale = minDim > maxSide ? (double)maxSide / minDim : 1.0;
            uint scaledW = Math.Max(16u, (uint)Math.Round(pw * scale));
            uint scaledH = Math.Max(16u, (uint)Math.Round(ph * scale));

            // IMPORTANT: WinRT BitmapTransform scales BEFORE applying Bounds, so never combine Bounds with
            // unscaled coordinates. Scale to target size first, then crop center square in ArtworkColorMath.
            var transform = new BitmapTransform
            {
                ScaledWidth = scaledW,
                ScaledHeight = scaledH,
                InterpolationMode = BitmapInterpolationMode.Fant
            };

            var pixelProvider = await decoder.GetPixelDataAsync(
                BitmapPixelFormat.Bgra8,
                BitmapAlphaMode.Premultiplied,
                transform,
                ExifOrientationMode.IgnoreExifOrientation,
                ColorManagementMode.ColorManageToSRgb);

            byte[] scaledPixels = pixelProvider.DetachPixelData();
            var (squared, side) = ArtworkColorMath.CropSquareBgraPixels(scaledPixels, (int)scaledW, (int)scaledH);
            if (side <= 0 || squared.Length == 0) return null;

            return (squared, side, side);
        }
        catch
        {
            return null;
        }
    }

    private static WriteableBitmap CreateWriteableBitmap(byte[] bgraPixels, int width, int height)
    {
        var wb = new WriteableBitmap(width, height);
        using var stream = wb.PixelBuffer.AsStream();
        stream.Write(bgraPixels, 0, Math.Min(bgraPixels.Length, width * height * 4));
        wb.Invalidate();
        return wb;
    }

    private static string Sha256Hex(string input)
    {
        byte[] hash = SHA256.HashData(Encoding.UTF8.GetBytes(input));
        return Convert.ToHexString(hash).ToLowerInvariant();
    }
}
