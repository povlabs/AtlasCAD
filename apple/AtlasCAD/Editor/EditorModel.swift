import Foundation
import simd

/// One open part. The document only changes through `commit`, after the solid
/// has been rebuilt from the new version. A failure leaves everything as it was.
@MainActor
final class EditorModel: ObservableObject {
    struct Notice: Equatable {
        let text: String
        var isError = false
        var file: URL?
    }

    /// A feature being set up, with the solid shown as it would become.
    struct Draft {
        var feature: PartFeature
        let isNew: Bool
        var failure: String?
        var isChecked = false
    }

    enum NumberRequest: Identifiable {
        case action(SketchAction), constraint(UInt32)
        var id: String {
            switch self {
            case .action(let action): return "a\(action.hashValue)"
            case .constraint(let id): return "c\(id)"
            }
        }
    }

    @Published private(set) var url: URL
    @Published private(set) var document = PartDocument()
    /// False while the file could not be read. Nothing may be edited then, because
    /// saving would replace what is still in it.
    @Published private(set) var isLoaded = false
    @Published private(set) var session: SketchSession? { didSet { refreshOverlay() } }
    @Published private(set) var draft: Draft?
    @Published private(set) var selectedFace: UInt32 = 0
    @Published private(set) var isBusy = false
    @Published private(set) var isMeasuring = false
    @Published var notice: Notice?
    @Published var request: NumberRequest?
    @Published private(set) var report: FrameReport?
    @Published private(set) var reportFile: URL?
    @Published private var undoStack: [PartDocument] = []
    @Published private var redoStack: [PartDocument] = []

    /// Nil when Metal could not start. The notice then says why.
    let viewport: ViewportController?
    private let library: PartLibrary
    private let kernel: KernelService
    private var buildNumber = 0
    private var measurement: Task<Void, Never>?

    init(url: URL, library: PartLibrary = PartLibrary(), kernel: KernelService = KernelService()) {
        self.url = url
        self.library = library
        self.kernel = kernel
        do {
            viewport = try ViewportController()
        } catch {
            viewport = nil
            notice = Notice(text: error.localizedDescription, isError: true)
        }
        viewport?.onTap = { [weak self] in self?.pick(at: $0) }
        viewport?.onSketchTap = { [weak self] in self?.sketchTap(at: $0) }
        viewport?.onSketchTouch = { [weak self] in self?.sketchTouch($0) }
        viewport?.onCameraChange = { [weak self] in self?.refreshOverlay() }
    }

    var name: String { url.deletingPathExtension().lastPathComponent }
    var mesh: MeshSnapshot? { viewport?.mesh }
    var canUndo: Bool { session.map { !$0.undoStack.isEmpty } ?? (!undoStack.isEmpty && draft == nil && !isBusy) }
    var canRedo: Bool { session.map { !$0.redoStack.isEmpty } ?? (!redoStack.isEmpty && draft == nil && !isBusy) }
    var isIdle: Bool { isLoaded && session == nil && draft == nil && !isBusy && !isMeasuring }

    // MARK: Document

    func open() async {
        do {
            document = try library.load(url)
            isLoaded = true
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
            return
        }
        await attempt { try await self.show(self.document) }
        viewport?.resetCamera()
    }

    /// Rebuilds and shows a document. A newer call makes this one end as cancelled.
    private func show(_ next: PartDocument) async throws {
        buildNumber += 1
        let number = buildNumber
        isBusy = true
        defer { if number == buildNumber { isBusy = false } }
        let mesh = try await kernel.build(next)
        guard number == buildNumber else { throw CancellationError() }
        try viewport?.show(mesh)
        selectedFace = 0
    }

    /// Adopts and saves a changed document once its solid exists.
    @discardableResult
    private func commit(_ next: PartDocument, keepingHistory: Bool = true) async -> Bool {
        guard next != document else { return true }
        return await attempt {
            try await self.show(next)
            if keepingHistory {
                self.undoStack.append(self.document)
                self.redoStack = []
            }
            self.document = next
            try self.library.save(next, to: self.url)
        }
    }

    @discardableResult
    private func attempt(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch is CancellationError {
            return false
        } catch {
            notice = Notice(text: describe(error), isError: true)
            return false
        }
    }

    private func describe(_ error: Error) -> String {
        guard let id = (error as? KernelError)?.feature,
              let index = document.features.firstIndex(where: { $0.id == id }) else {
            return error.localizedDescription
        }
        return String(localized: "Step \(index + 1): \(error.localizedDescription)")
    }

    func undo() {
        notice = nil
        if session != nil { session?.undo(); return }
        guard isIdle, let earlier = undoStack.last else { return }
        Task {
            let current = document
            if await commit(earlier, keepingHistory: false) {
                undoStack.removeLast()
                redoStack.append(current)
            }
        }
    }

    func redo() {
        notice = nil
        if session != nil { session?.redo(); return }
        guard isIdle, let later = redoStack.last else { return }
        Task {
            let current = document
            if await commit(later, keepingHistory: false) {
                redoStack.removeLast()
                undoStack.append(current)
            }
        }
    }

    func rename(to name: String) {
        do {
            url = try library.rename(url, to: name)
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
        }
    }

    // MARK: Faces

    private func pick(at point: CGPoint) {
        guard isIdle, let viewport, let mesh,
              let origin = viewport.camera.unproject(point, viewport: viewport.view.bounds.size) else { return }
        let face = mesh.pick(origin: origin, towardsViewer: viewport.camera.towardsViewer) ?? 0
        selectedFace = face == selectedFace ? 0 : face
        viewport.highlight(selectedFace)
    }

    /// Set when a sketch can be placed on the selected face.
    var selectedPlane: SketchPlane? {
        guard let face = mesh?.face(selectedFace), face.frame != nil, face.name.role != .none else { return nil }
        return .face(face.name)
    }

    // MARK: Sketch

    func newSketch(on plane: SketchPlane) {
        let onFace = plane == selectedPlane ? mesh?.face(selectedFace)?.frame : nil
        guard isIdle, let frame = onFace ?? KernelModel.basePlane(plane) else { return }
        startSketch(feature: nil, plane: plane, frame: frame, sketch: Sketch())
    }

    func editSketch(of id: UInt32) {
        guard let feature = document.feature(id) else { return }
        let frame: PlaneFrame?
        if case .face(let name) = feature.plane {
            frame = mesh?.faces.first { $0.name == name }?.frame ?? storedFrame(of: feature)
        } else {
            frame = KernelModel.basePlane(feature.plane)
        }
        guard let frame else {
            notice = Notice(text: String(localized: "The face of this sketch is not visible in the finished part."), isError: true)
            return
        }
        cancelDraft()
        startSketch(feature: id, plane: feature.plane, frame: frame, sketch: feature.sketch)
    }

    /// The face as it was when the feature was applied, from the steps before it.
    private func storedFrame(of feature: PartFeature) -> PlaneFrame? {
        guard case .face(let name) = feature.plane,
              let index = document.features.firstIndex(where: { $0.id == feature.id }), index > 0 else { return nil }
        var earlier = document
        earlier.features.removeSubrange(index...)
        let mesh = try? KernelModel.build(earlier).snapshot()
        return mesh?.faces.first { $0.name == name }?.frame
    }

    private func startSketch(feature: UInt32?, plane: SketchPlane, frame: PlaneFrame, sketch: Sketch) {
        notice = nil
        do {
            session = try SketchSession(feature: feature, plane: plane, frame: frame, sketch: sketch)
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
            return
        }
        selectedFace = 0
        let radius = max(mesh?.radius ?? 0, 40)
        var focus = frame.origin
        if let mesh {
            // Look at the part, not at a far away origin.
            focus = mesh.center + frame.normal * simd_dot(frame.origin - mesh.center, frame.normal)
        }
        viewport?.beginSketch(on: frame, focus: focus, radius: radius)
        refreshOverlay()
    }

    /// Runs a change of the open sketch and explains a refusal.
    func edit(_ change: (inout SketchSession) throws -> Void) {
        guard var next = session else { return }
        do {
            try change(&next)
            session = next
            if notice != nil { notice = nil }
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
        }
    }

    func cancelSketch() {
        session = nil
        notice = nil
        viewport?.endSketch()
    }

    /// Hands the finished sketch to a feature draft.
    func finishSketch() {
        guard let session else { return }
        var draft: Draft
        if let id = session.feature, let existing = document.feature(id) {
            draft = Draft(feature: existing, isNew: false)
            draft.feature.sketch = session.sketch
        } else {
            var next = document
            let onFace: Bool = if case .face = session.plane { true } else { false }
            draft = Draft(feature: PartFeature(id: next.makeID(), plane: session.plane, sketch: session.sketch), isNew: true)
            // On a face a closed shape is usually a hole or a pocket.
            if onFace { draft.feature.operation = .cut; draft.feature.extent = .throughAll }
        }
        self.session = nil
        viewport?.endSketch()
        self.draft = draft
        previewDraft()
    }

    private func refreshOverlay() {
        guard let viewport else { return }
        viewport.overlay.sketch = session?.display(grid: grid)
    }

    /// Grid step with lines at least 14 points apart: 1, 2 or 5 times a power of ten.
    private var grid: Double {
        guard let viewport, let scale = viewport.camera.scale(viewport.view.bounds.size) else { return 1 }
        let least = 14 * scale
        let power = pow(10, floor(log10(least)))
        return [1, 2, 5, 10].map { $0 * power }.first { $0 >= least * 0.999 } ?? 10 * power
    }

    private func place(_ point: CGPoint) -> (p: SIMD2<Double>, reach: Double)? {
        guard let viewport, let session, let scale = viewport.camera.scale(viewport.view.bounds.size),
              let p = viewport.camera.intersect(session.frame, at: point, viewport: viewport.view.bounds.size)
        else { return nil }
        return (p, 24 * scale)
    }

    private func sketchTap(at point: CGPoint) {
        if let label = viewport?.overlay.labels.first(where: { $0.frame.insetBy(dx: -8, dy: -8).contains(point) }) {
            request = .constraint(label.constraint)
            return
        }
        guard let (p, reach) = place(point) else { return }
        edit { $0.tap(p, reach: reach) }
    }

    private func sketchTouch(_ touch: SketchTouch) {
        let grid = self.grid
        switch touch {
        case .began(let point):
            guard let (p, reach) = place(point) else { return }
            edit { $0.begin(p, reach: reach, grid: grid) }
        case .moved(let point):
            guard let (p, reach) = place(point) else { return }
            edit { $0.move(p, reach: reach, grid: grid) }
        case .ended(let point):
            guard let (p, reach) = place(point) else { session?.cancelTouch(); return }
            edit { try $0.end(p, reach: reach, grid: grid) }
        case .cancelled: session?.cancelTouch()
        }
    }

    /// The size shown when a number is asked for.
    func currentValue(of request: NumberRequest) -> Double? {
        guard let session else { return nil }
        switch request {
        case .action(.dimension(let kind)):
            guard let (a, b) = session.sketch.operands(kind, session.selection) else { return nil }
            return session.sketch.measure(kind, a, b).map(abs)
        case .constraint(let id):
            return session.sketch.constraints.first { $0.id == id }.map { abs($0.value) }
        case .action: return nil
        }
    }

    func answer(_ request: NumberRequest, with value: Double) {
        edit { session in
            switch request {
            case .action(let action): try session.perform(action, size: value)
            case .constraint(let id): try session.setValue(value, of: id)
            }
        }
    }

    // MARK: Features

    func editFeature(_ id: UInt32) {
        guard isIdle, let feature = document.feature(id) else { return }
        notice = nil
        draft = Draft(feature: feature, isNew: false, isChecked: true)
    }

    func changeDraft(_ change: (inout PartFeature) -> Void) {
        guard var next = draft else { return }
        change(&next.feature)
        if next.feature.operation == .add, next.feature.extent == .throughAll { next.feature.extent = .oneSide }
        guard next.feature != draft?.feature else { return }
        draft = next
        previewDraft()
    }

    private func previewDraft() {
        guard let feature = draft?.feature else { return }
        draft?.isChecked = false
        var next = document
        next.put(feature)
        Task {
            do {
                try await show(next)
                draft?.failure = nil
                draft?.isChecked = true
            } catch is CancellationError {
            } catch {
                draft?.failure = (error as? KernelError)?.feature == feature.id
                    ? error.localizedDescription : describe(error)
            }
        }
    }

    func acceptDraft() {
        guard let draft, draft.isChecked, draft.failure == nil else { return }
        var next = document
        if draft.isNew { _ = next.makeID() }
        next.put(draft.feature)
        self.draft = nil
        Task { await commit(next) }
    }

    func cancelDraft() {
        guard let old = draft else { return }
        draft = nil
        var shown = document
        shown.put(old.feature)
        guard shown != document else { return }
        Task { await attempt { try await self.show(self.document) } }
    }

    func deleteFeature(_ id: UInt32) {
        cancelDraft()
        var next = document
        next.features.removeAll { $0.id == id }
        Task { await commit(next) }
    }

    // MARK: Export and measurement

    func exportSTEP() {
        guard isIdle, !document.features.isEmpty else { return }
        let target = url.deletingPathExtension().appendingPathExtension("step")
        Task {
            isBusy = true
            defer { isBusy = false }
            await attempt {
                try await self.kernel.exportSTEP(self.document, to: target)
                self.notice = Notice(text: String(localized: "STEP file saved and verified."), file: target)
            }
        }
    }

    func startMeasurement() {
        guard isIdle, mesh != nil, let viewport else { return }
        isMeasuring = true
        measurement = Task {
            defer { isMeasuring = false }
            await attempt {
                let result = try await viewport.measureOrbit()
                self.report = result
                self.reportFile = nil
                self.reportFile = try Self.save(result)
            }
        }
    }

    func cancelMeasurement() { measurement?.cancel() }
    func dismissReport() { report = nil }

    /// One file per run, so earlier evidence is never overwritten.
    private static func save(_ report: FrameReport) throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let stamp = Int(report.date.timeIntervalSince1970)
        let url = URL.documentsDirectory.appendingPathComponent("AtlasCAD Orbit \(stamp).json")
        try encoder.encode(report).write(to: url, options: .atomic)
        return url
    }
}
