#include "sketch.hpp"

#include "GCS.h"

#include <algorithm>
#include <cmath>
#include <deque>
#include <iterator>
#include <numeric>
#include <set>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>

namespace atlas {
namespace {

constexpr double kTolerance = 1e-7;       // mm
constexpr double kSmallest = 1e-3;        // mm, shortest line and smallest radius
constexpr double kLargest = 1e6;          // mm, coordinates and dimensions
constexpr std::size_t kMaxEntities = 1000;     // bound the solver's dense matrices
constexpr std::size_t kMaxConstraints = 2000;

struct Vec2 {
    double x, y;
};
Vec2 operator-(Vec2 a, Vec2 b) { return {a.x - b.x, a.y - b.y}; }
double cross(Vec2 a, Vec2 b) { return a.x * b.y - a.y * b.x; }
double dot(Vec2 a, Vec2 b) { return a.x * b.x + a.y * b.y; }
double length(Vec2 a) { return std::hypot(a.x, a.y); }

// How many of Entity::v are in use.
int valuesOf(const Entity& e) { return e.kind == EntityKind::Line ? 4 : 3; }
// The point or size that Entity::v[i] belongs to.
std::uint32_t partOf(const Entity& e, int i) {
    if (e.kind == EntityKind::Line) return i < 2 ? FreeStart : FreeEnd;
    return i < 2 ? FreeCenter : FreeRadius;
}

[[noreturn]] void invalid(const std::string& what) {
    throw std::invalid_argument("sketch: " + what);
}

bool degenerate(const Entity& e) {
    return e.kind == EntityKind::Line
        ? std::hypot(e.v[2] - e.v[0], e.v[3] - e.v[1]) < kSmallest
        : e.v[2] < kSmallest;
}

class Lookup {
public:
    explicit Lookup(const std::vector<Entity>& entities) : entities_(entities) {
        for (std::size_t i = 0; i < entities.size(); ++i) {
            index_.emplace(entities[i].id, i);
        }
    }

    std::size_t index(std::uint32_t id) const {
        const auto found = index_.find(id);
        if (found == index_.end()) {
            invalid("unknown entity " + std::to_string(id));
        }
        return found->second;
    }
    const Entity& operator[](std::uint32_t id) const { return entities_[index(id)]; }

    bool isPoint(const Reference& r) const { return r.entity == 0 || r.point != PointRole::None; }
    bool isLine(const Reference& r) const {
        return !isPoint(r) && (*this)[r.entity].kind == EntityKind::Line;
    }
    bool isCircle(const Reference& r) const {
        return !isPoint(r) && (*this)[r.entity].kind == EntityKind::Circle;
    }

    // Offset of the point's x within Entity::v. Not for the origin.
    int offset(const Reference& r) const {
        const EntityKind kind = (*this)[r.entity].kind;
        if (kind == EntityKind::Line && r.point == PointRole::Start) return 0;
        if (kind == EntityKind::Line && r.point == PointRole::End) return 2;
        if (kind == EntityKind::Circle && r.point == PointRole::Center) return 0;
        invalid("entity " + std::to_string(r.entity) + " has no such point");
    }
    Vec2 point(const Reference& r) const {
        if (r.entity == 0) return {0.0, 0.0};
        const double* v = (*this)[r.entity].v + offset(r);
        return {v[0], v[1]};
    }

private:
    const std::vector<Entity>& entities_;
    std::unordered_map<std::uint32_t, std::size_t> index_;
};

Vec2 startOf(const Entity& line) { return {line.v[0], line.v[1]}; }
Vec2 along(const Entity& line) { return {line.v[2] - line.v[0], line.v[3] - line.v[1]}; }
double signedDistance(Vec2 p, const Entity& line) {
    return cross(along(line), p - startOf(line)) / length(along(line));
}

void checkReferences(const SketchConstraint& c, const Lookup& at) {
    const bool pp = at.isPoint(c.a) && at.isPoint(c.b);
    const bool ll = at.isLine(c.a) && at.isLine(c.b);
    bool ok = false;
    switch (c.kind) {
        case ConstraintKind::Coincident:
        case ConstraintKind::DistanceX:
        case ConstraintKind::DistanceY: ok = pp; break;
        // A whole line is a on its own; b then repeats a.
        case ConstraintKind::Horizontal:
        case ConstraintKind::Vertical: ok = pp || (ll && c.a.entity == c.b.entity); break;
        case ConstraintKind::Parallel:
        case ConstraintKind::Perpendicular: ok = ll && c.a.entity != c.b.entity; break;
        case ConstraintKind::Equal:
            ok = c.a.entity != c.b.entity && (ll || (at.isCircle(c.a) && at.isCircle(c.b)));
            break;
        case ConstraintKind::PointOn:
            ok = at.isPoint(c.a) && !at.isPoint(c.b) && c.a.entity != c.b.entity;
            break;
        case ConstraintKind::Tangent: ok = at.isLine(c.a) && at.isCircle(c.b); break;
        case ConstraintKind::Distance:
            ok = pp || (ll && c.a.entity == c.b.entity) || (at.isPoint(c.a) && at.isLine(c.b));
            break;
        case ConstraintKind::Diameter: ok = at.isCircle(c.a); break;
    }
    const std::string name = "constraint " + std::to_string(c.id);
    if (!ok) {
        invalid(name + " does not fit its geometry");
    }
    if (pp) {
        at.point(c.a);
        at.point(c.b);
        if (c.a.entity == c.b.entity && (c.a.entity == 0 || c.a.point == c.b.point)) {
            invalid(name + " relates a point to itself");
        }
    }
    const bool size = c.kind == ConstraintKind::Distance || c.kind == ConstraintKind::Diameter;
    if (!std::isfinite(c.value) || std::fabs(c.value) > kLargest || (size && c.value < kSmallest)) {
        invalid(name + " has an unusable value");
    }
}

// Independent of the solver, so that its claims are never taken on trust.
double residual(const SketchConstraint& c, const Lookup& at) {
    // Angles count as the distance they open up over the longer line.
    const auto opening = [](double product, Vec2 u, Vec2 v) {
        return std::fabs(product) / std::min(length(u), length(v));
    };
    switch (c.kind) {
        case ConstraintKind::Coincident: return length(at.point(c.b) - at.point(c.a));
        case ConstraintKind::Horizontal:
        case ConstraintKind::Vertical: {
            const Vec2 d = at.isPoint(c.a) ? at.point(c.b) - at.point(c.a) : along(at[c.a.entity]);
            return std::fabs(c.kind == ConstraintKind::Horizontal ? d.y : d.x);
        }
        case ConstraintKind::Parallel: {
            const Vec2 u = along(at[c.a.entity]), v = along(at[c.b.entity]);
            return opening(cross(u, v), u, v);
        }
        case ConstraintKind::Perpendicular: {
            const Vec2 u = along(at[c.a.entity]), v = along(at[c.b.entity]);
            return opening(dot(u, v), u, v);
        }
        case ConstraintKind::Equal: {
            const Entity &a = at[c.a.entity], &b = at[c.b.entity];
            return a.kind == EntityKind::Line ? std::fabs(length(along(a)) - length(along(b)))
                                              : std::fabs(a.v[2] - b.v[2]);
        }
        case ConstraintKind::PointOn: {
            const Entity& curve = at[c.b.entity];
            const Vec2 p = at.point(c.a);
            return curve.kind == EntityKind::Line
                ? std::fabs(signedDistance(p, curve))
                : std::fabs(length(p - startOf(curve)) - curve.v[2]);
        }
        case ConstraintKind::Tangent: {
            const Entity& circle = at[c.b.entity];
            return std::fabs(std::fabs(signedDistance(startOf(circle), at[c.a.entity])) - circle.v[2]);
        }
        case ConstraintKind::Distance: {
            const double d = !at.isPoint(c.a) ? length(along(at[c.a.entity]))
                : at.isPoint(c.b)            ? length(at.point(c.b) - at.point(c.a))
                                             : std::fabs(signedDistance(at.point(c.a), at[c.b.entity]));
            return std::fabs(d - c.value);
        }
        case ConstraintKind::DistanceX:
            return std::fabs(at.point(c.b).x - at.point(c.a).x - c.value);
        case ConstraintKind::DistanceY:
            return std::fabs(at.point(c.b).y - at.point(c.a).y - c.value);
        case ConstraintKind::Diameter: return std::fabs(2.0 * at[c.a.entity].v[2] - c.value);
    }
    return HUGE_VAL;
}

// Owns every number whose address the solver keeps.
class Problem {
public:
    Problem(const std::vector<Entity>& entities, const std::vector<SketchConstraint>& constraints,
            const std::optional<Drag>& drag)
        : values_(entities), before_(entities), at_(before_) {
        GCS::VEC_pD unknowns;
        for (Entity& e : values_) {
            const int count = e.kind == EntityKind::Line ? 4 : 3;
            for (int i = 0; i < count; ++i) {
                unknowns.push_back(&e.v[i]);
            }
        }
        for (std::size_t i = 0; i < constraints.size(); ++i) {
            add(constraints[i], static_cast<int>(i) + 1);  // tag 0 is the solver's default
        }
        if (drag) {
            GCS::Point p = point(drag->point);
            target_[0] = drag->x;
            target_[1] = drag->y;
            system_.addConstraintCoordinateX(p, &target_[0], GCS::DefaultTemporaryConstraint);
            system_.addConstraintCoordinateY(p, &target_[1], GCS::DefaultTemporaryConstraint);
        }
        system_.declareUnknowns(unknowns);
        system_.initSolution(GCS::DogLeg);
    }

    Problem(const Problem&) = delete;  // the solver points into this object
    Problem& operator=(const Problem&) = delete;

    GCS::System& system() { return system_; }
    const std::vector<Entity>& values() const { return values_; }

    // FreePart bits per entity: what the solver finds free to move, looking only
    // at very small movements.
    std::vector<std::uint32_t> free() const {
        GCS::VEC_pD list;
        system_.getDependentParams(list);
        const std::unordered_set<const double*> loose(list.begin(), list.end());
        std::vector<std::uint32_t> parts;
        for (const Entity& e : values_) {
            std::uint32_t bits = 0;
            for (int i = 0; i < valuesOf(e); ++i) {
                if (loose.count(&e.v[i]) != 0) bits |= partOf(e, i);
            }
            parts.push_back(bits);
        }
        return parts;
    }

    // Starts again from other geometry of the same entities, with another target.
    // No constraint is added, so the solver keeps its diagnosis, the slow part of
    // building it. The sides of tangents and distances stay as they were built.
    void restart(const std::vector<Entity>& entities, double x, double y) {
        std::copy(entities.begin(), entities.end(), values_.begin());
        target_[0] = x;
        target_[1] = y;
        system_.initSolution(GCS::DogLeg);
    }

private:
    double* constant(double value) { return &constants_.emplace_back(value); }

    GCS::Point point(const Reference& r) {
        if (r.entity == 0) {
            return {constant(0.0), constant(0.0)};
        }
        double* v = values_[at_.index(r.entity)].v + at_.offset(r);
        return {v, v + 1};
    }
    GCS::Line line(const Reference& r) {
        double* v = values_[at_.index(r.entity)].v;
        GCS::Line l;
        l.p1 = GCS::Point(v, v + 1);
        l.p2 = GCS::Point(v + 2, v + 3);
        return l;
    }
    GCS::Circle circle(const Reference& r) {
        double* v = values_[at_.index(r.entity)].v;
        GCS::Circle c;
        c.center = GCS::Point(v, v + 1);
        c.rad = v + 2;
        return c;
    }

    void add(const SketchConstraint& c, int tag) {
        const bool points = at_.isPoint(c.a) && at_.isPoint(c.b);
        switch (c.kind) {
            case ConstraintKind::Coincident: {
                GCS::Point a = point(c.a), b = point(c.b);
                system_.addConstraintP2PCoincident(a, b, tag);
                break;
            }
            case ConstraintKind::Horizontal:
            case ConstraintKind::Vertical: {
                GCS::Point a, b;
                if (points) {
                    a = point(c.a);
                    b = point(c.b);
                } else {
                    a = line(c.a).p1;
                    b = line(c.a).p2;
                }
                c.kind == ConstraintKind::Horizontal ? system_.addConstraintHorizontal(a, b, tag)
                                                     : system_.addConstraintVertical(a, b, tag);
                break;
            }
            case ConstraintKind::Parallel: {
                GCS::Line a = line(c.a), b = line(c.b);
                system_.addConstraintParallel(a, b, tag);
                break;
            }
            case ConstraintKind::Perpendicular: {
                GCS::Line a = line(c.a), b = line(c.b);
                system_.addConstraintPerpendicular(a, b, tag);
                break;
            }
            case ConstraintKind::Equal:
                if (at_.isLine(c.a)) {
                    GCS::Line a = line(c.a), b = line(c.b);
                    system_.addConstraintEqualLength(a, b, tag);
                } else {
                    GCS::Circle a = circle(c.a), b = circle(c.b);
                    system_.addConstraintEqualRadius(a, b, tag);
                }
                break;
            case ConstraintKind::PointOn: {
                GCS::Point p = point(c.a);
                if (at_.isLine(c.b)) {
                    GCS::Line l = line(c.b);
                    system_.addConstraintPointOnLine(p, l, tag);
                } else {
                    GCS::Circle o = circle(c.b);
                    system_.addConstraintPointOnCircle(p, o, tag);
                }
                break;
            }
            case ConstraintKind::Tangent: {
                GCS::Line l = line(c.a);
                GCS::Circle o = circle(c.b);
                // Keep the circle on the side of the line where it is now.
                const bool left = signedDistance(startOf(at_[c.b.entity]), at_[c.a.entity]) >= 0.0;
                system_.addConstraintTangent(l, o, left, tag);
                break;
            }
            case ConstraintKind::Distance: {
                double* value = constant(c.value);
                if (points) {
                    GCS::Point a = point(c.a), b = point(c.b);
                    system_.addConstraintP2PDistance(a, b, value, tag);
                } else if (at_.isPoint(c.a)) {
                    GCS::Point p = point(c.a);
                    GCS::Line l = line(c.b);
                    const bool left = signedDistance(at_.point(c.a), at_[c.b.entity]) >= 0.0;
                    system_.addConstraintP2LDistance(p, l, value, left, tag);
                } else {
                    GCS::Line l = line(c.a);
                    system_.addConstraintP2PDistance(l.p1, l.p2, value, tag);
                }
                break;
            }
            case ConstraintKind::DistanceX:
            case ConstraintKind::DistanceY: {
                GCS::Point a = point(c.a), b = point(c.b);
                const bool x = c.kind == ConstraintKind::DistanceX;
                system_.addConstraintDifference(x ? a.x : a.y, x ? b.x : b.y, constant(c.value), tag);
                break;
            }
            case ConstraintKind::Diameter: {
                GCS::Circle o = circle(c.a);
                system_.addConstraintCircleDiameter(o, constant(c.value), tag);
                break;
            }
        }
    }

    std::vector<Entity> values_;
    const std::vector<Entity> before_;
    Lookup at_;  // geometry before solving, which decides sides
    std::deque<double> constants_;  // stable addresses
    double target_[2] = {0.0, 0.0};  // of the drag
    GCS::System system_;
};

bool acceptable(const std::vector<Entity>& entities, const std::vector<SketchConstraint>& constraints) {
    for (const Entity& e : entities) {
        const int count = e.kind == EntityKind::Line ? 4 : 3;
        for (int i = 0; i < count; ++i) {
            if (!std::isfinite(e.v[i]) || std::fabs(e.v[i]) > kLargest) {
                return false;
            }
        }
        if (degenerate(e)) {
            return false;
        }
    }
    const Lookup at(entities);
    return std::all_of(constraints.begin(), constraints.end(),
                       [&](const SketchConstraint& c) { return residual(c, at) <= kTolerance; });
}

std::vector<std::uint32_t> idsOf(const GCS::VEC_I& tags, const std::vector<SketchConstraint>& constraints) {
    std::vector<std::uint32_t> ids;
    for (const int tag : tags) {
        if (tag >= 1 && static_cast<std::size_t>(tag) <= constraints.size()) {
            ids.push_back(constraints[static_cast<std::size_t>(tag) - 1].id);
        }
    }
    return ids;
}

// Replaces `entities` with the solver's answer unless it is unusable, and says
// whether that answer satisfies everything.
bool attempt(Problem& problem, std::vector<Entity>& entities,
             const std::vector<SketchConstraint>& constraints, GCS::Algorithm algorithm) {
    const auto status = problem.system().solve(algorithm);
    if (status != GCS::SolveStatus::Success && status != GCS::SolveStatus::Converged) {
        return false;
    }
    problem.system().applySolution();
    if (!acceptable(problem.values(), {})) {
        return false;
    }
    entities = problem.values();
    return acceptable(entities, constraints);
}

bool solveFrom(std::vector<Entity>& entities, const std::vector<SketchConstraint>& constraints) {
    for (const GCS::Algorithm algorithm : {GCS::DogLeg, GCS::LevenbergMarquardt, GCS::BFGS}) {
        std::vector<Entity> trial = entities;
        Problem problem(trial, constraints, std::nullopt);
        if (attempt(problem, trial, constraints, algorithm)) {
            entities = trial;
            return true;
        }
    }
    return false;
}

double sizeOf(const Entity& e) { return e.kind == EntityKind::Line ? length(along(e)) : e.v[2]; }

// Moves every number of an entity by a repeatable share of amount(entity).
template <class Amount>
std::vector<Entity> shifted(std::vector<Entity> entities, const Amount& amount, double phase) {
    for (Entity& e : entities) {
        const double most = amount(e);
        for (int i = 0; i < valuesOf(e); ++i) {
            phase += 2.399963;  // golden angle: no two neighbours move alike
            e.v[i] += most * std::sin(phase);
        }
    }
    return entities;
}

// Relative to the entity's size.
std::vector<Entity> nudged(const std::vector<Entity>& entities, double step) {
    return shifted(entities, [step](const Entity& e) { return step * sizeOf(e) * 0.5; }, 0.0);
}

int parameters(const std::vector<Entity>& entities) {
    int count = 0;
    for (const Entity& e : entities) count += valuesOf(e);
    return count;
}

double extent(const std::vector<Entity>& entities) {
    double size = 0.0;
    for (const Entity& e : entities) size = std::max(size, sizeOf(e));
    return size;
}

// Whether a constraint still holds after it is dropped and the sketch has moved
// as far as the others let it. Without an answer it counts as implied.
bool isImplied(const SketchConstraint& dropped, const std::vector<SketchConstraint>& others,
               const std::vector<Entity>& solution) {
    // Moving off a level line shortens it only by the square of the step, so the
    // steps are large and the limit follows the size of the geometry.
    const double limit = std::max(1e-6, 1e-7 * extent(solution));
    for (const double step : {0.2, 0.05, 1e-2}) {
        std::vector<Entity> moved = nudged(solution, step);
        if (solveFrom(moved, others)) {
            return residual(dropped, Lookup(moved)) <= limit;
        }
    }
    return true;
}

// Which of the suspected parts really move. Shifts the sketch, solves again and
// compares. Used where the solver's own list is too long.
std::vector<std::uint32_t> whatMoves(const std::vector<Entity>& solution,
                                     const std::vector<SketchConstraint>& constraints,
                                     const std::vector<std::uint32_t>& suspected) {
    // In such a pose an error grows with the square root: turning a level line
    // by h lengthens it only by h * h / (2 * length). So positions are this far
    // off at most, at both ends of the comparison, and only more is movement.
    double reach = extent(solution);
    for (const SketchConstraint& c : constraints) reach = std::max(reach, std::fabs(c.value));
    const double blur = 2.0 * std::sqrt(2.0 * kTolerance * reach);
    // Well above the blur, but too small to turn a shape inside out.
    const auto amount = [blur](const Entity& e) {
        const double size = sizeOf(e);
        return std::min(std::max(0.05 * size, 50.0 * blur), 0.2 * size);
    };

    std::vector<std::uint32_t> moving(solution.size(), 0);
    bool any = false;
    // One shift can miss a part by chance, so every direction that works counts.
    for (const double phase : {0.0, 1.0, 2.0, 3.0}) {
        std::vector<Entity> moved = shifted(solution, amount, phase);
        if (!solveFrom(moved, constraints)) continue;
        for (std::size_t k = 0; k < solution.size(); ++k) {
            const Entity& e = solution[k];
            const double limit = std::max(blur, 0.01 * amount(e));
            for (int i = 0; i < valuesOf(e); ++i) {
                if (std::fabs(moved[k].v[i] - e.v[i]) > limit) moving[k] |= partOf(e, i) & suspected[k];
            }
            any = any || moving[k] != 0;
        }
    }
    // The caller knows that something is free. Too much is better than nothing.
    return any ? moving : suspected;
}

// Freedom, free parts and implied constraints of one connected group at its
// solution.
//
// The solver compares equations at this exact geometry, where different ones can
// look alike: a level line has the same slope for its length and its width. So
// every suspect is tested by dropping it, newest first. Each one found implied
// is left out and the rest is judged again, until the suspects that remain are
// all needed. Their apparent surplus is then not real freedom.
void diagnose(SketchSolution& solution, const std::vector<SketchConstraint>& constraints) {
    const int unknowns = parameters(solution.entities);
    std::vector<SketchConstraint> kept = constraints;
    solution.free.assign(solution.entities.size(), 0);
    while (!kept.empty()) {
        std::set<std::uint32_t> suspects;
        std::vector<std::uint32_t> loose;
        int freedom = 0;
        {
            Problem problem(solution.entities, kept, std::nullopt);
            GCS::VEC_I tags;
            problem.system().getRedundant(tags);
            for (const std::uint32_t id : idsOf(tags, kept)) suspects.insert(id);
            freedom = problem.system().dofsNumber();
            loose = problem.free();
        }
        solution.degreesOfFreedom = freedom;
        if (suspects.empty()) {
            if (freedom > 0) solution.free = std::move(loose);
            return;
        }
        // The solver may blame the older of two equal constraints.
        const int blamed = static_cast<int>(suspects.size());
        suspects.insert(kept.back().id);

        bool changed = false;
        for (std::size_t i = kept.size(); i-- > 0 && !changed;) {
            if (suspects.count(kept[i].id) == 0) continue;
            std::vector<SketchConstraint> others = kept;
            others.erase(others.begin() + static_cast<std::ptrdiff_t>(i));
            if (isImplied(kept[i], others, solution.entities)) {
                solution.redundant.push_back(kept[i].id);
                kept = std::move(others);
                changed = true;
            }
        }
        if (!changed) {
            int equations = 0;
            for (const SketchConstraint& c : kept) equations += c.kind == ConstraintKind::Coincident ? 2 : 1;
            const int surplus = std::max(0, freedom - unknowns + equations);
            solution.degreesOfFreedom = std::max(0, freedom - std::min(blamed, surplus));
            if (solution.degreesOfFreedom > 0) {
                solution.free = whatMoves(solution.entities, kept, loose);
            }
            return;
        }
    }
    solution.degreesOfFreedom = unknowns;
    for (std::size_t k = 0; k < solution.entities.size(); ++k) {
        const Entity& e = solution.entities[k];
        for (int i = 0; i < valuesOf(e); ++i) solution.free[k] |= partOf(e, i);
    }
}

// Geometry for one group without a drag. Tries `start` first, then `entities`.
std::vector<Entity> settle(std::vector<Entity> start, const std::vector<Entity>& entities,
                           const std::vector<SketchConstraint>& constraints) {
    bool solved = acceptable(start, constraints) || solveFrom(start, constraints);
    // Some starting geometry hides a solution: a level line cannot see how to
    // become a sloping one. Step off it a little, then more.
    for (const double step : {1e-3, 1e-2, 1e-1}) {
        if (solved) break;
        start = nudged(entities, step);
        solved = solveFrom(start, constraints);
    }
    if (!solved) {
        // Only now is a contradiction believable.
        for (const double step : {1e-3, 0.0}) {
            Problem problem(nudged(entities, step), constraints, std::nullopt);
            GCS::VEC_I tags;
            problem.system().getConflicting(tags);
            if (!tags.empty()) {
                throw SketchConflict(idsOf(tags, constraints));
            }
        }
        throw std::runtime_error("no sketch geometry satisfies these constraints");
    }
    return start;
}

// One frame of a drag. `problem` must hold the drag and start from `entities`.
// Sets `direct` if its answer was good as it stood.
std::vector<Entity> pull(Problem& problem, const std::vector<Entity>& entities,
                         const std::vector<SketchConstraint>& constraints, bool& direct) {
    std::vector<Entity> pulled = entities;
    direct = attempt(problem, pulled, constraints, GCS::DogLeg);
    if (direct) return pulled;
    // A drag may stop short; the plain pass sharpens it.
    const bool usable = std::none_of(pulled.begin(), pulled.end(), degenerate);
    return settle(usable ? pulled : entities, entities, constraints);
}

// One group of entities that constraints connect, directly or not.
SketchSolution solveGroup(const std::vector<Entity>& entities,
                          const std::vector<SketchConstraint>& constraints,
                          const std::optional<Drag>& drag, bool wantDiagnosis) {
    SketchSolution solution{{}, 0, {}, {}};
    if (drag) {
        Problem problem(entities, constraints, drag);
        bool direct = false;
        solution.entities = pull(problem, entities, constraints, direct);
    } else {
        solution.entities = settle(entities, entities, constraints);
    }
    if (wantDiagnosis) {
        diagnose(solution, constraints);
    }
    return solution;
}

struct Group {
    std::vector<std::size_t> entities;
    std::vector<SketchConstraint> constraints;
};

// The origin is fixed, so sharing it does not connect anything.
std::vector<Group> connectedGroups(const std::vector<Entity>& entities,
                                   const std::vector<SketchConstraint>& constraints, const Lookup& at) {
    std::vector<std::size_t> parent(entities.size());
    std::iota(parent.begin(), parent.end(), std::size_t{0});
    const auto root = [&](std::size_t i) {
        while (parent[i] != i) i = parent[i] = parent[parent[i]];
        return i;
    };
    for (const SketchConstraint& c : constraints) {
        if (c.a.entity != 0 && c.b.entity != 0) parent[root(at.index(c.a.entity))] = root(at.index(c.b.entity));
    }
    std::vector<Group> groups;
    std::unordered_map<std::size_t, std::size_t> groupOf;
    for (std::size_t i = 0; i < entities.size(); ++i) {
        const auto [found, isNew] = groupOf.emplace(root(i), groups.size());
        if (isNew) groups.emplace_back();
        groups[found->second].entities.push_back(i);
    }
    for (const SketchConstraint& c : constraints) {
        const std::uint32_t entity = c.a.entity != 0 ? c.a.entity : c.b.entity;
        groups[groupOf.at(root(at.index(entity)))].constraints.push_back(c);
    }
    return groups;
}

void validateSketch(const std::vector<Entity>& entities,
                    const std::vector<SketchConstraint>& constraints, const Lookup& at) {
    validateEntities(entities);
    if (constraints.size() > kMaxConstraints) {
        invalid("too many constraints");
    }
    std::unordered_set<std::uint32_t> ids;
    for (const SketchConstraint& c : constraints) {
        if (c.id == 0 || !ids.insert(c.id).second) {
            invalid("constraint " + std::to_string(c.id) + " has a reserved or repeated ID");
        }
        checkReferences(c, at);
    }
}

void validateDragged(const Reference& point, const Lookup& at) {
    if (point.entity == 0) {
        invalid("the origin cannot be dragged");
    }
    at.offset(point);
}

void validateTarget(double x, double y) {
    if (!std::isfinite(x) || !std::isfinite(y) || std::fabs(x) > kLargest || std::fabs(y) > kLargest) {
        invalid("unusable drag target");
    }
}

}  // namespace

void validateEntities(const std::vector<Entity>& entities) {
    if (entities.size() > kMaxEntities) {
        invalid("too many entities");
    }
    std::unordered_map<std::uint32_t, int> seen;
    for (const Entity& e : entities) {
        const std::string name = "entity " + std::to_string(e.id);
        if (e.id == 0 || !seen.emplace(e.id, 0).second) {
            invalid(name + " has a reserved or repeated ID");
        }
        if (e.kind != EntityKind::Line && e.kind != EntityKind::Circle) {
            invalid(name + " has an unknown kind");
        }
        for (int i = 0; i < (e.kind == EntityKind::Line ? 4 : 3); ++i) {
            if (!std::isfinite(e.v[i]) || std::fabs(e.v[i]) > kLargest) {
                invalid(name + " is not finite or too large");
            }
        }
        if (degenerate(e)) {
            invalid(name + " is too small");
        }
    }
}

SketchSolution solveSketch(const std::vector<Entity>& entities,
                           const std::vector<SketchConstraint>& constraints,
                           const std::optional<Drag>& drag) {
    const Lookup at(entities);
    validateSketch(entities, constraints, at);
    if (drag) {
        validateDragged(drag->point, at);
        validateTarget(drag->x, drag->y);
    }

    // Groups are independent, so a change in one never moves another, and a drag
    // costs no more than the group it pulls.
    SketchSolution solution{entities, drag ? -1 : 0, {}, {}};
    if (!drag) solution.free.resize(entities.size());
    for (const Group& group : connectedGroups(entities, constraints, at)) {
        std::vector<Entity> members;
        bool pulled = false;
        for (const std::size_t i : group.entities) {
            members.push_back(entities[i]);
            pulled = pulled || (drag && drag->point.entity == entities[i].id);
        }
        const SketchSolution part =
            solveGroup(members, group.constraints, pulled ? drag : std::nullopt, !drag);
        for (std::size_t k = 0; k < group.entities.size(); ++k) {
            solution.entities[group.entities[k]] = part.entities[k];
            if (!drag) solution.free[group.entities[k]] = part.free[k];
        }
        if (!drag) solution.degreesOfFreedom += part.degreesOfFreedom;
        solution.redundant.insert(solution.redundant.end(), part.redundant.begin(), part.redundant.end());
    }
    return solution;
}

struct SketchDrag::State {
    Reference point;
    std::vector<Entity> entities;  // the last good geometry
    std::vector<Entity> next;      // the same once moved, with every other group solved
    Group group;                   // the one being pulled
    std::vector<Entity> members;   // its last good geometry
    std::optional<Problem> problem;  // kept while its answers are good as they stand
};

SketchDrag::SketchDrag(const std::vector<Entity>& entities,
                       const std::vector<SketchConstraint>& constraints, Reference point)
    : state_(std::make_unique<State>()) {
    const Lookup at(entities);
    validateSketch(entities, constraints, at);
    validateDragged(point, at);

    State& s = *state_;
    s.point = point;
    s.entities = s.next = entities;
    for (Group& group : connectedGroups(entities, constraints, at)) {
        std::vector<Entity> members;
        bool pulled = false;
        for (const std::size_t i : group.entities) {
            members.push_back(entities[i]);
            pulled = pulled || entities[i].id == point.entity;
        }
        // Also refuses a pulled group that has no solution. Its own first frame
        // still starts from the input, like a single solve with a drag.
        const std::vector<Entity> solved = settle(members, members, group.constraints);
        if (pulled) {
            const Vec2 now = at.point(point);
            s.problem.emplace(members, group.constraints, Drag{point, now.x, now.y});
            s.members = std::move(members);
            s.group = std::move(group);
        } else {
            for (std::size_t k = 0; k < solved.size(); ++k) s.next[group.entities[k]] = solved[k];
        }
    }
}

SketchDrag::~SketchDrag() = default;

const std::vector<Entity>& SketchDrag::entities() const { return state_->entities; }

const std::vector<Entity>& SketchDrag::moveTo(double x, double y) {
    State& s = *state_;
    validateTarget(x, y);

    const std::vector<SketchConstraint>& constraints = s.group.constraints;
    std::vector<Entity> moved = s.members;
    bool direct = false;
    try {
        if (s.problem) {
            s.problem->restart(s.members, x, y);
            direct = attempt(*s.problem, moved, constraints, GCS::DogLeg);
        }
        if (!direct) {
            // The kept solver does not fit this pose. Do what a single solve
            // does, and keep its solver if that was enough.
            s.problem.emplace(s.members, constraints, Drag{s.point, x, y});
            moved = pull(*s.problem, s.members, constraints, direct);
        }
    } catch (...) {
        s.problem.reset();
        throw;
    }
    if (!direct) s.problem.reset();

    // Nothing below can throw: the sizes never change.
    for (std::size_t k = 0; k < moved.size(); ++k) s.next[s.group.entities[k]] = moved[k];
    std::copy(s.next.begin(), s.next.end(), s.entities.begin());
    s.members.swap(moved);
    return s.entities;
}

}  // namespace atlas
