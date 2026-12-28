#include "pen_pointer_bridge.h"

#include <windows.h>

#include <flutter/standard_method_codec.h>

#include <cmath>
#include <cstdio>

namespace {

constexpr char kChannelName[] = "notecraft/penhid";

std::string Narrow(const wchar_t* text) {
  if (text == nullptr || *text == L'\0') {
    return std::string();
  }
  const int size = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr,
                                       nullptr);
  if (size <= 1) {
    return std::string();
  }
  std::string out(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, -1, out.data(), size, nullptr, nullptr);
  out.pop_back();
  return out;
}

}  // namespace

struct PenPointerBridge::Impl {
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;
  HWND child = nullptr;
  WNDPROC original_proc = nullptr;
  bool subclassed = false;
  // 顶层窗口也挂一份：WM_POINTER 到底投给哪一层，只能两边都数才知道。
  HWND root = nullptr;
  WNDPROC root_original = nullptr;
  bool root_subclassed = false;
  int root_pointer_msgs = 0;
  int pointer_msgs = 0;
  int packets = 0;
  int tilt_packets = 0;
  std::string status = "penptr idle";
  FILE* log_file = nullptr;

  void Emit(UINT message, WPARAM wparam);
  void Refresh();
};

namespace {

PenPointerBridge::Impl* g_impl = nullptr;

LRESULT CALLBACK ChildProc(HWND window, UINT message, WPARAM wparam,
                           LPARAM lparam) {
  PenPointerBridge::Impl* impl = g_impl;
  if (impl == nullptr) {
    return DefWindowProcW(window, message, wparam, lparam);
  }
  if (message == WM_POINTERDOWN || message == WM_POINTERUPDATE ||
      message == WM_POINTERUP) {
    impl->Emit(message, wparam);
  }
  if (impl->original_proc != nullptr) {
    return CallWindowProcW(impl->original_proc, window, message, wparam,
                           lparam);
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

LRESULT CALLBACK RootProc(HWND window, UINT message, WPARAM wparam,
                          LPARAM lparam) {
  PenPointerBridge::Impl* impl = g_impl;
  if (impl != nullptr &&
      (message == WM_POINTERDOWN || message == WM_POINTERUPDATE ||
       message == WM_POINTERUP)) {
    // **只计数，不再 Emit**：ChildProc 已经在同一个 WM_POINTER 上 Emit 过，
    // 两个 WndProc 各来一次就是每包两次 → Dart 侧每秒 480 次 setState
    // → 整页重建 480 次/秒 → 用户实测闪退。
    impl->root_pointer_msgs++;
  }
  if (impl != nullptr && impl->root_original != nullptr) {
    return CallWindowProcW(impl->root_original, window, message, wparam,
                           lparam);
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

}  // namespace

void PenPointerBridge::Impl::Emit(UINT message, WPARAM wparam) {
  pointer_msgs++;
  const UINT32 pointer_id = GET_POINTERID_WPARAM(wparam);
  POINTER_INPUT_TYPE pointer_type = PT_POINTER;
  if (!GetPointerType(pointer_id, &pointer_type) || pointer_type != PT_PEN) {
    return;
  }
  POINTER_PEN_INFO info;
  ZeroMemory(&info, sizeof(info));
  if (!GetPointerPenInfo(pointer_id, &info)) {
    return;
  }
  packets++;
  const bool has_tilt_x = (info.penMask & PEN_MASK_TILT_X) != 0;
  const bool has_tilt_y = (info.penMask & PEN_MASK_TILT_Y) != 0;
  const bool tilt_supported = has_tilt_x || has_tilt_y;
  if (tilt_supported) {
    tilt_packets++;
  }
  if (channel == nullptr) {
    return;
  }
  const double tilt_x = static_cast<double>(info.tiltX);
  const double tilt_y = static_cast<double>(info.tiltY);
  const double magnitude = std::sqrt(tilt_x * tilt_x + tilt_y * tilt_y);
  double azimuth = std::atan2(tilt_y, tilt_x) * 180.0 / 3.14159265358979323846;
  if (azimuth < 0.0) {
    azimuth += 360.0;
  }
  // Diagnostic log: one line per packet, so the tilt question can be settled
  // from data instead of from the HUD (which only shows the latest sample and
  // is easy to misread). Written next to the exe, capped by the caller.
  if (log_file != nullptr && packets <= 4000) {
    fprintf(log_file,
            "pkt=%d msg=%u mask=0x%x tiltX=%d tiltY=%d rot=%u press=%u "
            "flags=0x%x\n",
            packets, message, info.penMask, info.tiltX, info.tiltY,
            info.rotation, info.pressure, info.penFlags);
    if ((packets % 64) == 0) {
      fflush(log_file);
    }
  }

  flutter::EncodableMap sample;
  sample[flutter::EncodableValue("tiltX")] = flutter::EncodableValue(tilt_x);
  sample[flutter::EncodableValue("tiltY")] = flutter::EncodableValue(tilt_y);
  sample[flutter::EncodableValue("tiltDeg")] = flutter::EncodableValue(magnitude);
  sample[flutter::EncodableValue("azimuth")] = flutter::EncodableValue(azimuth);
  sample[flutter::EncodableValue("altitude")] =
      flutter::EncodableValue(90.0 - magnitude);
  sample[flutter::EncodableValue("rotation")] =
      flutter::EncodableValue(static_cast<double>(info.rotation));
  sample[flutter::EncodableValue("pressure")] =
      flutter::EncodableValue(static_cast<double>(info.pressure) / 1024.0);
  sample[flutter::EncodableValue("buttons")] =
      flutter::EncodableValue(static_cast<int32_t>(info.penFlags));
  sample[flutter::EncodableValue("tiltSupported")] =
      flutter::EncodableValue(tilt_supported);
  sample[flutter::EncodableValue("packets")] =
      flutter::EncodableValue(static_cast<int32_t>(packets));
  sample[flutter::EncodableValue("atMs")] = flutter::EncodableValue(
      static_cast<int64_t>(info.pointerInfo.dwTime));
  // Refresh on every packet: the status string used to be built only when the
  // Dart side called "info", which stops after the first "ready", so the HUD
  // kept showing the startup counters (ptr=0 packets=0) while packets were in
  // fact arriving. A snprintf per packet is cheap at 240 Hz.
  Refresh();
  channel->InvokeMethod(
      "sample",
      std::make_unique<flutter::EncodableValue>(flutter::EncodableValue(sample)));
}

PenPointerBridge::PenPointerBridge() : impl_(std::make_unique<Impl>()) {}

PenPointerBridge::~PenPointerBridge() { Stop(); }

bool PenPointerBridge::Start(flutter::BinaryMessenger* messenger,
                             HWND child_window) {
  if (messenger == nullptr || child_window == nullptr) {
    impl_->status = "penptr no child window";
    return false;
  }
  // Open the diagnostic log next to the executable.
  {
    char exe_path[MAX_PATH] = {0};
    if (GetModuleFileNameA(nullptr, exe_path, MAX_PATH) > 0) {
      std::string dir(exe_path);
      const size_t slash = dir.find_last_of("\\/");
      if (slash != std::string::npos) {
        dir = dir.substr(0, slash + 1);
      }
      const std::string log_path = dir + "pen_tilt_log.txt";
      fopen_s(&impl_->log_file, log_path.c_str(), "w");
    }
  }
  impl_->channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  impl_->channel->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "info") {
          impl_->Refresh();
          result->Success(flutter::EncodableValue(status()));
          return;
        }
        if (call.method_name() == "enable") {
          result->Success(flutter::EncodableValue(true));
          return;
        }
        result->NotImplemented();
      });

  impl_->child = child_window;
  g_impl = impl_.get();
  SetLastError(0);
  impl_->original_proc = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(
      child_window, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(ChildProc)));
  impl_->subclassed =
      impl_->original_proc != nullptr || GetLastError() == ERROR_SUCCESS;

  impl_->root = GetAncestor(child_window, GA_ROOT);
  if (impl_->root != nullptr && impl_->root != child_window) {
    SetLastError(0);
    impl_->root_original = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(
        impl_->root, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(RootProc)));
    impl_->root_subclassed =
        impl_->root_original != nullptr || GetLastError() == ERROR_SUCCESS;
  }

  impl_->Refresh();
  return impl_->subclassed;
}

void PenPointerBridge::Impl::Refresh() {
  wchar_t class_name[128] = {0};
  if (child != nullptr) {
    GetClassNameW(child, class_name, 128);
  }
  const LONG_PTR current =
      child == nullptr ? 0 : GetWindowLongPtrW(child, GWLP_WNDPROC);
  const bool ours = current == reinterpret_cast<LONG_PTR>(ChildProc);
  const LONG_PTR root_current =
      root == nullptr ? 0 : GetWindowLongPtrW(root, GWLP_WNDPROC);
  const bool root_ours = root_current == reinterpret_cast<LONG_PTR>(RootProc);
  char buffer[420];
  snprintf(buffer, sizeof(buffer),
           "penptr %s child=%s subclass=%s proc=%s ptr=%d packets=%d tilt=%d "
           "root=%s rootptr=%d",
           subclassed ? "ready" : "failed", Narrow(class_name).c_str(),
           subclassed ? "ok" : "fail", ours ? "ours" : "other", pointer_msgs,
           packets, tilt_packets, root_ours ? "ours" : "other",
           root_pointer_msgs);
  status = buffer;
}

void PenPointerBridge::Stop() {
  if (impl_ == nullptr) {
    return;
  }
  if (impl_->subclassed && impl_->child != nullptr &&
      impl_->original_proc != nullptr) {
    SetWindowLongPtrW(impl_->child, GWLP_WNDPROC,
                      reinterpret_cast<LONG_PTR>(impl_->original_proc));
  }
  if (impl_->root_subclassed && impl_->root != nullptr &&
      impl_->root_original != nullptr) {
    SetWindowLongPtrW(impl_->root, GWLP_WNDPROC,
                      reinterpret_cast<LONG_PTR>(impl_->root_original));
  }
  if (impl_->log_file != nullptr) {
    fflush(impl_->log_file);
    fclose(impl_->log_file);
    impl_->log_file = nullptr;
  }
  if (g_impl == impl_.get()) {
    g_impl = nullptr;
  }
  impl_->root_subclassed = false;
  impl_->root_original = nullptr;
  impl_->root = nullptr;
  impl_->subclassed = false;
  impl_->original_proc = nullptr;
  impl_->child = nullptr;
  impl_->channel.reset();
}

const std::string& PenPointerBridge::status() const { return impl_->status; }

bool PenPointerBridge::live() const { return impl_->subclassed; }
