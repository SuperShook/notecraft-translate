// perfect_freehand 的效率审计：跑一遍真数字，不猜。
//
//   flutter test tool/ink_perf.dart
//
// 量四件事：
//   1 getStroke 单次耗时 vs 点数（线性？有拐点？）
//   2 一页 30 笔 x 300 点的「全量重算」要多久 = 不缓存的下场
//   3 只重算草稿那一笔 + 复用已完成笔迹的 Picture = 有没有救
//   4 一次 getStroke 分配多少对象（点数的几倍）

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

List<ui.Offset> wave(int n, double dx, double amp, double phase) => <ui.Offset>[
      for (int i = 0; i < n; i++)
        ui.Offset(i * dx, math.sin(i * dx / 60 + phase) * amp),
    ];

final StrokeOptions kOpts = StrokeOptions(
  size: 4.2,
  thinning: 0.75,
  smoothing: 0.45,
  streamline: 0.3,
  simulatePressure: false,
  isComplete: true,
  start: StrokeEndOptions.start(taperEnabled: true),
  end: StrokeEndOptions.end(taperEnabled: true),
);

List<ui.Offset> stroke(List<ui.Offset> pts) => getStroke(
      <PointVector>[
        for (final ui.Offset p in pts) PointVector(p.dx, p.dy, 0.85),
      ],
      options: kOpts,
    );

void main() {
  test('perfect_freehand 效率', () {
    // ── 1 单次耗时 vs 点数 ─────────────────────────────────────────
    final StringBuffer b = StringBuffer('getStroke 单次耗时（中位数，跑 30 次）');
    for (final int n in <int>[30, 60, 120, 240, 480, 960]) {
      final List<ui.Offset> pts = wave(n, 320.0 / n, 22, 0.7);
      stroke(pts); // warmup
      final List<int> samples = <int>[];
      for (int r = 0; r < 30; r++) {
        final Stopwatch sw = Stopwatch()..start();
        stroke(pts);
        sw.stop();
        samples.add(sw.elapsedMicroseconds);
      }
      samples.sort();
      final int med = samples[samples.length ~/ 2];
      final int outN = stroke(pts).length;
      b.write('\n  ' +
          n.toString().padLeft(4) + ' 点 -> ' +
          (med / 1000).toStringAsFixed(3).padLeft(7) + ' ms   ' +
          '轮廓点 ' + outN.toString().padLeft(5) + '   ' +
          '每点 ' + (med / n).toStringAsFixed(2) + ' us');
    }
    // ignore: avoid_print
    print(b.toString());

    // 轮廓点数其实受「笔长 / (size*smoothing)」控制，不受入参点数控制：
    // 每点太密会被 getStrokePoints 合并掉。下面按「笔长」重测。
    final StringBuffer d = StringBuffer('按笔长（size=4.2, smoothing=0.45）');
    for (final double len in <double>[40, 80, 160, 320, 640, 1280]) {
      final int n = (len / 3).round();
      final List<ui.Offset> pts = <ui.Offset>[
        for (int i = 0; i < n; i++) ui.Offset(i * 3.0, math.sin(i / 12) * 18),
      ];
      stroke(pts);
      final List<int> s2 = <int>[];
      for (int r = 0; r < 20; r++) {
        final Stopwatch sw = Stopwatch()..start();
        stroke(pts);
        sw.stop();
        s2.add(sw.elapsedMicroseconds);
      }
      s2.sort();
      d.write('\n  长 ' + len.toStringAsFixed(0).padLeft(5) + 'px（' +
          n.toString().padLeft(4) + ' 点）-> ' +
          (s2[s2.length ~/ 2] / 1000).toStringAsFixed(3).padLeft(7) + ' ms');
    }
    // ignore: avoid_print
    print(d.toString());

    // ── 2 一页 N 笔全量重算 + 光栅化（这才是掉帧的真凶）──────────
    double pageMs(int strokes, int pts) {
      final List<List<ui.Offset>> pg = <List<ui.Offset>>[
        for (int s = 0; s < strokes; s++)
          <ui.Offset>[
            for (int i = 0; i < pts; i++)
              ui.Offset(20 + i * 1.2, 20 + s * 20 + math.sin(i / 30 + s) * 6),
          ],
      ];
      for (final List<ui.Offset> s in pg) stroke(s);
      final Stopwatch sw = Stopwatch()..start();
      final ui.PictureRecorder r = ui.PictureRecorder();
      final ui.Canvas c = ui.Canvas(r);
      for (final List<ui.Offset> s in pg) {
        final List<ui.Offset> o = stroke(s);
        c.drawPath(ui.Path()..addPolygon(o, true),
            ui.Paint()..style = ui.PaintingStyle.fill);
      }
      r.endRecording().dispose();
      sw.stop();
      return sw.elapsedMicroseconds / 1000;
    }
    double polylineMs(int strokes, int pts) {
      final List<List<ui.Offset>> pg = <List<ui.Offset>>[
        for (int s = 0; s < strokes; s++)
          <ui.Offset>[
            for (int i = 0; i < pts; i++)
              ui.Offset(20 + i * 1.2, 20 + s * 20 + math.sin(i / 30 + s) * 6),
          ],
      ];
      final Stopwatch sw = Stopwatch()..start();
      final ui.PictureRecorder r = ui.PictureRecorder();
      final ui.Canvas c = ui.Canvas(r);
      for (final List<ui.Offset> s in pg) {
        final ui.Path path = ui.Path()..moveTo(s.first.dx, s.first.dy);
        for (final ui.Offset p in s) {
          path.lineTo(p.dx, p.dy);
        }
        c.drawPath(
            path,
            ui.Paint()
              ..style = ui.PaintingStyle.stroke
              ..strokeWidth = 2.0
              ..strokeCap = ui.StrokeCap.round);
      }
      r.endRecording().dispose();
      sw.stop();
      return sw.elapsedMicroseconds / 1000;
    }
    pageMs(30, 300);
    polylineMs(30, 300);
    final double fullMs = pageMs(30, 300);
    final double wideMs = pageMs(150, 300);
    final double baseMs = polylineMs(30, 300);
    // ignore: avoid_print
    print('满页全量重画（几何+光栅）：30 笔 轮廓=' +
        fullMs.toStringAsFixed(2) + 'ms  单线描边=' +
        baseMs.toStringAsFixed(2) + 'ms');
    // ignore: avoid_print
    print('满页全量重画：150 笔 轮廓=' + wideMs.toStringAsFixed(2) + 'ms');

    final List<List<ui.Offset>> page = <List<ui.Offset>>[
      for (int s = 0; s < 30; s++)
        <ui.Offset>[
          for (int i = 0; i < 300; i++)
            ui.Offset(20 + i * 1.2, 20 + s * 20 + math.sin(i / 30 + s) * 6),
        ],
    ];
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas c = ui.Canvas(rec);
    for (final List<ui.Offset> s in page) {
      c.drawPath(ui.Path()..addPolygon(stroke(s), true),
          ui.Paint()..style = ui.PaintingStyle.fill);
    }
    final ui.Picture pic = rec.endRecording();

    // ── 3 复用 Picture + 只算草稿 → 每帧增量 ──────────────────────
    final List<ui.Offset> scratch = page.first;
    final Stopwatch inc = Stopwatch()..start();
    for (int f = 0; f < 10; f++) {
      final ui.PictureRecorder r2 = ui.PictureRecorder();
      final ui.Canvas c2 = ui.Canvas(r2);
      c2.drawPicture(pic);
      final List<ui.Offset> o = stroke(<ui.Offset>[
        ...scratch.sublist(0, 240 + f * 6),
      ]);
      c2.drawPath(ui.Path()..addPolygon(o, true),
          ui.Paint()..style = ui.PaintingStyle.fill);
      r2.endRecording();
    }
    inc.stop();

    // ── 4 分配倍数 ─────────────────────────────────────────────
    const int sample = 300;
    final List<ui.Offset> sp = wave(sample, 320.0 / sample, 22, 0.4);
    final List<PointVector> pv = <PointVector>[
      for (final ui.Offset p in sp) PointVector(p.dx, p.dy, 0.85),
    ];
    final List<StrokePoint> sps = getStrokePoints(pv, options: kOpts);
    final List<ui.Offset> out = getStrokeOutlinePoints(sps, options: kOpts);
    // ignore: avoid_print
    print('分配：入参 ' + sample.toString() +
        ' 点 -> StrokePoint ' + sps.length.toString() +
        ' -> 轮廓 ' + out.length.toString() +
        '（约 ' + (out.length / sample).toStringAsFixed(1) + ' 倍）');
    // ignore: avoid_print
    print('一页 30 笔 x300 点 全量重算+光栅化: ' + fullMs.toStringAsFixed(2) + ' ms');
    // ignore: avoid_print
    print('复用 Picture + 只算草稿 每帧: ' +
        (inc.elapsedMicroseconds / 10000).toStringAsFixed(3) + ' ms');
  });
}