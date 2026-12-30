using System.Text;

namespace Mooziac.Core.Services.Lyrics;

/// Loads sidecar `.lrc` synced lyrics stored beside local audio files.
public static class LocalLrcLoader
{
    public static string? LoadSidecarLrc(string? audioFilePath)
    {
        if (string.IsNullOrWhiteSpace(audioFilePath)) return null;
        string? dir = Path.GetDirectoryName(audioFilePath);
        string name = Path.GetFileNameWithoutExtension(audioFilePath);
        if (string.IsNullOrEmpty(dir) || string.IsNullOrEmpty(name)) return null;

        string candidate = Path.Combine(dir, name + ".lrc");
        if (!File.Exists(candidate)) return null;

        try
        {
            string text = File.ReadAllText(candidate, Encoding.UTF8);
            return string.IsNullOrWhiteSpace(text) ? null : text;
        }
        catch
        {
            return null;
        }
    }
}
