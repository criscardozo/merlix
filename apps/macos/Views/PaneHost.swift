import AppKit

/// Settings › General › Panes.
enum PaneSettings {
    static let balanceKey = "paneAutoBalance"
    static let highlightKey = "paneHighlight"
    static let dimKey = "paneDimInactive"
    static let dimAmountKey = "paneDimAmount"

    static func registerDefaults() {
        UserDefaults.merlix.register(defaults: [balanceKey: true, highlightKey: true, dimKey: true, dimAmountKey: 0.3])
    }

    static var balances: Bool { UserDefaults.merlix.bool(forKey: balanceKey) }
}

/// A session's panes as saved in workspace.json. A leaf is a pane and its
/// folder; a split holds its parts side by side (`vertical`) or stacked, with
/// each part's share of the room. Every field is optional, so a file missing
/// any of them still loads.
struct PaneLayout: Codable, Equatable {
    var directory: String?
    /// The session's own pane, where its command runs.
    var main: Bool?
    var focused: Bool?
    var vertical: Bool?
    var children: [PaneLayout]?
    var fractions: [Double]?
    var userSized: Bool?

    var leafCount: Int {
        guard let children, !children.isEmpty else { return 1 }
        return children.reduce(0) { $0 + $1.leafCount }
    }

    fileprivate var hasMain: Bool {
        main == true || (children ?? []).contains { $0.hasMain }
    }

    fileprivate func markingFirstPaneMain() -> PaneLayout {
        var copy = self
        if let children, !children.isEmpty {
            copy.children?[0] = children[0].markingFirstPaneMain()
        } else {
            copy.main = true
        }
        return copy
    }
}

/// One session's terminals: a single surface, or a tree of split views with a
/// surface at each leaf. The host stays the same view for the session's whole
/// life, so the window can swap sessions without disturbing their splits.
final class PaneHost: NSView {
    /// Draws the active pane's edge and dims the others, above every pane.
    private let overlay = PaneOverlay()

    init(_ surface: TerminalSurfaceView) {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.host = self
        addSubview(overlay)
        place(surface, in: self)
    }

    /// The pane with focus, for the highlight; the first pane when unset.
    weak var active: TerminalSurfaceView? {
        didSet { overlay.needsDisplay = true }
    }

    fileprivate var highlighted: TerminalSurfaceView? {
        let all = surfaces
        return active.flatMap { all.contains($0) ? $0 : nil } ?? all.first
    }

    /// The panes on show: all of them, or the zoomed one.
    fileprivate var visibleSurfaces: [TerminalSurfaceView] {
        zoomed.map { [$0] } ?? surfaces
    }

    func refreshHighlight() {
        overlay.needsDisplay = true
    }

    private func layoutChanged() {
        overlay.needsDisplay = true
        onLayoutChange?()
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
    private var root: NSView? { subviews.first { $0 !== zoomed && $0 !== overlay } }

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
        layoutChanged()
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
        layoutChanged()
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
        layoutChanged()
    }

    /// Takes a surface out; the pane before it (or after, for the first) grows into its space.
    func remove(_ surface: TerminalSurfaceView) {
        unzoom()
        guard let split = surface.superview as? PaneSplitView,
              let index = split.arrangedSubviews.firstIndex(of: surface) else { return }
        defer {
            if PaneSettings.balances { balance() }
            layoutChanged()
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
        // Taking the survivor out of the window drops its keyboard focus.
        let responder = window?.firstResponder as? NSView
        let hadFocus = responder?.isDescendant(of: survivor) == true
        split.removeArrangedSubview(survivor)
        survivor.removeFromSuperview()
        replace(split, in: parent, with: survivor)
        if let inner = survivor as? PaneSplitView { flatten(inner) }
        if hadFocus, let responder { window?.makeFirstResponder(responder) }
    }

    /// A split left inside one of the same orientation joins it, so its panes
    /// share that row or column like any others.
    private func flatten(_ inner: PaneSplitView) {
        guard let outer = inner.superview as? PaneSplitView, outer.isVertical == inner.isVertical,
              let index = outer.arrangedSubviews.firstIndex(of: inner) else { return }
        var extents = outer.extents
        extents.replaceSubrange(index...index, with: inner.extents)
        let children = inner.arrangedSubviews
        outer.removeArrangedSubview(inner)
        inner.removeFromSuperview()
        for (offset, child) in children.enumerated() {
            child.removeFromSuperview()
            outer.insertArrangedSubview(child, at: index + offset)
        }
        outer.userSized = outer.userSized || inner.userSized
        outer.adjustSubviews()
        outer.setExtents(extents)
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
                defer { layoutChanged() }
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
        layoutChanged()
    }

    // MARK: Saving and restoring

    /// The panes as they are now, or nil for a single pane. A zoomed pane is saved in its place.
    func layout(main: TerminalSurfaceView?, focused: TerminalSurfaceView?) -> PaneLayout? {
        guard surfaces.count > 1, let root else { return nil }
        func describe(_ view: NSView) -> PaneLayout {
            if let split = view as? PaneSplitView {
                let extents = split.extents
                let total = extents.reduce(0, +)
                return PaneLayout(
                    vertical: split.isVertical,
                    children: split.arrangedSubviews.map(describe),
                    fractions: total > 0 ? extents.map { (Double($0 / total) * 10_000).rounded() / 10_000 } : nil,
                    userSized: split.userSized ? true : nil)
            }
            let surface = view === zoomPlaceholder ? zoomed : view as? TerminalSurfaceView
            return PaneLayout(
                directory: surface?.currentDirectory,
                main: surface === main ? true : nil,
                focused: surface === focused && surface !== main ? true : nil)
        }
        return describe(root)
    }

    /// Lays out saved panes around `main`, which must be this host's only pane.
    /// `makePane` opens a shell in a folder. Returns the pane that had focus.
    @discardableResult
    func restore(
        _ saved: PaneLayout, main: TerminalSurfaceView, makePane: (String?) -> TerminalSurfaceView
    ) -> TerminalSurfaceView? {
        guard saved.leafCount > 1, surfaces == [main] else { return nil }
        let layout = saved.hasMain ? saved : saved.markingFirstPaneMain()
        var mainPlaced = false
        var focus: TerminalSurfaceView?
        var splits: [(PaneSplitView, [Double]?)] = []
        func build(_ node: PaneLayout) -> NSView {
            let children = node.children ?? []
            if children.count == 1 { return build(children[0]) }
            if children.count > 1 {
                let split = PaneSplitView()
                split.isVertical = node.vertical ?? true
                split.userSized = node.userSized ?? false
                splits.append((split, node.fractions))
                for child in children { split.addArrangedSubview(build(child)) }
                return split
            }
            let surface: TerminalSurfaceView
            if node.main == true, !mainPlaced {
                mainPlaced = true
                surface = main
            } else {
                surface = makePane(node.directory)
            }
            if node.focused == true { focus = surface }
            return surface
        }
        main.removeFromSuperview()
        place(build(layout), in: self)
        // Outermost first, so each split shares out room its parent has already given it.
        for (split, fractions) in splits {
            split.adjustSubviews()
            if let fractions, fractions.count == split.arrangedSubviews.count, fractions.allSatisfy({ $0 >= 0 }),
               fractions.reduce(0, +) > 0 {
                let total = fractions.reduce(0, +)
                split.setExtents(fractions.map { split.length * CGFloat($0 / total) })
            } else {
                split.setWeights(split.arrangedSubviews.map { Self.span(of: $0, across: split.isVertical) })
            }
        }
        layoutChanged()
        return focus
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
        parent.addSubview(view, positioned: .below, relativeTo: parent === self ? overlay : nil)
    }
}

final class PaneSplitView: NSSplitView {
    /// A divider was dragged (or moved with resize_split), so balancing leaves this split alone.
    var userSized = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        dividerStyle = .thin
        // Also during a divider drag, which moves no divider through setPosition.
        NotificationCenter.default.addObserver(
            self, selector: #selector(didResizeSubviews), name: NSSplitView.didResizeSubviewsNotification, object: self)
    }

    @objc private func didResizeSubviews(_ notification: Notification) {
        host?.refreshHighlight()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var dividerColor: NSColor { .separatorColor }

    private var host: PaneHost? {
        var view = superview
        while let current = view, !(current is PaneHost) { view = current.superview }
        return view as? PaneHost
    }

    /// Each pane's share of the room, as last set; kept to survive a squeeze to nothing.
    private var shares: [CGFloat]?

    private func rememberShares() {
        let current = extents
        let total = current.reduce(0, +)
        guard length > 20, total > 0 else { return }
        shares = current.map { $0 / total }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        // A host shown before its window is laid out starts with no size, and
        // growing from nothing would share the room out equally.
        let oldLength = isVertical ? oldSize.width : oldSize.height
        if oldLength < 20, length > 20, let shares, shares.count == arrangedSubviews.count {
            setExtents(shares.map { $0 * length })
        }
        host?.refreshHighlight()
    }

    override func setPosition(_ position: CGFloat, ofDividerAt dividerIndex: Int) {
        super.setPosition(position, ofDividerAt: dividerIndex)
        rememberShares()
        host?.refreshHighlight()
    }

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
        rememberShares()
        userSized = true
        host?.onLayoutChange?()
    }
}

/// Above the panes: a thin accent edge round the active one and a veil of the
/// terminal's background over the rest. Clicks go through to the panes.
private final class PaneOverlay: NSView {
    weak var host: PaneHost?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let host, let active = host.highlighted else { return }
        let panes = host.visibleSurfaces
        guard panes.count > 1 else { return }
        let defaults = UserDefaults.merlix
        if defaults.bool(forKey: PaneSettings.dimKey) {
            let background = GhosttyRuntime.shared.background
            NSColor(srgbRed: background.red, green: background.green, blue: background.blue,
                    alpha: defaults.double(forKey: PaneSettings.dimAmountKey)).setFill()
            for pane in panes where pane !== active {
                NSBezierPath(rect: convert(pane.bounds, from: pane)).fill()
            }
        }
        if defaults.bool(forKey: PaneSettings.highlightKey) {
            let edge = NSBezierPath(rect: convert(active.bounds, from: active).insetBy(dx: 1, dy: 1))
            edge.lineWidth = 2
            NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
            edge.stroke()
        }
    }
}
