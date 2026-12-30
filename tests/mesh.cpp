// Display-mesh checks of docs/TEST_STRATEGY.md on the 40 x 30 x 20 mm fixture
// with a 5 mm bore, as built and under rigid and mirrored placements. Geometry is
// judged in the fixture frame against the analytic box planes and bore cylinder.

#include "fixture.hpp"
#include "mesh.hpp"

#include <BRep_Builder.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <gp_Ax1.hxx>
#include <gp_Ax2.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <exception>
#include <map>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace {

constexpr double kTolerance = 1e-4;     // mm, on-surface and extents
constexpr double kSeam = 1e-5;          // mm, test-only vertex pairing
constexpr double kChordBound = 0.051;   // mm, bore edge midpoints
constexpr double kBoreRadius = 5.0;
constexpr int kSurfaces = 7;            // six box planes and the bore
constexpr int kBore = 6;

void require(bool condition, const std::string& what) {
    if (!condition) {
        throw std::runtime_error(what);
    }
}

double boreRadius(const gp_Pnt& p) {
    return std::hypot(p.X() - 20.0, p.Y() - 15.0);
}

bool onSurface(int surface, const gp_Pnt& p) {
    if (surface == kBore) {
        return std::abs(boreRadius(p) - kBoreRadius) <= kTolerance;
    }
    const double extent[3] = {40.0, 30.0, 20.0};
    const int axis = surface / 2;
    const double plane = surface % 2 == 0 ? 0.0 : extent[axis];
    return std::abs(p.Coord(axis + 1) - plane) <= kTolerance;
}

// Analytic direction out of the material.
gp_Vec outward(int surface, const gp_Pnt& p) {
    if (surface == kBore) {
        const double r = boreRadius(p);
        return gp_Vec((20.0 - p.X()) / r, (15.0 - p.Y()) / r, 0.0);
    }
    gp_Vec n(0.0, 0.0, 0.0);
    n.SetCoord(surface / 2 + 1, surface % 2 == 0 ? -1.0 : 1.0);
    return n;
}

gp_Pnt point(const atlas::Vec3& v) {
    return gp_Pnt(v.x, v.y, v.z);
}

gp_Pnt midpoint(const gp_Pnt& a, const gp_Pnt& b) {
    return gp_Pnt((a.XYZ() + b.XYZ()) / 2.0);
}

void checkIds(const atlas::Mesh& mesh, std::uint64_t revision) {
    require(mesh.revision == revision, "mesh revision");
    std::size_t triangles = 0;
    std::uint32_t index = 0;
    for (const atlas::FaceMesh& face : mesh.faces) {
        ++index;
        require(face.id.revision == revision && face.id.index == index, "face id");
        require(mesh.find(face.id) == &face, "current id lookup");
        require(mesh.find({revision - 1, index}) == nullptr, "stale id accepted");
        require(mesh.find({revision + 1, index}) == nullptr, "future id accepted");
        triangles += face.triangles.size();
    }
    require(mesh.find({revision, 0}) == nullptr, "id 0 accepted");
    require(mesh.find({revision, index + 1}) == nullptr, "id past end accepted");
    require(mesh.faceCount() == index && mesh.triangleCount() == triangles, "counts");
}

// Geometric pairing only; the production buffers are not modified.
void checkClosed(const atlas::Mesh& mesh) {
    std::vector<gp_Pnt> welded;
    std::map<std::pair<std::size_t, std::size_t>, std::pair<int, int>> edges;
    for (const atlas::FaceMesh& face : mesh.faces) {
        std::vector<std::size_t> ids;
        for (const atlas::Vec3& v : face.positions) {
            const gp_Pnt p = point(v);
            std::size_t id = 0;
            while (id < welded.size() && welded[id].Distance(p) > kSeam) {
                ++id;
            }
            if (id == welded.size()) {
                welded.push_back(p);
            }
            ids.push_back(id);
        }
        for (const atlas::Triangle& t : face.triangles) {
            for (int i = 0; i < 3; ++i) {
                const std::size_t a = ids.at(t[i]);
                const std::size_t b = ids.at(t[(i + 1) % 3]);
                require(a != b, "triangle collapses at seam tolerance");
                auto& uses = edges[{std::min(a, b), std::max(a, b)}];
                ++(a < b ? uses.first : uses.second);
            }
        }
    }
    require(!edges.empty(), "no edges");
    for (const auto& edge : edges) {
        require(edge.second.first == 1 && edge.second.second == 1,
                "edge without exactly two opposite uses");
    }
}

// OCCT 8.0.2 gp_Trsf::Invert() treats gp_PntMirror like a translation (it only
// negates the offset), which is wrong for a point reflection off the origin. A
// point reflection is analytically its own inverse, so use it directly.
gp_Trsf inverseOf(const gp_Trsf& placement) {
    return placement.Form() == gp_PntMirror ? placement : placement.Inverted();
}

// 'placement' maps the fixture frame to the frame of the mesh.
void checkGeometry(const atlas::Mesh& mesh, const gp_Trsf& placement) {
    const gp_Trsf toFixture = inverseOf(placement);
    const gp_Pnt probe(5.0, 7.0, 11.0);
    require(probe.Transformed(placement).Transformed(toFixture).Distance(probe) <= 1e-9,
            "placement inverse does not round trip");
    double low[3] = {1e9, 1e9, 1e9};
    double high[3] = {-1e9, -1e9, -1e9};
    std::array<int, kSurfaces> covered{};
    require(!mesh.faces.empty(), "no faces");

    for (const atlas::FaceMesh& face : mesh.faces) {
        require(!face.positions.empty() && !face.triangles.empty(), "empty face");
        require(face.positions.size() == face.normals.size(), "normal count");

        std::vector<gp_Pnt> local;
        for (const atlas::Vec3& v : face.positions) {
            require(std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z),
                    "non-finite position");
            local.push_back(point(v).Transformed(toFixture));
            const double extent[3] = {40.0, 30.0, 20.0};
            for (int axis = 0; axis < 3; ++axis) {
                const double c = local.back().Coord(axis + 1);
                require(c >= -kTolerance && c <= extent[axis] + kTolerance, "out of bounds");
                low[axis] = std::min(low[axis], c);
                high[axis] = std::max(high[axis], c);
            }
        }

        int surface = -1;
        for (int s = 0; s < kSurfaces && surface < 0; ++s) {
            if (std::all_of(local.begin(), local.end(),
                            [s](const gp_Pnt& p) { return onSurface(s, p); })) {
                surface = s;
            }
        }
        require(surface >= 0, "face is not on one analytic surface");
        ++covered[static_cast<std::size_t>(surface)];

        for (std::size_t i = 0; i < local.size(); ++i) {
            const atlas::Vec3& n = face.normals[i];
            require(std::isfinite(n.x) && std::isfinite(n.y) && std::isfinite(n.z),
                    "non-finite normal");
            const gp_Vec normal(n.x, n.y, n.z);
            require(std::abs(normal.Magnitude() - 1.0) <= 1e-9, "normal not unit");
            require(normal.Transformed(toFixture).Dot(outward(surface, local[i])) > 1.0 - 1e-6,
                    "normal does not point out of the material");
        }

        for (const atlas::Triangle& t : face.triangles) {
            for (const std::uint32_t i : t) {
                require(i < face.positions.size(), "index out of range");
            }
            const gp_Pnt a = point(face.positions[t[0]]);
            const gp_Pnt b = point(face.positions[t[1]]);
            const gp_Pnt c = point(face.positions[t[2]]);
            const gp_Vec cross = gp_Vec(a, b).Crossed(gp_Vec(a, c));
            require(cross.Magnitude() > 1e-9, "zero-area triangle");

            const gp_Pnt centroid((local[t[0]].XYZ() + local[t[1]].XYZ() + local[t[2]].XYZ()) / 3.0);
            require(cross.Transformed(toFixture).Dot(outward(surface, centroid)) > 0.0,
                    "winding faces into the material");

            if (surface == kBore) {
                for (int i = 0; i < 3; ++i) {
                    const gp_Pnt mid = midpoint(local[t[i]], local[t[(i + 1) % 3]]);
                    require(std::abs(boreRadius(mid) - kBoreRadius) <= kChordBound,
                            "bore chord too coarse");
                }
            }
        }
    }

    const double extent[3] = {40.0, 30.0, 20.0};
    for (int axis = 0; axis < 3; ++axis) {
        require(std::abs(low[axis]) <= kTolerance
                    && std::abs(high[axis] - extent[axis]) <= kTolerance,
                "mesh extents");
    }
    for (const int count : covered) {
        require(count > 0, "a fixture surface has no mesh");
    }
}

bool hasReversedFace(const TopoDS_Shape& shape) {
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
        if (it.Current().Orientation() == TopAbs_REVERSED) {
            return true;
        }
    }
    return false;
}

void checkPlacement(const TopoDS_Shape& shape, const gp_Trsf& placement,
                    std::uint64_t revision) {
    // A location, not a geometry rewrite, so the extractor must apply it,
    // including the mirrored case.
    const TopoDS_Shape placed = shape.Moved(TopLoc_Location(placement));
    const atlas::Mesh mesh = atlas::tessellate(placed, revision);
    checkIds(mesh, revision);
    checkGeometry(mesh, placement);
    checkClosed(mesh);
}

template <class Error>
void requireThrows(const TopoDS_Shape& shape, const char* what) {
    try {
        atlas::tessellate(shape, 1);
    } catch (const Error&) {
        return;
    }
    throw std::runtime_error(std::string("no error for ") + what);
}

void run() {
    const TopoDS_Shape shape = atlas::makeFixture();
    atlas::validateFixture(shape);
    const std::string before = atlas::signature(shape);
    require(hasReversedFace(shape), "fixture no longer exercises reversed faces");

    const gp_Trsf identity;
    gp_Trsf translation;
    translation.SetTranslation(gp_Vec(7.0, -3.0, 11.0));
    gp_Trsf rotation;
    rotation.SetRotation(gp_Ax1(gp_Pnt(1.0, 2.0, 3.0), gp_Dir(1.0, 2.0, 3.0)), 0.7);
    gp_Trsf planeMirror;
    planeMirror.SetMirror(gp_Ax2(gp_Pnt(-4.0, 0.0, 0.0), gp_Dir(1.0, 0.0, 0.0)));
    gp_Trsf pointMirror;
    pointMirror.SetMirror(gp_Pnt(1.0, 2.0, 3.0));  // off origin on purpose
    // Forward transform against the analytic 2c - p.
    require(gp_Pnt(5.0, 7.0, 11.0).Transformed(pointMirror).Distance(gp_Pnt(-3.0, -3.0, -5.0))
                <= 1e-12,
            "point mirror forward transform");
    const gp_Trsf combined = translation * rotation * planeMirror;
    require(planeMirror.VectorialPart().Determinant() < 0.0
                && pointMirror.VectorialPart().Determinant() < 0.0
                && combined.VectorialPart().Determinant() < 0.0,
            "mirror placements are not mirrored");

    std::uint64_t revision = 1;
    for (const gp_Trsf& placement :
         {identity, translation, rotation, planeMirror, pointMirror, combined}) {
        checkPlacement(shape, placement, revision++);
    }

    // A new revision invalidates the previous revision's selection IDs.
    const atlas::Mesh first = atlas::tessellate(shape, 100);
    const atlas::Mesh second = atlas::tessellate(shape, 101);
    require(second.find(first.faces.front().id) == nullptr, "id survived a new revision");

    // Meshing attaches triangulation only; exact properties must be unchanged.
    atlas::validateFixture(shape);
    require(atlas::signature(shape) == before, "meshing changed the exact shape");

    requireThrows<std::invalid_argument>(TopoDS_Shape(), "a null shape");
    BRep_Builder builder;
    TopoDS_Compound empty;
    builder.MakeCompound(empty);
    requireThrows<std::invalid_argument>(empty, "a shape without faces");

    // One meshable face plus one without a surface must not yield a partial mesh.
    TopoDS_Face bare;
    builder.MakeFace(bare);
    TopoDS_Compound partial;
    builder.MakeCompound(partial);
    builder.Add(partial, TopExp_Explorer(shape, TopAbs_FACE).Current());
    builder.Add(partial, bare);
    requireThrows<std::runtime_error>(partial, "a partial mesh");

    std::printf("OK: mesh checks, %zu faces, %zu triangles\n",
                first.faceCount(), first.triangleCount());
}

}  // namespace

int main() {
    try {
        run();
    } catch (const std::exception& error) {  // Standard_Failure derives from this.
        std::fprintf(stderr, "FAIL: %s\n", error.what());
        return 1;
    } catch (...) {
        std::fputs("FAIL: unknown exception\n", stderr);
        return 1;
    }
    return 0;
}
