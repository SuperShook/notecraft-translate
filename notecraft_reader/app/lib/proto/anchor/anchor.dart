// Notecraft · 锚定层：位置只存锚，几何一律现算
//
// 契约见 design/DECISIONS-anchor-v1.md（§B §C §D）。四条硬规矩：
//
//   1. 锚里不许有屏幕坐标、派生矩形、页码。落盘的只有「指向书里某个东西的指针」。
//   2. 矩形每次现算，所以换排版不会「变形」——要么跟着内容走，要么钉死在页边。
//   3. 多个 run 的矩形绝不并成一个大矩形（并框会把没选中的正文涂上色）。
//   4. 解析结果是三态（exact / approximate / missing），画家自己不做「大概对不对」的判断。
//
// 本文件不 import ink / excerpt：那两条链在动，锚定层的输入只有 LocatableBook。

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../engines/book_locator.dart';

/// 一段连续的文字区间（[end] 不含）。
///
/// 与 ExcerptRun（§E2）同形：摘录、文字装饰、按字格分解的自由笔迹都复用它。
/// 文本永远从书里取，不落盘。
@immutable
class TextRange {
  const TextRange({required this.start, required this.end});

  final BookLocator start;
  final BookLocator end;

  @override
  bool operator ==(Object other) =>
      other is TextRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'TextRange($start→$end)';
}

/// 解析三态。画家只认这个结果。
enum AnchorState { exact, approximate, missing }

/// 旋转角归一化到 0 / 90 / 180 / 270。
int normalizeRotation(int rotation) {
  final int r = rotation % 360;
  return r < 0 ? r + 360 : r;
}

/// 内容空间 → 屏幕空间（都在「未缩放的页点」里，单位 point、原点在显示页左上角）。
///
/// 旋转矩阵的推导（/Rotate 的语义是**顺时针**转，见 PDF 32000-1 §7.7.3.3）：
/// 设未旋转页的尺寸是 W×H，页面内一点 (x, y)：
///
///   * 0°   —— 恒等：(x, y)。
///   * 90°  —— 页面顺时针转 90°。内容左上角 (0,0) 转到显示页的右上角，
///             内容右下角 (W,H) 转到显示页的左上角 (0,0)。解这个映射得到
///             显示页上的点 = (H - y, x)；显示页尺寸变成 H×W。
///   * 180° —— 两轴都翻：(W - x, H - y)，尺寸还是 W×H。
///   * 270° —— 逆着转 90°：(y, W - x)，显示页尺寸 H×W。
///
/// 注意 90° 与 270° 会**换轴**：输入按 W×H 量，输出按 H×W 量。
/// 「转屏后笔记跟着转」就是这个矩阵的自然结果，不需要任何特判。
ui.Offset contentToDisplay(ui.Offset p, double pageW, double pageH, int rotation) {
  switch (normalizeRotation(rotation)) {
    case 90:
      return ui.Offset(pageH - p.dy, p.dx);
    case 180:
      return ui.Offset(pageW - p.dx, pageH - p.dy);
    case 270:
      return ui.Offset(p.dy, pageW - p.dx);
    default:
      return p;
  }
}

/// [contentToDisplay] 的逆变换：屏幕空间 → 内容空间。
///
/// 读取锚时若当前 rotation 与落笔时的不同，先回到内容空间，再正变换到当前屏幕。
/// 两个方向都是纯旋转（无缩放、无平移），往返恒等 —— 这是「旋转不变性」的根据。
ui.Offset displayToContent(ui.Offset p, double pageW, double pageH, int rotation) {
  switch (normalizeRotation(rotation)) {
    case 90:
      return ui.Offset(p.dy, pageH - p.dx);
    case 180:
      return ui.Offset(pageW - p.dx, pageH - p.dy);
    case 270:
      return ui.Offset(pageW - p.dy, p.dx);
    default:
      return p;
  }
}

/// 页框默认逻辑尺寸（point）。与 [PageSize.ebook] 指的是同一块纸 ——
/// 这里只能写成字面量，因为常量表达式取不了另一个常量的属性。
const ui.Size kDefaultPageFrame = ui.Size(420, 630);

/// 解析锚需要的一切：书、页框、以及「这一页现在怎么显示」。
@immutable
class AnchorContext {
  const AnchorContext({
    required this.book,
    this.pageFrame = kDefaultPageFrame,
    this.rotation = 0,
  });

  /// 问矩形的对象。锚不自己存几何，只有它能回答「这里现在在哪」。
  final LocatableBook book;

  /// 页框逻辑尺寸（point）。默认 [kDefaultPageFrame] = 420×630（§D1）。
  ///
  /// 为什么是这个常量而不是直接写 PageSize.ebook.width：Dart 的常量表达式不允许
  /// 取另一个常量的属性，所以这里只能是一个展开的字面量 —— 它必须与
  /// PageSize.ebook 一致，改那一个就要改这一个。
  final ui.Size pageFrame;

  /// 页面当前的显示旋转，0 / 90 / 180 / 270。
  final int rotation;
}

/// 一条笔记的位置。它不是坐标，是「指向书里某个东西的指针」。
///
/// 解析不出来返回空 —— 空就是「这段现在画不出来」，不是错误。
sealed class Anchor {
  const Anchor();

  /// 锚属于哪本书。跨文档的 PairAnchor 不成立。
  String get docId;

  /// 解析成页内矩形，按页分组（key = 0 基页号）。解析不出来返回空。
  Future<Map<int, List<ui.Rect>>> resolve(AnchorContext ctx);

  /// 三态判定。画家只认这个结果，自己不判断「大概对不对」。
  Future<AnchorState> verify(AnchorContext ctx);

  /// 解析后与页框求交：§G2 的可断言口径（矩形到底有没有落进页框/文字区）。
  Future<Map<int, List<ui.Rect>>> resolveClippedToFrame(AnchorContext ctx) async {
    final ui.Rect frame = ui.Offset.zero & ctx.pageFrame;
    final Map<int, List<ui.Rect>> raw = await resolve(ctx);
    final Map<int, List<ui.Rect>> out = <int, List<ui.Rect>>{};
    for (final MapEntry<int, List<ui.Rect>> e in raw.entries) {
      final List<ui.Rect> inside = <ui.Rect>[
        for (final ui.Rect r in e.value)
          if (r.overlaps(frame)) r.intersect(frame),
      ];
      if (inside.isNotEmpty) out[e.key] = inside;
    }
    return out;
  }
}


/// ① 页锚（PDF 专用，§C1）。
///
/// PDF 版面是死的，唯一会变的是**呈现**：缩放、/Rotate、纸张尺寸。三件事都是同一个
/// 仿射变换，不存在「锚失效」—— 所以它没有 approximate，只有 exact 与 missing。
///
/// [u] / [v] 归一化到**未旋转的页坐标系**（0..1，允许越界：用户可以写到纸外）。
/// [rotation] 存的是**落笔时**的页码旋转；读取时若当前 rotation 不同，先反变换回内容空间。
@immutable
class PageAnchor extends Anchor {
  const PageAnchor({
    required this.docId,
    required this.page,
    required this.u,
    required this.v,
    required this.pageW,
    required this.pageH,
    this.rotation = 0,
  });

  @override
  final String docId;

  /// 0 基页号。
  final int page;

  /// 页内归一化坐标，相对**未旋转**的页。
  final double u;
  final double v;

  /// 落笔时的页面尺寸（point）。尺寸变了只缩放不重排。
  final double pageW;
  final double pageH;

  /// 落笔时的 /Rotate。
  final int rotation;

  /// 内容空间（未旋转、未缩放）里的点，单位 point。
  ui.Offset contentPointIn() => ui.Offset(u * pageW, v * pageH);

  /// 显示出来的（旋转后的）页尺寸。90° / 270° 会换轴 —— 见 [contentToDisplay]。
  ui.Size displaySizeIn({int? rotationOverride}) {
    final int r = normalizeRotation(rotationOverride ?? rotation);
    return (r == 90 || r == 270)
        ? ui.Size(pageH, pageW)
        : ui.Size(pageW, pageH);
  }

  /// 页内点，按 [frame]（调用方传进来的页框）归一化。渲染层直接用这个。
  ///
  /// 三段，缺一不可：
  ///   ① 内容空间 → 屏幕空间（按 [rotationOverride]，缺省落笔时记的 [rotation]）；
  ///   ② 用**显示页**的宽高各自归一化 —— 90°/270° 的显示页是 H×W，
  ///      用回 W×H 会把点算到纸外，这是转屏对齐最容易踩的坑；
  ///   ③ 乘页框尺寸。
  /// ①② 把小页尺寸彻底吃掉，所以纸张尺寸变了只缩放、不重排（§B1）。
  ui.Offset pointIn(ui.Size frame, {int? rotationOverride}) {
    final int r = normalizeRotation(rotationOverride ?? rotation);
    final ui.Offset rotated = contentToDisplay(contentPointIn(), pageW, pageH, r);
    final ui.Size shown = displaySizeIn(rotationOverride: r);
    final double fx = shown.width == 0 ? 0 : rotated.dx / shown.width;
    final double fy = shown.height == 0 ? 0 : rotated.dy / shown.height;
    return ui.Offset(fx * frame.width, fy * frame.height);
  }

  /// [pointIn] 的反函数：页框内一点 → 归一化 (u, v)（相对未旋转的页）。
  /// 专门给测试与命中测试用。
  ui.Offset normalizedOf(
    ui.Offset framePoint,
    ui.Size frame, {
    int? rotationOverride,
  }) {
    final int r = normalizeRotation(rotationOverride ?? rotation);
    final ui.Size shown = displaySizeIn(rotationOverride: r);
    final ui.Offset rotated = ui.Offset(
      shown.width == 0 ? 0 : framePoint.dx / frame.width * shown.width,
      shown.height == 0 ? 0 : framePoint.dy / frame.height * shown.height,
    );
    final ui.Offset content = displayToContent(rotated, pageW, pageH, r);
    return ui.Offset(content.dx / pageW, content.dy / pageH);
  }

  @override
  Future<Map<int, List<ui.Rect>>> resolve(AnchorContext ctx) async {
    if (ctx.book.locatorAtPage(page) == null) return const <int, List<ui.Rect>>{};
    final ui.Offset p = pointIn(ctx.pageFrame, rotationOverride: ctx.rotation);
    return <int, List<ui.Rect>>{
      page: <ui.Rect>[ui.Rect.fromLTWH(p.dx, p.dy, 0, 0)],
    };
  }

  /// 页号在书里存在 → exact；不存在 → missing。**永远不返回 approximate**。
  @override
  Future<AnchorState> verify(AnchorContext ctx) async {
    if (ctx.book.locatorAtPage(page) == null) return AnchorState.missing;
    final Map<int, List<ui.Rect>> rects = await resolve(ctx);
    return rects.isEmpty ? AnchorState.missing : AnchorState.exact;
  }

  @override
  String toString() =>
      'PageAnchor($docId p$page u=${u.toStringAsFixed(3)} v=${v.toStringAsFixed(3)} '
      'rot=$rotation)';
}


/// ② 文字区间锚（EPUB 文本区：摘录、文字装饰、正文自由笔迹，§C2）。
///
/// 多段不连续选区（Ctrl 多选，甚至跨页）在这里表达。定位下沉到 run 级：
/// 3 段里丢 1 段，照画那 2 段，整体状态是 approximate（§E3-2）。
@immutable
class TextRangeAnchor extends Anchor {
  const TextRangeAnchor({
    required this.docId,
    required this.runs,
    required this.fingerprint,
  });

  @override
  final String docId;

  /// 多段。每段独立问书要矩形 —— 绝不把多段并成一个大矩形（§E3-1）。
  final List<TextRange> runs;

  /// [runs] 的拼接文本（第 1 步比对用；真值永远在书里）。
  final String fingerprint;

  /// 指纹里分隔相邻 run 的字符。
  ///
  /// 为什么有分隔符：落盘的是一个 String，而「每段各占几个字」是**独立信息**。
  /// 按段数均分推不出来 —— 三段 10/9/10 个字总长 29，均分会把边界算错，于是每段
  /// 都比对失败，整条锚从 exact 掉成 approximate。带分隔符时边界随指纹一起落盘。
  ///
  /// 兼容 §C2 的字面写法（`runs 的拼接文本`，没有分隔符）：那种指纹走
  /// [runTextsOf] 的顺序贪心切分，全中时同样得到 exact。
  static const String separator = '\u0000';

  /// 用多段文本拼出指纹。构造锚时用这个，别手写拼接。
  static String fingerprintOf(Iterable<String> runTexts) =>
      runTexts.join(separator);

  /// 把 [fingerprint] 切回每段应有的文本；切不出来时返回空（= 无法判定）。
  ///
  /// [actuals] 是每段当前从书里取到的文本，只在没有分隔符的顺序贪心路径里用到。
  List<String> runTextsOf(List<String> actuals) {
    if (fingerprint.isEmpty) return const <String>[];
    if (fingerprint.contains(separator)) {
      final List<String> parts = fingerprint.split(separator);
      return parts.length == runs.length ? parts : const <String>[];
    }
    // 无分隔符：按 run 顺序在指纹上滑动切分。切完必须**正好**用完整个指纹，
    // 于是「每段都命中」等价于「所有段的文本拼起来 == 指纹」，正是 §C2 的语义。
    // 代价：这种形态判不出「部分丢失」（长度对不上就直接 missing），
    // 要三态就得用 [fingerprintOf] 落带分隔符的指纹。
    if (actuals.length != runs.length) return const <String>[];
    final List<String> out = <String>[];
    int cursor = 0;
    for (final String text in actuals) {
      if (cursor + text.length > fingerprint.length) return const <String>[];
      out.add(fingerprint.substring(cursor, cursor + text.length));
      cursor += text.length;
    }
    return cursor == fingerprint.length ? out : const <String>[];
  }

  /// 带分隔符形态下的每段文本（兼容旧调用点）。
  List<String> get runTexts => runTextsOf(const <String>[]);
  /// 每段现在的文本（空串 = 这一段丢了）。第 1 步自愈就靠它。
  Future<List<String>> textsOf(AnchorContext ctx) async {
    final List<String> out = <String>[];
    for (final TextRange run in runs) {
      final BookSelection? sel =
          await ctx.book.selectionBetween(run.start, run.end);
      out.add(sel?.text ?? '');
    }
    return out;
  }

  @override
  Future<Map<int, List<ui.Rect>>> resolve(AnchorContext ctx) async {
    final Map<int, List<ui.Rect>> out = <int, List<ui.Rect>>{};
    for (final TextRange run in runs) {
      final BookSelection? sel =
          await ctx.book.selectionBetween(run.start, run.end);
      if (sel == null) continue;
      for (final SelectionQuad quad in sel.quads) {
        (out[quad.page] ??= <ui.Rect>[]).add(quad.rect);
      }
    }
    return out;
  }

  /// 逐 run 取文本与指纹片段比对：全中 exact、部分中 approximate、全丢 missing（§B2）。
  /// 第 2 步（±N 模糊搜）先不做 —— 接口已经能表达它的结果。
  @override
  Future<AnchorState> verify(AnchorContext ctx) async {
    if (runs.isEmpty) return AnchorState.missing;
    final List<String> texts = await textsOf(ctx);
    final List<String> expect = runTextsOf(texts);
    if (expect.length != runs.length) return AnchorState.missing;
    int hit = 0;
    for (int i = 0; i < runs.length; i++) {
      if (texts[i].isNotEmpty && texts[i] == expect[i]) hit++;
    }
    if (hit == 0) return AnchorState.missing;
    return hit == runs.length ? AnchorState.exact : AnchorState.approximate;
  }

  @override
  String toString() =>
      'TextRangeAnchor($docId ${runs.length}段 ${fingerprint.length}字)';
}


/// ③ 页边锚（EPUB 边注：页框外书写，§C3 / §D2）。
///
/// [dx] 从页框边缘**往外**算（point，不是像素）：side='left' → x = -dx；
/// side='right' → x = pageFrame.width + dx。因此它的 x 在任何排版、任何书、
/// 任何格式下都指向页框外 —— **边注在几何上不可能落进文字区**，不需要
/// 「限制用户不许越界」，结构本身排除了。
///
/// [dy] 相对 [locator] 所在行：重排后有几 pt 漂移，但漂在空白里，观感无差别。
@immutable
class MarginAnchor extends Anchor {
  const MarginAnchor({
    required this.docId,
    required this.locator,
    required this.anchorText,
    required this.side,
    required this.dx,
    required this.dy,
  });

  @override
  final String docId;

  /// 必须含 [BookLocator.charOffset]，不能只到块（§C3 v1.1 修正）。
  final BookLocator locator;

  /// 指纹：这一行原来是什么字。用来判断锚有没有漂到别的段落上。
  final String anchorText;

  /// 'left' 或 'right'。缺省按 left。
  final String side;

  /// 页框外距离（point）。
  final double dx;
  final double dy;

  bool get isLeft => side != 'right';

  /// 页边锚矩形的厚度（point）。宽 = 厚度、高 = 1，y 是基线。
  static const double thickness = 2;

  /// 锚点的 x：钉在页框边缘外 [dx] 处，与排版无关。纯函数，渲染层直接用。
  static double xAt(ui.Size frame, {required bool left, required double dx}) =>
      left ? -dx : frame.width + dx;

  /// 边注矩形：贴着页框外沿，y = [lineTop] + [dy]。
  static ui.Rect rectAt(
    ui.Size frame, {
    required bool left,
    required double dx,
    required double dy,
    double thickness = MarginAnchor.thickness,
  }) {
    final double x = xAt(frame, left: left, dx: dx);
    return ui.Rect.fromLTWH(left ? x - thickness : x, dy, thickness, 1);
  }

  /// 用页框与所在行算矩形。
  ui.Rect resolveRectIn(ui.Size frame, {required double lineTop}) =>
      rectAt(frame, left: isLeft, dx: dx, dy: lineTop + dy);

  @override
  Future<Map<int, List<ui.Rect>>> resolve(AnchorContext ctx) async {
    final BookSelection? line = await _line(ctx);
    if (line == null || line.quads.isEmpty) return const <int, List<ui.Rect>>{};
    final SelectionQuad q = line.quads.first;
    return <int, List<ui.Rect>>{
      q.page: <ui.Rect>[resolveRectIn(ctx.pageFrame, lineTop: q.rect.top)],
    };
  }

  /// 状态只看**那一段文本**在不在：
  /// 文本对得上 → exact；段落还在但字对不上 / 行框取不到 → approximate
  /// （§D2：漂在空白里，位置依然合法）；段落都没了 → missing。
  @override
  Future<AnchorState> verify(AnchorContext ctx) async {
    final BookSelection? line = await _line(ctx);
    if (line == null || line.quads.isEmpty) {
      final int page = await ctx.book.pageOf(locator);
      return ctx.book.locatorAtPage(page) == null
          ? AnchorState.missing
          : AnchorState.approximate;
    }
    return line.text == anchorText ? AnchorState.exact : AnchorState.approximate;
  }

  Future<BookSelection?> _line(AnchorContext ctx) async {
    if (anchorText.isEmpty) return null;
    final BookLocator end = locator.copyWith(
      charOffset: locator.charOffset + anchorText.length,
    );
    return ctx.book.selectionBetween(locator, end);
  }

  @override
  String toString() => 'MarginAnchor($docId $locator $side'
      ' dx=${dx.toStringAsFixed(1)} dy=${dy.toStringAsFixed(1)})';
}


/// ④ 成对锚（框选 / 直线 / 椭圆，§C4）。
///
/// 两个对角点，**允许异类**（一内一外、页内与页外），所以「跨区框选」不需要任何
/// 特例代码。矩形每次由 a / b 现算：正文内的框跟内容走（会伸缩，语义正确），
/// 页框外的框由 §D2 保证 x 钉死在页边、不伸缩 —— 所以重排后不会变形，只是跟着走。
@immutable
class PairAnchor extends Anchor {
  const PairAnchor({required this.a, required this.b});

  final Anchor a;
  final Anchor b;

  @override
  String get docId => a.docId;

  /// 两个对角点的外接矩形，按页分组。任一子锚 missing → 整体 missing。
  @override
  Future<Map<int, List<ui.Rect>>> resolve(AnchorContext ctx) async {
    final List<Map<int, List<ui.Rect>>> both =
        await Future.wait(<Future<Map<int, List<ui.Rect>>>>[
      a.resolve(ctx),
      b.resolve(ctx),
    ]);
    final Map<int, List<ui.Rect>> pa = both[0];
    final Map<int, List<ui.Rect>> pb = both[1];
    if (pa.isEmpty || pb.isEmpty) return const <int, List<ui.Rect>>{};

    final Map<int, List<ui.Rect>> all = <int, List<ui.Rect>>{};
    for (final MapEntry<int, List<ui.Rect>> e in pa.entries) {
      all[e.key] = List<ui.Rect>.of(e.value);
    }
    for (final MapEntry<int, List<ui.Rect>> e in pb.entries) {
      (all[e.key] ??= <ui.Rect>[]).addAll(e.value);
    }
    final Map<int, List<ui.Rect>> boxed = <int, List<ui.Rect>>{};
    for (final MapEntry<int, List<ui.Rect>> e in all.entries) {
      ui.Rect box = e.value.first;
      for (final ui.Rect r in e.value.skip(1)) {
        box = box.expandToInclude(r);
      }
      boxed[e.key] = <ui.Rect>[box];
    }
    return boxed;
  }

  @override
  Future<AnchorState> verify(AnchorContext ctx) async {
    final List<AnchorState> states = await Future.wait(<Future<AnchorState>>[
      a.verify(ctx),
      b.verify(ctx),
    ]);
    if (states.contains(AnchorState.missing)) return AnchorState.missing;
    return states.every((AnchorState s) => s == AnchorState.exact)
        ? AnchorState.exact
        : AnchorState.approximate;
  }

  @override
  String toString() => 'PairAnchor($a, $b)';
}