import SwiftUI

/// The icons in `Resources/Icons`. Black looks like the app's own icon but is an alternate too: since iOS 26.1,
/// going back to an app's own icon does nothing on some devices.
enum AppIcon: String, CaseIterable, Identifiable {
    case black, white, green, red, blue, purple, orange, pink, teal
    var id: Self { self }

    var alternateName: String { "AppIcon\(rawValue.capitalized)" }

    var colors: (background: Color, lines: Color) {
        switch self {
        case .black: (.black, .white)
        case .white: (.white, .black)
        case .green: (Color(red: 0.749, green: 0.953, blue: 0.047), Color(red: 0.008, green: 0.235, blue: 0.259))
        case .red: (Color(red: 0.878, green: 0.141, blue: 0.227), .white)
        case .blue: (Color(red: 0.145, green: 0.388, blue: 0.922), .white)
        case .purple: (Color(red: 0.486, green: 0.227, blue: 0.929), .white)
        case .orange: (Color(red: 0.976, green: 0.451, blue: 0.086), .white)
        case .pink: (Color(red: 0.925, green: 0.282, blue: 0.600), .white)
        case .teal: (Color(red: 0.051, green: 0.580, blue: 0.533), .white)
        }
    }

    /// The accent theme this icon applies to the whole app.
    var theme: AccentTheme {
        switch self {
        case .black, .white: .neutral
        case .green: .green
        case .red: .red
        case .blue: .blue
        case .purple: .purple
        case .orange: .orange
        case .pink: .pink
        case .teal: .teal
        }
    }
}

struct AppIconPicker: View {
    @Environment(AppServices.self) private var services
    private static let side: CGFloat = 64

    /// Nil until the user has chosen one.
    @State private var current: String?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("App Icon")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 3), spacing: 16) {
                ForEach(AppIcon.allCases) { icon in
                    let isOn = icon.alternateName == current ?? AppIcon.black.alternateName
                    Button { choose(icon) } label: { label(icon, isOn: isOn) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.vertical, 16)
            .background(.ultraThinMaterial, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).stroke(.primary.opacity(0.08), lineWidth: 0.5) }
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
        // The accent theme applies even if the icon itself cannot switch, when linked.
        if services.settings.iconThemeLinked {
            UserDefaults.standard.set(icon.theme.rawValue, forKey: AccentTheme.defaultsKey)
        }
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
