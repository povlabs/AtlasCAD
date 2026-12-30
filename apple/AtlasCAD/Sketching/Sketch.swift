import Foundation
import simd

/// Curves and constraints in the plane of a sketch, in millimetres.
struct Sketch: Codable, Equatable, Sendable {
    private(set) var nextID: UInt32 = 1
    var entities: [SketchEntity] = []
    var constraints: [SketchConstraint] = []

    mutating func makeID() -> UInt32 {
        defer { nextID += 1 }
        return nextID
    }

    func entity(_ id: UInt32) -> SketchEntity? {
        entities.first { $0.id == id }
    }

    func position(_ point: PointRef) -> SIMD2<Double>? {
        if point == .origin { return .zero }
        switch (entity(point.entity)?.shape, point.role) {
        case (.line(let start, _), .start): return start
        case (.line(_, let end), .end): return end
        case (.circle(let center, _), .center): return center
        default: return nil
        }
    }

    /// Every point that can be snapped to or selected, the origin first.
    var points: [(ref: PointRef, position: SIMD2<Double>)] {
        var all = [(ref: PointRef.origin, position: SIMD2<Double>.zero)]
        for entity in entities {
            switch entity.shape {
            case .line(let start, let end):
                all.append((PointRef(entity: entity.id, role: .start), start))
                all.append((PointRef(entity: entity.id, role: .end), end))
            case .circle(let center, _):
                all.append((PointRef(entity: entity.id, role: .center), center))
            }
        }
        return all
    }

    mutating func remove(_ ids: Set<UInt32>) {
        entities.removeAll { ids.contains($0.id) }
        constraints.removeAll { ids.contains($0.a.entity) || ids.contains($0.b.entity) }
    }

    var isConsistent: Bool {
        let entityIDs = entities.map(\.id), constraintIDs = constraints.map(\.id)
        let all = entityIDs + constraintIDs
        return Set(all).count == all.count && nextID <= .max / 2 && all.allSatisfy { $0 > 0 && $0 < nextID }
            && constraints.allSatisfy { rule in
                [rule.a, rule.b].allSatisfy { $0.entity == 0 || entityIDs.contains($0.entity) }
            }
    }
}

struct SketchEntity: Codable, Equatable, Identifiable, Sendable {
    enum Shape: Codable, Equatable, Sendable {
        case line(start: SIMD2<Double>, end: SIMD2<Double>)
        case circle(center: SIMD2<Double>, radius: Double)
    }

    let id: UInt32
    var shape: Shape
    /// A guide that is never part of the solid.
    var isConstruction = false

    func distance(to p: SIMD2<Double>) -> Double {
        switch shape {
        case .line(let start, let end):
            let along = end - start
            let t = min(max(simd_dot(p - start, along) / max(simd_length_squared(along), 1e-300), 0), 1)
            return simd_distance(p, start + along * t)
        case .circle(let center, let radius):
            return abs(simd_distance(p, center) - radius)
        }
    }
}

/// A point of an entity, or the whole curve. Entity 0 is the sketch origin.
struct PointRef: Codable, Hashable, Sendable {
    enum Role: Int32, Codable, Sendable { case curve = 0, start = 1, end = 2, center = 3 }
    var entity: UInt32
    var role: Role

    static let origin = PointRef(entity: 0, role: .curve)
    static func curve(_ id: UInt32) -> PointRef { PointRef(entity: id, role: .curve) }
    var isPoint: Bool { entity == 0 || role != .curve }
}

struct SketchConstraint: Codable, Equatable, Identifiable, Sendable {
    /// Raw values are stored in files and match the C interface.
    enum Kind: Int32, Codable, Sendable {
        case coincident = 1, horizontal, vertical, parallel, perpendicular, equal
        case pointOn, tangent, distance, distanceX, distanceY, diameter

        var hasValue: Bool { rawValue >= Kind.distance.rawValue }
    }

    let id: UInt32
    var kind: Kind
    var a: PointRef
    var b: PointRef
    var value = 0.0
}
