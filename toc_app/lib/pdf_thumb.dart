// PDF 页面缩略图：后台 isolate 渲染 + LRU 缓存 + 懒加载 Widget。
//
// 为什么不直接在界面里调 renderPdfPageToRgb：465 / 603 页的书一次渲染几十张
// 会把主 isolate 堵死（pdfium 渲染是同步的 native 调用），用户看到的是窗口卡住。
// 这里用一个常驻后台 isolate 独占 pdfium：它只加载一次库，之后逐条响应渲染请求；
// 结果是 RGB 字节，跨 isolate 复制一次（dpi 60 的 A4 约 1 MB，可以接受）。
//
// 缓存按 (路径, 页号, dpi) 做键，既是"同一页只渲染一次"的保证，也是滚动时
// 反复进出可视区的快速路径；上限同时限条数与总字节，防止几百页滚一圈把内存吃光。
import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_ocr/pdf/render.dart';

/// 一页的像素数据（RGB24，行紧密排列）。
@immutable
class PdfThumbData {
  const PdfThumbData({
    required this.width,
    required this.height,
    required this.rgb,
  });

  final int width;
  final int height;
  final Uint8List rgb;

  int get bytes => rgb.length;
}

/// 渲染函数的形状。产品路径是 [renderThumbInBackground]（后台 isolate）；
/// widget test 注入假实现，避免在测试进程里加载 pdfium。
typedef PdfThumbRenderFn = Future<PdfThumbData> Function(
  String pdfPath,
  int pageIndex,
  double dpi,
);

// ---------------------------------------------------------------- 缓存

/// 缩略图缓存：同一 (路径, 页号, dpi) 只渲染一次，LRU 淘汰。
class PdfThumbCache {
  PdfThumbCache({
    this.maxEntries = 48,
    this.maxBytes = 40 * 1024 * 1024,
  });

  /// 最多保留多少张。
  final int maxEntries;

  /// 最多保留多少像素字节（dpi 60 的 A4 约 1 MB）。
  final int maxBytes;

  final LinkedHashMap<String, PdfThumbData> _entries =
      LinkedHashMap<String, PdfThumbData>();

  /// 同一页并发请求时只发一次渲染，后来的等同一个 Future。
  final Map<String, Future<PdfThumbData>> _inflight =
      <String, Future<PdfThumbData>>{};

  int _bytes = 0;
  int _hits = 0;
  int _misses = 0;

  /// 命中次数（含并发合并）。
  int get hits => _hits;

  /// 真正发起渲染的次数。
  int get misses => _misses;

  /// 当前保留张数。
  int get length => _entries.length;

  /// 当前保留字节数。
  int get bytes => _bytes;

  /// 缓存键：dpi 保留一位小数，避免 60 与 60.0000001 被当成两页。
  static String keyOf(String pdfPath, int pageIndex, double dpi) =>
      '$pdfPath|$pageIndex|${dpi.toStringAsFixed(1)}';

  /// 取一页：命中就返回，没有就调 [render] 并缓存。
  Future<PdfThumbData> load({
    required String pdfPath,
    required int pageIndex,
    required double dpi,
    required PdfThumbRenderFn render,
  }) {
    final String key = keyOf(pdfPath, pageIndex, dpi);
    final PdfThumbData? hit = _entries.remove(key);
    if (hit != null) {
      _hits++;
      _entries[key] = hit; // 重新放到队尾：LRU 的"最近使用"
      return Future<PdfThumbData>.value(hit);
    }
    final Future<PdfThumbData>? running = _inflight[key];
    if (running != null) {
      _hits++;
      return running;
    }
    _misses++;
    final Future<PdfThumbData> source = Future<PdfThumbData>.sync(
      () => render(pdfPath, pageIndex, dpi),
    );
    late final Future<PdfThumbData> tracked;
    tracked = source.then((PdfThumbData data) {
      _put(key, data);
      return data;
    }).whenComplete(() {
      if (identical(_inflight[key], tracked)) {
        _inflight.remove(key);
      }
    });
    _inflight[key] = tracked;
    return tracked;
  }

  void _put(String key, PdfThumbData data) {
    final PdfThumbData? old = _entries.remove(key);
    if (old != null) {
      _bytes -= old.bytes;
    }
    _entries[key] = data;
    _bytes += data.bytes;
    while (_entries.isNotEmpty &&
        (_entries.length > maxEntries || _bytes > maxBytes)) {
      final String oldest = _entries.keys.first;
      final PdfThumbData? dropped = _entries.remove(oldest);
      if (dropped != null) {
        _bytes -= dropped.bytes;
      }
    }
  }

  /// 丢掉某个文件（或全部）的缓存。
  void evictFile(String pdfPath) {
    final List<String> drop = _entries.keys
        .where((String k) => k.startsWith('$pdfPath|'))
        .toList();
    for (final String k in drop) {
      final PdfThumbData? d = _entries.remove(k);
      if (d != null) {
        _bytes -= d.bytes;
      }
    }
  }

  void clear() {
    _entries.clear();
    _bytes = 0;
  }
}

// ---------------------------------------------------------------- 后台渲染

/// 后台渲染 isolate：常驻，独占 pdfium，逐条响应。
class PdfThumbWorker {
  PdfThumbWorker._(this._from) {
    _sub = _from.listen(_onMessage);
  }

  final ReceivePort _from;
  late final StreamSubscription<dynamic> _sub;
  final Map<int, Completer<PdfThumbData>> _pending =
      <int, Completer<PdfThumbData>>{};
  final Completer<SendPort> _ready = Completer<SendPort>();
  SendPort? _to;
  Isolate? _isolate;
  int _seq = 0;
  bool _closed = false;

  static PdfThumbWorker? _shared;
  static Future<PdfThumbWorker>? _starting;
  static bool _broken = false;

  /// 进程内共享的后台渲染线程（首次使用时启动）。
  static Future<PdfThumbWorker> shared() async {
    final PdfThumbWorker? live = _shared;
    if (live != null && !live._closed) {
      return live;
    }
    final Future<PdfThumbWorker>? pending = _starting;
    if (pending != null) {
      return pending;
    }
    final Future<PdfThumbWorker> starting = _start();
    _starting = starting;
    try {
      final PdfThumbWorker worker = await starting;
      _shared = worker;
      return worker;
    } finally {
      _starting = null;
    }
  }

  static Future<PdfThumbWorker> _start() async {
    final ReceivePort from = ReceivePort();
    final PdfThumbWorker worker = PdfThumbWorker._(from);
    worker._isolate = await Isolate.spawn<SendPort>(
      _workerMain,
      from.sendPort,
      debugName: 'pdf-thumb',
    );
    worker._to = await worker._ready.future.timeout(const Duration(seconds: 30));
    return worker;
  }

  void _onMessage(dynamic message) {
    if (message is SendPort) {
      if (!_ready.isCompleted) {
        _ready.complete(message);
      }
      return;
    }
    if (message is! List) {
      return;
    }
    final int id = message[0] as int;
    final Completer<PdfThumbData>? slot = _pending.remove(id);
    if (slot == null) {
      return;
    }
    final Object? width = message[1];
    if (width is int) {
      slot.complete(
        PdfThumbData(
          width: width,
          height: message[2] as int,
          rgb: message[3] as Uint8List,
        ),
      );
    } else {
      slot.completeError(StateError(message[4] as String? ?? 'PDF 渲染失败'));
    }
  }

  /// 排队渲染一页（后台线程执行，主 isolate 只等结果）。
  Future<PdfThumbData> render(String pdfPath, int pageIndex, double dpi) {
    final SendPort? to = _to;
    if (to == null || _closed) {
      return Future<PdfThumbData>.error(StateError('渲染线程不可用'));
    }
    final int id = ++_seq;
    final Completer<PdfThumbData> slot = Completer<PdfThumbData>();
    _pending[id] = slot;
    to.send(<Object?>[id, pdfPath, pageIndex, dpi]);
    return slot.future;
  }

  /// 关掉后台线程（测试与退出时用）。
  Future<void> dispose() async {
    if (_closed) {
      return;
    }
    _closed = true;
    for (final Completer<PdfThumbData> c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(StateError('渲染线程已关闭'));
      }
    }
    _pending.clear();
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    await _sub.cancel();
    _from.close();
    if (identical(_shared, this)) {
      _shared = null;
    }
  }

  /// 只给测试用：把共享线程状态复位。
  @visibleForTesting
  static void resetForTest() {
    _shared = null;
    _starting = null;
    _broken = false;
  }
}

/// 后台 isolate 的入口：独占 pdfium，收到请求就同步渲染，结果回传主 isolate。
void _workerMain(SendPort mainSend) {
  final ReceivePort requests = ReceivePort();
  mainSend.send(requests.sendPort);
  requests.listen((dynamic message) {
    final List<Object?> req = message as List<Object?>;
    final int id = req[0]! as int;
    final String pdfPath = req[1]! as String;
    final int pageIndex = req[2]! as int;
    final double dpi = (req[3]! as num).toDouble();
    try {
      final PdfRenderResult page = renderPdfPageToRgb(
        pdfPath: pdfPath,
        pageIndex: pageIndex,
        dpi: dpi,
      );
      mainSend.send(<Object?>[id, page.width, page.height, page.rgb, null]);
    } on Object catch (e) {
      mainSend.send(<Object?>[id, null, null, null, e.toString()]);
    }
  });
}

/// 产品路径：在后台 isolate 里渲染一页。后台线程起不来时退化为当前 isolate
/// 渲染（会占一帧，但预览不会整个不可用），并把原因记进 [debugPrint]。
Future<PdfThumbData> renderThumbInBackground(
  String pdfPath,
  int pageIndex,
  double dpi,
) async {
  if (!PdfThumbWorker._broken) {
    try {
      final PdfThumbWorker worker = await PdfThumbWorker.shared();
      return await worker.render(pdfPath, pageIndex, dpi);
    } on Object catch (e) {
      PdfThumbWorker._broken = true;
      debugPrint('缩略图后台渲染不可用，退化到主线程：$e');
    }
  }
  final PdfRenderResult page = renderPdfPageToRgb(
    pdfPath: pdfPath,
    pageIndex: pageIndex,
    dpi: dpi,
  );
  return PdfThumbData(width: page.width, height: page.height, rgb: page.rgb);
}

/// RGB24 -> RGBA8888（dart:ui 只有带 alpha 的格式，所以要自己补 255）。
Uint8List rgbToRgba(Uint8List rgb, int pixels) {
  final Uint8List out = Uint8List(pixels * 4);
  for (int i = 0; i < pixels; i++) {
    final int s = i * 3;
    final int d = i * 4;
    out[d] = rgb[s];
    out[d + 1] = rgb[s + 1];
    out[d + 2] = rgb[s + 2];
    out[d + 3] = 255;
  }
  return out;
}

/// RGB 字节 -> 可直接给 RawImage 的 ui.Image。
Future<ui.Image> decodeRgbToImage(PdfThumbData data) {
  final Completer<ui.Image> done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgbToRgba(data.rgb, data.width * data.height),
    data.width,
    data.height,
    ui.PixelFormat.rgba8888,
    done.complete,
  );
  return done.future;
}

// ---------------------------------------------------------------- Widget

/// 一张懒加载缩略图：转圈 -> RawImage，失败显示占位框（不抛、不崩页面）。
class PdfThumbnail extends StatefulWidget {
  const PdfThumbnail({
    super.key,
    required this.pdfPath,
    required this.pageIndex,
    required this.cache,
    this.dpi = 60,
    this.width = 92,
    this.height = 120,
    this.render,
    this.onTap,
    this.tooltip,
  });

  /// 0 基页号。
  final int pageIndex;
  final String pdfPath;
  final PdfThumbCache cache;
  final double dpi;
  final double width;
  final double height;

  /// 测试注入；null 表示走后台 isolate。
  final PdfThumbRenderFn? render;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  State<PdfThumbnail> createState() => _PdfThumbnailState();
}

class _PdfThumbnailState extends State<PdfThumbnail> {
  ui.Image? _image;
  String? _error;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(PdfThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pdfPath != widget.pdfPath ||
        oldWidget.pageIndex != widget.pageIndex ||
        oldWidget.dpi != widget.dpi) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _token++; // 让在途结果失效，避免 dispose 之后 setState
    _image?.dispose();
    _image = null;
    super.dispose();
  }

  Future<void> _load() async {
    final int token = ++_token;
    setState(() => _error = null);
    try {
      final PdfThumbData data = await widget.cache.load(
        pdfPath: widget.pdfPath,
        pageIndex: widget.pageIndex,
        dpi: widget.dpi,
        render: widget.render ?? renderThumbInBackground,
      );
      final ui.Image image = await decodeRgbToImage(data);
      if (!mounted || token != _token) {
        image.dispose();
        return;
      }
      final ui.Image? old = _image;
      setState(() => _image = image);
      old?.dispose();
    } on Object catch (e) {
      if (!mounted || token != _token) {
        return;
      }
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Widget body;
    final ui.Image? image = _image;
    if (image != null) {
      body = RawImage(
        image: image,
        width: widget.width,
        height: widget.height,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      );
    } else if (_error != null) {
      body = Tooltip(
        message: '这一页渲染失败：${_error ?? ''}',
        child: Center(
          child: Icon(
            Icons.broken_image_outlined,
            size: 16,
            color: theme.colorScheme.error,
          ),
        ),
      );
    } else {
      body = const Center(
        child: SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 1.6),
        ),
      );
    }

    final Widget box = Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: body,
    );

    if (widget.onTap == null && widget.tooltip == null) {
      return box;
    }
    return Tooltip(
      message: widget.tooltip ?? '点击放大',
      child: widget.onTap == null
          ? box
          : InkWell(
              onTap: widget.onTap,
              borderRadius: BorderRadius.circular(4),
              child: box,
            ),
    );
  }
}
