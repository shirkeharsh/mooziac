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
/// Rounded crystal glass capsule search box mirroring GlassSearchField.swift.
/// </summary>
public sealed class GlassSearchField : UserControl
{
    private readonly Border _container = new();
    private readonly Grid _layout = new();
    private readonly FontIcon _searchIcon = new();
    private readonly TextBox _input = new();
    private readonly Button _clearBtn = new();
    private bool _isFocused;

    public event Action<string>? TextChanged;
    public event Action<string>? Submitted;
    public event Action? EscapePressed;

    public string Text
    {
        get => _input.Text;
        set => _input.Text = value;
    }

    public string PlaceholderText
    {
        get => _input.PlaceholderText;
        set => _input.PlaceholderText = value;
    }

    public bool HasFocus => _input.FocusState != FocusState.Unfocused;

    public GlassSearchField()
    {
        Height = 30;
        _container.Height = 30;
        _container.CornerRadius = new CornerRadius(15);
        _container.BorderThickness = new Thickness(1);
        _container.Padding = new Thickness(11, 0, 7, 0);

        _layout.ColumnSpacing = 7;
        _layout.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _layout.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _searchIcon.FontFamily = AppFonts.IconFont;
        _searchIcon.Glyph = "\uE721";
        _searchIcon.FontSize = 12;
        _searchIcon.VerticalAlignment = VerticalAlignment.Center;

        InlinePlaylistCreateBar.ConfigureBorderlessTextBox(_input, "Search songs or paste URL...");
        _input.FontSize = 12;
        _input.GotFocus += (_, _) =>
        {
            _isFocused = true;
            ApplyTheme();
        };
        _input.LostFocus += (_, _) =>
        {
            _isFocused = false;
            ApplyTheme();
        };
        _input.TextChanged += (_, _) =>
        {
            _clearBtn.Visibility = string.IsNullOrEmpty(_input.Text) ? Visibility.Collapsed : Visibility.Visible;
            TextChanged?.Invoke(_input.Text);
        };
        _input.KeyDown += (_, e) =>
        {
            if (e.Key == VirtualKey.Enter)
            {
                e.Handled = true;
                Submitted?.Invoke(_input.Text);
            }
            else if (e.Key == VirtualKey.Escape)
            {
                e.Handled = true;
                EscapePressed?.Invoke();
            }
        };

        _clearBtn.Content = new FontIcon
        {
            FontFamily = AppFonts.IconFont,
            Glyph = "\uE711",
            FontSize = 9.5
        };
        _clearBtn.Width = 20;
        _clearBtn.Height = 20;
        _clearBtn.MinWidth = 0;
        _clearBtn.MinHeight = 0;
        _clearBtn.CornerRadius = new CornerRadius(10);
        _clearBtn.BorderThickness = new Thickness(0);
        _clearBtn.Padding = new Thickness(0);
        _clearBtn.VerticalAlignment = VerticalAlignment.Center;
        _clearBtn.Visibility = Visibility.Collapsed;
        _clearBtn.Click += (_, _) =>
        {
            _input.Text = string.Empty;
            _input.Focus(FocusState.Programmatic);
        };

        Grid.SetColumn(_searchIcon, 0);
        Grid.SetColumn(_input, 1);
        Grid.SetColumn(_clearBtn, 2);

        _layout.Children.Add(_searchIcon);
        _layout.Children.Add(_input);
        _layout.Children.Add(_clearBtn);
        _container.Child = _layout;
        Content = _container;

        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(ApplyTheme);
        ApplyTheme();
    }

    public void FocusInput() => _input.Focus(FocusState.Programmatic);

    public void ApplyTheme()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        _container.Background = new SolidColorBrush(p.IsLightSurface
            ? Color.FromArgb(_isFocused ? (byte)32 : (byte)22, 0, 0, 0)
            : Color.FromArgb(_isFocused ? (byte)34 : (byte)24, 255, 255, 255));
        _container.BorderBrush = new SolidColorBrush(_isFocused
            ? Color.FromArgb(145, p.AccentColor.R, p.AccentColor.G, p.AccentColor.B)
            : (p.IsLightSurface ? Color.FromArgb(40, 0, 0, 0) : Color.FromArgb(36, 255, 255, 255)));
        _searchIcon.Foreground = new SolidColorBrush(_isFocused ? p.AccentColor : p.SecondaryTextColor);
        _input.Foreground = new SolidColorBrush(p.PrimaryTextColor);
        _input.Resources["TextControlForeground"] = new SolidColorBrush(p.PrimaryTextColor);
        _input.Resources["TextControlForegroundFocused"] = new SolidColorBrush(p.PrimaryTextColor);
        _input.Resources["TextControlPlaceholderForeground"] = new SolidColorBrush(p.TertiaryTextColor);
        _input.Resources["TextControlPlaceholderForegroundFocused"] = new SolidColorBrush(p.TertiaryTextColor);
        _clearBtn.Background = new SolidColorBrush(p.IsLightSurface
            ? Color.FromArgb(24, 0, 0, 0)
            : Color.FromArgb(26, 255, 255, 255));
        _clearBtn.Foreground = new SolidColorBrush(p.SecondaryTextColor);
    }
}
