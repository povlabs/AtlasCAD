# Sets ATLAS_SOLVER_OBJECTS: PlaneGCS plus src/sketch.cpp, whose header is plain
# C++17. Used by the Windows and the Apple build.
#   ATLAS_EIGEN_DIR  directory holding Eigen/Core; fetched once when empty

get_filename_component(atlas_solver_root "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)
set(ATLAS_EIGEN_DIR "" CACHE PATH "Eigen 3.4.0 source directory")
set(atlas_eigen "${ATLAS_EIGEN_DIR}")
if(NOT atlas_eigen)
  set(atlas_eigen "${atlas_solver_root}/build/eigen/eigen-3.4.0")
  if(NOT EXISTS "${atlas_eigen}/Eigen/Core")
    set(archive "${atlas_solver_root}/build/eigen/eigen-3.4.0.tar.gz")
    file(DOWNLOAD "https://gitlab.com/libeigen/eigen/-/archive/3.4.0/eigen-3.4.0.tar.gz" "${archive}"
      EXPECTED_HASH SHA256=8586084f71f9bde545ee7fa6d00288b264a2b7ac3607b974e54d13e7162c1c72
      TLS_VERIFY ON)
    file(ARCHIVE_EXTRACT INPUT "${archive}" DESTINATION "${atlas_solver_root}/build/eigen")
  endif()
endif()
if(NOT EXISTS "${atlas_eigen}/Eigen/Core")
  message(FATAL_ERROR "Eigen/Core not found in '${atlas_eigen}'")
endif()

set(planegcs "${atlas_solver_root}/third_party/freecad/Sketcher/App/planegcs")
add_library(atlas_planegcs OBJECT
  "${planegcs}/Constraints.cpp" "${planegcs}/GCS.cpp" "${planegcs}/Geo.cpp"
  "${planegcs}/SubSystem.cpp" "${planegcs}/qp_eq.cpp")
add_library(atlas_sketch OBJECT "${atlas_solver_root}/src/sketch.cpp")
target_include_directories(atlas_sketch PRIVATE "${atlas_solver_root}/src")

foreach(target atlas_planegcs atlas_sketch)
  target_include_directories(${target} SYSTEM PRIVATE
    "${planegcs}" "${atlas_solver_root}/third_party/freecad-shim" "${atlas_eigen}")
  # EIGEN_NO_DEBUG matches FreeCAD's own build of the solver. C++23 is for
  # std::unreachable.
  target_compile_definitions(${target} PRIVATE EIGEN_NO_DEBUG EIGEN_MPL2_ONLY)
  set_target_properties(${target} PROPERTIES
    CXX_STANDARD 23 CXX_STANDARD_REQUIRED ON CXX_EXTENSIONS OFF)
endforeach()

# Third-party warnings are not ours to fix. Replaces inherited options.
if(MSVC)
  set_target_properties(atlas_planegcs PROPERTIES COMPILE_OPTIONS "/bigobj;/W0;/permissive-;/utf-8")
  target_compile_options(atlas_sketch PRIVATE /bigobj /external:W0)
else()
  set_target_properties(atlas_planegcs PROPERTIES COMPILE_OPTIONS "-w")
endif()

set(ATLAS_SOLVER_OBJECTS $<TARGET_OBJECTS:atlas_planegcs> $<TARGET_OBJECTS:atlas_sketch>)
