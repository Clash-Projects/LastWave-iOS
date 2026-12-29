import SwiftUI

/// Explore: browse by genre/mood, charts/new shelves from catalog home, categories.
struct ExploreView: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var shelves: [Shelf] = []
    @State private var loaded = false

    private static let genres: [(String,String,Color)] = [
        ("Afrobeats","music.note",.orange),("Amapiano","pianokeys",.purple),("Hip-Hop","mic.fill",.red),
        ("R&B","heart.fill",.pink),("Pop","star.fill",.cyan),("Dance","bolt.fill",.green),
        ("Gospel","hands.sparkles.fill",.yellow),("Reggae","leaf.fill",.teal),("Rock","guitars.fill",.indigo),
        ("Jazz","music.quarternote.3",.blue),("Classical","music.note.list",.brown),("Gengetone","flame.fill",.mint),
    ]
    private static let moods: [(String,String,Color)] = [
        ("Chill","leaf.fill",.teal),("Focus","brain.head.profile",.indigo),("Workout","figure.run",.red),
        ("Party","party.popper.fill",.cyan),("Feel Good","sun.max.fill",.orange),("Sleep","moon.stars.fill",.purple),
    ]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                header
                grid("Genres", Self.genres) { search("\($0) music") }
                grid("Moods", Self.moods) { search("\($0) music") }
                categories
                if !shelves.isEmpty {
                    ForEach(shelves) { ShelfView(shelf: $0) }
                } else if !loaded {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            .padding(.top, 4).padding(.bottom, Metrics.sectionGap).readableWidth()
        }
        .refreshable { await load() }
        .task { if !loaded { await load() } }
        .tabScreen().navigationTitle("Explore")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Explore").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text("Genres, moods, charts and new music.").font(.subheadline).foregroundStyle(Color.waveSecondary)
            }
            EditorialHairline()
        }.padding(.horizontal, Metrics.margin)
    }

    private func grid(_ title: String, _ items: [(String,String,Color)], _ action: @escaping (String)->Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ShelfHeader(title: title).padding(.horizontal, Metrics.margin)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(items, id: \.0) { item in
                    Button { action(item.0) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Image(systemName: item.1).font(.title3.weight(.semibold)).accessibilityHidden(true)
                            Spacer(minLength: 0)
                            Text(item.0).font(.headline).lineLimit(1)
                        }
                        .padding(12).frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                        .background { QuietField(color: item.2) }
                        .clipShape(.rect(cornerRadius: 12, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5) }
                        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
                        .contentShape(.rect)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, Metrics.margin)
        }
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 10) {
            ShelfHeader(title: "Browse").padding(.horizontal, Metrics.margin)
            HStack(spacing: 10) {
                cat("New Releases","sparkles") { search("new releases 2026") }
                cat("Top Charts","chart.bar.fill") { search("top charts hits") }
                cat("Podcasts","mic.fill") { navigator.open(.podcasts) }
            }.padding(.horizontal, Metrics.margin)
        }
    }
    private func cat(_ t: String, _ s: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            VStack(spacing: 6) {
                Image(systemName: s).font(.title3.weight(.semibold)).foregroundStyle(Color.waveAccent)
                    .accessibilityHidden(true)
                Text(t).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .liquidGlassCard(radius: 12)
            .contentShape(.rect)
        }.buttonStyle(.plain)
    }
    private func search(_ q:String){ navigator.searchQuery = q; navigator.tab = .search }
    private func load() async {
        if let page = try? await services.catalog.home(continuation:nil) { shelves = page.shelves }
        loaded = true
    }
}

/// Radio: Infinite Radio page reusing Home's station.
struct RadioView: View {
    @Environment(AppServices.self) private var services
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Radio").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                        Text("Endless stations built from what you love.").font(.subheadline).foregroundStyle(Color.waveSecondary)
                    }
                    EditorialHairline()
                }.padding(.horizontal, Metrics.margin)
                SpotifyShelf()
                let seeds = InfiniteRadio.seeds(liked: services.library.liked, history: services.library.history, on: .now)
                if seeds.isEmpty {
                    ContentUnavailableView("Like or play a song first", systemImage:"dot.radiowaves.left.and.right", description:Text("Your Infinite Radio station builds itself from your taste."))
                } else {
                    InfiniteRadio(seeds: seeds).padding(.horizontal, Metrics.margin)
                }
            }.padding(.top, 4).padding(.bottom, Metrics.sectionGap).readableWidth()
        }.tabScreen().navigationTitle("Radio")
    }
}
