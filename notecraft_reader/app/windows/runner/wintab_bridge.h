#ifndef RUNNER_WINTAB_BRIDGE_H_
#define RUNNER_WINTAB_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <memory>

// WinTab 输入桥（可选，默认关闭）。
//
// 为什么需要它：Windows Ink（WM_POINTER）的 POINTER_PEN_INFO.pressure 上限
// 是 1024 级（硬限制，不是驱动问题）。WinTab 能拿到驱动原始精度 ——
// 本机实测 max=8191（8192 级），采样率 200Hz，而且每个包自带毫秒时间戳。
//
// 踩过的三个坑（都写进注释，别再踩）：
//  1. LoadLibraryW(L"wintab32") 会优先命中「当前工作目录」，然后才是
//     System32。System32 里的 Wintab32.dll 是 Windows 的兼容空壳，
//     WTInfo 一律返回 0。真正的实现由驱动自带（本机在
//     H:\Pentablet\64\WinTab32.dll）。必须显式指定路径并**验证**
//     IFC_WINTABID 非 0，不能只判 LoadLibrary 是否成功。
//  2. 规范版本是 1.0，LOGCONTEXT 只有 172 字节（1.4 版约 404）。
//     所以只访问已验证过的前置偏移（lcName 0..39 / lcOptions 40 /
//     lcMsgBase 52 / lcDevice 56 / lcPktRate 60 / lcPktData 64 /
//     lcPktMode 68 / lcMoveMask 72），后面的坐标字段一概不碰。
//  3. 这个驱动的 PACKET 布局和标准 Wintab 不同（压力不在 [5] 而在 [11]，
//     时间戳在 [3]）。硬编码索引有风险，所以打开上下文后先跑自检，
//     不满足就整个禁用、退回 Windows Ink。
//  4. **WTOpen 返回 NULL 时先查上下文池，别急着怪驱动**。
//     WTInfo(WTI_STATUS,0) 的第一项 sta_numContexts 是驱动当前记着的
//     上下文数。实验程序被强杀时不会执行 WTClose，驱动也不回收 ——
//     池子攒满后**所有进程**的 WTOpen 都会失败（实测 49 个之后连
//     之前能收 190 包的探针也 OPEN FAILED）。
//     我曾把这个现象误判成「驱动排除 H:\DSH workspace 目录」，
//     重启驱动/系统才能恢复。所以：Stop() 必须 WTClose，实验程序也一样。
class WinTabBridge {
 public:
  WinTabBridge();
  ~WinTabBridge();

  // 在 |host_window| 上打开 WinTab 上下文（用 Flutter 的真实窗口 ——
  // 自己 CreateWindow 的窗口收不到包，见 cpp 里的注释）。
  // 消息由宿主窗口过程转发给 HandleMessage。
  bool Start(flutter::BinaryMessenger* messenger, HWND host_window);

  // 宿主窗口过程里调用。返回 true 表示这条消息被 WinTab 消费了。
  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);

  void Stop();

  // 关闭/启用上报（Dart 侧切到 Ink 时调，省掉无用的 IPC）。
  void SetEnabled(bool enabled);

 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_WINTAB_BRIDGE_H_
