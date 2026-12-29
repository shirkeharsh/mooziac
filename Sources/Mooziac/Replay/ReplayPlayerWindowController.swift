import AppKit
import SwiftUI

/// Hosts the full 120 Hz Metal + Dual-Deck Doppler `AVAudioEngine` FlashbackEngine
/// experience directly inside Mooziac macOS with zero loading/decoding curtain.
/// - Only opens after `ReplayCacheManager` finishes background prep + MP4 export.
/// - Shuts down the 6ms audio pump and AVAudioEngine completely on window close.
public final class ReplayPlayerWindowController: NSWindowController, NSWindowDelegate {
    public static let shared = ReplayPlayerWindowController()

    private var controller: FlashbackController?

    private convenience init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 405, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Mooziac Replay ’26"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.backgroundColor = .black
        win.isReleasedWhenClosed = false
        self.init(window: win)
        win.delegate = self
    }

    internal static func loadFilteredScript() -> FlashbackScript? {
        guard let scriptURL = locateScriptURL(),
              let rawScript = try? FlashbackScript.load(from: scriptURL) else {
            return nil
        }
        let filtered = rawScript.slides.filter { $0.id != "discovery" }
        let relabeled = filtered.enumerated().map { idx, s in
            let dur = s.id == "busiest" ? 3900.0 : s.durationMs
            return FlashbackScript.SlideSpec(
                id: s.id,
                label: String(format: "%02d / %02d", idx + 1, filtered.count),
                kicker: s.kicker,
                durationMs: dur,
                washCenterHex: s.washCenterHex,
                washMidHex: s.washMidHex,
                washEdgeHex: s.washEdgeHex,
                washX: s.washX,
                washY: s.washY,
                trackIndex: s.trackIndex
            )
        }
        return FlashbackScript(
            meta: rawScript.meta,
            palette: rawScript.palette,
            slides: relabeled,
            passEvents: rawScript.passEvents,
            sfxCues: rawScript.sfxCues
        )
    }

    public func present() {
        guard ReplayCacheManager.isFlashbackSupportedOnThisMac(),
              let script = ReplayCacheManager.shared.loadedScript ?? Self.loadFilteredScript(),
              let preloaded = ReplayCacheManager.shared.preloadedFlashback else {
            // Never open a decoding/loading curtain — trigger silent background prep instead
            ReplayCacheManager.shared.scheduleBackgroundPrepare(delay: 0.1)
            return
        }

        // Tear down any previous instance completely before creating a new one
        tearDownController()

        // Pause main music cleanly while Replay plays
        NowPlayingManager.shared.setRemotePlayState(isPlaying: false)
        ReplayCacheManager.shared.markOpened()

        let fc = FlashbackController(script: script, preloaded: preloaded)
        controller = fc

        let host = NSHostingView(rootView: FlashbackRootView(controller: fc))
        window?.contentView = host
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        fc.playFromStart()
    }

    public func windowWillClose(_ notification: Notification) {
        tearDownController()
    }

    private func tearDownController() {
        controller?.shutdown()
        controller = nil
        window?.contentView = nil
    }

    private static func locateScriptURL() -> URL? {
        if let url = Bundle.main.url(forResource: "flashback_script", withExtension: "json") {
            return url
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Mooziac/Replay2026/flashback_script.json")
        if let appSupport, FileManager.default.fileExists(atPath: appSupport.path) {
            return appSupport
        }
        return nil
    }
}
