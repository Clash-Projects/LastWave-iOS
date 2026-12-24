import Observation
import SwiftUI

struct HomeView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        let catalog = services.catalog
        LoadingView {
            try await catalog.home(continuation: nil)
        } content: { page in
            HomeFeed(model: HomeModel(page: page, catalog: catalog))
        }
        .navigationTitle("Home")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.settings) { Label("Settings", systemImage: "gearshape") }
            }
        }
    }
}

private struct HomeFeed: View {
    @State var model: HomeModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Metrics.sectionGap) {
                ForEach(model.shelves) { ShelfView(shelf: $0) }
                if let next = model.continuation {
                    ZStack {
                        if model.hasFailed {
                            Button("Try Again") { Task { await model.loadMore() } }.buttonStyle(.bordered)
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: Metrics.minTapTarget)
                    .task(id: next) { await model.loadMore() }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, Metrics.sectionGap)
        }
        .refreshable { await model.refresh() }
        .overlay {
            if model.shelves.isEmpty, model.continuation == nil {
                ContentUnavailableView("Nothing Here Yet", systemImage: "music.note.house", description: Text("Pull down to try again."))
            }
        }
    }
}

@MainActor
@Observable
final class HomeModel {
    private(set) var shelves: [Shelf] = []
    /// Token of the next page; nil at the end.
    private(set) var continuation: String?
    private(set) var hasFailed = false

    @ObservationIgnored private let catalog: any MusicCatalog
    @ObservationIgnored private var usedTokens: Set<String> = []

    init(page: HomePage, catalog: any MusicCatalog) {
        self.catalog = catalog
        add(page)
    }

    func loadMore() async {
        guard let token = continuation else { return }
        hasFailed = false
        do {
            let page = try await catalog.home(continuation: token)
            // Pulling to refresh may have started the list over meanwhile.
            if continuation == token { add(page) }
        } catch {
            if !Task.isCancelled, continuation == token { hasFailed = true }
        }
    }

    /// Keeps what is on screen when it fails.
    func refresh() async {
        guard let page = try? await catalog.home(continuation: nil) else { return }
        shelves = []
        usedTokens = []
        hasFailed = false
        add(page)
    }

    private func add(_ page: HomePage) {
        var seen = Set(shelves.map(\.id))
        shelves += page.shelves.filter { !$0.items.isEmpty && seen.insert($0.id).inserted }
        // A token seen before would load the same pages forever.
        continuation = page.continuation.flatMap { usedTokens.insert($0).inserted ? $0 : nil }
    }
}
