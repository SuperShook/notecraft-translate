import 'package:flutter/gestures.dart' show PointerDeviceKind;

/// 输入设备策略的**唯一出处**。
///
/// 每条都注明依据（SDK 源码 / Flutter 引擎平台嵌层 / 产品决定）。
/// 跨平台映射与未决事项见 docs/DESIGN-input-devices.md。
///
/// 设计原则（来自成熟系统，见该文档 §5）：
///   · 设备判据**极少** —— 只回答「能不能落墨 / 能不能触发某个手势」；
///   · 指针该归谁（文本/链接/批注/图/手柄/编辑/拖动）由**层序**决定，不看设备；
///   · 压感**只对笔有意义**：鼠标、手指、触控板一律视为无压感（恒 1.0）。
///
/// **纪律**：判据只在本文件写。业务代码引用本文件，不再直接比较 kind。

/// 「像触摸一样」的设备：默认可开始拖拽/滚动的那一类。
///
/// 依据：Flutter SDK widgets/scroll_configuration.dart:29 的
/// _kTouchLikeDeviceTypes（官方注释：scrollables should accept drag gestures
/// from by default）。其中**包含 unknown** —— 无障碍工具（如 Windows
/// VoiceAccess）会发出 unknown 类型的事件。
const Set<PointerDeviceKind> kTouchLikeDevices = <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.trackpad,
  PointerDeviceKind.unknown,
};

/// 精确指针：命中容差与拖动阈值都要小。
///
/// 依据：Flutter SDK gestures/events.dart:2552 的 computeHitSlop ——
/// 只有 mouse 走 kPrecisePointerHitSlop，其余走触摸容差。
const Set<PointerDeviceKind> kPrecisePointerDevices = <PointerDeviceKind>{
  PointerDeviceKind.mouse,
};

/// 笔。**橡皮端（invertedStylus）也算笔。**
///
/// 依据：
///   · Windows 引擎 flutter_window.cc:644-648 —— WM_POINTER 的 PT_PEN 按
///     PEN_FLAG_INVERTED 分成 Stylus / InvertedStylus；
///   · Android 引擎 AndroidTouchProcessor.java:572-577 ——
///     TOOL_TYPE_STYLUS → STYLUS、TOOL_TYPE_ERASER → INVERTED_STYLUS；
///   · iOS 引擎 FlutterViewController.mm:1101 —— UITouchTypeStylus → STYLUS
///     （iOS 没有橡皮端类型，笔尾橡皮由 App 自己判）。
const Set<PointerDeviceKind> kPenDevices = <PointerDeviceKind>{
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
};

/// 「点空白 = 关闭浮窗」的设备名单。**产品决定**（用户 2026-12-02）：
/// 鼠标 / 手指关；笔不关 —— 笔尖点空白是起笔、收笔、换行，不是关闭意图。
const Set<PointerDeviceKind> kPopupDismissDevices = <PointerDeviceKind>{
  PointerDeviceKind.mouse,
  PointerDeviceKind.touch,
  PointerDeviceKind.trackpad,
  PointerDeviceKind.unknown,
};

/// 明确**不报**压感的设备：鼠标 / 手指 / 触控板。
///
/// 依据：SDK `gestures/events.dart:370-376`——「对不检测压力的设备（例如鼠标）
/// 返回 1.0」；成熟产品 BookxNote 连笔压感都不用（`docs/BOOKXNOTE-SPEC.md:555`）。
///
/// `unknown` **不在**本表：我们无法判断它报不报，沿用既有行为（走归一化）。
const Set<PointerDeviceKind> kNoPressureDevices = <PointerDeviceKind>{
  PointerDeviceKind.mouse,
  PointerDeviceKind.touch,
  PointerDeviceKind.trackpad,
};

/// 这个设备会不会报**有意义的**压感。
///
/// 理由：
///   · 成熟产品 BookxNote 连笔压感都不用（docs/BOOKXNOTE-SPEC.md:555）；
///   · 手指压感来自接触面积估算、噪声极大。Android 触摸屏确实有
///     ABS_MT_PRESSURE（本机实测 0..255），但没有应用依赖它；
///   · SDK 口径：不检测压力的设备返回 1.0（gestures/events.dart:375）。
///
/// **unknown 返回 false**（视为无压感）。现有墨层对 unknown 走归一化，
/// 迁移调用点时这条会造成差异，需单独验证（见设计文档 §6）。
bool pagedDeviceReportsPressure(PointerDeviceKind kind) =>
    !kNoPressureDevices.contains(kind);

/// 中键拖页：**只认鼠标**。
///
/// 为什么必须判设备：`kMiddleMouseButton == kTertiaryButton == 0x04`，而这同一个
/// 位就是**笔的侧键**（`kSecondaryStylusButton`，SDK gestures/events.dart:119-142）。
/// 只判按键的话「按住笔侧键在纸上拖」会变成拖页。
const Set<PointerDeviceKind> kMiddlePanDevices = <PointerDeviceKind>{
  PointerDeviceKind.mouse,
};

/// 这一下是不是「中键拖页」。见 [kMiddlePanDevices]。
bool pagedDevicePansWithMiddleButton(PointerDeviceKind kind) =>
    kMiddlePanDevices.contains(kind);

/// 是不是笔（含橡皮端）。见 [kPenDevices]。
bool pagedDeviceIsPen(PointerDeviceKind kind) => kPenDevices.contains(kind);

/// 是不是精确指针（容差要小）。见 [kPrecisePointerDevices]。
bool pagedDeviceIsPrecise(PointerDeviceKind kind) =>
    kPrecisePointerDevices.contains(kind);

/// 这一下点空白算不算「关闭浮窗」。见 [kPopupDismissDevices]。
bool pagedPointerClosesPopup(PointerDeviceKind kind) =>
    kPopupDismissDevices.contains(kind);

/// 算不算「像触摸一样可拖拽」。见 [kTouchLikeDevices]。
bool pagedDeviceIsTouchLike(PointerDeviceKind kind) =>
    kTouchLikeDevices.contains(kind);
