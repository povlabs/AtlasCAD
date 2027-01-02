#pragma once

// Phase 1 portable proof only: STEP exchange of one exact solid, in millimetres.
//
// All functions throw std::exception subclasses (including OCCT's
// Standard_Failure) on failure. Executables must catch at their boundary.
// Not thread safe: OCCT's STEP translator shares process-wide state.

#include <TopoDS_Shape.hxx>

#include <cstddef>
#include <filesystem>
#include <string>

namespace atlas {

// Writes a shape holding exactly one solid to a new staging file. An existing
// path is refused and a partly written file is removed. This is not an atomic
// publish: the caller owns staging, verification and replacement of the target.
// Throws std::invalid_argument for a bad shape or an existing path, and
// std::runtime_error for transfer or I/O failure.
void writeStep(const TopoDS_Shape& shape, const std::filesystem::path& path);

// Reads a STEP file holding exactly one root that yields exactly one solid,
// with millimetre length units, up to maxBytes. Rejects any parse, reference or transfer
// failure and files that lack the ISO 10303-21 opening or closing keyword.
// Edge tolerances that OCCT estimates too low are raised to the measured distance.
// Throws std::runtime_error. Files from other programs go through importStep.
TopoDS_Shape readStep(const std::filesystem::path& path, std::size_t maxBytes = 8 * 1024 * 1024);

// Shared with the importer. loadStepText throws std::runtime_error for a file
// that is missing, larger than maxBytes or changing.
std::string loadStepText(const std::filesystem::path& path, std::size_t maxBytes);
bool hasStepEnvelope(const std::string& text);

} // namespace atlas
