#include "part.hpp"

#include "fixture.hpp"
#include "import.hpp"

#include <BRepAdaptor_Surface.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakeVertex.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <Bnd_Box.hxx>
#include <NCollection_DataMap.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Vertex.hxx>
#include <TopoDS_Wire.hxx>
#include <gp_Ax2.hxx>
#include <gp_Circ.hxx>
#include <gp_Pln.hxx>
#include <gp_Vec.hxx>

#include <algorithm>
#include <cmath>
#include <set>
#include <tuple>
#include <utility>

namespace atlas {
namespace {

constexpr double kJoin = 1e-5;       // mm, sketch end points closer than this meet
constexpr double kSmallest = 1e-3;   // mm, shortest extrusion
constexpr double kLargest = 1e5;     // mm
constexpr std::size_t kMaxFeatures = 1000;

[[noreturn]] void fail(const std::string& what) { throw std::runtime_error(what); }

struct P2 {
    double x, y;
};
double distance(P2 a, P2 b) { return std::hypot(a.x - b.x, a.y - b.y); }
double cross(P2 o, P2 a, P2 b) { return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x); }
P2 startOf(const Entity& e) { return {e.v[0], e.v[1]}; }
P2 endOf(const Entity& e) { return {e.v[2], e.v[3]}; }

double toSegment(P2 p, const Entity& line) {
    const P2 a = startOf(line), b = endOf(line);
    const double dx = b.x - a.x, dy = b.y - a.y;
    const double t = std::clamp(((p.x - a.x) * dx + (p.y - a.y) * dy) / (dx * dx + dy * dy), 0.0, 1.0);
    return distance(p, {a.x + t * dx, a.y + t * dy});
}

// --- Profile ----------------------------------------------------------------

struct Loop {
    // Sketch entity and whether the loop runs through it backwards.
    std::vector<std::pair<const Entity*, bool>> edges;
    bool isCircle() const { return edges.front().first->kind == EntityKind::Circle; }

    P2 corner(std::size_t i) const {
        const auto& [entity, backwards] = edges[i];
        return backwards ? endOf(*entity) : startOf(*entity);
    }
    double signedArea() const {
        double twice = 0.0;
        for (std::size_t i = 0; i < edges.size(); ++i) {
            const P2 a = corner(i), b = corner((i + 1) % edges.size());
            twice += a.x * b.y - a.y * b.x;
        }
        return twice / 2.0;
    }
    bool contains(P2 p) const {
        if (isCircle()) {
            const Entity& c = *edges.front().first;
            return distance(p, startOf(c)) < c.v[2];
        }
        bool inside = false;
        for (std::size_t i = 0; i < edges.size(); ++i) {
            const P2 a = corner(i), b = corner((i + 1) % edges.size());
            if ((a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) {
                inside = !inside;
            }
        }
        return inside;
    }
    // A point on the loop. Loops never touch, so any one decides containment.
    P2 sample() const {
        const Entity& first = *edges.front().first;
        return isCircle() ? P2{first.v[0] + first.v[2], first.v[1]} : corner(0);
    }
};

void requireNoContact(const Entity& a, const Entity& b) {
    bool touch = false;
    if (a.kind == EntityKind::Circle && b.kind == EntityKind::Circle) {
        const double d = distance(startOf(a), startOf(b));
        touch = d <= a.v[2] + b.v[2] + kJoin && d >= std::fabs(a.v[2] - b.v[2]) - kJoin;
    } else if (a.kind != b.kind) {
        const Entity& line = a.kind == EntityKind::Line ? a : b;
        const Entity& circle = a.kind == EntityKind::Line ? b : a;
        const P2 c = startOf(circle);
        const double r = circle.v[2];
        touch = toSegment(c, line) <= r + kJoin
            && std::max(distance(c, startOf(line)), distance(c, endOf(line))) >= r - kJoin;
    } else {
        const P2 p = startOf(a), q = endOf(a), r = startOf(b), s = endOf(b);
        // Neighbours share one end point; the other two must stay clear.
        const bool shared[4] = {distance(p, r) <= kJoin, distance(p, s) <= kJoin,
                                distance(q, r) <= kJoin, distance(q, s) <= kJoin};
        const auto near = [](P2 point, const Entity& line) { return toSegment(point, line) <= kJoin; };
        if (shared[0] || shared[1] || shared[2] || shared[3]) {
            touch = (!shared[0] && !shared[1] && near(p, b)) || (!shared[2] && !shared[3] && near(q, b))
                || (!shared[0] && !shared[2] && near(r, a)) || (!shared[1] && !shared[3] && near(s, a));
        } else {
            touch = near(p, b) || near(q, b) || near(r, a) || near(s, a)
                || ((cross(p, q, r) > 0) != (cross(p, q, s) > 0)
                    && (cross(r, s, p) > 0) != (cross(r, s, q) > 0));
        }
    }
    if (touch) {
        fail("sketch curves cross or touch each other");
    }
}

std::vector<Loop> findLoops(const std::vector<Entity>& entities) {
    std::vector<const Entity*> curves;
    for (const Entity& e : entities) {
        if (!e.construction) curves.push_back(&e);
    }
    if (curves.empty()) {
        fail("the sketch has no closed profile");
    }
    for (std::size_t i = 0; i < curves.size(); ++i) {
        for (std::size_t k = i + 1; k < curves.size(); ++k) {
            requireNoContact(*curves[i], *curves[k]);
        }
    }

    std::vector<Loop> loops;
    std::vector<const Entity*> lines;
    for (const Entity* e : curves) {
        if (e->kind == EntityKind::Circle) loops.push_back({{{e, false}}});
        else lines.push_back(e);
    }
    const auto touching = [&](P2 p) {
        return std::count_if(lines.begin(), lines.end(), [&](const Entity* e) {
            return distance(startOf(*e), p) <= kJoin || distance(endOf(*e), p) <= kJoin;
        });
    };
    for (const Entity* e : lines) {
        for (const P2 p : {startOf(*e), endOf(*e)}) {
            const auto count = touching(p);
            if (count < 2) fail("the sketch profile is not closed");
            if (count > 2) fail("more than two sketch lines meet at one point");
        }
    }
    while (!lines.empty()) {
        Loop loop;
        loop.edges.emplace_back(lines.front(), false);
        P2 at = endOf(*lines.front());
        lines.erase(lines.begin());
        while (distance(at, loop.corner(0)) > kJoin) {
            const auto next = std::find_if(lines.begin(), lines.end(), [&](const Entity* e) {
                return distance(startOf(*e), at) <= kJoin || distance(endOf(*e), at) <= kJoin;
            });
            if (next == lines.end()) {
                fail("the sketch profile is not closed");
            }
            const bool backwards = distance(startOf(**next), at) > kJoin;
            at = backwards ? startOf(**next) : endOf(**next);
            loop.edges.emplace_back(*next, backwards);
            lines.erase(next);
        }
        loops.push_back(std::move(loop));
    }
    return loops;
}

using EntityOfEdge = NCollection_DataMap<TopoDS_Shape, std::uint32_t, TopTools_ShapeMapHasher>;

gp_Pnt lift(const Frame& f, const gp_Pnt& origin, P2 p) {
    return origin.Translated(gp_Vec(f.x) * p.x + gp_Vec(f.y) * p.y);
}

// `outer` runs counter-clockwise about the frame normal, holes the other way.
TopoDS_Wire makeWire(const Loop& loop, bool outer, const Frame& frame, const gp_Pnt& origin,
                     EntityOfEdge& entityOf) {
    BRep_Builder builder;
    TopoDS_Wire wire;
    builder.MakeWire(wire);
    const auto add = [&](const TopoDS_Edge& edge, std::uint32_t entity, bool backwards) {
        entityOf.Bind(edge, entity);
        builder.Add(wire, edge.Oriented(backwards ? TopAbs_REVERSED : TopAbs_FORWARD));
    };
    if (loop.isCircle()) {
        const Entity& c = *loop.edges.front().first;
        const gp_Circ circle(gp_Ax2(lift(frame, origin, startOf(c)), frame.normal, frame.x), c.v[2]);
        add(BRepBuilderAPI_MakeEdge(circle).Edge(), c.id, !outer);
    } else {
        // Neighbouring edges share their vertex, so the wire is exactly closed.
        const std::size_t n = loop.edges.size();
        std::vector<TopoDS_Vertex> corners;
        for (std::size_t i = 0; i < n; ++i) {
            corners.push_back(BRepBuilderAPI_MakeVertex(lift(frame, origin, loop.corner(i))).Vertex());
        }
        const bool flip = (loop.signedArea() > 0.0) != outer;
        for (std::size_t i = 0; i < n; ++i) {
            BRepBuilderAPI_MakeEdge edge(corners[i], corners[(i + 1) % n]);
            if (!edge.IsDone()) {
                fail("a sketch line could not become an edge");
            }
            add(edge.Edge(), loop.edges[i].first->id, flip);
        }
    }
    wire.Closed(true);
    return wire;
}

// Regions by the even-odd rule: a loop inside a loop is a hole, a loop inside
// that hole is material again.
std::vector<TopoDS_Face> makeRegions(const std::vector<Entity>& entities, const Frame& frame,
                                     const gp_Pnt& origin, EntityOfEdge& entityOf) {
    const std::vector<Loop> loops = findLoops(entities);
    std::vector<int> depth(loops.size(), 0);
    for (std::size_t i = 0; i < loops.size(); ++i) {
        for (std::size_t k = 0; k < loops.size(); ++k) {
            if (i != k && loops[k].contains(loops[i].sample())) ++depth[i];
        }
    }
    std::vector<TopoDS_Face> faces;
    for (std::size_t i = 0; i < loops.size(); ++i) {
        if (depth[i] % 2 != 0) continue;
        BRepBuilderAPI_MakeFace face(gp_Pln(gp_Ax3(origin, frame.normal, frame.x)),
                                     makeWire(loops[i], true, frame, origin, entityOf), true);
        for (std::size_t k = 0; k < loops.size(); ++k) {
            if (depth[k] == depth[i] + 1 && loops[i].contains(loops[k].sample())) {
                face.Add(makeWire(loops[k], false, frame, origin, entityOf));
            }
        }
        if (!face.IsDone()) {
            fail("the sketch profile could not become a face");
        }
        faces.push_back(face.Face());
    }
    return faces;
}

// --- Naming -----------------------------------------------------------------

using Names = NCollection_DataMap<TopoDS_Shape, std::vector<FaceName>, TopTools_ShapeMapHasher>;

void addNames(Names& to, const TopoDS_Shape& face, const std::vector<FaceName>& names) {
    std::vector<FaceName> all;
    if (const auto* known = to.Seek(face)) all = *known;
    for (const FaceName& name : names) {
        if (std::find(all.begin(), all.end(), name) == all.end()) all.push_back(name);
    }
    to.Bind(face, all);
}

// Faces are never merged between features, so a name always stands for the
// material boundary that its own feature made. Merging early would let a name
// outlive its face.
Names carryOver(const Names& before, BRepAlgoAPI_BooleanOperation& operation) {
    Names after;
    for (Names::Iterator it(before); it.More(); it.Next()) {
        const NCollection_List<TopoDS_Shape>& changed = operation.Modified(it.Key());
        if (!changed.IsEmpty()) {
            for (const TopoDS_Shape& face : changed) addNames(after, face, it.Value());
        } else if (!operation.IsDeleted(it.Key())) {
            addNames(after, it.Key(), it.Value());
        }
    }
    return after;
}

std::vector<PartFace> describeFaces(const TopoDS_Shape& solid, const Names& names) {
    std::vector<PartFace> faces;
    for (TopExp_Explorer it(solid, TopAbs_FACE); it.More(); it.Next()) {
        const TopoDS_Face face = TopoDS::Face(it.Current());
        PartFace out{{}, false, baseFrame(BasePlane::XY)};
        if (const auto* known = names.Seek(face)) {
            out.names = *known;
            std::sort(out.names.begin(), out.names.end(), [](const FaceName& a, const FaceName& b) {
                return std::tie(a.feature, a.role, a.entity) < std::tie(b.feature, b.role, b.entity);
            });
        }
        const BRepAdaptor_Surface surface(face);
        if (surface.GetType() == GeomAbs_Plane) {
            const gp_Pln plane = surface.Plane();
            gp_Dir normal = plane.Axis().Direction();
            // A left-handed plane parametrisation points the other way.
            if (!plane.Direct()) normal.Reverse();
            if (face.Orientation() == TopAbs_REVERSED) normal.Reverse();
            out.planar = true;
            out.frame = frameOn(plane.Location(), normal);
        }
        faces.push_back(std::move(out));
    }
    return faces;
}

// Merges coplanar neighbours for the finished part and passes their names on.
Part simplify(const TopoDS_Shape& raw, const Names& names) {
    ShapeUpgrade_UnifySameDomain unify(raw, true, true, false);
    unify.Build();
    const auto& history = unify.History();
    Names merged;
    for (Names::Iterator it(names); it.More(); it.Next()) {
        const NCollection_List<TopoDS_Shape>& changed = history->Modified(it.Key());
        if (!changed.IsEmpty()) {
            for (const TopoDS_Shape& face : changed) addNames(merged, face, it.Value());
        } else if (!history->IsRemoved(it.Key())) {
            addNames(merged, it.Key(), it.Value());
        }
    }
    Part part;
    for (TopExp_Explorer it(unify.Shape(), TopAbs_SOLID); it.More(); it.Next()) {
        if (!part.shape.IsNull()) fail("simplifying the solid split it");
        part.shape = it.Current();
    }
    validateSolid(part.shape);
    const double before = solidVolume(raw);
    if (std::fabs(solidVolume(part.shape) - before) > 1e-9 * before) {
        fail("simplifying the solid changed it");
    }
    part.faces = describeFaces(part.shape, merged);
    return part;
}

// Whether the result has boundary that only this feature made. Unlike a volume
// difference, this does not drown in rounding when the part is large.
bool leftItsMark(std::uint32_t feature, const std::vector<PartFace>& faces) {
    return std::any_of(faces.begin(), faces.end(), [&](const PartFace& face) {
        return !face.names.empty()
            && std::all_of(face.names.begin(), face.names.end(),
                           [&](const FaceName& name) { return name.feature == feature; });
    });
}

Frame findPlane(const Feature& feature, const std::vector<PartFace>& faces) {
    if (feature.plane != BasePlane::Face) {
        return baseFrame(feature.plane);
    }
    const Frame* found = nullptr;
    for (const PartFace& face : faces) {
        if (!face.planar
            || std::find(face.names.begin(), face.names.end(), feature.face) == face.names.end()) {
            continue;
        }
        // Splits of one face are fine as long as they still share its plane.
        if (found != nullptr
            && (!found->normal.IsEqual(face.frame.normal, 1e-9)
                || found->origin.Distance(face.frame.origin) > 1e-6)) {
            fail("the face this sketch was placed on is now ambiguous");
        }
        found = &face.frame;
    }
    if (found == nullptr) {
        fail("the face this sketch was placed on no longer exists");
    }
    return *found;
}

// --- Features ---------------------------------------------------------------

void check(const Feature& f, bool first) {
    if (f.operation != Operation::Add && f.operation != Operation::Cut) fail("unknown operation");
    if (!f.solid.empty()) fail("only an import can hold a solid");
    if (f.extent != Extent::OneSide && f.extent != Extent::Symmetric && f.extent != Extent::ThroughAll) {
        fail("unknown extent");
    }
    if (f.plane != BasePlane::XY && f.plane != BasePlane::XZ && f.plane != BasePlane::YZ
        && f.plane != BasePlane::Face) {
        fail("unknown plane");
    }
    if (f.extent == Extent::ThroughAll && f.operation != Operation::Cut) fail("only a cut can go through all");
    if (f.extent != Extent::ThroughAll
        && !(std::isfinite(f.distance) && f.distance >= kSmallest && f.distance <= kLargest)) {
        fail("the distance must be between 0.001 and 100000 mm");
    }
    if (first && f.operation == Operation::Cut) fail("there is no solid to cut yet");
    validateEntities(f.entities);
}

// Turns any failure into one that names the feature.
template <class Work>
void blaming(std::uint32_t feature, Work work) {
    try {
        work();
    } catch (const std::bad_alloc&) {
        throw;
    } catch (const std::exception& error) {
        const char* const what = error.what();
        throw FeatureError(feature, what != nullptr && *what != '\0' ? what : "unnamed failure");
    }
}

// Faces are named by their place in the stored solid. Its bytes never change, so
// neither do the names.
Part importSolid(const Feature& f, bool first, Names& names) {
    if (!first) fail("an imported solid must be the first step");
    if (!f.entities.empty()) fail("an imported solid has no sketch");
    Part part;
    part.shape = decodeSolid(f.solid);
    validateSolid(part.shape);
    if (!(solidVolume(part.shape) > 0.0)) fail("the imported solid has no volume");
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> faces;
    TopExp::MapShapes(part.shape, TopAbs_FACE, faces);
    for (int i = 1; i <= faces.Extent(); ++i) {
        addNames(names, faces(i), {{f.id, FaceRole::Imported, static_cast<std::uint32_t>(i)}});
    }
    part.faces = describeFaces(part.shape, names);
    return part;
}

Part apply(const Part& before, const Names& oldNames, const Feature& f, Names& names) {
    const bool first = before.shape.IsNull();
    if (f.operation == Operation::Import) return importSolid(f, first, names);
    check(f, first);
    const Frame frame = findPlane(f, before.faces);

    const gp_Vec normal(frame.normal);
    const bool along = (f.operation == Operation::Add) != f.reversed;
    double from = 0.0, to = 0.0;  // along the normal
    if (f.extent == Extent::ThroughAll) {
        Bnd_Box box;
        BRepBndLib::AddOptimal(before.shape, box, false, false);
        from = HUGE_VAL;
        to = -HUGE_VAL;
        const gp_Pnt low = box.CornerMin(), high = box.CornerMax();
        for (int i = 0; i < 8; ++i) {
            const gp_Pnt corner(i & 1 ? high.X() : low.X(), i & 2 ? high.Y() : low.Y(),
                                i & 4 ? high.Z() : low.Z());
            const double height = gp_Vec(frame.origin, corner).Dot(normal);
            from = std::min(from, height);
            to = std::max(to, height);
        }
        from -= 1.0;
        to += 1.0;
    } else if (f.extent == Extent::Symmetric) {
        from = -f.distance / 2.0;
        to = f.distance / 2.0;
    } else {
        to = along ? f.distance : -f.distance;
    }

    EntityOfEdge entityOf;
    Names sources = oldNames;
    NCollection_List<TopoDS_Shape> tools;
    for (const TopoDS_Face& region :
         makeRegions(f.entities, frame, frame.origin.Translated(normal * from), entityOf)) {
        BRepPrimAPI_MakePrism prism(region, normal * (to - from));
        if (!prism.IsDone()) fail("the profile could not be extruded");
        addNames(sources, prism.FirstShape(), {{f.id, FaceRole::StartCap, 0}});
        addNames(sources, prism.LastShape(), {{f.id, FaceRole::EndCap, 0}});
        for (TopExp_Explorer edge(region, TopAbs_EDGE); edge.More(); edge.Next()) {
            const std::uint32_t* entity = entityOf.Seek(edge.Current());
            if (entity == nullptr) fail("the profile lost track of its sketch");
            for (const TopoDS_Shape& side : prism.Generated(edge.Current())) {
                addNames(sources, side, {{f.id, FaceRole::Side, *entity}});
            }
        }
        tools.Append(prism.Shape());
    }

    Part after;
    if (first && tools.Extent() == 1) {
        after.shape = tools.First();
        names = sources;
    } else {
        NCollection_List<TopoDS_Shape> arguments;
        if (first) {
            arguments.Append(tools.First());
            tools.RemoveFirst();
        } else {
            arguments.Append(before.shape);
        }
        BRepAlgoAPI_Fuse fuse;
        BRepAlgoAPI_Cut cut;
        BRepAlgoAPI_BooleanOperation& boolean =
            f.operation == Operation::Add ? static_cast<BRepAlgoAPI_BooleanOperation&>(fuse) : cut;
        boolean.SetArguments(arguments);
        boolean.SetTools(tools);
        boolean.SetNonDestructive(true);
        boolean.SetRunParallel(false);
        boolean.Build();
        if (!boolean.IsDone() || boolean.HasErrors()) fail("the solids could not be combined");

        int solids = 0;
        for (TopExp_Explorer it(boolean.Shape(), TopAbs_SOLID); it.More(); it.Next()) {
            after.shape = it.Current();
            ++solids;
        }
        if (solids == 0) fail("nothing would be left of the solid");
        if (solids > 1) fail("the result would be separate bodies, and only one is supported");
        names = carryOver(sources, boolean);
    }
    validateSolid(after.shape);
    after.faces = describeFaces(after.shape, names);

    if (!first && !leftItsMark(f.id, after.faces)) {
        // Filling a void exactly adds material without adding boundary.
        const double size = solidVolume(before.shape);
        const double change = solidVolume(after.shape) - size;
        if (f.operation == Operation::Add ? change <= 1e-9 * size : change >= -1e-9 * size) {
            fail(f.operation == Operation::Add ? "this adds nothing to the solid"
                                               : "this cut does not touch the solid");
        }
    }
    return after;
}

}  // namespace

Frame frameOn(const gp_Pnt& point, const gp_Dir& normal) {
    const gp_Vec n(normal);
    const gp_Vec up = std::fabs(normal.Z()) < 0.9 ? gp_Vec(0, 0, 1) : gp_Vec(0, 1, 0);
    const gp_Dir y(up - n * up.Dot(n));
    return {gp_Pnt(0, 0, 0).Translated(n * gp_Vec(gp_Pnt(0, 0, 0), point).Dot(n)),
            y.Crossed(normal), y, normal};
}

Frame baseFrame(BasePlane plane) {
    const gp_Pnt origin(0, 0, 0);
    switch (plane) {
        case BasePlane::XY: return frameOn(origin, gp_Dir(0, 0, 1));
        case BasePlane::XZ: return frameOn(origin, gp_Dir(0, -1, 0));  // seen from the front
        case BasePlane::YZ: return frameOn(origin, gp_Dir(1, 0, 0));
        case BasePlane::Face: break;
    }
    throw std::invalid_argument("a face has no fixed frame");
}

namespace {

// Runs the features, leaving coplanar faces unmerged.
Part assemble(const std::vector<Feature>& features, std::size_t count, Names& names) {
    if (features.empty() || features.size() > kMaxFeatures) {
        throw std::invalid_argument("a part needs between 1 and 1000 features");
    }
    Part part;
    std::set<std::uint32_t> ids;
    for (std::size_t i = 0; i < count; ++i) {
        const Feature& feature = features[i];
        blaming(feature.id, [&] {
            if (feature.id == 0 || !ids.insert(feature.id).second) fail("reserved or repeated feature ID");
            Names next;
            part = apply(part, names, feature, next);
            names = next;
        });
    }
    return part;
}

}  // namespace

Part buildPart(const std::vector<Feature>& features) {
    Names names;
    Part part = assemble(features, features.size(), names);
    // Merging would change an imported solid, so a flush addition keeps its seam.
    if (features.front().operation != Operation::Import) {
        blaming(features.back().id, [&] { part = simplify(part.shape, names); });
    }
    return part;
}

Frame lastFrame(const std::vector<Feature>& features) {
    Names names;
    const Part before = assemble(features, features.empty() ? 0 : features.size() - 1, names);
    Frame frame = baseFrame(BasePlane::XY);
    blaming(features.back().id, [&] { frame = findPlane(features.back(), before.faces); });
    return frame;
}

}  // namespace atlas
