// 插入图片的落盘单元（ImageElement）与它的编解码纯函数。
//
// ══ 为什么不是 Stroke 的子类 ═════════════════════════════════════════════
// [Stroke]（../tools/ink_model.dart:197）是 **sealed** 的：Dart 规定 sealed
// 的直接子类只能写在同一个 library 里。要让 ImageElement 进 Stroke 家族，就必须
// 改 ink_model.dart —— 本切片不动任何既有文件，所以 ImageElement 是**独立类**。
// 这不是妥协，是形状本身：一条图片元素没有 tool / pressures / erased，硬塞进
// Stroke 只会让每个 "s is FreehandStroke" 分支多一处空转。
//
// ══ 为什么格式是 Map（JSON 风格），不是 page_file 那种二进制 ═══════════════
// 勘察结论：ShapeStroke 的真实通道**不是** page_file.dart 的 encodePage/decodePage。
//   * 分页那条路 page_ink_store.dart:60 是 "if (s is! FreehandStroke) continue;"
//     —— ShapeStroke 走到这里被**整条丢掉**，根本没进二进制页文件。
//   * 它真正落地的地方是 InkCodec：ink_model.dart:1985 encodeStroke 把它写成
//     {t: 工具名, k: 'shape', pn: 窗格, pg: 页号, pts: [[x,y],...]}，
//     ink_model.dart:2043 decodeStroke 读回来；载体是 ink_store.dart:155-156
//     _kv.write(inkStorageKey(bookKey), jsonEncode(InkCodec.encodePages(...)))
//     —— 一本书一个 JSON 键。
// 所以「照 ShapeStroke 的字节风格仿」= 照 InkCodec 的**短键 JSON map** 仿，而不是
// 照 page_file 的定长二进制头仿。下面这份 map 与 InkCodec 同族：顶层一个版本号、
// 每条一个短键 map、身份字段（pane/page/bookKey）按「分组键是权威」的老规矩处理
// （ink_model.dart:2040-2042 的注释说的就是这件事；page_file.dart:83 的 decodePage
// 同样把 page/bookKey/pane 当参数传进来，不从文件里认）。
//
// ══ 坐标的量化 ═══════════════════════════════════════════════════════════
// rect 用 ×100 的整数（0.01pt），与 page_file.dart:8 kCoordScale 同一把尺子：
// 墨迹那边已经认了这个精度，插图再细就是假精度（pt 级排版看不出一百分之一）。
// 整数还顺带避开 JSON 里 double 的表示漂移 —— 写进去是 12345，读回来必是 12345。
// px（原始像素）本来就是整数，原样写，不乘刻度。
//
// ══ 读坏的规矩 ═══════════════════════════════════════════════════════════
// [decodeImageElement] 对任何读不出来的输入返回 null，**一律不抛**：一条坏数据
// 不该让整页插图消失（与 InkCodec.decodeStroke 的「跳过这一条」完全一致）。
// 构造器的校验则相反，坏数据直接 ArgumentError：调用方是自己人，出错要当场响。
import 'dart:ui' show Offset, Rect, Size;

import '../insert_image.dart' show fitInitialInsert;

/// [decodeImageElement] 认得的格式版本。字段形状变了要加版本号，别偷偷改。
const int kImageElementFormatVersion = 1;

/// rect 的量化刻度：1pt = 100（与 page_file.dart 的 kCoordScale 同值同义）。
const int kImageCoordScale = 100;

/// 一页纸上的一个插入图片：占哪块（rect）、指哪个文件（relPath）、原图像素（px）。
///
/// 不可变。[page] 0 基，与 Stroke 的页号同一套数法；[pane] 1 基。
/// [relPath] 是相对书数据目录的路径（正斜杠），**不是**绝对路径：绝对路径写进
/// 存档，换台机器就全是死链。
class ImageElement {
  ImageElement({
    required this.pane,
    required this.page,
    required this.bookKey,
    required this.rect,
    required this.relPath,
    required this.px,
    this.anchorHref,
    this.anchorBlockIndex,
    this.anchorCharOffset,
    this.anchorLines,
  }) {
    // 显式 throw 而不是 assert：assert 只在 debug 生效，release 里一条宽为 0 的
    // rect 会静静存进档，下次读回来铺满 NaN 的画布。
    if (pane < 1) {
      throw ArgumentError.value(pane, 'pane', '窗格号 1 基（0 表示判不出窗格）');
    }
    if (page < 0) {
      throw ArgumentError.value(page, 'page', '页号 0 基，不能为负');
    }
    if (relPath.isEmpty || _hasControlChar(relPath)) {
      throw ArgumentError.value(relPath, 'relPath', '不能为空 / 含控制字符');
    }
    if (!_isPositiveFinite(px.width) || !_isPositiveFinite(px.height)) {
      throw ArgumentError.value(px, 'px', '原始像素必须为正有限值');
    }
    if (!rect.isFinite || rect.width <= 0 || rect.height <= 0) {
      throw ArgumentError.value(rect, 'rect', '必须有限且宽高 > 0');
    }
  }

  /// 所属窗格，1 基。
  final int pane;

  /// 所属页号，0 基。
  final int page;

  /// 所属书键。
  final String bookKey;

  /// 页面上的显示位置与尺寸（pt）。
  final Rect rect;

  /// 图片文件相对书数据目录的路径（正斜杠分隔）。
  final String relPath;

  /// 原图像素尺寸。留着它，缩放 / 重置尺寸时才不用重新解码图片。
  final Size px;

  /// **插入点的文字锚点**（用户 2026-11-25：「插入图片自愈也可以做」）。
  ///
  /// 为什么需要它：`page` / `rect` 是**当前排版**的坐标，换字号/换字体后整本
  /// 重排，页号和页内位置全变 ⟹ 插图钉在旧页。锚点记的是「插在哪段文字旁边」，
  /// 那是排版无关的，重排后按它反查新页号即可。
  ///
  /// 三个字段都可空：**老存档没有它们**，读回来是 null ⟹ 不自愈、保持原样
  /// （不破坏用户数据）。
  final String? anchorHref;
  final int? anchorBlockIndex;
  final int? anchorCharOffset;

  /// 图顶相对**锚点行顶**的距离，单位 = **行高倍数**。
  ///
  /// 用户 2026-11-25：「距离应该算相对距离，比如行高这种换算单位。只要没有人为
  /// 重新动它，它的锚点不变」。
  ///
  /// 为什么不存 pt：字号变了行高就变，存 pt 的图会越跑越偏。存「行高倍数」则
  /// 排版无关 —— 缩小再还原，行高还原、锚点还原 ⟹ **图回到原位（幂等）**；
  /// 换字号时图按行高比例跟随正文。
  final double? anchorLines;

  /// 用 B1 的初始尺寸规则造一个元素：原像素 [imgPx] 落进 [pagePt] 大小的页，
  /// 左上角放在 [offset]。
  ///
  /// 存在的理由是把「面积不超过页面 1/4、绝不放大」这条用户裁定**钉在类型层**：
  /// 只要插图是经这里进模型的，rect 就天然合规；将来谁直接 new 一个 ImageElement
  /// 塞个铺满整页的 rect，那是明确绕规则，不是忘了。
  /// 判不出尺寸（[fitInitialInsert] 返回 null，即输入非法）直接抛：
  /// 造不出合规 rect 的元素不该存在。
  factory ImageElement.fromFile({
    required int pane,
    required int page,
    required String bookKey,
    required Size imgPx,
    required Size pagePt,
    required Offset offset,
    required String relPath,
    String? anchorHref,
    int? anchorBlockIndex,
    int? anchorCharOffset,
    double? anchorLines,
  }) {
    final Size? fit = fitInitialInsert(imgPx: imgPx, pagePt: pagePt);
    if (fit == null) {
      throw ArgumentError.value(
          imgPx, 'imgPx', '原像素 / 页面尺寸非法，算不出合规的初始 rect');
    }
    return ImageElement(
      pane: pane,
      page: page,
      bookKey: bookKey,
      relPath: relPath,
      px: imgPx,
      rect: Rect.fromLTWH(offset.dx, offset.dy, fit.width, fit.height),
      anchorHref: anchorHref,
      anchorBlockIndex: anchorBlockIndex,
      anchorCharOffset: anchorCharOffset,
      anchorLines: anchorLines,
    );
  }

  /// 换页号 / 矩形 / 锚点，其余原样（重排自愈用）。
  ImageElement copyWith({
    int? page,
    Rect? rect,
    String? anchorHref,
    int? anchorBlockIndex,
    int? anchorCharOffset,
    double? anchorLines,
  }) =>
      ImageElement(
        pane: pane,
        page: page ?? this.page,
        bookKey: bookKey,
        rect: rect ?? this.rect,
        relPath: relPath,
        px: px,
        anchorHref: anchorHref ?? this.anchorHref,
        anchorBlockIndex: anchorBlockIndex ?? this.anchorBlockIndex,
        anchorCharOffset: anchorCharOffset ?? this.anchorCharOffset,
        anchorLines: anchorLines ?? this.anchorLines,
      );

  /// → 可 JSON 化的 map（格式选择的原因见文件头）。
  Map<String, Object?> toJson() => <String, Object?>{
        'v': kImageElementFormatVersion,
        'pn': pane,
        'pg': page,
        'bk': bookKey,
        'rp': relPath,
        // 位置与尺寸：[l, t, w, h]，全部 ×kImageCoordScale 取整。
        'r': <int>[_q(rect.left), _q(rect.top), _q(rect.width), _q(rect.height)],
        // 原像素：整数，不乘刻度。
        'px': <int>[px.width.round(), px.height.round()],
        // **文字锚点**（可选）：只在有值时写，老存档字节形状不变。
        if (anchorHref != null) 'ah': anchorHref,
        if (anchorBlockIndex != null) 'ab': anchorBlockIndex,
        if (anchorCharOffset != null) 'ac': anchorCharOffset,
        // 行高倍数：保留 3 位小数（够精确，又不让 JSON 变长）。
        if (anchorLines != null) 'al': double.parse(anchorLines!.toStringAsFixed(3)),
      };

  @override
  bool operator ==(Object other) =>
      other is ImageElement &&
      other.pane == pane &&
      other.page == page &&
      other.bookKey == bookKey &&
      other.relPath == relPath &&
      other.rect == rect &&
      other.px == px;

  @override
  int get hashCode => Object.hash(pane, page, bookKey, relPath, rect, px);

  @override
  String toString() =>
      'ImageElement(pane $pane, page $page, $relPath, $bookKey, rect $rect, px ${px.width.round()}x${px.height.round()})';
}

/// [ImageElement] → map。与 [decodeImageElement] 成对；纯函数，不落盘、不接 IO。
Map<String, Object?> encodeImageElement(ImageElement e) => e.toJson();

/// map → [ImageElement]。读不出来返回 null，**不抛**。
///
/// [page] / [bookKey] / [pane] 由调用方（容器）给，与 page_file.dart:83 的
/// decodePage、InkCodec 的 groupPage 同一条规矩：**容器是身份的权威**。
/// map 里自带的 pn/pg/bk 只作存在性/取值域检查；实际构造一律用参数 ——
/// 存档被搬到别的页、别的书时，跟着 map 走会把插图挂回老位置，
/// 那比丢一条更难看。
ImageElement? decodeImageElement(
  Object? raw, {
  required int page,
  required String bookKey,
  required int pane,
}) {
  if (raw is! Map) return null;
  final Object? ver = raw['v'];
  if (ver is! int || ver != kImageElementFormatVersion) return null;

  // 身份字段：类型/取值域不对 ⟹ 坏数据。值本身按参数走（见上）。
  final Object? rawPane = raw['pn'];
  if (rawPane != null && (rawPane is! int || rawPane < 1)) return null;
  final Object? rawPage = raw['pg'];
  if (rawPage != null && (rawPage is! int || rawPage < 0)) return null;
  final Object? rawBook = raw['bk'];
  if (rawBook != null && rawBook is! String) return null;

  final Object? rp = raw['rp'];
  if (rp is! String || rp.isEmpty || _hasControlChar(rp)) return null;

  final Rect? rect = _decodeRect(raw['r']);
  if (rect == null) return null;

  final Object? rawPx = raw['px'];
  if (rawPx is! List || rawPx.length < 2) return null;
  final double? pxW = _plain(rawPx[0]);
  final double? pxH = _plain(rawPx[1]);
  if (pxW == null || pxH == null) return null;

  // **文字锚点**（可选）：老存档没有这三个键 ⟹ 全 null ⟹ 不自愈。
  final Object? rawAh = raw['ah'];
  final Object? rawAb = raw['ab'];
  final Object? rawAc = raw['ac'];
  final String? anchorHref = rawAh is String && rawAh.isNotEmpty ? rawAh : null;
  final int? anchorBlockIndex = rawAb is int && rawAb >= 0 ? rawAb : null;
  final int? anchorCharOffset = rawAc is int && rawAc >= 0 ? rawAc : null;
  final Object? rawAl = raw['al'];
  final double? anchorLines =
      rawAl is num && rawAl.isFinite ? rawAl.toDouble() : null;

  try {
    // 构造器会再验一遍（宽高 > 0 / 有限 / 路径合法）；抛出来在这里当坏数据吃掉。
    return ImageElement(
      pane: pane,
      page: page,
      bookKey: bookKey,
      rect: rect,
      relPath: rp,
      px: Size(pxW, pxH),
      anchorHref: anchorHref,
      anchorBlockIndex: anchorBlockIndex,
      anchorCharOffset: anchorCharOffset,
      anchorLines: anchorLines,
    );
  } catch (_) {
    return null;
  }
}

/// 量化后的 rect → Rect。项数不足 / 类型不对 / 除以刻度后不有限 ⟹ null。
/// 宽高 > 0 留给构造器判（同一条规则只写一处判据）。
Rect? _decodeRect(Object? raw) {
  if (raw is! List || raw.length < 4) return null;
  final double? l = _unscale(raw[0]);
  final double? t = _unscale(raw[1]);
  final double? w = _unscale(raw[2]);
  final double? h = _unscale(raw[3]);
  if (l == null || t == null || w == null || h == null) return null;
  return Rect.fromLTWH(l, t, w, h);
}

/// ×100 的刻度值 → pt；非 num / 除完不有限 ⟹ null（= 坏数据）。
double? _unscale(Object? v) {
  if (v is! num) return null;
  final double d = v.toDouble() / kImageCoordScale;
  return d.isFinite ? d : null;
}

/// 不带刻度的数值（原像素）。非有限 / <=0 ⟹ null。
double? _plain(Object? v) {
  if (v is! num) return null;
  final double d = v.toDouble();
  return _isPositiveFinite(d) ? d : null;
}

int _q(double v) => (v * kImageCoordScale).round();

bool _isPositiveFinite(double v) => v > 0 && v.isFinite;

bool _hasControlChar(String s) {
  for (int i = 0; i < s.length; i++) {
    if (s.codeUnitAt(i) < 0x20) return true;
  }
  return false;
}
