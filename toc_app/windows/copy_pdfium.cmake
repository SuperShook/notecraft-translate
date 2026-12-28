# Copy pdfium.dll next to the built executable.
#
# Invoked from windows/CMakeLists.txt as a POST_BUILD step of the runner target:
#   cmake -Ddest=<exe dir> -Dproject_dir=<toc_app dir> -P copy_pdfium.cmake
#
# Why a build-time script instead of configure-time file(COPY): the DLL lives in
# <project>/.dart_tool/lib, produced by the pdfium_dart native-asset hook while
# `flutter build` runs -- i.e. AFTER CMake has configured. Resolving the source
# at build time is the only point where every candidate exists.
#
# Search order (first existing wins):
#   1. %PDFIUM_DLL%                        -- explicit override
#   2. <project>/.dart_tool/lib/**         -- pdfium_dart hook output
#   3. <project>/build/**/native_assets/** -- bundled native assets
#   4. ../ocr_test/.dart_tool/lib/pdfium.dll -- the repo known-good copy
# A missing DLL is a hard error: otherwise the app starts and only fails on the
# first PDF it opens.

if(NOT DEFINED dest)
  message(FATAL_ERROR "copy_pdfium.cmake: -Ddest=<directory> is required")
endif()
if(NOT DEFINED project_dir)
  message(FATAL_ERROR "copy_pdfium.cmake: -Dproject_dir=<directory> is required")
endif()

# Absolute, slash-normalised project dir (callers pass windows/..).
get_filename_component(project_dir "${project_dir}" ABSOLUTE)
file(TO_CMAKE_PATH "${project_dir}" project_dir)

set(candidates "")
if(DEFINED ENV{PDFIUM_DLL} AND NOT "$ENV{PDFIUM_DLL}" STREQUAL "")
  list(APPEND candidates "$ENV{PDFIUM_DLL}")
endif()

file(GLOB dart_tool_dlls
  "${project_dir}/.dart_tool/lib/pdfium.dll"
  "${project_dir}/.dart_tool/lib/*/pdfium.dll"
  "${project_dir}/.dart_tool/lib/*/*/*/pdfium.dll")
list(APPEND candidates ${dart_tool_dlls})

file(GLOB native_asset_dlls
  "${project_dir}/build/native_assets/*/pdfium.dll"
  "${project_dir}/build/*/native_assets/*/pdfium.dll")
list(APPEND candidates ${native_asset_dlls})

list(APPEND candidates "${project_dir}/../ocr_test/.dart_tool/lib/pdfium.dll")

set(pdfium_src "")
foreach(candidate IN LISTS candidates)
  if(EXISTS "${candidate}")
    set(pdfium_src "${candidate}")
    break()
  endif()
endforeach()

if(pdfium_src STREQUAL "")
  message(FATAL_ERROR "pdfium.dll not found. Searched: ${candidates}")
endif()

set(dest_dll "${dest}/pdfium.dll")
execute_process(
  COMMAND "${CMAKE_COMMAND}" -E compare_files "${pdfium_src}" "${dest_dll}"
  RESULT_VARIABLE same)
if(same EQUAL 0)
  message(STATUS "pdfium.dll already up to date at ${dest_dll}")
else()
  file(COPY "${pdfium_src}" DESTINATION "${dest}")
  file(SIZE "${dest_dll}" pdfium_bytes)
  message(STATUS "pdfium.dll: ${pdfium_src} -> ${dest_dll} (${pdfium_bytes} bytes)")
endif()
