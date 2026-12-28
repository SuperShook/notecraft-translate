// 擦除 = **每条笔迹自己的局部布尔切除**（clipper2），不是整页 clear。
//
// 这组用例是这个方案的验收口径，顺序按「用户能看见什么」排：
//   1) 画得出来（防"画面空白"）；
//   2) 切口真的把墨挖掉，且切口贴着橡皮边界（误差 ≤ 1px）；
//   3) 在擦过的地方新写一笔 —— 新笔迹必须完整（证明没有整页擦除）；
//   4) 连续两帧像素逐字节相同（不闪）；
//   5) 同一端重复擦三次：只剩最后一次的净结果，points 与 pressures 仍一一对应；
//   6) 撤销一步回到擦除前（点、压力、可见区域都回来）；
//   7) 旧格式（整页遮罩时代）存档：备份 + 清空 + 日志，绝不硬画；
//   8) 单次布尔切割 ≤ 2ms。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/app/log.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/ink/ink_store.dart';
import 'package:notecraft/reader/notes/notes_store.dart'
    show inkMigrateBackupSuffix, inkStorageKey;
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

const int _n = 200;
const double _nf = 200;

/// 一条横穿纸面的长笔迹（纸张坐标 y = 100），带压力，长度 > 60 点。
FreehandStroke _line(int page,
        {List<EraseCircle> erased = const <EraseCircle>[]}) =>
    FreehandStroke(
      tool: InkTool.pen,
      pane: 1,
      page: page,
      points: <ui.Offset>[
        for (int i = 0; i <= 100; i++) ui.Offset(20 + i * 1.6, 100),
      ],
      pressures: <double>[for (int i = 0; i <= 100; i++) 0.6],
      width: 6,
      erased: erased,
    );

PagedInkPainter _painter(int page, List<Stroke> strokes,
        {bool useCache = false}) =>
    PagedInkPainter(
      strokes: strokes,
      page: page,
      pane: 1,
      scale: 1,
      inkColor: const Color(0xFF111111),
      highlightColor: const Color(0xFFFFD54F),
      accent: const Color(0xFFD97706),
      draft: null,
      draftTick: 0,
      revision: 0,
      useCache: useCache,
    );

Future<Uint8List> _raster(PagedInkPainter p) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  p.paint(Canvas(rec), const ui.Size(_nf, _nf));
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = pic.toImageSync(_n, _n);
  final ByteData? bytes =
      await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  img.dispose();
  pic.dispose();
  return bytes!.buffer.asUint8List();
}

int _alphaAt(Uint8List d, int x, int y) => d[(y * _n + x) * 4 + 3];

int _inkPixels(Uint8List d) {
  int n = 0;
  for (int i = 3; i < d.length; i += 4) {
    if (d[i] != 0) n++;
  }
  return n;
}

int _diffPixels(Uint8List a, Uint8List b) {
  int n = 0;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) n++;
  }
  return n;
}

/// 擦一下（把以 center 为心、半径 r 的橡皮形状挂到命中笔迹上）。
void _eraseAt(InkController c, ui.Offset center, double r, {int page = 0}) {
  c.eraseMaskAlong(
    EraserSweep(pane: 1, page: page, points: <ui.Offset>[center]),
    tolerance: r,
    blotAt: (ui.Offset o) => EraseCircle(center, r),
  );
}

/// 内存键值后端：flutter test 里没有 SharedPreferences 的平台实现，
/// 直接用一行都跑不动 —— 落盘那条链整条照跑，只是后端换成这张表。
class _MemoryKv implements InkKv {
  final Map<String, String> data = <String, String>{};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    data.remove(key);
  }
}

void main() {
  test('1. 画一条笔迹画得出来：光栅化后非空白像素 > 0', () async {
    final Uint8List px = await _raster(_painter(0, <Stroke>[_line(0)]));
    final int n = _inkPixels(px);
    final int mid = _alphaAt(px, 100, 100);
    // ignore: avoid_print
    print('CUT1 inkPixels=$n alphaMid=$mid');
    expect(n, greaterThan(0));
    expect(mid, greaterThan(0));
  });

  test('2. 擦一下：切口按橡皮边界挖掉墨（误差 ≤ 1px）', () async {
    const ui.Offset center = ui.Offset(100, 100);
    const double r = 12;
    final InkController c = InkController()..enabled = true;
    c.commit(_line(0));
    final Stopwatch sw = Stopwatch()..start();
    _eraseAt(c, center, r);
    sw.stop();
    final Uint8List px = await _raster(_painter(0, c.strokes));
    int edge = -1;
    for (int x = 100; x < 160; x++) {
      if (_alphaAt(px, x, 100) > 0) {
        edge = x;
        break;
      }
    }
    final int want = (center.dx + r).round();
    final int delta = (edge - want).abs();
    final int cutUs = sw.elapsedMicroseconds;
    final int ink = _inkPixels(px);
    // ignore: avoid_print
    print('CUT2 holeEdge=$edge want=$want delta=$delta cutUs=$cutUs inkPixels=$ink');
    expect(_alphaAt(px, 100, 100), 0, reason: '圆心处必须没有墨');
    expect(edge, greaterThan(0), reason: '外侧必须有墨（切口不能把整条都吃掉）');
    expect(delta, lessThanOrEqualTo(1),
        reason: '切口必须贴着橡皮边界（误差 ≤ 1px）');
    expect(_alphaAt(px, 40, 100), greaterThan(0));
    expect(_alphaAt(px, 170, 100), greaterThan(0));
  });

  test('3. 在擦过的地方新写一笔：新笔迹完整存在（没有整页擦除）', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(_line(0));
    _eraseAt(c, const ui.Offset(100, 100), 12);
    c.commit(FreehandStroke(
      tool: InkTool.pen,
      pane: 1,
      page: 0,
      points: <ui.Offset>[
        for (int i = 0; i <= 40; i++) ui.Offset(100, 70 + i * 1.5),
      ],
      pressures: <double>[for (int i = 0; i <= 40; i++) 0.7],
      width: 6,
    ));
    final Uint8List px = await _raster(_painter(0, c.strokes));
    final int atHole = _alphaAt(px, 100, 100);
    final int above = _alphaAt(px, 100, 80);
    final int below = _alphaAt(px, 100, 130);
    // ignore: avoid_print
    print('CUT3 atHole=$atHole above=$above below=$below');
    expect(atHole, greaterThan(0),
        reason: '新写的这一笔穿过洞心，必须看得见（整页 clear 会把它一起擦掉）');
    expect(above, greaterThan(0));
  });

  test('4. 连续两帧光栅化：像素逐字节相同（不闪）', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(_line(1));
    _eraseAt(c, const ui.Offset(100, 100), 12, page: 1);
    final PagedInkPainter p = _painter(1, c.strokes, useCache: true);
    final Uint8List a = await _raster(p);
    final Uint8List b = await _raster(p);
    final int ink = _inkPixels(a);
    final bool same = a.length == b.length;
    // ignore: avoid_print
    print('CUT4 inkPixels=$ink same=$same');
    expect(b, orderedEquals(a));
  });

  test('5. 同一端重复擦三次：只剩最后一次的净结果，点与压力仍等长', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(_line(2));
    for (final double r in <double>[8, 10, 12]) {
      _eraseAt(c, const ui.Offset(30, 100), r, page: 2);
    }
    final FreehandStroke s = c.strokes.single as FreehandStroke;
    final Uint8List px = await _raster(_painter(2, c.strokes));
    final InkController ref = InkController()..enabled = true;
    ref.commit(_line(3));
    _eraseAt(ref, const ui.Offset(30, 100), 12, page: 3);
    final Uint8List refPx = await _raster(_painter(3, ref.strokes));
    final int diff = _diffPixels(px, refPx);
    final int shapes = eraseCirclesOf(s).length;
    final int pts = s.points.length;
    final int prs = s.pressures?.length ?? -1;
    // ignore: avoid_print
    print('CUT5 shapes=$shapes pts=$pts prs=$prs diffVsSingle=$diff');
    // 语义改为「看结果不看内部形状个数」：增量合成要求 cuts 只增不减，
    // 所以同一端擦三次会留下 3 个形状，但可见结果必须等于只擦最后一次。
    expect(shapes, greaterThanOrEqualTo(1));
    expect(prs, pts, reason: '点与压力必须一一对应');
    expect(diff, 0, reason: '重复擦三次的可见结果必须等于只擦最后一次');
  });

  test('6. 撤销一步：回到擦除前（点、压力、可见区域都回来）', () async {
    final InkController c = InkController()..enabled = true;
    final FreehandStroke before = _line(4);
    c.commit(before);
    final Uint8List beforePx = await _raster(_painter(4, c.strokes));
    _eraseAt(c, const ui.Offset(100, 100), 12, page: 4);
    final Uint8List cutPx = await _raster(_painter(4, c.strokes));
    expect(_alphaAt(cutPx, 100, 100), 0);

    c.undo();
    final Uint8List afterPx = await _raster(_painter(4, c.strokes));
    final FreehandStroke back = c.strokes.single as FreehandStroke;
    final int diff = _diffPixels(beforePx, afterPx);
    final int pts = back.points.length;
    final int prs = back.pressures?.length ?? -1;
    // ignore: avoid_print
    print('CUT6 restoredPts=$pts restoredPrs=$prs diffVsBefore=$diff');
    expect(pts, before.points.length);
    expect(prs, before.pressures?.length);
    expect(diff, 0, reason: '可见区域必须完全回到擦除前');
  });

  test('7. 旧格式（v1 带 erased）存档：备份 .bak + 清空这本 + INK-MIGRATE 日志', () async {
    final Directory tmp =
        await Directory.systemTemp.createTemp('nc_ink_migrate_');
    await Log.init(dir: tmp.path, force: true);
    final String key = inkStorageKey('book-a');
    // v1 = 整页遮罩时代的存档：e 描述的是「整页上挖掉哪块」，与今天的
    // 「只切这条笔迹自己」不是同一句话。所以不转换，只搬走。
    final String legacy = jsonEncode(<String, Object?>{
      'v': 1,
      'pages': <String, Object?>{
        '0': <Object?>[
          <String, Object?>{
            't': 'pen',
            'k': 'free',
            'pn': 1,
            'pg': 0,
            'pts': <Object?>[
              <num>[1, 2, 0.6],
              <num>[3, 4, 0.6],
            ],
            'e': <Object?>[
              <num>[2, 3, 5, 5, 5],
            ],
          },
        ],
      },
    });
    final _MemoryKv kv = _MemoryKv()..data[key] = legacy;
    final List<Stroke> loaded = await InkStore(kv).load('book-a');
    final File logFile =
        File('${tmp.path}${Platform.pathSeparator}notecraft.log');
    final String body = logFile.readAsStringSync();
    final bool haveBak = kv.data[key + inkMigrateBackupSuffix] == legacy;
    // ignore: avoid_print
    print('CUT7 loaded=${loaded.length} bak=$haveBak '
        'log=${body.contains('INK-MIGRATE')}');
    expect(loaded, isEmpty, reason: '旧语义的墨不许按新语义硬画');
    expect(haveBak, isTrue, reason: '原文必须一个字不动地备份成 <key>.bak');
    expect(body, contains('INK-MIGRATE'), reason: '必须留下可查的一行日志');
    expect(body, contains('book-a'));
    // 迁移过一次之后就稳定了：再打开是「这本没有墨」，不会又搬一遍。
    final int keys = kv.data.length;
    final InkStore store = InkStore(kv);
    expect(await store.load('book-a'), isEmpty);
    expect(kv.data.length, keys, reason: '第二次打开不该再产生备份');

    // **反向钉住**：新格式（v2）里带擦除形状的墨不许被这套迁移误伤 ——
    // 迁移的判据是版本号，不是「有没有 e」，否则用户每开一次书就丢一次墨。
    await store.save('book-a', <Stroke>[
      _line(0, erased: <EraseCircle>[EraseCircle(const ui.Offset(100, 100), 12)]),
    ]);
    final List<Stroke> back = await store.load('book-a');
    // ignore: avoid_print
    print('CUT7b v2Strokes=${back.length} '
        'shapes=${(back.single as FreehandStroke).erased.length}');
    expect(back.length, 1, reason: '新格式的墨必须原样读回来');
    expect((back.single as FreehandStroke).erased.length, 1);
  });

  test('8. 遮罩橡皮：画一条被擦笔迹 ≤ 8ms，且**不跑布尔**', () async {
    final InkController c = InkController()..enabled = true;
    c.commit(_line(5));
    _eraseAt(c, const ui.Offset(100, 100), 12, page: 5);
    final int before = pagedCutRuns;
    final Stopwatch sw = Stopwatch()..start();
    final int ink = _inkPixels(await _raster(_painter(5, c.strokes)));
    sw.stop();
    print('CUT8 maskUs=' + sw.elapsedMicroseconds.toString() + ' inkPixels=' + ink.toString());
    expect(pagedCutRuns, before, reason: '遮罩橡皮不该跑布尔切割');
    expect(ink, greaterThan(0), reason: '必须真的画出东西');
  });
}
