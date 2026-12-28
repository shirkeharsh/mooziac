using System.Diagnostics;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Mooziac.Controls.Custom;
using Mooziac.Core.Models;
using Mooziac.Core.Services.Bridge;
using Mooziac.Core.Settings;
using Mooziac.Services.Audio;
using Mooziac.Services.Bridge;
using Mooziac.Services.Integrations;
using Mooziac.Services.System;
using Mooziac.Services.UI;
using Mooziac.Views.Windows;
using Windows.UI;
using PathShape = Microsoft.UI.Xaml.Shapes.Path;

namespace Mooziac.Views.Player;

/// <summary>
/// Clean, non-scrolling PLAYER PREFERENCES drawer matching macOS SettingsPanel.swift:
/// Player Themes, Timeline Track, Game Mode, Loudness Leveling, Live Lyric Flow, Discord Status,
/// and bottom utility links bar (Git Star | Version | Support).
/// </summary>
public sealed class SettingsPanel : Grid
{
    private readonly StackPanel _rows = new() { Spacing = 4, Padding = new Thickness(2, 1, 2, 1) };
    private readonly TextBlock _sectionHeader = new();
    private readonly List<(TextBlock Title, TextBlock Desc, PathShape Icon, Border Container)> _styledRows = [];

    private TextBlock? _themeDesc;
    private TextBlock? _progressDesc;
    private NativeCapsuleStepToggle? _themeStep;
    private NativeCapsuleStepToggle? _progressStep;
    private NativeCapsuleToggle? _gamerToggle;
    private NativeCapsuleToggle? _loudnessToggle;
    private NativeCapsuleToggle? _lyricsToggle;
    private NativeCapsuleToggle? _discordToggle;
    private NativeCapsuleToggle? _bridgeToggle;
    private NativeCapsuleToggle? _jioSaavnToggle;
    private NativeCapsuleToggle? _eqToggle;
    private NativeCapsuleToggle? _zeroPinToggle;
    private NativeCapsuleStepToggle? _routingStep;
    private TextBlock? _routingDesc;
    private TextBlock? _signInDesc;

    private Button? _gitStarBtn;
    private TextBlock? _versionLabel;
    private Button? _supportBtn;

    public event Action? OpenRatingPromptRequested;

    public SettingsPanel()
    {
        BuildRows();
        var scroller = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Hidden,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = _rows
        };
        Children.Add(scroller);

        SettingsService.Shared.SettingChanged += key =>
        {
            if (key is "gamerLowCpuMode" or "equalizerEnabled" or "bridgeEnabled" or "bridgeJioSaavnEnabled" or "connectZeroPinLan" or "bridgeProtectedAuth")
                DispatcherQueue?.TryEnqueue(RefreshToggleStates);
        };
        ArtworkThemeManager.Shared.ThemeChanged += _ => DispatcherQueue?.TryEnqueue(ApplyTheme);
        ApplyTheme();
    }

    public void RefreshToggleStates()
    {
        if (_gamerToggle is not null)
            _gamerToggle.IsOn = SettingsService.Shared.Read(d => d.GamerLowCpuMode);
        if (_loudnessToggle is not null)
            _loudnessToggle.IsOn = AppVolumeManager.Shared.IsLoudnessNormalizationEnabled;
        if (_lyricsToggle is not null)
            _lyricsToggle.IsOn = FloatingLyricsBarWindow.Shared.IsEnabled;
        if (_discordToggle is not null)
            _discordToggle.IsOn = DiscordRPCManager.Shared.IsEnabled;
        if (_bridgeToggle is not null)
            _bridgeToggle.IsOn = SettingsService.Shared.Read(d => d.BridgeEnabled);
        if (_jioSaavnToggle is not null)
            _jioSaavnToggle.IsOn = SettingsService.Shared.Read(d => d.BridgeJioSaavnEnabled);
        if (_eqToggle is not null)
            _eqToggle.IsOn = EqualizerEngine.Shared.IsEnabled;
        if (_zeroPinToggle is not null)
            _zeroPinToggle.IsOn = SettingsService.Shared.Read(d => d.ConnectZeroPinLan);
        if (_signInDesc is not null)
            _signInDesc.Text = WebViewTokenBridge.Shared.HasValidAuth
                ? "Signed in (cookies encrypted)"
                : "Tap to capture login cookies";
    }

    private void BuildRows()
    {
        _sectionHeader.Text = "PLAYER PREFERENCES";
        _sectionHeader.FontSize = 9.5;
        _sectionHeader.FontWeight = Microsoft.UI.Text.FontWeights.Bold;
        _sectionHeader.CharacterSpacing = 60;
        _sectionHeader.Margin = new Thickness(4, 1, 4, 2);
        _rows.Children.Add(_sectionHeader);

        // 1. Player Themes (4-step)
        _themeStep = new NativeCapsuleStepToggle { TotalSteps = 4 };
        _themeStep.StepIndex = ArtworkThemeManager.Shared.CurrentDesign switch
        {
            PlayerDesign.Adaptive => 0,
            PlayerDesign.DarkMode => 1,
            PlayerDesign.GlassMode => 2,
            PlayerDesign.LiquidFluid => 3,
            _ => 0
        };
        _themeStep.Stepped += step =>
        {
            var next = step switch
            {
                0 => PlayerDesign.Adaptive,
                1 => PlayerDesign.DarkMode,
                2 => PlayerDesign.GlassMode,
                _ => PlayerDesign.LiquidFluid
            };
            ArtworkThemeManager.Shared.CurrentDesign = next;
            if (_themeDesc is not null) _themeDesc.Text = GetThemeSubtitle(next);
        };
        _themeDesc = AddFeatureRow(AppIcons.Paintbrush, "Player Themes", GetThemeSubtitle(ArtworkThemeManager.Shared.CurrentDesign), _themeStep);

        // 2. Timeline Track (4-step)
        _progressStep = new NativeCapsuleStepToggle { TotalSteps = 4 };
        _progressStep.StepIndex = (int)ArtworkThemeManager.Shared.CurrentProgressStyle;
        _progressStep.Stepped += step =>
        {
            var next = (ProgressStyle)Math.Clamp(step, 0, 3);
            ArtworkThemeManager.Shared.CurrentProgressStyle = next;
            if (_progressDesc is not null) _progressDesc.Text = next.GetDisplayName();
        };
        _progressDesc = AddFeatureRow(AppIcons.WaveformPulse, "Timeline Track", ArtworkThemeManager.Shared.CurrentProgressStyle.GetDisplayName(), _progressStep);

        // 3. Game Mode (Low-CPU)
        _gamerToggle = new NativeCapsuleToggle { IsOn = SettingsService.Shared.Read(d => d.GamerLowCpuMode) };
        _gamerToggle.Toggled += val => SettingsService.Shared.Update(d => d.GamerLowCpuMode = val, "gamerLowCpuMode");
        _ = AddFeatureRow(AppIcons.GameController, "Game Mode", "Reduce CPU usage when minimized", _gamerToggle);

        // 4. Loudness Leveling
        _loudnessToggle = new NativeCapsuleToggle { IsOn = AppVolumeManager.Shared.IsLoudnessNormalizationEnabled };
        _loudnessToggle.Toggled += val => AppVolumeManager.Shared.IsLoudnessNormalizationEnabled = val;
        _ = AddFeatureRow(AppIcons.SpeakerWave, "Loudness Leveling", "Consistent volume across tracks", _loudnessToggle);

        // 5. Live Lyric Flow
        _lyricsToggle = new NativeCapsuleToggle { IsOn = FloatingLyricsBarWindow.Shared.IsEnabled };
        _lyricsToggle.Toggled += val => FloatingLyricsBarWindow.Shared.IsEnabled = val;
        _ = AddFeatureRow(AppIcons.QuoteBubble, "Live Lyric Flow", "Realtime synchronized lyric bar", _lyricsToggle);

        // 6. Discord Status
        _discordToggle = new NativeCapsuleToggle { IsOn = DiscordRPCManager.Shared.IsEnabled };
        _discordToggle.Toggled += val => DiscordRPCManager.Shared.IsEnabled = val;
        _ = AddFeatureRow(AppIcons.HashNumber, "Discord Status", "Broadcast live track on Discord", _discordToggle);

        // 7. Stream Bridge (No WebView2 playback)
        _bridgeToggle = new NativeCapsuleToggle { IsOn = SettingsService.Shared.Read(d => d.BridgeEnabled) };
        _bridgeToggle.Toggled += val =>
        {
            SettingsService.Shared.Update(d => d.BridgeEnabled = val, "bridgeEnabled");
            StreamBridgeResolver.Shared.IsHookEnabled = val;
        };
        _ = AddFeatureRow(AppIcons.WaveformPulse, "Stream Bridge", "Play via InnerTube / Addons (no WebView)", _bridgeToggle);

        // 8. Stream Routing (3-step)
        _routingStep = new NativeCapsuleStepToggle { TotalSteps = 3 };
        var savedRouting = StreamRoutingModeExtensions.Parse(SettingsService.Shared.Read(d => d.BridgeRoutingMode));
        _routingStep.StepIndex = (int)savedRouting;
        _routingStep.Stepped += step =>
        {
            var next = (StreamRoutingMode)Math.Clamp(step, 0, 2);
            SettingsService.Shared.Update(d => d.BridgeRoutingMode = next.ToStorageString(), "bridgeRoutingMode");
            StreamBridgeResolver.Shared.RoutingMode = next;
            if (_routingDesc is not null) _routingDesc.Text = next.DisplayName();
        };
        _routingDesc = AddFeatureRow(AppIcons.Headphones, "Stream Routing", savedRouting.DisplayName(), _routingStep);

        // 9. JioSaavn Provider (OFF by default)
        _jioSaavnToggle = new NativeCapsuleToggle { IsOn = SettingsService.Shared.Read(d => d.BridgeJioSaavnEnabled) };
        _jioSaavnToggle.Toggled += val =>
        {
            SettingsService.Shared.Update(d => d.BridgeJioSaavnEnabled = val, "bridgeJioSaavnEnabled");
            StreamBridgeResolver.Shared.IsJioSaavnEnabled = val;
            StreamBridgeResolver.Shared.ClearCaches();
        };
        _ = AddFeatureRow(AppIcons.Playlists, "JioSaavn 320k", "Optional fallback audio source", _jioSaavnToggle);

        // 10. 10-Band Equalizer
        _eqToggle = new NativeCapsuleToggle { IsOn = EqualizerEngine.Shared.IsEnabled };
        _eqToggle.Toggled += val => EqualizerEngine.Shared.IsEnabled = val;
        _ = AddFeatureRow(AppIcons.SpeakerWave, "10-Band Equalizer", $"Preset: {EqualizerEngine.Shared.ActivePresetName}", _eqToggle);

        // 11. Zero-PIN LAN Auto-Connect (Android handoff)
        _zeroPinToggle = new NativeCapsuleToggle { IsOn = SettingsService.Shared.Read(d => d.ConnectZeroPinLan) };
        _zeroPinToggle.Toggled += val => SettingsService.Shared.Update(d => d.ConnectZeroPinLan = val, "connectZeroPinLan");
        _ = AddFeatureRow(AppIcons.HashNumber, "LAN Auto-Connect", "Share PIN on home LAN for Android", _zeroPinToggle);

        // 12. WebView2 Login Only
        var signInBtn = new Button { Content = "Sign In", FontSize = 10, Padding = new Thickness(8, 2, 8, 2) };
        signInBtn.Click += async (_, _) =>
        {
            signInBtn.IsEnabled = false;
            try
            {
                var snap = await WebViewTokenBridge.Shared.ShowLoginCaptureWindowAsync();
                if (_signInDesc is not null)
                    _signInDesc.Text = snap is { HasAuth: true }
                        ? "Signed in (cookies encrypted)"
                        : "Login not completed";
            }
            finally { signInBtn.IsEnabled = true; }
        };
        _signInDesc = AddFeatureRow(AppIcons.CheckmarkCircle, "YTM Login (Once)",
            WebViewTokenBridge.Shared.HasValidAuth ? "Signed in (cookies encrypted)" : "Tap to capture login cookies",
            signInBtn);

        // Bottom Utility Links Bar: Git Star (Left) | vX.X.X (Center) | Support (Right)
        var (utility, gitStarBtn, versionLabel, supportBtn) = CreateUtilityLinksBar(() => OpenRatingPromptRequested?.Invoke());
        _gitStarBtn = gitStarBtn;
        _versionLabel = versionLabel;
        _supportBtn = supportBtn;
        _rows.Children.Add(utility);
    }

    public static (Grid Bar, Button GitStarButton, TextBlock VersionLabel, Button SupportButton) CreateUtilityLinksBar(Action? onVersionTapped)
    {
        var utility = new Grid { Height = 16, Margin = new Thickness(6, 2, 6, 0) };
        utility.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        utility.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        utility.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        utility.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var gitStarBtn = MakeUtilityLinkButton("Git Star", HorizontalAlignment.Left, "Star on GitHub", () =>
            OpenUrl("https://github.com/shirkeharsh/mooziac"));
        Grid.SetColumn(gitStarBtn, 0);

        var versionLabel = new TextBlock
        {
            Text = $"v{UpdateManager.Shared.CurrentVersion}",
            FontSize = 9.5,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };
        ToolTipService.SetToolTip(versionLabel, "About & Rating");
        versionLabel.PointerEntered += (_, _) => ProtectedCursorFor(versionLabel, InputSystemCursorShape.Hand);
        versionLabel.PointerExited += (_, _) => ProtectedCursorFor(versionLabel, null);
        versionLabel.Tapped += (_, _) => onVersionTapped?.Invoke();
        Grid.SetColumn(versionLabel, 1);

        var supportBtn = MakeUtilityLinkButton("Support", HorizontalAlignment.Right, "Buy Me a Coffee", () =>
            OpenUrl("https://buymeacoffee.com/shirkeharsh"));
        Grid.SetColumn(supportBtn, 2);

        var writeUsBtn = MakeUtilityLinkButton("Write Us", HorizontalAlignment.Right, "Support & Feedback", () =>
            OpenUrl("https://mooziac.pages.dev/support"));
        writeUsBtn.Margin = new Thickness(8, 0, 0, 0);
        Grid.SetColumn(writeUsBtn, 3);

        utility.Children.Add(gitStarBtn);
        utility.Children.Add(versionLabel);
        utility.Children.Add(supportBtn);
        utility.Children.Add(writeUsBtn);
        return (utility, gitStarBtn, versionLabel, supportBtn);
    }

    private TextBlock AddFeatureRow(string vectorPathData, string title, string subtitle, FrameworkElement rightControl)
    {
        var border = new Border
        {
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(8, 3, 8, 3),
            MinHeight = 32
        };

        var grid = new Grid { ColumnSpacing = 8 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(16) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var icon = AppIcons.CreateIconPath(vectorPathData, 13);
        Grid.SetColumn(icon, 0);
        grid.Children.Add(icon);

        var textStack = new StackPanel
        {
            VerticalAlignment = VerticalAlignment.Center,
            Spacing = 0
        };
        var titleTb = new TextBlock
        {
            Text = title,
            FontSize = 11.2,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            TextTrimming = TextTrimming.CharacterEllipsis
        };
        var descTb = new TextBlock
        {
            Text = subtitle,
            FontSize = 9.2,
            TextTrimming = TextTrimming.CharacterEllipsis
        };
        textStack.Children.Add(titleTb);
        textStack.Children.Add(descTb);
        Grid.SetColumn(textStack, 1);
        grid.Children.Add(textStack);

        rightControl.VerticalAlignment = VerticalAlignment.Center;
        rightControl.HorizontalAlignment = HorizontalAlignment.Right;
        Grid.SetColumn(rightControl, 2);
        grid.Children.Add(rightControl);

        border.Child = grid;
        _rows.Children.Add(border);
        _styledRows.Add((titleTb, descTb, icon, border));
        return descTb;
    }

    private static Button MakeUtilityLinkButton(string label, HorizontalAlignment align, string tooltip, Action onClick)
    {
        var tb = new TextBlock
        {
            Text = label,
            FontSize = 9.5,
            FontWeight = Microsoft.UI.Text.FontWeights.Medium
        };
        var btn = new Button
        {
            Content = tb,
            Padding = new Thickness(0),
            HorizontalAlignment = align,
            VerticalAlignment = VerticalAlignment.Center,
            Opacity = 0.85
        };
        ReactiveIconButton.ApplyBorderlessTemplate(btn);
        btn.PointerEntered += (_, _) =>
        {
            tb.TextDecorations = global::Windows.UI.Text.TextDecorations.Underline;
            btn.Opacity = 1.0;
        };
        btn.PointerExited += (_, _) =>
        {
            tb.TextDecorations = global::Windows.UI.Text.TextDecorations.None;
            btn.Opacity = 0.85;
        };
        ToolTipService.SetToolTip(btn, tooltip);
        btn.Click += (_, _) => onClick();
        return btn;
    }

    private static void ProtectedCursorFor(UIElement el, InputSystemCursorShape? shape)
    {
        try
        {
            var prop = typeof(UIElement).GetProperty("ProtectedCursor",
                global::System.Reflection.BindingFlags.Instance | global::System.Reflection.BindingFlags.NonPublic | global::System.Reflection.BindingFlags.Public);
            prop?.SetValue(el, shape.HasValue ? InputSystemCursor.Create(shape.Value) : null);
        }
        catch { }
    }

    private static void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
    }

    private static string GetThemeSubtitle(PlayerDesign d) => d switch
    {
        PlayerDesign.Adaptive => "Live dynamic artwork backdrop",
        PlayerDesign.DarkMode => "Pure #000000 OLED black",
        PlayerDesign.GlassMode => "Pure crystal glass mode",
        PlayerDesign.LiquidFluid => "Native frosted liquid glass",
        _ => ""
    };

    private void ApplyTheme()
    {
        var p = ArtworkThemeManager.Shared.GetCurrentPalette();
        _sectionHeader.Foreground = new SolidColorBrush(p.TertiaryTextColor);
        bool isOled = p.Design == PlayerDesign.DarkMode;
        var rowBg = new SolidColorBrush(p.IsLightSurface
            ? Color.FromArgb(18, 0, 0, 0)
            : isOled
                ? Color.FromArgb(255, 18, 18, 18)
                : Color.FromArgb(20, 255, 255, 255));
        var rowBorder = new SolidColorBrush(isOled
            ? Color.FromArgb(26, 255, 255, 255)
            : Color.FromArgb(0, 0, 0, 0));

        foreach (var (t, d, ic, b) in _styledRows)
        {
            b.Background = rowBg;
            b.BorderThickness = isOled ? new Thickness(1) : new Thickness(0);
            b.BorderBrush = rowBorder;
            t.Foreground = new SolidColorBrush(p.PrimaryTextColor);
            d.Foreground = new SolidColorBrush(p.SecondaryTextColor);
            ic.Fill = new SolidColorBrush(p.ButtonTintColor);
        }

        var linkFg = new SolidColorBrush(p.TertiaryTextColor);
        if (_gitStarBtn is not null)
        {
            _gitStarBtn.Foreground = linkFg;
            if (_gitStarBtn.Content is TextBlock gt) gt.Foreground = linkFg;
        }
        if (_versionLabel is not null) _versionLabel.Foreground = linkFg;
        if (_supportBtn is not null)
        {
            _supportBtn.Foreground = linkFg;
            if (_supportBtn.Content is TextBlock st) st.Foreground = linkFg;
        }
    }
}
