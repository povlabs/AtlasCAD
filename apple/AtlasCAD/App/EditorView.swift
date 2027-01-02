import MetalKit
import SwiftUI

/// The workspace: top bar, CommandManager, the left panel beside the 3D view,
/// and the status bar. They are stacked, so nothing permanent covers the part.
struct EditorView: View {
    @StateObject private var model: EditorModel
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var number = ""
    @Environment(\.scenePhase) private var scenePhase
    private let close: () -> Void

    private static let panelWidth: CGFloat = 286

    init(model: @autoclosure @escaping () -> EditorModel, close: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model())
        self.close = close
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            CommandManager(model: model)
            Divider()
            HStack(spacing: 0) {
                if model.showsTree || model.session != nil || model.draft != nil {
                    leftPanel
                        .frame(width: Self.panelWidth)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(Color.panel)
                    Divider()
                }
                stage
            }
            Divider()
            StatusBar(model: model)
        }
        // The keyboard covers the layout instead of squeezing it.
        .ignoresSafeArea(.keyboard)
        .tint(Color.brand)
        .task {
            await model.open()
            #if DEBUG
            if Demo.wantsSketch, let first = model.document.features.first, first.imported == nil {
                model.editSketch(of: first.id)
            }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            // A paused run is no baseline, and Metal must not draw in the background.
            if phase != .active { model.cancelMeasurement() }
        }
        .sheet(item: Binding(get: { model.sharedFile.map(SharedFile.init) },
                             set: { if $0 == nil { model.sharedFile = nil } })) { file in
            ShareSheet(file: file.url) { model.sharedFile = nil }.ignoresSafeArea()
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
        HStack(spacing: 4) {
            Button(action: close) { Label("Parts", systemImage: "chevron.left") }
                .disabled(model.isLoaded && !model.isIdle)
            Button { newName = model.name; isRenaming = true } label: {
                Text(verbatim: model.name).font(.headline).lineLimit(1).foregroundStyle(Color.primary)
            }
            .disabled(!model.isIdle)
            Spacer(minLength: 8)
            if model.isBusy { ProgressView() }
            Button { model.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(!model.canUndo)
            Button { model.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                .disabled(!model.canRedo)
            // Always opens, because it also says why nothing can be exported.
            Menu {
                exportMenu
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(CommandStyle())
        .font(.title3)
        .padding(.horizontal, 6)
        .frame(height: 48)
        .background(Color.chrome)
    }

    /// With its own styles, or it would inherit the icons without text and the
    /// button look of the top bar.
    private var exportMenu: some View {
        Group {
            Button("Export STEP", systemImage: "square.and.arrow.up") { model.exportSTEP() }
                .disabled(model.exportObstacle != nil)
            if let obstacle = model.exportObstacle { Text(verbatim: obstacle.text) }
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.automatic)
    }

    @ViewBuilder private var leftPanel: some View {
        if let session = model.session {
            SketchPanel(model: model, session: session)
        } else if let draft = model.draft {
            // A new identity per feature, so an old distance never stays.
            ExtrudePanel(model: model, draft: draft).id(draft.feature.id)
        } else {
            FeatureManager(model: model)
        }
    }

    /// The 3D view. What floats over it can be dismissed, except one small button.
    private var stage: some View {
        ZStack {
            Color.panel
            if let viewport = model.viewport { ViewportView(controller: viewport) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            VStack(alignment: .trailing, spacing: 12) {
                if model.session == nil {
                    Button { model.viewport?.resetCamera() } label: {
                        Label("Fit view", systemImage: "arrow.up.left.and.arrow.down.right").labelStyle(.iconOnly)
                    }
                    .buttonStyle(CommandStyle())
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                }
                if let report = model.report {
                    ReportPanel(report: report, file: model.reportFile, close: { model.dismissReport() })
                }
            }
            .padding(12)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 12) {
                if model.isMeasuring {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Measuring a 30 second orbit")
                        Button("Stop") { model.cancelMeasurement() }.buttonStyle(CommandStyle())
                    }
                    .panel()
                }
                if let notice = model.notice { NoticeRow(notice: notice) { model.notice = nil } }
            }
            .padding(12)
        }
    }
}

private struct ViewportView: UIViewRepresentable {
    let controller: ViewportController
    func makeUIView(context: Context) -> MTKView { controller.view }
    func updateUIView(_ view: MTKView, context: Context) {}
}

private struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet. ShareLink cannot open it without a tap. On the iPad it
/// must be shown inside a sheet, because on its own it needs an anchor.
private struct ShareSheet: UIViewControllerRepresentable {
    let file: URL
    let close: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.completionWithItemsHandler = { activity, completed, _, _ in
            // Cancelling inside one activity leads back to the share sheet.
            if completed || activity == nil { close() }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct StatusBar: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        HStack(spacing: 14) {
            if model.isChoosingPlane { Text("Select a plane or a flat face") }
            Spacer(minLength: 0)
            switch model.status {
            case .fully?:
                Text("Fully Defined").fontWeight(.semibold)
                Text("Degrees of freedom: \(0)")
            case .under(let freedom)?:
                Text("Under Defined").fontWeight(.semibold).foregroundStyle(Color.brand)
                Text("Degrees of freedom: \(freedom)")
            case nil: EmptyView()
            }
            Text("Millimetres")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .monospacedDigit()
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(Color.chrome)
    }
}

private struct NoticeRow: View {
    let notice: EditorModel.Notice
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            icon
            Text(verbatim: notice.text)
            if let file = notice.file { ShareLink("Share", item: file) }
            Button("Dismiss", action: dismiss)
        }
        .font(.subheadline)
        .buttonStyle(CommandStyle())
        .panel()
    }

    @ViewBuilder private var icon: some View {
        switch notice.kind {
        case .done:
            Image(systemName: "checkmark.circle").foregroundStyle(Color.green).accessibilityLabel("Done")
        case .hint:
            Image(systemName: "info.circle").foregroundStyle(Color.brand).accessibilityHidden(true)
        case .problem:
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.red).accessibilityLabel("Problem")
        }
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
            .buttonStyle(CommandStyle())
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
