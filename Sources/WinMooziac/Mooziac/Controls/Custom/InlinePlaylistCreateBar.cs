using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Services.UI;
using Windows.System;
using Windows.UI;

namespace Mooziac.Controls.Custom;

/// <summary>
/// Sleek inline glass capsule bar for creating a new playlist without blocking system ContentDialogs.
/// Mirrors macOS SettingsPanel inlineCreateContainer.
/// </summary>
public sealed class InlinePlaylistCreateBar : UserControl
{
    private readonly Border _container = new();
    private readonly FontIcon _icon = new();
    private readonly TextBox _input = new();
    private readonly Button _confirmBtn = new();
    private readonly ReactiveIconButton _cancelBtn = new();

    public event Action<string>? CreateConfirmed;
    public event Action? Cancelled;

    public bool HasFocus => _input.FocusState != FocusState.Unfocused;

    public InlinePlaylistCreateBar()
    {
        Visibility = Visibility.Collapsed;
        Tag = "interactive";

        _container.CornerRadius = new CornerRadius(12);
        _container.BorderThickness = new Thickness(1);
        _container.Padding = new Thickness(10, 4, 6, 4);

        var row = new Grid { ColumnSpacing = 6 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _icon.FontFamily = AppFonts.IconFont;
        _icon.Glyph = "\uE8FD";
        _icon.FontSize = 12;
        _icon.VerticalAlignment = VerticalAlignment.Center;

        ConfigureBorderlessTextBox(_input, "New playlist name...");
        _input.FontSize = 11.5;
        _input.KeyDown += (_, e) =>
        {
            if (e.Key == VirtualKey.Enter)
            {
                e.Handled = true;
                Submit();
            }
            else if (e.Key == VirtualKey.Escape)
            {
                e.Handled = true;
                Close();
                Cancelled?.Invoke();
            }
        };

        _confirmBtn.Content = "Create";
        _confirmBtn.FontSize = 10.5;
        _confirmBtn.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        _confirmBtn.CornerRadius = new CornerRadius(9);
        _confirmBtn.BorderThickness = new Thickness(0);
        _confirmBtn.Padding = new Thickness(10, 4, 10, 4);
        _confirmBtn.VerticalAlignment = VerticalAlignment.Center;
        _confirmBtn.Click += (_, _) => Submit();

        _cancelBtn.Width = 22;
        _cancelBtn.Height = 22;
        _cancelBtn.Glyph = "\uE711";
        _cancelBtn.IconFontSize = 10;
        _cancelBtn.VerticalAlignment = VerticalAlignment.Center;
        ToolTipService.SetToolTip(_cancelBtn, "Cancel");
        _cancelBtn.Click += (_, _) =>
        {
            Close();
            Cancelled?.Invoke();
        };

        Grid.SetColumn(_icon, 0);
        Grid.SetColumn(_input, 1);
        Grid.SetColumn(_confirmBtn, 2);
        Grid.SetColumn(_cancelBtn, 3);

        row.Children.Add(_icon);
        row.Children.Add(_input);
        row.Children.Add(_confirmBtn);
        row.Children.Add(_cancelBtn);
        _container.Child = row;
        Content = _container;

        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(ApplyTheme);
        ApplyTheme();
    }

    public static void ConfigureBorderlessTextBox(TextBox box, string placeholder)
    {
        box.PlaceholderText = placeholder;
        box.BorderThickness = new Thickness(0);
        box.Background = new SolidColorBrush(Colors.Transparent);
        box.MinHeight = 0;
        box.MinWidth = 0;
        box.Padding = new Thickness(0);
        box.VerticalAlignment = VerticalAlignment.Center;
        box.VerticalContentAlignment = VerticalAlignment.Center;

        var transparent = new SolidColorBrush(Colors.Transparent);
        box.Resources["TextControlBackground"] = transparent;
        box.Resources["TextControlBackgroundPointerOver"] = transparent;
        box.Resources["TextControlBackgroundFocused"] = transparent;
        box.Resources["TextControlBorderBrush"] = transparent;
        box.Resources["TextControlBorderBrushPointerOver"] = transparent;
        box.Resources["TextControlBorderBrushFocused"] = transparent;
        box.Resources["TextControlBorderThemeThickness"] = new Thickness(0);
        box.Resources["TextControlBorderThemeThicknessFocused"] = new Thickness(0);
    }

    public void Open(string? initialText = null)
    {
        _input.Text = initialText ?? string.Empty;
        Visibility = Visibility.Visible;
        ApplyTheme();
        _ = DispatcherQueue?.TryEnqueue(() =>
        {
            _input.Focus(FocusState.Programmatic);
            if (!string.IsNullOrEmpty(_input.Text))
                _input.SelectAll();
        });
    }

    public void Close()
    {
        _input.Text = string.Empty;
        Visibility = Visibility.Collapsed;
    }

    private void Submit()
    {
        string name = _input.Text.Trim();
        if (string.IsNullOrWhiteSpace(name))
        {
            _input.Focus(FocusState.Programmatic);
            return;
        }
        Close();
        CreateConfirmed?.Invoke(name);
    }

    public void ApplyTheme()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        _container.Background = new SolidColorBrush(p.IsLightSurface
            ? Color.FromArgb(26, 0, 0, 0)
            : Color.FromArgb(26, 255, 255, 255));
        _container.BorderBrush = new SolidColorBrush(Color.FromArgb(140, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B));
        _icon.Foreground = new SolidColorBrush(p.AccentColor);
        _input.Foreground = new SolidColorBrush(p.PrimaryTextColor);
        _input.Resources["TextControlForeground"] = new SolidColorBrush(p.PrimaryTextColor);
        _input.Resources["TextControlForegroundFocused"] = new SolidColorBrush(p.PrimaryTextColor);
        _input.Resources["TextControlPlaceholderForeground"] = new SolidColorBrush(p.TertiaryTextColor);
        _input.Resources["TextControlPlaceholderForegroundFocused"] = new SolidColorBrush(p.TertiaryTextColor);
        _confirmBtn.Background = new SolidColorBrush(p.AccentColor);
        _confirmBtn.Foreground = new SolidColorBrush(p.AccentForegroundColor);
        _cancelBtn.IconForeground = new SolidColorBrush(p.SecondaryTextColor);
    }
}
