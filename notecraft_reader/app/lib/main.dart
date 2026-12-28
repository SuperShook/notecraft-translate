// Notecraft · 应用入口
//
// 打开应用看到的是**开始页**：问候 + 今日待复习/在读/有笔记/已读完 四联统计，
// 下面是「三个区」入口卡（书架 / 工作区 / 复习卡片），再往下是「继续阅读」
// 与「今天该复习」。点某张入口卡或左上角 Notecraft 都回到开始页。
//
// 外壳与四个视图都在 app_shell.dart。第一版的三栏文档外壳连同它依赖的
// panels.dart / reader.dart / ui.dart 已整体归档到 notecraft\_archive\v1-shell\，
// 里面保留了当年「打开 PDF → 选字 → 摘录高亮」的真链路，只作参照，不再编译。
//
// ⚠️ 已被下文取代的启动入口都已迁走，别再拿来跑：lib\demo_startup_main.dart
//    （第一版紫色 demo 的独立入口）已移到 _archive\first-demo\，同目录
//    lib\legacy_shell.dart 已移到 _archive\v1-shell\；
//    想看第一版 demo 的样式见 `_archive\first-demo\`、第一版外壳见 `_archive\v1-shell\`。
//
// 跑起来的唯一正确方式：
//   H:\dev\flutter\bin\flutter.bat run -d chrome          （网页版）
//   notecraft\start-desktop.bat                            （桌面版）
//   入口总览见仓库根目录 START-HERE.md
//
// 网址参数（方便直接跳到某处，也方便自动截图验证）：
//   ?area=start|shelf|workspace|review   默认 start
//   ?theme=dark                          直接开深色
//
// 三端自适应见 demo/tokens.dart 的 Layout：compact / medium / expanded。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import 'package:notecraft_core/notecraft_core.dart' show Library;

import 'app_shell.dart';
import 'data/library_file.dart';
import 'demo/library_data.dart';
import 'win/window_shell.dart';
import 'reader/reader_prefs.dart';

// 外壳与四个视图都在 app_shell.dart；这里转出去，让测试与别的入口
// 只 import main.dart 就能拿到 NotecraftApp / HomeShell。
export 'app_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 阅读器会直接用 pdfrx 的文档 API（不经它的 PdfViewer 控件），
  // 按 pdfrx README 的要求，这种情况必须在启动时初始化一次。
  // 这里**故意不 await**：pdfrxFlutterInitialize 内部自己调了
  // WidgetsFlutterBinding.ensureInitialized()，而 PdfDocument.openData 那条路上
  // 每次也会 await 它一次（有 _isInitialized 幂等保护，不会重复初始化）。
  // 不阻塞 runApp 是为了让首帧先出来；首次真开书时它早就绪了。
  unawaited(pdfrxFlutterInitialize());

  // 桌面版：把系统标题栏换掉，改成应用顶栏自带的最小化/最大化/关闭。
  // 网页版这一句是空操作（见 win/window_shell_stub.dart）。
  await windowShellInit();

  // 阅读器偏好（字号之外的排版选择）在这里读一次。放在 runApp 之前是因为
  // 阅读器的排版规格是**同步**构造的：晚一步读到偏好就意味着开书时先按默认值
  // 排一遍、再重排一遍，白等一次。
  await ReaderPrefs.hydrate();

  // 库：先读盘，读到了就整份替换掉刚建好的种子库；再把「当前库」交给
  // 持久化层做脏检测轮询。读不到（首次启动 / 网页版）就照旧用种子。
  //
  // 为什么敢在这里 await：种子库已经建好了（hub 是顶层 final，第一次被
  // 碰到就 _reset()），所以这一等不会让首帧多等一次建库；而读一份几十 KB
  // 的 JSON 是毫秒级。反过来若不 await，runApp 会先画出种子状态、几百
  // 毫秒后再整体跳成用户的库 —— 用户会看到书架闪一下。
  final Library? restored = await LibraryFile.load();
  if (restored != null) hub.adopt(restored);
  LibraryFile.attach(() => hub.lib);

  // 关窗前再 flush 一次：脏检测是 1.2 秒一轮，用户点 X 的时候最后那点改动
  // 可能还在内存里。挂到窗口外壳上，顶栏按钮和系统 X / Alt+F4 都会先跑它。
  // 网页版这一句是空操作（见 win/window_shell_stub.dart）。
  windowShellSetBeforeClose(LibraryFile.flush);

  runApp(const NotecraftApp());
}
