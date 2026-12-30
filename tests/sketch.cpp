// Sketch solving through PlaneGCS, checked against hand-derived geometry.

#include "sketch.hpp"

#include <cmath>
#include <cstdio>
#include <functional>
#include <string>

using namespace atlas;

namespace {

int failures = 0;
void check(bool ok, const char* what, int line) {
    if (!ok) {
        std::fprintf(stderr, "FAIL line %d: %s\n", line, what);
        ++failures;
    }
}
#define CHECK(c) check((c), #c, __LINE__)
bool near(double a, double b, double tolerance = 1e-6) { return std::fabs(a - b) <= tolerance; }

Entity line(std::uint32_t id, double x1, double y1, double x2, double y2) {
    return {id, EntityKind::Line, false, {x1, y1, x2, y2}};
}
Entity circle(std::uint32_t id, double x, double y, double r) {
    return {id, EntityKind::Circle, false, {x, y, r, 0}};
}
constexpr Reference kOrigin{0, PointRole::None};
Reference start(std::uint32_t id) { return {id, PointRole::Start}; }
Reference end(std::uint32_t id) { return {id, PointRole::End}; }
Reference center(std::uint32_t id) { return {id, PointRole::Center}; }
Reference whole(std::uint32_t id) { return {id, PointRole::None}; }

// A roughly drawn rectangle, bottom edge first, counter-clockwise.
struct Rectangle {
    std::vector<Entity> entities{line(1, 1, 2, 37, 2.5), line(2, 37, 2.5, 38, 27),
                                 line(3, 38, 27, 0.5, 26), line(4, 0.5, 26, 1, 2)};
    std::vector<SketchConstraint> constraints{
        {1, ConstraintKind::Coincident, end(1), start(2), 0},
        {2, ConstraintKind::Coincident, end(2), start(3), 0},
        {3, ConstraintKind::Coincident, end(3), start(4), 0},
        {4, ConstraintKind::Coincident, end(4), start(1), 0},
        {5, ConstraintKind::Horizontal, whole(1), whole(1), 0},
        {6, ConstraintKind::Vertical, whole(2), whole(2), 0},
        {7, ConstraintKind::Horizontal, whole(3), whole(3), 0},
        {8, ConstraintKind::Vertical, whole(4), whole(4), 0},
    };
};

template <class Error>
bool throws(const std::function<void()>& work) {
    try {
        work();
    } catch (const Error& error) {
        std::printf("rejected: %s\n", error.what());
        return true;
    } catch (...) {
    }
    return false;
}

void testDimensionedRectangle() {
    Rectangle r;
    CHECK(solveSketch(r.entities, r.constraints).degreesOfFreedom == 4);

    r.constraints.push_back({9, ConstraintKind::Coincident, start(1), kOrigin, 0});
    r.constraints.push_back({10, ConstraintKind::Distance, whole(1), whole(1), 40});
    CHECK(solveSketch(r.entities, r.constraints).degreesOfFreedom == 1);
    r.constraints.push_back({11, ConstraintKind::Distance, whole(2), whole(2), 30});

    r.entities.push_back(circle(5, 18, 12, 4));
    r.constraints.push_back({12, ConstraintKind::Diameter, whole(5), whole(5), 10});
    r.constraints.push_back({13, ConstraintKind::DistanceX, kOrigin, center(5), 20});
    r.constraints.push_back({14, ConstraintKind::DistanceY, kOrigin, center(5), 15});
    const SketchSolution s = solveSketch(r.entities, r.constraints);
    CHECK(s.degreesOfFreedom == 0);
    CHECK(s.redundant.empty());
    const double expected[4][4] = {{0, 0, 40, 0}, {40, 0, 40, 30}, {40, 30, 0, 30}, {0, 30, 0, 0}};
    for (int i = 0; i < 4; ++i) {
        for (int k = 0; k < 4; ++k) {
            CHECK(near(s.entities[i].v[k], expected[i][k]));
        }
    }
    CHECK(near(s.entities[4].v[0], 20) && near(s.entities[4].v[1], 15) && near(s.entities[4].v[2], 5));

    // Editing a dimension moves only what it must.
    r.entities = s.entities;
    r.constraints[9].value = 65.5;
    const SketchSolution wide = solveSketch(r.entities, r.constraints);
    CHECK(near(wide.entities[1].v[0], 65.5) && near(wide.entities[1].v[3], 30));
    CHECK(near(wide.entities[4].v[0], 20));

    // Repeats give identical numbers.
    for (int i = 0; i < 10; ++i) {
        const SketchSolution again = solveSketch(r.entities, r.constraints);
        for (std::size_t e = 0; e < again.entities.size(); ++e) {
            for (int k = 0; k < 4; ++k) {
                CHECK(again.entities[e].v[k] == wide.entities[e].v[k]);
            }
        }
    }
}

void testConflictAndRedundancy() {
    Rectangle r;
    r.constraints.push_back({10, ConstraintKind::Distance, whole(1), whole(1), 40});
    r.constraints.push_back({11, ConstraintKind::Distance, whole(3), whole(3), 40});
    const SketchSolution s = solveSketch(r.entities, r.constraints);
    CHECK(!s.redundant.empty());

    r.constraints.back().value = 41;
    try {
        solveSketch(r.entities, r.constraints);
        CHECK(!"expected a conflict");
    } catch (const SketchConflict& conflict) {
        bool named = false;
        for (const std::uint32_t id : conflict.constraints) {
            named = named || id == 10 || id == 11;
        }
        CHECK(named);
    }
}

void testRelations() {
    // An equilateral triangle from equal sides.
    const std::vector<Entity> sides{line(1, 0, 0, 9, 1), line(2, 9, 1, 5, 8), line(3, 5, 8, 0, 0)};
    const std::vector<SketchConstraint> triangle{
        {1, ConstraintKind::Coincident, end(1), start(2), 0},
        {2, ConstraintKind::Coincident, end(2), start(3), 0},
        {3, ConstraintKind::Coincident, end(3), start(1), 0},
        {4, ConstraintKind::Equal, whole(1), whole(2), 0},
        {5, ConstraintKind::Equal, whole(2), whole(3), 0},
        {6, ConstraintKind::Distance, whole(1), whole(1), 10},
        {7, ConstraintKind::Coincident, start(1), kOrigin, 0},
        {8, ConstraintKind::Horizontal, whole(1), whole(1), 0}};
    const SketchSolution t = solveSketch(sides, triangle);
    CHECK(t.degreesOfFreedom == 0);
    CHECK(near(t.entities[1].v[2], 5) && near(t.entities[1].v[3], std::sqrt(75.0)));

    // Tangency and point-to-line distance keep the side they start on.
    for (const double side : {1.0, -1.0}) {
        const SketchSolution s = solveSketch(
            {line(1, 0, 0, 30, 0), circle(2, 10, 6 * side, 2), circle(3, 20, 9 * side, 2)},
            {{1, ConstraintKind::Horizontal, whole(1), whole(1), 0},
             {2, ConstraintKind::Coincident, start(1), kOrigin, 0},
             {3, ConstraintKind::Diameter, whole(2), whole(2), 8},
             {4, ConstraintKind::Tangent, whole(1), whole(2), 0},
             {5, ConstraintKind::Distance, center(3), whole(1), 12},
             {6, ConstraintKind::Equal, whole(2), whole(3), 0}});
        CHECK(near(s.entities[1].v[1], 4 * side));
        CHECK(near(s.entities[2].v[1], 12 * side) && near(s.entities[2].v[2], 4));
    }

    const SketchSolution p = solveSketch(
        {line(1, 0, 0, 10, 3), line(2, 1, 5, 9, 9), line(3, 0, 0, -2, 7), circle(4, 0, 0, 6)},
        {{1, ConstraintKind::Parallel, whole(1), whole(2), 0},
         {2, ConstraintKind::Perpendicular, whole(1), whole(3), 0},
         {3, ConstraintKind::PointOn, end(3), whole(4), 0},
         {4, ConstraintKind::PointOn, start(2), whole(3), 0}});
    const auto& e = p.entities;
    CHECK(near(std::hypot(e[2].v[2] - e[3].v[0], e[2].v[3] - e[3].v[1]), e[3].v[2]));
}

void testDrag() {
    Rectangle r;
    r.constraints.push_back({9, ConstraintKind::Coincident, start(1), kOrigin, 0});
    r.constraints.push_back({10, ConstraintKind::Distance, whole(1), whole(1), 40});
    const SketchSolution s = solveSketch(solveSketch(r.entities, r.constraints).entities,
                                         r.constraints, Drag{end(2), 55, 21});
    CHECK(near(s.entities[1].v[2], 40));  // the width is fixed
    CHECK(near(s.entities[1].v[3], 21, 1e-3));
    const SketchSolution free = solveSketch({circle(1, 3, 4, 5)}, {}, Drag{center(1), -7, 8});
    CHECK(near(free.entities[0].v[0], -7) && near(free.entities[0].v[1], 8));
    CHECK(near(free.entities[0].v[2], 5) && free.degreesOfFreedom == 3);
}

// Geometry where the equations cannot see their own solution. Found by Codex.
void testSingularStarts() {
    const std::vector<Entity> level{line(1, 0, 0, 10, 0)};
    const auto rules = [](double dx) {
        return std::vector<SketchConstraint>{{1, ConstraintKind::Distance, whole(1), whole(1), 10},
                                             {2, ConstraintKind::DistanceX, start(1), end(1), dx}};
    };
    const SketchSolution sloped = solveSketch(level, rules(8));
    const double* v = sloped.entities[0].v;
    CHECK(near(v[2] - v[0], 8) && near(std::fabs(v[3] - v[1]), 6));
    CHECK(sloped.degreesOfFreedom == 2 && sloped.redundant.empty());
    const SketchSolution flat = solveSketch(level, rules(10));
    CHECK(flat.degreesOfFreedom == 2 && flat.redundant.empty());
    CHECK(throws<SketchConflict>([&] { solveSketch(level, rules(11)); })
          || throws<std::runtime_error>([&] { solveSketch(level, rules(11)); }));

    // Long lines are held to the same distance as short ones.
    const SketchSolution parallel = solveSketch({line(1, 0, 0, 2000, 0), line(2, 0, 5, 2000, 5.0001)},
                                                {{1, ConstraintKind::Parallel, whole(1), whole(2), 0}});
    const auto& e = parallel.entities;
    const double opening = (e[0].v[3] - e[0].v[1]) * 1.0 - (e[1].v[3] - e[1].v[1]);
    CHECK(near(opening, 0, 1e-6));
}

void testInvalidInput() {
    using Invalid = std::invalid_argument;
    const Rectangle r;
    const auto with = [&](SketchConstraint c) {
        auto all = r.constraints;
        all.push_back(c);
        return [&r, all] { solveSketch(r.entities, all); };
    };
    CHECK(throws<Invalid>([] { solveSketch({line(0, 0, 0, 1, 1)}, {}); }));
    CHECK(throws<Invalid>([] { solveSketch({line(1, 0, 0, 1, 1), circle(1, 0, 0, 1)}, {}); }));
    CHECK(throws<Invalid>([] { solveSketch({line(1, 2, 2, 2, 2)}, {}); }));
    CHECK(throws<Invalid>([] { solveSketch({circle(1, 0, 0, -1)}, {}); }));
    CHECK(throws<Invalid>([] { solveSketch({circle(1, NAN, 0, 1)}, {}); }));
    CHECK(throws<Invalid>(with({20, ConstraintKind::Distance, whole(9), whole(9), 5})));
    CHECK(throws<Invalid>(with({20, ConstraintKind::Distance, whole(1), whole(1), 0})));
    CHECK(throws<Invalid>(with({20, ConstraintKind::Distance, whole(1), whole(1), INFINITY})));
    CHECK(throws<Invalid>(with({20, ConstraintKind::Diameter, whole(1), whole(1), 5})));
    CHECK(throws<Invalid>(with({20, ConstraintKind::Coincident, center(1), start(2), 0})));
    CHECK(throws<Invalid>(with({20, ConstraintKind::Coincident, start(1), start(1), 0})));
    CHECK(throws<Invalid>(with({20, static_cast<ConstraintKind>(99), whole(1), whole(1), 0})));
    CHECK(throws<Invalid>([] { solveSketch({circle(1, 0, 0, 1)}, {}, Drag{kOrigin, 1, 1}); }));
    CHECK(throws<Invalid>(with({8, ConstraintKind::Distance, whole(1), whole(1), 5})));  // repeated ID
    const SketchSolution empty = solveSketch({}, {});
    CHECK(empty.entities.empty() && empty.degreesOfFreedom == 0);
}

}  // namespace

int main() {
    try {
        testDimensionedRectangle();
        testConflictAndRedundancy();
        testRelations();
        testDrag();
        testSingularStarts();
        testInvalidInput();
    } catch (const std::exception& error) {
        std::fprintf(stderr, "FAIL unexpected: %s\n", error.what());
        return 1;
    }
    std::puts(failures == 0 ? "sketch: all checks passed" : "sketch: FAILED");
    return failures == 0 ? 0 : 1;
}
