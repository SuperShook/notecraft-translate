// ignore_for_file: avoid_print

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';

const int kW = 260;
const int kH = 120;
const double kWashAlpha = 0.25; // 0.25 * 255 = 64
const int kSingleLayerAlpha = 64;

String _sym(Symbol s) {
  final String t = s.toString();
  return t.startsWith('Symbol("') && t.endsWith('")')
      ? t.substring(8, t.length - 2)
      : t;
}

/// 透明笔迹层调用记录器：把 Canvas 调用转发给真实 _NativeCanvas，
/// 同时把 saveLayer / drawVertices / restore 的原语与参数钉住。
class _SpyCanvas implements ui.Canvas {
  _SpyCanvas(this._inner, {this.skipPaper = false});

  final ui.Canvas _inner;
  final bool skipPaper;

  final List<String> ops = <String>[];
  final List<ui.Rect> layerBounds = <ui.Rect>[];
  final List<ui.BlendMode> layerPaintBlends = <ui.BlendMode>[];
  final List<ui.BlendMode> vertexArgBlends = <ui.BlendMode>[];
  final List<ui.BlendMode> vertexPaintBlends = <ui.BlendMode>[];
  final List<ui.Rect> clipRects = <ui.Rect>[];
  final List<ui.Color> paperColors = <ui.Color>[];
  final List<ui.BlendMode> paperBlends = <ui.BlendMode>[];

  int saveLayerCount = 0;
  int restoreCount = 0;
  int layerRestores = 0;
  int plainRestores = 0;
  int plainSaves = 0;
  int nullBounds = 0;
  int invalidBounds = 0;
  int vertexCount = 0;
  int verticesInLayer = 0;
  int verticesOutsideLayer = 0;
  int drawPathCount = 0;
  int layerDepth = 0;

  late final Map<Symbol, Function> _forward = <Symbol, Function>{
    #restoreToCount: _inner.restoreToCount,
    #getSaveCount: _inner.getSaveCount,
    #translate: _inner.translate,
    #scale: _inner.scale,
    #rotate: _inner.rotate,
    #skew: _inner.skew,
    #transform: _inner.transform,
    #getTransform: _inner.getTransform,
    #clipRRect: _inner.clipRRect,
    #clipRSuperellipse: _inner.clipRSuperellipse,
    #clipPath: _inner.clipPath,
    #getLocalClipBounds: _inner.getLocalClipBounds,
    #getDestinationClipBounds: _inner.getDestinationClipBounds,
    #drawLine: _inner.drawLine,
    #drawPaint: _inner.drawPaint,
    #drawRect: _inner.drawRect,
    #drawRRect: _inner.drawRRect,
    #drawDRRect: _inner.drawDRRect,
    #drawRSuperellipse: _inner.drawRSuperellipse,
    #drawOval: _inner.drawOval,
    #drawCircle: _inner.drawCircle,
    #drawArc: _inner.drawArc,
    #drawPath: _inner.drawPath,
    #drawImage: _inner.drawImage,
    #drawImageRect: _inner.drawImageRect,
    #drawImageNine: _inner.drawImageNine,
    #drawPicture: _inner.drawPicture,
    #drawParagraph: _inner.drawParagraph,
    #drawPoints: _inner.drawPoints,
    #drawRawPoints: _inner.drawRawPoints,
    #drawAtlas: _inner.drawAtlas,
    #drawRawAtlas: _inner.drawRawAtlas,
    #drawShadow: _inner.drawShadow,
  };

  @override
  dynamic noSuchMethod(Invocation i) {
    final Symbol m = i.memberName;
    if (m == #drawColor) {
      final ui.Color color = i.positionalArguments[0] as ui.Color;
      final ui.BlendMode blend = i.positionalArguments[1] as ui.BlendMode;
      paperColors.add(color);
      paperBlends.add(blend);
      ops.add('drawColor');
      if (skipPaper) return null;
      return _inner.drawColor(color, blend);
    }
    if (m == #clipRect) {
      clipRects.add(i.positionalArguments[0] as ui.Rect);
      ops.add('clipRect');
      return Function.apply(
          _inner.clipRect, i.positionalArguments, i.namedArguments);
    }
    if (m == #saveLayer) {
      final ui.Rect? bounds = i.positionalArguments[0] as ui.Rect?;
      final ui.Paint paint = i.positionalArguments[1] as ui.Paint;
      saveLayerCount++;
      layerDepth++;
      layerPaintBlends.add(paint.blendMode);
      if (bounds == null) {
        nullBounds++;
        invalidBounds++;
      } else {
        layerBounds.add(bounds);
        if (!bounds.isFinite || bounds.isEmpty) invalidBounds++;
      }
      ops.add('saveLayer');
      return _inner.saveLayer(bounds, paint);
    }
    if (m == #save) {
      plainSaves++;
      ops.add('save');
      return _inner.save();
    }
    if (m == #restore) {
      restoreCount++;
      if (layerDepth > 0) {
        layerDepth--;
        layerRestores++;
      } else {
        plainRestores++;
      }
      ops.add('restore');
      return _inner.restore();
    }
    if (m == #drawVertices) {
      final ui.Vertices vertices = i.positionalArguments[0] as ui.Vertices;
      final ui.BlendMode arg = i.positionalArguments[1] as ui.BlendMode;
      final ui.Paint paint = i.positionalArguments[2] as ui.Paint;
      vertexCount++;
      vertexArgBlends.add(arg);
      vertexPaintBlends.add(paint.blendMode);
      if (layerDepth > 0) {
        verticesInLayer++;
      } else {
        verticesOutsideLayer++;
      }
      ops.add('drawVertices');
      return _inner.drawVertices(vertices, arg, paint);
    }
    if (m == #drawParagraph && skipPaper) {
      ops.add('drawParagraph');
      return null;
    }
    if (m == #drawPath) drawPathCount++;
    final Function? f = _forward[m];
    if (f == null) return super.noSuchMethod(i);
    ops.add(_sym(m));
    return Function.apply(f, i.positionalArguments, i.namedArguments);
  }
}

class _Frame {
  _Frame(this.bytes, this.spy);
  final Uint8List bytes;
  final _SpyCanvas spy;
}

PadStroke _stroke(
  List<ui.Offset> pts, {
  double width = 12.0,
  int brush = 0,
  double pressure = 0.6,
}) {
  final PadStroke s = PadStroke(width: width, brush: brush);
  for (final ui.Offset p in pts) {
    s.add(p, pressure, 0);
  }
  return s;
}

Future<_Frame> _render({
  required int w,
  required int h,
  List<PadStroke> multi = const <PadStroke>[],
  List<PadStroke> band = const <PadStroke>[],
  bool compare = false,
  bool skipPaper = false,
  double alpha = kWashAlpha,
}) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final _SpyCanvas spy = _SpyCanvas(ui.Canvas(rec), skipPaper: skipPaper);
  InkPadPainter(
    multi: multi,
    band: band,
    cur: null,
    curBand: false,
    tiltGain: 0.0,
    fibers: null,
    fiberAngle: 0.0,
    alpha: alpha,
    taperPx: 0.0,
    compare: compare,
    captionA: '',
    captionB: '',
  ).paint(spy, ui.Size(w.toDouble(), h.toDouble()));
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = await pic.toImage(w, h);
  final ByteData? bd =
      await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (bd == null) throw StateError('toByteData(rawRgba) returned null');
  final Uint8List bytes =
      bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
  img.dispose();
  pic.dispose();
  return _Frame(bytes, spy);
}

List<int> _rgba(Uint8List b, int w, int x, int y) {
  final int i = (y * w + x) * 4;
  return <int>[b[i], b[i + 1], b[i + 2], b[i + 3]];
}

int _alpha(Uint8List b, int w, int x, int y) => _rgba(b, w, x, y)[3];

Map<String, num> _diff(Uint8List a, Uint8List b) {
  int differing = 0;
  int maxDelta = 0;
  int sumAlphaDiff = 0;
  for (int i = 0; i < a.length; i += 4) {
    bool differ = false;
    for (int c = 0; c < 4; c++) {
      final int d = (a[i + c] - b[i + c]).abs();
      if (d != 0) differ = true;
      if (d > maxDelta) maxDelta = d;
    }
    if (differ) differing++;
    sumAlphaDiff += (a[i + 3] - b[i + 3]).abs();
  }
  return <String, num>{
    'differing_pixels': differing,
    'max_byte_delta': maxDelta,
    'meanAbsAlphaDiff': sumAlphaDiff / (a.length ~/ 4),
  };
}

Map<String, int> _alphaStats(Uint8List b) {
  int maxAlpha = 0;
  int over = 0;
  int mass = 0;
  for (int i = 3; i < b.length; i += 4) {
    final int a = b[i];
    if (a > maxAlpha) maxAlpha = a;
    if (a > kSingleLayerAlpha) over++;
    mass += a;
  }
  return <String, int>{
    'maxAlpha': maxAlpha,
    'pixelsAlphaGt64': over,
    'alphaMass': mass,
  };
}

int _nonOpaque(Uint8List b) {
  int n = 0;
  for (int i = 3; i < b.length; i += 4) {
    if (b[i] != 255) n++;
  }
  return n;
}

void main() {
  testWidgets('Wash 原语与层边界', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke s = _stroke(<ui.Offset>[
        const ui.Offset(30, 60),
        const ui.Offset(230, 60),
      ]);
      final _Frame f = await _render(
          w: kW, h: kH, multi: <PadStroke>[s], skipPaper: true);
      final _SpyCanvas c = f.spy;
      expect(c.saveLayerCount, 1);
      expect(c.layerRestores, 1);
      expect(c.plainRestores, 0);
      expect(c.verticesInLayer, 1);
      expect(c.verticesOutsideLayer, 0);
      expect(c.nullBounds, 0);
      expect(c.invalidBounds, 0);
      expect(c.paperColors, orderedEquals(<ui.Color>[kPaper]));
      expect(c.paperBlends,
          orderedEquals(<ui.BlendMode>[ui.BlendMode.src]));
      expect(c.layerPaintBlends,
          orderedEquals(<ui.BlendMode>[ui.BlendMode.srcOver]));
      expect(c.vertexArgBlends,
          orderedEquals(<ui.BlendMode>[ui.BlendMode.dst]));
      expect(c.vertexPaintBlends,
          orderedEquals(<ui.BlendMode>[ui.BlendMode.src]));
      expect(c.layerBounds.length, 1);
      final ui.Rect r = c.layerBounds.first;
      // 层边界 = 端点 ± 半宽 ± 2px。中心线平滑已移除，回到精确值。
      expect(r.left, closeTo(28.0, 1e-9));
      expect(r.top, closeTo(52.0, 1e-9));
      expect(r.right, closeTo(232.0, 1e-9));
      expect(r.bottom, closeTo(68.0, 1e-9));
      expect(c.ops.indexOf('drawColor'),
          lessThan(c.ops.indexOf('saveLayer')));
      expect(c.ops.indexOf('saveLayer'),
          lessThan(c.ops.indexOf('drawVertices')));
      expect(c.ops.indexOf('drawVertices'),
          lessThan(c.ops.indexOf('restore')));
      print('WASH_PRIMITIVES saveLayer=' +
          c.saveLayerCount.toString() +
          ' layerRestores=' +
          c.layerRestores.toString() +
          ' verticesInLayer=' +
          c.verticesInLayer.toString() +
          ' layerPaintBlend=' +
          c.layerPaintBlends.first.toString() +
          ' vertexArg=' +
          c.vertexArgBlends.first.toString() +
          ' vertexPaintBlend=' +
          c.vertexPaintBlends.first.toString() +
          ' bounds=' +
          r.left.toString() +
          ',' +
          r.top.toString() +
          ',' +
          r.right.toString() +
          ',' +
          r.bottom.toString() +
          ' ops=' +
          c.ops.join(','));
    });
  });

  testWidgets('纸色与两区 clipRect 不变', (WidgetTester tester) async {
    await tester.runAsync(() async {
      const int w = 260;
      const int h = 260;
      final _Frame f = await _render(w: w, h: h, compare: true);
      final _SpyCanvas c = f.spy;
      expect(c.clipRects.length, 3);
      expect(c.clipRects[0].left, 0);
      expect(c.clipRects[0].top, 0);
      expect(c.clipRects[0].right, w);
      expect(c.clipRects[0].bottom, h);
      expect(c.clipRects[1].left, 0);
      expect(c.clipRects[1].top, 0);
      expect(c.clipRects[1].right, w);
      expect(c.clipRects[1].bottom, h / 2);
      expect(c.clipRects[2].left, 0);
      expect(c.clipRects[2].top, h / 2);
      expect(c.clipRects[2].right, w);
      expect(c.clipRects[2].bottom, h);
      expect(c.paperColors, orderedEquals(<ui.Color>[kPaper]));
      expect(c.paperBlends,
          orderedEquals(<ui.BlendMode>[ui.BlendMode.src]));
      expect(_alpha(f.bytes, w, 10, 10), 255);
      expect(_alpha(f.bytes, w, 10, 200), 255);
      print('WASH_PAPER paperColor=' +
          c.paperColors.first.toString() +
          ' paperBlend=' +
          c.paperBlends.first.toString() +
          ' clipRects=' +
          c.clipRects.length.toString() +
          ' alpha(10,10)=' +
          _alpha(f.bytes, w, 10, 10).toString() +
          ' alpha(10,200)=' +
          _alpha(f.bytes, w, 10, 200).toString());
    });
  });

  testWidgets('稀疏 / 密集同色：像素完全一致', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke sparse = _stroke(<ui.Offset>[
        const ui.Offset(30, 60),
        const ui.Offset(130, 60),
        const ui.Offset(230, 60),
      ]);
      final PadStroke dense = _stroke(<ui.Offset>[
        for (int i = 0; i <= 40; i++) ui.Offset(30.0 + i * 5.0, 60.0),
      ]);
      final _Frame st = await _render(
          w: kW, h: kH, multi: <PadStroke>[sparse], skipPaper: true);
      final _Frame dt = await _render(
          w: kW, h: kH, multi: <PadStroke>[dense], skipPaper: true);
      final _Frame sp = await _render(
          w: kW, h: kH, multi: <PadStroke>[sparse]);
      final _Frame dp = await _render(
          w: kW, h: kH, multi: <PadStroke>[dense]);
      final Map<String, num> d0 = _diff(st.bytes, dt.bytes);
      final Map<String, num> d1 = _diff(sp.bytes, dp.bytes);
      // 中心线平滑已移除：稀疏 / 密集必须逐像素相同。
      expect(d0['differing_pixels'], 0);
      expect(d0['max_byte_delta'], 0);
      expect(d1['differing_pixels'], 0);
      expect(d1['max_byte_delta'], 0);
      expect(_alpha(st.bytes, kW, 130, 60), kSingleLayerAlpha);
      expect(_alpha(dt.bytes, kW, 130, 60), kSingleLayerAlpha);
      expect(_alpha(sp.bytes, kW, 130, 60), 255);
      expect(_alpha(dp.bytes, kW, 130, 60), 255);
      print('WASH_DENSITY transparent_differing_pixels=' +
          d0['differing_pixels'].toString() +
          ' transparent_max_byte_delta=' +
          d0['max_byte_delta'].toString() +
          ' transparent_center_alpha_sparse=' +
          _alpha(st.bytes, kW, 130, 60).toString() +
          ' transparent_center_alpha_dense=' +
          _alpha(dt.bytes, kW, 130, 60).toString() +
          ' meanAbsAlphaDiff=' +
          (d0['meanAbsAlphaDiff'] as double).toStringAsFixed(4) +
          ' paper_differing_pixels=' +
          d1['differing_pixels'].toString() +
          ' paper_max_byte_delta=' +
          d1['max_byte_delta'].toString() +
          ' paper_center_alpha=' +
          _alpha(sp.bytes, kW, 130, 60).toString());
    });
  });

  testWidgets('折返自重叠 alpha 上限 = 单层值', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke fold = _stroke(<ui.Offset>[
        const ui.Offset(30, 50),
        const ui.Offset(170, 50),
        const ui.Offset(170, 56),
        const ui.Offset(30, 56),
      ]);
      final PadStroke straight = _stroke(<ui.Offset>[
        const ui.Offset(30, 50),
        const ui.Offset(170, 50),
      ]);
      final _Frame f = await _render(
          w: kW, h: kH, multi: <PadStroke>[fold], skipPaper: true);
      final _Frame s = await _render(
          w: kW, h: kH, multi: <PadStroke>[straight], skipPaper: true);
      final int upper = _alpha(f.bytes, kW, 100, 47);
      final int overlap = _alpha(f.bytes, kW, 100, 53);
      final int lower = _alpha(f.bytes, kW, 100, 59);
      final int straightCenter = _alpha(s.bytes, kW, 100, 50);
      final Map<String, int> stats = _alphaStats(f.bytes);
      expect(upper, kSingleLayerAlpha);
      expect(overlap, kSingleLayerAlpha);
      expect(lower, kSingleLayerAlpha);
      expect(straightCenter, kSingleLayerAlpha);
      expect(stats['maxAlpha'], kSingleLayerAlpha);
      expect(stats['pixelsAlphaGt64'], 0);
      print('WASH_FOLDBACK upper(100,47)=' +
          upper.toString() +
          ' overlap(100,53)=' +
          overlap.toString() +
          ' lower(100,59)=' +
          lower.toString() +
          ' straight(100,50)=' +
          straightCenter.toString() +
          ' maxAlpha=' +
          stats['maxAlpha'].toString() +
          ' pixelsAlphaGt64=' +
          stats['pixelsAlphaGt64'].toString() +
          ' alphaMass=' +
          stats['alphaMass'].toString() +
          ' saveLayer=' +
          f.spy.saveLayerCount.toString() +
          ' vertexPaintBlend=' +
          f.spy.vertexPaintBlends.first.toString());
    });
  });

  testWidgets('两笔交叉：第一笔不被第二笔擦除，纸面不透明',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke first = _stroke(<ui.Offset>[
        const ui.Offset(30, 60),
        const ui.Offset(230, 60),
      ]);
      final PadStroke second = _stroke(<ui.Offset>[
        const ui.Offset(130, 20),
        const ui.Offset(130, 100),
      ]);
      final _Frame a = await _render(
          w: kW, h: kH, multi: <PadStroke>[first]);
      final _Frame b = await _render(
          w: kW, h: kH, multi: <PadStroke>[second]);
      final _Frame both = await _render(
          w: kW, h: kH, multi: <PadStroke>[first, second]);
      final List<int> p1a = _rgba(a.bytes, kW, 60, 60);
      final List<int> p1both = _rgba(both.bytes, kW, 60, 60);
      final List<int> p2b = _rgba(b.bytes, kW, 130, 30);
      final List<int> p2both = _rgba(both.bytes, kW, 130, 30);
      final List<int> xa = _rgba(a.bytes, kW, 130, 60);
      final List<int> xb = _rgba(b.bytes, kW, 130, 60);
      final List<int> xboth = _rgba(both.bytes, kW, 130, 60);
      expect(p1both, orderedEquals(p1a));
      expect(p2both, orderedEquals(p2b));
      expect(xboth[0], lessThan(xa[0]));
      expect(xboth[0], lessThan(xb[0]));
      expect(xboth[3], 255);
      expect(_nonOpaque(both.bytes), 0);
      expect(both.spy.saveLayerCount, 2);
      expect(both.spy.layerRestores, 2);
      expect(both.spy.verticesInLayer, 2);
      expect(both.spy.verticesOutsideLayer, 0);
      expect(both.spy.nullBounds, 0);
      expect(both.spy.invalidBounds, 0);
      expect(both.spy.layerPaintBlends, everyElement(ui.BlendMode.srcOver));
      expect(both.spy.vertexPaintBlends, everyElement(ui.BlendMode.src));
      expect(both.spy.vertexArgBlends, everyElement(ui.BlendMode.dst));
      print('WASH_CROSS first-only P1(60,60) rgba=' +
          p1a.join(',') +
          ' both P1 rgba=' +
          p1both.join(',') +
          ' second-only P2(130,30) rgba=' +
          p2b.join(',') +
          ' both P2 rgba=' +
          p2both.join(',') +
          ' cross first-only rgba=' +
          xa.join(',') +
          ' cross second-only rgba=' +
          xb.join(',') +
          ' cross both rgba=' +
          xboth.join(',') +
          ' nonOpaquePaperPixels=' +
          _nonOpaque(both.bytes).toString() +
          ' saveLayer=' +
          both.spy.saveLayerCount.toString() +
          ' layerRestores=' +
          both.spy.layerRestores.toString() +
          ' verticesInLayer=' +
          both.spy.verticesInLayer.toString());
    });
  });

  testWidgets('新毛笔走 triangleStrip（和其余六支笔同一套）', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke e = _stroke(<ui.Offset>[
        const ui.Offset(30, 60),
        const ui.Offset(230, 60),
      ], width: 7.0, brush: 6);
      final _Frame f = await _render(
          w: kW, h: kH, multi: <PadStroke>[e], skipPaper: true);
      final _SpyCanvas c = f.spy;
      // 新毛笔和其余六支笔一样走 triangleStrip（一条连续顶点带），
      // 不画 _hairs，也不走 dab 印章。
      expect(c.verticesInLayer, 1);
      expect(c.verticesOutsideLayer, 0);
      // 所有 dab 都在同一个透明层里（saveLayer 一次）。
      expect(c.saveLayerCount, 1);
      expect(c.layerRestores, 1);
      print('WASH_DAB saveLayer=' +
          c.saveLayerCount.toString() +
          ' layerRestores=' +
          c.layerRestores.toString() +
          ' drawPath=' +
          c.drawPathCount.toString());
    });
  });

  testWidgets('非有限点位早退，不创建层', (WidgetTester tester) async {
    await tester.runAsync(() async {
      final PadStroke nan = _stroke(<ui.Offset>[
        ui.Offset(double.nan, 60),
        const ui.Offset(230, 60),
      ]);
      final PadStroke inf = _stroke(<ui.Offset>[
        const ui.Offset(30, 60),
        ui.Offset(double.infinity, 60),
      ]);
      final _Frame a = await _render(
          w: kW, h: kH, multi: <PadStroke>[nan]);
      final _Frame b = await _render(
          w: kW, h: kH, multi: <PadStroke>[inf]);
      expect(a.spy.saveLayerCount, 0);
      expect(a.spy.vertexCount, 0);
      expect(b.spy.saveLayerCount, 0);
      expect(b.spy.vertexCount, 0);
      print('WASH_FINITE_GUARD nan_saveLayer=' +
          a.spy.saveLayerCount.toString() +
          ' nan_vertices=' +
          a.spy.vertexCount.toString() +
          ' inf_saveLayer=' +
          b.spy.saveLayerCount.toString() +
          ' inf_vertices=' +
          b.spy.vertexCount.toString());
    });
  });
}
