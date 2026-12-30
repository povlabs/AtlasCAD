import MetalKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if let viewport = model.viewport {
                ViewportView(controller: viewport).ignoresSafeArea()
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    if let mesh = model.mesh { SolidSummary(mesh: mesh, source: model.source) }
                    Spacer()
                    if let report = model.report {
                        ReportPanel(report: report, file: model.reportFile, close: { model.dismissReport() })
                    }
                }
                Spacer()
                VStack(spacing: 12) {
                    if let notice = model.notice {
                        NoticeRow(notice: notice, dismiss: { model.dismissNotice() })
                    }
                    if let activity = model.activity {
                        ActivityRow(activity: activity, cancel: { model.cancelMeasurement() })
                    } else {
                        ActionBar(model: model)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(20)
        }
        .task { await model.launch() }
        .onChange(of: scenePhase) { _, phase in
            // Metal must not draw in the background, and a paused run is no baseline.
            if phase != .active { model.cancelMeasurement() }
        }
    }
}

private struct ViewportView: UIViewRepresentable {
    let controller: ViewportController

    func makeUIView(context: Context) -> MTKView { controller.view }
    func updateUIView(_ view: MTKView, context: Context) {}
}

private struct Panel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct SolidSummary: View {
    let mesh: MeshSnapshot
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Drilled block").font(.headline)
            Text(dimensions)
            Text("\(mesh.volume.formatted(.number.precision(.fractionLength(3)))) mm³")
            Text(source).foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .monospacedDigit()
        .modifier(Panel())
        .accessibilityElement(children: .combine)
    }

    private var dimensions: String {
        [mesh.size.x, mesh.size.y, mesh.size.z]
            .map { $0.formatted(.number.precision(.fractionLength(0...2))) }
            .joined(separator: " × ") + " mm"
    }
}

private struct ActionBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            if model.mesh == nil {
                Button("Try again") { Task { await model.launch() } }
            } else {
                Button("Reset view") { model.viewport?.resetCamera() }
                Button("Measure orbit") { model.startMeasurement() }
                    .disabled(model.viewport == nil)
                if let file = model.savedFile {
                    Button("Reopen STEP") { Task { await model.reopen() } }
                    ShareLink("Share STEP", item: file)
                }
                Button("Export STEP") { Task { await model.export() } }
                    .buttonStyle(.borderedProminent)
            }
        }
        .buttonStyle(.bordered)
        .modifier(Panel())
    }
}

private struct ActivityRow: View {
    let activity: AppModel.Activity
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(activity.label)
            if activity == .measuring { Button("Stop", action: cancel) }
        }
        .modifier(Panel())
    }
}

private struct NoticeRow: View {
    let notice: AppModel.Notice
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: notice.isError ? "exclamationmark.triangle" : "checkmark.circle")
                .foregroundStyle(notice.isError ? Color.red : Color.green)
                .accessibilityLabel(notice.isError ? "Problem" : "Done")
            Text(notice.text)
            Button("Dismiss", action: dismiss)
        }
        .font(.subheadline)
        .modifier(Panel())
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
                    Text("")
                    Text("Median").foregroundStyle(.secondary)
                    Text("p95").foregroundStyle(.secondary)
                }
                row("Frame", report.frameTime)
                if let gpu = report.gpuTime { row("GPU", gpu) }
            }
            Text("\(report.presentedFrames) frames in \(report.measuredSeconds, specifier: "%.1f") s")
                .foregroundStyle(.secondary)
            HStack {
                if let file { ShareLink("Share result", item: file) }
                Button("Close", action: close)
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .modifier(Panel())
    }

    private func row(_ title: String, _ summary: FrameSummary) -> some View {
        GridRow {
            Text(title)
            Text("\(summary.medianMilliseconds, specifier: "%.2f") ms")
            Text("\(summary.p95Milliseconds, specifier: "%.2f") ms")
        }
    }
}
