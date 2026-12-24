import SwiftUI

struct PlaylistView: View {
    let summary: PlaylistSummary

    var body: some View { SongCollectionView(item: .playlist(summary)) }
}
