import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

class P {
  P(this.x, this.y, this.p);
  final double x, y, p;
}

List<P> write(int n, int seed) {
  final rnd = math.Random(seed);
  final out = <P>[];
  double x = 40, y = 200;
  for (int i = 0; i < n; i++) {
    x += 0.35 + rnd.nextDouble() * 0.1;
    y += math.sin(i * 0.07) * 0.9;
    final env = math.sin(math.pi * i / n);
    out.add(P(x + (rnd.nextDouble() - 0.5) * 0.3,
        y + (rnd.nextDouble() - 0.5) * 0.3, 0.06 + 0.94 * env));
  }
  return out;
}

/// 方案1：JSON，每点 {"x":..,"y":..,"p":..}
String asJson(List<P> pts) {
  final b = StringBuffer('[');
  for (int i = 0; i < pts.length; i++) {
    if (i > 0) b.write(',');
    b.write('{"x":' +
        pts[i].x.toStringAsFixed(2) + ',"y":' +
        pts[i].y.toStringAsFixed(2) + ',"p":' +
        pts[i].p.toStringAsFixed(3) + '}');
  }
  b.write(']');
  return b.toString();
}

/// 方案2：定点整数 + delta + 4bit 压力，未压缩
Uint8List asBinary(List<P> pts, {bool delta = true, bool packPressure = true}) {
  final out = BytesBuilder();
  out.add(<int>[0x01, 0x00]);
  out.add(<int>[pts.length & 0xFF, (pts.length >> 8) & 0xFF,
      (pts.length >> 16) & 0xFF, (pts.length >> 24) & 0xFF]);
  int px = 0, py = 0;
  for (final q in pts) {
    final xi = (q.x * 100).round();
    final yi = (q.y * 100).round();
    final dx = delta ? xi - px : xi;
    final dy = delta ? yi - py : yi;
    px = xi;
    py = yi;
    _writeVarint(out, _zigzag(dx));
    _writeVarint(out, _zigzag(dy));
    if (!packPressure) {
      out.add(<int>[(q.p * 255).round().clamp(0, 255)]);
    }
  }
  if (packPressure) {
    for (int i = 0; i < pts.length; i += 2) {
      final a = (pts[i].p * 15).round().clamp(0, 15);
      final b = i + 1 < pts.length
          ? (pts[i + 1].p * 15).round().clamp(0, 15)
          : 0;
      out.add(<int>[(a << 4) | b]);
    }
  }
  return out.toBytes();
}

int _zigzag(int v) => v >= 0 ? v * 2 : -v * 2 - 1;

void _writeVarint(BytesBuilder b, int v) {
  while (v >= 0x80) {
    b.add(<int>[(v & 0x7F) | 0x80]);
    v >>= 7;
  }
  b.add(<int>[v]);
}

List<int> zlib(List<int> data) => ZLibCodec(level: 9).encode(data);

String kb(int bytes) => (bytes / 1024).toStringAsFixed(1) + ' KB';

void main() {
  test('size', () {
    print('=== 单笔笔迹的体积（1000 个采样点，真实手写形态）===');
    final pts = write(1000, 42);
    final j = asJson(pts).codeUnits;
    print('  JSON               ' + kb(j.length).padLeft(9) +
        '   ← 现在唯一能想到的「先塞 JSON」做法');
    final raw = asBinary(pts, delta: false, packPressure: false);
    print('  定点+8bit压感       ' + kb(raw.length).padLeft(9));
    final d8 = asBinary(pts, delta: true, packPressure: false);
    print('  定点+delta+8bit     ' + kb(d8.length).padLeft(9));
    final d4 = asBinary(pts, delta: true, packPressure: true);
    print('  定点+delta+4bit压感 ' + kb(d4.length).padLeft(9));
    final z1 = zlib(d8);
    print('  ↑ + zlib(9)         ' + kb(z1.length).padLeft(9));
    final z2 = zlib(d4);
    print('  ↑ + zlib(9)         ' + kb(z2.length).padLeft(9) +
        '   ← 推荐');
    print('');
    print('=== 换算到一页（普通笔记页 30 笔 x 平均 200 点）===');
    final page = <int>[];
    for (int s = 0; s < 30; s++) {
      final sp = write(200, 100 + s);
      page.addAll(zlib(asBinary(sp, delta: true, packPressure: true)));
    }
    print('  30 笔/页           ' + kb(page.length).padLeft(9));
    print('');
    print('=== 300 页笔记本 ===');
    print('  300 页 x 30 笔       ' + kb(page.length * 300).padLeft(9));
    print('');
    print('=== 与内核现有点结构的对照（Offset = 16 字节）===');
    print('  List<Offset> 内存     ' + kb(1000 * 16).padLeft(9) + '  （1000 点）');
  });
}
