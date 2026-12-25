import NaturalLanguage
import SwiftUI
import Translation

/// Lines in the user's language, by line ID. Translated on the device by iOS.
struct LyricsTranslation: Equatable {
    var lines: [LyricLine.ID: String] = [:]
    /// Why there is none.
    var problem: String?

    static var isSupported: Bool {
        if #available(iOS 18, *) { true } else { false }
    }
}

extension View {
    /// Fills `translation` while `isOn`. iOS asks before it downloads a language it doesn't have yet.
    @ViewBuilder
    func translating(_ lines: [LyricLine], isOn: Bool, into translation: Binding<LyricsTranslation>) -> some View {
        if #available(iOS 18, *) { modifier(LyricsTranslator(lines: lines, isOn: isOn, translation: translation)) } else { self }
    }
}

@available(iOS 18, *)
private struct LyricsTranslator: ViewModifier {
    let lines: [LyricLine]
    let isOn: Bool
    @Binding var translation: LyricsTranslation
    @State private var configuration: TranslationSession.Configuration?

    func body(content: Content) -> some View {
        let texts = lines.filter { !$0.text.isEmpty }.map { (id: $0.id, text: $0.text) }
        let show: @MainActor @Sendable (LyricsTranslation) -> Void = { translation = $0 }
        content
            .onChange(of: isOn, initial: true) { start() }
            .translationTask(configuration) { @Sendable session in
                do {
                    let requests = texts.map { TranslationSession.Request(sourceText: $0.text, clientIdentifier: String($0.id)) }
                    let answers = try await session.translations(from: requests)
                    let pairs = answers.compactMap { answer in
                        answer.clientIdentifier.flatMap { Int($0) }.map { ($0, answer.targetText) }
                    }
                    await show(LyricsTranslation(lines: Dictionary(pairs) { first, _ in first }))
                } catch {
                    if !Task.isCancelled { await show(LyricsTranslation(problem: "iOS couldn't translate these lyrics.")) }
                }
            }
    }

    private func start() {
        translation = LyricsTranslation()
        configuration = nil
        guard isOn else { return }
        let target = Locale.Language(identifier: Locale.preferredLanguages.first ?? "en")
        let source = Self.language(of: lines)
        if let source, source.languageCode == target.languageCode {
            translation.problem = "These lyrics are already in your language."
        } else {
            configuration = .init(source: source, target: target)
        }
    }

    static func language(of lines: [LyricLine]) -> Locale.Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(lines.map(\.text).joined(separator: "\n"))
        return recognizer.dominantLanguage.map { Locale.Language(identifier: $0.rawValue) }
    }
}
