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
/// Interactive gesture tutorial window mirroring macOS NativeGestureTutorialWindowController.swift.
/// </summary>
public sealed class GestureTutorialWindow : WindowEx
{
    private static GestureTutorialWindow? _instance;

    public static void ShowInstance()
    {
        if (_instance is not null)
        {
            _instance.Activate();
            return;
        }
        _instance = new GestureTutorialWindow();
        _instance.Closed += (_, _) => _instance = null;
        _instance.Activate();
    }

    private GestureTutorialWindow()
    {
        Title = "Mooziac — Gesture Guide";
        IsResizable = false;
        IsMaximizable = false;
        AppWindow.Resize(new SizeInt32(400, 380));
        this.CenterOnScreen();

        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        bool isOled = p.Design == PlayerDesign.DarkMode;

        var root = new Grid
        {
            Background = new SolidColorBrush(isOled ? Color.FromArgb(255, 0, 0, 0) : p.BackgroundColor),
            Padding = new Thickness(20)
        };

        var stack = new StackPanel { Spacing = 12 };
        stack.Children.Add(new TextBlock
        {
            Text = "Gestures & Quick Controls",
            FontSize = 18,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = new SolidColorBrush(p.PrimaryTextColor)
        });

        var items = new (string Title, string Desc)[]
        {
            ("Click Album Artwork", "Expand the Hero Stage with 3D synced lyrics, ambient glow, and video controls."),
            ("Scroll Over Tray Icon", "Smoothly raise or lower volume without opening the player."),
            ("Drag Player > 20px", "Detach from the taskbar tray and float anywhere across monitors."),
            ("Drop Audio File", "Drop any MP3, FLAC, WAV, or M4A onto the player to play instantly."),
            ("Swipe Row Left", "Quickly remove tracks from queue or local playlists.")
        };

        foreach (var (title, desc) in items)
        {
            stack.Children.Add(new Border
            {
                Background = new SolidColorBrush(isOled ? Color.FromArgb(255, 18, 18, 18) : Color.FromArgb(22, 255, 255, 255)),
                BorderBrush = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255)),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(12, 8, 12, 8),
                Child = new StackPanel
                {
                    Spacing = 2,
                    Children =
                    {
                        new TextBlock { Text = title, FontSize = 12.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(p.PrimaryTextColor) },
                        new TextBlock { Text = desc, FontSize = 11, Foreground = new SolidColorBrush(p.SecondaryTextColor), TextWrapping = TextWrapping.Wrap }
                    }
                }
            });
        }

        root.Children.Add(new ScrollViewer { Content = stack });
        Content = root;
        UiCursorHelper.InstallAutoHandCursor(root);
    }
}
