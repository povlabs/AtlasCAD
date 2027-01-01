#pragma once

// 2D sketches: entities, constraints and solving. Lengths are millimetres in
// the sketch plane. Holds no OCCT or solver types.

#include <cstdint>
#include <memory>
#include <optional>
#include <stdexcept>
#include <vector>

namespace atlas {

enum class EntityKind { Line = 1, Circle = 2 };

struct Entity {
    std::uint32_t id;  // unique in its sketch; 0 is the sketch origin
    EntityKind kind;
    bool construction;  // guides only, never part of a profile
    double v[4];        // line: x1 y1 x2 y2; circle: cx cy radius, unused
};

enum class PointRole { None = 0, Start = 1, End = 2, Center = 3 };

struct Reference {
    std::uint32_t entity;
    PointRole point;  // None means the whole curve; ignored for the origin
};

enum class ConstraintKind {
    Coincident = 1,     // point a, point b
    Horizontal = 2,     // line a, or points a and b
    Vertical = 3,       // line a, or points a and b
    Parallel = 4,       // line a, line b
    Perpendicular = 5,  // line a, line b
    Equal = 6,          // two lines or two circles
    PointOn = 7,        // point a, curve b
    Tangent = 8,        // line a, circle b
    Distance = 9,       // line a; points a and b; or point a and line b
    DistanceX = 10,     // b.x - a.x between points, signed
    DistanceY = 11,     // b.y - a.y between points, signed
    Diameter = 12,      // circle a
};

struct SketchConstraint {
    std::uint32_t id;
    ConstraintKind kind;
    Reference a;
    Reference b;
    double value;  // Distance* and Diameter only
};

// Pulls a point towards a position as far as the constraints allow.
struct Drag {
    Reference point;
    double x, y;
};

// What can still move on an entity, as bits.
enum FreePart : std::uint32_t {
    FreeStart = 1,
    FreeEnd = 2,
    FreeCenter = 4,
    FreeRadius = 8,
};

struct SketchSolution {
    std::vector<Entity> entities;  // same order as the input
    int degreesOfFreedom;                  // -1 after a drag, which skips the diagnosis
    std::vector<std::uint32_t> redundant;  // satisfied, but already implied
    std::vector<std::uint32_t> free;  // FreePart bits per entity, input order; empty after a drag
};

// Constraints that cannot hold together.
struct SketchConflict : std::runtime_error {
    explicit SketchConflict(std::vector<std::uint32_t> ids)
        : std::runtime_error("the constraints contradict each other"), constraints(std::move(ids)) {}
    std::vector<std::uint32_t> constraints;
};

// Entities that no constraint connects are solved apart and never affect each
// other. Throws std::invalid_argument for malformed input, SketchConflict, and
// std::runtime_error if there is no usable solution. The input is never changed.
SketchSolution solveSketch(const std::vector<Entity>& entities,
                           const std::vector<SketchConstraint>& constraints,
                           const std::optional<Drag>& drag = std::nullopt);

// Pulls one point of one sketch through many targets. Every move gives what
// solveSketch gives with that drag on the last good geometry, but the solver is
// built once and kept. Copies its input. Not safe for concurrent use.
class SketchDrag {
public:
    // Throws std::invalid_argument, SketchConflict or std::runtime_error.
    SketchDrag(const std::vector<Entity>& entities,
               const std::vector<SketchConstraint>& constraints,
               Reference point);
    ~SketchDrag();
    SketchDrag(const SketchDrag&) = delete;
    SketchDrag& operator=(const SketchDrag&) = delete;

    // All entities in input order. If it throws, entities() is unchanged.
    const std::vector<Entity>& moveTo(double x, double y);
    // The last good geometry; the input before the first move.
    const std::vector<Entity>& entities() const;

private:
    struct State;
    std::unique_ptr<State> state_;
};

// Checks IDs, kinds and finite, non-degenerate geometry.
void validateEntities(const std::vector<Entity>& entities);

}  // namespace atlas
