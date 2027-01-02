import Metal
import simd
import UIKit
import XCTest
@testable import AtlasCAD

final class CameraTests: XCTestCase {
    private let size = CGSize(width: 1000, height: 700)
    private let half = SIMD3(20.0, 15.0, 10.0)

    private func project(_ camera: OrbitCamera, _ point: SIMD3<Double>, _ size: CGSize) throws -> SIMD3<Double> {
        let clip = try XCTUnwrap(camera.clipFromModel(viewport: size)) * SIMD4(point, 1)
        XCTAssertEqual(clip.w, 1)
        return SIMD3(clip.x, clip.y, clip.z)
    }

    func testEveryCornerStaysFramedThroughAFullOrbit() throws {
        for size in [size, CGSize(width: 500, height: 1100)] {
            var camera = OrbitCamera(radius: simd_length(half))
            for pitch in stride(from: -90.0, through: 90, by: 15) {
                for yaw in stride(from: -180.0, to: 180, by: 15) {
                    camera.look(yaw: yaw * .pi / 180, pitch: pitch * .pi / 180)
                    for corner in 0..<8 {
                        let sign = SIMD3(corner & 1 == 0 ? -1.0 : 1, corner & 2 == 0 ? -1 : 1,
                                         corner & 4 == 0 ? -1 : 1)
                        let p = try project(camera, half * sign, size)
                        XCTAssertLessThan(max(abs(p.x), abs(p.y)), 1)
                        XCTAssertTrue((0...1).contains(p.z))
                    }
                }
            }
        }
    }

    func testAxesAreRightHandedAndNearerIsShallower() throws {
        var camera = OrbitCamera(radius: 10)
        for (yaw, pitch) in [(0.0, 0.0), (1, 0.5), (-2, -1.2), (0, Double.pi / 2)] {
            camera.look(yaw: yaw, pitch: pitch)
            XCTAssertEqual(camera.rotation.determinant, 1, accuracy: 1e-12)
            let near = try project(camera, camera.towardsViewer, size)
            let far = try project(camera, -camera.towardsViewer, size)
            XCTAssertLessThan(near.z, far.z)
            XCTAssertEqual(near.x, 0, accuracy: 1e-12)
            XCTAssertEqual(near.y, 0, accuracy: 1e-12)
        }
    }

    func testOrbitFollowsTheFingerAndClampsPitch() throws {
        var camera = OrbitCamera(radius: 10)
        let near = camera.towardsViewer * 5
        camera.orbit(byPoints: CGSize(width: 10, height: 10))
        let moved = try project(camera, near, size)
        XCTAssertGreaterThan(moved.x, 0)
        XCTAssertLessThan(moved.y, 0)
        camera.orbit(byPoints: CGSize(width: 0, height: 1e5))
        XCTAssertEqual(camera.pitch, .pi / 2)
    }

    func testPanMovesByTheSamePoints() throws {
        var camera = OrbitCamera(radius: 10)
        camera.pan(byPoints: CGSize(width: 50, height: 35), viewport: size)
        let center = try project(camera, .zero, size)
        XCTAssertEqual(center.x, 0.1, accuracy: 1e-12)
        XCTAssertEqual(center.y, -0.1, accuracy: 1e-12)
    }

    func testZoomKeepsTheAnchorAndIsBounded() throws {
        var camera = OrbitCamera(radius: 10)
        // The model centre sits under this anchor after the pan.
        camera.pan(byPoints: CGSize(width: 50, height: 35), viewport: size)
        camera.zoom(by: 1.7, about: CGPoint(x: 550, y: 385), viewport: size)
        XCTAssertEqual(camera.magnification, 1.7, accuracy: 1e-12)
        let center = try project(camera, .zero, size)
        XCTAssertEqual(center.x, 0.1, accuracy: 1e-12)
        XCTAssertEqual(center.y, -0.1, accuracy: 1e-12)

        for bad in [0, -1, Double.nan, .infinity] {
            let before = camera
            camera.zoom(by: bad, about: .zero, viewport: size)
            XCTAssertEqual(camera, before)
        }
        camera.zoom(by: 1e9, about: .zero, viewport: size)
        XCTAssertEqual(camera.magnification, OrbitCamera.zoomRange.upperBound)
        camera.reset()
        XCTAssertEqual(camera, OrbitCamera(radius: 10))
        XCTAssertNil(camera.clipFromModel(viewport: .zero))
    }
}

/// The camera as sketching and picking use it.
final class SketchCameraTests: XCTestCase {
    private let size = CGSize(width: 1000, height: 700)

    func testFacingAPlaneShowsItsAxesUpright() throws {
        let mesh = try KernelModel.drilledBox().snapshot()
        let planes = [SketchPlane.xy, .xz, .yz].compactMap(KernelModel.basePlane)
        XCTAssertEqual(planes.count, 3)
        for plane in planes {
            var camera = OrbitCamera(radius: 40)
            camera.frame(center: plane.origin, radius: 40)
            camera.face(plane)
            let origin = try XCTUnwrap(camera.project(plane.world(.zero), viewport: size))
            let right = try XCTUnwrap(camera.project(plane.world(SIMD2(5, 0)), viewport: size))
            let up = try XCTUnwrap(camera.project(plane.world(SIMD2(0, 5)), viewport: size))
            XCTAssertGreaterThan(right.x, origin.x + 1)
            XCTAssertEqual(right.y, origin.y, accuracy: 1e-6)
            XCTAssertLessThan(up.y, origin.y - 1)
            XCTAssertEqual(up.x, origin.x, accuracy: 1e-6)

            let there = SIMD2(7.25, -3.5)
            let point = try XCTUnwrap(camera.project(plane.world(there), viewport: size))
            let back = try XCTUnwrap(camera.intersect(plane, at: point, viewport: size))
            XCTAssertLessThan(simd_distance(back, there), 1e-9)
        }
        XCTAssertNil(mesh.face(0))
    }

    func testPickingFindsTheVisibleFace() throws {
        let document = try Demo.flange()
        let mesh = try KernelModel.build(document).snapshot()
        var camera = OrbitCamera(radius: mesh.radius)
        camera.frame(center: mesh.center, radius: mesh.radius)
        camera.look(yaw: -.pi / 2, pitch: .pi / 2)  // from above
        func face(at world: SIMD3<Double>) throws -> FaceInfo? {
            let point = try XCTUnwrap(camera.project(world, viewport: size))
            let origin = try XCTUnwrap(camera.unproject(point, viewport: size))
            return mesh.pick(origin: origin, towardsViewer: camera.towardsViewer).flatMap(mesh.face)
        }
        let base = document.features[0].id, boss = document.features[1].id
        XCTAssertEqual(try face(at: SIMD3(35, 20, 0))?.name, FaceName(feature: base, role: .end, entity: 0))
        XCTAssertEqual(try face(at: SIMD3(14, 0, 0))?.name, FaceName(feature: boss, role: .end, entity: 0))
        XCTAssertNil(try face(at: .zero))  // through the bore
        XCTAssertNil(try face(at: SIMD3(60, 0, 0)))
    }

    func testAnimationEndsExactlyAtItsGoal() {
        var goal = OrbitCamera(radius: 20)
        goal.frame(center: SIMD3(1, 2, 3), radius: 12)
        goal.look(yaw: 3, pitch: -1)
        let start = OrbitCamera(radius: 40)
        XCTAssertEqual(OrbitCamera(from: start, to: goal, progress: 1), goal)
        let half = OrbitCamera(from: start, to: goal, progress: 0.5)
        XCTAssertEqual(half.target.x, 0.5, accuracy: 1e-12)
    }
}

final class FrameMetricsTests: XCTestCase {
    func testMedianAndP95() throws {
        XCTAssertNil(FrameSummary(seconds: []))
        let one = try XCTUnwrap(FrameSummary(seconds: [0.01]))
        XCTAssertEqual(one.medianMilliseconds, 10, accuracy: 1e-9)
        XCTAssertEqual(one.p95Milliseconds, 10, accuracy: 1e-9)
        let many = try XCTUnwrap(FrameSummary(seconds: (1...100).reversed().map { Double($0) / 1000 }))
        XCTAssertEqual(many.medianMilliseconds, 50.5, accuracy: 1e-9)
        XCTAssertEqual(many.p95Milliseconds, 95, accuracy: 1e-9)
    }

    func testRecorderSortsAndSeparatesFramesThatWereNotShown() {
        let recorder = FrameRecorder()
        for time in [10.0, 10.5, 0, 10.25] { recorder.recordPresentation(at: time) }
        recorder.recordGPU(start: 1, end: 1.5, succeeded: true)
        recorder.recordGPU(start: 1, end: 2, succeeded: false)
        let samples = recorder.samples()
        XCTAssertEqual(samples.intervals, [0.25, 0.25])
        XCTAssertEqual(samples.span, 0.5)
        XCTAssertEqual(samples.presented, 3)
        XCTAssertEqual(samples.notPresented, 1)
        XCTAssertEqual(samples.gpuDurations, [0.5])
        XCTAssertEqual(samples.failed, 1)
    }

    func testFootprintIsAvailable() throws {
        let footprint = try XCTUnwrap(ProcessMemory.footprint())
        XCTAssertGreaterThan(footprint.current, 0)
        XCTAssertGreaterThanOrEqual(footprint.peak, footprint.current)
    }
}

/// Renders the real mesh through the shipping pipelines into a texture.
final class RenderingTests: XCTestCase {
    private let side = 256

    func testThroughHoleShowsBackgroundFromBothEnds() throws {
        let mesh = try KernelModel.drilledBox().snapshot()
        let renderer = try MeshRenderer(sampleCount: 1)
        let scene = try renderer.makeScene(mesh)
        let size = CGSize(width: side, height: side)
        for pitch in [Double.pi / 2, -.pi / 2] {
            var camera = OrbitCamera(radius: mesh.radius)
            camera.frame(center: mesh.center, radius: mesh.radius)
            camera.look(yaw: 0, pitch: pitch)
            let pixels = try render(renderer, scene, camera)
            let background = pixels[0]
            let clip = try XCTUnwrap(camera.clipFromModel(viewport: size))
            func pixel(_ x: Double, _ y: Double) -> UInt32 {
                let p = clip * SIMD4(x, y, 0, 1)
                let column = Int((p.x + 1) / 2 * Double(side))
                let row = Int((1 - p.y) / 2 * Double(side))
                return pixels[row * side + column]
            }
            // Inside the bore, then on the material around it.
            for (x, y) in [(0.0, 0.0), (3, 0), (0, -3)] { XCTAssertEqual(pixel(x, y), background) }
            for (x, y) in [(8.0, 0.0), (-8, 0), (0, 8), (0, -8), (17, 12)] {
                XCTAssertNotEqual(pixel(x, y), background)
            }
            XCTAssertEqual(pixel(8, 0), pixel(-8, 0))
        }
    }

    func testObliqueViewHidesTheBackgroundAndShowsDistinctFaces() throws {
        let mesh = try KernelModel.drilledBox().snapshot()
        let renderer = try MeshRenderer(sampleCount: 1)
        var camera = OrbitCamera(radius: mesh.radius)
        camera.frame(center: mesh.center, radius: mesh.radius)
        let pixels = try render(renderer, try renderer.makeScene(mesh), camera)
        XCTAssertNotEqual(pixels[side / 2 * side + side / 2], pixels[0])

        // Three visible planes should each fill a sizeable flat area.
        var counts: [UInt32: Int] = [:]
        for pixel in pixels where pixel != pixels[0] { counts[pixel, default: 0] += 1 }
        XCTAssertGreaterThanOrEqual(counts.values.filter { $0 > 500 }.count, 3)
    }

    private func render(_ renderer: MeshRenderer, _ scene: MeshRenderer.Scene,
                        _ camera: OrbitCamera) throws -> [UInt32] {
        func texture(_ format: MTLPixelFormat, _ storage: MTLStorageMode) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: side, height: side, mipmapped: false)
            descriptor.usage = .renderTarget
            descriptor.storageMode = storage
            return try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        }
        let color = try texture(MeshRenderer.colorFormat, .shared)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MeshRenderer.background
        pass.depthAttachment.texture = try texture(MeshRenderer.depthFormat, .private)
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1

        let commands = try XCTUnwrap(renderer.queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(commands.makeRenderCommandEncoder(descriptor: pass))
        renderer.draw(scene, camera: camera, viewport: CGSize(width: side, height: side),
                      edgeWidth: 1.5, into: encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertEqual(commands.status, .completed)

        var pixels = [UInt32](repeating: 0, count: side * side)
        color.getBytes(&pixels, bytesPerRow: side * MemoryLayout<UInt32>.stride,
                       from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        return pixels
    }
}

/// Drives the live view in the host app's window.
@MainActor
final class MeasurementTests: XCTestCase {
    private func inWindow(_ work: (ViewportController) async throws -> Void) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        let controller = try ViewportController()
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        controller.view.frame = root.view.bounds
        root.view.addSubview(controller.view)
        defer {
            controller.view.removeFromSuperview()
            window.isHidden = true
        }
        try controller.show(KernelModel.drilledBox().snapshot())
        try await work(controller)
        XCTAssertTrue(controller.view.isPaused)
        XCTAssertTrue(controller.view.enableSetNeedsDisplay)
    }

    func testShortOrbitGivesAReportAndRestoresTheCamera() async throws {
        try await inWindow { controller in
            let before = controller.camera
            let report = try await controller.measureOrbit(seconds: 3)
            XCTAssertEqual(controller.camera, before)
            XCTAssertGreaterThan(report.presentedFrames, 2)
            XCTAssertEqual(report.failedFrames, 0)
            XCTAssertGreaterThan(report.frameTime.medianMilliseconds, 0)
            XCTAssertGreaterThanOrEqual(report.frameTime.p95Milliseconds,
                                        report.frameTime.medianMilliseconds)
            XCTAssertNoThrow(try JSONEncoder().encode(report))
        }
    }

    /// One report never mixes two resolutions.
    func testResizingStopsWithoutAReport() async throws {
        try await inWindow { controller in
            let run = Task { try await controller.measureOrbit(seconds: 30) }
            try await Task.sleep(for: .seconds(1))
            controller.view.frame.size.width -= 100
            do {
                _ = try await run.value
                XCTFail("expected the run to stop")
            } catch {
                XCTAssertEqual(error as? MeasurementError, .resized)
            }
        }
    }

    func testCancellingStopsWithoutAReport() async throws {
        try await inWindow { controller in
            let run = Task { try await controller.measureOrbit(seconds: 30) }
            try await Task.sleep(for: .milliseconds(300))
            run.cancel()
            do {
                _ = try await run.value
                XCTFail("expected cancellation")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
        }
    }
}
