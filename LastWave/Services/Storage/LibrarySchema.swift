import Foundation
import OSLog
import SwiftData

enum LibrarySchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [LibraryRecord.self] }

    /// One entry of one list. The payload is the entry's own JSON, so a new optional field needs no migration.
    @Model
    final class LibraryRecord {
        @Attribute(.unique) var key: String
        var list: String
        /// Lists show the newest first.
        var date: Date
        var payload: Data

        init(key: String, list: String, date: Date, payload: Data) {
            self.key = key
            self.list = list
            self.date = date
            self.payload = payload
        }
    }
}

enum LibraryMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [LibrarySchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

typealias LibraryRecord = LibrarySchemaV1.LibraryRecord

enum LibraryList: String, Sendable {
    case liked, playlists, albums, artists, history, searches
}

/// The library's file. Every call opens its own context, so writes can run on any thread.
struct LibraryDatabase: Sendable {
    enum Change: Sendable {
        /// `movesToTop` false keeps the entry's place in its list.
        case put(LibraryList, id: String, date: Date, movesToTop: Bool, any Encodable & Sendable)
        case putAll(LibraryList, [Row])
        case remove(LibraryList, ids: [String])
        case clear(LibraryList)
    }

    struct Row: Sendable {
        var id: String
        var date: Date
        var value: any Encodable & Sendable
    }

    private static let log = Logger(subsystem: "in.clashprojects.lastwave", category: "library")
    /// Nil when not even memory could be set up; the library then lasts until the app quits.
    private let container: ModelContainer?

    init(folder: URL) {
        let file = folder.appending(path: "Library.store")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            container = try Self.open(file)
        } catch {
            Self.log.error("The library could not be opened, starting a new one: \(error)")
            // Never deleted: the old files are renamed, so what is in them can still be recovered.
            let stamp = Int(Date.now.timeIntervalSince1970)
            for ending in ["", "-shm", "-wal"] {
                try? FileManager.default.moveItem(
                    at: folder.appending(path: "Library.store\(ending)"),
                    to: folder.appending(path: "Library-damaged-\(stamp).store\(ending)")
                )
            }
            container = (try? Self.open(file)) ?? (try? Self.open(nil))
        }
    }

    private static func open(_ file: URL?) throws -> ModelContainer {
        let schema = Schema(versionedSchema: LibrarySchemaV1.self)
        let configuration = if let file {
            ModelConfiguration(schema: schema, url: file, cloudKitDatabase: .none)
        } else {
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, groupContainer: .none, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, migrationPlan: LibraryMigrationPlan.self, configurations: [configuration])
    }

    func entries<Entry: Decodable>(of list: LibraryList, as type: Entry.Type) -> [Entry] {
        guard let container else { return [] }
        let name = list.rawValue
        let newestFirst = FetchDescriptor<LibraryRecord>(
            predicate: #Predicate<LibraryRecord> { $0.list == name },
            sortBy: [SortDescriptor(\LibraryRecord.date, order: .reverse)]
        )
        let decoder = JSONDecoder()
        do {
            return try ModelContext(container).fetch(newestFirst).compactMap { try? decoder.decode(type, from: $0.payload) }
        } catch {
            Self.log.error("Reading the library failed: \(error)")
            return []
        }
    }

    func apply(_ change: Change) {
        guard let container else { return }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        do {
            switch change {
            case .put(let list, let id, let date, let movesToTop, let value):
                let payload = try JSONEncoder().encode(value)
                let key = "\(list.rawValue)/\(id)"
                if let record = try context.fetch(FetchDescriptor<LibraryRecord>(predicate: #Predicate<LibraryRecord> { $0.key == key })).first {
                    record.payload = payload
                    if movesToTop { record.date = date }
                } else {
                    context.insert(LibraryRecord(key: key, list: list.rawValue, date: date, payload: payload))
                }
            case .putAll(let list, let rows):
                let name = list.rawValue
                let saved = try context.fetch(FetchDescriptor<LibraryRecord>(predicate: #Predicate<LibraryRecord> { $0.list == name }))
                let records = Dictionary(saved.map { ($0.key, $0) }) { first, _ in first }
                for row in rows {
                    let payload = try JSONEncoder().encode(row.value)
                    let key = "\(name)/\(row.id)"
                    if let record = records[key] {
                        record.payload = payload
                    } else {
                        context.insert(LibraryRecord(key: key, list: name, date: row.date, payload: payload))
                    }
                }
            case .remove(let list, let ids):
                let keys = ids.map { "\(list.rawValue)/\($0)" }
                try context.delete(model: LibraryRecord.self, where: #Predicate<LibraryRecord> { keys.contains($0.key) })
            case .clear(let list):
                let name = list.rawValue
                try context.delete(model: LibraryRecord.self, where: #Predicate<LibraryRecord> { $0.list == name })
            }
            try context.save()
        } catch {
            Self.log.error("Saving the library failed: \(error)")
        }
    }
}
