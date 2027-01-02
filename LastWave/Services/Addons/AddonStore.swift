import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class AddonStore: AddonManaging {
    private(set) var addons: [InstalledAddon] = []
    private var healths: [InstalledAddon.ID: AddonHealth] = [:]
    private var checks: [InstalledAddon.ID: AddonCheck] = [:]

    @ObservationIgnored private var clients: [URL: AddonClient] = [:]
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private let storage: SecretStorage
    @ObservationIgnored private let secret: String?
    @ObservationIgnored private let fetch: ServiceFetch

    init(
        storage: SecretStorage = .keychain(service: "in.clashprojects.lastwave.addons"),
        secret: String? = Secrets.addonClientSecret,
        fetch: @escaping ServiceFetch = ServiceHTTP.live(idleTimeout: 10, totalTimeout: 12)
    ) {
        self.storage = storage
        self.secret = secret
        self.fetch = fetch
        load()
    }

    /// The enabled addons in priority order, ready to be asked.
    func sources() -> [(name: String, client: AddonClient)] {
        load()
        return addons.filter(\.isEnabled).map { ($0.name, client(for: $0.baseURL)) }
    }

    func health(of id: InstalledAddon.ID) -> AddonHealth { healths[id] ?? .unknown }

    @discardableResult
    func install(from address: String) async throws -> InstalledAddon {
        guard load() else { throw LastWaveError.invalidInput("Your addons can't be read until this device has been unlocked.") }
        let base = try AddonAddress.base(from: address)
        try refuseDuplicate(of: base)

        let client = AddonClient(base: base, secret: secret, fetch: fetch)
        let health = await client.health()
        if case .failed(let reason) = health { throw LastWaveError.notFound("The addon couldn't be added. \(reason)") }
        let manifest = try? await client.manifest()
        guard manifest?.offersMusic ?? true else { throw LastWaveError.invalidInput("That addon doesn't provide music.") }
        // Someone may have tapped twice while the addon was answering.
        try refuseDuplicate(of: base)

        let name = manifest.map(\.name).flatMap { $0.isEmpty ? nil : $0 } ?? base.host() ?? "Addon"
        let addon = InstalledAddon(id: UUID(), name: name, version: manifest?.version ?? "", baseURL: base, isEnabled: true)
        do {
            try save(addons + [addon])
        } catch {
            throw LastWaveError.badResponse("The addon works, but it couldn't be saved on this device.")
        }
        clients[base] = client
        healths[addon.id] = health
        return addon
    }

    func remove(_ id: InstalledAddon.ID) {
        for addon in addons where addon.id == id { clients[addon.baseURL] = nil }
        healths[id] = nil
        checks[id] = nil
        change { $0.removeAll { $0.id == id } }
    }

    func setEnabled(_ id: InstalledAddon.ID, _ enabled: Bool) {
        change { addons in
            guard let index = addons.firstIndex(where: { $0.id == id }) else { return }
            addons[index].isEnabled = enabled
        }
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        change { $0.move(fromOffsets: source, toOffset: destination) }
    }

    func lastCheck(of id: InstalledAddon.ID) -> AddonCheck? { checks[id] }

    func checkHealth(of id: InstalledAddon.ID) async {
        guard let addon = addons.first(where: { $0.id == id }) else { return }
        healths[id] = .checking
        let started = ContinuousClock.now
        let health = await client(for: addon.baseURL).health()
        let elapsed = started.duration(to: .now)
        guard addons.contains(where: { $0.id == id }) else { return }
        healths[id] = health
        let detail = switch health {
        case .ok(let words), .failed(let words): words
        case .unknown, .checking: ""
        }
        checks[id] = AddonCheck(
            latencyMilliseconds: Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000),
            checkedAt: .now, detail: detail
        )
    }

    private func refuseDuplicate(of base: URL) throws {
        if let addon = addons.first(where: { $0.baseURL == base }) {
            throw LastWaveError.invalidInput("\(addon.name) is already installed.")
        }
    }

    private func client(for base: URL) -> AddonClient {
        if let client = clients[base] { return client }
        let client = AddonClient(base: base, secret: secret, fetch: fetch)
        clients[base] = client
        return client
    }

    /// The Keychain is locked after a restart until the first unlock. Until it has been read nothing is written,
    /// or an empty list would replace the saved one.
    @discardableResult
    private func load() -> Bool {
        if isLoaded { return true }
        do {
            addons = try storage.load().flatMap { try? JSONDecoder().decode([InstalledAddon].self, from: $0) } ?? []
            isLoaded = true
        } catch {
            isLoaded = false
        }
        return isLoaded
    }

    private func change(_ edit: (inout [InstalledAddon]) -> Void) {
        guard load() else { return }
        var list = addons
        edit(&list)
        addons = list
        try? storage.save(JSONEncoder().encode(list))
    }

    private func save(_ list: [InstalledAddon]) throws {
        try storage.save(JSONEncoder().encode(list))
        addons = list
    }
}
