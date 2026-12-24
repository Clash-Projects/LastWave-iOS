import SwiftUI

struct SavedArtistsView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let artists = services.library.savedArtists
        Group {
            if artists.isEmpty {
                ContentUnavailableView("No Artists", systemImage: "music.microphone", description: Text("Artists you save will appear here."))
            } else {
                List {
                    ForEach(artists) { artist in
                        NavigationLink(value: Route.artist(artist)) {
                            HStack(spacing: 12) {
                                Artwork(url: artist.artworkURL, side: Metrics.rowArtwork, isCircle: true)
                                Text(artist.name)
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(.listRow)
                    }
                    .onDelete { offsets in
                        for index in offsets { services.library.setSaved(.artist(artists[index]), false) }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Artists")
        .navigationBarTitleDisplayMode(.large)
    }
}
