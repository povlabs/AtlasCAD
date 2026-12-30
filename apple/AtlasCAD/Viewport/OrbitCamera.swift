import CoreGraphics
import Foundation
import simd

/// Orthographic turntable camera about a world target, Z up, in millimetres.
/// View space is right-handed with +z towards the viewer.
struct OrbitCamera: Equatable {
    static let zoomRange = 0.4...20.0
    private static let margin = 1.15

    /// World point at the centre of rotation.
    private(set) var target = SIMD3<Double>.zero
    /// Radius around the target that fills the view at normal zoom.
    private(set) var radius: Double
    /// Radius around the target that the depth range covers.
    private(set) var depthRadius: Double
    private(set) var yaw = 0.0
    private(set) var pitch = 0.0
    private(set) var magnification = 1.0
    /// Position of the target in the view plane.
    private(set) var offset = SIMD2<Double>.zero

    init(radius: Double) {
        self.radius = radius
        depthRadius = radius
        reset()
    }

    /// Fits a sphere in the view, keeping the viewing angle.
    mutating func frame(center: SIMD3<Double>, radius: Double) {
        target = center
        self.radius = max(radius, 0.1)
        depthRadius = self.radius
        magnification = 1
        offset = .zero
    }

    /// Extends the depth range to a sphere without moving the view.
    mutating func cover(center: SIMD3<Double>, radius: Double) {
        depthRadius = max(self.radius, simd_distance(center, target) + radius)
    }

    /// Looks straight at a plane, with its y axis up.
    mutating func face(_ plane: PlaneFrame) {
        let pitch = asin(min(max(plane.normal.z, -1), 1))
        look(yaw: atan2(-plane.x.x, plane.x.y), pitch: pitch)
    }

    /// A camera part of the way between two others, turning the short way round.
    init(from a: OrbitCamera, to b: OrbitCamera, progress t: Double) {
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
        self = b
        target = a.target + (b.target - a.target) * t
        radius = mix(a.radius, b.radius)
        depthRadius = max(a.depthRadius, b.depthRadius) + simd_distance(a.target, b.target)
        magnification = mix(a.magnification, b.magnification)
        offset = a.offset + (b.offset - a.offset) * t
        look(yaw: a.yaw + (b.yaw - a.yaw).remainder(dividingBy: 2 * .pi) * t, pitch: mix(a.pitch, b.pitch))
        if t >= 1 { self = b }
    }

    mutating func reset() {
        yaw = -60 * .pi / 180
        pitch = 38 * .pi / 180
        magnification = 1
        offset = .zero
    }

    mutating func look(yaw: Double, pitch: Double) {
        self.yaw = yaw.remainder(dividingBy: 2 * .pi)
        self.pitch = min(max(pitch, -.pi / 2), .pi / 2)
    }

    /// The near side of the model follows the finger.
    mutating func orbit(byPoints delta: CGSize) {
        let radiansPerPoint = 0.008
        look(yaw: yaw - Double(delta.width) * radiansPerPoint,
             pitch: pitch + Double(delta.height) * radiansPerPoint)
    }

    mutating func pan(byPoints delta: CGSize, viewport: CGSize) {
        guard let extent = halfExtent(viewport) else { return }
        let scale = 2 * extent.y / Double(viewport.height)
        setOffset(offset + SIMD2(Double(delta.width), -Double(delta.height)) * scale)
    }

    /// Scales about a point in the viewport, which stays under the fingers.
    mutating func zoom(by factor: Double, about anchor: CGPoint, viewport: CGSize) {
        guard factor.isFinite, factor > 0, let before = halfExtent(viewport) else { return }
        magnification = min(max(magnification * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        guard let after = halfExtent(viewport) else { return }
        let normalized = SIMD2(2 * Double(anchor.x / viewport.width) - 1,
                               1 - 2 * Double(anchor.y / viewport.height))
        setOffset(offset + normalized * (after - before))
    }

    /// Unit vector from the target towards the viewer.
    var towardsViewer: SIMD3<Double> {
        SIMD3(cos(pitch) * cos(yaw), cos(pitch) * sin(yaw), sin(pitch))
    }

    /// Rotation from model to view axes.
    var rotation: simd_double3x3 {
        let right = SIMD3(-sin(yaw), cos(yaw), 0)
        return simd_double3x3(rows: [right, simd_cross(towardsViewer, right), towardsViewer])
    }

    /// Maps millimetres relative to the target to Metal clip space, depth 0
    /// (near) to 1. Panning and zooming never clip what the depth range covers.
    func clipFromModel(viewport: CGSize) -> simd_double4x4? {
        guard let extent = halfExtent(viewport) else { return nil }
        let view = rotation.transpose
        func row(_ axis: SIMD3<Double>, _ shift: Double) -> SIMD4<Double> { SIMD4(axis, shift) }
        return simd_double4x4(rows: [
            row(view.columns.0 / extent.x, offset.x / extent.x),
            row(view.columns.1 / extent.y, offset.y / extent.y),
            row(-view.columns.2 / depthSpan, 0.5),
            SIMD4(0, 0, 0, 1),
        ])
    }

    /// Millimetres covered by the depth range.
    var depthSpan: Double { 2.02 * depthRadius }

    /// World point under a viewport point, on the plane through the target that
    /// faces the viewer.
    func unproject(_ point: CGPoint, viewport: CGSize) -> SIMD3<Double>? {
        guard let extent = halfExtent(viewport) else { return nil }
        let normalized = SIMD2(2 * Double(point.x / viewport.width) - 1,
                               1 - 2 * Double(point.y / viewport.height))
        let p = normalized * extent - offset
        let axes = rotation.transpose
        return target + axes.columns.0 * p.x + axes.columns.1 * p.y
    }

    /// Viewport point of a world point.
    func project(_ world: SIMD3<Double>, viewport: CGSize) -> CGPoint? {
        guard let extent = halfExtent(viewport) else { return nil }
        let view = rotation * (world - target)
        let p = (SIMD2(view.x, view.y) + offset) / extent
        return CGPoint(x: (p.x + 1) / 2 * Double(viewport.width), y: (1 - p.y) / 2 * Double(viewport.height))
    }

    /// Where the line of sight through a viewport point meets a plane.
    func intersect(_ plane: PlaneFrame, at point: CGPoint, viewport: CGSize) -> SIMD2<Double>? {
        guard let origin = unproject(point, viewport: viewport) else { return nil }
        let slope = simd_dot(towardsViewer, plane.normal)
        guard abs(slope) > 0.02 else { return nil }  // seen edge-on
        let hit = origin + towardsViewer * (simd_dot(plane.origin - origin, plane.normal) / slope)
        return SIMD2(simd_dot(hit - plane.origin, plane.x), simd_dot(hit - plane.origin, plane.y))
    }

    /// Millimetres per point on screen.
    func scale(_ viewport: CGSize) -> Double? {
        halfExtent(viewport).map { 2 * $0.y / Double(viewport.height) }
    }

    /// Half the visible width and height, or nil for an empty viewport.
    func halfExtent(_ viewport: CGSize) -> SIMD2<Double>? {
        guard viewport.width > 0, viewport.height > 0 else { return nil }
        let aspect = Double(viewport.width / viewport.height)
        let height = radius * Self.margin / min(1, aspect) / magnification
        return SIMD2(height * aspect, height)
    }

    /// Keeps the target within reach.
    private mutating func setOffset(_ value: SIMD2<Double>) {
        let length = simd_length(value)
        let limit = 1.5 * depthRadius
        offset = length > limit ? value * (limit / length) : value
    }
}
