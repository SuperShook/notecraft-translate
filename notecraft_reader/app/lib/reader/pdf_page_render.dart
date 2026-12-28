// PDF 页内图片「按实际分辨率渲染该区域」的取数层（app 侧唯一渲染出口）。
//
// 用户裁定 2026-11-06：「PDF 页内图片点开看用高倍渲染就可以吧？这玩意反正放大了
// 也不会很清楚，直接按照实际分辨率渲染就好了，这样还是动态的。」于是双击看图的
// 显示源从「pdfium 内嵌 BMP 字节」（满页扫描图 ~8MB 常驻）改成「按对象 metadata
// 的 pixelWidth x pixelHeight 渲染图片 rect 那一块」：扫描件 = 原分辨率，动态页
// 同一条路；vendor 的字节通道原样保留，只在渲染失败时兜底。
//
// 分工：几何换算（rect -> render 参数）与 in-flight / 回退编排都是纯逻辑，注入
// 一个假 renderer 就能在 flutter test 里跑（见 test/pdf_page_render_test.dart）；
// 真正出图只有 [pdfRenderRegionBytes] 一处碰 pdfium。取数失败一律降级、不抛：
// 「看原图」失败不该把点选链路带崩（与 pdf_image_probe.dart 同一条纪律）。

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Rect, Size;

import 'package:pdfrx/pdfrx.dart';

import 'pdf_image_objects.dart';

/// 一次区域渲染的输出上限（像素数）。
///
/// 与 engines/pdf_source.dart 的 kMaxRasterPixels 同一个理由：BGRA 缓冲是
/// 4 字节/像素，不设上限就会被 8K x 8K 的扫描件撑爆内存。取同一个数，但不
/// import 引擎层那一侧（职责不同，本层不该依赖 BookSource）。
const int kPdfImageRenderMaxPixels = 16 * 1024 * 1024;

/// [PdfPage.render] 需要的子区域参数（渲染像素，不是页坐标 pt）。
///
/// pdfrx 没有 Rect/clip 形式的入口，签名是 x, y, width, height, fullWidth,
/// fullHeight：先把整页按 fullWidth x fullHeight 画成一张虚拟大图，再取
/// (x,y) 处 width x height 那块（实现里是 FPDF_RenderPageBitmap 的负偏移，
/// 见 vendor pdfrx_pdfium.dart 的 render()）。所以「clip」= x/y/width/height，
/// 「分辨率」= fullWidth/fullHeight 与页 pt 之比；pdfium 整页等比拉伸，
/// 两轴共用一个倍率。
class PdfRenderPlan {
  const PdfRenderPlan({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.fullWidth,
    required this.fullHeight,
    required this.scale,
  });

  /// 子区域左上角（渲染像素）。
  final int x;

  /// 子区域上边界（渲染像素）。
  final int y;

  /// 子区域宽（渲染像素）= 出图宽。
  final int width;

  /// 子区域高（渲染像素）= 出图高。
  final int height;

  /// 整页虚拟宽的渲染像素（pdfium 收 int，这里已按倍率取整）。
  final double fullWidth;

  /// 整页虚拟高的渲染像素。
  final double fullHeight;

  /// 页 pt -> 渲染像素的倍率（各轴同一个）。
  final double scale;

  @override
  String toString() => 'PdfRenderPlan(x=${x}, y=${y}, ${width}x${height}, '
      'full=${fullWidth.toStringAsFixed(1)}x${fullHeight.toStringAsFixed(1)}, '
      'scale=${scale.toStringAsFixed(3)})';
}

/// 图片 rect（页坐标 pt、左上原点）-> 按原分辨率出图的 render 参数。
///
/// 倍率怎么定（一次说清，别再猜）：
/// * 目标 = 让子区域出图像素约等于对象 metadata 的 [pixelWidth] x [pixelHeight]，
///   即扫描件本来就有的分辨率；放大不会更清楚，渲更高纯粹浪费内存。
/// * pdfium 整页只能等比拉伸，而 rect 的宽高比与图片像素比常有零点几的差
///   （取整、裁切白边）。取两轴里较小的倍率：任何一轴都不超过原分辨率，
///   另一轴最多多出不到一个像素的取整位。
/// * 超过 [maxPixels] 时按面积开方把倍率整体收敛（宁可降分辨率也不要 OOM）。
///
/// 返回 null = 渲不出来（像素尺寸未知 / rect 与页无交集 / 退化到不足 1px /
/// 倍率非有限），调用方据此走 sourceBytes 回退。
PdfRenderPlan? pdfImageRenderPlan({
  required Rect rect,
  required Size pageSize,
  required int pixelWidth,
  required int pixelHeight,
  int maxPixels = kPdfImageRenderMaxPixels,
}) {
  if (pixelWidth <= 0 || pixelHeight <= 0) return null;
  if (pageSize.width <= 0 || pageSize.height <= 0) return null;
  // 夹回页内：pdfium 报的 rect 偶尔越界一两个 float（bbox 尾数），越界部分
  // 本来就画不出东西，留着会把 x/y 推成负数。
  final Rect r = rect.intersect(Rect.fromLTWH(0, 0, pageSize.width, pageSize.height));
  if (r.width <= 0 || r.height <= 0) return null;
  final double sx = pixelWidth / r.width;
  final double sy = pixelHeight / r.height;
  double scale = math.min(sx, sy);
  if (!scale.isFinite || scale <= 0) return null;
  final double area = (r.width * scale) * (r.height * scale);
  if (maxPixels > 0 && area > maxPixels) {
    scale *= math.sqrt(maxPixels / area);
  }
  final int fullW = math.max(1, (pageSize.width * scale).round());
  final int fullH = math.max(1, (pageSize.height * scale).round());
  final int x = (r.left * scale).round().clamp(0, fullW - 1);
  final int y = (r.top * scale).round().clamp(0, fullH - 1);
  final int width = math.max(1, (r.right * scale).round() - x).clamp(1, fullW - x);
  final int height = math.max(1, (r.bottom * scale).round() - y).clamp(1, fullH - y);
  if (width < 1 || height < 1) return null;
  return PdfRenderPlan(
    x: x,
    y: y,
    width: width,
    height: height,
    fullWidth: fullW.toDouble(),
    fullHeight: fullH.toDouble(),
    scale: scale,
  );
}

/// 出图：按 [plan] 渲染 [page] 的那一块，返回可直接喂给看图窗的 PNG 字节。
///
/// 三条纪律（与 engines/pdf_source.dart _renderPage 同一套实测结论）：
/// * 用 createImage() 而不是 decodeImageFromPixels：后者解码失败时 future
///   永不完成，调用方挂死、像素缓冲永不释放；前者会抛，兜得住。
/// * PdfImage 是原始像素缓冲，转成 ui.Image 后立刻 dispose，否则同一页同时
///   以「像素缓冲」和「纹理」两种形式存在，内存翻倍。
/// * 背景不透明（白）：区域里图片没铺满的那圈该是纸白，不是黑。
///
/// 返回 null = 渲染不可用（web/mock 后端没有 native 句柄、文档已释放）。
/// 异常照抛，由 [resolvePdfImageSource] 捕获并降级。
Future<Uint8List?> pdfRenderRegionBytes(PdfPage page, PdfRenderPlan plan) async {
  final PdfImage? image = await page.render(
    x: plan.x,
    y: plan.y,
    width: plan.width,
    height: plan.height,
    fullWidth: plan.fullWidth,
    fullHeight: plan.fullHeight,
    backgroundColor: 0xFFFFFFFF,
  );
  if (image == null) return null;
  ui.Image? raster;
  try {
    // 「图片保持原色」是**纸面着色**的规则；看图窗要的是原图（用户 2026-11-07
    // 第 3 点：为什么开了图片保持原色、双击页内图片还是被反色）。整张即保护
    // 矩形 ⟹ 全局 pdfImagePixelFilter 原样放行，一个像素都不改。
    raster = await image.createImage(
      protectRects: <Rect>[
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      ],
    );
    if (raster.width <= 0 || raster.height <= 0) return null;
    final ByteData? png = await raster.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) return null;
    return png.buffer.asUint8List();
  } finally {
    image.dispose();
    raster?.dispose();
  }
}

/// 一次取数的结局（四条在宿主里必须分得开）。
enum PdfImageSourceStatus {
  /// 渲染成功：bytes = 原分辨率 PNG。
  rendered,

  /// 渲染失败但字节可用：bytes = vendor 那条 sourceBytes（BMP/解码流）。
  fallbackBytes,

  /// 同一张图已经在取数中：这次什么都别做，也不补派发（它本该开窗）。
  inFlight,

  /// 两条路都拿不到：不开窗、补派发这一击。
  failed,
}

/// 取数结果。bytes 为空时看 status；pixelWidth/pixelHeight 恒为实际出图
/// 尺寸（渲染路 = 位图尺寸，回退路 = 对象 metadata），查看器按它摆舞台。
class PdfImageSourceResult {
  const PdfImageSourceResult({
    required this.status,
    this.bytes,
    this.pixelWidth = 0,
    this.pixelHeight = 0,
    this.ms = 0,
    this.via = '',
    this.detail = '',
  });

  final PdfImageSourceStatus status;
  final Uint8List? bytes;
  final int pixelWidth;
  final int pixelHeight;

  /// 取数耗时（毫秒）：渲染 = pdfium + 编码全程；回退 = 渲染段耗时。
  final int ms;

  /// 日志里的来源标记：render / bytes（空 = 什么都没拿到）。
  final String via;

  /// 失败/降级的原因（进日志，不猜）。
  final String detail;

  /// 能开窗口吗：字节非空且尺寸已知。
  bool get ok => bytes != null && bytes!.isNotEmpty && pixelWidth > 0 && pixelHeight > 0;
}

/// 「先渲染、失败回退字节」的编排（含 in-flight 去重）。
///
/// T 是页句柄类型：生产传 PdfPage，单测传任意假对象（配合注入的
/// [renderRegion]，不需要 pdfium）。
///
/// 去重键（宿主那条 inFlight 集合）：枚举段用 slot#pageIndex，渲染段用
/// slot#pageIndex#objIndex。为什么渲染段要带 objIndex：一页里可以有多张
/// 插图，只按页号去重会把「同页另一张图」也吞掉。同键二次调用立刻返回
/// [PdfImageSourceStatus.inFlight]，[renderRegion] 一次都不跑；无论成败，
/// 返回前键一定被释放（finally）。
///
/// 日志经 [log] 落宿主那条通道（tag 由宿主决定），格式：
/// * 成功：RENDER page=.. rect=.. px=WxH ms=..
/// * 降级：RENDER-FAIL page=.. rect=.. .. fallback=bytes|none
Future<PdfImageSourceResult> resolvePdfImageSource<T>({
  required T page,
  required int pageIndex,
  required PdfImageObject pic,
  required Size pageSize,
  required Set<String> inFlight,
  required String inflightKey,
  required Future<Uint8List?> Function(T page, PdfRenderPlan plan) renderRegion,
  void Function(String line)? log,
}) async {
  final String rectLog = '${pic.left.toStringAsFixed(1)},'
      '${pic.top.toStringAsFixed(1)},${pic.right.toStringAsFixed(1)},'
      '${pic.bottom.toStringAsFixed(1)}';
  // 检查与占位之间不许有 await：否则同帧两次调用会双双通过。
  if (inFlight.contains(inflightKey)) {
    return PdfImageSourceResult(
      status: PdfImageSourceStatus.inFlight,
      detail: 'key=${inflightKey}',
    );
  }
  inFlight.add(inflightKey);
  final int t0 = DateTime.now().microsecondsSinceEpoch;
  try {
    final PdfRenderPlan? plan = pdfImageRenderPlan(
      rect: pic.rect,
      pageSize: pageSize,
      pixelWidth: pic.pixelWidth,
      pixelHeight: pic.pixelHeight,
    );
    Uint8List? rendered;
    String fail = '';
    int ms = 0;
    if (plan == null) {
      fail = 'no-plan px=${pic.pixelWidth}x${pic.pixelHeight}';
    } else {
      try {
        rendered = await renderRegion(page, plan);
      } catch (e) {
        rendered = null;
        fail = 'throw $e';
      }
      ms = (DateTime.now().microsecondsSinceEpoch - t0) ~/ 1000;
      if (rendered != null && rendered.isEmpty) {
        rendered = null;
      }
      if (rendered == null && fail.isEmpty) fail = 'empty';
    }
    if (rendered != null && plan != null) {
      log?.call('RENDER page=${pageIndex} rect=${rectLog} '
          'px=${plan.width}x${plan.height} ms=${ms} bytes=${rendered.length} '
          'scale=${plan.scale.toStringAsFixed(3)}');
      return PdfImageSourceResult(
        status: PdfImageSourceStatus.rendered,
        bytes: rendered,
        pixelWidth: plan.width,
        pixelHeight: plan.height,
        ms: ms,
        via: 'render',
      );
    }
    // 回退：vendor 那条字节通道（BMP / 解码流），尺寸用对象 metadata。
    final String fallback =
        (pic.hasSourceBytes && pic.hasPixelSize) ? 'bytes' : 'none';
    log?.call('RENDER-FAIL page=${pageIndex} rect=${rectLog} '
        'px=${pic.pixelWidth}x${pic.pixelHeight} ms=${ms} '
        'err=${fail} fallback=${fallback}');
    if (fallback == 'bytes') {
      return PdfImageSourceResult(
        status: PdfImageSourceStatus.fallbackBytes,
        bytes: pic.sourceBytes,
        pixelWidth: pic.pixelWidth,
        pixelHeight: pic.pixelHeight,
        ms: ms,
        via: 'bytes',
        detail: fail,
      );
    }
    return PdfImageSourceResult(
      status: PdfImageSourceStatus.failed,
      ms: ms,
      via: '',
      detail: fail,
    );
  } finally {
    inFlight.remove(inflightKey);
  }
}
