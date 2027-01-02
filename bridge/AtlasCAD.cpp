// Guarded C interface over the C++ core. No C++ exception leaves an entry point,
// including OCCT's Standard_Failure.

#include "AtlasCAD.h"

#include "fixture.hpp"
#include "import.hpp"
#include "mesh.hpp"
#include "part.hpp"
#include "sketch.hpp"
#include "step.hpp"

#include <BRepBndLib.hxx>
#include <Bnd_Box.hxx>

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <exception>
#include <filesystem>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <optional>
#include <stdexcept>
#include <string>
#include <system_error>
#include <vector>

static_assert(ATLAS_FREE_START == atlas::FreeStart && ATLAS_FREE_END == atlas::FreeEnd
              && ATLAS_FREE_CENTER == atlas::FreeCenter && ATLAS_FREE_RADIUS == atlas::FreeRadius);

struct atlas_model {
    TopoDS_Shape shape;  // authoritative; everything below is derived from it
    atlas_model_info info{};
    std::vector<double> positions;
    std::vector<float> normals;
    std::vector<std::uint32_t> indices;
    std::vector<std::uint32_t> faceIds;
    std::vector<atlas_face_info> faces;
    bool fixture = false;  // the reference part, which has stricter checks
};

struct atlas_solid {
    std::vector<std::uint8_t> data;
};

struct atlas_sketch_drag_session {
    atlas::SketchDrag drag;
    std::vector<atlas_sketch_entity> staged;  // the caller's IDs, kinds and marks
};

namespace {

namespace fs = std::filesystem;

// An imported solid can take far more STEP text than the 8 MiB default.
constexpr std::size_t maxExportBytes = 64 * 1024 * 1024;

// OCCT's STEP translator shares process-wide state, so kernel work is serial.
std::mutex kernelMutex;
std::uint64_t lastRevision = 0;  // guarded by kernelMutex

// The sketch solver shares no state with OCCT, but it does use process-wide
// settings, so solving has a lock of its own and never waits for a rebuild. It
// also guards every drag session.
std::mutex solverMutex;

// Always terminated. Other bytes are replaced, because system messages can use
// a legacy code page and truncation could split a UTF-8 sequence.
void report(char* message, std::uint64_t capacity, const char* text) noexcept {
    if (message == nullptr || capacity == 0) {
        return;
    }
    std::uint64_t i = 0;
    for (; i + 1 < capacity && text[i] != '\0'; ++i) {
        const auto byte = static_cast<unsigned char>(text[i]);
        message[i] = byte >= 0x20 && byte < 0x7F ? text[i] : '?';
    }
    message[i] = '\0';
}

// Runs body(stage) and maps any exception to the stage it had reached. The body
// must assign outputs last, with operations that cannot throw.
template <class Body>
atlas_status guarded(char* message, std::uint64_t capacity, Body body) noexcept {
    atlas_status stage = ATLAS_ERROR_INTERNAL;
    try {
        body(stage);
        report(message, capacity, "");
        return ATLAS_OK;
    } catch (const std::bad_alloc&) {
        report(message, capacity, "out of memory");
        return ATLAS_ERROR_OUT_OF_MEMORY;
    } catch (const std::exception& error) {
        const char* const what = error.what();
        report(message, capacity, what != nullptr && *what != '\0' ? what : "unnamed failure");
    } catch (...) {
        report(message, capacity, "unknown exception");
    }
    return stage;
}

bool isUtf8(const std::string& text) {
    for (std::size_t i = 0; i < text.size();) {
        const auto lead = static_cast<unsigned char>(text[i++]);
        if (lead < 0x80) {
            continue;
        }
        const int extra = lead >= 0xF0 ? 3 : lead >= 0xE0 ? 2 : 1;
        if (lead < 0xC2 || lead > 0xF4) {
            return false;
        }
        std::uint32_t code = lead & (0x3Fu >> extra);
        for (int k = 0; k < extra; ++k) {
            if (i == text.size() || (static_cast<unsigned char>(text[i]) & 0xC0) != 0x80) {
                return false;
            }
            code = code << 6 | (static_cast<unsigned char>(text[i++]) & 0x3Fu);
        }
        // Overlong forms, surrogates and values past the last code point.
        if ((extra == 2 && code < 0x800) || (extra == 3 && code < 0x10000)
            || (code >= 0xD800 && code <= 0xDFFF) || code > 0x10FFFF) {
            return false;
        }
    }
    return true;
}

fs::path toPath(const char* utf8) {
    if (utf8 == nullptr || *utf8 == '\0') {
        throw std::invalid_argument("path is null or empty");
    }
    const std::string text(utf8);
    if (!isUtf8(text)) {
        throw std::invalid_argument("path is not valid UTF-8");
    }
    return fs::u8path(text);
}

atlas_frame toFrame(const atlas::Frame& f) {
    return {{f.origin.X(), f.origin.Y(), f.origin.Z()},
            {f.x.X(), f.x.Y(), f.x.Z()},
            {f.y.X(), f.y.Y(), f.y.Z()},
            {f.normal.X(), f.normal.Y(), f.normal.Z()}};
}

// Fine enough to look smooth on screen at any part size.
atlas::Deflection displayDeflection(const TopoDS_Shape& shape) {
    Bnd_Box box;
    BRepBndLib::Add(shape, box);
    const double size = std::sqrt(box.SquareExtent());
    return {std::clamp(size * 5e-4, 1e-3, 1.0), 0.15};
}

// Meshes and flattens a checked shape. kernelMutex must be held.
std::unique_ptr<atlas_model> buildModel(const TopoDS_Shape& shape, atlas::Deflection deflection) {
    const double volume = atlas::solidVolume(shape);
    const atlas::Mesh mesh = atlas::tessellate(shape, lastRevision + 1, deflection);
    // Meshing must leave the exact solid alone.
    atlas::validateSolid(shape);
    if (atlas::solidVolume(shape) != volume) {
        throw std::runtime_error("meshing changed the exact solid");
    }

    std::size_t vertices = 0;
    for (const atlas::FaceMesh& face : mesh.faces) {
        vertices += face.positions.size();
    }
    const std::size_t triangles = mesh.triangleCount();
    constexpr std::size_t limit = std::numeric_limits<std::uint32_t>::max();
    if (vertices > limit || triangles > limit) {
        throw std::length_error("mesh is too large for 32-bit indices");
    }

    auto model = std::make_unique<atlas_model>();
    model->shape = shape;
    model->positions.reserve(3 * vertices);
    model->normals.reserve(3 * vertices);
    model->indices.reserve(3 * triangles);
    model->faceIds.reserve(triangles);
    for (const atlas::FaceMesh& face : mesh.faces) {
        const auto base = static_cast<std::uint32_t>(model->positions.size() / 3);
        for (const atlas::Vec3& p : face.positions) {
            model->positions.insert(model->positions.end(), {p.x, p.y, p.z});
        }
        for (const atlas::Vec3& n : face.normals) {
            model->normals.insert(model->normals.end(),
                                  {static_cast<float>(n.x), static_cast<float>(n.y),
                                   static_cast<float>(n.z)});
        }
        for (const atlas::Triangle& t : face.triangles) {
            model->indices.insert(model->indices.end(),
                                  {base + t[0], base + t[1], base + t[2]});
            model->faceIds.push_back(face.id.index);
        }
    }

    model->faces.resize(mesh.faceCount());
    model->info.volume_mm3 = volume;
    model->info.revision = mesh.revision;
    model->info.face_count = static_cast<std::uint32_t>(mesh.faceCount());
    model->info.vertex_count = static_cast<std::uint32_t>(vertices);
    model->info.triangle_count = static_cast<std::uint32_t>(triangles);
    lastRevision = mesh.revision;
    return model;
}

std::unique_ptr<atlas_model> buildFixture(const TopoDS_Shape& shape) {
    atlas::validateFixture(shape);
    auto model = buildModel(shape, {});
    atlas::validateFixture(shape);
    model->fixture = true;
    return model;
}

std::vector<atlas::Entity> toEntities(const atlas_sketch_entity* entities, std::uint64_t count) {
    if (count > 0 && entities == nullptr) {
        throw std::invalid_argument("entities is null");
    }
    if (count > 100000) {
        throw std::invalid_argument("too many entities");
    }
    std::vector<atlas::Entity> out;
    out.reserve(static_cast<std::size_t>(count));
    for (std::uint64_t i = 0; i < count; ++i) {
        const atlas_sketch_entity& e = entities[i];
        out.push_back({e.id, static_cast<atlas::EntityKind>(e.kind), e.construction != 0,
                       {e.v[0], e.v[1], e.v[2], e.v[3]}});
    }
    return out;
}

std::vector<atlas::SketchConstraint> toConstraints(const atlas_sketch_constraint* constraints,
                                                   std::uint64_t count) {
    if (count > 0 && constraints == nullptr) {
        throw std::invalid_argument("constraints is null");
    }
    if (count > 100000) {
        throw std::invalid_argument("too many constraints");
    }
    std::vector<atlas::SketchConstraint> out;
    out.reserve(static_cast<std::size_t>(count));
    for (std::uint64_t i = 0; i < count; ++i) {
        const atlas_sketch_constraint& c = constraints[i];
        out.push_back({c.id, static_cast<atlas::ConstraintKind>(c.kind),
                       {c.entity_a, static_cast<atlas::PointRole>(c.point_a)},
                       {c.entity_b, static_cast<atlas::PointRole>(c.point_b)}, c.value});
    }
    return out;
}

// IDs, kinds and construction marks stay the caller's.
void takeGeometry(const std::vector<atlas::Entity>& from, std::vector<atlas_sketch_entity>& to) noexcept {
    for (std::size_t i = 0; i < from.size(); ++i) {
        std::copy_n(from[i].v, 4, to[i].v);
    }
}

std::vector<atlas::Feature> toFeatures(const atlas_feature* features, std::uint64_t feature_count,
                                       const atlas_sketch_entity* entities, std::uint64_t entity_count) {
    if (features == nullptr || feature_count == 0 || feature_count > 1000) {
        throw std::invalid_argument("unusable part arguments");
    }
    const std::vector<atlas::Entity> all = toEntities(entities, entity_count);
    std::vector<atlas::Feature> list;
    for (std::uint64_t i = 0; i < feature_count; ++i) {
        const atlas_feature& f = features[i];
        if (f.entity_start > all.size() || f.entity_count > all.size() - f.entity_start) {
            throw std::invalid_argument("a feature refers to entities that are not there");
        }
        const bool imports = f.operation == ATLAS_OPERATION_IMPORT;
        if (imports != (f.solid_data != nullptr) || imports != (f.solid_size != 0)) {
            throw std::invalid_argument("an import, and only an import, needs solid data");
        }
        const auto begin = all.begin() + f.entity_start;
        list.push_back({f.id, static_cast<atlas::Operation>(f.operation),
                        static_cast<atlas::Extent>(f.extent), f.reversed != 0, f.distance,
                        static_cast<atlas::BasePlane>(f.plane),
                        {f.face_feature, static_cast<atlas::FaceRole>(f.face_role), f.face_entity},
                        {begin, begin + f.entity_count},
                        imports ? std::string(reinterpret_cast<const char*>(f.solid_data),
                                              static_cast<std::size_t>(f.solid_size))
                                : std::string()});
    }
    return list;
}

template <class T>
atlas_status copyOut(const std::vector<T>& from, T* to, std::uint64_t capacity) noexcept {
    if (to == nullptr) {
        return ATLAS_ERROR_INVALID_ARGUMENT;
    }
    if (capacity < from.size()) {
        return ATLAS_ERROR_BUFFER_TOO_SMALL;
    }
    std::copy(from.begin(), from.end(), to);
    return ATLAS_OK;
}

// Solves for the C callers. out_free may be null. Runs inside guarded, which
// takes its error code from stage.
void solveInto(const atlas_sketch_entity* entities, std::uint64_t entity_count,
               const atlas_sketch_constraint* constraints, std::uint64_t constraint_count,
               const atlas_sketch_drag* drag, atlas_sketch_entity* out_entities, std::uint32_t* out_free,
               std::uint32_t* out_constraint_ids, atlas_sketch_result* out_result, atlas_status& stage) {
    stage = ATLAS_ERROR_INVALID_ARGUMENT;
    if (out_result == nullptr || (entity_count > 0 && out_entities == nullptr)
        || (constraint_count > 0 && out_constraint_ids == nullptr)) {
        throw std::invalid_argument("unusable sketch arguments");
    }
    const std::vector<atlas::Entity> input = toEntities(entities, entity_count);
    // A copy, because the output may overlap the input in any way.
    std::vector<atlas_sketch_entity> staged(entities, entities + entity_count);
    const std::vector<atlas::SketchConstraint> rules = toConstraints(constraints, constraint_count);
    std::optional<atlas::Drag> pull;
    if (drag != nullptr) {
        pull = atlas::Drag{{drag->entity, static_cast<atlas::PointRole>(drag->point)}, drag->x, drag->y};
    }

    const std::lock_guard<std::mutex> lock(solverMutex);
    const auto finish = [&](const std::vector<std::uint32_t>& ids, int freedom) {
        const std::size_t count = std::min<std::size_t>(ids.size(), rules.size());
        std::copy_n(ids.begin(), count, out_constraint_ids);
        *out_result = {freedom, static_cast<std::uint32_t>(count)};
    };
    try {
        const atlas::SketchSolution solution = atlas::solveSketch(input, rules, pull);
        takeGeometry(solution.entities, staged);
        std::copy(staged.begin(), staged.end(), out_entities);
        if (out_free != nullptr) std::copy(solution.free.begin(), solution.free.end(), out_free);
        finish(solution.redundant, solution.degreesOfFreedom);
    } catch (const std::invalid_argument&) {
        throw;
    } catch (const atlas::SketchConflict& conflict) {
        finish(conflict.constraints, 0);
        stage = ATLAS_ERROR_CONFLICT;
        throw;
    } catch (...) {
        stage = ATLAS_ERROR_UNSOLVED;
        throw;
    }
}

}  // namespace

extern "C" {

uint32_t atlas_abi_version(void) {
    return ATLAS_ABI_VERSION;
}

atlas_status atlas_model_create_drilled_box(atlas_model** out_model, char* error_message,
                                            uint64_t error_capacity) {
    return guarded(error_message, error_capacity, [&](atlas_status& stage) {
        stage = ATLAS_ERROR_INVALID_ARGUMENT;
        if (out_model == nullptr) {
            throw std::invalid_argument("out_model is null");
        }
        stage = ATLAS_ERROR_INTERNAL;
        const std::lock_guard<std::mutex> lock(kernelMutex);
        stage = ATLAS_ERROR_GEOMETRY;
        *out_model = buildFixture(atlas::makeFixture()).release();
    });
}

atlas_status atlas_model_open_step(const char* path, atlas_model** out_model,
                                   char* error_message, uint64_t error_capacity) {
    return guarded(error_message, error_capacity, [&](atlas_status& stage) {
        stage = ATLAS_ERROR_INVALID_ARGUMENT;
        if (out_model == nullptr) {
            throw std::invalid_argument("out_model is null");
        }
        const fs::path source = toPath(path);
        stage = ATLAS_ERROR_INTERNAL;
        const std::lock_guard<std::mutex> lock(kernelMutex);
        stage = ATLAS_ERROR_STEP_READ;
        const TopoDS_Shape shape = atlas::readStep(source);
        stage = ATLAS_ERROR_GEOMETRY;
        *out_model = buildFixture(shape).release();
    });
}

atlas_status atlas_model_export_step(const atlas_model* model, const char* path,
                                     char* error_message, uint64_t error_capacity) {
    return guarded(error_message, error_capacity, [&](atlas_status& stage) {
        stage = ATLAS_ERROR_INVALID_ARGUMENT;
        if (model == nullptr) {
            throw std::invalid_argument("model is null");
        }
        const fs::path target = toPath(path);
        stage = ATLAS_ERROR_INTERNAL;
        const std::lock_guard<std::mutex> lock(kernelMutex);
        stage = ATLAS_ERROR_STEP_WRITE;
        if (fs::exists(fs::symlink_status(target))) {
            stage = ATLAS_ERROR_PATH_EXISTS;
            throw std::invalid_argument("STEP staging path already exists");
        }
        atlas::writeStep(model->shape, target);
        // The file is ours from here on.
        try {
            const TopoDS_Shape read = atlas::readStep(target, maxExportBytes);
            if (model->fixture) {
                atlas::validateFixture(read);
            }
            atlas::validateSolid(read);
            const double expected = model->info.volume_mm3;
            if (std::fabs(atlas::solidVolume(read) - expected) > 1e-6 * expected) {
                throw std::runtime_error("the written STEP file has a different volume");
            }
        } catch (...) {
            std::error_code ignored;
            fs::remove(target, ignored);
            throw;
        }
    });
}

atlas_status atlas_sketch_solve(const atlas_sketch_entity* entities, uint64_t entity_count,
                                const atlas_sketch_constraint* constraints,
                                uint64_t constraint_count, const atlas_sketch_drag* drag,
                                atlas_sketch_entity* out_entities, uint32_t* out_constraint_ids,
                                atlas_sketch_result* out_result, char* error_message,
                                uint64_t error_capacity) {
    return guarded(error_message, error_capacity, [&](atlas_status& stage) {
        solveInto(entities, entity_count, constraints, constraint_count, drag, out_entities, nullptr,
                  out_constraint_ids, out_result, stage);
    });
}

atlas_status atlas_sketch_analyze(const atlas_sketch_entity* entities, uint64_t entity_count,
                                  const atlas_sketch_constraint* constraints,
                                  uint64_t constraint_count, atlas_sketch_entity* out_entities,
                                  uint32_t* out_free, uint64_t free_capacity,
                                  uint32_t* out_constraint_ids, atlas_sketch_result* out_result,
                                  char* error_message, uint64_t error_capacity) {
    return guarded(error_message, error_capacity, [&](atlas_status& stage) {
        stage = ATLAS_ERROR_INVALID_ARGUMENT;
        if (entity_count > 0 && out_free == nullptr) {
            throw std::invalid_argument("out_free is null");
        }
        if (free_capacity < entity_count) {
            stage = ATLAS_ERROR_BUFFER_TOO_SMALL;
            throw std::invalid_argument("out_free is too small");
        }
        solveInto(entities, entity_count, constraints, constraint_count, nullptr, out_entities, out_free,
                  out_constraint_ids, out_result, stage);
    });
}

atlas_status atlas_sketch_drag_begin(const atlas_sketch_entity* entities, uint64_t entity_count,
                                     const atlas_sketch_constraint* constraints,
                                     uint64_t constraint_count, uint32_t entity, int32_t point,
                                     atlas_sketch_drag_session** out_session, char* error_message,
                                     uint64_t error_capacity) {
    return guarded(error_message, error_capacity, [&](atlas_status& stage) {
        stage = ATLAS_ERROR_INVALID_ARGUMENT;
        if (out_session == nullptr) {
            throw std::invalid_argument("out_session is null");
        }
        const std::vector<atlas::Entity> input = toEntities(entities, entity_count);
        const std::vector<atlas::SketchConstraint> rules = toConstraints(constraints, constraint_count);
        const atlas::Reference dragged{entity, static_cast<atlas::PointRole>(point)};

        const std::lock_guard<std::mutex> lock(solverMutex);
        try {
            *out_session = new atlas_sketch_drag_session{
                {input, rules, dragged}, {entities, entities + entity_count}};
        } catch (const std::invalid_argument&) {
            throw;
        } catch (const atlas::SketchConflict&) {
            stage = ATLAS_ERROR_CONFLICT;
            throw;
        } catch (...) {
            stage = ATLAS_ERROR_UNSOLVED;
            throw;
        }
    });
}

atlas_status atlas_sketch_drag_move(atlas_sketch_drag_session* session, double x, double y,
                                    atlas_sketch_entity* out_entities, uint64_t capacity,
                                    char* error_message, uint64_t error_capacity) {
    return guarded(error_message, error_capacity, [&](atlas_status& stage) {
        stage = ATLAS_ERROR_INVALID_ARGUMENT;
        if (session == nullptr || out_entities == nullptr) {
            throw std::invalid_argument("session or out_entities is null");
        }
        // The number of entities never changes, so this needs no lock.
        if (capacity < session->staged.size()) {
            stage = ATLAS_ERROR_BUFFER_TOO_SMALL;
            throw std::invalid_argument("out_entities is too small");
        }
        const std::lock_guard<std::mutex> lock(solverMutex);
        try {
            takeGeometry(session->drag.moveTo(x, y), session->staged);
        } catch (const std::invalid_argument&) {
            throw;
        } catch (...) {
            stage = ATLAS_ERROR_UNSOLVED;
            throw;
        }
        std::copy(session->staged.begin(), session->staged.end(), out_entities);
    });
}

void atlas_sketch_drag_destroy(atlas_sketch_drag_session* session) {
    delete session;
}

atlas_status atlas_model_build(const atlas_feature* features, uint64_t feature_count,
                               const atlas_sketch_entity* entities, uint64_t entity_count,
                               atlas_model** out_model, uint32_t* out_failed_feature,
                               char* error_message, uint64_t error_capacity) {
    return guarded(error_message, error_capacity, [&](atlas_status& stage) {
        stage = ATLAS_ERROR_INVALID_ARGUMENT;
        if (out_model == nullptr) {
            throw std::invalid_argument("out_model is null");
        }
        const std::vector<atlas::Feature> list = toFeatures(features, feature_count, entities, entity_count);
        stage = ATLAS_ERROR_INTERNAL;
        const std::lock_guard<std::mutex> lock(kernelMutex);
        stage = ATLAS_ERROR_GEOMETRY;
        std::uint32_t failed = 0;
        try {
            const atlas::Part part = atlas::buildPart(list);
            failed = list.back().id;  // blamed if the finished part cannot be shown
            auto model = buildModel(part.shape, displayDeflection(part.shape));
            if (part.faces.size() != model->faces.size()) {
                throw std::runtime_error("faces and mesh disagree");
            }
            for (std::size_t i = 0; i < part.faces.size(); ++i) {
                const atlas::PartFace& face = part.faces[i];
                atlas_face_info& out = model->faces[i];
                out.planar = face.planar ? 1 : 0;
                if (face.planar) {
                    out.frame = toFrame(face.frame);
                }
                if (!face.names.empty()) {
                    out.feature = face.names.front().feature;
                    out.role = static_cast<std::int32_t>(face.names.front().role);
                    out.entity = face.names.front().entity;
                }
            }
            *out_model = model.release();
        } catch (const atlas::FeatureError& error) {
            if (out_failed_feature != nullptr) {
                *out_failed_feature = error.feature;
            }
            throw;
        } catch (...) {
            if (out_failed_feature != nullptr) {
                *out_failed_feature = failed;
            }
            throw;
        }
    });
}

atlas_status atlas_feature_frame(const atlas_feature* features, uint64_t feature_count,
                                 const atlas_sketch_entity* entities, uint64_t entity_count,
                                 atlas_frame* out_frame, uint32_t* out_failed_feature,
                                 char* error_message, uint64_t error_capacity) {
    return guarded(error_message, error_capacity, [&](atlas_status& stage) {
        stage = ATLAS_ERROR_INVALID_ARGUMENT;
        if (out_frame == nullptr) {
            throw std::invalid_argument("out_frame is null");
        }
        const std::vector<atlas::Feature> list = toFeatures(features, feature_count, entities, entity_count);
        stage = ATLAS_ERROR_INTERNAL;
        const std::lock_guard<std::mutex> lock(kernelMutex);
        stage = ATLAS_ERROR_GEOMETRY;
        try {
            *out_frame = toFrame(atlas::lastFrame(list));
        } catch (const atlas::FeatureError& error) {
            if (out_failed_feature != nullptr) {
                *out_failed_feature = error.feature;
            }
            throw;
        }
    });
}

atlas_status atlas_base_plane(int32_t plane, atlas_frame* out_frame) {
    if (out_frame == nullptr || plane < ATLAS_PLANE_XY || plane > ATLAS_PLANE_YZ) {
        return ATLAS_ERROR_INVALID_ARGUMENT;
    }
    return guarded(nullptr, 0, [&](atlas_status&) {
        *out_frame = toFrame(atlas::baseFrame(static_cast<atlas::BasePlane>(plane)));
    });
}

atlas_status atlas_solid_import_step(const char* path, atlas_solid** out_solid,
                                     char* error_message, uint64_t error_capacity) {
    return guarded(error_message, error_capacity, [&](atlas_status& stage) {
        stage = ATLAS_ERROR_INVALID_ARGUMENT;
        if (out_solid == nullptr) {
            throw std::invalid_argument("out_solid is null");
        }
        const fs::path source = toPath(path);
        stage = ATLAS_ERROR_INTERNAL;
        const std::lock_guard<std::mutex> lock(kernelMutex);
        stage = ATLAS_ERROR_IMPORT;
        const std::string data = atlas::encodeSolid(atlas::importStep(source));
        auto solid = std::make_unique<atlas_solid>();
        solid->data.assign(data.begin(), data.end());
        *out_solid = solid.release();
    });
}

atlas_status atlas_solid_get_size(const atlas_solid* solid, uint64_t* out_size) {
    if (solid == nullptr || out_size == nullptr) {
        return ATLAS_ERROR_INVALID_ARGUMENT;
    }
    *out_size = solid->data.size();
    return ATLAS_OK;
}

atlas_status atlas_solid_copy_data(const atlas_solid* solid, uint8_t* out_data,
                                   uint64_t capacity) {
    return solid == nullptr ? ATLAS_ERROR_INVALID_ARGUMENT
                            : copyOut(solid->data, out_data, capacity);
}

void atlas_solid_destroy(atlas_solid* solid) {
    delete solid;
}

void atlas_model_destroy(atlas_model* model) {
    delete model;
}

atlas_status atlas_model_get_info(const atlas_model* model, atlas_model_info* out_info) {
    if (model == nullptr || out_info == nullptr) {
        return ATLAS_ERROR_INVALID_ARGUMENT;
    }
    *out_info = model->info;
    return ATLAS_OK;
}

atlas_status atlas_model_copy_faces(const atlas_model* model, atlas_face_info* out_faces,
                                    uint64_t capacity) {
    return model == nullptr ? ATLAS_ERROR_INVALID_ARGUMENT
                            : copyOut(model->faces, out_faces, capacity);
}

atlas_status atlas_model_copy_positions(const atlas_model* model, double* out_xyz,
                                        uint64_t capacity) {
    return model == nullptr ? ATLAS_ERROR_INVALID_ARGUMENT
                            : copyOut(model->positions, out_xyz, capacity);
}

atlas_status atlas_model_copy_normals(const atlas_model* model, float* out_xyz,
                                      uint64_t capacity) {
    return model == nullptr ? ATLAS_ERROR_INVALID_ARGUMENT
                            : copyOut(model->normals, out_xyz, capacity);
}

atlas_status atlas_model_copy_indices(const atlas_model* model, uint32_t* out_indices,
                                      uint64_t capacity) {
    return model == nullptr ? ATLAS_ERROR_INVALID_ARGUMENT
                            : copyOut(model->indices, out_indices, capacity);
}

atlas_status atlas_model_copy_face_ids(const atlas_model* model, uint32_t* out_face_ids,
                                       uint64_t capacity) {
    return model == nullptr ? ATLAS_ERROR_INVALID_ARGUMENT
                            : copyOut(model->faceIds, out_face_ids, capacity);
}

}  // extern "C"
