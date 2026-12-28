import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

import '../ink/ink_capture.dart';
import '../ink/ink_contract.dart';

/// 视觉层：把「点 -> 轮廓」的结果画到画布上。
///
/// 这一层只有三条规矩，全部来自实测：
///
/// 1. **已完成笔迹缓存成 [ui.Picture]。** 满页 150 笔每帧全量重算轮廓 9.60ms（60Hz 一帧只有
///    16.7ms），而只算草稿那一笔 0.26ms —�� 差 37 倍。缓存之后每帧只重画草稿。
///
/// 2. **半透明笔迹必须离屏合成。** 轮廓多边形 + 两端圆帽会互相叠，直接画会叠出深浅不一的
///    接缝（SpeedyNote 的注释：`polygon body + cap ellipses overlap, causing alpha compounding`）。
///    用 [Canvas.saveLayer] 把一笔圈起来，叠的是同一层 alpha，不会越叠越黑。
///
/// 3. **轮廓绝不落盘、也不长期持有。** 它只是 [Brush.outline] 的纯函数结果。
///    缓存它是为了帧率，不是为了数据 —— 所以缓存键里必须带笔刷参数版本。
class InkPainter extends CustomPainter {
  InkPainter({
    required this.page,
    required this.draft,
    required this.revision,
    required this.frame,
    required this.inkColor,
    required this.highlightColor,
    this.extras = const <ExtraStroke>[],
  });

  /// 按字格分解的自由笔迹，**已经算好坐标**（那一层是异步的，画家是同步的）。
  ///
  /// 谁来算：外壳。它在排版变化时把每个 [FreehandInk] 投影成点位，放在这里。
  /// 画家不认识字格，也不认识书 —— 它只认「一串画在页框里的点」，与静态笔迹同一待遇。
  final List<ExtraStroke> extras;

  final InkPage page;
  final InkDraft? draft;

  /// 笔迹集合的版本号。任何增删都必须加一，否则缓存的 Picture 不会失效。
  final int revision;

  final InkPageFrame frame;
  final Color inkColor;
  final Color highlightColor;

  /// 已提交笔迹的离屏缓存。每次 rebuild 都新建 painter，所以存在静态表里跨帧复用。
  static final Map<String, _CachedLayer> _cache = <String, _CachedLayer>{};

  static void evict(String pageId) => _cache.remove(pageId);

  @override
  void paint(Canvas canvas, Size size) {
    final double sx = size.width / frame.width;
    final double sy = size.height / frame.height;
    canvas.save();
    canvas.scale(sx, sy);

    final _CachedLayer? layer = _layerFor(size);
    if (layer != null) canvas.drawPicture(layer.picture);

    final InkDraft? d = draft;
    if (d != null && !d.isEmpty) {
      _paintStroke(canvas, d.brush, d.points, live: true);
    }
    canvas.restore();
  }

  _CachedLayer? _layerFor(Size size) {
    final String key = page.pageId;
    final _CachedLayer? hit = _cache[key];
    if (hit != null &&
        hit.revision == revision &&
        hit.size == size &&
        hit.ink == inkColor &&
        hit.hl == highlightColor &&
        hit.extraCount == extras.length) {
      return hit;
    }

    final ui.PictureRecorder rec = ui.PictureRecorder();
    final Canvas c = Canvas(rec);
    c.scale(size.width / frame.width, size.height / frame.height);
    // 按层序画：后出现的层盖在上面。层内保持落笔顺序。
    for (final InkStroke s in page.orderedStrokes) {
      _paintStroke(c, s.brush, s.points, live: false);
    }
    for (final ExtraStroke e in extras) {
      _paintVectors(c, e.brush, e.vectors, live: false);
    }
    final ui.Picture pic = rec.endRecording();
    final _CachedLayer made = _CachedLayer(
      picture: pic,
      revision: revision,
      size: size,
      ink: inkColor,
      hl: highlightColor,
      extraCount: extras.length,
    );
    _cache[key]?.picture.dispose();
    _cache[key] = made;
    return made;
  }

  void _paintStroke(
    Canvas canvas,
    Brush brush,
    List<InkPoint> points, {
    required bool live,
  }) =>
      _paintVectors(
        canvas,
        brush,
        <PointVector>[for (final InkPoint p in points) PointVector(p.x, p.y, p.pressure)],
        live: live,
      );

  /// 真正的绘制路径。静态笔迹与字格笔迹共用它 —— **只有一份「点怎么变成墨」的实现**。
  void _paintVectors(
    Canvas canvas,
    Brush brush,
    List<PointVector> vectors, {
    required bool live,
  }) {
    if (vectors.isEmpty) return;

    final bool translucent = brush.id == Brushes.highlighter.id;
    final Color color = translucent ? highlightColor : inkColor;

    if (vectors.length == 1) {
      // 单点：画一个圆点。库对单点返回的轮廓会退化，直接画更稳。
      //
      // 直径取笔的**名义宽度**，不取 `widthAt(压力)` —— 一次点击没有可信的力度
      // 信息（鼠标是模拟压感、数位笔落笔那一瞬常报 0），拿它算会得到「点一下
      // 只有正常粗细的一小半」，压力为 0 时甚至完全看不见。详见 [Brush.dotDiameter]。
      final PointVector p = vectors.first;
      canvas.drawCircle(
        ui.Offset(p.x, p.y),
        math.max(0.5, brush.dotDiameter / 2),
        Paint()..color = color,
      );
      return;
    }

    // 兜底：所有点的线宽都薄到看不见时（典型：设备报的压力全是 0，而曲线地板
    // 也是 0），轮廓会退化成零面积多边形，drawPath 一个像素都不画。
    // 「用户写了却看不见」比线宽略粗糟得多，所以这里退回按名义宽度描一条中心线。
    if (brush.inkVanishesAt(<double>[for (final PointVector v in vectors) v.pressure ?? 0])) {
      final Path line = Path()..moveTo(vectors.first.x, vectors.first.y);
      for (final PointVector v in vectors.skip(1)) {
        line.lineTo(v.x, v.y);
      }
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = brush.dotDiameter
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true
          ..color = color,
      );
      return;
    }

    final List<ui.Offset> outline = brush.outline(vectors);
    if (outline.length < 3) return;

    final Path path = Path()..addPolygon(outline, true);
    final Paint paint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true
      ..color = color;

    if (translucent) {
      canvas.saveLayer(path.getBounds().inflate(2), Paint());
      canvas.drawPath(path, paint);
      canvas.restore();
    } else {
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(InkPainter old) =>
      old.revision != revision ||
      old.extras.length != extras.length ||
      old.draft != draft ||
      old.frame != frame ||
      old.inkColor != inkColor ||
      old.highlightColor != highlightColor;
}

/// 一串已经算好坐标的手写笔迹 + 用哪支笔。给 [InkPainter.extras] 用。
typedef ExtraStroke = ({Brush brush, List<PointVector> vectors});

/// 一页静态内容的离屏缓存。**任何一项变了都必须重建** —— 少一项的表现是
/// 「改了这里，画面还是老的」，而画面骗人是这个项目里最难查的一类 bug。
class _CachedLayer {
  _CachedLayer({
    required this.picture,
    required this.revision,
    required this.size,
    required this.ink,
    required this.hl,
    required this.extraCount,
  });

  final ui.Picture picture;
  final int revision;
  final Size size;
  final Color ink;
  final Color hl;

  /// 字格笔迹的条数。它的**内容**变化必然伴随 `revision` 变化（外壳会加一），
  /// 所以这里只比条数就够 —— 比内容要哈希一串点，不值。
  final int extraCount;
}