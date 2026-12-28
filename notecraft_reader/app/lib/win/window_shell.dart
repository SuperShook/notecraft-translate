// Notecraft · 窗口外壳（条件导入的入口）
//
// 桌面版需要 window_manager 来控制无边框窗口，但它 `import 'dart:io'`，
// 网页上 import 进来直接编译不过。所以这里按平台分开选实现：
//
//   dart.library.io   → window_shell_io.dart   （真的调 window_manager）
//   其它（网页）      → window_shell_stub.dart （全是空操作）
//
// 顶栏只 import 这一个文件，读 `windowShellAvailable` 就知道要不要画那三个
// 窗口按钮，不必自己判断平台。

export 'window_shell_stub.dart'
    if (dart.library.io) 'window_shell_io.dart';
