using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace Mooziac.Controls.Custom;

/// <summary>
/// Global coordinator ensuring at most one swiped row is open at any moment.
/// </summary>
public sealed class SwipeActionCoordinator
{
    private static readonly Lazy<SwipeActionCoordinator> LazyInstance = new(() => new SwipeActionCoordinator());
    public static SwipeActionCoordinator Shared => LazyInstance.Value;

    private WeakReference<SwipeToDeleteContainer>? _activeRef;

    public void RegisterOpen(SwipeToDeleteContainer view)
    {
        if (_activeRef is not null && _activeRef.TryGetTarget(out var prev) && !ReferenceEquals(prev, view))
            prev.Close();
        _activeRef = new WeakReference<SwipeToDeleteContainer>(view);
    }

    public void CloseAll(SwipeToDeleteContainer? except = null)
    {
        if (_activeRef is not null && _activeRef.TryGetTarget(out var prev) && !ReferenceEquals(prev, except))
        {
            prev.Close();
            _activeRef = null;
        }
    }
}

/// <summary>
/// Horizontal swipe-to-reveal red Delete capsule + crisp hover trash action.
/// Uses real XAML transforms and higher Z-index delete hit-testing so clicking delete
/// always triggers DeleteRequested and never triggers RowClicked. Mirrors SwipeToDeleteContainerView.swift.
/// </summary>
public sealed class SwipeToDeleteContainer : Grid
{
    private const double RevealWidth = 64;
    private readonly Border _cardHost = new();
    private readonly TranslateTransform _cardTranslate = new();
    private readonly Border _swipeDeletePill = new();
    private readonly Border _hoverDeleteBtn = new();

    private double _offsetX;
    private bool _isPointerDragging;
    private double _pointerDownX;
    private double _pointerDownY;
    private double _dragStartOffsetX;
    private bool _dragMoved;
    private DateTime _suppressTapUntilUtc = DateTime.MinValue;

    public event Action? DeleteRequested;
    public event Action? RowClicked;

    public bool IsSwipedOpen => _offsetX <= -RevealWidth * 0.5;

    public UIElement? RowContent
    {
        get => _cardHost.Child;
        set => _cardHost.Child = value;
    }

    public SwipeToDeleteContainer()
    {
        CornerRadius = new CornerRadius(12);
        Background = new SolidColorBrush(Colors.Transparent);

        _cardHost.HorizontalAlignment = HorizontalAlignment.Stretch;
        _cardHost.VerticalAlignment = VerticalAlignment.Stretch;
        _cardHost.RenderTransform = _cardTranslate;
        _cardHost.ManipulationMode = ManipulationModes.TranslateX | ManipulationModes.System;

        _cardHost.ManipulationStarted += (_, _) =>
        {
            _dragMoved = false;
            SwipeActionCoordinator.Shared.CloseAll(this);
        };
        _cardHost.ManipulationDelta += (_, e) =>
        {
            if (Math.Abs(e.Cumulative.Translation.X) > 4)
                _dragMoved = true;
            SetOffset(Math.Clamp(_offsetX + e.Delta.Translation.X, -RevealWidth, 0));
        };
        _cardHost.ManipulationCompleted += (_, _) =>
        {
            if (_dragMoved)
                _suppressTapUntilUtc = DateTime.UtcNow.AddMilliseconds(180);
            if (_offsetX < -RevealWidth * 0.42) Open();
            else Close();
            _dragMoved = false;
        };

        // Mouse drag support alongside touch manipulation
        _cardHost.PointerPressed += (_, e) =>
        {
            var pt = e.GetCurrentPoint(this);
            if (!pt.Properties.IsLeftButtonPressed) return;
            _isPointerDragging = true;
            _dragMoved = false;
            _pointerDownX = pt.Position.X;
            _pointerDownY = pt.Position.Y;
            _dragStartOffsetX = _offsetX;
        };
        _cardHost.PointerMoved += (_, e) =>
        {
            if (!_isPointerDragging) return;
            var pt = e.GetCurrentPoint(this);
            if (!pt.Properties.IsLeftButtonPressed)
            {
                FinishMouseDrag();
                return;
            }
            double dx = pt.Position.X - _pointerDownX;
            double dy = pt.Position.Y - _pointerDownY;
            if (!_dragMoved && Math.Abs(dx) > 6 && Math.Abs(dx) > Math.Abs(dy))
            {
                _dragMoved = true;
                SwipeActionCoordinator.Shared.CloseAll(this);
                _cardHost.CapturePointer(e.Pointer);
            }
            if (_dragMoved)
                SetOffset(Math.Clamp(_dragStartOffsetX + dx, -RevealWidth, 0));
        };
        _cardHost.PointerReleased += (_, e) =>
        {
            try { _cardHost.ReleasePointerCapture(e.Pointer); } catch { }
            FinishMouseDrag();
        };
        _cardHost.PointerCanceled += (_, _) => FinishMouseDrag();

        _cardHost.Tapped += (_, e) =>
        {
            if (_dragMoved || DateTime.UtcNow < _suppressTapUntilUtc)
            {
                e.Handled = true;
                return;
            }
            if (IsSwipedOpen)
            {
                e.Handled = true;
                Close();
                return;
            }
            SwipeActionCoordinator.Shared.CloseAll();
            RowClicked?.Invoke();
        };
        Mooziac.Services.UI.UiCursorHelper.SetHandCursor(_cardHost);
        Children.Add(_cardHost);

        // Sleek macOS-style #EB3338 swipe delete pill ON TOP of right revealed slot so clicks NEVER fall through to _cardHost
        _swipeDeletePill.HorizontalAlignment = HorizontalAlignment.Right;
        _swipeDeletePill.VerticalAlignment = VerticalAlignment.Stretch;
        _swipeDeletePill.Width = 0;
        _swipeDeletePill.Opacity = 0;
        _swipeDeletePill.Visibility = Visibility.Collapsed;
        _swipeDeletePill.CornerRadius = new CornerRadius(12);
        _swipeDeletePill.Background = new SolidColorBrush(Color.FromArgb(255, 235, 51, 56));
        _swipeDeletePill.Tag = "interactive";
        _swipeDeletePill.Child = new FontIcon
        {
            FontFamily = Mooziac.Services.UI.AppFonts.IconFont,
            Glyph = "\uE74D",
            FontSize = 13,
            Foreground = new SolidColorBrush(Colors.White),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };
        _swipeDeletePill.PointerEntered += (_, _) =>
        {
            _swipeDeletePill.Background = new SolidColorBrush(Color.FromArgb(255, 255, 69, 74));
            ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
        };
        _swipeDeletePill.PointerExited += (_, _) =>
        {
            _swipeDeletePill.Background = new SolidColorBrush(Color.FromArgb(255, 235, 51, 56));
            ProtectedCursor = null;
        };
        _swipeDeletePill.PointerPressed += (_, e) => { e.Handled = true; };
        _swipeDeletePill.Tapped += (_, e) =>
        {
            e.Handled = true;
            _suppressTapUntilUtc = DateTime.UtcNow.AddMilliseconds(250);
            Close();
            DeleteRequested?.Invoke();
        };
        Canvas.SetZIndex(_swipeDeletePill, 20);
        Children.Add(_swipeDeletePill);

        // Subtle inline trash button shown only on mouse hover when not swiped open
        _hoverDeleteBtn.Width = 24;
        _hoverDeleteBtn.Height = 24;
        _hoverDeleteBtn.CornerRadius = new CornerRadius(12);
        _hoverDeleteBtn.Margin = new Thickness(0, 0, 8, 0);
        _hoverDeleteBtn.HorizontalAlignment = HorizontalAlignment.Right;
        _hoverDeleteBtn.VerticalAlignment = VerticalAlignment.Center;
        _hoverDeleteBtn.Background = new SolidColorBrush(Color.FromArgb(200, 235, 51, 56));
        _hoverDeleteBtn.Opacity = 0;
        _hoverDeleteBtn.Visibility = Visibility.Collapsed;
        _hoverDeleteBtn.Tag = "interactive";
        _hoverDeleteBtn.Child = new FontIcon
        {
            FontFamily = Mooziac.Services.UI.AppFonts.IconFont,
            Glyph = "\uE74D",
            FontSize = 11,
            Foreground = new SolidColorBrush(Colors.White),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };
        ToolTipService.SetToolTip(_hoverDeleteBtn, "Delete");
        _hoverDeleteBtn.PointerEntered += (_, _) =>
        {
            _hoverDeleteBtn.Background = new SolidColorBrush(Color.FromArgb(255, 255, 69, 74));
            ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.Hand);
        };
        _hoverDeleteBtn.PointerExited += (_, _) =>
        {
            _hoverDeleteBtn.Background = new SolidColorBrush(Color.FromArgb(200, 235, 51, 56));
            ProtectedCursor = null;
        };
        _hoverDeleteBtn.PointerPressed += (_, e) => { e.Handled = true; };
        _hoverDeleteBtn.Tapped += (_, e) =>
        {
            e.Handled = true;
            _suppressTapUntilUtc = DateTime.UtcNow.AddMilliseconds(250);
            Close();
            DeleteRequested?.Invoke();
        };
        Canvas.SetZIndex(_hoverDeleteBtn, 25);
        Children.Add(_hoverDeleteBtn);

        PointerEntered += (_, _) =>
        {
            if (_offsetX > -8)
            {
                _hoverDeleteBtn.Visibility = Visibility.Visible;
                _hoverDeleteBtn.Opacity = 0.92;
            }
        };
        PointerExited += (_, _) =>
        {
            _hoverDeleteBtn.Opacity = 0;
            _hoverDeleteBtn.Visibility = Visibility.Collapsed;
        };
    }

    private void FinishMouseDrag()
    {
        if (!_isPointerDragging) return;
        _isPointerDragging = false;
        if (_dragMoved)
        {
            _suppressTapUntilUtc = DateTime.UtcNow.AddMilliseconds(200);
            if (_offsetX < -RevealWidth * 0.42) Open();
            else Close();
        }
        _dragMoved = false;
    }

    public void Open()
    {
        SwipeActionCoordinator.Shared.RegisterOpen(this);
        SetOffset(-RevealWidth);
    }

    public void Close() => SetOffset(0);

    private void SetOffset(double x)
    {
        _offsetX = Math.Clamp(x, -RevealWidth, 0);
        _cardTranslate.X = _offsetX;

        double revealed = Math.Max(0.0, -_offsetX);
        if (revealed > 2.0)
        {
            _swipeDeletePill.Width = Math.Max(28.0, revealed - 4.0);
            _swipeDeletePill.Opacity = Math.Clamp(revealed / (RevealWidth * 0.7), 0.0, 1.0);
            _swipeDeletePill.Visibility = Visibility.Visible;
            _hoverDeleteBtn.Opacity = 0;
            _hoverDeleteBtn.Visibility = Visibility.Collapsed;
        }
        else
        {
            _swipeDeletePill.Width = 0;
            _swipeDeletePill.Opacity = 0;
            _swipeDeletePill.Visibility = Visibility.Collapsed;
        }
    }
}
