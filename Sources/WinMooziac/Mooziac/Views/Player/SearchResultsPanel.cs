using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Controls.Custom;
using Mooziac.Core.Data;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Services.Network;
using Mooziac.Services.Library;
using Mooziac.Services.Playback;
using Mooziac.Services.UI;
using Windows.UI;

namespace Mooziac.Views.Player;

/// <summary>
/// Live debounced YouTube Music search results panel with play, queue, like, and VIDEO pill badges.
/// Mirrors SearchResultsPanel.swift.
/// </summary>
public sealed class SearchResultsPanel : Grid
{
    private readonly StackPanel _rowsStack = new() { Spacing = 4 };
    private readonly TextBlock _statusLabel = new();
    private CancellationTokenSource? _searchCts;
    private int _searchToken;
    private bool _lastSearchWasVideo;
    private List<YtmTrackRef> _lastTracks = [];

    public event Action<YtmTrackRef>? TrackSelected;

    public SearchResultsPanel()
    {
        var scroll = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };

        var outer = new StackPanel { Spacing = 6, Padding = new Thickness(0, 2, 6, 4) };
        _statusLabel.FontSize = 11;
        _statusLabel.Text = "Type to search YouTube Music...";
        _statusLabel.Margin = new Thickness(4, 4, 4, 2);
        outer.Children.Add(_statusLabel);
        outer.Children.Add(_rowsStack);
        scroll.Content = outer;
        Children.Add(scroll);

        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(ApplyTheme);
        ApplyTheme();
    }

    public void TriggerLiveSearch(string query)
    {
        string trimmed = (query ?? string.Empty).Trim();
        _searchCts?.Cancel();
        int token = ++_searchToken;

        if (string.IsNullOrEmpty(trimmed))
        {
            _lastTracks.Clear();
            _rowsStack.Children.Clear();
            _statusLabel.Text = "Type to search YouTube Music (or /video for videos)...";
            _statusLabel.Visibility = Visibility.Visible;
            return;
        }

        (bool isVideoQuery, string actualQuery) = YtmJsonParsers.ParseSearchCommand(trimmed);
        if (string.IsNullOrEmpty(actualQuery))
        {
            _lastTracks.Clear();
            _rowsStack.Children.Clear();
            _statusLabel.Text = "Type keywords after /video or / ...";
            _statusLabel.Visibility = Visibility.Visible;
            return;
        }

        _lastSearchWasVideo = isVideoQuery;
        var cts = new CancellationTokenSource();
        _searchCts = cts;
        _statusLabel.Text = isVideoQuery ? $"Searching videos for \"{actualQuery}\"..." : $"Searching \"{actualQuery}\"...";
        _statusLabel.Visibility = Visibility.Visible;

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(260, cts.Token);
                var filter = isVideoQuery ? YtmSearchFilter.Videos : YtmSearchFilter.Songs;
                var tracks = await YtmClient.Shared.SearchTracksAsync(actualQuery, filter, 12, cts.Token);
                if (cts.Token.IsCancellationRequested) return;

                DispatcherQueue?.TryEnqueue(() =>
                {
                    if (token != _searchToken) return;
                    RenderResults(tracks, actualQuery, isVideoQuery);
                });
            }
            catch (OperationCanceledException) { }
            catch (Exception ex)
            {
                DispatcherQueue?.TryEnqueue(() =>
                {
                    if (token != _searchToken) return;
                    _statusLabel.Text = !NetworkMonitor.Shared.IsReachable
                        ? "You're offline. Connect to search YouTube Music."
                        : $"Search error: {ex.Message}";
                    _statusLabel.Visibility = Visibility.Visible;
                });
            }
        });
    }

    public async Task PlayTopResultAsync(string query)
    {
        (bool isVideoQuery, string actualQuery) = YtmJsonParsers.ParseSearchCommand(query);
        if (string.IsNullOrWhiteSpace(actualQuery)) return;

        if (_lastTracks.Count > 0 && _lastSearchWasVideo == isVideoQuery)
        {
            TrackSelected?.Invoke(_lastTracks[0]);
            return;
        }

        var filter = isVideoQuery ? YtmSearchFilter.Videos : YtmSearchFilter.Songs;
        _statusLabel.Text = isVideoQuery ? $"Playing top video for \"{actualQuery}\"..." : $"Playing \"{actualQuery}\"...";
        _statusLabel.Visibility = Visibility.Visible;

        try
        {
            var tracks = await YtmClient.Shared.SearchTracksAsync(actualQuery, filter, 10);
            DispatcherQueue?.TryEnqueue(() =>
            {
                RenderResults(tracks, actualQuery, isVideoQuery);
                if (tracks.Count > 0)
                    TrackSelected?.Invoke(tracks[0]);
            });
        }
        catch (Exception ex)
        {
            DispatcherQueue?.TryEnqueue(() =>
            {
                _statusLabel.Text = $"Search error: {ex.Message}";
                _statusLabel.Visibility = Visibility.Visible;
            });
        }
    }

    private void RenderResults(IReadOnlyList<YtmTrackRef> tracks, string query, bool isVideoQuery)
    {
        _lastTracks = tracks.Select(t => isVideoQuery ? t with { IsVideo = true } : t).ToList();
        _rowsStack.Children.Clear();
        if (_lastTracks.Count == 0)
        {
            _statusLabel.Text = $"No results for \"{query}\"";
            _statusLabel.Visibility = Visibility.Visible;
            return;
        }

        _statusLabel.Visibility = Visibility.Collapsed;
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();

        foreach (var track in _lastTracks)
        {
            var row = BuildRow(track, p);
            _rowsStack.Children.Add(row);
        }
    }

    private UIElement BuildRow(YtmTrackRef track, ResolvedThemePalette p)
    {
        var cardBg = p.IsLightSurface ? Color.FromArgb(14, 0, 0, 0) : Color.FromArgb(16, 255, 255, 255);
        var cardHoverBg = p.IsLightSurface ? Color.FromArgb(28, 0, 0, 0) : Color.FromArgb(34, 255, 255, 255);
        var cardBorder = p.IsLightSurface ? Color.FromArgb(20, 0, 0, 0) : Color.FromArgb(18, 255, 255, 255);
        var border = new Border
        {
            Height = 46,
            CornerRadius = new CornerRadius(10),
            BorderThickness = new Thickness(1),
            BorderBrush = new SolidColorBrush(cardBorder),
            Padding = new Thickness(7, 4, 6, 4),
            Background = new SolidColorBrush(cardBg)
        };

        var grid = new Grid { ColumnSpacing = 8 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var art = new Image
        {
            Width = 34,
            Height = 34,
            Stretch = Stretch.UniformToFill,
            Source = AppArtworkHelper.GetDefaultAssetImageSource()
        };
        var artClip = new Border
        {
            Width = 34,
            Height = 34,
            CornerRadius = new CornerRadius(7),
            VerticalAlignment = VerticalAlignment.Center,
            Child = art
        };
        UiClipHelper.ApplyRoundedClip(artClip, 7f, 7f);
        Grid.SetColumn(artClip, 0);
        grid.Children.Add(artClip);

        if (!string.IsNullOrEmpty(track.ArtworkUrl) || !string.IsNullOrEmpty(track.VideoId))
        {
            _ = AppArtworkHelper.Shared.LoadArtworkAsync(track.ArtworkUrl, fallbackVideoId: track.VideoId).ContinueWith(t =>
            {
                if (t.IsCompletedSuccessfully)
                    DispatcherQueue?.TryEnqueue(() => art.Source = t.Result.ImageSource);
            });
        }

        var textStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        var titleRow = new Grid { ColumnSpacing = 5 };
        if (track.IsVideo)
        {
            titleRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            titleRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

            var badge = new Border
            {
                CornerRadius = new CornerRadius(4),
                Padding = new Thickness(4, 1, 4, 1),
                Background = new SolidColorBrush(Color.FromArgb(220, 235, 51, 56)),
                VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock
                {
                    Text = "VIDEO",
                    FontSize = 8,
                    FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                    Foreground = new SolidColorBrush(Colors.White)
                }
            };
            Grid.SetColumn(badge, 0);
            titleRow.Children.Add(badge);

            var titleTb = new TextBlock
            {
                Text = track.Title,
                FontSize = 11.5,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                Foreground = new SolidColorBrush(p.PrimaryTextColor),
                TextTrimming = TextTrimming.CharacterEllipsis,
                MaxLines = 1,
                VerticalAlignment = VerticalAlignment.Center
            };
            Grid.SetColumn(titleTb, 1);
            titleRow.Children.Add(titleTb);
        }
        else
        {
            titleRow.Children.Add(new TextBlock
            {
                Text = track.Title,
                FontSize = 11.5,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                Foreground = new SolidColorBrush(p.PrimaryTextColor),
                TextTrimming = TextTrimming.CharacterEllipsis,
                MaxLines = 1,
                VerticalAlignment = VerticalAlignment.Center
            });
        }
        textStack.Children.Add(titleRow);

        string sub = string.Join(" · ", new[] { track.Artist, track.Album }.Where(s => !string.IsNullOrEmpty(s)));
        textStack.Children.Add(new TextBlock
        {
            Text = sub,
            FontSize = 10,
            Foreground = new SolidColorBrush(p.SecondaryTextColor),
            TextTrimming = TextTrimming.CharacterEllipsis,
            MaxLines = 1
        });
        Grid.SetColumn(textStack, 1);
        grid.Children.Add(textStack);

        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        var queueBtn = new ReactiveIconButton { Width = 22, Height = 22, Glyph = "\uE710", IconFontSize = 11, IconForeground = new SolidColorBrush(p.ButtonTintColor) };
        ToolTipService.SetToolTip(queueBtn, "Add to Queue");
        queueBtn.Click += (_, _) =>
        {
            PlaylistPlaybackController.Shared.EnqueueSearchResult(new PlaylistItemRecord(
                Guid.NewGuid().ToString(), "search_queue", 0, "yt", track.VideoId, track.VideoId, null,
                track.Title, track.Artist, track.ArtworkUrl, track.Duration));
        };

        bool isLiked = LikedSongsManager.Shared.IsLiked(track.VideoId);
        var likeBtn = new ReactiveIconButton
        {
            Width = 22,
            Height = 22,
            Glyph = isLiked ? "\uEB52" : "\uEB51",
            IconFontSize = 11,
            IconForeground = new SolidColorBrush(isLiked ? Color.FromArgb(255, 255, 64, 96) : p.ButtonTintColor)
        };
        ToolTipService.SetToolTip(likeBtn, isLiked ? "Remove from Liked Songs" : "Add to Liked Songs");
        likeBtn.Click += (_, _) =>
        {
            isLiked = !isLiked;
            LikedSongsManager.Shared.RecordOnlineLikeToggle(isLiked, track.VideoId, track.Title, track.Artist, track.Album, track.ArtworkUrl, 0);
            likeBtn.Glyph = isLiked ? "\uEB52" : "\uEB51";
            likeBtn.IconForeground = new SolidColorBrush(isLiked ? Color.FromArgb(255, 255, 64, 96) : p.ButtonTintColor);
        };

        var addPlaylistBtn = new ReactiveIconButton
        {
            Width = 22,
            Height = 22,
            Glyph = "\uE712",
            IconFontSize = 11,
            IconForeground = new SolidColorBrush(p.ButtonTintColor)
        };
        ToolTipService.SetToolTip(addPlaylistBtn, "Add to Playlist");
        addPlaylistBtn.Click += (_, _) =>
        {
            var menu = new MenuFlyout();
            var playlists = PlaylistManager.Shared.FetchPlaylists();
            if (playlists.Count == 0)
            {
                menu.Items.Add(new MenuFlyoutItem { Text = "No playlists yet", IsEnabled = false });
            }
            else
            {
                foreach (var pl in playlists)
                {
                    var item = new MenuFlyoutItem { Text = pl.Name };
                    item.Click += (_, _) =>
                    {
                        PlaylistManager.Shared.AppendTrack(new PlaylistItemRecord(
                            Guid.NewGuid().ToString(), pl.Id, 0, "yt", track.VideoId,
                            track.VideoId, null, track.Title, track.Artist, track.ArtworkUrl,
                            track.Duration, isLiked, DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
                    };
                    menu.Items.Add(item);
                }
            }
            menu.ShowAt(addPlaylistBtn);
        };

        actions.Children.Add(queueBtn);
        actions.Children.Add(likeBtn);
        actions.Children.Add(addPlaylistBtn);
        Grid.SetColumn(actions, 2);
        grid.Children.Add(actions);

        border.Child = grid;
        border.PointerEntered += (_, _) =>
        {
            ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
            border.Background = new SolidColorBrush(cardHoverBg);
        };
        border.PointerExited += (_, _) =>
        {
            ProtectedCursor = null;
            border.Background = new SolidColorBrush(cardBg);
        };
        border.Tapped += (_, e) =>
        {
            if (e.OriginalSource is DependencyObject src && IsChildOf(src, actions)) return;
            TrackSelected?.Invoke(track);
        };
        return border;
    }

    private static bool IsChildOf(DependencyObject? node, DependencyObject ancestor)
    {
        while (node is not null)
        {
            if (ReferenceEquals(node, ancestor)) return true;
            node = VisualTreeHelper.GetParent(node);
        }
        return false;
    }

    private void ApplyTheme()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        _statusLabel.Foreground = new SolidColorBrush(p.SecondaryTextColor);
    }
}
