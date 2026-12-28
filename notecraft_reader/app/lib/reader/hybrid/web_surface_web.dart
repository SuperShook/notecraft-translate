// web 的阅读器页宿主：一个 iframe。
//
// 浏览器里本来就没有 airspace 问题（没有原生子窗口），所以这里比桌面简单得多 ——
// 存在的意义是让同一份演示在浏览器上也能验收，不必每次都去折腾桌面构建。
//
// 用 `dart:js_interop` + `package:web`，不用已弃用的 `dart:html`。

import 'dart:async';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'web_surface.dart';

WebSurface? createWebSurface() => _WebSurface();

const bool webSurfaceSupported = true;

const String webSurfaceUnsupportedReason = '';

class _WebSurface implements WebSurface {
  web.HTMLIFrameElement? _frame;
  JSFunction? _listener;
  String? _viewType;
  int _seq = 0;

  @override
  Future<void> boot({
    required String url,
    String? folder,
    String? hostName,
    required SurfaceMessageHandler onMessage,
    void Function(String message)? onLog,
  }) async {
    final String viewType = 'notecraft-reader-${_seq++}';
    _viewType = viewType;

    final web.HTMLIFrameElement frame = web.HTMLIFrameElement();
    frame.src = url;
    frame.style
      ..border = '0'
      ..width = '100%'
      ..height = '100%'
      ..display = 'block';
    frame.setAttribute('allow', 'clipboard-write');
    _frame = frame;

    ui_web.platformViewRegistry.registerViewFactory(viewType, (int viewId) => frame);

    // 只认这个 iframe 发来的消息：别的窗口/扩展也可能往 window 上打 message。
    final web.EventListener listener = ((web.MessageEvent e) {
      if (e.source != frame.contentWindow) return;
      try {
        onMessage(e.data.dartify());
      } catch (err) {
        onLog?.call('iframe message: $err');
      }
    }).toJS;
    _listener = listener;
    web.window.addEventListener('message', listener);
  }

  @override
  void post(Map<String, Object?> message) {
    _frame?.contentWindow?.postMessage(message.jsify() as JSAny);
  }

  @override
  Future<void> setPageScale(double scale) async {
    // 无操作：iframe 里没有 zoomFactor 这种「CSS 视口缩、控件放大」的通道，
    // 用 CSS transform 放大是另一回事（会重排、会糊）。只有纹理合成的桌面宿主才有真实缩放。
  }

  @override
  Widget build(BuildContext context) {
    final String? vt = _viewType;
    if (vt == null) return const SizedBox.expand();
    return HtmlElementView(viewType: vt);
  }

  @override
  Future<void> dispose() async {
    final JSFunction? l = _listener;
    if (l != null) web.window.removeEventListener('message', l);
    _listener = null;
    _frame = null;
  }
}
