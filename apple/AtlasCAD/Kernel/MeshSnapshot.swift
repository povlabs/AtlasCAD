import simd

/// Immutable display copy of one model revision. Derived from the exact solid
/// and never used as geometry. Validated so the renderer can trust it.
struct MeshSnapshot: Sendable {
    let revision: UInt64
    /// Exact B-Rep volume in cubic millimetres, not a mesh volume.
    let volume: Double
    let faceCount: Int
    let positions: [SIMD3<Double>]
    let normals: [SIMD3<Float>]
    /// Three per triangle, counter-clockwise seen from outside the material.
    let indices: [UInt32]
    /// One per triangle, valid only for this revision.
    let faceIDs: [UInt32]
    /// One per face, so face ID n is element n - 1. Empty if not provided.
    let faces: [FaceInfo]
    let minimum: SIMD3<Double>
    let maximum: SIMD3<Double>

    var center: SIMD3<Double> { (minimum + maximum) * 0.5 }
    var size: SIMD3<Double> { maximum - minimum }
    var radius: Double { simd_length(size) * 0.5 }

    init(revision: UInt64, volume: Double, faceCount: Int,
         positions: [SIMD3<Double>], normals: [SIMD3<Float>],
         indices: [UInt32], faceIDs: [UInt32], faces: [FaceInfo] = []) throws {
        func require(_ condition: Bool, _ message: String) throws {
            guard condition else { throw KernelError(kind: .invalidMesh, diagnostic: message) }
        }
        try require(revision != 0, "missing revision")
        try require(volume.isFinite && volume > 0, "volume is not positive")
        try require(!positions.isEmpty && !indices.isEmpty, "the mesh is empty")
        try require(normals.count == positions.count, "normal count differs from vertex count")
        try require(indices.count == 3 * faceIDs.count, "face ID count differs from triangle count")
        try require(indices.allSatisfy { Int($0) < positions.count }, "index out of range")
        try require(faceIDs.allSatisfy { $0 >= 1 && Int($0) <= faceCount }, "unknown face ID")
        try require(Set(faceIDs).count == faceCount, "a face has no triangles")
        try require(faces.isEmpty || faces.count == faceCount, "face details are incomplete")

        // One kilometre is far beyond this proof and keeps edge keys in range.
        let limit = 1e6
        try require(positions.allSatisfy { p in
            p.x.isFinite && p.y.isFinite && p.z.isFinite && max(p.max(), -p.min()) <= limit
        }, "position is not finite or too large")
        try require(normals.allSatisfy { n in
            let length = simd_length(n)
            return length.isFinite && abs(length - 1) <= 1e-3
        }, "normal is not a unit vector")

        let minimum = positions.dropFirst().reduce(positions[0]) { simd_min($0, $1) }
        let maximum = positions.dropFirst().reduce(positions[0]) { simd_max($0, $1) }
        try require(simd_length(maximum - minimum) > 0, "the mesh has no extent")

        self.revision = revision
        self.volume = volume
        self.faceCount = faceCount
        self.positions = positions
        self.normals = normals
        self.indices = indices
        self.faceIDs = faceIDs
        self.faces = faces
        self.minimum = minimum
        self.maximum = maximum
    }

    func face(_ id: UInt32) -> FaceInfo? {
        id >= 1 && Int(id) <= faces.count ? faces[Int(id) - 1] : nil
    }

    /// The face nearest to the viewer on a line running towards them.
    func pick(origin: SIMD3<Double>, towardsViewer: SIMD3<Double>) -> UInt32? {
        var best: (height: Double, face: UInt32)?
        for triangle in faceIDs.indices {
            let a = positions[Int(indices[3 * triangle])]
            let u = positions[Int(indices[3 * triangle + 1])] - a
            let v = positions[Int(indices[3 * triangle + 2])] - a
            let normal = simd_cross(u, v)
            let slope = simd_dot(normal, towardsViewer)
            guard slope > 1e-12 * simd_length(normal) else { continue }  // faces away
            let height = simd_dot(normal, a - origin) / slope
            let w = origin + towardsViewer * height - a
            let scale = simd_length_squared(normal)
            let s = simd_dot(simd_cross(w, v), normal) / scale
            let t = simd_dot(simd_cross(u, w), normal) / scale
            guard s >= -1e-9, t >= -1e-9, s + t <= 1 + 1e-9 else { continue }
            if best == nil || height > best!.height { best = (height, faceIDs[triangle]) }
        }
        return best?.face
    }

    struct Edge {
        let start: SIMD3<Double>
        let end: SIMD3<Double>
    }

    /// Segments to outline: where two faces meet, or where the mesh is open.
    /// Vertices are not shared between faces, so segments are matched by
    /// position. Interior edges and a face's own seam touch one face twice and
    /// are left out.
    func featureEdges() -> [Edge] {
        struct Key: Hashable {
            let low: SIMD3<Int64>
            let high: SIMD3<Int64>
        }
        struct Use {
            let edge: Edge
            let face: UInt32
            var count = 1
            var joinsFaces = false
        }
        func quantize(_ p: SIMD3<Double>) -> SIMD3<Int64> {
            SIMD3<Int64>((p * 1e5).rounded(.toNearestOrAwayFromZero))
        }
        func precedes(_ a: SIMD3<Int64>, _ b: SIMD3<Int64>) -> Bool {
            (a.x, a.y, a.z) < (b.x, b.y, b.z)
        }

        var uses: [Key: Use] = [:]
        for triangle in faceIDs.indices {
            let face = faceIDs[triangle]
            for corner in 0..<3 {
                let start = positions[Int(indices[3 * triangle + corner])]
                let end = positions[Int(indices[3 * triangle + (corner + 1) % 3])]
                let a = quantize(start)
                let b = quantize(end)
                let key = precedes(a, b) ? Key(low: a, high: b) : Key(low: b, high: a)
                if var use = uses[key] {
                    use.count += 1
                    use.joinsFaces = use.joinsFaces || use.face != face
                    uses[key] = use
                } else {
                    uses[key] = Use(edge: Edge(start: start, end: end), face: face)
                }
            }
        }
        return uses.values.filter { $0.joinsFaces || $0.count == 1 }.map(\.edge)
    }
}
