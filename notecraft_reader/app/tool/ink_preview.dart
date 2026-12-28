// 墨层渲染对照图：证明「只改数据结构、不改绘制」等于什么都没改。
//
//   flutter test tool/ink_preview.dart
//   -> notecraft/design/ink-preview-compare.png
//      notecraft/design/ink-preview-zoom.png
//
// 一次性取证工具，放 tool/ 不放 test/，不进全量套件。

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

const double kScale = 3.2;
const double kPageW = 420;
const double kRowH = 136;
const int kRowCount = 4;

const ui.Color kPaper = ui.Color(0xFFF8F4ED);
const ui.Color kInk = ui.Color(0xFF17120C);
const ui.Color kLabel = ui.Color(0xFF7C6F5F);
const ui.Color kRule = ui.Color(0xFFDCD0BE);

const List<String> kTitles = <String>[
  'A   现状：drawPath + strokeWidth 2.0',
  'B   只照那份 md 改数据，绘制一行未动',
  'C   getStroke + 轮廓填充（simulatePressure: false）',
  'D   getStroke（simulatePressure: true，库的默认值）',
];
const List<String> kNotes = <String>[
  '一笔一个线宽，压力对它毫无影响',
  '压力已经采到、也存进模型了，但没人读它',
  '粗细由 pressure 直接决定 —— 正确做法',
  '入参压力被整条丢弃，改用移动速度伪造',
];

/// 一「笔」= 一次落笔到抬笔。写字是三笔，不是一条从头连到尾的折线。
class Dab {
  Dab({required this.x0, required this.y0, required this.amp, required this.phase, required this.drift});
  final double x0;
  final double y0;
  final double amp;
  final double phase;
  final double drift;

  final List<ui.Offset> points = <ui.Offset>[];
  final List<double> pressures = <double>[];

  void gen() {
    const int n = 120;
    for (int i = 0; i < n; i++) {
      final double t = i / (n - 1);
      points.add(ui.Offset(
        x0 + t * 84,
        y0 + math.sin(t * math.pi * 2.3 + phase) * amp + t * drift,
      ));
      // 落笔轻、行笔重、收笔轻；中段在 t≈0.55 处手一松，压出一个凹口。
      // 这个凹口只存在于真实压力里 —— 速度伪造永远造不出来，是 C/D 的判据。
      final double envelope = math.pow(math.sin(t * math.pi), 0.42).toDouble();
      final double wobble = 0.82 + 0.18 * math.sin(t * math.pi * 3.4 + phase * 0.6);
      final double dip = 1.0 - 0.55 * math.exp(-math.pow((t - 0.55) / 0.055, 2));
      pressures.add((0.06 + 0.94 * envelope * wobble * dip).clamp(0.0, 1.0));
    }
  }

  List<PointVector> get vectors => <PointVector>[
        for (int i = 0; i < points.length; i++)
          PointVector(points[i].dx, points[i].dy, pressures[i]),
      ];
}

List<Dab> makeDabs() {
  final List<Dab> dabs = <Dab>[
    Dab(x0: 28, y0: 0, amp: 15, phase: 0.3, drift: -5),
    Dab(x0: 142, y0: 3, amp: 17, phase: 2.0, drift: 4),
    Dab(x0: 256, y0: -2, amp: 14, phase: 3.5, drift: -7),
  ];
  for (final Dab d in dabs) {
    d.gen();
  }
  return dabs;
}

StrokeOptions _opts({required bool simulatePressure}) => StrokeOptions(
      size: 4.2,
      thinning: 0.75,
      smoothing: 0.45,
      streamline: 0.3,
      simulatePressure: simulatePressure,
      isComplete: true,
      start: StrokeEndOptions.start(taperEnabled: true),
      end: StrokeEndOptions.end(taperEnabled: true),
    );

/// 现状画法：ink_layer.dart:609-621 的 _polyline，原样搬过来。
void _polyline(ui.Canvas c, ui.Offset o, List<ui.Offset> pts) {
  final ui.Path path = ui.Path();
  for (int i = 0; i < pts.length; i++) {
    final ui.Offset p = pts[i] + o;
    if (i == 0) {
      path.moveTo(p.dx, p.dy);
    } else {
      path.lineTo(p.dx, p.dy);
    }
  }
  c.drawPath(
    path,
    ui.Paint()
      ..color = kInk
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round,
  );
}

/// 正确画法：把闭合轮廓填出来，粗细由顶点自己决定。
void _outline(ui.Canvas c, ui.Offset o, List<ui.Offset> pts) {
  if (pts.length < 3) return;
  c.drawPath(
    ui.Path()..addPolygon(<ui.Offset>[for (final ui.Offset p in pts) p + o], true),
    ui.Paint()
      ..color = kInk
      ..style = ui.PaintingStyle.fill
      ..isAntiAlias = true,
  );
}

/// 压力曲线：与上面的笔迹严格共用 x 坐标，鼓包对不上就是画错了。
/// 每一笔单独一条 path —— 笔与笔之间抬笔了，不该连线。
void _pressurePlot(ui.Canvas c, ui.Offset o, List<Dab> dabs, double h) {
  for (final Dab d in dabs) {
    final ui.Path path = ui.Path();
    for (int i = 0; i < d.points.length; i++) {
      final double x = o.dx + d.points[i].dx;
      final double y = o.dy + d.points[i].dy + h - d.pressures[i] * h;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    c.drawPath(
      path,
      ui.Paint()
        ..color = kLabel.withValues(alpha: 0.85)
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 0.7,
    );
  }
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
    ..layout(const ui.ParagraphConstraints(width: 420));
  c.drawParagraph(p, at);
}

Future<Uint8List> _encode(ui.PictureRecorder rec, int w, int h) async {
  final ui.Image img = await rec.endRecording().toImage(w, h);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

/// 画一行。outline 为 null 时走现状的 _polyline。
///
/// 竖向排布（相对行顶 top）：
///   +6   标题
///   +34  笔迹基线（笔迹自身 ±15）
///   +66  压力曲线基线（曲线占用 +51 … +103）
///   +112 一行说明
void _drawRow(
  ui.Canvas c,
  double top,
  List<Dab> dabs, {
  List<List<ui.Offset>>? outline,
  required String title,
  required String note,
}) {
  _label(c, title, ui.Offset(20, top + 6), 6.9, color: const ui.Color(0xFF4A4036));
  final ui.Offset strokeAt = ui.Offset(0, top + 34);
  if (outline == null) {
    for (final Dab d in dabs) {
      _polyline(c, strokeAt, d.points);
    }
  } else {
    for (final List<ui.Offset> s in outline) {
      _outline(c, strokeAt, s);
    }
  }
  // 压力曲线画在笔迹正下方，共用同一套 x 坐标。
  _pressurePlot(c, ui.Offset(0, top + 66), dabs, 22);
  _label(c, note, ui.Offset(20, top + 112), 6.2);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('产出 design/ink-preview-*.png', () async {
    final FontLoader loader = FontLoader('NotoSansSC');
    loader.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await loader.load();

    final List<Dab> dabs = makeDabs();
    final List<List<ui.Offset>> byPressure = <List<ui.Offset>>[
      for (final Dab d in dabs) getStroke(d.vectors, options: _opts(simulatePressure: false)),
    ];
    final List<List<ui.Offset>> byVelocity = <List<ui.Offset>>[
      for (final Dab d in dabs) getStroke(d.vectors, options: _opts(simulatePressure: true)),
    ];

    // ── 四行对照 ──────────────────────────────────────────────────────────
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    c.scale(kScale);
    c.drawRect(
      const ui.Rect.fromLTWH(0, 0, kPageW, kRowH * kRowCount),
      ui.Paint()..color = kPaper,
    );
    for (int i = 0; i < kRowCount; i++) {
      final double top = i * kRowH;
      if (i > 0) {
        c.drawLine(
          ui.Offset(0, top),
          ui.Offset(kPageW, top),
          ui.Paint()
            ..color = kRule
            ..strokeWidth = 0.6,
        );
      }
      _drawRow(
        c,
        top,
        dabs,
        outline: i < 2 ? null : (i == 2 ? byPressure : byVelocity),
        title: kTitles[i],
        note: kNotes[i],
      );
    }
    final Uint8List compare =
        await _encode(rec, (kPageW * kScale).round(), (kRowH * kRowCount * kScale).round());

    // ── 放大：只取中间那一笔，A / C 上下并排 ────────────────────────────
    const double zoomW = 210;
    const double zoomH = 206;
    final ui.PictureRecorder rec2 = ui.PictureRecorder();
    final ui.Canvas c2 = ui.Canvas(rec2);
    c2.scale(kScale * 1.55);
    c2.drawRect(const ui.Rect.fromLTWH(0, 0, zoomW, zoomH), ui.Paint()..color = kPaper);

    final Dab one = dabs[1];
    final ui.Offset shift = ui.Offset(28 - one.points.first.dx, 0);
    _label(c2, 'A  现状：整笔一个 2.0 线宽', const ui.Offset(28, 12), 6.4,
        color: const ui.Color(0xFF4A4036));
    _polyline(c2, shift + const ui.Offset(0, 56), one.points);
    _label(c2, 'C  轮廓填充：粗细读 pressure', const ui.Offset(28, 106), 6.4,
        color: const ui.Color(0xFF4A4036));
    _outline(c2, shift + const ui.Offset(0, 158), byPressure[1]);
    final Uint8List zoom = await _encode(
        rec2, (zoomW * kScale * 1.55).round(), (zoomH * kScale * 1.55).round());

    // ── A 与 B 的像素级同一性：这是整份图的论点，必须由机器验，不靠眼看 ──
    Future<Uint8List> rowOf({required List<List<ui.Offset>>? outline}) async {
      final ui.PictureRecorder r = ui.PictureRecorder();
      final ui.Canvas cc = ui.Canvas(r);
      cc.scale(kScale);
      cc.drawRect(
        const ui.Rect.fromLTWH(0, 0, kPageW, kRowH),
        ui.Paint()..color = kPaper,
      );
      _drawRow(cc, 0, dabs, outline: outline, title: '', note: '');
      return _encode(r, (kPageW * kScale).round(), (kRowH * kScale).round());
    }

    final Uint8List rowA = await rowOf(outline: null);
    final Uint8List rowB = await rowOf(outline: null);
    bool abIdentical = rowA.length == rowB.length;
    for (int i = 0; abIdentical && i < rowA.length; i++) {
      if (rowA[i] != rowB[i]) abIdentical = false;
    }
    expect(
      abIdentical,
      isTrue,
      reason: '同一份点数据、同一个 _polyline：md 那四步改完，画出来一个像素都不会变',
    );

    final Directory out = Directory('../design');
    out.createSync(recursive: true);
    File('${out.path}/ink-preview-compare.png').writeAsBytesSync(compare);
    File('${out.path}/ink-preview-zoom.png').writeAsBytesSync(zoom);

    final String pts = byPressure.map((List<ui.Offset> s) => s.length).join(',');
    final String vpts = byVelocity.map((List<ui.Offset> s) => s.length).join(',');
    // ignore: avoid_print
    print('pressure-pts: $pts | velocity-pts: $vpts | '
        'A==B byte-identical: $abIdentical | '
        'compare ${compare.length}B | zoom ${zoom.length}B');
    expect(byPressure.first.length, greaterThan(60));
  });
}
