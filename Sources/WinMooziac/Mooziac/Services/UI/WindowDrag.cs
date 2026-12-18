namespace Mooziac.Services.UI;

/// <summary>Lets tap handlers ignore the release that ends a window drag.</summary>
public static class WindowDrag
{
    public static bool Moved { get; set; }
}
