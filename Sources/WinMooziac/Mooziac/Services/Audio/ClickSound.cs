using System.Runtime.InteropServices;

namespace Mooziac.Services.Audio;

/// <summary>
/// Plays a subtle system mechanical click matching HaptiTrack's launch flourish click.
/// Mirrors ClickSound.swift.
/// </summary>
public sealed partial class ClickSound
{
    private const uint SND_ALIAS = 0x00010000;
    private const uint SND_ASYNC = 0x0001;
    private const uint SND_NODEFAULT = 0x0002;

    [LibraryImport("winmm.dll", StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool PlaySoundW(string pszSound, IntPtr hmod, uint fdwSound);

    public void Play()
    {
        try
        {
            _ = PlaySoundW("SystemStart", IntPtr.Zero, SND_ALIAS | SND_ASYNC | SND_NODEFAULT);
        }
        catch
        {
            // Non-critical feedback sound
        }
    }

    public void Stop()
    {
        try
        {
            _ = PlaySoundW(null!, IntPtr.Zero, 0);
        }
        catch
        {
            // Ignore
        }
    }
}
