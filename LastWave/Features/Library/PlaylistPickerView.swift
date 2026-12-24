import SwiftUI

struct PlaylistPickerView: View {
    let tracks: [Track]

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var isAdded = false

    var body: some View {
        NavigationStack {
            let playlists = services.library.playlists
            List {
                NewPlaylistButton { name in
                    services.library.createPlaylist(named: name, tracks: tracks)
                    close()
                }
                .cardRow(index: 0, count: playlists.count + 1)
                ForEach(Array(playlists.enumerated()), id: \.element.id) { index, playlist in
                    Button {
                        services.library.add(tracks, to: playlist.id)
                        close()
                    } label: {
                        PlaylistRow(playlist: playlist)
                    }
                    .buttonStyle(.plain)
                    .cardRow(index: index + 1, count: playlists.count + 1)
                }
            }
            .waveList()
            .wavePage()
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .sensoryFeedback(.success, trigger: isAdded)
        .disabled(isAdded)
    }

    private func close() {
        isAdded = true
        dismiss()
    }
}
