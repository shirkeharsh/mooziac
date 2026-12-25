using System.Runtime.InteropServices;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Controls.Custom;
using Mooziac.Core.Settings;
using Mooziac.Core.Windowing;
using Mooziac.Services.Input;
using Mooziac.Services.Playback;
using Mooziac.Services.UI;
using Mooziac.Services.Windowing;
using Mooziac.Views.Player;
using Windows.Graphics;
using Windows.System;
using WinRT.Interop;
using WinUIEx;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Mooziac.Views.Tray;

public sealed partial class TrayFlyoutWindow : WindowEx
{
    private readonly DisplayManager _displayManager;
    private readonly DispatcherQueueTimer _dragDebounceTimer;
    private readonly DispatcherQueueTimer _dragPollTimer;
    private readonly DispatcherQueueTimer _fadeTimer;
    private readonly DispatcherQueueTimer _deactivateTimer;
    private readonly MainShellView ShellView;

    private bool _allowClose;
    private bool _isVisible;
    private bool _isProgrammaticallyPositioning;
    private bool _isTextEditing;
    private bool _hasTransparentBackdrop;
    private readonly DispatcherQueueTimer _resizeAnimTimer;
    private double _animFromW = DisplayGeometry.DefaultCompactWidthDip;
    private double _animFromH = DisplayGeometry.DefaultCompactHeightDip;
    private double _animToW = DisplayGeometry.DefaultCompactWidthDip;
    private double _animToH = DisplayGeometry.DefaultCompactHeightDip;
    private double _animElapsedMs;
    private DateTime _focusGraceUntilUtc = DateTime.MinValue;
    private string _lastGraceTrackId = string.Empty;

    private PointD _dockedOriginPx;
    private PointInt32? _lastTrayAnchorPx;

    private bool _isDraggingWindow;
    private bool _dragMovedBeyondDeadzone;
    private int _dragPollTicks;
    private POINT _dragStartCursorPx;
    private PointInt32 _dragStartWindowPx;

    private double _currentWidthDip = DisplayGeometry.DefaultCompactWidthDip;
    private double _currentHeightDip = DisplayGeometry.DefaultCompactHeightDip;

    private double _fadeElapsedMs;
    private double _fadeDurationMs;
    private byte _fadeStartOpacity;
    private byte _fadeEndOpacity;
    private Action? _fadeCompleted;

    // Detached state (in-memory for Phase 1; backed by SettingsService in Phase 2)
    public bool IsDraggedFromDock { get; private set; }
    public bool IsPinnedOnTop { get; private set; }
    public bool IsModalOpen { get; set; }

    private double? _savedFrameX;
    private double? _savedFrameY;
    private double? _savedTopY;
    private double? _savedMidX;
    private uint? _savedDisplayId;
    private bool _isResizingGrip;
    private POINT _resizeStartCursor;
    private double _resizeStartW;
    private double _resizeStartH;
    private readonly Microsoft.UI.Xaml.Controls.Border _resizeGrip = new()
    {
        Width = 18,
        Height = 18,
        HorizontalAlignment = Microsoft.UI.Xaml.HorizontalAlignment.Right,
        VerticalAlignment = Microsoft.UI.Xaml.VerticalAlignment.Bottom,
        Background = new SolidColorBrush(global::Windows.UI.Color.FromArgb(1, 255, 255, 255)),
        Margin = new Thickness(0, 0, 2, 2),
        CornerRadius = new CornerRadius(4),
        Child = new Microsoft.UI.Xaml.Controls.FontIcon
        {
            Glyph = "\uE740",
            FontSize = 9,
            Opacity = 0.45,
            HorizontalAlignment = Microsoft.UI.Xaml.HorizontalAlignment.Center,
            VerticalAlignment = Microsoft.UI.Xaml.VerticalAlignment.Center
        }
    };

    public event Action<bool>? PinStateChanged;

    public TrayFlyoutWindow(DisplayManager displayManager)
    {
        _displayManager = displayManager;
        InitializeComponent();
        AppArtworkHelper.Shared.SetUiDispatcher(DispatcherQueue);
        ShellView = new MainShellView();
        RootPill.Children.Insert(0, ShellView);
        _resizeGrip.PointerPressed += OnResizeGripPressed;
        _resizeGrip.PointerMoved += OnResizeGripMoved;
        _resizeGrip.PointerReleased += OnResizeGripReleased;
        _resizeGrip.PointerCaptureLost += OnResizeGripReleased;
        Microsoft.UI.Xaml.Controls.Canvas.SetZIndex(_resizeGrip, 100);
        RootPill.Children.Add(_resizeGrip);

        SyncBackdropForPalette(ArtworkThemeManager.Shared.GetCurrentPalette(), initialConfigure: true);
        ArtworkThemeManager.Shared.ThemeChanged += palette => DispatcherQueue.TryEnqueue(() =>
            SyncBackdropForPalette(palette, initialConfigure: false));
        ConfigureBorderlessWindow();

        _resizeAnimTimer = DispatcherQueue.CreateTimer();
        _resizeAnimTimer.Interval = TimeSpan.FromMilliseconds(16);
        _resizeAnimTimer.IsRepeating = true;
        _resizeAnimTimer.Tick += OnResizeAnimTick;

        _dragDebounceTimer = DispatcherQueue.CreateTimer();
        _dragDebounceTimer.Interval = TimeSpan.FromMilliseconds(120);
        _dragDebounceTimer.IsRepeating = false;
        _dragDebounceTimer.Tick += OnDragDebounceTick;

        _dragPollTimer = DispatcherQueue.CreateTimer();
        _dragPollTimer.Interval = TimeSpan.FromMilliseconds(16);
        _dragPollTimer.IsRepeating = true;
        _dragPollTimer.Tick += OnDragPollTick;

        _fadeTimer = DispatcherQueue.CreateTimer();
        _fadeTimer.Interval = TimeSpan.FromMilliseconds(16);
        _fadeTimer.IsRepeating = true;
        _fadeTimer.Tick += OnFadeTimerTick;

        _deactivateTimer = DispatcherQueue.CreateTimer();
        _deactivateTimer.Interval = TimeSpan.FromMilliseconds(160);
        _deactivateTimer.IsRepeating = false;
        _deactivateTimer.Tick += OnDeactivateTimerTick;

        Activated += OnWindowActivated;
        AppWindow.Closing += OnAppWindowClosing;
        _displayManager.DisplayConfigurationChanged += OnDisplayConfigurationChanged;

        // Track switches & resize transitions grant short focus grace so transient WebView2 focus shifts never hide the flyout
        NowPlayingManager.Shared.StateChanged += st =>
        {
            string key = !string.IsNullOrEmpty(st.VideoId) ? st.VideoId : st.Title;
            if (!string.IsNullOrEmpty(key) && key != _lastGraceTrackId)
            {
                _lastGraceTrackId = key;
                NotifyFocusGrace(1200);
            }
        };

        // Restore detached coordinates ("keep it anywhere") and pinned state from settings.json
        var savedPos = SettingsService.Shared.Read(d => (
            d.IsDraggedFromDock,
            d.PlayerFrameX,
            d.PlayerFrameY,
            d.PlayerTopY,
            d.PlayerMidX,
            d.SavedDisplayId,
            d.IsPlayerPinnedOnTop));
        if (savedPos.IsDraggedFromDock && (savedPos.PlayerFrameX != 0 || savedPos.PlayerFrameY != 0))
        {
            IsDraggedFromDock = true;
            _savedFrameX = savedPos.PlayerFrameX;
            _savedFrameY = savedPos.PlayerFrameY;
            _savedTopY = savedPos.PlayerTopY != 0 ? savedPos.PlayerTopY : savedPos.PlayerFrameY;
            _savedMidX = savedPos.PlayerMidX != 0
                ? savedPos.PlayerMidX
                : (savedPos.PlayerFrameX + DisplayGeometry.DefaultCompactWidthDip / 2.0);
            _savedDisplayId = savedPos.SavedDisplayId != 0 ? savedPos.SavedDisplayId : null;
        }
        IsPinnedOnTop = savedPos.IsPlayerPinnedOnTop;
        PinToggleButton.IsChecked = IsPinnedOnTop;

        AttachWindowContextMenu();

        ShellView.GetOwnerWindowHandle = () => WindowNative.GetWindowHandle(this);
        ShellView.WindowSizeRequested += (w, h) =>
        {
            NotifyFocusGrace(700);
            if (_isVisible && !ShellView.IsWebViewDisplayed && !_isDraggingWindow &&
                (Math.Abs(_currentWidthDip - w) < 0.5 && Math.Abs(_currentHeightDip - h) > 2.0))
            {
                StartSmoothHeightResize(w, h);
            }
            else
            {
                _resizeAnimTimer.Stop();
                PositionWindow(w, h, _lastTrayAnchorPx);
            }
        };
        ShellView.QuitRequested += () => QuitRequested?.Invoke();
        ShellView.WebViewVisibilityChanged += SyncWebViewChildClipping;
        RootPill.KeyDown += OnRootPillKeyDown;
        RootPill.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler(OnPillPointerPressed), handledEventsToo: true);
    }

    public void NotifyFocusGrace(int milliseconds = 900)
    {
        var next = DateTime.UtcNow.AddMilliseconds(milliseconds);
        if (next > _focusGraceUntilUtc)
            _focusGraceUntilUtc = next;
    }

    private void AttachWindowContextMenu()
    {
        var menu = new MenuFlyout();
        var pinItem = new ToggleMenuFlyoutItem { Text = "Pin Player on Top", IsChecked = IsPinnedOnTop };
        pinItem.Click += (_, _) => SetPinnedOnTop(pinItem.IsChecked);

        var dockItem = new MenuFlyoutItem { Text = "Dock Back to Tray" };
        dockItem.Click += (_, _) => DockBack();

        menu.Opening += (_, _) =>
        {
            pinItem.IsChecked = IsPinnedOnTop;
            dockItem.IsEnabled = IsDraggedFromDock;
        };
        menu.Items.Add(pinItem);
        menu.Items.Add(dockItem);
        RootPill.ContextFlyout = menu;
    }

    public MainShellView Shell => ShellView;
    public event Action? QuitRequested;

    private void OnRootPillKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (ShellView.IsTextEditing || NowPlayingManager.Shared.IsWebTextFieldFocused) return;
        if (e.OriginalSource is TextBox) return;

        var ctrl = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(global::Windows.UI.Core.CoreVirtualKeyStates.Down);
        var shift = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift).HasFlag(global::Windows.UI.Core.CoreVirtualKeyStates.Down);
        var alt = Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Menu).HasFlag(global::Windows.UI.Core.CoreVirtualKeyStates.Down);

        if (KeyboardCommandHandler.Handle(e.Key, ctrl, shift, alt, isRepeat: false,
            msg => Mooziac.Views.Windows.FloatingLyricsBarWindow.Shared.ShowCustomTextOverlay(msg)))
        {
            e.Handled = true;
        }
    }

    private void ConfigureBorderlessWindow()
    {
        this.IsShownInSwitchers = false;
        this.ToggleExtendedWindowStyle(true, ExtendedWindowStyle.ToolWindow);

        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.SetBorderAndTitleBar(false, false);
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
            presenter.IsMinimizable = false;
        }

        var hwnd = WindowNative.GetWindowHandle(this);
        StripNonClientWindowStyles(hwnd);
        ApplyDwmCornerAttributes(hwnd);

        double scale = _displayManager.GetScaleFactor(hwnd);
        ApplyWindowRounding(hwnd, (int)Math.Round(_currentWidthDip * scale), (int)Math.Round(_currentHeightDip * scale), scale);
    }

    private void SyncBackdropForPalette(ResolvedThemePalette p, bool initialConfigure)
    {
        RootPill.RequestedTheme = p.IsLightSurface ? ElementTheme.Light : ElementTheme.Dark;
        if (!initialConfigure)
        {
            if (!_hasTransparentBackdrop)
            {
                RootPill.Background = new SolidColorBrush(global::Windows.UI.Color.FromArgb(255, p.BackgroundColor.R, p.BackgroundColor.G, p.BackgroundColor.B));
            }
            return;
        }

        // Keep TrayFlyoutWindow permanently on TransparentTintBackdrop so switching to/from Liquid Glass
        // uses DynamicIslandPlayerView's rounded 22px SystemBackdropElement without swapping Window.SystemBackdrop.
        try
        {
            SystemBackdrop = new TransparentTintBackdrop();
            _hasTransparentBackdrop = true;
        }
        catch (Exception ex)
        {
            Program.LogStartup($"TransparentTintBackdrop unavailable on TrayFlyoutWindow: {ex.Message}");
            _hasTransparentBackdrop = false;
        }

        if (!_hasTransparentBackdrop)
        {
            RootPill.CornerRadius = new CornerRadius(0);
            UiClipHelper.ClearRoundedClip(RootPill);
            RootPill.Background = new SolidColorBrush(global::Windows.UI.Color.FromArgb(255, p.BackgroundColor.R, p.BackgroundColor.G, p.BackgroundColor.B));
        }
        else
        {
            RootPill.Background = new SolidColorBrush(Colors.Transparent);
        }
    }

    private void ApplyDwmCornerAttributes(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return;
        int ncPolicy = 1 /* DWMNCRP_DISABLED */;
        DwmSetWindowAttribute(hwnd, 2 /* DWMWA_NCRENDERING_POLICY */, ref ncPolicy, sizeof(int));

        if (AppFonts.IsWindows11OrGreater)
        {
            int cornerPref = 1 /* DWMWCP_DONOTROUND */;
            DwmSetWindowAttribute(hwnd, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, ref cornerPref, sizeof(int));
            int borderNone = unchecked((int)0xFFFFFFFE); // DWMWA_COLOR_NONE
            DwmSetWindowAttribute(hwnd, 34 /* DWMWA_BORDER_COLOR */, ref borderNone, sizeof(int));
        }
    }

    public bool IsFlyoutVisible => _isVisible;

    public void SetAllowClose(bool allow) => _allowClose = allow;

    public void SetTextEditing(bool isEditing)
    {
        if (_isTextEditing == isEditing) return;
        _isTextEditing = isEditing;
        UpdateAlwaysOnTop();
    }

    public void SetPinnedOnTop(bool pinned)
    {
        IsPinnedOnTop = pinned;
        SettingsService.Shared.Update(d => d.IsPlayerPinnedOnTop = pinned, "isPlayerPinnedOnTop");
        PinToggleButton.IsChecked = pinned;
        UpdateAlwaysOnTop();
        PinStateChanged?.Invoke(pinned);

        if (pinned && !_isVisible)
        {
            ShowAnimated(_lastTrayAnchorPx);
        }
    }

    public void DockBack()
    {
        IsDraggedFromDock = false;
        _savedFrameX = null;
        _savedFrameY = null;
        _savedTopY = null;
        _savedMidX = null;
        _savedDisplayId = null;

        SettingsService.Shared.Update(d =>
        {
            d.IsDraggedFromDock = false;
            d.PlayerFrameX = 0.0;
            d.PlayerFrameY = 0.0;
            d.PlayerTopY = 0.0;
            d.PlayerMidX = 0.0;
        }, "isDraggedFromDock");

        UpdateAlwaysOnTop();
        PositionWindow(_currentWidthDip, _currentHeightDip, _lastTrayAnchorPx);
    }

    public void Toggle(PointInt32? trayAnchorPx = null)
    {
        if (_isVisible)
        {
            HideAnimated();
        }
        else
        {
            ShowAnimated(trayAnchorPx);
        }
    }

    public void ShowAnimated(PointInt32? trayAnchorPx = null)
    {
        if (trayAnchorPx.HasValue)
        {
            _lastTrayAnchorPx = trayAnchorPx;
        }

        NotifyFocusGrace(900);
        PositionWindow(_currentWidthDip, _currentHeightDip, _lastTrayAnchorPx);
        UpdateAlwaysOnTop();

        _isVisible = true;
        Mooziac.Services.UI.UiActivity.SetPlayerHidden(false);
        RootPill.Opacity = 0.0;
        this.Show();
        this.SetForegroundWindow();

        StartOpacityFade(from: 0, to: 255, durationMs: 120, onComplete: null);
    }

    public void HideAnimated(Action? onComplete = null)
    {
        _resizeAnimTimer.Stop();
        _dragPollTimer.Stop();
        _isDraggingWindow = false;
        _dragMovedBeyondDeadzone = false;
        _deactivateTimer.Stop();
        if (!_isVisible)
        {
            onComplete?.Invoke();
            return;
        }

        _isVisible = false;
        Mooziac.Services.UI.UiActivity.SetPlayerHidden(true);
        StartOpacityFade(from: 255, to: 0, durationMs: 100, onComplete: () =>
        {
            this.Hide();
            onComplete?.Invoke();
        });
    }

    private void StartSmoothHeightResize(double widthDip, double heightDip)
    {
        _animFromW = _currentWidthDip;
        _animFromH = _currentHeightDip;
        _animToW = widthDip;
        _animToH = heightDip;
        _animElapsedMs = 0.0;
        if (!_resizeAnimTimer.IsRunning)
            _resizeAnimTimer.Start();
    }

    private void OnResizeAnimTick(DispatcherQueueTimer sender, object args)
    {
        if (ShellView.IsWebViewDisplayed || _isDraggingWindow)
        {
            _resizeAnimTimer.Stop();
            PositionWindow(_animToW, _animToH, _lastTrayAnchorPx);
            return;
        }

        _animElapsedMs += 16.0;
        double t = Math.Clamp(_animElapsedMs / 170.0, 0.0, 1.0);
        double eased = 1.0 - Math.Pow(1.0 - t, 3.0);
        double h = _animFromH + (_animToH - _animFromH) * eased;
        PositionWindow(_animToW, h, _lastTrayAnchorPx);

        if (t >= 1.0)
        {
            _resizeAnimTimer.Stop();
            PositionWindow(_animToW, _animToH, _lastTrayAnchorPx);
        }
    }

    public void PositionWindow(double widthDip, double heightDip, PointInt32? trayAnchorPx = null)
    {
        _currentWidthDip = widthDip;
        _currentHeightDip = heightDip;

        var hwnd = WindowNative.GetWindowHandle(this);
        double scale = _displayManager.GetScaleFactor(hwnd);
        double widthPx = Math.Round(widthDip * scale);
        double heightPx = Math.Round(heightDip * scale);
        double marginPx = Math.Round(DisplayGeometry.DefaultEdgeMarginDip * scale);

        _isProgrammaticallyPositioning = true;
        try
        {
            DisplayArea dockDisplay = trayAnchorPx.HasValue
                ? DisplayArea.GetFromPoint(trayAnchorPx.Value, DisplayAreaFallback.Nearest)
                : _displayManager.GetDisplayForWindow(AppWindow);

            var dockWork = dockDisplay.WorkArea;
            var dockWorkD = new RectD(dockWork.X, dockWork.Y, dockWork.Width, dockWork.Height);
            PointD? anchorD = trayAnchorPx.HasValue
                ? new PointD(trayAnchorPx.Value.X, trayAnchorPx.Value.Y)
                : null;

            bool taskbarAtBottom = _displayManager.IsTaskbarAtBottom(dockDisplay);
            var docked = DisplayGeometry.ComputeDockedFrame(
                dockWorkD,
                anchorD,
                new SizeD(widthPx, heightPx),
                taskbarAtBottom,
                marginPx);

            _dockedOriginPx = new PointD(docked.X, docked.Y);

            if (IsDraggedFromDock && _savedFrameX.HasValue)
            {
                var fallbackOrigin = new PointInt32(
                    (int)Math.Round(_savedFrameX.Value),
                    (int)Math.Round(_savedFrameY ?? 0));
                var targetDisplay = _displayManager.FindDisplayArea(_savedDisplayId, fallbackOrigin);
                var work = targetDisplay.WorkArea;
                var workD = new RectD(work.X, work.Y, work.Width, work.Height);

                var frame = DisplayGeometry.ComputeDetachedFrame(
                    workD,
                    new SizeD(widthPx, heightPx),
                    _savedMidX,
                    _savedTopY,
                    _savedFrameX,
                    _savedFrameY,
                    marginPx);

                var frameRect = new RectInt32(
                    (int)Math.Round(frame.X),
                    (int)Math.Round(frame.Y),
                    (int)Math.Round(frame.Width),
                    (int)Math.Round(frame.Height));
                AppWindow.MoveAndResize(frameRect);
                ApplyWindowRounding(hwnd, frameRect.Width, frameRect.Height, scale);
                return;
            }

            var dockedRect = new RectInt32(
                (int)Math.Round(docked.X),
                (int)Math.Round(docked.Y),
                (int)Math.Round(docked.Width),
                (int)Math.Round(docked.Height));
            AppWindow.MoveAndResize(dockedRect);
            ApplyWindowRounding(hwnd, dockedRect.Width, dockedRect.Height, scale);
        }
        finally
        {
            _isProgrammaticallyPositioning = false;
        }
    }

    private void UpdateAlwaysOnTop()
    {
        if (_isTextEditing || IsPinnedOnTop || !IsDraggedFromDock)
        {
            this.IsAlwaysOnTop = true;
        }
        else
        {
            this.IsAlwaysOnTop = false;
        }
    }

    private void OnResizeGripPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(_resizeGrip).Properties.IsLeftButtonPressed) return;
        _isResizingGrip = true;
        _resizeStartW = _currentWidthDip;
        _resizeStartH = _currentHeightDip;
        GetCursorPos(out _resizeStartCursor);
        _resizeGrip.CapturePointer(e.Pointer);
        e.Handled = true;
    }

    private void OnResizeGripMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_isResizingGrip) return;
        if (!GetCursorPos(out var cur)) return;
        var hwnd = WindowNative.GetWindowHandle(this);
        double scale = Math.Max(1.0, _displayManager.GetScaleFactor(hwnd));
        double newW = Math.Clamp(_resizeStartW + (cur.X - _resizeStartCursor.X) / scale, 320.0, 960.0);
        double newH = Math.Clamp(_resizeStartH + (cur.Y - _resizeStartCursor.Y) / scale, 120.0, 960.0);
        _currentWidthDip = newW;
        _currentHeightDip = newH;
        PositionWindow(newW, newH, _lastTrayAnchorPx);
        e.Handled = true;
    }

    private void OnResizeGripReleased(object sender, PointerRoutedEventArgs e)
    {
        if (!_isResizingGrip) return;
        _isResizingGrip = false;
        _resizeGrip.ReleasePointerCapture(e.Pointer);
        e.Handled = true;
    }

    private void OnPillPointerPressed(object sender, PointerRoutedEventArgs e)
    {
        Mooziac.Services.UI.WindowDrag.Moved = false;
        if (_isProgrammaticallyPositioning) return;
        bool blocked = e.OriginalSource is DependencyObject dep && IsInteractiveChild(dep, RootPill);
        if (blocked) return;
        if (!e.GetCurrentPoint(RootPill).Properties.IsLeftButtonPressed) return;
        if (!GetCursorPos(out var pt)) return;

        _deactivateTimer.Stop();
        _isDraggingWindow = true;
        _dragMovedBeyondDeadzone = false;
        _dragPollTicks = 0;
        _dragStartCursorPx = pt;
        _dragStartWindowPx = AppWindow.Position;
        _dragPollTimer.Start();
    }

    private void OnDragPollTick(DispatcherQueueTimer sender, object args)
    {
        if (!_isDraggingWindow)
        {
            _dragPollTimer.Stop();
            return;
        }

        _dragPollTicks++;
        // Allow 2 initial frames before checking physical mouse-up, and check both primary/async key states
        bool leftDown = (GetAsyncKeyState(0x01 /* VK_LBUTTON */) & 0x8000) != 0 ||
                        (GetKeyState(0x01 /* VK_LBUTTON */) & 0x8000) != 0;
        if (_dragPollTicks > 2 && !leftDown)
        {
            _dragPollTimer.Stop();
            FinishWindowDrag();
            return;
        }

        if (!GetCursorPos(out var pt)) return;

        int dx = pt.X - _dragStartCursorPx.X;
        int dy = pt.Y - _dragStartCursorPx.Y;
        if (!_dragMovedBeyondDeadzone && Math.Abs(dx) < 6 && Math.Abs(dy) < 6)
            return;

        if (!_dragMovedBeyondDeadzone)
        {
            _dragMovedBeyondDeadzone = true;
            Mooziac.Services.UI.WindowDrag.Moved = true;
            // Lock detached state immediately so any PositionWindow() call during drag cannot snap back to tray
            if (!IsDraggedFromDock)
            {
                IsDraggedFromDock = true;
                UpdateAlwaysOnTop();
            }
        }

        int newX = _dragStartWindowPx.X + dx;
        int newY = _dragStartWindowPx.Y + dy;
        _savedFrameX = newX;
        _savedFrameY = newY;
        _savedTopY = newY;
        _savedMidX = newX + (AppWindow.Size.Width / 2.0);

        IntPtr hwnd = WindowNative.GetWindowHandle(this);
        _isProgrammaticallyPositioning = true;
        try
        {
            if (hwnd != IntPtr.Zero)
            {
                const uint SWP_NOSIZE = 0x0001;
                const uint SWP_NOZORDER = 0x0004;
                const uint SWP_NOACTIVATE = 0x0010;
                _ = SetWindowPos(hwnd, IntPtr.Zero, newX, newY, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
            }
            else
            {
                AppWindow.Move(new PointInt32(newX, newY));
            }
        }
        finally
        {
            _isProgrammaticallyPositioning = false;
        }
    }

    private void FinishWindowDrag()
    {
        bool moved = _dragMovedBeyondDeadzone;
        _isDraggingWindow = false;
        _dragMovedBeyondDeadzone = false;
        if (moved)
            OnWindowMoveOrSizeEnded(userDragged: true);
    }

    public void OnWindowMoveOrSizeEnded(bool userDragged = false)
    {
        if (_isProgrammaticallyPositioning) return;

        IntPtr hwnd = WindowNative.GetWindowHandle(this);
        double scale = _displayManager.GetScaleFactor(hwnd);
        double thresholdPx = DisplayGeometry.DefaultDetachThresholdDip * scale;
        var pos = AppWindow.Position;

        // A real drag always stays where it was dropped, however short.
        bool detached = userDragged || DisplayGeometry.IsDraggedPastThreshold(
            new PointD(pos.X, pos.Y),
            _dockedOriginPx,
            thresholdPx);

        if (detached != IsDraggedFromDock)
        {
            IsDraggedFromDock = detached;
            UpdateAlwaysOnTop();
        }

        if (detached)
        {
            OnDragDebounceTick(_dragDebounceTimer, null!);
        }
        else
        {
            SettingsService.Shared.Update(d => d.IsDraggedFromDock = false);
        }
    }

    private void OnDragDebounceTick(DispatcherQueueTimer sender, object args)
    {
        if (!IsDraggedFromDock) return;

        var hwnd = WindowNative.GetWindowHandle(this);
        double scale = _displayManager.GetScaleFactor(hwnd);
        int marginPx = (int)Math.Round(DisplayGeometry.DefaultEdgeMarginDip * scale);

        var pos = AppWindow.Position;
        var size = AppWindow.Size;
        var display = _displayManager.GetDisplayForWindow(AppWindow);
        var currentPx = new RectInt32(pos.X, pos.Y, size.Width, size.Height);
        var clampedPx = _displayManager.ClampPixelFrameToWorkArea(currentPx, display, marginPx);

        if (clampedPx.X != currentPx.X || clampedPx.Y != currentPx.Y)
        {
            _isProgrammaticallyPositioning = true;
            try
            {
                AppWindow.Move(new PointInt32(clampedPx.X, clampedPx.Y));
            }
            finally
            {
                _isProgrammaticallyPositioning = false;
            }
        }

        _savedFrameX = clampedPx.X;
        _savedFrameY = clampedPx.Y;
        _savedTopY = clampedPx.Y;
        _savedMidX = clampedPx.X + (clampedPx.Width / 2.0);
        _savedDisplayId = _displayManager.GetDisplayId(display);

        SettingsService.Shared.Update(d =>
        {
            d.IsDraggedFromDock = true;
            d.PlayerFrameX = _savedFrameX.Value;
            d.PlayerFrameY = _savedFrameY.Value;
            d.PlayerTopY = _savedTopY.Value;
            d.PlayerMidX = _savedMidX.Value;
            d.SavedDisplayId = _savedDisplayId.Value;
        });
    }

    private void OnDisplayConfigurationChanged()
    {
        DispatcherQueue.TryEnqueue(() =>
        {
            PositionWindow(_currentWidthDip, _currentHeightDip, _lastTrayAnchorPx);
        });
    }

    private void OnWindowActivated(object sender, WindowActivatedEventArgs args)
    {
        if (args.WindowActivationState != WindowActivationState.Deactivated)
        {
            _deactivateTimer.Stop();
            return;
        }

        if (_isVisible && !IsDraggedFromDock && !IsPinnedOnTop && !IsModalOpen)
        {
            _deactivateTimer.Stop();
            _deactivateTimer.Start();
        }
    }

    private void OnDeactivateTimerTick(DispatcherQueueTimer sender, object args)
    {
        if (!_isVisible || IsDraggedFromDock || IsPinnedOnTop || IsModalOpen)
            return;

        if (DateTime.UtcNow < _focusGraceUntilUtc)
            return;

        // Never hide if foreground focus is still inside our own process (WebView2 child HWND, context flyout, hero video, lyrics/YT window)
        IntPtr fg = GetForegroundWindow();
        if (fg != IntPtr.Zero)
        {
            _ = GetWindowThreadProcessId(fg, out uint fgPid);
            if (fgPid == (uint)Environment.ProcessId)
                return;
        }

        HideAnimated();
    }

    private void OnAppWindowClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (!_allowClose)
        {
            args.Cancel = true;
            HideAnimated();
        }
    }


    private void OnPinToggleClick(object sender, RoutedEventArgs e)
    {
        SetPinnedOnTop(PinToggleButton.IsChecked == true);
    }

    private void StartOpacityFade(byte from, byte to, double durationMs, Action? onComplete)
    {
        _fadeTimer.Stop();
        _fadeStartOpacity = from;
        _fadeEndOpacity = to;
        _fadeDurationMs = Math.Max(1.0, durationMs);
        _fadeElapsedMs = 0.0;
        _fadeCompleted = onComplete;
        RootPill.Opacity = from / 255.0;
        _fadeTimer.Start();
    }

    private void OnFadeTimerTick(DispatcherQueueTimer sender, object args)
    {
        _fadeElapsedMs += 16.0;
        double t = Math.Clamp(_fadeElapsedMs / _fadeDurationMs, 0.0, 1.0);
        // EaseOut for fade-in, EaseIn for fade-out
        double eased = _fadeEndOpacity > _fadeStartOpacity
            ? 1.0 - Math.Pow(1.0 - t, 2.0)
            : t * t;

        byte alpha = (byte)Math.Round(_fadeStartOpacity + (_fadeEndOpacity - _fadeStartOpacity) * eased);
        RootPill.Opacity = alpha / 255.0;

        if (t >= 1.0)
        {
            _fadeTimer.Stop();
            var callback = _fadeCompleted;
            _fadeCompleted = null;
            callback?.Invoke();
        }
    }

    private static bool IsInteractiveChild(DependencyObject? current, DependencyObject root)
    {
        while (current is not null && !ReferenceEquals(current, root))
        {
            if (current is ButtonBase or Slider or TextBox or ScrollViewer or
                WaveformProgressView or NativeCapsuleToggle or NativeCapsuleStepToggle or
                CircularProgressDownloadButton or LiquidSegmentedControl or
                GlassSearchField or SwipeToDeleteContainer or WebView2)
            {
                return true;
            }
            if (current is FrameworkElement fe && fe.Tag is string tag && tag == "interactive")
            {
                return true;
            }
            current = VisualTreeHelper.GetParent(current);
        }
        return false;
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll")]
    private static extern bool ReleaseCapture();

    [DllImport("user32.dll")]
    private static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT
    {
        public int X;
        public int Y;
    }

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT lpPoint);

    [DllImport("user32.dll")]
    private static extern short GetAsyncKeyState(int vKey);

    [DllImport("user32.dll")]
    private static extern short GetKeyState(int vKey);

    private static void StripNonClientWindowStyles(IntPtr hwnd)
    {
        const int GWL_STYLE = -16;
        const int GWL_EXSTYLE = -20;
        const int WS_CAPTION = 0x00C00000;
        const int WS_THICKFRAME = 0x00040000;
        const int WS_BORDER = 0x00800000;
        const int WS_DLGFRAME = 0x00400000;
        const int WS_EX_WINDOWEDGE = 0x00000100;
        const int WS_EX_CLIENTEDGE = 0x00000200;
        const uint SWP_NOSIZE = 0x0001;
        const uint SWP_NOMOVE = 0x0002;
        const uint SWP_NOZORDER = 0x0004;
        const uint SWP_NOACTIVATE = 0x0010;
        const uint SWP_FRAMECHANGED = 0x0020;

        int style = GetWindowLong(hwnd, GWL_STYLE);
        int cleanedStyle = style & ~(WS_CAPTION | WS_THICKFRAME | WS_BORDER | WS_DLGFRAME);
        if (cleanedStyle != style)
            _ = SetWindowLong(hwnd, GWL_STYLE, cleanedStyle);

        int exStyle = GetWindowLong(hwnd, GWL_EXSTYLE);
        int cleanedEx = exStyle & ~(WS_EX_WINDOWEDGE | WS_EX_CLIENTEDGE);
        if (cleanedEx != exStyle)
            _ = SetWindowLong(hwnd, GWL_EXSTYLE, cleanedEx);

        _ = SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
    }

    private void SyncWebViewChildClipping()
    {
        if (!_hasTransparentBackdrop) return;
        IntPtr hwnd = WindowNative.GetWindowHandle(this);
        if (hwnd == IntPtr.Zero) return;
        double scale = _displayManager.GetScaleFactor(hwnd);
        UiClipHelper.ClipWebViewChildHwnds(hwnd, scale, ShellView.IsWebViewDisplayed);
    }

    private void ApplyWindowRounding(IntPtr hwnd, int widthPx, int heightPx, double scale)
    {
        if (hwnd == IntPtr.Zero) return;
        if (_hasTransparentBackdrop)
        {
            // Keep top-level window free of 1-bit GDI SetWindowRgn so DirectComposition CornerRadius renders anti-aliased
            _ = SetWindowRgn(hwnd, IntPtr.Zero, true);
            UiClipHelper.ClipWebViewChildHwnds(hwnd, scale, ShellView.IsWebViewDisplayed, 22);
        }
        else
        {
            ApplyRoundedRegion(hwnd, widthPx, heightPx, scale, 22.0);
        }
    }

    private static void ApplyRoundedRegion(IntPtr hwnd, int widthPx, int heightPx, double scale, double radiusDip = 22.0)
    {
        if (widthPx <= 0 || heightPx <= 0) return;
        int diameter = Math.Max(16, (int)Math.Round(radiusDip * 2.0 * scale));
        IntPtr rgn = CreateRoundRectRgn(0, 0, widthPx + 1, heightPx + 1, diameter, diameter);
        if (rgn != IntPtr.Zero)
        {
            if (SetWindowRgn(hwnd, rgn, true) == 0)
                _ = DeleteObject(rgn);
        }
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int dwAttribute, ref int pvAttribute, int cbAttribute);

    [DllImport("user32.dll")]
    private static extern int GetWindowLong(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll")]
    private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [DllImport("user32.dll")]
    private static extern int SetWindowRgn(IntPtr hWnd, IntPtr hRgn, bool bRedraw);

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateRoundRectRgn(int x1, int y1, int x2, int y2, int cx, int cy);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr hObject);
}
