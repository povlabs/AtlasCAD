import simd
import XCTest
@testable import AtlasCAD

final class KernelTests: XCTestCase {
    private let exactVolume = 24_000 - 500 * Double.pi
    private var root: URL!
    private var documents: URL!
    private var staging: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AtlasCADTests-\(UUID().uuidString)", isDirectory: true)
        documents = root.appendingPathComponent("Documents", isDirectory: true)
        staging = root.appendingPathComponent("Staging", isDirectory: true)
        for folder in [documents!, staging!] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try? setWritable(true)
        try FileManager.default.removeItem(at: root)
    }

    private func makeService() -> KernelService {
        KernelService(stagingRoot: staging)
    }

    private func setWritable(_ writable: Bool) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: writable ? 0o755 : 0o555], ofItemAtPath: documents.path)
    }

    private func assertStagingIsEmpty(line: UInt = #line) throws {
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path), [], line: line)
    }

    private func assertThrows<T>(_ kinds: KernelError.Kind..., line: UInt = #line,
                                 _ work: () throws -> T) {
        XCTAssertThrowsError(try work(), line: line) { error in
            guard let error = error as? KernelError else {
                return XCTFail("unexpected \(error)", line: line)
            }
            XCTAssertTrue(kinds.contains(error.kind), "got \(error)", line: line)
            XCTAssertFalse(error.diagnostic.isEmpty, line: line)
        }
    }

    private func assertThrows<T>(_ kinds: KernelError.Kind..., line: UInt = #line,
                                 _ work: () async throws -> T) async {
        do {
            _ = try await work()
            XCTFail("expected an error", line: line)
        } catch let error as KernelError {
            XCTAssertTrue(kinds.contains(error.kind), "got \(error)", line: line)
        } catch {
            XCTFail("unexpected \(error)", line: line)
        }
    }

    // MARK: C interface

    func testRoundTripKeepsExactVolumeAndExtents() throws {
        let original = try KernelModel.drilledBox()
        let url = root.appendingPathComponent("Gövde ø10.step")
        try original.exportSTEP(to: url)
        let reopened = try KernelModel.openSTEP(at: url)

        let first = try original.snapshot()
        let second = try reopened.snapshot()
        XCTAssertNotEqual(first.revision, second.revision)
        for mesh in [first, second] {
            XCTAssertEqual(mesh.volume, exactVolume, accuracy: 1e-6 * exactVolume)
            XCTAssertLessThan(simd_length(mesh.minimum), 1e-4)
            XCTAssertLessThan(simd_length(mesh.maximum - SIMD3(40, 30, 20)), 1e-4)
        }
    }

    func testSnapshotOutlivesModel() throws {
        var model: KernelModel? = try KernelModel.drilledBox()
        weak var released = model
        let mesh = try XCTUnwrap(model).snapshot()
        model = nil
        XCTAssertNil(released)
        XCTAssertEqual(mesh.faceCount, 7)
        XCTAssertFalse(mesh.featureEdges().isEmpty)
    }

    func testMissingAndDamagedFilesAreRejected() throws {
        assertThrows(.stepRead) {
            try KernelModel.openSTEP(at: root.appendingPathComponent("missing.step"))
        }
        let good = root.appendingPathComponent("good.step")
        try KernelModel.drilledBox().exportSTEP(to: good)
        let data = try Data(contentsOf: good)
        for (name, contents) in [("empty", Data()), ("text", Data("not STEP".utf8)),
                                 ("truncated", data.prefix(data.count / 2))] {
            let url = root.appendingPathComponent("\(name).step")
            try contents.write(to: url)
            assertThrows(.stepRead, .geometry) { try KernelModel.openSTEP(at: url) }
            XCTAssertEqual(try Data(contentsOf: url), contents)
        }
    }

    func testExportNeverOverwrites() throws {
        let url = root.appendingPathComponent("existing.step")
        let contents = Data("keep me".utf8)
        try contents.write(to: url)
        let model = try KernelModel.drilledBox()
        assertThrows(.pathExists) { try model.exportSTEP(to: url) }
        XCTAssertEqual(try Data(contentsOf: url), contents)
        assertThrows(.stepWrite, .invalidArgument) {
            try model.exportSTEP(to: root.appendingPathComponent("no folder/file.step"))
        }
        XCTAssertEqual(try model.volume(), exactVolume, accuracy: 1e-6 * exactVolume)
    }

    // MARK: Service

    func testBuildAndExportOfADrawnPart() async throws {
        let service = makeService()
        let empty = try await service.build(PartDocument())
        XCTAssertNil(empty)

        let document = try Demo.flange()
        let built = try await service.build(document)
        let mesh = try XCTUnwrap(built)
        // Plate, boss, bore through both, two bolt holes through the plate.
        let boss: Double = 18 * 18 * 18, bore: Double = 10 * 10 * 30, bolts: Double = 2 * 4 * 4 * 12
        let expected: Double = 48_000 + Double.pi * (boss - bore - bolts)
        XCTAssertEqual(mesh.volume, expected, accuracy: 1e-6 * expected)
        XCTAssertEqual(mesh.faces.count, mesh.faceCount)

        let target = documents.appendingPathComponent("Flanş.step")
        try await service.exportSTEP(document, to: target)
        let first = try Data(contentsOf: target)
        XCTAssertGreaterThan(first.count, 1000)
        try await service.exportSTEP(document, to: target)
        try assertStagingIsEmpty()
    }

    func testExportWithoutASolidSaysSoAndKeepsThePreviousFile() async throws {
        let service = makeService()
        var document = PartDocument()
        document.put(PartSketch(id: document.makeID(), plane: .xy, sketch: try Demo.flange().features[0].sketch))
        let nothing = try await service.build(document)
        XCTAssertNil(nothing)
        let target = documents.appendingPathComponent("part.step")
        await assertThrows(.noSolid) { try await service.exportSTEP(document, to: target) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        let before = Data("earlier export".utf8)
        try before.write(to: target)
        await assertThrows(.noSolid) { try await service.exportSTEP(document, to: target) }
        XCTAssertEqual(try Data(contentsOf: target), before)
        try assertStagingIsEmpty()
    }

    func testAnUnusedSketchLiesOnTheFinishedSolid() async throws {
        let service = makeService()
        var document = try Demo.flange()
        let base = document.makeID(), face = document.makeID(), same = document.makeID()
        let sketch = document.features[1].sketch
        let top = SketchPlane.face(FaceName(feature: document.features[1].id, role: .end, entity: 0))
        document.put(PartSketch(id: base, plane: .yz, sketch: sketch))
        document.put(PartSketch(id: face, plane: top, sketch: sketch))
        document.put(PartSketch(id: same, plane: top, sketch: sketch))
        let frames = try await service.unusedSketchFrames(in: document)
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(frames[base], KernelModel.basePlane(.yz))
        XCTAssertEqual(try XCTUnwrap(frames[face]).origin.z, 30, accuracy: 1e-9)
        XCTAssertEqual(frames[same], frames[face])
        let single = try await service.sketchFrame(of: face, in: document)
        XCTAssertEqual(single, frames[face])
    }

    func testBlockedExportKeepsThePreviousFile() async throws {
        let service = makeService()
        let document = try Demo.flange()
        let target = documents.appendingPathComponent("part.step")
        try await service.exportSTEP(document, to: target)
        let before = try Data(contentsOf: target)

        try setWritable(false)
        await assertThrows(.publish) { try await service.exportSTEP(document, to: target) }
        try setWritable(true)
        XCTAssertEqual(try Data(contentsOf: target), before)
        try assertStagingIsEmpty()
    }

    func testAFailingFeatureIsNamed() async throws {
        var document = try Demo.flange()
        document.features[2].plane = .face(FaceName(feature: document.features[0].id, role: .side, entity: 99))
        do {
            _ = try await makeService().build(document)
            XCTFail("expected a failure")
        } catch let error as KernelError {
            XCTAssertEqual(error.kind, .geometry)
            XCTAssertEqual(error.feature, document.features[2].id)
            XCTAssertNotNil(error.errorDescription)
        }
    }
}
