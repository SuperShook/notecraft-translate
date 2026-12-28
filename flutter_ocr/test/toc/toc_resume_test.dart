// 断点续跑（页级日志）与快通道页码读数的单元测试。
//
// OCR 本体在 `flutter test` 里跑不了（flutter_onnxruntime 是插件，缺平台实现 ->
// MissingPluginException），所以这里只测**不依赖 OCR 的那一半**：
//   * SpansJournal：一页一行、flush 后能读回、DPI/页号/时间戳三重校验、坏行容忍；
//   * readFolioNumbers：从 spans 里取页脚/页眉页码（快通道算偏移的唯一依据）。
// 真 OCR + 取消 + 续跑的端到端数字用真进程取证（release exe + TOC_APP_AUTO），
// 见 toc_app/test/full_pipeline_e2e_test.dart 的 env-gated 用例。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一页 page dict（键名契约同 spans.json）。
Map<String, dynamic> _page(
  int index, {
  double dpi = 200,
  List<Map<String, dynamic>>? spans,
}) => <String, dynamic>{
  'schema': 'ocrpdf.spans/1',
  'page_index': index,
  'source': <String, dynamic>{'kind': 'pdf', 'dpi': dpi, 'engine': 'test'},
  'media_box': <double>[0, 0, 612, 792],
  'rotation': 0,
  'display': <String, dynamic>{'width_pt': 612.0, 'height_pt': 792.0},
  'spans': spans ?? const <Map<String, dynamic>>[],
};

Map<String, dynamic> _span(String text, double y0, double y1) =>
    <String, dynamic>{
      'text': text,
      'bbox_px': <double>[40.0, y0, 120.0, y1],
      'conf': 0.93,
    };

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('spans_journal');
  });
  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  test('断点日志：每页一行、flush 后可读回、按页号还原', () {
    final String journalPath = '${tmp.path}/out.pdf${SpansJournal.suffix}';
    expect(SpansJournal.pathFor('${tmp.path}/out.pdf'), journalPath);

    final SpansJournal journal = SpansJournal.read(
      journalPath,
      pageCount: 5,
      dpi: 200,
    );
    expect(journal.found, isFalse, reason: '文件还不存在');

    journal.append(0, _page(0));
    journal.append(1, _page(1));
    journal.close();

    // 一页一行（行格式 {"page":i,"spans":[...]}），界面靠行数判断「能不能续跑」
    expect(SpansJournal.countLines(journalPath), 2);
    final List<String> lines = File(
      journalPath,
    ).readAsLinesSync().where((String l) => l.trim().isNotEmpty).toList();
    expect(lines.length, 2);
    final Map<String, dynamic> first =
        jsonDecode(lines.first) as Map<String, dynamic>;
    expect(first['page'], 0);
    expect(first['page_index'], 0);
    expect(first['spans'], isA<List<dynamic>>());

    final SpansJournal again = SpansJournal.read(
      journalPath,
      pageCount: 5,
      dpi: 200,
    );
    expect(again.found, isTrue);
    expect(again.badLines, 0);
    expect(again.discardedPages, 0);
    expect(again.pages.keys.toList()..sort(), <int>[0, 1]);
    expect(again.pages[1]!['page_index'], 1);
  });

  test('断点日志：DPI 不一致 / 半行残留 / 页号越界都不复用（宁可重跑）', () {
    final String journalPath = '${tmp.path}/out.pdf${SpansJournal.suffix}';
    File(journalPath).writeAsStringSync(
      <String>[
        jsonEncode(<String, dynamic>{
          ..._page(0),
          'page': 0,
        }),
        // DPI 不同：bbox 口径不同，混用会让文字层整体错位
        jsonEncode(<String, dynamic>{
          ..._page(1, dpi: 150),
          'page': 1,
        }),
        // 进程在 write 中间被杀 -> 半行
        '{"page":2,"span',
        // 页号越界
        jsonEncode(<String, dynamic>{
          ..._page(99),
          'page': 99,
        }),
      ].join('\n') +
          '\n',
    );

    final SpansJournal journal = SpansJournal.read(
      journalPath,
      pageCount: 5,
      dpi: 200,
    );
    expect(journal.found, isTrue);
    expect(journal.pages.keys.toList(), <int>[0]);
    expect(journal.badLines, 1);
    expect(journal.discardedPages, 2);
  });

  test('断点日志：比输入文件旧时整份作废（防止把另一本书的坐标贴过来）', () {
    final String journalPath = '${tmp.path}/out.pdf${SpansJournal.suffix}';
    final SpansJournal seeded = SpansJournal.read(
      journalPath,
      pageCount: 5,
      dpi: 200,
    );
    seeded.append(0, _page(0));
    seeded.close();
    File(journalPath).setLastModifiedSync(DateTime(2020, 1, 1));

    final SpansJournal stale = SpansJournal.read(
      journalPath,
      pageCount: 5,
      dpi: 200,
      inputMtime: DateTime.now(),
    );
    expect(stale.found, isTrue, reason: '文件在，只是不可信');
    expect(stale.pages, isEmpty, reason: '输入比日志新 -> 不复用');

    final SpansJournal fresh = SpansJournal.read(
      journalPath,
      pageCount: 5,
      dpi: 200,
      inputMtime: DateTime(2019, 1, 1),
    );
    expect(fresh.pages.keys.toList(), <int>[0]);
  });

  test('快通道页码读数：只认页脚/页眉窄带，正文里的数字不算页码', () {
    // 612x792 pt @ dpi 60 -> 510x660 px；页脚窄带从 660*0.93 = 613.8 起
    final List<Object?> pages = <Object?>[
      _page(
        0,
        dpi: 60,
        spans: <Map<String, dynamic>>[
          _span('正文里的 2024 年数据', 300, 330),
          _span('12', 640, 655),
        ],
      ),
      _page(
        1,
        dpi: 60,
        spans: <Map<String, dynamic>>[
          _span('·22·癌症的分子基础', 630, 650),
        ],
      ),
      _page(
        2,
        dpi: 60,
        spans: <Map<String, dynamic>>[
          _span('只有正文，没有页码', 400, 430),
        ],
      ),
    ];

    final List<({int pdfPage, int printed})> folios = readFolioNumbers(
      pages,
      dpi: 60,
    );
    expect(folios.length, 2, reason: '第 3 页没有页码读数');
    expect(folios[0].pdfPage, 1);
    expect(folios[0].printed, 12);
    expect(folios[1].pdfPage, 2);
    expect(folios[1].printed, 22, reason: '装饰符夹住的页码也要认');
  });
}
