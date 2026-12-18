using System.Numerics;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Mooziac.Services.UI;
using PathShape = Microsoft.UI.Xaml.Shapes.Path;

namespace Mooziac.Controls.Custom;

/// <summary>
/// Borderless icon button porting exact macOS ReactiveIconButton physics and micro-animations
/// (hover 1.18x + opacity lift, press 0.85x, spring pop, directional bounce, heart pop, spin pop, glow).
/// </summary>
public class ReactiveIconButton : Button
{
    private static readonly ControlTemplate? BorderlessTemplate = TryCreateBorderlessTemplate();

    private static ControlTemplate? TryCreateBorderlessTemplate()
    {
        try
        {
            return XamlReader.Load(
                "<ControlTemplate xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' " +
                "xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml' TargetType='Button'>" +
                "<ContentPresenter x:Name='ContentPresenter' " +
                "HorizontalAlignment='{TemplateBinding HorizontalContentAlignment}' " +
                "VerticalAlignment='{TemplateBinding VerticalContentAlignment}' " +
                "Padding='{TemplateBinding Padding}' " +
                "Background='Transparent' BorderThickness='0'/>" +
                "</ControlTemplate>") as ControlTemplate;
        }
        catch
        {
            return null;
        }
    }

    private readonly FontIcon _fontIcon = new();
    private readonly PathShape _vectorPath = new();
    private string? _vectorPathData;

    public float HoverScale { get; set; } = 1.18f;
    public float PressScale { get; set; } = 0.85f;

    public static void ApplyBorderlessTemplate(Button button)
    {
        if (BorderlessTemplate is not null)
            button.Template = BorderlessTemplate;
        var transparent = new SolidColorBrush(Colors.Transparent);
        button.Background = transparent;
        button.BorderBrush = transparent;
        button.Resources["ButtonBackgroundPointerOver"] = transparent;
        button.Resources["ButtonBackgroundPressed"] = transparent;
        button.Resources["ButtonBorderBrushPointerOver"] = transparent;
        button.Resources["ButtonBorderBrushPressed"] = transparent;
        button.BorderThickness = new Thickness(0);
        button.MinWidth = 0;
        button.MinHeight = 0;
        button.UseSystemFocusVisuals = false;
        button.IsTabStop = false;
    }

    public ReactiveIconButton()
    {
        ApplyBorderlessTemplate(this);
        Padding = new Thickness(0);
        Opacity = 0.88;
        HorizontalContentAlignment = HorizontalAlignment.Center;
        VerticalContentAlignment = VerticalAlignment.Center;

        _fontIcon.FontFamily = AppFonts.IconFont;
        _fontIcon.FontSize = 13;

        _vectorPath.Stretch = Stretch.Uniform;
        _vectorPath.Width = 14;
        _vectorPath.Height = 14;
        _vectorPath.HorizontalAlignment = HorizontalAlignment.Center;
        _vectorPath.VerticalAlignment = VerticalAlignment.Center;

        Content = _fontIcon;

        var vis = ElementCompositionPreview.GetElementVisual(this);
        vis.Opacity = 0.88f;

        PointerEntered += OnPointerEntered;
        PointerExited += OnPointerExited;
        PointerPressed += OnPointerPressed;
        PointerReleased += OnPointerReleased;
        Loaded += (_, _) => UpdateCenterPoint();
        SizeChanged += (_, _) => UpdateCenterPoint();
    }

    public string Glyph
    {
        get => _fontIcon.Glyph;
        set
        {
            _fontIcon.Glyph = value;
            if (string.IsNullOrEmpty(_vectorPathData))
                Content = _fontIcon;
        }
    }

    public string? VectorPathData
    {
        get => _vectorPathData;
        set
        {
            if (string.Equals(_vectorPathData, value, StringComparison.Ordinal)) return;
            _vectorPathData = value;
            if (!string.IsNullOrEmpty(value) && AppIcons.ParseGeometry(value) is { } geom)
            {
                _vectorPath.Data = geom;
                Content = _vectorPath;
            }
            else
            {
                _vectorPath.Data = null;
                Content = _fontIcon;
            }
        }
    }

    public double IconFontSize
    {
        get => _fontIcon.FontSize;
        set
        {
            _fontIcon.FontSize = value;
            _vectorPath.Width = value;
            _vectorPath.Height = value;
        }
    }

    public Brush IconForeground
    {
        get => _fontIcon.Foreground;
        set
        {
            _fontIcon.Foreground = value;
            _vectorPath.Fill = value;
        }
    }

    private void UpdateCenterPoint()
    {
        var visual = ElementCompositionPreview.GetElementVisual(this);
        visual.CenterPoint = new Vector3((float)(ActualWidth / 2.0), (float)(ActualHeight / 2.0), 0f);
    }

    private void OnPointerEntered(object sender, PointerRoutedEventArgs e)
    {
        ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
        AnimateHover(true);
    }

    private void OnPointerExited(object sender, PointerRoutedEventArgs e)
    {
        ProtectedCursor = null;
        AnimateHover(false);
    }

    private void OnPointerPressed(object sender, PointerRoutedEventArgs e) =>
        AnimateScale(PressScale, TimeSpan.FromMilliseconds(80), isEaseOut: true);

    private void OnPointerReleased(object sender, PointerRoutedEventArgs e) =>
        AnimateScale(HoverScale, TimeSpan.FromMilliseconds(120), isEaseOut: true);

    private void AnimateHover(bool hovered)
    {
        UpdateCenterPoint();
        var visual = ElementCompositionPreview.GetElementVisual(this);
        var c = visual.Compositor;
        var ease = c.CreateCubicBezierEasingFunction(new Vector2(0.22f, 1.0f), new Vector2(0.36f, 1.0f));

        var scaleAnim = c.CreateVector3KeyFrameAnimation();
        scaleAnim.Duration = TimeSpan.FromMilliseconds(150);
        float s = hovered ? HoverScale : 1.0f;
        scaleAnim.InsertKeyFrame(1.0f, new Vector3(s, s, 1.0f), ease);

        var opAnim = c.CreateScalarKeyFrameAnimation();
        opAnim.Duration = TimeSpan.FromMilliseconds(150);
        opAnim.InsertKeyFrame(1.0f, hovered ? 1.0f : 0.88f, ease);

        visual.StartAnimation("Scale", scaleAnim);
        visual.StartAnimation("Opacity", opAnim);
    }

    private void AnimateScale(float scale, TimeSpan duration, bool isEaseOut)
    {
        UpdateCenterPoint();
        var visual = ElementCompositionPreview.GetElementVisual(this);
        var c = visual.Compositor;
        var ease = isEaseOut
            ? c.CreateCubicBezierEasingFunction(new Vector2(0.22f, 1.0f), new Vector2(0.36f, 1.0f))
            : c.CreateCubicBezierEasingFunction(new Vector2(0.42f, 0.0f), new Vector2(0.58f, 1.0f));

        var anim = c.CreateVector3KeyFrameAnimation();
        anim.Duration = duration;
        anim.InsertKeyFrame(1.0f, new Vector3(scale, scale, 1.0f), ease);
        visual.StartAnimation("Scale", anim);
    }

    public void AnimatePop()
    {
        UpdateCenterPoint();
        var visual = ElementCompositionPreview.GetElementVisual(this);
        var c = visual.Compositor;
        var ease = c.CreateCubicBezierEasingFunction(new Vector2(0.22f, 1.0f), new Vector2(0.36f, 1.0f));

        var anim = c.CreateVector3KeyFrameAnimation();
        anim.Duration = TimeSpan.FromMilliseconds(280);
        anim.InsertKeyFrame(0.0f, new Vector3(0.70f, 0.70f, 1.0f));
        anim.InsertKeyFrame(0.45f, new Vector3(1.12f, 1.12f, 1.0f), ease);
        anim.InsertKeyFrame(0.75f, new Vector3(0.97f, 0.97f, 1.0f), ease);
        anim.InsertKeyFrame(1.0f, new Vector3(1.0f, 1.0f, 1.0f), ease);
        visual.StartAnimation("Scale", anim);
    }

    public void AnimateBounce(int direction)
    {
        UpdateCenterPoint();
        var visual = ElementCompositionPreview.GetElementVisual(this);
        var c = visual.Compositor;
        var ease = c.CreateCubicBezierEasingFunction(new Vector2(0.42f, 0.0f), new Vector2(0.58f, 1.0f));

        ElementCompositionPreview.SetIsTranslationEnabled(this, true);
        var posAnim = c.CreateVector3KeyFrameAnimation();
        posAnim.Duration = TimeSpan.FromMilliseconds(250);
        posAnim.InsertKeyFrame(0.0f, Vector3.Zero);
        posAnim.InsertKeyFrame(0.5f, new Vector3(direction * 5.0f, 0f, 0f), ease);
        posAnim.InsertKeyFrame(1.0f, Vector3.Zero, ease);

        var scaleAnim = c.CreateVector3KeyFrameAnimation();
        scaleAnim.Duration = TimeSpan.FromMilliseconds(250);
        scaleAnim.InsertKeyFrame(0.0f, new Vector3(1.0f, 1.0f, 1.0f));
        scaleAnim.InsertKeyFrame(0.3f, new Vector3(0.80f, 0.80f, 1.0f), ease);
        scaleAnim.InsertKeyFrame(0.7f, new Vector3(1.15f, 1.15f, 1.0f), ease);
        scaleAnim.InsertKeyFrame(1.0f, new Vector3(1.0f, 1.0f, 1.0f), ease);

        visual.StartAnimation("Translation", posAnim);
        visual.StartAnimation("Scale", scaleAnim);
    }

    public void AnimateHeartPop()
    {
        UpdateCenterPoint();
        var visual = ElementCompositionPreview.GetElementVisual(this);
        var c = visual.Compositor;
        var ease = c.CreateCubicBezierEasingFunction(new Vector2(0.42f, 0.0f), new Vector2(0.58f, 1.0f));

        var anim = c.CreateVector3KeyFrameAnimation();
        anim.Duration = TimeSpan.FromMilliseconds(350);
        anim.InsertKeyFrame(0.0f, new Vector3(1.0f, 1.0f, 1.0f));
        anim.InsertKeyFrame(0.35f, new Vector3(1.48f, 1.48f, 1.0f), ease);
        anim.InsertKeyFrame(0.60f, new Vector3(0.85f, 0.85f, 1.0f), ease);
        anim.InsertKeyFrame(0.80f, new Vector3(1.10f, 1.10f, 1.0f), ease);
        anim.InsertKeyFrame(1.0f, new Vector3(1.0f, 1.0f, 1.0f), ease);
        visual.StartAnimation("Scale", anim);
    }

    public void AnimateSpinPop()
    {
        UpdateCenterPoint();
        var visual = ElementCompositionPreview.GetElementVisual(this);
        var c = visual.Compositor;
        var ease = c.CreateCubicBezierEasingFunction(new Vector2(0.42f, 0.0f), new Vector2(0.58f, 1.0f));

        var rot = c.CreateScalarKeyFrameAnimation();
        rot.Duration = TimeSpan.FromMilliseconds(400);
        rot.InsertKeyFrame(0.0f, 0f);
        rot.InsertKeyFrame(1.0f, 360f, ease);

        var scale = c.CreateVector3KeyFrameAnimation();
        scale.Duration = TimeSpan.FromMilliseconds(400);
        scale.InsertKeyFrame(0.0f, new Vector3(1.0f, 1.0f, 1.0f));
        scale.InsertKeyFrame(0.4f, new Vector3(1.30f, 1.30f, 1.0f), ease);
        scale.InsertKeyFrame(0.7f, new Vector3(0.85f, 0.85f, 1.0f), ease);
        scale.InsertKeyFrame(1.0f, new Vector3(1.0f, 1.0f, 1.0f), ease);

        visual.StartAnimation("RotationAngleInDegrees", rot);
        visual.StartAnimation("Scale", scale);
    }

    public void FlashGlow()
    {
        UpdateCenterPoint();
        var visual = ElementCompositionPreview.GetElementVisual(this);
        var c = visual.Compositor;
        var ease = c.CreateCubicBezierEasingFunction(new Vector2(0.42f, 0.0f), new Vector2(0.58f, 1.0f));

        var scale = c.CreateVector3KeyFrameAnimation();
        scale.Duration = TimeSpan.FromMilliseconds(240);
        scale.InsertKeyFrame(0.0f, new Vector3(1.0f, 1.0f, 1.0f));
        scale.InsertKeyFrame(0.5f, new Vector3(1.25f, 1.25f, 1.0f), ease);
        scale.InsertKeyFrame(1.0f, new Vector3(1.0f, 1.0f, 1.0f), ease);

        var op = c.CreateScalarKeyFrameAnimation();
        op.Duration = TimeSpan.FromMilliseconds(360);
        op.InsertKeyFrame(0.0f, 1.0f);
        op.InsertKeyFrame(0.5f, 0.55f, ease);
        op.InsertKeyFrame(1.0f, 1.0f, ease);

        visual.StartAnimation("Scale", scale);
        visual.StartAnimation("Opacity", op);
    }
}
