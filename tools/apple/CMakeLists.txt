cmake_minimum_required(VERSION 3.25)
project(AtlasCADCore LANGUAGES CXX)

# Portable core plus guarded C bridge as one static library for a single iOS
# platform. Driven by build-core.sh, which supplies the toolchain settings and
#   -DOCCT_INCLUDE_DIR=<the header directory of a matching OCCT build>

set(OCCT_INCLUDE_DIR "" CACHE PATH "OCCT header directory")
if(NOT IOS)
  message(FATAL_ERROR "Configure through tools/apple/build-core.sh (CMAKE_SYSTEM_NAME=iOS)")
endif()
if(NOT EXISTS "${OCCT_INCLUDE_DIR}/Standard_Version.hxx")
  message(FATAL_ERROR "OCCT_INCLUDE_DIR must contain Standard_Version.hxx: '${OCCT_INCLUDE_DIR}'")
endif()

get_filename_component(atlas_root "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
file(GLOB atlas_bridge_sources CONFIGURE_DEPENDS "${atlas_root}/bridge/*.cpp")
if(NOT atlas_bridge_sources)
  message(FATAL_ERROR "No C++ sources in ${atlas_root}/bridge")
endif()

include("${atlas_root}/cmake/solver.cmake")
add_library(atlas_bridge STATIC
  "${atlas_root}/src/checked.cpp"
  "${atlas_root}/src/fixture.cpp"
  "${atlas_root}/src/import.cpp"
  "${atlas_root}/src/mesh.cpp"
  "${atlas_root}/src/step.cpp"
  "${atlas_root}/src/part.cpp"
  ${atlas_bridge_sources}
  ${ATLAS_SOLVER_OBJECTS})
target_include_directories(atlas_bridge PRIVATE
  "${atlas_root}/src" "${atlas_root}/bridge" "${atlas_root}/bridge/include")
target_include_directories(atlas_bridge SYSTEM PRIVATE "${OCCT_INCLUDE_DIR}")
# Definitions of the static OCCT build that change its public headers.
target_compile_definitions(atlas_bridge PRIVATE OCC_CONVERT_SIGNALS OCCT_NO_PLUGINS)
target_compile_options(atlas_bridge PRIVATE -Wall -Wextra -Wpedantic)
set_target_properties(atlas_bridge PROPERTIES
  CXX_STANDARD 17 CXX_STANDARD_REQUIRED ON CXX_EXTENSIONS OFF)
