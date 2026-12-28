// CSS 自检报告：打开验收书，逐条量出「应该多少 / 实际多少」，打印 PASS 或 FAIL。
//
// 为什么要有它：让人眼判断「这段右边空得对不对」不可靠，也没法复验。
// 这里把期望值写成算式（内容宽 − 2em 之类），跑一次就把对错说清楚。
// 新增一条 CSS 支持时，在下面追加一行 _report 即可，不改任何产品代码。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';

const LayoutColors _colors = LayoutColors(
  text: ui.Color(0xFF000000),
  muted: ui.Color(0xFF666666),
  link: ui.Color(0xFF0000FF),
  codeBackground: ui.Color(0xFFEEEEEE),
  rule: ui.Color(0xFFCCCCCC),
  quoteBar: ui.Color(0xFF999999),
);

int _pass = 0;
int _fail = 0;

void _report(String name, String expect, String actual, bool ok) {
  if (ok) {
    _pass++;
  } else {
    _fail++;
  }
  // ignore: avoid_print
  print('CHECK| ' +
      (ok ? 'PASS' : 'FAIL') +
      ' | ' +
      name +
      ' | 期望 ' +
      expect +
      ' | 实际 ' +
      actual);
}

TextItem _para(EpubBookSource src, String label) {
  for (int i = 0; i < src.pageCount; i++) {
    final LaidOutPage? page = src.laidOutAt(i);
    if (page == null) continue;
    for (final PageItem it in page.items) {
      if (it is TextItem && it.text.startsWith(label)) return it;
    }
  }
  fail('验收书里找不到段落 ' + label);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('验收书自检：逐条打印 PASS / FAIL', () async {
    final File f = File('assets/books/css-margin-right.epub');
    if (!f.existsSync()) {
      // ignore: avoid_print
      print('CHECK| FAIL | 验收书缺失 | ' + f.path);
      fail('验收书不存在');
    }

    final EbookTypo typo = EbookTypo.forLanguage('zh');
    final PageSize paper = PageSize.ebook;
    final double contentW = paper.width - typo.marginLeft - typo.marginRight;
    final double em = typo.bodySize;

    final EpubBookSource src = await EpubBookSource.openPath(
      f.path,
      paper: paper,
      colors: _colors,
      typo: typo,
    );
    await src.layoutAll();

    final TextItem p1 = _para(src, '第1段');
    final TextItem p2 = _para(src, '第2段');
    final TextItem p3 = _para(src, '第3段');
    final TextItem p4 = _para(src, '第4段');
    final TextItem p5 = _para(src, '第5段');
    final TextItem p6 = _para(src, '第6段');
    final TextItem p7 = _para(src, '第7段');

    bool near(double a, double b, [double tol = 0.6]) => (a - b).abs() <= tol;

    _report('内容宽（无任何边距）', contentW.toStringAsFixed(1),
        p1.availW.toStringAsFixed(1), near(p1.availW, contentW));
    _report('margin-right:2em 收窄两字',
        (contentW - 2 * em).toStringAsFixed(1), p2.availW.toStringAsFixed(1),
        near(p2.availW, contentW - 2 * em));
    _report('margin-right:6em 收窄六字',
        (contentW - 6 * em).toStringAsFixed(1), p3.availW.toStringAsFixed(1),
        near(p3.availW, contentW - 6 * em));
    _report('margin-right:0 等于不写', contentW.toStringAsFixed(1),
        p4.availW.toStringAsFixed(1), near(p4.availW, contentW));
    _report('末段无样式不受影响', contentW.toStringAsFixed(1),
        p7.availW.toStringAsFixed(1), near(p7.availW, contentW));
    _report('左右各 3em：右边收窄三字',
        (contentW - 3 * em).toStringAsFixed(1), p5.availW.toStringAsFixed(1),
        near(p5.availW, contentW - 3 * em));
    _report(
        '左右各 3em：左边另起三字（x 右移）',
        'x >= ' + (p1.x + 2.5 * em).toStringAsFixed(1),
        p5.x.toStringAsFixed(1),
        p5.x > p1.x + 2.5 * em);
    _report('带底色段落也收窄两字',
        (contentW - 2 * em).toStringAsFixed(1), p6.availW.toStringAsFixed(1),
        near(p6.availW, contentW - 2 * em) && p6.bgArgb != null);

    final TextItem p8 = _para(src, '第8段');
    final TextItem p9 = _para(src, '第9段');
    final TextItem p10 = _para(src, '第10段');
    _report('padding-right:2em 收窄两字',
        (contentW - 2 * em).toStringAsFixed(1), p8.availW.toStringAsFixed(1),
        near(p8.availW, contentW - 2 * em));
    _report('padding-right:4em + margin-right:2em 合计六字',
        (contentW - 6 * em).toStringAsFixed(1), p9.availW.toStringAsFixed(1),
        near(p9.availW, contentW - 6 * em));
    _report('padding-right:0 等于不写', contentW.toStringAsFixed(1),
        p10.availW.toStringAsFixed(1), near(p10.availW, contentW));

    final StringBuffer got = StringBuffer();
    for (int i = 0; i < src.pageCount; i++) {
      final LaidOutPage? page = src.laidOutAt(i);
      if (page == null) continue;
      for (final PageItem it in page.items) {
        if (it is TextItem) got.write(it.text);
      }
    }
    final String all = got.toString();
    for (final String label in <String>[
      '第1段',
      '第2段',
      '第3段',
      '第4段',
      '第5段',
      '第6段',
      '第7段',
    ]) {
      _report('正文含「' + label + '」（没有丢段）', '存在', all.contains(label) ? '存在' : '缺失',
          all.contains(label));
    }

    // ignore: avoid_print
    print('SUMMARY| 通过 ' + _pass.toString() + ' 项，失败 ' + _fail.toString() + ' 项');
    expect(_fail, 0, reason: '有 FAIL 项');
  });
}
