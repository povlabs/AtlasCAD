// Guarded C interface over the C++ core. No C++ exception leaves an entry point,
// including OCCT's Standard_Failure.

#include "AtlasCAD.h"

#include "fixture.hpp"
#include "mesh.hpp"
#include "step.hpp"

#include <BRepGProp.hxx>
#include <GProp_GProps.hxx>

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <exception>
#include <filesystem>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <stdexcept>
#include <string>
#include <system_error>
#include <vector>

struct atlas_model {
    TopoDS_Shape shape;  // authoritative; everything below is derived from it
    atlas_model_info info{};
    std::vector<double> positions;
    std::vector<float> normals;
    std::vector<std::uint32_t> indices;
    std::vector<std::uint32_t> faceIds;
};

namespace {

namespace fs = std::filesystem;

// OCCT's STEP translator shares process-wide state, so kernel work is serial.
std::mutex kernelMutex;
std::uint64_t lastRevision = 0;  // guarded by kernelMutex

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

double exactVolume(const TopoDS_Shape& shape) {
    GProp_GProps properties;
    const double error = BRepGProp::VolumeProperties(shape, properties, 1e-9, true);
    if (!(error >= 0.0) || !std::isfinite(properties.Mass())) {
        throw std::runtime_error("volume integration failed");
    }
    return properties.Mass();
}

// Checks, meshes and flattens a shape. kernelMutex must be held.
std::unique_ptr<atlas_model> buildModel(const TopoDS_Shape& shape) {
    atlas::validateFixture(shape);
    const atlas::Mesh mesh = atlas::tessellate(shape, lastRevision + 1);
    atlas::validateFixture(shape);  // meshing must leave the exact solid alone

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

    model->info.volume_mm3 = exactVolume(shape);
    model->info.revision = mesh.revision;
    model->info.face_count = static_cast<std::uint32_t>(mesh.faceCount());
    model->info.vertex_count = static_cast<std::uint32_t>(vertices);
    model->info.triangle_count = static_cast<std::uint32_t>(triangles);
    lastRevision = mesh.revision;
    return model;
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
        *out_model = buildModel(atlas::makeFixture()).release();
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
        *out_model = buildModel(shape).release();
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
            atlas::validateFixture(atlas::readStep(target));
        } catch (...) {
            std::error_code ignored;
            fs::remove(target, ignored);
            throw;
        }
    });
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
