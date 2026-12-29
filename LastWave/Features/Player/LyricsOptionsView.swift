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
    @State private var lrcURL: URL?

    private var notes: String {
        let notes = [reading.romanizedNote, reading.translatedNote].compactMap(\.self)
        return notes.isEmpty ? LyricsReadingRows.footer : notes.joined(separator: " ")
    }

    var body: some View {
        let isAutomatic = shown?.isChosen != true
        NavigationStack {
            WaveScrollPage {
                ConnectedGroup(footer: notes) { LyricsReadingRows(settings: services.settings) }
                if shown != nil {
                    ConnectedGroup(
                        title: "Enhanced LRC",
                        footer: services.settings.contributeLyrics
                            ? "Word-timed lyrics as an .lrc file. Contribute shares that file for you to send on; nothing is uploaded automatically."
                            : "Word-timed lyrics as an .lrc file, for other players."
                    ) {
                        if let lrcURL {
                            ShareLink(item: lrcURL) {
                                ValueRow(title: "Download Enhanced LRC") {
                                    Image(systemName: "arrow.down.doc").foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
                                }
                            }
                            .buttonStyle(.plain)
                            if services.settings.contributeLyrics {
                                ShareLink(item: lrcURL) {
                                    ValueRow(title: "Contribute Lyrics") {
                                        Image(systemName: "square.and.arrow.up").foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        } else {
                            ValueRow(title: "Preparing LRC") { ProgressView().accessibilityLabel("Preparing") }
                        }
                    }
                }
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
        .task(id: shown) {
            lrcURL = shown.flatMap { EnhancedLRC.write(for: track, lyrics: $0) }
        }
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

/// The same switches here and in Settings: provider choice, reading
/// (romanization and translation), style, alignment and the mini lyric.
struct LyricsReadingRows: View {
    static let footer = "Auto prioritises LastWave, then the best-timed lyrics from the other providers. Custom Order asks only the providers you leave on, in your order. Romanized lyrics show how lines in other scripts sound; Google makes romanization and translation from the text of the lyrics."

    @Bindable var settings: AppSettings

    var body: some View {
        menu("Provider", value: settings.lyricsProviderMode.title, selection: $settings.lyricsProviderMode,
             options: LyricsProviderMode.allCases) { $0.title }
        if settings.lyricsProviderMode == .custom {
            NavigationLink {
                LyricsProviderOrderView(settings: settings)
            } label: {
                ValueRow(title: "Provider Order") {
                    HStack(spacing: 6) {
                        Text("\(settings.lyricsProviderOrder.count - settings.lyricsDisabledProviders.count) on")
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                    }
                    .foregroundStyle(Color.waveSecondary)
                }
            }
            .buttonStyle(.plain)
        }
        menu("Lyric Style", value: settings.lyricsStyle.title, selection: $settings.lyricsStyle,
             options: LyricsStyle.allCases) { $0.title }
        menu("Lyrics Font", value: settings.lyricsFont.title, selection: $settings.lyricsFont,
             options: WaveFontChoice.allCases) { $0.title }
        menu("Alignment", value: settings.lyricsAlignment.title, selection: $settings.lyricsAlignment,
             options: LyricsAlignment.allCases) { $0.title }
        Toggle("Lyric Line on Player", isOn: $settings.showsLyricLine).waveToggle()
        if settings.showsLyricLine {
            menu("Lyric Line Font", value: settings.miniLyricFont.title, selection: $settings.miniLyricFont,
                 options: MiniLyricFont.allCases) { $0.title }
        }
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
            Toggle("Original + Translation Together", isOn: $settings.lyricsTranslationTogether).waveToggle()
        }
        Toggle("Contribute Lyrics", isOn: $settings.contributeLyrics).waveToggle()
        Toggle("Save Enhanced LRC with Downloads", isOn: $settings.saveEnhancedLyricsWithDownloads).waveToggle()
    }

    private var language: String { LyricsLanguage.all.first { $0.id == settings.lyricsLanguage }?.name ?? "Device Language" }

    private func menu<Option: Identifiable & Hashable>(
        _ title: String, value: String, selection: Binding<Option>, options: [Option], label: @escaping (Option) -> String
    ) -> some View {
        ValueRow(title: title) {
            Menu {
                Picker(title, selection: selection) {
                    ForEach(options) { Text(label($0)).tag($0) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(value)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .waveChip()
            }
            .accessibilityLabel(title)
            .accessibilityValue(value)
        }
    }
}

/// Custom provider order: drag to reorder, switch off the ones to skip.
/// The first provider with lyrics wins.
struct LyricsProviderOrderView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        List {
            Section {
                ForEach(settings.lyricsProviderOrder) { source in
                    Toggle(source.title, isOn: Binding(
                        get: { !settings.lyricsDisabledProviders.contains(source) },
                        set: { isOn in
                            if isOn {
                                settings.lyricsDisabledProviders.removeAll { $0 == source }
                            } else if !settings.lyricsDisabledProviders.contains(source) {
                                settings.lyricsDisabledProviders.append(source)
                            }
                        }
                    ))
                    .waveToggle()
                }
                .onMove { settings.lyricsProviderOrder.move(fromOffsets: $0, toOffset: $1) }
            } footer: {
                Text("Asked top to bottom. The first provider with lyrics wins, even if a later one timed the words. A source picked by hand for one song still beats this order.")
            }
            Section {
                Button("Reset Order") {
                    settings.lyricsProviderOrder = LyricsSource.allCases
                    settings.lyricsDisabledProviders = []
                }
            }
        }
        .navigationTitle("Provider Order")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }
}
