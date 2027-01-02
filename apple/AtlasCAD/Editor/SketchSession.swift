import Foundation
import simd

enum SketchTool: CaseIterable { case select, line, rectangle, circle }

/// A size worth asking for right after drawing something.
struct SizeOffer: Equatable, Identifiable {
    enum Label { case length, width, height, diameter }
    let label: Label
    let kind: SketchConstraint.Kind
    let curve: UInt32
    var id: UInt32 { curve }
}

/// One sketch being edited. Nothing reaches the document until it is finished.
/// Holds no views, so tests can drive it with sketch coordinates.
struct SketchSession {
    /// The feature whose sketch this is, or the unused sketch itself. Nil for a new one.
    let feature: UInt32?
    let plane: SketchPlane
    let frame: PlaneFrame

    private(set) var solved: SolvedSketch
    private(set) var undoStack: [Sketch] = []
    private(set) var redoStack: [Sketch] = []
    var tool = SketchTool.rectangle { didSet { selection = []; offers = []; cancelTouch() } }
    var selection: [PointRef] = [] { didSet { if !selection.isEmpty { offers = [] } } }
    private(set) var offers: [SizeOffer] = [] { didSet { typed = [:] } }
    /// Text entered for the offers but not accepted yet, by offer.
    var typed: [UInt32: String] = [:]
    private(set) var preview: [SketchEntity.Shape] = []
    private(set) var snap: SIMD2<Double>?

    private enum Touch {
        case drawing(from: Snap)
        case moving(PointRef, before: Sketch, drag: SketchDrag?)
    }
    private var touch: Touch?

    var sketch: Sketch { solved.sketch }
    var isDefined: Bool { solved.freedom == 0 && !sketch.entities.isEmpty }

    init(feature: UInt32?, plane: SketchPlane, frame: PlaneFrame, sketch: Sketch) throws {
        self.feature = feature
        self.plane = plane
        self.frame = frame
        solved = try SketchSolver.solve(sketch)
        if !sketch.entities.isEmpty { tool = .select }
    }

    /// A tap on a drawing command. Tapping the active one returns to selecting.
    mutating func toggle(_ command: SketchTool) {
        tool = tool == command ? .select : command
    }

    func display(grid: Double) -> SketchDisplay {
        SketchDisplay(frame: frame, sketch: sketch, grid: grid, isDefined: isDefined,
                      selection: selection, preview: preview, snap: snap)
    }

    // MARK: Changes

    /// Solves and records a change. Throws and changes nothing if it cannot hold.
    mutating func apply(_ next: Sketch, refusingImplied id: UInt32? = nil) throws {
        let result = try SketchSolver.solve(next)
        if let id, result.implied.contains(id) { throw SketchSessionError.alreadyDetermined }
        guard result.sketch != sketch else { return }
        undoStack.append(sketch)
        redoStack = []
        solved = result
        let kept = result.sketch
        selection.removeAll { kept.position($0) == nil && kept.entity($0.entity) == nil }
    }

    mutating func undo() {
        guard let earlier = undoStack.popLast(), let result = try? SketchSolver.solve(earlier) else { return }
        redoStack.append(sketch)
        solved = result
        selection = []
        offers = []
    }

    mutating func redo() {
        guard let later = redoStack.popLast(), let result = try? SketchSolver.solve(later) else { return }
        undoStack.append(sketch)
        solved = result
        selection = []
        offers = []
    }

    mutating func perform(_ action: SketchAction, size: Double? = nil) throws {
        var next = sketch
        switch action {
        case .relation(let kind):
            guard let (a, b) = sketch.operands(kind, selection) else { return }
            let id = next.constrain(kind, a, b)
            try apply(next, refusingImplied: id)
            selection = []
        case .dimension(let kind):
            guard let size, let (a, b) = sketch.operands(kind, selection) else { return }
            let isNew = sketch.constraints.count
            let id = next.setDimension(kind, a, b, to: size)
            try apply(next, refusingImplied: next.constraints.count > isNew ? id : nil)
        }
    }

    /// Sets several sizes in one undo step.
    mutating func accept(_ sizes: [(offer: SizeOffer, size: Double)]) throws {
        var next = sketch
        for (offer, size) in sizes {
            _ = next.setDimension(offer.kind, .curve(offer.curve), .curve(offer.curve), to: size)
        }
        try apply(next)
        offers = []
    }

    /// What the field of an offer shows: the typed text, or the drawn size.
    func text(of offer: SizeOffer) -> String {
        typed[offer.id] ?? sketch.measure(offer.kind, .curve(offer.curve), .curve(offer.curve)).map(Measure.field) ?? ""
    }

    /// Accepts the offers as their fields show them. With `typedOnly`, a field
    /// that nobody changed adds no dimension. Keeps everything if one is no size.
    mutating func acceptOffers(typedOnly: Bool = false) throws {
        let chosen = typedOnly ? offers.filter { typed[$0.id] != nil } : offers
        guard !chosen.isEmpty else { return }
        var sizes: [(offer: SizeOffer, size: Double)] = []
        for offer in chosen {
            guard let size = Measure.parse(text(of: offer)), size > 0 else { throw SketchSessionError.notASize }
            sizes.append((offer: offer, size: size))
        }
        try accept(sizes)
    }

    mutating func dismissOffers() { offers = [] }

    mutating func setValue(_ size: Double, of constraint: UInt32) throws {
        var next = sketch
        guard let index = next.constraints.firstIndex(where: { $0.id == constraint }) else { return }
        let old = next.constraints[index].value
        next.constraints[index].value = old < 0 && size > 0 ? -size : size
        try apply(next)
    }

    mutating func removeConstraint(_ id: UInt32) throws {
        var next = sketch
        next.constraints.removeAll { $0.id == id }
        try apply(next)
    }

    mutating func deleteSelection() throws {
        var next = sketch
        next.remove(Set(selection.map(\.entity)).subtracting([0]))
        selection = []
        try apply(next)
    }

    mutating func toggleConstruction() throws {
        var next = sketch
        let ids = Set(selection.map(\.entity))
        for index in next.entities.indices where ids.contains(next.entities[index].id) {
            next.entities[index].isConstruction.toggle()
        }
        try apply(next)
    }

    // MARK: Touch, in sketch coordinates

    /// `reach` is how far a finger may miss, in millimetres.
    mutating func tap(_ p: SIMD2<Double>, reach: Double) {
        guard tool == .select else { return }
        guard let hit = hit(p, reach: reach) else { selection = []; return }
        if let index = selection.firstIndex(of: hit) {
            selection.remove(at: index)
        } else {
            // Two things at most: every relation is between one or two.
            selection = Array((selection + [hit]).suffix(2))
        }
    }

    func hit(_ p: SIMD2<Double>, reach: Double) -> PointRef? {
        let near = sketch.snap(p, reach: reach, grid: 0)
        // A circle's centre must stay reachable, but a curve under the finger
        // beats a point that is further away than half the reach.
        let curve = sketch.entities.map { ($0.id, $0.distance(to: p)) }.filter { $0.1 <= reach }
            .min { $0.1 < $1.1 }
        if let point = near.point {
            // Joined points: prefer one that belongs to a curve over the origin.
            let same = sketch.points.last { $0.position == near.position }?.ref ?? point
            guard let curve, simd_distance(near.position, p) > reach / 2 else { return same }
            return .curve(curve.0)
        }
        return curve.map { .curve($0.0) }
    }

    mutating func begin(_ p: SIMD2<Double>, reach: Double, grid: Double) {
        cancelTouch()
        offers = []
        if tool == .select {
            guard let hit = hit(p, reach: reach), hit != .origin else { return }
            let point = hit.isPoint ? hit : sketch.points.filter { $0.ref.entity == hit.entity }
                .min { simd_distance($0.position, p) < simd_distance($1.position, p) }?.ref
            if let point { touch = .moving(point, before: sketch, drag: nil) }
        } else {
            let start = sketch.snap(p, reach: reach, grid: grid)
            touch = .drawing(from: start)
            snap = start.point == nil ? nil : start.position
        }
    }

    mutating func move(_ p: SIMD2<Double>, reach: Double, grid: Double) {
        switch touch {
        case .moving(let point, let before, var drag):
            // Made on the first move, so a tap does not pay for it, and again if
            // something else, such as undo, changed the sketch in between.
            if drag?.sketch != sketch {
                drag = try? SketchDrag(sketch, point: point)
                touch = .moving(point, before: before, drag: drag)
            }
            // A position the constraints refuse simply does not follow the finger.
            // Freedom and free parts cannot change while only positions do.
            if let next = try? drag?.move(to: p) { solved.sketch = next }
        case .drawing(let start):
            let end = sketch.snap(p, reach: reach, grid: grid)
            snap = end.point == nil ? nil : end.position
            preview = shapes(from: start, to: end, at: p, grid: grid)
        case nil: break
        }
    }

    mutating func end(_ p: SIMD2<Double>, reach: Double, grid: Double) throws {
        move(p, reach: reach, grid: grid)
        let ended = touch
        touch = nil
        preview = []
        snap = nil
        switch ended {
        case .moving(_, let before, _):
            if sketch != before {
                undoStack.append(before)
                redoStack = []
            }
        case .drawing(let start):
            var next = sketch
            let end = sketch.snap(p, reach: reach, grid: grid)
            var made: [SizeOffer] = []
            switch tool {
            case .line:
                made = next.addLine(from: start, to: end)
                    .map { [SizeOffer(label: .length, kind: .distance, curve: $0)] } ?? []
            case .rectangle:
                made = next.addRectangle(from: start, to: end).map {
                    [SizeOffer(label: .width, kind: .distance, curve: $0[0]),
                     SizeOffer(label: .height, kind: .distance, curve: $0[1])]
                } ?? []
            case .circle:
                made = next.addCircle(center: start, radius: radius(from: start, to: p, grid: grid))
                    .map { [SizeOffer(label: .diameter, kind: .diameter, curve: $0)] } ?? []
            case .select: break
            }
            guard !made.isEmpty else { return }
            try apply(next)
            offers = made
        case nil: break
        }
    }

    mutating func cancelTouch() {
        if case .moving(_, let before, _) = touch { solved.sketch = before }
        touch = nil
        preview = []
        snap = nil
    }

    private func radius(from start: Snap, to p: SIMD2<Double>, grid: Double) -> Double {
        let step = grid / 2
        return max((simd_distance(start.position, p) / step).rounded() * step, step)
    }

    private func shapes(from start: Snap, to end: Snap, at p: SIMD2<Double>, grid: Double) -> [SketchEntity.Shape] {
        switch tool {
        case .select: return []
        case .line: return [.line(start: start.position, end: Sketch.levelled(from: start.position, to: end).end.position)]
        case .circle: return [.circle(center: start.position, radius: radius(from: start, to: p, grid: grid))]
        case .rectangle:
            let a = start.position, c = end.position
            let corners = [a, SIMD2(c.x, a.y), c, SIMD2(a.x, c.y)]
            return (0..<4).map { .line(start: corners[$0], end: corners[($0 + 1) % 4]) }
        }
    }
}

enum SketchSessionError: LocalizedError {
    case alreadyDetermined, notASize
    var errorDescription: String? {
        switch self {
        case .alreadyDetermined: return String(localized: "Other dimensions already determine this, so it was not added.")
        case .notASize: return String(localized: "Enter every size as a number above 0, or skip the sizes.")
        }
    }
}
