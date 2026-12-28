import 'dart:typed_data';
import 'dart:ui' show Color, Offset;

import '../tools/ink_model.dart';

/// 页文件格式 v1（一页一个文件）。坐标为 int16（×100，0.01pt），压力 uint8。
const int kPageFileVersion = 2;
const int kCoordScale = 100;

Int16List _readInt16s(ByteData d, int byteOffset, int count) {
  final Int16List out = Int16List(count);
  for (int i = 0; i < count; i++) {
    out[i] = d.getInt16(byteOffset + i * 2, Endian.little);
  }
  return out;
}

Uint8List encodePage(int page, List<FreehandStroke> strokes) {
  final BytesBuilder b = BytesBuilder();
  final ByteData head = ByteData(8);
  head.setUint8(0, kPageFileVersion);
  head.setUint8(1, 0);
  head.setUint16(2, strokes.length, Endian.little);
  head.setInt32(4, page, Endian.little);
  b.add(head.buffer.asUint8List());
  for (final FreehandStroke s in strokes) {
    final int n = s.points.length;
    final ByteData h = ByteData(16);
    h.setUint8(0, s.tool.index);
    h.setUint8(1, s.pressures == null ? 0 : 1);
    h.setUint8(2, s.isEraserTrace ? 1 : 0);
    // 第 3 字节原是保留位、恒为 0；现用作笔刷快照编号（0 = 旧档 / 圆珠笔）。
    // 不改 kPageFileVersion：老文件这一位就是 0，读出来天然得到 legacy 笔刷。
    h.setUint8(3, s.brushId.clamp(0, 255));
    h.setInt32(4, ((s.width ?? 2) * kCoordScale).round(), Endian.little);
    h.setUint32(8, (s.color?.toARGB32() ?? 0xFF000000), Endian.little);
    h.setUint16(12, n, Endian.little);
    h.setUint16(14, s.erased.length, Endian.little);
    b.add(h.buffer.asUint8List());
    final Int16List xy = Int16List(n * 2);
    for (int i = 0; i < n; i++) {
      xy[i * 2] = (s.points[i].dx * kCoordScale).round();
      xy[i * 2 + 1] = (s.points[i].dy * kCoordScale).round();
    }
    b.add(xy.buffer.asUint8List());
    final List<double>? pr = s.pressures;
    if (pr != null) {
      final Uint8List pb = Uint8List(n);
      for (int i = 0; i < n; i++) {
        pb[i] = (pr[i].clamp(0.0, 1.0) * 255).round();
      }
      b.add(pb);
    }
    final Int16List mk = Int16List(s.erased.length * 5);
    for (int i = 0; i < s.erased.length; i++) {
      final EraseCircle e = s.erased[i];
      mk[i * 5] = (e.center.dx * kCoordScale).round();
      mk[i * 5 + 1] = (e.center.dy * kCoordScale).round();
      mk[i * 5 + 2] = (e.halfW * kCoordScale).round();
      mk[i * 5 + 3] = (e.halfH * kCoordScale).round();
      mk[i * 5 + 4] = (e.corner * kCoordScale).round();
    }
    b.add(mk.buffer.asUint8List());
    // 橡皮轨迹（v2 起）：uint16 条数 + 每条 [int32 宽度 | uint16 点数 | int16 xy[]]
    final ByteData tc = ByteData(2)..setUint16(0, s.traces.length, Endian.little);
    b.add(tc.buffer.asUint8List());
    for (final EraseTrace t in s.traces) {
      final ByteData th = ByteData(6);
      th.setInt32(0, (t.width * kCoordScale).round(), Endian.little);
      th.setUint16(4, t.points.length, Endian.little);
      b.add(th.buffer.asUint8List());
      final Int16List txy = Int16List(t.points.length * 2);
      for (int i = 0; i < t.points.length; i++) {
        txy[i * 2] = (t.points[i].dx * kCoordScale).round();
        txy[i * 2 + 1] = (t.points[i].dy * kCoordScale).round();
      }
      b.add(txy.buffer.asUint8List());
    }
  }
  return b.toBytes();
}

List<FreehandStroke> decodePage(Uint8List bytes, {required int page, required String bookKey, required int pane}) {
  final ByteData d = ByteData.sublistView(bytes);
  final int ver = d.getUint8(0);
  if (ver != 1 && ver != kPageFileVersion) return <FreehandStroke>[];
  final int count = d.getUint16(2, Endian.little);
  int at = 8;
  final List<FreehandStroke> out = <FreehandStroke>[];
  for (int k = 0; k < count; k++) {
    final int tool = d.getUint8(at);
    final bool hasP = d.getUint8(at + 1) == 1;
    final bool trace = d.getUint8(at + 2) == 1;
    final int brushId = d.getUint8(at + 3);
    final double w = d.getInt32(at + 4, Endian.little) / kCoordScale;
    final int color = d.getUint32(at + 8, Endian.little);
    final int n = d.getUint16(at + 12, Endian.little);
    final int m = d.getUint16(at + 14, Endian.little);
    at += 16;
    final Int16List xyv = _readInt16s(d, at, n * 2);
    at += n * 4;
    final List<Offset> pts = <Offset>[
      for (int i = 0; i < n; i++)
        Offset(xyv[i * 2] / kCoordScale, xyv[i * 2 + 1] / kCoordScale),
    ];
    List<double>? pr;
    if (hasP) {
      final Uint8List pb = Uint8List.sublistView(bytes, at, at + n);
      pr = <double>[for (int i = 0; i < n; i++) pb[i] / 255];
      at += n;
    }
    final Int16List mkv = _readInt16s(d, at, m * 5);
    final List<EraseCircle> masks = <EraseCircle>[
      for (int i = 0; i < m; i++)
        EraseCircle(
          Offset(mkv[i * 5] / kCoordScale, mkv[i * 5 + 1] / kCoordScale),
          mkv[i * 5 + 2] / kCoordScale,
          halfH: mkv[i * 5 + 3] / kCoordScale,
          corner: mkv[i * 5 + 4] / kCoordScale,
        ),
    ];
    at += m * 10;
    // 橡皮轨迹（v2 起）。旧文件没有这一段，读到就是空的。
    final List<EraseTrace> traces = <EraseTrace>[];
    if (ver >= 2) {
      final int tc = d.getUint16(at, Endian.little);
      at += 2;
      for (int i = 0; i < tc; i++) {
        final double tw = d.getInt32(at, Endian.little) / kCoordScale;
        final int pn = d.getUint16(at + 4, Endian.little);
        at += 6;
        final Int16List tv = _readInt16s(d, at, pn * 2);
        at += pn * 4;
        traces.add(EraseTrace(<Offset>[
          for (int j = 0; j < pn; j++)
            Offset(tv[j * 2] / kCoordScale, tv[j * 2 + 1] / kCoordScale),
        ], tw));
      }
    }
    out.add(FreehandStroke(
      tool: InkTool.values[tool],
      pane: pane,
      page: page,
      bookKey: bookKey,
      width: w,
      color: Color(color),
      brushId: brushId,
      points: pts,
      pressures: pr,
      erased: masks,
      traces: traces,
      isEraserTrace: trace,
    ));
  }
  return out;
}
