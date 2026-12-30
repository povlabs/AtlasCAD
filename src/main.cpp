// Phase 1 portable proof: headless command line over the fixture, mesh and STEP
// code. tools/export.cmake drives "make" and "verify" in separate processes.
//
// Exit codes: 0 success, 1 operation failed, 2 incorrect usage.

#include "fixture.hpp"
#include "mesh.hpp"
#include "step.hpp"

#include <cstddef>
#include <exception>
#include <filesystem>
#include <iostream>
#include <stdexcept>
#include <string>
#include <system_error>
#include <vector>

namespace {

namespace fs = std::filesystem;

constexpr int kOk = 0;
constexpr int kFailed = 1;
constexpr int kUsage = 2;

int usage()
{
    std::cerr << "usage: atlas_proof make <new staging .step path>\n"
                 "       atlas_proof verify <path>\n"
                 "       atlas_proof fail <path>\n"
                 "       atlas_proof writable <path>\n";
    return kUsage;
}

int make(const fs::path& path)
{
    const TopoDS_Shape shape = atlas::makeFixture();
    atlas::validateFixture(shape);
    const std::string before = atlas::signature(shape);

    const atlas::Mesh mesh = atlas::tessellate(shape, 1);

    // Meshing must leave the exact geometry alone.
    atlas::validateFixture(shape);
    const std::string after = atlas::signature(shape);
    if (after != before) {
        throw std::runtime_error("tessellation changed the exact geometry: '" +
                                 before + "' became '" + after + "'");
    }

    atlas::writeStep(shape, path);

    std::size_t vertices = 0;
    for (const atlas::FaceMesh& face : mesh.faces) {
        vertices += face.positions.size();
    }
    std::cout << "MESH revision=" << mesh.revision
              << " faces=" << mesh.faceCount()
              << " vertices=" << vertices
              << " triangles=" << mesh.triangleCount() << '\n'
              << "SIGNATURE " << after << '\n';
    return kOk;
}

int verify(const fs::path& path)
{
    atlas::validateFixture(atlas::readStep(path));
    std::cout << "verified: " << path.u8string() << '\n';
    return kOk;
}

// Injects a failed edit on top of a valid model: a well-formed solid with the
// wrong bore radius is rejected and the last good model is kept. The path names
// the would-be output and is never touched.
int fail(const fs::path& path)
{
    const TopoDS_Shape model = atlas::makeFixture();
    atlas::validateFixture(model);
    const std::string lastGood = atlas::signature(model);

    std::string reason;
    {
        // Scoped so that a rejected candidate cannot outlive its check.
        const TopoDS_Shape candidate = atlas::makeFixture(6.0);
        try {
            atlas::validateFixture(candidate);
        } catch (const std::exception& error) {
            reason = error.what();
        }
    }
    if (reason.empty()) {
        throw std::runtime_error(
            "injected failure was not detected: 6 mm bore candidate validated");
    }

    atlas::validateFixture(model);
    if (atlas::signature(model) != lastGood) {
        throw std::runtime_error(
            "rollback failed: the last good model changed");
    }

    std::cerr << "injected operation failed: " << reason << '\n'
              << "candidate discarded; last good model preserved: " << lastGood
              << '\n'
              << "nothing written to: " << path.u8string() << '\n';
    return kFailed;
}

// Succeeds if the path is free, or is a regular file that its owner may write.
// Looks at the file's own attributes only; it does not prove a write will work.
int writable(const fs::path& path)
{
    std::error_code error;
    const fs::file_status status = fs::symlink_status(path, error);
    if (status.type() == fs::file_type::not_found) {
        return kOk;
    }

    const char* problem = nullptr;
    if (error) {
        std::cerr << "not writable: " << path.u8string() << ": "
                  << error.message() << '\n';
        return kFailed;
    }
    if (fs::is_symlink(status)) {
        problem = "is a symbolic link";
    } else if (!fs::is_regular_file(status)) {
        problem = "is not a regular file";
    } else if ((status.permissions() & fs::perms::owner_write) ==
               fs::perms::none) {
        problem = "is read-only";
    }
    if (problem != nullptr) {
        std::cerr << "not writable: " << path.u8string() << ' ' << problem
                  << '\n';
        return kFailed;
    }
    return kOk;
}

int run(const std::vector<fs::path>& arguments)
{
    if (arguments.size() != 2 || arguments[1].empty()) {
        return usage();
    }
    const fs::path& command = arguments[0];
    const fs::path& path = arguments[1];

    int (*action)(const fs::path&) = nullptr;
    if (command.native() == fs::path("make").native()) {
        action = make;
    } else if (command.native() == fs::path("verify").native()) {
        action = verify;
    } else if (command.native() == fs::path("fail").native()) {
        action = fail;
    } else if (command.native() == fs::path("writable").native()) {
        action = writable;
    } else {
        return usage();
    }

    const int result = action(path);
    if (!std::cout.flush()) {
        std::cerr << "atlas_proof: cannot write to standard output\n";
        return kFailed;
    }
    return result;
}

template <typename Character>
int guardedMain(int argc, Character* argv[])
{
    try {
        std::vector<fs::path> arguments;
        for (int i = 1; i < argc; ++i) {
            arguments.emplace_back(argv[i]);
        }
        return run(arguments);
    } catch (const std::exception& error) {
        // Includes OCCT's Standard_Failure.
        std::cerr << "atlas_proof: error: " << error.what() << '\n';
    } catch (...) {
        std::cerr << "atlas_proof: error: unknown exception\n";
    }
    return kFailed;
}

} // namespace

// wmain keeps non-ANSI characters in Windows paths intact.
#ifdef _WIN32
int wmain(int argc, wchar_t* argv[])
#else
int main(int argc, char* argv[])
#endif
{
    return guardedMain(argc, argv);
}
