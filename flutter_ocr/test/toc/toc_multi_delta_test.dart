// 两套页码（多页码体系）：只测纯规则，不碰 OCR、不碰目录排版、不跑真书。
// 单差值路径由 toc_manual_fixture_test.dart 守着（delta=7 逐条 pageIndex == printPage+6）。
import 'package:flutter_ocr/toc/toc_page_map.dart';
import 'package:flutter_test/flutter_test.dart';

int _drops(List<int?> seq) {
  var n = 0;
  int? prev;
  for (final v in seq) {
    if (v == null) continue;
    if (prev != null && v < prev) n++;
    prev = v;
  }
  return n;
}

void main() {
  group('parsePageOffsetDeltas', () {
    test('单值 / 逗号 / 中文逗号 / 忽略垃圾 / 空', () {
      expect(parsePageOffsetDeltas('27'), <int>[27]);
      expect(parsePageOffsetDeltas('27, -12'), <int>[27, -12]);
      expect(parsePageOffsetDeltas('27， -12'), <int>[27, -12]);
      expect(parsePageOffsetDeltas(' 27, x, 15 '), <int>[27, 15]);
      expect(parsePageOffsetDeltas(''), <int>[]);
      expect(parsePageOffsetDeltas(',,'), <int>[]);
    });
  });

  group('mapPrintedPagesByRuns', () {
    test('没填差值 -> 全部不出页码', () {
      expect(
        mapPrintedPagesByRuns(<int?>[1, 2, 3], <int>[]),
        <int?>[null, null, null],
      );
    });
    test('单一线性页码（与单差值老路径口径一致）', () {
      expect(
        mapPrintedPagesByRuns(<int?>[1, 2, 3, 4, 5], <int>[7]),
        <int?>[8, 9, 10, 11, 12],
      );
    });
    test('回落一次 = 换体系：切到第二个差值', () {
      expect(
        mapPrintedPagesByRuns(<int?>[1, 2, 3, 1, 2, 3], <int>[27, 100]),
        <int?>[28, 29, 30, 101, 102, 103],
      );
    });
    test('没印刷页码的条目保持 null，且不消耗回落判定', () {
      expect(
        mapPrintedPagesByRuns(<int?>[1, null, 2, 1], <int>[5, 50]),
        <int?>[6, null, 7, 51],
      );
    });
    test('差值用完后再回落：clamp 到最后一个差值', () {
      expect(
        mapPrintedPagesByRuns(<int?>[5, 1, 9, 1, 2], <int>[10, 100]),
        <int?>[15, 101, 109, 101, 102],
      );
    });
    test('差值给错落到页书之外：置 null 让调用方丢掉', () {
      expect(
        mapPrintedPagesByRuns(<int?>[1, 2], <int>[-5]),
        <int?>[null, null],
      );
    });
  });

  group('orderForMultiDelta', () {
    test('两栏交错：排序后回落归零（不会误判成重启）', () {
      final raw = <int?>[];
      for (var i = 1; i <= 50; i++) {
        raw.add(i);
        raw.add(149 + i);
      }
      expect(_drops(raw), 49);
      final ordered = orderForMultiDelta<int?>(
        raw,
        (int? v) => v,
        (int? v) => const <int?>[],
        (int? v, List<int?> kids) => v,
      );
      expect(ordered.length, raw.length);
      expect(_drops(ordered), 0);
    });

    test('正文 1..200 + 附录 1..20：整段重启留在末尾，20 条全拿第二个差值', () {
      final raw = <int?>[
        for (var i = 1; i <= 200; i++) i,
        for (var i = 1; i <= 20; i++) i,
      ];
      final ordered = orderForMultiDelta<int?>(
        raw,
        (int? v) => v,
        (int? v) => const <int?>[],
        (int? v, List<int?> kids) => v,
      );
      expect(ordered.length, 220);
      expect(_drops(ordered), 1);
      final mapped = mapPrintedPagesByRuns(ordered, <int>[27, 100]);
      expect(mapped.length, 220);
      expect(mapped.first, 28);
      expect(mapped[199], 227);
      expect(mapped[200], 101);
      expect(mapped.last, 120);
    });
  });
}
