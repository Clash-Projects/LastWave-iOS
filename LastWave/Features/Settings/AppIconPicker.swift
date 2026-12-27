import SwiftUI

/// The icons in `Resources/Icons`. Black looks like the app's own icon but is an alternate too: since iOS 26.1,
/// going back to an app's own icon does nothing on some devices.
enum AppIcon: String, CaseIterable, Identifiable {
    case black, white, green
    var id: Self { self }

    var alternateName: String { "AppIcon\(rawValue.capitalized)" }

    var colors: (background: Color, lines: Color) {
        switch self {
        case .black: (.black, .white)
        case .white: (.white, .black)
        case .green: (Color(red: 0.749, green: 0.953, blue: 0.047), Color(red: 0.008, green: 0.235, blue: 0.259))
        }
    }
}

struct AppIconPicker: View {
    private static let side: CGFloat = 64

    /// Nil until the user has chosen one.
    @State private var current: String?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("App Icon")
            HStack(spacing: 0) {
                ForEach(AppIcon.allCases) { icon in
                    let isOn = icon.alternateName == current ?? AppIcon.black.alternateName
                    Button { choose(icon) } label: { label(icon, isOn: isOn) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.vertical, 16)
            .background(Color.waveCard, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            if let problem { ProblemLabel(problem) }
        }
        .onAppear { current = UIApplication.shared.alternateIconName }
    }

    private func label(_ icon: AppIcon, isOn: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.side * 0.225, style: .continuous)
        return VStack(spacing: 8) {
            WaveMark()
                .fill(icon.colors.lines)
                .frame(width: Self.side * 0.69, height: Self.side * 0.76)
                .frame(width: Self.side, height: Self.side)
                .background(icon.colors.background, in: shape)
                .overlay { shape.stroke(.primary.opacity(0.15), lineWidth: 0.5) }
                .padding(4)
                .overlay {
                    if isOn { RoundedRectangle(cornerRadius: Self.side * 0.225 + 4, style: .continuous).stroke(Color.waveAccent, lineWidth: 2) }
                }
            Text(icon.rawValue.capitalized)
                .font(.footnote.weight(isOn ? .bold : .medium))
                .foregroundStyle(isOn ? Color.primary : Color.waveSecondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }

    private func choose(_ icon: AppIcon) {
        guard icon.alternateName != current else { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            problem = "This build does not include alternate icons."
            return
        }
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(icon.alternateName)
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
            current = UIApplication.shared.alternateIconName
        }
    }
}
