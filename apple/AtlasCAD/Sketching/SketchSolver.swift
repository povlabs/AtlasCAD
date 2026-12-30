import AtlasCADCore
import Foundation

struct SolvedSketch: Equatable {
    var sketch: Sketch
    /// Zero when the sketch is fully defined. Not counted after a drag.
    var freedom: Int
    /// Constraints that others already imply.
    var implied: Set<UInt32>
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

/// Calls the constraint solver. It has its own lock and sketches are small, so
/// this runs where it is called, including once per frame while dragging.
enum SketchSolver {
    static func solve(_ sketch: Sketch,
                      drag: (point: PointRef, to: SIMD2<Double>)? = nil) throws -> SolvedSketch {
        var entities = sketch.entities.map(\.cValue)
        let rules = sketch.constraints.map {
            atlas_sketch_constraint(id: $0.id, kind: $0.kind.rawValue,
                                    entity_a: $0.a.entity, point_a: $0.a.role.rawValue,
                                    entity_b: $0.b.entity, point_b: $0.b.role.rawValue, value: $0.value)
        }
        var ids = [UInt32](repeating: 0, count: rules.count)
        var result = atlas_sketch_result()
        var message = [CChar](repeating: 0, count: Int(ATLAS_ERROR_MESSAGE_CAPACITY))
        let entityCount = UInt64(entities.count), ruleCount = UInt64(rules.count)
        let messageCount = UInt64(message.count)
        let input = entities

        func run(_ pull: UnsafePointer<atlas_sketch_drag>?) -> atlas_status {
            atlas_sketch_solve(input, entityCount, rules, ruleCount, pull, &entities, &ids, &result,
                               &message, messageCount)
        }
        let status: atlas_status
        if let drag {
            var pull = atlas_sketch_drag(entity: drag.point.entity, point: drag.point.role.rawValue,
                                         x: drag.to.x, y: drag.to.y)
            status = withUnsafePointer(to: &pull) { run($0) }
        } else {
            status = run(nil)
        }

        let named = Set(ids.prefix(Int(result.constraint_count)))
        switch status {
        case ATLAS_OK: break
        case ATLAS_ERROR_CONFLICT: throw SketchError.conflict(named)
        case ATLAS_ERROR_UNSOLVED: throw SketchError.unsolved
        default: throw SketchError.invalid(String(cString: message))
        }
        var solved = sketch
        for index in solved.entities.indices {
            solved.entities[index].take(entities[index])
        }
        return SolvedSketch(sketch: solved, freedom: Int(result.degrees_of_freedom), implied: named)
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
