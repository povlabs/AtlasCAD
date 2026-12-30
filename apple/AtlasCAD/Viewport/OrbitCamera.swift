import CoreGraphics
import Foundation
import simd

/// Orthographic turntable camera about the model centre, Z up, in millimetres.
/// View space is right-handed with +z towards the viewer.
struct OrbitCamera: Equatable {
    static let zoomRange = 0.4...20.0
    private static let margin = 1.15

    /// Radius of the model's bounding sphere, so no orbit angle leaves the frame.
    private(set) var radius: Double
    private(set) var yaw = 0.0
    private(set) var pitch = 0.0
    private(set) var magnification = 1.0
    /// Position of the model centre in the view plane.
    private(set) var offset = SIMD2<Double>.zero

    init(radius: Double) {
        self.radius = radius
        reset()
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

    /// Unit vector from the model centre towards the viewer.
    var towardsViewer: SIMD3<Double> {
        SIMD3(cos(pitch) * cos(yaw), cos(pitch) * sin(yaw), sin(pitch))
    }

    /// Rotation from model to view axes.
    var rotation: simd_double3x3 {
        let right = SIMD3(-sin(yaw), cos(yaw), 0)
        return simd_double3x3(rows: [right, simd_cross(towardsViewer, right), towardsViewer])
    }

    /// Maps centred model millimetres to Metal clip space, depth 0 (near) to 1.
    /// Depth always spans the whole model, so panning and zooming never clip it.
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
    var depthSpan: Double { 2.02 * radius }

    /// Half the visible width and height, or nil for an empty viewport.
    func halfExtent(_ viewport: CGSize) -> SIMD2<Double>? {
        guard viewport.width > 0, viewport.height > 0 else { return nil }
        let aspect = Double(viewport.width / viewport.height)
        let height = radius * Self.margin / min(1, aspect) / magnification
        return SIMD2(height * aspect, height)
    }

    /// Keeps the model centre within reach.
    private mutating func setOffset(_ value: SIMD2<Double>) {
        let length = simd_length(value)
        let limit = 1.5 * radius
        offset = length > limit ? value * (limit / length) : value
    }
}
