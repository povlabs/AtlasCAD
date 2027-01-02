import MetalKit
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    @StateObject private var model: EditorModel
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var number = ""
    @Environment(\.scenePhase) private var scenePhase
    private let close: () -> Void

    init(url: URL, close: @escaping () -> Void) {
        _model = StateObject(wrappedValue: EditorModel(url: url))
        self.close = close
    }

    var body: some View {
        ZStack {
            if let viewport = model.viewport {
                ViewportView(controller: viewport).ignoresSafeArea()
            }
            VStack(spacing: 12) {
                topBar
                HStack(alignment: .top) {
                    if model.session == nil { StepList(model: model) } else { ToolPalette(model: model) }
                    Spacer(minLength: 0)
                    if let report = model.report {
                        ReportPanel(report: report, file: model.reportFile, close: { model.dismissReport() })
                    }
                }
                Spacer(minLength: 0)
                if let notice = model.notice { NoticeRow(notice: notice) { model.notice = nil } }
                bottomPanel
            }
            .padding(16)
        }
        .task {
            await model.open()
            #if DEBUG
            if Demo.wantsSketch, let first = model.document.features.first, first.imported == nil { model.editSketch(of: first.id) }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            // A paused run is no baseline, and Metal must not draw in the background.
            if phase != .active { model.cancelMeasurement() }
        }
        .alert("Rename part", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Rename") { model.rename(to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Enter size", isPresented: Binding(present: $model.request), presenting: model.request) { request in
            TextField("Millimetres", text: $number).keyboardType(.decimalPad)
            Button("Set") {
                if let value = Measure.parse(number) { model.answer(request, with: value) }
            }
            if case .constraint(let id) = request {
                Button("Remove dimension", role: .destructive) { model.edit { try $0.removeConstraint(id) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("In millimetres") }
        .onChange(of: model.request?.id) { _, _ in
            number = model.request.flatMap { model.currentValue(of: $0) }.map(Measure.field) ?? ""
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            if model.session == nil {
                Button(action: close) { Label("Parts", systemImage: "chevron.left") }
                    .disabled(model.isLoaded && !model.isIdle)
            } else {
                Button("Cancel") { model.cancelSketch() }
            }
            Button { newName = model.name; isRenaming = true } label: {
                Text(verbatim: model.name).font(.headline).lineLimit(1).foregroundStyle(.primary)
            }
            .disabled(!model.isIdle)
            Spacer()
            if model.isBusy { ProgressView() }
            Button { model.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(!model.canUndo)
            Button { model.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                .disabled(!model.canRedo)
            if model.session == nil {
                Button { model.viewport?.resetCamera() } label: {
                    Label("Fit view", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                Menu {
                    Button("Export STEP", systemImage: "square.and.arrow.up") { model.exportSTEP() }
                    Button("Measure performance", systemImage: "speedometer") { model.startMeasurement() }
                } label: { Label("More", systemImage: "ellipsis.circle") }
                    .disabled(!model.isIdle || model.document.features.isEmpty)
            } else {
                Button("Finish sketch") { model.finishSketch() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.session?.sketch.entities.isEmpty ?? true)
            }
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .panel()
    }

    @ViewBuilder private var bottomPanel: some View {
        if model.isMeasuring {
            HStack(spacing: 12) {
                ProgressView()
                Text("Measuring a 30 second orbit")
                Button("Stop") { model.cancelMeasurement() }
            }
            .panel()
        } else if model.session != nil {
            SketchPanel(model: model)
        } else if model.draft != nil {
            FeaturePanel(model: model)
        } else if model.isLoaded {
            SolidPanel(model: model)
        }
    }
}

private struct ViewportView: UIViewRepresentable {
    let controller: ViewportController
    func makeUIView(context: Context) -> MTKView { controller.view }
    func updateUIView(_ view: MTKView, context: Context) {}
}

extension View {
    func panel() -> some View {
        padding(.horizontal, 16).padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Starting points while nothing is being edited.
private struct SolidPanel: View {
    @ObservedObject var model: EditorModel
    @State private var isImporting = false
    /// Extensions match in any letter case.
    private static let stepTypes = ["step", "stp"].compactMap { UTType(filenameExtension: $0) }

    var body: some View {
        VStack(spacing: 10) {
            if model.document.features.isEmpty {
                Text("Choose where to draw your first sketch, or import a STEP file.").foregroundStyle(.secondary)
            } else if let mesh = model.mesh {
                HStack(spacing: 16) {
                    Text(verbatim: [mesh.size.x, mesh.size.y, mesh.size.z].map(Measure.text).joined(separator: " × ") + " mm")
                    Text(verbatim: "\(mesh.volume.formatted(.number.precision(.fractionLength(1)))) mm³")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline).monospacedDigit()
            }
            HStack(spacing: 12) {
                if let plane = model.selectedPlane {
                    Button { model.newSketch(on: plane) } label: {
                        Label("Sketch on this face", systemImage: "pencil.and.outline")
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    if !model.document.features.isEmpty {
                        Text("Tap a flat face to draw on it, or use").foregroundStyle(.secondary)
                    }
                    Button("Top plane") { model.newSketch(on: .xy) }
                    Button("Front plane") { model.newSketch(on: .xz) }
                    Button("Right plane") { model.newSketch(on: .yz) }
                    if model.document.features.isEmpty {
                        Button("Import STEP", systemImage: "square.and.arrow.down") { isImporting = true }
                    }
                }
            }
            .buttonStyle(.bordered)
            .disabled(!model.isIdle)
        }
        .panel()
        .fileImporter(isPresented: $isImporting, allowedContentTypes: Self.stepTypes) { result in
            switch result {
            case .success(let url): model.importSTEP(from: url)
            case .failure(let error): model.notice = .init(text: error.localizedDescription, isError: true)
            }
        }
    }
}

/// Features in order. Tapping one edits it, except for an import, which has
/// nothing to edit and can only be deleted.
private struct StepList: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        if !model.document.features.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Steps").font(.headline).padding(.bottom, 4)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(model.document.features.enumerated()), id: \.element.id) { index, feature in
                            if let solid = feature.imported {
                                importRow(index, feature.id, solid.fileName)
                            } else {
                                sketchedRow(index, feature)
                            }
                        }
                    }
                }
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 200)
            .panel()
        }
    }

    private func sketchedRow(_ index: Int, _ feature: PartFeature) -> some View {
        Button { model.editFeature(feature.id) } label: {
            HStack(spacing: 8) {
                Image(systemName: feature.operation == .add ? "cube.fill" : "cube.transparent")
                Text(verbatim: "\(index + 1).")
                Text(feature.operation == .add ? "Extrude" : "Cut")
                Spacer(minLength: 8)
                if feature.extent == .throughAll { Text("all") }
                else { Text(verbatim: Measure.text(feature.distance)) }
            }
            .monospacedDigit()
            .padding(.vertical, 8).padding(.horizontal, 10)
            .background(model.draft?.feature.id == feature.id ? Color.accentColor.opacity(0.18) : .clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.isIdle)
    }

    private func importRow(_ index: Int, _ id: UInt32, _ fileName: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "square.and.arrow.down")
            Text(verbatim: "\(index + 1).").monospacedDigit()
            VStack(alignment: .leading, spacing: 2) {
                Text("Imported")
                Text(verbatim: fileName).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button(role: .destructive) { model.deleteFeature(id) } label: {
                Label("Delete", systemImage: "trash").labelStyle(.iconOnly)
            }
            .disabled(!model.isIdle)
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
    }
}

private struct ToolPalette: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(spacing: 8) {
            ForEach(SketchTool.allCases, id: \.self) { tool in
                Button { model.edit { $0.tool = tool } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: icon(tool)).font(.title2).frame(height: 26)
                        Text(title(tool)).font(.caption)
                    }
                    .frame(width: 76, height: 58)
                    .background(model.session?.tool == tool ? Color.accentColor.opacity(0.2) : .clear,
                                in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(model.session?.tool == tool ? Color.accentColor : .primary)
                .accessibilityAddTraits(model.session?.tool == tool ? .isSelected : [])
            }
        }
        .panel()
    }

    private func icon(_ tool: SketchTool) -> String {
        switch tool {
        case .select: return "hand.point.up.left"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .circle: return "circle"
        }
    }

    private func title(_ tool: SketchTool) -> LocalizedStringKey {
        switch tool {
        case .select: return "Select"
        case .line: return "Line"
        case .rectangle: return "Rectangle"
        case .circle: return "Circle"
        }
    }
}

private struct SketchPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        if let session = model.session {
            VStack(spacing: 10) {
                if !session.offers.isEmpty {
                    SizeForm(offers: session.offers, sketch: session.sketch, model: model)
                        .id(session.offers.map(\.id))
                } else if !session.selection.isEmpty {
                    actions(session)
                } else {
                    Text(hint(session.tool)).foregroundStyle(.secondary)
                }
                if !session.sketch.entities.isEmpty {
                    Label(session.isDefined ? "Fully defined" : "Can still move: \(session.solved.freedom)",
                          systemImage: session.isDefined ? "lock.fill" : "lock.open")
                        .font(.footnote)
                        .foregroundStyle(session.isDefined ? Color.green : .secondary)
                }
            }
            .panel()
        }
    }

    private func hint(_ tool: SketchTool) -> LocalizedStringKey {
        switch tool {
        case .select: return "Tap curves or points to select them. Drag a point to move it. Tap a size to change it."
        case .line: return "Drag to draw a line. Start on an end point to continue from it."
        case .rectangle: return "Drag from one corner to the opposite one."
        case .circle: return "Drag from the centre outwards."
        }
    }

    private func actions(_ session: SketchSession) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(session.sketch.actions(for: session.selection)) { action in
                    switch action {
                    case .dimension(let kind):
                        Button(title(kind)) { model.request = .action(action) }.buttonStyle(.borderedProminent)
                    case .relation(let kind):
                        Button(title(kind)) { model.edit { try $0.perform(action) } }
                    }
                }
                if session.selection.contains(where: { $0.entity != 0 }) {
                    Button("Guide line") { model.edit { try $0.toggleConstruction() } }
                    Button("Delete", role: .destructive) { model.edit { try $0.deleteSelection() } }
                }
            }
            .buttonStyle(.bordered)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func title(_ kind: SketchConstraint.Kind) -> LocalizedStringKey {
        switch kind {
        case .coincident: return "Join"
        case .horizontal: return "Horizontal"
        case .vertical: return "Vertical"
        case .parallel: return "Parallel"
        case .perpendicular: return "Perpendicular"
        case .equal: return "Equal"
        case .pointOn: return "Point on curve"
        case .tangent: return "Tangent"
        case .distance: return "Length"
        case .distanceX: return "X distance"
        case .distanceY: return "Y distance"
        case .diameter: return "Diameter"
        }
    }
}

/// Exact sizes for what was just drawn.
private struct SizeForm: View {
    let offers: [SizeOffer]
    let sketch: Sketch
    let model: EditorModel
    @State private var texts: [UInt32: String] = [:]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(offers) { offer in
                HStack(spacing: 6) {
                    Text(title(offer.label))
                    TextField("", text: Binding(get: { texts[offer.id] ?? current(offer) },
                                                set: { texts[offer.id] = $0 }))
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 92)
                        .monospacedDigit()
                }
            }
            Text(verbatim: "mm").foregroundStyle(.secondary)
            Button("Set") {
                let sizes = offers.compactMap { offer in
                    Measure.parse(texts[offer.id] ?? current(offer)).map { (offer: offer, size: $0) }
                }
                model.edit { try $0.accept(sizes) }
            }
            .buttonStyle(.borderedProminent)
            Button("Skip") { model.edit { $0.dismissOffers() } }.buttonStyle(.bordered)
        }
    }

    private func current(_ offer: SizeOffer) -> String {
        sketch.measure(offer.kind, .curve(offer.curve), .curve(offer.curve)).map(Measure.field) ?? ""
    }

    private func title(_ label: SizeOffer.Label) -> LocalizedStringKey {
        switch label {
        case .length: return "Length"
        case .width: return "Width"
        case .height: return "Height"
        case .diameter: return "Diameter"
        }
    }
}

private struct FeaturePanel: View {
    @ObservedObject var model: EditorModel
    @State private var distance = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        if let draft = model.draft {
            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    Picker("Operation", selection: Binding(get: { draft.feature.operation },
                                                           set: { new in model.changeDraft { $0.operation = new } })) {
                        Text("Add material").tag(PartFeature.Operation.add)
                        Text("Cut").tag(PartFeature.Operation.cut)
                    }
                    .frame(width: 260)
                    Picker("Extent", selection: Binding(get: { draft.feature.extent },
                                                        set: { new in model.changeDraft { $0.extent = new } })) {
                        Text("One side").tag(PartFeature.Extent.oneSide)
                        Text("Both sides").tag(PartFeature.Extent.symmetric)
                        if draft.feature.operation == .cut { Text("Through all").tag(PartFeature.Extent.throughAll) }
                    }
                    .frame(width: draft.feature.operation == .cut ? 340 : 230)
                }
                .pickerStyle(.segmented)
                HStack(spacing: 12) {
                    if draft.feature.extent != .throughAll {
                        Text("Distance")
                        TextField("", text: $distance)
                            .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                            .frame(width: 100).monospacedDigit().focused($isTyping)
                            .onSubmit(apply)
                            .onChange(of: distance) { _, _ in apply() }
                        Text(verbatim: "mm").foregroundStyle(.secondary)
                        Stepper("Distance", value: Binding(get: { draft.feature.distance }, set: { set($0) }),
                                in: 0.001...100_000, step: 1).labelsHidden()
                        if draft.feature.extent == .oneSide {
                            Button { model.changeDraft { $0.reversed.toggle() } } label: {
                                Label("Flip direction", systemImage: "arrow.up.arrow.down")
                            }
                        }
                    }
                    Spacer(minLength: 12)
                    Button("Edit sketch") { model.editSketch(of: draft.feature.id) }
                    if !draft.isNew {
                        Button("Delete", role: .destructive) { model.deleteFeature(draft.feature.id) }
                    }
                    Button("Cancel") { model.cancelDraft() }
                    Button("Done") { model.acceptDraft() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!draft.isChecked || draft.failure != nil || !showsDraft(draft.feature))
                }
                .buttonStyle(.bordered)
                if let failure = draft.failure {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.subheadline)
                }
            }
            .frame(maxWidth: 760)
            .panel()
            .disabled(model.isCommitting)
            .onAppear { distance = Measure.field(draft.feature.distance) }
        }
    }

    /// Whether the number on screen is the one that would be used.
    private func showsDraft(_ feature: PartFeature) -> Bool {
        feature.extent == .throughAll || Measure.parse(distance).map(Measure.field) == Measure.field(feature.distance)
    }

    private func set(_ value: Double) {
        distance = Measure.field(value)
        model.changeDraft { $0.distance = value }
    }

    private func apply() {
        // Text that only shows the current value is not an edit.
        guard let value = Measure.parse(distance), value > 0,
              let current = model.draft?.feature.distance, Measure.field(current) != distance else { return }
        model.changeDraft { $0.distance = value }
    }
}

private struct NoticeRow: View {
    let notice: EditorModel.Notice
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: notice.isError ? "exclamationmark.triangle" : "checkmark.circle")
                .foregroundStyle(notice.isError ? Color.red : Color.green)
                .accessibilityLabel(notice.isError ? "Problem" : "Done")
            Text(verbatim: notice.text)
            if let file = notice.file { ShareLink("Share", item: file) }
            Button("Dismiss", action: dismiss)
        }
        .font(.subheadline)
        .panel()
    }
}

private struct ReportPanel: View {
    let report: FrameReport
    let file: URL?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(report.clock == .displayPresentation ? "Orbit frame time" : "Orbit frame time, simulator")
                .font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                GridRow {
                    Text(verbatim: "")
                    Text("Median").foregroundStyle(.secondary)
                    Text(verbatim: "p95").foregroundStyle(.secondary)
                }
                row("Frame", report.frameTime)
                if let gpu = report.gpuTime { row("GPU", gpu) }
            }
            HStack {
                if let file { ShareLink("Share result", item: file) }
                Button("Close", action: close)
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .panel()
    }

    private func row(_ title: LocalizedStringKey, _ summary: FrameSummary) -> some View {
        GridRow {
            Text(title)
            Text(verbatim: "\(summary.medianMilliseconds.formatted(.number.precision(.fractionLength(2)))) ms")
            Text(verbatim: "\(summary.p95Milliseconds.formatted(.number.precision(.fractionLength(2)))) ms")
        }
    }
}
