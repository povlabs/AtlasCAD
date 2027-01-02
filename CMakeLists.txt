cmake_minimum_required(VERSION 3.25)
project(AtlasCAD LANGUAGES C CXX)

# Phase 1 portable, headless proof. OCCT is consumed from a build tree (or any
# other layout) through explicit paths; Debug and Release need matching ones:
#   -DOCCT_INCLUDE_DIR=<dir containing Standard_Version.hxx>
#   -DOCCT_LIBRARY_DIR=<dir containing the TK* import libraries>
#   -DOCCT_BIN_DIR=<dir containing the TK* DLLs>   (shared builds on Windows)

get_property(atlas_multi_config GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(atlas_multi_config OR NOT CMAKE_BUILD_TYPE)
  message(FATAL_ERROR
    "Use a single-config generator (Ninja) and set CMAKE_BUILD_TYPE to match the OCCT build.")
endif()

set(OCCT_INCLUDE_DIR "" CACHE PATH "OCCT header directory")
set(OCCT_LIBRARY_DIR "" CACHE PATH "OCCT library directory for this build type")
set(OCCT_BIN_DIR "" CACHE PATH "OCCT DLL directory for this build type")

if(NOT EXISTS "${OCCT_INCLUDE_DIR}/Standard_Version.hxx")
  message(FATAL_ERROR "OCCT_INCLUDE_DIR must contain Standard_Version.hxx: '${OCCT_INCLUDE_DIR}'")
endif()
if(NOT IS_DIRECTORY "${OCCT_LIBRARY_DIR}")
  message(FATAL_ERROR "OCCT_LIBRARY_DIR is not a directory: '${OCCT_LIBRARY_DIR}'")
endif()
if(WIN32 AND NOT EXISTS "${OCCT_BIN_DIR}/TKernel.dll")
  message(FATAL_ERROR "OCCT_BIN_DIR must contain TKernel.dll (shared build): '${OCCT_BIN_DIR}'")
endif()

# Direct link dependencies only; transitive toolkits are resolved by OCCT's DLLs.
set(atlas_occt_toolkits
  TKDESTEP TKXSBase TKMesh TKOffset TKFillet TKShHealing TKBO TKPrim TKTopAlgo TKBRep TKGeomBase TKG3d TKG2d
  TKMath TKernel)

set(atlas_occt_libraries "")
foreach(toolkit IN LISTS atlas_occt_toolkits)
  # NO_CACHE: a changed OCCT_LIBRARY_DIR must never leave stale libraries behind.
  find_library(atlas_${toolkit} NAMES ${toolkit}
    PATHS "${OCCT_LIBRARY_DIR}" NO_DEFAULT_PATH NO_CACHE)
  if(NOT atlas_${toolkit})
    message(FATAL_ERROR "OCCT toolkit ${toolkit} not found in '${OCCT_LIBRARY_DIR}'")
  endif()
  list(APPEND atlas_occt_libraries "${atlas_${toolkit}}")
endforeach()

add_library(atlas_occt INTERFACE)
target_include_directories(atlas_occt SYSTEM INTERFACE "${OCCT_INCLUDE_DIR}")
target_link_libraries(atlas_occt INTERFACE ${atlas_occt_libraries})
target_compile_features(atlas_occt INTERFACE cxx_std_17)

set(CMAKE_CXX_EXTENSIONS OFF)
if(WIN32)
  target_compile_definitions(atlas_occt INTERFACE _USE_MATH_DEFINES NOMINMAX)
endif()
if(MSVC)
  add_compile_options(/W4 /permissive- /utf-8)
else()
  add_compile_options(-Wall -Wextra -Wpedantic)
endif()

include(cmake/solver.cmake)
add_library(atlas_core STATIC src/checked.cpp src/fixture.cpp src/import.cpp src/mesh.cpp src/part.cpp
  src/step.cpp
  ${ATLAS_SOLVER_OBJECTS})
target_include_directories(atlas_core PUBLIC src)
target_link_libraries(atlas_core PUBLIC atlas_occt)

# The only boundary applications link against; its public header is pure C.
add_library(atlas_bridge STATIC bridge/AtlasCAD.cpp)
target_include_directories(atlas_bridge PUBLIC bridge/include)
target_link_libraries(atlas_bridge PRIVATE atlas_core)

add_executable(atlas_proof src/main.cpp)
target_link_libraries(atlas_proof PRIVATE atlas_core)

add_executable(atlas_drag_benchmark tools/drag-benchmark.cpp)
target_link_libraries(atlas_drag_benchmark PRIVATE atlas_core)

add_executable(atlas_check_benchmark tools/check-benchmark.cpp)
target_link_libraries(atlas_check_benchmark PRIVATE atlas_core)

include(CTest)
if(BUILD_TESTING)
  add_executable(atlas_smoke tests/smoke.cpp)
  target_link_libraries(atlas_smoke PRIVATE atlas_occt)
  add_test(NAME occt_smoke COMMAND atlas_smoke)

  foreach(check IN ITEMS fixture mesh step)
    add_executable(atlas_${check}_test tests/${check}.cpp)
    target_link_libraries(atlas_${check}_test PRIVATE atlas_core)
  endforeach()
  foreach(check import sketch part checked flange)
    add_executable(atlas_${check}_test tests/${check}.cpp)
    target_link_libraries(atlas_${check}_test PRIVATE atlas_core)
  endforeach()
  # A real C consumer that sees nothing but the public header.
  add_executable(atlas_bridge_test tests/bridge.c)
  find_package(Threads REQUIRED)
  target_link_libraries(atlas_bridge_test PRIVATE atlas_bridge Threads::Threads)
  set_target_properties(atlas_bridge_test PROPERTIES
    C_STANDARD 99 C_STANDARD_REQUIRED ON C_EXTENSIONS OFF)
  # Relative paths inside the test keep it independent of argv encoding.
  file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/bridge-test")

  add_test(NAME fixture COMMAND atlas_fixture_test)
  add_test(NAME sketch COMMAND atlas_sketch_test)
  add_test(NAME part COMMAND atlas_part_test "${CMAKE_CURRENT_BINARY_DIR}")
  add_test(NAME import COMMAND atlas_import_test "${CMAKE_CURRENT_BINARY_DIR}"
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/step-files")
  add_test(NAME checked COMMAND atlas_checked_test)
  add_test(NAME flange COMMAND atlas_flange_test)
  add_test(NAME mesh COMMAND atlas_mesh_test)
  add_test(NAME step COMMAND atlas_step_test "${CMAKE_CURRENT_BINARY_DIR}")
  add_test(NAME pipeline COMMAND "${CMAKE_COMMAND}"
    "-DPROGRAM=$<TARGET_FILE:atlas_proof>" "-DWORK=${CMAKE_CURRENT_BINARY_DIR}"
    -P "${CMAKE_CURRENT_SOURCE_DIR}/tests/pipeline.cmake")
  # One frame of the long chain takes many seconds in Debug.
  add_test(NAME drag_benchmark COMMAND "${CMAKE_COMMAND}"
    "-DPROGRAM=$<TARGET_FILE:atlas_drag_benchmark>" "-DFRAMES=$<IF:$<CONFIG:Debug>,1,3>"
    -P "${CMAKE_CURRENT_SOURCE_DIR}/tests/drag-benchmark.cmake")
  add_test(NAME check_benchmark COMMAND "${CMAKE_COMMAND}"
    "-DPROGRAM=$<TARGET_FILE:atlas_check_benchmark>"
    -P "${CMAKE_CURRENT_SOURCE_DIR}/tests/check-benchmark.cmake")
  add_test(NAME bridge COMMAND atlas_bridge_test
    WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/bridge-test")
  set_tests_properties(occt_smoke fixture sketch part import flange mesh step bridge PROPERTIES TIMEOUT 60)
  set_tests_properties(pipeline drag_benchmark checked check_benchmark PROPERTIES TIMEOUT 300)
  if(WIN32)
    set_property(TEST occt_smoke fixture sketch part import checked flange mesh step pipeline
      drag_benchmark check_benchmark bridge PROPERTY
      ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${OCCT_BIN_DIR}")
  endif()
endif()
