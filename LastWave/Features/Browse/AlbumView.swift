import SwiftUI

struct AlbumView: View {
    let summary: AlbumSummary

    var body: some View { SongCollectionView(item: .album(summary)) }
}
