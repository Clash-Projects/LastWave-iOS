import SwiftUI

/// The dock with the mini player above it, lying over every tab.
struct BottomBar: View {
    let zoom: Namespace.ID

    @Environment(AppServices.self) private var services

    private static let gap: CGFloat = 8

    /// What lists must keep free above the bottom safe area.
    static func height(hasSong: Bool) -> CGFloat {
        Dock.height + gap * 2 + (hasSong ? MiniPlayer.height + gap : 0)
    }

    var body: some View {
        let hasSong = services.player.current != nil
        VStack(spacing: Self.gap) {
            if hasSong {
                MiniPlayer(zoom: zoom)
                    .frame(maxWidth: 560)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Dock()
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.bottom, Self.gap)
        .frame(maxWidth: .infinity)
        .background {
            Group {
                if #available(iOS 26, *) {
                    // Glass needs the content behind it.
                    LinearGradient(colors: [.waveBackground.opacity(0), .waveBackground.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                } else {
                    // Content is gone by the middle of the upper pill, so nothing shows between the two.
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.waveBackground.opacity(0), .waveBackground], startPoint: .top, endPoint: .bottom)
                            .frame(height: 60)
                        Color.waveBackground
                    }
                    .padding(.top, -28)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .animation(.smooth, value: hasSong)
    }
}

private struct Dock: View {
    static let height: CGFloat = 60

    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                let isOn = navigator.tab == tab
                Button { select(tab) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 19, weight: .semibold))
                        if isOn { Text(tab.title).waveFont(.button).lineLimit(1).fixedSize() }
                    }
                    .foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .padding(.horizontal, isOn ? 18 : 0)
                    .frame(minWidth: 56, minHeight: Self.height - 12)
                    .background {
                        if isOn { Capsule().fill(.primary.opacity(0.1)).matchedGeometryEffect(id: "selection", in: pill) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Label(tab.title, systemImage: tab.symbol) }
            }
        }
        .padding(6)
        .dockSurface()
        // The bar has a fixed height; larger sizes use the large content viewer, as a system tab bar does.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func select(_ tab: AppTab) {
        if navigator.tab == tab {
            navigator.paths[tab] = []
        } else {
            withAnimation(reduceMotion ? nil : .snappy(extraBounce: 0.1)) { navigator.tab = tab }
        }
    }
}

private extension View {
    @ViewBuilder
    func dockSurface() -> some View {
        if #available(iOS 26, *) {
            liquidGlass(or: .waveCard)
        } else {
            background(Color.waveCard, in: .capsule)
                .overlay { Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.14), radius: 16, y: 6)
        }
    }
}

private extension AppTab {
    var title: String {
        switch self {
        case .home: "Home"
        case .search: "Search"
        case .stats: "Stats"
        case .library: "Library"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .search: "magnifyingglass"
        case .stats: "chart.bar.fill"
        case .library: "square.stack.fill"
        }
    }
}
