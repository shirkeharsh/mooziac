using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.UI.Dispatching;
using Mooziac.Core.Models;
using Mooziac.Core.Services.ListenTogether;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Settings;
using Mooziac.Core.Support;
using Mooziac.Services.Library;
using Mooziac.Services.Playback;

namespace Mooziac.Services.Integrations;

/// <summary>
/// Real-time Listen Together ("Lounge") client matching Cloudflare Worker REST + WebSocket sync protocol.
/// Mirrors ListenTogetherManager.swift end-to-end.
/// </summary>
public sealed class ListenTogetherManager : IDisposable
{
    private static readonly Lazy<ListenTogetherManager> LazyInstance = new(() => new ListenTogetherManager());
    public static ListenTogetherManager Shared => LazyInstance.Value;

    private const string DefaultCloudBaseUrl = "https://mooziac.pages.dev/api/jam";
    private const string PagesPublicHost = "mooziac.pages.dev";
    private const string LocalDevServerUrl = "http://127.0.0.1:8787";
    private static readonly string[] CloudflareEdgeIps = ["104.21.84.76", "172.67.188.166"];

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };

    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(5) };
    private readonly SemaphoreSlim _sendLock = new(1, 1);

    private ClientWebSocket? _ws;
    private HttpMessageInvoker? _wsInvoker;
    private CancellationTokenSource? _wsCts;
    private DispatcherQueue? _uiDispatcher;
    private global::System.Threading.Timer? _pingTimer;
    private global::System.Threading.Timer? _driftTimer;
    private global::System.Threading.Timer? _trackDebounceTimer;
    private global::System.Threading.Timer? _pendingLoadFallbackTimer;
    private CancellationTokenSource? _reconnectCts;

    private string? _resolvedBaseUrl;
    private string? _activeEdgeIp;
    private string? _activeRoomCode;
    private string _activeDisplayName = "Listener";
    private bool _isIntentionalDisconnect;
    private int _reconnectAttempt;

    private double _clockOffsetMs;
    private double _bestRttMs = double.MaxValue;
    private DateTime _suppressOutboundUntilUtc = DateTime.MinValue;
    private DateTime _lastJoinTimestampUtc = DateTime.MinValue;
    private DateTime _lastRemoteSeekUtc = DateTime.MinValue;
    private DateTime _lastPublishedTrackUtc = DateTime.MinValue;
    private DateTime _pendingTrackLoadUtc = DateTime.MinValue;
    private string? _lastAppliedTrackVideoId;
    private string? _pendingTrackLoadVideoId;
    private string? _lastPublishedTrackVideoId;
    private bool _lastPublishedPlaying;

    public JamConnectionState Connection { get; private set; } = JamConnectionState.Idle;
    public JamConnectionKind ConnectionState => Connection.Kind;
    public JamRoomState? RoomState { get; private set; }

    public bool IsInRoom => RoomState is not null && Connection.Kind == JamConnectionKind.Connected;
    public bool IsConnectingOrPending => Connection.Kind is JamConnectionKind.Connecting or JamConnectionKind.Reconnecting;
    public bool PendingApproval { get; private set; }
    public string? ActiveCode => RoomState?.Code ?? Connection.ActiveCode;

    public bool IsHost
    {
        get
        {
            if (RoomState?.Participants is null) return false;
            var me = RoomState.Participants.FirstOrDefault(p => p.ClientId == ClientId);
            return me?.IsHost ?? false;
        }
    }

    public bool IsQueueOnlyMode => RoomState?.QueueOnly == true;
    public bool IsGuestControlLocked => IsInRoom && !IsHost && (RoomState?.IsLocked == true || IsQueueOnlyMode);
    public bool HasVotedSkip => RoomState?.SkipVotes?.Contains(ClientId, StringComparer.Ordinal) == true;
    public int SkipVoteCount => RoomState?.SkipVotes?.Count ?? 0;
    public int ParticipantCount => RoomState?.Participants?.Count ?? 0;
    public int PendingRequestCount => RoomState?.PendingRequests?.Count ?? 0;

    public bool HasAcceptedPrivacyNotice
    {
        get => SettingsService.Shared.Read(d => d.JamPrivacyAccepted);
        set => SettingsService.Shared.Update(d => d.JamPrivacyAccepted = value, "jamPrivacyAccepted");
    }

    public string ServerBaseUrl => SettingsService.Shared.Read(d =>
        string.IsNullOrWhiteSpace(d.JamServerUrl) ? "https://mooziac.pages.dev/api/jam" : d.JamServerUrl.TrimEnd('/'));

    public string ClientId => SettingsService.Shared.Read(d => d.JamClientId);

    public string DisplayName
    {
        get
        {
            string n = SettingsService.Shared.Read(d => d.JamDisplayName).Trim();
            if (!string.IsNullOrEmpty(n)) return n;
            string acc = (SettingsService.Shared.Read(d => d.AccountDisplayIdentity) ?? "").Trim();
            return !string.IsNullOrEmpty(acc) ? acc : Environment.UserName;
        }
        set => SettingsService.Shared.Update(d => d.JamDisplayName = CleanDisplayName(value), "jamDisplayName");
    }

    public event Action<JamRoomState?>? StateChanged;
    public event Action<string>? ToastRequested;
    public event Action<string, string, string>? ReactionReceived; // emoji, kind, fromName

    private ListenTogetherManager()
    {
        _http.DefaultRequestHeaders.UserAgent.ParseAdd("Mooziac-Windows/1.0");
        var nm = NowPlayingManager.Shared;
        nm.IsListenTogetherRoomActive = () => IsInRoom;
        nm.ListenTogetherPlayPauseMirrorRequested += isPlaying =>
        {
            if (isPlaying) PublishPlay();
            else PublishPause();
        };
        nm.ListenTogetherSeekMirrorRequested += PublishSeek;
        nm.ListenTogetherSkipNextRequested = SkipToNextInRoom;
        nm.ListenTogetherSkipPreviousRequested = SkipToPreviousInRoom;
        nm.ListenTogetherPublishOfflineTrack = (track, _) => PlayAndPublishLocalTrackInRoom(track);
        nm.StateChanged += HandleLocalPlaybackStateChanged;
    }

    public void AttachUiDispatcher(DispatcherQueue? dispatcher)
    {
        if (dispatcher is not null)
            _uiDispatcher = dispatcher;
    }

    public void AcceptPrivacyNotice()
    {
        HasAcceptedPrivacyNotice = true;
        NotifyStateChanged();
    }

    public string InviteWebUrl(string? code = null)
    {
        string c = code ?? ActiveCode ?? "";
        return string.IsNullOrEmpty(c) ? "" : ListenTogetherLogic.InviteWebUrl(c, DisplayName);
    }

    public string InviteDeepLink(string? code = null)
    {
        string c = code ?? ActiveCode ?? "";
        return string.IsNullOrEmpty(c) ? "" : ListenTogetherLogic.InviteDeepLink(c, DisplayName);
    }

    public void RunWithOutboundSuppression(double durationSec, Action work)
    {
        _suppressOutboundUntilUtc = MaxDate(_suppressOutboundUntilUtc, DateTime.UtcNow.AddSeconds(durationSec));
        work();
    }

    private bool IsSuppressingOutbound =>
        DateTime.UtcNow < _suppressOutboundUntilUtc || NowPlayingManager.Shared.CurrentState.IsAd;

    public async Task<string?> CreateRoomAsync(string? displayName = null)
    {
        if (!string.IsNullOrWhiteSpace(displayName))
            DisplayName = displayName;
        string cleanName = CleanDisplayName(DisplayName);

        PendingApproval = false;
        Connection = new JamConnectionState(JamConnectionKind.Connecting);
        NotifyStateChanged();

        var seedTrack = await ResolveCurrentTrackForRoomAsync(cleanName);
        double seedPos = Math.Max(0.0, NowPlayingManager.Shared.CurrentState.GetAccurateTime());
        bool seedPlaying = NowPlayingManager.Shared.CurrentState.IsPlaying && seedTrack is not null;

        var payload = new Dictionary<string, object?>
        {
            ["hostClientId"] = ClientId,
            ["hostName"] = cleanName,
            ["isPlaying"] = seedPlaying,
            ["positionSec"] = seedPos
        };
        if (seedTrack is not null)
            payload["currentTrack"] = seedTrack;

        string json = JsonSerializer.Serialize(payload, JsonOptions);
        _activeEdgeIp = null;
        string baseUrl = ServerBaseUrl;
        bool isCloudDefault = IsCloudPagesHost(baseUrl);

        JamCreateRoomResponse? created = null;
        string? cloudError = null;

        // 1) Try direct cloud URL
        try
        {
            using var content = new StringContent(json, Encoding.UTF8, "application/json");
            using var resp = await _http.PostAsync($"{baseUrl}/rooms", content);
            string body = await resp.Content.ReadAsStringAsync();
            if (resp.IsSuccessStatusCode)
            {
                created = JsonSerializer.Deserialize<JamCreateRoomResponse>(body, JsonOptions);
                if (created is not null && !string.IsNullOrWhiteSpace(created.Code))
                    _resolvedBaseUrl = baseUrl;
            }
            else
            {
                cloudError = $"HTTP {(int)resp.StatusCode}";
            }
        }
        catch (Exception ex)
        {
            cloudError = ex.Message;
        }

        // 2) If direct mooziac.pages.dev failed (ISP DNS/SNI reset), connect directly via Cloudflare Edge IP + SNI
        if (created is null && isCloudDefault)
        {
            foreach (string edgeIp in CloudflareEdgeIps)
            {
                try
                {
                    using var edgeHttp = CreateEdgeHttpClient(edgeIp);
                    using var content = new StringContent(json, Encoding.UTF8, "application/json");
                    using var resp = await edgeHttp.PostAsync($"{baseUrl}/rooms", content);
                    string body = await resp.Content.ReadAsStringAsync();
                    if (resp.IsSuccessStatusCode)
                    {
                        created = JsonSerializer.Deserialize<JamCreateRoomResponse>(body, JsonOptions);
                        if (created is not null && !string.IsNullOrWhiteSpace(created.Code))
                        {
                            _resolvedBaseUrl = baseUrl;
                            _activeEdgeIp = edgeIp;
                            break;
                        }
                    }
                    else
                    {
                        cloudError ??= $"HTTP {(int)resp.StatusCode}";
                    }
                }
                catch (Exception ex)
                {
                    cloudError ??= ex.Message;
                }
            }
        }

        // 3) Best-effort local dev worker only if running locally; never overwrite the cloud error if local port 8787 is closed
        if (created is null && !baseUrl.StartsWith(LocalDevServerUrl, StringComparison.OrdinalIgnoreCase))
        {
            try
            {
                using var localHttp = new HttpClient { Timeout = TimeSpan.FromMilliseconds(1500) };
                using var content = new StringContent(json, Encoding.UTF8, "application/json");
                using var resp = await localHttp.PostAsync($"{LocalDevServerUrl}/rooms", content);
                string body = await resp.Content.ReadAsStringAsync();
                if (resp.IsSuccessStatusCode)
                {
                    var localCreated = JsonSerializer.Deserialize<JamCreateRoomResponse>(body, JsonOptions);
                    if (localCreated is not null && !string.IsNullOrWhiteSpace(localCreated.Code))
                    {
                        created = localCreated;
                        _resolvedBaseUrl = LocalDevServerUrl;
                        _activeEdgeIp = null;
                    }
                }
            }
            catch { }
        }

        if (created is null || string.IsNullOrWhiteSpace(created.Code))
        {
            string msg = string.IsNullOrWhiteSpace(cloudError) ? "Jam server unreachable" : cloudError;
            Connection = new JamConnectionState(JamConnectionKind.Failed, ErrorMessage: msg);
            NotifyStateChanged();
            ToastRequested?.Invoke($"Could not start Lounge: {msg}");
            return null;
        }

        string code = created.Code.Trim().ToUpperInvariant();
        if (created.State is not null)
            RoomState = created.State.SanitizingVideoIds();

        _activeRoomCode = code;
        _activeDisplayName = cleanName;
        _isIntentionalDisconnect = false;
        _reconnectAttempt = 0;
        _lastJoinTimestampUtc = DateTime.UtcNow;
        Connection = new JamConnectionState(JamConnectionKind.Connecting, code);
        NotifyStateChanged();

        await ConnectWebSocketAsync(code, cleanName, seedTrack, seedPos, seedPlaying);
        return code;
    }

    public async Task<JamRoomState?> FetchRoomPreviewAsync(string code)
    {
        try
        {
            var json = await _http.GetStringAsync($"{ServerBaseUrl}/rooms/{Uri.EscapeDataString(code)}");
            return JsonSerializer.Deserialize<JamServerEnvelope>(json, JsonOptions)?.State?.SanitizingVideoIds();
        }
        catch (Exception ex) when (ex is HttpRequestException or OperationCanceledException or JsonException)
        {
            return null;
        }
    }

    public async Task JoinRoomAsync(string codeOrUrl, string? displayName = null)
    {
        if (!string.IsNullOrWhiteSpace(displayName))
            DisplayName = displayName;
        string cleanName = CleanDisplayName(DisplayName);

        var link = ListenTogetherLogic.ExtractInviteLinkInfo(codeOrUrl);
        if (link is null)
        {
            Connection = new JamConnectionState(JamConnectionKind.Failed, ErrorMessage: "Invalid room code or invite link");
            NotifyStateChanged();
            ToastRequested?.Invoke("Invalid room code or invite link");
            return;
        }

        _resolvedBaseUrl = ServerBaseUrl;
        _activeRoomCode = link.Code;
        _activeDisplayName = cleanName;
        _isIntentionalDisconnect = false;
        _reconnectAttempt = 0;
        PendingApproval = false;
        _lastJoinTimestampUtc = DateTime.UtcNow;

        Connection = new JamConnectionState(JamConnectionKind.Connecting, link.Code);
        NotifyStateChanged();

        var (exists, verifyErr) = await VerifyRoomExistsAsync(link.Code);
        if (!exists)
        {
            string errMsg = verifyErr ?? "Room not found";
            Connection = new JamConnectionState(JamConnectionKind.Failed, link.Code, errMsg);
            NotifyStateChanged();
            ToastRequested?.Invoke(errMsg);
            return;
        }

        await ConnectWebSocketAsync(link.Code, cleanName, null, 0.0, false);
    }

    private async Task<(bool Exists, string? ErrorMessage)> VerifyRoomExistsAsync(string code)
    {
        string baseUrl = ServerBaseUrl;
        string? lastErr = null;

        async Task<(bool Done, bool Exists, int? StatusCode, string? Err)> TryGetAsync(HttpClient client, string targetBase)
        {
            try
            {
                using var resp = await client.GetAsync($"{targetBase}/rooms/{Uri.EscapeDataString(code)}");
                if (resp.IsSuccessStatusCode) return (true, true, (int)resp.StatusCode, null);
                if ((int)resp.StatusCode == 404) return (true, false, 404, "Room not found");
                return (false, false, (int)resp.StatusCode, $"HTTP {(int)resp.StatusCode}");
            }
            catch (Exception ex)
            {
                return (false, false, null, ex.Message);
            }
        }

        if (_activeEdgeIp is { } cachedIp && IsCloudPagesHost(baseUrl))
        {
            using var edgeHttp = CreateEdgeHttpClient(cachedIp);
            var r = await TryGetAsync(edgeHttp, baseUrl);
            if (r.Done) return (r.Exists, r.Err);
            lastErr = r.Err;
        }

        var direct = await TryGetAsync(_http, baseUrl);
        if (direct.Done)
        {
            _resolvedBaseUrl = baseUrl;
            _activeEdgeIp = null;
            return (direct.Exists, direct.Err);
        }
        lastErr ??= direct.Err;

        if (IsCloudPagesHost(baseUrl))
        {
            foreach (string edgeIp in CloudflareEdgeIps)
            {
                using var edgeHttp = CreateEdgeHttpClient(edgeIp);
                var r = await TryGetAsync(edgeHttp, baseUrl);
                if (r.Done)
                {
                    _resolvedBaseUrl = baseUrl;
                    _activeEdgeIp = edgeIp;
                    return (r.Exists, r.Err);
                }
                lastErr ??= r.Err;
            }
        }

        return (false, lastErr ?? "Could not reach Lounge server");
    }

    public void LeaveRoom(string? toastMessage = null)
    {
        _isIntentionalDisconnect = true;
        _reconnectCts?.Cancel();
        _reconnectCts = null;
        StopTimers();
        CloseSocket();

        _activeRoomCode = null;
        _activeEdgeIp = null;
        _resolvedBaseUrl = null;
        _lastAppliedTrackVideoId = null;
        _pendingTrackLoadVideoId = null;
        _pendingTrackLoadUtc = DateTime.MinValue;
        _lastPublishedTrackVideoId = null;
        _lastPublishedTrackUtc = DateTime.MinValue;
        RoomState = null;
        PendingApproval = false;
        Connection = JamConnectionState.Idle;
        NotifyStateChanged();

        if (!string.IsNullOrEmpty(toastMessage))
            ToastRequested?.Invoke(toastMessage);
    }

    public void PublishPlay(double? positionSec = null)
    {
        if (!IsInRoom || IsSuppressingOutbound || IsGuestControlLocked) return;
        var msg = new Dictionary<string, object?>
        {
            ["type"] = "play",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName
        };
        if (positionSec.HasValue && double.IsFinite(positionSec.Value))
            msg["positionSec"] = Math.Max(0.0, positionSec.Value);
        SendCommand(msg);
    }

    public void PublishPause(double? positionSec = null)
    {
        if (!IsInRoom || IsSuppressingOutbound || IsGuestControlLocked) return;
        var msg = new Dictionary<string, object?>
        {
            ["type"] = "pause",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName
        };
        if (positionSec.HasValue && double.IsFinite(positionSec.Value))
            msg["positionSec"] = Math.Max(0.0, positionSec.Value);
        SendCommand(msg);
    }

    public void PublishSeek(double positionSec)
    {
        if (!IsInRoom || IsSuppressingOutbound || IsGuestControlLocked || !double.IsFinite(positionSec)) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "seek",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName,
            ["positionSec"] = Math.Max(0.0, positionSec)
        });
    }

    public void EnqueueTrack(JamTrackInfo track, bool playNext = false)
    {
        if (!IsInRoom || string.IsNullOrEmpty(track.VideoId)) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "enqueue",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName,
            ["track"] = track with { AddedBy = string.IsNullOrEmpty(track.AddedBy) ? DisplayName : track.AddedBy },
            ["playNext"] = playNext
        });
    }

    public void RemoveQueuedTrack(int index, string videoId = "")
    {
        if (!IsInRoom) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "removeFromQueue",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName,
            ["index"] = index,
            ["videoId"] = videoId
        });
    }

    public void ReorderQueuedTrack(int fromIndex, int toIndex)
    {
        if (!IsInRoom) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "reorderQueue",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName,
            ["fromIndex"] = fromIndex,
            ["toIndex"] = toIndex
        });
    }

    public void PlayQueuedTrack(int index)
    {
        if (!IsInRoom || IsGuestControlLocked) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "playQueueIndex",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName,
            ["index"] = index
        });
    }

    public bool SkipToNextInRoom()
    {
        if (!IsInRoom || IsGuestControlLocked) return false;
        if (RoomState?.Queue is null || RoomState.Queue.Count == 0) return false;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "skipNext",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName
        });
        return true;
    }

    public bool SkipToPreviousInRoom()
    {
        if (!IsInRoom || IsGuestControlLocked) return false;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "skipPrevious",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName
        });
        return true;
    }

    public void ToggleVoteSkip()
    {
        if (!IsInRoom) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "voteSkip",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName
        });
    }

    public void SendReaction(string emoji, string kind = "emoji")
    {
        if (!IsInRoom) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "reaction",
            ["clientId"] = ClientId,
            ["displayName"] = DisplayName,
            ["emoji"] = emoji,
            ["kind"] = kind
        });
    }

    public void SetRoomLocked(bool locked)
    {
        if (!IsInRoom || !IsHost) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "setLocked",
            ["clientId"] = ClientId,
            ["isLocked"] = locked
        });
    }

    public void SetQueueOnly(bool queueOnly)
    {
        if (!IsInRoom || !IsHost) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "setQueueOnly",
            ["clientId"] = ClientId,
            ["queueOnly"] = queueOnly
        });
    }

    public void ApproveJoin(string targetClientId)
    {
        if (!IsInRoom || !IsHost) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "approve",
            ["clientId"] = ClientId,
            ["targetClientId"] = targetClientId
        });
    }

    public void DenyJoin(string targetClientId)
    {
        if (!IsInRoom || !IsHost) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "deny",
            ["clientId"] = ClientId,
            ["targetClientId"] = targetClientId
        });
    }

    public void KickParticipant(string targetClientId)
    {
        if (!IsInRoom || !IsHost) return;
        SendCommand(new Dictionary<string, object?>
        {
            ["type"] = "kick",
            ["clientId"] = ClientId,
            ["targetClientId"] = targetClientId
        });
    }

    public void PlayAndPublishLocalTrackInRoom(LocalTrack track)
    {
        _ = Task.Run(async () =>
        {
            var resolved = await ResolveTrackForRoomAsync(track.Title, track.Artist, track.YtVideoId, "", track.Duration);
            if (resolved is null)
            {
                DispatchUi(() => ToastRequested?.Invoke("Couldn't match offline track for Lounge sync"));
                return;
            }

            RunOnUiOrDirect(() =>
            {
                CancelPendingTrackPublish();
                _lastPublishedTrackVideoId = resolved.VideoId;
                _lastPublishedTrackUtc = DateTime.UtcNow;
                _lastAppliedTrackVideoId = resolved.VideoId;
                RunWithOutboundSuppression(2.4, () =>
                {
                    _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(
                        resolved.VideoId, resolved.Title, resolved.Artist, resolved.ArtworkUrl, autoplay: true);
                });
                SendCommand(new Dictionary<string, object?>
                {
                    ["type"] = "setTrack",
                    ["clientId"] = ClientId,
                    ["displayName"] = DisplayName,
                    ["track"] = resolved,
                    ["positionSec"] = 0.0,
                    ["isPlaying"] = true
                });
            });
        });
    }

    public void ForceResyncNow()
    {
        if (!IsInRoom) return;
        SendPing();
        CancelPendingTrackPublish();
        _lastPublishedTrackVideoId = null;
        _lastPublishedTrackUtc = DateTime.MinValue;
        if (RoomState?.CurrentTrack is not { } track || string.IsNullOrEmpty(track.VideoId)) return;

        var nm = NowPlayingManager.Shared;
        nm.SwitchToOnlineMode();
        _ = nm.ClearNativeLoopJsAsync();
        string localVid = nm.CurrentState.VideoId;
        if (localVid != track.VideoId)
        {
            BeginRemoteTrackLoad(track, RoomState.IsPlaying);
        }
        else
        {
            SyncPlaybackPosition(RoomState, allowSeek: true, driftThreshold: 0.25);
        }
    }

    private void BeginRemoteTrackLoad(JamTrackInfo track, bool autoplay)
    {
        var nm = NowPlayingManager.Shared;
        CancelPendingTrackPublish();
        _lastAppliedTrackVideoId = track.VideoId;
        _pendingTrackLoadVideoId = track.VideoId;
        _pendingTrackLoadUtc = DateTime.UtcNow;

        _pendingLoadFallbackTimer?.Dispose();
        string expectedVid = track.VideoId;
        _pendingLoadFallbackTimer = new global::System.Threading.Timer(_ =>
        {
            DispatchUi(() =>
            {
                if (_pendingTrackLoadVideoId != expectedVid) return;
                _pendingTrackLoadVideoId = null;
                _pendingTrackLoadUtc = DateTime.MinValue;
                if (RoomState is { } latest && latest.CurrentTrack?.VideoId == expectedVid)
                    SyncPlaybackPosition(latest, allowSeek: true, driftThreshold: 0.45);
            });
        }, null, 1200, Timeout.Infinite);

        RunWithOutboundSuppression(2.4, () =>
        {
            nm.SwitchToOnlineMode();
            _ = nm.ClearNativeLoopJsAsync();
            PlaylistPlaybackController.Shared.ClearActiveContext();
            _ = nm.PlayOnlineVideoIdAsync(track.VideoId, track.Title, track.Artist, track.ArtworkUrl, autoplay);
        });
    }

    private void CancelPendingTrackPublish()
    {
        _trackDebounceTimer?.Dispose();
        _trackDebounceTimer = null;
    }

    private void HandleLocalPlaybackStateChanged(PlaybackState state)
    {
        if (!IsInRoom) return;
        if (state.EngineMode != PlaybackEngineMode.Online) return;
        if (string.IsNullOrEmpty(state.VideoId) || !StringHelpers.IsValidYouTubeVideoId(state.VideoId)) return;

        // Always clear pending remote track loads even during suppression or guest lock mode
        // so PerformDriftCheck() never stalls permanently.
        if (!string.IsNullOrEmpty(_pendingTrackLoadVideoId) && state.VideoId == _pendingTrackLoadVideoId)
        {
            _pendingTrackLoadVideoId = null;
            _pendingTrackLoadUtc = DateTime.MinValue;
            _pendingLoadFallbackTimer?.Dispose();
            _pendingLoadFallbackTimer = null;
            if (RoomState is { } rs)
                SyncPlaybackPosition(rs, allowSeek: true, driftThreshold: 0.45);
            return;
        }

        if (IsSuppressingOutbound || IsGuestControlLocked) return;

        var nm = NowPlayingManager.Shared;
        double nowMono = PlaybackState.CurrentMonotonicSeconds();
        // Guests must not overwrite the room via passive YouTube radio autoplay after a song ends.
        if (!IsHost && nm.LastTrackEndedSec > 0 && (nowMono - nm.LastTrackEndedSec) < 6.0)
            return;

        // Skip transient optimistic states with missing title during a skip.
        if ((nowMono - nm.LastOptimisticSkipSec) < 0.8 && (string.IsNullOrWhiteSpace(state.Title) || state.Title == "Not Playing"))
            return;

        if (state.VideoId == RoomState?.CurrentTrack?.VideoId)
        {
            _lastPublishedTrackVideoId = state.VideoId;
            return;
        }

        if (state.VideoId == _lastPublishedTrackVideoId &&
            state.IsPlaying == _lastPublishedPlaying &&
            (DateTime.UtcNow - _lastPublishedTrackUtc).TotalSeconds < 4.0)
        {
            return;
        }

        _lastPublishedTrackVideoId = state.VideoId;
        _lastPublishedTrackUtc = DateTime.UtcNow;
        _lastPublishedPlaying = state.IsPlaying;

        CancelPendingTrackPublish();
        var captured = state;
        _trackDebounceTimer = new global::System.Threading.Timer(_ =>
        {
            CancelPendingTrackPublish();
            if (!IsInRoom || IsSuppressingOutbound || IsGuestControlLocked) return;
            var latest = NowPlayingManager.Shared.CurrentState;
            if (latest.VideoId != captured.VideoId || latest.IsAd) return;
            var track = new JamTrackInfo(
                captured.VideoId,
                string.IsNullOrWhiteSpace(latest.Title) ? "Track" : latest.Title,
                latest.Artist,
                latest.ArtworkUrl,
                Math.Max(0.0, latest.Duration),
                DisplayName);
            SendCommand(new Dictionary<string, object?>
            {
                ["type"] = "setTrack",
                ["clientId"] = ClientId,
                ["displayName"] = DisplayName,
                ["track"] = track,
                ["positionSec"] = Math.Max(0.0, latest.GetAccurateTime()),
                ["isPlaying"] = latest.IsPlaying
            });
        }, null, 320, Timeout.Infinite);
    }

    private async Task ConnectWebSocketAsync(
        string code,
        string displayName,
        JamTrackInfo? seedTrack,
        double seedPos,
        bool seedPlaying)
    {
        CloseSocket();
        var cts = new CancellationTokenSource();
        _wsCts = cts;

        try
        {
            string baseUrl = _resolvedBaseUrl ?? ServerBaseUrl;
            string wsBase = baseUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase)
                ? "wss://" + baseUrl[8..]
                : (baseUrl.StartsWith("http://", StringComparison.OrdinalIgnoreCase)
                    ? "ws://" + baseUrl[7..]
                    : baseUrl);

            var wsUri = new Uri($"{wsBase.TrimEnd('/')}/ws/{Uri.EscapeDataString(code)}?clientId={Uri.EscapeDataString(ClientId)}&name={Uri.EscapeDataString(displayName)}");

            ClientWebSocket? connectedWs = null;
            HttpMessageInvoker? connectedInvoker = null;
            Exception? lastErr = null;

            async Task<bool> TryConnectAsync(string? edgeIp)
            {
                var attemptWs = new ClientWebSocket();
                HttpMessageInvoker? invoker = edgeIp is not null
                    ? new HttpMessageInvoker(CreateEdgeHandler(edgeIp), disposeHandler: true)
                    : null;
                try
                {
                    if (invoker is not null)
                        await attemptWs.ConnectAsync(wsUri, invoker, cts.Token);
                    else
                        await attemptWs.ConnectAsync(wsUri, cts.Token);

                    connectedWs = attemptWs;
                    connectedInvoker = invoker;
                    return true;
                }
                catch (OperationCanceledException)
                {
                    attemptWs.Dispose();
                    invoker?.Dispose();
                    throw;
                }
                catch (Exception ex)
                {
                    lastErr = ex;
                    attemptWs.Dispose();
                    invoker?.Dispose();
                    return false;
                }
            }

            bool ok = false;
            if (!string.IsNullOrEmpty(_activeEdgeIp) && IsCloudPagesHost(baseUrl))
                ok = await TryConnectAsync(_activeEdgeIp);

            if (!ok)
                ok = await TryConnectAsync(null);

            if (!ok && IsCloudPagesHost(baseUrl))
            {
                foreach (string edgeIp in CloudflareEdgeIps)
                {
                    if (edgeIp == _activeEdgeIp) continue;
                    if (await TryConnectAsync(edgeIp))
                    {
                        _activeEdgeIp = edgeIp;
                        ok = true;
                        break;
                    }
                }
            }

            if (!ok || connectedWs is null)
                throw lastErr ?? new Exception("Could not open Lounge WebSocket connection");

            if (!ReferenceEquals(_wsCts, cts) || cts.IsCancellationRequested)
            {
                connectedWs.Dispose();
                connectedInvoker?.Dispose();
                return;
            }

            _ws = connectedWs;
            _wsInvoker = connectedInvoker;

            _reconnectAttempt = 0;
            Connection = new JamConnectionState(JamConnectionKind.Connected, code);
            _ = NowPlayingManager.Shared.ClearNativeLoopJsAsync();
            StartTimers();

            SendPing();
            var hello = new Dictionary<string, object?>
            {
                ["type"] = "hello",
                ["clientId"] = ClientId,
                ["displayName"] = displayName,
                ["positionSec"] = Math.Max(0.0, seedPos),
                ["isPlaying"] = seedPlaying
            };
            if (seedTrack is not null)
                hello["initialTrack"] = seedTrack;
            SendCommand(hello);

            NotifyStateChanged();
            _ = ReceiveLoopAsync(connectedWs, code, displayName, cts.Token);
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            if (!_isIntentionalDisconnect && _activeRoomCode == code)
            {
                ScheduleReconnect(code, displayName, ex.Message);
            }
        }
    }

    private static bool IsCloudPagesHost(string baseUrl) =>
        Uri.TryCreate(baseUrl, UriKind.Absolute, out var u) &&
        u.Host.Equals(PagesPublicHost, StringComparison.OrdinalIgnoreCase);

    private static SocketsHttpHandler CreateEdgeHandler(string edgeIp) => new()
    {
        ConnectTimeout = TimeSpan.FromSeconds(5),
        ConnectCallback = async (context, token) =>
        {
            var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp)
            {
                NoDelay = true
            };
            try
            {
                await socket.ConnectAsync(IPAddress.Parse(edgeIp), context.DnsEndPoint.Port, token);
                return new NetworkStream(socket, ownsSocket: true);
            }
            catch
            {
                socket.Dispose();
                throw;
            }
        }
    };

    private static HttpClient CreateEdgeHttpClient(string edgeIp)
    {
        var client = new HttpClient(CreateEdgeHandler(edgeIp), disposeHandler: true)
        {
            Timeout = TimeSpan.FromSeconds(6)
        };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("Mooziac-Windows/1.2.9");
        return client;
    }

    private async Task ReceiveLoopAsync(ClientWebSocket ws, string code, string displayName, CancellationToken ct)
    {
        var buffer = new byte[16384];
        using var ms = new MemoryStream();

        try
        {
            while (ws.State == WebSocketState.Open && !ct.IsCancellationRequested)
            {
                ms.SetLength(0);
                WebSocketReceiveResult res;
                do
                {
                    res = await ws.ReceiveAsync(buffer, ct);
                    if (res.MessageType == WebSocketMessageType.Close)
                    {
                        if (!_isIntentionalDisconnect && _activeRoomCode == code)
                            ScheduleReconnect(code, displayName, "Connection closed");
                        return;
                    }
                    ms.Write(buffer, 0, res.Count);
                } while (!res.EndOfMessage);

                string json = Encoding.UTF8.GetString(ms.ToArray());
                DispatchUi(() => HandleIncomingJson(json));
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            if (!_isIntentionalDisconnect && _activeRoomCode == code)
                ScheduleReconnect(code, displayName, ex.Message);
        }
    }

    private void ScheduleReconnect(string code, string displayName, string? reason)
    {
        if (_isIntentionalDisconnect || _activeRoomCode != code) return;
        _reconnectCts?.Cancel();
        StopTimers();
        _reconnectAttempt++;

        if (_reconnectAttempt > 6)
        {
            Connection = new JamConnectionState(JamConnectionKind.Failed, code, reason ?? "Disconnected");
            NotifyStateChanged();
            return;
        }

        Connection = new JamConnectionState(JamConnectionKind.Reconnecting, code, reason);
        NotifyStateChanged();

        var rCts = new CancellationTokenSource();
        _reconnectCts = rCts;
        double delaySec = Math.Min(15.0, Math.Pow(2.0, Math.Min(_reconnectAttempt - 1, 4)));

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(TimeSpan.FromSeconds(delaySec), rCts.Token);
                if (!rCts.IsCancellationRequested && !_isIntentionalDisconnect && _activeRoomCode == code)
                    await ConnectWebSocketAsync(code, displayName, null, 0.0, false);
            }
            catch (OperationCanceledException) { }
        });
    }

    private void HandleIncomingJson(string json)
    {
        try
        {
            var env = JsonSerializer.Deserialize<JamServerEnvelope>(json, JsonOptions);
            if (env is null) return;

            switch (env.Type)
            {
                case "pong":
                    if (env.T0.HasValue && env.ServerNowMs.HasValue)
                    {
                        double nowMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                        double rtt = Math.Max(0.0, nowMs - env.T0.Value);
                        if (rtt <= _bestRttMs * 1.35 || _bestRttMs == double.MaxValue)
                        {
                            _bestRttMs = Math.Min(_bestRttMs, rtt);
                            _clockOffsetMs = env.ServerNowMs.Value - (env.T0.Value + rtt / 2.0);
                        }
                    }
                    break;

                case "roomState":
                    if (env.State is null) break;
                    var incoming = env.State.SanitizingVideoIds();
                    if (!ListenTogetherLogic.ShouldAcceptSnapshot(incoming, RoomState)) break;

                    var prev = RoomState;
                    RoomState = incoming;
                    PendingApproval = false;
                    if (!string.IsNullOrEmpty(incoming.Code))
                        Connection = new JamConnectionState(JamConnectionKind.Connected, incoming.Code);

                    bool participantsOnly = prev is not null && prev.Code == incoming.Code && prev.Version == incoming.Version;
                    if (!participantsOnly)
                        ApplyRemotePlaybackState(incoming, prev);

                    if (IsHost && incoming.PendingRequests is { Count: > 0 } incPending)
                    {
                        var prevIds = new HashSet<string>(
                            (prev?.PendingRequests ?? Array.Empty<JamParticipant>()).Select(p => p.ClientId),
                            StringComparer.Ordinal);
                        var newest = incPending.FirstOrDefault(p => !prevIds.Contains(p.ClientId));
                        if (newest is not null)
                            ToastRequested?.Invoke($"{newest.DisplayName} wants to join Lounge — open Lounge to approve");
                    }

                    NotifyStateChanged();
                    break;

                case "peerCommand":
                    if (env.FromClientId == ClientId) break;
                    if (env.Command == "next") _ = SkipToNextInRoom();
                    else if (env.Command == "previous") _ = SkipToPreviousInRoom();
                    break;

                case "pending":
                    PendingApproval = true;
                    if (!string.IsNullOrEmpty(Connection.ActiveCode))
                        Connection = new JamConnectionState(JamConnectionKind.Connecting, Connection.ActiveCode);
                    ToastRequested?.Invoke("Waiting for host approval...");
                    NotifyStateChanged();
                    break;

                case "reaction":
                    ReactionReceived?.Invoke(env.Emoji ?? "❤️", env.Kind ?? "emoji", env.FromName ?? "Listener");
                    break;

                case "toast":
                    if (!string.IsNullOrWhiteSpace(env.Reason))
                        ToastRequested?.Invoke(env.Reason);
                    break;

                case "kicked":
                case "denied":
                case "ended":
                    string msg = env.Reason ?? (env.Type == "denied" ? "Join request declined" : "Removed from Lounge");
                    LeaveRoom();
                    Connection = new JamConnectionState(JamConnectionKind.Failed, ErrorMessage: msg);
                    ToastRequested?.Invoke(msg);
                    NotifyStateChanged();
                    break;

                case "error":
                    if (!string.IsNullOrWhiteSpace(env.Reason))
                        ToastRequested?.Invoke(env.Reason);
                    break;
            }
        }
        catch { }
    }

    private void ApplyRemotePlaybackState(JamRoomState incoming, JamRoomState? prev)
    {
        var nm = NowPlayingManager.Shared;
        if (incoming.CurrentTrack is { } track && !string.IsNullOrEmpty(track.VideoId))
        {
            bool justPublishedLocally = _lastPublishedTrackVideoId == track.VideoId &&
                                        (DateTime.UtcNow - _lastPublishedTrackUtc).TotalSeconds < 3.5;
            bool pendingLocalSkip = _trackDebounceTimer is not null ||
                                    (nm.LastOptimisticSkipSec > 0 && (PlaybackState.CurrentMonotonicSeconds() - nm.LastOptimisticSkipSec) < 1.5);
            bool trackChanged = nm.CurrentState.VideoId != track.VideoId && !justPublishedLocally && !pendingLocalSkip;

            if (trackChanged)
            {
                BeginRemoteTrackLoad(track, incoming.IsPlaying);
                return;
            }
            _lastAppliedTrackVideoId = track.VideoId;

            if (justPublishedLocally && incoming.IsPlaying == nm.CurrentState.IsPlaying)
                return;
        }

        // Ignore echo on initial join frame before host clock syncs, otherwise apply play/pause + position
        bool initialJoin = (DateTime.UtcNow - _lastJoinTimestampUtc).TotalSeconds < 2.0 && prev is null;
        SyncPlaybackPosition(incoming, allowSeek: !initialJoin || Math.Abs(incoming.AnchorPositionSec) > 1.0, driftThreshold: 1.5);
    }

    private void SyncPlaybackPosition(JamRoomState state, bool allowSeek, double driftThreshold)
    {
        var nm = NowPlayingManager.Shared;
        if (nm.EngineMode != PlaybackEngineMode.Online || nm.CurrentState.IsAd)
            return;
        if (state.CurrentTrack is { } tr && !string.IsNullOrEmpty(tr.VideoId) && nm.CurrentState.VideoId != tr.VideoId)
            return;

        double nowServerMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + _clockOffsetMs;
        double expectedPos = ListenTogetherLogic.ExpectedPlaybackPosition(state, nowServerMs);
        double localPos = nm.CurrentState.GetAccurateTime();

        RunWithOutboundSuppression(1.4, () =>
        {
            if (nm.CurrentState.IsPlaying != state.IsPlaying)
            {
                if (state.IsPlaying) nm.Play();
                else nm.Pause();
            }

            if (allowSeek && Math.Abs(expectedPos - localPos) > driftThreshold &&
                (DateTime.UtcNow - _lastRemoteSeekUtc).TotalSeconds > 1.5)
            {
                _lastRemoteSeekUtc = DateTime.UtcNow;
                nm.Seek(expectedPos);
            }
        });
    }

    private void PerformDriftCheck()
    {
        if (!IsInRoom || RoomState is null) return;
        var nm = NowPlayingManager.Shared;
        if (nm.EngineMode != PlaybackEngineMode.Online || nm.CurrentState.IsAd) return;

        // Safety valve: never leave _pendingTrackLoadVideoId stuck longer than 3.5s.
        if (!string.IsNullOrEmpty(_pendingTrackLoadVideoId))
        {
            if ((DateTime.UtcNow - _pendingTrackLoadUtc).TotalSeconds < 3.5)
                return;
            _pendingTrackLoadVideoId = null;
            _pendingTrackLoadUtc = DateTime.MinValue;
            _pendingLoadFallbackTimer?.Dispose();
            _pendingLoadFallbackTimer = null;
        }

        // Re-align if local YouTube autoplay drifted onto a different track than the room.
        if (RoomState.CurrentTrack is { } track && !string.IsNullOrEmpty(track.VideoId) && nm.CurrentState.VideoId != track.VideoId)
        {
            bool justPublishedLocally = _lastPublishedTrackVideoId == nm.CurrentState.VideoId &&
                                        (DateTime.UtcNow - _lastPublishedTrackUtc).TotalSeconds < 4.0;
            bool pendingLocalSkip = _trackDebounceTimer is not null ||
                                    (nm.LastOptimisticSkipSec > 0 && (PlaybackState.CurrentMonotonicSeconds() - nm.LastOptimisticSkipSec) < 3.0);
            if (!justPublishedLocally && !pendingLocalSkip)
            {
                BeginRemoteTrackLoad(track, RoomState.IsPlaying);
                return;
            }
        }

        SyncPlaybackPosition(RoomState, allowSeek: true, driftThreshold: RoomState.IsPlaying ? 1.85 : 1.1);
    }

    private async Task<JamTrackInfo?> ResolveCurrentTrackForRoomAsync(string addedBy)
    {
        var st = NowPlayingManager.Shared.CurrentState;
        return await ResolveTrackForRoomAsync(st.Title, st.Artist, st.VideoId, st.ArtworkUrl, st.Duration, addedBy);
    }

    private async Task<JamTrackInfo?> ResolveTrackForRoomAsync(
        string title,
        string artist,
        string? videoId,
        string artworkUrl,
        double duration,
        string? addedBy = null)
    {
        string who = addedBy ?? DisplayName;
        if (!string.IsNullOrEmpty(videoId) && StringHelpers.IsValidYouTubeVideoId(videoId))
        {
            return new JamTrackInfo(
                videoId,
                string.IsNullOrWhiteSpace(title) || title == "Not Playing" ? "Track" : title,
                artist,
                artworkUrl,
                Math.Max(0.0, duration),
                who);
        }

        if (string.IsNullOrWhiteSpace(title) || title == "Not Playing" || !NetworkMonitor.Shared.IsReachable)
            return null;

        try
        {
            string query = string.IsNullOrWhiteSpace(artist) ? title : $"{artist} {title}";
            var top = await YtmClient.Shared.SearchTopTrackAsync(query);
            if (top is null || string.IsNullOrEmpty(top.VideoId)) return null;
            return new JamTrackInfo(top.VideoId, top.Title, top.Artist, top.ArtworkUrl, Math.Max(0.0, duration), who);
        }
        catch
        {
            return null;
        }
    }

    private void StartTimers()
    {
        StopTimers();
        _pingTimer = new global::System.Threading.Timer(_ => SendPing(), null, TimeSpan.FromSeconds(15), TimeSpan.FromSeconds(15));
        _driftTimer = new global::System.Threading.Timer(_ => DispatchUi(PerformDriftCheck), null, TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(2));
    }

    private void StopTimers()
    {
        _pingTimer?.Dispose();
        _pingTimer = null;
        _driftTimer?.Dispose();
        _driftTimer = null;
        _trackDebounceTimer?.Dispose();
        _trackDebounceTimer = null;
        _pendingLoadFallbackTimer?.Dispose();
        _pendingLoadFallbackTimer = null;
    }

    private void SendPing()
    {
        double t0 = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        SendCommand(new Dictionary<string, object?> { ["type"] = "ping", ["t0"] = t0 });
    }

    private void SendCommand(object payload)
    {
        var ws = _ws;
        if (ws is null || ws.State != WebSocketState.Open) return;

        string json = JsonSerializer.Serialize(payload, JsonOptions);
        byte[] bytes = Encoding.UTF8.GetBytes(json);

        _ = Task.Run(async () =>
        {
            await _sendLock.WaitAsync();
            try
            {
                if (ReferenceEquals(_ws, ws) && ws.State == WebSocketState.Open)
                    await ws.SendAsync(bytes, WebSocketMessageType.Text, true, _wsCts?.Token ?? CancellationToken.None);
            }
            catch { }
            finally
            {
                _sendLock.Release();
            }
        });
    }

    private void CloseSocket()
    {
        try { _wsCts?.Cancel(); } catch { }
        try { _ws?.Dispose(); } catch { }
        try { _wsInvoker?.Dispose(); } catch { }
        _wsCts = null;
        _ws = null;
        _wsInvoker = null;
    }

    private void DispatchUi(Action action)
    {
        if (_uiDispatcher is { } dq && !dq.HasThreadAccess)
            dq.TryEnqueue(() => action());
        else
            action();
    }

    private void RunOnUiOrDirect(Action action) => DispatchUi(action);

    private void NotifyStateChanged() => DispatchUi(() => StateChanged?.Invoke(RoomState));

    private static DateTime MaxDate(DateTime a, DateTime b) => a > b ? a : b;

    private static string CleanDisplayName(string? raw)
    {
        string cleaned = (raw ?? string.Empty).Trim();
        if (string.IsNullOrEmpty(cleaned)) return "Listener";
        return cleaned.Length > 24 ? cleaned[..24] : cleaned;
    }

    public void Dispose()
    {
        LeaveRoom();
        _http.Dispose();
        _sendLock.Dispose();
    }
}
