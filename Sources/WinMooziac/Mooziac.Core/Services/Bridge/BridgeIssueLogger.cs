namespace Mooziac.Core.Services.Bridge;

/// <summary>
/// Thread-safe playback &amp; stream bridge logger.
/// Writes to %LocalAppData%\Mooziac\Logs\playback.log (auto-trimmed at 512 KB)
/// and broadcasts entries to any in-memory listeners.
/// </summary>
public sealed class BridgeIssueLogger
{
    public static BridgeIssueLogger Shared { get; } = new();

    private const long MaxLogBytes = 512 * 1024;
    private readonly object _fileLock = new();

    public static string LogDirectory { get; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Mooziac",
        "Logs");

    public static string LogFilePath { get; } = Path.Combine(LogDirectory, "playback.log");

    public event Action<string, string, string>? EntryLogged;

    private BridgeIssueLogger() { }

    public void Info(string tag, string message) => Write("INFO", tag, message);
    public void Warn(string tag, string message) => Write("WARN", tag, message);
    public void Error(string tag, string message) => Write("ERROR", tag, message);

    public void Clear()
    {
        lock (_fileLock)
        {
            try
            {
                if (File.Exists(LogFilePath)) File.Delete(LogFilePath);
            }
            catch { }
        }
    }

    private void Write(string level, string tag, string message)
    {
        EntryLogged?.Invoke(level, tag, message);
        string line = $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff}] [{level}] [{tag}] {message}{Environment.NewLine}";
        lock (_fileLock)
        {
            try
            {
                Directory.CreateDirectory(LogDirectory);
                var fi = new FileInfo(LogFilePath);
                if (fi.Exists && fi.Length > MaxLogBytes)
                {
                    // Keep the newest half when rotating so recent diagnostics are preserved.
                    byte[] tail = new byte[MaxLogBytes / 2];
                    using (var fs = new FileStream(LogFilePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                    {
                        fs.Seek(-tail.Length, SeekOrigin.End);
                        _ = fs.Read(tail, 0, tail.Length);
                    }
                    File.WriteAllBytes(LogFilePath, tail);
                }
                File.AppendAllText(LogFilePath, line);
            }
            catch { }
        }
    }
}
