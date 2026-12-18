using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Core.Models;
using Mooziac.Core.Services;
using Mooziac.Core.Services.Downloads;
using Mooziac.Core.Services.Trimmer;
using Mooziac.Core.Support;
using Mooziac.Services.Library;
using Mooziac.Services.Playback;
using Mooziac.Services.Trimmer;
using Mooziac.Services.UI;
using Windows.Foundation;
using Windows.Storage.Pickers;
using Windows.UI;
using WinRT.Interop;

namespace Mooziac.Views.Player;

/// <summary>
/// Interactive Smart Trimmer overlay on Hero Artwork / Video stage:
/// displays Win2D peak waveform + heatmap markers, draggable Start/End trim handles,
/// "Best" chorus detection, clean silence snap, loop preview toggle, SQLite save, and FFmpeg M4A/MP3/WAV export.
/// Mirrors TrimmerStageSubView.swift.
/// </summary>
public sealed class HeroArtworkTrimmerOverlay : Grid
{
    private readonly CanvasControl? _canvas;
    private readonly TextBlock _rangeLabel = new();
    private readonly TextBlock _statusLabel = new();
    private readonly DispatcherTimer _playheadTimer = new();
    private readonly Button _loopBtn = new();

    private float[] _peaks = [];
    private List<HeatmapMarker> _heatmap = [];
    private double _duration = 180.0;
    private double _startTime;
    private double _endTime = 30.0;
    private bool _isLoopEnabled = true;
    private string _mediaKey = string.Empty;
    private string _title = string.Empty;
    private SmartTrimMediaKind _mediaKind = SmartTrimMediaKind.OnlineMusic;
    private string? _localFilePath;
    private string? _videoId;
    private (double Start, double End) _cleanBounds;
    private (double Start, double End) _chorusBounds;

    private int _dragTarget; // 0 = none, 1 = start, 2 = end, 3 = move window
    private double _dragStartWindowLen;

    public Func<IntPtr>? GetOwnerWindowHandle { get; set; }
    public event Action? CloseRequested;
    public event Action<string>? ToastRequested;

    public HeroArtworkTrimmerOverlay()
    {
        CornerRadius = new CornerRadius(22, 22, 10, 10);
        Background = new SolidColorBrush(Color.FromArgb(215, 14, 14, 22));
        Padding = new Thickness(12, 10, 12, 10);
        Tag = "interactive";
        UiClipHelper.ApplyRoundedClip(this, 22f, 10f);

        var layout = new Grid { RowSpacing = 6 };
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Header + close
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }); // Waveform
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Status
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Controls row

        // Top Header
        var topRow = new Grid();
        topRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        topRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _rangeLabel.Text = "SMART TRIMMER";
        _rangeLabel.FontSize = 11;
        _rangeLabel.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _rangeLabel.Foreground = new SolidColorBrush(Colors.White);
        _rangeLabel.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(_rangeLabel, 0);
        topRow.Children.Add(_rangeLabel);

        var closeBtn = new Button
        {
            Content = "✕",
            FontSize = 11,
            Padding = new Thickness(8, 2, 8, 2),
            CornerRadius = new CornerRadius(8),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Color.FromArgb(40, 255, 255, 255)),
            Foreground = new SolidColorBrush(Colors.White)
        };
        closeBtn.Click += (_, _) => CloseRequested?.Invoke();
        Grid.SetColumn(closeBtn, 1);
        topRow.Children.Add(closeBtn);
        Grid.SetRow(topRow, 0);
        layout.Children.Add(topRow);

        // Waveform Host
        var waveHost = new Grid { Background = new SolidColorBrush(Color.FromArgb(45, 0, 0, 0)), CornerRadius = new CornerRadius(10) };
        try
        {
            var canvas = new CanvasControl();
            canvas.Draw += OnDrawWaveform;
            _canvas = canvas;
            waveHost.Children.Add(canvas);
        }
        catch { }

        waveHost.PointerEntered += (_, _) => ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.SizeWestEast);
        waveHost.PointerExited += (_, _) => ProtectedCursor = null;
        waveHost.PointerPressed += OnWavePointerPressed;
        waveHost.PointerMoved += OnWavePointerMoved;
        waveHost.PointerReleased += (_, _) => _dragTarget = 0;
        Grid.SetRow(waveHost, 1);
        layout.Children.Add(waveHost);

        _statusLabel.FontSize = 10;
        _statusLabel.Foreground = new SolidColorBrush(Color.FromArgb(200, 220, 220, 232));
        _statusLabel.Text = "Drag edges to trim, ★ Best jumps to chorus/peak";
        Grid.SetRow(_statusLabel, 2);
        layout.Children.Add(_statusLabel);

        // Bottom Controls
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5, HorizontalAlignment = HorizontalAlignment.Center };
        actions.Children.Add(MakeBtn("★ Best", () =>
        {
            ApplyBestPart();
        }));
        actions.Children.Add(MakeBtn("Clean", () =>
        {
            if (_cleanBounds.End > _cleanBounds.Start + 1.0)
            {
                SetTrimRange(_cleanBounds.Start, _cleanBounds.End, seekToStart: true);
                _statusLabel.Text = "Snapped to non-silent bounds";
            }
        }));

        _loopBtn.Content = "Loop: On";
        _loopBtn.FontSize = 10.5;
        _loopBtn.Padding = new Thickness(7, 3, 7, 3);
        _loopBtn.CornerRadius = new CornerRadius(8);
        _loopBtn.BorderThickness = new Thickness(0);
        _loopBtn.Background = new SolidColorBrush(Color.FromArgb(140, 0, 145, 220));
        _loopBtn.Foreground = new SolidColorBrush(Colors.White);
        _loopBtn.Click += (_, _) =>
        {
            _isLoopEnabled = !_isLoopEnabled;
            _loopBtn.Content = _isLoopEnabled ? "Loop: On" : "Loop: Off";
            _loopBtn.Background = new SolidColorBrush(_isLoopEnabled
                ? Color.FromArgb(140, 0, 145, 220)
                : Color.FromArgb(35, 255, 255, 255));
        };
        actions.Children.Add(_loopBtn);

        actions.Children.Add(MakeBtn("Save Cut", () => SaveCurrentCut(active: true)));
        actions.Children.Add(MakeExportButton());

        Grid.SetRow(actions, 3);
        layout.Children.Add(actions);

        Children.Add(layout);

        _playheadTimer.Interval = TimeSpan.FromMilliseconds(50);
        _playheadTimer.Tick += (_, _) =>
        {
            if (_isLoopEnabled && _endTime > _startTime + 0.5)
            {
                double cur = NowPlayingManager.Shared.CurrentState.GetAccurateTime();
                if (NowPlayingManager.Shared.CurrentState.IsPlaying && (cur < _startTime - 0.5 || cur >= _endTime))
                    NowPlayingManager.Shared.Seek(_startTime);
            }
            _canvas?.Invalidate();
        };
    }

    public async Task LoadForStateAsync(PlaybackState state)
    {
        bool isOffline = state.EngineMode == PlaybackEngineMode.Offline;
        _localFilePath = isOffline && Uri.TryCreate(state.PageUrl, UriKind.Absolute, out var u) ? u.LocalPath : null;
        _videoId = string.IsNullOrEmpty(state.VideoId) ? null : state.VideoId;
        if (string.IsNullOrEmpty(_localFilePath) && !string.IsNullOrEmpty(_videoId))
        {
            var localMatch = LocalLibraryManager.Shared.AllTracks.FirstOrDefault(t =>
                string.Equals(t.YtVideoId, _videoId, StringComparison.OrdinalIgnoreCase) && File.Exists(t.FilePath));
            if (localMatch is not null)
                _localFilePath = localMatch.FilePath;
        }
        _mediaKind = isOffline ? SmartTrimMediaKind.LocalAudio : SmartTrimMediaKind.OnlineMusic;
        _mediaKey = !string.IsNullOrEmpty(state.VideoId) ? state.VideoId : (!string.IsNullOrEmpty(_localFilePath) ? _localFilePath : state.TrackId);
        _title = string.IsNullOrEmpty(state.Title) ? "Track" : state.Title;
        _duration = Math.Max(5.0, state.Duration > 0 ? state.Duration : 180.0);
        _heatmap = [];
        _peaks = GenerateFallbackPeaks(90);

        if (SmartTrimmerCoordinator.Shared.GetSavedCut(_mediaKey, _mediaKind) is { } saved)
        {
            _startTime = Math.Clamp(saved.StartTime, 0, _duration - 0.5);
            _endTime = Math.Clamp(saved.EndTime, _startTime + 0.5, _duration);
            _isLoopEnabled = saved.IsLoopEnabled;
        }
        else
        {
            _startTime = 0.0;
            _endTime = _duration;
        }

        UpdateRangeHeader();
        _playheadTimer.Start();

        if (isOffline && !string.IsNullOrEmpty(_localFilePath) && File.Exists(_localFilePath))
        {
            _statusLabel.Text = "Analyzing audio peaks...";
            var (peaks, dur, clean, chorus) = await SmartTrimmerCoordinator.Shared.AnalyzeLocalFileAsync(_localFilePath, 96);
            if (dur > 1.0 && peaks.Length > 0)
            {
                _duration = dur;
                _peaks = peaks;
                _cleanBounds = clean;
                _chorusBounds = chorus;
                if (_endTime > _duration) _endTime = _duration;
                _statusLabel.Text = "Waveform ready · drag handles or click ★ Best";
            }
        }
        else if (!string.IsNullOrEmpty(_videoId))
        {
            _statusLabel.Text = "Checking YouTube Most-Replayed peaks...";
            _heatmap = await SmartTrimmerCoordinator.Shared.FetchYouTubeHeatmapAsync(_videoId);
            if (_heatmap.Count > 0)
            {
                _peaks = BuildHeatmapPeaks(_heatmap, _duration, 90);
                var peak = _heatmap.OrderByDescending(h => h.Intensity).First();
                double wStart = Math.Max(0, peak.Time - 10.0);
                double wEnd = Math.Min(_duration, wStart + 25.0);
                _chorusBounds = (wStart, wEnd);
                _statusLabel.Text = $"Loaded {_heatmap.Count} Most-Replayed markers";
            }
            else
            {
                _chorusBounds = (Math.Max(0, _duration * 0.25), Math.Min(_duration, _duration * 0.25 + 25.0));
                _statusLabel.Text = "Drag left/right edges to select trim range";
            }
        }

        UpdateRangeHeader();
        _canvas?.Invalidate();
    }

    public void Stop() => _playheadTimer.Stop();

    private void ApplyBestPart()
    {
        if (_chorusBounds.End > _chorusBounds.Start + 1.0)
        {
            SetTrimRange(_chorusBounds.Start, _chorusBounds.End, seekToStart: true);
            _statusLabel.Text = "Jumped to peak chorus / most-replayed segment";
        }
        else
        {
            double s = Math.Max(0, _duration * 0.30);
            double e = Math.Min(_duration, s + 25.0);
            SetTrimRange(s, e, seekToStart: true);
            _statusLabel.Text = "Estimated chorus section";
        }
    }

    private void SetTrimRange(double start, double end, bool seekToStart)
    {
        _startTime = Math.Clamp(start, 0, Math.Max(0, _duration - 0.5));
        _endTime = Math.Clamp(end, _startTime + 0.5, _duration);
        UpdateRangeHeader();
        _canvas?.Invalidate();
        if (seekToStart) NowPlayingManager.Shared.Seek(_startTime);
    }

    private void UpdateRangeHeader()
    {
        double clipLen = Math.Max(0, _endTime - _startTime);
        _rangeLabel.Text = $"TRIM · {StringHelpers.FormatTime(_startTime)} - {StringHelpers.FormatTime(_endTime)} ({clipLen:0.0}s)";
    }

    private void SaveCurrentCut(bool active)
    {
        if (string.IsNullOrEmpty(_mediaKey)) return;
        var rec = new TrimCutRecord(
            _mediaKey, _mediaKind, _title, _startTime, _endTime,
            isLoopEnabled: _isLoopEnabled, isPlaybackActive: active, presetName: "custom");
        SmartTrimmerCoordinator.Shared.SaveCut(rec);
        _statusLabel.Text = "Saved cut to database";
        ToastRequested?.Invoke($"Saved trim ({StringHelpers.FormatTime(_startTime)}–{StringHelpers.FormatTime(_endTime)})");
    }

    private Button MakeExportButton()
    {
        var btn = new Button
        {
            Content = "Export ▾",
            FontSize = 10.5,
            Padding = new Thickness(8, 3, 8, 3),
            CornerRadius = new CornerRadius(8),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Color.FromArgb(190, 235, 51, 56)),
            Foreground = new SolidColorBrush(Colors.White)
        };
        var menu = new MenuFlyout();
        foreach (string fmt in new[] { "m4a", "mp3", "wav" })
        {
            string f = fmt;
            var mi = new MenuFlyoutItem { Text = $"Export .{f.ToUpperInvariant()}" };
            mi.Click += async (_, _) => await ExportClipAsync(f);
            menu.Items.Add(mi);
        }
        btn.Flyout = menu;
        return btn;
    }

    private async Task ExportClipAsync(string ext)
    {
        string? sourcePath = _localFilePath;
        if (string.IsNullOrEmpty(sourcePath) || !File.Exists(sourcePath))
        {
            if (string.IsNullOrEmpty(_videoId))
            {
                _statusLabel.Text = "No audio source available to export";
                ToastRequested?.Invoke("No audio source available to export");
                return;
            }

            _statusLabel.Text = "Downloading audio for trim export...";
            ToastRequested?.Invoke("Preparing clip audio...");
            var (dlOk, tmpPath, dlErr) = await SmartTrimmerCoordinator.Shared.DownloadOnlineAudioTempAsync(_videoId);
            if (!dlOk || string.IsNullOrEmpty(tmpPath) || !File.Exists(tmpPath))
            {
                _statusLabel.Text = dlErr ?? "Could not fetch audio for export";
                ToastRequested?.Invoke($"Export failed: {dlErr ?? "Download failed"}");
                return;
            }
            sourcePath = tmpPath;
        }

        string safeName = YtDlpOutputParser.SanitizeFileName($"{_title}_trim");
        string? targetPath = null;

        try
        {
            if (GetOwnerWindowHandle?.Invoke() is { } hwnd && hwnd != IntPtr.Zero)
            {
                var picker = new FileSavePicker
                {
                    SuggestedStartLocation = PickerLocationId.Downloads,
                    SuggestedFileName = safeName
                };
                picker.FileTypeChoices.Add(ext.ToUpperInvariant(), ["." + ext]);
                InitializeWithWindow.Initialize(picker, hwnd);
                var picked = await picker.PickSaveFileAsync();
                if (picked is null)
                {
                    _statusLabel.Text = "Export cancelled";
                    return;
                }
                targetPath = picked.Path;
            }
        }
        catch
        {
            // Fallback when unpackaged/borderless HWND blocks COM FileSavePicker
            targetPath = null;
        }

        if (string.IsNullOrEmpty(targetPath))
        {
            string clipsDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
                "Downloads",
                "Mooziac Clips");
            Directory.CreateDirectory(clipsDir);
            targetPath = Path.Combine(clipsDir, $"{safeName}_{DateTime.Now:yyyyMMdd_HHmmss}.{ext}");
        }

        _statusLabel.Text = "Exporting trimmed clip via ffmpeg...";
        var cut = new TrimCutRecord(_mediaKey, _mediaKind, _title, _startTime, _endTime, isLoopEnabled: _isLoopEnabled);
        var (ok, err) = await SmartTrimmerCoordinator.Shared.ExportTrimmedMediaAsync(sourcePath, targetPath, cut);
        if (ok && File.Exists(targetPath))
        {
            string folderName = Path.GetFileName(Path.GetDirectoryName(targetPath) ?? "") is { Length: > 0 } dir ? dir : "folder";
            _statusLabel.Text = $"Exported: {Path.GetFileName(targetPath)} (in {folderName})";
            ToastRequested?.Invoke($"Saved {Path.GetFileName(targetPath)}");
            try
            {
                global::System.Diagnostics.Process.Start(new global::System.Diagnostics.ProcessStartInfo
                {
                    FileName = "explorer.exe",
                    Arguments = $"/select,\"{targetPath}\"",
                    UseShellExecute = true
                });
            }
            catch { }
        }
        else
        {
            _statusLabel.Text = err ?? "Export failed";
            ToastRequested?.Invoke($"Export failed: {err}");
        }
    }

    private void OnWavePointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (sender is not FrameworkElement fe || fe.ActualWidth <= 0) return;
        double x = e.GetCurrentPoint(fe).Position.X;
        double ratio = Math.Clamp(x / fe.ActualWidth, 0.0, 1.0);
        double t = ratio * _duration;

        double startRatio = _startTime / _duration;
        double endRatio = _endTime / _duration;
        double tol = 0.06;

        if (Math.Abs(ratio - startRatio) <= tol) _dragTarget = 1;
        else if (Math.Abs(ratio - endRatio) <= tol) _dragTarget = 2;
        else if (ratio > startRatio && ratio < endRatio)
        {
            _dragTarget = 3;
            _dragStartWindowLen = _endTime - _startTime;
        }
        else
        {
            _dragTarget = Math.Abs(t - _startTime) < Math.Abs(t - _endTime) ? 1 : 2;
            ApplyDragTime(t);
        }
        fe.CapturePointer(e.Pointer);
    }

    private void OnWavePointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (_dragTarget == 0 || sender is not FrameworkElement fe || fe.ActualWidth <= 0) return;
        double ratio = Math.Clamp(e.GetCurrentPoint(fe).Position.X / fe.ActualWidth, 0.0, 1.0);
        ApplyDragTime(ratio * _duration);
    }

    private void ApplyDragTime(double t)
    {
        if (_dragTarget == 1)
            SetTrimRange(Math.Min(t, _endTime - 0.5), _endTime, seekToStart: true);
        else if (_dragTarget == 2)
            SetTrimRange(_startTime, Math.Max(t, _startTime + 0.5), seekToStart: false);
        else if (_dragTarget == 3)
        {
            double s = Math.Clamp(t - _dragStartWindowLen / 2.0, 0, Math.Max(0, _duration - _dragStartWindowLen));
            SetTrimRange(s, s + _dragStartWindowLen, seekToStart: true);
        }
    }

    private void OnDrawWaveform(CanvasControl sender, CanvasDrawEventArgs args)
    {
        var ds = args.DrawingSession;
        float w = (float)sender.ActualWidth;
        float h = (float)sender.ActualHeight;
        if (w <= 4 || h <= 4 || _peaks.Length == 0) return;

        double sRatio = _duration > 0 ? _startTime / _duration : 0.0;
        double eRatio = _duration > 0 ? _endTime / _duration : 1.0;

        float sx = (float)(sRatio * w);
        float ex = (float)(eRatio * w);

        ds.FillRectangle(new Rect(sx, 0, Math.Max(2f, ex - sx), h), Color.FromArgb(40, 255, 160, 60));

        float step = w / _peaks.Length;
        float barW = Math.Max(1.5f, step * 0.65f);
        for (int i = 0; i < _peaks.Length; i++)
        {
            double barRatio = (i + 0.5) / _peaks.Length;
            bool inside = barRatio >= sRatio && barRatio <= eRatio;
            float amp = Math.Clamp(_peaks[i], 0.1f, 1.0f);
            float barH = amp * (h * 0.78f);
            float bx = i * step + (step - barW) * 0.5f;
            float by = (h - barH) * 0.5f;
            var col = inside ? Color.FromArgb(245, 255, 195, 80) : Color.FromArgb(75, 255, 255, 255);
            ds.FillRoundedRectangle(new Rect(bx, by, barW, barH), barW * 0.5f, barW * 0.5f, col);
        }

        // Start & End handles
        ds.FillRectangle(new Rect(Math.Max(0, sx - 1.5f), 0, 3f, h), Color.FromArgb(255, 255, 165, 50));
        ds.FillRectangle(new Rect(Math.Min(w - 3f, ex - 1.5f), 0, 3f, h), Color.FromArgb(255, 255, 165, 50));

        // Live playhead
        double curRatio = _duration > 0 ? Math.Clamp(NowPlayingManager.Shared.CurrentState.GetAccurateTime() / _duration, 0, 1) : 0;
        float px = (float)(curRatio * w);
        ds.DrawLine(px, 0, px, h, Color.FromArgb(245, 255, 65, 75), 2f);
    }

    private static float[] GenerateFallbackPeaks(int count)
    {
        var arr = new float[count];
        for (int i = 0; i < count; i++)
            arr[i] = 0.30f + 0.45f * MathF.Abs(MathF.Sin(i * 0.37f));
        return arr;
    }

    private static float[] BuildHeatmapPeaks(List<HeatmapMarker> markers, double duration, int count)
    {
        var arr = GenerateFallbackPeaks(count);
        if (duration <= 0 || markers.Count == 0) return arr;
        foreach (var m in markers)
        {
            int idx = Math.Clamp((int)(m.Time / duration * count), 0, count - 1);
            arr[idx] = Math.Max(arr[idx], (float)Math.Clamp(m.Intensity, 0.25, 1.0));
        }
        return arr;
    }

    private static Button MakeBtn(string text, Action onClick)
    {
        var b = new Button
        {
            Content = text,
            FontSize = 10.5,
            Padding = new Thickness(7, 3, 7, 3),
            CornerRadius = new CornerRadius(8),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Color.FromArgb(35, 255, 255, 255)),
            Foreground = new SolidColorBrush(Colors.White)
        };
        b.Click += (_, _) => onClick();
        return b;
    }
}
