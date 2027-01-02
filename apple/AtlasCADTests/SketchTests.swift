import simd
import XCTest
@testable import AtlasCAD

final class SketchTests: XCTestCase {
    private func session(_ tool: SketchTool) throws -> SketchSession {
        let frame = try XCTUnwrap(KernelModel.basePlane(.xy))
        var session = try SketchSession(feature: nil, plane: .xy, frame: frame, sketch: Sketch())
        session.tool = tool
        return session
    }

    /// Drags one finger, as the viewport reports it.
    private func drag(_ session: inout SketchSession, _ a: SIMD2<Double>, _ b: SIMD2<Double>) throws {
        session.begin(a, reach: 2, grid: 1)
        session.move((a + b) / 2, reach: 2, grid: 1)
        try session.end(b, reach: 2, grid: 1)
    }

    private func line(_ sketch: Sketch, _ id: UInt32) throws -> (SIMD2<Double>, SIMD2<Double>) {
        guard case .line(let a, let b)? = sketch.entity(id)?.shape else { throw XCTSkip("not a line") }
        return (a, b)
    }

    func testDrawingAndDimensioningARectangle() throws {
        var s = try session(.rectangle)
        try drag(&s, SIMD2(0.7, -0.6), SIMD2(33.2, 21.8))  // starts near the origin
        XCTAssertEqual(s.sketch.entities.count, 4)
        XCTAssertEqual(s.offers.map(\.label), [.width, .height])
        XCTAssertEqual(s.solved.freedom, 2)

        try s.accept([(s.offers[0], 40), (s.offers[1], 30)])
        XCTAssertTrue(s.offers.isEmpty)
        XCTAssertTrue(s.isDefined)
        let ids = s.sketch.entities.map(\.id)
        let bottom = try line(s.sketch, ids[0]), right = try line(s.sketch, ids[1])
        XCTAssertLessThan(simd_length(bottom.0), 1e-6)
        XCTAssertLessThan(simd_distance(right.1, SIMD2(40, 30)), 1e-6)

        // A size that is already implied is refused, and a changed one is not.
        s.tool = .select
        s.selection = [.curve(ids[2])]
        XCTAssertThrowsError(try s.perform(.dimension(.distance), size: 40))
        XCTAssertThrowsError(try s.perform(.dimension(.distance), size: 41))
        XCTAssertEqual(try line(s.sketch, ids[1]).1, right.1)
        let width = try XCTUnwrap(s.sketch.constraints.first { $0.kind == .distance })
        try s.setValue(55.5, of: width.id)
        XCTAssertLessThan(simd_distance(try line(s.sketch, ids[1]).1, SIMD2(55.5, 30)), 1e-6)

        s.undo()
        XCTAssertLessThan(simd_distance(try line(s.sketch, ids[1]).1, SIMD2(40, 30)), 1e-6)
        s.redo()
        XCTAssertLessThan(simd_distance(try line(s.sketch, ids[1]).1, SIMD2(55.5, 30)), 1e-6)
    }

    func testLinesSnapTogetherAndLevel() throws {
        var s = try session(.line)
        try drag(&s, SIMD2(10, 10), SIMD2(40, 10.8))
        try drag(&s, SIMD2(40.9, 9.5), SIMD2(39, 35))
        try drag(&s, SIMD2(39.2, 35.4), SIMD2(10.5, 9.6))
        XCTAssertEqual(s.sketch.entities.count, 3)
        XCTAssertEqual(s.sketch.constraints.filter { $0.kind == .coincident }.count, 3)
        XCTAssertEqual(s.sketch.constraints.filter { $0.kind == .horizontal }.count, 1)
        let first = try line(s.sketch, s.sketch.entities[0].id)
        XCTAssertEqual(first.0.y, first.1.y, accuracy: 1e-9)
        // A tap is not a line.
        let before = s.sketch
        try drag(&s, SIMD2(70, 70), SIMD2(70.2, 70.1))
        XCTAssertEqual(s.sketch, before)
    }

    func testDraggingRespectsDimensions() throws {
        var s = try session(.circle)
        try drag(&s, SIMD2(20, 15), SIMD2(25, 15))
        XCTAssertEqual(s.offers.map(\.label), [.diameter])
        try s.accept([(s.offers[0], 12)])
        let id = s.sketch.entities[0].id
        s.tool = .select
        try drag(&s, SIMD2(20, 15), SIMD2(-8, 30))
        guard case .circle(let center, let radius)? = s.sketch.entity(id)?.shape else { return XCTFail() }
        XCTAssertLessThan(simd_distance(center, SIMD2(-8, 30)), 1e-3)
        XCTAssertEqual(radius, 6, accuracy: 1e-6)
        XCTAssertEqual(s.solved.freedom, 2)  // still known after a drag
        s.undo()
        XCTAssertEqual(s.sketch.position(PointRef(entity: id, role: .center)), SIMD2(20, 15))

        // Position from the origin, and deletion with its constraints.
        s.tap(SIMD2(20, 15), reach: 2)
        XCTAssertEqual(s.selection, [PointRef(entity: id, role: .center)])
        try s.perform(.dimension(.distanceX), size: 32)
        XCTAssertEqual(try XCTUnwrap(s.sketch.position(PointRef(entity: id, role: .center))).x, 32, accuracy: 1e-6)
        s.selection = [.curve(id)]
        try s.deleteSelection()
        XCTAssertTrue(s.sketch.entities.isEmpty && s.sketch.constraints.isEmpty)
    }

    /// A 40 mm wide rectangle on the origin with a free height, and its far corner.
    private func openRectangle() throws -> (SketchSession, PointRef) {
        var s = try session(.rectangle)
        try drag(&s, SIMD2(0, 0), SIMD2(40, 30))
        try s.accept([(s.offers[0], 40)])
        s.tool = .select
        let corner = PointRef(entity: s.sketch.entities[1].id, role: .end)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(s.sketch.position(corner)), SIMD2(40, 30)), 1e-6)
        return (s, corner)
    }

    func testADragObjectMatchesSingleSolves() throws {
        let (s, corner) = try openRectangle()
        let drag = try SketchDrag(s.sketch, point: corner)
        var single = s.sketch
        for target: SIMD2<Double> in [SIMD2(41, 33), SIMD2(44, 25), SIMD2(38, 12), SIMD2(40, 50)] {
            single = try SketchSolver.solve(single, drag: (corner, target)).sketch
            let moved = try drag.move(to: target)
            XCTAssertEqual(moved.constraints, single.constraints)
            XCTAssertEqual(moved.entities.map(\.id), single.entities.map(\.id))
            for id in single.entities.map(\.id) {
                let a = try line(moved, id), b = try line(single, id)
                XCTAssertLessThan(simd_distance(a.0, b.0), 1e-6)
                XCTAssertLessThan(simd_distance(a.1, b.1), 1e-6)
            }
            XCTAssertEqual(try XCTUnwrap(moved.position(corner)).y, target.y, accuracy: 1e-3)
        }
        let held = drag.sketch
        XCTAssertThrowsError(try drag.move(to: SIMD2(.nan, 1)))
        XCTAssertEqual(drag.sketch, held)
        XCTAssertThrowsError(try SketchDrag(s.sketch, point: .origin))
    }

    func testTheEditorKnowsWhatIsFree() throws {
        let (rectangle, corner) = try openRectangle()
        // Opened again, as from a document.
        var s = try SketchSession(feature: nil, plane: .xy, frame: rectangle.frame, sketch: rectangle.sketch)
        let ids = s.sketch.entities.map(\.id)  // bottom, right, top, left
        let expected: [UInt32: FreeParts] = [ids[0]: [], ids[1]: .end, ids[2]: [.start, .end], ids[3]: .start]
        XCTAssertEqual(s.solved.free, expected)
        try drag(&s, SIMD2(40, 30), SIMD2(40, 44))
        XCTAssertEqual(try XCTUnwrap(s.sketch.position(corner)).y, 44, accuracy: 1e-3)
        XCTAssertEqual(s.solved.free, expected)

        // A height fixes the rest, and undo loosens it again.
        s.selection = [.curve(ids[1])]
        try s.perform(.dimension(.distance), size: 25)
        XCTAssertTrue(s.isDefined)
        XCTAssertTrue(s.solved.free.values.allSatisfy(\.isEmpty))
        s.undo()
        XCTAssertEqual(s.solved.free, expected)

        var circle = Sketch()
        circle.entities = [SketchEntity(id: 9, shape: .circle(center: SIMD2(3, 4), radius: 5))]
        XCTAssertEqual(try SketchSolver.solve(circle).free, [9: [.center, .radius]])
    }

    func testACancelledDragLeavesNoTrace() throws {
        var (s, corner) = try openRectangle()
        let before = s.sketch, undos = s.undoStack
        s.begin(SIMD2(40, 30), reach: 2, grid: 1)
        s.move(SIMD2(40, 36), reach: 2, grid: 1)
        s.move(SIMD2(40, 45), reach: 2, grid: 1)
        XCTAssertEqual(try XCTUnwrap(s.sketch.position(corner)).y, 45, accuracy: 1e-3)
        s.cancelTouch()
        XCTAssertEqual(s.sketch, before)
        XCTAssertEqual(s.undoStack, undos)
    }

    func testADragFollowsAnUndoMadeMeanwhile() throws {
        var (s, _) = try openRectangle()
        s.begin(SIMD2(40, 30), reach: 2, grid: 1)
        s.move(SIMD2(40, 36), reach: 2, grid: 1)
        s.undo()  // takes back the width
        let earlier = s.sketch.constraints
        s.move(SIMD2(50, 40), reach: 2, grid: 1)
        XCTAssertEqual(s.sketch.constraints, earlier)
    }

    func testNumbersAsPeopleTypeThem() {
        XCTAssertEqual(Measure.parse("12,5"), 12.5)
        XCTAssertEqual(Measure.parse(" 12.5 "), 12.5)
        XCTAssertNil(Measure.parse("abc"))
        XCTAssertNil(Measure.parse(""))
        XCTAssertNil(Measure.parse("inf"))
        XCTAssertEqual(Measure.parse(Measure.field(1234.567891)), 1234.567891)
    }
}

final class DocumentTests: XCTestCase {
    private var library: PartLibrary!

    override func setUpWithError() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        library = PartLibrary(folder: folder)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: library.folder)
    }

    func testDocumentsSurviveSavingExactly() throws {
        let document = try Demo.flange()
        XCTAssertEqual(try PartDocument(decoding: document.encoded()), document)
        let url = try library.create(named: "Parça")
        let empty = try library.load(url).data
        let saved = try library.save(document, to: url, replacing: empty)
        XCTAssertEqual(saved, try Data(contentsOf: url))
        XCTAssertEqual(try library.load(url).document, document)
        // Someone else's version is never replaced.
        XCTAssertThrowsError(try library.save(PartDocument(), to: url, replacing: empty))
        XCTAssertEqual(try library.load(url).document, document)
        XCTAssertEqual(library.items().map(\.name), ["Parça"])
    }

    func testDamagedAndNewerFilesAreRefusedAndKept() throws {
        let url = try library.create(named: "Part")
        let good = try Demo.flange().encoded()
        let newer = Data(String(decoding: good, as: UTF8.self)
            .replacingOccurrences(of: "\"version\" : 4", with: "\"version\" : 5").utf8)
        let reused = Data(String(decoding: good, as: UTF8.self)
            .replacingOccurrences(of: "\"nextID\" : 5", with: "\"nextID\" : 2").utf8)
        let exhausted = Data(String(decoding: good, as: UTF8.self)
            .replacingOccurrences(of: "\"nextID\" : 5", with: "\"nextID\" : 4294967295").utf8)
        XCTAssertNotEqual(newer, good)
        XCTAssertNotEqual(reused, good)
        for (data, expected) in [(newer, PartDocument.ReadError.newerVersion), (reused, .damaged), (exhausted, .damaged),
                                 (good.prefix(good.count / 2), .damaged), (Data(), .damaged)] {
            try data.write(to: url)
            XCTAssertThrowsError(try library.load(url)) { XCTAssertEqual($0 as? PartDocument.ReadError, expected) }
            XCTAssertEqual(try Data(contentsOf: url), Data(data))
        }
    }

    func testUnusedSketchesAreSavedInVersion4() throws {
        var document = try Demo.flange()
        let id = document.makeID()
        let first = PartSketch(id: id, plane: .yz, sketch: document.features[0].sketch)
        document.put(first)
        let second = PartSketch(id: document.makeID(), plane: .xz, sketch: document.features[1].sketch)
        document.put(second)
        document.put(PartSketch(id: id, plane: .yz, sketch: second.sketch))  // replaces the first one
        XCTAssertEqual(document.sketches, [PartSketch(id: id, plane: .yz, sketch: second.sketch), second])
        let data = try document.encoded()
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"version\" : 4"))
        XCTAssertEqual(try PartDocument(decoding: data), document)
    }

    func testDamagedUnusedSketchesAreRefusedAndKept() throws {
        let url = try library.create(named: "Part")
        var document = try Demo.flange()
        document.put(PartSketch(id: document.makeID(), plane: .xy, sketch: document.features[0].sketch))
        let changes: [(inout [String: Any]) throws -> Void] = [
            { root in  // the ID of a feature
                var sketches = try XCTUnwrap(root["sketches"] as? [[String: Any]])
                sketches[0]["id"] = 1
                root["sketches"] = sketches
            },
            { $0["sketches"] = nil },
            { $0["version"] = 3 },  // which had no unused sketches
        ]
        for (index, change) in changes.enumerated() {
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: document.encoded()) as? [String: Any])
            try change(&root)
            let data = try JSONSerialization.data(withJSONObject: root)
            try data.write(to: url)
            XCTAssertThrowsError(try library.load(url), "change \(index)") {
                XCTAssertEqual($0 as? PartDocument.ReadError, .damaged)
            }
            XCTAssertEqual(try Data(contentsOf: url), data)
        }
    }

    /// Whatever can be saved can be opened again.
    func testNothingUnreadableIsEverWritten() throws {
        let url = try library.create(named: "Part")
        let start = try library.load(url).data
        let last = Data(String(decoding: start, as: UTF8.self)
            .replacingOccurrences(of: "\"nextID\" : 1", with: "\"nextID\" : \(UInt32.max / 2)").utf8)
        try last.write(to: url)
        var document = try library.load(url).document
        _ = document.makeID()
        XCTAssertThrowsError(try library.save(document, to: url, replacing: last))
        XCTAssertEqual(try Data(contentsOf: url), last)
        XCTAssertNoThrow(try library.load(url))
    }

    func testNamesNeverCollide() throws {
        let first = try library.create(named: "Part"), second = try library.create(named: "Part")
        XCTAssertNotEqual(first, second)
        XCTAssertThrowsError(try library.rename(second, to: "Part"))
        XCTAssertThrowsError(try library.rename(second, to: "  "))
        let renamed = try library.rename(second, to: "a/b")
        XCTAssertEqual(renamed.deletingPathExtension().lastPathComponent, "a-b")
        XCTAssertEqual(library.items().count, 2)
        try library.delete(renamed)
        XCTAssertEqual(library.items().map(\.name), ["Part"])
    }
}

/// The editor as a person uses it, from an empty part to a changed one.
@MainActor
final class EditorTests: XCTestCase {
    private var library: PartLibrary!

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Editor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        library = PartLibrary(folder: folder)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: library.folder)
    }

    private func settle(_ model: EditorModel, line: UInt = #line, until done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), "timed out: \(model.notice?.text ?? "no notice")", line: line)
    }

    private func draw(_ model: EditorModel, _ tool: SketchTool, _ a: SIMD2<Double>, _ b: SIMD2<Double>, _ sizes: [Double]) {
        model.edit { $0.tool = tool }
        model.edit { $0.begin(a, reach: 1, grid: 1) }
        model.edit { try $0.end(b, reach: 1, grid: 1) }
        model.edit { s in try s.accept(zip(s.offers, sizes).map { (offer: $0, size: $1) }) }
    }

    func testFromEmptyPartToDrilledBlockAndBack() async throws {
        let url = try library.create(named: "Block")
        let model = EditorModel(url: url, library: library)
        await model.open()
        XCTAssertNil(model.mesh)

        model.newSketch(on: .xy)
        draw(model, .rectangle, .zero, SIMD2(35, 20), [40, 30])
        XCTAssertEqual(model.session?.isDefined, true)
        model.finishSketch()
        try await settle(model) { model.isIdle }
        model.beginExtrude(.add)
        model.changeDraft { $0.distance = 20 }
        try await settle(model) { model.draft?.isChecked == true }
        model.acceptDraft()
        try await settle(model) { model.isIdle && model.document.features.count == 1 }
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, 24_000, accuracy: 0.024)

        let block = model.document.features[0].id
        let top = SketchPlane.face(FaceName(feature: block, role: .end, entity: 0))
        // Drawn on the top plane frame, which has the same axes as the face.
        model.newSketch(on: .xy)
        draw(model, .circle, SIMD2(20, 15), SIMD2(24, 15), [10])
        model.finishSketch()
        try await settle(model) { model.isIdle }
        model.beginExtrude(.cut)
        model.changeDraft { $0.plane = top }
        try await settle(model) { model.draft?.isChecked == true }
        model.acceptDraft()
        try await settle(model) { model.isIdle && model.document.features.count == 2 }
        let exact = 24_000 - 500 * Double.pi
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, exact, accuracy: 1e-6 * exact)
        let drilled = model.document
        XCTAssertEqual(try library.load(url).document, drilled)

        // An early change rebuilds the later step.
        model.editFeature(block)
        model.changeDraft { $0.distance = 8 }
        try await settle(model) { model.draft?.isChecked == true }
        model.acceptDraft()
        try await settle(model) { model.isIdle && model.document != drilled }
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, exact * 8 / 20, accuracy: 0.01)
        model.undo()
        try await settle(model) { model.isIdle && model.document == drilled }
        XCTAssertEqual(try library.load(url).document, drilled)
        XCTAssertTrue(model.canRedo)

        // Deleting the block would orphan the hole, so it is refused.
        model.deleteFeature(block)
        try await settle(model) { model.notice?.isError == true && model.isIdle }
        XCTAssertEqual(model.document, drilled)
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, exact, accuracy: 1e-6 * exact)
        XCTAssertEqual(try library.load(url).document, drilled)

        // A fresh editor shows the same part.
        let again = EditorModel(url: url, library: library)
        await again.open()
        XCTAssertEqual(try XCTUnwrap(again.mesh).volume, exact, accuracy: 1e-6 * exact)
    }

    func testAnUnreadableFileCannotBeOverwritten() async throws {
        let url = library.folder.appendingPathComponent("Broken.atlascad")
        let broken = Data("{ \"version\" : 1, broken".utf8)
        try broken.write(to: url)
        let model = EditorModel(url: url, library: library)
        await model.open()
        XCTAssertEqual(model.notice?.isError, true)
        model.newSketch(on: .xy)
        XCTAssertNil(model.session)
        XCTAssertFalse(model.isIdle)
        XCTAssertEqual(try Data(contentsOf: url), broken)
    }

    private func openFlange() async throws -> (model: EditorModel, url: URL, document: PartDocument, volume: Double) {
        let url = library.folder.appendingPathComponent("Flange.atlascad")
        let document = try Demo.flange()
        try library.save(document, to: url, replacing: nil)
        let model = EditorModel(url: url, library: library)
        await model.open()
        return (model, url, document, try XCTUnwrap(model.mesh).volume)
    }

    private func setFolderWritable(_ writable: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: writable ? 0o755 : 0o555],
                                              ofItemAtPath: library.folder.path)
    }

    /// Nothing counts until it is on disk: not the document, the history or the view.
    func testAFailedSaveChangesNothingAndCanBeRetried() async throws {
        let (model, url, document, volume) = try await openFlange()
        let before = try Data(contentsOf: url)
        defer { try? setFolderWritable(true) }

        model.editFeature(document.features[0].id)
        model.changeDraft { $0.distance = 20 }
        try await settle(model) { model.draft?.isChecked == true }
        try setFolderWritable(false)
        model.acceptDraft()
        try await settle(model) { model.notice?.isError == true && !model.isBusy }
        XCTAssertEqual(model.document, document)
        XCTAssertFalse(model.canUndo)
        XCTAssertEqual(model.draft?.feature.distance, 20)  // kept for another try
        XCTAssertEqual(try Data(contentsOf: url), before)

        try setFolderWritable(true)
        model.acceptDraft()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(try library.load(url).document, model.document)
        XCTAssertEqual(model.document.features[0].distance, 20)

        // The same for undo: file and history stay in step.
        let changed = model.document
        try setFolderWritable(false)
        model.undo()
        try await settle(model) { model.notice?.isError == true && model.isIdle }
        XCTAssertEqual(model.document, changed)
        XCTAssertTrue(model.canUndo)
        try setFolderWritable(true)
        model.undo()
        try await settle(model) { model.isIdle && model.document == document }
        XCTAssertEqual(try library.load(url).document, document)
        XCTAssertFalse(model.canUndo)
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume)
    }

    func testAFileChangedElsewhereIsNotReplaced() async throws {
        let (model, url, document, _) = try await openFlange()
        let other = try PartDocument().encoded()
        try other.write(to: url)
        model.editFeature(document.features[0].id)
        model.changeDraft { $0.distance = 20 }
        try await settle(model) { model.draft?.isChecked == true }
        model.acceptDraft()
        try await settle(model) { model.notice?.isError == true && !model.isBusy }
        XCTAssertEqual(try Data(contentsOf: url), other)
        XCTAssertEqual(model.document, document)
    }

    /// Deleting from a changed preview must not leave that preview on screen.
    func testARefusedDeletionShowsTheSavedPart() async throws {
        let (model, url, document, volume) = try await openFlange()
        model.editFeature(document.features[0].id)
        model.changeDraft { $0.distance = 30 }
        try await settle(model) { model.draft?.isChecked == true }
        XCTAssertNotEqual(try XCTUnwrap(model.mesh).volume, volume)
        model.deleteFeature(document.features[0].id)
        try await settle(model) { model.notice?.isError == true && model.isIdle }
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume)
        XCTAssertEqual(model.document, document)
        XCTAssertEqual(try library.load(url).document, document)
    }

    /// Going back into the sketch keeps what the draft already holds.
    func testReopeningTheSketchKeepsTheDraft() async throws {
        let (model, _, document, _) = try await openFlange()
        let bolts = document.features[3]
        model.editFeature(bolts.id)
        model.changeDraft { $0.extent = .oneSide; $0.distance = 5 }
        for size in [6.0, 7.0] {
            model.editSketch(of: bolts.id)
            try await settle(model) { model.session != nil }
            let rule = try XCTUnwrap(model.session?.sketch.constraints.first { $0.kind == .diameter })
            XCTAssertEqual(rule.value, size == 6 ? 8 : 6)
            model.edit { try $0.setValue(size, of: rule.id) }
            model.finishSketch()
            XCTAssertEqual(model.draft?.feature.distance, 5)
            XCTAssertEqual(model.draft?.feature.extent, .oneSide)
        }
        try await settle(model) { model.draft?.isChecked == true }
        // Leaving the sketch without finishing keeps the draft as it was.
        model.editSketch(of: bolts.id)
        try await settle(model) { model.session != nil }
        model.edit { try $0.setValue(3, of: $0.sketch.constraints.first { $0.kind == .diameter }!.id) }
        model.cancelSketch()
        XCTAssertEqual(model.draft?.feature.sketch.constraints.first { $0.kind == .diameter }?.value, 7)
        model.cancelDraft()
        XCTAssertEqual(model.document, document)
        XCTAssertTrue(model.isIdle)
    }

    /// Finishing the sketch of a feature rebuilds and saves the part, without the settings.
    func testFinishingTheSketchOfAFeatureRebuildsThePart() async throws {
        let (model, url, document, volume) = try await openFlange()
        let bore = document.features[2]
        model.editSketch(of: bore.id)
        try await settle(model) { model.session != nil }
        let rule = try XCTUnwrap(model.session?.sketch.constraints.first { $0.kind == .diameter })
        model.edit { try $0.setValue(10, of: rule.id) }
        model.finishSketch()
        try await settle(model) { model.isIdle }
        XCTAssertNil(model.session)
        XCTAssertNil(model.draft)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.tab, .features)
        let larger = volume + Double.pi * (100 - 25) * 30
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, larger, accuracy: 1e-6 * larger)
        let saved = try library.load(url).document
        XCTAssertEqual(saved, model.document)
        XCTAssertEqual(saved.feature(bore.id)?.sketch.constraints.first { $0.id == rule.id }?.value, 10)
        XCTAssertEqual(saved.feature(bore.id)?.extent, bore.extent)
        model.undo()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.document, document)
        XCTAssertFalse(model.canUndo)
    }

    func testASketchThatBreaksItsFeatureStaysOpen() async throws {
        let (model, url, document, volume) = try await openFlange()
        let before = try Data(contentsOf: url)
        model.editSketch(of: document.features[0].id)
        try await settle(model) { model.session != nil }
        let side = try XCTUnwrap(model.session?.sketch.entities.first).id
        model.edit { $0.selection = [.curve(side)] }
        model.edit { try $0.deleteSelection() }
        let open = try XCTUnwrap(model.session?.sketch)
        XCTAssertEqual(open.entities.count, 3)
        model.finishSketch()
        try await settle(model) { model.notice?.isError == true && !model.isCommitting }
        XCTAssertEqual(model.session?.sketch, open)
        XCTAssertNil(model.draft)
        XCTAssertEqual(model.document, document)
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume)
        XCTAssertEqual(try Data(contentsOf: url), before)
        model.cancelSketch()
        XCTAssertTrue(model.isIdle)
        XCTAssertFalse(model.canUndo)
    }

    func testASketchStaysOpenUntilItIsSaved() async throws {
        let url = try library.create(named: "Part")
        let model = EditorModel(url: url, library: library)
        await model.open()
        let before = try Data(contentsOf: url), empty = model.document
        defer { try? setFolderWritable(true) }
        model.newSketch(on: .xy)
        draw(model, .rectangle, .zero, SIMD2(35, 20), [40, 30])
        let drawn = try XCTUnwrap(model.session?.sketch)
        try setFolderWritable(false)
        model.finishSketch()
        try await settle(model) { model.notice?.isError == true && !model.isCommitting }
        XCTAssertEqual(model.session?.sketch, drawn)
        XCTAssertEqual(model.document, empty)
        XCTAssertEqual(try Data(contentsOf: url), before)

        try setFolderWritable(true)
        model.finishSketch()
        try await settle(model) { model.isIdle }
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.document.sketches.map(\.sketch), [drawn])
        XCTAssertEqual(try library.load(url).document, model.document)
    }

    /// The sketch would be left without a plane.
    func testAFaceUnderAnUnusedSketchCannotBeRemoved() async throws {
        let flange = try Demo.flange()
        var document = PartDocument()
        let block = document.makeID(), id = document.makeID()
        document.put(PartFeature(id: block, plane: .xy, sketch: flange.features[0].sketch))
        document.put(PartSketch(id: id, plane: .face(FaceName(feature: block, role: .end, entity: 0)),
                                sketch: flange.features[1].sketch))
        let url = library.folder.appendingPathComponent("Block.atlascad")
        try library.save(document, to: url, replacing: nil)
        let before = try Data(contentsOf: url)
        let model = EditorModel(url: url, library: library)
        await model.open()
        XCTAssertNil(model.notice)
        let volume = try XCTUnwrap(model.mesh).volume
        model.deleteFeature(block)
        try await settle(model) { model.notice?.isError == true && model.isIdle }
        XCTAssertEqual(model.notice?.text.hasPrefix(document.sketchName(id)), true)
        XCTAssertEqual(model.document, document)
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume)
        XCTAssertEqual(model.viewport?.overlay.finished.count, 1)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    /// Many quick changes end with the last one, and cancelling ends them all.
    func testRapidChangesSettleOnTheLast() async throws {
        let (model, _, document, volume) = try await openFlange()
        let boss = document.features[1]
        model.editFeature(boss.id)
        for step in 0..<12 {
            // Every other version is impossible.
            model.changeDraft { $0.reversed = step % 2 == 0; $0.distance = step % 2 == 0 ? 5 : 10 + Double(step) }
        }
        try await settle(model) { model.draft?.isChecked == true && !model.isBusy }
        XCTAssertNil(model.draft?.failure)
        XCTAssertEqual(model.draft?.feature.distance, 21)
        let area = Double.pi * (18 * 18 - 10 * 10)
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume + 3 * area, accuracy: 0.05)
        model.changeDraft { $0.distance = 40 }
        model.cancelDraft()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(model.isIdle)
        XCTAssertNil(model.notice)
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume)

        // Accepting and undoing twice in the same moment count once.
        model.editFeature(boss.id)
        model.changeDraft { $0.distance = 25 }
        try await settle(model) { model.draft?.isChecked == true && !model.isBusy }
        model.acceptDraft()
        model.acceptDraft()
        model.cancelDraft()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.document.feature(boss.id)?.distance, 25)
        model.undo()
        model.undo()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.document, document)
        XCTAssertFalse(model.canUndo)
        XCTAssertTrue(model.canRedo)
    }

    func testABadDraftCannotBeAcceptedAndCancelRestores() async throws {
        let (model, url, document, volume) = try await openFlange()
        model.editFeature(document.features[1].id)
        // The boss would vanish inside the plate.
        model.changeDraft { $0.reversed = true; $0.distance = 5 }
        try await settle(model) { model.draft?.failure != nil }
        model.acceptDraft()
        XCTAssertNotNil(model.draft)
        model.cancelDraft()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume)
        XCTAssertEqual(try library.load(url).document, document)
    }
}
