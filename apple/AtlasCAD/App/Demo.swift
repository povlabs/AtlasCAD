#if DEBUG
import Foundation

/// Opens a finished example for screenshots: `-demo YES` on the command line,
/// and its first sketch with `-demoSketch YES`.
struct Demo {
    static var requested: Demo? {
        UserDefaults.standard.bool(forKey: "demo") ? Demo() : nil
    }

    static var wantsSketch: Bool { UserDefaults.standard.bool(forKey: "demoSketch") }

    /// A flange with a boss, a bore and two bolt holes, drawn like a person would.
    func write(to library: PartLibrary) throws -> URL {
        let document = try Self.flange()
        let url = library.folder.appendingPathComponent("Demo").appendingPathExtension(PartLibrary.fileExtension)
        try? library.delete(url)
        try library.save(document, to: url, replacing: nil)
        return url
    }

    static func flange() throws -> PartDocument {
        func rectangle(_ w: Double, _ h: Double) throws -> Sketch {
            var sketch = Sketch()
            let ids = sketch.addRectangle(from: Snap(position: SIMD2(-w / 2, -h / 2)), to: Snap(position: SIMD2(w / 2, h / 2)))!
            _ = sketch.setDimension(.distance, .curve(ids[0]), .curve(ids[0]), to: w)
            _ = sketch.setDimension(.distance, .curve(ids[1]), .curve(ids[1]), to: h)
            return try SketchSolver.solve(sketch).sketch
        }
        func circles(_ list: [(Double, Double)]) throws -> Sketch {
            var sketch = Sketch()
            for (x, diameter) in list {
                let snap = x == 0 ? Snap(position: .zero, point: .origin) : Snap(position: SIMD2(x, 0))
                let id = sketch.addCircle(center: snap, radius: diameter / 2)!
                _ = sketch.setDimension(.diameter, .curve(id), .curve(id), to: diameter)
            }
            return try SketchSolver.solve(sketch).sketch
        }
        var document = PartDocument()
        let base = document.makeID(), boss = document.makeID(), bore = document.makeID(), bolts = document.makeID()
        document.put(PartFeature(id: base, plane: .xy, sketch: try rectangle(80, 50), distance: 12))
        document.put(PartFeature(id: boss, plane: .face(FaceName(feature: base, role: .end, entity: 0)),
                                 sketch: try circles([(0, 36)]), distance: 18))
        document.put(PartFeature(id: bore, plane: .face(FaceName(feature: boss, role: .end, entity: 0)),
                                 sketch: try circles([(0, 20)]), operation: .cut, extent: .throughAll))
        document.put(PartFeature(id: bolts, plane: .face(FaceName(feature: base, role: .end, entity: 0)),
                                 sketch: try circles([(-30, 8), (30, 8)]), operation: .cut, extent: .throughAll))
        return document
    }
}
#endif
