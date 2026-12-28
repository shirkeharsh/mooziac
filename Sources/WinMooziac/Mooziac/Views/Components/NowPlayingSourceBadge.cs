using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Services.Bridge;
using Mooziac.Services.Bridge;
using Mooziac.Services.UI;
using Windows.UI;

namespace Mooziac.Views.Components;

/// <summary>
/// Compact pill badge showing active playback source (INNERTUBE / SAAVN / ADDON / LOSSLESS / LOCAL)
/// and optional full quality summary inside MooziacHubWindow.
/// Derives from Grid (WinUI Border is sealed).
/// </summary>
public sealed class NowPlayingSourceBadge : Grid
{
    private readonly Border _pill = new();
    private readonly TextBlock _label = new()
    {
        FontSize = 8.5,
        FontWeight = Microsoft.UI.Text.FontWeights.Bold,
        CharacterSpacing = 40,
        VerticalAlignment = VerticalAlignment.Center
    };

    private readonly bool _showDetail;
    private string _currentText = "";
    private StreamProviderKind? _currentProvider;

    public NowPlayingSourceBadge() : this(showDetail: false) { }

    public NowPlayingSourceBadge(bool showDetail)
    {
        _showDetail = showDetail;
        _pill.CornerRadius = new CornerRadius(showDetail ? 7 : 5);
        _pill.Padding = showDetail ? new Thickness(7, 2.5, 7, 2.5) : new Thickness(5, 1, 5, 1);
        if (showDetail) _label.FontSize = 9.5;
        _pill.Child = _label;
        Children.Add(_pill);
        Visibility = Visibility.Collapsed;

        BridgePlayerEngine.Shared.SourceDetailChanged += (badge, detail, kind) =>
            DispatcherQueue?.TryEnqueue(() => Update(_showDetail ? (string.IsNullOrWhiteSpace(detail) ? badge : detail) : badge, kind));
        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(ApplyTheme);

        string initial = _showDetail
            ? (!string.IsNullOrWhiteSpace(BridgePlayerEngine.Shared.ActiveDetailText)
                ? BridgePlayerEngine.Shared.ActiveDetailText
                : BridgePlayerEngine.Shared.ActiveBadgeText)
            : BridgePlayerEngine.Shared.ActiveBadgeText;
        Update(initial, BridgePlayerEngine.Shared.ActiveStream?.Provider);
        ApplyTheme();
    }

    public void Update(string text, StreamProviderKind? provider)
    {
        _currentText = text ?? "";
        _currentProvider = provider;

        if (string.IsNullOrWhiteSpace(_currentText))
        {
            Visibility = Visibility.Collapsed;
            return;
        }

        _label.Text = _currentText.ToUpperInvariant();
        Visibility = Visibility.Visible;
        ApplyTheme(provider);
    }

    private void ApplyTheme() => ApplyTheme(_currentProvider);

    private void ApplyTheme(StreamProviderKind? provider)
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        Color accent = provider switch
        {
            StreamProviderKind.Addon => Color.FromArgb(255, 52, 211, 153),      // Emerald = lossless Addon
            StreamProviderKind.JioSaavn => Color.FromArgb(255, 45, 212, 191),   // Teal = JioSaavn
            StreamProviderKind.InnerTube => p.AccentColor,                      // Accent = InnerTube
            _ => p.SecondaryTextColor                                           // Neutral = Local / Web
        };
        _pill.Background = new SolidColorBrush(Color.FromArgb(36, accent.R, accent.G, accent.B));
        _pill.BorderThickness = new Thickness(1);
        _pill.BorderBrush = new SolidColorBrush(Color.FromArgb(80, accent.R, accent.G, accent.B));
        _label.Foreground = new SolidColorBrush(accent);
    }
}
