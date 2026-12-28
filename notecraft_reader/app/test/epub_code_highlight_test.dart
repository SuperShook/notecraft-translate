// 代码语法着色（highlight 包）：**颜色会出现，长度必须一字不差**。
//
// 用户 2026-11-27 选方案 A：「它不是挺全的吗？用不着你写的通用规则吧？
// 你先看看它能不能覆盖所有情况不就好了？」
//
// 这个文件就是那个「覆盖情况」的证据：多语言 + 长度守恒 + 退化不崩。
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

ChapterContent _parse(String body) => parseChapterHtml(
      '<html><body>' + body + '</body></html>',
      basePath: 'OEBPS/text/ch1.xhtml',
      resolveHref: resolveHref,
    );

List<TextRun> _runsOf(String code, {String? langClass}) {
  final String cls = langClass == null ? '' : ' class="' + langClass + '"';
  final c = _parse('<pre' +
      cls +
      '>' +
      code.replaceAll('&', '&amp;').replaceAll('<', '&lt;') +
      '</pre>');
  return c.blocks.first.runs;
}

void _expectColored(String name, String code, {String? langClass}) {
  final runs = _runsOf(code, langClass: langClass);
  expect(runs.map((r) => r.text).join(), code,
      reason: name + '：拼起来必须与原文完全一致');
  final Set<int?> colors = runs.map((r) => r.colorArgb).toSet();
  expect(colors.length, greaterThanOrEqualTo(2),
      reason: name + '：应至少两种颜色（否则等于没高亮）');
}

void main() {
  test('Python（language-python 标注）', () {
    _expectColored(
        'python',
        'def f(x):'
            '\n    # 注释'
            '\n    if x > 10:'
            '\n        return "big"'
            '\n    return None',
        langClass: 'language-python');
  });

  test('Dart（language-dart 标注）', () {
    _expectColored(
        'dart',
        'class A {'
            '\n  final int x = 1;'
            '\n  void f() { if (x > 0) print("ok"); }'
            '\n}',
        langClass: 'language-dart');
  });

  test('HTML（language-html 标注）', () {
    _expectColored(
        'html',
        '&lt;div class="a"&gt;text&lt;/div&gt;',
        langClass: 'language-html');
  });

  test('JSON（language-json 标注）', () {
    _expectColored('json', '{"a": 1, "b": [true, null]}',
        langClass: 'language-json');
  });

  test('SQL（language-sql 标注）', () {
    _expectColored('sql', 'SELECT id FROM t WHERE x = 1;',
        langClass: 'language-sql');
  });

  test('无语言标注时自动检测也不丢字', () {
    const String code = 'function f() { return 42; }';
    final runs = _runsOf(code);
    expect(runs.map((r) => r.text).join(), code);
  });

  test('不认识的 language-xxx 不崩、不丢字', () {
    const String code = 'whatever text here';
    final runs = _runsOf(code, langClass: 'language-not-a-language');
    expect(runs.map((r) => r.text).join(), code);
  });

  test('纯文本（无任何 token）不丢字', () {
    const String code = 'plain words only';
    final runs = _runsOf(code, langClass: 'language-python');
    expect(runs.map((r) => r.text).join(), code);
  });
}