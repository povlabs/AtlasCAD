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

        // The cut is forgotten, so a plain sketch on a plane adds.
        model.newSketch(on: .xy)
        draw(model, .circle, .zero, SIMD2(5, 0))
        model.finishSketch()
        XCTAssertEqual(model.draft?.feature.operation, .add)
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
        let empty = model.document.tree
        for confirms in [false, true] {
            model.newSketch(on: .xy)
            draw(model, .rectangle, .zero, SIMD2(30, 20))
            model.finishSketch()
            try await settle(model) { model.draft?.isChecked == true }
            XCTAssertEqual(model.document.tree, empty)
            if confirms { model.acceptDraft() } else { model.cancelDraft() }
            try await settle(model) { model.isIdle }
            guard confirms else { XCTAssertEqual(model.document.tree, empty); continue }
            let id = try XCTUnwrap(model.document.features.first).id
            XCTAssertEqual(model.document.tree, empty + [.feature(id), .sketch(of: id)])
        }
    }

    /// Confirm, Exit Sketch and the extrude commands take the sizes on screen.
    func testFinishingKeepsTypedSizes() async throws {
        let model = try await openEmpty()
        let finishes: [(EditorModel) -> Void] = [{ $0.finishSketch() }, { $0.beginExtrude(.add) }]
        for finish in finishes {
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
            let sketch = try XCTUnwrap(model.draft?.feature.sketch)
            XCTAssertFalse(sketch.constraints.contains { $0.kind.hasValue })
            model.cancelDraft()
        }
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
        let text = String(decoding: try Demo.flange().encoded(), as: UTF8.self)
        let before = Data(text.replacingOccurrences(of: "\"version\" : 3", with: "\"version\" : 1").utf8)
        XCTAssertNotEqual(before, Data(text.utf8))
        try before.write(to: url)
        let model = EditorModel(url: url, library: library)
        await model.open()
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.document.features.count, 4)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }
}
