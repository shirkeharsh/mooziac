using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Models;
using Mooziac.Services.UI;
using Windows.Graphics;
using Windows.UI;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Dedicated Keyboard Shortcuts overview window mirroring macOS KeyboardShortcutsWindowController.swift.
/// Uses pure #000000 OLED styling when PlayerDesign.DarkMode is active.
/// </summary>
public sealed class KeyboardShortcutsWindow : WindowEx
{
    private static KeyboardShortcutsWindow? _instance;

    public static void ShowInstance()
    {
        if (_instance is not null)
        {
            _instance.Activate();
            return;
        }
        _instance = new KeyboardShortcutsWindow();
        _instance.Closed += (_, _) => _instance = null;
        _instance.Activate();
    }

    private KeyboardShortcutsWindow()
    {
        Title = "Mooziac — Keyboard Shortcuts";
        IsResizable = false;
        IsMaximizable = false;
        AppWindow.Resize(new SizeInt32(420, 460));
        this.CenterOnScreen();

        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        bool isOled = p.Design == PlayerDesign.DarkMode;

        var root = new Grid
        {
            Background = new SolidColorBrush(isOled ? Color.FromArgb(255, 0, 0, 0) : p.BackgroundColor),
            Padding = new Thickness(20)
        };

        var stack = new StackPanel { Spacing = 10 };
        stack.Children.Add(new TextBlock
        {
            Text = "Keyboard Shortcuts",
            FontSize = 18,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = new SolidColorBrush(p.PrimaryTextColor)
        });
        stack.Children.Add(new TextBlock
        {
            Text = "Global hotkeys work even when Mooziac is minimized or in games.",
            FontSize = 11.5,
            Foreground = new SolidColorBrush(p.SecondaryTextColor),
            TextWrapping = TextWrapping.Wrap
        });

        var shortcuts = new (string Keys, string Action)[]
        {
            ("Ctrl + Alt + Space", "Play / Pause"),
            ("Ctrl + Alt + Right", "Next Track"),
            ("Ctrl + Alt + Left", "Previous Track"),
            ("Ctrl + Alt + L", "Like / Unlike Song"),
            ("Win + Shift + Space", "Play / Pause (Alt)"),
            ("Win + Shift + Right", "Next Track (Alt)"),
            ("Win + Shift + Left", "Previous Track (Alt)"),
            ("Win + Shift + L", "Like / Unlike Song (Alt)"),
            ("Scroll on Tray Icon", "Adjust Volume"),
            ("Drag Mini Player", "Detach / Float Anywhere")
        };

        var list = new StackPanel { Spacing = 6, Margin = new Thickness(0, 6, 0, 0) };
        foreach (var (keys, action) in shortcuts)
        {
            var row = new Border
            {
                Background = new SolidColorBrush(isOled ? Color.FromArgb(255, 18, 18, 18) : Color.FromArgb(22, 255, 255, 255)),
                BorderBrush = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255)),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(12, 8, 12, 8)
            };
            var grid = new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var actTb = new TextBlock { Text = action, FontSize = 12, Foreground = new SolidColorBrush(p.PrimaryTextColor), VerticalAlignment = VerticalAlignment.Center };
            var keyBadge = new Border
            {
                Background = new SolidColorBrush(Color.FromArgb(30, 255, 255, 255)),
                CornerRadius = new CornerRadius(5),
                Padding = new Thickness(8, 2, 8, 2),
                Child = new TextBlock { Text = keys, FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(p.AccentColor) }
            };
            Grid.SetColumn(actTb, 0);
            Grid.SetColumn(keyBadge, 1);
            grid.Children.Add(actTb);
            grid.Children.Add(keyBadge);
            row.Child = grid;
            list.Children.Add(row);
        }

        stack.Children.Add(new ScrollViewer { Content = list, MaxHeight = 320 });
        root.Children.Add(stack);
        Content = root;
        UiCursorHelper.InstallAutoHandCursor(root);
    }
}
