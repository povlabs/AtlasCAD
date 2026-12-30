#pragma once

// Phase 1 portable proof only: STEP exchange of one exact solid, in millimetres.
//
// Both functions throw std::exception subclasses (including OCCT's
// Standard_Failure) on failure. Executables must catch at their boundary.
// Not thread safe: OCCT's STEP translator shares process-wide state.

#include <TopoDS_Shape.hxx>

#include <filesystem>

namespace atlas {

// Writes a shape holding exactly one solid to a new staging file. An existing
// path is refused and a partly written file is removed. This is not an atomic
// publish: the caller owns staging, verification and replacement of the target.
// Throws std::invalid_argument for a bad shape or an existing path, and
// std::runtime_error for transfer or I/O failure.
void writeStep(const TopoDS_Shape& shape, const std::filesystem::path& path);

// Reads a STEP file holding exactly one root that yields exactly one solid,
// with millimetre length units, up to 8 MiB. Rejects any parse, reference or transfer
// failure and files that lack the ISO 10303-21 opening or closing keyword.
// Throws std::runtime_error.
TopoDS_Shape readStep(const std::filesystem::path& path);

} // namespace atlas
