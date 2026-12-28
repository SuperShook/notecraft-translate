// Notecraft · 统一的页面画布：把一页画到屏幕上
//
// 这是「PDF 和 EPUB 用同一套界面」最实在的一个文件 —— 两种格式的
// [PageContent] 都从这儿出去，所以纸张阴影、页边距、底色、缩放方式
// 天然一致，不存在「PDF 那边调了、EPUB 忘了调」的可能。
//
// 关键约定：**画布不负责交互**。滚动、缩放锚点、翻页都由 reader_page.dart
// 统一处理。这里只回答一个问题：给定一页和当前缩放，把它画成什么样。

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../demo/tokens.dart';
import 'book_model.dart';
import 'paper_tone.dart';

/// 画一页书。
///
/// [content] 为 null 表示这一页还没渲染好 —— 画占位，而不是空白。
/// 空白会让人以为「这页是空的」，占位骨架则明确表示「在加载」。
class BookPageCanvas extends StatelessWidget {
  const BookPageCanvas({
    super.key,
    required this.size,
    required this.content,
    required this.zoom,
    required this.pageIndex,
    this.pageNumber,
    this.paper,
    this.ink,
    this.border,
    this.rasterMatrix,
    this.highlights = const <ui.Rect>[],
  });

  /// 逻辑尺寸（point）。
  final PageSize size;

  /// 已渲染内容；null = 加载中。
  final PageContent? content;

  /// 显示倍率。1.0 = 每 point 一个逻辑像素。
  final double zoom;

  /// 0 基页码。
  final int pageIndex;

  /// 显示用的页码（1 基）。为空则不显示。
  final int? pageNumber;

  /// 纸张颜色。
  ///
  /// **必须由阅读器传进来，不能在这里读 `t.paper`。** 因为正文的颜色是在排版
  /// 时烘进绘制指令里的（见 ReaderController 的 BookStyle）：夜里用深色纸 + 浅色
  /// 字，白天用浅色纸 + 深色字。画布若固定用令牌里的 `paper`（那是「复习卡片
  /// 永远是白纸」那条规则的产物），夜里就会画出一张浅色纸，而纸上的字是浅色
  /// 的 —— 整页看不见，看起来像渲染失败。
  ///
  /// 为空时退回令牌的 `paper`（浅色主题下两者本来就一样）。
  final ui.Color? paper;

  /// 正文字色。占位骨架条由它派生 —— **不是**从纸色压暗。
  ///
  /// 为什么不能用纸色：深色主题是「深纸 + 浅字」，纸色压暗只会得到更深的灰，
  /// 加载那一帧整页就比正常页明显更暗，翻页时看着就是「闪一下变暗再恢复」
  /// （用户的原话）。骨架条该模仿的是**字**，所以取墨色再降透明度。
  final ui.Color? ink;

  /// 纸张描边色。为空时退回令牌。
  final ui.Color? border;

  /// 套在**位图页**上的颜色矩阵（4×5 行主序，直通 [ui.ColorFilter.matrix]）。
  ///
  /// 深色主题下 PDF 的整页反相就发生在这里，而不是在渲染 PDF 的那一步。区别
  /// 很实在：位图本身永远按浅色纸渲，切主题**一帧都不用重渲**，只是重新上一次
  /// 滤镜；把反相烘进位图则每次切主题都要把整本书重渲一遍，缓存也白建。
  ///
  /// 矢量页（EPUB）不用它：那一边的颜色是排版时按主题算好的，不需要再变换。
  final List<double>? rasterMatrix;

  /// 要高亮涂黄的矩形：**页内坐标，point，原点页面左上角**。
  ///
  /// 与 [PageSize] 同一坐标系，也就是排版层用的那一套 —— 不是屏幕像素，
  /// 所以缩放时不需要调用方换算，画布自己乘 [zoom]。
  final List<ui.Rect> highlights;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final w = size.width * zoom;
    final h = size.height * zoom;

    return SizedBox(
      width: w,
      height: h,
      child: DecoratedBox(
        // 纸张：阴影 + 细边。两种格式共用，所以看起来是同一本书。
        decoration: BoxDecoration(
          color: paper ?? t.paper,
          // **直角纸**（用户 2026-11-20：「让 epub 的页变成直角纸」）。
          // PDF 的页是位图、不可编辑，圆角对它是纯装饰；EPUB 的页可编辑
          // （墨迹、批注），圆角会把角上的墨啃掉一块。统一成直角，两种格式
          // 的纸才真的一样。
          border: Border.all(color: border ?? t.line, width: 1),
          // 阴影必须跟着主题：NShadow.sh2 是写死的**浅色**阴影（0x121C1917），
          // 压在深色舞台底上会在纸周围透出一圈浅色。翻页时纸在动，那一圈就
          // 扫过去 —— 用户报的「白色横条只是变得和主题色相像了，没有完全消失」
          // 就是它（底色改对了，但纸自己的阴影还是浅的）。
          //
          // 深色下改用纯黑、透明度更高的阴影：它只让纸「浮起来」，不会发光。
          boxShadow: paperIsDark(paper ?? t.paper)
              ? const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ]
              : NShadow.sh2,
        ),
        child: ClipRect(
          // 高亮叠在内容**之上**：RasterPage 与 VectorPage 两种情况都成立，
          // 不需要各自的 painter 知道高亮的存在。
          child: Stack(
            children: [
              // **文字从背景色里显现**（用户要的翻页观感）。
              //
              // 为什么用 Opacity 而不是重画一遍：内容已经是录好的 ui.Picture
              // （矢量页）或位图（PDF），淡入只是合成时乘一个 alpha，GPU 一次
              // 混合，**不重跑任何绘制指令**。所以它不会把翻页变慢。
              //
              // 时长 140ms：短到不打断翻页节奏，长到眼睛能看见「浮现」而不是
              // 「啪一下出现」。
              Positioned.fill(
                child: AnimatedOpacity(
                  // 内容为 null（还没渲染好）时保持透明；一旦有内容就淡到 1。
                  opacity: content == null ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  child: _content(t),
                ),
              ),
              if (highlights.isNotEmpty)
                Positioned.fill(
                  child: CustomPaint(
                    painter: _HighlightPainter(
                      rects: highlights,
                      zoom: zoom,
                      color: t.hl,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(NoteTokens t) {
    final c = content;
    // 占位页也要跟着主题：骨架条取的是令牌的 panel2，而宿主只注册了
    // NoteTokens.light，暗色下骨架条会是一条条**浅色**横条 —— 用户报的
    // 「暗色下翻页时每页文字区每一行都闪过白色」就是这个（重排版时
    // FutureBuilder 会先回到 loading 一帧）。
    if (c == null) {
      return _LoadingPage(t: t, size: size, zoom: zoom, paper: paper, ink: ink);
    }

    return switch (c) {
      // 位图页：整张画上去。用 Image 而不是 RawImage，是为了拿到
      // FilterQuality 的控制 —— 放大时位图会糊，medium 比 nearest 顺眼。
      RasterPage(:final image, :final pixelRatio) => _raster(image, pixelRatio),

      // 矢量页：按 point 坐标重放绘制指令，由 CustomPaint 承载。
      // 缩放靠 canvas.scale 完成，所以放多大都是锐利的。
      VectorPage(:final draw, :final repaint) => CustomPaint(
        size: Size(size.width * zoom, size.height * zoom),
        painter: _VectorPainter(draw: draw, zoom: zoom, repaint: repaint),
      ),
    };
  }

  Widget _raster(ui.Image image, double pixelRatio) {
    final img = RawImage(
      image: image,
      width: size.width * zoom,
      height: size.height * zoom,
      // 位图比当前缩放更清晰时，交给 GPU 缩小就行；不够清晰时也没别的
      // 办法 —— 重渲的时机由 BookSource 决定，不是画布的事。
      filterQuality: pixelRatio >= zoom
          ? FilterQuality.medium
          : FilterQuality.low,
      fit: BoxFit.fill,
    );
    final m = rasterMatrix;
    if (m == null) return img;
    return ColorFiltered(colorFilter: ColorFilter.matrix(m), child: img);
  }
}

/// 高亮层：把一组页内坐标的矩形涂成马克笔黄。
///
/// 用 [ui.BlendMode.multiply] 而不是纯 alpha：纯 alpha 是把颜色盖在字上，
/// 字会糊成一片白；multiply 是「墨水叠墨水」，底下的字照样看得见。
class _HighlightPainter extends CustomPainter {
  const _HighlightPainter({
    required this.rects,
    required this.zoom,
    required this.color,
  });

  final List<ui.Rect> rects;
  final double zoom;
  final ui.Color color;

  @override
  void paint(ui.Canvas canvas, Size size) {
    canvas.save();
    // 和 _VectorPainter 一样：绘制指令按 point 写，缩放只是画布变换。
    canvas.scale(zoom);
    final p = ui.Paint()
      ..color = color.withValues(alpha: 0.42)
      ..blendMode = ui.BlendMode.multiply;
    for (final r in rects) {
      canvas.drawRect(r, p);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HighlightPainter old) =>
      old.zoom != zoom || old.color != color || !listEquals(old.rects, rects);
}

class _VectorPainter extends CustomPainter {
  const _VectorPainter({required this.draw, required this.zoom, this.repaint})
    : super(repaint: repaint);

  final void Function(ui.Canvas canvas) draw;
  final double zoom;
  final Listenable? repaint;

  @override
  void paint(ui.Canvas canvas, Size size) {
    canvas.save();
    // 排版坐标是 point，画布要缩到当前 zoom。
    canvas.scale(zoom);
    draw(canvas);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VectorPainter old) => true;
}

/// 加载占位：几条灰条，像纸张正在被写上字。
///
/// 不用 CircularProgressIndicator：它在一个书页形状里显得很吵，
/// 而且旋转动画会和阅读的静态感冲突。静默的骨架更合适。
/// 还没拿到内容时显示的**空白纸**。
///
/// 用户原话：「每一次翻页都在闪，你直接把两页之间那个样式改成空页面不就行了」。
/// 之前的骨架条（一行行圆角矩形）在翻页的每一帧都会露一下，看起来就是闪。
/// 现在什么都不画 —— 纸自己已经有底色与描边，空纸看起来就是「这页还没印好」，
/// 比一条条假字安静得多。
class _LoadingPage extends StatelessWidget {
  const _LoadingPage({
    required this.t,
    required this.size,
    required this.zoom,
    this.paper,
    this.ink,
  });

  final NoteTokens t;
  final PageSize size;
  final double zoom;

  /// 与正文页同一套：宿主传进来的纸色 / 正文字色。null = 退回令牌。
  ///
  /// 骨架条模仿的是**字**，所以由 [ink] 派生；纸色只负责铺底。
  final ui.Color? paper;
  final ui.Color? ink;

  @override
  Widget build(BuildContext context) {
    final w = size.width * zoom;
    final h = size.height * zoom;
    // 空纸：只占位，不画任何东西（骨架条已按用户要求删除）。
    return SizedBox(width: w, height: h);

    // ignore: dead_code
    final pad = 42 * zoom;
    // 骨架条按页面比例排，让占位看起来就是「这一页将要有的样子」。
    //
    // 行数必须在**缩放后**的口径里算：行高 9*zoom、行距 14*zoom、上下留白
    // 各 42*zoom，全都被 zoom 乘过了。原先用未缩放的 (h-120)/26 求行数，
    // 倍率一大就撑破纸面（实测 fitWidth 2.5 时溢出 1010px，读者看到的是
    // 黄黑条纹而不是占位）。这里改用同一口径的行距 (9+14)*zoom 去除。
    final double innerW = (w - pad * 2) < 0 ? 0.0 : (w - pad * 2);
    final double availH = h - pad * 2;
    final double pitch = 23 * zoom;
    final int lines = pitch <= 0 ? 0 : (availH / pitch).floor().clamp(0, 40);

    return SizedBox(
      width: w,
      height: h,
      child: Padding(
        padding: EdgeInsets.fromLTRB(pad, pad, pad, pad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < lines; i++)
              Padding(
                padding: EdgeInsets.only(bottom: 14 * zoom),
                child: Container(
                  height: 9 * zoom,
                  width: i % 5 == 4 ? innerW * 0.55 : innerW,
                  decoration: BoxDecoration(
                    // 从**墨色**派生：深色主题下是浅灰条（像字），浅色主题下是
                    // 灰条（也像字）。用纸色压暗会得到「整页更暗」的观感 ——
                    // 翻页加载那一帧看着就是变暗再弹回亮。
                    color: (ink ?? t.ink).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 双页并排时的中间缝隙宽度。
///
/// 抽成常量是因为它同时被三处用到：布局算宽度、点击翻页判定中线、缩略图。
/// 各自写一个字面量迟早会不一致。
const double kPageGutter = 18;

/// 计算在当前视口里，一页应该显示多大。
///
/// [fitMode] 决定「适应宽度」还是「适应整页」。两种模式对 PDF 和 EPUB
/// 含义相同 —— 这是抽象层带来的直接好处：EPUB 的纸张尺寸是虚拟的，
/// 但一旦有了 PageSize，它和 PDF 的 A4 就没区别了。
class ViewFit {
  const ViewFit._();

  /// 适应宽度：占满可用宽度，高度溢出就滚动。
  static double widthFit({
    required double availWidth,
    required PageSize page,
    double padding = 0,
  }) {
    final w = availWidth - padding * 2;
    if (w <= 0 || page.width <= 0) return 1;
    return w / page.width;
  }

  /// 适应整页：整页都在视口里。
  static double pageFit({
    required double availWidth,
    required double availHeight,
    required PageSize page,
    double padding = 0,
  }) {
    final w = availWidth - padding * 2;
    final h = availHeight - padding * 2;
    if (w <= 0 || h <= 0 || page.width <= 0 || page.height <= 0) return 1;
    return math.min(w / page.width, h / page.height);
  }
}
