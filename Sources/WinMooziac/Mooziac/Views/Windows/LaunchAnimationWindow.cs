using System.Numerics;
using System.Runtime.InteropServices;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Mooziac.Services.Audio;
using Mooziac.Services.UI;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;
using WinRT.Interop;
using WinUIEx;

namespace Mooziac.Views.Windows;

/// <summary>
/// Fullscreen click-through launch flourish overlay gliding the Mooziac icon up toward the system tray
/// with mild-red edge radial glow and sparkle burst. Mirrors LaunchAnimationController & LaunchOverlayView.swift.
/// </summary>
public sealed partial class LaunchAnimationWindow : WindowEx
{
    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_TRANSPARENT = 0x00000020;
    private const int WS_EX_TOOLWINDOW = 0x00000080;
    private const int WS_EX_NOACTIVATE = 0x08000000;

    [DllImport("user32.dll")]
    private static extern int GetWindowLong(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll")]
    private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

    private readonly Grid _root = new();
    private readonly Image _logo = new();
    private readonly Border _sparkleRing = new();
    private readonly ClickSound _sound = new();
    private RectInt32 _screenBounds;

    public LaunchAnimationWindow()
    {
        IsTitleBarVisible = false;
        IsResizable = false;
        IsShownInSwitchers = false;
        if (Mooziac.Services.UI.AppFonts.IsWindows11OrGreater)
            SystemBackdrop = new TransparentTintBackdrop();

        var display = DisplayArea.Primary;
        _screenBounds = display.OuterBounds;

        if (AppWindow.Presenter is OverlappedPresenter p)
        {
            p.SetBorderAndTitleBar(false, false);
            p.IsAlwaysOnTop = true;
        }
        AppWindow.MoveAndResize(_screenBounds);

        IntPtr hwnd = WindowNative.GetWindowHandle(this);
        if (hwnd != IntPtr.Zero)
        {
            int ex = GetWindowLong(hwnd, GWL_EXSTYLE);
            SetWindowLong(hwnd, GWL_EXSTYLE, ex | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
        }

        BuildVisuals();
        Content = _root;
    }

    private void BuildVisuals()
    {
        _root.Background = new SolidColorBrush(Colors.Transparent);
        _root.IsHitTestVisible = false;

        var radial = new RadialGradientBrush
        {
            Center = new Point(0.5, 0.5),
            GradientOrigin = new Point(0.5, 0.5),
            RadiusX = 0.5,
            RadiusY = 0.5
        };
        radial.GradientStops.Add(new GradientStop { Color = Color.FromArgb(14, 242, 64, 82), Offset = 0.0 });
        radial.GradientStops.Add(new GradientStop { Color = Color.FromArgb(8, 250, 97, 89), Offset = 0.5 });
        radial.GradientStops.Add(new GradientStop { Color = Colors.Transparent, Offset = 1.0 });
        _root.Children.Add(new Grid { Background = radial });

        _sparkleRing.Width = 34;
        _sparkleRing.Height = 34;
        _sparkleRing.CornerRadius = new CornerRadius(17);
        _sparkleRing.BorderThickness = new Thickness(3.5);
        _sparkleRing.BorderBrush = new SolidColorBrush(Color.FromArgb(255, 242, 64, 82));
        _sparkleRing.Opacity = 0;
        _sparkleRing.HorizontalAlignment = HorizontalAlignment.Center;
        _sparkleRing.VerticalAlignment = VerticalAlignment.Center;
        _root.Children.Add(_sparkleRing);

        _logo.Width = 360;
        _logo.Height = 360;
        _logo.Stretch = Stretch.Uniform;
        _logo.Opacity = 0;
        _logo.HorizontalAlignment = HorizontalAlignment.Center;
        _logo.VerticalAlignment = VerticalAlignment.Center;
        string? artPath = AppArtworkHelper.ResolveLaunchArtworkPath();
        _logo.Source = artPath is not null
            ? new BitmapImage(new Uri(artPath))
            : AppArtworkHelper.GetDefaultAssetImageSource();
        _root.Children.Add(_logo);
    }

    public async Task PlayAsync()
    {
        Activate();
        var visual = ElementCompositionPreview.GetElementVisual(_logo);
        visual.CenterPoint = new Vector3(180f, 180f, 0f);
        var compositor = visual.Compositor;

        // Phase 1: Fade in + center breath pulse (0..520ms)
        _logo.Opacity = 1.0;
        var scaleUp = compositor.CreateVector3KeyFrameAnimation();
        scaleUp.Duration = TimeSpan.FromMilliseconds(300);
        scaleUp.InsertKeyFrame(1.0f, new Vector3(1.06f, 1.06f, 1.0f));
        visual.StartAnimation("Scale", scaleUp);
        await Task.Delay(320);

        // Phase 2: Flight toward Windows bottom-right tray area + click sound
        _sound.Play();
        float targetX = (_screenBounds.Width * 0.42f);
        float targetY = (_screenBounds.Height * 0.46f);

        var offsetAnim = compositor.CreateVector3KeyFrameAnimation();
        offsetAnim.Duration = TimeSpan.FromMilliseconds(600);
        offsetAnim.InsertKeyFrame(1.0f, new Vector3(targetX, targetY, 0f));

        var shrinkAnim = compositor.CreateVector3KeyFrameAnimation();
        shrinkAnim.Duration = TimeSpan.FromMilliseconds(600);
        shrinkAnim.InsertKeyFrame(1.0f, new Vector3(0.08f, 0.08f, 1.0f));

        visual.StartAnimation("Offset", offsetAnim);
        visual.StartAnimation("Scale", shrinkAnim);
        await Task.Delay(520);

        // Phase 3: Sparkle burst at destination + fade out
        var ringVis = ElementCompositionPreview.GetElementVisual(_sparkleRing);
        ringVis.CenterPoint = new Vector3(17f, 17f, 0f);
        ringVis.Offset = new Vector3(targetX, targetY, 0f);
        _sparkleRing.Opacity = 0.95;

        var ringScale = compositor.CreateVector3KeyFrameAnimation();
        ringScale.Duration = TimeSpan.FromMilliseconds(280);
        ringScale.InsertKeyFrame(1.0f, new Vector3(2.4f, 2.4f, 1.0f));
        ringVis.StartAnimation("Scale", ringScale);
        _logo.Opacity = 0;

        await Task.Delay(280);
        _sparkleRing.Opacity = 0;
        _sound.Stop();
        Close();
    }
}
