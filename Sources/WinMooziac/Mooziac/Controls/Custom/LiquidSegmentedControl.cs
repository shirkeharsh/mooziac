using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Services.UI;
using Windows.UI;

namespace Mooziac.Controls.Custom;

/// <summary>
/// Translucent pill segmented selector mirroring LiquidGlassSegmentedSlider.swift.
/// </summary>
public sealed class LiquidSegmentedControl : UserControl
{
    public sealed record SegmentSpec(string? Glyph, string Title);

    private readonly Border _container = new();
    private readonly Grid _grid = new();
    private readonly List<Border> _buttons = [];
    private readonly List<TextBlock> _labels = [];
    private int _selectedIndex;

    public event Action<int>? SelectionChanged;

    public int SelectedIndex
    {
        get => _selectedIndex;
        set
        {
            if (value < 0 || value >= _buttons.Count) return;
            _selectedIndex = value;
            UpdateVisuals();
        }
    }

    public LiquidSegmentedControl(IReadOnlyList<SegmentSpec> segments, int defaultIndex = 0)
    {
        Height = 28;
        _container.CornerRadius = new CornerRadius(10);
        _container.BorderThickness = new Thickness(1);
        _container.Padding = new Thickness(3);
        _container.Height = 28;
        _container.Child = _grid;
        Content = _container;

        for (int i = 0; i < segments.Count; i++)
        {
            _grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            int idx = i;
            var seg = segments[i];

            var pill = new Border
            {
                CornerRadius = new CornerRadius(7),
                Padding = new Thickness(6, 2, 6, 2),
                Background = new SolidColorBrush(Colors.Transparent)
            };

            var stack = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Spacing = 4
            };
            if (!string.IsNullOrEmpty(seg.Glyph))
            {
                stack.Children.Add(new FontIcon
                {
                    Glyph = seg.Glyph,
                    FontFamily = Mooziac.Services.UI.AppFonts.IconFont,
                    FontSize = 11
                });
            }
            var tb = new TextBlock
            {
                Text = seg.Title,
                FontSize = 11,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                VerticalAlignment = VerticalAlignment.Center
            };
            stack.Children.Add(tb);
            pill.Child = stack;

            pill.PointerEntered += (_, _) => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
            pill.PointerExited += (_, _) => ProtectedCursor = null;
            pill.PointerPressed += (_, e) =>
            {
                e.Handled = true;
                if (_selectedIndex != idx)
                {
                    _selectedIndex = idx;
                    UpdateVisuals();
                    SelectionChanged?.Invoke(idx);
                }
            };

            Grid.SetColumn(pill, i);
            _grid.Children.Add(pill);
            _buttons.Add(pill);
            _labels.Add(tb);
        }

        _selectedIndex = Math.Clamp(defaultIndex, 0, Math.Max(0, segments.Count - 1));
        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(UpdateVisuals);
        UpdateVisuals();
    }

    public void UpdateVisuals()
    {
        var palette = ArtworkThemeManager.Shared.GetCurrentPalette();
        _container.Background = new SolidColorBrush(palette.IsLightSurface
            ? Color.FromArgb(165, 224, 226, 232)
            : Color.FromArgb(165, 30, 30, 36));
        _container.BorderBrush = new SolidColorBrush(palette.IsLightSurface
            ? Color.FromArgb(30, 0, 0, 0)
            : Color.FromArgb(36, 255, 255, 255));

        for (int i = 0; i < _buttons.Count; i++)
        {
            bool selected = i == _selectedIndex;
            _buttons[i].Background = new SolidColorBrush(selected
                ? (palette.IsLightSurface ? Color.FromArgb(245, 255, 255, 255) : Color.FromArgb(56, 255, 255, 255))
                : Colors.Transparent);
            _labels[i].Foreground = new SolidColorBrush(selected ? palette.PrimaryTextColor : palette.SecondaryTextColor);
        }
    }
}
