using System.Net.NetworkInformation;

namespace Mooziac.Core.Services.Network;

public enum ConnectionType
{
    Wifi,
    Cellular,
    Ethernet,
    Other,
    None
}

/// <summary>
/// Monitors Windows network reachability transitions (false -> true triggers Reconnected).
/// Mirrors NetworkMonitor.swift.
/// </summary>
public sealed class NetworkMonitor : IDisposable
{
    private static readonly Lazy<NetworkMonitor> LazyInstance = new(() => new NetworkMonitor());
    public static NetworkMonitor Shared => LazyInstance.Value;

    public event Action<bool, ConnectionType>? StatusChanged;
    public event Action? Reconnected;

    private readonly object _lock = new();
    private bool _isMonitoring;
    private bool _isReachable = true;
    private ConnectionType _connectionType = ConnectionType.Wifi;

    public bool IsReachable
    {
        get
        {
            lock (_lock) return _isReachable;
        }
    }

    public ConnectionType CurrentConnectionType
    {
        get
        {
            lock (_lock) return _connectionType;
        }
    }

    public void StartMonitoring()
    {
        lock (_lock)
        {
            if (_isMonitoring) return;
            _isMonitoring = true;
            NetworkChange.NetworkAvailabilityChanged += OnNetworkAvailabilityChanged;
            NetworkChange.NetworkAddressChanged += OnNetworkAddressChanged;
        }
        RefreshState();
    }

    public void StopMonitoring()
    {
        lock (_lock)
        {
            if (!_isMonitoring) return;
            _isMonitoring = false;
            NetworkChange.NetworkAvailabilityChanged -= OnNetworkAvailabilityChanged;
            NetworkChange.NetworkAddressChanged -= OnNetworkAddressChanged;
        }
    }

    private void OnNetworkAvailabilityChanged(object? sender, NetworkAvailabilityEventArgs e) => RefreshState();
    private void OnNetworkAddressChanged(object? sender, EventArgs e) => RefreshState();

    public void RefreshState()
    {
        bool available = false;
        var type = ConnectionType.None;
        try
        {
            var interfaces = NetworkInterface.GetAllNetworkInterfaces()
                .Where(n => n.OperationalStatus == OperationalStatus.Up &&
                            n.NetworkInterfaceType != NetworkInterfaceType.Loopback &&
                            n.NetworkInterfaceType != NetworkInterfaceType.Tunnel)
                .ToList();

            available = NetworkInterface.GetIsNetworkAvailable() && interfaces.Count > 0;
            if (available)
            {
                if (interfaces.Any(i => i.NetworkInterfaceType == NetworkInterfaceType.Wireless80211))
                    type = ConnectionType.Wifi;
                else if (interfaces.Any(i => i.NetworkInterfaceType == NetworkInterfaceType.Ethernet ||
                                             i.NetworkInterfaceType == NetworkInterfaceType.GigabitEthernet))
                    type = ConnectionType.Ethernet;
                else if (interfaces.Any(i => i.NetworkInterfaceType == NetworkInterfaceType.Wwanpp ||
                                             i.NetworkInterfaceType == NetworkInterfaceType.Wwanpp2))
                    type = ConnectionType.Cellular;
                else
                    type = ConnectionType.Other;
            }
        }
        catch
        {
            available = NetworkInterface.GetIsNetworkAvailable();
            type = available ? ConnectionType.Other : ConnectionType.None;
        }

        UpdateReachability(available, type);
    }

    internal void UpdateReachability(bool reachable, ConnectionType type)
    {
        bool changed;
        bool reconnected;
        lock (_lock)
        {
            changed = _isReachable != reachable;
            reconnected = !_isReachable && reachable;
            _isReachable = reachable;
            _connectionType = reachable ? type : ConnectionType.None;
        }

        if (changed)
        {
            StatusChanged?.Invoke(reachable, reachable ? type : ConnectionType.None);
            if (reconnected)
            {
                Reconnected?.Invoke();
            }
        }
    }

    public void Dispose() => StopMonitoring();
}
