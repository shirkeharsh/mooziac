using Microsoft.UI.Dispatching;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Settings;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using PlaybackState = Mooziac.Core.Models.PlaybackState;

namespace Mooziac.Services.Audio;

public sealed record EphemeralResumeSnapshot(
    PlaybackEngineMode PreviousEngineMode,
    LocalTrack? PreviousOfflineTrack,
    double PreviousOfflineTime);

/// <summary>
/// Offline audio playback engine backed by NAudio (WaveOutEvent + MediaFoundationReader / AudioFileReader).
/// Supports local queue, shuffle, repeat, and zero-disturbance ephemeral drag-and-drop playback.
/// Mirrors NativeAudioPlayer.swift.
/// </summary>
public sealed class NativeAudioPlayer : IDisposable
{
    private static readonly Lazy<NativeAudioPlayer> LazyInstance = new(() => new NativeAudioPlayer());
    public static NativeAudioPlayer Shared => LazyInstance.Value;

    private readonly object _playerLock = new();
    private WaveOutEvent? _waveOut;
    private WaveStream? _reader;
    private VolumeSampleProvider? _volumeProvider;
    private DispatcherQueueTimer? _tickTimer;
    private DispatcherQueue? _dispatcher;
    private float _currentVolume = 1.0f;
    private bool _intentionalStop;
    private bool _useMpv;
    private int _activeMpvGen = -1;
    private double _lastStartMonotonicSec;
    private string _lastArtworkTrackId = string.Empty;

    public List<LocalTrack> CurrentQueue { get; private set; } = [];
    public List<LocalTrack> ShuffledQueue { get; private set; } = [];
    public int CurrentIndex { get; private set; } = -1;
    public LocalTrack? CurrentTrack { get; private set; }
    public LocalTrack? EphemeralTrack { get; private set; }
    public EphemeralResumeSnapshot? EphemeralSnapshot { get; private set; }
    public bool IsPlaying { get; private set; }
    public RepeatMode RepeatMode { get; set; } = RepeatMode.Off;
    public bool IsShuffleActive { get; private set; }

    public bool IsPlayingEphemeralTrack => EphemeralTrack is not null;
    public LocalTrack? ActiveDisplayTrack => EphemeralTrack ?? CurrentTrack;

    // Events wired by NowPlayingManager & PlaylistPlaybackController
    public event Action<PlaybackState, bool>? OfflineStateBroadcast;
    public event Action? PauseOnlineRequested;
    public event Action? SwitchToOnlineRequested;
    public event Action? RestoreOnlinePausedRequested;
    public event Action? PlaylistNextRequested;
    public event Action? PlaylistPreviousRequested;
    public event Action<string, int>? MpvStreamErrorFallbackRequested;
    public Func<bool> HasActivePlaylistContext { get; set; } = () => false;

    private NativeAudioPlayer()
    {
        MpvAudioEngine.Shared.TrackEnded += OnMpvTrackEnded;
        MpvAudioEngine.Shared.PlaybackError += OnMpvPlaybackError;
        EqualizerEngine.Shared.Changed += SyncMpvEqualizer;
    }

    public bool IsUsingMpv => _useMpv;

    private void SyncMpvEqualizer()
    {
        if (!_useMpv) return;
        var eq = EqualizerEngine.Shared;
        MpvAudioEngine.Shared.ApplyEqualizer(
            eq.IsEnabled,
            eq.PreampDb,
            EqualizerEngine.Frequencies,
            eq.GetGains(),
            speed: eq.PlaybackSpeed,
            linkPitch: eq.LinkPitchToSpeed,
            pitchShiftSemitones: eq.PitchShiftSemitones,
            bassBoostDb: eq.BassBoostDb,
            reverbMix: eq.ReverbMix,
            muffleAmount: eq.MuffleAmount,
            eightDEnabled: eq.EightDEnabled,
            eightDSpeed: eq.EightDSpeed);
    }

    public void AttachDispatcher(DispatcherQueue dispatcher)
    {
        if (_dispatcher is not null) return;
        _dispatcher = dispatcher;
        _tickTimer = _dispatcher.CreateTimer();
        _tickTimer.Interval = TimeSpan.FromMilliseconds(250);
        _tickTimer.Tick += (_, _) =>
        {
            if (!IsPlaying) return;
            double rawSec;
            double totalSec;
            if (_useMpv)
            {
                rawSec = MpvAudioEngine.Shared.GetPosition();
                totalSec = MpvAudioEngine.Shared.GetDuration();
            }
            else
            {
                lock (_playerLock)
                {
                    rawSec = _reader?.CurrentTime.TotalSeconds ?? 0.0;
                    totalSec = _reader?.TotalTime.TotalSeconds ?? 0.0;
                }
            }
            // Equal-power AutoMix cosine fade-out during the final 5 seconds
            if (AutoMixEngine.Shared.ShouldTriggerCrossfade(rawSec, totalSec))
            {
                double fadeT = 1.0 - Math.Clamp((totalSec - rawSec) / AutoMixEngine.CrossfadeSeconds, 0.0, 1.0);
                var (outGain, _) = AutoMixEngine.ComputeEqualPowerGains(fadeT);
                if (_useMpv)
                {
                    MpvAudioEngine.Shared.SetVolume(_currentVolume * outGain);
                }
                else
                {
                    lock (_playerLock)
                    {
                        if (_volumeProvider is not null)
                            _volumeProvider.Volume = _currentVolume * outGain;
                    }
                }
            }
            if (ActiveDisplayTrack is { } t && t.CueEndTime > t.CueStartTime && rawSec >= t.CueEndTime)
            {
                if (RepeatMode == RepeatMode.One) { Seek(0); Play(); }
                else if (HasActivePlaylistContext()) PlaylistNextRequested?.Invoke();
                else NextTrack();
                return;
            }
            BroadcastPlaybackState(GetCurrentTime());
        };
    }

    public void Play(LocalTrack track, IReadOnlyList<LocalTrack>? queue = null)
    {
        ClearEphemeralState();

        if (queue is { Count: > 0 })
        {
            CurrentQueue = new List<LocalTrack>(queue);
            if (IsShuffleActive)
                ShuffledQueue = CurrentQueue.OrderBy(_ => Random.Shared.Next()).ToList();
        }
        else if (CurrentQueue.Count == 0)
        {
            CurrentQueue = [track];
        }

        var activeList = IsShuffleActive ? ShuffledQueue : CurrentQueue;
        int idx = activeList.FindIndex(t => t.Equals(track));
        CurrentIndex = idx >= 0 ? idx : 0;
        CurrentTrack = track;
        PlayCurrentTrack();
    }

    public void PlayNext(LocalTrack track)
    {
        if (CurrentQueue.Count == 0)
        {
            Play(track);
            return;
        }

        CurrentQueue.RemoveAll(t => t.Id == track.Id);
        int nextIdx = Math.Clamp(CurrentIndex + 1, 0, CurrentQueue.Count);
        CurrentQueue.Insert(nextIdx, track);

        if (IsShuffleActive)
        {
            ShuffledQueue.RemoveAll(t => t.Id == track.Id);
            int nextShuffled = Math.Clamp(CurrentIndex + 1, 0, ShuffledQueue.Count);
            ShuffledQueue.Insert(nextShuffled, track);
        }
    }

    public void AppendToQueue(LocalTrack track)
    {
        if (CurrentQueue.Count == 0)
        {
            Play(track);
            return;
        }
        CurrentQueue.RemoveAll(t => t.Id == track.Id);
        CurrentQueue.Add(track);
        if (IsShuffleActive)
        {
            ShuffledQueue.RemoveAll(t => t.Id == track.Id);
            ShuffledQueue.Add(track);
        }
    }

    public void RemoveFromQueue(string trackId)
    {
        if (CurrentTrack?.Id == trackId) return;
        CurrentQueue.RemoveAll(t => t.Id == trackId);
        ShuffledQueue.RemoveAll(t => t.Id == trackId);
        SyncCurrentIndexWithActiveList();
    }

    public void MoveInQueue(int fromIndex, int toIndex)
    {
        var list = IsShuffleActive ? ShuffledQueue : CurrentQueue;
        if (fromIndex == toIndex || fromIndex < 0 || fromIndex >= list.Count || toIndex < 0 || toIndex >= list.Count)
            return;
        var item = list[fromIndex];
        list.RemoveAt(fromIndex);
        list.Insert(toIndex, item);
        SyncCurrentIndexWithActiveList();
    }

    public void UpdateQueueOrder(IReadOnlyList<LocalTrack> newOrder)
    {
        if (newOrder.Count == 0) return;
        CurrentQueue = new List<LocalTrack>(newOrder);
        if (CurrentTrack is not null)
        {
            int idx = CurrentQueue.FindIndex(t => t.Equals(CurrentTrack));
            if (idx >= 0) CurrentIndex = idx;
        }
        if (IsShuffleActive)
        {
            var newShuffled = newOrder.Where(t => CurrentTrack is null || !t.Equals(CurrentTrack))
                .OrderBy(_ => Random.Shared.Next()).ToList();
            if (CurrentTrack is not null)
            {
                int insertIdx = Math.Min(Math.Max(0, CurrentIndex), newShuffled.Count);
                newShuffled.Insert(insertIdx, CurrentTrack);
            }
            ShuffledQueue = newShuffled;
        }
    }

    public void HandleTrackDeleted(string trackId)
    {
        CurrentQueue.RemoveAll(t => t.Id == trackId);
        ShuffledQueue.RemoveAll(t => t.Id == trackId);

        if (CurrentTrack?.Id == trackId)
        {
            bool wasPlaying = IsPlaying;
            DisposePlayer();
            IsPlaying = false;
            CurrentTrack = null;

            string? lastId = SettingsService.Shared.Read(d => d.LastPlayedLocalTrackId);
            if (lastId == trackId)
            {
                SettingsService.Shared.Update(d =>
                {
                    d.LastPlayedLocalTrackId = null;
                    d.LastPlayedLocalTrackTitle = null;
                });
            }

            var activeList = IsShuffleActive ? ShuffledQueue : CurrentQueue;
            if (activeList.Count > 0)
            {
                if (CurrentIndex >= activeList.Count) CurrentIndex = 0;
                CurrentTrack = activeList[CurrentIndex];
                if (wasPlaying)
                    PlayCurrentTrack();
                else
                    BroadcastPlaybackState(0.0);
            }
            else
            {
                CurrentIndex = -1;
                OfflineStateBroadcast?.Invoke(new PlaybackState
                {
                    Title = "Not Playing",
                    Artist = "No Track Selected",
                    IsPlaying = false,
                    PlaybackRate = 0.0,
                    IsShuffleOn = IsShuffleActive,
                    IsRepeatOn = RepeatMode != RepeatMode.Off,
                    RepeatMode = RepeatMode,
                    EngineMode = PlaybackEngineMode.Offline
                }, false);
            }
        }
        else
        {
            SyncCurrentIndexWithActiveList();
        }
    }

    public void PrimeLastOrFirstTrack(PlaybackEngineMode currentEngineMode)
    {
        var tracks = LocalLibraryManager.Shared.AllTracks;
        if (tracks.Count == 0) return;

        CurrentQueue = new List<LocalTrack>(tracks);
        if (IsShuffleActive)
            ShuffledQueue = CurrentQueue.OrderBy(_ => Random.Shared.Next()).ToList();

        string? lastId = SettingsService.Shared.Read(d => d.LastPlayedLocalTrackId);
        var activeList = IsShuffleActive ? ShuffledQueue : CurrentQueue;
        int targetIdx = activeList.FindIndex(t => t.Id == lastId);
        if (targetIdx < 0) targetIdx = 0;

        CurrentIndex = targetIdx;
        CurrentTrack = activeList[targetIdx];
        IsPlaying = false;

        if (currentEngineMode == PlaybackEngineMode.Offline)
            BroadcastPlaybackState(0.0);
    }

    public void PlayLastOrFirstTrack()
    {
        ClearEphemeralState();
        var tracks = LocalLibraryManager.Shared.AllTracks;
        if (tracks.Count == 0) return;

        CurrentQueue = new List<LocalTrack>(tracks);
        if (IsShuffleActive)
            ShuffledQueue = CurrentQueue.OrderBy(_ => Random.Shared.Next()).ToList();

        string? lastId = SettingsService.Shared.Read(d => d.LastPlayedLocalTrackId);
        var activeList = IsShuffleActive ? ShuffledQueue : CurrentQueue;
        int targetIdx = activeList.FindIndex(t => t.Id == lastId);
        if (targetIdx < 0) targetIdx = 0;

        CurrentIndex = targetIdx;
        CurrentTrack = activeList[targetIdx];
        PlayCurrentTrack();
    }

    public void PlayEphemeralTrack(LocalTrack track, PlaybackEngineMode currentEngineMode)
    {
        if (EphemeralSnapshot is null)
        {
            double prevTime = currentEngineMode == PlaybackEngineMode.Offline ? GetCurrentTime() : 0.0;
            EphemeralSnapshot = new EphemeralResumeSnapshot(currentEngineMode, CurrentTrack, prevTime);
        }

        EphemeralTrack = track;
        PauseOnlineRequested?.Invoke();

        if (!OpenAudioFile(track.FilePath))
            return;

        if (track.CueStartTime > 0.0)
        {
            if (_useMpv)
            {
                MpvAudioEngine.Shared.Seek(track.CueStartTime);
            }
            else
            {
                lock (_playerLock)
                {
                    if (_reader is not null)
                    {
                        double clamped = Math.Clamp(track.CueStartTime, 0.0, Math.Max(0.0, _reader.TotalTime.TotalSeconds));
                        _reader.CurrentTime = TimeSpan.FromSeconds(clamped);
                    }
                }
            }
        }

        ApplyConfiguredVolume();
        StartOutput();
        HistoryManager.Shared.TrackDidStartOffline(track);
        BroadcastPlaybackState(0.0);
    }

    public void UpdateEphemeralTrackMetadata(string id, string title, string artist, string album, double duration)
    {
        if (EphemeralTrack is null || EphemeralTrack.Id != id) return;
        if (!string.IsNullOrEmpty(title)) EphemeralTrack.Title = title;
        if (!string.IsNullOrEmpty(artist)) EphemeralTrack.Artist = artist;
        if (!string.IsNullOrEmpty(album)) EphemeralTrack.Album = album;
        if (duration > 0) EphemeralTrack.Duration = duration;
        BroadcastPlaybackState(GetCurrentTime());
    }

    public void ClearEphemeralState()
    {
        EphemeralTrack = null;
        EphemeralSnapshot = null;
    }

    public void FinishEphemeralPlaybackPaused()
    {
        PauseOutput();
        IsPlaying = false;

        var snapshot = EphemeralSnapshot;
        EphemeralTrack = null;
        EphemeralSnapshot = null;

        if (snapshot?.PreviousEngineMode == PlaybackEngineMode.Online)
        {
            DisposePlayer();
            RestoreOnlinePausedRequested?.Invoke();
            return;
        }

        if (snapshot?.PreviousOfflineTrack is { } prevTrack)
        {
            CurrentTrack = prevTrack;
            if (OpenAudioFile(prevTrack.FilePath))
            {
                double resumeTime = Math.Max(0.0, snapshot.PreviousOfflineTime);
                Seek(resumeTime);
                BroadcastPlaybackState(resumeTime);
            }
        }
        else
        {
            DisposePlayer();
            OfflineStateBroadcast?.Invoke(new PlaybackState
            {
                Title = "Not Playing",
                Artist = "Mooziac",
                IsPlaying = false,
                EngineMode = PlaybackEngineMode.Offline
            }, false);
        }
    }

    public void Play()
    {
        if (ActiveDisplayTrack is null)
        {
            PlayLastOrFirstTrack();
            return;
        }

        PauseOnlineRequested?.Invoke();

        lock (_playerLock)
        {
            if (((!_useMpv && _waveOut is null) || (_useMpv && _activeMpvGen < 0)) && ActiveDisplayTrack is not null)
            {
                if (!OpenAudioFile(ActiveDisplayTrack.FilePath)) return;
                ApplyConfiguredVolume();
            }
            StartOutput();
        }
        BroadcastPlaybackState(GetCurrentTime());
    }

    public void Pause(bool broadcastIfOffline = true)
    {
        PauseOutput();
        if (broadcastIfOffline)
            BroadcastPlaybackState(GetCurrentTime());
    }

    public void TogglePlayPause()
    {
        if (IsPlaying) Pause();
        else Play();
    }

    public void NextTrack()
    {
        if (EphemeralTrack is not null)
        {
            var snapshot = EphemeralSnapshot;
            EphemeralTrack = null;
            EphemeralSnapshot = null;
            if (snapshot?.PreviousEngineMode == PlaybackEngineMode.Online)
            {
                DisposePlayer();
                IsPlaying = false;
                SwitchToOnlineRequested?.Invoke();
                return;
            }
        }

        if (HasActivePlaylistContext())
        {
            PlaylistNextRequested?.Invoke();
            return;
        }

        var activeList = IsShuffleActive ? ShuffledQueue : CurrentQueue;
        if (activeList.Count == 0) return;

        if (CurrentIndex + 1 < activeList.Count)
        {
            CurrentIndex++;
            CurrentTrack = activeList[CurrentIndex];
            PlayCurrentTrack();
        }
        else if (RepeatMode == RepeatMode.One)
        {
            Seek(0);
            Play();
        }
        else
        {
            CurrentIndex = 0;
            CurrentTrack = activeList[0];
            PlayCurrentTrack();
        }
    }

    public void PreviousTrack()
    {
        if (EphemeralTrack is not null)
        {
            if (GetCurrentTime() > 3.0)
            {
                Seek(0);
                return;
            }
            var snapshot = EphemeralSnapshot;
            EphemeralTrack = null;
            EphemeralSnapshot = null;
            if (snapshot?.PreviousEngineMode == PlaybackEngineMode.Online)
            {
                DisposePlayer();
                IsPlaying = false;
                SwitchToOnlineRequested?.Invoke();
                return;
            }
            if (snapshot?.PreviousOfflineTrack is { } prev)
            {
                CurrentTrack = prev;
                PlayCurrentTrack();
                return;
            }
        }

        if (GetCurrentTime() > 3.0)
        {
            Seek(0);
            return;
        }

        if (HasActivePlaylistContext())
        {
            PlaylistPreviousRequested?.Invoke();
            return;
        }

        var activeList = IsShuffleActive ? ShuffledQueue : CurrentQueue;
        if (activeList.Count == 0) return;

        if (CurrentIndex > 0)
        {
            CurrentIndex--;
            CurrentTrack = activeList[CurrentIndex];
            PlayCurrentTrack();
        }
        else
        {
            Seek(0);
        }
    }

    public void Seek(double seconds)
    {
        double offset = ActiveDisplayTrack?.CueStartTime ?? 0.0;
        double relative = Math.Max(0.0, seconds);
        if (_useMpv)
        {
            MpvAudioEngine.Shared.Seek(offset + relative);
        }
        else
        {
            lock (_playerLock)
            {
                if (_reader is null) return;
                double clamped = Math.Clamp(offset + relative, 0.0, Math.Max(0.0, _reader.TotalTime.TotalSeconds));
                _reader.CurrentTime = TimeSpan.FromSeconds(clamped);
            }
        }
        BroadcastPlaybackState(relative);
    }

    public void FastForward(double seconds = 10.0)
    {
        double curr = GetCurrentTime();
        double dur = GetDuration();
        if (dur > 5.0 && curr + seconds >= dur - 1.0)
        {
            if (RepeatMode == RepeatMode.One) Seek(0);
            else if (HasActivePlaylistContext()) PlaylistNextRequested?.Invoke();
            else NextTrack();
            return;
        }
        Seek(Math.Min(dur > 0 ? dur : curr + seconds, curr + seconds));
    }

    public void Rewind(double seconds = 10.0)
    {
        Seek(Math.Max(0.0, GetCurrentTime() - seconds));
    }

    public void SetRepeatMode(RepeatMode mode)
    {
        RepeatMode = mode;
        BroadcastPlaybackState(GetCurrentTime());
    }

    public void SetShuffleState(bool active)
    {
        IsShuffleActive = active;
        if (active)
        {
            ShuffledQueue = CurrentQueue.OrderBy(_ => Random.Shared.Next()).ToList();
            if (CurrentTrack is not null)
            {
                int idx = ShuffledQueue.FindIndex(t => t.Equals(CurrentTrack));
                if (idx >= 0) CurrentIndex = idx;
            }
        }
        else if (CurrentTrack is not null)
        {
            int idx = CurrentQueue.FindIndex(t => t.Equals(CurrentTrack));
            if (idx >= 0) CurrentIndex = idx;
        }
        BroadcastPlaybackState(GetCurrentTime());
    }

    public void SetVolume(float volume)
    {
        _currentVolume = Math.Clamp(volume, 0.0f, 1.0f);
        if (_useMpv)
        {
            MpvAudioEngine.Shared.SetVolume(_currentVolume);
        }
        lock (_playerLock)
        {
            if (_volumeProvider is not null)
                _volumeProvider.Volume = _currentVolume;
        }
    }

    public double GetCurrentTime()
    {
        double offset = ActiveDisplayTrack?.CueStartTime ?? 0.0;
        if (_useMpv)
        {
            double mpvSec = MpvAudioEngine.Shared.GetPosition();
            if (double.IsNaN(mpvSec) || double.IsInfinity(mpvSec)) return 0.0;
            return Math.Max(0.0, mpvSec - offset);
        }
        lock (_playerLock)
        {
            if (_reader is null) return 0.0;
            double sec = _reader.CurrentTime.TotalSeconds;
            if (double.IsNaN(sec) || double.IsInfinity(sec)) return 0.0;
            return Math.Max(0.0, sec - offset);
        }
    }

    public double GetDuration()
    {
        if (ActiveDisplayTrack is { Duration: > 0 } t) return t.Duration;
        if (_useMpv)
        {
            double mpvDur = MpvAudioEngine.Shared.GetDuration();
            if (double.IsFinite(mpvDur) && mpvDur > 0) return mpvDur;
        }
        lock (_playerLock)
        {
            if (_reader is null) return 0.0;
            double sec = _reader.TotalTime.TotalSeconds;
            return double.IsNaN(sec) || double.IsInfinity(sec) ? 0.0 : sec;
        }
    }

    public void ToggleLike()
    {
        if (ActiveDisplayTrack is not { } track) return;
        LocalLibraryManager.Shared.ToggleLike(track.Id);
    }

    public void UpdateLikedState(bool isLiked)
    {
        if (EphemeralTrack is not null)
        {
            EphemeralTrack.IsLiked = isLiked;
            BroadcastPlaybackState(GetCurrentTime());
            return;
        }
        if (CurrentTrack is not null)
        {
            CurrentTrack.IsLiked = isLiked;
            BroadcastPlaybackState(GetCurrentTime());
        }
    }

    private void PlayCurrentTrack()
    {
        if (CurrentTrack is not { } track) return;

        SettingsService.Shared.Update(d =>
        {
            d.LastPlayedLocalTrackId = track.Id;
            d.LastPlayedLocalTrackTitle = track.Title;
        });

        PauseOnlineRequested?.Invoke();

        if (!OpenAudioFile(track.FilePath))
            return;

        if (track.CueStartTime > 0.0)
        {
            if (_useMpv)
            {
                MpvAudioEngine.Shared.Seek(track.CueStartTime);
            }
            else
            {
                lock (_playerLock)
                {
                    if (_reader is not null)
                    {
                        double clamped = Math.Clamp(track.CueStartTime, 0.0, Math.Max(0.0, _reader.TotalTime.TotalSeconds));
                        _reader.CurrentTime = TimeSpan.FromSeconds(clamped);
                    }
                }
            }
        }

        ApplyConfiguredVolume();
        StartOutput();
        HistoryManager.Shared.TrackDidStartOffline(track);
        BroadcastPlaybackState(0.0);
    }

    public bool PlayStreamUri(
        string trackId,
        string pathOrUrl,
        string title,
        string artist,
        string artworkUrl,
        double durationSec,
        bool autoplay = true,
        IReadOnlyDictionary<string, string>? headers = null)
    {
        if (string.IsNullOrWhiteSpace(pathOrUrl)) return false;

        var streamTrack = new LocalTrack(
            id: trackId,
            title: string.IsNullOrWhiteSpace(title) ? "Mooziac Stream" : title,
            artist: artist ?? "",
            filePath: pathOrUrl,
            album: "",
            duration: Math.Max(0.0, durationSec),
            artworkPath: string.IsNullOrWhiteSpace(artworkUrl) ? null : artworkUrl,
            lrcPath: null,
            isLiked: Mooziac.Services.Library.LikedSongsManager.Shared.IsLiked(trackId),
            dateAdded: DateTimeOffset.UtcNow,
            ytVideoId: trackId);

        ClearEphemeralState();
        CurrentQueue = [streamTrack];
        ShuffledQueue = [streamTrack];
        CurrentIndex = 0;
        CurrentTrack = streamTrack;
        PauseOnlineRequested?.Invoke();

        if (!OpenAudioFile(pathOrUrl, headers))
            return false;

        ApplyConfiguredVolume();
        if (autoplay)
            StartOutput();
        else
            IsPlaying = false;

        BroadcastPlaybackState(0.0);
        return true;
    }

    private bool OpenAudioFile(string filePath, IReadOnlyDictionary<string, string>? headers = null)
    {
        DisposePlayer();
        bool isHttp = filePath.StartsWith("http://", StringComparison.OrdinalIgnoreCase)
            || filePath.StartsWith("https://", StringComparison.OrdinalIgnoreCase);
        if (!isHttp && !File.Exists(filePath)) return false;

        // Primary: LastWave-style native libmpv (FLAC 24-bit, Opus/WebM, AAC/M4A, HLS, HTTP reconnect, WASAPI).
        // LoadFile dispatches onto libmpv's dedicated background command thread so the UI never freezes on song start.
        if (MpvAudioEngine.Shared.IsAvailable)
        {
            _useMpv = true;
            _activeMpvGen = MpvAudioEngine.Shared.LoadFile(filePath, autoplay: false, headers: headers);
            SyncMpvEqualizer();
            return _activeMpvGen >= 0;
        }
        // If not initialized yet, initialize on a background worker so the first play doesn't stall the UI thread.
        if (MpvAudioEngine.Shared.EnsureInitialized())
        {
            _useMpv = true;
            _activeMpvGen = MpvAudioEngine.Shared.LoadFile(filePath, autoplay: false, headers: headers);
            SyncMpvEqualizer();
            return _activeMpvGen >= 0;
        }
        _useMpv = false;

        lock (_playerLock)
        {
            try
            {
                string ext = isHttp ? "" : Path.GetExtension(filePath).ToLowerInvariant();
                WaveStream reader = !isHttp && ext is ".wav" or ".aiff" or ".aif"
                    ? new AudioFileReader(filePath)
                    : new MediaFoundationReader(filePath);

                ISampleProvider sampleProvider = EqualizerEngine.Shared.Wrap(reader.ToSampleProvider());
                var volProvider = new VolumeSampleProvider(sampleProvider)
                {
                    Volume = _currentVolume
                };

                var waveOut = new WaveOutEvent { DesiredLatency = 100 };
                waveOut.PlaybackStopped += OnWaveOutPlaybackStopped;
                waveOut.Init(volProvider);

                _reader = reader;
                _volumeProvider = volProvider;
                _waveOut = waveOut;
                return true;
            }
            catch (Exception ex)
            {
                string host = isHttp && Uri.TryCreate(filePath, UriKind.Absolute, out var u) ? u.Host : Path.GetExtension(filePath);
                Mooziac.Core.Services.Bridge.BridgeIssueLogger.Shared.Error("AUDIO", $"OpenAudioFile failed ({host}): {ex.GetType().Name}: {ex.Message}");
                DisposePlayer();
                return false;
            }
        }
    }

    private void ApplyConfiguredVolume()
    {
        float vol = AppVolumeManager.Shared.IsAppVolumeOnly
            ? AppVolumeManager.Shared.MediaVolume
            : 1.0f;
        if (AppVolumeManager.Shared.IsLoudnessNormalizationEnabled)
            vol = Math.Clamp(vol * AppVolumeManager.Shared.CurrentLoudnessAttenuation, 0.0f, 1.0f);
        SetVolume(vol);
    }

    private void StartOutput()
    {
        lock (_playerLock)
        {
            _intentionalStop = false;
            _lastStartMonotonicSec = PlaybackState.CurrentMonotonicSeconds();
            if (_useMpv)
                MpvAudioEngine.Shared.Play();
            else
                _waveOut?.Play();
            IsPlaying = true;
            _tickTimer?.Start();
        }
    }

    private void PauseOutput()
    {
        lock (_playerLock)
        {
            _intentionalStop = true;
            if (_useMpv)
                MpvAudioEngine.Shared.Pause();
            else
                _waveOut?.Pause();
            IsPlaying = false;
            _tickTimer?.Stop();
        }
    }

    private void DisposePlayer()
    {
        lock (_playerLock)
        {
            _intentionalStop = true;
            _tickTimer?.Stop();
            if (_useMpv)
            {
                _activeMpvGen = -1;
                MpvAudioEngine.Shared.Stop();
            }
            if (_waveOut is not null)
            {
                _waveOut.PlaybackStopped -= OnWaveOutPlaybackStopped;
                try { _waveOut.Stop(); } catch { }
                try { _waveOut.Dispose(); } catch { }
                _waveOut = null;
            }
            _volumeProvider = null;
            if (_reader is not null)
            {
                try { _reader.Dispose(); } catch { }
                _reader = null;
            }
        }
    }

    private void OnMpvTrackEnded(int gen)
    {
        lock (_playerLock)
        {
            if (!_useMpv || _intentionalStop || gen != _activeMpvGen) return;
        }
        HandleTrackStoppedOrEnded(null);
    }

    private void OnMpvPlaybackError(int gen, int errorCode)
    {
        lock (_playerLock)
        {
            if (!_useMpv || _intentionalStop || gen != _activeMpvGen) return;
        }
        var stoppedTrack = CurrentTrack;
        string vid = stoppedTrack?.YtVideoId ?? stoppedTrack?.Id ?? "";
        Mooziac.Core.Services.Bridge.BridgeIssueLogger.Shared.Error(
            "MPV",
            $"libmpv end-file error code={errorCode} on vid={vid}");
        void StopUi()
        {
            IsPlaying = false;
            _tickTimer?.Stop();
            BroadcastPlaybackState(GetCurrentTime());
            if (!string.IsNullOrEmpty(vid))
                MpvStreamErrorFallbackRequested?.Invoke(vid, errorCode);
        }
        if (_dispatcher is not null && !_dispatcher.HasThreadAccess) _dispatcher.TryEnqueue(StopUi);
        else StopUi();
    }

    private void OnWaveOutPlaybackStopped(object? sender, StoppedEventArgs e)
    {
        lock (_playerLock)
        {
            if (_useMpv || _intentionalStop || !ReferenceEquals(sender, _waveOut)) return;
        }
        HandleTrackStoppedOrEnded(e.Exception);
    }

    private void HandleTrackStoppedOrEnded(Exception? stopEx)
    {
        double elapsed = PlaybackState.CurrentMonotonicSeconds() - _lastStartMonotonicSec;
        double pos = GetCurrentTime();
        double dur = GetDuration();
        var stoppedTrack = CurrentTrack;

        void HandleEnded()
        {
            IsPlaying = false;
            _tickTimer?.Stop();

            if (stopEx is not null)
            {
                Mooziac.Core.Services.Bridge.BridgeIssueLogger.Shared.Error(
                    "AUDIO",
                    $"WaveOut stopped with exception on vid={stoppedTrack?.YtVideoId ?? stoppedTrack?.Id}: {stopEx.GetType().Name}: {stopEx.Message}");
                BroadcastPlaybackState(pos);
                return;
            }

            // Anti-loop guard: never auto-skip on a premature stop (< 2s played of a >5s or unknown-length track).
            // This prevents corrupt/short cached files from triggering an infinite rapid-fire skip & download storm.
            if (elapsed < 2.0 && pos < 2.0 && (dur <= 0 || dur > 5.0))
            {
                string fp = stoppedTrack?.FilePath ?? "";
                Mooziac.Core.Services.Bridge.BridgeIssueLogger.Shared.Warn(
                    "AUDIO",
                    $"Premature stop after {elapsed:F2}s (pos={pos:F2}s/{dur:F1}s) on vid={stoppedTrack?.YtVideoId ?? stoppedTrack?.Id} — stopping auto-advance");
                if (!string.IsNullOrEmpty(fp) && fp.Contains("media_cache", StringComparison.OrdinalIgnoreCase) && File.Exists(fp))
                {
                    try
                    {
                        File.Delete(fp);
                        Mooziac.Core.Services.Bridge.BridgeIssueLogger.Shared.Warn("DISK_CACHE", $"Evicted suspect cached file: {Path.GetFileName(fp)}");
                    }
                    catch { }
                }
                BroadcastPlaybackState(pos);
                return;
            }

            if (EphemeralTrack is not null)
            {
                if (RepeatMode == RepeatMode.One)
                {
                    Seek(0);
                    Play();
                }
                else
                {
                    FinishEphemeralPlaybackPaused();
                }
                return;
            }

            if (RepeatMode == RepeatMode.One)
            {
                Seek(0);
                Play();
                return;
            }

            if (HasActivePlaylistContext())
                PlaylistNextRequested?.Invoke();
            else if (Mooziac.Services.Bridge.BridgePlayerEngine.Shared.IsActive)
                _ = Mooziac.Services.Bridge.BridgePlayerEngine.Shared.PlayNextAsync();
            else if (CurrentIndex >= (IsShuffleActive ? ShuffledQueue.Count : CurrentQueue.Count) - 1
                     && Mooziac.Services.Playback.SmartRadioService.Shared.IsEnabled
                     && ActiveDisplayTrack?.YtVideoId is { Length: > 0 } vid)
            {
                _ = Task.Run(async () =>
                {
                    var next = await Mooziac.Services.Playback.SmartRadioService.Shared.FetchSuggestionsAsync(vid);
                    var pick = next.FirstOrDefault();
                    if (pick is not null)
                    {
                        Mooziac.Services.Playback.NowPlayingManager.Shared.Enqueue(() =>
                            _ = Mooziac.Services.Playback.NowPlayingManager.Shared.PlayOnlineVideoIdAsync(
                                pick.VideoId, pick.Title, pick.Artist, pick.ArtworkUrl, autoplay: true));
                    }
                    else
                    {
                        _dispatcher?.TryEnqueue(NextTrack);
                    }
                });
            }
            else
                NextTrack();
        }

        if (_dispatcher is not null && !_dispatcher.HasThreadAccess)
            _dispatcher.TryEnqueue(HandleEnded);
        else
            HandleEnded();
    }

    private void SyncCurrentIndexWithActiveList()
    {
        var list = IsShuffleActive ? ShuffledQueue : CurrentQueue;
        if (CurrentTrack is not null)
        {
            int idx = list.FindIndex(t => t.Equals(CurrentTrack));
            if (idx >= 0) CurrentIndex = idx;
        }
    }

    public void BroadcastPlaybackState(double currentTime)
    {
        if (ActiveDisplayTrack is not { } track) return;
        double dur = GetDuration();

        var state = new PlaybackState
        {
            Title = track.Title,
            Artist = track.Artist,
            Album = track.Album,
            ArtworkUrl = track.ArtworkPath is { Length: > 0 } ap ? new Uri(ap).AbsoluteUri : string.Empty,
            IsPlaying = IsPlaying,
            CurrentTime = currentTime,
            Duration = dur,
            PageUrl = new Uri(track.FilePath).AbsoluteUri,
            VideoId = !string.IsNullOrEmpty(track.YtVideoId) ? track.YtVideoId : track.Id,
            TrackId = track.Id,
            HostTimestampSec = PlaybackState.CurrentMonotonicSeconds(),
            PlaybackRate = IsPlaying ? 1.0 : 0.0,
            IsLiked = track.IsLiked,
            IsShuffleOn = IsShuffleActive,
            IsRepeatOn = RepeatMode != RepeatMode.Off,
            RepeatMode = RepeatMode,
            EngineMode = PlaybackEngineMode.Offline
        };

        bool isNewTrack = !string.Equals(_lastArtworkTrackId, track.Id, StringComparison.Ordinal);
        if (isNewTrack) _lastArtworkTrackId = track.Id;
        OfflineStateBroadcast?.Invoke(state, isNewTrack);
    }

    public void Dispose()
    {
        DisposePlayer();
        MpvAudioEngine.Shared.Dispose();
    }
}
