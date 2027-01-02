import simd
import UIKit

/// What the overlay shows while a sketch is edited.
struct SketchDisplay: Equatable {
    var frame: PlaneFrame
    var sketch: Sketch
    var grid: Double
    var isDefined = false
    var selection: [PointRef] = []
    /// Curves being drawn, before they are part of the sketch.
    var preview: [SketchEntity.Shape] = []
    /// A point that the finger is snapping to.
    var snap: SIMD2<Double>?
}

/// An unused sketch of the part, shown while no sketch is edited.
struct FinishedSketch: Equatable {
    let id: UInt32
    var frame: PlaneFrame
    var sketch: Sketch
    var isSelected: Bool
}

extension Sketch {
    /// World corners of the rectangle around all curves. Empty without curves.
    func corners(on frame: PlaneFrame) -> [SIMD3<Double>] {
        let ends = entities.flatMap { entity -> [SIMD2<Double>] in
            switch entity.shape {
            case .line(let start, let end): return [start, end]
            case .circle(let center, let radius): return [center - SIMD2(radius, radius), center + SIMD2(radius, radius)]
            }
        }
        guard let first = ends.first else { return [] }
        let low = ends.reduce(first) { simd_min($0, $1) }, high = ends.reduce(first) { simd_max($0, $1) }
        return [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y)].map { frame.world($0) }
    }
}

/// Draws axes and sketches over the 3D view. Passes every touch through.
final class SketchOverlay: UIView {
    var camera = OrbitCamera(radius: 40) { didSet { if camera != oldValue { setNeedsDisplay() } } }
    var sketch: SketchDisplay? { didSet { if sketch != oldValue { setNeedsDisplay() } } }
    /// Unused sketches drawn outside sketch mode. Apart from `sketch`, which decides
    /// what a tap means.
    var finished: [FinishedSketch] = [] { didSet { if finished != oldValue { setNeedsDisplay() } } }
    /// Dimension texts as last drawn, for hit testing.
    private(set) var labels: [(constraint: UInt32, frame: CGRect)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        _ = registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SketchOverlay, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func point(_ world: SIMD3<Double>) -> CGPoint? {
        camera.project(world, viewport: bounds.size)
    }

    override func draw(_ rect: CGRect) {
        labels = []
        guard let context = UIGraphicsGetCurrentContext(), let scale = camera.scale(bounds.size) else { return }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        if let sketch { drawGrid(sketch, context, scale) }
        drawAxes(context, scale)
        for sketch in finished { draw(sketch, context) }
        if let sketch { draw(sketch, context, scale) }
    }

    /// Only the curves, without grid, points and sizes.
    private func draw(_ finished: FinishedSketch, _ context: CGContext) {
        let color = finished.isSelected ? UIColor.systemOrange : .adaptive(.darkGray, .lightGray)
        for entity in finished.sketch.entities {
            context.setLineDash(phase: 0, lengths: entity.isConstruction ? [7, 5] : [])
            stroke(outline(entity.shape, finished.frame), color, finished.isSelected ? 3.5 : 2, context)
        }
        context.setLineDash(phase: 0, lengths: [])
    }

    private func drawAxes(_ context: CGContext, _ scale: Double) {
        guard let origin = point(.zero) else { return }
        let length = 46 * scale
        let axes: [(SIMD3<Double>, UIColor, String)] = [
            (SIMD3(length, 0, 0), .systemRed, "X"), (SIMD3(0, length, 0), .systemGreen, "Y"),
            (SIMD3(0, 0, length), .systemBlue, "Z"),
        ]
        for (axis, color, name) in axes {
            guard let end = point(axis), hypot(end.x - origin.x, end.y - origin.y) > 6 else { continue }
            stroke([origin, end], color.withAlphaComponent(0.85), 2, context)
            name.draw(at: CGPoint(x: end.x + 3, y: end.y - 7),
                      withAttributes: [.font: UIFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: color])
        }
    }

    private func drawGrid(_ display: SketchDisplay, _ context: CGContext, _ scale: Double) {
        // Only the part of the plane that is on screen.
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: bounds.width, y: 0), CGPoint(x: 0, y: bounds.height),
                       CGPoint(x: bounds.width, y: bounds.height)]
            .compactMap { camera.intersect(display.frame, at: $0, viewport: bounds.size) }
        guard corners.count == 4, display.grid > 0 else { return }
        let low = corners.dropFirst().reduce(corners[0], simd_min) / display.grid
        let high = corners.dropFirst().reduce(corners[0], simd_max) / display.grid
        guard high.x - low.x < 600, high.y - low.y < 600 else { return }
        for horizontal in [true, false] {
            let range = horizontal ? (low.y, high.y) : (low.x, high.x)
            for i in Int(range.0.rounded(.up))...max(Int(range.0.rounded(.up)), Int(range.1.rounded(.down))) {
                let at = Double(i) * display.grid
                let ends = horizontal
                    ? [SIMD2(low.x * display.grid, at), SIMD2(high.x * display.grid, at)]
                    : [SIMD2(at, low.y * display.grid), SIMD2(at, high.y * display.grid)]
                let color = UIColor.adaptive(.black, .white).withAlphaComponent(i == 0 ? 0.35 : i.isMultiple(of: 5) ? 0.13 : 0.05)
                stroke(ends.compactMap { point(display.frame.world($0)) }, color, 1, context)
            }
        }
    }

    private func draw(_ display: SketchDisplay, _ context: CGContext, _ scale: Double) {
        let free = UIColor.adaptive(UIColor(red: 0.05, green: 0.35, blue: 0.90, alpha: 1), UIColor(hex: 0x62acff))
        let ink = display.isDefined ? UIColor.adaptive(UIColor(white: 0.08, alpha: 1), UIColor(hex: 0xf6f7fb)) : free
        let chosen = UIColor.systemOrange
        let sketch = display.sketch

        for entity in sketch.entities {
            let selected = display.selection.contains(.curve(entity.id))
            context.setLineDash(phase: 0, lengths: entity.isConstruction ? [7, 5] : [])
            stroke(outline(entity.shape, display.frame), selected ? chosen : ink, selected ? 4 : 2.5, context)
        }
        context.setLineDash(phase: 0, lengths: [])
        for shape in display.preview {
            stroke(outline(shape, display.frame), chosen, 2.5, context)
        }
        for (ref, position) in sketch.points {
            guard let at = point(display.frame.world(position)) else { continue }
            let selected = display.selection.contains(ref)
            dot(at, selected ? 6 : 3.5, selected ? chosen : ref == .origin ? .adaptive(.darkGray, .lightGray) : ink, context)
        }
        if let snap = display.snap, let at = point(display.frame.world(snap)) {
            context.setStrokeColor(chosen.cgColor)
            context.setLineWidth(2)
            context.strokeEllipse(in: CGRect(x: at.x - 9, y: at.y - 9, width: 18, height: 18))
        }
        for shape in display.preview {
            if let (text, position) = Self.size(of: shape) {
                label(text, near: display.frame.world(position), chosen)
            }
        }
        for constraint in sketch.constraints where constraint.kind.hasValue {
            guard let position = anchor(constraint, sketch) else { continue }
            let frame = label(Self.text(constraint), near: display.frame.world(position), ink)
            if let frame { labels.append((constraint.id, frame)) }
        }
    }

    private func outline(_ shape: SketchEntity.Shape, _ frame: PlaneFrame) -> [CGPoint] {
        switch shape {
        case .line(let start, let end):
            return [start, end].compactMap { point(frame.world($0)) }
        case .circle(let center, let radius):
            return (0...96).compactMap { step in
                let angle = Double(step) / 96 * 2 * .pi
                return point(frame.world(center + SIMD2(cos(angle), sin(angle)) * radius))
            }
        }
    }

    private func stroke(_ points: [CGPoint], _ color: UIColor, _ width: CGFloat, _ context: CGContext) {
        guard points.count > 1 else { return }
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(width)
        context.addLines(between: points)
        context.strokePath()
    }

    private func dot(_ at: CGPoint, _ radius: CGFloat, _ color: UIColor, _ context: CGContext) {
        context.setFillColor(color.cgColor)
        context.fillEllipse(in: CGRect(x: at.x - radius, y: at.y - radius, width: 2 * radius, height: 2 * radius))
    }

    @discardableResult
    private func label(_ text: String, near world: SIMD3<Double>, _ color: UIColor) -> CGRect? {
        guard let at = point(world) else { return nil }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold), .foregroundColor: color,
        ]
        let size = text.size(withAttributes: attributes)
        var frame = CGRect(x: at.x - size.width / 2 - 6, y: at.y - 32, width: size.width + 12, height: size.height + 6)
        // Labels of neighbouring dimensions step aside.
        while labels.contains(where: { $0.frame.intersects(frame) }) { frame.origin.y -= frame.height + 2 }
        UIColor.adaptive(.white, UIColor(hex: 0x1b2028)).withAlphaComponent(0.92).setFill()
        UIBezierPath(roundedRect: frame, cornerRadius: 5).fill()
        text.draw(at: CGPoint(x: frame.minX + 6, y: frame.minY + 3), withAttributes: attributes)
        return frame
    }

    /// Where a dimension is written, in the sketch plane.
    private func anchor(_ rule: SketchConstraint, _ sketch: Sketch) -> SIMD2<Double>? {
        func middle(_ ref: PointRef) -> SIMD2<Double>? {
            if let position = sketch.position(ref) { return position }
            switch sketch.entity(ref.entity)?.shape {
            case .line(let start, let end): return (start + end) / 2
            case .circle(let center, let radius): return center + SIMD2(0, radius)
            case nil: return nil
            }
        }
        guard let a = middle(rule.a), let b = middle(rule.b) else { return nil }
        return (a + b) / 2
    }

    static func text(_ rule: SketchConstraint) -> String {
        let number = Measure.text(abs(rule.value))
        switch rule.kind {
        case .diameter: return "⌀ \(number)"
        case .distanceX: return "X \(number)"
        case .distanceY: return "Y \(number)"
        default: return number
        }
    }

    private static func size(of shape: SketchEntity.Shape) -> (String, SIMD2<Double>)? {
        switch shape {
        case .line(let start, let end): return (Measure.text(simd_distance(start, end)), (start + end) / 2)
        case .circle(let center, let radius): return ("⌀ \(Measure.text(2 * radius))", center + SIMD2(0, radius))
        }
    }
}

enum Measure {
    /// Millimetres for display, without trailing zeros.
    static func text(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...3)).grouping(.never))
    }

    /// For editing: precise enough that showing a value never changes it.
    static func field(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...6)).grouping(.never))
    }

    /// Reads what people type, with a comma or a point as the decimal mark.
    static func parse(_ text: String) -> Double? {
        let clean = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(clean), value.isFinite else { return nil }
        return value
    }
}
