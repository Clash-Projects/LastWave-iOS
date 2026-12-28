import SwiftUI

extension View {
    /// A rounded block of content.
    func waveCard(padding: CGFloat = 20) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.waveCard, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
    }

    /// One row of a connected list: large corners at the ends of the group, small ones inside. Stack rows with `Metrics.connectedGap`.
    func connectedRow(index: Int, count: Int) -> some View {
        background(Color.waveCard, in: connectedShape(isFirst: index == 0, isLast: index == count - 1))
    }

    /// With the neutral accent a switch would be white on white in dark mode.
    func waveToggle() -> some View { tint(Color(.systemGreen)) }
}

private func connectedShape(isFirst: Bool, isLast: Bool) -> UnevenRoundedRectangle {
    let (large, small) = (Metrics.groupRadius, Metrics.innerRadius)
    return UnevenRoundedRectangle(
        topLeadingRadius: isFirst ? large : small, bottomLeadingRadius: isLast ? large : small,
        bottomTrailingRadius: isLast ? large : small, topTrailingRadius: isFirst ? large : small, style: .continuous
    )
}

/// Wide pill for the main action, or a quieter one beside it. Gets squarer while pressed.
struct WavePillStyle: ButtonStyle {
    var isProminent = true
    var fillsWidth = false

    func makeBody(configuration: Configuration) -> some View {
        PressableLabel(configuration: configuration) {
            configuration.label
                .labelStyle(PillLabelStyle())
                .waveFont(.button)
                .foregroundStyle(isProminent ? Color.waveOnAccent : Color.primary)
                .padding(.horizontal, 22)
                .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 50)
                .background(
                    isProminent ? AnyShapeStyle(Color.waveAccentGradient) : AnyShapeStyle(Color.waveControl),
                    in: .rect(cornerRadius: configuration.isPressed ? 16 : 25, style: .continuous)
                )
        }
    }
}

/// Lists set the symbol further from its title than other pages do.
private struct PillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.accessibilityHidden(true)
            configuration.title
        }
    }
}

/// Round button with one symbol.
struct WaveCircleStyle: ButtonStyle {
    var side: CGFloat = 44
    var isProminent = false
    /// For a button that floats over content.
    var isGlass = false

    func makeBody(configuration: Configuration) -> some View {
        PressableLabel(configuration: configuration, shrinks: !isGlass) {
            let symbol = configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: side * 0.4, weight: .semibold))
                .foregroundStyle(isProminent ? Color.waveOnAccent : Color.primary)
                .frame(width: side, height: side)
            let fill = isProminent ? Color.waveAccent : Color.waveControl
            Group { if isGlass { symbol.liquidGlass(or: fill) } else { symbol.background(fill, in: .circle) } }
                .frame(minWidth: Metrics.minTapTarget, minHeight: Metrics.minTapTarget)
        }
    }
}

/// A whole card as a button.
struct WaveCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { PressableLabel(configuration: configuration) { configuration.label } }
}

private struct PressableLabel<Content: View>: View {
    let configuration: ButtonStyleConfiguration
    /// Glass has its own answer to a finger: it swells and lights up.
    var shrinks = true
    @ViewBuilder let content: Content

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .contentShape(.rect)
            .scaleEffect(configuration.isPressed && shrinks && !reduceMotion ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

/// A row of connected buttons of which one is on.
struct WaveSegments<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: Metrics.connectedGap) {
            ForEach(Array(options.enumerated()), id: \.element) { index, option in
                let isOn = option == selection
                Button { withAnimation(.snappy) { selection = option } } label: {
                    Text(title(option))
                        .waveFont(.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(isOn ? Color.waveOnAccent : Color.primary)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget)
                        .background(isOn ? Color.waveAccent : Color.waveControl, in: shape(at: index, isOn: isOn))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func shape(at index: Int, isOn: Bool) -> UnevenRoundedRectangle {
        let leading: CGFloat = isOn || index == 0 ? 22 : Metrics.innerRadius
        let trailing: CGFloat = isOn || index == options.count - 1 ? 22 : Metrics.innerRadius
        return UnevenRoundedRectangle(
            topLeadingRadius: leading, bottomLeadingRadius: leading, bottomTrailingRadius: trailing, topTrailingRadius: trailing,
            style: .continuous
        )
    }
}

extension Text {
    /// What an empty text field shows. The system's grey is too faint on the cards.
    static func hint(_ text: String) -> Text { Text(text).foregroundStyle(Color.waveSecondary) }
}

struct WaveSearchField: View {
    let hint: String
    @Binding var text: String
    let isFocused: FocusState<Bool>.Binding
    var isBusy = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").fontWeight(.semibold).foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
            TextField(hint, text: $text, prompt: .hint(hint))
                .focused(isFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if isBusy { ProgressView() }
            if !text.isEmpty {
                Button {
                    text = ""
                    isFocused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.waveSecondary)
                        .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
                .padding(.trailing, -12)
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 52)
        .liquidGlass(or: .waveControl)
        .contentShape(.capsule)
        .onTapGesture { isFocused.wrappedValue = true }
    }
}

/// For a code that gives access to an account: dots unless it is being typed. Not a `SecureField`,
/// whose keyboard iOS leaves blank while the screen is mirrored or recorded.
struct SecretField: View {
    let title: String
    @Binding var text: String

    @FocusState private var isFocused: Bool

    var body: some View {
        let isHidden = !isFocused && !text.isEmpty
        TextField(title, text: $text, prompt: .hint(title))
            .keyboardType(.asciiCapable)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($isFocused)
            .foregroundStyle(isHidden ? Color.clear : .primary)
            .overlay(alignment: .leading) {
                if isHidden { Text(verbatim: "••••••••••••").allowsHitTesting(false).accessibilityHidden(true) }
            }
            .accessibilityValue(text.isEmpty ? "" : "Filled in")
    }
}

/// Title above a block of content.
struct WaveSectionTitle: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View { Text(title).waveFont(.section).accessibilityAddTraits(.isHeader) }
}
