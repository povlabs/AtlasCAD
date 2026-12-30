#pragma once

// Derived, disposable display mesh of an exact B-Rep. Never feeds back into
// geometry. Owns all its data and holds no OCCT objects.

#include <TopoDS_Shape.hxx>

#include <array>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace atlas {

struct Vec3 {
    double x, y, z;
};

// Zero-based indices into the owning face's positions and normals.
using Triangle = std::array<std::uint32_t, 3>;

// Selection ID, valid only within the revision that produced it.
struct FaceId {
    std::uint64_t revision;
    std::uint32_t index;  // one-based; 0 is never a face
};

struct FaceMesh {
    FaceId id;                        // applies to every triangle of this face
    std::vector<Vec3> positions;      // millimetres, placements already applied
    std::vector<Vec3> normals;        // unit, out of the material, one per position
    std::vector<Triangle> triangles;  // counter-clockwise seen from outside
};

struct Mesh {
    std::uint64_t revision = 0;
    std::vector<FaceMesh> faces;  // faces[i].id.index == i + 1

    std::size_t faceCount() const { return faces.size(); }
    std::size_t triangleCount() const;

    // Returns nullptr for a stale revision or an unknown index.
    const FaceMesh* find(FaceId id) const;
};

struct Deflection {
    double linear = 0.05;   // mm, absolute
    double angular = 0.35;  // rad
};

// Meshes every face within the given deflection.
// Vertices are not shared between faces.
//
// OCCT caches the triangulation on the shape's shared topology, so calls on
// shapes sharing topology must not run concurrently. Exact geometry is unchanged.
//
// Throws std::invalid_argument for a null shape or one without faces, and
// std::runtime_error for a mesher failure status or a missing, partial or
// degenerate face mesh. OCCT's Standard_Failure (a std::exception) may also
// propagate. No partial result is returned.
Mesh tessellate(const TopoDS_Shape& shape, std::uint64_t revision, Deflection deflection = {});

}  // namespace atlas
