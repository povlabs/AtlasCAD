import simd
import XCTest
@testable import AtlasCAD

final class MeshTests: XCTestCase {
    private let axis = SIMD2(20.0, 15.0)

    func testFixtureMeshIsClosedOutwardAndCloseToExact() throws {
        let mesh = try KernelModel.drilledBox().snapshot()
        XCTAssertEqual(mesh.faceCount, 7)

        var signedVolume = 0.0
        var directed: [String: Int] = [:]
        func key(_ p: SIMD3<Double>) -> String {
            // Adding zero turns -0 into 0.
            [p.x, p.y, p.z].map { "\(($0 * 1e5).rounded() + 0)" }.joined(separator: ",")
        }
        for triangle in mesh.faceIDs.indices {
            let ids = (0..<3).map { Int(mesh.indices[3 * triangle + $0]) }
            let p = ids.map { mesh.positions[$0] }
            let area = simd_cross(p[1] - p[0], p[2] - p[0])
            XCTAssertGreaterThan(simd_length(area), 0)
            signedVolume += simd_dot(p[0], simd_cross(p[1], p[2])) / 6
            for id in ids {
                XCTAssertGreaterThan(simd_dot(simd_normalize(area), SIMD3<Double>(mesh.normals[id])), 0.9)
            }
            for corner in 0..<3 {
                directed[key(p[corner]) + ">" + key(p[(corner + 1) % 3]), default: 0] += 1
            }
        }

        // Closed: every directed segment is used once and matched by its reverse.
        for (segment, count) in directed {
            let ends = segment.split(separator: ">")
            XCTAssertEqual(count, 1)
            XCTAssertEqual(directed["\(ends[1])>\(ends[0])"], 1)
        }
        // Chords cut into the hole, so the mesh holds slightly more material.
        XCTAssertGreaterThanOrEqual(signedVolume, mesh.volume - 1e-6 * mesh.volume)
        XCTAssertLessThan(signedVolume - mesh.volume, 2 * .pi * 5 * 20 * 0.051)
    }

    func testFeatureEdgesAreBoxEdgesAndHoleRims() throws {
        let edges = try KernelModel.drilledBox().snapshot().featureEdges()
        var boxLength = 0.0
        var rimLength = 0.0
        for edge in edges {
            let radii = [edge.start, edge.end].map { simd_length(SIMD2($0.x, $0.y) - axis) }
            if radii.allSatisfy({ abs($0 - 5) < 1e-4 }) {
                // Rims are flat. A vertical segment would be the bore's seam.
                XCTAssertEqual(edge.start.z, edge.end.z, accuracy: 1e-5)
                rimLength += simd_length(edge.end - edge.start)
            } else {
                boxLength += simd_length(edge.end - edge.start)
            }
        }
        XCTAssertEqual(boxLength, 4 * (40 + 30 + 20), accuracy: 1e-3)
        XCTAssertEqual(rimLength, 2 * 2 * .pi * 5, accuracy: 0.5)
    }

    private func triangle(revision: UInt64 = 1, volume: Double = 1, faceCount: Int = 1,
                          x: Double = 0, normal: SIMD3<Float> = SIMD3(0, 0, 1),
                          indices: [UInt32] = [0, 1, 2], faceIDs: [UInt32] = [1]) throws -> MeshSnapshot {
        try MeshSnapshot(revision: revision, volume: volume, faceCount: faceCount,
                         positions: [SIMD3(x, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)],
                         normals: [normal, normal, normal], indices: indices, faceIDs: faceIDs)
    }

    func testInvalidBuffersAreRejected() throws {
        XCTAssertEqual(try triangle().featureEdges().count, 3)
        XCTAssertThrowsError(try triangle(revision: 0))
        XCTAssertThrowsError(try triangle(volume: .nan))
        XCTAssertThrowsError(try triangle(faceCount: 2))
        XCTAssertThrowsError(try triangle(x: .infinity))
        XCTAssertThrowsError(try triangle(x: .nan))
        XCTAssertThrowsError(try triangle(x: -1e7))
        XCTAssertThrowsError(try triangle(normal: .zero))
        XCTAssertThrowsError(try triangle(normal: SIMD3(.nan, 0, 1)))
        XCTAssertThrowsError(try triangle(indices: [0, 1, 3]))
        XCTAssertThrowsError(try triangle(indices: [0, 1]))
        XCTAssertThrowsError(try triangle(faceIDs: [0]))
        XCTAssertThrowsError(try triangle(faceIDs: [2]))
    }
}
