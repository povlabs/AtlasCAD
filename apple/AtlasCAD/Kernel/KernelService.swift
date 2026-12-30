import Foundation
import os

/// Owns the current exact model on the kernel thread and hands out copies.
/// A failed operation leaves the current model and the saved file unchanged.
///
/// Unchecked because `model` is confined to `worker` by `run`.
final class KernelService: @unchecked Sendable {
    struct Launch: Sendable {
        let mesh: MeshSnapshot
        let reopened: Bool
        /// Set when a saved file exists but was rejected. The file is kept.
        let rejectedFile: KernelError?
    }

    static let fileName = "AtlasCAD Drilled Block.step"

    let savedFile: URL
    private let stagingRoot: URL
    private let worker = SerialThread(name: "AtlasCAD kernel", stackSize: 8 << 20)
    private var model: KernelModel?
    private let log = Logger(subsystem: "AtlasCAD", category: "kernel")

    /// Both directories must be on one volume so that publishing is a rename.
    init(documents: URL = .documentsDirectory,
         stagingRoot: URL = FileManager.default.temporaryDirectory) {
        savedFile = documents.appendingPathComponent(Self.fileName, isDirectory: false)
        self.stagingRoot = stagingRoot
    }

    /// Reopens the saved STEP file, or builds the block if there is none or it
    /// fails the exact checks.
    func launch() async throws -> Launch {
        try await run { [self] in
            var rejection: KernelError?
            if fileExists() {
                do {
                    return Launch(mesh: try adopt(KernelModel.openSTEP(at: savedFile)),
                                  reopened: true, rejectedFile: nil)
                } catch let error as KernelError {
                    log.error("saved file rejected: \(error.diagnostic, privacy: .public)")
                    rejection = error
                }
            }
            return Launch(mesh: try adopt(KernelModel.drilledBox()),
                          reopened: false, rejectedFile: rejection)
        }
    }

    /// Replaces the current model with the saved file once that has passed.
    func reopen() async throws -> MeshSnapshot {
        try await run { [self] in try adopt(KernelModel.openSTEP(at: savedFile)) }
    }

    /// Exports the exact solid, reads the staged file back, then atomically
    /// replaces the saved file.
    func export() async throws -> URL {
        try await run { [self] in
            guard let model else {
                throw KernelError(kind: .invalidArgument, diagnostic: "no model to export")
            }
            let files = FileManager.default
            let folder = stagingRoot.appendingPathComponent(
                "AtlasCAD-export-\(UUID().uuidString)", isDirectory: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? files.removeItem(at: folder) }

            let staged = folder.appendingPathComponent(Self.fileName, isDirectory: false)
            try model.exportSTEP(to: staged)

            let expected = try model.volume()
            let actual = try KernelModel.openSTEP(at: staged).volume()
            guard abs(actual - expected) <= 1e-6 * expected else {
                throw KernelError(kind: .stepWrite, diagnostic: "volume \(actual), expected \(expected)")
            }

            let file = try FileHandle(forUpdating: staged)
            defer { try? file.close() }
            try file.synchronize()

            // rename(2) either replaces the old file completely or leaves it.
            guard rename(staged.path, savedFile.path) == 0 else {
                let code = errno
                throw KernelError(kind: .publish, diagnostic: String(cString: strerror(code)))
            }
            return savedFile
        }
    }

    func fileExists() -> Bool {
        FileManager.default.fileExists(atPath: savedFile.path)
    }

    /// Kernel thread only. Commits after the mesh has been copied and checked.
    private func adopt(_ candidate: KernelModel) throws -> MeshSnapshot {
        let mesh = try candidate.snapshot()
        model = candidate
        return mesh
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
