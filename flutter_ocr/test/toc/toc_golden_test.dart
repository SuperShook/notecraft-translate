// 用真书 golden 数据做断言：数据来自 .tmp/book_rapid/（Python 侧已验证的输出）。
// 找不到 golden（比如在别的机器上跑）时整组跳过，不会把 flutter test 拖红。
//
// 覆盖的是不依赖 pdfium 的那半条链：真 spans -> findTocPages -> parseTocPage
// -> calibrateOffset，以及 golden 树自身的结构自洽性。读 outline 那半条链需要
// pdfium + 70 MB 原书，只有同时给出 PDFIUM_DLL 环境变量时才跑（见最后一条）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// 从当前目录往上找 golden，返回 (spans.json, toc.json)，找不到返回 null。
({String spans, String golden})? locateGolden() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    final spans = p.join(dir.path, '.tmp', 'book_rapid', 'spans.json');
    final golden = p.join(dir.path, '.tmp', 'book_rapid', 'toc.json');
    if (File(spans).existsSync() && File(golden).existsSync()) {
      return (spans: spans, golden: golden);
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}

List<Map<String, Object?>> flattenGolden(List<Object?> tree) {
  final out = <Map<String, Object?>>[];
  void walk(List<Object?> nodes) {
    for (final n in nodes) {
      final m = n as Map<String, Object?>;
      out.add(m);
      walk((m['children'] as List?) ?? const <Object?>[]);
    }
  }

  walk(tree);
  return out;
}

void main() {
  final goldenPaths = locateGolden();
  final skip = goldenPaths == null
      ? '缺少 golden：.tmp/book_rapid/{spans,toc}.json'
      : false;

  group('golden 树结构自洽', () {
    test('151 个节点，level 从 1 起且不跳级，print_page = page - offset', () {
      final golden =
          jsonDecode(File(goldenPaths!.golden).readAsStringSync())
              as Map<String, Object?>;
      final info = golden['info'] as Map<String, Object?>;
      final tree = golden['tree'] as List<Object?>;
      final flat = flattenGolden(tree);
      expect(flat.length, 151);
      expect(info['total'], 151);
      expect(info['source'], 'outline');

      final offset = info['offset'] as int;
      var level1 = 0;
      for (final n in flat) {
        final level = n['level'] as int;
        final page = n['page'] as int?;
        final printPage = n['print_page'] as int?;
        expect(level, greaterThanOrEqualTo(1));
        expect(level, lessThanOrEqualTo(6));
        if (level == 1) level1++;
        // Python 的 nodes_from_outline：pp = page - offset（两者都有值时才补）
        if (page != null && page != 0) {
          expect(printPage, page - offset);
        } else {
          expect(printPage, isNull);
        }
      }
      expect(level1, greaterThan(0));
      // 树的 level 单调约束：父节点 level 一定小于子节点
      void checkChildren(List<Object?> nodes, int parentLevel) {
        for (final raw in nodes) {
          final n = raw as Map<String, Object?>;
          expect(n['level'] as int, greaterThan(parentLevel));
          checkChildren(
            (n['children'] as List?) ?? const <Object?>[],
            n['level'] as int,
          );
        }
      }

      checkChildren(tree, 0);
    });
  }, skip: skip);

  group('真 spans 上的目录页解析与校准', () {
    test('toc 页条目 143 条、带页码 131 条，校准出 offset=12 置信度 0.702', () {
      final spansRaw = jsonDecode(
        File(goldenPaths!.spans).readAsStringSync(),
      ) as List<dynamic>;
      final spansByPage = spansRaw.cast<Map<String, Object?>>();
      expect(spansByPage.length, 348);

      final tocPages = findTocPages(spansByPage);
      expect(tocPages, isNotEmpty);

      final entries = <TocEntry>[];
      for (final pi in tocPages) {
        entries.addAll(parseTocPage(spansByPage[pi]));
      }
      expect(entries.length, 143);
      expect(entries.where((e) => e.printPage != null).length, 131);

      // 用 golden 树反推扁平 outline（level 已是清洗后的连续层级，
      // clean_outline 对它应当是幂等的）。
      final golden =
          jsonDecode(File(goldenPaths.golden).readAsStringSync())
              as Map<String, Object?>;
      final flat = flattenGolden(golden['tree'] as List<Object?>);
      final outline = flat
          .map(
            (n) => TocNode(
              n['title'] as String,
              n['level'] as int,
              page: n['page'] as int?,
            ),
          )
          .toList();
      expect(cleanOutline(outline).length, outline.length);

      final c = calibrateOffset(outline, entries);
      expect(c.offset, 12);
      // 原始置信度是 92/131 = 0.702290…，info 里才是 round(.,3)=0.702。
      expect(c.confidence, closeTo(92 / 131, 1e-9));
      expect(double.parse(c.confidence.toStringAsFixed(3)), 0.702);
      expect(c.matched, 131);
    });
  }, skip: skip);

  group('端到端（需 PDFIUM_DLL + 70 MB 原书）', () {
    const book = r'C:\Users\THEST\Desktop\测试书籍\13714841_高等微积分教程_下_多元函数微积分与级数_章纪民，闫浩，刘智新编著_清华大学出版社_2015_9787302394181.pdf';
    test('extractToc 逐节点等于 golden', () {
      final spansRaw = jsonDecode(
        File(goldenPaths!.spans).readAsStringSync(),
      ) as List<dynamic>;
      final spansByPage = spansRaw.cast<Map<String, Object?>>();
      final golden =
          jsonDecode(File(goldenPaths.golden).readAsStringSync())
              as Map<String, Object?>;

      final r = extractToc(book, spansByPage: spansByPage);
      expect(r.info, golden['info']);
      final tree = r.roots.map((n) => n.toJson()).toList();
      // 逐节点深比较：直接比 JSON 结构，title/level/page/print_page/children 全等。
      expect(jsonEncode(tree), jsonEncode(golden['tree']));
    });
  }, skip: (skip != false || Platform.environment['PDFIUM_DLL'] == null)
      ? '需要 PDFIUM_DLL 环境变量与 70 MB 原书'
      : false);
}
