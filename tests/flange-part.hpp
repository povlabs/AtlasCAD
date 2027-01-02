#pragma once

// The bearing flange of the app's demo (apple/AtlasCAD/App/Demo.swift), feature
// by feature: an 80 x 50 x 12 plate, a boss of 36 mm, a bore of 20 mm and two
// bolt holes of 8 mm. Shared by the flange test and the check benchmark.

#include "part.hpp"

#include <vector>

inline std::vector<atlas::Feature> flangeFeatures() {
    using namespace atlas;
    const auto line = [](std::uint32_t id, double x1, double y1, double x2, double y2) {
        return Entity{id, EntityKind::Line, false, {x1, y1, x2, y2}};
    };
    const auto circle = [](std::uint32_t id, double x, double radius) {
        return Entity{id, EntityKind::Circle, false, {x, 0, radius, 0}};
    };
    const FaceName plateTop{1, FaceRole::EndCap, 0}, bossTop{2, FaceRole::EndCap, 0};
    return {{1, Operation::Add, Extent::OneSide, false, 12, BasePlane::XY, {},
             {line(1, -40, -25, 40, -25), line(2, 40, -25, 40, 25), line(3, 40, 25, -40, 25), line(4, -40, 25, -40, -25)}},
            {2, Operation::Add, Extent::OneSide, false, 18, BasePlane::Face, plateTop, {circle(1, 0, 18)}},
            {3, Operation::Cut, Extent::ThroughAll, false, 0, BasePlane::Face, bossTop, {circle(1, 0, 10)}},
            {4, Operation::Cut, Extent::ThroughAll, false, 0, BasePlane::Face, plateTop, {circle(1, -30, 4), circle(2, 30, 4)}}};
}
