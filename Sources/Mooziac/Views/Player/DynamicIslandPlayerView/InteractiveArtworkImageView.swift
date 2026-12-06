import AppKit
import QuartzCore

final class InteractiveArtworkImageView: NSImageView {
    var onClick: (() -> Void)?
    var onTwoFingerTap: (() -> Void)?
    var onMouseMove: (() -> Void)?
    private var trackingArea: NSTrackingArea?
    private var twoFingerTouchStartTime: TimeInterval?
    private var twoFingerTouchStartPositions: [ObjectIdentifier: NSPoint] = [:]
    private var lastTwoFingerTriggerTime: CFTimeInterval = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        // Album artwork is square, but artwork from some providers is not. Fit
        // the complete image in its bounds instead of silently cropping it.
        layer?.contentsGravity = .resizeAspect
        imageScaling = .scaleProportionallyUpOrDown
        allowedTouchTypes = [.indirect]
        wantsRestingTouches = false
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .cursorUpdate],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseMove?()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMouseMove?()
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        animateBounce()
        onClick?()
    }

    override func rightMouseDown(with event: NSEvent) {
        triggerTwoFingerTap()
    }

    override func touchesBegan(with event: NSEvent) {
        let touches = event.touches(matching: .touching, in: self)
        if touches.count == 2 {
            twoFingerTouchStartTime = event.timestamp
            twoFingerTouchStartPositions = Dictionary(uniqueKeysWithValues: touches.map { (ObjectIdentifier($0.identity), $0.normalizedPosition) })
        } else {
            twoFingerTouchStartTime = nil
            twoFingerTouchStartPositions.removeAll()
        }
        super.touchesBegan(with: event)
    }

    override func touchesEnded(with event: NSEvent) {
        if let startT = twoFingerTouchStartTime, (event.timestamp - startT) < 0.35 {
            let remaining = event.touches(matching: .touching, in: self)
            if remaining.isEmpty {
                let ended = event.touches(matching: .ended, in: self)
                let movedFar = ended.contains { t in
                    guard let startPos = twoFingerTouchStartPositions[ObjectIdentifier(t.identity)] else { return false }
                    let dx = abs(t.normalizedPosition.x - startPos.x)
                    let dy = abs(t.normalizedPosition.y - startPos.y)
                    return dx > 0.06 || dy > 0.06
                }
                twoFingerTouchStartTime = nil
                twoFingerTouchStartPositions.removeAll()
                if !movedFar {
                    triggerTwoFingerTap()
                }
            }
        }
        super.touchesEnded(with: event)
    }

    override func touchesCancelled(with event: NSEvent) {
        twoFingerTouchStartTime = nil
        twoFingerTouchStartPositions.removeAll()
        super.touchesCancelled(with: event)
    }

    private func triggerTwoFingerTap() {
        let now = CACurrentMediaTime()
        guard (now - lastTwoFingerTriggerTime) > 0.35 else { return }
        lastTwoFingerTriggerTime = now
        animateBounce()
        onTwoFingerTap?()
    }

    func animateBounce() {
        guard let layer = self.layer else { return }
        let anim = CAKeyframeAnimation(keyPath: "transform.scale")
        anim.values = [1.0, 0.92, 1.05, 1.0]
        anim.keyTimes = [0.0, 0.3, 0.7, 1.0]
        anim.duration = 0.22
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(anim, forKey: "artworkBounce")
    }
}
