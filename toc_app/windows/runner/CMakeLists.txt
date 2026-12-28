cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)


# === PDFium runtime DLL ===
# flutter_ocr resolves pdfium over FFI and opens "pdfium.dll" from the .exe
# directory first (flutter_ocr/lib/pdf/pdfium_ffi.dart -> _candidatePaths).
# pdfium_dart ships it as a native asset, but a Release build does not put it
# there reliably, so copy it after every link. The script is shared and fails
# the build when no source DLL can be found -- better than an app that starts
# and then only dies on the first PDF it opens.
# (add_custom_command(TARGET ...) must live in the directory that owns the
#  target, hence it is here and not in the project-level CMakeLists.txt.)
set(PDFIUM_COPY_SCRIPT "${CMAKE_CURRENT_SOURCE_DIR}/../copy_pdfium.cmake")
if(NOT EXISTS "${PDFIUM_COPY_SCRIPT}")
  message(FATAL_ERROR "Missing ${PDFIUM_COPY_SCRIPT} (pdfium.dll copy step)")
endif()
add_custom_command(TARGET ${BINARY_NAME} POST_BUILD
  COMMAND "${CMAKE_COMMAND}"
    "-Ddest=$<TARGET_FILE_DIR:${BINARY_NAME}>"
    "-Dproject_dir=${CMAKE_CURRENT_SOURCE_DIR}/../.."
    -P "${PDFIUM_COPY_SCRIPT}"
  COMMENT "Bundling pdfium.dll"
  VERBATIM)
