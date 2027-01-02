#pragma once

// Brings in one exact solid from another CAD program's STEP file, and stores it.
// Not thread safe: OCCT's STEP translator shares process-wide state.

#include <TopoDS_Shape.hxx>

#include <filesystem>
#include <stdexcept>
#include <string>

namespace atlas {

// The file is refused. The message is one of a few fixed ASCII sentences.
struct ImportError : std::runtime_error {
    using std::runtime_error::runtime_error;
};

// Returns the one valid solid of a STEP file up to 32 MiB, in millimetres
// whatever the unit of the file, or throws ImportError. Annotations, colours and
// names are ignored. Anything else the file would lose is a reason to refuse it.
TopoDS_Shape importStep(const std::filesystem::path& path);

// The solid as OCCT binary B-Rep without triangles. Encoding a decoded solid
// gives the same bytes again.
std::string encodeSolid(const TopoDS_Shape& solid);

// Takes only what encodeSolid made, and throws std::runtime_error for anything it
// can recognise as something else. Altered bytes can crash OCCT, so stored data
// needs a checksum of its own.
TopoDS_Shape decodeSolid(const std::string& data);

}  // namespace atlas
