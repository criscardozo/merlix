import SwiftUI

/// Sizes in the sidebar, scaled from its text size (Settings › General › Sidebar).
/// Elsewhere the defaults keep the sizes the rows were designed at.
struct SidebarMetrics: Equatable {
    static let textSizeKey = "sidebarTextSize"
    static let textSizes: ClosedRange<Double> = 11...16

    var textSize: CGFloat = 13

    var scale: CGFloat { textSize / 13 }
    /// Group labels and the status line.
    var smallText: CGFloat { max(10, textSize - 2) }
    var projectRow: CGFloat { (32 * scale).rounded() }
    var projectRowWithStatus: CGFloat { (44 * scale).rounded() }
    var sessionRow: CGFloat { (30 * scale).rounded() }
    var sessionRowWithStatus: CGFloat { (42 * scale).rounded() }
    var groupHeader: CGFloat { (36 * scale).rounded() }
    var projectIcon: CGFloat { (18 * scale).rounded() }
    var statusIcon: CGFloat { (15 * scale).rounded() }
    var mark: CGFloat { (9 * scale).rounded() }
    /// Extra sessions sit under their project's name.
    var sessionIndent: CGFloat { (26 * scale).rounded() }
    /// The box at a row's right end that holds its status icon, or "…" on hover;
    /// rows, session rows and group labels line up on it.
    static let statusColumn: CGFloat = 22
    /// One look for sidebar rows, tabs and palette rows: a session not running
    /// is faded, the selected row and the one under the pointer are filled.
    static let dormantOpacity = 0.6
    static let selectedFill = 0.1
    static let hoverFill = 0.04
    static let spacing: CGFloat = 9
}

extension EnvironmentValues {
    @Entry var sidebarMetrics = SidebarMetrics()
}

struct SessionRow: View {
    let session: Session
    let selected: Bool
    @State private var hovering = false
    @Environment(\.sidebarMetrics) private var metrics

    var body: some View {
        HStack(spacing: SidebarMetrics.spacing) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: SidebarMetrics.spacing) {
                    Text(session.displayName)
                        .fontWeight(session.unread ? .semibold : .regular)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    ProgramMark(session: session)
                    if session.muted { MutedMark() }
                    AgentCount(session: session)
                }
                StatusLine(session: session, animated: true)
            }
            Spacer(minLength: 4)
            StatusIcon(status: session.status, unread: session.unread, animated: true)
                .frame(width: metrics.statusIcon, height: metrics.statusIcon)
                .frame(width: SidebarMetrics.statusColumn)
        }
        .font(.system(size: metrics.textSize))
        .opacity(session.isRunning || selected ? 1 : SidebarMetrics.dormantOpacity)
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: StatusLine.shows(session) ? metrics.sessionRowWithStatus : metrics.sessionRow)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.primary.opacity(selected ? SidebarMetrics.selectedFill : hovering ? SidebarMetrics.hoverFill : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// Under the name of a session that needs you or stopped on an error: why, and about what.
struct StatusLine: View {
    let session: Session
    /// Scrolls a message too long for the row, if Settings › Alerts asks for it.
    var animated = false
    @AppStorage(BlockedAnimation.key, store: .merlix) private var animation = BlockedAnimation.none.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sidebarMetrics) private var metrics

    static func shows(_ session: Session) -> Bool {
        (session.status == .needsYou || session.status == .error)
            && (session.statusKind != nil || session.statusMessage != nil)
    }

    var body: some View {
        if Self.shows(session) {
            let message = session.statusMessage?.replacingOccurrences(of: "\n", with: " ")
            let kind = Text(session.statusKind ?? "")
                .foregroundStyle(session.status == .error ? Color.red : Color.orange)
            let separator = session.statusKind != nil && message != nil ? " · " : ""
            let rest = Text(separator + (message ?? "")).foregroundStyle(.secondary)
            let line = Text("\(kind)\(rest)")
            Group {
                if animated, !reduceMotion, animation == BlockedAnimation.marquee.rawValue {
                    Marquee { line }
                } else {
                    line
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .font(.system(size: metrics.smallText))
            .help([session.statusKind, session.statusMessage].compactMap { $0 }.joined(separator: "\n"))
        }
    }
}

/// What a session runs, small beside its name: an asterisk for Claude Code,
/// a prompt for a plain shell.
struct ProgramMark: View {
    /// Settings › Interface › Show session type; off by default, since most sessions run Claude.
    static let visibleKey = "showSessionType"
    let session: Session
    var size: CGFloat?
    @Environment(\.sidebarMetrics) private var metrics
    @AppStorage(visibleKey, store: .merlix) private var visible = false

    var body: some View {
        if visible { mark }
    }

    @ViewBuilder private var mark: some View {
        let claude = session.runsClaude
        let size = size ?? metrics.mark
        Group {
            if claude {
                Image(systemName: "asterisk")
                    .font(.system(size: size, weight: .bold))
            } else {
                Text(">_")
                    .font(.system(size: size, weight: .bold, design: .monospaced))
            }
        }
        .foregroundStyle(.tertiary)
        .help(claude ? "Claude Code" : "Shell")
        .accessibilityLabel(claude ? "Claude Code" : "Shell")
    }
}

/// How many subagents a Claude session is running, quietly; nothing when none.
struct AgentCount: View {
    let session: Session
    var size: CGFloat?
    @Environment(\.sidebarMetrics) private var metrics

    var body: some View {
        let count = session.agents.count
        if count > 0 {
            Text(count == 1 ? "1 agent" : "\(count) agents")
                .font(.system(size: size ?? metrics.smallText))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .fixedSize()
                .help(count == 1 ? "Claude is running a subagent" : "Claude is running \(count) subagents")
        }
    }
}

/// Beside a muted session's name.
struct MutedMark: View {
    @Environment(\.sidebarMetrics) private var metrics

    var body: some View {
        Image(systemName: "bell.slash.fill")
            .font(.system(size: metrics.mark))
            .foregroundStyle(.tertiary)
            .help("Muted: no notifications, not counted in the Dock badge")
            .accessibilityLabel("Muted")
    }
}

/// Working, done or error (filled while unseen) or needs you; nothing while
/// idle, or for a state whose indicator is off in Settings › Alerts.
struct StatusIcon: View {
    let status: SessionStatus
    let unread: Bool
    /// Bounces while it needs you, if Settings › Alerts asks for it.
    var animated = false
    /// Banners and Settings show the state whatever Settings › Alerts says about the sidebar.
    var always = false
    @AppStorage(BlockedAnimation.key, store: .merlix) private var animation = BlockedAnimation.none.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AlertState.needsYou.indicatorKey, store: .merlix) private var needsYouShown = true
    @AppStorage(AlertState.error.indicatorKey, store: .merlix) private var errorShown = true
    @AppStorage(AlertState.done.indicatorKey, store: .merlix) private var doneShown = true
    @AppStorage(AlertState.working.indicatorKey, store: .merlix) private var workingShown = true

    var body: some View {
        if shown {
            icon
                .modifier(Bounce(active: animated && !reduceMotion && status == .needsYou
                    && animation == BlockedAnimation.bounce.rawValue))
                .accessibilityElement()
                .accessibilityLabel(label)
        }
    }

    private var shown: Bool {
        if always { return status != .idle }
        return switch status {
        case .needsYou: needsYouShown
        case .error: errorShown
        case .done: doneShown
        case .working: workingShown
        case .idle: false
        }
    }

    private var label: String {
        switch status {
        case .working: "Working"
        case .needsYou: "Needs you"
        case .done: unread ? "Done, not seen yet" : "Done"
        case .error: unread ? "Error, not seen yet" : "Error"
        case .idle: ""
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch status {
        case .working:
            Spinner()
        case .needsYou:
            ZStack {
                Circle().strokeBorder(.orange, lineWidth: 1.75)
                Circle().fill(.orange).padding(4)
            }
        case .done where unread:
            // Cut out, so the check shows whatever is behind: the theme's tint, a banner's glass.
            ZStack {
                Circle().fill(.primary)
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .heavy))
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        case .error where unread:
            ZStack {
                Circle().fill(.red)
                Image(systemName: "exclamationmark")
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(.white)
            }
        case .error:
            ZStack {
                Circle().strokeBorder(.red.opacity(0.8), lineWidth: 1.5)
                Image(systemName: "exclamationmark")
                    .font(.system(size: 7, weight: .heavy))
                    .foregroundStyle(.red.opacity(0.8))
            }
        case .idle:
            Color.clear
        }
    }
}

/// A short hop every couple of seconds.
private struct Bounce: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content.keyframeAnimator(initialValue: 0.0, repeating: true) { view, y in
                view.offset(y: y)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(-4, duration: 0.18)
                    CubicKeyframe(0, duration: 0.2)
                    CubicKeyframe(-1.5, duration: 0.12)
                    CubicKeyframe(0, duration: 0.14)
                    LinearKeyframe(0, duration: 1.8)
                }
            }
        } else {
            content
        }
    }
}

/// One line that scrolls sideways, round and round, when it does not fit.
struct Marquee<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var scrolling = false
    private let gap: CGFloat = 32
    private let speed: CGFloat = 28

    var body: some View {
        let overflow = textWidth > boxWidth + 1
        content
            .lineLimit(1)
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
            .background(alignment: .leading) {
                content
                    .fixedSize()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
            }
            .overlay(alignment: .leading) {
                // A second copy follows the first, so the loop has no jump.
                HStack(spacing: gap) {
                    content
                    if overflow { content }
                }
                .fixedSize()
                .offset(x: scrolling ? -(textWidth + gap) : 0)
            }
            .clipped()
            .task(id: overflow ? textWidth : 0) {
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { scrolling = false }
                guard overflow else { return }
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.linear(duration: (textWidth + gap) / speed).repeatForever(autoreverses: false)) {
                    scrolling = true
                }
            }
    }
}

/// An open arc that spins, like the activity ring in the sidebar mockups; it
/// stands still while Reduce Motion is on.
struct Spinner: View {
    @State private var spinning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .trim(from: 0.08, to: 0.82)
            .stroke(.primary, style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
            .rotationEffect(.degrees(spinning && !reduceMotion ? 360 : 0))
            .animation(reduceMotion ? nil : .linear(duration: 1).repeatForever(autoreverses: false), value: spinning)
            .padding(1)
            .onAppear { spinning = true }
    }
}
