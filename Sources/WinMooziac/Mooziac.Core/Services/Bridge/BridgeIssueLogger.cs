namespace Mooziac.Core.Services.Bridge;

/// <summary>
/// Lightweight no-op-by-default logger mirroring macOS BridgeIssueLogger.swift.
/// Avoids creating debug log files on disk while allowing optional in-memory listeners.
/// </summary>
public sealed class BridgeIssueLogger
{
    public static BridgeIssueLogger Shared { get; } = new();

    public event Action<string, string, string>? EntryLogged;

    private BridgeIssueLogger() { }

    public void Info(string tag, string message) => EntryLogged?.Invoke("INFO", tag, message);
    public void Warn(string tag, string message) => EntryLogged?.Invoke("WARN", tag, message);
    public void Error(string tag, string message) => EntryLogged?.Invoke("ERROR", tag, message);
    public void Clear() { }
}
