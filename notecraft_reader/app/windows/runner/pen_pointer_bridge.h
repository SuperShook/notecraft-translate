#ifndef RUNNER_PEN_POINTER_BRIDGE_H_
#define RUNNER_PEN_POINTER_BRIDGE_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

// Reads pen tilt / rotation from WM_POINTER messages.
//
// The Windows embedder receives WM_POINTER on the FLUTTERVIEW child window and
// drops tilt because FlutterPointerEvent has no tilt field. This bridge
// subclasses that child window, reads POINTER_PEN_INFO, and forwards the
// message to the original procedure so the engine keeps working.
class PenPointerBridge {
 public:
  PenPointerBridge();
  ~PenPointerBridge();

  bool Start(flutter::BinaryMessenger* messenger, HWND child_window);
  void Stop();

  const std::string& status() const;
  bool live() const;

  struct Impl;

 private:
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_PEN_POINTER_BRIDGE_H_
