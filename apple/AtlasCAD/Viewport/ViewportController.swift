import MetalKit
import os
import UIKit

enum MeasurementError: LocalizedError {
    case notReady, incomplete, resized

    var errorDescription: String? {
        switch self {
        case .notReady: return String(localized: "The viewport is not ready to measure.")
        case .incomplete: return String(localized: "Too few frames reached the display, so no result was recorded.")
        case .resized: return String(localized: "The 3D view changed size, so the measurement was stopped.")
        }
    }
}

/// One finger in sketch mode, in view points.
enum SketchTouch {
    case began(CGPoint), moved(CGPoint), ended(CGPoint), cancelled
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
        /// Pixels of the first frame. All frames of a result have this size.
        var frameSize: SIMD2<Int>?
        var isResized = false
        static let secondsPerTurn = 10.0
    }

    let view: MTKView
    /// Axes, and the sketch while one is edited or else the unused sketches, drawn
    /// over the solid.
    let overlay = SketchOverlay()
    private(set) var camera = OrbitCamera(radius: 40)
    private(set) var mesh: MeshSnapshot?
    /// A tap outside sketch mode.
    var onTap: ((CGPoint) -> Void)?
    var onSketchTap: ((CGPoint) -> Void)?
    var onSketchTouch: ((SketchTouch) -> Void)?
    var onCameraChange: (() -> Void)?
    private let renderer: MeshRenderer
    private var scene: MeshRenderer.Scene?
    private var run: OrbitRun?
    private var gestures: [UIGestureRecognizer] = []
    private let orbit = UIPanGestureRecognizer()
    private let draw = UIPanGestureRecognizer()
    private var highlighted: UInt32 = 0
    private var flight: Task<Void, Never>?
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
        view.accessibilityLabel = String(localized: "3D view of the part")
        view.accessibilityHint = String(localized: "Drag to orbit, drag with two fingers to pan, pinch to zoom.")
        view.delegate = self
        overlay.frame = view.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.camera = camera
        view.addSubview(overlay)
        // The background has a light and a dark version.
        _ = view.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: MTKView, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
        addGestures()
    }

    /// A mesh with its GPU copy, or an empty scene. Nil mesh means no solid.
    struct Prepared {
        let mesh: MeshSnapshot?
        fileprivate let scene: MeshRenderer.Scene?
        static let empty = Prepared(mesh: nil, scene: nil)
    }

    /// The part of showing a mesh that can fail. Changes nothing on screen.
    func prepare(_ mesh: MeshSnapshot?) throws -> Prepared {
        Prepared(mesh: mesh, scene: try mesh.map { try renderer.makeScene($0) })
    }

    func show(_ mesh: MeshSnapshot?) throws {
        display(try prepare(mesh))
    }

    /// The view stays put unless this is the first part shown.
    func display(_ prepared: Prepared) {
        let mesh = prepared.mesh
        let first = self.mesh == nil
        scene = prepared.scene
        self.mesh = mesh
        highlighted = 0
        let fitted = self.fitted
        update { camera in
            guard let mesh else { return }
            if first { camera.frame(center: fitted.center, radius: fitted.radius) }
            camera.cover(center: mesh.center, radius: mesh.radius)
        }
    }

    func highlight(_ face: UInt32) {
        highlighted = face
        view.setNeedsDisplay()
    }

    /// Fits the part, or a default space, from the standard angle.
    func resetCamera() {
        let fitted = self.fitted
        fly { camera in
            camera.reset()
            camera.frame(center: fitted.center, radius: fitted.radius)
        }
    }

    /// A sphere around the solid and the unused sketches, or a default space.
    private var fitted: (center: SIMD3<Double>, radius: Double) {
        let points: [SIMD3<Double>] = (mesh.map { [$0.minimum, $0.maximum] } ?? [])
            + overlay.finished.flatMap { $0.sketch.corners(on: $0.frame) }
        guard let first = points.first else { return (.zero, 40) }
        let low = points.reduce(first) { simd_min($0, $1) }, high = points.reduce(first) { simd_max($0, $1) }
        return ((low + high) * 0.5, simd_length(high - low) * 0.5)
    }

    /// Sketch mode locks the angle and gives one finger to the sketch tools.
    func beginSketch(on plane: PlaneFrame, focus: SIMD3<Double>, radius: Double) {
        orbit.isEnabled = false
        draw.isEnabled = true
        highlight(0)
        fly { camera in
            camera.frame(center: focus, radius: radius)
            camera.face(plane)
        }
    }

    func endSketch() {
        orbit.isEnabled = true
        draw.isEnabled = false
        overlay.sketch = nil
        resetCamera()
    }

    /// Animates to a new camera. Touches and new flights take over at once.
    private func fly(_ change: (inout OrbitCamera) -> Void) {
        flight?.cancel()
        var goal = camera
        change(&goal)
        if let mesh { goal.cover(center: mesh.center, radius: mesh.radius) }
        guard view.window != nil, !UIAccessibility.isReduceMotionEnabled else {
            update { $0 = goal }
            return
        }
        let start = camera
        flight = Task { [weak self] in
            let steps = 18
            for step in 1...steps {
                let t = Double(step) / Double(steps)
                guard let self, !Task.isCancelled else { return }
                self.apply(OrbitCamera(from: start, to: goal, progress: t * t * (3 - 2 * t)))
                try? await Task.sleep(for: .milliseconds(14))
            }
        }
    }

    // MARK: Drawing

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // Opening a panel changes the scale, and so the sketch grid.
        onCameraChange?()
        view.setNeedsDisplay()
    }

    func draw(in view: MTKView) {
        if let run {
            let turns = (CACurrentMediaTime() - run.start) / OrbitRun.secondsPerTurn
            camera.look(yaw: run.yaw + turns * 2 * .pi, pitch: run.pitch)
            overlay.camera = camera
        }
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commands = renderer.queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }

        if run != nil {
            let size = SIMD2(drawable.texture.width, drawable.texture.height)
            if let first = run?.frameSize, first != size { run?.isResized = true }
            if run?.frameSize == nil { run?.frameSize = size }
        }

        let isDark = view.traitCollection.userInterfaceStyle == .dark
        renderer.drawBackground(isDark ? .dark : .light, into: encoder)
        if let scene {
            renderer.draw(scene, camera: camera, viewport: view.drawableSize,
                          edgeWidth: 1.25 * Double(view.contentScaleFactor),
                          highlighted: highlighted, into: encoder)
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
    /// task, or a change of the view's size, stops the run without a result. The
    /// camera is restored either way.
    func measureOrbit(seconds: Double = 30) async throws -> FrameReport {
        guard run == nil, scene != nil, let screen = view.window?.windowScene?.screen else {
            throw MeasurementError.notReady
        }
        flight?.cancel()
        view.layoutIfNeeded()
        let savedCamera = camera
        let recorder = FrameRecorder()
        let memoryBefore = ProcessMemory.footprint()?.current
        let idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled

        camera.reset()
        let enabled = gestures.map(\.isEnabled)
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
            for (gesture, wasEnabled) in zip(gestures, enabled) { gesture.isEnabled = wasEnabled }
            UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled
            apply(savedCamera)
        }

        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            try await Task.sleep(until: min(end, ContinuousClock.now + .milliseconds(250)), clock: ContinuousClock())
            if run?.isResized == true { throw MeasurementError.resized }
        }
        view.isPaused = true
        // Let the last frames reach the display and report back.
        try await Task.sleep(for: .milliseconds(500))

        let samples = recorder.samples()
        guard samples.span >= 0.95 * seconds, let size = run?.frameSize,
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
            drawableWidth: size.x,
            drawableHeight: size.y,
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
        orbit.addTarget(self, action: #selector(handleOrbit))
        orbit.maximumNumberOfTouches = 1
        draw.addTarget(self, action: #selector(handleDraw))
        draw.maximumNumberOfTouches = 1
        draw.isEnabled = false
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch))
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))

        gestures = [orbit, draw, pan, pinch, tap]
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

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: view)
        if overlay.sketch == nil { onTap?(point) } else { onSketchTap?(point) }
    }

    @objc private func handleDraw(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: view)
        switch gesture.state {
        case .began:
            // The recognizer only starts after some movement; begin where the
            // finger came down.
            let moved = gesture.translation(in: view)
            onSketchTouch?(.began(CGPoint(x: point.x - moved.x, y: point.y - moved.y)))
            onSketchTouch?(.moved(point))
        case .changed: onSketchTouch?(.moved(point))
        case .ended: onSketchTouch?(.ended(point))
        case .cancelled, .failed: onSketchTouch?(.cancelled)
        default: break
        }
    }

    private func update(_ change: (inout OrbitCamera) -> Void) {
        flight?.cancel()
        var next = camera
        change(&next)
        apply(next)
    }

    private func apply(_ next: OrbitCamera) {
        camera = next
        overlay.camera = next
        onCameraChange?()
        view.setNeedsDisplay()
    }
}
