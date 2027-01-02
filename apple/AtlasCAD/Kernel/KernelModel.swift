import AtlasCADCore
import Foundation

/// A failure reported by the geometry core. `diagnostic` is for logs; the
/// localized description is for people.
struct KernelError: LocalizedError, Equatable {
    enum Kind: Equatable {
        case invalidArgument, bufferTooSmall, pathExists, stepWrite, stepRead, stepImport
        case geometry, outOfMemory, internalFailure
        case incompatibleLibrary, invalidMesh, publish
        /// The part has no features.
        case noSolid
    }

    let kind: Kind
    let diagnostic: String
    /// The feature that could not be rebuilt, or the unused sketch whose plane is
    /// gone, if the failure belongs to one.
    var feature: UInt32?

    var errorDescription: String? {
        switch kind {
        case .stepRead: return String(localized: "The STEP file could not be read. It may be missing or damaged.")
        // The core explains modelling failures and refused imports in a fixed set of sentences.
        case .geometry, .stepImport: return Bundle.main.localizedString(forKey: diagnostic, value: diagnostic, table: nil)
        case .stepWrite:
            return String(localized: "The STEP file was not saved, because it could not be written or did not match the part when checked. An earlier STEP file was left as it was.")
        case .pathExists: return String(localized: "The export was stopped because the staging file already exists.")
        case .publish:
            return String(localized: "The STEP file was checked but could not be saved next to the part. An earlier STEP file was left as it was.")
        case .noSolid: return String(localized: "The part has no solid yet.")
        case .outOfMemory: return String(localized: "There is not enough memory to finish.")
        case .invalidMesh: return String(localized: "The display mesh is not usable.")
        case .incompatibleLibrary: return String(localized: "The geometry core does not match this app.")
        case .invalidArgument, .bufferTooSmall, .internalFailure:
            return String(localized: "The geometry core reported an unexpected failure.")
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

    /// Rebuilds the part, which needs at least one feature.
    static func build(_ document: PartDocument) throws -> KernelModel {
        var failed: UInt32 = 0
        return try naming(&failed) { failed in
            try lowering(document.features) { features, entities in
                try make { model, message, capacity in
                    atlas_model_build(features, UInt64(features.count), entities, UInt64(entities.count),
                                      model, failed, message, capacity)
                }
            }
        }
    }

    /// The sketch plane of a feature, on the solid that the features before it make,
    /// or of an unused sketch, on the finished solid.
    static func sketchFrame(of id: UInt32, in document: PartDocument) throws -> PlaneFrame {
        let steps: [PartFeature]
        if let index = document.features.firstIndex(where: { $0.id == id }) {
            steps = Array(document.features[...index])
        } else if let unused = document.unusedSketch(id) {
            // The core places the last entry without building it.
            steps = document.features + [PartFeature(id: id, plane: unused.plane, sketch: unused.sketch)]
        } else {
            throw KernelError(kind: .invalidArgument, diagnostic: "unknown feature or sketch")
        }
        var failed: UInt32 = 0
        var frame = atlas_frame()
        try naming(&failed) { failed in
            try lowering(steps) { features, entities in
                try check { message, capacity in
                    atlas_feature_frame(features, UInt64(features.count), entities, UInt64(entities.count),
                                        &frame, failed, message, capacity)
                }
            }
        }
        return PlaneFrame(frame)
    }

    /// The planes of all unused sketches by sketch ID. Fails if one has lost its face.
    static func unusedSketchFrames(in document: PartDocument) throws -> [UInt32: PlaneFrame] {
        var frames: [UInt32: PlaneFrame] = [:]
        // Each lookup rebuilds the part, so sketches on one plane share it.
        var known: [SketchPlane: PlaneFrame] = [:]
        for unused in document.sketches {
            let frame = try known[unused.plane] ?? sketchFrame(of: unused.id, in: document)
            known[unused.plane] = frame
            frames[unused.id] = frame
        }
        return frames
    }

    private static func naming<Value>(
        _ failed: inout UInt32, _ work: (UnsafeMutablePointer<UInt32>) throws -> Value
    ) throws -> Value {
        do {
            return try withUnsafeMutablePointer(to: &failed) { try work($0) }
        } catch var error as KernelError {
            if failed != 0 { error.feature = failed }
            throw error
        }
    }

    /// The C form of the features, valid only during `work`, because it points into
    /// the data of an import. Only the first feature can be one, and the core
    /// refuses an import without data.
    private static func lowering<Value>(
        _ features: [PartFeature], _ work: ([atlas_feature], [atlas_sketch_entity]) throws -> Value
    ) throws -> Value {
        var (lowered, entities) = lower(features)
        guard let solid = features.first?.imported else { return try work(lowered, entities) }
        return try solid.data.withUnsafeBytes { bytes in
            lowered[0].solid_data = bytes.bindMemory(to: UInt8.self).baseAddress
            lowered[0].solid_size = UInt64(bytes.count)
            return try work(lowered, entities)
        }
    }

    private static func lower(_ features: [PartFeature]) -> ([atlas_feature], [atlas_sketch_entity]) {
        var entities: [atlas_sketch_entity] = []
        let lowered = features.map { feature -> atlas_feature in
            var value = atlas_feature()
            value.id = feature.id
            value.operation = feature.imported == nil ? feature.operation.rawValue : ATLAS_OPERATION_IMPORT
            value.extent = feature.extent.rawValue
            value.reversed = feature.reversed ? 1 : 0
            value.distance = feature.distance
            switch feature.plane {
            case .xy: value.plane = ATLAS_PLANE_XY
            case .xz: value.plane = ATLAS_PLANE_XZ
            case .yz: value.plane = ATLAS_PLANE_YZ
            case .face(let name):
                value.plane = ATLAS_PLANE_FACE
                value.face_feature = name.feature
                value.face_role = name.role.rawValue
                value.face_entity = name.entity
            }
            value.entity_start = UInt32(entities.count)
            value.entity_count = UInt32(feature.sketch.entities.count)
            entities += feature.sketch.entities.map(\.cValue)
            return value
        }
        return (lowered, entities)
    }

    static func basePlane(_ plane: SketchPlane) -> PlaneFrame? {
        let value: Int32
        switch plane {
        case .xy: value = ATLAS_PLANE_XY
        case .xz: value = ATLAS_PLANE_XZ
        case .yz: value = ATLAS_PLANE_YZ
        case .face: return nil
        }
        var frame = atlas_frame()
        return atlas_base_plane(value, &frame) == ATLAS_OK ? PlaneFrame(frame) : nil
    }

    /// Reads the one exact solid of a STEP file, in millimetres. The file is only read.
    static func importSTEP(at url: URL) throws -> ImportedSolid {
        try requireMatchingLibrary()
        var handle: OpaquePointer?
        try url.withUnsafeFileSystemRepresentation { path in
            try check { atlas_solid_import_step(path, &handle, $0, $1) }
        }
        guard let handle else {
            throw KernelError(kind: .internalFailure, diagnostic: "success without a solid")
        }
        defer { atlas_solid_destroy(handle) }
        var size: UInt64 = 0
        try require(atlas_solid_get_size(handle, &size), "reading the solid's size")
        var data = Data(count: Int(size))
        let status = data.withUnsafeMutableBytes { bytes in
            atlas_solid_copy_data(handle, bytes.bindMemory(to: UInt8.self).baseAddress, UInt64(bytes.count))
        }
        try require(status, "copying the solid")
        return ImportedSolid(fileName: url.lastPathComponent, data: data)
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
        let faces = try copy(Int(info.face_count), atlas_face_info()) { atlas_model_copy_faces($0, $1, $2) }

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
            faceIDs: faceIDs,
            faces: faces.map(FaceInfo.init))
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
        try requireMatchingLibrary()
        var handle: OpaquePointer?
        try check { message, capacity in body(&handle, message, capacity) }
        guard let handle else {
            throw KernelError(kind: .internalFailure, diagnostic: "success without a model")
        }
        return KernelModel(handle: handle)
    }

    private static func requireMatchingLibrary() throws {
        let version = atlas_abi_version()
        guard version == UInt32(ATLAS_ABI_VERSION) else {
            throw KernelError(kind: .incompatibleLibrary, diagnostic: "library ABI \(version)")
        }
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
        case ATLAS_ERROR_IMPORT: kind = .stepImport
        case ATLAS_ERROR_OUT_OF_MEMORY: kind = .outOfMemory
        default: kind = .internalFailure
        }
        throw KernelError(kind: kind, diagnostic: diagnostic)
    }
}

/// What the core knows about one face of a model.
struct FaceInfo: Equatable, Sendable {
    let name: FaceName
    /// Set for planar faces, where a sketch can be placed.
    let frame: PlaneFrame?

    init(_ value: atlas_face_info) {
        name = FaceName(feature: value.feature, role: .init(rawValue: value.role) ?? .none, entity: value.entity)
        frame = value.planar != 0 ? PlaneFrame(value.frame) : nil
    }
}

extension PlaneFrame {
    init(_ value: atlas_frame) {
        func vector(_ v: (Double, Double, Double)) -> SIMD3<Double> { SIMD3(v.0, v.1, v.2) }
        self.init(origin: vector(value.origin), x: vector(value.x_axis),
                  y: vector(value.y_axis), normal: vector(value.normal))
    }
}
