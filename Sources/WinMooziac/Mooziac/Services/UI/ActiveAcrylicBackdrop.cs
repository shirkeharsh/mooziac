using Microsoft.UI.Composition;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;

namespace Mooziac.Services.UI;

/// <summary>Acrylic that keeps its colour when another window or the desktop has focus.</summary>
public sealed class ActiveAcrylicBackdrop : SystemBackdrop
{
    private DesktopAcrylicController? _controller;

    protected override void OnTargetConnected(ICompositionSupportsSystemBackdrop connectedTarget, XamlRoot xamlRoot)
    {
        base.OnTargetConnected(connectedTarget, xamlRoot);
        var config = new SystemBackdropConfiguration
        {
            IsInputActive = true,
            Theme = SystemBackdropTheme.Dark
        };
        // Set the colours explicitly; the defaults follow the Windows theme and can turn solid white.
        _controller = new DesktopAcrylicController
        {
            Kind = DesktopAcrylicKind.Thin,
            TintColor = global::Windows.UI.Color.FromArgb(255, 18, 22, 32),
            TintOpacity = 0.45f,
            LuminosityOpacity = 0.65f,
            FallbackColor = global::Windows.UI.Color.FromArgb(255, 28, 32, 44)
        };
        _controller.SetSystemBackdropConfiguration(config);
        _controller.AddSystemBackdropTarget(connectedTarget);
    }

    protected override void OnTargetDisconnected(ICompositionSupportsSystemBackdrop disconnectedTarget)
    {
        base.OnTargetDisconnected(disconnectedTarget);
        _controller?.RemoveSystemBackdropTarget(disconnectedTarget);
        _controller?.Dispose();
        _controller = null;
    }
}
