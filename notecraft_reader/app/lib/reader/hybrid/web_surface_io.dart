// 桌面（Windows）的阅读器页宿主：WebView2 纹理合成。
//
// 关键的一句是 `Webview(controller)` —— 插件把它渲进 Flutter 的纹理，
// 而不是开一个原生子窗口。所以它跟一张图片没有区别：Flutter 可以
// `Stack` 在上面画批注，也可以收到覆盖层的输入（见 `_InkOverlay`）。

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, Platform;

import 'package:flutter/widgets.dart';
import 'package:webview_flutter_windows/webview_flutter_windows.dart';

import 'web_surface.dart';

WebSurface? createWebSurface() => _WindowsSurface();

const bool webSurfaceSupported = true;

const String webSurfaceUnsupportedReason = '';

class _WindowsSurface implements WebSurface {
  final WebviewController _controller = WebviewController();
  final ValueNotifier<bool> _ready = ValueNotifier<bool>(false);

  SurfaceMessageHandler? _onMessage;
  StreamSubscription<dynamic>? _sub;
  String? _version;

  /// 页面报上来的错误（弹给用户看，不吞）。
  String? lastError;

  @override
  Future<void> boot({
    required String url,
    String? folder,
    String? hostName,
    required SurfaceMessageHandler onMessage,
    void Function(String message)? onLog,
  }) async {
    _onMessage = onMessage;
    try {
      _version = await WebviewController.getWebViewVersion();
    } catch (_) {
      _version = null;
    }

    await _configureEnvironment(onLog);
    await _controller.initialize();

    // 把资源目录映射成一个 https 虚拟域名：ES module、fetch、Range API 都要
    // 一个安全上下文，`file://` 下会被浏览器挡掉。
    if (folder != null && hostName != null) {
      await _controller.addVirtualHostNameMapping(
        hostName,
        folder,
        WebviewHostResourceAccessKind.allow,
      );
    }

    _sub = _controller.webMessage.listen((dynamic msg) {
      // 书页每翻一页都会发 relocate，逐条打日志会把控制台刷掉；
      // 只在载荷既不是字符串也不是对象时留个信号。
      // 注意：页面侧用 `host.postMessage(对象)`，WebView2 会把它当 JSON 传过来，
      // Dart 这边收到的是 Map —— 这也是预期之内的一种。
      if (msg is! String && msg is! Map) {
        onLog?.call('host: 收到了 ${msg.runtimeType}（既不是字符串也不是对象）');
      }
      _onMessage?.call(msg);
    });

    await _controller.setBackgroundColor(const Color(0xFFF5F0E8));
    await _controller.loadUrl(url);
    _ready.value = true;
  }


  /// 给 WebView2 环境指定一个**我们能写的**用户数据目录。
  ///
  /// 插件的默认值走 `SHGetKnownFolderPath(FOLDERID_LocalAppData)`
  /// （见 webview_flutter_windows-1.3.0/windows/webview_platform.cc:63），
  /// 也就是 `%LOCALAPPDATA%\flutter_webview_windows\<exe 名>`。
  /// 而本工作区整棵树带 Windows「低完整性」标签、且改不回来，编出的 exe 因此是
  /// Low 进程 —— Low 进程写不进任何 Medium 位置（AppData 全在 Medium 区间），
  /// 于是 CreateCoreWebView2EnvironmentWithOptions 直接失败，报的却是
  /// `CreateCoreWebView2CompositionController handler failed (HRESULT: 0x7ff8ff56)`，
  /// 看上去像是合成器坏了。实际原因是数据目录建不出来。
  ///
  /// 所以这里显式指一个与 exe 同级的目录（同目录自然继承同样的完整性），
  /// 实在建不出来才退回系统临时目录；两者都失败就交给插件用默认值兜底。
  Future<void> _configureEnvironment(void Function(String message)? onLog) async {
    final String? override = Platform.environment['NOTECRAFT_WEBVIEW_DATA'];
    final List<String> candidates = <String>[
      if (override != null && override.isNotEmpty) override,
      '${Directory(Platform.resolvedExecutable).parent.path}\\webview2_data',
      '${Directory.systemTemp.path}\\notecraft_webview2',
    ];
    for (final String path in candidates) {
      try {
        Directory(path).createSync(recursive: true);
        await WebviewController.initializeEnvironment(userDataPath: path);
        onLog?.call('WebView2 数据目录：$path');
        return;
      } catch (e) {
        onLog?.call('WebView2 数据目录不可用：$path（$e）');
      }
    }
  }

  @override
  void post(Map<String, Object?> message) {
    // WebView2 的消息通道只收字符串，所以这里序列化一次。
    // 页面侧也按字符串解析（见 reader-bridge.js 的 host 分支）。
    _controller.postWebMessage(jsonEncode(message));
  }

  @override
  Future<void> setPageScale(double scale) async {
    try {
      // WebView2 的 zoomFactor 把 CSS 视口缩小到 1/scale，控件却被放大 scale 倍，
      // 两者相消 ⇒ CSS 视口尺寸不变（不重排），而落到屏幕上的像素变多（更清晰）。
      // 上下限只是防御：缩放只是显示层的事，不该因为一个离谱的数把宿主弄坏。
      await _controller.setZoomFactor(scale.clamp(0.1, 8.0).toDouble());
    } catch (_) {
      // 控制器还没 initialize（或已经 dispose）时 WebView2 会抛 PlatformException。
      // 缩放失败顶多是「没变清晰」，不值得把异常冒到 UI 上打断阅读。
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: _ready,
    builder: (BuildContext context, bool ready, Widget? _) {
      if (!ready) return const SizedBox.expand();
      return Webview(_controller);
    },
  );

  /// WebView2 的版本，摆在顶栏上 —— 它出问题时第一个要看的就是这个。
  String get versionLabel => _version == null ? 'WebView2 ?' : 'WebView2 $_version';

  @override
  Future<void> dispose() async {
    await _sub?.cancel();
    await _controller.dispose();
    _ready.dispose();
  }
}
