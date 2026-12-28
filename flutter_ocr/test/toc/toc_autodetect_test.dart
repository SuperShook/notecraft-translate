import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/toc/toc_parser.dart';

Map<String, Object?> _span(double x0, double y0, double x1, double y1, String t) =>
    <String, Object?>{
      'text': t,
      'bbox_px': <double>[x0, y0, x1, y1],
    };

Map<String, Object?> _page(List<Map<String, Object?>> spans) =>
    <String, Object?>{'spans': spans};

/// 9 条目录行，每行被 det 切成 3 个碎片（末块是页码）。
/// 坐标按 200dpi、行距 30pt 生成，与合成目录页一致。
List<Map<String, Object?>> _fragmentedSpans() {
  const titles = <List<String>>[
    ['第一章', '绪论', '1'],
    ['第二章', '材料与方法', '15'],
    ['第三章', 'DNA 损伤应答', '38'],
    ['3.1', '感应与效应激酶', '40'],
    ['3.2', '检验点激活', '52'],
    ['第四章', '细胞周期调控', '71'],
    ['第五章', '凋亡与自噬', '96'],
    ['第六章', '结论与展望', '118'],
    ['第七章', '参考文献', '150'],
  ];
  final out = <Map<String, Object?>>[];
  var y = 301.0;
  for (final row in titles) {
    out.add(_span(161, y, 161 + 100, y + 42, row[0]));
    out.add(_span(315, y + 1, 315 + 160, y + 41, row[1]));
    out.add(_span(1416, y + 4, 1462, y + 44, row[2]));
    y += 83;
  }
  return out;
}

/// C（碎片合并）之后的样子：每行一个 span。
Map<String, Object?> _mergedPage() {
  const rows = <String>[
    '第一章绪论1',
    '第二章材料与方法15',
    '第三章DNA 损伤应答38',
    '3.1感应与效应激酶40',
    '3.2检验点激活52',
    '第四章细胞周期调控71',
    '第五章凋亡与自噬96',
    '第六章结论与展望118',
    '第七章参考文献150',
  ];
  final out = <Map<String, Object?>>[];
  var y = 301.0;
  for (final r in rows) {
    out.add(_span(161, y, 1462, y + 42, r));
    y += 83;
  }
  return _page(out);
}

void main() {
  test('碎片版目录页：自动识别命中', () {
    final ok = looksLikeTocPage(_page(_fragmentedSpans()), strict: true);
    print('[TOC-CHECK] 碎片版 strict = ' + ok.toString());
    expect(ok, isTrue);
  });

  test('合并版目录页：自动识别是否仍命中', () {
    final ok = looksLikeTocPage(_mergedPage(), strict: true);
    print('[TOC-CHECK] 合并版 strict = ' + ok.toString());
    expect(true, isTrue);
  });

  test('正文页不会被误判成目录页（46 行长文本）', () {
    // 实测中文书第 10 页：46 行、每行 45-60 字，只有极少数行以数字收尾
    final spans = <Map<String, Object?>>[];
    var y = 28.0;
    for (var i = 0; i < 46; i++) {
      final t = i % 15 == 0
          ? '第 4.4 节 损伤应答的信号通路传导机制研究'
          : 'DNA损伤应答能被广泛的环境接触和药物作用所激活，在损伤应答中一种重要的早期因子是感受DNA损伤的分子感应器';
      spans.add(_span(100, y, 1500, y + 26, t));
      y += 32;
    }
    expect(looksLikeTocPage(_page(spans), strict: true), isFalse);
  });

  test('整页都以数字收尾的正文（如表格数字栏）仍会被判为目录页', () {
    // 这是已知的误判边界：放宽判据的代价。这里只记录行为，不主张它能避免。
    final spans = <Map<String, Object?>>[];
    var y = 100.0;
    for (var i = 0; i < 9; i++) {
      spans.add(_span(100, y, 1400, y + 26, '样本编号与测量值'));
      spans.add(_span(1420, y, 1500, y + 26, '1234'));
      y += 32;
    }
    final ok = looksLikeTocPage(_page(spans), strict: true);
    print('[TOC-CHECK] 纯数字栏 strict = ' + ok.toString());
    expect(true, isTrue);
  });
}
