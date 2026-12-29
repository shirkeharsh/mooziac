import AppKit
import AVFoundation
import CryptoKit
import ImageIO

enum NativeTheme {
    static var glassFill = NSColor(white: 1, alpha: 0.07)
    static var glassStrongFill = NSColor(white: 1, alpha: 0.14)
    static var glassBorder = NSColor(white: 1, alpha: 0.14)
    static var textPrimary = NSColor.white
    static var textSecondary = NSColor(white: 1, alpha: 0.66)
    static var youtubeRed = NSColor.controlAccentColor

    /// Syncs YouTube's native glass interface to Mooziac's exact active GlassPalette theme.
    static func apply(
        isLight: Bool,
        accent: NSColor,
        glassFill: NSColor? = nil,
        glassStrongFill: NSColor? = nil,
        glassBorder: NSColor? = nil,
        textPrimary: NSColor? = nil,
        textSecondary: NSColor? = nil
    ) {
        self.glassFill = glassFill ?? (isLight ? NSColor.black.withAlphaComponent(0.045) : NSColor(white: 1, alpha: 0.07))
        self.glassStrongFill = glassStrongFill ?? (isLight ? NSColor.black.withAlphaComponent(0.09) : NSColor(white: 1, alpha: 0.14))
        self.glassBorder = glassBorder ?? (isLight ? NSColor.black.withAlphaComponent(0.10) : NSColor(white: 1, alpha: 0.14))
        self.textPrimary = textPrimary ?? (isLight ? NSColor.labelColor : .white)
        self.textSecondary = textSecondary ?? (isLight ? NSColor.secondaryLabelColor : NSColor(white: 1, alpha: 0.66))
        self.youtubeRed = accent
    }
}

/// Frosted-looking rounded panel: soft white fill + hairline border over the gradient backdrop.
class GlassView: NSView {
    private let pill: Bool
    private let radius: CGFloat

    init(cornerRadius: CGFloat = 22, pill: Bool = false, fill: NSColor = NativeTheme.glassFill) {
        self.radius = cornerRadius
        self.pill = pill
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.backgroundColor = fill.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NativeTheme.glassBorder.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setFill(_ color: NSColor) {
        layer?.backgroundColor = color.cgColor
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = pill ? bounds.height / 2 : radius
    }
}

/// Deep indigo → purple gradient with a pink glow bottom-right and a blue glow top-left.
final class GradientBackdropView: NSView {
    private let base = CAGradientLayer()
    private let pinkGlow = CAGradientLayer()
    private let blueGlow = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        base.colors = [
            NSColor(white: 0.08, alpha: 1).cgColor,
            NSColor(white: 0.11, alpha: 1).cgColor,
            NSColor(white: 0.14, alpha: 1).cgColor
        ]
        base.startPoint = CGPoint(x: 0, y: 1)
        base.endPoint = CGPoint(x: 1, y: 0)

        for (glow, color) in [(pinkGlow, NSColor(white: 1.0, alpha: 0.06)),
                              (blueGlow, NSColor(white: 1.0, alpha: 0.04))] {
            glow.type = .radial
            glow.colors = [color.cgColor, color.withAlphaComponent(0).cgColor]
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1, y: 1)
        }

        layer?.addSublayer(base)
        layer?.addSublayer(blueGlow)
        layer?.addSublayer(pinkGlow)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.frame = bounds
        let size = max(bounds.width, bounds.height) * 1.1
        pinkGlow.frame = CGRect(x: bounds.maxX - size / 2, y: bounds.minY - size / 2, width: size, height: size)
        blueGlow.frame = CGRect(x: bounds.minX - size / 2, y: bounds.maxY - size / 2, width: size, height: size)
        CATransaction.commit()
    }
}

/// Thin rounded progress bar (red fill) used on thumbnails and the hero card.
final class ProgressBarView: NSView {
    var progress: Double = 0 {
        didSet { needsLayout = true }
    }
    var fillColor: NSColor = NativeTheme.youtubeRed {
        didSet { fillLayer.backgroundColor = fillColor.cgColor }
    }
    private let fillLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.25).cgColor
        fillLayer.backgroundColor = fillColor.cgColor
        layer?.addSublayer(fillLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.cornerRadius = bounds.height / 2
        fillLayer.frame = CGRect(x: 0, y: 0, width: bounds.width * CGFloat(min(max(progress, 0), 1)), height: bounds.height)
        CATransaction.commit()
    }
}

/// Aspect-fill image view backed by a layer (NSImageView can't aspect-fill).
final class ThumbnailView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private let imageLayer = CALayer()
    private(set) var representedURL: URL?

    init(cornerRadius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) { return }
        onHoverChanged?(false)
    }

    func setURL(_ url: URL?, fallbackURL: URL? = nil, maxPixelSize: Int = 960) {
        representedURL = url
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = nil
        CATransaction.commit()
        guard let url else {
            if let fallbackURL { setURL(fallbackURL, fallbackURL: nil, maxPixelSize: maxPixelSize) }
            return
        }
        ImageLoader.shared.load(url, maxPixelSize: maxPixelSize) { [weak self] image in
            guard let self, self.representedURL == url else { return }
            if let image {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.imageLayer.contents = image
                CATransaction.commit()
            } else if let fallbackURL, fallbackURL != url {
                self.setURL(fallbackURL, fallbackURL: nil, maxPixelSize: maxPixelSize)
            }
        }
    }
}

private final class CGImageBox {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

/// Tiny in-memory image cache that downsamples while decoding to keep memory low.
final class ImageLoader {
    static let shared = ImageLoader()

    private let cache = NSCache<NSURL, CGImageBox>()
    private var inflight: [URL: [(CGImage?) -> Void]] = [:]
    private let localThumbQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "app.mooziac.localThumb"
        q.maxConcurrentOperationCount = 2
        return q
    }()

    private init() {
        cache.countLimit = 300
    }

    func load(_ url: URL, maxPixelSize: Int, completion: @escaping (CGImage?) -> Void) {
        if let box = cache.object(forKey: url as NSURL) {
            completion(box.image)
            return
        }
        if inflight[url] != nil {
            inflight[url]?.append(completion)
            return
        }
        inflight[url] = [completion]

        if url.isFileURL {
            localThumbQueue.addOperation { [weak self] in
                var decoded = Self.cachedDiskThumbnail(for: url, maxPixelSize: maxPixelSize)
                if decoded == nil {
                    let asset = AVURLAsset(url: url)
                    let generator = AVAssetImageGenerator(asset: asset)
                    generator.appliesPreferredTrackTransform = true
                    generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
                    generator.requestedTimeToleranceBefore = .positiveInfinity
                    generator.requestedTimeToleranceAfter = .positiveInfinity
                    let time = CMTime(seconds: 0.5, preferredTimescale: 600)
                    decoded = try? generator.copyCGImage(at: time, actualTime: nil)
                }
                if decoded == nil {
                    decoded = Self.ffmpegThumbnail(for: url, maxPixelSize: maxPixelSize)
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let decoded { self.cache.setObject(CGImageBox(decoded), forKey: url as NSURL) }
                    let callbacks = self.inflight.removeValue(forKey: url) ?? []
                    callbacks.forEach { $0(decoded) }
                }
            }
            return
        }

        URLSession.shared.dataTask(with: url) { [weak self] data, response, _ in
            var decoded: CGImage?
            let statusOK = (response as? HTTPURLResponse).map { (200...299).contains($0.statusCode) } ?? true
            if statusOK, let data, let source = CGImageSourceCreateWithData(data as CFData, nil) {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                    kCGImageSourceCreateThumbnailWithTransform: true
                ]
                decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if let decoded { self.cache.setObject(CGImageBox(decoded), forKey: url as NSURL) }
                let callbacks = self.inflight.removeValue(forKey: url) ?? []
                callbacks.forEach { $0(decoded) }
            }
        }.resume()
    }
    private static func diskThumbURL(for url: URL) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Mooziac/Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let digest = SHA256.hash(data: Data(url.path.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("\(hex).jpg")
    }

    private static func cachedDiskThumbnail(for url: URL, maxPixelSize: Int) -> CGImage? {
        let thumbURL = diskThumbURL(for: url)
        guard FileManager.default.fileExists(atPath: thumbURL.path),
              let source = CGImageSourceCreateWithURL(thumbURL as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func ffmpegThumbnail(for url: URL, maxPixelSize: Int) -> CGImage? {
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        guard let ffmpeg = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }
        let thumbURL = diskThumbURL(for: url)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpeg)
        proc.arguments = [
            "-nostdin", "-y", "-ss", "1", "-i", url.path,
            "-frames:v", "1", "-update", "1",
            "-vf", "scale=\(min(maxPixelSize, 640)):-2",
            thumbURL.path
        ]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0,
                  let source = CGImageSourceCreateWithURL(thumbURL as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        } catch {
            return nil
        }
    }
}

/// Convenience for SF Symbols with fallbacks for older macOS versions.
func nativeSymbol(_ names: [String], pointSize: CGFloat = 16, weight: NSFont.Weight = .semibold) -> NSImage? {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
    for name in names {
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            return image
        }
    }
    return nil
}
