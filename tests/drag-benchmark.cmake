# Runs the drag benchmark briefly: it must succeed and report both sketches.
execute_process(COMMAND "${PROGRAM}" --frames ${FRAMES}
  RESULT_VARIABLE result OUTPUT_VARIABLE output ERROR_VARIABLE errors)
message(STATUS "${output}${errors}")
if(NOT result EQUAL 0)
  message(FATAL_ERROR "the benchmark failed: ${result}")
endif()
foreach(name IN ITEMS "20 rectangles" "200-line chain")
  if(NOT output MATCHES "(^|\n)${name}[^\n]*before [0-9.]+ ms[^\n]*after [0-9.]+ ms")
    message(FATAL_ERROR "no times for ${name}")
  endif()
endforeach()
