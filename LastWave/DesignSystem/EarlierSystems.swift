import SwiftUI

// What iOS 17 lacks. From iOS 18 on, the system's own version is used.

extension Color {
    func blended(with other: Color, by share: Double) -> Color {
        if #available(iOS 18, *) { return mix(with: other, by: share) }
        let (from, to) = (UIColor(self), UIColor(other))
        return Color(uiColor: UIColor { traits in
            func parts(_ color: UIColor) -> SIMD4<Double> {
                var (red, green, blue, alpha) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
                color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                return SIMD4(red, green, blue, alpha)
            }
            let mixed = parts(from) * (1 - share) + parts(to) * share
            return UIColor(red: mixed[0], green: mixed[1], blue: mixed[2], alpha: mixed[3])
        })
    }
}

extension View {
    /// Tells how far a scroll view or list has scrolled from its top.
    @ViewBuilder
    func onScrollDistance(_ action: @escaping @MainActor (CGFloat) -> Void) -> some View {
        if #available(iOS 18, *) {
            onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, distance in action(distance) }
        } else {
            background(ScrollProbe { action($0.contentOffset.y + $0.adjustedContentInset.top) })
        }
    }

    /// True when a finger starts to scroll, false when the scroll view has come to rest.
    @ViewBuilder
    func onHandScroll(_ action: @escaping @MainActor (Bool) -> Void) -> some View {
        if #available(iOS 18, *) {
            onScrollPhaseChange { _, phase in
                if phase == .interacting { action(true) } else if phase == .idle { action(false) }
            }
        } else {
            modifier(HandScroll(action: action))
        }
    }
}

private struct HandScroll: ViewModifier {
    let action: @MainActor (Bool) -> Void
    @State private var rest: Task<Void, Never>?

    func body(content: Content) -> some View {
        content.background(ScrollProbe { scroll in
            guard scroll.isTracking || scroll.isDecelerating else { return }
            if rest == nil { action(true) }
            rest?.cancel()
            rest = Task {
                guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                rest = nil
                action(false)
            }
        })
    }
}

/// Watches the scroll view it lies behind.
private struct ScrollProbe: UIViewRepresentable {
    let action: @MainActor (UIScrollView) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.action = action
        probe.attach()
    }

    final class Probe: UIView {
        var action: (@MainActor (UIScrollView) -> Void)?
        private weak var watched: UIScrollView?
        private var observation: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        /// A moment later, when SwiftUI has put its views in place.
        func attach() {
            guard watched?.window == nil else { return }
            Task { [weak self] in self?.watch() }
        }

        private func watch() {
            guard window != nil, watched?.window == nil, let scroll = nearestScrollView() else { return }
            watched = scroll
            observation = scroll.observe(\.contentOffset, options: .initial) { [weak self] scroll, _ in
                MainActor.assumeIsolated { self?.action?(scroll) }
            }
        }

        /// Stays on its own page: the search ends at the page's own controller.
        private func nearestScrollView() -> UIScrollView? {
            var ancestor = superview
            while let view = ancestor {
                var row = view.subviews
                while !row.isEmpty {
                    if let found = row.lazy.compactMap({ $0 as? UIScrollView }).first { return found }
                    row = row.flatMap(\.subviews)
                }
                if view.next is UIViewController { return nil }
                ancestor = view.superview
            }
            return nil
        }
    }
}
