import Foundation
import Observation

/// Suggestions while typing and results after a search. Only the latest request may change what is shown.
@MainActor
@Observable
final class SearchModel {
    /// What the results are for; nil while the text is being edited.
    private(set) var submitted: String?
    private(set) var scope: SearchScope = .all
    private(set) var suggestions: [String] = []
    private(set) var results: [SearchScope: SearchResults] = [:]
    private(set) var failure: String?

    @ObservationIgnored private let catalog: any MusicCatalog
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private(set) var request: Task<Void, Never>?

    init(catalog: any MusicCatalog, debounce: Duration = .milliseconds(250)) {
        self.catalog = catalog
        self.debounce = debounce
    }

    /// The text changed under the user's fingers.
    func edit(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != submitted else { return }
        submitted = nil
        request?.cancel()
        guard !text.isEmpty else {
            suggestions = []
            return
        }
        request = Task {
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled, let found = try? await catalog.suggestions(for: text), !Task.isCancelled else { return }
            suggestions = found.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }
    }

    /// Goes to the results. Asking again for the same text only repeats a search that failed.
    func submit(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return edit("") }
        guard text != submitted || failure != nil else { return }
        submitted = text
        suggestions = []
        results = [:]
        select(.all)
    }

    func select(_ scope: SearchScope) {
        self.scope = scope
        request?.cancel()
        failure = nil
        guard let query = submitted, results[scope] == nil else { return }
        request = Task {
            do {
                let found = try await catalog.search(query, scope: scope)
                if !Task.isCancelled { results[scope] = found }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}
