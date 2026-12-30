# End-to-end export, determinism and failure checks (P1.4-5).
#
#   cmake -DPROGRAM=<absolute atlas_proof> -DWORK=<build directory> -P tests/pipeline.cmake
#
# PATH must already contain the OCCT DLLs. Everything is written to a new
# subdirectory of WORK, removed on success and kept for inspection on failure.
# No directory which existed beforehand is ever removed.
cmake_minimum_required(VERSION 3.25)

foreach(argument PROGRAM WORK)
  if(NOT DEFINED ${argument} OR "${${argument}}" STREQUAL "")
    message(FATAL_ERROR "pipeline: -D${argument}=<absolute path> is required")
  endif()
  cmake_path(IS_ABSOLUTE ${argument} is_absolute)
  if(NOT is_absolute)
    message(FATAL_ERROR "pipeline: ${argument} must be absolute: '${${argument}}'")
  endif()
endforeach()

set(export_script "${CMAKE_CURRENT_LIST_DIR}/../tools/export.cmake")
string(RANDOM LENGTH 8 token)
cmake_path(SET run NORMALIZE "${WORK}/pipeline ${token}")  # space on purpose
if(IS_SYMLINK "${WORK}")
  message(FATAL_ERROR "pipeline: WORK must not be a link: '${WORK}'")
endif()
if(EXISTS "${run}" OR IS_SYMLINK "${run}")
  message(FATAL_ERROR "pipeline: run directory already exists: '${run}'")
endif()
file(MAKE_DIRECTORY "${run}")

# Runs the real wrapper; sets result, stdout and stderr. Extra args are -D options.
function(run_export output)
  execute_process(
    COMMAND "${CMAKE_COMMAND}" "-DPROGRAM=${PROGRAM}" "-DOUTPUT=${output}"
            ${ARGN} -P "${export_script}"
    TIMEOUT 300
    RESULT_VARIABLE result
    OUTPUT_VARIABLE stdout
    ERROR_VARIABLE stderr
    OUTPUT_STRIP_TRAILING_WHITESPACE)
  set(result "${result}" PARENT_SCOPE)
  set(stdout "${stdout}" PARENT_SCOPE)
  set(stderr "${stderr}" PARENT_SCOPE)
endfunction()

function(snapshot variable)
  file(GLOB entries LIST_DIRECTORIES true RELATIVE "${run}" "${run}/*" "${run}/.*")
  list(REMOVE_DUPLICATES entries)
  list(SORT entries)
  set(${variable} "${entries}" PARENT_SCOPE)
endfunction()

# The export must fail, print no signature, add or remove nothing in the run
# directory and leave the existing file 'previous' byte for byte.
function(expect_export_failure label output previous)
  snapshot(before)
  if(NOT previous STREQUAL "")
    file(SHA256 "${previous}" hash_before)
  endif()
  run_export("${output}" ${ARGN})
  if(result STREQUAL "0")
    message(FATAL_ERROR "pipeline: ${label}: export succeeded")
  endif()
  if(stdout MATCHES "SIGNATURE ")
    message(FATAL_ERROR "pipeline: ${label}: signature printed on failure")
  endif()
  snapshot(after)
  if(NOT before STREQUAL after)
    message(FATAL_ERROR "pipeline: ${label}: files changed: '${before}' -> '${after}'")
  endif()
  if(NOT previous STREQUAL "")
    file(SHA256 "${previous}" hash_after)
    if(NOT hash_before STREQUAL hash_after)
      message(FATAL_ERROR "pipeline: ${label}: previous file changed")
    endif()
  endif()
  set(stderr "${stderr}" PARENT_SCOPE)
  message(STATUS "passed: ${label}")
endfunction()

# "verify" must report an ordinary error (not crash or time out) and write nothing.
function(expect_verify_failure label input)
  snapshot(before)
  execute_process(
    COMMAND "${PROGRAM}" verify "${input}"
    TIMEOUT 120
    RESULT_VARIABLE result
    OUTPUT_QUIET ERROR_QUIET)
  if(NOT result MATCHES "^[0-9]+$" OR result EQUAL 0 OR result GREATER 255)
    message(FATAL_ERROR "pipeline: ${label}: expected an error exit, got '${result}'")
  endif()
  snapshot(after)
  if(NOT before STREQUAL after)
    message(FATAL_ERROR "pipeline: ${label}: files changed: '${before}' -> '${after}'")
  endif()
  message(STATUS "passed: ${label}")
endfunction()

# Ten fresh export+verify runs; all but the first replace an existing file.
set(artifact "${run}/fixture.step")
foreach(iteration RANGE 1 10)
  run_export("${artifact}")
  if(NOT result STREQUAL "0")
    message(FATAL_ERROR "pipeline: run ${iteration} failed (${result})\n${stderr}")
  endif()
  if(NOT stdout MATCHES "^SIGNATURE [^\r\n]+$")
    message(FATAL_ERROR "pipeline: run ${iteration}: bad signature output '${stdout}'")
  endif()
  if(iteration EQUAL 1)
    set(expected "${stdout}")
  elseif(NOT stdout STREQUAL expected)
    message(FATAL_ERROR "pipeline: run ${iteration} differs:\n${expected}\n${stdout}")
  endif()
  snapshot(entries)
  if(NOT entries STREQUAL "fixture.step")
    message(FATAL_ERROR "pipeline: run ${iteration} left files: '${entries}'")
  endif()
endforeach()
message(STATUS "passed: 10 runs agree: ${expected}")

# Injected geometry failure, through the actual wrapper.
expect_export_failure("injected failure keeps previous file"
  "${artifact}" "${artifact}" -DATLAS_MAKE_COMMAND=fail)
if(NOT stderr MATCHES "'fail' failed" OR NOT stderr MATCHES "candidate discarded"
   OR NOT stderr MATCHES "bore radius is wrong")
  message(FATAL_ERROR "pipeline: injection did not fail in the 'fail' command:\n${stderr}")
endif()
expect_export_failure("injected failure creates no file"
  "${run}/absent.step" "" -DATLAS_MAKE_COMMAND=fail)
expect_export_failure("process timeout keeps previous file"
  "${artifact}" "${artifact}" -DATLAS_TIMEOUT=0.001)

# Unusable destinations.
file(WRITE "${run}/notes.txt" "keep")
expect_export_failure("non-STEP destination" "${run}/notes.txt" "${run}/notes.txt")
file(MAKE_DIRECTORY "${run}/directory.step")
expect_export_failure("directory destination" "${run}/directory.step" "")
file(GLOB inside "${run}/directory.step/*" "${run}/directory.step/.*")
if(NOT inside STREQUAL "")
  message(FATAL_ERROR "pipeline: something was written into the directory: ${inside}")
endif()
expect_export_failure("missing parent directory" "${run}/missing/out.step" "")
expect_export_failure("relative destination" "relative.step" "")

file(CREATE_LINK "${artifact}" "${run}/link.step" SYMBOLIC RESULT link_result)
if(link_result STREQUAL "0")
  expect_export_failure("symlink destination" "${run}/link.step" "${artifact}")
  if(NOT IS_SYMLINK "${run}/link.step")
    message(FATAL_ERROR "pipeline: symlink destination was replaced")
  endif()
else()
  message(STATUS "SKIPPED: symlink destination (cannot create links: ${link_result})")
endif()

if(WIN32)
  # Read-only destination: rejected by the "writable" check before the rename.
  set(readonly "${run}/readonly.step")
  file(COPY_FILE "${artifact}" "${readonly}")
  file(CHMOD "${readonly}" PERMISSIONS OWNER_READ)
  expect_export_failure("read-only destination keeps previous file"
    "${readonly}" "${readonly}")
  if(NOT stderr MATCHES "not[ \r\n]+writable")
    message(FATAL_ERROR "pipeline: read-only destination not reported:\n${stderr}")
  endif()
  # Writing must still be refused, i.e. the attribute survived.
  execute_process(
    COMMAND "${PROGRAM}" writable "${readonly}"
    TIMEOUT 120
    RESULT_VARIABLE result)
  if(NOT result STREQUAL "1")
    message(FATAL_ERROR "pipeline: read-only attribute was lost (${result})")
  endif()
  file(CHMOD "${readonly}" PERMISSIONS OWNER_READ OWNER_WRITE)

  # A handle without delete sharing blocks the final rename. (CMake's
  # file(LOCK) is unsuitable: it truncates the file.)
  set(locked "${run}/locked.step")
  file(COPY_FILE "${artifact}" "${locked}")
  file(SHA256 "${locked}" locked_hash)
  snapshot(before)
  execute_process(
    COMMAND powershell.exe -NoProfile -NonInteractive
            -File "${CMAKE_CURRENT_LIST_DIR}/locked.ps1"
            "${locked}" "${CMAKE_COMMAND}" "${PROGRAM}" "${export_script}"
    TIMEOUT 300
    RESULT_VARIABLE result
    OUTPUT_VARIABLE stdout
    ERROR_VARIABLE stderr)
  snapshot(after)
  file(SHA256 "${locked}" locked_hash_after)
  if(result STREQUAL "0" OR stdout MATCHES "SIGNATURE "
     OR NOT stderr MATCHES "cannot[ \r\n]+replace")
    message(FATAL_ERROR "pipeline: locked destination not reported (${result})\n${stderr}")
  endif()
  if(NOT before STREQUAL after OR NOT locked_hash STREQUAL locked_hash_after)
    message(FATAL_ERROR "pipeline: locked destination: files changed")
  endif()
  message(STATUS "passed: locked destination keeps previous file")
else()
  message(STATUS "SKIPPED: read-only and locked destinations (Windows only)")
endif()

# Unreadable input. The truncated file is the first half of a verified export.
expect_verify_failure("verify missing file" "${run}/does-not-exist.step")
file(WRITE "${run}/garbage.step" "this is not a STEP file\n")
expect_verify_failure("verify invalid file" "${run}/garbage.step")
file(WRITE "${run}/empty.step" "")
expect_verify_failure("verify empty file" "${run}/empty.step")
file(SIZE "${artifact}" size)
math(EXPR half "${size} / 2")
file(READ "${artifact}" head LIMIT ${half})
file(WRITE "${run}/truncated.step" "${head}")
expect_verify_failure("verify truncated file" "${run}/truncated.step")

file(REMOVE_RECURSE "${run}")
message(STATUS "pipeline: all executed checks passed")
