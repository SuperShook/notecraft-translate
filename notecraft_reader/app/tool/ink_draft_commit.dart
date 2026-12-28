// 草稿态 vs 提交态：为什么 isComplete 这两个值必须不同。
//
//   flutter test tool/ink_draft_commit.dart
//   -> notecraft/design/ink-draft-vs-commit.png
//
// 一次性取证工具，放 tool/ 不放 test/，不进全量套件。

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

const double kS = 3.2;
const double kPageW = 420;
const double kPanelH = 158;
const int kPanels = 3;

const ui.Color kPaper = ui.Color(0xFFF8F4ED);
const ui.Color kInk = ui.Color(0xFF17120C);
const ui.Color kLabel = ui.Color(0xFF6E6154);
const ui.Color kRule = ui.Color(0xFFDCD0BE);
const ui.Color kMark = ui.Color(0xFFB4432E);

const List<String> kTitles = <String>[
  'A   草稿态  isComplete = false   逐帧叠加（越深越靠后）',
  'B   草稿态  isComplete = true    同样的四帧',
  'C   提交态  isComplete = true    抬笔后画一次',
];

const List<String> kNotes = <String>[
  '笔迹尖端永远差最后一段没画到 —— 这是草稿该有的样子',
  '尖端追到真末点，但每来一个新点就往前跳一下',
  '相同的终点，两端收笔由 taper 收拢',
];

class Trace {
  Trace() {
    const int n = 140;
    for (int i = 0; i < n; i++) {
      final double t = i / (n - 1);
      pts.add(ui.Offset(30 + t * 300, math.sin(t * math.pi * 1.9) * 13));
      final double env = math.pow(math.sin(t * math.pi), 0.42).toDouble();
      prs.add((0.08 + 0.92 * env).clamp(0.0, 1.0));
    }
  }

  Trace.prefix(Trace src, int k) {
    for (int i = 0; i < k; i++) {
      pts.add(src.pts[i]);
      prs.add(src.prs[i]);
    }
  }

  final List<ui.Offset> pts = <ui.Offset>[];
  final List<double> prs = <double>[];

  List<PointVector> get vectors => <PointVector>[
        for (int i = 0; i < pts.length; i++)
          PointVector(pts[i].dx, pts[i].dy, prs[i]),
      ];
}

StrokeOptions _opts({required bool isComplete, double streamline = 0.3}) => StrokeOptions(
      size: 4.2,
      thinning: 0.75,
      smoothing: 0.45,
      streamline: streamline,
      simulatePressure: false,
      isComplete: isComplete,
      start: StrokeEndOptions.start(taperEnabled: true, customTaper: 4.0),
      end: StrokeEndOptions.end(taperEnabled: true, customTaper: 4.0),
    );

void _outline(ui.Canvas c, ui.Offset o, List<ui.Offset> pts, ui.Color col) {
  if (pts.length < 3) return;
  c.drawPath(
    ui.Path()..addPolygon(<ui.Offset>[for (final ui.Offset p in pts) p + o], true),
    ui.Paint()
      ..color = col
      ..style = ui.PaintingStyle.fill
      ..isAntiAlias = true,
  );
}

void _label(ui.Canvas c, String text, ui.Offset at, double size, {ui.Color? color}) {
  final ui.ParagraphBuilder pb = ui.ParagraphBuilder(ui.ParagraphStyle(
    fontFamily: 'NotoSansSC',
    fontSize: size,
    textDirection: ui.TextDirection.ltr,
    maxLines: 1,
  ))
    ..pushStyle(ui.TextStyle(color: color ?? kLabel, fontSize: size))
    ..addText(text);
  final ui.Paragraph p = pb.build()
    ..layout(const ui.ParagraphConstraints(width: kPageW));
  c.drawParagraph(p, at);
}

Future<Uint8List> _encode(ui.PictureRecorder rec, int w, int h) async {
  final ui.Image img = await rec.endRecording().toImage(w, h);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

double _tipX(List<ui.Offset> outline) {
  double x = double.negativeInfinity;
  for (final ui.Offset p in outline) {
    if (p.dx > x) x = p.dx;
  }
  return x;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('产出 design/ink-draft-vs-commit.png', () async {
    final FontLoader loader = FontLoader('NotoSansSC');
    loader.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await loader.load();

    final Trace full = Trace();
    const List<double> frac = <double>[0.25, 0.5, 0.75, 1.0];
    const List<double> alpha = <double>[0.16, 0.26, 0.40, 1.0];

    final List<List<ui.Offset>> draftFrames = <List<ui.Offset>>[];
    final List<List<ui.Offset>> draftTrueFrames = <List<ui.Offset>>[];
    for (final double f in frac) {
      final Trace part = Trace.prefix(full, (full.pts.length * f).round().clamp(2, full.pts.length));
      draftFrames.add(getStroke(part.vectors, options: _opts(isComplete: false)));
      draftTrueFrames.add(getStroke(part.vectors, options: _opts(isComplete: true)));
    }
    final List<ui.Offset> committed =
        getStroke(full.vectors, options: _opts(isComplete: true));

    // 量出两种草稿态在「最后一帧」离真末点差多少。
    final ui.Offset lastPoint = full.pts.last;
    final double lagFalse = lastPoint.dx - _tipX(draftFrames.last);
    final double lagTrue = lastPoint.dx - _tipX(draftTrueFrames.last);
    final double lagCommit = lastPoint.dx - _tipX(committed);

    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    c.scale(kS);
    c.drawRect(
      const ui.Rect.fromLTWH(0, 0, kPageW, kPanelH * kPanels),
      ui.Paint()..color = kPaper,
    );

    for (int i = 0; i < kPanels; i++) {
      final double top = i * kPanelH;
      if (i > 0) {
        c.drawLine(ui.Offset(0, top), ui.Offset(kPageW, top),
            ui.Paint()..color = kRule..strokeWidth = 0.6);
      }
      _label(c, kTitles[i], ui.Offset(20, top + 6), 6.6,
          color: const ui.Color(0xFF4A4036));

      final ui.Offset base = ui.Offset(0, top + 44);
      if (i == 0) {
        for (int k = 0; k < draftFrames.length; k++) {
          _outline(c, base, draftFrames[k], kInk.withValues(alpha: alpha[k]));
        }
      } else if (i == 1) {
        for (int k = 0; k < draftTrueFrames.length; k++) {
          _outline(c, base, draftTrueFrames[k], kInk.withValues(alpha: alpha[k]));
        }
      } else {
        _outline(c, base, committed, kInk);
      }

      // 真实末点：红点 + 竖直虚线，用来看尖端差多少。
      final ui.Offset dot = base + lastPoint;
      c.drawCircle(dot, 2.2, ui.Paint()..color = kMark);
      c.drawLine(dot + const ui.Offset(0, -30), dot + const ui.Offset(0, 30),
          ui.Paint()..color = kMark.withValues(alpha: 0.5)..strokeWidth = 0.5);

      _label(c, kNotes[i], ui.Offset(20, top + 118), 6.0);
    }

    final Uint8List png = await _encode(
        rec, (kPageW * kS).round(), (kPanelH * kPanels * kS).round());

    final Directory out = Directory('../design');
    out.createSync(recursive: true);
    File('${out.path}/ink-draft-vs-commit.png').writeAsBytesSync(png);

    // 不同 streamline 下的滞后量：这是「跟手性」的量化。
    final List<String> rows = <String>[];
    for (final double sl in <double>[0.0, 0.15, 0.3, 0.5, 0.7]) {
      final List<ui.Offset> d =
          getStroke(full.vectors, options: _opts(isComplete: false, streamline: sl));
      final List<ui.Offset> t2 =
          getStroke(full.vectors, options: _opts(isComplete: true, streamline: sl));
      rows.add('streamline ' + sl.toStringAsFixed(2) +
          '  draft-lag ' + (lastPoint.dx - _tipX(d)).toStringAsFixed(2) +
          'px  commit-lag ' + (lastPoint.dx - _tipX(t2)).toStringAsFixed(2) + 'px');
    }

    // ignore: avoid_print
    print('lagFalse=${lagFalse.toStringAsFixed(2)} lagTrue=${lagTrue.toStringAsFixed(2)} lagCommit=${lagCommit.toStringAsFixed(2)} | ${png.length}B');
    for (final String r in rows) {
      // ignore: avoid_print
      print(r);
    }
    expect(lagFalse, greaterThan(0.5), reason: '草稿态本该短一截，量不到说明参数没生效');
    expect(lagTrue, lessThan(0.2), reason: 'isComplete:true 应当追到真末点');
  });
}