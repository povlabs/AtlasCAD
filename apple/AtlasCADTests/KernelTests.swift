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
        KernelService(documents: documents, stagingRoot: staging)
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

    func testExportIsReopenedByAFreshService() async throws {
        let first = makeService()
        let launch = try await first.launch()
        XCTAssertFalse(launch.reopened)
        XCTAssertNil(launch.rejectedFile)
        let url = try await first.export()
        XCTAssertEqual(url, first.savedFile)
        try assertStagingIsEmpty()

        let relaunch = try await makeService().launch()
        XCTAssertTrue(relaunch.reopened)
        XCTAssertEqual(relaunch.mesh.volume, exactVolume, accuracy: 1e-6 * exactVolume)

        // Replacing an existing good file also works.
        _ = try await first.export()
        _ = try await first.reopen()
        try assertStagingIsEmpty()
    }

    func testExportBeforeLaunchFails() async throws {
        let service = makeService()
        await assertThrows(.invalidArgument) { try await service.export() }
        XCTAssertFalse(service.fileExists())
    }

    func testBlockedExportKeepsPreviousFileAndModel() async throws {
        let service = makeService()
        _ = try await service.launch()
        _ = try await service.export()
        let before = try Data(contentsOf: service.savedFile)

        try setWritable(false)
        await assertThrows(.publish) { try await service.export() }
        try setWritable(true)

        XCTAssertEqual(try Data(contentsOf: service.savedFile), before)
        try assertStagingIsEmpty()
        _ = try await service.export()
    }

    func testDamagedSavedFileIsKeptAndTheBlockIsBuilt() async throws {
        let service = makeService()
        let damaged = Data("ISO-10303-21; damaged".utf8)
        try damaged.write(to: service.savedFile)

        let launch = try await service.launch()
        XCTAssertFalse(launch.reopened)
        XCTAssertNotNil(launch.rejectedFile)
        XCTAssertEqual(try Data(contentsOf: service.savedFile), damaged)

        // A failed reopen leaves the current model usable.
        await assertThrows(.stepRead, .geometry) { try await service.reopen() }
        XCTAssertEqual(try Data(contentsOf: service.savedFile), damaged)
        _ = try await service.export()
        let mesh = try await service.reopen()
        XCTAssertEqual(mesh.volume, exactVolume, accuracy: 1e-6 * exactVolume)
    }

    @MainActor
    func testFailedReopenKeepsDisplayedMesh() async throws {
        let service = makeService()
        let app = AppModel(kernel: service)
        await app.launch()
        let revision = try XCTUnwrap(app.mesh).revision
        try Data("damaged".utf8).write(to: service.savedFile)

        await app.reopen()
        XCTAssertEqual(app.mesh?.revision, revision)
        XCTAssertEqual(app.notice?.isError, true)
        XCTAssertNil(app.activity)

        await app.export()
        XCTAssertEqual(app.savedFile, service.savedFile)
        XCTAssertEqual(app.notice?.isError, false)
    }
}
