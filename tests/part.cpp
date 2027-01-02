// Feature rebuilds, checked against hand-computed volumes, faces and frames.

#include "fixture.hpp"
#include "mesh.hpp"
#include "part.hpp"
#include "step.hpp"

#include <cmath>
#include <cstdio>
#include <filesystem>
#include <functional>
#include <string>

using namespace atlas;

namespace {

constexpr double kPi = 3.14159265358979323846;
int failures = 0;
void check(bool ok, const char* what, int line) {
    if (!ok) {
        std::fprintf(stderr, "FAIL line %d: %s\n", line, what);
        ++failures;
    }
}
#define CHECK(c) check((c), #c, __LINE__)
bool close(double a, double b) { return std::fabs(a - b) <= 1e-6 * std::fabs(b); }

using Entities = std::vector<Entity>;
Entity line(std::uint32_t id, double x1, double y1, double x2, double y2) {
    return {id, EntityKind::Line, false, {x1, y1, x2, y2}};
}
Entity circle(std::uint32_t id, double x, double y, double r) {
    return {id, EntityKind::Circle, false, {x, y, r, 0}};
}
// IDs first..first+3: bottom, right, top, left as seen in the sketch.
Entities box(double x, double y, double w, double h, std::uint32_t first = 1) {
    return {line(first, x, y, x + w, y), line(first + 1, x + w, y, x + w, y + h),
            line(first + 2, x + w, y + h, x, y + h), line(first + 3, x, y + h, x, y)};
}
Feature add(std::uint32_t id, double distance, Entities entities) {
    return {id, Operation::Add, Extent::OneSide, false, distance, BasePlane::XY, {}, std::move(entities)};
}
Feature on(Feature f, FaceName face) {
    f.plane = BasePlane::Face;
    f.face = face;
    return f;
}
Feature through(Feature f) {
    f.operation = Operation::Cut;
    f.extent = Extent::ThroughAll;
    return f;
}
Feature cut(Feature f) {
    f.operation = Operation::Cut;
    return f;
}
const FaceName kTop{1, FaceRole::EndCap, 0};
double volume(const std::vector<Feature>& features) { return solidVolume(buildPart(features).shape); }

const PartFace* find(const Part& part, FaceName name) {
    for (const PartFace& face : part.faces) {
        for (const FaceName& n : face.names) {
            if (n == name) return &face;
        }
    }
    return nullptr;
}

// Every face is named, and planar frames agree with the outward mesh normals.
void checkFaces(const Part& part) {
    const Mesh mesh = tessellate(part.shape, 1);
    CHECK(mesh.faces.size() == part.faces.size());
    for (std::size_t i = 0; i < part.faces.size() && i < mesh.faces.size(); ++i) {
        const PartFace& face = part.faces[i];
        CHECK(!face.names.empty());
        if (!face.planar) continue;
        const Frame& f = face.frame;
        CHECK(std::fabs(f.x.Crossed(f.y).Dot(f.normal) - 1.0) < 1e-12);
        for (const Vec3& n : mesh.faces[i].normals) {
            CHECK(n.x * f.normal.X() + n.y * f.normal.Y() + n.z * f.normal.Z() > 1.0 - 1e-9);
        }
        for (const Vec3& p : mesh.faces[i].positions) {
            CHECK(std::fabs(gp_Vec(f.origin, gp_Pnt(p.x, p.y, p.z)).Dot(gp_Vec(f.normal))) < 1e-6);
        }
    }
}

void testDrilledBlock() {
    const double expected = 24000.0 - 500.0 * kPi;
    const Feature block = add(1, 20, box(0, 0, 40, 30));
    const Part drilled = buildPart({block, on(through(add(2, 0, {circle(1, 20, 15, 5)})), kTop)});
    validateFixture(drilled.shape);  // the full Phase 1 checks
    CHECK(close(solidVolume(drilled.shape), expected));
    CHECK(drilled.faces.size() == 7);
    checkFaces(drilled);
    CHECK(find(drilled, {2, FaceRole::Side, 1}) != nullptr && !find(drilled, {2, FaceRole::Side, 1})->planar);
    CHECK(find(drilled, {2, FaceRole::EndCap, 0}) == nullptr);

    // The same part from one sketch, its lines drawn in any order and direction.
    Entities nested = box(0, 0, 40, 30);
    std::swap(nested[0], nested[2]);
    nested[1] = line(2, 40, 30, 40, 0);
    nested.push_back(circle(9, 20, 15, 5));
    const Part single = buildPart({add(1, 20, nested)});
    validateFixture(single.shape);
    checkFaces(single);

    // An island inside the hole would be a second body.
    nested.push_back(circle(10, 20, 15, 2));
    try {
        buildPart({add(1, 20, nested)});
        CHECK(!"expected separate bodies");
    } catch (const FeatureError& error) {
        CHECK(error.feature == 1);
    }

    const std::string first = signature(drilled.shape);
    for (int i = 0; i < 10; ++i) {
        CHECK(signature(buildPart({block, on(through(add(2, 0, {circle(1, 20, 15, 5)})), kTop)}).shape) == first);
    }
}

void testEditsPropagate() {
    // A boss on the top face and a pocket in the front face follow the block.
    const auto part = [](double width, double height) {
        return std::vector<Feature>{
            add(1, height, box(0, 0, width, 30)),
            on(add(2, 5, box(5, 5, 10, 10)), kTop),
            on(cut(add(3, 4, box(10, 2, 6, 6))), {1, FaceRole::Side, 1}),
            on(add(4, 2, {circle(1, 10, 10, 3)}), {2, FaceRole::EndCap, 0})};
    };
    for (const auto& [w, h] : {std::pair{40.0, 20.0}, {65.0, 33.0}, {40.0, 9.0}}) {
        const Part built = buildPart(part(w, h));
        CHECK(close(solidVolume(built.shape), w * 30 * h + 500 - 6 * 6 * 4 + kPi * 9 * 2));
        checkFaces(built);
        const PartFace* boss = find(built, {4, FaceRole::EndCap, 0});
        CHECK(boss != nullptr && std::fabs(boss->frame.origin.Z() - (h + 7)) < 1e-9);
    }
}

void testExtentsAndPlanes() {
    Feature f = add(1, 10, box(-5, -5, 10, 10));
    const auto zRange = [](const Feature& feature) {
        double low = 1e9, high = -1e9;
        for (const FaceMesh& face : tessellate(buildPart({feature}).shape, 1).faces) {
            for (const Vec3& p : face.positions) {
                low = std::min(low, p.z);
                high = std::max(high, p.z);
            }
        }
        return std::pair{low, high};
    };
    CHECK(zRange(f) == std::pair(0.0, 10.0));
    f.reversed = true;
    CHECK(zRange(f) == std::pair(-10.0, 0.0));
    f.reversed = false;
    f.extent = Extent::Symmetric;
    CHECK(zRange(f) == std::pair(-5.0, 5.0));

    for (const BasePlane plane : {BasePlane::XY, BasePlane::XZ, BasePlane::YZ}) {
        Feature g = add(1, 10, box(1, 2, 3, 4));
        g.plane = plane;
        const Part part = buildPart({g});
        CHECK(close(solidVolume(part.shape), 120));
        checkFaces(part);
        // Drilling back through the end cap works on every plane.
        const Part drilled = buildPart({g, on(through(add(2, 0, {circle(1, 2.5, 4, 1)})), kTop)});
        CHECK(close(solidVolume(drilled.shape), 120 - 10 * kPi));
    }
    // A cut inside the material leaves a void, which is still one solid.
    Feature inner = cut(add(2, 4, box(-1, -1, 2, 2)));
    inner.extent = Extent::Symmetric;
    CHECK(close(volume({f, inner}), 1000 - 16));
}

void testMergedFaces() {
    // Two flush blocks become one: no seam stays, and both names still work.
    const Part merged = buildPart({add(1, 20, box(0, 0, 40, 30)), add(2, 20, box(40, 0, 10, 30))});
    CHECK(merged.faces.size() == 6);
    CHECK(close(solidVolume(merged.shape), 30000));
    CHECK(find(merged, {1, FaceRole::EndCap, 0}) != nullptr);
    CHECK(find(merged, {1, FaceRole::EndCap, 0}) == find(merged, {2, FaceRole::EndCap, 0}));
    checkFaces(merged);

    // A slot splits the top face; both halves share its plane, so it stays usable.
    CHECK(close(volume({add(1, 20, box(0, 0, 40, 30)), on(cut(add(2, 5, box(15, -1, 10, 32))), kTop),
                        on(add(3, 1, box(1, 1, 5, 5)), kTop)}),
                24000 - 10 * 30 * 5 + 25));
}

// A name must not outlive the boundary its feature made, even when that face
// had merged with a neighbour. Found by Codex.
void testNamesDieWithTheirFaces() {
    const auto part = [](double height, FaceName target) {
        return std::vector<Feature>{add(1, height, box(0, 0, 10, 10)), add(2, 10, box(10, 0, 10, 10)),
                                    through(add(3, 0, box(-1, -1, 12, 12))),
                                    on(cut(add(4, 5, {circle(1, 15, 5, 1)})), target)};
    };
    for (const double height : {10.0, 12.0}) {
        try {
            buildPart(part(height, kTop));
            CHECK(!"the face of feature 1 is gone");
        } catch (const FeatureError& error) {
            CHECK(error.feature == 4);
        }
        const Part kept = buildPart(part(height, {2, FaceRole::EndCap, 0}));
        CHECK(close(solidVolume(kept.shape), 900 - 5 * kPi));
        checkFaces(kept);
        CHECK(find(kept, kTop) == nullptr);
    }
}

// Small features on large parts, and the smallest and largest useful sizes.
void testScale() {
    const Feature cube = add(1, 2000, box(0, 0, 2000, 2000));
    const Part pocket = buildPart({cube, on(cut(add(2, 1, {circle(1, 500, 500, 1)})), kTop)});
    CHECK(pocket.faces.size() == 8);
    CHECK(find(pocket, {2, FaceRole::EndCap, 0}) != nullptr);
    CHECK(buildPart({cube, on(add(2, 1, {circle(1, 500, 500, 1)}), kTop)}).faces.size() == 8);
    const Part tiny = buildPart({add(1, 0.1, box(0, 0, 0.1, 0.1)),
                                 on(through(add(2, 0, {circle(1, 0.05, 0.05, 0.02)})), kTop)});
    CHECK(close(solidVolume(tiny.shape), 0.001 - 0.1 * kPi * 0.0004));

    // Touching from outside is not a cut, and a flush plug adds material.
    try {
        buildPart({add(1, 10, box(0, 0, 10, 10)), cut(add(2, 5, box(2, 2, 4, 4)))});
        CHECK(!"the tool only touches the bottom face");
    } catch (const FeatureError& error) {
        CHECK(error.feature == 2);
    }
    const Part plugged = buildPart({add(1, 10, box(0, 0, 10, 10)), on(through(add(2, 0, {circle(1, 5, 5, 2)})), kTop),
                                    add(3, 10, {circle(1, 5, 5, 2)})});
    CHECK(plugged.faces.size() == 6 && close(solidVolume(plugged.shape), 1000));
}

void rejects(std::uint32_t feature, const std::vector<Feature>& features, int line) {
    try {
        buildPart(features);
        check(false, "expected a failure", line);
    } catch (const FeatureError& error) {
        std::printf("rejected feature %u: %s\n", static_cast<unsigned>(error.feature), error.what());
        check(error.feature == feature, "failing feature", line);
    }
}
#define REJECTS(id, ...) rejects(id, __VA_ARGS__, __LINE__)

void testFailures() {
    const Feature block = add(1, 20, box(0, 0, 40, 30));
    Entities open = box(0, 0, 10, 10);
    open.pop_back();
    REJECTS(1, {add(1, 5, open)});
    REJECTS(1, {add(1, 5, {})});
    REJECTS(1, {add(1, 5, {line(1, 0, 0, 10, 10), line(2, 10, 10, 0, 10), line(3, 0, 10, 10, 0), line(4, 10, 0, 0, 0)})});
    Entities crossed = box(0, 0, 10, 10);
    crossed.push_back(circle(5, 10, 5, 2));
    REJECTS(1, {add(1, 5, crossed)});
    Entities branched = box(0, 0, 10, 10);
    branched.push_back(line(5, 0, 0, 5, 5));
    REJECTS(1, {add(1, 5, branched)});
    REJECTS(1, {add(1, 0, box(0, 0, 1, 1))});
    REJECTS(1, {add(1, NAN, box(0, 0, 1, 1))});
    REJECTS(1, {cut(block)});
    REJECTS(1, {on(block, kTop)});
    REJECTS(2, {block, add(2, 5, box(100, 0, 5, 5))});
    REJECTS(2, {block, add(2, 5, box(5, 5, 5, 5))});
    REJECTS(2, {block, on(cut(add(2, 5, box(100, 0, 5, 5))), kTop)});
    REJECTS(2, {block, through(add(2, 0, box(-1, -1, 50, 50)))});
    REJECTS(2, {block, through(add(2, 0, box(15, -1, 10, 50)))});
    REJECTS(2, {block, on(add(2, 5, box(0, 0, 5, 5)), {1, FaceRole::Side, 77})});
    REJECTS(1, {block, add(1, 5, box(0, 0, 5, 5))});
    // The bore wall is not planar.
    REJECTS(3, {block, on(through(add(2, 0, {circle(1, 20, 15, 5)})), kTop),
                on(add(3, 5, box(0, 0, 5, 5)), {2, FaceRole::Side, 1})});
    // Construction lines never count.
    Entities guided = box(0, 0, 10, 10);
    guided.push_back({5, EntityKind::Line, true, {0, 0, 10, 10}});
    CHECK(close(volume({add(1, 5, guided)}), 500));
}

// Writes a part as STEP and reads it back with the checks of a real export: one
// valid solid with the volume worked out by hand.
TopoDS_Shape throughStep(const Part& part, double expected, const std::filesystem::path& folder) {
    CHECK(close(solidVolume(part.shape), expected));
    const auto path = folder / "part-test.step";
    std::filesystem::remove(path);
    writeStep(part.shape, path);
    const TopoDS_Shape read = readStep(path);
    std::filesystem::remove(path);
    validateSolid(read);
    CHECK(close(solidVolume(read), expected));
    CHECK(close(solidVolume(read), solidVolume(part.shape)));
    return read;
}

void testStep(const std::filesystem::path& folder) {
    const Part part = buildPart({add(1, 12, {circle(1, 0, 0, 25)}),
                                 on(add(2, 30, {circle(1, 0, 0, 12)}), kTop),
                                 on(through(add(3, 0, {circle(1, 0, 0, 6)})), {2, FaceRole::EndCap, 0}),
                                 on(through(add(4, 0, {circle(1, 18, 0, 2), circle(2, -18, 0, 2)})), kTop)});
    checkFaces(part);
    const TopoDS_Shape read = throughStep(part, kPi * (625 * 12 + 144 * 30 - 36 * 42 - 2 * 4 * 12), folder);
    CHECK(signature(read) == signature(part.shape));
}

// What two round bars with crossing axes share, by the trapezoidal rule, which
// converges very fast for a periodic function.
double crossing(double small, double large) {
    constexpr int steps = 2000;
    double sum = 0;
    for (int i = 0; i < steps; ++i) {
        const double y = small * std::sin(2 * kPi * i / steps);
        sum += (small * small - y * y) * std::sqrt(large * large - y * y);
    }
    return 4 * sum * kPi / steps;
}

// The shapes an export could wrongly refuse when it reads its own file back.
void testStepShapes(const std::filesystem::path& folder) {
    const Feature block = add(1, 20, box(0, 0, 40, 30));
    const FaceName front{1, FaceRole::Side, 1};
    const std::pair<const char*, std::function<void()>> shapes[] = {
        {"a cut through everything", [&] {
            throughStep(buildPart({block, on(through(add(2, 0, {circle(1, 20, 15, 5)})), kTop)}),
                        24000 - 500 * kPi, folder);
            // An open slot as well.
            throughStep(buildPart({block, on(through(add(2, 0, box(15, -1, 10, 16))), kTop)}),
                        24000 - 10 * 15 * 20, folder);
        }},
        {"touching shapes", [&] {
            throughStep(buildPart({block, add(2, 20, box(40, 0, 10, 30))}), 30000, folder);
            throughStep(buildPart({block, add(2, 10, box(40, 5, 10, 10))}), 25000, folder);
        }},
        {"overlapping shapes", [&] {
            throughStep(buildPart({block, add(2, 10, box(30, 20, 30, 30))}), 24000 + 800 * 10, folder);
            // Half of this round boss lies beside the block.
            throughStep(buildPart({block, add(2, 20, {circle(1, 40, 15, 8)})}), 24000 + 32 * kPi * 20, folder);
        }},
        {"a sketch on a face", [&] {
            throughStep(buildPart({block, on(add(2, 5, box(5, 5, 10, 10)), kTop),
                                   on(cut(add(3, 4, {circle(1, 20, 10, 3)})), front)}),
                        24000 + 500 - 36 * kPi, folder);
        }},
        {"crossing holes", [&] {
            throughStep(buildPart({block, on(through(add(2, 0, {circle(1, 20, 15, 8)})), kTop),
                                   on(through(add(3, 0, {circle(1, 20, 10, 5)})), front)}),
                        24000 - 64 * kPi * 20 - 25 * kPi * 30 + crossing(5, 8), folder);
        }},
        {"crossing round bosses", [&] {
            // OCCT reads one edge of this part with far too small a tolerance. The
            // volume has no simple formula, so only the round trip is compared.
            Feature upper = on(add(2, 14.33, {circle(1, 7.26, -4.88, 12.66)}), kTop);
            upper.extent = Extent::Symmetric;
            const Part part = buildPart({block, upper, on(add(3, 20.94, {circle(1, 25.01, 24.3, 9.51)}), front)});
            throughStep(part, solidVolume(part.shape), folder);
        }},
        {"a closed hollow", [&] {
            Feature centred = block;
            centred.extent = Extent::Symmetric;
            Feature inner = cut(add(2, 10, box(10, 10, 10, 10)));
            inner.extent = Extent::Symmetric;
            throughStep(buildPart({centred, inner}), 24000 - 1000, folder);
        }},
        {"a plate with many holes", [&] {
            Entities holes;
            for (int i = 0; i < 49; ++i) {
                holes.push_back(circle(static_cast<std::uint32_t>(i + 1), 70 + 140 * (i % 7), 70 + 140 * (i / 7), 20));
            }
            throughStep(buildPart({add(1, 10, box(0, 0, 1000, 1000)), on(through(add(2, 0, holes)), kTop)}),
                        1e7 - 49 * 400 * kPi * 10, folder);
        }}};
    for (const auto& [name, run] : shapes) {
        const int before = failures;
        try {
            run();
        } catch (const std::exception& error) {
            std::fprintf(stderr, "%s\n", error.what());
            ++failures;
        }
        if (failures != before) std::fprintf(stderr, "FAIL STEP of %s\n", name);
    }
}

}  // namespace

int main(int argc, char** argv) {
    const std::pair<const char*, std::function<void()>> tests[] = {
        {"drilled block", testDrilledBlock}, {"edits", testEditsPropagate},
        {"extents", testExtentsAndPlanes},   {"merged faces", testMergedFaces},
        {"names", testNamesDieWithTheirFaces}, {"scale", testScale},
        {"failures", testFailures},          {"step", [&] { testStep(argc > 1 ? argv[1] : "."); }},
        {"step shapes", [&] { testStepShapes(argc > 1 ? argv[1] : "."); }}};
    for (const auto& [name, run] : tests) {
        try {
            run();
        } catch (const std::exception& error) {
            std::fprintf(stderr, "FAIL %s: %s\n", name, error.what());
            ++failures;
        }
    }
    std::puts(failures == 0 ? "part: all checks passed" : "part: FAILED");
    return failures == 0 ? 0 : 1;
}
