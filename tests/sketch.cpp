// Sketch solving through PlaneGCS, checked against hand-derived geometry.

#include "sketch.hpp"

#include "drag-sketches.hpp"

#include <algorithm>
#include <chrono>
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
    CHECK(near(free.entities[0].v[2], 5));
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

    // The answer does not depend on size, and unrelated geometry never moves.
    for (const double size : {1000.0, 10.0, 1.0, 0.1, 0.01}) {
        const std::vector<Entity> both{line(1, 0, 0, size, 0), circle(2, 100, 100, 50)};
        for (const double share : {0.8, 1.0}) {
            std::vector<SketchConstraint> two{{1, ConstraintKind::Distance, whole(1), whole(1), size},
                                              {2, ConstraintKind::DistanceX, start(1), end(1), size * share}};
            const SketchSolution s = solveSketch(both, two);
            CHECK(s.degreesOfFreedom == 5 && s.redundant.empty());
            CHECK(s.entities[1].v[0] == 100 && s.entities[1].v[1] == 100 && s.entities[1].v[2] == 50);
            // An exact repeat is implied, and it is the repeat that is named.
            two.push_back({3, ConstraintKind::DistanceX, start(1), end(1), size * share});
            const SketchSolution repeated = solveSketch(both, two);
            CHECK(repeated.degreesOfFreedom == 5);
            CHECK(repeated.redundant == std::vector<std::uint32_t>{3});
        }
    }

    // Several repeats at once, and several consequences at once, at every size.
    for (const double size : {2000.0, 100.0, 1.0, 0.05}) {
        const SketchSolution twice = solveSketch(
            {line(1, 0, 0, size, 0)}, {{1, ConstraintKind::Distance, whole(1), whole(1), size},
                                       {2, ConstraintKind::DistanceX, start(1), end(1), size},
                                       {3, ConstraintKind::Distance, whole(1), whole(1), size},
                                       {4, ConstraintKind::DistanceX, start(1), end(1), size}});
        CHECK(twice.degreesOfFreedom == 2);
        CHECK(twice.redundant == (std::vector<std::uint32_t>{4, 3}));

        Rectangle r;
        for (Entity& e : r.entities) {
            for (double& number : e.v) number *= size / 40;
        }
        r.constraints.push_back({9, ConstraintKind::Distance, whole(1), whole(1), size});
        r.constraints.push_back({10, ConstraintKind::Distance, whole(2), whole(2), size});
        CHECK(solveSketch(r.entities, r.constraints).degreesOfFreedom == 2);
        r.constraints.push_back({11, ConstraintKind::Equal, whole(1), whole(2), 0});
        r.constraints.push_back({12, ConstraintKind::Parallel, whole(1), whole(3), 0});
        r.constraints.push_back({13, ConstraintKind::Distance, whole(3), whole(3), size});
        const SketchSolution square = solveSketch(r.entities, r.constraints);
        CHECK(square.degreesOfFreedom == 2);
        CHECK(square.redundant == (std::vector<std::uint32_t>{13, 12, 11}));
    }

    // Long lines are held to the same distance as short ones.
    const SketchSolution parallel = solveSketch({line(1, 0, 0, 2000, 0), line(2, 0, 5, 2000, 5.0001)},
                                                {{1, ConstraintKind::Parallel, whole(1), whole(2), 0}});
    const auto& e = parallel.entities;
    const double opening = (e[0].v[3] - e[0].v[1]) * 1.0 - (e[1].v[3] - e[1].v[1]);
    CHECK(near(opening, 0, 1e-6));
}

// The sketches of the #5 report. Each answer is worked out by hand.
struct FreeCase {
    const char* name;
    std::vector<Entity> entities;
    std::vector<SketchConstraint> constraints;
    int freedom;
    std::vector<std::uint32_t> free;  // FreePart bits, in entity order
    std::size_t repeats = 0;          // constraints that others imply

    std::uint32_t add(Entity e) {
        e.id = static_cast<std::uint32_t>(entities.size()) + 1;
        entities.push_back(e);
        return e.id;
    }
    void rule(ConstraintKind kind, Reference a, Reference b, double value = 0) {
        constraints.push_back({static_cast<std::uint32_t>(constraints.size()) + 1, kind, a, b, value});
    }
    void size(std::uint32_t id, double value) { rule(ConstraintKind::Distance, whole(id), whole(id), value); }
    // Bottom, right, top, left. Returns the bottom; the others follow. No sizes.
    std::uint32_t rectangle(double x, double y, double w, double h) {
        const std::uint32_t first = add(line(0, x, y, x + w, y));
        add(line(0, x + w, y, x + w, y + h));
        add(line(0, x + w, y + h, x, y + h));
        add(line(0, x, y + h, x, y));
        for (std::uint32_t i = 0; i < 4; ++i) {
            rule(ConstraintKind::Coincident, end(first + i), start(first + (i + 1) % 4));
            rule(i % 2 == 0 ? ConstraintKind::Horizontal : ConstraintKind::Vertical, whole(first + i), whole(first + i));
        }
        return first;
    }
    // Three lines joined end to end, with sides of 30, 40 and 50 from the origin.
    void triangle() {
        add(line(0, 0, 0, 30, 0));
        add(line(0, 30, 0, 30, 40));
        add(line(0, 30, 40, 0, 0));
        for (std::uint32_t i = 1; i <= 3; ++i) {
            rule(ConstraintKind::Coincident, end(i), start(i % 3 + 1));
            size(i, 20 + 10.0 * i);
        }
        rule(ConstraintKind::Coincident, start(1), kOrigin);
    }
};

constexpr std::uint32_t kEnds = FreeStart | FreeEnd;
constexpr std::uint32_t kCircle = FreeCenter | FreeRadius;

// Solves without a drag and checks freedom, free parts and repeats.
void checkFree(const FreeCase& c, const char* drawn) {
    const SketchSolution s = solveSketch(c.entities, c.constraints);
    const bool same = s.degreesOfFreedom == c.freedom && s.free == c.free && s.redundant.size() == c.repeats;
    if (!same) {
        std::fprintf(stderr, "%s, %s: freedom %d, %zu repeats, free", c.name, drawn, s.degreesOfFreedom,
                     s.redundant.size());
        for (const std::uint32_t parts : s.free) std::fprintf(stderr, " %u", parts);
        std::fprintf(stderr, "\n");
    }
    CHECK(same);
    const bool any = std::any_of(s.free.begin(), s.free.end(), [](std::uint32_t parts) { return parts != 0; });
    CHECK(any == (s.degreesOfFreedom > 0));
}

// As given, and drawn a little off so that the solver has to move it.
void checkFree(const FreeCase& c) {
    checkFree(c, "exact");
    FreeCase rough = c;
    double phase = 0;
    for (Entity& e : rough.entities) {
        const double size = e.kind == EntityKind::Line ? std::hypot(e.v[2] - e.v[0], e.v[3] - e.v[1]) : e.v[2];
        for (int i = 0; i < (e.kind == EntityKind::Line ? 4 : 3); ++i) e.v[i] += 0.01 * size * std::sin(phase += 1.3);
    }
    checkFree(rough, "rough");
}

void testDefinedSketchesHaveNothingFree() {
    const auto sized = [](const char* name) {  // 100 x 60 on the origin
        FreeCase c{name, {}, {}, 0, {0, 0, 0, 0}};
        c.rectangle(0, 0, 100, 60);
        c.rule(ConstraintKind::Coincident, start(1), kOrigin);
        c.size(1, 100);
        c.size(2, 60);
        return c;
    };
    checkFree(sized("rectangle"));

    FreeCase hole = sized("hole at the crossing of the diagonals");
    hole.add(line(0, 0, 0, 100, 60));
    hole.add(line(0, 100, 0, 0, 60));
    hole.add(circle(0, 50, 30, 10));
    hole.rule(ConstraintKind::Coincident, start(5), start(1));
    hole.rule(ConstraintKind::Coincident, end(5), start(3));
    hole.rule(ConstraintKind::Coincident, start(6), start(2));
    hole.rule(ConstraintKind::Coincident, end(6), start(4));
    hole.rule(ConstraintKind::PointOn, center(7), whole(5));
    hole.rule(ConstraintKind::PointOn, center(7), whole(6));
    hole.rule(ConstraintKind::Diameter, whole(7), whole(7), 20);
    hole.free.resize(7);
    checkFree(hole);

    FreeCase triangle{"triangle 30-40-50", {}, {}, 0, {0, 0, 0}};
    triangle.triangle();
    triangle.rule(ConstraintKind::Horizontal, whole(1), whole(1));
    checkFree(triangle);

    // The circle carries the width over to the height.
    FreeCase touching{"circle touching a square", {}, {}, 0, {0, 0, 0, 0, 0}};
    touching.rectangle(0, 0, 50, 50);
    touching.add(circle(0, 25, 25, 25));
    touching.rule(ConstraintKind::Coincident, start(1), kOrigin);
    touching.size(1, 50);
    for (std::uint32_t i = 1; i <= 4; ++i) touching.rule(ConstraintKind::Tangent, whole(i), whole(5));
    checkFree(touching);

    // Five sketches that repeat something.
    FreeCase widths = sized("both widths");
    widths.size(3, 100);
    widths.repeats = 1;
    checkFree(widths);

    FreeCase parallel = sized("opposite sides also parallel");
    parallel.rule(ConstraintKind::Parallel, whole(1), whole(3));
    parallel.repeats = 1;
    checkFree(parallel);

    FreeCase twice = sized("two repeats in one rectangle");
    twice.size(3, 100);
    twice.size(4, 60);
    twice.repeats = 2;
    checkFree(twice);

    FreeCase apart = sized("one repeat in each of two rectangles");
    apart.size(3, 100);
    const std::uint32_t second = apart.rectangle(150, 20, 40, 30);
    apart.rule(ConstraintKind::DistanceX, kOrigin, start(second), 150);
    apart.rule(ConstraintKind::DistanceY, kOrigin, start(second), 20);
    apart.size(second, 40);
    apart.size(second + 1, 30);
    apart.size(second + 3, 30);
    apart.repeats = 2;
    apart.free.resize(8);
    checkFree(apart);

    FreeCase height = touching;
    height.name = "inscribed circle and repeated height";
    height.size(2, 50);
    height.repeats = 1;
    checkFree(height);
}

void testLooseParts() {
    FreeCase tilting{"triangle without a level base", {}, {}, 1, {FreeEnd, kEnds, FreeStart}};
    tilting.triangle();
    checkFree(tilting);

    FreeCase open{"rectangle without a height", {}, {}, 1, {0, FreeEnd, kEnds, FreeStart}};
    open.rectangle(0, 0, 100, 60);
    open.rule(ConstraintKind::Coincident, start(1), kOrigin);
    open.size(1, 100);
    checkFree(open);

    FreeCase loose = open;
    loose.name = "defined rectangle and a loose circle";
    loose.size(2, 60);
    loose.add(circle(0, 150, 20, 8));
    loose.freedom = 3;
    loose.free = {0, 0, 0, 0, kCircle};
    checkFree(loose);

    FreeCase turning{"line of length 50", {}, {}, 1, {FreeEnd}};
    turning.add(line(0, 0, 0, 40, 30));
    turning.size(1, 50);
    turning.rule(ConstraintKind::Coincident, start(1), kOrigin);
    checkFree(turning);

    // A repeat does not hide what is loose.
    FreeCase repeated = open;
    repeated.name = "rectangle without a height, width repeated";
    repeated.size(3, 100);
    repeated.repeats = 1;
    checkFree(repeated);

    CHECK(solveSketch({}, {}).free.empty());
    CHECK(solveSketch(open.entities, open.constraints, Drag{end(2), 100, 70}).free.empty());
}

// Poses where different equations look alike, so the solver's own list of free
// values is too long.
void testSingularFreeParts() {
    for (const double size : {1e4, 100.0, 1.0, 0.05}) {
        FreeCase level{"level line with two lengths", {}, {}, 0, {0}};
        level.add(line(0, 0, 0, size, 0));
        level.size(1, size);
        level.rule(ConstraintKind::DistanceX, start(1), end(1), size);
        FreeCase adrift = level;
        level.rule(ConstraintKind::Coincident, start(1), kOrigin);
        checkFree(level);
        adrift.name = "the same line adrift";
        adrift.freedom = 2;
        adrift.free = {kEnds};
        checkFree(adrift);

        // The same with something loose hanging from its end.
        level.name = "level line and a loose one joined to it";
        level.add(line(0, size, 0, size * 1.5, size));
        level.rule(ConstraintKind::Coincident, end(1), start(2));
        level.freedom = 2;
        level.free = {0, FreeEnd};
        checkFree(level);
    }

    // Circle 1 on the origin with a given diameter and circle 2 level with it at
    // a given distance. Two lines touch both circles and end on them.
    for (const double scale : {10.0, 1.0, 0.1}) {
        for (const double radius : {10.0, 10.0001, 14.0}) {
            FreeCase slot{"slot", {}, {}, 1, {0, FreeRadius, kEnds, kEnds}};
            slot.add(circle(0, 0, 0, 10 * scale));
            slot.add(circle(0, 60 * scale, 0, radius * scale));
            slot.add(line(0, 0, 10 * scale, 60 * scale, radius * scale));
            slot.add(line(0, 0, -10 * scale, 60 * scale, -radius * scale));
            slot.rule(ConstraintKind::Coincident, center(1), kOrigin);
            slot.rule(ConstraintKind::Diameter, whole(1), whole(1), 20 * scale);
            slot.rule(ConstraintKind::Horizontal, center(1), center(2));
            slot.rule(ConstraintKind::Distance, center(1), center(2), 60 * scale);
            for (const std::uint32_t side : {3u, 4u}) {
                slot.rule(ConstraintKind::Tangent, whole(side), whole(1));
                slot.rule(ConstraintKind::Tangent, whole(side), whole(2));
                slot.rule(ConstraintKind::PointOn, start(side), whole(1));
                slot.rule(ConstraintKind::PointOn, end(side), whole(2));
            }
            checkFree(slot);
            slot.name = "slot with equal circles";
            slot.entities[1].v[2] = 10 * scale;
            slot.rule(ConstraintKind::Equal, whole(1), whole(2));
            slot.freedom = 0;
            slot.free = {0, 0, 0, 0};
            checkFree(slot);
        }
    }
}

// A grid of joined rectangles, and many loose lines, stay quick to drag.
void testDragTime() {
    std::vector<Entity> entities;
    std::vector<SketchConstraint> rules;
    std::uint32_t id = 1;
    const auto rule = [&](ConstraintKind kind, Reference a, Reference b) { rules.push_back({id++, kind, a, b, 0}); };
    for (int i = 0; i < 300; ++i) {
        const std::uint32_t me = id++;
        entities.push_back(line(me, 0, i, 10, i));
        rule(ConstraintKind::Horizontal, whole(me), whole(me));
    }
    const std::uint32_t loose = entities.front().id;
    for (int r = 0; r < 10; ++r) {  // each rectangle starts at the last one's corner
        const double x = 50 + 10 * r;
        std::uint32_t e[4];
        for (std::uint32_t& one : e) one = id++;
        entities.push_back(line(e[0], x, 0, x + 10, 0));
        entities.push_back(line(e[1], x + 10, 0, x + 10, 10));
        entities.push_back(line(e[2], x + 10, 10, x, 10));
        entities.push_back(line(e[3], x, 10, x, 0));
        for (int i = 0; i < 4; ++i) {
            rule(ConstraintKind::Coincident, end(e[i]), start(e[(i + 1) % 4]));
            rule(i % 2 == 0 ? ConstraintKind::Horizontal : ConstraintKind::Vertical, whole(e[i]), whole(e[i]));
        }
        if (r > 0) rule(ConstraintKind::Coincident, start(e[0]), end(entities[entities.size() - 8].id));
    }
    const std::uint32_t joined = entities[entities.size() - 3].id;
    for (const auto& [entity, name] : {std::pair{loose, "loose"}, {joined, "joined"}}) {
        const auto began = std::chrono::steady_clock::now();
        const SketchSolution s = solveSketch(entities, rules, Drag{end(entity), 70, 31});
        const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - began).count();
        std::printf("drag %s: %.2f ms\n", name, ms);
        CHECK(s.degreesOfFreedom == -1);
        CHECK(ms < 1000);  // only catches a collapse; the printed time is the point
    }
}

double difference(const std::vector<Entity>& a, const std::vector<Entity>& b) {
    double most = a.size() == b.size() ? 0 : HUGE_VAL;
    for (std::size_t i = 0; i < a.size() && i < b.size(); ++i) {
        if (a[i].id != b[i].id || a[i].kind != b[i].kind) return HUGE_VAL;
        for (int k = 0; k < 4; ++k) most = std::max(most, std::fabs(a[i].v[k] - b[i].v[k]));
    }
    return most;
}

// On the origin, 40 wide, free height.
DragSketch fixedWidth() {
    Rectangle r;
    r.constraints.push_back({9, ConstraintKind::Coincident, start(1), kOrigin, 0});
    r.constraints.push_back({10, ConstraintKind::Distance, whole(1), whole(1), 40});
    return {solveSketch(r.entities, r.constraints).entities, r.constraints, end(2), 40, 27};
}

// One session and a full solve for each frame go the same way.
void testSessionMatchesSolve() {
    const DragSketch touching{{line(1, 0, 0, 30, 0), circle(2, 10, 6, 6)},
                              {{1, ConstraintKind::Coincident, start(1), kOrigin, 0},
                               {2, ConstraintKind::Tangent, whole(1), whole(2), 0}},
                              center(2), 10, 6};
#ifdef NDEBUG
    const int rectangles = 20, lines = 60;
#else
    const int rectangles = 4, lines = 12;
#endif
    int number = 0;
    for (DragSketch s : {fixedWidth(), touching, joinedRectangles(rectangles), staircase(lines)}) {
        ++number;
        const Entity loose = circle(900, -50, -60, 7);
        s.entities.insert(s.entities.begin(), loose);
        std::vector<Entity> solved = s.entities;
        SketchDrag drag(s.entities, s.constraints, s.point);
        CHECK(difference(drag.entities(), s.entities) == 0);
        for (int frame = 1; frame <= 25; ++frame) {
            const double x = s.x + 8 * std::sin(0.4 * frame), y = s.y + 5 * std::sin(0.7 * frame);
            solved = solveSketch(solved, s.constraints, Drag{s.point, x, y}).entities;
            const double off = difference(drag.moveTo(x, y), solved);
            if (off > 1e-6) std::fprintf(stderr, "sketch %d, frame %d: %g mm apart\n", number, frame, off);
            CHECK(off <= 1e-6);
            CHECK(difference({drag.entities().front()}, {loose}) == 0);
        }
        CHECK(difference(drag.entities(), s.entities) > 0.1);
    }

    // A rough sketch is solved on its first frame, also where it is not pulled.
    Rectangle r;
    r.entities.push_back(line(5, 100, 0, 110, 3));
    r.constraints.push_back({9, ConstraintKind::Horizontal, whole(5), whole(5), 0});
    SketchDrag rough(r.entities, r.constraints, end(2));
    CHECK(difference(rough.entities(), r.entities) == 0);
    const SketchSolution once = solveSketch(r.entities, r.constraints, Drag{end(2), 45, 30});
    CHECK(difference(rough.moveTo(45, 30), once.entities) <= 1e-6);
}

void testSessionRefusals() {
    const DragSketch s = fixedWidth();
    const auto today = [&](const std::vector<Entity>& from, double x, double y) {
        return solveSketch(from, s.constraints, Drag{s.point, x, y}).entities;
    };
    // A target that would squash the rectangle leaves it where it was.
    SketchDrag drag(s.entities, s.constraints, s.point);
    const std::vector<Entity> good = drag.moveTo(40, 21);
    CHECK(near(good[1].v[3], 21, 1e-3));
    CHECK(difference(today(good, 40, 0), good) == 0);
    CHECK(difference(drag.moveTo(40, 0), good) == 0);
    const std::vector<Entity> next = drag.moveTo(43, 33);
    CHECK(near(next[1].v[3], 33, 1e-3));
    CHECK(difference(next, today(good, 43, 33)) <= 1e-6);

    // A frame that fails is as if it had never been sent.
    SketchDrag spared(s.entities, s.constraints, s.point);
    SketchDrag failing(s.entities, s.constraints, s.point);
    const std::vector<Entity> original = s.entities;
    for (const double height : {21.0, 35.0, 18.0}) {
        spared.moveTo(41, height);
        const std::vector<Entity> held = failing.entities();
        for (const double bad : {static_cast<double>(NAN), static_cast<double>(INFINITY), 2e6}) {
            CHECK(throws<std::invalid_argument>([&] { failing.moveTo(bad, 20); }));
            CHECK(throws<std::invalid_argument>([&] { failing.moveTo(40, bad); }));
            CHECK(difference(failing.entities(), held) == 0);
        }
        CHECK(difference(failing.moveTo(41, height), spared.entities()) == 0);
    }
    CHECK(difference(s.entities, original) == 0);

    using Invalid = std::invalid_argument;
    CHECK(throws<Invalid>([&] { SketchDrag(s.entities, s.constraints, kOrigin); }));
    CHECK(throws<Invalid>([&] { SketchDrag(s.entities, s.constraints, end(99)); }));
    CHECK(throws<Invalid>([&] { SketchDrag(s.entities, s.constraints, center(1)); }));
    CHECK(throws<Invalid>([&] { SketchDrag(s.entities, s.constraints, whole(1)); }));
    std::vector<SketchConstraint> clash = s.constraints;
    clash.push_back({11, ConstraintKind::Distance, whole(3), whole(3), 41});
    CHECK(throws<SketchConflict>([&] { SketchDrag(s.entities, clash, s.point); }));
}

#ifdef NDEBUG
// The kept solver is what makes a drag quick, so this also shows it is kept.
void testSessionTime() {
    struct Case {
        const char* name;
        DragSketch sketch;
        int frames;
        double share;
    };
    for (const Case& c : {Case{"20 rectangles", joinedRectangles(20), 21, 1.0 / 5},
                          Case{"200-line chain", staircase(200), 9, 1.0 / 2}}) {
        const DragSketch& s = c.sketch;
        std::vector<Entity> solved = s.entities;
        SketchDrag drag(s.entities, s.constraints, s.point);
        std::vector<double> before, after;
        const auto timed = [](std::vector<double>& times, const std::function<void()>& work) {
            const auto began = std::chrono::steady_clock::now();
            work();
            times.push_back(std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - began).count());
        };
        for (int frame = 1; frame <= c.frames; ++frame) {
            const double x = s.x + 3 * std::sin(0.3 * frame), y = s.y + 2 * std::sin(0.5 * frame);
            timed(before, [&] { solved = solveSketch(solved, s.constraints, Drag{s.point, x, y}).entities; });
            timed(after, [&] { drag.moveTo(x, y); });
            CHECK(difference(drag.entities(), solved) <= 1e-6);
        }
        const auto median = [](std::vector<double>& times) {
            std::nth_element(times.begin(), times.begin() + times.size() / 2, times.end());
            return times[times.size() / 2];
        };
        const double slow = median(before), quick = median(after);
        std::printf("session %s: %.2f ms before, %.2f ms after\n", c.name, slow, quick);
        CHECK(quick <= c.share * slow);
    }
}
#endif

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
        testDefinedSketchesHaveNothingFree();
        testLooseParts();
        testSingularFreeParts();
        testDragTime();
        testSessionMatchesSolve();
        testSessionRefusals();
#ifdef NDEBUG
        testSessionTime();
#endif
        testInvalidInput();
    } catch (const std::exception& error) {
        std::fprintf(stderr, "FAIL unexpected: %s\n", error.what());
        return 1;
    }
    std::puts(failures == 0 ? "sketch: all checks passed" : "sketch: FAILED");
    return failures == 0 ? 0 : 1;
}
