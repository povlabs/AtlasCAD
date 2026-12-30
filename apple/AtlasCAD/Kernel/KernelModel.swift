import AtlasCADCore
import Foundation

/// A failure reported by the geometry core. `diagnostic` is for logs; the
/// localized description is for people.
struct KernelError: LocalizedError, Equatable {
    enum Kind: Equatable {
        case invalidArgument, bufferTooSmall, pathExists, stepWrite, stepRead
        case geometry, outOfMemory, internalFailure
        case incompatibleLibrary, invalidMesh, publish
    }

    let kind: Kind
    let diagnostic: String

    var errorDescription: String? {
        switch kind {
        case .stepRead: return "The STEP file could not be read. It may be missing or damaged."
        case .geometry: return "The solid did not pass the exact geometry checks."
        case .stepWrite: return "The STEP file could not be written and verified."
        case .pathExists: return "The export was stopped because the staging file already exists."
        case .publish: return "The verified STEP file could not be moved into place."
        case .outOfMemory: return "There is not enough memory to finish."
        case .invalidMesh: return "The display mesh is not usable."
        case .incompatibleLibrary: return "The geometry core does not match this app."
        case .invalidArgument, .bufferTooSmall, .internalFailure:
            return "The geometry core reported an unexpected failure."
        }
    }
}

/// Sole owner of one immutable `atlas_model`. Not thread-safe and deliberately
/// not Sendable: `KernelService` confines it to the kernel thread. No pointer
/// into Swift or C storage outlives a call.
final class KernelModel {
    private let handle: OpaquePointer

    private init(handle: OpaquePointer) {
        self.handle = handle
    }

    deinit {
        atlas_model_destroy(handle)
    }

    static func drilledBox() throws -> KernelModel {
        try make { atlas_model_create_drilled_box($0, $1, $2) }
    }

    static func openSTEP(at url: URL) throws -> KernelModel {
        try url.withUnsafeFileSystemRepresentation { path in
            try make { atlas_model_open_step(path, $0, $1, $2) }
        }
    }

    /// Writes and verifies a new file. Fails if `url` already exists.
    func exportSTEP(to url: URL) throws {
        try url.withUnsafeFileSystemRepresentation { path in
            try Self.check { atlas_model_export_step(handle, path, $0, $1) }
        }
    }

    /// Volume measured on the exact solid.
    func volume() throws -> Double {
        try info().volume_mm3
    }

    /// Copies the display mesh into Swift-owned storage and validates it.
    func snapshot() throws -> MeshSnapshot {
        let info = try self.info()
        let vertexCount = Int(info.vertex_count)
        let triangleCount = Int(info.triangle_count)
        let positions = try copy(3 * vertexCount, 0.0) { atlas_model_copy_positions($0, $1, $2) }
        let normals = try copy(3 * vertexCount, Float(0)) { atlas_model_copy_normals($0, $1, $2) }
        let indices = try copy(3 * triangleCount, UInt32(0)) { atlas_model_copy_indices($0, $1, $2) }
        let faceIDs = try copy(triangleCount, UInt32(0)) { atlas_model_copy_face_ids($0, $1, $2) }

        return try MeshSnapshot(
            revision: info.revision,
            volume: info.volume_mm3,
            faceCount: Int(info.face_count),
            positions: (0..<vertexCount).map {
                SIMD3(positions[3 * $0], positions[3 * $0 + 1], positions[3 * $0 + 2])
            },
            normals: (0..<vertexCount).map {
                SIMD3(normals[3 * $0], normals[3 * $0 + 1], normals[3 * $0 + 2])
            },
            indices: indices,
            faceIDs: faceIDs)
    }

    private func info() throws -> atlas_model_info {
        var info = atlas_model_info()
        try Self.require(atlas_model_get_info(handle, &info), "reading model info")
        return info
    }

    private func copy<Element>(
        _ count: Int,
        _ zero: Element,
        _ body: (OpaquePointer, UnsafeMutablePointer<Element>, UInt64) -> atlas_status
    ) throws -> [Element] {
        guard count > 0 else {
            throw KernelError(kind: .invalidMesh, diagnostic: "the mesh is empty")
        }
        var values = [Element](repeating: zero, count: count)
        let status = values.withUnsafeMutableBufferPointer { buffer in
            body(handle, buffer.baseAddress!, UInt64(buffer.count))
        }
        try Self.require(status, "copying mesh data")
        return values
    }

    private static func make(
        _ body: (UnsafeMutablePointer<OpaquePointer?>, UnsafeMutablePointer<CChar>, UInt64) -> atlas_status
    ) throws -> KernelModel {
        let version = atlas_abi_version()
        guard version == UInt32(ATLAS_ABI_VERSION) else {
            throw KernelError(kind: .incompatibleLibrary, diagnostic: "library ABI \(version)")
        }
        var handle: OpaquePointer?
        try check { message, capacity in body(&handle, message, capacity) }
        guard let handle else {
            throw KernelError(kind: .internalFailure, diagnostic: "success without a model")
        }
        return KernelModel(handle: handle)
    }

    private static func check(
        _ body: (UnsafeMutablePointer<CChar>, UInt64) -> atlas_status
    ) throws {
        var message = [CChar](repeating: 0, count: Int(ATLAS_ERROR_MESSAGE_CAPACITY))
        let (status, text) = message.withUnsafeMutableBufferPointer { buffer -> (atlas_status, String) in
            let start = buffer.baseAddress!
            let status = body(start, UInt64(buffer.count))
            return (status, String(cString: start))
        }
        try require(status, text)
    }

    private static func require(_ status: atlas_status, _ diagnostic: String) throws {
        let kind: KernelError.Kind
        switch status {
        case ATLAS_OK: return
        case ATLAS_ERROR_INVALID_ARGUMENT: kind = .invalidArgument
        case ATLAS_ERROR_BUFFER_TOO_SMALL: kind = .bufferTooSmall
        case ATLAS_ERROR_PATH_EXISTS: kind = .pathExists
        case ATLAS_ERROR_STEP_WRITE: kind = .stepWrite
        case ATLAS_ERROR_STEP_READ: kind = .stepRead
        case ATLAS_ERROR_GEOMETRY: kind = .geometry
        case ATLAS_ERROR_OUT_OF_MEMORY: kind = .outOfMemory
        default: kind = .internalFailure
        }
        throw KernelError(kind: kind, diagnostic: "status \(status): \(diagnostic)")
    }
}
