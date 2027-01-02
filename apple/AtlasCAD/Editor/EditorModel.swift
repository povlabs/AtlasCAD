import Foundation
import simd

/// One open part. The document only changes through `commit`: the solid is
/// rebuilt, the file is written, and only then does the new version count. A
/// failure at any point leaves document, history, file and screen as they were.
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
    /// True from accepting a change until it is saved or refused.
    @Published private(set) var isCommitting = false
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
    /// What the document looks like. Previews replace the screen, never this.
    private var committed = ViewportController.Prepared.empty
    /// The file as last read or written, to notice changes made elsewhere.
    private var savedData: Data?
    /// The draft whose sketch is open. It returns when the sketch is closed.
    private var suspended: Draft?
    /// Results of a build only count while its number is current.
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
    var isIdle: Bool { isLoaded && session == nil && draft == nil && !isBusy && !isCommitting && !isMeasuring }

    // MARK: Document

    func open() async {
        do {
            let file = try library.load(url)
            document = file.document
            savedData = file.data
            isLoaded = true
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
            return
        }
        let number = reserveBuild()
        await attempt {
            guard let prepared = try await self.build(self.document, number) else { return }
            self.committed = prepared
            self.viewport?.display(prepared)
        }
        viewport?.resetCamera()
    }

    /// Makes every earlier build pointless, at once. A build is reserved when it
    /// is asked for, not when its task starts, so a cancellation in between wins.
    private func reserveBuild() -> Int {
        buildNumber += 1
        isBusy = true
        return buildNumber
    }

    /// Rebuilds a document without showing it. Nil if the result has become
    /// pointless, even if it failed.
    private func build(_ next: PartDocument, _ number: Int) async throws -> ViewportController.Prepared? {
        guard number == buildNumber else { return nil }
        defer { if number == buildNumber { isBusy = false } }
        do {
            let mesh = try await kernel.build(next)
            guard number == buildNumber else { return nil }
            return try viewport?.prepare(mesh) ?? .empty
        } catch {
            if number != buildNumber { return nil }
            throw error
        }
    }

    /// Drops any preview, waiting, running or shown.
    private func showCommitted() {
        buildNumber += 1
        isBusy = false
        viewport?.display(committed)
        selectedFace = 0
    }

    /// Moves to another version of the document. `accepted` updates undo and redo.
    /// It runs only on success, once the new version is on screen. Nothing else
    /// can start until this has ended.
    private func commit(_ next: PartDocument, accepted: @escaping () -> Void) {
        guard !isCommitting else { return }
        guard next != document else { accepted(); return }
        isCommitting = true
        let number = reserveBuild()
        Task {
            defer { isCommitting = false }
            await attempt {
                guard let prepared = try await self.build(next, number) else { return }
                self.savedData = try self.library.save(next, to: self.url, replacing: self.savedData)
                self.document = next
                self.committed = prepared
                self.viewport?.display(prepared)
                self.selectedFace = 0
                accepted()
            }
        }
    }

    private func commitEdit(_ next: PartDocument, accepted: @escaping () -> Void = {}) {
        let earlier = document
        commit(next) {
            if next != earlier {
                self.undoStack.append(earlier)
                self.redoStack = []
            }
            accepted()
        }
    }

    @discardableResult
    private func attempt(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            if !(error is CancellationError) { notice = Notice(text: describe(error), isError: true) }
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
        let current = document
        commit(earlier) {
            self.undoStack.removeLast()
            self.redoStack.append(current)
        }
    }

    func redo() {
        notice = nil
        if session != nil { session?.redo(); return }
        guard isIdle, let later = redoStack.last else { return }
        let current = document
        commit(later) {
            self.redoStack.removeLast()
            self.undoStack.append(current)
        }
    }

    func rename(to name: String) {
        guard isIdle else { return }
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

    /// Opens the sketch of the current draft, which keeps its other settings, or
    /// of a feature.
    func editSketch(of id: UInt32) {
        guard isLoaded, session == nil, !isMeasuring, !isCommitting else { return }
        guard document.feature(id)?.imported == nil else { return }  // it has no sketch
        guard let feature = draft?.feature.id == id ? draft?.feature : document.feature(id),
              let start = draft ?? document.feature(id).map({ Draft(feature: $0, isNew: false, isChecked: true) })
        else { return }
        var context = document
        context.put(feature)
        draft = nil
        showCommitted()
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                // The same lookup as in a rebuild, so the plane cannot differ.
                let frame = try await kernel.sketchFrame(of: id, in: context)
                suspended = start
                startSketch(feature: id, plane: feature.plane, frame: frame, sketch: feature.sketch)
            } catch {
                draft = start
                notice = Notice(text: describe(error), isError: true)
            }
        }
    }

    private func startSketch(feature: UInt32?, plane: SketchPlane, frame: PlaneFrame, sketch: Sketch) {
        notice = nil
        do {
            session = try SketchSession(feature: feature, plane: plane, frame: frame, sketch: sketch)
        } catch {
            draft = suspended
            suspended = nil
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
        draft = suspended
        suspended = nil
        if draft != nil { previewDraft() }
    }

    /// Hands the finished sketch to a feature draft.
    func finishSketch() {
        guard let session else { return }
        var next: Draft
        if let suspended {
            next = suspended
            next.feature.sketch = session.sketch
        } else {
            var ids = document
            next = Draft(feature: PartFeature(id: ids.makeID(), plane: session.plane, sketch: session.sketch), isNew: true)
            // On a face a closed shape is usually a hole or a pocket.
            if case .face = session.plane {
                next.feature.operation = .cut
                next.feature.extent = .throughAll
            }
        }
        suspended = nil
        self.session = nil
        viewport?.endSketch()
        draft = next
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
        guard isIdle, let feature = document.feature(id), feature.imported == nil else { return }
        notice = nil
        draft = Draft(feature: feature, isNew: false, isChecked: true)
    }

    func changeDraft(_ change: (inout PartFeature) -> Void) {
        guard var next = draft, !isCommitting else { return }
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
        let number = reserveBuild()
        Task {
            do {
                guard let prepared = try await build(next, number) else { return }
                viewport?.display(prepared)
                selectedFace = 0
                draft?.failure = nil
                draft?.isChecked = true
            } catch {
                draft?.failure = (error as? KernelError)?.feature == feature.id
                    ? error.localizedDescription : describe(error)
            }
        }
    }

    /// Keeps the draft open if it cannot be saved, so nothing has to be redone.
    func acceptDraft() {
        guard let draft, draft.isChecked, draft.failure == nil, !isBusy, !isCommitting else { return }
        var next = document
        if draft.isNew { _ = next.makeID() }
        next.put(draft.feature)
        commitEdit(next) { self.draft = nil }
    }

    func cancelDraft() {
        guard draft != nil, !isCommitting else { return }
        draft = nil
        showCommitted()
    }

    func deleteFeature(_ id: UInt32) {
        guard isLoaded, session == nil, !isMeasuring, !isCommitting else { return }
        draft = nil
        showCommitted()
        var next = document
        next.features.removeAll { $0.id == id }
        commitEdit(next)
    }

    // MARK: Import, export and measurement

    /// Makes the solid of a STEP file the first step of an empty part.
    func importSTEP(from url: URL) {
        guard isIdle else { return }
        guard document.features.isEmpty else {
            notice = Notice(text: String(localized: "A STEP file can only be imported into an empty part."), isError: true)
            return
        }
        notice = nil
        isBusy = true
        Task {
            var solid: ImportedSolid?
            await attempt { solid = try await self.kernel.importSTEP(at: url) }
            isBusy = false
            guard let solid else { return }
            var next = document
            let id = next.makeID()
            next.put(PartFeature(id: id, imported: solid))
            commitEdit(next) { self.viewport?.resetCamera() }
        }
    }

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
