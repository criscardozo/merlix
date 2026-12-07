import AppKit

/// Settings › General › Panes.
enum PaneSettings {
    static let balanceKey = "paneAutoBalance"

    static func registerDefaults() {
        UserDefaults.merlix.register(defaults: [balanceKey: true])
    }

    static var balances: Bool { UserDefaults.merlix.bool(forKey: balanceKey) }
}

/// One session's terminals: a single surface, or a tree of split views with a
/// surface at each leaf. The host stays the same view for the session's whole
/// life, so the window can swap sessions without disturbing their splits.
final class PaneHost: NSView {
    init(_ surface: TerminalSurfaceView) {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        place(surface, in: self)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The pane shown alone over the others, which stay laid out underneath.
    private(set) weak var zoomed: TerminalSurfaceView?
    /// Holds the zoomed pane's place in the splits.
    private var zoomPlaceholder: NSView?

    var isZoomed: Bool { zoomed != nil }

    /// Called after panes open, close or zoom.
    var onLayoutChange: (() -> Void)?

    /// The single surface or the outermost split.
    private var root: NSView? { subviews.first { $0 !== zoomed } }

    /// Every surface, in reading order: left to right, top to bottom.
    var surfaces: [TerminalSurfaceView] { root.map(leaves) ?? [] }

    private func leaves(of view: NSView) -> [TerminalSurfaceView] {
        if view === zoomPlaceholder, let zoomed { return [zoomed] }
        if let surface = view as? TerminalSurfaceView { return [surface] }
        return view.subviews.flatMap(leaves)
    }

    func toggleZoom(_ surface: TerminalSurfaceView) {
        if isZoomed { unzoom() } else { zoom(surface) }
    }

    private func zoom(_ surface: TerminalSurfaceView) {
        guard surfaces.count > 1, let split = surface.superview as? NSSplitView, let root else { return }
        let hadFocus = window?.firstResponder === surface
        let placeholder = NSView()
        replace(surface, in: split, with: placeholder)
        root.isHidden = true
        place(surface, in: self)
        zoomed = surface
        zoomPlaceholder = placeholder
        if hadFocus { window?.makeFirstResponder(surface) }
        onLayoutChange?()
    }

    /// Puts the zoomed pane back in its place; any change to the splits starts with this.
    func unzoom() {
        guard let surface = zoomed, let placeholder = zoomPlaceholder, let split = placeholder.superview else { return }
        let hadFocus = window?.firstResponder === surface
        surface.removeFromSuperview()
        zoomed = nil
        zoomPlaceholder = nil
        replace(placeholder, in: split, with: surface)
        root?.isHidden = false
        if hadFocus { window?.makeFirstResponder(surface) }
        onLayoutChange?()
    }

    /// The pane beside `surface` and which side of it `surface` is on, so a
    /// closed pane can come back in the same place.
    func position(of surface: TerminalSurfaceView) -> (anchor: TerminalSurfaceView, direction: SplitDirection)? {
        guard let split = surface.superview as? NSSplitView,
              let index = split.arrangedSubviews.firstIndex(of: surface) else { return nil }
        let first = index == 0
        let siblingIndex = first ? index + 1 : index - 1
        guard split.arrangedSubviews.indices.contains(siblingIndex) else { return nil }
        let beside = leaves(of: split.arrangedSubviews[siblingIndex])
        guard let anchor = first ? beside.first : beside.last else { return nil }
        let direction: SplitDirection = split.isVertical ? (first ? .left : .right) : (first ? .up : .down)
        return (anchor, direction)
    }

    /// Beside a pane already split the same way, the new pane joins that row
    /// or column, so three panes side by side get a third each.
    func split(_ target: TerminalSurfaceView, adding surface: TerminalSurfaceView, direction: SplitDirection) {
        unzoom()
        guard let parent = target.superview else { return }
        let vertical = direction == .right || direction == .left
        let after = direction == .right || direction == .down
        if let split = parent as? PaneSplitView, split.isVertical == vertical,
           let index = split.arrangedSubviews.firstIndex(of: target) {
            // The two halves share the target's space; the other panes keep theirs.
            var extents = split.extents
            let half = max((extents[index] - split.dividerThickness) / 2, 0)
            extents[index] = half
            extents.insert(half, at: after ? index + 1 : index)
            surface.frame = target.frame
            split.insertArrangedSubview(surface, at: after ? index + 1 : index)
            split.adjustSubviews()
            split.setExtents(extents)
        } else {
            let split = PaneSplitView()
            split.isVertical = vertical
            replace(target, in: parent, with: split)
            for view in after ? [target, surface] : [surface, target] { split.addArrangedSubview(view) }
            split.layoutSubtreeIfNeeded()
            split.setExtents(Array(repeating: split.length / 2, count: 2))
        }
        if PaneSettings.balances { balance() }
        onLayoutChange?()
    }

    /// Takes a surface out; the pane before it (or after, for the first) grows into its space.
    func remove(_ surface: TerminalSurfaceView) {
        unzoom()
        guard let split = surface.superview as? PaneSplitView,
              let index = split.arrangedSubviews.firstIndex(of: surface) else { return }
        defer {
            if PaneSettings.balances { balance() }
            onLayoutChange?()
        }
        var extents = split.extents
        let freed = extents.remove(at: index) + split.dividerThickness
        split.removeArrangedSubview(surface)
        surface.removeFromSuperview()
        guard split.arrangedSubviews.count == 1, let survivor = split.arrangedSubviews.first,
              let parent = split.superview
        else {
            extents[max(index - 1, 0)] += freed
            split.adjustSubviews()
            split.setExtents(extents)
            return
        }
        split.removeArrangedSubview(survivor)
        survivor.removeFromSuperview()
        replace(split, in: parent, with: survivor)
    }

    /// Shares out the room in every split by how many panes sit side by side
    /// in each part. Splits whose dividers were dragged keep them, unless `all`.
    func balance(all: Bool = false) {
        func walk(_ view: NSView) {
            if let split = view as? PaneSplitView {
                if all { split.userSized = false }
                if !split.userSized {
                    split.setWeights(split.arrangedSubviews.map { Self.span(of: $0, across: split.isVertical) })
                }
            }
            view.subviews.forEach(walk)
        }
        if let root { walk(root) }
    }

    /// How many panes `view` holds side by side (`vertical`) or stacked.
    private static func span(of view: NSView, across vertical: Bool) -> Int {
        guard let split = view as? PaneSplitView else { return 1 }
        let spans = split.arrangedSubviews.map { span(of: $0, across: vertical) }
        return split.isVertical == vertical ? spans.reduce(0, +) : spans.max() ?? 1
    }

    /// The nearest surface in a direction from `surface`, or the previous or next in reading order.
    func neighbour(of surface: TerminalSurfaceView, toward target: SplitTarget) -> TerminalSurfaceView? {
        let all = surfaces
        guard all.count > 1, let index = all.firstIndex(of: surface) else { return nil }
        switch target {
        case .previous: return all[(index - 1 + all.count) % all.count]
        case .next: return all[(index + 1) % all.count]
        default: break
        }
        let from = convert(surface.bounds, from: surface)
        let candidates = all.filter { $0 !== surface }.compactMap { other -> (TerminalSurfaceView, CGFloat)? in
            let frame = convert(other.bounds, from: other)
            // NSView coordinates: y grows upwards.
            let inDirection = switch target {
            case .left: frame.maxX <= from.minX + 1
            case .right: frame.minX >= from.maxX - 1
            case .up: frame.minY >= from.maxY - 1
            case .down: frame.maxY <= from.minY + 1
            default: false
            }
            guard inDirection else { return nil }
            return (other, hypot(frame.midX - from.midX, frame.midY - from.midY))
        }
        return candidates.min { $0.1 < $1.1 }?.0
    }

    /// Moves the nearest divider that runs across `direction` by `amount` points.
    func resize(_ surface: TerminalSurfaceView, toward direction: SplitTarget, by amount: CGFloat) {
        unzoom()
        let vertical = direction == .left || direction == .right
        var child: NSView = surface
        while let split = child.superview as? PaneSplitView {
            if split.isVertical == vertical, let index = split.arrangedSubviews.firstIndex(of: child) {
                split.userSized = true
                defer { onLayoutChange?() }
                // Prefer the divider after this pane; the last pane uses the one before it.
                let divider = index < split.arrangedSubviews.count - 1 ? index : index - 1
                let frame = split.arrangedSubviews[divider].frame
                let edge = vertical ? frame.maxX : frame.maxY
                let grows = direction == .right || direction == .up
                split.setPosition(edge + (grows == vertical ? amount : -amount), ofDividerAt: divider)
                return
            }
            child = split
        }
    }

    /// Balances every split, also those sized by hand.
    func equalize() {
        balance(all: true)
        onLayoutChange?()
    }

    private func replace(_ old: NSView, in parent: NSView, with new: NSView) {
        if let split = parent as? NSSplitView, let index = split.arrangedSubviews.firstIndex(of: old) {
            // Take over the old pane's space; NSSplitView keeps a new view's own size.
            new.frame = old.frame
            split.removeArrangedSubview(old)
            old.removeFromSuperview()
            split.insertArrangedSubview(new, at: index)
            split.adjustSubviews()
        } else {
            old.removeFromSuperview()
            place(new, in: parent)
        }
    }

    private func place(_ view: NSView, in parent: NSView) {
        view.frame = parent.bounds
        view.autoresizingMask = [.width, .height]
        parent.addSubview(view)
    }
}

final class PaneSplitView: NSSplitView {
    /// A divider was dragged (or moved with resize_split), so balancing leaves this split alone.
    var userSized = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        dividerStyle = .thin
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var dividerColor: NSColor { .separatorColor }

    /// Each pane's width (side by side) or height (stacked).
    var extents: [CGFloat] {
        arrangedSubviews.map { isVertical ? $0.frame.width : $0.frame.height }
    }

    /// The room the panes share, without the dividers.
    var length: CGFloat {
        (isVertical ? bounds.width : bounds.height) - dividerThickness * CGFloat(max(arrangedSubviews.count - 1, 0))
    }

    func setWeights(_ weights: [Int]) {
        let total = CGFloat(weights.reduce(0, +))
        guard total > 0 else { return }
        setExtents(weights.map { length * CGFloat($0) / total })
    }

    func setExtents(_ extents: [CGFloat]) {
        guard extents.count == arrangedSubviews.count, extents.count > 1 else { return }
        var positions: [CGFloat] = []
        var position: CGFloat = 0
        for extent in extents.dropLast() {
            position += extent
            positions.append(position.rounded())
            position += dividerThickness
        }
        // A divider cannot pass its neighbours: going forwards and then back
        // reaches every position whichever way the dividers move.
        for (index, position) in positions.enumerated() { setPosition(position, ofDividerAt: index) }
        for (index, position) in positions.enumerated().reversed() { setPosition(position, ofDividerAt: index) }
    }

    /// Dividers are dragged here; the panes cover the rest.
    override func mouseDown(with event: NSEvent) {
        let before = extents
        super.mouseDown(with: event)
        guard extents != before else { return }
        userSized = true
        var view: NSView? = superview
        while let current = view, !(current is PaneHost) { view = current.superview }
        (view as? PaneHost)?.onLayoutChange?()
    }
}
