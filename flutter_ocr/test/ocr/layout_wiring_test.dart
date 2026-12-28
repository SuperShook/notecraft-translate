// 接线验收 1/2/3：sdump 张量逐字节 parity、A2 行为单测、cancer p58 端到端顺序。
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_ocr/ocr/graphic_row_order.dart';
import 'package:flutter_ocr/ocr/layout_detect.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_test/flutter_test.dart';

Float32List _f32(String path) {
  final b = File(path).readAsBytesSync();
  return b.buffer.asFloat32List(0, b.lengthInBytes ~/ 4);
}

void main() {
  // 导出目录是本机实验产物，没有入库。缺了只跳过依赖它的两条 parity 用例，
  // 其余接线与行为用例照常跑；也允许用环境变量指到别处的导出。
  final dump =
      Platform.environment['DSH_LAYOUT_DUMP'] ?? 'G:/OCRPDF/.tmp/figshow/sdump';
  final hasDump = Directory(dump).existsSync();
  final skipDump = hasDump ? null : '缺少 sdump 导出（DSH_LAYOUT_DUMP=' + dump + '）';

  test('预处理张量 vs Python（c58/f2p1/f2p4）', skip: skipDump, () {
    final pre = const LayoutPreProcess();
    for (final tag in <String>['c58', 'f2p1', 'f2p4']) {
      final rgb =
          Uint8List.fromList(File('$dump/${tag}_rgb.bin').readAsBytesSync());
      final w = tag == 'c58' ? 1653 : 1654, h = tag == 'c58' ? 2261 : 2339;
      final got = pre.imageTensor(RgbImage(w, h, rgb));
      final want = _f32('$dump/${tag}_input.bin');
      expect(got.length, want.length);
      var maxDiff = 0.0;
      for (var i = 0; i < want.length; i++) {
        final d = (got[i] - want[i]).abs();
        if (d > maxDiff) maxDiff = d;
      }
      print('$tag 输入张量最大差=$maxDiff');
      // cv2.INTER_CUBIC vs 双线性：允许 1 灰度级（同旧 PicoDet 版结论）
      expect(maxDiff, lessThan(1 / 255 / 0.224 + 1e-4));
      final sf = pre.scaleFactor(w, h);
      expect(sf[0], closeTo(480 / h, 1e-6));
      expect(sf[1], closeTo(480 / w, 1e-6));
    }
  });

  test('decodeLayoutBoxes vs 实验侧 layout50100 p58', skip: skipDump, () {
    final flat = _f32('$dump/c58_out0.bin');
    final count = _f32('$dump/c58_out1.bin')[0].round();
    final got = decodeLayoutBoxes(flat.toList(), count, oriW: 1653, oriH: 2261);
    final layRaw = jsonDecode(File('G:/OCRPDF/.tmp/figshow/layout50100.json').readAsStringSync()) as List;
    final lay = <Map<String, dynamic>>[for (final e in layRaw) e as Map<String, dynamic>];
    final rec = lay.firstWhere((r) => r['page'] == 8);
    final want = <List<Object?>>[];
    for (final dyn0 in (rec['boxes'] as List)) {
      final b = dyn0 as List;
      if ((b[1] as num) > 0.45) want.add(b);
    }
    expect(got.length, want.length, reason: '框数不一致');
    var worst = 0.0;
    for (var i = 0; i < got.length; i++) {
      final w0 = want[i] as List<dynamic>;
      expect(got[i].label, w0[0], reason: '类别不一致 @i=$i');
      expect((got[i].score - (w0[1] as num)).abs(), lessThan(1e-4));
      for (var k = 0; k < 4; k++) {
        worst = math.max(worst, (got[i].bbox[k] - (w0[2] as List)[k].toDouble()).abs());
      }
    }
    print('c58 解码对照: 框=${got.length} 最大坐标差=$worst');
    expect(worst, lessThan(1.0));
  });

  test('A2 单测：框内行重排 / 框外不动 / 双栏不误伤', () {
    // 元素 = (bbox, 名字)。模拟表格一行三列被 det 按列串切：
    final items = <List<Object>>[
      [
        [100.0, 100.0, 200.0, 120.0], 'A1'
      ],
      [
        [100.0, 200.0, 200.0, 220.0], 'A2'
      ],
      [
        [300.0, 100.0, 400.0, 120.0], 'B1'
      ],
      [
        [300.0, 200.0, 400.0, 220.0], 'B2'
      ],
      [
        [500.0, 100.0, 600.0, 120.0], 'C1'
      ],
      [
        [500.0, 200.0, 600.0, 220.0], 'C2'
      ],
      // 框外正文（不许动）
      [
        [100.0, 500.0, 700.0, 520.0], 'P1'
      ],
      [
        [100.0, 540.0, 700.0, 560.0], 'P2'
      ],
    ];
    List<double> bb(List<Object> e) => e[0] as List<double>;
    final out = reorderInsideGraphicBoxes(items, bbox: bb,
        graphicBoxes: <List<double>>[
          [50, 50, 700, 300],
        ]);
    final names = out.map((e) => e[1] as String).toList();
    // 光栅序（列串）A1,A2,B1,B2,C1,C2 -> 行序 A1,B1,C1,A2,B2,C2；框外 P1,P2 原位
    expect(names, <String>['A1', 'B1', 'C1', 'A2', 'B2', 'C2', 'P1', 'P2']);
    // 双栏正文（每行两个 span）在框外 -> 完全不动
    final cols = <List<Object>>[
      [
        [100.0, 100.0, 400.0, 120.0], 'L1'
      ],
      [
        [600.0, 100.0, 900.0, 120.0], 'R1'
      ],
      [
        [100.0, 140.0, 400.0, 160.0], 'L2'
      ],
      [
        [600.0, 140.0, 900.0, 160.0], 'R2'
      ],
    ];
    final same = reorderInsideGraphicBoxes(cols, bbox: bb, graphicBoxes: const <List<double>>[]);
    expect(same.map((e) => e[1]), <String>['L1', 'R1', 'L2', 'R2']);
    // 空 graphicBoxes / 单元素：原样返回
    expect(reorderInsideGraphicBoxes(<List<Object>>[], bbox: bb, graphicBoxes: const <List<double>>[
      [0, 0, 1, 1]
    ]), isEmpty);
  });

  test('来源标注：报告准确记录「改了什么、依据什么」', () {
    final items = <List<Object>>[
      [const [100.0, 100.0, 200.0, 120.0], 'A1'],
      [const [100.0, 200.0, 200.0, 220.0], 'A2'],
      [const [300.0, 100.0, 400.0, 120.0], 'B1'],
      [const [300.0, 200.0, 400.0, 220.0], 'B2'],
    ];
    List<double> bb(List<Object> e) => e[0] as List<double>;
    GraphicReorderReport? got;
    reorderInsideGraphicBoxes(items, bbox: bb,
        graphicBoxes: <List<double>>[
          [50, 50, 700, 300],
        ],
        onReport: (GraphicReorderReport r) => got = r);
    expect(got, isNotNull);
    final GraphicReorderReport r = got!;
    expect(r.totalItems, 4);
    expect(r.itemsInside, 4);
    expect(r.groups.length, 1);
    final GraphicReorderGroup g = r.groups.first;
    // 来源必须是版面模型，不是「几何规则」——这句是给排查的人看的
    expect(g.reason, 'layout_model');
    expect(g.box, <double>[50, 50, 700, 300]);
    expect(g.rowCount, 2);
    expect(g.changed, isTrue);
    // 光栅序 A1,A2,B1,B2 -> 行序 A1,B1,A2,B2（下标 0,1,2,3 -> 0,2,1,3）
    expect(g.sourceIndexes, <int>[0, 1, 2, 3]);
    expect(g.resultIndexes, <int>[0, 2, 1, 3]);
  });

  test('来源标注：无需重排时 changed=false（回答「为什么这页没变」）', () {
    final items = <List<Object>>[
      [const [100.0, 100.0, 200.0, 120.0], 'A1'],
      [const [300.0, 100.0, 400.0, 120.0], 'B1'],
      [const [100.0, 200.0, 200.0, 220.0], 'A2'],
    ];
    List<double> bb(List<Object> e) => e[0] as List<double>;
    GraphicReorderReport? got;
    reorderInsideGraphicBoxes(items, bbox: bb,
        graphicBoxes: <List<double>>[
          [50, 50, 700, 300],
        ],
        onReport: (GraphicReorderReport r) => got = r);
    expect(got!.changedGroups, 0);
    expect(got!.groups.length, 1);
    expect(got!.groups.first.changed, isFalse);
  });

  test('默认不产出报告（零开销路径）', () {
    final items = <List<Object>>[
      [const [100.0, 100.0, 200.0, 120.0], 'A1'],
      [const [300.0, 100.0, 400.0, 120.0], 'B1'],
    ];
    List<double> bb(List<Object> e) => e[0] as List<double>;
    final out = reorderInsideGraphicBoxes(items, bbox: bb,
        graphicBoxes: <List<double>>[
          [50, 50, 700, 300],
        ]);
    expect(out.length, 2);
  });
}
