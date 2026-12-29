using System.Text.Json;
using System.Text.Json.Serialization;
using Mooziac.Core.Models;

namespace Mooziac.Core.Settings;

public sealed class YouTubeSettingsData
{
    [JsonPropertyName("adBlockEnabled")] public bool AdBlockEnabled { get; set; } = true;
    [JsonPropertyName("sponsorBlockEnabled")] public bool SponsorBlockEnabled { get; set; } = true;
    [JsonPropertyName("distractionFreeEnabled")] public bool DistractionFreeEnabled { get; set; } = false;
    [JsonPropertyName("defaultPlaybackSpeed")] public double DefaultPlaybackSpeed { get; set; } = 1.0;
    [JsonPropertyName("playerTheme")] public string PlayerTheme { get; set; } = "OLED Dark Mode";
    [JsonPropertyName("hasUserExplicitlySetAdBlock")] public bool HasUserExplicitlySetAdBlock { get; set; } = false;
    [JsonPropertyName("hasAppliedPremiumDefault")] public bool HasAppliedPremiumDefault { get; set; } = false;
    [JsonPropertyName("pipKeepAcrossSpaces")] public bool PipKeepAcrossSpaces { get; set; } = true;
    [JsonPropertyName("nativeUIEnabled")] public bool NativeUIEnabled { get; set; } = true;
    [JsonPropertyName("theaterModeDefault")] public bool TheaterModeDefault { get; set; } = false;
    [JsonPropertyName("preferredQuality")] public string PreferredQuality { get; set; } = "hd1080";
    [JsonPropertyName("localPlayerProgress")] public Dictionary<string, double> LocalPlayerProgress { get; set; } = new();
    [JsonPropertyName("rydEnabled")] public bool RydEnabled { get; set; } = true;
    [JsonPropertyName("hideShorts")] public bool HideShorts { get; set; } = false;
    [JsonPropertyName("deArrowEnabled")] public bool DeArrowEnabled { get; set; } = false;
    [JsonPropertyName("pipOpacity")] public double PipOpacity { get; set; } = 1.0;
    [JsonPropertyName("pipClickThrough")] public bool PipClickThrough { get; set; } = false;
    [JsonPropertyName("cinemaDimEnabled")] public bool CinemaDimEnabled { get; set; } = false;
    [JsonPropertyName("whitelistedChannels")] public List<string> WhitelistedChannels { get; set; } = [];
}

public sealed class WindowFramesData
{
    [JsonPropertyName("mainWindow")] public string? MainWindow { get; set; }
    [JsonPropertyName("shortsWindow")] public string? ShortsWindow { get; set; }
}

public sealed class MooziacSettingsData
{
    [JsonPropertyName("playerDesign")] public string PlayerDesign { get; set; } = "adaptive";
    [JsonPropertyName("progressStyle")] public string ProgressStyle { get; set; } = "waveform";
    [JsonPropertyName("useWaveformProgress")] public bool UseWaveformProgress { get; set; } = true;
    [JsonPropertyName("isPlayerPinnedOnTop")] public bool IsPlayerPinnedOnTop { get; set; } = false;
    [JsonPropertyName("isDraggedFromDock")] public bool IsDraggedFromDock { get; set; } = false;
    [JsonPropertyName("playerFrameX")] public double PlayerFrameX { get; set; } = 0.0;
    [JsonPropertyName("playerFrameY")] public double PlayerFrameY { get; set; } = 0.0;
    [JsonPropertyName("playerTopY")] public double PlayerTopY { get; set; } = 0.0;
    [JsonPropertyName("playerMidX")] public double PlayerMidX { get; set; } = 0.0;
    [JsonPropertyName("savedDisplayID")] public uint SavedDisplayId { get; set; } = 0;
    [JsonPropertyName("hasLoggedInOnce")] public bool HasLoggedInOnce { get; set; } = false;
    [JsonPropertyName("preventAutoplayOnWake")] public bool PreventAutoplayOnWake { get; set; } = true;
    [JsonPropertyName("autoPauseOnDisconnect")] public bool AutoPauseOnDisconnect { get; set; } = true;
    [JsonPropertyName("globalShortcutsEnabled")] public bool GlobalShortcutsEnabled { get; set; } = true;
    [JsonPropertyName("centeredLyricsEnabled")] public bool CenteredLyricsEnabled { get; set; } = false;
    [JsonPropertyName("edgeEngineEnabled")] public bool EdgeEngineEnabled { get; set; } = false;
    [JsonPropertyName("rightEdgeVolumeEnabled")] public bool RightEdgeVolumeEnabled { get; set; } = false;
    [JsonPropertyName("rightCornerTapsEnabled")] public bool RightCornerTapsEnabled { get; set; } = false;
    [JsonPropertyName("leftCornerTapsEnabled")] public bool LeftCornerTapsEnabled { get; set; } = false;
    [JsonPropertyName("preMuteVolume")] public double PreMuteVolume { get; set; } = 0.3;
    [JsonPropertyName("lastKnownSystemVolume")] public float LastKnownSystemVolume { get; set; } = 0.3f;
    [JsonPropertyName("downloadsFolder")] public string? DownloadsFolder { get; set; }
    [JsonPropertyName("lastTitle")] public string LastTitle { get; set; } = "";
    [JsonPropertyName("lastArtist")] public string LastArtist { get; set; } = "";
    [JsonPropertyName("lastArtwork")] public string LastArtwork { get; set; } = "";
    [JsonPropertyName("lastIsLiked")] public bool LastIsLiked { get; set; } = false;
    [JsonPropertyName("lastVideoId")] public string LastVideoId { get; set; } = "";
    [JsonPropertyName("lastUrl")] public string LastUrl { get; set; } = "";
    [JsonPropertyName("lastTime")] public double LastTime { get; set; } = 0.0;
    [JsonPropertyName("lastDuration")] public double LastDuration { get; set; } = 0.0;
    [JsonPropertyName("likedTrackKeysSet")] public List<string> LikedTrackKeysSet { get; set; } = [];
    [JsonPropertyName("discordRpcEnabled")] public bool DiscordRpcEnabled { get; set; } = true;
    [JsonPropertyName("discordHideBranding")] public bool DiscordHideBranding { get; set; } = false;
    [JsonPropertyName("discordHideListenButton")] public bool DiscordHideListenButton { get; set; } = false;
    [JsonPropertyName("discordHideTimestamps")] public bool DiscordHideTimestamps { get; set; } = false;
    [JsonPropertyName("ratingFirstLaunchDate")] public double RatingFirstLaunchDate { get; set; } = 0.0;
    [JsonPropertyName("ratingLaunchCount")] public int RatingLaunchCount { get; set; } = 0;
    [JsonPropertyName("ratingSongsCompletedCount")] public int RatingSongsCompletedCount { get; set; } = 0;
    [JsonPropertyName("ratingHasInteracted")] public bool RatingHasInteracted { get; set; } = false;
    [JsonPropertyName("discordFirstLaunchPopupShown")] public bool DiscordFirstLaunchPopupShown { get; set; } = false;
    [JsonPropertyName("ratingPromptShownCount")] public int RatingPromptShownCount { get; set; } = 0;
    [JsonPropertyName("ratingLastPromptDate")] public double RatingLastPromptDate { get; set; } = 0.0;
    [JsonPropertyName("loudnessNormalizationEnabled")] public bool LoudnessNormalizationEnabled { get; set; } = true;
    [JsonPropertyName("isAppVolumeOnly")] public bool IsAppVolumeOnly { get; set; } = false;
    [JsonPropertyName("mediaVolume")] public float MediaVolume { get; set; } = 1.0f;
    [JsonPropertyName("lastPlayedLocalTrackId")] public string? LastPlayedLocalTrackId { get; set; }
    [JsonPropertyName("lastPlayedLocalTrackTitle")] public string? LastPlayedLocalTrackTitle { get; set; }
    [JsonPropertyName("autoLibrarySync")] public bool AutoLibrarySync { get; set; }
    [JsonPropertyName("accountDisplayIdentity")] public string? AccountDisplayIdentity { get; set; }
    [JsonPropertyName("lastHelperUpdateCheckTimestamp")] public double LastHelperUpdateCheckTimestamp { get; set; } = 0.0;
    [JsonPropertyName("lastUpdateCheckTimestamp")] public double LastUpdateCheckTimestamp { get; set; } = 0.0;
    [JsonPropertyName("lastNotifiedVersion")] public string? LastNotifiedVersion { get; set; }
    [JsonPropertyName("autoUpdateEnabled")] public bool AutoUpdateEnabled { get; set; } = true;
    [JsonPropertyName("applySavedCuts")] public bool ApplySavedCuts { get; set; } = true;
    [JsonPropertyName("isUpNextAlertEnabled")] public bool IsUpNextAlertEnabled { get; set; } = true;
    [JsonPropertyName("cleanedPresetPlaylistsV1")] public bool CleanedPresetPlaylistsV1 { get; set; } = false;
    [JsonPropertyName("downloadsCustomOrder")] public List<string> DownloadsCustomOrder { get; set; } = [];
    [JsonPropertyName("likedSongsCustomOrder")] public List<string> LikedSongsCustomOrder { get; set; } = [];
    [JsonPropertyName("historyCustomOrder")] public List<string> HistoryCustomOrder { get; set; } = [];
    [JsonPropertyName("jamServerUrl")] public string JamServerUrl { get; set; } = "https://mooziac.pages.dev/api/jam";
    [JsonPropertyName("jamDisplayName")] public string JamDisplayName { get; set; } = "";
    [JsonPropertyName("jamClientId")] public string JamClientId { get; set; } = Guid.NewGuid().ToString();
    [JsonPropertyName("jamPrivacyAccepted")] public bool JamPrivacyAccepted { get; set; } = false;
    [JsonPropertyName("scrobblePending")] public string ScrobblePendingJson { get; set; } = "[]";
    [JsonPropertyName("scrobbleEnabled")] public Dictionary<string, bool> ScrobbleEnabled { get; set; } = new();
    [JsonPropertyName("scrobbleUsername")] public Dictionary<string, string> ScrobbleUsername { get; set; } = new();
    [JsonPropertyName("scrobbleCredential")] public Dictionary<string, string> ScrobbleCredential { get; set; } = new();
    [JsonPropertyName("lastfmApiKey")] public string? LastfmApiKey { get; set; }
    [JsonPropertyName("lastfmSecret")] public string? LastfmSecret { get; set; }
    [JsonPropertyName("youtube")] public YouTubeSettingsData YouTube { get; set; } = new();
    [JsonPropertyName("windowFrames")] public WindowFramesData WindowFrames { get; set; } = new();

    // Windows Gamer & Streamer enhancements (§D.5)
    [JsonPropertyName("gamerLowCpuMode")] public bool GamerLowCpuMode { get; set; } = true;
    [JsonPropertyName("autoDuckEnabled")] public bool AutoDuckEnabled { get; set; } = false;
    [JsonPropertyName("streamerModeEnabled")] public bool StreamerModeEnabled { get; set; } = false;
    [JsonPropertyName("streamerAudioDeviceId")] public string? StreamerAudioDeviceId { get; set; }
    [JsonPropertyName("streamerDmcaLock")] public bool StreamerDmcaLock { get; set; } = false;
    [JsonPropertyName("streamerPrivacyMask")] public bool StreamerPrivacyMask { get; set; } = true;
    [JsonPropertyName("obsOutputEnabled")] public bool ObsOutputEnabled { get; set; } = false;

    // Stream Bridge & Equalizer parity
    [JsonPropertyName("bridgeEnabled")] public bool BridgeEnabled { get; set; } = true;
    [JsonPropertyName("bridgeRoutingMode")] public string BridgeRoutingMode { get; set; } = "auto";
    [JsonPropertyName("bridgeJioSaavnEnabled")] public bool BridgeJioSaavnEnabled { get; set; } = false;
    [JsonPropertyName("bridgeAddonsEnabled")] public bool BridgeAddonsEnabled { get; set; } = false;
    [JsonPropertyName("bridgeAddonsJson")] public string BridgeAddonsJson { get; set; } = "[]";
    [JsonPropertyName("bridgePreferredAddonId")] public string? BridgePreferredAddonId { get; set; }
    [JsonPropertyName("bridgeStrictAddonPriority")] public bool BridgeStrictAddonPriority { get; set; } = false;
    [JsonPropertyName("bridgeCacheLimitMiB")] public int BridgeCacheLimitMiB { get; set; } = 512;
    [JsonPropertyName("bridgeProtectedAuth")] public string? BridgeProtectedAuth { get; set; }
    [JsonPropertyName("bridgeProtectedAddonTokens")] public Dictionary<string, string> BridgeProtectedAddonTokens { get; set; } = new();
    [JsonPropertyName("equalizerEnabled")] public bool EqualizerEnabled { get; set; } = false;
    [JsonPropertyName("equalizerPreampDb")] public float EqualizerPreampDb { get; set; } = 0.0f;
    [JsonPropertyName("equalizerAutoHeadroom")] public bool EqualizerAutoHeadroom { get; set; } = true;
    [JsonPropertyName("equalizerGains")] public float[] EqualizerGains { get; set; } = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    [JsonPropertyName("equalizerActivePreset")] public string EqualizerActivePreset { get; set; } = "Flat";
    [JsonPropertyName("effectSpeed")] public float EffectSpeed { get; set; } = 1.0f;
    [JsonPropertyName("effectLinkPitch")] public bool EffectLinkPitch { get; set; } = false;
    [JsonPropertyName("effectPitchSemitones")] public float EffectPitchSemitones { get; set; } = 0.0f;
    [JsonPropertyName("effectReverbMix")] public float EffectReverbMix { get; set; } = 0.0f;
    [JsonPropertyName("effectBassBoostDb")] public float EffectBassBoostDb { get; set; } = 0.0f;
    [JsonPropertyName("effectMuffleAmount")] public float EffectMuffleAmount { get; set; } = 0.0f;
    [JsonPropertyName("effectEightDEnabled")] public bool EffectEightDEnabled { get; set; } = false;
    [JsonPropertyName("effectEightDSpeed")] public float EffectEightDSpeed { get; set; } = 0.14f;
    [JsonPropertyName("savedAudioPresetsJson")] public string SavedAudioPresetsJson { get; set; } = "[]";
    [JsonPropertyName("connectZeroPinLan")] public bool ConnectZeroPinLan { get; set; } = true;
    [JsonPropertyName("autoMixEnabled")] public bool AutoMixEnabled { get; set; } = false;
    [JsonPropertyName("smartRadioEnabled")] public bool SmartRadioEnabled { get; set; } = true;
    [JsonPropertyName("heroVideoMaxHeight")] public int HeroVideoMaxHeight { get; set; } = 1080;
}

/// <summary>
/// Thread-safe JSON settings persistence at %LOCALAPPDATA%\Mooziac\settings.json.
/// Mirrors all UserDefaults keys from macOS Mooziac.
/// </summary>
public sealed class SettingsService
{
    private static readonly Lazy<SettingsService> LazyInstance = new(() => new SettingsService());
    public static SettingsService Shared => LazyInstance.Value;

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true
    };

    private readonly object _lock = new();
    private readonly string _filePath;
    private MooziacSettingsData _data;

    public event Action<string>? SettingChanged;

    public static string DefaultDataDirectory =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Mooziac");

    public SettingsService(string? customFilePath = null)
    {
        _filePath = string.IsNullOrWhiteSpace(customFilePath)
            ? Path.Combine(DefaultDataDirectory, "settings.json")
            : customFilePath;
        _data = LoadFromDisk();
    }

    public string FilePath => _filePath;

    public MooziacSettingsData Snapshot
    {
        get
        {
            lock (_lock)
            {
                var json = JsonSerializer.Serialize(_data, JsonOptions);
                return JsonSerializer.Deserialize<MooziacSettingsData>(json, JsonOptions) ?? new MooziacSettingsData();
            }
        }
    }

    public T Read<T>(Func<MooziacSettingsData, T> selector)
    {
        lock (_lock)
        {
            return selector(_data);
        }
    }

    public void Update(Action<MooziacSettingsData> mutate, string? changedKey = null)
    {
        lock (_lock)
        {
            mutate(_data);
            SaveToDisk(_data);
        }
        if (changedKey is not null)
        {
            SettingChanged?.Invoke(changedKey);
        }
    }

    public PlayerDesign GetPlayerDesign() => Read(d => PlayerDesignExtensions.Parse(d.PlayerDesign));

    public void SetPlayerDesign(PlayerDesign design) =>
        Update(d => d.PlayerDesign = design.ToStorageString(), "playerDesign");

    public ProgressStyle GetProgressStyle() => Read(d => ProgressStyleExtensions.Parse(d.ProgressStyle));

    public void SetProgressStyle(ProgressStyle style) =>
        Update(d =>
        {
            d.ProgressStyle = style.ToStorageString();
            d.UseWaveformProgress = style == ProgressStyle.Waveform;
        }, "progressStyle");

    private MooziacSettingsData LoadFromDisk()
    {
        try
        {
            var dir = Path.GetDirectoryName(_filePath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

            if (!File.Exists(_filePath))
            {
                var fresh = new MooziacSettingsData();
                SaveToDisk(fresh);
                return fresh;
            }

            string json = File.ReadAllText(_filePath);
            var loaded = JsonSerializer.Deserialize<MooziacSettingsData>(json, JsonOptions) ?? new MooziacSettingsData();
            if (string.IsNullOrWhiteSpace(loaded.JamClientId))
            {
                loaded.JamClientId = Guid.NewGuid().ToString();
                SaveToDisk(loaded);
            }
            return loaded;
        }
        catch
        {
            return new MooziacSettingsData();
        }
    }

    private void SaveToDisk(MooziacSettingsData data)
    {
        var dir = Path.GetDirectoryName(_filePath);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

        string tempPath = _filePath + ".tmp";
        string json = JsonSerializer.Serialize(data, JsonOptions);
        File.WriteAllText(tempPath, json);
        File.Move(tempPath, _filePath, overwrite: true);
    }
}
