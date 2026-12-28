import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/retain_line_layout.dart';
import 'package:flutter_ocr/ocr/translate/retain_text_metrics.dart';

// 黄金来自 Node 原库 measurer.layout（.tmp/golden_lines.js / .tmp/golden_lines_punct.js）：
// fontSize 10, lineHeight 1.25, align justify, firstLineIndent 0, hangingIndent 0。
void main() {
  const String unit = '本研究采用合成数据分析冲击波在水中的传播并比较测量结果与数值模拟之间的差异。';
  late RetainFontMetrics fm;
  setUpAll(() {
    fm = retainFontMetricsFromJson(
      File(
        'test/ocr/fixtures/fonts/source-han-serif-sc-regular.json',
      ).readAsStringSync(),
    );
  });

  void check(RetainLineLayout r, List<List<Object>> exp) {
    expect(r.lines.length, exp.length);
    for (var i = 0; i < exp.length; i++) {
      final l = r.lines[i];
      expect(l.start, exp[i][0], reason: 'line $i start');
      expect(l.end, exp[i][1], reason: 'line $i end');
      expect(
        l.width,
        closeTo(exp[i][2] as double, 1e-6),
        reason: 'line $i width',
      );
      expect(l.justified, exp[i][3], reason: 'line $i justified');
      expect(l.top, closeTo(exp[i][4] as double, 1e-9), reason: 'line $i top');
      expect(
        l.baseline,
        closeTo(exp[i][5] as double, 1e-9),
        reason: 'line $i baseline',
      );
    }
  }

  test(
    'a74：3 行 [0,29) 290 / [29,58) 290 / [58,74) 160，justify T/T/F，top/baseline 0/8.8 12.5/21.3 25/33.8',
    () {
      final String a74 = (unit * 4).substring(0, 74);
      final r = layoutLinesRetain(a74, fm, fontSize: 10, width: 294);
      check(r, <List<Object>>[
        <Object>[0, 29, 290.0, true, 0.0, 8.8],
        <Object>[29, 58, 290.0, true, 12.5, 21.3],
        <Object>[58, 74, 160.0, false, 25.0, 33.8],
      ]);
    },
  );

  test(
    'b60：greedy + withoutRunt → 3 行 [0,29) 290 T / [29,57) 280 T / [57,60) 30 F（末行 2 字 runt 被 optimizedBreaks 替换）',
    () {
      final String b60 = (unit * 4).substring(0, 60);
      final r = layoutLinesRetain(b60, fm, fontSize: 10, width: 294);
      check(r, <List<Object>>[
        <Object>[0, 29, 290.0, true, 0.0, 8.8],
        <Object>[29, 57, 280.0, true, 12.5, 21.3],
        <Object>[57, 60, 30.0, false, 25.0, 33.8],
      ]);
    },
  );

  test(
    '行尾句号半宽删减：width 295 → [0,30) 295；width 294 → [0,28) 280 + [28,35) 70',
    () {
      final String text = '中' * 29 + '。' + '文' * 5;
      final r295 = layoutLinesRetain(text, fm, fontSize: 10, width: 295);
      check(r295, <List<Object>>[
        <Object>[0, 30, 295.0, true, 0.0, 8.8],
        <Object>[30, 35, 50.0, false, 12.5, 21.3],
      ]);
      final r294 = layoutLinesRetain(text, fm, fontSize: 10, width: 294);
      check(r294, <List<Object>>[
        <Object>[0, 28, 280.0, true, 0.0, 8.8],
        <Object>[28, 35, 70.0, false, 12.5, 21.3],
      ]);
    },
  );
}
