import AppKit
import OpenGL.GL3
import QuartzCore

// MARK: - Dynamic libmpv C-API Loader

/// Dynamically loads `libmpv.2.dylib` at runtime (no link-time dependency).
/// Checks `Mooziac.app/Contents/Frameworks/libmpv.2.dylib` first, then Homebrew paths.
final class MPVLibrary {
    static let shared = MPVLibrary()

    // C ABI types matching <mpv/client.h> & <mpv/render.h> & <mpv/render_gl.h>
    typealias MPVHandle = OpaquePointer
    typealias MPVRenderContext = OpaquePointer

    struct MPVRenderParam {
        var type: Int32
        var data: UnsafeMutableRawPointer?
    }

    struct MPVOpenGLInitParams {
        var get_proc_address: (@convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?)?
        var get_proc_address_ctx: UnsafeMutableRawPointer?
    }

    struct MPVOpenGLFBO {
        var fbo: Int32
        var w: Int32
        var h: Int32
        var internal_format: Int32
    }

    struct MPVEventProperty {
        var name: UnsafePointer<CChar>?
        var format: Int32
        var data: UnsafeMutableRawPointer?
    }

    struct MPVEvent {
        var event_id: Int32
        var error: Int32
        var reply_userdata: UInt64
        var data: UnsafeMutableRawPointer?
    }

    // Constants
    static let formatNone: Int32 = 0
    static let formatString: Int32 = 1
    static let formatFlag: Int32 = 3
    static let formatInt64: Int32 = 4
    static let formatDouble: Int32 = 5

    static let eventNone: Int32 = 0
    static let eventShutdown: Int32 = 1
    static let eventEndFile: Int32 = 7
    static let eventFileLoaded: Int32 = 8
    static let eventVideoReconfig: Int32 = 17
    static let eventPlaybackRestart: Int32 = 21
    static let eventPropertyChange: Int32 = 22

    static let renderParamInvalid: Int32 = 0
    static let renderParamAPIType: Int32 = 1
    static let renderParamOpenGLInitParams: Int32 = 2
    static let renderParamOpenGLFBO: Int32 = 3
    static let renderParamFlipY: Int32 = 4
    static let renderParamBlockForTargetTime: Int32 = 12

    // Function pointers
    let create: @convention(c) () -> MPVHandle?
    let initialize: @convention(c) (MPVHandle?) -> Int32
    let terminateDestroy: @convention(c) (MPVHandle?) -> Void
    let command: @convention(c) (MPVHandle?, UnsafeMutablePointer<UnsafePointer<CChar>?>?) -> Int32
    let setOptionString: @convention(c) (MPVHandle?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32
    let setPropertyString: @convention(c) (MPVHandle?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32
    let setProperty: @convention(c) (MPVHandle?, UnsafePointer<CChar>?, Int32, UnsafeMutableRawPointer?) -> Int32
    let getProperty: @convention(c) (MPVHandle?, UnsafePointer<CChar>?, Int32, UnsafeMutableRawPointer?) -> Int32
    let observeProperty: @convention(c) (MPVHandle?, UInt64, UnsafePointer<CChar>?, Int32) -> Int32
    let setWakeupCallback: @convention(c) (MPVHandle?, (@convention(c) (UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void
    let waitEvent: @convention(c) (MPVHandle?, Double) -> UnsafeRawPointer?

    let renderContextCreate: @convention(c) (UnsafeMutablePointer<MPVRenderContext?>?, MPVHandle?, UnsafeMutableRawPointer?) -> Int32
    let renderContextSetUpdateCallback: @convention(c) (MPVRenderContext?, (@convention(c) (UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void
    let renderContextRender: @convention(c) (MPVRenderContext?, UnsafeMutableRawPointer?) -> Int32
    let renderContextFree: @convention(c) (MPVRenderContext?) -> Void

    let isAvailable: Bool
    private var handle: UnsafeMutableRawPointer?

    private init() {
        var candidates: [String] = []
        if let frameworks = Bundle.main.privateFrameworksPath {
            candidates.append((frameworks as NSString).appendingPathComponent("libmpv.2.dylib"))
            candidates.append((frameworks as NSString).appendingPathComponent("libmpv.dylib"))
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/lib/libmpv.2.dylib",
            "/opt/homebrew/lib/libmpv.dylib",
            "/usr/local/lib/libmpv.2.dylib",
            "/usr/local/lib/libmpv.dylib"
        ])

        var loaded: UnsafeMutableRawPointer?
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            if let h = dlopen(path, RTLD_NOW | RTLD_LOCAL) {
                loaded = h
                break
            }
        }
        self.handle = loaded

        func sym<T>(_ name: String) -> T? {
            guard let loaded, let ptr = dlsym(loaded, name) else { return nil }
            return unsafeBitCast(ptr, to: T.self)
        }

        if let f1: (@convention(c) () -> MPVHandle?) = sym("mpv_create"),
           let f2: (@convention(c) (MPVHandle?) -> Int32) = sym("mpv_initialize"),
           let f3: (@convention(c) (MPVHandle?) -> Void) = sym("mpv_terminate_destroy"),
           let f4: (@convention(c) (MPVHandle?, UnsafeMutablePointer<UnsafePointer<CChar>?>?) -> Int32) = sym("mpv_command"),
           let f5: (@convention(c) (MPVHandle?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32) = sym("mpv_set_option_string"),
           let f6: (@convention(c) (MPVHandle?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32) = sym("mpv_set_property_string"),
           let f7: (@convention(c) (MPVHandle?, UnsafePointer<CChar>?, Int32, UnsafeMutableRawPointer?) -> Int32) = sym("mpv_set_property"),
           let f8: (@convention(c) (MPVHandle?, UnsafePointer<CChar>?, Int32, UnsafeMutableRawPointer?) -> Int32) = sym("mpv_get_property"),
           let f9: (@convention(c) (MPVHandle?, UInt64, UnsafePointer<CChar>?, Int32) -> Int32) = sym("mpv_observe_property"),
           let f10: (@convention(c) (MPVHandle?, (@convention(c) (UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void) = sym("mpv_set_wakeup_callback"),
           let f11: (@convention(c) (MPVHandle?, Double) -> UnsafeRawPointer?) = sym("mpv_wait_event"),
           let r1: (@convention(c) (UnsafeMutablePointer<MPVRenderContext?>?, MPVHandle?, UnsafeMutableRawPointer?) -> Int32) = sym("mpv_render_context_create"),
           let r2: (@convention(c) (MPVRenderContext?, (@convention(c) (UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void) = sym("mpv_render_context_set_update_callback"),
           let r3: (@convention(c) (MPVRenderContext?, UnsafeMutableRawPointer?) -> Int32) = sym("mpv_render_context_render"),
           let r4: (@convention(c) (MPVRenderContext?) -> Void) = sym("mpv_render_context_free") {
            self.create = f1
            self.initialize = f2
            self.terminateDestroy = f3
            self.command = f4
            self.setOptionString = f5
            self.setPropertyString = f6
            self.setProperty = f7
            self.getProperty = f8
            self.observeProperty = f9
            self.setWakeupCallback = f10
            self.waitEvent = f11
            self.renderContextCreate = r1
            self.renderContextSetUpdateCallback = r2
            self.renderContextRender = r3
            self.renderContextFree = r4
            self.isAvailable = true
        } else {
            self.create = { nil }
            self.initialize = { _ in -1 }
            self.terminateDestroy = { _ in }
            self.command = { _, _ in -1 }
            self.setOptionString = { _, _, _ in -1 }
            self.setPropertyString = { _, _, _ in -1 }
            self.setProperty = { _, _, _, _ in -1 }
            self.getProperty = { _, _, _, _ in -1 }
            self.observeProperty = { _, _, _, _ in -1 }
            self.setWakeupCallback = { _, _, _ in }
            self.waitEvent = { _, _ in nil }
            self.renderContextCreate = { _, _, _ in -1 }
            self.renderContextSetUpdateCallback = { _, _, _ in }
            self.renderContextRender = { _, _ in -1 }
            self.renderContextFree = { _ in }
            self.isAvailable = false
        }
    }
}

// MARK: - OpenGL Symbol Lookup

private let openGLFrameworkHandle: UnsafeMutableRawPointer? = dlopen(
    "/System/Library/Frameworks/OpenGL.framework/OpenGL",
    RTLD_LAZY | RTLD_LOCAL
)

private func mpvGetGLProcAddress(_ ctx: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>?) -> UnsafeMutableRawPointer? {
    guard let name, let openGLFrameworkHandle else { return nil }
    return dlsym(openGLFrameworkHandle, name)
}

private func mpvWakeupCallback(_ ctx: UnsafeMutableRawPointer?) {
    guard let ctx else { return }
    let controller = Unmanaged<MPVVideoLayer>.fromOpaque(ctx).takeUnretainedValue()
    controller.handleWakeup()
}

private func mpvRenderUpdateCallback(_ ctx: UnsafeMutableRawPointer?) {
    guard let ctx else { return }
    let controller = Unmanaged<MPVVideoLayer>.fromOpaque(ctx).takeUnretainedValue()
    DispatchQueue.main.async {
        controller.setNeedsDisplay()
    }
}

// MARK: - CAOpenGLLayer Renderer

/// GPU-backed `CAOpenGLLayer` rendering `libmpv` directly into Mooziac's window.
/// Supports 4K AV1, VP9, HEVC, H.264, Opus, MKV, and WebM with zero transcoding.
final class MPVVideoLayer: CAOpenGLLayer {
    var onTimeUpdate: ((Double) -> Void)?
    var onDurationUpdate: ((Double) -> Void)?
    var onPauseChange: ((Bool) -> Void)?
    var onEndReached: (() -> Void)?
    var onFileLoaded: (() -> Void)?
    var onTracksInfo: ((_ hasSubtitles: Bool, _ hasMultipleAudio: Bool) -> Void)?

    private let lib = MPVLibrary.shared
    private var mpv: MPVLibrary.MPVHandle?
    private var renderCtx: MPVLibrary.MPVRenderContext?
    private let eventQueue = DispatchQueue(label: "app.mooziac.mpv.events")
    private var isDestroyed = false

    override init() {
        super.init()
        isAsynchronous = false
        needsDisplayOnBoundsChange = true
        contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setupEngineIfNeeded() -> Bool {
        guard lib.isAvailable else { return false }
        if mpv != nil { return true }

        guard let handle = lib.create() else { return false }
        lib.setOptionString(handle, "vo", "libmpv")
        lib.setOptionString(handle, "hwdec", "videotoolbox")
        lib.setOptionString(handle, "keep-open", "yes")
        lib.setOptionString(handle, "cache", "yes")
        lib.setOptionString(handle, "demuxer-max-bytes", "64MiB")
        lib.setOptionString(handle, "ytdl", "no")

        guard lib.initialize(handle) >= 0 else {
            lib.terminateDestroy(handle)
            return false
        }

        self.mpv = handle
        lib.observeProperty(handle, 1, "time-pos", MPVLibrary.formatDouble)
        lib.observeProperty(handle, 2, "duration", MPVLibrary.formatDouble)
        lib.observeProperty(handle, 3, "pause", MPVLibrary.formatFlag)
        lib.observeProperty(handle, 4, "eof-reached", MPVLibrary.formatFlag)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        lib.setWakeupCallback(handle, mpvWakeupCallback, selfPtr)
        setNeedsDisplay()
        return true
    }

    func loadFile(_ url: URL) {
        guard setupEngineIfNeeded(), let mpv else { return }
        if renderCtx == nil {
            display()
        }
        runCommand(["loadfile", url.path, "replace"])
        setPaused(false)
        setNeedsDisplay()
    }

    func stopPlayback() {
        guard let mpv else { return }
        runCommand(["stop"])
        _ = mpv
    }

    func setPaused(_ paused: Bool) {
        guard let mpv else { return }
        var flag: Int32 = paused ? 1 : 0
        lib.setProperty(mpv, "pause", MPVLibrary.formatFlag, &flag)
    }

    func seek(to seconds: Double) {
        guard let mpv else { return }
        var val = seconds
        lib.setProperty(mpv, "time-pos", MPVLibrary.formatDouble, &val)
    }

    func seekRelative(_ delta: Double) {
        runCommand(["seek", String(delta), "relative"])
    }

    func setVolume(_ volume0to100: Double) {
        guard let mpv else { return }
        var val = volume0to100
        lib.setProperty(mpv, "volume", MPVLibrary.formatDouble, &val)
    }

    func setMuted(_ muted: Bool) {
        guard let mpv else { return }
        var flag: Int32 = muted ? 1 : 0
        lib.setProperty(mpv, "mute", MPVLibrary.formatFlag, &flag)
    }

    func setSpeed(_ rate: Double) {
        guard let mpv else { return }
        var val = rate
        lib.setProperty(mpv, "speed", MPVLibrary.formatDouble, &val)
    }

    func setLoop(_ loop: Bool) {
        guard let mpv else { return }
        lib.setPropertyString(mpv, "loop-file", loop ? "inf" : "no")
    }

    func cycleAudio() {
        runCommand(["cycle", "audio"])
    }

    func cycleSub() {
        runCommand(["cycle", "sub"])
    }

    func shutdown() {
        isDestroyed = true
        if let ctx = renderCtx {
            lib.renderContextSetUpdateCallback(ctx, nil, nil)
            lib.renderContextFree(ctx)
            renderCtx = nil
        }
        if let handle = mpv {
            lib.setWakeupCallback(handle, nil, nil)
            lib.terminateDestroy(handle)
            mpv = nil
        }
    }

    private func runCommand(_ args: [String]) {
        guard let mpv else { return }
        let cStrings = args.map { strdup($0) }
        var ptrs: [UnsafePointer<CChar>?] = cStrings.map { UnsafePointer($0) } + [nil]
        ptrs.withUnsafeMutableBufferPointer { buf in
            _ = lib.command(mpv, buf.baseAddress)
        }
        cStrings.forEach { free($0) }
    }

    func handleWakeup() {
        eventQueue.async { [weak self] in
            guard let self, !self.isDestroyed, let mpv = self.mpv else { return }
            while let evRaw = self.lib.waitEvent(mpv, 0) {
                let ev = evRaw.assumingMemoryBound(to: MPVLibrary.MPVEvent.self).pointee
                if ev.event_id == MPVLibrary.eventNone { break }
                switch ev.event_id {
                case MPVLibrary.eventFileLoaded:
                    var subCount = 0
                    var audioCount = 0
                    var count: Int64 = 0
                    if self.lib.getProperty(mpv, "track-list/count", MPVLibrary.formatInt64, &count) >= 0 {
                        for i in 0..<Int(count) {
                            var cStr: UnsafeMutablePointer<CChar>?
                            if self.lib.getProperty(mpv, "track-list/\(i)/type", MPVLibrary.formatString, &cStr) >= 0,
                               let cStr {
                                let t = String(cString: cStr)
                                if t == "sub" { subCount += 1 }
                                else if t == "audio" { audioCount += 1 }
                            }
                        }
                    }
                    let hasSubs = subCount > 0
                    let hasMultiAudio = audioCount > 1
                    DispatchQueue.main.async {
                        self.setNeedsDisplay()
                        self.onTracksInfo?(hasSubs, hasMultiAudio)
                        self.onFileLoaded?()
                    }
                case MPVLibrary.eventVideoReconfig, MPVLibrary.eventPlaybackRestart:
                    DispatchQueue.main.async { self.setNeedsDisplay() }
                case MPVLibrary.eventEndFile:
                    DispatchQueue.main.async { self.onEndReached?() }
                case MPVLibrary.eventPropertyChange:
                    guard let propPtr = ev.data?.assumingMemoryBound(to: MPVLibrary.MPVEventProperty.self) else { break }
                    let prop = propPtr.pointee
                    if ev.reply_userdata == 1, prop.format == MPVLibrary.formatDouble, let d = prop.data {
                        let val = d.assumingMemoryBound(to: Double.self).pointee
                        DispatchQueue.main.async { self.onTimeUpdate?(val) }
                    } else if ev.reply_userdata == 2, prop.format == MPVLibrary.formatDouble, let d = prop.data {
                        let val = d.assumingMemoryBound(to: Double.self).pointee
                        DispatchQueue.main.async { self.onDurationUpdate?(val) }
                    } else if ev.reply_userdata == 3, prop.format == MPVLibrary.formatFlag, let d = prop.data {
                        let paused = d.assumingMemoryBound(to: Int32.self).pointee != 0
                        DispatchQueue.main.async { self.onPauseChange?(paused) }
                    } else if ev.reply_userdata == 4, prop.format == MPVLibrary.formatFlag, let d = prop.data {
                        let eof = d.assumingMemoryBound(to: Int32.self).pointee != 0
                        if eof {
                            DispatchQueue.main.async { self.onEndReached?() }
                        }
                    }
                default:
                    break
                }
            }
        }
    }

    // MARK: - CAOpenGLLayer

    override func copyCGLPixelFormat(forDisplayMask mask: UInt32) -> CGLPixelFormatObj {
        let attrs: [CGLPixelFormatAttribute] = [
            kCGLPFAOpenGLProfile, CGLPixelFormatAttribute(kCGLOGLPVersion_3_2_Core.rawValue),
            kCGLPFADoubleBuffer,
            kCGLPFAAccelerated,
            kCGLPFASupportsAutomaticGraphicsSwitching,
            CGLPixelFormatAttribute(0)
        ]
        var pix: CGLPixelFormatObj?
        var npix: GLint = 0
        CGLChoosePixelFormat(attrs, &pix, &npix)
        return pix ?? super.copyCGLPixelFormat(forDisplayMask: mask)
    }

    override func copyCGLContext(forPixelFormat pixelFormat: CGLPixelFormatObj) -> CGLContextObj {
        let ctx = super.copyCGLContext(forPixelFormat: pixelFormat)
        CGLSetCurrentContext(ctx)
        ensureRenderContext()
        return ctx
    }

    private func ensureRenderContext() {
        guard renderCtx == nil, let mpv else { return }
        let apiType = strdup("opengl")
        defer { free(apiType) }

        var initParams = MPVLibrary.MPVOpenGLInitParams(
            get_proc_address: mpvGetGLProcAddress,
            get_proc_address_ctx: nil
        )
        withUnsafeMutablePointer(to: &initParams) { initPtr in
            var params = [
                MPVLibrary.MPVRenderParam(type: MPVLibrary.renderParamAPIType, data: apiType),
                MPVLibrary.MPVRenderParam(type: MPVLibrary.renderParamOpenGLInitParams, data: initPtr),
                MPVLibrary.MPVRenderParam(type: MPVLibrary.renderParamInvalid, data: nil)
            ]
            var ctx: MPVLibrary.MPVRenderContext?
            let res = params.withUnsafeMutableBufferPointer { buf in
                lib.renderContextCreate(&ctx, mpv, buf.baseAddress)
            }
            if res >= 0, let ctx {
                self.renderCtx = ctx
                let selfPtr = Unmanaged.passUnretained(self).toOpaque()
                lib.renderContextSetUpdateCallback(ctx, mpvRenderUpdateCallback, selfPtr)
            }
        }
    }

    override func draw(inCGLContext ctx: CGLContextObj, pixelFormat pf: CGLPixelFormatObj, forLayerTime t: CFTimeInterval, displayTime ts: UnsafePointer<CVTimeStamp>?) {
        CGLSetCurrentContext(ctx)
        ensureRenderContext()

        var fbo: GLint = 0
        glGetIntegerv(GLenum(GL_FRAMEBUFFER_BINDING), &fbo)
        var dims: [GLint] = [0, 0, 0, 0]
        glGetIntegerv(GLenum(GL_VIEWPORT), &dims)

        let w = dims[2] > 0 ? dims[2] : Int32(bounds.width * contentsScale)
        let h = dims[3] > 0 ? dims[3] : Int32(bounds.height * contentsScale)

        if let renderCtx, w > 0, h > 0 {
            var mpvFBO = MPVLibrary.MPVOpenGLFBO(fbo: fbo, w: w, h: h, internal_format: 0)
            var flipY: Int32 = 1
            var block: Int32 = 0
            withUnsafeMutablePointer(to: &mpvFBO) { fboPtr in
                withUnsafeMutablePointer(to: &flipY) { flipPtr in
                    withUnsafeMutablePointer(to: &block) { blockPtr in
                        var params = [
                            MPVLibrary.MPVRenderParam(type: MPVLibrary.renderParamOpenGLFBO, data: fboPtr),
                            MPVLibrary.MPVRenderParam(type: MPVLibrary.renderParamFlipY, data: flipPtr),
                            MPVLibrary.MPVRenderParam(type: MPVLibrary.renderParamBlockForTargetTime, data: blockPtr),
                            MPVLibrary.MPVRenderParam(type: MPVLibrary.renderParamInvalid, data: nil)
                        ]
                        _ = params.withUnsafeMutableBufferPointer { buf in
                            lib.renderContextRender(renderCtx, buf.baseAddress)
                        }
                    }
                }
            }
        } else {
            glClearColor(0, 0, 0, 1)
            glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
        }
        super.draw(inCGLContext: ctx, pixelFormat: pf, forLayerTime: t, displayTime: ts)
    }
}
