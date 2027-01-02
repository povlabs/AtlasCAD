// Times the checks around shell, sweep and loft beside OCCT's own work, and a
// rebuild of the bearing flange for scale. The flange calls none of the checks.
// Each number is the median of the runs.
//
//   atlas_check_benchmark [--runs N]

#include "../tests/check-shapes.hpp"
#include "../tests/flange-part.hpp"

#include "checked.hpp"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>

using namespace atlas;
using namespace shapes;

namespace {

template <class Work>
double milliseconds(const Work& work) {
    const auto began = std::chrono::steady_clock::now();
    work();
    return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - began).count();
}

double median(std::vector<double> times) {
    std::sort(times.begin(), times.end());
    const std::size_t half = times.size() / 2;
    return times.size() % 2 == 1 ? times[half] : (times[half - 1] + times[half]) / 2;
}

// OCCT is called directly, with the options of the guarded tools.
template <class Tool, class Checks>
void measure(const char* name, int runs, const Tool& tool, const Checks& checks) {
    std::vector<double> occt, checking;
    for (int run = 0; run < runs; ++run) {
        TopoDS_Shape result;
        occt.push_back(milliseconds([&] { result = tool(); }));
        checking.push_back(milliseconds([&] { checks(result); }));
    }
    std::printf("%s: occt %.3f ms, checks %.3f ms\n", name, median(occt), median(checking));
    std::fflush(stdout);
}

void measureSweep(const char* name, int runs, const SweepInput& input) {
    measure(name, runs, [&] { return rawSweep(input.path, input.profile, BRepBuilderAPI_RightCorner); },
            [&](const TopoDS_Shape& result) {
                checkSweepInput(input);
                checkSweepResult(input, result);
            });
}

void measureAll(int runs) {
    const TopoDS_Shape solid = box();
    const ShellInput shell{solid, {highestFace(solid)}, 2};
    measure("shell", runs, [&] { return rawShell(solid, shell.openings.front(), shell.thickness, true); },
            [&](const TopoDS_Shape& result) {
                checkShellInput(shell);
                checkShellResult(shell, result);
            });
    measureSweep("bent sweep", runs, {disc(5), bentPath(15)});
    measureSweep("spring", runs, {springSection(4, 1), springPath(4, 10)});
    const LoftInput loft{{rectangle(20, 20, 0), rectangle(10, 10, 15)}, true};
    measure("loft", runs, [&] { return rawLoft(loft.sections, loft.ruled); },
            [&](const TopoDS_Shape& result) {
                checkLoftInput(loft);
                checkLoftResult(loft, result);
            });

    std::vector<double> rebuilds;
    for (int run = 0; run < runs; ++run) rebuilds.push_back(milliseconds([] { buildPart(flangeFeatures()); }));
    std::printf("flange: rebuild %.3f ms\n", median(rebuilds));
}

}  // namespace

int main(int argc, char** argv) {
    long runs = 9;
    if (argc == 3 && std::strcmp(argv[1], "--runs") == 0) {
        char* end = nullptr;
        runs = std::strtol(argv[2], &end, 10);
        if (*end != '\0') runs = 0;
    } else if (argc != 1) {
        runs = 0;
    }
    if (runs < 1 || runs > 1000) {
        std::fprintf(stderr, "usage: atlas_check_benchmark [--runs N]\n");
        return 2;
    }
    try {
        measureAll(static_cast<int>(runs));
        return 0;
    } catch (const std::exception& error) {
        std::fprintf(stderr, "failed: %s\n", error.what());
    }
    return 1;
}
