// The guarded shell, sweep and loft: each known kind of wrong OCCT result is
// refused with its reason, and ordinary parts pass with hand-computed volumes.
//
// The wrong results come from issue #4. A test that hands one to a result check
// first asserts that OCCT called it done and valid, so that a case that no longer
// reproduces fails here instead of passing for the wrong reason.

#include "checked.hpp"

#include "check-shapes.hpp"
#include "fixture.hpp"

#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <TopoDS_Vertex.hxx>

#include <chrono>
#include <cstdio>
#include <functional>
#include <limits>
#include <string>
#include <utility>

using namespace atlas;
using namespace shapes;

namespace {

int failures = 0;
void check(bool ok, const std::string& what, int line) {
    if (!ok) {
        std::fprintf(stderr, "FAIL line %d: %s\n", line, what.c_str());
        ++failures;
    }
}
#define CHECK(c) check((c), #c, __LINE__)

void refuses(const std::string& reason, const std::function<void()>& work, int line) {
    try {
        work();
        check(false, "expected a refusal: " + reason, line);
    } catch (const Refused& refusal) {
        check(std::string(refusal.what()).rfind(reason, 0) == 0,
              "expected \"" + reason + "\", got \"" + refusal.what() + "\"", line);
    }
}
#define REFUSES(reason, ...) refuses(reason, [&] { __VA_ARGS__; }, __LINE__)

void hasVolume(const TopoDS_Shape& solid, double expected, int line) {
    validateSolid(solid);
    const double volume = solidVolume(solid);
    check(std::fabs(volume - expected) <= 1e-5 * expected,
          "volume " + std::to_string(volume) + " instead of " + std::to_string(expected), line);
}
#define HAS_VOLUME(solid, expected) hasVolume(solid, expected, __LINE__)

// OCCT finished, because the raw helpers throw otherwise, and calls it valid.
TopoDS_Shape believed(const TopoDS_Shape& result) {
    validateSolid(result);
    return result;
}

void loosenOneVertex(const TopoDS_Shape& solid) {
    const TopoDS_Vertex vertex = TopoDS::Vertex(TopExp_Explorer(solid, TopAbs_VERTEX).Current());
    BRep_Builder().UpdateVertex(vertex, 0.02);
    CHECK(BRep_Tool::Tolerance(vertex) == 0.02);
}

const char* const kNoCavity = "the walls leave no cavity";
const char* const kLoose = "a corner is less exact than 0.01 mm";
const char* const kCrosses = "the result crosses itself";

// --- Shell -------------------------------------------------------------------

// The box with its vertical edges rounded by 2 mm, all of them or only one.
TopoDS_Shape filletedBox(bool all) {
    const TopoDS_Shape solid = box();
    BRepFilletAPI_MakeFillet fillet(solid);
    std::vector<TopoDS_Edge> added;
    for (TopExp_Explorer edge(solid, TopAbs_EDGE); edge.More(); edge.Next()) {
        gp_Pnt ends[2];
        int count = 0;
        for (TopExp_Explorer it(edge.Current(), TopAbs_VERTEX); it.More() && count < 2; it.Next()) {
            ends[count++] = BRep_Tool::Pnt(TopoDS::Vertex(it.Current()));
        }
        const bool vertical = std::fabs(ends[0].X() - ends[1].X()) < 1e-9 && std::fabs(ends[0].Y() - ends[1].Y()) < 1e-9;
        bool wanted = vertical && (all || (ends[0].X() < 1e-9 && ends[0].Y() < 1e-9));
        // Each edge belongs to two faces, so the explorer finds it twice.
        for (const TopoDS_Edge& known : added) wanted = wanted && !known.IsSame(edge.Current());
        if (!wanted) continue;
        added.push_back(TopoDS::Edge(edge.Current()));
        fillet.Add(2.0, added.back());
    }
    fillet.Build();
    if (!fillet.IsDone()) throw std::runtime_error("the fillet failed");
    return fillet.Shape();
}

void testShellAccepts() {
    const TopoDS_Shape solid = box();
    const TopoDS_Shape shell = makeShell({solid, {highestFace(solid)}, 2});
    HAS_VOLUME(shell, 40.0 * 30 * 20 - 36.0 * 26 * 18);

    // Thicker walls than the fillet. The cavity has sharp corners.
    const double lost = (4 - kPi) * 2 * 2 / 4 * 20;  // by one fillet
    const TopoDS_Shape one = filletedBox(false), four = filletedBox(true);
    HAS_VOLUME(makeShell({one, {highestFace(one)}, 3}), 24000 - lost - 34.0 * 24 * 17);
    HAS_VOLUME(makeShell({four, {highestFace(four)}, 3}), 24000 - 4 * lost - 34.0 * 24 * 17);
}

void testShellRefusesWrongResults() {
    const TopoDS_Shape solid = box();
    const TopoDS_Face top = highestFace(solid);

    // Walls too thick to leave a cavity: the box comes back unchanged.
    REFUSES(kNoCavity, checkShellResult({solid, {top}, 16}, believed(rawShell(solid, top, 16, true))));
    REFUSES(kNoCavity, makeShell({solid, {top}, 16}));
    // OCCT gives an invalid solid for 15 mm and does not finish 20 mm.
    REFUSES("this solid could not be hollowed", makeShell({solid, {top}, 15}));
    REFUSES("this solid could not be hollowed", makeShell({solid, {top}, 20}));
    REFUSES(kNoCavity, makeShell({solid, {top}, 1e9}));

    // A body from a square to a circle: unchanged, or an exception in some runs.
    const TopoDS_Shape body = rawLoft({rectangle(20, 20, 0), circle(10, gp_Pnt(0, 0, 20))}, false);
    try {
        makeShell({body, {highestFace(body)}, 1});
        CHECK(!"the square to circle shell should be refused");
    } catch (const Refused& refusal) {
        const std::string what = refusal.what();
        check(what.rfind(kNoCavity, 0) == 0 || what.rfind("this solid could not be hollowed", 0) == 0, what, __LINE__);
    }

    // OCCT's default option on a wall thicker than the fillet. Issue #4 reported a
    // vertex tolerance of 4.7 mm for such a box. That did not reproduce with OCCT
    // 8.0.1: the box comes back unchanged. The tolerance limit has its own test.
    const TopoDS_Shape filleted = filletedBox(false);
    const TopoDS_Face opening = highestFace(filleted);
    REFUSES(kNoCavity, checkShellResult({filleted, {opening}, 3}, believed(rawShell(filleted, opening, 3, false))));

    const ShellInput good{solid, {top}, 2};
    const TopoDS_Shape shell = makeShell(good);
    loosenOneVertex(shell);
    REFUSES(kLoose, checkShellResult(good, believed(shell)));
}

void testShellRefusesBadInput() {
    const TopoDS_Shape solid = box();
    const TopoDS_Face top = highestFace(solid);
    // The guarded tool too: the program must keep running after a null face.
    REFUSES("a chosen face is missing", checkShellInput({solid, {TopoDS_Face()}, 2}));
    REFUSES("a chosen face is missing", makeShell({solid, {top, TopoDS_Face()}, 2}));
    REFUSES("choose at least one face to open", makeShell({solid, {}, 2}));
    REFUSES("a chosen face is not part of the solid", makeShell({solid, {highestFace(box())}, 2}));
    REFUSES("the solid is missing", makeShell({TopoDS_Shape(), {top}, 2}));
    const double infinity = std::numeric_limits<double>::infinity();
    for (const double thickness : {0.0, -2.0, infinity, -infinity, std::numeric_limits<double>::quiet_NaN()}) {
        REFUSES("the wall thickness must be above zero", makeShell({solid, {top}, thickness}));
    }
}

// --- Sweep -------------------------------------------------------------------

// Two 50 mm legs with a sharp corner, in degrees.
TopoDS_Wire corner(double degrees) {
    const double angle = degrees * kPi / 180;
    return polyline({gp_Pnt(0, 0, 0), gp_Pnt(0, 0, 50), gp_Pnt(50 * std::sin(angle), 0, 50 + 50 * std::cos(angle))});
}

// Four legs whose end points at the first one and stops this far from its middle.
TopoDS_Wire hookPath(double gap) {
    return polyline({gp_Pnt(0, 0, 0), gp_Pnt(0, 0, 60), gp_Pnt(40, 0, 60), gp_Pnt(40, 0, 30), gp_Pnt(gap, 0, 30)});
}

void testSweepAccepts() {
    const TopoDS_Face round = disc(5);
    const double area = 25 * kPi;
    for (const double degrees : {1.0, 90.0, 120.0}) HAS_VOLUME(makeSweep({round, corner(degrees)}), area * 100);
    HAS_VOLUME(makeSweep({round, bentPath(15)}), area * (80 + 15 * kPi / 2));

    // Walked backwards along its edges, the path is the same.
    const TopoDS_Edge back = TopoDS::Edge(line(gp_Pnt(0, 0, 40), gp_Pnt(0, 0, 0)).Reversed());
    HAS_VOLUME(makeSweep({round, chain({back})}), area * 40);

    // A step that is shorter than the profile is wide. Its slanted cuts are
    // parallel, so the legs stay apart.
    HAS_VOLUME(makeSweep({round, polyline({gp_Pnt(0, 0, 0), gp_Pnt(0, 0, 40), gp_Pnt(3, 0, 40), gp_Pnt(3, 0, 80)})}), area * 83);

    // Its end stops 2 mm short of the first leg.
    HAS_VOLUME(makeSweep({round, hookPath(7)}), area * (60 + 40 + 30 + 33));

    // 30 mm tall, and its legs are only 16 mm apart. They do not touch.
    const TopoDS_Wire hairpin = chain({line(gp_Pnt(0, 0, 0), gp_Pnt(0, 0, 40)), arc(gp_Pnt(8, 0, 40), 8, kPi),
                                       line(gp_Pnt(16, 0, 40), gp_Pnt(16, 0, 0))});
    HAS_VOLUME(makeSweep({face(rectangle(2, 30, 0)), hairpin}), 60 * (80 + 8 * kPi));
}

void testSpring() {
    const SweepInput spring{springSection(4, 1), springPath(4, 10)};
    const TopoDS_Shape solid = makeSweep(spring);
    HAS_VOLUME(solid, kPi * 10 * std::hypot(2 * kPi * kSpringRadius, 4));
    const auto began = std::chrono::steady_clock::now();
    checkSweepInput(spring);
    checkSweepResult(spring, solid);
    const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - began).count();
    std::printf("spring: checks took %.3f s\n", seconds);
    CHECK(seconds < 10);
}

void testSweepRefusesWrongResults() {
    const TopoDS_Face round = disc(5);
    // The default corner mode loses half the volume at 90 degrees.
    for (const double degrees : {1.0, 90.0}) {
        const SweepInput input{round, corner(degrees)};
        REFUSES("the swept volume is wrong",
                checkSweepResult(input, believed(rawSweep(input.path, round, BRepBuilderAPI_Transformed))));
    }
    const SweepInput good{round, bentPath(15)};
    const TopoDS_Shape pipe = makeSweep(good);
    loosenOneVertex(pipe);
    REFUSES(kLoose, checkSweepResult(good, believed(pipe)));
}

void testSweepRefusesContact() {
    // OCCT calls each of these valid, and the volume is right.
    const TopoDS_Wire tight = bentPath(3);
    REFUSES("the path bends too tightly for this profile", checkSweepInput({disc(5), tight}));
    REFUSES("the path bends too tightly for this profile", makeSweep({disc(5), tight}));

    const TopoDS_Wire crossing =
        polyline({gp_Pnt(0, 0, 0), gp_Pnt(0, 0, 60), gp_Pnt(40, 0, 60), gp_Pnt(40, 0, 30), gp_Pnt(-40, 0, 30)});
    REFUSES("the path crosses itself", checkSweepInput({disc(3), crossing}));
    REFUSES("the path crosses itself", makeSweep({disc(3), crossing}));

    // Pitch 1.5 overlaps and pitch 2 just touches.
    for (const double pitch : {1.5, 2.0}) {
        REFUSES("the sweep would touch itself", checkSweepInput({springSection(pitch, 1), springPath(pitch, 3)}));
    }

    REFUSES("a leg of the path is too short for its corner",
            checkSweepInput({disc(5), polyline({gp_Pnt(0, 0, 0), gp_Pnt(0, 0, 40), gp_Pnt(3, 0, 40), gp_Pnt(3, 0, 0)})}));

    // The end runs into the first leg. The quick test has no answer where an end
    // comes close, so the slow one decides.
    const SweepInput hook{disc(5), hookPath(3)};
    checkSweepInput(hook);
    REFUSES(kCrosses, checkSweepResult(hook, believed(rawSweep(hook.path, hook.profile, BRepBuilderAPI_RightCorner))));
    REFUSES(kCrosses, makeSweep(hook));
}

void testSweepRefusesBadInput() {
    const TopoDS_Wire path = bentPath(15);
    REFUSES("the profile is missing", makeSweep({TopoDS_Face(), path}));
    REFUSES("the path is missing", makeSweep({disc(5), TopoDS_Wire()}));
    REFUSES("the profile must be centred on the start of the path",
            makeSweep({face(circle(5, gp_Pnt(1, 0, 0))), path}));
    REFUSES("the profile must be square to the start of the path",
            makeSweep({face(circle(5, gp_Pnt(0, 0, 0), gp_Dir(0, 1, 1))), path}));
    REFUSES("the path must have two ends",
            makeSweep({disc(5), chain({arc(gp_Pnt(20, 0, 0), 20, 2 * kPi)})}));
    BRepBuilderAPI_MakeFace ring(disc(5));
    ring.Add(TopoDS::Wire(circle(3, gp_Pnt(0, 0, 0)).Reversed()));
    REFUSES("the profile must have one outline and no holes", makeSweep({ring.Face(), path}));
    // OCCT makes an invalid solid here.
    const TopoDS_Wire curvedCorner =
        chain({arc(gp_Pnt(30, 0, 0), 30, kPi / 2), line(gp_Pnt(30, 0, 30), gp_Pnt(30, 0, 70))});
    REFUSES("a sharp corner must join two straight legs", makeSweep({disc(5), curvedCorner}));
}

// --- Loft --------------------------------------------------------------------

void testLoftAccepts() {
    HAS_VOLUME(makeLoft({{rectangle(20, 20, 0), rectangle(10, 10, 15)}, true}), 3500);
    HAS_VOLUME(makeLoft({{rectangle(10, 10, 15), rectangle(20, 20, 0)}, true}), 3500);  // downwards
    makeLoft({{circle(5, gp_Pnt(0, 0, 0)), circle(20, gp_Pnt(0, 0, 20)), circle(5, gp_Pnt(0, 0, 40))}, false});
    makeLoft({{circle(10, gp_Pnt(0, 0, 0)), circle(8, gp_Pnt(0, 0, 20), gp_Dir(1, 0, 2))}, true});
}

void testLoftRefusesWrongResults() {
    // The third section lies between the first two, so the body folds back.
    const LoftInput folded{{circle(10, gp_Pnt(0, 0, 0)), circle(6, gp_Pnt(0, 0, 30)), circle(9, gp_Pnt(0, 0, 15))}, true};
    REFUSES("the sections are not in order", checkLoftInput(folded));
    REFUSES("the sections are not in order", makeLoft(folded));
    REFUSES(kCrosses, checkLoftResult(folded, believed(rawLoft(folded.sections, true))));
    // Smooth sides give a negative volume.
    REFUSES("the loft volume is wrong",
            checkLoftResult({folded.sections, false}, believed(rawLoft(folded.sections, false))));
    // Tilted sections have no order that the input check could judge.
    REFUSES(kCrosses, makeLoft({{circle(10, gp_Pnt(0, 0, 0)), circle(6, gp_Pnt(0, 0, 30), gp_Dir(1, 0, 10)),
                                 circle(9, gp_Pnt(0, 0, 15))}, true}));

    const LoftInput good{{rectangle(20, 20, 0), rectangle(10, 10, 15)}, true};
    const TopoDS_Shape solid = makeLoft(good);
    loosenOneVertex(solid);
    REFUSES(kLoose, checkLoftResult(good, believed(solid)));
}

void testLoftRefusesBadInput() {
    // OCCT crashes on one section, so there is no raw result to look at.
    REFUSES("a loft needs at least two sections", makeLoft({{rectangle(20, 20, 0)}, false}));
    REFUSES("a loft needs at least two sections", makeLoft({{}, true}));
    REFUSES("the sections lie in one plane", makeLoft({{rectangle(20, 20, 0), rectangle(10, 10, 0)}, true}));
    REFUSES("a chosen section is missing", makeLoft({{rectangle(20, 20, 0), TopoDS_Wire()}, true}));
    REFUSES("every section must be a closed outline",
            makeLoft({{rectangle(20, 20, 0), polyline({gp_Pnt(0, 0, 9), gp_Pnt(5, 0, 9), gp_Pnt(5, 5, 9)})}, true}));
}

}  // namespace

int main() {
    const std::pair<const char*, void (*)()> tests[] = {
        {"shell accepts", testShellAccepts},
        {"shell refuses wrong results", testShellRefusesWrongResults},
        {"shell refuses bad input", testShellRefusesBadInput},
        {"sweep accepts", testSweepAccepts},
        {"spring", testSpring},
        {"sweep refuses wrong results", testSweepRefusesWrongResults},
        {"sweep refuses contact", testSweepRefusesContact},
        {"sweep refuses bad input", testSweepRefusesBadInput},
        {"loft accepts", testLoftAccepts},
        {"loft refuses wrong results", testLoftRefusesWrongResults},
        {"loft refuses bad input", testLoftRefusesBadInput}};
    for (const auto& [name, run] : tests) {
        try {
            run();
        } catch (const std::exception& error) {
            std::fprintf(stderr, "FAIL %s: %s\n", name, error.what());
            ++failures;
        }
    }
    std::puts(failures == 0 ? "checked: all checks passed" : "checked: FAILED");
    return failures == 0 ? 0 : 1;
}
