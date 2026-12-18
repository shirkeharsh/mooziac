using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Services.Lyrics;
using Mooziac.Services.Playback;
using Windows.Foundation;
using Windows.UI;

namespace Mooziac.Views.Player;

/// <summary>
/// Hero 3D Dynamic Lyrics stage with ±14° PlaneProjection perspective on previous/next lines,
/// radial ambient spotlight, glass active capsule, and per-word karaoke highlighting.
/// Mirrors HeroLyricsView in SettingsPanel+VisualStage.swift.
/// </summary>
public sealed class HeroLyricsView : Grid
{
    private readonly Border _ambientSpotlight = new();
    private readonly TextBlock _prevLabel = new();
    private readonly Border _activeCapsule = new();
    private readonly TextBlock _currentLabel = new();
    private readonly TextBlock _nextLabel = new();
    private readonly DispatcherTimer _syncTimer = new();

    private IReadOnlyList<LrcLine> _lines = [];
    private int _lastRenderedIndex = -999;
    private int _lastRenderedWordIndex = -999;
    private Color _accentColor = Color.FromArgb(255, 242, 89, 89);

    public bool HasLyrics => _lines.Count > 0;

    public HeroLyricsView()
    {
        Background = new SolidColorBrush(Colors.Transparent);
        Padding = new Thickness(14, 10, 14, 10);

        UpdateSpotlightBrush();
        Children.Add(_ambientSpotlight);

        var stack = new StackPanel
        {
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            Spacing = 7
        };

        var prevContainer = new Border
        {
            Projection = new PlaneProjection { RotationX = -14.0 },
            Opacity = 0.48,
            HorizontalAlignment = HorizontalAlignment.Stretch
        };
        _prevLabel.FontSize = 12;
        _prevLabel.FontWeight = Microsoft.UI.Text.FontWeights.Medium;
        _prevLabel.Foreground = new SolidColorBrush(Color.FromArgb(220, 255, 255, 255));
        _prevLabel.TextAlignment = TextAlignment.Center;
        _prevLabel.TextTrimming = TextTrimming.CharacterEllipsis;
        _prevLabel.MaxLines = 1;
        prevContainer.Child = _prevLabel;
        stack.Children.Add(prevContainer);

        _activeCapsule.CornerRadius = new CornerRadius(14);
        _activeCapsule.Background = new SolidColorBrush(Color.FromArgb(30, 255, 255, 255));
        _activeCapsule.BorderBrush = new SolidColorBrush(Color.FromArgb(72, 255, 255, 255));
        _activeCapsule.BorderThickness = new Thickness(0.8);
        _activeCapsule.Padding = new Thickness(14, 8, 14, 8);
        _activeCapsule.HorizontalAlignment = HorizontalAlignment.Center;

        _currentLabel.FontSize = 15.5;
        _currentLabel.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _currentLabel.Foreground = new SolidColorBrush(Colors.White);
        _currentLabel.TextAlignment = TextAlignment.Center;
        _currentLabel.TextWrapping = TextWrapping.Wrap;
        _currentLabel.MaxLines = 2;
        _activeCapsule.Child = _currentLabel;
        stack.Children.Add(_activeCapsule);

        var nextContainer = new Border
        {
            Projection = new PlaneProjection { RotationX = 14.0 },
            Opacity = 0.48,
            HorizontalAlignment = HorizontalAlignment.Stretch
        };
        _nextLabel.FontSize = 12;
        _nextLabel.FontWeight = Microsoft.UI.Text.FontWeights.Medium;
        _nextLabel.Foreground = new SolidColorBrush(Color.FromArgb(220, 255, 255, 255));
        _nextLabel.TextAlignment = TextAlignment.Center;
        _nextLabel.TextTrimming = TextTrimming.CharacterEllipsis;
        _nextLabel.MaxLines = 1;
        nextContainer.Child = _nextLabel;
        stack.Children.Add(nextContainer);

        Children.Add(stack);

        _syncTimer.Interval = TimeSpan.FromMilliseconds(60);
        _syncTimer.Tick += (_, _) => SyncToCurrentTime();

        Loaded += (_, _) =>
        {
            if (_lines.Count > 0 && !Mooziac.Services.UI.UiActivity.IsSuspended) _syncTimer.Start();
        };
        Unloaded += (_, _) => _syncTimer.Stop();
        Mooziac.Services.UI.UiActivity.Changed += () =>
        {
            if (Mooziac.Services.UI.UiActivity.IsSuspended) _syncTimer.Stop();
            else if (_lines.Count > 0) { SyncToCurrentTime(); _syncTimer.Start(); }
        };
    }

    public void SetAccentColor(Color color)
    {
        _accentColor = color;
        UpdateSpotlightBrush();
        _activeCapsule.BorderBrush = new SolidColorBrush(Color.FromArgb(95, color.R, color.G, color.B));
    }

    public void SetLyrics(IReadOnlyList<LrcLine> lines)
    {
        _lines = lines;
        _lastRenderedIndex = -999;
        _lastRenderedWordIndex = -999;
        if (lines.Count > 0)
        {
            SyncToCurrentTime();
            if (!Mooziac.Services.UI.UiActivity.IsSuspended) _syncTimer.Start();
        }
        else
        {
            _syncTimer.Stop();
            _prevLabel.Text = "";
            _currentLabel.Inlines.Clear();
            _currentLabel.Text = "";
            _nextLabel.Text = "";
        }
    }

    public void ShowPlaceholder(string text)
    {
        _lines = [];
        _lastRenderedIndex = -999;
        _lastRenderedWordIndex = -999;
        _syncTimer.Stop();
        _prevLabel.Text = "";
        _currentLabel.Inlines.Clear();
        _currentLabel.Text = text;
        _nextLabel.Text = "";
    }

    private void SyncToCurrentTime()
    {
        if (_lines.Count == 0) return;
        double now = NowPlayingManager.Shared.CurrentState.GetAccurateTime() + 0.12;
        int activeIdx = -1;
        for (int i = 0; i < _lines.Count; i++)
        {
            if (_lines[i].Timestamp <= now) activeIdx = i;
            else break;
        }

        int activeWordIdx = -1;
        if (activeIdx >= 0 && _lines[activeIdx].Words is { Count: > 0 } words)
        {
            for (int w = 0; w < words.Count; w++)
            {
                if (now >= words[w].StartTime) activeWordIdx = w;
                else break;
            }
        }

        if (activeIdx == _lastRenderedIndex && activeWordIdx == _lastRenderedWordIndex) return;
        _lastRenderedIndex = activeIdx;
        _lastRenderedWordIndex = activeWordIdx;

        if (activeIdx < 0)
        {
            _prevLabel.Text = "";
            _currentLabel.Inlines.Clear();
            _currentLabel.Text = "•••";
            _nextLabel.Text = _lines.Count > 0 ? _lines[0].Text : "";
            return;
        }

        _prevLabel.Text = activeIdx > 0 ? _lines[activeIdx - 1].Text : "";
        _nextLabel.Text = activeIdx + 1 < _lines.Count ? _lines[activeIdx + 1].Text : "";

        var activeLine = _lines[activeIdx];
        if (activeLine.Words is { Count: > 0 } wList && activeWordIdx >= 0)
        {
            _currentLabel.Inlines.Clear();
            var brightBrush = new SolidColorBrush(Colors.White);
            var dimBrush = new SolidColorBrush(Color.FromArgb(145, 255, 255, 255));
            for (int w = 0; w < wList.Count; w++)
            {
                if (w > 0) _currentLabel.Inlines.Add(new Run { Text = " " });
                _currentLabel.Inlines.Add(new Run
                {
                    Text = wList[w].Text,
                    Foreground = w <= activeWordIdx ? brightBrush : dimBrush
                });
            }
        }
        else
        {
            _currentLabel.Inlines.Clear();
            _currentLabel.Text = string.IsNullOrWhiteSpace(activeLine.Text) ? "♫" : activeLine.Text;
        }
    }

    private void UpdateSpotlightBrush()
    {
        var grad = new RadialGradientBrush
        {
            Center = new Point(0.5, 0.5),
            GradientOrigin = new Point(0.5, 0.5),
            RadiusX = 0.75,
            RadiusY = 0.75
        };
        grad.GradientStops.Add(new GradientStop { Color = Color.FromArgb(72, _accentColor.R, _accentColor.G, _accentColor.B), Offset = 0.0 });
        grad.GradientStops.Add(new GradientStop { Color = Color.FromArgb(12, _accentColor.R, _accentColor.G, _accentColor.B), Offset = 0.65 });
        grad.GradientStops.Add(new GradientStop { Color = Colors.Transparent, Offset = 1.0 });
        _ambientSpotlight.Background = grad;
    }
}
