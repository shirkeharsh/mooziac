import AppKit

/// Fixed-height list that only keeps the rows near the visible area alive.
/// A 6000-song playlist costs about the same memory as a 30-song one.
final class VirtualRowListView: NSView {
    private let count: Int
    private let rowHeight: CGFloat
    private let makeRow: (Int) -> NSView
    private var live: [Int: NSView] = [:]
    private var scrollObserver: NSObjectProtocol?
    private let overscan = 8

    override var isFlipped: Bool { true }

    init(count: Int, rowHeight: CGFloat = 48, makeRow: @escaping (Int) -> NSView) {
        self.count = count
        self.rowHeight = rowHeight
        self.makeRow = makeRow
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: CGFloat(count) * rowHeight).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
    }

    private func stopObserving() {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopObserving()
        guard window != nil, let clip = enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
        ) { [weak self] _ in self?.tile() }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        tile()
    }

    private func tile() {
        guard count > 0, bounds.width > 0, let clip = enclosingScrollView?.contentView else { return }
        let visible = convert(clip.bounds, from: clip).intersection(bounds)

        var wanted = 0..<0
        if !visible.isEmpty {
            let first = max(0, Int(visible.minY / rowHeight) - overscan)
            let last = min(count, Int((visible.maxY / rowHeight).rounded(.up)) + overscan)
            if first < last { wanted = first..<last }
        }

        for (index, row) in live where !wanted.contains(index) {
            row.removeFromSuperview()
            live[index] = nil
        }
        for index in wanted {
            let frame = NSRect(x: 0, y: CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight)
            if let row = live[index] {
                if row.frame != frame { row.frame = frame }
            } else {
                let row = makeRow(index)
                row.translatesAutoresizingMaskIntoConstraints = true
                row.frame = frame
                addSubview(row)
                live[index] = row
            }
        }
    }
}
