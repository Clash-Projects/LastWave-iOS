import Foundation

/// One filter of a headphone correction.
struct SoundFilter: Codable, Hashable, Sendable {
    enum Shape: Int, Codable, CaseIterable, Sendable {
        case peak, lowShelf, highShelf
        var title: String { switch self { case .peak: "Peak"; case .lowShelf: "Low Shelf"; case .highShelf: "High Shelf" } }
    }

    static let flat = SoundFilter(shape: .peak, frequency: 1_000, gain: 0, quality: 1)

    var shape: Shape
    var frequency: Double
    /// In dB.
    var gain: Double
    /// How narrow it is.
    var quality: Double
}

/// A measured pair of headphones in the AutoEq collection.
struct HeadphoneModel: Codable, Hashable, Identifiable, Sendable {
    var name: String
    /// Who measured it, and on what.
    var source: String
    /// Folder in the collection, percent-encoded.
    var path: String
    var id: String { path }
}

/// What makes those headphones sound the way they should.
struct HeadphoneProfile: Codable, Hashable, Sendable {
    static let largest = 20

    var model: HeadphoneModel
    /// In dB.
    var preamp: Double
    var filters: [SoundFilter]
}

/// Implemented by `HeadphoneCatalog`.
protocol HeadphoneProviding: Sendable {
    func models(matching query: String) async throws -> [HeadphoneModel]
    func profile(of model: HeadphoneModel) async throws -> HeadphoneProfile
}
