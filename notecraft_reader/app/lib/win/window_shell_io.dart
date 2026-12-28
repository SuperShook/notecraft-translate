// Notecraft · 窗口外壳（桌面版实现）
//
// 用户的要求：应用右上角要有最小化/最大化/关闭，但**不能**是系统标题栏再加
// 一个丑的 —— 要集成到 Notecraft 自己那一条顶栏里去。
//
// 做法：`TitleBarStyle.hidden` 把系统标题栏整条去掉，但**保留窗口的缩放边框**
// （看 window_manager 的 windows/window_manager.cpp，hidden 分支在 WM_NCCALCSIZE
// 里给客户区留了 8px 的边），所以不需要 setAsFrameless —— 那条路会把边框一起
// 砍掉，然后得自己实现八向缩放。
//
// 拖顶栏移动窗口用 `DragToMoveArea`（它内部是 onPanStart → startDragging），
// 双击标题栏最大化/还原也是它自带的。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

const bool windowShellAvailable = true;

/// 当前是否最大化。顶栏那个按钮要在「最大化」与「向下还原」两个图标之间切，
/// 所以这份状态必须能读到、能通知。
bool windowShellMaximized = false;

final List<VoidCallback> _listeners = <VoidCallback>[];

void windowShellAddListener(VoidCallback listener) {
  if (!_listeners.contains(listener)) _listeners.add(listener);
}

void windowShellRemoveListener(VoidCallback listener) {
  _listeners.remove(listener);
}

void _fire() {
  for (final VoidCallback l in List<VoidCallback>.of(_listeners)) {
    l();
  }
}

// 「关窗之前要做什么」（目前就是把库写盘）。
//
// 用一次性注册函数而不是构造参数：窗口外壳在 main() 里比库先初始化，
// 那时还没有东西可以传进来。
Future<void> Function()? _beforeClose;

// 防重入。顶栏那个关闭按钮和系统的 X / Alt+F4 最终走的是同一条 _handleClose，
// 用户连点两下、或者按钮按下后系统消息又到一次，都在这里被挡掉 ——
// 不挡的话写盘回调会跑两遍、destroy 也会调两遍。
bool _closing = false;

/// 注册「关窗之前要做什么」（例如把库写盘）。传 null 取消。
void windowShellSetBeforeClose(Future<void> Function()? fn) {
  _beforeClose = fn;
}

/// 跑一次关窗回调。返回是否正常跑完 —— 但**调用方无论如何都要关窗**：
/// 写盘卡住或抛错只该丢一点数据，不该让用户面对一个关不掉的窗口。
Future<bool> _runBeforeClose() async {
  final Future<void> Function()? before = _beforeClose;
  if (before == null) return true;
  try {
    // 3 秒上限：正常写盘是毫秒级，卡住只可能是磁盘被独占 / 杀软正在扫 /
    // 同步盘锁文件。宁可丢掉最后那 1.2 秒内的改动，也不能让窗口点不掉 ——
    // 一个关不掉的窗口，用户只会当成软件死了然后去结束进程，丢的更多。
    await before().timeout(const Duration(seconds: 3));
    return true;
  } catch (_) {
    // 失败细节由回调自己记（LibraryFile 会把原因放进 lastError）。
    return false;
  }
}

/// 关闭窗口的唯一出口：顶栏按钮与系统 X / Alt+F4 都汇到这里。
Future<void> _handleClose() async {
  if (_closing) return;
  _closing = true;

  await _runBeforeClose();

  try {
    await windowManager.destroy();
  } catch (_) {
    // destroy 失败说明窗口还在，必须把闸门放开，否则用户再也关不掉它。
    _closing = false;
  }
}

/// 接系统消息：用户拖边框最大化、双击标题栏、Win+↑ 都会走到这里，
/// 光靠按钮自己的 setState 是不够的。
class _Bridge with WindowListener {
  @override
  void onWindowMaximize() {
    windowShellMaximized = true;
    _fire();
  }

  @override
  void onWindowUnmaximize() {
    windowShellMaximized = false;
    _fire();
  }

  @override
  void onWindowClose() {
    // 系统关闭（点 X / Alt+F4 / 任务栏右键关闭）走这里。前提是下面
    // windowShellInit 里调过 setPreventClose(true)：不调的话窗口已经被
    // 销毁了，这个回调根本来不及跑，写盘就漏了。
    unawaited(_handleClose());
  }
}

final _Bridge _bridge = _Bridge();

Future<void> windowShellInit() async {
  await windowManager.ensureInitialized();
  const WindowOptions options = WindowOptions(
    // 这个尺寸是给「顶栏 + 左栏 224 + 两格工作台」留够地方的：再窄一点
    // 书架的两格就会开始互相挤。
    size: Size(1440, 900),
    minimumSize: Size(900, 580),
    center: true,
    title: 'Notecraft',
    // 去掉系统标题栏，保留缩放边框。
    titleBarStyle: TitleBarStyle.hidden,
  );
  await windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
    windowShellMaximized = await windowManager.isMaximized();
  });
  windowManager.addListener(_bridge);

  // 必须开：这一句让「点 X / Alt+F4」先走 onWindowClose 而不是直接销毁窗口。
  // 不开的话只有顶栏那个按钮能拦住关窗，系统关闭会绕过 flush 把最后
  // 1.2 秒内的改动一起带走。
  // 放在窗口就绪之后再开：在那之前窗口还不存在，没有可拦的关闭消息。
  await windowManager.setPreventClose(true);
}

Future<void> windowShellMinimize() => windowManager.minimize();

Future<void> windowShellToggleMaximize() async {
  if (await windowManager.isMaximized()) {
    await windowManager.unmaximize();
  } else {
    await windowManager.maximize();
  }
}

/// 顶栏那个关闭按钮调这里。
///
/// 不调 windowManager.close()：开了 preventClose 之后 close() 只会再触发一次
/// onWindowClose，绕一圈还是要靠 _closing 挡，不如直接走同一条路。
Future<void> windowShellClose() => _handleClose();

Widget windowDragArea({required Widget child}) => DragToMoveArea(child: child);
