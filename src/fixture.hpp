#pragma once

// Phase 1 portable proof only. Internal interface; OCCT types are deliberately
// exposed here and nothing in this header is an application boundary.
//
// OCCT's Standard_Failure (a std::exception) may propagate out of any of these
// functions; executables must catch std::exception at their boundary.

#include <TopoDS_Shape.hxx>

#include <string>

namespace atlas {

// Returns the 40 x 30 x 20 mm box with a +Z through-bore of the given radius
// centred on (20, 15). The bore must lie strictly inside the box:
// 1e-4 < radius < 15 - 1e-4.
// Throws std::invalid_argument for a bad radius and std::runtime_error if the
// cut fails, gives an invalid result or alters the input box.
TopoDS_Shape makeFixture(double radius = 5.0);

// Runs the exact geometry checks of docs/TEST_STRATEGY.md for the 5 mm bore
// fixture. Throws std::runtime_error naming the first check that fails.
void validateFixture(const TopoDS_Shape& shape);

// Requires exactly one valid, closed solid and no free geometry. Enclosed voids
// are allowed. Throws std::runtime_error.
void validateSolid(const TopoDS_Shape& shape);

// Exact volume from the bounding surfaces, in cubic millimetres.
double solidVolume(const TopoDS_Shape& shape);

// One-line summary of topology counts, surface types and measured volume,
// for comparing separate runs. Throws std::invalid_argument on a null shape.
std::string signature(const TopoDS_Shape& shape);

} // namespace atlas
