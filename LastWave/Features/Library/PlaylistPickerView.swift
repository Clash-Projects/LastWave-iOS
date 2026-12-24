import SwiftUI

struct PlaylistPickerView: View {
    let tracks: [Track]

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var isAdded = false

    var body: some View {
        NavigationStack {
            List {
                Group {
                    NewPlaylistButton { name in
                        services.library.createPlaylist(named: name, tracks: tracks)
                        close()
                    }
                    ForEach(services.library.playlists) { playlist in
                        Button {
                            services.library.add(tracks, to: playlist.id)
                            close()
                        } label: {
                            PlaylistRow(playlist: playlist)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowInsets(.listRow)
            }
            .listStyle(.plain)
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
