#include "mesh.hpp"

#include <BRepMesh_IncrementalMesh.hxx>
#include <BRep_Tool.hxx>
#include <Geom_Surface.hxx>
#include <IMeshData_Status.hxx>
#include <Poly_Triangulation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Face.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>

#include <cmath>
#include <stdexcept>
#include <string>
#include <utility>

namespace atlas {
namespace {

constexpr double kLinearDeflection = 0.05;   // mm, absolute
constexpr double kAngularDeflection = 0.35;  // rad

// ReMesh and Reused are informational; every other bit makes the mesh suspect.
constexpr int kBenignStatus = IMeshData_ReMesh | IMeshData_Reused;

[[noreturn]] void fail(std::uint32_t face, const char* what) {
    throw std::runtime_error("tessellate: face " + std::to_string(face) + ": " + what);
}

bool finite(const gp_Pnt& p) {
    return std::isfinite(p.X()) && std::isfinite(p.Y()) && std::isfinite(p.Z());
}

FaceMesh extractFace(const TopoDS_Face& face, FaceId id) {
    TopLoc_Location meshLocation;
    const auto& triangulation = BRep_Tool::Triangulation(face, meshLocation);
    if (triangulation.IsNull() || triangulation->NbNodes() < 3
        || triangulation->NbTriangles() < 1) {
        fail(id.index, "no triangulation");
    }
    if (!triangulation->HasUVNodes()) {
        fail(id.index, "triangulation has no surface parameters");
    }
    TopLoc_Location surfaceLocation;
    const auto& surface = BRep_Tool::Surface(face, surfaceLocation);
    if (surface.IsNull()) {
        fail(id.index, "no surface");
    }

    // Nodes and surface carry separate placements.
    const gp_Trsf meshTrsf = meshLocation.Transformation();
    const gp_Trsf surfaceTrsf = surfaceLocation.Transformation();
    const bool reversed = face.Orientation() == TopAbs_REVERSED;
    // The nodes are placed by meshTrsf, and a mirrored placement flips winding.
    const bool flipWinding = reversed != (meshTrsf.VectorialPart().Determinant() < 0.0);

    FaceMesh out;
    out.id = id;
    const int nodes = triangulation->NbNodes();
    out.positions.reserve(static_cast<std::size_t>(nodes));
    out.normals.reserve(static_cast<std::size_t>(nodes));
    for (int i = 1; i <= nodes; ++i) {
        const gp_Pnt point = triangulation->Node(i).Transformed(meshTrsf);
        if (!finite(point)) {
            fail(id.index, "non-finite position");
        }
        out.positions.push_back({point.X(), point.Y(), point.Z()});

        const gp_Pnt2d uv = triangulation->UVNode(i);
        gp_Pnt unused;
        gp_Vec du, dv;
        surface->D1(uv.X(), uv.Y(), unused, du, dv);
        const gp_Vec cross = du.Crossed(dv);
        const double length = cross.Magnitude();
        if (!std::isfinite(length) || length <= 1e-12) {
            fail(id.index, "undefined surface normal");
        }
        // Transforming the normal itself (not the tangents) keeps it on the
        // same side of the material under a mirrored placement.
        gp_Dir normal(cross);
        normal.Transform(surfaceTrsf);
        if (reversed) {
            normal.Reverse();
        }
        out.normals.push_back({normal.X(), normal.Y(), normal.Z()});
    }

    const int triangles = triangulation->NbTriangles();
    out.triangles.reserve(static_cast<std::size_t>(triangles));
    for (int i = 1; i <= triangles; ++i) {
        int a = 0, b = 0, c = 0;
        triangulation->Triangle(i).Get(a, b, c);
        for (const int node : {a, b, c}) {
            if (node < 1 || node > nodes) {
                fail(id.index, "triangle index out of range");
            }
        }
        if (flipWinding) {
            std::swap(b, c);
        }
        const Triangle triangle{static_cast<std::uint32_t>(a - 1),
                                static_cast<std::uint32_t>(b - 1),
                                static_cast<std::uint32_t>(c - 1)};
        const Vec3& p = out.positions[triangle[0]];
        const Vec3& q = out.positions[triangle[1]];
        const Vec3& r = out.positions[triangle[2]];
        const gp_Vec pq(q.x - p.x, q.y - p.y, q.z - p.z);
        const gp_Vec pr(r.x - p.x, r.y - p.y, r.z - p.z);
        const double doubleArea = pq.Crossed(pr).Magnitude();
        if (!std::isfinite(doubleArea) || doubleArea <= 1e-12) {
            fail(id.index, "zero or non-finite triangle area");
        }
        out.triangles.push_back(triangle);
    }
    return out;
}

}  // namespace

std::size_t Mesh::triangleCount() const {
    std::size_t count = 0;
    for (const FaceMesh& face : faces) {
        count += face.triangles.size();
    }
    return count;
}

const FaceMesh* Mesh::find(FaceId id) const {
    if (id.revision != revision || id.index == 0 || id.index > faces.size()) {
        return nullptr;
    }
    return &faces[id.index - 1];
}

Mesh tessellate(const TopoDS_Shape& shape, std::uint64_t revision) {
    if (shape.IsNull()) {
        throw std::invalid_argument("tessellate: null shape");
    }
    if (!TopExp_Explorer(shape, TopAbs_FACE).More()) {
        throw std::invalid_argument("tessellate: shape has no faces");
    }
    // Reject faces without a surface before OCCT's mesher sees them.
    std::uint32_t faceIndex = 0;
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
        ++faceIndex;
        TopLoc_Location location;
        if (BRep_Tool::Surface(TopoDS::Face(it.Current()), location).IsNull()) {
            fail(faceIndex, "no surface");
        }
    }

    const BRepMesh_IncrementalMesh mesher(
        shape, kLinearDeflection, false, kAngularDeflection, false);
    const int status = mesher.GetStatusFlags();
    if (!mesher.IsDone() || (status & ~kBenignStatus) != 0) {
        throw std::runtime_error("tessellate: mesher failed with status "
                                 + std::to_string(status));
    }

    Mesh mesh;
    mesh.revision = revision;
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
        const auto index = static_cast<std::uint32_t>(mesh.faces.size() + 1);
        mesh.faces.push_back(extractFace(TopoDS::Face(it.Current()), {revision, index}));
    }
    return mesh;
}

}  // namespace atlas
