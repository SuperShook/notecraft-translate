// 三处 lib 缺陷（续页判据 / 装饰符页码 / 罗马部级行）的真书夹具回归。
//
// 数据不在的机器上逐条 skip，不红：
//
//   \$env:TOC_FIXTURE_DIR='G:\OCRPDF\.tmp'
//   H:\dev\flutter\bin\flutter.bat test test/toc/real_book_fixture_test.dart
//
// 夹具只读各书目录下的 spans.json（OCR 一次性产物），不碰 PDF、不重跑 OCR，
// 也不在代码里写死任何一本书的绝对路径 —— 全部由 TOC_FIXTURE_DIR 拼出来。
//
// 钉住的数字是「改造后」的真书实测值，也就是这次改动的验收基线：
//   e2e_b1（英文观止，193 页）       tocPages [7,8]、条目 41（改造前 [7]、19 条）
//   e2e_b2（癌症的分子基础，603 页）  段表 1 段 printed 4..579 -> pdf 22..597（+18）
//                                    （改造前 0 段）
//   其余三本是「不得回退」的基准，数字必须一动不动。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_test/flutter_test.dart';

/// 读一本书的 spans.json；根目录没配、或这本书没有 spans.json 就返回 null。
List<Object?>? _spans(String? root, String book) {
  if (root == null || root.isEmpty) return null;
  final path = <String>[root, book, 'spans.json'].join(Platform.pathSeparator);
  if (!File(path).existsSync()) return null;
  return (jsonDecode(File(path).readAsStringSync()) as List<dynamic>)
      .cast<Object?>();
}

void main() {
  final root = Platform.environment['TOC_FIXTURE_DIR'];
  final b1 = _spans(root, 'e2e_b1');
  final b2 = _spans(root, 'e2e_b2');
  final book1 = _spans(root, 'e2e_book1');
  final book3 = _spans(root, 'e2e_book3');
  final rapid = _spans(root, 'book_rapid');
  const String noData = '未设置 TOC_FIXTURE_DIR 或缺对应书的 spans.json';

  test('缺陷 A：《英文观止》p8「标题/页码同 span」-> tocPages [7] 变 [7,8]、条目 19 -> 41', () {
    final spans = b1!;
    final tocPages = findTocPages(spans);
    expect(tocPages.map((p) => p + 1).toList(), <int>[7, 8]);
    final entries = collectTocEntries(spans, tocPages);
    expect(entries.length, 41);
    expect(entries.first.title, '第一章本书介绍');
  }, skip: b1 == null ? noData : null);

  test('缺陷 B：《癌症的分子基础》装饰符页码 -> 段表 0 段变 1 段 +18', () {
    final segs = buildPageMapFromSpans(b2!);
    expect(segs.length, 1);
    expect(segs.first.printedStart, 4);
    expect(segs.first.printedEnd, 579);
    expect(segs.first.pdfStart, 22);
    expect(segs.first.offset, 18);
    // 印刷页 283 的页眉是 'Ⅲ分子病例和诊断·283·'：部号 Ⅲ 不能被当成页码 3。
    expect(mapPrintedToPdf(segs, 283), 301);
  }, skip: b2 == null ? noData : null);

  test('缺陷 C：《癌症的分子基础》部级行保留部名（不再只剩一个 I）', () {
    final entries = collectTocEntries(b2!, findTocPages(b2));
    final part = entries.where((e) => e.title.contains('癌变和癌症遗传学')).toList();
    expect(part.length, 1);
    expect(part.first.title, 'I 癌变和癌症遗传学');
    expect(entries.where((e) => e.title == 'I'), isEmpty);
  }, skip: b2 == null ? noData : null);

  test('不得回退：book1 148 条、book3 28 条、book_rapid 146 条（141 条有页码）', () {
    expect(findTocPages(book1!).map((p) => p + 1).toList(),
        <int>[17, 18, 19, 20, 21]);
    expect(collectTocEntries(book1, findTocPages(book1)).length, 148);

    expect(findTocPages(book3!).map((p) => p + 1).toList(), <int>[11, 12]);
    expect(collectTocEntries(book3, findTocPages(book3)).length, 28);

    expect(findTocPages(rapid!).map((p) => p + 1).toList(),
        <int>[8, 9, 10, 11, 12]);
    final rapidEntries = collectTocEntries(rapid, findTocPages(rapid));
    expect(rapidEntries.length, 146);
    expect(rapidEntries.where((e) => e.printPage != null).length, 141);
  }, skip: (book1 == null || book3 == null || rapid == null) ? noData : null);
}
