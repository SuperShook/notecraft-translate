// V2 基准驱动：把 <V2BENCH_DIR>/<slug>/spans.json 喂给 V2 解析器，写回
// v2.json / v2_faithful.json / v2_p1.json 供 .build/v2_bench.py 对账。
//
// 未设置 V2BENCH_DIR 时整组跳过（正常 flutter test 不受影响）。用法：
//   V2BENCH_DIR=G:/OCRPDF/.tmp/v2bench flutter test test/toc/v2_bench_test.dart
// 数据由 .build/v2_bench.py dump 生成（渲染目录页 + RapidOCR）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/toc/toc_parse_v2.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> run(
  String root,
  String slug,
  bool sepPageNum, {
  bool firstPageOnly = false,
}) {
  final raw =
      jsonDecode(File('$root/$slug/spans.json').readAsStringSync())
          as List<dynamic>;
  final pages = <Map<String, dynamic>>[];
  for (final p in raw) {
    if (p is Map) pages.add(Map<String, dynamic>.from(p));
    if (firstPageOnly) break;
  }
  final roots = parseTocPagesV2(pages, sepPageNum: sepPageNum);
  final flat = flattenTocEntries(roots);
  return <String, Object?>{
    'pages': pages.length,
    'roots': roots.length,
    'entries': <Map<String, Object?>>[
      for (final e in flat)
        <String, Object?>{
          'title': e.title,
          'print_page': e.printPage,
          'raw_page': e.rawPageNum,
          'level': e.levelHint,
          'num': e.num,
        },
    ],
  };
}

void main() {
  final root = Platform.environment['V2BENCH_DIR'];
  test('v2 bench driver', () {
    for (final slug in const <String>['book1', 'book2', 'book3']) {
      if (!File('$root/$slug/spans.json').existsSync()) continue;
      for (final entry in <String, bool>{
        'v2.json': true, // 默认：含斜线页码兜底
        'v2_faithful.json': false, // 纯照搬源码
        'v2_p1.json': true, // 只解析首页（旧基线口径）
      }.entries) {
        final out = run(
          root!,
          slug,
          entry.value,
          firstPageOnly: entry.key == 'v2_p1.json',
        );
        File('$root/$slug/' + entry.key).writeAsStringSync(
          const JsonEncoder.withIndent(' ').convert(out),
        );
      }
    }
  }, skip: root == null ? '未设置 V2BENCH_DIR（基准数据目录）' : false);
}
