using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Controls.Custom;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Services.ListenTogether;
using Mooziac.Core.Services.Network;
using Mooziac.Core.Support;
using Mooziac.Services.Audio;
using Mooziac.Services.Integrations;
using Mooziac.Services.Playback;
using Mooziac.Services.UI;
using Windows.ApplicationModel.DataTransfer;
using Windows.UI;

namespace Mooziac.Views.Player;

public sealed record UpNextEntry(
    string Id,
    bool IsOffline,
    int SourceIndex,
    string Title,
    string Artist,
    string Duration,
    string VideoId,
    bool IsCurrent,
    LocalTrack? Track = null,
    bool IsDomBacked = true);

public enum UpNextSectionKind
{
    UpNext,
    Lounge
}

/// <summary>
/// Unified Up Next queue &amp; Listen Together ("Lounge") panel with privacy notice, room host/guest controls,
/// invite link copy, pending approvals, listeners &amp; kick, emoji reactions, vote-skip, and Lounge search-to-queue.
/// Mirrors SettingsPanel+UpNext.swift.
/// </summary>
public sealed class UpNextAndLoungePanel : Grid
{
    private enum LoungeRenderMode { None, UpNext, Privacy, Lobby, ActiveRoom }

    private readonly StackPanel _rootStack = CreateScrollContent();
    private readonly ScrollViewer _scroll = new()
    {
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        HorizontalAlignment = HorizontalAlignment.Stretch,
        VerticalAlignment = VerticalAlignment.Stretch
    };
    private readonly StackPanel _listStack = new() { Spacing = 4 };
    private readonly TextBlock _emptyLabel = new();

    private readonly StackPanel _activeLoungeContent = CreateScrollContent();
    private readonly Border _loungeHeaderHost = new();
    private readonly Border _loungeQueueHost = new();
    private readonly TextBlock _loungeSearchStatus = new()
    {
        FontSize = 10.5,
        Visibility = Visibility.Collapsed,
        Margin = new Thickness(2, 0, 2, 0),
        TextWrapping = TextWrapping.Wrap
    };
    private readonly GlassSearchField _loungeSearchField = new();
    private readonly StackPanel _loungeSearchResultsStack = new() { Spacing = 4, Visibility = Visibility.Collapsed };
    private TextBox? _nameBox;
    private TextBox? _codeBox;
    private FrameworkElement? _lastLoungeContent;
    private readonly global::Microsoft.UI.Dispatching.DispatcherQueue? _uiDispatcher;
    private readonly DispatcherTimer _upNextPollTimer = new();
    private CancellationTokenSource? _loungeSearchCts;
    private int _loungeSearchToken;
    private int _reloadSeq;
    private string _lastUpNextSignature = string.Empty;
    private LoungeRenderMode _renderMode = LoungeRenderMode.None;

    public UpNextSectionKind ActiveSection { get; set; } = UpNextSectionKind.UpNext;
    public bool IsTextEditing =>
        _loungeSearchField.HasFocus ||
        _nameBox is { FocusState: not FocusState.Unfocused } ||
        _codeBox is { FocusState: not FocusState.Unfocused };
    public event Action<string>? ToastRequested;
    public event Action? OpenRatingPromptRequested;

    public UpNextAndLoungePanel()
    {
        _uiDispatcher = DispatcherQueue ?? global::Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        HorizontalAlignment = HorizontalAlignment.Stretch;
        VerticalAlignment = VerticalAlignment.Stretch;

        _upNextPollTimer.Interval = TimeSpan.FromSeconds(3);
        _upNextPollTimer.Tick += (_, _) =>
        {
            if (!Mooziac.Services.UI.UiActivity.IsSuspended &&
                ActiveSection == UpNextSectionKind.UpNext && Visibility == Visibility.Visible)
                _ = ReloadAsync(fromPoll: true);
        };

        _scroll.ViewChanging += (_, _) => SwipeActionCoordinator.Shared.CloseAll();
        _scroll.Content = _rootStack;
        Children.Add(_scroll);

        _loungeSearchField.PlaceholderText = "Search song or /video to queue in Lounge...";
        _loungeSearchField.TextChanged += q => TriggerLoungeSearch(q, immediate: false);
        _loungeSearchField.Submitted += q => TriggerLoungeSearch(q, immediate: true);

        _activeLoungeContent.Children.Add(_loungeHeaderHost);
        _activeLoungeContent.Children.Add(_loungeSearchField);
        _activeLoungeContent.Children.Add(_loungeSearchStatus);
        _activeLoungeContent.Children.Add(_loungeSearchResultsStack);
        _activeLoungeContent.Children.Add(_loungeQueueHost);

        Loaded += (_, _) =>
        {
            if (_renderMode == LoungeRenderMode.None)
                _ = ReloadAsync();
            InvalidateMeasure();
            _rootStack.InvalidateMeasure();
            UpdateLayout();
        };
        ListenTogetherManager.Shared.StateChanged += _state => EnqueueUi(() =>
        {
            if (ActiveSection == UpNextSectionKind.Lounge || ListenTogetherManager.Shared.IsInRoom)
                _ = ReloadAsync();
        });
        ArtworkThemeManager.Shared.ThemeChanged += _palette => EnqueueUi(() =>
        {
            _lastUpNextSignature = string.Empty;
            if (Visibility == Visibility.Visible)
                _ = ReloadAsync();
        });
    }

    public void SetUpNextPollingEnabled(bool enabled)
    {
        if (enabled)
        {
            if (!_upNextPollTimer.IsEnabled)
                _upNextPollTimer.Start();
        }
        else
        {
            _upNextPollTimer.Stop();
        }
    }

    private void EnqueueUi(Action action)
    {
        var dq = _uiDispatcher ?? DispatcherQueue ?? global::Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        if (dq is not null)
            dq.TryEnqueue(() => action());
        else
            action();
    }

    public async Task ReloadAsync(bool fromPoll = false)
    {
        int seq = ++_reloadSeq;
        if (ActiveSection == UpNextSectionKind.Lounge)
        {
            _lastUpNextSignature = string.Empty;
            try
            {
                RenderLoungeSection(ArtworkThemeManager.Shared.GetCurrentPalette());
            }
            catch (Exception ex)
            {
                Program.LogStartup($"Lounge render failed: {ex}");
                ShowLoungeRenderFallback();
            }
            return;
        }

        await RenderUpNextSectionAsync(ArtworkThemeManager.Shared.GetCurrentPalette(), seq, fromPoll);
    }

    private async Task RenderUpNextSectionAsync(ResolvedThemePalette p, int seq, bool fromPoll)
    {
        List<UpNextEntry> entries;
        if (NowPlayingManager.Shared.EngineMode == PlaybackEngineMode.Offline)
        {
            var offline = NativeAudioPlayer.Shared;
            var list = offline.IsShuffleActive ? offline.ShuffledQueue : offline.CurrentQueue;
            int start = (offline.CurrentIndex >= 0 && offline.CurrentIndex < list.Count) ? offline.CurrentIndex : 0;
            entries = new List<UpNextEntry>(Math.Max(0, list.Count - start));
            for (int i = start; i < list.Count; i++)
            {
                var t = list[i];
                entries.Add(new UpNextEntry(t.Id, true, i, t.Title, t.Artist, StringHelpers.FormatTime(t.Duration), t.YtVideoId ?? "", offline.CurrentIndex == i, t, IsDomBacked: false));
            }
        }
        else
        {
            var curSt = NowPlayingManager.Shared.CurrentState;
            string curVid = curSt.VideoId ?? "";
            var (items, automixItems) = await QueueBridge.Shared.FetchUpNextSnapshotAsync(curVid);
            if (seq != _reloadSeq || ActiveSection != UpNextSectionKind.UpNext)
                return;

            string curTitle = StringHelpers.CleanSongInfo(curSt.Title ?? "").Trim().ToLowerInvariant();
            string rawTitle = (curSt.Title ?? "").Trim().ToLowerInvariant();

            // Match macOS SettingsPanel+UpNext makeUpNextEntries: selected flag -> videoId -> normalized title
            int currentPos = items.FindIndex(q => q.IsSelected);
            if (currentPos < 0 && !string.IsNullOrEmpty(curVid))
                currentPos = items.FindIndex(q => string.Equals(q.VideoId, curVid, StringComparison.Ordinal));
            if (currentPos < 0 && !string.IsNullOrEmpty(rawTitle))
                currentPos = items.FindIndex(q => q.Title.Trim().ToLowerInvariant() == rawTitle ||
                                                  StringHelpers.CleanSongInfo(q.Title).Trim().ToLowerInvariant() == curTitle);
            int startPos = currentPos >= 0 ? currentPos : 0;

            entries = new List<UpNextEntry>();
            var includedVids = new HashSet<string>(StringComparer.Ordinal);
            for (int i = startPos; i < items.Count; i++)
            {
                var q = items[i];
                if (!string.IsNullOrEmpty(q.VideoId)) includedVids.Add(q.VideoId);
                entries.Add(new UpNextEntry($"q-{q.Index}-{q.VideoId}", false, q.Index, q.Title, q.Artist, q.Duration, q.VideoId, i == currentPos, IsDomBacked: q.IsDomBacked));
            }

            if (entries.Count(e => !e.IsCurrent) == 0 && automixItems.Count > 0)
            {
                foreach (var a in automixItems)
                {
                    if (!string.IsNullOrEmpty(a.VideoId) && (a.VideoId == curVid || includedVids.Contains(a.VideoId)))
                        continue;
                    entries.Add(new UpNextEntry($"auto-{a.Index}-{a.VideoId}", false, a.Index, a.Title, a.Artist, a.Duration, a.VideoId, false, IsDomBacked: a.IsDomBacked));
                }
            }

            if (entries.Count == 0 && !string.IsNullOrEmpty(curSt.Title) && curSt.Title != "Not Playing")
                entries.Add(new UpNextEntry("current-0", false, 0, curSt.Title, curSt.Artist, StringHelpers.FormatTime(curSt.Duration), curVid, true, IsDomBacked: false));
        }

        if (seq != _reloadSeq || ActiveSection != UpNextSectionKind.UpNext)
            return;

        string sig = $"{ListenTogetherManager.Shared.IsInRoom}|{p.Design}|{p.PrimaryTextColor}|{p.AccentColor}|" +
                     string.Join(";", entries.Select(e => $"{e.Id}:{e.IsCurrent}:{e.Title}"));
        if (fromPoll && string.Equals(sig, _lastUpNextSignature, StringComparison.Ordinal) && _listStack.Children.Count > 0)
            return;
        _lastUpNextSignature = sig;

        _rootStack.Children.Clear();
        _listStack.Children.Clear();

        if (ListenTogetherManager.Shared.IsInRoom)
        {
            _rootStack.Children.Add(MakeInfoBanner(
                $"🎧 Lounge Active · {ListenTogetherManager.Shared.ActiveCode}",
                "Click Headphones icon to open Lounge controls & shared queue",
                p));
        }

        _emptyLabel.Text = "Play a song or radio to see Up Next";
        _emptyLabel.FontSize = 11.5;
        _emptyLabel.HorizontalAlignment = HorizontalAlignment.Center;
        _emptyLabel.Margin = new Thickness(0, 14, 0, 0);
        _emptyLabel.Foreground = new SolidColorBrush(p.SecondaryTextColor);
        _emptyLabel.Visibility = entries.Count == 0 ? Visibility.Visible : Visibility.Collapsed;

        _rootStack.Children.Add(_emptyLabel);
        _rootStack.Children.Add(_listStack);

        var queue = entries.Where(e => !e.Id.StartsWith("auto-", StringComparison.Ordinal)).ToList();
        if (queue.Count > 0)
        {
            _rootStack.Children.Add(MakePillButton("Save queue as playlist", false, p, () =>
            {
                var tracks = queue.Where(e => e.Track != null || StringHelpers.IsValidYouTubeVideoId(e.VideoId))
                    .Select(e => e.Track is { } local
                        ? new PlaylistFileCodec.Track(local.FilePath, e.Title, e.Artist)
                        : new PlaylistFileCodec.Track($"https://music.youtube.com/watch?v={e.VideoId}", e.Title, e.Artist, e.VideoId))
                    .ToList();
                var name = $"Queue {DateTime.Now:MMM d, HH:mm}";
                var id = PlaylistManager.Shared.ImportPlaylistFile(new PlaylistFileCodec.Document(name, tracks));
                ToastRequested?.Invoke(id is null ? "No playable tracks to save" : $"Saved {tracks.Count} tracks to {name}");
            }));
        }
        var movable = queue.Where(e => !e.IsCurrent && (e.IsOffline || e.IsDomBacked)).ToList();
        bool addedAutoplayHeader = false;
        foreach (var entry in entries)
        {
            bool isAutoplay = entry.Id.StartsWith("auto-", StringComparison.Ordinal);
            if (isAutoplay && !addedAutoplayHeader)
            {
                addedAutoplayHeader = true;
                _listStack.Children.Add(new TextBlock
                {
                    Text = "AUTOPLAY SUGGESTIONS",
                    FontSize = 9,
                    FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                    CharacterSpacing = 50,
                    Foreground = new SolidColorBrush(p.TertiaryTextColor),
                    Margin = new Thickness(4, 6, 4, 2)
                });
            }

            var card = MakeQueueRowCard(
                entry.IsCurrent ? $"▶ {entry.Title}" : entry.Title,
                entry.Artist,
                entry.Duration,
                entry.IsCurrent,
                p);

            if (!entry.IsCurrent && !isAutoplay && (entry.IsOffline || entry.IsDomBacked))
            {
                var swipe = new SwipeToDeleteContainer { RowContent = card };
                int index = movable.IndexOf(entry);
                var moves = new MenuFlyout();
                void AddMove(string label, int destination)
                {
                    if (destination < 0 || destination >= movable.Count) return;
                    var action = new MenuFlyoutItem { Text = label };
                    action.Click += async (_, _) =>
                    {
                        int target = movable[destination].SourceIndex;
                        if (entry.IsOffline) NativeAudioPlayer.Shared.MoveInQueue(entry.SourceIndex, target);
                        else await QueueBridge.Shared.MoveQueueItemAsync(entry.SourceIndex, target);
                        await ReloadAsync();
                    };
                    moves.Items.Add(action);
                }
                AddMove("Move up", index - 1);
                AddMove("Move down", index + 1);
                if (index > 1) AddMove("Play next", 0);
                if (moves.Items.Count > 0) swipe.ContextFlyout = moves;
                swipe.RowClicked += () =>
                {
                    if (entry.IsOffline && entry.Track is not null)
                        NowPlayingManager.Shared.PlayOfflineTrack(entry.Track, NativeAudioPlayer.Shared.CurrentQueue);
                    else
                        _ = QueueBridge.Shared.PlayQueueItemAsync(entry.SourceIndex, entry.VideoId);
                };
                swipe.DeleteRequested += () =>
                {
                    if (entry.IsOffline && entry.Track is not null)
                        NativeAudioPlayer.Shared.RemoveFromQueue(entry.Track.Id);
                    else
                        _ = QueueBridge.Shared.RemoveQueueItemAsync(entry.SourceIndex);
                    _lastUpNextSignature = string.Empty;
                    _ = ReloadAsync();
                };
                swipe.CanDrag = true;
                swipe.AllowDrop = true;
                swipe.DragStarting += (_, args) =>
                {
                    args.Data.RequestedOperation = global::Windows.ApplicationModel.DataTransfer.DataPackageOperation.Move;
                    args.Data.Properties["MooziacQueueSourceIndex"] = entry.SourceIndex;
                    args.Data.Properties["MooziacQueueIsOffline"] = entry.IsOffline;
                };
                swipe.DragOver += (_, args) =>
                {
                    if (args.DataView.Properties.ContainsKey("MooziacQueueSourceIndex"))
                        args.AcceptedOperation = global::Windows.ApplicationModel.DataTransfer.DataPackageOperation.Move;
                };
                swipe.Drop += async (_, args) =>
                {
                    if (!args.DataView.Properties.TryGetValue("MooziacQueueSourceIndex", out var rawSrc) || rawSrc is not int srcIndex)
                        return;
                    bool isOffline = args.DataView.Properties.TryGetValue("MooziacQueueIsOffline", out var rawOff) && rawOff is true;
                    if (srcIndex == entry.SourceIndex) return;

                    if (isOffline) NativeAudioPlayer.Shared.MoveInQueue(srcIndex, entry.SourceIndex);
                    else await QueueBridge.Shared.MoveQueueItemAsync(srcIndex, entry.SourceIndex);
                    _lastUpNextSignature = string.Empty;
                    await ReloadAsync();
                };
                _listStack.Children.Add(swipe);
            }
            else if (!entry.IsCurrent && !string.IsNullOrEmpty(entry.VideoId))
            {
                card.PointerEntered += (_, _) => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
                card.PointerExited += (_, _) => ProtectedCursor = null;
                card.Tapped += (_, _) =>
                {
                    if (isAutoplay)
                        _ = QueueBridge.Shared.PlayAutomixItemAsync(entry.SourceIndex, entry.VideoId);
                    else
                        _ = NowPlayingManager.Shared.PlayOnlineVideoIdAsync(entry.VideoId, entry.Title, entry.Artist, "");
                };
                _listStack.Children.Add(card);
            }
            else
            {
                _listStack.Children.Add(card);
            }
        }

        if (!ReferenceEquals(_scroll.Content, _rootStack))
        {
            _scroll.Content = _rootStack;
            _scroll.ChangeView(null, 0, null, disableAnimation: true);
        }
        _renderMode = LoungeRenderMode.UpNext;
    }

    private static StackPanel CreateScrollContent() => new()
    {
        Spacing = 8,
        Padding = new Thickness(2),
        HorizontalAlignment = HorizontalAlignment.Stretch
    };

    private void RenderLoungeSection(ResolvedThemePalette p)
    {
        var jam = ListenTogetherManager.Shared;
        if (!jam.HasAcceptedPrivacyNotice)
        {
            var content = CreateScrollContent();
            content.Children.Add(BuildPrivacyGate(p));
            ShowLoungeContent(content, LoungeRenderMode.Privacy);
        }
        else if (jam.IsInRoom && jam.RoomState is { } room)
        {
            RenderActiveRoom(room, p);
            ShowLoungeContent(_activeLoungeContent, LoungeRenderMode.ActiveRoom);
        }
        else if (_renderMode != LoungeRenderMode.Lobby ||
            !ReferenceEquals(_scroll.Content, _lastLoungeContent) || !IsTextEditing)
        {
            var (content, nameBox, codeBox) = BuildCreateJoinLobby(p);
            ShowLoungeContent(content, LoungeRenderMode.Lobby);
            _nameBox = nameBox;
            _codeBox = codeBox;
        }
    }

    private void ShowLoungeContent(FrameworkElement content, LoungeRenderMode mode)
    {
        if (!ReferenceEquals(_scroll.Content, content))
            _scroll.Content = content;
        if (_renderMode != mode)
            _scroll.ChangeView(null, 0, null, disableAnimation: true);
        _lastLoungeContent = content;
        _renderMode = mode;
    }

    private void ShowLoungeRenderFallback()
    {
        if (_lastLoungeContent is { } previous)
        {
            if (!ReferenceEquals(_scroll.Content, previous))
            {
                _scroll.Content = previous;
                _scroll.ChangeView(null, 0, null, disableAnimation: true);
            }
            return;
        }

        var fallback = CreateScrollContent();
        fallback.Children.Add(new TextBlock
        {
            Text = "Lounge couldn’t load. Try again.",
            TextWrapping = TextWrapping.Wrap
        });
        var retry = new Button { Content = "Retry" };
        retry.Click += (_, _) => _ = ReloadAsync();
        fallback.Children.Add(retry);
        _scroll.Content = fallback;
        _scroll.ChangeView(null, 0, null, disableAnimation: true);
    }

    private Border BuildPrivacyGate(ResolvedThemePalette p)
    {
        var card = new Border
        {
            CornerRadius = new CornerRadius(14),
            Padding = new Thickness(12),
            Background = new SolidColorBrush(Color.FromArgb(24, 255, 255, 255))
        };
        var st = new StackPanel { Spacing = 8 };
        st.Children.Add(new TextBlock
        {
            Text = "Listen Together (Lounge)",
            FontSize = 13,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = new SolidColorBrush(p.PrimaryTextColor)
        });
        st.Children.Add(new TextBlock
        {
            Text = "Share synchronized music playback and a live shared queue with friends across Mac & Windows. Only your chosen display name, current track, and room playback state are shared inside your Lounge.",
            TextWrapping = TextWrapping.Wrap,
            FontSize = 11,
            Foreground = new SolidColorBrush(p.SecondaryTextColor)
        });

        var btn = MakePillButton("Continue to Lounge", true, p, () =>
        {
            ListenTogetherManager.Shared.AcceptPrivacyNotice();
            _ = ReloadAsync();
        });
        st.Children.Add(btn);
        card.Child = st;
        return card;
    }

    private (StackPanel Content, TextBox NameBox, TextBox CodeBox) BuildCreateJoinLobby(ResolvedThemePalette p)
    {
        var jam = ListenTogetherManager.Shared;
        var content = CreateScrollContent();
        var currentName = _nameBox?.Text;
        var nameBox = new TextBox
        {
            PlaceholderText = "Display name",
            FontSize = 11.5,
            CornerRadius = new CornerRadius(10),
            Text = string.IsNullOrWhiteSpace(currentName) ? jam.DisplayName : currentName
        };
        var codeBox = new TextBox
        {
            PlaceholderText = "Room code or invite link",
            FontSize = 11.5,
            CornerRadius = new CornerRadius(10),
            Text = _codeBox?.Text ?? string.Empty
        };

        var statusText = "";
        if (jam.PendingApproval) statusText = $"Waiting for host to admit you to {jam.ActiveCode}...";
        else if (jam.ConnectionState == JamConnectionKind.Connecting) statusText = "Connecting to Lounge server...";
        else if (jam.ConnectionState == JamConnectionKind.Reconnecting) statusText = "Reconnecting to Lounge...";
        else if (jam.ConnectionState == JamConnectionKind.Failed && !string.IsNullOrEmpty(jam.Connection.ErrorMessage))
            statusText = jam.Connection.ErrorMessage!;

        if (!string.IsNullOrEmpty(statusText))
            content.Children.Add(MakeInfoBanner("Lounge Status", statusText, p));

        var card = new Border
        {
            CornerRadius = new CornerRadius(14),
            Padding = new Thickness(10),
            Background = new SolidColorBrush(Color.FromArgb(20, 255, 255, 255))
        };
        var stack = new StackPanel { Spacing = 8 };

        stack.Children.Add(new TextBlock
        {
            Text = "YOUR NAME",
            FontSize = 9.5,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = new SolidColorBrush(p.TertiaryTextColor)
        });
        stack.Children.Add(nameBox);

        var createBtn = MakePillButton("🎧 Start a Listen Together Lounge", true, p, () =>
        {
            _ = jam.CreateRoomAsync(nameBox.Text);
        });
        createBtn.HorizontalAlignment = HorizontalAlignment.Stretch;
        stack.Children.Add(createBtn);

        stack.Children.Add(new TextBlock
        {
            Text = "JOIN BY CODE OR INVITE LINK",
            FontSize = 9.5,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = new SolidColorBrush(p.TertiaryTextColor),
            Margin = new Thickness(0, 4, 0, 0)
        });

        var joinGrid = new Grid { ColumnSpacing = 6 };
        joinGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        joinGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        joinGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        Grid.SetColumn(codeBox, 0);
        joinGrid.Children.Add(codeBox);

        var pasteBtn = MakeIconButton("\uE77F", "Paste Invite Link", p, async () =>
        {
            try
            {
                var clipboard = Clipboard.GetContent();
                if (clipboard.Contains(StandardDataFormats.Text))
                {
                    string txt = await clipboard.GetTextAsync();
                    (_codeBox ?? codeBox).Text = txt.Trim();
                }
            }
            catch { }
        });
        Grid.SetColumn(pasteBtn, 1);
        joinGrid.Children.Add(pasteBtn);

        var joinBtn = MakePillButton("Join", false, p, () =>
        {
            if (string.IsNullOrWhiteSpace(codeBox.Text))
            {
                ToastRequested?.Invoke("Enter a room code or invite link");
                return;
            }
            _ = jam.JoinRoomAsync(codeBox.Text, nameBox.Text);
        });
        Grid.SetColumn(joinBtn, 2);
        joinGrid.Children.Add(joinBtn);

        stack.Children.Add(joinGrid);

        if (jam.IsConnectingOrPending)
        {
            var cancelBtn = MakePillButton("Cancel Connection", false, p, () => jam.LeaveRoom());
            stack.Children.Add(cancelBtn);
        }

        card.Child = stack;
        content.Children.Add(card);

        var (utilityBar, gitStarBtn, versionLabel, supportBtn) =
            SettingsPanel.CreateUtilityLinksBar(() => OpenRatingPromptRequested?.Invoke());
        var linkFg = new SolidColorBrush(p.TertiaryTextColor);
        gitStarBtn.Foreground = linkFg;
        if (gitStarBtn.Content is TextBlock gt) gt.Foreground = linkFg;
        versionLabel.Foreground = linkFg;
        supportBtn.Foreground = linkFg;
        if (supportBtn.Content is TextBlock st) st.Foreground = linkFg;
        content.Children.Add(utilityBar);
        return (content, nameBox, codeBox);
    }

    private void RenderActiveRoom(JamRoomState room, ResolvedThemePalette p)
    {
        var jam = ListenTogetherManager.Shared;

        // Build replacements off-screen while keeping the search field mounted across room updates.
        var headerStack = new StackPanel { Spacing = 8 };
        var queueStack = new StackPanel { Spacing = 6 };

        // 1. Top Room Banner (Code Copy, Sync, Share, Leave)
        var banner = new Border
        {
            CornerRadius = new CornerRadius(14),
            Padding = new Thickness(10, 8, 10, 8),
            Background = new SolidColorBrush(Color.FromArgb(34, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B))
        };
        var bannerGrid = new Grid { ColumnSpacing = 6 };
        bannerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bannerGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var codeStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        var codeTitle = new TextBlock
        {
            Text = $"LOUNGE · {room.Code}",
            FontSize = 12,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = new SolidColorBrush(p.PrimaryTextColor)
        };
        var codeSub = new TextBlock
        {
            Text = $"{jam.ParticipantCount} listening · Click to copy invite",
            FontSize = 10,
            Foreground = new SolidColorBrush(p.SecondaryTextColor)
        };
        codeStack.Children.Add(codeTitle);
        codeStack.Children.Add(codeSub);
        codeStack.PointerEntered += (_, _) => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
        codeStack.PointerExited += (_, _) => ProtectedCursor = null;
        codeStack.Tapped += (_, _) => CopyInviteLink();
        Grid.SetColumn(codeStack, 0);
        bannerGrid.Children.Add(codeStack);

        var topActions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        topActions.Children.Add(MakeIconButton("\uE8C8", "Copy Invite Link", p, CopyInviteLink));
        topActions.Children.Add(MakeIconButton("\uE72C", "Force Sync Playback", p, () =>
        {
            jam.ForceResyncNow();
            ToastRequested?.Invoke("Synced playback with Lounge");
        }));
        topActions.Children.Add(MakeIconButton("\uE7E8", "Leave Lounge", p, () => jam.LeaveRoom("Left Lounge"),
            Color.FromArgb(255, 235, 80, 85)));

        Grid.SetColumn(topActions, 1);
        bannerGrid.Children.Add(topActions);
        banner.Child = bannerGrid;
        headerStack.Children.Add(banner);

        // 2. Host Controls + Pending Approvals
        if (jam.IsHost)
        {
            var hostRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            bool locked = room.IsLocked == true;
            bool queueOnly = room.QueueOnly == true;
            hostRow.Children.Add(MakePillButton(locked ? "🔒 Locked" : "🔓 Open", locked, p, () => jam.SetRoomLocked(!locked)));
            hostRow.Children.Add(MakePillButton(queueOnly ? "Queue-Only On" : "Guest Controls On", queueOnly, p, () => jam.SetQueueOnly(!queueOnly)));
            headerStack.Children.Add(hostRow);

            if (room.PendingRequests is { Count: > 0 } pending)
            {
                foreach (var req in pending)
                {
                    var reqRow = new Border
                    {
                        CornerRadius = new CornerRadius(10),
                        Padding = new Thickness(8, 5, 8, 5),
                        Background = new SolidColorBrush(Color.FromArgb(42, 255, 190, 60))
                    };
                    var rg = new Grid { ColumnSpacing = 6 };
                    rg.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    rg.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

                    var nameLbl = new TextBlock
                    {
                        Text = $"{req.DisplayName} wants to join",
                        FontSize = 11,
                        FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                        VerticalAlignment = VerticalAlignment.Center,
                        Foreground = new SolidColorBrush(p.PrimaryTextColor)
                    };
                    Grid.SetColumn(nameLbl, 0);
                    rg.Children.Add(nameLbl);

                    var btns = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
                    btns.Children.Add(MakePillButton("Approve", true, p, () => jam.ApproveJoin(req.ClientId)));
                    btns.Children.Add(MakePillButton("Deny", false, p, () => jam.DenyJoin(req.ClientId)));
                    Grid.SetColumn(btns, 1);
                    rg.Children.Add(btns);
                    reqRow.Child = rg;
                    headerStack.Children.Add(reqRow);
                }
            }
        }
        else if (jam.IsGuestControlLocked)
        {
            headerStack.Children.Add(MakeInfoBanner("Host Lock", "Host enabled Queue-Only mode — you can add songs & vote skip", p));
        }

        // 3. Listeners Chips
        if (room.Participants is { Count: > 0 } participants)
        {
            var pRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
            foreach (var part in participants)
            {
                bool isMe = part.ClientId == jam.ClientId;
                var chip = new Border
                {
                    CornerRadius = new CornerRadius(10),
                    Padding = new Thickness(7, 3, 7, 3),
                    Background = new SolidColorBrush(part.IsHost
                        ? Color.FromArgb(40, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B)
                        : Color.FromArgb(20, 255, 255, 255))
                };
                var cs = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
                cs.Children.Add(new TextBlock
                {
                    Text = part.IsHost ? $"👑 {part.DisplayName}" : (isMe ? $"{part.DisplayName} (You)" : part.DisplayName),
                    FontSize = 10,
                    Foreground = new SolidColorBrush(p.PrimaryTextColor)
                });
                if (jam.IsHost && !isMe)
                {
                    var kickBtn = MakeIconButton("\uE711", $"Remove {part.DisplayName}", p, () => jam.KickParticipant(part.ClientId),
                        Color.FromArgb(255, 235, 80, 85), size: 16);
                    cs.Children.Add(kickBtn);
                }
                chip.Child = cs;
                pRow.Children.Add(chip);
            }
            headerStack.Children.Add(new ScrollViewer
            {
                HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
                VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
                Content = pRow
            });
        }

        // 4. Reactions & Vote Skip Strip
        var reactRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        foreach (string emoji in new[] { "🔥", "❤️", "✨", "🙌", "😭", "🎉" })
        {
            string eCap = emoji;
            var rb = new Button
            {
                Content = eCap,
                FontSize = 12,
                Padding = new Thickness(6, 2, 6, 2),
                CornerRadius = new CornerRadius(9),
                BorderThickness = new Thickness(0),
                Background = new SolidColorBrush(Color.FromArgb(20, 255, 255, 255))
            };
            rb.Click += (_, _) => jam.SendReaction(eCap);
            reactRow.Children.Add(rb);
        }

        int total = Math.Max(1, jam.ParticipantCount);
        int needed = Math.Max(1, (int)Math.Ceiling(total * 0.5));
        var voteBtn = MakePillButton(
            $"⏭ {jam.SkipVoteCount}/{needed}",
            jam.HasVotedSkip,
            p,
            () => jam.ToggleVoteSkip());
        reactRow.Children.Add(voteBtn);
        headerStack.Children.Add(reactRow);

        // 6. Shared Lounge Queue
        var queue = room.Queue ?? Array.Empty<JamTrackInfo>();
        queueStack.Children.Add(new TextBlock
        {
            Text = queue.Count > 0 ? $"SHARED QUEUE ({queue.Count})" : "SHARED QUEUE (EMPTY)",
            FontSize = 9.5,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = new SolidColorBrush(p.TertiaryTextColor),
            Margin = new Thickness(2, 2, 0, 0)
        });

        for (int i = 0; i < queue.Count; i++)
        {
            int idx = i;
            var tr = queue[i];
            var card = MakeQueueRowCard($"{i + 1}. {tr.Title}", $"{tr.Artist} · added by {tr.AddedBy}", StringHelpers.FormatTime(tr.Duration), false, p);
            var swipe = new SwipeToDeleteContainer { RowContent = card };
            swipe.RowClicked += () =>
            {
                if (jam.IsGuestControlLocked)
                    ToastRequested?.Invoke("Host enabled Queue-Only mode");
                else
                    jam.PlayQueuedTrack(idx);
            };
            swipe.DeleteRequested += () => jam.RemoveQueuedTrack(idx, tr.VideoId);
            queueStack.Children.Add(swipe);
        }

        _loungeSearchField.ApplyTheme();
        _loungeSearchStatus.Foreground = new SolidColorBrush(p.SecondaryTextColor);
        _loungeHeaderHost.Child = headerStack;
        _loungeQueueHost.Child = queueStack;
    }

    private void TriggerLoungeSearch(string query, bool immediate)
    {
        _loungeSearchCts?.Cancel();
        int token = ++_loungeSearchToken;
        string trimmed = (query ?? string.Empty).Trim();
        if (string.IsNullOrEmpty(trimmed))
        {
            _loungeSearchResultsStack.Children.Clear();
            _loungeSearchResultsStack.Visibility = Visibility.Collapsed;
            _loungeSearchStatus.Visibility = Visibility.Collapsed;
            return;
        }

        (bool isVideo, string actual) = YtmJsonParsers.ParseSearchCommand(trimmed);
        if (string.IsNullOrEmpty(actual))
        {
            _loungeSearchResultsStack.Children.Clear();
            _loungeSearchResultsStack.Visibility = Visibility.Collapsed;
            _loungeSearchStatus.Text = "Type keywords after /video or / ...";
            _loungeSearchStatus.Visibility = Visibility.Visible;
            return;
        }

        _loungeSearchStatus.Text = isVideo ? $"Searching videos for \"{actual}\"..." : $"Searching \"{actual}\"...";
        _loungeSearchStatus.Visibility = Visibility.Visible;

        var cts = new CancellationTokenSource();
        _loungeSearchCts = cts;
        _ = Task.Run(async () =>
        {
            try
            {
                if (!immediate)
                    await Task.Delay(260, cts.Token);
                var tracks = await YtmClient.Shared.SearchTracksAsync(
                    actual, isVideo ? YtmSearchFilter.Videos : YtmSearchFilter.Songs, 6, cts.Token);
                if (cts.Token.IsCancellationRequested) return;

                EnqueueUi(() =>
                {
                    if (token != _loungeSearchToken) return;
                    RenderLoungeSearchResults(tracks, actual, isVideo);
                });
            }
            catch (OperationCanceledException) { }
            catch (Exception ex)
            {
                EnqueueUi(() =>
                {
                    if (token != _loungeSearchToken) return;
                    _loungeSearchResultsStack.Children.Clear();
                    _loungeSearchResultsStack.Visibility = Visibility.Collapsed;
                    _loungeSearchStatus.Text = !NetworkMonitor.Shared.IsReachable
                        ? "You're offline. Connect to search."
                        : $"Search error: {ex.Message}";
                    _loungeSearchStatus.Visibility = Visibility.Visible;
                });
            }
        });
    }

    private void RenderLoungeSearchResults(IReadOnlyList<YtmTrackRef> tracks, string query, bool isVideo)
    {
        _loungeSearchResultsStack.Children.Clear();
        if (tracks.Count == 0)
        {
            _loungeSearchResultsStack.Visibility = Visibility.Collapsed;
            _loungeSearchStatus.Text = $"No results for \"{query}\"";
            _loungeSearchStatus.Visibility = Visibility.Visible;
            return;
        }

        _loungeSearchStatus.Visibility = Visibility.Collapsed;
        _loungeSearchResultsStack.Visibility = Visibility.Visible;
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        foreach (var t in tracks)
        {
            var grid = new Grid { Padding = new Thickness(8, 4, 8, 4), ColumnSpacing = 6 };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var txt = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            txt.Children.Add(new TextBlock
            {
                Text = isVideo ? $"[VIDEO] {t.Title}" : t.Title,
                FontSize = 11,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                Foreground = new SolidColorBrush(p.PrimaryTextColor),
                TextTrimming = TextTrimming.CharacterEllipsis
            });
            txt.Children.Add(new TextBlock
            {
                Text = t.Artist,
                FontSize = 9.5,
                Foreground = new SolidColorBrush(p.SecondaryTextColor),
                TextTrimming = TextTrimming.CharacterEllipsis
            });
            Grid.SetColumn(txt, 0);
            grid.Children.Add(txt);

            var btns = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
            btns.Children.Add(MakePillButton("Next", false, p, () => QueueSearchedTrack(t, playNext: true)));
            btns.Children.Add(MakePillButton("+ Queue", true, p, () => QueueSearchedTrack(t, playNext: false)));
            Grid.SetColumn(btns, 1);
            grid.Children.Add(btns);

            _loungeSearchResultsStack.Children.Add(new Border
            {
                CornerRadius = new CornerRadius(10),
                Background = new SolidColorBrush(Color.FromArgb(24, 255, 255, 255)),
                Child = grid
            });
        }
    }

    private void QueueSearchedTrack(YtmTrackRef t, bool playNext)
    {
        var jam = ListenTogetherManager.Shared;
        jam.EnqueueTrack(new JamTrackInfo(t.VideoId, t.Title, t.Artist, t.ArtworkUrl, 0.0, jam.DisplayName), playNext);
        _loungeSearchField.Text = "";
        _loungeSearchResultsStack.Children.Clear();
        _loungeSearchResultsStack.Visibility = Visibility.Collapsed;
        _loungeSearchStatus.Visibility = Visibility.Collapsed;
        ToastRequested?.Invoke(playNext ? $"Queued next: {t.Title}" : $"Added to Lounge: {t.Title}");
    }

    private void CopyInviteLink()
    {
        string url = ListenTogetherManager.Shared.InviteWebUrl();
        if (string.IsNullOrEmpty(url)) return;
        try
        {
            var dp = new DataPackage();
            dp.SetText(url);
            Clipboard.SetContent(dp);
            ToastRequested?.Invoke($"Copied invite link ({ListenTogetherManager.Shared.ActiveCode})");
        }
        catch { }
    }

    private static Border MakeQueueRowCard(string title, string subtitle, string duration, bool isCurrent, ResolvedThemePalette p)
    {
        var rowGrid = new Grid { Padding = new Thickness(10, 6, 10, 6), ColumnSpacing = 8 };
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        stack.Children.Add(new TextBlock
        {
            Text = title,
            FontSize = 11.5,
            FontWeight = isCurrent ? Microsoft.UI.Text.FontWeights.Bold : Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = new SolidColorBrush(isCurrent ? p.AccentColor : p.PrimaryTextColor),
            TextTrimming = TextTrimming.CharacterEllipsis,
            MaxLines = 1
        });
        stack.Children.Add(new TextBlock
        {
            Text = subtitle,
            FontSize = 10,
            Foreground = new SolidColorBrush(p.SecondaryTextColor),
            TextTrimming = TextTrimming.CharacterEllipsis,
            MaxLines = 1
        });
        Grid.SetColumn(stack, 0);
        rowGrid.Children.Add(stack);

        if (!string.IsNullOrWhiteSpace(duration))
        {
            var durTb = new TextBlock
            {
                Text = duration,
                FontSize = 10,
                Foreground = new SolidColorBrush(isCurrent ? p.AccentColor : p.TertiaryTextColor),
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, isCurrent ? 0 : 24, 0)
            };
            Grid.SetColumn(durTb, 1);
            rowGrid.Children.Add(durTb);
        }

        return new Border
        {
            CornerRadius = new CornerRadius(11),
            Background = new SolidColorBrush(isCurrent
                ? Color.FromArgb(36, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B)
                : (p.IsLightSurface ? Color.FromArgb(16, 0, 0, 0) : Color.FromArgb(18, 255, 255, 255))),
            Child = rowGrid
        };
    }

    private static Border MakeInfoBanner(string title, string detail, ResolvedThemePalette p)
    {
        var st = new StackPanel { Spacing = 2 };
        st.Children.Add(new TextBlock
        {
            Text = title,
            FontSize = 10.5,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = new SolidColorBrush(p.PrimaryTextColor)
        });
        st.Children.Add(new TextBlock
        {
            Text = detail,
            FontSize = 10,
            TextWrapping = TextWrapping.Wrap,
            Foreground = new SolidColorBrush(p.SecondaryTextColor)
        });
        return new Border
        {
            CornerRadius = new CornerRadius(12),
            Padding = new Thickness(10, 7, 10, 7),
            Background = new SolidColorBrush(Color.FromArgb(26, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B)),
            Child = st
        };
    }

    private static Button MakePillButton(string text, bool highlighted, ResolvedThemePalette p, Action onClick)
    {
        var b = new Button
        {
            Padding = new Thickness(0),
            Content = new Border
            {
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(10, 4, 10, 4),
                Background = new SolidColorBrush(highlighted
                    ? p.AccentColor
                    : (p.IsLightSurface ? Color.FromArgb(20, 0, 0, 0) : Color.FromArgb(28, 255, 255, 255))),
                Child = new TextBlock
                {
                    Text = text,
                    FontSize = 10.5,
                    FontWeight = highlighted ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Medium,
                    Foreground = new SolidColorBrush(highlighted ? p.AccentForegroundColor : p.PrimaryTextColor),
                    HorizontalAlignment = HorizontalAlignment.Center
                }
            }
        };
        ReactiveIconButton.ApplyBorderlessTemplate(b);
        b.PointerEntered += (_, _) => b.Opacity = 0.85;
        b.PointerExited += (_, _) => b.Opacity = 1.0;
        b.Click += (_, _) => onClick();
        return b;
    }

    private static ReactiveIconButton MakeIconButton(
        string glyph,
        string tooltip,
        ResolvedThemePalette p,
        Action onClick,
        Color? tintOverride = null,
        double size = 24)
    {
        var btn = new ReactiveIconButton
        {
            Width = size,
            Height = size,
            Glyph = glyph,
            IconFontSize = size * 0.5,
            IconForeground = new SolidColorBrush(tintOverride ?? p.ButtonTintColor)
        };
        ToolTipService.SetToolTip(btn, tooltip);
        btn.Click += (_, _) => onClick();
        return btn;
    }
}
