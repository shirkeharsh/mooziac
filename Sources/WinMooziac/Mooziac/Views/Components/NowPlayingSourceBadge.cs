using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Services.Bridge;
using Mooziac.Services.Bridge;
using Mooziac.Services.UI;
using Windows.UI;

namespace Mooziac.Views.Components;

/// <summary>
/// Compact pill badge showing active playback source (INNERTUBE / SAAVN / ADDON / LOSSLESS / LOCAL).
/// Mirrors macOS NowPlayingSourceBadge.swift.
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

    public NowPlayingSourceBadge()
    {
        _pill.CornerRadius = new CornerRadius(5);
        _pill.Padding = new Thickness(5, 1, 5, 1);
        _pill.Child = _label;
        Children.Add(_pill);
        Visibility = Visibility.Collapsed;

        BridgePlayerEngine.Shared.SourceBadgeChanged += (text, kind) =>
            DispatcherQueue?.TryEnqueue(() => Update(text, kind));
        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(ApplyTheme);

        Update(BridgePlayerEngine.Shared.ActiveBadgeText, BridgePlayerEngine.Shared.ActiveStream?.Provider);
        ApplyTheme();
    }

    public void Update(string text, StreamProviderKind? provider)
    {
        if (string.IsNullOrWhiteSpace(text))
        {
            Visibility = Visibility.Collapsed;
            return;
        }

        _label.Text = text.ToUpperInvariant();
        Visibility = Visibility.Visible;
        ApplyTheme(provider);
    }

    private void ApplyTheme() => ApplyTheme(BridgePlayerEngine.Shared.ActiveStream?.Provider);

    private void ApplyTheme(StreamProviderKind? provider)
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        Color accent = provider switch
        {
            StreamProviderKind.Addon => Color.FromArgb(255, 52, 211, 153),      // Emerald for lossless addons
            StreamProviderKind.JioSaavn => Color.FromArgb(255, 45, 212, 191),   // Teal for JioSaavn
            StreamProviderKind.InnerTube => p.AccentColor,
            _ => p.SecondaryTextColor
        };
        _pill.Background = new SolidColorBrush(Color.FromArgb(36, accent.R, accent.G, accent.B));
        _pill.BorderThickness = new Thickness(1);
        _pill.BorderBrush = new SolidColorBrush(Color.FromArgb(72, accent.R, accent.G, accent.B));
        _label.Foreground = new SolidColorBrush(accent);
    }
}
