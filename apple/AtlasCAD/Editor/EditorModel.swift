import Foundation
import simd

/// One open part. The document only changes through `commit`: the solid is
/// rebuilt, the file is written, and only then does the new version count. A
/// failure at any point leaves document, history, file and screen as they were. A
/// sketch being finished stays open until then, so a failure cannot lose it.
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
        /// Made from an unused sketch, which stays one until this is confirmed.
        let isNew: Bool
        var failure: String?
        var isChecked = false
    }

    /// What was tapped before choosing a command.
    enum Picked: Equatable { case face(UInt32), plane(SketchPlane), sketch(UInt32) }

    /// A command that starts once a plane or flat face is tapped. Nil is the
    /// plain Sketch command. An extrude command also takes an unused sketch.
    struct PlaneChoice: Equatable {
        let operation: PartFeature.Operation?

        var prompt: String {
            operation == nil ? String(localized: "Select a plane or a flat face")
                : String(localized: "Select a plane, a flat face or a sketch")
        }
    }

    /// Where the open sketch came from, and so where closing it leads.
    private enum Origin {
        /// With the operation its command asked for, if any.
        case new(PartFeature.Operation?)
        /// An unused sketch in the tree. Closing returns to the tree.
        case unused(PartSketch)
        /// The sketch of a feature in the tree. Closing returns to the tree.
        case tree(PartFeature)
        /// Closing returns to these extrude settings.
        case settings(Draft)

        /// The sketch as it was opened. Nil for a new one.
        var sketch: PartSketch? {
            switch self {
            case .new: return nil
            case .unused(let sketch): return sketch
            case .tree(let feature): return PartSketch(id: feature.id, plane: feature.plane, sketch: feature.sketch)
            case .settings(let draft): return Origin.tree(draft.feature).sketch
            }
        }
    }

    /// What one version of the part looks like.
    private struct Look {
        var solid = ViewportController.Prepared.empty
        /// The planes of the unused sketches by sketch ID.
        var frames: [UInt32: PlaneFrame] = [:]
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
        /// The sketch waits to be finished or cancelled. While it is being saved
        /// neither works, which counts as busy.
        case sketchOpen
        /// The extrude settings wait for OK or Cancel. Saving them counts as busy too.
        case extrudeOpen
        /// Rebuilding, saving, importing, exporting or measuring.
        case busy
        /// The part has neither features nor sketches.
        case empty
        /// The part has only sketches.
        case noSolid

        /// Plain words for the menu, in the person's language.
        var text: String {
            switch self {
            case .unreadable: return String(localized: "The part file could not be read, so there is nothing to export.")
            case .sketchOpen: return String(localized: "Finish or cancel the open sketch first.")
            case .extrudeOpen: return String(localized: "Choose OK or Cancel in the extrude settings first.")
            case .busy: return String(localized: "Wait until the current work is finished.")
            case .empty: return String(localized: "The part is still empty.")
            case .noSolid: return String(localized: "The part has no solid yet.")
            }
        }
    }

    @Published private(set) var url: URL
    @Published private(set) var document = PartDocument()
    /// False while the file could not be read. Nothing may be edited then, because
    /// saving would replace what is still in it.
    @Published private(set) var isLoaded = false
    @Published private(set) var session: SketchSession? { didSet { refreshOverlay() } }
    @Published private(set) var draft: Draft? { didSet { refreshOverlay() } }
    @Published private(set) var picked: Picked? { didSet { refreshOverlay() } }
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
    private var committed = Look()
    /// The sketch planes of the version on screen, which may be a preview.
    private var shownFrames: [UInt32: PlaneFrame] = [:]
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
    var canUndo: Bool { session.map { !$0.undoStack.isEmpty && !isCommitting } ?? (!undoStack.isEmpty && draft == nil && !isBusy) }
    var canRedo: Bool { session.map { !$0.redoStack.isEmpty && !isCommitting } ?? (!redoStack.isEmpty && draft == nil && !isBusy) }
    /// Nothing is open or running. A part without a solid is idle, but has nothing to export.
    var isIdle: Bool {
        switch exportObstacle {
        case nil, .empty, .noSolid: return true
        case .unreadable, .sketchOpen, .extrudeOpen, .busy: return false
        }
    }

    /// Nil when Export STEP is possible.
    var exportObstacle: ExportObstacle? {
        if !isLoaded { return .unreadable }
        if session != nil, !isCommitting { return .sketchOpen }
        if draft != nil, !isCommitting { return .extrudeOpen }
        if isBusy || isCommitting || isMeasuring { return .busy }
        return missingSolid
    }

    /// Why the saved part has no solid. Nil when it has one.
    private var missingSolid: ExportObstacle? {
        if isEmpty { return .empty }
        return document.features.isEmpty ? .noSolid : nil
    }

    /// A command waits for a plane or face.
    var isChoosingPlane: Bool { choice != nil }
    var status: DefinitionStatus? { session?.status }
    var canFinishSketch: Bool { session.map { !$0.sketch.entities.isEmpty && !isCommitting } ?? false }

    /// Whether the command can start, or finish the open sketch and use it. The
    /// sketch of a feature is already in use.
    func canExtrude(_ operation: PartFeature.Operation) -> Bool {
        if operation == .cut, document.features.isEmpty { return false }
        guard session != nil else { return isIdle }
        switch origin {
        case .new, .unused: return canFinishSketch
        case .tree, .settings: return false
        }
    }

    /// Whether the Import STEP command is available.
    var canImport: Bool { isIdle && isEmpty }

    private var isEmpty: Bool { document.features.isEmpty && document.sketches.isEmpty }

    /// Why there is nothing to evaluate. Nil when there is a solid, also in a
    /// preview, and while no part is loaded.
    var noSolidMessage: String? { isLoaded && mesh == nil ? missingSolid?.text : nil }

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
            guard let look = try await self.build(self.document, number) else { return }
            self.committed = look
            self.show(look)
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
    private func build(_ next: PartDocument, _ number: Int) async throws -> Look? {
        guard number == buildNumber else { return nil }
        defer { if number == buildNumber { isBusy = false } }
        do {
            let mesh = try await kernel.build(next)
            guard number == buildNumber else { return nil }
            let frames = try await kernel.unusedSketchFrames(in: next)
            guard number == buildNumber else { return nil }
            return Look(solid: try viewport?.prepare(mesh) ?? .empty, frames: frames)
        } catch {
            if number != buildNumber { return nil }
            throw error
        }
    }

    /// The sketches come first, because the first solid is fitted together with them.
    private func show(_ look: Look) {
        shownFrames = look.frames
        refreshOverlay()
        viewport?.display(look.solid)
    }

    /// Drops any preview, waiting, running or shown.
    private func showCommitted() {
        buildNumber += 1
        isBusy = false
        show(committed)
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
                guard let look = try await self.build(next, number) else { return }
                self.savedData = try self.library.save(next, to: self.url, replacing: self.savedData)
                self.document = next
                self.committed = look
                self.show(look)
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
        guard let id = (error as? KernelError)?.feature else { return error.localizedDescription }
        let sketch = document.unusedSketch(id).map { document.sketchName($0.id) }
        guard let name = document.featureName(id) ?? sketch else { return error.localizedDescription }
        return "\(name): \(error.localizedDescription)"
    }

    func undo() {
        guard !isCommitting else { return }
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
        guard !isCommitting else { return }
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

    // MARK: Planes, faces and unused sketches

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

    /// A tap on an unused sketch in the tree.
    func selectSketch(_ id: UInt32) {
        guard isIdle, document.unusedSketch(id) != nil else { return }
        pick(.sketch(id))
    }

    /// A second tap deselects. A waiting command starts as soon as it can.
    private func pick(_ next: Picked?) {
        picked = next == picked ? nil : next
        viewport?.highlight(selectedFace)
        if let choice { start(choice.operation) }
    }

    /// Starts a command on what is selected. False if that does not suit it. A nil
    /// operation is the plain Sketch command, which needs a plane.
    @discardableResult
    private func start(_ operation: PartFeature.Operation?) -> Bool {
        if let operation, let sketch = selectedSketch.flatMap(document.unusedSketch) {
            openSettings(for: sketch, operation)
        } else if let plane = selectedPlane {
            newSketch(on: plane, for: operation)
        } else {
            return false
        }
        return true
    }

    /// The unused sketch selected in the tree, or nil.
    var selectedSketch: UInt32? {
        if case .sketch(let id)? = picked { return id }
        return nil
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

    /// Extruded Boss/Base or Extruded Cut. It uses the selected sketch, or finishes
    /// the open one and uses that.
    func beginExtrude(_ operation: PartFeature.Operation) {
        guard canExtrude(operation) else { return }
        if session == nil {
            begin(operation)
        } else {
            finishSketch(extruding: operation)
        }
    }

    private func begin(_ operation: PartFeature.Operation?) {
        guard isIdle else { return }
        notice = nil
        if !start(operation) {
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
    /// of a feature in the tree, or an unused sketch.
    func editSketch(of id: UInt32) {
        let source: Origin
        var context = document
        if let draft {
            guard draft.feature.id == id, !isCommitting else { return }
            source = .settings(draft)
            context.put(draft.feature)
        } else if isIdle, let saved = document.feature(id), saved.imported == nil {  // an import has no sketch
            source = .tree(saved)
        } else if isIdle, let saved = document.unusedSketch(id) {
            source = .unused(saved)
        } else {
            return
        }
        guard let opened = source.sketch else { return }
        draft = nil
        showCommitted()
        isBusy = true
        Task { [context] in
            defer { isBusy = false }
            do {
                // The same lookup as in a rebuild, so the plane cannot differ.
                let frame = try await kernel.sketchFrame(of: id, in: context)
                startSketch(source, plane: opened.plane, frame: frame, sketch: opened.sketch)
            } catch {
                refuseSketch(source, describe(error))
            }
        }
    }

    private func startSketch(_ source: Origin, plane: SketchPlane, frame: PlaneFrame, sketch: Sketch) {
        notice = nil
        choice = nil
        do {
            let opened = try SketchSession(feature: source.sketch?.id, plane: plane, frame: frame, sketch: sketch)
            origin = source
            session = opened
        } catch {
            refuseSketch(source, error.localizedDescription)
            return
        }
        tab = .sketch
        picked = nil
        var focus = frame.origin
        if let mesh {
            // Look at the part, not at a far away origin.
            focus = mesh.center + frame.normal * simd_dot(frame.origin - mesh.center, frame.normal)
        }
        // The sketch can be larger than the part.
        let reach = sketch.corners(on: frame).map { simd_distance($0, focus) }.max() ?? 0
        viewport?.beginSketch(on: frame, focus: focus, radius: max(mesh?.radius ?? 0, 40, reach))
        refreshOverlay()
    }

    private func refuseSketch(_ source: Origin, _ reason: String) {
        if case .settings(let start) = source { draft = start }
        notice = Notice(text: reason, kind: .problem)
    }

    /// Runs a change of the open sketch and explains a refusal.
    func edit(_ change: (inout SketchSession) throws -> Void) {
        guard var next = session, !isCommitting else { return }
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
        guard session != nil, !isCommitting else { return }
        closeSketch()
        if case .settings(let start) = origin { openSettings(start) }
    }

    private func closeSketch() {
        session = nil
        notice = nil
        viewport?.endSketch()
    }

    /// Exit Sketch and the green check. Saves the sketch with the sizes typed so far
    /// and returns to the tree, or to the extrude settings it was opened from. Only
    /// an extrude command that was tapped first leads on to its settings.
    func finishSketch() { finishSketch(extruding: nil) }

    /// The sketch stays open if the typed sizes cannot hold or nothing could be
    /// saved. Skipping the sizes remains possible.
    private func finishSketch(extruding asked: PartFeature.Operation?) {
        guard canFinishSketch else { return }
        // A finger still on the screen must not change the sketch while it is saved.
        session?.cancelTouch()
        guard let finished = sessionWithTypedSizes() else { return }
        notice = nil
        var next = document
        switch origin {
        case .settings(var start):
            start.feature.sketch = finished.sketch
            closeSketch()
            openSettings(start)
        case .tree(var feature):
            feature.sketch = finished.sketch
            next.put(feature)
            commitEdit(next) { self.returnToTree() }
        case .new(let chosen):
            let sketch = PartSketch(id: next.makeID(), plane: finished.plane, sketch: finished.sketch)
            save(sketch, in: next, extruding: asked ?? chosen)
        case .unused(var sketch):
            sketch.sketch = finished.sketch
            save(sketch, in: next, extruding: asked)
        }
    }

    /// Saves the open sketch as an unused one, then selects it or extrudes it.
    private func save(_ sketch: PartSketch, in document: PartDocument, extruding operation: PartFeature.Operation?) {
        var next = document
        next.put(sketch)
        commitEdit(next) {
            if let operation {
                self.closeSketch()
                self.openSettings(for: sketch, operation)
            } else {
                self.returnToTree()
                self.picked = .sketch(sketch.id)
            }
        }
    }

    private func returnToTree() {
        closeSketch()
        tab = .features
        showsTree = true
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

    /// Extrude settings for a new feature, which takes over the ID of its sketch.
    private func openSettings(for sketch: PartSketch, _ operation: PartFeature.Operation) {
        var feature = PartFeature(id: sketch.id, plane: sketch.plane, sketch: sketch.sketch, operation: operation)
        if operation == .cut { feature.extent = .throughAll }
        picked = nil
        choice = nil
        openSettings(Draft(feature: feature, isNew: true))
    }

    /// Asks for the first size that fits the selection. Without one it applies
    /// the sizes typed so far, returns to selecting and explains what to tap.
    func smartDimension() {
        guard let session, !isCommitting else { return }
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
        viewport.overlay.finished = session == nil ? finishedSketches : []
    }

    /// The unused sketches, except one that the extrude settings are using.
    private var finishedSketches: [FinishedSketch] {
        document.sketches.compactMap { sketch in
            guard sketch.id != draft?.feature.id, let frame = shownFrames[sketch.id] else { return nil }
            return FinishedSketch(id: sketch.id, frame: frame, sketch: sketch.sketch,
                                  isSelected: sketch.id == selectedSketch)
        }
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
        guard !isCommitting else { return }
        if let label = viewport?.overlay.labels.first(where: { $0.frame.insetBy(dx: -8, dy: -8).contains(point) }) {
            request = .constraint(label.constraint)
            return
        }
        guard let (p, reach) = place(point) else { return }
        edit { $0.tap(p, reach: reach) }
    }

    private func sketchTouch(_ touch: SketchTouch) {
        guard !isCommitting else { return }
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
                guard let look = try await build(next, number) else { return }
                show(look)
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

    func deleteSketch(_ id: UInt32) {
        guard isIdle, document.unusedSketch(id) != nil else { return }
        notice = nil
        var next = document
        next.sketches.removeAll { $0.id == id }
        commitEdit(next)
    }

    // MARK: Import, export and measurement

    /// Makes the solid of a STEP file the first step of an empty part.
    func importSTEP(from url: URL) {
        guard isIdle else { return }
        guard isEmpty else {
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
