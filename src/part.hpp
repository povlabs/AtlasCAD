#pragma once

// Rebuilds one exact solid from an ordered list of sketched features, which may
// start from an imported solid. Pure: the same input gives the same part, and a
// failure leaves nothing behind.

#include "sketch.hpp"

#include <TopoDS_Shape.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>

#include <cstdint>
#include <stdexcept>
#include <string>
#include <vector>

namespace atlas {

enum class BasePlane { XY = 1, XZ = 2, YZ = 3, Face = 4 };
enum class FaceRole { None = 0, StartCap = 1, EndCap = 2, Side = 3, Imported = 4 };

// Says how a face came to be, so that it survives edits to earlier features.
struct FaceName {
    std::uint32_t feature = 0;
    FaceRole role = FaceRole::None;
    std::uint32_t entity = 0;  // sketch entity swept into a side, or the one-based
                               // number of an imported face in the stored solid, otherwise 0

    bool operator==(const FaceName& o) const {
        return feature == o.feature && role == o.role && entity == o.entity;
    }
};

// Right-handed sketch frame. Its origin is the world origin projected onto the
// plane, and y points up wherever the plane is not horizontal.
struct Frame {
    gp_Pnt origin;
    gp_Dir x, y, normal;
};
Frame frameOn(const gp_Pnt& point, const gp_Dir& normal);
Frame baseFrame(BasePlane plane);  // not Face

enum class Operation { Add = 1, Cut = 2, Import = 3 };  // Import only comes first
enum class Extent { OneSide = 1, Symmetric = 2, ThroughAll = 3 };  // ThroughAll only cuts

struct Feature {
    std::uint32_t id;  // unique and not 0
    Operation operation;
    Extent extent;
    // Adding goes along the plane normal and cutting against it, so that both
    // do the natural thing on a face. This swaps the side.
    bool reversed;
    double distance;  // millimetres, ignored for ThroughAll
    BasePlane plane;
    FaceName face;  // for BasePlane::Face
    std::vector<Entity> entities;  // solved sketch
    // Only for Operation::Import, which uses nothing else but the ID: the exact
    // solid as encodeSolid made it.
    std::string solid;
};

struct PartFace {
    std::vector<FaceName> names;  // several after faces merge, never none in practice
    bool planar;
    Frame frame;  // planar only; the normal points out of the material
};

struct Part {
    TopoDS_Shape shape;           // exactly one valid closed solid
    std::vector<PartFace> faces;  // in TopExp_Explorer order, like tessellate()
};

struct FeatureError : std::runtime_error {
    FeatureError(std::uint32_t id, const std::string& what) : std::runtime_error(what), feature(id) {}
    std::uint32_t feature;
};

// Throws FeatureError naming the feature that failed.
Part buildPart(const std::vector<Feature>& features);

// The sketch frame of the last feature, on the solid made by those before it.
// Throws FeatureError.
Frame lastFrame(const std::vector<Feature>& features);

}  // namespace atlas
