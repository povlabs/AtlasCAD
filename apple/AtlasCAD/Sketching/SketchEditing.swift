import Foundation
import simd

/// A place in the sketch, and the point it is attached to, if any.
struct Snap: Equatable {
    var position: SIMD2<Double>
    var point: PointRef?
}

// Drawing. These only change the value; the caller solves the result.
extension Sketch {
    /// The nearest existing point within `reach`, otherwise a grid position.
    func snap(_ p: SIMD2<Double>, reach: Double, grid: Double, excluding: Set<UInt32> = []) -> Snap {
        let near = points.filter { $0.entity == 0 || !excluding.contains($0.entity) }
            .compactMap { ref in position(ref).map { (ref, $0, simd_distance($0, p)) } }
            .filter { $0.2 <= reach }.min { $0.2 < $1.2 }
        if let near { return Snap(position: near.1, point: near.0) }
        guard grid > 0 else { return Snap(position: p, point: nil) }
        return Snap(position: (p / grid).rounded(.toNearestOrAwayFromZero) * grid, point: nil)
    }

    /// Levels a nearly horizontal or vertical line whose end is not attached.
    static func levelled(from start: SIMD2<Double>, to end: Snap) -> (end: Snap, kind: SketchConstraint.Kind?) {
        let delta = end.position - start
        guard end.point == nil else { return (end, nil) }
        let slope = 0.07  // about 4 degrees
        if abs(delta.y) <= slope * abs(delta.x) {
            return (Snap(position: SIMD2(end.position.x, start.y), point: nil), .horizontal)
        }
        if abs(delta.x) <= slope * abs(delta.y) {
            return (Snap(position: SIMD2(start.x, end.position.y), point: nil), .vertical)
        }
        return (end, nil)
    }

    @discardableResult
    mutating func constrain(_ kind: SketchConstraint.Kind, _ a: PointRef, _ b: PointRef,
                            value: Double = 0) -> UInt32 {
        let id = makeID()
        constraints.append(SketchConstraint(id: id, kind: kind, a: a, b: b, value: value))
        return id
    }

    /// Nil when the line would be too short to be meant.
    mutating func addLine(from start: Snap, to end: Snap) -> UInt32? {
        let (end, level) = Self.levelled(from: start.position, to: end)
        guard simd_distance(start.position, end.position) >= 0.01 else { return nil }
        let id = makeID()
        entities.append(SketchEntity(id: id, shape: .line(start: start.position, end: end.position)))
        attach(PointRef(entity: id, role: .start), to: start)
        attach(PointRef(entity: id, role: .end), to: end)
        if let level { constrain(level, .curve(id), .curve(id)) }
        return id
    }

    /// Four joined lines: bottom, right, top, left.
    mutating func addRectangle(from first: Snap, to second: Snap) -> [UInt32]? {
        let low = simd_min(first.position, second.position), high = simd_max(first.position, second.position)
        guard high.x - low.x >= 0.01, high.y - low.y >= 0.01 else { return nil }
        let corners = [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y)]
        let ids = corners.map { _ in makeID() }
        for i in 0..<4 {
            entities.append(SketchEntity(id: ids[i], shape: .line(start: corners[i], end: corners[(i + 1) % 4])))
        }
        for i in 0..<4 {
            constrain(.coincident, PointRef(entity: ids[i], role: .end),
                      PointRef(entity: ids[(i + 1) % 4], role: .start))
            constrain(i % 2 == 0 ? .horizontal : .vertical, .curve(ids[i]), .curve(ids[i]))
        }
        for snap in [first, second] {
            if let corner = corners.firstIndex(of: snap.position) {
                attach(PointRef(entity: ids[corner], role: .start), to: snap)
            }
        }
        return ids
    }

    mutating func addCircle(center: Snap, radius: Double) -> UInt32? {
        guard radius >= 0.01 else { return nil }
        let id = makeID()
        entities.append(SketchEntity(id: id, shape: .circle(center: center.position, radius: radius)))
        attach(PointRef(entity: id, role: .center), to: center)
        return id
    }

    private mutating func attach(_ point: PointRef, to snap: Snap) {
        if let target = snap.point { constrain(.coincident, point, target) }
    }
}

/// What can be done with the current selection.
enum SketchAction: Hashable, Identifiable {
    case dimension(SketchConstraint.Kind)
    case relation(SketchConstraint.Kind)
    var id: Self { self }
}

extension Sketch {
    private func isLine(_ ref: PointRef) -> Bool {
        if !ref.isPoint, case .line = entity(ref.entity)?.shape { return true }
        return false
    }
    private func isCircle(_ ref: PointRef) -> Bool {
        if !ref.isPoint, case .circle = entity(ref.entity)?.shape { return true }
        return false
    }

    func actions(for selection: [PointRef]) -> [SketchAction] {
        guard let first = selection.first else { return [] }
        if selection.count == 1 {
            if first == .origin { return [] }
            if first.isPoint { return [.dimension(.distanceX), .dimension(.distanceY)] }
            return isLine(first)
                ? [.dimension(.distance), .relation(.horizontal), .relation(.vertical)]
                : [.dimension(.diameter)]
        }
        guard selection.count == 2 else { return [] }
        let second = selection[1]
        switch (first.isPoint, second.isPoint) {
        case (true, true):
            return [.dimension(.distance), .dimension(.distanceX), .dimension(.distanceY),
                    .relation(.coincident), .relation(.horizontal), .relation(.vertical)]
        case (true, false), (false, true):
            let curve = first.isPoint ? second : first
            return (isLine(curve) ? [.dimension(.distance)] : []) + [.relation(.pointOn)]
        case (false, false):
            if isLine(first), isLine(second) {
                return [.relation(.parallel), .relation(.perpendicular), .relation(.equal)]
            }
            return isCircle(first) && isCircle(second) ? [.relation(.equal)] : [.relation(.tangent)]
        }
    }

    /// The references a constraint of this kind takes for a selection.
    func operands(_ kind: SketchConstraint.Kind, _ selection: [PointRef]) -> (PointRef, PointRef)? {
        guard let first = selection.first else { return nil }
        guard selection.count == 2 else {
            switch kind {
            // A single point is measured from the origin.
            case .distanceX, .distanceY: return first.isPoint ? (.origin, first) : nil
            default: return first.isPoint ? nil : (first, first)
            }
        }
        let second = selection[1]
        switch kind {
        case .pointOn, .distance: return first.isPoint ? (first, second) : (second, first)
        case .tangent: return isLine(first) ? (first, second) : (second, first)
        default: return (first, second)
        }
    }

    /// Current size of a dimension, signed for the X and Y kinds.
    func measure(_ kind: SketchConstraint.Kind, _ a: PointRef, _ b: PointRef) -> Double? {
        switch kind {
        case .diameter:
            if case .circle(_, let radius) = entity(a.entity)?.shape { return 2 * radius }
            return nil
        case .distanceX, .distanceY:
            guard let p = position(a), let q = position(b) else { return nil }
            return kind == .distanceX ? q.x - p.x : q.y - p.y
        case .distance:
            if a.isPoint, b.isPoint {
                guard let p = position(a), let q = position(b) else { return nil }
                return simd_distance(p, q)
            }
            guard case .line(let start, let end) = entity(b.entity)?.shape else { return nil }
            let along = end - start
            guard a.isPoint, let p = position(a) else { return simd_length(along) }
            return abs(along.x * (p.y - start.y) - along.y * (p.x - start.x)) / simd_length(along)
        default: return nil
        }
    }

    /// Sets a dimension, changing an existing one between the same geometry.
    /// Entered sizes are positive; the side the geometry is on now is kept.
    mutating func setDimension(_ kind: SketchConstraint.Kind, _ a: PointRef, _ b: PointRef,
                               to size: Double) -> UInt32 {
        var value = size
        if kind == .distanceX || kind == .distanceY, size > 0, (measure(kind, a, b) ?? 0) < 0 { value = -size }
        if let index = constraints.firstIndex(where: {
            $0.kind == kind && (($0.a == a && $0.b == b) || ($0.a == b && $0.b == a))
        }) {
            let flipped = constraints[index].a != a
            constraints[index].value = flipped && (kind == .distanceX || kind == .distanceY) ? -value : value
            return constraints[index].id
        }
        return constrain(kind, a, b, value: value)
    }
}
