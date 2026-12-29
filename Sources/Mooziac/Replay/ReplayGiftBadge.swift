import AppKit
import QuartzCore

/// Vector-drawn **gift-wrapped Mooziac icon** that stays razor-sharp at 18×18pt menubar
/// size as well as Retina Hub/share sizes — crimson & gold satin ribbon cross, sculpted
/// double bow, and glossy wrap sheen over the clean Mooziac mark.
public enum ReplayGiftBadge {
    public static func makeMenuBarImage(size: CGFloat = 18) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let s = size / 18.0

            // Rounded gift-box base with rich crimson satin gradient
            let boxRect = NSRect(x: 1.5 * s, y: 1.0 * s, width: 15.0 * s, height: 13.5 * s)
            let boxPath = NSBezierPath(roundedRect: boxRect, xRadius: 3.2 * s, yRadius: 3.2 * s)
            let bgGrad = NSGradient(
                colors: [
                    NSColor(srgbRed: 1.00, green: 0.27, blue: 0.40, alpha: 1.0),
                    NSColor(srgbRed: 0.78, green: 0.04, blue: 0.20, alpha: 1.0)
                ]
            )
            bgGrad?.draw(in: boxPath, angle: -45)

            // Crisp satin gold ribbon cross
            NSGraphicsContext.saveGraphicsState()
            boxPath.addClip()
            let gold = NSColor(srgbRed: 1.00, green: 0.85, blue: 0.42, alpha: 1.0)
            gold.setFill()
            NSRect(x: 7.7 * s, y: 1.0 * s, width: 2.6 * s, height: 13.5 * s).fill()
            NSRect(x: 1.5 * s, y: 6.5 * s, width: 15.0 * s, height: 2.5 * s).fill()

            // Subtle glossy diagonal sheen
            let sheen = NSGradient(
                colors: [
                    NSColor.white.withAlphaComponent(0.32),
                    NSColor.white.withAlphaComponent(0.0)
                ]
            )
            sheen?.draw(in: boxRect, angle: 35)
            NSGraphicsContext.restoreGraphicsState()

            // Sculpted top bow loops
            let bowStroke = NSColor(srgbRed: 1.00, green: 0.87, blue: 0.48, alpha: 1.0)
            bowStroke.setStroke()

            let leftLoop = NSBezierPath()
            leftLoop.lineWidth = 1.65 * s
            leftLoop.lineCapStyle = .round
            leftLoop.move(to: NSPoint(x: 9.0 * s, y: 14.2 * s))
            leftLoop.curve(
                to: NSPoint(x: 9.0 * s, y: 14.2 * s),
                controlPoint1: NSPoint(x: 4.5 * s, y: 18.2 * s),
                controlPoint2: NSPoint(x: 3.8 * s, y: 13.4 * s)
            )
            leftLoop.stroke()

            let rightLoop = NSBezierPath()
            rightLoop.lineWidth = 1.65 * s
            rightLoop.lineCapStyle = .round
            rightLoop.move(to: NSPoint(x: 9.0 * s, y: 14.2 * s))
            rightLoop.curve(
                to: NSPoint(x: 9.0 * s, y: 14.2 * s),
                controlPoint1: NSPoint(x: 13.5 * s, y: 18.2 * s),
                controlPoint2: NSPoint(x: 14.2 * s, y: 13.4 * s)
            )
            rightLoop.stroke()

            // Bright gold knot center
            NSColor(srgbRed: 1.0, green: 0.95, blue: 0.72, alpha: 1.0).setFill()
            NSBezierPath(ovalIn: NSRect(x: 7.6 * s, y: 12.9 * s, width: 2.8 * s, height: 2.6 * s)).fill()

            return true
        }
        img.isTemplate = false
        return img
    }

    /// Plays a gentle drop-in bounce on the menubar button when Replay '26 becomes ready.
    public static func animateDrop(on button: NSStatusBarButton) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        button.wantsLayer = true
        guard let layer = button.layer else { return }

        let drop = CAKeyframeAnimation(keyPath: "transform.translation.y")
        drop.values = [10, -2.5, 1.2, -0.6, 0]
        drop.keyTimes = [0, 0.36, 0.58, 0.78, 1.0]
        drop.duration = 0.72
        drop.timingFunction = CAMediaTimingFunction(name: .easeOut)

        let wobble = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        wobble.values = [0, -0.18, 0.14, -0.08, 0.04, 0]
        wobble.keyTimes = [0, 0.25, 0.45, 0.65, 0.82, 1.0]
        wobble.duration = 0.78

        let group = CAAnimationGroup()
        group.animations = [drop, wobble]
        group.duration = 0.82
        layer.add(group, forKey: "replayGiftDrop")
    }
}
