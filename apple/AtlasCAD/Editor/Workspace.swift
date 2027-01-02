import Foundation

/// The tabs of the CommandManager.
enum CommandTab: CaseIterable { case features, sketch, evaluate }

/// A row of the FeatureManager.
enum TreeItem: Hashable {
    case part
    case plane(SketchPlane)
    case feature(UInt32)
    /// The sketch that this feature owns.
    case sketch(of: UInt32)
    /// A sketch that no feature uses yet.
    case unusedSketch(UInt32)
}

// Names come from the order of the features and sketches and are never stored.
extension PartDocument {
    /// The part, Front, Top and Right Plane, then each feature above its sketch, then
    /// the unused sketches. An import has no sketch.
    var tree: [TreeItem] {
        let planes: [TreeItem] = [.part, .plane(.xz), .plane(.xy), .plane(.yz)]
        let steps = features.flatMap { feature -> [TreeItem] in
            feature.imported == nil ? [.feature(feature.id), .sketch(of: feature.id)] : [.feature(feature.id)]
        }
        return planes + steps + sketches.map { .unusedSketch($0.id) }
    }

    /// Imports, bosses and cuts are counted separately, as in Imported1,
    /// Boss-Extrude1 and Cut-Extrude1.
    func featureName(_ id: UInt32) -> String? {
        guard let index = features.firstIndex(where: { $0.id == id }) else { return nil }
        if features[index].imported != nil {
            return String(localized: "Imported\(features[...index].filter { $0.imported != nil }.count)")
        }
        let operation = features[index].operation
        let number = features[...index].filter { $0.imported == nil && $0.operation == operation }.count
        switch operation {
        case .add: return String(localized: "Boss-Extrude\(number)")
        case .cut: return String(localized: "Cut-Extrude\(number)")
        }
    }

    /// Counts the sketches of features and the unused ones in the order of their IDs,
    /// which is the order they were made in. So extruding one renames none. A sketch
    /// that is not in the document yet gets the next number.
    func sketchName(_ id: UInt32?) -> String {
        let ids = features.filter { $0.imported == nil }.map(\.id) + sketches.map(\.id)
        var earlier = ids.count
        if let id, ids.contains(id) { earlier = ids.filter { $0 < id }.count }
        return String(localized: "Sketch\(earlier + 1)")
    }
}

/// Whether anything in a sketch can still move.
enum DefinitionStatus: Equatable {
    case under(freedom: Int), fully
}

extension SketchSession {
    /// Nil while there is nothing to define.
    var status: DefinitionStatus? {
        guard !sketch.entities.isEmpty else { return nil }
        return isDefined ? .fully : .under(freedom: Int(solved.freedom))
    }
}

/// The relation commands. Coincident joins two points or puts a point on a curve.
enum SketchRelation: CaseIterable {
    case coincident, horizontal, vertical, parallel, perpendicular, equal, tangent

    private var kinds: [SketchConstraint.Kind] {
        switch self {
        case .coincident: return [.coincident, .pointOn]
        case .horizontal: return [.horizontal]
        case .vertical: return [.vertical]
        case .parallel: return [.parallel]
        case .perpendicular: return [.perpendicular]
        case .equal: return [.equal]
        case .tangent: return [.tangent]
        }
    }

    /// What the command would do. Nil when it does not fit the selection.
    func action(in session: SketchSession?) -> SketchAction? {
        session.flatMap { session in
            session.sketch.actions(for: session.selection).first { action in
                if case .relation(let kind) = action { return kinds.contains(kind) }
                return false
            }
        }
    }
}
