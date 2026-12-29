import SwiftUI

/// What is shown below the lines, by line ID, and why something is missing.
struct LyricsReading: Equatable {
    var romanized: [LyricLine.ID: String] = [:]
    var translated: [LyricLine.ID: String] = [:]
    var romanizedNote: String?
    var translatedNote: String?
}

/// Where the lyrics of a song come from, and how they read.
struct LyricsOptionsView: View {
    private enum Answer {
        case found(Lyrics), missing, failed

        var note: String {
            switch self {
            case .found(let lyrics):
                switch lyrics.sync {
                case .word: "Word by word"
                case .line: "Line by line"
                case .none: "Not timed"
                }
            case .missing: "No lyrics"
            case .failed: "Not answering"
            }
        }
    }

    let track: Track
    /// The lyrics on screen; nil without any.
    let shown: Lyrics?
    let reading: LyricsReading
    /// Nil returns to the automatic choice.
    let choose: (Lyrics?) -> Void

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var answers: [LyricsSource: Answer] = [:]

    private var notes: String {
        let notes = [reading.romanizedNote, reading.translatedNote].compactMap(\.self)
        return notes.isEmpty ? LyricsReadingRows.footer : notes.joined(separator: " ")
    }

    var body: some View {
        let isAutomatic = shown?.isChosen != true
        NavigationStack {
            WaveScrollPage {
                ConnectedGroup(footer: notes) { LyricsReadingRows(settings: services.settings) }
                ConnectedGroup(title: "Source", footer: "Your choice stays with this song.") {
                    row("Automatic", isOn: isAutomatic) { choose(nil) } note: { Text(isAutomatic ? shown?.source ?? "" : "") }
                    ForEach(LyricsSource.allCases) { source in
                        let answer = answers[source]
                        row(source.title, isOn: !isAutomatic && shown?.source == source.title) {
                            if case .found(let lyrics) = answer { choose(lyrics) }
                        } note: {
                            if let answer { Text(answer.note) } else { ProgressView().accessibilityLabel("Checking") }
                        }
                        .disabled(answer.map { if case .found = $0 { false } else { true } } ?? true)
                    }
                }
            }
            .navigationTitle("Lyrics Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task(id: track.id) { await check() }
    }

    private func row(_ title: String, isOn: Bool, action: @escaping () -> Void, @ViewBuilder note: () -> some View) -> some View {
        let note = note()
        return Button(action: action) {
            ValueRow(title: title) {
                HStack(spacing: 10) {
                    note.foregroundStyle(Color.waveSecondary)
                    Image(systemName: "checkmark").fontWeight(.semibold).opacity(isOn ? 1 : 0).accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Asks every source at once; each row fills in as its answer arrives.
    private func check() async {
        answers = [:]
        let (provider, song) = (services.lyrics, track)
        await withTaskGroup(of: (LyricsSource, Answer).self) { group in
            for source in LyricsSource.allCases {
                group.addTask {
                    do {
                        return (source, try await provider.lyrics(for: song, from: source).map(Answer.found) ?? .missing)
                    } catch {
                        return (source, .failed)
                    }
                }
            }
            for await (source, answer) in group where !Task.isCancelled { answers[source] = answer }
        }
    }
}

/// The same switches here and in Settings.
struct LyricsReadingRows: View {
    static let footer = "Romanized lyrics show how lines in other scripts sound. Google makes both from the text of the lyrics."

    @Bindable var settings: AppSettings

    var body: some View {
        Toggle("Lyric Line on Player", isOn: $settings.showsLyricLine).waveToggle()
        Toggle("Romanized Lyrics", isOn: $settings.showRomanizedLyrics).waveToggle()
        Toggle("Translated Lyrics", isOn: $settings.translatesLyrics).waveToggle()
        if settings.translatesLyrics {
            ValueRow(title: "Translate To") {
                Menu {
                    Picker("Translate To", selection: $settings.lyricsLanguage) {
                        Text("Device Language").tag("")
                        ForEach(LyricsLanguage.all) { Text($0.name).tag($0.id) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(language)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .waveChip()
                }
                .accessibilityLabel("Translate To")
                .accessibilityValue(language)
            }
        }
    }

    private var language: String { LyricsLanguage.all.first { $0.id == settings.lyricsLanguage }?.name ?? "Device Language" }
}
