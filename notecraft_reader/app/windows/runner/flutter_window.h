#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "ink_recognizer_bridge.h"
#include "pen_pointer_bridge.h"
#include "wintab_bridge.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // WM_POINTER bridge: the embedder drops pen tilt, so read it off the
  // FLUTTERVIEW child window and forward it over a method channel.
  std::unique_ptr<PenPointerBridge> pen_pointer_bridge_;

  // Windows built-in handwriting recognizer, exposed on "notecraft/inkocr".
  std::unique_ptr<InkRecognizerBridge> ink_recognizer_bridge_;

  // WinTab bridge: 8192-level pressure + millisecond timestamps on
  // "notecraft/wintab". Optional — Start() returns false when the machine
  // has no real WinTab implementation, and the Dart side keeps using
  // Windows Ink (which is capped at 1024 levels).
  std::unique_ptr<WinTabBridge> wintab_bridge_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
