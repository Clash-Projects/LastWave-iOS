import SwiftUI

struct SavedArtistsView: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        AddonsView().sheet(isPresented: .constant(true)) { AddAddonView {} }
    }

    @ViewBuilder var realBody: some View {
        let artists = services.library.savedArtists
        Group {
            if artists.isEmpty {
                ContentUnavailableView("No Artists", systemImage: "music.microphone", description: Text("Artists you save will appear here."))
            } else {
                List {
                    ForEach(Array(artists.enumerated()), id: \.element.id) { index, artist in
                        Button { navigator.open(.artist(artist)) } label: {
                            HStack(spacing: 12) {
                                Artwork(url: artist.artworkURL, side: Metrics.rowArtwork, isCircle: true)
                                Text(artist.name)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 4)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .cardRow(index: index, count: artists.count)
                    }
                    .onDelete { offsets in
                        for index in offsets { services.library.setSaved(.artist(artists[index]), false) }
                    }
                }
                .contentMargins(.top, 12, for: .scrollContent)
                .waveList()
            }
        }
        .wavePage()
        .navigationTitle("Artists")
        .navigationBarTitleDisplayMode(.inline)
    }
}
