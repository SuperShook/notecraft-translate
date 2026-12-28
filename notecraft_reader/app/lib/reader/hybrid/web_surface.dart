// 阅读器页面的宿主表面。
//
// 同一份 `reader.html` 要在两种地方跑，协议完全一样，只有「怎么嵌」不同：
//   - 桌面（Windows）→ WebView2，走 `CompositionController` 离屏渲染、合成成
//     Flutter Texture。**这是整个架构的支点**：它不是原生子窗口，所以 Flutter
//     可以画在它上面（批注与手写层）。三件事已在 `H:\wvspike` 逐条实测，
//     见 `design/DECISIONS-engine-v2.md` §C。
//   - web → iframe。浏览器里没有 airspace 问题，本来就叠得上去。
//
// 之所以要做成条件导入而不是「只做桌面」：浏览器是既有的验收通道，让同一份
// 演示在两边都能跑，省掉一次「桌面能不能启动」的折腾。

import 'package:flutter/widgets.dart';

import 'web_surface_stub.dart'
    if (dart.library.io) 'web_surface_io.dart'
    if (dart.library.js_interop) 'web_surface_web.dart' as impl;

/// 页面 → 宿主的每条消息。
typedef SurfaceMessageHandler = void Function(Object? raw);

/// 一块能跑阅读器页的表面。
abstract class WebSurface {
  /// 建好控制器（桌面：初始化 WebView2 环境并映射虚拟域名；web：注册视图工厂）。
  ///
  /// [url] 是页面地址；[folder] 只在桌面用到（虚拟域名要指向一个真实目录）。
  Future<void> boot({
    required String url,
    String? folder,
    String? hostName,
    required SurfaceMessageHandler onMessage,
    void Function(String message)? onLog,
  });

  /// 发一条消息给页面。
  void post(Map<String, Object?> message);

  /// 把页面按 CSS 缩放倍数渲染：CSS 视口 = 控件逻辑尺寸 / scale。
  /// 与「控件逻辑尺寸 = 纸面 * scale」配合使用时，CSS 视口恒等于纸面 → 不重排，只是更清晰。
  Future<void> setPageScale(double scale);

  /// 交给 `Stack` 的那个 widget。
  Widget build(BuildContext context);

  Future<void> dispose();
}

/// 造一个当前平台可用的表面。平台不支持时返回 null。
WebSurface? createWebSurface() => impl.createWebSurface();

/// 当前平台能不能跑这套演示。
bool get webSurfaceSupported => impl.webSurfaceSupported;

/// 不支持时的原因，直接摆给用户看。
String get webSurfaceUnsupportedReason => impl.webSurfaceUnsupportedReason;
