#include "sketch.hpp"

#include "GCS.h"

#include <algorithm>
#include <cmath>
#include <deque>
#include <string>
#include <unordered_map>
#include <utility>

namespace atlas {
namespace {

constexpr double kTolerance = 1e-7;       // mm, or sine of an angle
constexpr double kSmallest = 1e-4;        // mm, shortest line and smallest radius
constexpr double kLargest = 1e6;          // mm, coordinates and dimensions
constexpr std::size_t kMaxItems = 10000;  // bounds the solver's dense matrices

struct Vec2 {
    double x, y;
};
Vec2 operator-(Vec2 a, Vec2 b) { return {a.x - b.x, a.y - b.y}; }
double cross(Vec2 a, Vec2 b) { return a.x * b.y - a.y * b.x; }
double dot(Vec2 a, Vec2 b) { return a.x * b.x + a.y * b.y; }
double length(Vec2 a) { return std::hypot(a.x, a.y); }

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
    const auto sine = [&](Vec2 u, Vec2 v) { return std::fabs(cross(u, v)) / (length(u) * length(v)); };
    switch (c.kind) {
        case ConstraintKind::Coincident: return length(at.point(c.b) - at.point(c.a));
        case ConstraintKind::Horizontal:
        case ConstraintKind::Vertical: {
            const Vec2 d = at.isPoint(c.a) ? at.point(c.b) - at.point(c.a) : along(at[c.a.entity]);
            return std::fabs(c.kind == ConstraintKind::Horizontal ? d.y : d.x);
        }
        case ConstraintKind::Parallel: return sine(along(at[c.a.entity]), along(at[c.b.entity]));
        case ConstraintKind::Perpendicular: {
            const Vec2 u = along(at[c.a.entity]), v = along(at[c.b.entity]);
            return std::fabs(dot(u, v)) / (length(u) * length(v));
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
            system_.addConstraintCoordinateX(p, constant(drag->x), GCS::DefaultTemporaryConstraint);
            system_.addConstraintCoordinateY(p, constant(drag->y), GCS::DefaultTemporaryConstraint);
        }
        system_.declareUnknowns(unknowns);
        system_.initSolution(GCS::DogLeg);
    }

    GCS::System& system() { return system_; }
    const std::vector<Entity>& values() const { return values_; }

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

}  // namespace

void validateEntities(const std::vector<Entity>& entities) {
    if (entities.size() > kMaxItems) {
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
    validateEntities(entities);
    if (constraints.size() > kMaxItems) {
        invalid("too many constraints");
    }
    const Lookup at(entities);
    for (const SketchConstraint& c : constraints) {
        checkReferences(c, at);
    }
    if (drag) {
        if (drag->point.entity == 0 || !std::isfinite(drag->x) || !std::isfinite(drag->y)
            || std::fabs(drag->x) > kLargest || std::fabs(drag->y) > kLargest) {
            invalid("unusable drag");
        }
        at.offset(drag->point);
    }

    SketchSolution solution{entities, 0, {}};
    {
        // The diagnosis ignores a drag, which is not a real constraint.
        Problem problem(entities, constraints, std::nullopt);
        GCS::VEC_I tags;
        problem.system().getConflicting(tags);
        if (!tags.empty()) {
            throw SketchConflict(idsOf(tags, constraints));
        }
        problem.system().getRedundant(tags);
        solution.redundant = idsOf(tags, constraints);
        solution.degreesOfFreedom = constraints.empty() ? 0 : problem.system().dofsNumber();
    }
    if (constraints.empty()) {
        for (const Entity& e : entities) {
            solution.degreesOfFreedom += e.kind == EntityKind::Line ? 4 : 3;
        }
    }

    const auto attempt = [&](const std::vector<Entity>& from, const std::optional<Drag>& pull,
                             GCS::Algorithm algorithm) {
        Problem problem(from, constraints, pull);
        const auto status = problem.system().solve(algorithm);
        if (status != GCS::SolveStatus::Success && status != GCS::SolveStatus::Converged) {
            return false;
        }
        problem.system().applySolution();
        // A drag may stop short; the plain pass that follows sharpens it.
        solution.entities = problem.values();
        return acceptable(solution.entities, constraints);
    };

    std::vector<Entity> start = entities;
    if (drag) {
        if (attempt(start, drag, GCS::DogLeg)) {
            return solution;
        }
        if (std::none_of(solution.entities.begin(), solution.entities.end(), degenerate)) {
            start = solution.entities;
        }
    }
    if (acceptable(start, constraints)) {
        solution.entities = start;
        return solution;
    }
    for (const GCS::Algorithm algorithm : {GCS::DogLeg, GCS::LevenbergMarquardt, GCS::BFGS}) {
        if (attempt(start, std::nullopt, algorithm)) {
            return solution;
        }
    }
    throw std::runtime_error("no sketch geometry satisfies these constraints");
}

}  // namespace atlas
