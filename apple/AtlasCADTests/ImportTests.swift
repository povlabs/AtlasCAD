import simd
import XCTest
@testable import AtlasCAD

/// Importing a STEP file, from the picked file to the reopened part.
@MainActor
final class ImportTests: XCTestCase {
    private let drilledVolume = 24_000 - 500 * Double.pi
    private var library: PartLibrary!
    private var staging: URL!

    override func setUp() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Import-\(UUID().uuidString)")
        staging = root.appendingPathComponent("Staging")
        library = PartLibrary(folder: root.appendingPathComponent("Parts"))
        for folder in [staging!, library.folder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: staging.deletingLastPathComponent())
    }

    // MARK: Helpers

    private func settle(_ model: EditorModel, line: UInt = #line, until done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), "timed out: \(model.notice?.text ?? "no notice")", line: line)
    }

    /// The drilled 40 x 30 x 20 mm block. A test may ask for it again: the export
    /// never overwrites, so the file is written once.
    private func stepFile(_ name: String = "Gövde.step") throws -> URL {
        let url = staging.deletingLastPathComponent().appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            try KernelModel.drilledBox().exportSTEP(to: url)
        }
        return url
    }

    private func openPart(_ document: PartDocument = PartDocument()) async throws -> (model: EditorModel, url: URL) {
        let url = library.folder.appendingPathComponent("Part.atlascad")
        try library.save(document, to: url, replacing: nil)
        let model = EditorModel(url: url, library: library, kernel: KernelService(stagingRoot: staging))
        await model.open()
        return (model, url)
    }

    private func openImportedPart() async throws -> (model: EditorModel, url: URL) {
        let (model, url) = try await openPart()
        model.importSTEP(from: try stepFile())
        try await settle(model) { model.isIdle && model.document.features.count == 1 }
        return (model, url)
    }

    private func importedDocument() throws -> PartDocument {
        var document = PartDocument()
        let id = document.makeID()
        document.put(PartFeature(id: id, imported: try KernelModel.importSTEP(at: try stepFile())))
        return document
    }

    /// Draws a circle and extrudes it from a face that looks up, whose sketch axes
    /// are those of the top plane.
    private func extrudeCircle(_ model: EditorModel, on face: FaceName, at center: SIMD2<Double>, diameter: Double,
                               _ settings: @escaping (inout PartFeature) -> Void) async throws {
        let count = model.document.features.count
        model.newSketch(on: .xy)
        model.edit { $0.tool = .circle }
        model.edit { $0.begin(center, reach: 0.5, grid: 1) }
        model.edit { try $0.end(center + SIMD2(2, 0), reach: 0.5, grid: 1) }
        model.edit { s in try s.accept(s.offers.map { (offer: $0, size: diameter) }) }
        model.finishSketch()
        try await settle(model) { model.isIdle }
        model.beginExtrude(.add)
        model.changeDraft { $0.plane = .face(face); settings(&$0) }
        try await settle(model) { model.draft?.isChecked == true }
        model.acceptDraft()
        try await settle(model) { model.isIdle && model.document.features.count == count + 1 }
    }

    private func topFace(_ model: EditorModel) throws -> FaceName {
        try XCTUnwrap(model.mesh?.faces.first { $0.name.role == .imported && ($0.frame?.normal.z ?? 0) > 0.999 }).name
    }

    /// The saved JSON with the stored solid changed.
    private func saved(_ document: PartDocument, _ change: (inout [String: Any]) -> Void) throws -> Data {
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: document.encoded()) as? [String: Any])
        var features = try XCTUnwrap(root["features"] as? [[String: Any]])
        var solid = try XCTUnwrap(features[0]["imported"] as? [String: Any])
        change(&solid)
        features[0]["imported"] = solid
        root["features"] = features
        return try JSONSerialization.data(withJSONObject: root)
    }

    // MARK: Editor

    func testAFileBecomesTheFirstStepOfAnEmptyPart() async throws {
        let (model, url) = try await openPart()
        let file = try stepFile()
        model.importSTEP(from: file)
        try await settle(model) { model.isIdle && model.document.features.count == 1 }
        XCTAssertNil(model.notice)
        let solid = try XCTUnwrap(model.document.features[0].imported)
        XCTAssertEqual(solid.fileName, file.lastPathComponent)
        XCTAssertEqual(solid.data, try KernelModel.importSTEP(at: file).data)
        let mesh = try XCTUnwrap(model.mesh)
        XCTAssertEqual(mesh.volume, drilledVolume, accuracy: 1e-6 * drilledVolume)
        XCTAssertLessThan(simd_distance(mesh.size, SIMD3(40, 30, 20)), 1e-3)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(model.viewport).camera.target, mesh.center), 1e-3)  // fitted
        XCTAssertEqual(try library.load(url).document, model.document)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path), [])
    }

    /// The NX 8.5 file of tests/step-files, which is in inches. Its README works out the size and volume.
    func testAnInchFileFromNXComesInAsMillimetres() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("the sample file is only on the Mac")
        #else
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../tests/step-files/827-9999-905.stp").standardizedFileURL
        let (model, _) = try await openPart()
        model.importSTEP(from: file)
        try await settle(model) { model.isIdle && model.document.features.count == 1 }
        let mesh = try XCTUnwrap(model.mesh)
        XCTAssertEqual(mesh.volume, 272.2753042, accuracy: 1e-6 * 272.2753042)
        // The display mesh has chords, so its round extents are slightly smaller.
        XCTAssertLessThan(simd_distance(mesh.size, SIMD3(5.5626, 5.5626, 25.273)), 0.2)
        #endif
    }

    func testARefusedFileChangesNothing() async throws {
        let (model, url) = try await openImportedPart()
        let imported = model.document
        model.undo()  // leaves something to redo
        try await settle(model) { model.isIdle && model.document.features.isEmpty }
        let empty = model.document
        let before = try Data(contentsOf: url)

        let root = staging.deletingLastPathComponent()
        let good = try Data(contentsOf: try stepFile("good.step"))
        let large = root.appendingPathComponent("large.step")
        try good.write(to: large)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: 32 << 20 + 1)
        try handle.close()
        for (name, data) in [("empty.step", Data()), ("text.step", Data("not STEP".utf8)),
                             ("half.step", Data(good.prefix(good.count / 2)))] {
            try data.write(to: root.appendingPathComponent(name))
        }
        for (name, sentence) in [
            ("empty.step", "The STEP file is empty."),
            ("text.step", "The STEP file is damaged or incomplete."),
            ("half.step", "The STEP file is damaged or incomplete."),
            ("large.step", "The STEP file is larger than the 32 MiB limit."),
            ("missing.step", nil)
        ] as [(String, String?)] {
            model.notice = nil
            model.importSTEP(from: root.appendingPathComponent(name))
            try await settle(model) { model.isIdle && model.notice != nil }
            XCTAssertEqual(model.notice?.isError, true, name)
            if let sentence {
                let shown = KernelError(kind: .stepImport, diagnostic: sentence).localizedDescription
                XCTAssertEqual(model.notice?.text, shown, name)
            }
            XCTAssertEqual(model.document, empty, name)
            XCTAssertNil(model.mesh, name)
            XCTAssertFalse(model.canUndo, name)
            XCTAssertTrue(model.canRedo, name)
            XCTAssertEqual(try Data(contentsOf: url), before, name)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path), [], name)
        }
        model.redo()
        try await settle(model) { model.isIdle && model.document == imported }
    }

    func testOnlyAnEmptyPartTakesAnImport() async throws {
        let document = try Demo.flange()
        let (model, url) = try await openPart(document)
        let before = try Data(contentsOf: url), volume = try XCTUnwrap(model.mesh).volume
        model.importSTEP(from: try stepFile())
        XCTAssertEqual(model.notice?.text, String(localized: "A STEP file can only be imported into an empty part."))
        XCTAssertEqual(model.notice?.isError, true)
        XCTAssertTrue(model.isIdle)
        XCTAssertEqual(model.document, document)
        XCTAssertFalse(model.canUndo)
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testTheCommandNeedsAnIdleEmptyPart() async throws {
        let url = try library.create(named: "New")
        let model = EditorModel(url: url, library: library, kernel: KernelService(stagingRoot: staging))
        XCTAssertFalse(model.canImport)  // not open yet
        await model.open()
        XCTAssertTrue(model.canImport)
        model.newSketch(on: .xy)
        XCTAssertFalse(model.canImport)
        model.cancelSketch()
        XCTAssertTrue(model.canImport)

        // A command that waits for a plane gives way to the import.
        model.beginSketch()
        XCTAssertTrue(model.isChoosingPlane)
        model.importSTEP(from: try stepFile())
        XCTAssertFalse(model.isChoosingPlane)
        XCTAssertFalse(model.canImport)  // busy
        try await settle(model) { model.isIdle && model.document.features.count == 1 }
        XCTAssertFalse(model.canImport)
        model.undo()
        try await settle(model) { model.isIdle && model.document.features.isEmpty }
        XCTAssertTrue(model.canImport)

        // A part with a sketch is not empty.
        model.newSketch(on: .xy)
        model.edit { $0.tool = .circle }
        model.edit { $0.begin(.zero, reach: 0.5, grid: 1) }
        model.edit { try $0.end(SIMD2(2, 0), reach: 0.5, grid: 1) }
        model.finishSketch()
        try await settle(model) { model.isIdle }
        XCTAssertFalse(model.canImport)
        model.importSTEP(from: try stepFile())
        XCTAssertEqual(model.notice?.isError, true)
        XCTAssertTrue(model.isIdle)
    }

    func testASketchOnAnImportedFaceCanStayUnused() async throws {
        let (imported, _) = try await openImportedPart()
        var document = imported.document
        let sketch = try Demo.flange().features[1].sketch
        document.put(PartSketch(id: document.makeID(), plane: .face(try topFace(imported)), sketch: sketch))
        let url = library.folder.appendingPathComponent("With sketch.atlascad")
        try library.save(document, to: url, replacing: nil)
        let model = EditorModel(url: url, library: library, kernel: KernelService(stagingRoot: staging))
        await model.open()
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.document, document)
        let shown = try XCTUnwrap(model.viewport).overlay.finished
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(try XCTUnwrap(shown.first).frame.origin.z, 20, accuracy: 1e-6)
    }

    func testAnImportHasNothingToEdit() async throws {
        let (model, url) = try await openImportedPart()
        let document = model.document, id = document.features[0].id
        model.editFeature(id)
        XCTAssertNil(model.draft)
        model.editSketch(of: id)
        XCTAssertTrue(model.isIdle)
        XCTAssertNil(model.session)
        XCTAssertNil(model.draft)
        XCTAssertEqual(model.document, document)
        XCTAssertEqual(try library.load(url).document, document)

        model.deleteFeature(id)
        try await settle(model) { model.isIdle && model.document.features.isEmpty }
        XCTAssertNil(model.mesh)
    }

    func testAnImportCanBeUndoneAndRedone() async throws {
        let (model, url) = try await openImportedPart()
        let document = model.document
        model.undo()
        try await settle(model) { model.isIdle && model.document.features.isEmpty }
        XCTAssertNil(model.mesh)
        XCTAssertEqual(try library.load(url).document.features, [])
        model.redo()
        try await settle(model) { model.isIdle && model.document == document }
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, drilledVolume, accuracy: 1e-6 * drilledVolume)
        XCTAssertEqual(try library.load(url).document, document)
    }

    func testAPartBuiltOnAnImportReopensExactly() async throws {
        let (model, url) = try await openImportedPart()
        let top = try topFace(model)
        try await extrudeCircle(model, on: top, at: SIMD2(8, 8), diameter: 6) { $0.operation = .add; $0.extent = .oneSide; $0.distance = 5 }
        let withBoss = drilledVolume + 45 * Double.pi
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, withBoss, accuracy: 1e-6 * withBoss)
        try await extrudeCircle(model, on: top, at: SIMD2(32, 22), diameter: 4) { $0.operation = .cut; $0.extent = .throughAll }
        let volume = try XCTUnwrap(model.mesh).volume
        XCTAssertEqual(volume, withBoss - 80 * Double.pi, accuracy: 1e-6 * volume)
        let document = model.document

        let again = EditorModel(url: url, library: library, kernel: KernelService(stagingRoot: staging))
        await again.open()
        XCTAssertNil(again.notice)
        XCTAssertEqual(again.document, document)
        XCTAssertEqual(again.document.features[0].imported?.data, document.features[0].imported?.data)
        XCTAssertEqual(try XCTUnwrap(again.mesh).volume, volume)
        XCTAssertEqual(try topFace(again), top)
    }

    // MARK: File

    func testADamagedStoredSolidIsRefusedAndKept() async throws {
        let document = try importedDocument()
        let solid = try XCTUnwrap(document.features[0].imported)
        XCTAssertEqual(try PartDocument(decoding: try saved(document) { _ in }), document)

        var altered = solid.data
        altered[altered.count / 2] ^= 1
        let changes: [(inout [String: Any]) -> Void] = [
            { $0["data"] = altered.base64EncodedString() },
            { $0["data"] = solid.data.dropLast().base64EncodedString() },
            { $0["data"] = "" },
            { $0["data"] = "not base64" },
            { $0["data"] = nil },
            { $0["sha256"] = String(repeating: "0", count: 64) },
            { $0["sha256"] = nil }
        ]
        for (index, change) in changes.enumerated() {
            let data = try saved(document, change)
            let url = library.folder.appendingPathComponent("Damaged \(index).atlascad")
            try data.write(to: url)
            let model = EditorModel(url: url, library: library)
            await model.open()
            XCTAssertEqual(model.notice?.text, PartDocument.ReadError.damaged.localizedDescription, "change \(index)")
            XCTAssertFalse(model.isLoaded)
            XCTAssertNil(model.mesh)
            XCTAssertEqual(try Data(contentsOf: url), data)
        }
    }

    func testAnImportIsOnlyWrittenAsAPlainFirstStep() throws {
        let good = try importedDocument()
        XCTAssertNoThrow(try good.encoded())
        var second = try Demo.flange()
        let id = second.makeID()
        second.put(PartFeature(id: id, imported: try XCTUnwrap(good.features[0].imported)))
        var sized = good
        sized.features[0].distance = 3
        for document in [second, sized] {
            XCTAssertThrowsError(try document.encoded()) {
                XCTAssertEqual($0 as? PartDocument.ReadError, .damaged)
            }
        }
    }

    func testFileVersions() async throws {
        let document = try Demo.flange()
        func file(_ version: Int, of document: PartDocument) throws -> Data {
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: document.encoded()) as? [String: Any])
            XCTAssertEqual(root["version"] as? Int, 4)
            root["version"] = version
            if version < 4 { root["sketches"] = nil }  // came with version 4
            return try JSONSerialization.data(withJSONObject: root)
        }
        let url = library.folder.appendingPathComponent("Old.atlascad")
        for (version, expected) in [(2, PartDocument.ReadError.unsupportedVersion), (5, .newerVersion), (0, .damaged)] {
            let data = try file(version, of: document)
            try data.write(to: url)
            XCTAssertThrowsError(try library.load(url)) { XCTAssertEqual($0 as? PartDocument.ReadError, expected) }
            XCTAssertEqual(try Data(contentsOf: url), data)
        }
        // Version 1 could not hold an import.
        XCTAssertThrowsError(try PartDocument(decoding: file(1, of: importedDocument())))

        // Version 3 could.
        let imported = try importedDocument()
        XCTAssertEqual(try PartDocument(decoding: file(3, of: imported)), imported)

        // Versions 1 and 3 open, and only a change rewrites them.
        for version in [1, 3] {
            let old = try file(version, of: document)
            try old.write(to: url)
            let model = EditorModel(url: url, library: library)
            await model.open()
            XCTAssertEqual(model.document, document)
            XCTAssertEqual(try Data(contentsOf: url), old)
            model.deleteFeature(document.features[3].id)
            try await settle(model) { model.isIdle && model.document.features.count == 3 }
            XCTAssertTrue(String(decoding: try Data(contentsOf: url), as: UTF8.self).contains("\"version\" : 4"))
            XCTAssertEqual(try library.load(url).document, model.document)
        }
    }
}
