import MetalKit
import os
import UIKit

enum MeasurementError: LocalizedError {
    case notReady, incomplete

    var errorDescription: String? {
        switch self {
        case .notReady: return "The viewport is not ready to measure."
        case .incomplete: return "Too few frames reached the display, so no result was recorded."
        }
    }
}

/// Owns the MTKView, its camera and touch input. Draws only when something
/// changes, except during an orbit measurement.
@MainActor
final class ViewportController: NSObject, MTKViewDelegate, UIGestureRecognizerDelegate {
    private struct OrbitRun {
        let recorder: FrameRecorder
        let start: CFTimeInterval
        let yaw: Double
        let pitch: Double
        static let secondsPerTurn = 10.0
    }

    let view: MTKView
    private(set) var camera = OrbitCamera(radius: 1)
    private let renderer: MeshRenderer
    private var scene: MeshRenderer.Scene?
    private var run: OrbitRun?
    private var gestures: [UIGestureRecognizer] = []
    private let log = Logger(subsystem: "AtlasCAD", category: "viewport")

    init(sampleCount: Int = 4) throws {
        renderer = try MeshRenderer(sampleCount: sampleCount)
        view = MTKView(frame: .zero, device: renderer.device)
        super.init()

        view.colorPixelFormat = MeshRenderer.colorFormat
        view.depthStencilPixelFormat = MeshRenderer.depthFormat
        view.sampleCount = sampleCount
        view.clearColor = MeshRenderer.background
        view.clearDepth = 1
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.isAccessibilityElement = true
        view.accessibilityLabel = "3D view of the drilled block"
        view.accessibilityHint = "Drag to orbit, drag with two fingers to pan, pinch to zoom."
        view.delegate = self
        addGestures()
    }

    /// Shows a mesh. If this throws, the previous one stays on screen. The view
    /// angle is kept when the new model has the same size.
    func show(_ mesh: MeshSnapshot) throws {
        let next = try renderer.makeScene(mesh)
        if scene == nil || abs(mesh.radius - camera.radius) > 1e-3 * camera.radius {
            camera = OrbitCamera(radius: mesh.radius)
        }
        scene = next
        view.setNeedsDisplay()
    }

    func resetCamera() {
        update { $0.reset() }
    }

    // MARK: Drawing

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay()
    }

    func draw(in view: MTKView) {
        if let run {
            let turns = (CACurrentMediaTime() - run.start) / OrbitRun.secondsPerTurn
            camera.look(yaw: run.yaw + turns * 2 * .pi, pitch: run.pitch)
        }
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commands = renderer.queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }

        if let scene {
            renderer.draw(scene, camera: camera, viewport: view.drawableSize,
                          edgeWidth: 1.25 * Double(view.contentScaleFactor), into: encoder)
        }
        encoder.endEncoding()

        // Metal calls these on its own threads, so they must not touch self.
        let recorder = run?.recorder
        let log = self.log
        commands.addCompletedHandler { @Sendable buffer in
            let succeeded = buffer.status == .completed
            if !succeeded {
                log.error("frame failed: \(String(describing: buffer.error), privacy: .public)")
            }
            recorder?.recordGPU(start: buffer.gpuStartTime, end: buffer.gpuEndTime,
                                succeeded: succeeded)
        }
        if let recorder {
            #if targetEnvironment(simulator)
            recorder.recordPresentation(at: CACurrentMediaTime())
            #else
            drawable.addPresentedHandler { @Sendable drawable in
                recorder.recordPresentation(at: drawable.presentedTime)
            }
            #endif
        }
        commands.present(drawable)
        commands.commit()
    }

    // MARK: Measurement

    /// Orbits continuously for `seconds` and times every frame. Cancelling the
    /// task stops the run without a result. The camera is restored either way.
    func measureOrbit(seconds: Double = 30) async throws -> FrameReport {
        guard run == nil, scene != nil, let screen = view.window?.windowScene?.screen else {
            throw MeasurementError.notReady
        }
        let savedCamera = camera
        let recorder = FrameRecorder()
        let memoryBefore = ProcessMemory.footprint()?.current
        let idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled

        camera.reset()
        gestures.forEach { $0.isEnabled = false }
        UIApplication.shared.isIdleTimerDisabled = true
        run = OrbitRun(recorder: recorder, start: CACurrentMediaTime(),
                       yaw: camera.yaw, pitch: camera.pitch)
        view.preferredFramesPerSecond = screen.maximumFramesPerSecond
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        defer {
            run = nil
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            gestures.forEach { $0.isEnabled = true }
            UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled
            camera = savedCamera
            view.setNeedsDisplay()
        }

        try await Task.sleep(for: .seconds(seconds))
        view.isPaused = true
        // Let the last frames reach the display and report back.
        try await Task.sleep(for: .milliseconds(500))

        let samples = recorder.samples()
        guard samples.span >= 0.95 * seconds,
              let frameTime = FrameSummary(seconds: samples.intervals) else {
            throw MeasurementError.incomplete
        }
        let memoryAfter = ProcessMemory.footprint()
        #if targetEnvironment(simulator)
        let clock = FrameReport.Clock.simulatorDrawCalls
        #else
        let clock = FrameReport.Clock.displayPresentation
        #endif
        #if DEBUG
        let debugBuild = true
        #else
        let debugBuild = false
        #endif
        return FrameReport(
            date: Date(),
            device: Self.hardwareModel(),
            system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            clock: clock,
            debugBuild: debugBuild,
            requestedSeconds: seconds,
            measuredSeconds: samples.span,
            targetFramesPerSecond: view.preferredFramesPerSecond,
            drawableWidth: Int(view.drawableSize.width),
            drawableHeight: Int(view.drawableSize.height),
            presentedFrames: samples.presented,
            framesNotPresented: samples.notPresented,
            failedFrames: samples.failed,
            frameTime: frameTime,
            gpuTime: FrameSummary(seconds: samples.gpuDurations),
            memoryBeforeBytes: memoryBefore,
            memoryAfterBytes: memoryAfter?.current,
            processPeakMemoryBytes: memoryAfter?.peak,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState.rawValue)
    }

    /// Hardware identifier such as "iPad14,3".
    private static func hardwareModel() -> String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    // MARK: Touch

    private func addGestures() {
        let orbit = UIPanGestureRecognizer(target: self, action: #selector(handleOrbit))
        orbit.maximumNumberOfTouches = 1
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch))
        let reset = UITapGestureRecognizer(target: self, action: #selector(handleReset))
        reset.numberOfTapsRequired = 2

        gestures = [orbit, pan, pinch, reset]
        for gesture in gestures {
            gesture.delegate = self
            view.addGestureRecognizer(gesture)
        }
    }

    func gestureRecognizer(_ first: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer) -> Bool {
        gestures.contains(first) && gestures.contains(second)
    }

    @objc private func handleOrbit(_ gesture: UIPanGestureRecognizer) {
        let delta = gesture.translation(in: view)
        gesture.setTranslation(.zero, in: view)
        // A second finger turns the drag into a pan or pinch.
        let navigating = gestures.contains {
            $0 !== gesture && ($0.state == .began || $0.state == .changed)
        }
        guard !navigating else { return }
        update { $0.orbit(byPoints: CGSize(width: delta.x, height: delta.y)) }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let delta = gesture.translation(in: view)
        gesture.setTranslation(.zero, in: view)
        let size = view.bounds.size
        update { $0.pan(byPoints: CGSize(width: delta.x, height: delta.y), viewport: size) }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        let factor = Double(gesture.scale)
        gesture.scale = 1
        // The centre jumps when one finger lifts.
        guard gesture.numberOfTouches >= 2 else { return }
        let anchor = gesture.location(in: view)
        let size = view.bounds.size
        update { $0.zoom(by: factor, about: anchor, viewport: size) }
    }

    @objc private func handleReset(_ gesture: UITapGestureRecognizer) {
        resetCamera()
    }

    private func update(_ change: (inout OrbitCamera) -> Void) {
        change(&camera)
        view.setNeedsDisplay()
    }
}
