import AtlasCADCore
import Foundation

/// What can still move on an entity: the ends of a line, or the centre and size
/// of a circle.
struct FreeParts: OptionSet, Equatable {
    let rawValue: UInt32
    static let start = FreeParts(rawValue: UInt32(ATLAS_FREE_START))
    static let end = FreeParts(rawValue: UInt32(ATLAS_FREE_END))
    static let center = FreeParts(rawValue: UInt32(ATLAS_FREE_CENTER))
    static let radius = FreeParts(rawValue: UInt32(ATLAS_FREE_RADIUS))
}

struct SolvedSketch: Equatable {
    var sketch: Sketch
    /// Zero when the sketch is fully defined. Not counted after a drag.
    var freedom: Int
    /// Constraints that others already imply.
    var implied: Set<UInt32>
    /// By entity ID. An entity that cannot move has an empty set. Not worked out
    /// by a solve with a drag.
    var free: [UInt32: FreeParts]
}

enum SketchError: LocalizedError, Equatable {
    case conflict(Set<UInt32>)
    case unsolved
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .conflict: return String(localized: "This contradicts the other dimensions, so nothing was changed.")
        case .unsolved: return String(localized: "The sketch cannot take this shape, so nothing was changed.")
        case .invalid: return String(localized: "The sketch contains something that cannot be used.")
        }
    }
}

extension SketchError {
    fileprivate static func check(_ status: atlas_status, _ message: [CChar], conflict: Set<UInt32> = []) throws {
        switch status {
        case ATLAS_OK: break
        case ATLAS_ERROR_CONFLICT: throw SketchError.conflict(conflict)
        case ATLAS_ERROR_UNSOLVED: throw SketchError.unsolved
        default: throw SketchError.invalid(String(cString: message))
        }
    }
}

/// Calls the constraint solver. It has its own lock and sketches are small, so
/// this runs where it is called. `SketchDrag` is quicker for many frames in a row.
enum SketchSolver {
    static func solve(_ sketch: Sketch,
                      drag: (point: PointRef, to: SIMD2<Double>)? = nil) throws -> SolvedSketch {
        var entities = sketch.entities.map(\.cValue)
        let rules = sketch.constraints.map(\.cValue)
        var ids = [UInt32](repeating: 0, count: rules.count)
        var result = atlas_sketch_result()
        var message = [CChar](repeating: 0, count: Int(ATLAS_ERROR_MESSAGE_CAPACITY))
        let entityCount = UInt64(entities.count), ruleCount = UInt64(rules.count)
        let messageCount = UInt64(message.count)
        let input = entities
        var parts = [UInt32](repeating: 0, count: entities.count)

        let status: atlas_status
        if let drag {
            var pull = atlas_sketch_drag(entity: drag.point.entity, point: drag.point.role.rawValue,
                                         x: drag.to.x, y: drag.to.y)
            status = atlas_sketch_solve(input, entityCount, rules, ruleCount, &pull, &entities, &ids, &result,
                                        &message, messageCount)
        } else {
            status = atlas_sketch_analyze(input, entityCount, rules, ruleCount, &entities, &parts, entityCount,
                                          &ids, &result, &message, messageCount)
        }

        let named = Set(ids.prefix(Int(result.constraint_count)))
        try SketchError.check(status, message, conflict: named)
        var solved = sketch
        for index in solved.entities.indices {
            solved.entities[index].take(entities[index])
        }
        var free: [UInt32: FreeParts] = [:]
        if drag == nil {
            for (entity, bits) in zip(solved.entities, parts) { free[entity.id] = FreeParts(rawValue: bits) }
        }
        return SolvedSketch(sketch: solved, freedom: Int(result.degrees_of_freedom), implied: named, free: free)
    }
}

/// Pulls one point through many targets with one solver. Owns the C session.
final class SketchDrag {
    /// The last good geometry.
    private(set) var sketch: Sketch
    private let session: OpaquePointer

    init(_ sketch: Sketch, point: PointRef) throws {
        let entities = sketch.entities.map(\.cValue), rules = sketch.constraints.map(\.cValue)
        var message = [CChar](repeating: 0, count: Int(ATLAS_ERROR_MESSAGE_CAPACITY))
        let messageCount = UInt64(message.count)
        var made: OpaquePointer?
        let status = atlas_sketch_drag_begin(entities, UInt64(entities.count), rules, UInt64(rules.count),
                                             point.entity, point.role.rawValue, &made,
                                             &message, messageCount)
        try SketchError.check(status, message)
        guard let made else { throw SketchError.invalid("no session") }
        self.sketch = sketch
        session = made
    }

    deinit { atlas_sketch_drag_destroy(session) }

    /// Changes nothing if it throws.
    func move(to target: SIMD2<Double>) throws -> Sketch {
        var entities = [atlas_sketch_entity](repeating: atlas_sketch_entity(), count: sketch.entities.count)
        var message = [CChar](repeating: 0, count: Int(ATLAS_ERROR_MESSAGE_CAPACITY))
        let entityCount = UInt64(entities.count), messageCount = UInt64(message.count)
        let status = atlas_sketch_drag_move(session, target.x, target.y, &entities, entityCount,
                                            &message, messageCount)
        try SketchError.check(status, message)
        for index in entities.indices {
            sketch.entities[index].take(entities[index])
        }
        return sketch
    }
}

extension SketchConstraint {
    fileprivate var cValue: atlas_sketch_constraint {
        atlas_sketch_constraint(id: id, kind: kind.rawValue, entity_a: a.entity, point_a: a.role.rawValue,
                                entity_b: b.entity, point_b: b.role.rawValue, value: value)
    }
}

extension SketchEntity {
    var cValue: atlas_sketch_entity {
        var value = atlas_sketch_entity()
        value.id = id
        value.construction = isConstruction ? 1 : 0
        switch shape {
        case .line(let start, let end):
            value.kind = ATLAS_ENTITY_LINE
            value.v = (start.x, start.y, end.x, end.y)
        case .circle(let center, let radius):
            value.kind = ATLAS_ENTITY_CIRCLE
            value.v = (center.x, center.y, radius, 0)
        }
        return value
    }

    fileprivate mutating func take(_ value: atlas_sketch_entity) {
        switch shape {
        case .line: shape = .line(start: SIMD2(value.v.0, value.v.1), end: SIMD2(value.v.2, value.v.3))
        case .circle: shape = .circle(center: SIMD2(value.v.0, value.v.1), radius: value.v.2)
        }
    }
}
