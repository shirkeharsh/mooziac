import SwiftUI
import MetalKit
import AppKit
import Combine
import ImageIO
import UniformTypeIdentifiers

struct FlashbackPreloadedPayload {
    let tracks: [LoadedTrack]
    let extraCovers: [CGImage]
    let stats: ListeningStats
    let artCache: [String: CGImage]
    let matchedClips: [String: SlideAudioClip]
    let folderName: String
}

// Master-clock controller: freezes tunnel + 3D effects + audio together on Hold-to-Pause!
final class FlashbackController: ObservableObject {
    let script: FlashbackScript
    let audio: PassingByAudioEngine

    @Published var isLoaded = false
    @Published var loadGeneration = 0
    @Published var loadMessage = "Decoding chorus hooks & matching real covers…"
    @Published var tracks: [LoadedTrack] = []
    @Published var extraCovers: [CGImage] = []
    @Published var artCache: [String: CGImage] = [:] // exact URL -> real CGImage match!
    @Published var matchedClips: [String: SlideAudioClip] = [:] // exact yt_video_id -> 48kHz audio clip!
    @Published var stats: ListeningStats = .fallback(trackCount: 8)
    @Published var loadedFolderName = ""
    @Published var slideIndex = 0
    @Published var navDirection: Float = 1.0
    @Published var isPlaying = false
    @Published var isHoldPaused = false
    @Published var isMuted = false { didSet { audio.isMuted = isMuted } }
    @Published var showCurtain = true
    @Published var exportStatus: String? = nil
    @Published var mp4ExportStatus: String? = nil
    @Published var isExportingMP4 = false
    private let cliExportMP4Path: String?
    var isCLIExport: Bool { cliExportMP4Path != nil }

    private var anchorTime: CFTimeInterval = 0
    private var anchorSlideMs: Double = 0
    private var cachedSlideMs: Double = 0
    private var audioTimer: DispatchSourceTimer?
    private let lock = NSLock()
    private var isShutDown = false
    var keyMonitor: Any?
    var isShutDownPublic: Bool {
        lock.lock(); defer { lock.unlock() }
        return isShutDown
    }
    private var holdWork: DispatchWorkItem?
    private var didTriggerHold = false

    var currentSlide: FlashbackScript.SlideSpec {
        script.slides[min(max(0, slideIndex), script.slides.count - 1)]
    }

    var currentSlideMs: Double {
        lock.lock(); defer { lock.unlock() }
        let dur = currentSlide.durationMs
        if !isPlaying { return min(dur, cachedSlideMs) }
        return min(dur, max(0, anchorSlideMs + (CACurrentMediaTime() - anchorTime) * 1000.0))
    }

    init(script: FlashbackScript, autoplayOnLoad: Bool = true) {
        self.script = script
        self.audio = PassingByAudioEngine(script: script)
        self.cliExportMP4Path = nil
        startPump()
        loadLibrary(from: nil, autoplay: autoplayOnLoad)
    }

    /// Zero-curtain instant-launch initializer backed by silently preloaded cache payload.
    init(script: FlashbackScript, preloaded: FlashbackPreloadedPayload, startAudioPump: Bool = true) {
        self.script = script
        self.audio = PassingByAudioEngine(script: script)
        self.cliExportMP4Path = nil
        self.tracks = preloaded.tracks
        self.extraCovers = preloaded.extraCovers
        self.stats = preloaded.stats
        self.artCache = preloaded.artCache
        self.matchedClips = preloaded.matchedClips
        self.loadedFolderName = preloaded.folderName
        self.audio.updateTracks(preloaded.tracks, matchedClips: preloaded.matchedClips, script: script)
        self.loadGeneration = 1
        self.isLoaded = true
        self.showCurtain = false
        if startAudioPump { startPump() }
    }

    func shutdown() {
        lock.lock()
        isShutDown = true
        lock.unlock()
        isPlaying = false
        audioTimer?.cancel()
        audioTimer = nil
        holdWork?.cancel()
        holdWork = nil
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        audio.shutdown()
    }

    static func preloadSilently(script: FlashbackScript) -> FlashbackPreloadedPayload {
        let stats = MediaLoader.loadListeningStats(trackCount: 8)
        let remoteArt = MediaLoader.fetchRemoteArtworks(for: stats)
        let clips = MediaLoader.loadMatchedSlideClips(for: stats)
        let fromHistory = MediaLoader.loadTracksFromHistory(
            stats: stats,
            artCache: remoteArt,
            matchedClips: clips,
            maxCount: 8
        )
        if !fromHistory.tracks.isEmpty {
            return FlashbackPreloadedPayload(
                tracks: fromHistory.tracks,
                extraCovers: fromHistory.extraCovers,
                stats: stats,
                artCache: remoteArt,
                matchedClips: clips,
                folderName: stats.sourceLabel
            )
        }
        let res = MediaLoader.loadTracks(from: nil, maxCount: 8)
        return FlashbackPreloadedPayload(
            tracks: res.tracks,
            extraCovers: res.extraCovers,
            stats: stats,
            artCache: remoteArt,
            matchedClips: clips,
            folderName: res.folder?.lastPathComponent ?? "Library"
        )
    }

    deinit {
        shutdown()
    }

    func loadLibrary(from folder: URL?, autoplay: Bool = false) {
        stopToStart()
        isLoaded = false; showCurtain = true
        loadMessage = "Decoding chorus hooks & fetching exact artwork…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let res = MediaLoader.loadTracks(from: folder, maxCount: 8)
            let stats = MediaLoader.loadListeningStats(trackCount: res.tracks.count)
            let remoteArt = MediaLoader.fetchRemoteArtworks(for: stats)
            let clips = MediaLoader.loadMatchedSlideClips(for: stats)
            DispatchQueue.main.async {
                self.tracks = res.tracks
                self.extraCovers = res.extraCovers
                self.stats = stats
                self.artCache = remoteArt
                self.matchedClips = clips
                self.loadedFolderName = res.folder?.lastPathComponent ?? "Built-In Demo"
                self.audio.updateTracks(res.tracks, matchedClips: clips, script: self.script)
                self.loadGeneration += 1
                self.isLoaded = true
                if let outPath = self.cliExportMP4Path {
                    let url = URL(fileURLWithPath: outPath)
                    self.exportMP4(to: url, exitWhenDone: true)
                } else if autoplay {
                    self.playFromStart()
                }
            }
        }
    }

    func image(forURL url: String, fallbackIndex: Int = 0) -> CGImage? {
        if !url.isEmpty, let img = artCache[url] { return img }
        if !tracks.isEmpty { return tracks[fallbackIndex % tracks.count].coverImage }
        return extraCovers.first
    }

    func playFromStart() {
        guard isLoaded else { return }
        audio.resetPlaybackState()
        audio.ensureStarted()
        showCurtain = false; isHoldPaused = false
        goToSlide(0, direction: 1.0, autoResume: true)
    }

    func desiredClip(for slideIdx: Int, ms: Double) -> (key: String, title: String)? {
        guard slideIdx > 0 && slideIdx < script.slides.count else { return nil }
        let id = script.slides[slideIdx].id
        let top = stats.topHistoryTracks
        func pick(_ vid: String, _ title: String) -> (String, String)? {
            guard !vid.isEmpty, matchedClips[vid] != nil else { return nil }
            return (vid, title)
        }
        switch id {
        case "minutes":
            return top.count > 1 ? pick(top[1].ytVideoId, top[1].name) : nil
        case "busiest":
            return pick(stats.busiestDayVideoId, stats.busiestDaySongTitle)
        case "clock":
            return top.count > 2 ? pick(top[2].ytVideoId, top[2].name) : nil
        case "artistReveal":
            return pick(stats.topArtistVideoId, stats.topArtistSongTitle)
        case "topArtists":
            return pick(stats.topArtistAltVideoId, stats.topArtistAltSongTitle)
                ?? pick(stats.topArtistVideoId, stats.topArtistSongTitle)
        case "songReveal":
            return top.first.flatMap { pick($0.ytVideoId, $0.name) }
        case "topSongs":
            return top.count > 3 ? pick(top[3].ytVideoId, top[3].name) : top.first.flatMap { pick($0.ytVideoId, $0.name) }
        case "months":
            let mos = Array(stats.months.prefix(4))
            guard !mos.isEmpty else { return nil }
            let baseAngle = (ms / 1000.0) * 1.05
            var bestIdx = 0, bestZ = -2.0
            for i in 0..<mos.count {
                let a = Double(i) * (2.0 * .pi / Double(mos.count)) - baseAngle
                let z = cos(a)
                if z > bestZ { bestZ = z; bestIdx = i }
            }
            let m = mos[bestIdx]
            return pick(m.ytVideoId, m.topTrack)
        case "discovery":
            return top.count > 4 ? pick(top[4].ytVideoId, top[4].name) : nil
        case "summary":
            return top.first.flatMap { pick($0.ytVideoId, $0.name) }
        default:
            return nil
        }
    }

    func goToSlide(_ index: Int, direction: Float = 1.0, autoResume: Bool = true) {
        let clamped = max(0, min(script.slides.count - 1, index))
        lock.lock()
        navDirection = direction
        slideIndex = clamped
        anchorSlideMs = 0; cachedSlideMs = 0
        anchorTime = CACurrentMediaTime()
        lock.unlock()
        if clamped == 0 { audio.resetPlaybackState() }
        if autoResume {
            audio.resume(); isPlaying = true
            let desired = desiredClip(for: clamped, ms: 0)?.key
            audio.update(slideIndex: clamped, slideElapsedMs: 0, slideDurationMs: script.slides[clamped].durationMs, desiredClipKey: desired, isPlaying: true)
        }
    }

    func togglePlayPause() {
        guard isLoaded else { return }
        if showCurtain { playFromStart(); return }
        if isPlaying {
            let now = currentSlideMs
            lock.lock(); cachedSlideMs = now; lock.unlock()
            isPlaying = false; audio.pause()
        } else {
            if slideIndex == script.slides.count - 1 && cachedSlideMs >= currentSlide.durationMs - 40 {
                playFromStart(); return
            }
            audio.resume()
            lock.lock(); anchorSlideMs = cachedSlideMs; anchorTime = CACurrentMediaTime(); lock.unlock()
            isPlaying = true
        }
    }

    func beginHoldCandidate() {
        guard !showCurtain else { return }
        didTriggerHold = false; holdWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.didTriggerHold = true
            if self.isPlaying {
                let now = self.currentSlideMs
                self.lock.lock(); self.cachedSlideMs = now; self.lock.unlock()
                self.isPlaying = false; self.isHoldPaused = true; self.audio.pause()
            }
        }
        holdWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    func endHoldCandidate() {
        holdWork?.cancel(); holdWork = nil
        if isHoldPaused {
            isHoldPaused = false; audio.resume()
            lock.lock(); anchorSlideMs = cachedSlideMs; anchorTime = CACurrentMediaTime(); lock.unlock()
            isPlaying = true
        }
    }

    func tapNav(dir: Int) {
        if didTriggerHold { didTriggerHold = false; return }
        let next = dir > 0 ? (slideIndex < script.slides.count - 1 ? slideIndex + 1 : 0) : (slideIndex > 0 ? slideIndex - 1 : 0)
        goToSlide(next, direction: dir > 0 ? 1.0 : -1.0, autoResume: true)
    }

    func stopToStart() {
        isPlaying = false; isHoldPaused = false; slideIndex = 0; navDirection = 1.0
        audio.resetPlaybackState()
        lock.lock(); cachedSlideMs = 0; anchorSlideMs = 0; lock.unlock()
    }

    func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false; panel.prompt = "Load Songs"
        if panel.runModal() == .OK, let url = panel.url { loadLibrary(from: url, autoplay: false) }
    }

    func export4KPoster() {
        exportStatus = "Saving…"
        let stats = self.stats
        let heroImg = image(forURL: stats.topArtists.first?.artworkURL ?? stats.topHistoryTracks.first?.artworkURL ?? "")
        let tracks = self.tracks
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let W = 2160, H = 3840
            guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }

            // Dark aged oxblood / velvet burgundy wine gradient (matches Slide 11 liquid glass!)
            let c1 = CGColor(red: 0.46, green: 0.08, blue: 0.11, alpha: 1)
            let c2 = CGColor(red: 0.20, green: 0.028, blue: 0.045, alpha: 1)
            let c3 = CGColor(red: 0.045, green: 0.008, blue: 0.014, alpha: 1)
            let bgGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [c3, c2, c1] as CFArray, locations: [0, 0.55, 1])!
            ctx.drawLinearGradient(bgGrad, start: CGPoint(x: W, y: 0), end: CGPoint(x: 0, y: H), options: [])

            // Aged liquid glass slab in 4K poster
            let glassRect = CGRect(x: 120, y: 180, width: W - 240, height: H - 360)
            let glassPath = CGPath(roundedRect: glassRect, cornerWidth: 112, cornerHeight: 112, transform: nil)
            ctx.addPath(glassPath); ctx.setFillColor(CGColor(red: 1.0, green: 0.96, blue: 0.92, alpha: 0.075)); ctx.fillPath()
            ctx.addPath(glassPath); ctx.setStrokeColor(CGColor(red: 0.95, green: 0.80, blue: 0.56, alpha: 0.42)); ctx.setLineWidth(5); ctx.strokePath()

            func drawText(_ s: String, x: CGFloat, topY: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
                let ns = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
                ns.draw(at: CGPoint(x: x, y: CGFloat(H) - topY - ns.size().height))
                NSGraphicsContext.restoreGraphicsState()
            }

            let white = NSColor.white, sub = NSColor.white.withAlphaComponent(0.72)
            let gold = NSColor(red: 0.96, green: 0.80, blue: 0.52, alpha: 1)

            if let img = heroImg {
                let rect = CGRect(x: 180, y: H - 280 - 520, width: 520, height: 520)
                ctx.saveGState(); ctx.addPath(CGPath(ellipseIn: rect, transform: nil)); ctx.clip()
                let k = max(rect.width / CGFloat(img.width), rect.height / CGFloat(img.height))
                let dw = CGFloat(img.width) * k, dh = CGFloat(img.height) * k
                ctx.draw(img, in: CGRect(x: rect.midX - dw / 2, y: rect.midY - dh / 2, width: dw, height: dh))
                ctx.restoreGState()
            }
            drawText("Replay", x: 780, topY: 360, size: 196, weight: .black, color: white)
            drawText("2026", x: 780, topY: 575, size: 196, weight: .black, color: gold)

            drawText("TOP ARTISTS", x: 180, topY: 1020, size: 54, weight: .bold, color: sub)
            for (i, a) in stats.topArtists.prefix(5).enumerated() {
                let y = CGFloat(1130 + i * 160)
                drawText("\(i + 1)", x: 180, topY: y, size: 84, weight: .black, color: gold)
                drawText(a.name, x: 290, topY: y + 6, size: 78, weight: .bold, color: white)
            }

            drawText("TOP SONGS", x: 180, topY: 2040, size: 54, weight: .bold, color: sub)
            let songList = stats.topHistoryTracks.isEmpty ? tracks.prefix(5).map(\.title) : stats.topHistoryTracks.prefix(5).map(\.name)
            for (i, t) in songList.enumerated() {
                let y = CGFloat(2150 + i * 160)
                drawText("\(i + 1)", x: 180, topY: y, size: 84, weight: .black, color: gold)
                drawText(String(t.prefix(28)), x: 290, topY: y + 6, size: 78, weight: .bold, color: white)
            }

            drawText("MINUTES", x: 180, topY: 3140, size: 52, weight: .bold, color: sub)
            drawText(stats.totalMinutes.formatted(), x: 180, topY: 3220, size: 168, weight: .black, color: white)
            let peakStr = stats.peakHour == 0 ? "12 AM" : (stats.peakHour < 12 ? "\(stats.peakHour) AM" : (stats.peakHour == 12 ? "12 PM" : "\(stats.peakHour - 12) PM"))
            drawText("PEAK HOUR", x: 1200, topY: 3140, size: 52, weight: .bold, color: sub)
            drawText(peakStr, x: 1200, topY: 3220, size: 168, weight: .black, color: gold)
            drawText("MOOZIAC  ·  \(stats.spanLabel)", x: 180, topY: 3560, size: 46, weight: .bold, color: sub)

            let outURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/Mooziac-Replay-4K.png")
            var ok = false
            if let cgImg = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, cgImg, nil); ok = CGImageDestinationFinalize(dest)
            }
            DispatchQueue.main.async {
                self?.exportStatus = ok ? "Saved 4K PNG!" : "Export failed"
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { self?.exportStatus = nil }
            }
        }
    }

    func exportMP4(to outputURL: URL? = nil, exitWhenDone: Bool = false) {
        guard isLoaded, !isExportingMP4 else { return }
        let dest = outputURL ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/Mooziac-Replay-2026.mp4")
        isExportingMP4 = true
        mp4ExportStatus = "Preparing…"
        Task { @MainActor in
            let ok = await MP4Exporter.exportMP4(controller: self, to: dest) { msg in
                Task { @MainActor in
                    self.mp4ExportStatus = msg
                    if exitWhenDone {
                        print("MP4_STATUS: \(msg)")
                        fflush(stdout)
                    }
                }
            }
            self.isExportingMP4 = false
            self.mp4ExportStatus = ok ? "Saved MP4!" : "MP4 failed"
            if exitWhenDone {
                print(ok ? "MP4_EXPORT_OK: \(dest.path)" : "MP4_EXPORT_FAILED: \(dest.path)")
                fflush(stdout)
                exit(ok ? 0 : 1)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { self.mp4ExportStatus = nil }
            }
        }
    }

    private func startPump() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "flashback.master.pump", qos: .userInteractive))
        t.schedule(deadline: .now(), repeating: .milliseconds(6), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stopped = self.isShutDown
            self.lock.unlock()
            guard !stopped, self.isPlaying else { return }
            let idx = self.slideIndex, dur = self.script.slides[idx].durationMs, ms = self.currentSlideMs
            let desired = self.desiredClip(for: idx, ms: ms)?.key
            self.audio.update(slideIndex: idx, slideElapsedMs: ms, slideDurationMs: dur, desiredClipKey: desired, isPlaying: true)
            if ms >= dur && idx < self.script.slides.count - 1 {
                DispatchQueue.main.async {
                    if self.isPlaying && self.slideIndex == idx { self.goToSlide(idx + 1, direction: 1.0, autoResume: true) }
                }
            } else if ms >= dur && idx == self.script.slides.count - 1 {
                DispatchQueue.main.async {
                    self.lock.lock(); self.cachedSlideMs = dur; self.lock.unlock()
                    self.isPlaying = false
                }
            }
        }
        t.resume()
        self.audioTimer = t
    }
}

// MARK: - Metal Stage Bridge

struct MetalStageView: NSViewRepresentable {
    @ObservedObject var controller: FlashbackController

    func makeCoordinator() -> MetalFlashbackRenderer {
        MetalFlashbackRenderer(
            device: MTLCreateSystemDefaultDevice()!,
            script: controller.script,
            audioTelemetry: controller.audio.telemetry,
            getState: { [weak controller] in
                guard let c = controller else { return (0, 0, false, true, 1.0) }
                return (c.slideIndex, c.currentSlideMs, c.isLoaded, c.showCurtain, c.navDirection)
            }
        )
    }

    func makeNSView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: context.coordinator.device)
        v.colorPixelFormat = .rgba16Float
        v.clearColor = MTLClearColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1.0)
        v.preferredFramesPerSecond = NSScreen.main?.maximumFramesPerSecond ?? 120
        v.isPaused = false; v.enableSetNeedsDisplay = false
        if let layer = v.layer as? CAMetalLayer {
            layer.wantsExtendedDynamicRangeContent = true
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedSRGB)
            layer.isOpaque = true
        }
        v.delegate = context.coordinator
        return v
    }

    func updateNSView(_ view: MTKView, context: Context) {
        if controller.isLoaded && !controller.tracks.isEmpty {
            context.coordinator.uploadMedia(tracks: controller.tracks, extraCovers: controller.extraCovers, generation: controller.loadGeneration)
            context.coordinator.uploadGraph(dayPlays: controller.stats.dayPlays, busiestRaw: controller.stats.busiestDayRaw, peakHour: controller.stats.peakHour)
        }
    }
}

// MARK: - Shared Curves & Motion Helpers (100% deterministic off slideMs!)

private func win(_ t: Double, _ start: Double, _ dur: Double) -> Double {
    max(0.0, min(1.0, (t - start) / max(1.0, dur)))
}
private func easeOutCubic(_ x: Double) -> Double { let y = 1.0 - x; return 1.0 - y * y * y }
private func easeOutQuart(_ x: Double) -> Double { let y = 1.0 - x; return 1.0 - y * y * y * y }
private func easeInOutCubic(_ x: Double) -> Double { x < 0.5 ? 4*x*x*x : 1 - pow(-2*x + 2, 3)/2 }
private func easeOutBack(_ x: Double, overshoot: Double = 1.70158) -> Double {
    let c3 = overshoot + 1.0, y = x - 1.0
    return 1.0 + c3 * y * y * y + overshoot * y * y
}
private func pseudo(_ n: Int) -> Double {
    let x = sin(Double(n) * 12.9898 + 78.233) * 43758.5453
    return x - floor(x)
}

private extension View {
    func bcEnter(t: Double, start: Double, dur: Double = 560, fromY: CGFloat = 34, fromX: CGFloat = 0, fromScale: Double = 1.0, fromRot: Double = 0) -> some View {
        let p = win(t, start, dur)
        let alpha = easeOutCubic(min(1.0, p * 1.6))
        let e = easeOutBack(p)
        return self
            .scaleEffect(CGFloat(fromScale + (1.0 - fromScale) * e))
            .rotationEffect(.degrees(fromRot * (1.0 - e)))
            .offset(x: fromX * CGFloat(1.0 - e), y: fromY * CGFloat(1.0 - e))
            .opacity(alpha)
    }

    func bcSlam(t: Double, start: Double, dur: Double = 480, from: Double = 2.35) -> some View {
        let p = win(t, start, dur)
        let alpha = easeOutCubic(min(1.0, p * 2.2))
        let e = easeOutBack(p, overshoot: 1.2)
        let after = t - start - dur
        var tx: CGFloat = 0, rot: Double = 0
        if after >= 0 && after <= 420 {
            let decay = exp(-after / 90.0)
            tx = CGFloat(sin(after / 14.0) * 12.0 * decay)
            rot = sin(after / 19.0) * 2.1 * decay
        }
        return self.scaleEffect(CGFloat(from + (1.0 - from) * e)).rotationEffect(.degrees(rot)).offset(x: tx).opacity(alpha)
    }

    func bcShake(t: Double, at: Double, amp: Double = 6.5) -> some View {
        let after = t - at
        var tx: CGFloat = 0, ty: CGFloat = 0
        if after >= 0 && after <= 420 {
            let decay = exp(-after / 110.0)
            tx = CGFloat(sin(after / 11.0) * amp * decay)
            ty = CGFloat(cos(after / 13.0) * (amp * 0.7) * decay)
        }
        return self.offset(x: tx, y: ty)
    }

    func bcBreathe(t: Double, start: Double, amount: Double = 0.024, periodMs: Double = 2600) -> some View {
        let after = t - start
        let ramp = after > 0 ? min(1.0, after / 600.0) : 0.0
        return self.scaleEffect(CGFloat(1.0 + amount * ramp * sin(2.0 * .pi * max(0, after) / periodMs)))
    }
}

private struct BCSetupWords: View {
    let text: String
    let t: Double
    var start: Double = 100
    var size: CGFloat = 28
    var color: Color = .white
    var stagger: Double = 55
    var center: Bool = false

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        VStack(alignment: center ? .center : .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { li, line in
                let words = line.split(separator: " ").map(String.init)
                HStack(spacing: size * 0.20) {
                    ForEach(Array(words.enumerated()), id: \.offset) { wi, word in
                        let idx = li * 5 + wi
                        Text(word)
                            .font(.system(size: size, weight: .black)).tracking(-0.6)
                            .foregroundColor(color).lineLimit(1).minimumScaleFactor(0.76)
                            .bcEnter(t: t, start: start + Double(idx) * stagger, fromY: 26, fromRot: idx % 2 == 0 ? 6 : -5)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct BCConfetti: View {
    let t: Double, at: Double, colors: [Color]
    var count: Int = 52, seed: Int = 7

    var body: some View {
        Canvas { ctx, size in
            let elapsed = (t - at) / 1000.0
            guard elapsed >= 0 && elapsed <= 1.65 && !colors.isEmpty else { return }
            let fade = 1.0 - pow(elapsed / 1.65, 2.0)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let reach = min(size.width, size.height) / 2
            for i in 0..<count {
                let h1 = pseudo(i*5 + seed*31), h2 = pseudo(i*5+1 + seed*31), h3 = pseudo(i*5+2 + seed*31)
                let h4 = pseudo(i*5+3 + seed*31), h5 = pseudo(i*5+4 + seed*31)
                let angle = h1 * 2.0 * .pi, speed = (0.45 + h2 * 0.78) * reach * 1.7
                let drag = 1.0 - exp(-elapsed * 3.1)
                let x = center.x + cos(angle) * speed * drag / 3.1
                let y = center.y + sin(angle) * speed * drag / 3.1 + reach * 0.9 * elapsed * elapsed * 0.5
                let side = 4.0 + h4 * 7.0
                let col = colors[min(colors.count - 1, Int(h5 * Double(colors.count)))].opacity(fade)
                ctx.drawLayer { layer in
                    layer.translateBy(x: x, y: y)
                    layer.rotate(by: .degrees(h3 * 360.0 + elapsed * 540.0))
                    if h5 > 0.5 { layer.fill(Path(CGRect(x: -side/2, y: -side/4, width: side, height: side/2)), with: .color(col)) }
                    else { layer.fill(Path(ellipseIn: CGRect(x: -side/2.6, y: -side/2.6, width: side/1.3, height: side/1.3)), with: .color(col)) }
                }
            }
        }.allowsHitTesting(false)
    }
}

// ── SLIDE 03: 3D Trading-Style Growth Graph (real daily listening series + peak beacon!) ──
private struct BCTradingGraph3D: View {
    let dayPlays: [String: Int]
    let busiestRaw: String
    let busiestPlays: Int
    let accent: Color
    let t: Double
    let reveal: Double

    var body: some View {
        let sorted = dayPlays.keys.sorted().map { ($0, dayPlays[$0] ?? 0) }
        let points = sorted.isEmpty ? [("2026-11-22", busiestPlays)] : sorted
        let maxVal = max(1, points.map(\.1).max() ?? 1)
        let peakIdx = points.firstIndex(where: { $0.0 == busiestRaw }) ?? (points.count - 1)
        let drawP = easeOutCubic(win(t, 260, 1250))
        let swayY = sin(t / 1400.0) * 6.5

        ZStack {
            Canvas { ctx, size in
                let padX: CGFloat = 10, padTop: CGFloat = 26, padBot: CGFloat = 24
                let w = size.width - padX * 2, h = size.height - padTop - padBot
                let baseY = padTop + h

                // Subtle 3D perspective trading grid lines
                for g in 0...4 {
                    let y = padTop + h * CGFloat(g) / 4.0
                    var line = Path()
                    line.move(to: CGPoint(x: padX, y: y))
                    line.addLine(to: CGPoint(x: padX + w, y: y))
                    ctx.stroke(line, with: .color(.white.opacity(g == 4 ? 0.25 : 0.09)), lineWidth: 1)
                }

                // Vertical trading volume/candle bars along timeline
                let visibleCount = max(1, Int(Double(points.count) * drawP))
                let stepX = w / CGFloat(max(1, points.count - 1))
                for i in 0..<visibleCount {
                    let v = CGFloat(points[i].1) / CGFloat(maxVal)
                    let x = padX + CGFloat(i) * stepX
                    let barH = max(4, v * h)
                    let isPeak = i == peakIdx
                    let barRect = CGRect(x: x - 1.4, y: baseY - barH, width: isPeak ? 4.2 : 2.6, height: barH)
                    let barCol: Color = isPeak ? .white : (v > 0.55 ? accent.opacity(0.75) : Color(red: 0.24, green: 0.90, blue: 0.62).opacity(0.45))
                    ctx.fill(Path(roundedRect: barRect, cornerRadius: 1.5), with: .color(barCol))
                }

                // Glowing continuous price/activity curve + vertical gradient fill ribbon
                var curve = Path(), area = Path()
                for i in 0..<visibleCount {
                    let v = CGFloat(points[i].1) / CGFloat(maxVal)
                    let x = padX + CGFloat(i) * stepX
                    let y = baseY - v * h
                    if i == 0 { curve.move(to: CGPoint(x: x, y: y)); area.move(to: CGPoint(x: x, y: baseY)); area.addLine(to: CGPoint(x: x, y: y)) }
                    else { curve.addLine(to: CGPoint(x: x, y: y)); area.addLine(to: CGPoint(x: x, y: y)) }
                }
                let lastIdx = visibleCount - 1
                let lastX = padX + CGFloat(lastIdx) * stepX
                let lastY = baseY - CGFloat(points[lastIdx].1) / CGFloat(maxVal) * h
                area.addLine(to: CGPoint(x: lastX, y: baseY)); area.closeSubpath()

                ctx.fill(area, with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.42), accent.opacity(0.02)]),
                    startPoint: CGPoint(x: 0, y: padTop), endPoint: CGPoint(x: 0, y: baseY)
                ))
                ctx.stroke(curve, with: .color(accent.opacity(0.35)), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                ctx.stroke(curve, with: .color(.white), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

                // Leading laser dot
                ctx.fill(Path(ellipseIn: CGRect(x: lastX - 6, y: lastY - 6, width: 12, height: 12)), with: .color(accent.opacity(0.45)))
                ctx.fill(Path(ellipseIn: CGRect(x: lastX - 3.2, y: lastY - 3.2, width: 6.4, height: 6.4)), with: .color(.white))

                // Peak laser beacon on November 22!
                if t >= reveal - 100 && peakIdx < visibleCount {
                    let px = padX + CGFloat(peakIdx) * stepX
                    let py = baseY - h
                    let beaconP = easeOutCubic(win(t, reveal - 100, 650))
                    var beam = Path(); beam.move(to: CGPoint(x: px, y: baseY)); beam.addLine(to: CGPoint(x: px, y: py))
                    ctx.stroke(beam, with: .color(.white.opacity(0.65 * beaconP)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    let ringR = CGFloat(6.0 + 18.0 * beaconP)
                    ctx.stroke(Path(ellipseIn: CGRect(x: px - ringR, y: py - ringR, width: ringR * 2, height: ringR * 2)),
                               with: .color(accent.opacity(1.0 - beaconP * 0.7)), lineWidth: 2)
                }
            }

            // Floating trading callout pill above peak!
            if t >= reveal {
                let normX = points.count > 1 ? CGFloat(peakIdx) / CGFloat(points.count - 1) : 0.5
                Text("▲ \(busiestPlays) · PEAK")
                    .font(.system(size: 10.5, weight: .black, design: .monospaced)).monospacedDigit()
                    .foregroundColor(.black)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(accent).clipShape(Capsule())
                    .shadow(color: accent.opacity(0.6), radius: 10)
                    .position(x: 34 + normX * 290, y: 12)
                    .bcEnter(t: t, start: reveal, fromY: 10, fromScale: 0.7)
            }
        }
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(colors: [Color.white.opacity(0.08), Color.black.opacity(0.28)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(accent.opacity(0.28), lineWidth: 1))
        )
        // True 3D perspective trading deck tilt!
        .rotation3DEffect(.degrees(22 - 4 * drawP), axis: (x: 1, y: 0, z: 0), perspective: 0.42)
        .rotation3DEffect(.degrees(swayY), axis: (x: 0, y: 1, z: 0), perspective: 0.42)
        .shadow(color: accent.opacity(0.22), radius: 28, y: 16)
    }
}

// ── SLIDE 04: 90s Interstellar Brass Analog Chronometer Clock! ──
private struct BCInterstellarClock: View {
    let hourlyPlays: [Int]
    let peakHour: Int
    let t: Double
    let reveal: Double

    var body: some View {
        let maxV = max(1, hourlyPlays.max() ?? 1)
        let sweepP = easeOutBack(win(t, 280, 1150), overshoot: 0.9)
        let targetHour12 = Double(peakHour % 12)
        let hourAngle = (targetHour12 / 12.0 * 360.0) * sweepP
        let minuteAngle = 360.0 * 2.0 * easeOutCubic(win(t, 200, 1150))
        // Crisp 1-second ticking mechanical second hand!
        let secondStep = floor(t / 1000.0)
        let secAngle = (secondStep * 6.0) + easeOutBack(min(1.0, (t.truncatingRemainder(dividingBy: 1000.0)) / 180.0), overshoot: 1.4) * 6.0

        let brass = Color(red: 0.91, green: 0.76, blue: 0.48)
        let darkDial = Color(red: 0.055, green: 0.06, blue: 0.085)

        ZStack {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let R = min(size.width, size.height) / 2 - 6

                // Machined 90s brass outer bezel
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: R*2, height: R*2)),
                         with: .linearGradient(Gradient(colors: [brass, Color(red: 0.46, green: 0.36, blue: 0.20), brass.opacity(0.85)]),
                                               startPoint: CGPoint(x: c.x - R, y: c.y - R), endPoint: CGPoint(x: c.x + R, y: c.y + R)))
                // Deep sunken matte dial
                let innerR = R - 9
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - innerR, y: c.y - innerR, width: innerR*2, height: innerR*2)),
                         with: .radialGradient(Gradient(colors: [Color(red: 0.14, green: 0.13, blue: 0.12), darkDial]),
                                               center: CGPoint(x: c.x, y: c.y - 24), startRadius: 8, endRadius: innerR))
                // Inner brass orbital ring (Interstellar Endurance aesthetic)
                let orbR = innerR * 0.62
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - orbR, y: c.y - orbR, width: orbR*2, height: orbR*2)),
                           with: .color(brass.opacity(0.28)), lineWidth: 1)

                // Subtle 24-hour activity ticks around inner orbit
                for h in 0..<24 {
                    let v = Double(hourlyPlays.indices.contains(h) ? hourlyPlays[h] : 0) / Double(maxV)
                    let a = Double(h) / 24.0 * 2.0 * .pi - .pi / 2.0
                    let r1 = orbR - 4, r2 = orbR + 4 + v * 12
                    var p = Path(); p.move(to: CGPoint(x: c.x + cos(a)*r1, y: c.y + sin(a)*r1))
                    p.addLine(to: CGPoint(x: c.x + cos(a)*r2, y: c.y + sin(a)*r2))
                    ctx.stroke(p, with: .color(h == peakHour ? brass : .white.opacity(0.20 + v * 0.32)),
                               style: StrokeStyle(lineWidth: h == peakHour ? 3.0 : 1.5, lineCap: .round))
                }

                // 60 crisp watchmaker minute ticks
                for m in 0..<60 {
                    let isHour = m % 5 == 0
                    let a = Double(m) / 60.0 * 2.0 * .pi - .pi / 2.0
                    let r1 = innerR - (isHour ? 16 : 9), r2 = innerR - 4
                    var p = Path(); p.move(to: CGPoint(x: c.x + cos(a)*r1, y: c.y + sin(a)*r1))
                    p.addLine(to: CGPoint(x: c.x + cos(a)*r2, y: c.y + sin(a)*r2))
                    ctx.stroke(p, with: .color(isHour ? brass : .white.opacity(0.45)),
                               style: StrokeStyle(lineWidth: isHour ? 2.6 : 1.0, lineCap: .round))
                }

                // Weighted mechanical Hour Hand
                ctx.drawLayer { layer in
                    layer.translateBy(x: c.x, y: c.y)
                    layer.rotate(by: .degrees(hourAngle))
                    var hand = Path(); hand.move(to: CGPoint(x: 0, y: 12)); hand.addLine(to: CGPoint(x: 0, y: -innerR * 0.50))
                    layer.stroke(hand, with: .color(.white), style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                    var lumi = Path(); lumi.move(to: CGPoint(x: 0, y: -12)); lumi.addLine(to: CGPoint(x: 0, y: -innerR * 0.44))
                    layer.stroke(lumi, with: .color(brass), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }

                // Weighted Minute Hand
                ctx.drawLayer { layer in
                    layer.translateBy(x: c.x, y: c.y)
                    layer.rotate(by: .degrees(minuteAngle))
                    var hand = Path(); hand.move(to: CGPoint(x: 0, y: 14)); hand.addLine(to: CGPoint(x: 0, y: -innerR * 0.72))
                    layer.stroke(hand, with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: 4.0, lineCap: .round))
                }

                // Crisp 90s amber ticking Second Hand
                ctx.drawLayer { layer in
                    layer.translateBy(x: c.x, y: c.y)
                    layer.rotate(by: .degrees(secAngle))
                    var sh = Path(); sh.move(to: CGPoint(x: 0, y: 20)); sh.addLine(to: CGPoint(x: 0, y: -innerR * 0.79))
                    layer.stroke(sh, with: .color(Color(red: 1.0, green: 0.48, blue: 0.28)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                }

                // Center brass jewel cap
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)), with: .color(brass))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)), with: .color(darkDial))

                // Subtle glass reflection glint
                var glint = Path()
                glint.addEllipse(in: CGRect(x: c.x - innerR * 0.75, y: c.y - innerR * 0.85, width: innerR * 1.15, height: innerR * 0.65))
                ctx.fill(glint, with: .color(.white.opacity(0.05)))
            }

            // Vintage 12 / 3 / 6 / 9 numerals
            Group {
                Text("12").offset(y: -86)
                Text("3").offset(x: 86)
                Text("6").offset(y: 86)
                Text("9").offset(x: -86)
            }
            .font(.system(size: 16, weight: .bold, design: .serif))
            .foregroundColor(brass.opacity(0.92))

            // Subtle engraved "1994 · 70MM" dial stamp
            Text("CHRONO · 70MM")
                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                .tracking(1.8).foregroundColor(brass.opacity(0.55))
                .offset(y: 38)
        }
        .frame(width: 268, height: 268)
        .rotation3DEffect(.degrees(sin(t / 1600.0) * 8.0), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
        .rotation3DEffect(.degrees(cos(t / 1900.0) * 5.0), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
        .shadow(color: brass.opacity(0.28), radius: 34)
    }
}

// ── SLIDE 07: 3D Cracking & Dropping CD Reveal (+ clean pop sound!) ──
private struct BCCDReveal: View {
    let cover: CGImage?
    let t: Double
    let popMs: Double // 1950ms (matches AudioEngine pop trigger!)

    var body: some View {
        // Phase 1 (0 -> 1250): CD drops down tumbling in 3D, lands & spins!
        let dropP = easeOutBack(win(t, 150, 900), overshoot: 0.8)
        let cdY = CGFloat(-220.0 * (1.0 - dropP))
        let cdSpin = (t < popMs) ? (t * 0.42) : (popMs * 0.42)
        let tumbleX = (1.0 - win(t, 150, 900)) * 55.0

        // Phase 2 (1250 -> popMs): Fracture cracks spread across the jewel case!
        let crackP = win(t, 1280, popMs - 1280)
        // Phase 3 (popMs+): POP! Shards fly outward in 3D, crisp real cover emerges!
        let popElapsed = max(0, (t - popMs) / 1000.0)
        let isPopped = t >= popMs
        let revealP = easeOutBack(win(t, popMs, 520), overshoot: 1.25)

        ZStack {
            // Spinning falling CD disc (with real #1 cover printed on label + rainbow sheen!)
            if popElapsed < 0.55 {
                ZStack {
                    // Iridescent holographic CD base
                    Circle()
                        .fill(AngularGradient(
                            colors: [
                                Color(red: 0.78, green: 0.86, blue: 0.96),
                                Color(red: 0.98, green: 0.74, blue: 0.88),
                                Color(red: 0.65, green: 0.96, blue: 0.88),
                                Color(red: 0.98, green: 0.90, blue: 0.62),
                                Color(red: 0.78, green: 0.86, blue: 0.96)
                            ],
                            center: .center
                        ))
                        .frame(width: 218, height: 218)

                    if let cover {
                        Image(nsImage: NSImage(cgImage: cover, size: NSSize(width: 218, height: 218)))
                            .resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 204, height: 204).clipShape(Circle())
                            .opacity(0.86)
                    }

                    // Specular CD rainbow ring overlay
                    Circle()
                        .stroke(AngularGradient(colors: [.white.opacity(0.7), .clear, .cyan.opacity(0.55), .pink.opacity(0.5), .white.opacity(0.7)], center: .center), lineWidth: 16)
                        .frame(width: 170, height: 170)
                        .blendMode(.screen)

                    // Center spindle ring & hole
                    Circle().fill(Color.white.opacity(0.35)).frame(width: 58, height: 58)
                    Circle().fill(Color.black.opacity(0.88)).frame(width: 28, height: 28)
                        .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: 2))

                    // Jagged jewel-case fracture cracks!
                    if crackP > 0.01 {
                        Canvas { ctx, size in
                            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
                            let rays: [[CGPoint]] = [
                                [mid, CGPoint(x: mid.x + 34, y: mid.y - 26), CGPoint(x: mid.x + 88, y: mid.y - 72)],
                                [mid, CGPoint(x: mid.x - 42, y: mid.y - 14), CGPoint(x: mid.x - 98, y: mid.y - 52)],
                                [mid, CGPoint(x: mid.x + 28, y: mid.y + 44), CGPoint(x: mid.x + 76, y: mid.y + 92)],
                                [mid, CGPoint(x: mid.x - 24, y: mid.y + 52), CGPoint(x: mid.x - 80, y: mid.y + 88)],
                                [mid, CGPoint(x: mid.x + 6, y: mid.y - 60), CGPoint(x: mid.x - 16, y: mid.y - 108)]
                            ]
                            for ray in rays {
                                var p = Path(); p.move(to: ray[0])
                                p.addLine(to: CGPoint(x: ray[0].x + (ray[1].x - ray[0].x) * crackP,
                                                      y: ray[0].y + (ray[1].y - ray[0].y) * crackP))
                                if crackP > 0.45 {
                                    let k = (crackP - 0.45) / 0.55
                                    p.addLine(to: CGPoint(x: ray[1].x + (ray[2].x - ray[1].x) * k,
                                                          y: ray[1].y + (ray[2].y - ray[1].y) * k))
                                }
                                ctx.stroke(p, with: .color(.white.opacity(0.95)), lineWidth: 2.2)
                            }
                        }
                        .frame(width: 224, height: 224)
                    }
                }
                .rotationEffect(.degrees(cdSpin))
                .rotation3DEffect(.degrees(tumbleX), axis: (x: 1, y: 0.4, z: 0), perspective: 0.45)
                .offset(y: cdY + CGFloat(popElapsed * popElapsed * 420.0))
                .scaleEffect(CGFloat(1.0 + popElapsed * 0.25))
                .opacity(isPopped ? max(0, 1.0 - popElapsed / 0.35) : 1.0)
                .bcShake(t: t, at: 1280, amp: 5.5)
            }

            // Full razor-sharp #1 album cover bursting open after the crack & pop!
            if isPopped, let cover {
                Image(nsImage: NSImage(cgImage: cover, size: NSSize(width: 230, height: 230)))
                    .resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 224, height: 224)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.65), radius: 30)
                    .scaleEffect(CGFloat(0.42 + 0.58 * revealP))
                    .rotation3DEffect(.degrees((1.0 - min(1.0, popElapsed / 0.48)) * -28.0), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
                    .bcBreathe(t: t, start: popMs + 600)
            }

            // Flying 3D glass/prism CD shards on POP!
            if isPopped && popElapsed < 1.25 {
                let fade = 1.0 - pow(popElapsed / 1.25, 1.7)
                ForEach(0..<16, id: \.self) { i in
                    let ang = pseudo(i * 7 + 13) * 2.0 * .pi
                    let spd = 110.0 + pseudo(i * 7 + 17) * 185.0
                    let dx = cos(ang) * spd * popElapsed
                    let dy = sin(ang) * spd * popElapsed + 210.0 * popElapsed * popElapsed
                    let sz = CGFloat(10.0 + pseudo(i * 7 + 19) * 16.0)
                    let spin = (pseudo(i * 7 + 23) * 2.0 - 1.0) * 620.0 * popElapsed
                    ShardTriangle()
                        .fill(i % 2 == 0 ? Color.white.opacity(0.88) : Color(red: 0.98, green: 0.72, blue: 0.88).opacity(0.85))
                        .frame(width: sz, height: sz * 1.2)
                        .rotation3DEffect(.degrees(spin), axis: (x: pseudo(i * 3), y: 1, z: pseudo(i * 5)))
                        .offset(x: CGFloat(dx), y: CGFloat(dy))
                        .opacity(fade)
                }
            }
        }
        .frame(height: 270)
    }
}

private struct ShardTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY * 0.82))
        p.closeSubpath()
        return p
    }
}

// ── SLIDE 09: Motion.dev-Style 3D Spiral Helix of Monthly Chapters! ──
private struct BCMonthsSpiral3D: View {
    let months: [MonthChapter]
    let imageProvider: (String, Int) -> CGImage?
    let accent: Color
    let t: Double

    var body: some View {
        let count = months.count
        let progress = t / 1000.0
        // Smooth corkscrew rotation around Y axis bringing each month cleanly to front!
        let baseAngle = progress * 1.05

        let cards: [(idx: Int, z: Double, x: CGFloat, y: CGFloat, scale: CGFloat, rotY: Double, opacity: Double)] =
            (0..<count).map { i in
                let a = Double(i) * (2.0 * .pi / max(1.0, Double(count))) - baseAngle
                let z = cos(a)            // -1 back .. +1 front
                let x = sin(a) * 116.0    // horizontal orbit radius
                let y = Double(i - (count - 1) / 2) * 28.0 + sin(a + 0.6) * 34.0
                let sc = 0.64 + 0.42 * ((z + 1.0) * 0.5)
                let op = 0.34 + 0.66 * ((z + 1.0) * 0.5)
                let rotY = -sin(a) * 42.0
                return (i, z, CGFloat(x), CGFloat(y), CGFloat(sc), rotY, op)
            }.sorted { $0.z < $1.z } // back-to-front painter's order!

        ZStack {
            // Subtle glowing spiral axis rail
            Capsule()
                .fill(LinearGradient(colors: [.clear, accent.opacity(0.30), .clear], startPoint: .top, endPoint: .bottom))
                .frame(width: 2, height: 320)

            ForEach(cards, id: \.idx) { item in
                let m = months[item.idx]
                VStack(alignment: .leading, spacing: 6) {
                    Text(m.label.uppercased())
                        .font(.system(size: 21, weight: .black)).foregroundColor(accent)
                    if let img = imageProvider(m.artworkURL, item.idx) {
                        Image(nsImage: NSImage(cgImage: img, size: NSSize(width: 146, height: 146)))
                            .resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 142, height: 142)
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                    }
                    Text(m.topTrack)
                        .font(.system(size: 13, weight: .bold)).foregroundColor(.white).lineLimit(1)
                    Text("\(m.plays.formatted()) plays")
                        .font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundColor(.white.opacity(0.72))
                }
                .padding(10)
                .background(Color.black.opacity(0.55))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(item.z > 0.65 ? accent.opacity(0.75) : Color.white.opacity(0.18), lineWidth: 1.2))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.6), radius: 18)
                .scaleEffect(item.scale)
                .rotation3DEffect(.degrees(item.rotY), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                .offset(x: item.x, y: item.y)
                .opacity(item.opacity * easeOutCubic(win(t, 120, 520)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 360)
    }
}

// ── SLIDE 10 (2nd-to-last!): Gamble / Crash Game Multiplier Curve Background! ──
private struct BCCrashBG: View {
    let targetMult: Double
    let t: Double
    let crashMs: Double // 3500ms

    var body: some View {
        let runP = min(1.0, max(0.0, (t - 200) / max(1.0, crashMs - 200)))
        let crashed = t >= crashMs
        let curveP = pow(runP, 1.85)
        let currentMult = 1.0 + (targetMult - 1.0) * curveP
        let glowCol: Color = crashed ? Color(red: 1.0, green: 0.30, blue: 0.44)
            : (curveP > 0.62 ? Color(red: 1.0, green: 0.72, blue: 0.24) : Color(red: 0.24, green: 0.94, blue: 0.64))

        ZStack {
            Canvas { ctx, size in
                let w = size.width, h = size.height
                // Subtle crash-game dark grid lines
                for i in 1..<6 {
                    let y = h * CGFloat(i) / 6.0
                    var gl = Path(); gl.move(to: CGPoint(x: 0, y: y)); gl.addLine(to: CGPoint(x: w, y: y))
                    ctx.stroke(gl, with: .color(.white.opacity(0.06)), lineWidth: 1)
                }
                for i in 1..<5 {
                    let x = w * CGFloat(i) / 5.0
                    var gl = Path(); gl.move(to: CGPoint(x: x, y: 0)); gl.addLine(to: CGPoint(x: x, y: h))
                    ctx.stroke(gl, with: .color(.white.opacity(0.05)), lineWidth: 1)
                }

                // Exponential soaring Crash multiplier curve!
                var path = Path(), fill = Path()
                let steps = 96
                let startY = h * 0.86, endX = w * (0.08 + 0.80 * CGFloat(runP))
                for s in 0...steps {
                    let u = Double(s) / Double(steps) * runP
                    let x = w * (0.08 + 0.80 * CGFloat(u))
                    let y = startY - h * 0.66 * CGFloat(pow(u, 2.15))
                    if s == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                        fill.move(to: CGPoint(x: x, y: h))
                        fill.addLine(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                        fill.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                let headY = startY - h * 0.66 * CGFloat(pow(runP, 2.15))
                fill.addLine(to: CGPoint(x: endX, y: h)); fill.closeSubpath()

                ctx.fill(fill, with: .linearGradient(Gradient(colors: [glowCol.opacity(0.28), .clear]),
                                                     startPoint: CGPoint(x: 0, y: headY), endPoint: CGPoint(x: 0, y: h)))
                ctx.stroke(path, with: .color(glowCol.opacity(0.45)), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                ctx.stroke(path, with: .color(glowCol), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))

                // Glowing rocket head beacon
                let pulseR: CGFloat = crashed ? CGFloat(24.0 + (t - crashMs) * 0.08) : 11.0
                ctx.fill(Path(ellipseIn: CGRect(x: endX - pulseR, y: headY - pulseR, width: pulseR*2, height: pulseR*2)),
                         with: .color(glowCol.opacity(crashed ? max(0, 0.55 - (t - crashMs) / 500.0) : 0.40)))
                ctx.fill(Path(ellipseIn: CGRect(x: endX - 4.5, y: headY - 4.5, width: 9, height: 9)),
                         with: .color(.white))
            }

            // Live giant faded multiplier badge in background upper-right!
            VStack(alignment: .trailing, spacing: 2) {
                Text(String(format: "%.2f×", currentMult))
                    .font(.system(size: 56, weight: .black, design: .monospaced)).monospacedDigit()
                    .foregroundColor(glowCol.opacity(crashed ? 0.55 : 0.36))
                if crashed {
                    Text("LOCKED")
                        .font(.system(size: 11, weight: .black, design: .monospaced)).tracking(2.4)
                        .foregroundColor(glowCol.opacity(0.85))
                }
            }
            .padding(.trailing, 20).padding(.top, 92)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .bcShake(t: t, at: crashMs, amp: 8.0)

            // Brief subtle crash red-gold flash right on lock!
            if crashed && t < crashMs + 340 {
                glowCol.opacity(0.22 * (1.0 - (t - crashMs) / 340.0)).ignoresSafeArea()
            }
        }
        .allowsHitTesting(false)
    }
}

// ── SLIDE 11: Motion.dev-Style 3D Piñata Burst Effect! ──
private struct BCPinata3D: View {
    let t: Double
    let burstMs: Double // 1050ms (matches pop sound!)
    let miniCovers: [CGImage]

    var body: some View {
        let isBurst = t >= burstMs
        let elapsed = max(0, (t - burstMs) / 1000.0)
        let swing = sin(t / 135.0) * (12.0 + win(t, 0, burstMs) * 18.0)
        let swell = 1.0 + pow(win(t, 0, burstMs), 2.0) * 0.28

        ZStack {
            // Pre-burst swinging 3D metallic gift diamond piñata!
            if !isBurst {
                VStack(spacing: 0) {
                    Rectangle().fill(Color.white.opacity(0.45)).frame(width: 2, height: 110)
                    ZStack {
                        RoundedRectangle(cornerRadius: 24)
                            .fill(LinearGradient(colors: [
                                Color(red: 0.99, green: 0.82, blue: 0.48),
                                Color(red: 0.96, green: 0.46, blue: 0.62),
                                Color(red: 0.42, green: 0.72, blue: 0.98)
                            ], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 118, height: 118)
                            .rotationEffect(.degrees(45))
                            .shadow(color: Color(red: 0.98, green: 0.76, blue: 0.44).opacity(0.6), radius: 28)
                        Text("’26")
                            .font(.system(size: 38, weight: .black)).foregroundColor(.white)
                    }
                    .scaleEffect(CGFloat(swell))
                    .rotation3DEffect(.degrees(t * 0.22), axis: (x: 0.2, y: 1, z: 0), perspective: 0.45)
                }
                .rotationEffect(.degrees(swing), anchor: .top)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 90)
            }

            // 3D Piñata Explosion: 38 metallic ribbons/gems + 6 tumbling mini album-art cards!
            if isBurst && elapsed < 2.2 {
                let fade = 1.0 - pow(elapsed / 2.2, 1.8)
                let colors: [Color] = [
                    Color(red: 0.99, green: 0.82, blue: 0.46),
                    Color(red: 0.98, green: 0.45, blue: 0.64),
                    Color(red: 0.48, green: 0.82, blue: 1.0),
                    Color(red: 0.44, green: 0.96, blue: 0.76),
                    .white
                ]
                ForEach(0..<38, id: \.self) { i in
                    let ang = pseudo(i * 11 + 5) * 2.0 * .pi
                    let spd = 120.0 + pseudo(i * 11 + 7) * 280.0
                    let drag = 1.0 - exp(-elapsed * 2.2)
                    let x = cos(ang) * spd * drag * 0.95
                    let y = sin(ang) * spd * drag * 0.75 + 260.0 * elapsed * elapsed - 110.0 * elapsed
                    let col = colors[i % colors.count]
                    let spinX = (pseudo(i * 3 + 1) * 2 - 1) * 720 * elapsed
                    let spinY = (pseudo(i * 3 + 2) * 2 - 1) * 680 * elapsed
                    RoundedRectangle(cornerRadius: i % 3 == 0 ? 6 : 2)
                        .fill(col)
                        .frame(width: i % 2 == 0 ? 16 : 9, height: i % 2 == 0 ? 7 : 22)
                        .rotation3DEffect(.degrees(spinX), axis: (x: 1, y: 0.3, z: 0))
                        .rotation3DEffect(.degrees(spinY), axis: (x: 0, y: 1, z: 0.4))
                        .offset(x: CGFloat(x), y: CGFloat(y) - 90)
                        .opacity(fade)
                }

                // Mini tumbling album covers bursting out of the piñata!
                ForEach(0..<min(6, miniCovers.count), id: \.self) { i in
                    let ang = Double(i) * (2.0 * .pi / 6.0) + 0.35
                    let spd = 190.0 + Double(i % 2) * 70.0
                    let drag = 1.0 - exp(-elapsed * 2.0)
                    let x = cos(ang) * spd * drag
                    let y = sin(ang) * spd * drag * 0.72 + 210.0 * elapsed * elapsed - 140.0 * elapsed
                    Image(nsImage: NSImage(cgImage: miniCovers[i], size: NSSize(width: 44, height: 44)))
                        .resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(.white.opacity(0.6), lineWidth: 1))
                        .rotation3DEffect(.degrees(elapsed * (i % 2 == 0 ? 340 : -340)), axis: (x: 0.4, y: 1, z: 0.3))
                        .offset(x: CGFloat(x), y: CGFloat(y) - 80)
                        .opacity(fade)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Main Root View

struct FlashbackRootView: View {
    @ObservedObject var controller: FlashbackController

    private let stageSize = CGSize(width: 405, height: 720)

    private func accentFor(_ slideIdx: Int) -> Color {
        let hexes = ["#E8C488","#62D0FF","#F6B254","#E8C488","#F5BC5E","#73C2FF","#FF7AA2","#FF9EB5","#F2BE68","#3EF2A8","#F6C778"]
        let c = colorFromHex(hexes[min(max(0, slideIdx), hexes.count - 1)])
        return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
    }

    var body: some View {
        if controller.isCLIExport {
            Text(controller.mp4ExportStatus ?? "Exporting MP4…")
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.white)
                .frame(width: 240, height: 60)
                .background(Color.black)
        } else {
            ZStack {
                MetalStageView(controller: controller).ignoresSafeArea()
                if controller.showCurtain {
                    startCurtain.transition(.opacity)
                } else {
                    TimelineView(.animation) { _ in
                        reelHUD(slideIdx: controller.slideIndex, ms: controller.currentSlideMs, forExport: false)
                    }
                }
            }
            .frame(width: stageSize.width, height: stageSize.height)
            .background(Color(red: 0.02, green: 0.03, blue: 0.055))
            .onAppear { installKeyMonitor() }
            .onDisappear { removeKeyMonitor() }
            .animation(.easeInOut(duration: 0.25), value: controller.showCurtain)
        }
    }

    func exportOverlay(slideIdx: Int, ms: Double) -> some View {
        reelHUD(slideIdx: slideIdx, ms: ms, forExport: true)
            .frame(width: stageSize.width, height: stageSize.height)
    }

    private var startCurtain: some View {
        ZStack {
            Color.black.opacity(0.32)
            VStack(spacing: 18) {
                VStack(spacing: 5) {
                    Text("MOOZIAC · 120HZ HDR")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .tracking(2.4).foregroundColor(Color(red: 0.91, green: 0.77, blue: 0.53))
                    Text("Replay ’26")
                        .font(.system(size: 46, weight: .black)).tracking(-1.8).foregroundColor(.white)
                    Text("Marvel 3D tunnel · 3D trading graph · Interstellar clock\nCracking 3D CD · 3D spiral · Crash BG · 3D piñata")
                        .font(.system(size: 11.8)).foregroundColor(.white.opacity(0.76)).multilineTextAlignment(.center)
                }
                if controller.isLoaded {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 2), spacing: 7) {
                        ForEach(controller.tracks.prefix(8)) { t in
                            HStack(spacing: 7) {
                                coverThumb(t.coverImage, size: 32, radius: 6)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(t.id == 0 ? "#1 · \(t.title)" : t.title)
                                        .font(.system(size: 10, weight: t.id == 0 ? .bold : .medium))
                                        .foregroundColor(t.id == 0 ? Color(red: 0.91, green: 0.77, blue: 0.53) : .white).lineLimit(1)
                                    Text(formatClock(t.hookStartSec) + " hook")
                                        .font(.system(size: 8.5, design: .monospaced)).monospacedDigit().foregroundColor(.white.opacity(0.48))
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(5).background(Color.white.opacity(t.id == 0 ? 0.14 : 0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }.frame(maxWidth: 364)

                    HStack(spacing: 10) {
                        Button(action: { controller.playFromStart() }) {
                            HStack(spacing: 7) {
                                Image(systemName: "play.fill").font(.system(size: 12))
                                Text("Play Replay ’26").font(.system(size: 13, weight: .bold))
                            }
                            .foregroundColor(.black).padding(.horizontal, 26).padding(.vertical, 12)
                            .background(.white).clipShape(Capsule())
                        }.buttonStyle(.plain)
                        Button(action: { controller.pickFolder() }) {
                            Label("Folder…", systemImage: "folder").font(.system(size: 11.5, weight: .semibold)).foregroundColor(.white)
                                .padding(.horizontal, 13).padding(.vertical, 11)
                                .background(Color.white.opacity(0.14)).clipShape(Capsule())
                        }.buttonStyle(.plain)
                    }
                    Text("\(controller.loadedFolderName) · \(controller.stats.totalPlays.formatted()) plays · \(controller.artCache.count) covers · \(controller.matchedClips.count) matched songs")
                        .font(.system(size: 8.8, design: .monospaced)).monospacedDigit().foregroundColor(.white.opacity(0.54))
                } else {
                    HStack(spacing: 9) {
                        ProgressView().scaleEffect(0.7).tint(.white)
                        Text(controller.loadMessage).font(.system(size: 11.5)).foregroundColor(.white.opacity(0.8))
                    }
                }
            }.padding(22)
        }
    }

    @ViewBuilder
    private func reelHUD(slideIdx: Int, ms: Double, forExport: Bool) -> some View {
        let spec = controller.script.slides[slideIdx]
        let accent = accentFor(slideIdx)
        let confetti = [accent, .white, accent.opacity(0.75), Color(red: 0.96, green: 0.85, blue: 0.62)]
        let inSilence = slideIdx == 0 && controller.script.isSilenceGap(atMs: ms)

        let cutP = easeOutCubic(win(ms, 0, 420))
        let dir = forExport ? 1.0 : Double(controller.navDirection)
        let cutScale: CGFloat = (slideIdx == 0 || slideIdx % 3 != 0) ? 1.0 : CGFloat(0.86 + 0.14 * cutP)
        let cutX: CGFloat = (slideIdx == 0 || slideIdx % 3 != 2) ? 0.0 : CGFloat(dir * 120.0 * (1.0 - cutP))
        let cutY: CGFloat = (slideIdx == 0 || slideIdx % 3 != 1) ? 0.0 : CGFloat(dir * 90.0 * (1.0 - cutP))
        let cutAlpha: Double = slideIdx == 0 ? 1.0 : cutP

        ZStack {
            if !forExport {
                HStack(spacing: 0) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { controller.tapNav(dir: -1) }
                    Color.clear.contentShape(Rectangle()).onTapGesture { controller.tapNav(dir: 1) }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in if !controller.isHoldPaused { controller.beginHoldCandidate() } }
                        .onEnded { _ in controller.endHoldCandidate() }
                )
            }

            if !inSilence {
                VStack(spacing: 11) {
                    HStack(spacing: 3.5) {
                        ForEach(Array(controller.script.slides.enumerated()), id: \.offset) { i, s in
                            let fill: CGFloat = i < slideIdx ? 1 : (i == slideIdx ? CGFloat(min(1, ms / max(1, s.durationMs))) : 0)
                            Capsule().fill(Color.white.opacity(0.26)).frame(height: 2.4)
                                .overlay(alignment: .leading) {
                                    GeometryReader { g in Capsule().fill(Color.white).frame(width: g.size.width * fill) }
                                }
                        }
                    }
                    HStack {
                        Text("Replay 26").font(.system(size: 14.5, weight: .bold)).foregroundColor(.white)
                        Spacer()
                        HStack(spacing: 5) {
                            Circle().fill(accent).frame(width: 7, height: 7)
                            Text("Mooziac").font(.system(size: 14.5, weight: .bold)).foregroundColor(.white.opacity(0.92))
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 14)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)

                if !forExport && controller.isHoldPaused {
                    Text("PAUSED").font(.system(size: 10, weight: .black, design: .monospaced)).tracking(2.0)
                        .foregroundColor(.black).padding(.horizontal, 12).padding(.vertical, 5)
                        .background(.white).clipShape(Capsule())
                        .padding(.top, 60).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false)
                }

                Group {
                    switch spec.id {
                    case "tunnel":       slideTunnel(ms: ms)
                    case "minutes":      slideMinutes(t: ms, accent: accent, confetti: confetti)
                    case "busiest":      slideBusiest(t: ms, accent: accent)
                    case "clock":        slideClock(t: ms, accent: accent)
                    case "artistReveal": slideArtistReveal(t: ms, accent: accent, confetti: confetti)
                    case "topArtists":   slideTopArtists(t: ms, accent: accent)
                    case "songReveal":   slideSongReveal(t: ms, accent: accent)
                    case "topSongs":     slideTopSongs(t: ms, accent: accent)
                    case "months":       slideMonths(t: ms, accent: accent)
                    case "discovery":    slideDiscovery(t: ms, accent: accent)
                    default:             slideSummary(t: ms, accent: accent, forExport: forExport)
                    }
                }
                .scaleEffect(cutScale).offset(x: cutX, y: cutY).opacity(cutAlpha)
                .allowsHitTesting(!forExport && spec.id == "summary")

                // Subtle matched now-playing chip showing the exact song playing on Slides 2–11!
                if slideIdx > 0, let np = controller.desiredClip(for: slideIdx, ms: ms)?.title {
                    HStack(spacing: 5) {
                        Image(systemName: "music.note").font(.system(size: 8.5, weight: .bold))
                        Text(np).lineLimit(1)
                    }
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.88))
                    .padding(.horizontal, 11).padding(.vertical, 4)
                    .background(Color.black.opacity(0.45))
                    .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.8))
                    .clipShape(Capsule())
                    .padding(.bottom, 10)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    // ── 01: PERFECTED MARVEL 3D TUNNEL (matches bundle FLAC track's own cover/title/artist!) ──
    @ViewBuilder
    private func slideTunnel(ms: Double) -> some View {
        let tDur = controller.script.meta.tunnelDurationMs
        let lockMs = controller.script.meta.heroLockTimeMs
        if ms < tDur {
            let p = min(1, ms / tDur), sec = Int(p * 3600)
            let code = String(format: "2026:%02d:%02d:%02d", (sec / 60) % 60, sec % 60, Int(p * 24) % 24)
            HStack { Text(code).monospacedDigit(); Spacer(); Text("70MM · HOLD TO PAUSE") }
                .font(.system(size: 9.5, design: .monospaced)).tracking(1.6)
                .foregroundColor(Color(red: 0.91, green: 0.77, blue: 0.53).opacity(0.68))
                .padding(.horizontal, 22).padding(.bottom, 26).frame(maxHeight: .infinity, alignment: .bottom)
        } else if ms >= lockMs, let hero = controller.tracks.first {
            let dt = ms - lockMs
            VStack(spacing: 5) {
                Text("NOW PLAYING · FEATURED")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced)).tracking(1.8)
                    .foregroundColor(Color(red: 0.91, green: 0.77, blue: 0.53))
                    .bcEnter(t: dt, start: 60, fromY: 16)
                Text(hero.title)
                    .font(.system(size: 27, weight: .black)).tracking(-0.7).foregroundColor(.white)
                    .lineLimit(2).minimumScaleFactor(0.76).bcEnter(t: dt, start: 140, fromY: 22)
                Text(MediaLoader.shortArtistLabel(hero.artist, maxChars: 34))
                    .font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.70))
                    .lineLimit(1).minimumScaleFactor(0.8).bcEnter(t: dt, start: 220, fromY: 18)
            }
            .multilineTextAlignment(.center).padding(.horizontal, 28)
            .padding(.top, stageSize.height * 0.625).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // ── 02: MINUTES ──
    private func slideMinutes(t: Double, accent: Color, confetti: [Color]) -> some View {
        let s = controller.stats
        let reveal = 750.0, countFor = 1750.0, landed = reveal + countFor
        let cp = easeOutCubic(win(t, reveal, countFor))
        let punch = t >= landed && t <= landed + 360 ? 1.0 + 0.12 * sin(win(t, landed, 360) * .pi) : 1.0
        return bcPad {
            BCSetupWords(text: "This year you\npressed play for", t: t)
            Spacer()
            ZStack(alignment: .leading) {
                BCConfetti(t: t, at: landed, colors: confetti, count: 52, seed: 3).frame(height: 260)
                VStack(alignment: .leading, spacing: -2) {
                    Text(Int(Double(s.totalMinutes) * cp).formatted())
                        .font(.system(size: 86, weight: .black)).monospacedDigit()
                        .tracking(-3.8).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.68)
                        .scaleEffect(CGFloat(punch), anchor: .leading)
                        .bcEnter(t: t, start: reveal, dur: 320, fromY: 0, fromScale: 0.62)
                    Text("minutes").font(.system(size: 40, weight: .black)).tracking(-1.4).foregroundColor(accent)
                        .bcEnter(t: t, start: reveal + 240, fromY: 28)
                }.bcShake(t: t, at: landed)
            }
            Spacer()
            BCSetupWords(text: String(format: "That’s %.1f days of sound\nacross %d active days.", Double(s.totalMinutes) / 1440.0, s.activeDays),
                         t: t, start: landed + 220, size: 22, color: .white.opacity(0.88), stagger: 48)
        }
    }

    // ── 03: FULL-BLEED 120FPS CINEMATIC METAL FLYING GRAPH (zero box — pure floating cinema HUD!) ──
    private func slideBusiest(t: Double, accent: Color) -> some View {
        let s = controller.stats
        let sorted = s.dayPlays.keys.sorted().map { ($0, s.dayPlays[$0] ?? 0) }
        let rawDraw = max(0.0, min(1.0, (t - 140.0) / 2450.0))
        let easedDraw = rawDraw * rawDraw * (3.0 - 2.0 * rawDraw)
        let idxFloat = easedDraw * Double(max(0, sorted.count - 1))
        let liveIdx = sorted.isEmpty ? 0 : min(sorted.count - 1, max(0, Int(idxFloat.rounded())))
        let liveDateRaw = sorted.isEmpty ? s.busiestDayRaw : sorted[liveIdx].0
        let livePlays = sorted.isEmpty ? s.busiestDayPlays : sorted[liveIdx].1
        let isLocked = easedDraw >= 0.96
        let displayDate: String = {
            if isLocked { return s.busiestDayLabel.uppercased() }
            let parts = liveDateRaw.split(separator: "-")
            let mos = ["","JAN","FEB","MAR","APR","MAY","JUN","JUL","AUG","SEP","OCT","NOV","DEC"]
            if parts.count == 3, let m = Int(parts[1]), m >= 1 && m <= 12 {
                return "\(mos[m]) \(parts[2])"
            }
            return liveDateRaw
        }()
        let reveal = 1850.0

        return bcPad {
            BCSetupWords(text: "Your biggest day was", t: t, size: 27)
            Text(s.busiestDayLabel)
                .font(.system(size: 46, weight: .black)).tracking(-1.8).foregroundColor(accent)
                .lineLimit(1).minimumScaleFactor(0.75).padding(.top, 2)
                .shadow(color: accent.opacity(0.45), radius: 18)
                .bcSlam(t: t, start: reveal, from: 2.0)

            // Live 120fps telemetry pill floating directly over open Metal drone-chase graph!
            HStack(spacing: 8) {
                Circle()
                    .fill(isLocked ? accent : Color(red: 1.0, green: 0.90, blue: 0.65))
                    .frame(width: 7, height: 7)
                    .shadow(color: accent, radius: 6)
                Text("\(displayDate)  ·  \((isLocked ? s.busiestDayPlays : livePlays).formatted()) PLAYS")
                    .font(.system(size: 11, weight: .bold, design: .monospaced)).monospacedDigit()
                    .foregroundColor(.white.opacity(0.92))
            }
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(Color.black.opacity(0.42))
            .overlay(Capsule().stroke(accent.opacity(isLocked ? 0.85 : 0.35), lineWidth: 1))
            .clipShape(Capsule())
            .padding(.top, 10)
            .opacity(easeOutCubic(win(t, 180, 320)))

            // Completely clear open stage so the 120fps Metal flying curve & floor grid breathe edge-to-edge!
            Spacer()

            VStack(alignment: .leading, spacing: 10) {
                Text("\(s.busiestDayPlays.formatted()) songs · all-time daily peak")
                    .font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    .shadow(color: .black.opacity(0.7), radius: 10)
                    .bcEnter(t: t, start: reveal + 300, fromY: 22)
                HStack(spacing: 11) {
                    if let img = controller.image(forURL: s.busiestDayArtworkURL, fallbackIndex: 2) {
                        coverThumb(img, size: 44, radius: 7)
                            .shadow(color: .black.opacity(0.6), radius: 10)
                    }
                    Text(s.busiestDayTopLine)
                        .font(.system(size: 15.5, weight: .semibold)).foregroundColor(.white.opacity(0.92))
                        .lineLimit(2).minimumScaleFactor(0.82)
                        .shadow(color: .black.opacity(0.7), radius: 10)
                }.bcEnter(t: t, start: reveal + 520, fromY: 20)
            }
        }
    }

    // ── 04: 90s INTERSTELLAR ANALOG BRASS CLOCK + Dynamic Time-of-Day Ambient Mood ──
    private func slideClock(t: Double, accent: Color) -> some View {
        let s = controller.stats
        let reveal = 1350.0
        let peakStr = s.peakHour == 0 ? "12 AM" : (s.peakHour < 12 ? "\(s.peakHour) AM" : (s.peakHour == 12 ? "12 PM" : "\(s.peakHour - 12) PM"))
        let mood: (label: String, icon: String, line: String, tint: Color) = {
            switch s.peakHour {
            case 5...10:
                return ("DAYLIGHT", "sunrise.fill", "Your soundtrack wakes up right around \(peakStr).", Color(red: 1.0, green: 0.86, blue: 0.56))
            case 11...15:
                return ("HIGH NOON", "sun.max.fill", "Bright skies and peak energy right at \(peakStr).", Color(red: 0.98, green: 0.90, blue: 0.58))
            case 16...19:
                return ("GOLDEN HOUR", "sunset.fill", "You peak right around \(peakStr), as the sky turns amber.", Color(red: 1.0, green: 0.72, blue: 0.40))
            default:
                return ("AFTER DARK", "moon.stars.fill", "Most of your listening comes alive under the night sky.", Color(red: 0.72, green: 0.84, blue: 1.0))
            }
        }()

        return bcPad {
            VStack(alignment: .leading, spacing: 8) {
                BCSetupWords(text: "When you listened most", t: t, size: 27)
                HStack(spacing: 6) {
                    Image(systemName: mood.icon).font(.system(size: 10.5, weight: .bold)).foregroundColor(mood.tint)
                    Text("\(mood.label) · \(peakStr)")
                        .font(.system(size: 10.2, weight: .bold, design: .monospaced)).tracking(1.4)
                        .foregroundColor(.white.opacity(0.92))
                }
                .padding(.horizontal, 10).padding(.vertical, 4.5)
                .background(Color.black.opacity(0.36))
                .overlay(Capsule().stroke(mood.tint.opacity(0.55), lineWidth: 1))
                .clipShape(Capsule())
                .bcEnter(t: t, start: 260, fromY: 12)
            }
            Spacer(minLength: 6)
            BCInterstellarClock(hourlyPlays: s.hourlyPlays, peakHour: s.peakHour, t: t, reveal: reveal)
                .frame(maxWidth: .infinity)
            Spacer(minLength: 6)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(peakStr).font(.system(size: 38, weight: .black)).foregroundColor(.white)
                        .shadow(color: .black.opacity(0.6), radius: 10)
                    Text("PEAK").font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(2).foregroundColor(mood.tint)
                }.bcSlam(t: t, start: reveal, from: 1.8)
                Text(mood.label).font(.system(size: 36, weight: .black)).tracking(-1.2).foregroundColor(mood.tint)
                    .shadow(color: mood.tint.opacity(0.35), radius: 14)
                    .bcEnter(t: t, start: reveal + 420, fromY: 18)
                Text(mood.line).font(.system(size: 15.5, weight: .semibold)).foregroundColor(.white.opacity(0.90))
                    .shadow(color: .black.opacity(0.55), radius: 8)
                    .bcEnter(t: t, start: reveal + 680, fromY: 16)
            }
        }
    }

    // ── 05: ARTIST REVEAL (3D Orbit Cover Roulette -> Convergence Flash -> Shockwave Slam!) ──
    private func slideArtistReveal(t: Double, accent: Color, confetti: [Color]) -> some View {
        let artists = Array(controller.stats.topArtists.prefix(5))
        let top = artists.first ?? RankedEntry(id: 0, name: "Arijit Singh", subtitle: "", plays: 36, artworkURL: "", ytVideoId: "")
        let reveal = 2520.0
        let convergeStart = 2160.0

        // Fast accelerating then decelerating 3D orbit roulette!
        let rouletteU = easeInOutCubic(win(t, 0, convergeStart))
        let orbitAngle = rouletteU * 4.4 * .pi
        let convergeP = easeOutCubic(win(t, convergeStart, reveal - convergeStart))
        let orbitRadiusX = 112.0 * (1.0 - convergeP)

        let orbitItems: [(idx: Int, z: Double, x: CGFloat, y: CGFloat, scale: CGFloat, rotY: Double, op: Double)] =
            (0..<artists.count).map { i in
                let a = Double(i) * (2.0 * .pi / max(1.0, Double(artists.count))) + orbitAngle
                let z = cos(a)
                let x = sin(a) * orbitRadiusX
                let y = -sin(a * 0.5) * 16.0 * (1.0 - convergeP)
                let sc = (0.48 + 0.50 * ((z + 1.0) * 0.5)) * (1.0 - 0.35 * convergeP)
                let op = (0.28 + 0.72 * ((z + 1.0) * 0.5)) * (1.0 - convergeP)
                return (i, z, CGFloat(x), CGFloat(y), CGFloat(sc), -sin(a) * 38.0, op)
            }.sorted { $0.z < $1.z }

        // Runner-up name ticker synced to orbit (#5 -> #4 -> #3 -> #2)
        let runners = Array(artists.dropFirst().reversed())
        let tickerStep = runners.isEmpty ? 1.0 : (convergeStart - 450.0) / Double(runners.count)
        let tickerIdx = min(max(0, Int((t - 450.0) / tickerStep)), max(0, runners.count - 1))
        let activeRunner = (!runners.isEmpty && t >= 450.0 && t < convergeStart) ? runners[tickerIdx] : nil
        let activeRank = runners.count - tickerIdx + 1

        let postDt = max(0.0, t - reveal)
        let playCountP = easeOutCubic(win(t, reveal + 340, 820))
        let shock1 = win(t, reveal, 780)
        let shock2 = win(t, reveal + 160, 820)
        let heroFlipX = (1.0 - easeOutCubic(win(t, reveal, 520))) * 44.0

        return bcPad {
            // Fixed balanced 2-line headline
            BCSetupWords(text: "One artist\nowned your year", t: t, size: 28)
            Spacer()

            ZStack {
                // Act A & B: 3D orbiting real artist covers converging cleanly to center
                if t < reveal + 40 {
                    ForEach(orbitItems, id: \.idx) { item in
                        let entry = artists[item.idx]
                        if let img = controller.image(forURL: entry.artworkURL, fallbackIndex: item.idx) {
                            Image(nsImage: NSImage(cgImage: img, size: NSSize(width: 118, height: 118)))
                                .resizable().aspectRatio(contentMode: .fill)
                                .frame(width: 112, height: 112).clipShape(Circle())
                                .overlay(Circle().stroke(item.z > 0.65 ? accent : .white.opacity(0.28), lineWidth: item.z > 0.65 ? 2.5 : 1))
                                .shadow(color: .black.opacity(0.5), radius: 14)
                                .scaleEffect(item.scale)
                                .rotation3DEffect(.degrees(item.rotY), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                                .offset(x: item.x, y: item.y)
                                .opacity(item.op)
                        }
                    }

                    // Active runner-up ticker badge right below the orbit
                    if let r = activeRunner {
                        HStack(spacing: 6) {
                            Text("#\(activeRank)").font(.system(size: 13, weight: .black, design: .monospaced)).foregroundColor(accent)
                            Text(r.name).font(.system(size: 15, weight: .bold)).foregroundColor(.white).lineLimit(1)
                        }
                        .padding(.horizontal, 13).padding(.vertical, 6)
                        .background(Color.black.opacity(0.55))
                        .overlay(Capsule().stroke(accent.opacity(0.45), lineWidth: 1))
                        .clipShape(Capsule())
                        .offset(y: 108)
                        .transition(.opacity)
                    }
                }

                // Golden spotlight convergence flash right as orbit implodes!
                if t >= convergeStart && t < reveal + 340 {
                    let fp = t < reveal ? pow((t - convergeStart) / max(1, reveal - convergeStart), 2.0) : max(0, 1.0 - (t - reveal) / 340.0)
                    Circle()
                        .fill(RadialGradient(colors: [.white.opacity(0.92), accent.opacity(0.55), .clear], center: .center, startRadius: 6, endRadius: 155))
                        .frame(width: 310, height: 310)
                        .opacity(fp * 0.78)
                }

                // Act C: Expanding double shockwave rings + confetti + rotating gold halo arc!
                if t >= reveal {
                    Circle().stroke(accent.opacity(1.0 - shock1), lineWidth: CGFloat(4.0 * (1.0 - shock1) + 0.5))
                        .frame(width: CGFloat(190 + 185 * easeOutCubic(shock1)), height: CGFloat(190 + 185 * easeOutCubic(shock1)))
                    Circle().stroke(Color.white.opacity(0.85 * (1.0 - shock2)), lineWidth: CGFloat(2.6 * (1.0 - shock2) + 0.4))
                        .frame(width: CGFloat(180 + 215 * easeOutCubic(shock2)), height: CGFloat(180 + 215 * easeOutCubic(shock2)))

                    BCConfetti(t: t, at: reveal + 60, colors: confetti, count: 56, seed: 9).frame(width: 360, height: 330)

                    // Slow rotating crisp gold highlight arc framing #1!
                    Circle()
                        .trim(from: 0.0, to: 0.28)
                        .stroke(AngularGradient(colors: [.clear, accent, .white.opacity(0.9)], center: .center),
                                style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                        .frame(width: 224, height: 224)
                        .rotationEffect(.degrees(postDt * 0.085))
                        .opacity(easeOutCubic(win(t, reveal + 240, 400)))

                    if let img = controller.image(forURL: top.artworkURL, fallbackIndex: 0) {
                        Image(nsImage: NSImage(cgImage: img, size: NSSize(width: 214, height: 214)))
                            .resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 204, height: 204).clipShape(Circle())
                            .overlay(Circle().stroke(accent.opacity(0.75), lineWidth: 2.5))
                            .shadow(color: accent.opacity(0.38), radius: 28)
                            .bcBreathe(t: t, start: reveal + 700)
                            .rotation3DEffect(.degrees(heroFlipX), axis: (x: 1, y: 0.15, z: 0), perspective: 0.45)
                            .bcSlam(t: t, start: reveal, from: 2.25)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .bcShake(t: t, at: reveal, amp: 7.0)

            Spacer()

            VStack(alignment: .leading, spacing: 5) {
                BCSetupWords(text: top.name, t: t, start: reveal + 260, size: 42)
                HStack(spacing: 6) {
                    Text("\(Int(Double(top.plays) * playCountP)) plays")
                        .font(.system(size: 16.5, weight: .black)).monospacedDigit().foregroundColor(accent)
                    Text("·  out of \(controller.stats.uniqueArtists.formatted()) artists")
                        .font(.system(size: 15.5, weight: .semibold)).foregroundColor(.white.opacity(0.78))
                }
                .bcEnter(t: t, start: reveal + 520, fromY: 18)
            }
        }
    }

    // ── 06: TOP ARTISTS (3D Fan-Out Podium + Alternating 3D Card-Flip Cascade + Animated Share Bars!) ──
    private func slideTopArtists(t: Double, accent: Color) -> some View {
        let rows = Array(controller.stats.topArtists.prefix(5))
        let maxPlays = max(1, rows.first?.plays ?? 1)
        let fanP = easeOutBack(win(t, 120, 680), overshoot: 1.05)
        let shimmerPos = win(t, 1750, 920)

        return bcPad {
            BCSetupWords(text: "Your top artists", t: t, size: 29)

            // 3D Fan-Out Podium Trio (#2 | #1 | #3)
            HStack(spacing: -20) {
                if rows.count > 1, let img2 = controller.image(forURL: rows[1].artworkURL, fallbackIndex: 1) {
                    Image(nsImage: NSImage(cgImage: img2, size: NSSize(width: 72, height: 72)))
                        .resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 68, height: 68).clipShape(Circle())
                        .overlay(Circle().stroke(.white.opacity(0.42), lineWidth: 1.8))
                        .shadow(color: .black.opacity(0.45), radius: 14)
                        .offset(x: CGFloat((1.0 - fanP) * 48.0), y: 10)
                        .rotation3DEffect(.degrees(28.0 * (1.0 - fanP) + 10.0), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                        .opacity(easeOutCubic(win(t, 240, 420)))
                }
                if let first = rows.first, let img1 = controller.image(forURL: first.artworkURL, fallbackIndex: 0) {
                    ZStack {
                        Circle()
                            .trim(from: 0.0, to: 0.34)
                            .stroke(AngularGradient(colors: [.clear, accent, .white], center: .center),
                                    style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                            .frame(width: 104, height: 104)
                            .rotationEffect(.degrees(t * 0.09))
                        Image(nsImage: NSImage(cgImage: img1, size: NSSize(width: 96, height: 96)))
                            .resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 92, height: 92).clipShape(Circle())
                            .overlay(Circle().stroke(accent, lineWidth: 2.5))
                            .shadow(color: accent.opacity(0.42), radius: 20)
                    }
                    .zIndex(2)
                    .scaleEffect(CGFloat(0.55 + 0.45 * fanP))
                    .rotation3DEffect(.degrees(-32.0 * (1.0 - fanP)), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                    .opacity(easeOutCubic(win(t, 80, 400)))
                    .bcBreathe(t: t, start: 850, amount: 0.022)
                }
                if rows.count > 2, let img3 = controller.image(forURL: rows[2].artworkURL, fallbackIndex: 2) {
                    Image(nsImage: NSImage(cgImage: img3, size: NSSize(width: 72, height: 72)))
                        .resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 68, height: 68).clipShape(Circle())
                        .overlay(Circle().stroke(.white.opacity(0.42), lineWidth: 1.8))
                        .shadow(color: .black.opacity(0.45), radius: 14)
                        .offset(x: CGFloat((1.0 - fanP) * -48.0), y: 10)
                        .rotation3DEffect(.degrees(-28.0 * (1.0 - fanP) - 10.0), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                        .opacity(easeOutCubic(win(t, 300, 420)))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 10).padding(.bottom, 14)

            // Alternating 3D Card-Flip Deck Cascade with animated play-share bars & CountUp!
            VStack(spacing: 11) {
                ForEach(Array(rows.enumerated()), id: \.offset) { idx, a in
                    let lead = idx == 0
                    let start = 480.0 + Double(idx) * 145.0
                    let p = win(t, start, 560)
                    let e = easeOutBack(p, overshoot: 1.15)
                    let barP = easeOutCubic(win(t, start + 180, 680))
                    let dir: CGFloat = idx % 2 == 0 ? 1.0 : -1.0
                    let ratio = CGFloat(a.plays) / CGFloat(maxPlays)
                    let shownPlays = Int(Double(a.plays) * barP)
                    let artSz: CGFloat = lead ? 58 : 48

                    HStack(spacing: 11) {
                        Text("\(idx + 1)")
                            .font(.system(size: lead ? 32 : 24, weight: .black)).monospacedDigit()
                            .foregroundColor(lead ? accent : .white.opacity(0.80))
                            .frame(width: 28, alignment: .leading)

                        if let img = controller.image(forURL: a.artworkURL, fallbackIndex: idx) {
                            Image(nsImage: NSImage(cgImage: img, size: NSSize(width: artSz, height: artSz)))
                                .resizable().aspectRatio(contentMode: .fill)
                                .frame(width: artSz, height: artSz).clipShape(Circle())
                                .overlay(Circle().stroke(lead ? accent.opacity(0.85) : .white.opacity(0.2), lineWidth: lead ? 2 : 1))
                                .shadow(color: .black.opacity(lead ? 0.5 : 0.25), radius: lead ? 12 : 6)
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(a.name)
                                    .font(.system(size: lead ? 19.5 : 16.5, weight: .heavy)).foregroundColor(.white)
                                    .lineLimit(1).minimumScaleFactor(0.82)
                                Spacer(minLength: 4)
                                Text("\(shownPlays)")
                                    .font(.system(size: 13.5, weight: .black, design: .monospaced)).monospacedDigit()
                                    .foregroundColor(lead ? accent : .white.opacity(0.76))
                            }
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.14))
                                    Capsule()
                                        .fill(lead ? LinearGradient(colors: [accent, .white], startPoint: .leading, endPoint: .trailing)
                                                   : LinearGradient(colors: [accent.opacity(0.68), .white.opacity(0.45)], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: max(6, g.size.width * ratio * CGFloat(barP)))
                                }
                            }
                            .frame(height: lead ? 5.5 : 4.0)
                        }
                    }
                    .padding(.vertical, lead ? 7 : 4)
                    .padding(.horizontal, lead ? 10 : 6)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(lead ? Color.white.opacity(0.09) : Color.clear)
                            .overlay(
                                // Diagonal specular glint sweeping across #1 hero row!
                                GeometryReader { g in
                                    if lead && shimmerPos > 0.01 && shimmerPos < 0.99 {
                                        LinearGradient(colors: [.clear, .white.opacity(0.24), .clear], startPoint: .leading, endPoint: .trailing)
                                            .frame(width: 90)
                                            .rotationEffect(.degrees(18))
                                            .offset(x: -110 + CGFloat(shimmerPos) * (g.size.width + 220))
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            )
                    )
                    .rotation3DEffect(.degrees(Double((1.0 - min(1.0, p)) * 52.0)), axis: (x: 1, y: 0, z: 0), perspective: 0.42)
                    .offset(x: dir * CGFloat((1.0 - e) * 140.0))
                    .blur(radius: CGFloat((1.0 - min(1.0, p)) * 6.0))
                    .opacity(easeOutCubic(min(1.0, p * 1.8)))
                }
            }
            Spacer(minLength: 4)
        }
    }

    // ── 07: MOST PLAYED SONG (3D Cracking CD Falling Down + Clean Pop Sound + Exact Real Cover!) ──
    private func slideSongReveal(t: Double, accent: Color) -> some View {
        let topSong = controller.stats.topHistoryTracks.first
        let title = topSong?.name ?? controller.tracks.first?.title ?? "Your #1 Song"
        let artist = MediaLoader.shortArtistLabel(topSong?.subtitle ?? controller.tracks.first?.artist ?? "", maxChars: 34)
        let plays = topSong?.plays ?? 10
        let cover = controller.image(forURL: topSong?.artworkURL ?? "", fallbackIndex: 0)
        let popMs = 1950.0
        let typedCount = max(0, min(title.count, Int((t - popMs - 220) / 42.0)))
        let shownTitle = String(title.prefix(typedCount))

        return bcPad {
            BCSetupWords(text: "Your most played song", t: t, size: 28)
            Spacer()
            BCCDReveal(cover: cover, t: t, popMs: popMs)
                .frame(maxWidth: .infinity)
            Spacer()
            VStack(alignment: .leading, spacing: 5) {
                Text(shownTitle.isEmpty ? " " : shownTitle)
                    .font(.system(size: 38, weight: .black)).tracking(-1.2).foregroundColor(.white)
                    .lineLimit(2).minimumScaleFactor(0.76)
                Text(artist).font(.system(size: 19, weight: .bold)).foregroundColor(accent)
                    .lineLimit(1).minimumScaleFactor(0.82).bcEnter(t: t, start: popMs + 500, fromY: 18)
                Text("Played \(plays) times").font(.system(size: 15.5, weight: .semibold)).foregroundColor(.white.opacity(0.82))
                    .bcEnter(t: t, start: popMs + 760, fromY: 16)
            }
        }
    }

    // ── 08: TOP SONGS (Exact matched real artwork per song!) ──
    private func slideTopSongs(t: Double, accent: Color) -> some View {
        let rows: [(String, String, CGImage?)] = {
            if !controller.stats.topHistoryTracks.isEmpty {
                return controller.stats.topHistoryTracks.prefix(5).enumerated().map { idx, r in
                    (r.name, MediaLoader.shortArtistLabel(r.subtitle, maxChars: 30), controller.image(forURL: r.artworkURL, fallbackIndex: idx))
                }
            }
            return controller.tracks.prefix(5).map { ($0.title, MediaLoader.shortArtistLabel($0.artist, maxChars: 30), $0.coverImage) }
        }()
        return bcPad {
            BCSetupWords(text: "Your top songs", t: t, size: 30)
            Spacer(minLength: 12)
            VStack(spacing: 12) {
                ForEach(Array(rows.enumerated()), id: \.offset) { idx, r in
                    bcRankRow(rank: idx + 1, title: r.0, subtitle: r.1, img: r.2,
                              circular: false, lead: idx == 0, accent: accent, t: t, start: 420 + Double(idx) * 165)
                }
            }
            Spacer()
        }
    }

    // ── 09: MONTH BY MONTH (Motion.dev 3D Depth Spiral Helix + Exact Matched Covers!) ──
    private func slideMonths(t: Double, accent: Color) -> some View {
        let mos = Array(controller.stats.months.prefix(4))
        return bcPad {
            BCSetupWords(text: "Month by month", t: t, size: 30)
            Spacer(minLength: 4)
            BCMonthsSpiral3D(months: mos, imageProvider: { url, idx in controller.image(forURL: url, fallbackIndex: idx) }, accent: accent, t: t)
            Spacer(minLength: 4)
            if let peak = mos.max(by: { $0.plays < $1.plays }) {
                Text("\(peak.label) peaked hardest — \(peak.plays.formatted()) plays.")
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(.white.opacity(0.86))
                    .bcEnter(t: t, start: 700, fromY: 18)
            }
        }
    }

    // ── 10 (2nd-to-last!): DISCOVERY OVER GAMBLE/CRASH MULTIPLIER CURVE BG! ──
    private func slideDiscovery(t: Double, accent: Color) -> some View {
        let s = controller.stats
        let items: [(Int, String, String)] = [
            (s.uniqueTracks, "songs", ""),
            (s.uniqueArtists, "artists", ""),
            (s.discoveryPct, "first listens", "%")
        ]
        return ZStack {
            BCCrashBG(targetMult: Double(max(10, s.discoveryPct)), t: t, crashMs: 3600)
                .ignoresSafeArea()

            bcPad {
                BCSetupWords(text: "What you explored", t: t, size: 30)
                Spacer()
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        let st = 480.0 + Double(idx) * 480.0
                        let cp = easeOutCubic(win(t, st, 1200))
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(Int(Double(item.0) * cp).formatted() + item.2)
                                .font(.system(size: 66, weight: .black)).monospacedDigit()
                                .tracking(-2.8).foregroundColor(idx == 0 ? accent : .white)
                                .shadow(color: .black.opacity(0.65), radius: 14)
                            Text(item.1)
                                .font(.system(size: 24, weight: .black)).tracking(-0.5).foregroundColor(.white.opacity(0.95))
                        }
                        .bcEnter(t: t, start: st, fromY: 0, fromX: -140)
                    }
                }
                Spacer()
            }
        }
    }

    // ── 11: REPLAY 2026 (Dark Aged Red Velvet BG + True Liquid Glass Panel + 3D Piñata Burst!) ──
    private func slideSummary(t: Double, accent: Color, forExport: Bool = false) -> some View {
        let s = controller.stats
        let burstMs = 1050.0
        let showContent = t >= burstMs
        let artistNames = s.topArtists.prefix(5).map(\.name)
        let songNames = s.topHistoryTracks.isEmpty ? controller.tracks.prefix(5).map(\.title) : s.topHistoryTracks.prefix(5).map(\.name)
        let peakStr = s.peakHour == 0 ? "12 AM" : (s.peakHour < 12 ? "\(s.peakHour) AM" : (s.peakHour == 12 ? "12 PM" : "\(s.peakHour - 12) PM"))
        let heroCover = controller.image(forURL: s.topArtists.first?.artworkURL ?? s.topHistoryTracks.first?.artworkURL ?? "", fallbackIndex: 0)
        let pinataCovers: [CGImage] = (s.topHistoryTracks.prefix(4).compactMap { controller.image(forURL: $0.artworkURL, fallbackIndex: $0.id) }
            + s.topArtists.prefix(2).compactMap { controller.image(forURL: $0.artworkURL, fallbackIndex: $0.id) })
        let antiqueGold = Color(red: 0.93, green: 0.77, blue: 0.50)
        let parchment = Color(red: 0.97, green: 0.93, blue: 0.87)
        let glassDrift = sin(t / 1900.0) * 18.0
        let panelSt = easeOutBack(win(t, burstMs, 640), overshoot: 0.9)

        return ZStack {
            if showContent {
                VStack(spacing: 0) {
                    // Inner Replay 2026 content inside a tactile smoked-ruby Liquid Glass slab!
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 14) {
                            if let img = heroCover {
                                Image(nsImage: NSImage(cgImage: img, size: NSSize(width: 112, height: 112)))
                                    .resizable().aspectRatio(contentMode: .fill)
                                    .frame(width: 86, height: 86).clipShape(Circle())
                                    .overlay(
                                        Circle().stroke(
                                            LinearGradient(colors: [.white.opacity(0.75), antiqueGold.opacity(0.85), Color(red: 0.65, green: 0.14, blue: 0.18)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                                            lineWidth: 2.2
                                        )
                                    )
                                    .shadow(color: Color(red: 0.55, green: 0.08, blue: 0.12).opacity(0.65), radius: 18)
                                    .bcSlam(t: t, start: burstMs + 80, from: 1.6)
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                Text("ARCHIVE · ’26")
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .tracking(2.2).foregroundColor(antiqueGold.opacity(0.9))
                                Text("Replay\n2026")
                                    .font(.system(size: 38, weight: .black)).tracking(-1.4).lineSpacing(-5)
                                    .foregroundColor(parchment)
                            }
                            .bcEnter(t: t, start: burstMs + 160, fromY: 22)
                        }

                        // Fine etched antique-gold hairline divider
                        Rectangle()
                            .fill(LinearGradient(colors: [antiqueGold.opacity(0.55), antiqueGold.opacity(0.10)], startPoint: .leading, endPoint: .trailing))
                            .frame(height: 0.8)
                            .padding(.vertical, 16)

                        HStack(alignment: .top, spacing: 12) {
                            summaryCol("Top Artists", artistNames, accent: antiqueGold, t: t, start: burstMs + 260)
                            summaryCol("Top Songs", songNames, accent: antiqueGold, t: t, start: burstMs + 390)
                        }

                        Rectangle()
                            .fill(LinearGradient(colors: [antiqueGold.opacity(0.10), antiqueGold.opacity(0.45), antiqueGold.opacity(0.10)], startPoint: .leading, endPoint: .trailing))
                            .frame(height: 0.8)
                            .padding(.vertical, 16)

                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("MINUTES").font(.system(size: 9.5, weight: .bold, design: .monospaced)).tracking(1.6).foregroundColor(parchment.opacity(0.65))
                                Text(s.totalMinutes.formatted()).font(.system(size: 30, weight: .black)).monospacedDigit().tracking(-1.0).foregroundColor(parchment)
                            }.bcEnter(t: t, start: burstMs + 640, fromY: 0, fromScale: 0.72)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("PEAK HOUR").font(.system(size: 9.5, weight: .bold, design: .monospaced)).tracking(1.6).foregroundColor(parchment.opacity(0.65))
                                Text(peakStr).font(.system(size: 30, weight: .black)).tracking(-1.0).foregroundColor(antiqueGold)
                            }.bcEnter(t: t, start: burstMs + 780, fromY: 0, fromScale: 0.72)
                        }

                        // Liquid Glass Share Actions (hidden in exported MP4 reel for clean cinema ending)
                        if forExport {
                            Text("MOOZIAC  ·  \(s.spanLabel.uppercased())")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .tracking(2.0).foregroundColor(antiqueGold.opacity(0.78))
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 18)
                                .bcEnter(t: t, start: burstMs + 900, fromY: 12)
                        } else {
                            HStack(spacing: 8) {
                                Button(action: { controller.export4KPoster() }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "photo").font(.system(size: 10.5, weight: .bold))
                                        Text(controller.exportStatus ?? "Save 4K PNG").font(.system(size: 11.5, weight: .bold))
                                    }
                                    .foregroundColor(parchment)
                                    .frame(maxWidth: .infinity).padding(.vertical, 10.5)
                                    .background(
                                        Capsule()
                                            .fill(LinearGradient(colors: [Color.white.opacity(0.22), Color(red: 0.56, green: 0.12, blue: 0.16).opacity(0.35)],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                                    )
                                    .overlay(
                                        Capsule().stroke(
                                            LinearGradient(colors: [.white.opacity(0.65), antiqueGold.opacity(0.55), Color.white.opacity(0.18)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                                            lineWidth: 1.0
                                        )
                                    )
                                }.buttonStyle(.plain)

                                Button(action: { controller.exportMP4() }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "film").font(.system(size: 10.5, weight: .bold))
                                        Text(controller.mp4ExportStatus ?? "Save MP4").font(.system(size: 11.5, weight: .bold))
                                    }
                                    .foregroundColor(parchment)
                                    .frame(maxWidth: .infinity).padding(.vertical, 10.5)
                                    .background(
                                        Capsule()
                                            .fill(LinearGradient(colors: [antiqueGold.opacity(0.28), Color(red: 0.42, green: 0.08, blue: 0.11).opacity(0.42)],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                                    )
                                    .overlay(
                                        Capsule().stroke(
                                            LinearGradient(colors: [antiqueGold.opacity(0.75), .white.opacity(0.35), antiqueGold.opacity(0.22)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                                            lineWidth: 1.0
                                        )
                                    )
                                }.buttonStyle(.plain).disabled(controller.isExportingMP4)
                            }
                            .padding(.top, 18)
                            .bcEnter(t: t, start: burstMs + 900, fromY: 14)
                        }
                    }
                    .padding(20)
                    .background(
                        ZStack {
                            // Frosted optical base
                            RoundedRectangle(cornerRadius: 30)
                                .fill(.ultraThinMaterial)
                                .opacity(0.58)
                            // Aged dark-ruby smoked glass tint
                            RoundedRectangle(cornerRadius: 30)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.34, green: 0.05, blue: 0.08).opacity(0.42),
                                            Color(red: 0.12, green: 0.015, blue: 0.025).opacity(0.62),
                                            Color(red: 0.24, green: 0.035, blue: 0.05).opacity(0.46)
                                        ],
                                        startPoint: .topLeading, endPoint: .bottomTrailing
                                    )
                                )
                            // Curved liquid-glass meniscus sheen drifting slowly near top edge!
                            RoundedRectangle(cornerRadius: 30)
                                .fill(
                                    RadialGradient(
                                        colors: [Color.white.opacity(0.22), antiqueGold.opacity(0.08), .clear],
                                        center: UnitPoint(x: 0.22 + glassDrift * 0.008, y: 0.06),
                                        startRadius: 12, endRadius: 210
                                    )
                                )
                            // Subtle bottom ruby internal caustic bounce
                            RoundedRectangle(cornerRadius: 30)
                                .fill(
                                    RadialGradient(
                                        colors: [Color(red: 0.85, green: 0.20, blue: 0.24).opacity(0.20), .clear],
                                        center: UnitPoint(x: 0.78 - glassDrift * 0.005, y: 0.96),
                                        startRadius: 8, endRadius: 165
                                    )
                                )
                        }
                    )
                    // Double specular prismatic liquid-glass rim highlight!
                    .overlay(
                        RoundedRectangle(cornerRadius: 30)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.72),
                                        antiqueGold.opacity(0.45),
                                        Color.white.opacity(0.10),
                                        Color(red: 0.90, green: 0.35, blue: 0.38).opacity(0.48),
                                        antiqueGold.opacity(0.32)
                                    ],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.3
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 29)
                            .inset(by: 1.5)
                            .stroke(Color.white.opacity(0.12), lineWidth: 0.6)
                    )
                    .shadow(color: .black.opacity(0.68), radius: 34, y: 18)
                    .shadow(color: Color(red: 0.48, green: 0.06, blue: 0.09).opacity(0.40), radius: 22)
                    .scaleEffect(CGFloat(0.86 + 0.14 * panelSt))
                    .opacity(easeOutCubic(win(t, burstMs, 420)))
                    .rotation3DEffect(.degrees(sin(t / 2400.0) * 3.0), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                }
                .padding(.horizontal, 18)
                .padding(.top, 64)
                .padding(.bottom, 38)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }

            BCPinata3D(t: t, burstMs: burstMs, miniCovers: pinataCovers)
        }
    }

    // MARK: Layout & Input Helpers

    private func bcPad<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading) { content() }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 22).padding(.top, 64).padding(.bottom, 46)
    }

    private func bcRankRow(rank: Int, title: String, subtitle: String, img: CGImage?, circular: Bool, lead: Bool, accent: Color, t: Double, start: Double) -> some View {
        let artSz: CGFloat = lead ? 82 : 54
        return HStack(spacing: 12) {
            Text("\(rank)").font(.system(size: lead ? 42 : 28, weight: .black)).monospacedDigit()
                .foregroundColor(lead ? accent : .white.opacity(0.82)).frame(width: 34, alignment: .leading)
            if let img {
                Image(nsImage: NSImage(cgImage: img, size: NSSize(width: artSz, height: artSz)))
                    .resizable().aspectRatio(contentMode: .fill)
                    .frame(width: artSz, height: artSz)
                    .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 8)))
                    .shadow(color: .black.opacity(lead ? 0.55 : 0.25), radius: lead ? 16 : 6)
                    .bcBreathe(t: t, start: lead ? start + 650 : 999999)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: lead ? 21 : 17.5, weight: .heavy)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.82)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.72)).lineLimit(1).minimumScaleFactor(0.82)
                }
            }
            Spacer(minLength: 0)
        }.bcEnter(t: t, start: start, dur: 580, fromY: 0, fromX: 130, fromRot: 3.0)
    }

    private func summaryCol(_ title: String, _ names: [String], accent: Color, t: Double, start: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 13, weight: .bold)).foregroundColor(.white.opacity(0.72)).bcEnter(t: t, start: start, fromY: 16)
            ForEach(Array(names.enumerated()), id: \.offset) { idx, name in
                HStack(spacing: 7) {
                    Text("\(idx + 1)").font(.system(size: 15.5, weight: .black)).monospacedDigit().foregroundColor(accent).frame(width: 16, alignment: .leading)
                    Text(name).font(.system(size: 15, weight: .bold)).foregroundColor(.white).lineLimit(1)
                }.bcEnter(t: t, start: start + 110 + Double(idx) * 100, fromY: 16)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func coverThumb(_ img: CGImage, size: CGFloat, radius: CGFloat) -> some View {
        Image(nsImage: NSImage(cgImage: img, size: NSSize(width: size, height: size)))
            .resizable().aspectRatio(contentMode: .fill)
            .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: radius))
    }

    private func formatClock(_ sec: Double) -> String { String(format: "%d:%02d", max(0, Int(sec)) / 60, max(0, Int(sec)) % 60) }

    private func installKeyMonitor() {
        removeKeyMonitor()
        controller.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { ev in
            guard controller.isLoaded, !controller.isShutDownPublic else { return ev }
            if ev.keyCode == 49 { controller.togglePlayPause(); return nil }
            if ev.keyCode == 124 { controller.tapNav(dir: 1); return nil }
            if ev.keyCode == 123 { controller.tapNav(dir: -1); return nil }
            if ev.charactersIgnoringModifiers?.lowercased() == "r" { controller.playFromStart(); return nil }
            if ev.charactersIgnoringModifiers?.lowercased() == "m" { controller.isMuted.toggle(); return nil }
            return ev
        }
    }

    private func removeKeyMonitor() {
        if let m = controller.keyMonitor {
            NSEvent.removeMonitor(m)
            controller.keyMonitor = nil
        }
    }
}

