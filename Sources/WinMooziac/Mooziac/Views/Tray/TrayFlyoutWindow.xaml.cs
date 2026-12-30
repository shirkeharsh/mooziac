using System.Runtime.InteropServices;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Input;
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
    private const int DragThresholdPx = 6;
    private const uint SWP_NOSIZE = 0x0001;
    private const uint SWP_NOZORDER = 0x0004;
    private const uint SWP_NOACTIVATE = 0x0010;

    private readonly DisplayManager _displayManager;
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
    private bool _positionWindowAfterDrag;
    private (UIElement Element, Pointer Pointer)? _dragCapture;
    private POINT _dragStartCursorPx;
    private PointInt32 _dragStartWindowPx;
    private PointInt32 _lastDragWindowPx;

    private double _currentWidthDip = DisplayGeometry.DefaultCompactWidthDip;
    private double _currentHeightDip = DisplayGeometry.DefaultCompactHeightDip;
    private SizeD? _browserSizeDip;
    private (PointInt32 Position, SizeInt32 Size)? _browserFrameBeforeSizeMove;
    private InputNonClientPointerSource? _browserNonClientInput;
    private RectInt32 _browserCaptionRect;

    private bool IsBrowserMode => ShellView.CurrentMode == MainShellView.ShellMode.Browser;
    private bool IsBrowserMaximized => IsBrowserMode &&
        AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Maximized };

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

    public event Action<bool>? PinStateChanged;

    public TrayFlyoutWindow(DisplayManager displayManager)
    {
        _displayManager = displayManager;
        InitializeComponent();
        AppArtworkHelper.Shared.SetUiDispatcher(DispatcherQueue);
        ShellView = new MainShellView();
        RootPill.Children.Insert(0, ShellView);
        UiCursorHelper.InstallAutoHandCursor(RootPill);

        SyncBackdropForPalette(ArtworkThemeManager.Shared.GetCurrentPalette(), initialConfigure: true);
        ArtworkThemeManager.Shared.ThemeChanged += palette => DispatcherQueue.TryEnqueue(() =>
            SyncBackdropForPalette(palette, initialConfigure: false));
        ConfigureBorderlessWindow();

        _resizeAnimTimer = DispatcherQueue.CreateTimer();
        _resizeAnimTimer.Interval = TimeSpan.FromMilliseconds(16);
        _resizeAnimTimer.IsRepeating = true;
        _resizeAnimTimer.Tick += OnResizeAnimTick;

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
            bool isBrowser = IsBrowserMode;
            UpdateBrowserWindowChrome(isBrowser);
            if (isBrowser && _browserSizeDip is { } browserSize)
                (w, h) = (browserSize.Width, browserSize.Height);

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
        RootPill.PreviewKeyDown += OnRootPillPreviewKeyDown;
        RootPill.KeyDown += OnRootPillKeyDown;
        RootPill.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler(OnPillPointerPressed), handledEventsToo: true);
        RootPill.AddHandler(UIElement.PointerMovedEvent, new PointerEventHandler(OnPillPointerMoved), handledEventsToo: true);
        RootPill.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler(OnPillPointerReleased), handledEventsToo: true);
        RootPill.AddHandler(UIElement.PointerCanceledEvent, new PointerEventHandler(OnPillPointerCanceled), handledEventsToo: true);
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

    private void OnRootPillPreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != VirtualKey.Escape || !_isDraggingWindow) return;
        EndWindowDrag(commit: false, releasePointer: true);
        e.Handled = true;
    }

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

    private void UpdateBrowserWindowChrome(bool enabled)
    {
        if (AppWindow.Presenter is not OverlappedPresenter presenter || presenter.IsResizable == enabled) return;

        var hwnd = WindowNative.GetWindowHandle(this);
        if (enabled)
        {
            this.ToggleExtendedWindowStyle(false, ExtendedWindowStyle.ToolWindow);
            IsShownInSwitchers = true;
            RootPill.CornerRadius = new CornerRadius(0);
            ApplyDwmCornerAttributes(hwnd, useSystemFrame: true);
            MinWidth = 320;
            MinHeight = 120;
            // hasTitleBar: false removes the light native top caption strip while keeping resize borders & snap.
            presenter.SetBorderAndTitleBar(true, false);
            presenter.IsResizable = true;
            presenter.IsMaximizable = true;
            _ = SetWindowRgn(hwnd, IntPtr.Zero, true);

            _browserNonClientInput = InputNonClientPointerSource.GetForWindowId(AppWindow.Id);
            ShellView.BrowserCaptionRegion.LayoutUpdated += OnBrowserCaptionLayoutUpdated;
        }
        else
        {
            if (presenter.State == OverlappedPresenterState.Maximized)
                presenter.Restore();

            if (_browserNonClientInput is not null)
            {
                ShellView.BrowserCaptionRegion.LayoutUpdated -= OnBrowserCaptionLayoutUpdated;
                _browserNonClientInput.ClearRegionRects(NonClientRegionKind.Caption);
                _browserNonClientInput = null;
                _browserCaptionRect = default;
            }

            presenter.IsMaximizable = false;
            presenter.IsResizable = false;
            presenter.SetBorderAndTitleBar(false, false);
            IsShownInSwitchers = false;
            this.ToggleExtendedWindowStyle(true, ExtendedWindowStyle.ToolWindow);
            RootPill.CornerRadius = new CornerRadius(_hasTransparentBackdrop ? 22 : 0);
            ApplyDwmCornerAttributes(hwnd);
            MinWidth = 0;
            MinHeight = 0;
            StripNonClientWindowStyles(hwnd);
        }
        UpdateAlwaysOnTop();
    }

    private void OnBrowserCaptionLayoutUpdated(object? sender, object args)
    {
        var element = ShellView.BrowserCaptionRegion;
        if (_browserNonClientInput is not { } input || element.XamlRoot is not { } root ||
            element.ActualWidth <= 0 || element.ActualHeight <= 0)
            return;

        double scale = root.RasterizationScale;
        var origin = element.TransformToVisual(RootPill).TransformPoint(default);
        int left = (int)Math.Round(origin.X * scale);
        int top = (int)Math.Round(origin.Y * scale);
        int right = (int)Math.Round((origin.X + element.ActualWidth) * scale);
        int bottom = (int)Math.Round((origin.Y + element.ActualHeight) * scale);
        var caption = new RectInt32(left, top, right - left, bottom - top);
        if (caption.Equals(_browserCaptionRect)) return;

        input.SetRegionRects(NonClientRegionKind.Caption, [caption]);
        _browserCaptionRect = caption;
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

    private void ApplyDwmCornerAttributes(IntPtr hwnd, bool useSystemFrame = false)
    {
        if (hwnd == IntPtr.Zero) return;
        int ncPolicy = useSystemFrame ? 0 /* DWMNCRP_USEWINDOWSTYLE */ : 1 /* DWMNCRP_DISABLED */;
        DwmSetWindowAttribute(hwnd, 2 /* DWMWA_NCRENDERING_POLICY */, ref ncPolicy, sizeof(int));

        int darkMode = useSystemFrame ? 1 : 0;
        DwmSetWindowAttribute(hwnd, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, ref darkMode, sizeof(int));

        if (AppFonts.IsWindows11OrGreater)
        {
            int cornerPref = useSystemFrame ? 0 /* DWMWCP_DEFAULT */ : 1 /* DWMWCP_DONOTROUND */;
            DwmSetWindowAttribute(hwnd, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, ref cornerPref, sizeof(int));
            int borderNone = unchecked((int)0xFFFFFFFE); // DWMWA_COLOR_NONE
            DwmSetWindowAttribute(hwnd, 34 /* DWMWA_BORDER_COLOR */, ref borderNone, sizeof(int));
            if (useSystemFrame)
            {
                int captionColor = 0x00211C1C; // BGR for HeaderView (#1C1C21)
                DwmSetWindowAttribute(hwnd, 35 /* DWMWA_CAPTION_COLOR */, ref captionColor, sizeof(int));
            }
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
        if (IsBrowserMaximized && AppWindow.Presenter is OverlappedPresenter presenter)
            presenter.Restore();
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
        if (_resizeAnimTimer.IsRunning)
        {
            _resizeAnimTimer.Stop();
            // Keep the drawer's final dimensions for the next show without resizing during the fade.
            (_currentWidthDip, _currentHeightDip) = (_animToW, _animToH);
        }
        _deactivateTimer.Stop();
        if (!_isVisible)
        {
            onComplete?.Invoke();
            return;
        }

        _isVisible = false;
        EndWindowDrag(commit: false, releasePointer: true);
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
        if (!_resizeAnimTimer.IsRunning) return;

        if (ShellView.IsWebViewDisplayed)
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
        if (IsBrowserMaximized) return;
        if (_isDraggingWindow)
        {
            _positionWindowAfterDrag = true;
            return;
        }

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
        if (_isTextEditing || IsPinnedOnTop || (!IsDraggedFromDock && !IsBrowserMode))
        {
            this.IsAlwaysOnTop = true;
        }
        else
        {
            this.IsAlwaysOnTop = false;
        }
    }

    private void OnPillPointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!_isVisible || IsBrowserMode || _dragCapture is not null) return;
        WindowDrag.Moved = false;
        if (_isProgrammaticallyPositioning ||
            e.OriginalSource is not UIElement source || IsInteractiveChild(source) ||
            !e.GetCurrentPoint(RootPill).Properties.IsLeftButtonPressed ||
            !GetCursorPos(out _dragStartCursorPx) || !source.CapturePointer(e.Pointer))
            return;

        _deactivateTimer.Stop();
        _dragCapture = (source, e.Pointer);
        source.PointerCaptureLost += OnPillPointerCanceled;
    }

    private void OnPillPointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (_dragCapture?.Pointer.PointerId != e.Pointer.PointerId ||
            !e.GetCurrentPoint(RootPill).Properties.IsLeftButtonPressed || !GetCursorPos(out var cursor))
            return;

        int dx = cursor.X - _dragStartCursorPx.X;
        int dy = cursor.Y - _dragStartCursorPx.Y;
        if (!_isDraggingWindow)
        {
            if (Math.Abs(dx) < DragThresholdPx && Math.Abs(dy) < DragThresholdPx) return;

            _dragStartWindowPx = _lastDragWindowPx = AppWindow.Position;
            _isDraggingWindow = true;
            WindowDrag.Moved = true;
            if (_resizeAnimTimer.IsRunning)
            {
                _resizeAnimTimer.Stop();
                PositionWindow(_animToW, _animToH, _lastTrayAnchorPx);
            }
        }

        // Apply the threshold-crossing move here, using screen coordinates as the window follows the pointer.
        int x = _dragStartWindowPx.X + dx;
        int y = _dragStartWindowPx.Y + dy;
        if ((x != _lastDragWindowPx.X || y != _lastDragWindowPx.Y) &&
            SetWindowPos(WindowNative.GetWindowHandle(this), IntPtr.Zero, x, y, 0, 0,
                SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE))
        {
            _lastDragWindowPx = new PointInt32(x, y);
        }
        e.Handled = true;
    }

    private void OnPillPointerReleased(object sender, PointerRoutedEventArgs e)
    {
        if (_dragCapture?.Pointer.PointerId != e.Pointer.PointerId) return;
        if (_isDraggingWindow)
            e.Handled = true;
        EndWindowDrag(commit: true, releasePointer: false);
    }

    private void OnPillPointerCanceled(object sender, PointerRoutedEventArgs e)
    {
        if (_dragCapture?.Pointer.PointerId == e.Pointer.PointerId)
            EndWindowDrag(commit: false, releasePointer: false);
    }

    private void EndWindowDrag(bool commit, bool releasePointer)
    {
        if (_dragCapture is not { } drag) return;
        _dragCapture = null;
        drag.Element.PointerCaptureLost -= OnPillPointerCanceled;
        if (releasePointer)
            drag.Element.ReleasePointerCapture(drag.Pointer);
        if (!_isDraggingWindow) return;

        _isDraggingWindow = false;
        bool positionWindow = _positionWindowAfterDrag;
        _positionWindowAfterDrag = false;
        if (!_isVisible || _allowClose) return;

        var endPosition = AppWindow.Position;
        if (endPosition.X != _dragStartWindowPx.X || endPosition.Y != _dragStartWindowPx.Y)
        {
            if (commit)
                OnWindowMoveOrSizeEnded(userDragged: true);
            else
                AppWindow.Move(_dragStartWindowPx);
        }

        if (positionWindow)
            PositionWindow(_currentWidthDip, _currentHeightDip, _lastTrayAnchorPx);
    }

    public void OnWindowMoveOrSizeStarted()
    {
        if (!IsBrowserMode) return;

        _browserFrameBeforeSizeMove = (AppWindow.Position, AppWindow.Size);
        _deactivateTimer.Stop();
    }

    public void OnWindowMoveOrSizeEnded(bool userDragged = false, bool userResized = false)
    {
        if (_isProgrammaticallyPositioning || _isDraggingWindow) return;

        var startFrame = _browserFrameBeforeSizeMove;
        _browserFrameBeforeSizeMove = null;
        IntPtr hwnd = WindowNative.GetWindowHandle(this);
        double scale = _displayManager.GetScaleFactor(hwnd);
        double thresholdPx = DisplayGeometry.DefaultDetachThresholdDip * scale;
        var pos = AppWindow.Position;

        bool nativeBrowserMove = startFrame.HasValue && IsBrowserMode;
        if (startFrame is { } start && IsBrowserMode)
        {
            NotifyFocusGrace();
            if (IsBrowserMaximized) return;

            var size = AppWindow.Size;
            bool sizeChanged = size.Width != start.Size.Width || size.Height != start.Size.Height;
            if (sizeChanged)
            {
                _currentWidthDip = size.Width / scale;
                _currentHeightDip = size.Height / scale;
            }

            if (userResized && sizeChanged)
            {
                _browserSizeDip = new SizeD(_currentWidthDip, _currentHeightDip);
                // Resizing from the top or left changes the origin without undocking the player.
                if (IsDraggedFromDock)
                    SaveDetachedWindowPosition(clampToWorkArea: false);
                else
                    _dockedOriginPx = new PointD(pos.X, pos.Y);
                return;
            }

            if (!sizeChanged && pos.X == start.Position.X && pos.Y == start.Position.Y) return;
        }

        // A completed mouse drag detaches even if the drop was close to the tray.
        bool detached = userDragged || nativeBrowserMove || DisplayGeometry.IsDraggedPastThreshold(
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
            SaveDetachedWindowPosition(clampToWorkArea: !nativeBrowserMove);
        }
        else
        {
            SettingsService.Shared.Update(d => d.IsDraggedFromDock = false);
        }
    }

    private void SaveDetachedWindowPosition(bool clampToWorkArea)
    {
        var hwnd = WindowNative.GetWindowHandle(this);
        double scale = _displayManager.GetScaleFactor(hwnd);
        int marginPx = (int)Math.Round(DisplayGeometry.DefaultEdgeMarginDip * scale);

        var pos = AppWindow.Position;
        var size = AppWindow.Size;
        var display = _displayManager.GetDisplayForWindow(AppWindow);
        var currentPx = new RectInt32(pos.X, pos.Y, size.Width, size.Height);
        var savedPx = clampToWorkArea ? _displayManager.ClampPixelFrameToWorkArea(currentPx, display, marginPx) : currentPx;

        if (savedPx.X != currentPx.X || savedPx.Y != currentPx.Y)
        {
            _isProgrammaticallyPositioning = true;
            try
            {
                AppWindow.Move(new PointInt32(savedPx.X, savedPx.Y));
            }
            finally
            {
                _isProgrammaticallyPositioning = false;
            }
        }

        _savedFrameX = savedPx.X;
        _savedFrameY = savedPx.Y;
        _savedTopY = savedPx.Y;
        _savedMidX = savedPx.X + (savedPx.Width / 2.0);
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
        if (!_isVisible || _isDraggingWindow || _browserFrameBeforeSizeMove.HasValue || IsBrowserMaximized ||
            IsDraggedFromDock || IsPinnedOnTop || IsModalOpen)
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

    private bool IsInteractiveChild(DependencyObject? current)
    {
        while (current is not null && !ReferenceEquals(current, RootPill))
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

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT
    {
        public int X;
        public int Y;
    }

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT lpPoint);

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
        const uint SWP_NOMOVE = 0x0002;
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
        UiClipHelper.ClipWebViewChildHwnds(hwnd, scale, ShellView.IsWebViewDisplayed, IsBrowserMode ? 0 : 22);
    }

    private void ApplyWindowRounding(IntPtr hwnd, int widthPx, int heightPx, double scale)
    {
        if (hwnd == IntPtr.Zero) return;
        if (_hasTransparentBackdrop)
        {
            // Keep top-level window free of 1-bit GDI SetWindowRgn so DirectComposition CornerRadius renders anti-aliased
            _ = SetWindowRgn(hwnd, IntPtr.Zero, true);
            UiClipHelper.ClipWebViewChildHwnds(hwnd, scale, ShellView.IsWebViewDisplayed, IsBrowserMode ? 0 : 22);
        }
        else if (ShellView.CurrentMode != MainShellView.ShellMode.Browser)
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
