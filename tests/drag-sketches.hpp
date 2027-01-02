#pragma once

// Large sketches for the drag benchmark and the tests, drawn so that every
// constraint already holds. IDs run from 1.

#include "sketch.hpp"

namespace atlas {

struct DragSketch {
    std::vector<Entity> entities;
    std::vector<SketchConstraint> constraints;
    Reference point;  // the one to pull
    double x, y;      // where it starts

    std::uint32_t line(double x1, double y1, double x2, double y2) {
        const auto id = static_cast<std::uint32_t>(entities.size()) + 1;
        entities.push_back({id, EntityKind::Line, false, {x1, y1, x2, y2}});
        return id;
    }
    void rule(ConstraintKind kind, Reference a, Reference b, double value = 0) {
        constraints.push_back({static_cast<std::uint32_t>(constraints.size()) + 1, kind, a, b, value});
    }
};

// Rectangles of 10 x 10, each joined at its first corner to the second corner of
// the one before. Pulls the far top corner of the last one.
inline DragSketch joinedRectangles(int count) {
    DragSketch s{};
    std::uint32_t last = 0;  // bottom line of the previous rectangle
    for (int r = 0; r < count; ++r) {
        const double x = 10.0 * r;
        const std::uint32_t e[4] = {s.line(x, 0, x + 10, 0), s.line(x + 10, 0, x + 10, 10),
                                    s.line(x + 10, 10, x, 10), s.line(x, 10, x, 0)};
        for (int i = 0; i < 4; ++i) {
            s.rule(ConstraintKind::Coincident, {e[i], PointRole::End}, {e[(i + 1) % 4], PointRole::Start});
            s.rule(i % 2 == 0 ? ConstraintKind::Horizontal : ConstraintKind::Vertical,
                   {e[i], PointRole::None}, {e[i], PointRole::None});
        }
        if (last != 0) s.rule(ConstraintKind::Coincident, {e[0], PointRole::Start}, {last, PointRole::End});
        last = e[0];
        s.point = {e[1], PointRole::End};
    }
    s.x = 10.0 * count;
    s.y = 10;
    return s;
}

// A staircase of 5 mm lines, alternately level and upright, joined end to end.
// Every line has a length except the 1st, 4th, 7th and so on. Pulls its far end.
inline DragSketch staircase(int count) {
    DragSketch s{};
    double x = 0, y = 0;
    for (int i = 0; i < count; ++i) {
        const bool level = i % 2 == 0;
        const double fromX = x, fromY = y;
        (level ? x : y) += 5;
        const std::uint32_t id = s.line(fromX, fromY, x, y);
        const Reference whole{id, PointRole::None};
        if (i > 0) s.rule(ConstraintKind::Coincident, {id - 1, PointRole::End}, {id, PointRole::Start});
        s.rule(level ? ConstraintKind::Horizontal : ConstraintKind::Vertical, whole, whole);
        if (i % 3 != 0) s.rule(ConstraintKind::Distance, whole, whole, 5);
        s.point = {id, PointRole::End};
    }
    s.x = x;
    s.y = y;
    return s;
}

}  // namespace atlas
