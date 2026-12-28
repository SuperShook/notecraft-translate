// ocr/translate/translated_page_view.dart
// 译文页渲染（阅读视图的绘制层；不依赖 Notecraft，也不引 webview）。
//
// 输入 = 一页的 PageRenderPlan（坐标 pt、原点左上、y 向下）+ 可选原页位图。
// 绘制顺序：底色 → 原页位图（可选）→ 涂白矩形（采样背景色）→ 每行译文
// （TextPlacement：x / baselineY / fontSize / textRgb）。
//
// 深色：invert=true 时整页反相一次（底图走 ColorFilter.matrix，白框/文字色
// 255-c）—— 与 Notecraft BookPageCanvas 的 rasterMatrix 对 PDF 的处理同口径。
library;

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'page_render_plan.dart';
import 'translated_layout.dart' show TextWidthMeasurer;

/// 阅读态译文与测量共用的 TextStyle：painter 和 measurer 必须走这一份，
/// 否则字号、字重、回退字体的度量对不上（VF 字体尤其注意 wght 一致）。
TextStyle translatedTextStyle({
  required double fontSize,
  Color? color,
  String? fontFamily,
  List<String>? fontFamilyFallback,
  FontWeight fontWeight = FontWeight.w400,
}) {
  return TextStyle(
    // inherit:false 防止 Text 控件合并 DefaultTextStyle（与 TextPainter 测量不一致）。
    inherit: false,
    fontSize: fontSize,
    color: color,
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontWeight: fontWeight,
  );
}

/// 用与 painter 完全相同的 TextStyle/TextPainter 调用方式测量单行宽度（pt）。
/// layout 不限宽、maxLines=1、不设 height、textScaler 固定 noScaling。
TextWidthMeasurer textPainterMeasurer({
  String? fontFamily,
  List<String>? fontFamilyFallback,
  FontWeight fontWeight = FontWeight.w400,
}) {
  return (String text, double fontSize) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: translatedTextStyle(
          fontSize: fontSize,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
          fontWeight: fontWeight,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      textScaler: TextScaler.noScaling,
    )..layout();
    return painter.width;
  };
}

/// 整页反相矩阵（RGB 各 255 - c，alpha 不变；行主序 4×5）。
const List<double> kInvertColorMatrix = <double>[
  -1, 0, 0, 0, 255, //
  0, -1, 0, 0, 255, //
  0, 0, -1, 0, 255, //
  0, 0, 0, 1, 0, //
];

int _invertRgb(int rgb) {
  final r = 255 - ((rgb >> 16) & 0xFF);
  final g = 255 - ((rgb >> 8) & 0xFF);
  final b = 255 - (rgb & 0xFF);
  return (r << 16) | (g << 8) | b;
}

Color _rgb(int rgb) =>
    Color.fromARGB(255, (rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);

Color _invertColor(Color c) => Color.fromARGB(
  (c.a * 255).round(),
  255 - (c.r * 255).round(),
  255 - (c.g * 255).round(),
  255 - (c.b * 255).round(),
);

/// 把一页的渲染计划画到画布上（画布坐标系 = 页面逻辑坐标 pt，由 size 缩放）。
class TranslatedPagePainter extends CustomPainter {
  TranslatedPagePainter({
    required this.pageSize,
    required this.plan,
    this.baseImage,
    this.invert = false,
    this.background = const Color(0xFFFFFFFF),
    this.ink,
    this.fontFamily,
    this.fontFamilyFallback,
    this.fontWeight = FontWeight.w400,
    this.highlightRect,
    this.highlightColor,
    this.paintText = true,
  });

  /// 页面逻辑尺寸（pt）。
  final Size pageSize;
  final PageRenderPlan plan;

  /// 原页位图（PDF 由 pdfium/pdfrx 渲染；可为 null，只画底色 + 覆盖层）。
  final ui.Image? baseImage;

  /// 整页反相（深色主题）。
  final bool invert;

  /// 无底图时的底色；叠在 pdfrx 等外面的页面上时传 Colors.transparent，
  /// 就只画涂白块和译文（底图由宿主渲染）。
  final Color background;

  /// 非空：所有译文统一用它（例如阅读器墨色），忽略采样文字色。
  final Color? ink;

  /// 译文正文字体族（例如阅读器的正文字体）。
  final String? fontFamily;

  /// 字体回退链（与阅读器 NFonts.readingFallback 等一致）。
  final List<String>? fontFamilyFallback;

  /// 字重；VF 字体必须和 measurer 一致。
  final FontWeight fontWeight;

  /// 要高亮的块框（页面坐标 pt，原点左上、y 向下）；null 不画。
  final Rect? highlightRect;

  /// 高亮色；null 用默认蓝。
  final Color? highlightColor;

  /// false = 不画文字（宿主用可选中的 Text 控件覆盖层画）。
  final bool paintText;

  @override
  void paint(Canvas canvas, Size size) {
    if (pageSize.width <= 0 || pageSize.height <= 0) return;
    if (size.width <= 0 || size.height <= 0) return;
    canvas.save();
    canvas.scale(size.width / pageSize.width, size.height / pageSize.height);
    final pageRect = Offset.zero & pageSize;

    // 1) 底色
    canvas.drawRect(
      pageRect,
      Paint()..color = invert ? _invertColor(background) : background,
    );

    // 2) 原页位图
    final img = baseImage;
    if (img != null) {
      final p = Paint()
        ..filterQuality = FilterQuality.medium
        ..isAntiAlias = true;
      if (invert) {
        p.colorFilter = const ColorFilter.matrix(kInvertColorMatrix);
      }
      canvas.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        pageRect,
        p,
      );
    }

    // 3) 涂白（采样背景色；没采样就白；扫描页 4×4 局部背景补丁）
    final fill = Paint()..style = PaintingStyle.fill;
    // 网格小矩形用不抗锯齿的 fill，避免相邻格之间出现半透明缝。
    final gridFill = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;
    for (final w in plan.whiteouts) {
      final b = w.bboxPt;
      if (b.length != 4) continue;
      final grid = w.gridRgb;
      if (grid != null &&
          grid.length == kBackgroundGridCols * kBackgroundGridRows) {
        final bw = (b[2] - b[0]) / kBackgroundGridCols;
        final bh = (b[3] - b[1]) / kBackgroundGridRows;
        for (var r = 0; r < kBackgroundGridRows; r++) {
          for (var c = 0; c < kBackgroundGridCols; c++) {
            final rgb = grid[r * kBackgroundGridCols + c];
            gridFill.color = _rgb(invert ? _invertRgb(rgb) : rgb);
            canvas.drawRect(
              Rect.fromLTRB(
                b[0] + c * bw,
                b[1] + r * bh,
                b[0] + (c + 1) * bw,
                b[1] + (r + 1) * bh,
              ),
              gridFill,
            );
          }
        }
        continue;
      }
      final rgb = w.fillRgb ?? 0xFFFFFF;
      fill.color = _rgb(invert ? _invertRgb(rgb) : rgb);
      canvas.drawRect(Rect.fromLTRB(b[0], b[1], b[2], b[3]), fill);
    }

    // 4) 译文：每行一个 TextPainter，按基线对齐（x / baselineY）
    for (final t in (paintText ? plan.texts : const <TextPlacement>[])) {
      final rgb = t.textRgb ?? 0x000000;
      final col = ink ?? _rgb(invert ? _invertRgb(rgb) : rgb);
      final painter = TextPainter(
        text: TextSpan(
          text: t.text,
          style: translatedTextStyle(
            fontSize: t.fontSize,
            color: col,
            fontFamily: fontFamily,
            fontFamilyFallback: fontFamilyFallback,
            fontWeight: fontWeight,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        textScaler: TextScaler.noScaling,
      )..layout();
      final baseline = painter.computeDistanceToActualBaseline(
        TextBaseline.alphabetic,
      );
      painter.paint(canvas, Offset(t.x, t.baselineY - baseline));
    }
    final hr = highlightRect;
    if (hr != null) {
      final c = highlightColor ?? const Color(0xFF1E88E5);
      canvas.drawRect(hr, Paint()..color = c.withValues(alpha: 0.14));
      canvas.drawRect(
        hr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = c.withValues(alpha: 0.85),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant TranslatedPagePainter old) =>
      old.plan != plan ||
      old.pageSize != pageSize ||
      old.baseImage != baseImage ||
      old.invert != invert ||
      old.background != background ||
      old.ink != ink ||
      old.fontFamily != fontFamily ||
      old.fontFamilyFallback != fontFamilyFallback ||
      old.fontWeight != fontWeight ||
      old.highlightRect != highlightRect ||
      old.highlightColor != highlightColor ||
      old.paintText != paintText;
}

/// 译文页控件：按页面逻辑尺寸摆一个 [TranslatedPagePainter]。
class TranslatedPageView extends StatelessWidget {
  const TranslatedPageView({
    super.key,
    required this.pageSize,
    required this.plan,
    this.baseImage,
    this.invert = false,
    this.background = const Color(0xFFFFFFFF),
    this.ink,
    this.fontFamily,
    this.fontFamilyFallback,
    this.fontWeight = FontWeight.w400,
    this.highlightRect,
    this.highlightColor,
  });

  final Size pageSize;
  final PageRenderPlan plan;
  final ui.Image? baseImage;
  final bool invert;
  final Color background;
  final Color? ink;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;
  final FontWeight fontWeight;
  final Rect? highlightRect;
  final Color? highlightColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: pageSize,
      painter: TranslatedPagePainter(
        pageSize: pageSize,
        plan: plan,
        baseImage: baseImage,
        invert: invert,
        background: background,
        ink: ink,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontWeight: fontWeight,
        highlightRect: highlightRect,
        highlightColor: highlightColor,
      ),
    );
  }
}
