import SwiftUI

/// In-app notifications: banners in a corner of the window, or centred, for
/// sessions that want you while Merlix is in front. They go after a few seconds.
struct BannerLayer: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage(BannerPosition.key, store: .merlix) private var position = BannerPosition.topTrailing.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let place = BannerPosition(rawValue: position) ?? .topTrailing
        let alignment: Alignment = switch place {
        case .topLeading: .topLeading
        case .top: .top
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottom: .bottom
        case .bottomTrailing: .bottomTrailing
        }
        // The newest sits nearest the edge.
        VStack(spacing: 8) {
            ForEach(place.isTop ? workspace.banners.reversed() : workspace.banners) { banner in
                BannerView(banner: banner)
                    // With Reduce Motion they fade instead of sliding.
                    .transition(reduceMotion ? .opacity : .move(edge: place.isTop ? .top : .bottom).combined(with: .opacity))
            }
        }
        .frame(width: 340)
        .padding(.top, titleBarHeight + 4)
        .padding([.horizontal, .bottom], 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .animation(.smooth(duration: 0.25), value: workspace.banners.map(\.id))
    }
}

private struct BannerView: View {
    @Environment(Workspace.self) private var workspace
    let banner: Workspace.Banner
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(alignment: .top, spacing: 10) {
            StatusIcon(status: banner.status, unread: true, always: true)
                .frame(width: 15, height: 15)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.system(size: 13, weight: .semibold))
                Text(banner.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if !banner.body.isEmpty {
                    Text(banner.body.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 12))
                        .lineLimit(2)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(12)
        .glassEffect(.regular, in: shape)
        .overlay(alignment: .topLeading) {
            if hovering {
                Button {
                    workspace.dismissBanner(banner.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .symbolRenderingMode(.hierarchical)
                }
                .buttonStyle(.plain)
                .offset(x: -6, y: -6)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
        }
        .contentShape(shape)
        .onTapGesture { workspace.select(banner.sessionID) }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { workspace.select(banner.sessionID) }
    }
}
