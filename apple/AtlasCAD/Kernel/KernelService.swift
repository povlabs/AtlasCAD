import Foundation
import os

/// Runs exact geometry work on the kernel thread. Holds no document: every call
/// rebuilds from the value it is given, so a failure cannot leave anything behind.
final class KernelService: Sendable {
    private let stagingRoot: URL
    private let worker = SerialThread(name: "AtlasCAD kernel", stackSize: 8 << 20)
    private let log = Logger(subsystem: "AtlasCAD", category: "kernel")

    /// Staging must be on the same volume as the exports, so that publishing is
    /// a rename.
    init(stagingRoot: URL = FileManager.default.temporaryDirectory) {
        self.stagingRoot = stagingRoot
    }

    /// Nil for a document without features.
    func build(_ document: PartDocument) async throws -> MeshSnapshot? {
        guard !document.features.isEmpty else { return nil }
        return try await run { try KernelModel.build(document).snapshot() }
    }

    func sketchFrame(of id: UInt32, in document: PartDocument) async throws -> PlaneFrame {
        try await run { try KernelModel.sketchFrame(of: id, in: document) }
    }

    /// Exports the exact solid, reads the staged file back, then atomically
    /// replaces `target`. A failure leaves an existing file as it was.
    func exportSTEP(_ document: PartDocument, to target: URL) async throws {
        try await run { [stagingRoot] in
            let model = try KernelModel.build(document)
            let files = FileManager.default
            let folder = stagingRoot.appendingPathComponent(
                "AtlasCAD-export-\(UUID().uuidString)", isDirectory: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? files.removeItem(at: folder) }

            // The core reads the file back and compares it with the solid.
            let staged = folder.appendingPathComponent("part.step", isDirectory: false)
            try model.exportSTEP(to: staged)

            let file = try FileHandle(forUpdating: staged)
            defer { try? file.close() }
            try file.synchronize()

            // rename(2) either replaces the old file completely or leaves it.
            guard rename(staged.path, target.path) == 0 else {
                let code = errno
                throw KernelError(kind: .publish, diagnostic: String(cString: strerror(code)))
            }
        }
    }

    private func run<Value: Sendable>(
        _ work: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        do {
            return try await withCheckedThrowingContinuation { continuation in
                worker.perform { continuation.resume(with: Result { try work() }) }
            }
        } catch {
            let detail = (error as? KernelError)?.diagnostic ?? error.localizedDescription
            log.error("kernel operation failed: \(detail, privacy: .public)")
            throw error
        }
    }
}
