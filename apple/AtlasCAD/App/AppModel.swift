import Foundation

@MainActor
final class AppModel: ObservableObject {
    enum Activity: Equatable {
        case launching, exporting, reopening, measuring

        var label: String {
            switch self {
            case .launching: return "Preparing the solid"
            case .exporting: return "Exporting and checking STEP"
            case .reopening: return "Reopening and checking STEP"
            case .measuring: return "Measuring a 30 second orbit"
            }
        }
    }

    struct Notice: Equatable {
        let text: String
        let isError: Bool
    }

    @Published private(set) var mesh: MeshSnapshot?
    @Published private(set) var activity: Activity?
    @Published private(set) var notice: Notice?
    @Published private(set) var source = ""
    @Published private(set) var savedFile: URL?
    @Published private(set) var report: FrameReport?
    @Published private(set) var reportFile: URL?

    /// Nil when Metal could not start. The notice then says why.
    let viewport: ViewportController?
    private let kernel: KernelService
    private var measurement: Task<Void, Never>?

    init(kernel: KernelService = KernelService()) {
        self.kernel = kernel
        do {
            viewport = try ViewportController()
        } catch {
            viewport = nil
            notice = Notice(text: error.localizedDescription, isError: true)
        }
    }

    func launch() async {
        guard mesh == nil else { return }
        await perform(.launching) { [self] in
            let result = try await kernel.launch()
            try show(result.mesh, source: result.reopened ? "Reopened from STEP" : "Built on this iPad")
            if let rejected = result.rejectedFile {
                notice = Notice(text: "The saved file was not opened. \(rejected.localizedDescription) "
                    + "It has been kept. Exporting will replace it.", isError: true)
            } else if result.reopened {
                savedFile = kernel.savedFile
            }
        }
    }

    func export() async {
        await perform(.exporting) { [self] in
            savedFile = try await kernel.export()
            notice = Notice(text: "STEP file saved and verified.", isError: false)
        }
    }

    func reopen() async {
        await perform(.reopening) { [self] in
            try show(try await kernel.reopen(), source: "Reopened from STEP")
            notice = Notice(text: "Saved STEP file passed every exact check.", isError: false)
        }
    }

    func startMeasurement() {
        guard activity == nil, let viewport else { return }
        measurement = Task {
            await perform(.measuring) { [self] in
                let result = try await viewport.measureOrbit()
                report = result
                reportFile = nil
                reportFile = try Self.save(result)
            }
        }
    }

    func cancelMeasurement() {
        measurement?.cancel()
    }

    func dismissNotice() {
        notice = nil
    }

    func dismissReport() {
        report = nil
    }

    /// Runs one operation at a time. A failure changes only the notice.
    private func perform(_ next: Activity, _ work: () async throws -> Void) async {
        guard activity == nil else { return }
        activity = next
        if viewport != nil { notice = nil }
        defer { activity = nil }
        do {
            try await work()
        } catch is CancellationError {
            notice = Notice(text: "The measurement was stopped. No result was recorded.", isError: false)
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
        }
    }

    private func show(_ next: MeshSnapshot, source: String) throws {
        try viewport?.show(next)
        mesh = next
        self.source = source
    }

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
