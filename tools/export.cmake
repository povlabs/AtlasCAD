# Verified STEP export for the Phase 1 proof. Each step is a fresh process.
#
#   cmake -DPROGRAM=<absolute atlas_proof> -DOUTPUT=<absolute .step> -P tools/export.cmake
#
# PROGRAM writes a temporary sibling of OUTPUT ("make"), re-reads it ("verify")
# and only then is it renamed over OUTPUT. Any failure leaves OUTPUT untouched.
# On success the SIGNATURE line of "make" is printed to stdout. PATH is
# inherited, so the OCCT DLLs must already be on it.
#
# Optional: -DATLAS_TIMEOUT=<seconds per process, default 120>
#           -DATLAS_MAKE_COMMAND=fail  (tests only: injected geometry failure)
#
# An existing OUTPUT must also pass "PROGRAM writable <OUTPUT>", because CMake's
# rename would otherwise clear a read-only attribute and replace the file.
# Limitations: permissions can change between that check and the rename, and
# killing this script itself can leave the temporary file.
cmake_minimum_required(VERSION 3.25)

foreach(argument PROGRAM OUTPUT)
  if(NOT DEFINED ${argument} OR "${${argument}}" STREQUAL "")
    message(FATAL_ERROR "export: -D${argument}=<absolute path> is required")
  endif()
  cmake_path(IS_ABSOLUTE ${argument} is_absolute)
  if(NOT is_absolute)
    message(FATAL_ERROR "export: ${argument} must be absolute: '${${argument}}'")
  endif()
endforeach()

if(NOT DEFINED ATLAS_TIMEOUT)
  set(ATLAS_TIMEOUT 120)
endif()
if(NOT DEFINED ATLAS_MAKE_COMMAND)
  set(ATLAS_MAKE_COMMAND make)
endif()
if(NOT ATLAS_MAKE_COMMAND MATCHES "^(make|fail)$")
  message(FATAL_ERROR "export: ATLAS_MAKE_COMMAND must be 'make' or 'fail'")
endif()

if(NOT EXISTS "${PROGRAM}" OR IS_DIRECTORY "${PROGRAM}")
  message(FATAL_ERROR "export: PROGRAM is not a file: '${PROGRAM}'")
endif()

cmake_path(SET destination NORMALIZE "${OUTPUT}")
cmake_path(GET destination FILENAME name)
cmake_path(GET destination PARENT_PATH parent)
cmake_path(GET destination EXTENSION LAST_ONLY extension)
string(TOLOWER "${extension}" extension)
# A ':' in a Windows file name would address an alternate data stream.
if(NOT extension STREQUAL ".step" OR (WIN32 AND name MATCHES ":"))
  message(FATAL_ERROR "export: OUTPUT must name a .step file: '${OUTPUT}'")
endif()
if(NOT IS_DIRECTORY "${parent}")
  message(FATAL_ERROR "export: OUTPUT directory does not exist: '${parent}'")
endif()
if(IS_SYMLINK "${destination}" OR IS_DIRECTORY "${destination}")
  message(FATAL_ERROR "export: OUTPUT is a link or a directory: '${OUTPUT}'")
endif()

# Short name independent of OUTPUT, so it cannot overflow the name length.
string(RANDOM LENGTH 24 ALPHABET "abcdefghijklmnopqrstuvwxyz0123456789" token)
set(temporary "${parent}")
cmake_path(APPEND temporary ".atlas-export-${token}.tmp.step")
if(EXISTS "${temporary}" OR IS_SYMLINK "${temporary}")
  # Not ours: fail without removing it.
  message(FATAL_ERROR "export: temporary path already exists: '${temporary}'")
endif()

# Removes only the temporary file; every failure after this point goes here.
macro(export_fail reason)
  file(REMOVE "${temporary}")
  message(FATAL_ERROR "export: ${reason}")
endmacro()

macro(export_run command)
  execute_process(
    COMMAND "${PROGRAM}" "${command}" "${temporary}"
    TIMEOUT "${ATLAS_TIMEOUT}"
    RESULT_VARIABLE result
    OUTPUT_VARIABLE stdout
    ERROR_VARIABLE stderr)
  if(NOT result STREQUAL "0")
    export_fail("'${command}' failed (${result})\n${stdout}\n${stderr}")
  endif()
endmacro()

export_run("${ATLAS_MAKE_COMMAND}")

# Plain string matching: list results would split signatures containing ';'.
set(pattern "\nSIGNATURE [^\r\n]*")
string(REGEX MATCH "${pattern}" signature "\n${stdout}")
if(signature STREQUAL "")
  export_fail("'${ATLAS_MAKE_COMMAND}' printed no SIGNATURE line\n${stdout}")
endif()
string(FIND "\n${stdout}" "\nSIGNATURE " first)
string(FIND "\n${stdout}" "\nSIGNATURE " last REVERSE)
if(NOT first EQUAL last)
  export_fail("'${ATLAS_MAKE_COMMAND}' printed more than one SIGNATURE line")
endif()
string(SUBSTRING "${signature}" 1 -1 signature)

if(IS_SYMLINK "${temporary}" OR IS_DIRECTORY "${temporary}"
   OR NOT EXISTS "${temporary}")
  export_fail("'${ATLAS_MAKE_COMMAND}' did not write a regular file")
endif()

export_run(verify)

if(IS_SYMLINK "${destination}" OR IS_DIRECTORY "${destination}")
  export_fail("OUTPUT became a link or a directory: '${OUTPUT}'")
endif()
if(EXISTS "${destination}")
  execute_process(
    COMMAND "${PROGRAM}" writable "${destination}"
    TIMEOUT "${ATLAS_TIMEOUT}"
    RESULT_VARIABLE result
    OUTPUT_VARIABLE stdout
    ERROR_VARIABLE stderr)
  if(NOT result STREQUAL "0")
    export_fail("OUTPUT is not writable: '${OUTPUT}' (${result})\n${stdout}\n${stderr}")
  endif()
endif()
# Same directory, so this is a single rename which replaces an existing file.
file(RENAME "${temporary}" "${destination}" RESULT result)
if(NOT result STREQUAL "0")
  export_fail("cannot replace '${OUTPUT}': ${result}")
endif()

execute_process(COMMAND "${CMAKE_COMMAND}" -E echo "${signature}")
