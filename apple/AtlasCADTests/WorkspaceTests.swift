import Metal
import MetalKit
import SwiftUI
import XCTest
@testable import AtlasCAD

/// The editor through the commands of the workspace.
@MainActor
final class WorkspaceTests: XCTestCase {
    private var library: PartLibrary!

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Workspace-\(UUID().uuidString)")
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

    private func openEmpty() async throws -> EditorModel {
        let model = EditorModel(url: try library.create(named: "Part"), library: library)
        await model.open()
        return model
    }

    private func openFlange() async throws -> (model: EditorModel, url: URL, document: PartDocument) {
        let url = library.folder.appendingPathComponent("Flange.atlascad")
        let document = try Demo.flange()
        try library.save(document, to: url, replacing: nil)
        let model = EditorModel(url: url, library: library)
        await model.open()
        return (model, url, document)
    }

    private func draw(_ model: EditorModel, _ tool: SketchTool, _ a: SIMD2<Double>, _ b: SIMD2<Double>) {
        model.edit { $0.tool = tool }
        model.edit { $0.begin(a, reach: 1, grid: 1) }
        model.edit { try $0.end(b, reach: 1, grid: 1) }
    }

    private func open(_ document: PartDocument) async throws -> (model: EditorModel, url: URL) {
        let url = library.folder.appendingPathComponent("Part \(UUID().uuidString).atlascad")
        try library.save(document, to: url, replacing: nil)
        return (await reopen(url), url)
    }

    private func reopen(_ url: URL) async -> EditorModel {
        let model = EditorModel(url: url, library: library)
        await model.open()
        XCTAssertNil(model.notice)
        return model
    }

    /// From the origin, with its width as a dimension.
    private func rectangle(_ width: Double, _ height: Double) throws -> Sketch {
        var sketch = Sketch()
        let ids = try XCTUnwrap(sketch.addRectangle(from: Snap(position: .zero, point: .origin),
                                                    to: Snap(position: SIMD2(width, height))))
        _ = sketch.setDimension(.distance, .curve(ids[0]), .curve(ids[0]), to: width)
        return sketch
    }

    /// A 40 x 30 x 20 mm block, if asked for, and one unused sketch for each size.
    private func part(block: Bool = false, sketches sizes: [Double] = []) throws -> PartDocument {
        var document = PartDocument()
        if block {
            let id = document.makeID()
            document.put(PartFeature(id: id, plane: .xy, sketch: try rectangle(40, 30), distance: 20))
        }
        for size in sizes {
            let id = document.makeID()
            document.put(PartSketch(id: id, plane: .xy, sketch: try rectangle(size, size)))
        }
        return document
    }

    private let planes: [TreeItem] = [.part, .plane(.xz), .plane(.xy), .plane(.yz)]

    // MARK: Tabs

    func testSketchesOpenTheSketchTab() async throws {
        let (model, _, document) = try await openFlange()
        model.tab = .evaluate
        model.newSketch(on: .xy)
        XCTAssertEqual(model.tab, .sketch)
        model.cancelSketch()

        model.tab = .evaluate
        model.editSketch(of: document.features[0].id)
        try await settle(model) { model.session != nil }
        XCTAssertEqual(model.tab, .sketch)
        // The person's own choice stays.
        model.tab = .evaluate
        draw(model, .line, SIMD2(100, 100), SIMD2(120, 110))
        XCTAssertEqual(model.tab, .evaluate)
    }

    func testExtrudeSettingsOpenTheFeaturesTab() async throws {
        let (model, _, document) = try await openFlange()
        model.tab = .evaluate
        model.editFeature(document.features[1].id)
        XCTAssertEqual(model.tab, .features)
        model.cancelDraft()

        model.newSketch(on: .xy)
        draw(model, .circle, .zero, SIMD2(5, 0))
        model.tab = .evaluate
        model.finishSketch()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.tab, .features)
        model.tab = .evaluate
        model.beginExtrude(.add)
        XCTAssertNotNil(model.draft)
        XCTAssertEqual(model.tab, .features)
    }

    // MARK: Tree

    func testTreeListsPlanesThenFeaturesWithTheirSketches() throws {
        XCTAssertEqual(PartDocument().tree, [.part, .plane(.xz), .plane(.xy), .plane(.yz)])
        let document = try Demo.flange()
        let ids = document.features.map(\.id)
        XCTAssertEqual(document.tree, [
            .part, .plane(.xz), .plane(.xy), .plane(.yz),
            .feature(ids[0]), .sketch(of: ids[0]), .feature(ids[1]), .sketch(of: ids[1]),
            .feature(ids[2]), .sketch(of: ids[2]), .feature(ids[3]), .sketch(of: ids[3]),
        ])
        // Bosses and cuts count separately, in any language.
        let names = ids.map { document.featureName($0) ?? "" }
        XCTAssertEqual(names.map { String($0.suffix(1)) }, ["1", "2", "1", "2"])
        XCTAssertEqual(Set(names).count, 4)
        XCTAssertEqual(ids.map { String(document.sketchName($0).suffix(1)) }, ["1", "2", "3", "4"])
        XCTAssertEqual(document.sketchName(nil).suffix(1), "5")
    }

    func testAnImportIsOneRowAndDoesNotCountAsASketch() throws {
        var document = PartDocument()
        let solid = document.makeID()
        document.put(PartFeature(id: solid, imported: ImportedSolid(fileName: "part.step", data: Data([1]))))
        XCTAssertEqual(document.sketchName(nil).suffix(1), "1")
        let boss = document.makeID(), cut = document.makeID()
        document.put(PartFeature(id: boss, plane: .xy, sketch: Sketch()))
        document.put(PartFeature(id: cut, plane: .xy, sketch: Sketch(), operation: .cut))
        XCTAssertEqual(document.tree, [
            .part, .plane(.xz), .plane(.xy), .plane(.yz),
            .feature(solid), .feature(boss), .sketch(of: boss), .feature(cut), .sketch(of: cut),
        ])
        let names = [solid, boss, cut].map { document.featureName($0) ?? "" }
        XCTAssertEqual(names.map { String($0.suffix(1)) }, ["1", "1", "1"])
        XCTAssertEqual(Set(names).count, 3)
        XCTAssertEqual([boss, cut].map { String(document.sketchName($0).suffix(1)) }, ["1", "2"])
        XCTAssertEqual(document.sketchName(nil).suffix(1), "3")
    }

    func testUnusedSketchesComeLastAndKeepTheirNumbers() throws {
        var document = try part(block: true, sketches: [10, 20])
        let ids = document.sketches.map(\.id), block = document.features[0].id
        XCTAssertEqual(document.tree, planes + [.feature(block), .sketch(of: block),
                                                .unusedSketch(ids[0]), .unusedSketch(ids[1])])
        XCTAssertEqual(ids.map { String(document.sketchName($0).suffix(1)) }, ["2", "3"])
        let later = try XCTUnwrap(document.unusedSketch(ids[1]))
        document.put(PartFeature(id: later.id, plane: later.plane, sketch: later.sketch))
        XCTAssertNil(document.unusedSketch(ids[1]))
        XCTAssertEqual(document.tree, planes + [.feature(block), .sketch(of: block),
                                                .feature(ids[1]), .sketch(of: ids[1]), .unusedSketch(ids[0])])
        XCTAssertEqual(ids.map { String(document.sketchName($0).suffix(1)) }, ["2", "3"])
        XCTAssertEqual(document.sketchName(nil).suffix(1), "4")
    }

    // MARK: Planes

    func testAPlaneIsSelectedFirstAndSketchedOnSecond() async throws {
        let model = try await openEmpty()
        model.selectPlane(.xz)
        XCTAssertEqual(model.selectedPlane, .xz)
        XCTAssertNil(model.session)
        model.beginSketch()
        XCTAssertEqual(model.session?.plane, .xz)
        XCTAssertEqual(model.session?.sketch.entities.isEmpty, true)
        XCTAssertNil(model.selectedPlane)
        model.cancelSketch()

        // A second tap on the same plane deselects it.
        model.selectPlane(.yz)
        model.selectPlane(.yz)
        XCTAssertNil(model.selectedPlane)
    }

    func testExtrudedCutAsksForAPlaneAndCuts() async throws {
        let (model, _, _) = try await openFlange()
        model.showsTree = false
        model.beginExtrude(.cut)
        XCTAssertTrue(model.isChoosingPlane)
        XCTAssertTrue(model.showsTree)
        XCTAssertNil(model.session)
        model.selectPlane(.xy)
        XCTAssertFalse(model.isChoosingPlane)
        XCTAssertEqual(model.session?.plane, .xy)
        draw(model, .circle, SIMD2(20, 12), SIMD2(23, 12))
        model.finishSketch()
        try await settle(model) { model.draft != nil }
        XCTAssertEqual(model.draft?.feature.operation, .cut)
        XCTAssertEqual(model.draft?.feature.extent, .throughAll)
    }

    func testAWaitingCommandEndsWithCancelOrAnotherCommand() async throws {
        let (model, _, document) = try await openFlange()
        model.beginSketch()
        model.cancelPlaneChoice()
        XCTAssertFalse(model.isChoosingPlane)
        model.selectPlane(.xy)
        XCTAssertNil(model.session)
        model.selectPlane(.xy)

        model.beginExtrude(.cut)
        model.editFeature(document.features[0].id)
        XCTAssertFalse(model.isChoosingPlane)
        model.cancelDraft()

        // The cut is forgotten, so finishing a plain sketch opens no settings.
        model.newSketch(on: .xy)
        draw(model, .circle, .zero, SIMD2(5, 0))
        model.finishSketch()
        try await settle(model) { model.isIdle }
        XCTAssertNil(model.draft)
        XCTAssertEqual(model.document.sketches.count, 1)
    }

    // MARK: Finishing a sketch

    func testFinishingANewSketchSavesSelectsAndShowsIt() async throws {
        let model = try await openEmpty()
        model.beginSketch()
        model.selectPlane(.xz)
        draw(model, .rectangle, .zero, SIMD2(30, 20))
        let drawn = try XCTUnwrap(model.session?.sketch)
        model.showsTree = false
        model.finishSketch()
        try await settle(model) { model.isIdle }
        XCTAssertNil(model.session)
        XCTAssertNil(model.draft)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.tab, .features)
        XCTAssertTrue(model.showsTree)
        let id = try XCTUnwrap(model.document.sketches.first).id
        XCTAssertEqual(model.selectedSketch, id)
        XCTAssertEqual(model.document.tree, planes + [.unusedSketch(id)])

        let frame = try XCTUnwrap(KernelModel.basePlane(.xz))
        let again = await reopen(model.url)
        XCTAssertEqual(again.document, model.document)
        XCTAssertEqual(again.document.tree, planes + [.unusedSketch(id)])
        XCTAssertEqual(again.document.sketches, [PartSketch(id: id, plane: .xz, sketch: drawn)])
        for (editor, isSelected) in [(model, true), (again, false)] {
            let overlay = try XCTUnwrap(editor.viewport).overlay
            XCTAssertNil(overlay.sketch)
            XCTAssertEqual(overlay.finished,
                           [FinishedSketch(id: id, frame: frame, sketch: drawn, isSelected: isSelected)])
            // It reaches the screen.
            overlay.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
            func picture() -> Data {
                UIGraphicsImageRenderer(bounds: overlay.bounds).pngData { _ in overlay.draw(overlay.bounds) }
            }
            let shown = picture()
            overlay.finished = []
            XCTAssertNotEqual(shown, picture())
        }
    }

    func testAnUnusedSketchOnAFaceIsShownThere() async throws {
        let (model, url, document) = try await openFlange()
        let viewport = try XCTUnwrap(model.viewport)
        viewport.view.frame = CGRect(x: 0, y: 0, width: 600, height: 600)
        // The top of the plate, near the corner that faces the viewer.
        let point = try XCTUnwrap(viewport.camera.project(SIMD3(36, -21, 12), viewport: viewport.view.bounds.size))
        viewport.onTap?(point)
        let top = SketchPlane.face(FaceName(feature: document.features[0].id, role: .end, entity: 0))
        XCTAssertEqual(model.selectedPlane, top)
        model.beginSketch()
        draw(model, .circle, SIMD2(30, -15), SIMD2(33, -15))
        model.finishSketch()
        try await settle(model) { model.isIdle }
        let again = await reopen(url)
        for editor in [model, again] {
            let shown = try XCTUnwrap(editor.viewport).overlay.finished
            XCTAssertEqual(shown.count, 1)
            XCTAssertEqual(editor.document.sketches.first?.plane, top)
            XCTAssertEqual(try XCTUnwrap(shown.first).frame.origin.z, 12, accuracy: 1e-9)
        }
    }

    func testFitViewShowsAWholeLargeSketch() async throws {
        let model = try await openEmpty()
        let size = CGSize(width: 500, height: 800)
        try XCTUnwrap(model.viewport).view.frame = CGRect(origin: .zero, size: size)
        model.newSketch(on: .xy)
        draw(model, .rectangle, .zero, SIMD2(300, 200))
        model.finishSketch()
        try await settle(model) { model.isIdle }
        let frame = try XCTUnwrap(KernelModel.basePlane(.xy))
        let again = await reopen(model.url)
        for editor in [model, again] {
            let camera = try XCTUnwrap(editor.viewport).camera
            for corner in [SIMD2(0.0, 0.0), SIMD2(300, 0), SIMD2(300, 200), SIMD2(0, 200)] {
                let point = try XCTUnwrap(camera.project(frame.world(corner), viewport: size))
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(point), "\(corner) at \(point)")
            }
        }
    }

    /// Nothing may change a sketch while it is being saved.
    func testASketchBeingSavedCannotChange() async throws {
        let model = try await openEmpty()
        model.newSketch(on: .xy)
        draw(model, .rectangle, .zero, SIMD2(30, 20))
        let drawn = try XCTUnwrap(model.session?.sketch)
        model.finishSketch()
        XCTAssertEqual(model.exportObstacle, .busy)
        XCTAssertFalse(model.canFinishSketch)
        XCTAssertFalse(model.canUndo)
        model.undo()
        draw(model, .circle, SIMD2(50, 50), SIMD2(55, 50))
        model.cancelSketch()
        model.finishSketch()
        XCTAssertEqual(model.session?.sketch, drawn)
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.document.sketches.map(\.sketch), [drawn])
        model.undo()
        try await settle(model) { model.isIdle && model.document.sketches.isEmpty }
        XCTAssertFalse(model.canUndo)
    }

    // MARK: Using an unused sketch

    func testOneTapExtrudesTheSketchJustFinished() async throws {
        for operation in [PartFeature.Operation.add, .cut] {
            let (model, _) = try await open(try part(block: operation == .cut))
            model.newSketch(on: .xy)
            draw(model, .rectangle, .zero, SIMD2(30, 20))
            model.finishSketch()
            try await settle(model) { model.isIdle }
            let sketch = try XCTUnwrap(model.document.sketches.first)
            model.beginExtrude(operation)
            XCTAssertFalse(model.isChoosingPlane)
            XCTAssertEqual(model.draft?.feature.id, sketch.id)
            XCTAssertEqual(model.draft?.feature.sketch, sketch.sketch)
            XCTAssertEqual(model.draft?.feature.operation, operation)
            XCTAssertEqual(model.draft?.feature.extent, operation == .cut ? .throughAll : .oneSide)
            try await settle(model) { model.draft?.isChecked == true }
            let bossVolume: Double = 30 * 20 * 10
            let cutVolume: Double = (40 * 30 - 30 * 20) * 20
            let volume: Double = operation == .cut ? cutVolume : bossVolume
            XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume, accuracy: 0.01)
            XCTAssertEqual(model.viewport?.overlay.finished, [])  // the settings show it
            model.cancelDraft()
            XCTAssertEqual(model.viewport?.overlay.finished.map(\.id), [sketch.id])
        }
    }

    /// The command comes first, or while the sketch is open. Cancelling keeps the drawing.
    func testACommandLeadsToItsSettingsAndCancellingKeepsTheSketch() async throws {
        for operation in [PartFeature.Operation.add, .cut] {
            for commandFirst in [true, false] {
                let document = try part(block: true)
                let (model, url) = try await open(document)
                if commandFirst {
                    model.beginExtrude(operation)
                    model.selectPlane(.xy)
                } else {
                    model.newSketch(on: .xy)
                }
                draw(model, .circle, SIMD2(20, 15), SIMD2(25, 15))
                let drawn = try XCTUnwrap(model.session?.sketch)
                if commandFirst { model.finishSketch() } else { model.beginExtrude(operation) }
                try await settle(model) { model.draft != nil }
                XCTAssertNil(model.session)
                XCTAssertEqual(model.draft?.feature.operation, operation)
                XCTAssertEqual(model.draft?.feature.sketch, drawn)
                XCTAssertEqual(model.draft?.feature.plane, .xy)

                model.cancelDraft()
                try await settle(model) { model.isIdle }
                XCTAssertEqual(model.document.features, document.features)
                XCTAssertEqual(model.document.sketches.map(\.sketch), [drawn])
                XCTAssertEqual(try library.load(url).document, model.document)
            }
        }
    }

    func testExtrudingASavedSketchLaterTakesOnlyThatOne() async throws {
        let (model, url) = try await open(try part(sketches: [10, 20]))
        let ids = model.document.sketches.map(\.id)
        model.selectSketch(ids[1])
        XCTAssertEqual(model.selectedSketch, ids[1])
        model.beginExtrude(.add)
        try await settle(model) { model.draft?.isChecked == true }
        model.acceptDraft()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, 20 * 20 * 10, accuracy: 0.01)
        let again = await reopen(url)
        for editor in [model, again] {
            XCTAssertEqual(editor.document.tree,
                           planes + [.feature(ids[1]), .sketch(of: ids[1]), .unusedSketch(ids[0])])
            XCTAssertEqual(ids.map { String(editor.document.sketchName($0).suffix(1)) }, ["1", "2"])
        }
    }

    func testAWaitingExtrudeTakesATappedSketch() async throws {
        let (model, _) = try await open(try part(sketches: [10]))
        let id = model.document.sketches[0].id
        // The plain Sketch command still needs a plane.
        model.beginSketch()
        let plain = try XCTUnwrap(model.choice).prompt
        model.selectSketch(id)
        XCTAssertTrue(model.isChoosingPlane)
        XCTAssertNil(model.draft)
        model.cancelPlaneChoice()
        model.selectSketch(id)  // a second tap deselects
        XCTAssertNil(model.selectedSketch)

        model.beginExtrude(.add)
        XCTAssertNotEqual(try XCTUnwrap(model.choice).prompt, plain)
        model.selectSketch(id)
        XCTAssertFalse(model.isChoosingPlane)
        XCTAssertEqual(model.draft?.feature.id, id)
    }

    func testEditingAnUnusedSketchKeepsItTheSameOne() async throws {
        let (model, url) = try await open(try part(sketches: [10, 20]))
        let ids = model.document.sketches.map(\.id)
        model.editSketch(of: ids[0])
        try await settle(model) { model.session != nil }
        XCTAssertEqual(model.session?.feature, ids[0])
        let width = try XCTUnwrap(model.session?.sketch.constraints.first { $0.kind == .distance })
        model.edit { try $0.setValue(50, of: width.id) }
        model.finishSketch()
        try await settle(model) { model.isIdle }
        XCTAssertNil(model.draft)
        XCTAssertEqual(model.selectedSketch, ids[0])
        let saved = try library.load(url).document
        XCTAssertEqual(saved, model.document)
        XCTAssertEqual(saved.sketches.map(\.id), ids)
        XCTAssertEqual(saved.sketches[0].sketch.constraints.first { $0.id == width.id }?.value, 50)
    }

    func testAnUnusedSketchIsDeletedAndRestored() async throws {
        let document = try part(sketches: [10, 20])
        let (model, url) = try await open(document)
        model.deleteSketch(document.sketches[0].id)
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.document.tree, planes + [.unusedSketch(document.sketches[1].id)])
        XCTAssertEqual(try library.load(url).document, model.document)
        model.undo()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.document, document)
        XCTAssertEqual(try library.load(url).document, document)
    }

    func testFinishingIsOneUndoStep() async throws {
        let model = try await openEmpty()
        let empty = model.document
        model.newSketch(on: .xy)
        draw(model, .rectangle, .zero, SIMD2(30, 20))
        draw(model, .circle, SIMD2(10, 10), SIMD2(13, 10))
        model.finishSketch()
        try await settle(model) { model.isIdle }
        let finished = model.document
        model.undo()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.document, empty)
        XCTAssertEqual(model.viewport?.overlay.finished, [])
        XCTAssertNil(model.selectedSketch)
        XCTAssertEqual(try library.load(model.url).document, empty)
        model.redo()
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.document, finished)
        XCTAssertEqual(model.viewport?.overlay.finished.count, 1)
        XCTAssertEqual(try library.load(model.url).document, finished)
    }

    // MARK: A part without a solid

    func testAPartWithOnlySketchesOpensAndGrows() async throws {
        let (model, url) = try await open(try part(sketches: [10]))
        XCTAssertTrue(model.isIdle)
        XCTAssertNil(model.mesh)
        model.newSketch(on: .yz)
        draw(model, .circle, .zero, SIMD2(5, 0))
        model.finishSketch()
        try await settle(model) { model.isIdle }
        XCTAssertNil(model.notice)
        let again = await reopen(url)
        XCTAssertEqual(again.document, model.document)
        XCTAssertEqual(again.document.sketches.map(\.plane), [.xy, .yz])
    }

    func testAPartWithoutASolidSaysSo() async throws {
        let (model, url) = try await open(try part(sketches: [10]))
        let target = url.deletingPathExtension().appendingPathExtension("step")
        let earlier = Data("earlier export".utf8)
        try earlier.write(to: target)
        XCTAssertEqual(model.exportObstacle, .noSolid)
        XCTAssertEqual(model.exportObstacle?.text, String(localized: "The part has no solid yet."))
        XCTAssertEqual(model.noSolidMessage, model.exportObstacle?.text)
        model.exportSTEP()
        XCTAssertTrue(model.isIdle)
        XCTAssertEqual(try Data(contentsOf: target), earlier)

        // An open sketch blocks the export, but is no reason to have nothing to evaluate.
        model.newSketch(on: .xy)
        XCTAssertEqual(model.exportObstacle, .sketchOpen)
        XCTAssertEqual(model.noSolidMessage, EditorModel.ExportObstacle.noSolid.text)
        model.cancelSketch()

        model.selectSketch(model.document.sketches[0].id)
        model.beginExtrude(.add)
        try await settle(model) { model.draft?.isChecked == true }
        model.acceptDraft()
        try await settle(model) { model.isIdle }
        XCTAssertNil(model.noSolidMessage)
        XCTAssertNil(model.exportObstacle)
    }

    // MARK: Extrude commands

    func testExtrudedBossFinishesANewSketch() async throws {
        let model = try await openEmpty()
        XCTAssertFalse(model.canExtrude(.cut))  // nothing to cut
        model.newSketch(on: .xy)
        XCTAssertFalse(model.canExtrude(.add))  // nothing to extrude
        model.beginExtrude(.add)
        model.finishSketch()
        XCTAssertNotNil(model.session)
        draw(model, .rectangle, .zero, SIMD2(30, 20))
        model.beginExtrude(.add)
        try await settle(model) { model.draft != nil }
        XCTAssertNil(model.session)
        XCTAssertEqual(model.draft?.feature.operation, .add)
        XCTAssertEqual(model.draft?.feature.extent, .oneSide)
        XCTAssertFalse(model.canExtrude(.add))
    }

    func testExtrudeCommandsStayOffInAReopenedSketch() async throws {
        let (model, _, document) = try await openFlange()
        model.editSketch(of: document.features[0].id)
        try await settle(model) { model.session != nil }
        XCTAssertFalse(model.canExtrude(.add))
        model.beginExtrude(.cut)
        XCTAssertNotNil(model.session)
        XCTAssertNil(model.draft)
    }

    // MARK: Confirm and cancel

    func testCancellingASketchFromTheTreeReturnsToTheTree() async throws {
        let (model, url, document) = try await openFlange()
        let volume = try XCTUnwrap(model.mesh).volume
        model.editSketch(of: document.features[3].id)
        try await settle(model) { model.session != nil }
        let rule = try XCTUnwrap(model.session?.sketch.constraints.first { $0.kind == .diameter })
        model.edit { try $0.setValue(5, of: rule.id) }
        model.cancelSketch()
        XCTAssertNil(model.session)
        XCTAssertNil(model.draft)
        try await settle(model) { model.isIdle }
        XCTAssertEqual(model.document, document)
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume)
        XCTAssertEqual(try library.load(url).document, document)
    }

    func testOnlyConfirmedSettingsReachTheTree() async throws {
        let model = try await openEmpty()
        model.newSketch(on: .xy)
        draw(model, .rectangle, .zero, SIMD2(30, 20))
        model.finishSketch()
        try await settle(model) { model.isIdle }
        let id = try XCTUnwrap(model.document.sketches.first).id
        for confirms in [false, true] {
            if model.selectedSketch == nil { model.selectSketch(id) }
            model.beginExtrude(.add)
            try await settle(model) { model.draft?.isChecked == true }
            XCTAssertEqual(model.document.tree, planes + [.unusedSketch(id)])
            if confirms { model.acceptDraft() } else { model.cancelDraft() }
            try await settle(model) { model.isIdle }
            XCTAssertEqual(model.document.tree,
                           planes + (confirms ? [.feature(id), .sketch(of: id)] : [.unusedSketch(id)]))
        }
    }

    /// Confirm, Exit Sketch and the extrude commands take the sizes on screen.
    func testFinishingKeepsTypedSizes() async throws {
        let model = try await openEmpty()
        for withCommand in [false, true] {
            func finish(_ model: EditorModel) {
                if withCommand { model.beginExtrude(.add) } else { model.finishSketch() }
            }
            model.newSketch(on: .xy)
            draw(model, .rectangle, .zero, SIMD2(30, 20))
            let offers = try XCTUnwrap(model.session?.offers)
            XCTAssertEqual(offers.count, 2)
            model.edit { $0.typed[offers[0].id] = "40"; $0.typed[offers[1].id] = "3o" }
            finish(model)
            // Text that is no size must be corrected or skipped first.
            XCTAssertNil(model.draft)
            XCTAssertEqual(model.notice?.isError, true)
            XCTAssertEqual(model.session?.typed[offers[0].id], "40")
            model.edit { $0.typed[offers[1].id] = "30" }
            finish(model)
            if !withCommand {
                try await settle(model) { model.isIdle }
                model.beginExtrude(.add)
            }
            try await settle(model) { model.draft?.isChecked == true }
            XCTAssertEqual(try XCTUnwrap(model.mesh).volume, 40 * 30 * 10, accuracy: 0.01)
            model.cancelDraft()
        }
    }

    func testSkippedAndUntouchedSizesAddNoDimension() async throws {
        let model = try await openEmpty()
        for skips in [true, false] {
            model.newSketch(on: .xy)
            draw(model, .rectangle, .zero, SIMD2(30, 20))
            if skips {
                let first = try XCTUnwrap(model.session?.offers.first)
                model.edit { $0.typed[first.id] = "40" }
                model.edit { $0.dismissOffers() }
            }
            model.finishSketch()
            try await settle(model) { model.isIdle }
            let sketch = try XCTUnwrap(model.document.sketches.last).sketch
            XCTAssertFalse(sketch.constraints.contains { $0.kind.hasValue })
        }
        XCTAssertEqual(model.document.sketches.count, 2)
    }

    // MARK: Sketch commands

    /// The text of a dimension must not take the taps meant for its line.
    func testATapOnAShortDimensionedLineSelectsTheLine() async throws {
        let model = try await openEmpty()
        let viewport = try XCTUnwrap(model.viewport)
        viewport.view.frame = CGRect(x: 0, y: 0, width: 600, height: 600)
        let overlay = viewport.overlay
        overlay.frame = viewport.view.bounds
        model.newSketch(on: .xy)
        draw(model, .line, SIMD2(10, 10), SIMD2(15, 10))
        model.edit { try $0.acceptOffers() }
        model.edit { $0.tool = .select }
        let session = try XCTUnwrap(model.session)
        let line = try XCTUnwrap(session.sketch.entities.first).id
        let length = try XCTUnwrap(session.sketch.constraints.first { $0.kind == .distance })
        XCTAssertEqual(length.value, 5, accuracy: 1e-9)
        // Texts can be tapped where they were last drawn.
        _ = UIGraphicsImageRenderer(bounds: overlay.bounds).image { _ in overlay.draw(overlay.bounds) }
        let text = try XCTUnwrap(overlay.labels.first).frame

        let middle = try XCTUnwrap(viewport.camera.project(session.frame.world(SIMD2(12.5, 10)),
                                                           viewport: overlay.bounds.size))
        viewport.onSketchTap?(middle)
        XCTAssertEqual(model.session?.selection, [.curve(line)])
        XCTAssertNil(model.request)

        // The text itself still opens the number editor.
        viewport.onSketchTap?(CGPoint(x: text.midX, y: text.midY))
        guard case .constraint(length.id)? = model.request else { return XCTFail("no number editor") }
    }

    func testSmartDimensionSizesTheSelection() async throws {
        let model = try await openEmpty()
        model.newSketch(on: .xy)
        draw(model, .line, .zero, SIMD2(30, 0))
        // Nothing is selected, so it explains itself and returns to selecting.
        model.smartDimension()
        XCTAssertNil(model.request)
        XCTAssertEqual(model.notice?.kind, .hint)
        XCTAssertEqual(model.session?.tool, .select)

        let line = try XCTUnwrap(model.session?.sketch.entities.first).id
        model.edit { $0.selection = [.curve(line)] }
        model.smartDimension()
        let request = try XCTUnwrap(model.request)
        XCTAssertEqual(try XCTUnwrap(model.currentValue(of: request)), 30, accuracy: 1e-6)
        model.answer(request, with: 42.5)
        let sketch = try XCTUnwrap(model.session?.sketch)
        XCTAssertEqual(try XCTUnwrap(sketch.measure(.distance, .curve(line), .curve(line))), 42.5, accuracy: 1e-6)
    }

    /// Sizes that are typed but not set yet survive the return to selecting.
    func testSmartDimensionKeepsTypedSizes() async throws {
        let model = try await openEmpty()
        model.newSketch(on: .xy)
        draw(model, .rectangle, .zero, SIMD2(30, 20))
        let offers = try XCTUnwrap(model.session?.offers)
        XCTAssertEqual(offers.count, 2)
        model.edit { $0.typed[offers[0].id] = "40"; $0.typed[offers[1].id] = "" }
        model.smartDimension()
        // An empty field must be filled or skipped first, so nothing is lost.
        XCTAssertEqual(model.notice?.kind, .problem)
        XCTAssertEqual(model.session?.tool, .rectangle)
        XCTAssertEqual(model.session?.typed[offers[0].id], "40")

        model.edit { $0.typed[offers[1].id] = "30" }
        model.smartDimension()
        XCTAssertEqual(model.notice?.kind, .hint)
        XCTAssertEqual(model.session?.tool, .select)
        XCTAssertEqual(model.status, .fully)
        model.finishSketch()
        try await settle(model) { model.isIdle }
        model.beginExtrude(.add)
        try await settle(model) { model.draft?.isChecked == true }
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, 40 * 30 * 10, accuracy: 0.01)
    }

    func testStatusFollowsTheSizesOfARectangle() async throws {
        let model = try await openEmpty()
        XCTAssertNil(model.status)
        model.newSketch(on: .xy)
        XCTAssertNil(model.status)
        draw(model, .rectangle, .zero, SIMD2(35, 20))
        XCTAssertEqual(model.status, .under(freedom: 2))
        model.edit { s in try s.accept(zip(s.offers, [40.0, 30.0]).map { (offer: $0, size: $1) }) }
        XCTAssertEqual(model.status, .fully)
    }

    func testRelationsFitTheSelectionAndToolsToggle() async throws {
        let model = try await openEmpty()
        model.newSketch(on: .xy)
        draw(model, .line, .zero, SIMD2(30, 20))
        draw(model, .line, SIMD2(50, 0), SIMD2(70, 30))
        let ids = try XCTUnwrap(model.session?.sketch.entities.map(\.id))
        model.edit { $0.toggle(.line) }
        XCTAssertEqual(model.session?.tool, .select)
        XCTAssertNil(SketchRelation.coincident.action(in: model.session))
        let end = PointRef(entity: ids[0], role: .end)
        model.edit { $0.selection = [end, PointRef(entity: ids[1], role: .start)] }
        XCTAssertEqual(SketchRelation.coincident.action(in: model.session), .relation(.coincident))
        model.edit { $0.selection = [end, .curve(ids[1])] }
        XCTAssertEqual(SketchRelation.coincident.action(in: model.session), .relation(.pointOn))
        XCTAssertNil(SketchRelation.parallel.action(in: model.session))
    }

    // MARK: Layout

    /// Shows the editor at a size and gives the frame of its 3D view.
    private func viewportFrame(_ size: CGSize, change: (EditorModel) -> Void = { _ in }) async throws -> [CGRect] {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let model = EditorModel(url: try library.create(named: "Part"), library: library)
        let view = try XCTUnwrap(model.viewport).view
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: EditorView(model: model, close: {}))
        window.isHidden = false
        defer { window.isHidden = true }

        func settledFrame() async throws -> CGRect {
            try await Task.sleep(for: .milliseconds(400))
            window.layoutIfNeeded()
            XCTAssertTrue(view.window === window)
            return view.convert(view.bounds, to: window)
        }
        try await settle(model) { model.isIdle }
        let before = try await settledFrame()
        change(model)
        return [before, try await settledFrame()]
    }

    func testLandscapeLeavesRoomForThePart() async throws {
        let frame = try await viewportFrame(CGSize(width: 1180, height: 820))[0]
        XCTAssertGreaterThanOrEqual(frame.minX, 286)
        XCTAssertGreaterThanOrEqual(frame.minY, 48 + 44 + 72)
        XCTAssertLessThanOrEqual(frame.maxX, 1180)
        XCTAssertLessThanOrEqual(frame.maxY, 820)
        XCTAssertGreaterThanOrEqual(frame.width, 880)
        XCTAssertGreaterThanOrEqual(frame.height, 540)
    }

    func testPortraitKeepsTheWholeViewOnScreen() async throws {
        let frame = try await viewportFrame(CGSize(width: 820, height: 1180)) { $0.tab = .sketch }[1]
        XCTAssertGreaterThanOrEqual(frame.minX, 286)
        XCTAssertLessThanOrEqual(frame.maxX, 820)
        XCTAssertLessThanOrEqual(frame.maxY, 1180)
        XCTAssertGreaterThanOrEqual(frame.width, 500)
    }

    func testClosingThePanelsGivesTheirSpaceToThePart() async throws {
        let frames = try await viewportFrame(CGSize(width: 1180, height: 820)) {
            $0.showsCommands = false
            $0.showsTree = false
        }
        XCTAssertGreaterThanOrEqual(frames[1].height, frames[0].height + 72)
        XCTAssertGreaterThanOrEqual(frames[1].width, frames[0].width + 286)
    }

    // MARK: Look and words

    func testBackgroundGoesFromGreyToWhiteAndHasADarkVersion() throws {
        let renderer = try MeshRenderer(sampleCount: 1)
        let light = try rows(renderer, .light), dark = try rows(renderer, .dark)
        for (drawn, expected) in [(light.first, [0xd9, 0xdc, 0xe2]), (light.last, [0xfe, 0xfe, 0xfe]),
                                  (dark.first, [0x27, 0x32, 0x3f]), (dark.last, [0x4d, 0x59, 0x67])] {
            for (channel, want) in zip(try XCTUnwrap(drawn), expected) {
                XCTAssertEqual(Double(channel), Double(want), accuracy: 3)
            }
        }
        for (a, b) in zip(light, dark) {
            for (bright, dim) in zip(a, b) { XCTAssertGreaterThan(bright, dim) }
        }
        for (upper, lower) in zip(light, light.dropFirst()) { XCTAssertLessThanOrEqual(upper[0], lower[0]) }
    }

    /// Red, green and blue of every row, from the top.
    private func rows(_ renderer: MeshRenderer, _ background: ViewportBackground) throws -> [[Int]] {
        let side = 64
        func texture(_ format: MTLPixelFormat, _ storage: MTLStorageMode) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: side, height: side, mipmapped: false)
            descriptor.usage = .renderTarget
            descriptor.storageMode = storage
            return try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        }
        let color = try texture(MeshRenderer.colorFormat, .shared)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = try texture(MeshRenderer.depthFormat, .private)
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        let commands = try XCTUnwrap(renderer.queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(commands.makeRenderCommandEncoder(descriptor: pass))
        renderer.drawBackground(background, into: encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertEqual(commands.status, .completed)
        var pixels = [UInt32](repeating: 0, count: side * side)
        color.getBytes(&pixels, bytesPerRow: side * MemoryLayout<UInt32>.stride,
                       from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        return (0..<side).map { row in
            let pixel = pixels[row * side + side / 2]
            return [Int((pixel >> 16) & 0xff), Int((pixel >> 8) & 0xff), Int(pixel & 0xff)]
        }
    }

    func testTurkishCommandNames() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "tr", ofType: "lproj"))
        let turkish = try XCTUnwrap(Bundle(path: path))
        let names = [
            "Features": "Unsurlar", "Sketch": "Çizim", "Evaluate": "Değerlendir",
            "Extruded Boss/Base": "Ekstrüze Yükseklik/Taban", "Extruded Cut": "Ekstrüzyon ile Kesme",
            "Exit Sketch": "Çizimden Çık", "Smart Dimension": "Akıllı Ölçümlendirme",
            "Front Plane": "Ön Düzlem", "Top Plane": "Üst Düzlem", "Right Plane": "Sağ Düzlem",
        ]
        for (key, name) in names {
            XCTAssertEqual(turkish.localizedString(forKey: key, value: nil, table: nil), name)
        }
    }

    // MARK: Files

    func testOpeningAPartFrom01LeavesItsFileAlone() async throws {
        let url = library.folder.appendingPathComponent("Old.atlascad")
        let before = Data(Self.partFrom01.utf8)
        try before.write(to: url)
        let model = await reopen(url)
        XCTAssertEqual(model.document.tree,
                       planes + [.feature(1), .sketch(of: 1), .feature(2), .sketch(of: 2)])
        XCTAssertEqual(model.document.features.map(\.operation), [.add, .cut])
        let volume = 24_000 - 500 * Double.pi
        XCTAssertEqual(try XCTUnwrap(model.mesh).volume, volume, accuracy: 1e-6 * volume)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    /// A 40 x 30 x 20 mm block with a 10 mm hole through its top face, in the format
    /// of version 1. Never make this with today's encoder.
    private static let partFrom01 = """
        {
          "features" : [
            {
              "distance" : 20,
              "extent" : 1,
              "id" : 1,
              "operation" : 1,
              "plane" : {"xy" : {}},
              "reversed" : false,
              "sketch" : {
                "constraints" : [
                  {"a" : {"entity" : 1, "role" : 2}, "b" : {"entity" : 2, "role" : 1}, "id" : 5, "kind" : 1, "value" : 0},
                  {"a" : {"entity" : 1, "role" : 0}, "b" : {"entity" : 1, "role" : 0}, "id" : 6, "kind" : 2, "value" : 0},
                  {"a" : {"entity" : 2, "role" : 2}, "b" : {"entity" : 3, "role" : 1}, "id" : 7, "kind" : 1, "value" : 0},
                  {"a" : {"entity" : 2, "role" : 0}, "b" : {"entity" : 2, "role" : 0}, "id" : 8, "kind" : 3, "value" : 0},
                  {"a" : {"entity" : 3, "role" : 2}, "b" : {"entity" : 4, "role" : 1}, "id" : 9, "kind" : 1, "value" : 0},
                  {"a" : {"entity" : 3, "role" : 0}, "b" : {"entity" : 3, "role" : 0}, "id" : 10, "kind" : 2, "value" : 0},
                  {"a" : {"entity" : 4, "role" : 2}, "b" : {"entity" : 1, "role" : 1}, "id" : 11, "kind" : 1, "value" : 0},
                  {"a" : {"entity" : 4, "role" : 0}, "b" : {"entity" : 4, "role" : 0}, "id" : 12, "kind" : 3, "value" : 0},
                  {"a" : {"entity" : 1, "role" : 1}, "b" : {"entity" : 0, "role" : 0}, "id" : 13, "kind" : 1, "value" : 0},
                  {"a" : {"entity" : 1, "role" : 0}, "b" : {"entity" : 1, "role" : 0}, "id" : 14, "kind" : 9, "value" : 40},
                  {"a" : {"entity" : 2, "role" : 0}, "b" : {"entity" : 2, "role" : 0}, "id" : 15, "kind" : 9, "value" : 30}
                ],
                "entities" : [
                  {"id" : 1, "isConstruction" : false, "shape" : {"line" : {"end" : [40, 0], "start" : [0, 0]}}},
                  {"id" : 2, "isConstruction" : false, "shape" : {"line" : {"end" : [40, 30], "start" : [40, 0]}}},
                  {"id" : 3, "isConstruction" : false, "shape" : {"line" : {"end" : [0, 30], "start" : [40, 30]}}},
                  {"id" : 4, "isConstruction" : false, "shape" : {"line" : {"end" : [0, 0], "start" : [0, 30]}}}
                ],
                "nextID" : 16
              }
            },
            {
              "distance" : 10,
              "extent" : 3,
              "id" : 2,
              "operation" : 2,
              "plane" : {"face" : {"_0" : {"entity" : 0, "feature" : 1, "role" : 2}}},
              "reversed" : false,
              "sketch" : {
                "constraints" : [
                  {"a" : {"entity" : 1, "role" : 0}, "b" : {"entity" : 1, "role" : 0}, "id" : 2, "kind" : 12, "value" : 10}
                ],
                "entities" : [
                  {"id" : 1, "isConstruction" : false, "shape" : {"circle" : {"center" : [20, 15], "radius" : 5}}}
                ],
                "nextID" : 3
              }
            }
          ],
          "nextID" : 3,
          "units" : "mm",
          "version" : 1
        }
        """
}
