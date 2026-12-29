import AppKit
import CoreAudio

final class AudioRouteMonitor {
    static let shared = AudioRouteMonitor()
    static let outputDeviceDidChangeNotification = Notification.Name("Mooziac_OutputDeviceDidChange")
    
    var isAutoPauseOnDisconnectEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "YTM_isAutoPauseOnDisconnectEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "YTM_isAutoPauseOnDisconnectEnabled") }
    }
    
    private var lastOutputDeviceID: AudioObjectID = kAudioObjectUnknown
    private var isMonitoring = false
    private var isSleeping = false
    
    deinit {
        stopMonitoring()
    }
    
    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true
        
        lastOutputDeviceID = getCurrentOutputDeviceID()
        
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            audioOutputDeviceChangedCallback,
            selfPtr
        )
        
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(handleScreenLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(handleScreenUnlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(self, selector: #selector(handleScreenLocked), name: NSWorkspace.willSleepNotification, object: nil)
        wnc.addObserver(self, selector: #selector(handleScreenUnlocked), name: NSWorkspace.didWakeNotification, object: nil)
    }
    
    func stopMonitoring() {
        guard isMonitoring else { return }
        isMonitoring = false
        
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        AudioObjectRemovePropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            audioOutputDeviceChangedCallback,
            selfPtr
        )
        
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    
    @objc private func handleScreenLocked() {
        isSleeping = true
    }
    
    @objc private func handleScreenUnlocked() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self else { return }
            self.lastOutputDeviceID = self.getCurrentOutputDeviceID()
            self.isSleeping = false
        }
    }
    
    fileprivate func handleDeviceChanged() {
        guard !isSleeping else { return }
        let newDeviceID = getCurrentOutputDeviceID()
        if lastOutputDeviceID != kAudioObjectUnknown && newDeviceID != lastOutputDeviceID {
            if isAutoPauseOnDisconnectEnabled {
                DispatchQueue.main.async {
                    if NowPlayingManager.shared.currentState.isPlaying {
                        NowPlayingManager.shared.pause()
                        CenteredMenuBarLyricsWindowController.shared.showCustomTextOverlay(text: "Audio Device Changed (Paused)")
                    }
                }
            }
        }
        lastOutputDeviceID = newDeviceID
        NotificationCenter.default.post(name: Self.outputDeviceDidChangeNotification, object: nil)
    }

    var currentOutputDeviceName: String {
        let deviceID = getCurrentOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return "This Mac" }
        return getDeviceName(deviceID) ?? "This Mac"
    }

    /// Active macOS CoreAudio nominal output sample rate in Hz (e.g. 44100, 48000, 96000).
    var currentOutputSampleRateHz: Int {
        let deviceID = getCurrentOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return 0 }
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        return (status == noErr && rate.isFinite && rate > 0) ? Int(rate.rounded()) : 0
    }

    /// Friendly transport type for Audio & Pipeline readout.
    var currentOutputTransportLabel: String {
        let deviceID = getCurrentOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return "System Output" }
        switch getTransportType(deviceID) {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return "Bluetooth"
        case kAudioDeviceTransportTypeUSB:
            return "USB Audio"
        case kAudioDeviceTransportTypeAirPlay:
            return "AirPlay"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return "Digital Audio"
        case kAudioDeviceTransportTypeBuiltIn:
            return (getOutputDataSource(deviceID) == 0x6864706E) ? "Headphone Jack" : "Built-in Speaker"
        default:
            return "CoreAudio"
        }
    }

    /// Returns an Apple SF Symbol name (AirPods / Headphones) when earphones or headphones
    /// are the active output device, or `nil` for speakers / other outputs.
    var currentEarphoneSymbolName: String? {
        let deviceID = getCurrentOutputDeviceID()
        guard deviceID != kAudioObjectUnknown else { return nil }

        let transport = getTransportType(deviceID)
        let name = (getDeviceName(deviceID) ?? "").lowercased()

        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE {
            if name.contains("airpods max") { return "airpodsmax" }
            if name.contains("airpods pro") { return "airpodspro" }
            if name.contains("airpods") { return "airpods" }
            // Non-Apple Bluetooth headphones/earbuds: still show Apple's AirPods / earpiece symbol as requested
            return "airpods"
        }

        if transport == kAudioDeviceTransportTypeBuiltIn {
            // 'hdpn' (0x6864706E) = wired 3.5mm headphone jack active
            if getOutputDataSource(deviceID) == 0x6864706E || name.contains("headphone") {
                return "airpods"
            }
        }

        return nil
    }

    private func getTransportType(_ deviceID: AudioObjectID) -> UInt32 {
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport)
        return status == noErr ? transport : 0
    }

    private func getOutputDataSource(_ deviceID: AudioObjectID) -> UInt32 {
        var source: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &source)
        return status == noErr ? source : 0
    }

    private func getDeviceName(_ deviceID: AudioObjectID) -> String? {
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = withUnsafeMutablePointer(to: &name) { ptr in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, ptr)
        }
        return status == noErr ? (name as String) : nil
    }
    
    private func getCurrentOutputDeviceID() -> AudioObjectID {
        var defaultOutputDeviceID = AudioObjectID(kAudioObjectUnknown)
        var propertySize = UInt32(MemoryLayout<AudioObjectID>.size)
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &propertySize,
            &defaultOutputDeviceID
        )
        return defaultOutputDeviceID
    }
}

private func audioOutputDeviceChangedCallback(
    inObjectID: AudioObjectID,
    inNumberAddresses: UInt32,
    inAddresses: UnsafePointer<AudioObjectPropertyAddress>,
    inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let clientData = inClientData else { return noErr }
    let monitor = Unmanaged<AudioRouteMonitor>.fromOpaque(clientData).takeUnretainedValue()
    DispatchQueue.main.async {
        monitor.handleDeviceChanged()
    }
    return noErr
}
