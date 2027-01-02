#pragma once

// The guarded way to make a shell, a sweep or a loft. OCCT can report "done" and
// "valid" for a wrong solid, so each tool checks its input, calls OCCT and checks
// the result. The steps are public on their own, so that a test can hand a wrong
// OCCT result to the result check. Internal interface, lengths in millimetres.

#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <TopoDS_Wire.hxx>

#include <stdexcept>
#include <vector>

namespace atlas {

// The only exception that these functions throw, apart from std::bad_alloc. Its
// text is a reason that a user can read. An unexpected OCCT error follows a colon.
struct Refused : std::runtime_error { using std::runtime_error::runtime_error; };

// A vertex tolerance says how far the edges may miss their shared corner. Exact
// results have 1e-3 mm or less, which is the tolerance given to OCCT for shells.
// Later steps would build on a looser corner as if it were exact.
inline constexpr double kMaxVertexTolerance = 0.01;

struct ShellInput {
    TopoDS_Shape solid;
    std::vector<TopoDS_Face> openings;  // faces of solid
    double thickness;                   // wall, measured inwards
};
struct SweepInput {
    TopoDS_Face profile;  // planar, centred on the start of path and square to it, no holes
    TopoDS_Wire path;     // open; a sharp corner joins two straight legs
};
struct LoftInput {
    std::vector<TopoDS_Wire> sections;  // closed and planar, in order
    bool ruled;                         // straight sides between sections
};

// Before OCCT. Throw Refused.
void checkShellInput(const ShellInput& input);
void checkSweepInput(const SweepInput& input);
void checkLoftInput(const LoftInput& input);

// After OCCT. Throw Refused. They expect an input that passed its own check,
// except that checkLoftResult also judges results from misordered sections.
void checkShellResult(const ShellInput& input, const TopoDS_Shape& result);
void checkSweepResult(const SweepInput& input, const TopoDS_Shape& result);
void checkLoftResult(const LoftInput& input, const TopoDS_Shape& result);

// Check the input, call OCCT, check the result. Throw Refused.
TopoDS_Shape makeShell(const ShellInput& input);
TopoDS_Shape makeSweep(const SweepInput& input);
TopoDS_Shape makeLoft(const LoftInput& input);

}  // namespace atlas
