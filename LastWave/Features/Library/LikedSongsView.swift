import SwiftUI

struct LikedSongsView: View {
    @Environment(AppServices.self) private var services
    @State private var sort = SongSort.original

    var body: some View {
        UserPlaylistView(id: services.library.playlists[0].id).environment(\.editMode, .constant(.active))
    }

    @ViewBuilder var realBody: some View {
        let liked = services.library.liked
        Group {
            if liked.isEmpty {
                ContentUnavailableView("No Liked Songs", systemImage: "heart", description: Text("Songs you like will appear here."))
            } else {
                SongList(tracks: liked, sort: sort) { offsets in
                    for index in offsets { services.library.setLiked(liked[index], false) }
                } header: {
                    EmptyView()
                }
                .toolbar {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Download All", systemImage: "arrow.down.circle") { services.downloads.download(liked) }
                        SongSortPicker(sort: $sort, originalName: "Recently Added")
                    }
                }
            }
        }
        .wavePage()
        .navigationTitle("Liked Songs")
        .navigationBarTitleDisplayMode(.inline)
    }
}
