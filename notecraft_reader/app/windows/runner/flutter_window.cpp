#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  wchar_t plain_windows_value[2] = {0, 0};
  const bool plain_windows =
      GetEnvironmentVariableW(L"NC_PLAIN_WINDOWS", plain_windows_value, 2) > 0 &&
      plain_windows_value[0] == L'1';
  if (!plain_windows) {
    RegisterPlugins(flutter_controller_->engine());
  }
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Binary split: plain mode keeps only the Flutter runner and Dart application.
  if (!plain_windows) {
    pen_pointer_bridge_ = std::make_unique<PenPointerBridge>();
    pen_pointer_bridge_->Start(flutter_controller_->engine()->messenger(),
                               flutter_controller_->view()->GetNativeWindow());
    ink_recognizer_bridge_ = std::make_unique<InkRecognizerBridge>();
    ink_recognizer_bridge_->Start(flutter_controller_->engine()->messenger());
    // WinTab 是可选通道：拿不到（或自检不过）就静默跳过，不影响启动。
    wintab_bridge_ = std::make_unique<WinTabBridge>();
  }

  // **Start 推迟到首帧之后**：探针程序在 WTOpen 前窗口已经 ShowWindow，
  // 而这里原来在 OnCreate 里就 Start —— 那时窗口还没显示（Show 在
  // SetNextFrameCallback 里），驱动可能因此不把包投递给这个上下文
  // （实测 lab 永远只有初始 1 包，探针同配置能收 190+）。
  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
    // WTOpen 的窗口必须是**真正接收笔输入的那个窗口**（FLUTTERVIEW），
    // pen 桥在同窗口收 WM_POINTER 已验证可行。
    if (wintab_bridge_ && flutter_controller_) {
      wintab_bridge_->Start(flutter_controller_->engine()->messenger(),
                            flutter_controller_->view()->GetNativeWindow());
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame has not completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (ink_recognizer_bridge_) {
    ink_recognizer_bridge_.reset();
  }
  if (wintab_bridge_) {
    wintab_bridge_.reset();
  }
  if (pen_pointer_bridge_) {
    pen_pointer_bridge_.reset();
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // WinTab 的包以自定义消息投递到本窗口（msgBase 由驱动分配）。
  // 必须先于 Flutter 处理：Flutter 不认识这条消息会往下传到 DefWindowProc，
  // 那样包就被吞掉了。
  if (wintab_bridge_ && wintab_bridge_->HandleMessage(message, wparam, lparam)) {
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
