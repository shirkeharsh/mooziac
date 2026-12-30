using System.Reflection;
using System.Runtime.CompilerServices;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;

namespace Mooziac.Services.UI;

/// <summary>
/// Applies the native Windows hand (pointing finger) cursor across clickable UIElements in WinUI 3,
/// including standard Buttons, ToggleButtons, Sliders, ComboBoxes, and custom Tapped cards/rows.
/// </summary>
public static class UiCursorHelper
{
    private static readonly PropertyInfo? ProtectedCursorProp =
        typeof(UIElement).GetProperty("ProtectedCursor", BindingFlags.Instance | BindingFlags.NonPublic);

    private static readonly ConditionalWeakTable<UIElement, object> InstalledRoots = new();

    private static InputSystemCursor? _handCursor;

    private static InputSystemCursor? HandCursor
    {
        get
        {
            if (_handCursor is not null) return _handCursor;
            try { _handCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand); }
            catch { return null; }
            return _handCursor;
        }
    }

    public static void SetHandCursor(UIElement? element)
    {
        if (element is null || ProtectedCursorProp is null) return;
        try
        {
            if (HandCursor is { } hand)
                ProtectedCursorProp.SetValue(element, hand);
        }
        catch { }
    }

    public static void ClearCursor(UIElement? element)
    {
        if (element is null || ProtectedCursorProp is null) return;
        try { ProtectedCursorProp.SetValue(element, null); } catch { }
    }

    /// <summary>
    /// Attaches a single low-overhead PointerMoved listener on a window/view root so every
    /// interactive WinUI control (Button, ToggleButton, CheckBox, RadioButton, HyperlinkButton,
    /// ComboBox, Slider, ToggleSwitch, SelectorItem) automatically shows the hand cursor on hover.
    /// Text inputs keep their native I-beam cursor.
    /// </summary>
    public static void InstallAutoHandCursor(UIElement? root)
    {
        if (root is null || ProtectedCursorProp is null) return;
        if (InstalledRoots.TryGetValue(root, out _)) return;
        InstalledRoots.Add(root, new object());

        DependencyObject? lastSource = null;

        root.AddHandler(UIElement.PointerMovedEvent, new PointerEventHandler((_, e) =>
        {
            var src = e.OriginalSource as DependencyObject;
            if (src is null || ReferenceEquals(src, lastSource)) return;
            lastSource = src;

            try
            {
                DependencyObject? cur = src;
                for (int depth = 0; cur is not null && depth < 10; depth++)
                {
                    if (cur is TextBox or PasswordBox or RichEditBox or AutoSuggestBox)
                        return;

                    if (cur is ButtonBase or ComboBox or Slider or ToggleSwitch or SelectorItem or MenuFlyoutItemBase)
                    {
                        if (cur is UIElement uie)
                            SetHandCursor(uie);
                        return;
                    }

                    cur = VisualTreeHelper.GetParent(cur);
                }
            }
            catch { }
        }), handledEventsToo: true);
    }
}
