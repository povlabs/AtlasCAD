import Foundation

/// A part as the person designed it: features in order, each with its sketch. The
/// first may be an imported solid instead. A plain value, so undo keeps earlier
/// copies and saving encodes one. The finished solid is always rebuilt from it
/// and never stored.
struct PartDocument: Codable, Equatable, Sendable {
    /// See docs/ARCHITECTURE.md for the change that owns each number.
    static let currentVersion = 3

    private(set) var version = PartDocument.currentVersion
    private(set) var units = "mm"
    private(set) var nextID: UInt32 = 1
    var features: [PartFeature] = []

    mutating func makeID() -> UInt32 {
        defer { nextID += 1 }
        return nextID
    }

    func feature(_ id: UInt32) -> PartFeature? {
        features.first { $0.id == id }
    }

    /// Replaces the feature with the same ID, or appends it.
    mutating func put(_ feature: PartFeature) {
        if let index = features.firstIndex(where: { $0.id == feature.id }) {
            features[index] = feature
        } else {
            features.append(feature)
        }
    }

    enum ReadError: LocalizedError, Equatable {
        case newerVersion, unsupportedVersion, damaged

        var errorDescription: String? {
            switch self {
            case .newerVersion: return String(localized: "This part was saved by a newer version of AtlasCAD.")
            case .unsupportedVersion:
                return String(localized: "This part was saved in a format that this version of AtlasCAD cannot open. It was not changed.")
            case .damaged: return String(localized: "This part file is damaged. It was not changed.")
            }
        }
    }

    /// Refuses to write what `init(decoding:)` would refuse to read.
    func encoded() throws -> Data {
        guard isConsistent else { throw ReadError.damaged }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Refuses anything it cannot fully understand rather than losing parts of it.
    /// An older file becomes the current version in memory only. The file itself
    /// changes with the next save.
    init(decoding data: Data) throws {
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { throw ReadError.damaged }
        switch header.version {
        case 1, Self.currentVersion: break
        case 2: throw ReadError.unsupportedVersion  // belongs to #24, which is not in this app yet
        case (Self.currentVersion + 1)...: throw ReadError.newerVersion
        default: throw ReadError.damaged
        }
        guard var document = try? decoder.decode(PartDocument.self, from: data), document.isConsistent,
              // Version 1 had no imports.
              header.version != 1 || document.features.allSatisfy({ $0.imported == nil }) else {
            throw ReadError.damaged
        }
        document.version = Self.currentVersion
        self = document
    }

    init() {}

    private var isConsistent: Bool {
        let ids = features.map(\.id)
        // Half the range is far beyond real use and keeps `makeID` from overflowing.
        return units == "mm" && Set(ids).count == ids.count && nextID <= .max / 2
            && ids.allSatisfy { $0 > 0 && $0 < nextID }
            && features.allSatisfy { $0.sketch.isConsistent }
            && features.dropFirst().allSatisfy { $0.imported == nil }
            && features.allSatisfy { $0.isSketchedOrImported }
    }
}

/// Raw values are stored in files and match the C interface.
struct PartFeature: Codable, Equatable, Identifiable, Sendable {
    enum Operation: Int32, Codable, Sendable { case add = 1, cut = 2 }
    enum Extent: Int32, Codable, Sendable { case oneSide = 1, symmetric = 2, throughAll = 3 }

    let id: UInt32
    var plane: SketchPlane
    var sketch: Sketch
    var operation = Operation.add
    var extent = Extent.oneSide
    var reversed = false
    /// Millimetres. Kept while the extent is through all, so switching back works.
    var distance = 10.0
    /// Set for a solid from a STEP file, which can only be the first feature. The
    /// sketch and the settings above then mean nothing and keep their defaults.
    var imported: ImportedSolid?
}

extension PartFeature {
    init(id: UInt32, imported: ImportedSolid) {
        self.init(id: id, plane: .xy, sketch: Sketch(), imported: imported)
    }

    /// False for an import that also carries a sketch or settings.
    fileprivate var isSketchedOrImported: Bool {
        imported.map { self == PartFeature(id: id, imported: $0) } ?? true
    }
}

enum SketchPlane: Codable, Hashable, Sendable {
    case xy, xz, yz
    /// The face made by a feature, not a number in the finished part, which would change.
    case face(FaceName)
}

struct FaceName: Codable, Hashable, Sendable {
    enum Role: Int32, Codable, Sendable { case none = 0, start = 1, end = 2, side = 3, imported = 4 }
    var feature: UInt32
    var role: Role
    /// The sketch entity that made a side, or the number of an imported face in
    /// the stored solid, which never changes.
    var entity: UInt32
}

/// Right-handed sketch frame in world millimetres.
struct PlaneFrame: Equatable, Sendable {
    var origin: SIMD3<Double>
    var x: SIMD3<Double>
    var y: SIMD3<Double>
    var normal: SIMD3<Double>

    func world(_ p: SIMD2<Double>) -> SIMD3<Double> { origin + x * p.x + y * p.y }
}
