// 断点日志的身份校验：只靠 mtime 会把另一本书的坐标贴到这本书上。
//
// 背景（T12 审查 R04）：journal 原来只校验页数/DPI/mtime，而 mtime 是单向比较
// （输入比日志旧就通过）。把换过的书放到同一路径、或换过模型/字典，旧识别结果
// 会被当成这次的结果复用。这里锁住"身份不同就不复用"的行为。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> page(int index, double dpi) => <String, dynamic>{
      'schema': 'ocrpdf.spans/1',
      'page_index': index,
      'source': <String, dynamic>{'kind': 'pdf', 'dpi': dpi},
      'media_box': <double>[0, 0, 100, 100],
      'rotation': 0,
      'display': <String, dynamic>{'width_pt': 100.0, 'height_pt': 100.0},
      'spans': <Map<String, dynamic>>[],
    };

void main() {
  late Directory dir;
  late String journalPath;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('journal_identity');
    journalPath = dir.path + Platform.pathSeparator + 'out.pdf.toc-resume.jsonl';
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('同一身份续跑复用已写的页', () {
    final writer = SpansJournal.read(journalPath,
        pageCount: 3, dpi: 200, identity: 'book-A');
    writer.append(0, page(0, 200));
    writer.append(1, page(1, 200));
    writer.close();

    final reader = SpansJournal.read(journalPath,
        pageCount: 3, dpi: 200, identity: 'book-A');
    expect(reader.found, isTrue);
    expect(reader.pages.keys.toList()..sort(), <int>[0, 1]);
    expect(reader.discardedPages, 0);
  });

  test('身份不同时整份日志作废，不把别的书坐标贴过来', () {
    final writer = SpansJournal.read(journalPath,
        pageCount: 3, dpi: 200, identity: 'book-A');
    writer.append(0, page(0, 200));
    writer.close();

    final reader = SpansJournal.read(journalPath,
        pageCount: 3, dpi: 200, identity: 'book-B');
    expect(reader.found, isTrue, reason: '文件确实存在，调用方需要知道');
    expect(reader.pages, isEmpty);
    expect(reader.discardedPages, 1);
  });

  test('缺省身份保持旧行为（只校验页号与 DPI）', () {
    final writer = SpansJournal.read(journalPath, pageCount: 3, dpi: 200);
    writer.append(0, page(0, 200));
    writer.close();

    final reader = SpansJournal.read(journalPath, pageCount: 3, dpi: 200);
    expect(reader.pages.keys.toList(), <int>[0]);
  });

  test('身份写进 source，复用的 page dict 本身不被污染', () {
    final original = page(0, 200);
    final writer = SpansJournal.read(journalPath,
        pageCount: 3, dpi: 200, identity: 'book-A');
    writer.append(0, original);
    writer.close();

    final line = File(journalPath).readAsLinesSync().first;
    final decoded = jsonDecode(line) as Map<String, dynamic>;
    expect(decoded['source']['identity'], 'book-A');
    expect(sourceHasIdentity(original), isFalse,
        reason: '复用的 dict 必须与当场 OCR 的逐字段相同');
  });
}

/// 复用的 page dict 的 source 里不应残留 identity。
bool sourceHasIdentity(Map<String, dynamic> page) {
  final source = page['source'];
  return source is Map && source.containsKey('identity');
}
