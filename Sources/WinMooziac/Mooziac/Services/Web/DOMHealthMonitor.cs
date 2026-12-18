using Microsoft.UI.Dispatching;

namespace Mooziac.Services.Web;

/// <summary>
/// Polls every 5.0s for stalled YouTube Music DOM updates (>10s across 3 misses).
/// Mirrors DOMHealthMonitor.swift.
/// </summary>
public sealed class DomHealthMonitor : IDisposable
{
    private const int MissThreshold = 3;
    private const double ExpectedIntervalSec = 10.0;

    private readonly DispatcherQueueTimer _timer;
    private int _consecutiveMisses;
    private DateTimeOffset _lastUpdateReceived = DateTimeOffset.UtcNow;
    private bool _hasAlerted;

    public Func<bool>? ShouldCheckHealth { get; set; }
    public event Action<int>? Degraded;

    public DomHealthMonitor(DispatcherQueue dispatcherQueue)
    {
        _timer = dispatcherQueue.CreateTimer();
        _timer.Interval = TimeSpan.FromSeconds(5);
        _timer.IsRepeating = true;
        _timer.Tick += OnTick;
    }

    public void StartMonitoring() => _timer.Start();

    public void StopMonitoring() => _timer.Stop();

    public void RecordSuccessfulUpdate()
    {
        _consecutiveMisses = 0;
        _lastUpdateReceived = DateTimeOffset.UtcNow;
        _hasAlerted = false;
    }

    public void RecordMissedUpdate()
    {
        _consecutiveMisses++;
        if (_consecutiveMisses >= MissThreshold && !_hasAlerted)
        {
            _hasAlerted = true;
            Degraded?.Invoke(_consecutiveMisses);
        }
    }

    private void OnTick(DispatcherQueueTimer sender, object args)
    {
        if (ShouldCheckHealth is not null && !ShouldCheckHealth()) return;
        if ((DateTimeOffset.UtcNow - _lastUpdateReceived).TotalSeconds >= ExpectedIntervalSec)
        {
            RecordMissedUpdate();
        }
    }

    public void Dispose() => _timer.Stop();
}
