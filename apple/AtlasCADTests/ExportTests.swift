import SwiftUI
import XCTest
@testable import AtlasCAD

/// Export STEP, from the editor's command to the file in the share sheet.
@MainActor
final class ExportTests: XCTestCase {
    private var library: PartLibrary!

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        library = PartLibrary(folder: folder)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: library.folder)
    }

    // MARK: Helpers

    private func settle(_ model: EditorModel, _ what: String = "", line: UInt = #line, until done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), "\(what) timed out: \(model.notice?.text ?? "no notice")", line: line)
    }

    private func openPart(_ document: PartDocument, named name: String = "Part") async throws -> EditorModel {
        let url = library.folder.appendingPathComponent(name).appendingPathExtension(PartLibrary.fileExtension)
        try library.save(document, to: url, replacing: nil)
        let model = EditorModel(url: url, library: library)
        await model.open()
        return model
    }

    private func draw(_ model: EditorModel, _ tool: SketchTool, _ a: SIMD2<Double>, _ b: SIMD2<Double>, _ sizes: [Double]) {
        model.edit { $0.tool = tool }
        model.edit { $0.begin(a, reach: 1, grid: 1) }
        model.edit { try $0.end(b, reach: 1, grid: 1) }
        model.edit { s in try s.accept(zip(s.offers, sizes).map { (offer: $0, size: $1) }) }
    }

    private func rectangle(_ x: Double, _ y: Double, _ w: Double, _ h: Double) throws -> Sketch {
        var sketch = Sketch()
        _ = try XCTUnwrap(sketch.addRectangle(from: Snap(position: SIMD2(x, y)), to: Snap(position: SIMD2(x + w, y + h))))
        return try SketchSolver.solve(sketch).sketch
    }

    private func circle(_ x: Double, _ y: Double, _ radius: Double) throws -> Sketch {
        var sketch = Sketch()
        _ = try XCTUnwrap(sketch.addCircle(center: Snap(position: SIMD2(x, y)), radius: radius))
        return try SketchSolver.solve(sketch).sketch
    }

    private func extrude(_ document: inout PartDocument, _ plane: SketchPlane, _ sketch: Sketch, _ distance: Double) {
        let id = document.makeID()
        document.put(PartFeature(id: id, plane: plane, sketch: sketch, distance: distance))
    }

    private func cut(_ document: inout PartDocument, _ plane: SketchPlane, _ sketch: Sketch) {
        let id = document.makeID()
        document.put(PartFeature(id: id, plane: plane, sketch: sketch, operation: .cut, extent: .throughAll))
    }

    /// A 40 x 30 x 20 mm block and the steps added to it.
    private func block(_ add: (inout PartDocument, _ top: SketchPlane, _ front: SketchPlane) throws -> Void = { _, _, _ in })
        throws -> PartDocument {
        var document = PartDocument()
        let id = document.makeID()
        let sketch = try rectangle(0, 0, 40, 30)
        document.put(PartFeature(id: id, plane: .xy, sketch: sketch, distance: 20))
        // The first line of a rectangle is its bottom one.
        try add(&document, .face(FaceName(feature: id, role: .end, entity: 0)),
                .face(FaceName(feature: id, role: .side, entity: sketch.entities[0].id)))
        return document
    }

    private func setFolderWritable(_ writable: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: writable ? 0o755 : 0o555],
                                              ofItemAtPath: library.folder.path)
    }

    // MARK: The file

    func testADrawnBlockWithAHoleReachesTheShareSheet() async throws {
        let model = EditorModel(url: try library.create(named: "Drilled block"), library: library)
        await model.open()
        model.newSketch(on: .xy)
        draw(model, .rectangle, .zero, SIMD2(35, 20), [40, 30])
        model.finishSketch()
        try await settle(model) { model.isIdle }
        model.beginExtrude(.add)
        model.changeDraft { $0.distance = 20 }
        try await settle(model) { model.draft?.isChecked == true }
        model.acceptDraft()
        try await settle(model) { model.isIdle && model.document.features.count == 1 }
        let top = SketchPlane.face(FaceName(feature: model.document.features[0].id, role: .end, entity: 0))
        // Drawn on the top plane, which has the same axes as the face.
        model.newSketch(on: .xy)
        draw(model, .circle, SIMD2(20, 15), SIMD2(24, 15), [10])
        model.finishSketch()
        try await settle(model) { model.isIdle }
        model.beginExtrude(.cut)
        model.changeDraft { $0.plane = top }
        try await settle(model) { model.draft?.isChecked == true }
        model.acceptDraft()
        try await settle(model) { model.isIdle && model.document.features.count == 2 }

        XCTAssertNil(model.sharedFile)
        model.exportSTEP()
        try await settle(model) { model.isIdle }
        let file = try XCTUnwrap(model.sharedFile, model.notice?.text ?? "no notice")
        XCTAssertEqual(file.lastPathComponent, "Drilled block.step")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(model.notice?.kind, .done)
        let exact = 24_000 - 500 * Double.pi
        XCTAssertEqual(try KernelModel.openSTEP(at: file).volume(), exact, accuracy: 1e-6 * exact)
    }

    /// The core tests read these shapes back. Here they go through the command.
    func testEveryShapeIsExported() async throws {
        let shapes: [(name: String, volume: Double, document: PartDocument)] = [
            ("cut through everything", 24_000 - 10 * 15 * 20, try block { document, top, _ in
                try cut(&document, top, rectangle(15, -1, 10, 16))
            }),
            ("touching", 30_000, try block { document, _, _ in
                try extrude(&document, .xy, rectangle(40, 0, 10, 30), 20)
            }),
            ("overlapping", 32_000, try block { document, _, _ in
                try extrude(&document, .xy, rectangle(30, 20, 30, 30), 10)
            }),
            ("sketch on a face", 24_500, try block { document, top, _ in
                try extrude(&document, top, rectangle(5, 5, 10, 10), 5)
            }),
            // The check once refused this correct file. The volume is worked out in tests/part.cpp.
            ("crossing holes", 18_814.40368, try block { document, top, front in
                try cut(&document, top, circle(20, 15, 8))
                try cut(&document, front, circle(20, 10, 5))
            })
        ]
        for shape in shapes {
            let model = try await openPart(shape.document, named: shape.name)
            XCTAssertEqual(try XCTUnwrap(model.mesh, shape.name).volume, shape.volume, accuracy: 1e-6 * shape.volume, shape.name)
            model.exportSTEP()
            try await settle(model, shape.name) { model.isIdle }
            XCTAssertEqual(model.sharedFile?.lastPathComponent, "\(shape.name).step", model.notice?.text ?? "no notice")
            XCTAssertTrue(FileManager.default.fileExists(atPath: model.sharedFile?.path ?? ""), shape.name)
            XCTAssertEqual(model.notice?.isError, false, shape.name)
        }
    }

    func testABlockedExportKeepsTheOlderFile() async throws {
        let model = try await openPart(try block())
        model.exportSTEP()
        try await settle(model) { model.isIdle }
        let file = try XCTUnwrap(model.sharedFile)
        let older = Data("an older file".utf8)
        try older.write(to: file)

        defer { try? setFolderWritable(true) }
        try setFolderWritable(false)
        model.exportSTEP()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.notice?.isError, true)
        XCTAssertEqual(model.notice?.text, KernelError(kind: .publish, diagnostic: "").localizedDescription)
        XCTAssertNil(model.notice?.file)
        XCTAssertNil(model.sharedFile)
        XCTAssertEqual(try Data(contentsOf: file), older)
    }

    // MARK: The reasons

    func testEveryObstacleHasItsOwnReason() async throws {
        let texts = EditorModel.ExportObstacle.allCases.map(\.text)
        XCTAssertFalse(texts.contains(""))
        XCTAssertEqual(Set(texts).count, texts.count)

        let broken = library.folder.appendingPathComponent("Broken.atlascad")
        try Data("{ broken".utf8).write(to: broken)
        let unreadable = EditorModel(url: broken, library: library)
        await unreadable.open()
        XCTAssertEqual(unreadable.exportObstacle, .unreadable)

        let empty = try await openPart(PartDocument(), named: "Empty")
        XCTAssertEqual(empty.exportObstacle, .empty)
        // The open sketch comes first, although the part is empty too.
        empty.newSketch(on: .xy)
        XCTAssertEqual(empty.exportObstacle, .sketchOpen)
        empty.exportSTEP()
        XCTAssertNotNil(empty.session)
        XCTAssertFalse(empty.isBusy)

        let model = try await openPart(try block())
        XCTAssertNil(model.exportObstacle)
        model.editFeature(model.document.features[0].id)
        XCTAssertEqual(model.exportObstacle, .extrudeOpen)
        model.cancelDraft()
        XCTAssertNil(model.exportObstacle)
    }

    /// OK and Cancel are both disabled then, so the menu must not ask for them.
    func testSavingTheExtrudeSettingsCountsAsBusy() async throws {
        let model = try await openPart(try block())
        model.editFeature(model.document.features[0].id)
        model.changeDraft { $0.distance = 25 }
        try await settle(model) { model.draft?.isChecked == true }
        XCTAssertEqual(model.exportObstacle, .extrudeOpen)
        model.acceptDraft()
        XCTAssertNotNil(model.draft)
        XCTAssertEqual(model.exportObstacle, .busy)
        XCTAssertFalse(model.isIdle)
        try await settle(model) { model.exportObstacle == nil }
        XCTAssertEqual(model.document.features[0].distance, 25)
    }

    func testTheEditorIsBusyAsSoonAsAnExportStarts() async throws {
        let model = try await openPart(try block())
        model.notice = .init(text: "old", kind: .problem)
        model.exportSTEP()
        XCTAssertEqual(model.exportObstacle, .busy)
        XCTAssertNil(model.notice)
        XCTAssertNil(model.sharedFile)
        try await settle(model) { model.exportObstacle == nil }
        XCTAssertNotNil(model.sharedFile)
    }

    func testAnImportCountsAsBusy() async throws {
        let file = library.folder.appendingPathComponent("Box.step")
        try KernelModel.drilledBox().exportSTEP(to: file)
        let model = try await openPart(PartDocument())
        model.importSTEP(from: file)
        XCTAssertEqual(model.exportObstacle, .busy)
        try await settle(model) { model.exportObstacle == nil }
        XCTAssertEqual(model.document.features.count, 1)
    }

    // MARK: The share sheet

    private func shareSheet(in controller: UIViewController?) -> UIActivityViewController? {
        guard let controller else { return nil }
        if let found = controller as? UIActivityViewController { return found }
        for child in controller.children {
            if let found = shareSheet(in: child) { return found }
        }
        return shareSheet(in: controller.presentedViewController)
    }

    func testTheShareSheetOpensByItself() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let url = library.folder.appendingPathComponent("Shown.atlascad")
        try library.save(try block(), to: url, replacing: nil)
        let model = EditorModel(url: url, library: library)
        let window = UIWindow(windowScene: scene)
        let root = UIHostingController(rootView: EditorView(model: model, close: {}))
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        try await settle(model) { model.exportObstacle == nil }
        XCTAssertNil(shareSheet(in: root))

        model.exportSTEP()
        try await settle(model, "opening") { self.shareSheet(in: root)?.viewIfLoaded?.window != nil }
        XCTAssertNotNil(model.sharedFile)

        // What UIKit reports when a person closes the sheet.
        try XCTUnwrap(shareSheet(in: root)).completionWithItemsHandler?(nil, false, nil, nil)
        XCTAssertNil(model.sharedFile)
        try await settle(model, "closing") { self.shareSheet(in: root) == nil }
        // The message stays, so that the file can be shared again.
        XCTAssertNotNil(model.notice?.file)
    }
}
