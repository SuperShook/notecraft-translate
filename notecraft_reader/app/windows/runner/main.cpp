#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // Windows 的默认 OpenGLES Impeller 后端在正常书写时崩溃
  // （flutter_windows.dll+0x1e220, c0000005）；关掉走软件/Skia 路径稳定。
  //
  // Diagnostic A/B: NC_IMPELLER=1 keeps Impeller (the official-template default)
  // so touch event delivery can be compared against the pdfrx demo on the same
  // machine. Default behaviour is unchanged (Impeller disabled).
  wchar_t impeller_value[2] = {0, 0};
  const bool keep_impeller =
      GetEnvironmentVariableW(L"NC_IMPELLER", impeller_value, 2) > 0 &&
      impeller_value[0] == L'1';
  if (!keep_impeller) {
    project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"notecraft", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
