using System.Numerics;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Mooziac.Core.Models;
using Mooziac.Services.UI;
using Windows.UI;

namespace Mooziac.Controls.Custom;

/// <summary>
/// Animated 32x18 capsule toggle adapting between Electric Cyan (Adaptive) and frosted neutral tones.
/// Mirrors NativeCapsuleToggleView.swift.
/// </summary>
public sealed class NativeCapsuleToggle : Grid
{
    private readonly Border _track = new();
    private readonly Ellipse _knob = new();
    private readonly TranslateTransform _knobTransform = new();
    private bool _isOn;

    public event Action<bool>? Toggled;

    public bool IsOn
    {
        get => _isOn;
        set
        {
            if (_isOn == value) return;
            _isOn = value;
            UpdateVisuals();
        }
    }

    public NativeCapsuleToggle()
    {
        Width = 36;
        Height = 20;
        VerticalAlignment = VerticalAlignment.Center;
        HorizontalAlignment = HorizontalAlignment.Right;
        Background = new SolidColorBrush(Colors.Transparent);

        _track.Width = 36;
        _track.Height = 20;
        _track.CornerRadius = new CornerRadius(10);
        _track.BorderThickness = new Thickness(1);
        Children.Add(_track);

        _knob.Width = 14;
        _knob.Height = 14;
        _knob.HorizontalAlignment = HorizontalAlignment.Left;
        _knob.VerticalAlignment = VerticalAlignment.Center;
        _knob.Margin = new Thickness(3, 0, 0, 0);
        _knob.RenderTransform = _knobTransform;
        _knob.Fill = new SolidColorBrush(Colors.White);
        Children.Add(_knob);

        PointerPressed += OnPointerPressed;
        PointerEntered += (_, _) => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
        PointerExited += (_, _) => ProtectedCursor = null;

        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(UpdateVisuals);
        UpdateVisuals();
    }

    private void OnPointerPressed(object sender, PointerRoutedEventArgs e)
    {
        e.Handled = true;
        IsOn = !IsOn;
        Toggled?.Invoke(IsOn);
    }

    public void UpdateVisuals()
    {
        var palette = ArtworkThemeManager.Shared.GetCurrentPalette();
        bool isAdaptive = palette.Design == PlayerDesign.Adaptive;
        bool isLight = palette.IsLightSurface;

        Color trackColor;
        Color trackBorder;
        Color knobColor = Colors.White;

        if (_isOn)
        {
            trackColor = isAdaptive
                ? Color.FromArgb(255, 0, 212, 255)
                : Color.FromArgb(255, 52, 199, 89); // Classic Apple emerald green switch
            trackBorder = Color.FromArgb(40, 255, 255, 255);
            knobColor = Colors.White;
        }
        else
        {
            trackColor = isLight ? Color.FromArgb(42, 0, 0, 0) : Color.FromArgb(38, 255, 255, 255);
            trackBorder = isLight ? Color.FromArgb(55, 0, 0, 0) : Color.FromArgb(50, 255, 255, 255);
            knobColor = Color.FromArgb(245, 248, 249, 252);
        }

        _track.Background = new SolidColorBrush(trackColor);
        _track.BorderBrush = new SolidColorBrush(trackBorder);
        _knob.Fill = new SolidColorBrush(knobColor);

        // Track 36px, Knob 14px, left Margin 3px -> OFF x=3 (Translate 0), ON x=19 (Translate 16) -> 3px right inset!
        _knobTransform.X = _isOn ? 16.0 : 0.0;
    }
}

/// <summary>
/// Apple-style 4-dot capsule selector (used to cycle Player Themes and Waveform Progress Styles).
/// Mirrors NativeCapsuleStepToggleView.swift.
/// </summary>
public sealed class NativeCapsuleStepToggle : Grid
{
    private readonly Border _pill = new();
    private readonly StackPanel _dotsRow = new();
    private readonly List<Ellipse> _dotViews = [];
    private int _stepIndex;

    public int TotalSteps { get; set; } = 4;
    public event Action<int>? Stepped;

    public int StepIndex
    {
        get => _stepIndex;
        set
        {
            _stepIndex = ((value % TotalSteps) + TotalSteps) % TotalSteps;
            UpdateDots();
        }
    }

    public NativeCapsuleStepToggle()
    {
        Width = 42;
        Height = 20;
        VerticalAlignment = VerticalAlignment.Center;
        HorizontalAlignment = HorizontalAlignment.Right;
        Background = new SolidColorBrush(Colors.Transparent);

        _pill.Width = 42;
        _pill.Height = 20;
        _pill.CornerRadius = new CornerRadius(10);
        _pill.BorderThickness = new Thickness(1);
        Children.Add(_pill);

        _dotsRow.Orientation = Orientation.Horizontal;
        _dotsRow.Spacing = 3.5;
        _dotsRow.HorizontalAlignment = HorizontalAlignment.Center;
        _dotsRow.VerticalAlignment = VerticalAlignment.Center;
        for (int i = 0; i < 4; i++)
        {
            var dot = new Ellipse { Width = 4.5, Height = 4.5, VerticalAlignment = VerticalAlignment.Center };
            _dotViews.Add(dot);
            _dotsRow.Children.Add(dot);
        }
        _pill.Child = _dotsRow;

        PointerPressed += (_, e) =>
        {
            e.Handled = true;
            StepIndex = (_stepIndex + 1) % TotalSteps;
            Stepped?.Invoke(_stepIndex);
        };
        PointerEntered += (_, _) => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
        PointerExited += (_, _) => ProtectedCursor = null;

        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(UpdateDots);
        UpdateDots();
    }

    private void UpdateDots()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        _pill.Background = new SolidColorBrush(p.IsLightSurface
            ? Color.FromArgb(24, 0, 0, 0)
            : Color.FromArgb(32, 255, 255, 255));
        _pill.BorderBrush = new SolidColorBrush(p.IsLightSurface
            ? Color.FromArgb(55, 0, 0, 0)
            : Color.FromArgb(65, 255, 255, 255));

        for (int i = 0; i < _dotViews.Count; i++)
        {
            bool active = i == _stepIndex;
            _dotViews[i].Visibility = i < TotalSteps ? Visibility.Visible : Visibility.Collapsed;
            _dotViews[i].Width = active ? 6.0 : 4.0;
            _dotViews[i].Height = active ? 6.0 : 4.0;
            _dotViews[i].Fill = new SolidColorBrush(active
                ? p.AccentColor
                : Color.FromArgb(115, p.PrimaryTextColor.R, p.PrimaryTextColor.G, p.PrimaryTextColor.B));
        }
    }
}
