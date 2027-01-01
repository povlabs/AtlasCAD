// Times a drag the two ways the core offers: a full solve for every frame, and
// one SketchDrag for all of them. Fails if their geometry differs.
//
//   atlas_drag_benchmark [--frames N]

#include "../tests/drag-sketches.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>

using namespace atlas;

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

bool measure(const char* name, const DragSketch& sketch, int frames) {
    std::size_t values = 0;
    for (const Entity& e : sketch.entities) values += e.kind == EntityKind::Line ? 4 : 3;

    std::vector<Entity> solved = sketch.entities;
    std::unique_ptr<SketchDrag> drag;
    const double setup = milliseconds(
        [&] { drag = std::make_unique<SketchDrag>(sketch.entities, sketch.constraints, sketch.point); });

    std::vector<double> before, after;
    double difference = 0;
    for (int frame = 1; frame <= frames; ++frame) {
        // Small steps along a curve that never repeats, like a finger.
        const double x = sketch.x + 3 * std::sin(0.11 * frame), y = sketch.y + 2 * std::sin(0.17 * frame);
        before.push_back(milliseconds(
            [&] { solved = solveSketch(solved, sketch.constraints, Drag{sketch.point, x, y}).entities; }));
        after.push_back(milliseconds([&] { drag->moveTo(x, y); }));
        for (std::size_t i = 0; i < solved.size(); ++i) {
            for (int k = 0; k < 4; ++k) {
                difference = std::max(difference, std::fabs(solved[i].v[k] - drag->entities()[i].v[k]));
            }
        }
    }
    std::printf("%s: %zu values, %zu constraints, %d frames, setup %.3f ms, before %.3f ms, "
                "after %.3f ms, largest difference %.1e mm\n",
                name, values, sketch.constraints.size(), frames, setup, median(before), median(after),
                difference);
    std::fflush(stdout);
    return difference <= 1e-6;
}

}  // namespace

int main(int argc, char** argv) {
    long frames = 60;
    if (argc == 3 && std::strcmp(argv[1], "--frames") == 0) {
        char* end = nullptr;
        frames = std::strtol(argv[2], &end, 10);
        if (*end != '\0') frames = 0;
    } else if (argc != 1) {
        frames = 0;
    }
    if (frames < 1 || frames > 100000) {
        std::fprintf(stderr, "usage: atlas_drag_benchmark [--frames N]\n");
        return 2;
    }
    try {
        const bool rectangles = measure("20 rectangles", joinedRectangles(20), static_cast<int>(frames));
        const bool chain = measure("200-line chain", staircase(200), static_cast<int>(frames));
        if (rectangles && chain) return 0;
        std::fprintf(stderr, "the two ways gave different geometry\n");
    } catch (const std::exception& error) {
        std::fprintf(stderr, "failed: %s\n", error.what());
    }
    return 1;
}
