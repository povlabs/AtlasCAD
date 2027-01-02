import Foundation
import simd

/// One open part. The document only changes through `commit`: the solid is
/// rebuilt, the file is written, and only then does the new version count. A
/// failure at any point leaves document, history, file and screen as they were.
@MainActor
final class EditorModel: ObservableObject {
    struct Notice: Equatable {
        enum Kind { case done, hint, problem }
        let text: String
        var kind = Kind.done
        var file: URL?
        var isError: Bool { kind == .problem }
    }

    /// A feature being set up, with the solid shown as it would become.
    struct Draft {
        var feature: PartFeature
        let isNew: Bool
        var failure: String?
        var isChecked = false
    }

    /// What was tapped before choosing a command.
    enum Picked: Equatable { case face(UInt32), plane(SketchPlane) }

    /// A command that starts once a plane or flat face is tapped. Nil is the
    /// plain Sketch command.
    struct PlaneChoice: Equatable { let operation: PartFeature.Operation? }

    /// Where the open sketch came from, and so where closing it leads.
    private enum Origin {
        /// With the operation its command asked for, if any.
        case new(PartFeature.Operation?)
        /// Cancelling returns to the tree.
        case tree(PartFeature)
        /// Cancelling returns to these extrude settings.
        case settings(Draft)

        var feature: PartFeature? {
            switch self {
            case .new: return nil
            case .tree(let feature): return feature
            case .settings(let draft): return draft.feature
            }
        }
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

    /// Why the part cannot be exported right now. When several apply, the first
    /// in this order is given.
    enum ExportObstacle: CaseIterable, Equatable {
        /// The part file could not be read.
        case unreadable
        case sketchOpen
        /// The extrude settings wait for OK or Cancel. While they are being saved
        /// neither works, which counts as busy.
        case extrudeOpen
        /// Rebuilding, saving, importing, exporting or measuring.
        case busy
        /// The part has no features.
        case empty

        /// Plain words for the menu, in the person's language.
        var text: String {
            switch self {
            case .unreadable: return String(localized: "The part file could not be read, so there is nothing to export.")
            case .sketchOpen: return String(localized: "Finish or cancel the open sketch first.")
            case .extrudeOpen: return String(localized: "Choose OK or Cancel in the extrude settings first.")
            case .busy: return String(localized: "Wait until the current work is finished.")
            case .empty: return String(localized: "The part is still empty.")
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
    @Published private(set) var picked: Picked?
    @Published private(set) var choice: PlaneChoice?
    @Published var tab = CommandTab.features
    @Published var showsCommands = true
    @Published var showsTree = true
    @Published private(set) var isBusy = false
    /// True from accepting a change until it is saved or refused.
    @Published private(set) var isCommitting = false
    @Published private(set) var isMeasuring = false
    @Published var notice: Notice?
    /// The verified file shown in the share sheet. Set by a successful export, nil
    /// before it, after a failure and once the sheet is closed.
    @Published var sharedFile: URL?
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
    /// Only means something while a sketch is open.
    private var origin = Origin.new(nil)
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
            notice = Notice(text: error.localizedDescription, kind: .problem)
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
    /// Nothing is open or running. An empty part is idle, but has nothing to export.
    var isIdle: Bool { exportObstacle == nil || exportObstacle == .empty }

    /// Nil when Export STEP is possible.
    var exportObstacle: ExportObstacle? {
        if !isLoaded { return .unreadable }
        if session != nil { return .sketchOpen }
        if draft != nil, !isCommitting { return .extrudeOpen }
        if isBusy || isCommitting || isMeasuring { return .busy }
        return document.features.isEmpty ? .empty : nil
    }

    /// A command waits for a plane or face.
    var isChoosingPlane: Bool { choice != nil }
    var status: DefinitionStatus? { session?.status }
    var canFinishSketch: Bool { session.map { !$0.sketch.entities.isEmpty } ?? false }

    /// Whether the command can start a sketch, or finish the open new one.
    func canExtrude(_ operation: PartFeature.Operation) -> Bool {
        if operation == .cut, document.features.isEmpty { return false }
        guard session != nil else { return isIdle }
        guard case .new = origin else { return false }
        return canFinishSketch
    }

    /// Whether the Import STEP command is available.
    var canImport: Bool { isIdle && document.features.isEmpty }

    // MARK: Document

    func open() async {
        do {
            let file = try library.load(url)
            document = file.document
            savedData = file.data
            isLoaded = true
        } catch {
            notice = Notice(text: error.localizedDescription, kind: .problem)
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
        picked = nil
        choice = nil
    }

    /// Moves to another version of the document. `accepted` updates undo and redo.
    /// It runs only on success, once the new version is on screen. Nothing else
    /// can start until this has ended.
    private func commit(_ next: PartDocument, accepted: @escaping () -> Void) {
        guard !isCommitting else { return }
        guard next != document else { accepted(); return }
        isCommitting = true
        choice = nil
        let number = reserveBuild()
        Task {
            defer { isCommitting = false }
            await attempt {
                guard let prepared = try await self.build(next, number) else { return }
                self.savedData = try self.library.save(next, to: self.url, replacing: self.savedData)
                self.document = next
                self.committed = prepared
                self.viewport?.display(prepared)
                self.picked = nil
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
            if !(error is CancellationError) { notice = Notice(text: describe(error), kind: .problem) }
            return false
        }
    }

    private func describe(_ error: Error) -> String {
        guard let id = (error as? KernelError)?.feature, let name = document.featureName(id) else {
            return error.localizedDescription
        }
        return "\(name): \(error.localizedDescription)"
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
            notice = Notice(text: error.localizedDescription, kind: .problem)
        }
    }

    // MARK: Planes and faces

    private func pick(at point: CGPoint) {
        guard isIdle, let viewport, let mesh,
              let origin = viewport.camera.unproject(point, viewport: viewport.view.bounds.size) else { return }
        pick(mesh.pick(origin: origin, towardsViewer: viewport.camera.towardsViewer).map(Picked.face))
    }

    /// A tap on a base plane in the tree.
    func selectPlane(_ plane: SketchPlane) {
        guard isIdle, KernelModel.basePlane(plane) != nil else { return }
        pick(.plane(plane))
    }

    /// A second tap deselects. A waiting command starts as soon as it can.
    private func pick(_ next: Picked?) {
        picked = next == picked ? nil : next
        viewport?.highlight(selectedFace)
        if let choice, let plane = selectedPlane { newSketch(on: plane, for: choice.operation) }
    }

    /// 0 for none.
    var selectedFace: UInt32 {
        if case .face(let id)? = picked { return id }
        return 0
    }

    /// Set when a sketch can be placed on the selected base plane or face.
    var selectedPlane: SketchPlane? {
        if case .plane(let plane)? = picked { return plane }
        guard let face = mesh?.face(selectedFace), face.frame != nil, face.name.role != .none else { return nil }
        return .face(face.name)
    }

    // MARK: Sketch

    /// The Sketch command.
    func beginSketch() { begin(nil) }

    /// Extruded Boss/Base or Extruded Cut. In a new sketch it finishes the sketch.
    func beginExtrude(_ operation: PartFeature.Operation) {
        guard canExtrude(operation) else { return }
        if session == nil {
            begin(operation)
        } else {
            finishSketch(for: operation)
        }
    }

    private func begin(_ operation: PartFeature.Operation?) {
        guard isIdle else { return }
        notice = nil
        if let plane = selectedPlane {
            newSketch(on: plane, for: operation)
        } else {
            choice = PlaneChoice(operation: operation)
            showsTree = true
        }
    }

    func cancelPlaneChoice() { choice = nil }

    func newSketch(on plane: SketchPlane, for operation: PartFeature.Operation? = nil) {
        let onFace = plane == selectedPlane ? mesh?.face(selectedFace)?.frame : nil
        guard isIdle, let frame = onFace ?? KernelModel.basePlane(plane) else { return }
        startSketch(.new(operation), plane: plane, frame: frame, sketch: Sketch())
    }

    /// Opens the sketch of the current draft, which keeps its other settings, or
    /// of a feature in the tree.
    func editSketch(of id: UInt32) {
        let source: Origin
        let feature: PartFeature
        if let draft {
            guard draft.feature.id == id, !isCommitting else { return }
            source = .settings(draft)
            feature = draft.feature
        } else {
            // An import has no sketch.
            guard isIdle, let saved = document.feature(id), saved.imported == nil else { return }
            source = .tree(saved)
            feature = saved
        }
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
                startSketch(source, plane: feature.plane, frame: frame, sketch: feature.sketch)
            } catch {
                refuseSketch(source, describe(error))
            }
        }
    }

    private func startSketch(_ source: Origin, plane: SketchPlane, frame: PlaneFrame, sketch: Sketch) {
        notice = nil
        choice = nil
        do {
            let opened = try SketchSession(feature: source.feature?.id, plane: plane, frame: frame, sketch: sketch)
            origin = source
            session = opened
        } catch {
            refuseSketch(source, error.localizedDescription)
            return
        }
        tab = .sketch
        picked = nil
        let radius = max(mesh?.radius ?? 0, 40)
        var focus = frame.origin
        if let mesh {
            // Look at the part, not at a far away origin.
            focus = mesh.center + frame.normal * simd_dot(frame.origin - mesh.center, frame.normal)
        }
        viewport?.beginSketch(on: frame, focus: focus, radius: radius)
        refreshOverlay()
    }

    private func refuseSketch(_ source: Origin, _ reason: String) {
        if case .settings(let start) = source { draft = start }
        notice = Notice(text: reason, kind: .problem)
    }

    /// Runs a change of the open sketch and explains a refusal.
    func edit(_ change: (inout SketchSession) throws -> Void) {
        guard var next = session else { return }
        do {
            try change(&next)
            session = next
            if notice != nil { notice = nil }
        } catch {
            notice = Notice(text: error.localizedDescription, kind: .problem)
        }
    }

    /// Back to where the sketch was opened from, without its changes.
    func cancelSketch() {
        guard session != nil else { return }
        session = nil
        notice = nil
        viewport?.endSketch()
        if case .settings(let start) = origin { openSettings(start) }
    }

    /// Hands the finished sketch to a feature draft, with the sizes typed so far.
    /// The sketch stays open if they cannot hold. Skipping them remains possible.
    func finishSketch(for operation: PartFeature.Operation? = nil) {
        guard canFinishSketch, let session = sessionWithTypedSizes() else { return }
        var next: Draft
        switch origin {
        case .new(let chosen):
            var ids = document
            next = Draft(feature: PartFeature(id: ids.makeID(), plane: session.plane, sketch: session.sketch), isNew: true)
            var usual = PartFeature.Operation.add
            // On a face a closed shape is usually a hole or a pocket.
            if case .face = session.plane { usual = .cut }
            next.feature.operation = operation ?? chosen ?? usual
            if next.feature.operation == .cut { next.feature.extent = .throughAll }
        case .tree(let feature): next = Draft(feature: feature, isNew: false)
        case .settings(let start): next = start
        }
        next.feature.sketch = session.sketch
        self.session = nil
        notice = nil
        viewport?.endSketch()
        openSettings(next)
    }

    /// The open sketch once the sizes typed so far are applied. Nil, with a
    /// notice, if they cannot hold. They then wait to be corrected or skipped.
    private func sessionWithTypedSizes() -> SketchSession? {
        guard var next = session else { return nil }
        do {
            try next.acceptOffers(typedOnly: true)
            return next
        } catch {
            notice = Notice(text: error.localizedDescription, kind: .problem)
            return nil
        }
    }

    private func openSettings(_ next: Draft) {
        draft = next
        tab = .features
        previewDraft()
    }

    /// Asks for the first size that fits the selection. Without one it applies
    /// the sizes typed so far, returns to selecting and explains what to tap.
    func smartDimension() {
        guard let session else { return }
        let size = session.sketch.actions(for: session.selection).first {
            if case .dimension = $0 { return true }
            return false
        }
        if let size {
            request = .action(size)
            return
        }
        guard var next = sessionWithTypedSizes() else { return }
        if next.tool != .select { next.tool = .select }
        self.session = next
        notice = Notice(text: String(localized: "Tap a line, a circle, a point or two points, then Smart Dimension."),
                        kind: .hint)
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
        picked = nil
        choice = nil
        viewport?.highlight(0)
        draft = Draft(feature: feature, isNew: false, isChecked: true)
        tab = .features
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
                picked = nil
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
            notice = Notice(text: String(localized: "A STEP file can only be imported into an empty part."),
                            kind: .problem)
            return
        }
        notice = nil
        choice = nil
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

    /// Writes the STEP file next to the part and hands it to the share sheet.
    func exportSTEP() {
        guard exportObstacle == nil else { return }
        notice = nil
        choice = nil
        sharedFile = nil
        // At once, so that a second quick tap cannot start a second export.
        isBusy = true
        let target = url.deletingPathExtension().appendingPathExtension("step")
        Task {
            defer { isBusy = false }
            await attempt {
                try await self.kernel.exportSTEP(self.document, to: target)
                self.notice = Notice(text: String(localized: "STEP file saved and verified."), file: target)
                self.sharedFile = target
            }
        }
    }

    func startMeasurement() {
        guard isIdle, mesh != nil, let viewport else { return }
        choice = nil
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
