import SwiftUI
import UniformTypeIdentifiers

/// Local music: audio files imported from Files, kept in the app with
/// their metadata and artwork, playable offline.
struct LocalMusicView: View {
    @Environment(AppServices.self) private var services
    @State private var sort = SongSort.original
    @State private var isPicking = false

    var body: some View {
        let store = services.localMusic
        Group {
            if store.tracks.isEmpty {
                ContentUnavailableView {
                    Label("No Local Music", systemImage: "folder")
                } description: {
                    Text("Import audio files from Files. They are copied into LastWave with their artwork and play offline.")
                } actions: {
                    Button("Import Audio Files") { isPicking = true }.prominentAction()
                }
            } else {
                SongList(tracks: store.tracks, sort: sort) { offsets in
                    for index in offsets { store.remove(store.tracks[index]) }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.totalBytes, format: .byteCount(style: .file)).waveFont(.display)
                        Text("\(songCount(store.tracks.count)) on this device · plays offline")
                            .font(.subheadline)
                            .foregroundStyle(Color.waveSecondary)
                        if let note = store.importNote {
                            Text(note).font(.footnote).foregroundStyle(Color.waveAccent)
                        }
                    }
                    .padding(.vertical, 12)
                    .openRow()
                }
            }
        }
        .wavePage()
        .navigationTitle("Local Music")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Import Audio Files", systemImage: "plus") { isPicking = true }
                    .disabled(store.isImporting)
            }
        }
        .fileImporter(
            isPresented: $isPicking,
            allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav, .aiff],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task { await store.importFiles(urls, filterNonMusic: services.settings.filterNonMusic) }
            }
        }
        .overlay {
            if store.isImporting {
                ProgressView("Importing…")
                    .padding(20)
                    .liquidGlassCard(radius: 16)
            }
        }
    }
}
