import 'dart:io';

import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/translate_view/translation_store.dart';

TranslateBlock b(String id, int page, String source, String? target) =>
    TranslateBlock(
      id: id,
      page: page,
      kind: BlockKind.text,
      bboxPx: const <double>[0, 0, 10, 10],
      bboxPt: const <double>[1, 1, 10, 10],
      sourceText: source,
      spanIds: const <String>[],
      translatedText: target,
    );

void main() {
  test('并发 save 串行合并 + 原子替换：不丢其它页（P4 修复）', () async {
    final Directory tmp = Directory.systemTemp.createTempSync('nc_store_test_');
    TranslationStore.debugDirOverride = tmp;
    addTearDown(() {
      TranslationStore.debugDirOverride = null;
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    await Future.wait(<Future<void>>[
      for (var p = 0; p < 12; p++)
        Future<void>(() async {
          await TranslationStore.save('book', 'zh', <TranslateBlock>[
            b('p${p}_b0', p, 'source $p', '译文 $p'),
          ], authoritative: true);
        }),
    ]);
    final List<TranslateBlock>? loaded = await TranslationStore.load(
      'book',
      'zh',
    );
    expect(loaded, isNotNull);
    expect(loaded!.map((TranslateBlock x) => x.page).toSet(), <int>{
      for (var p = 0; p < 12; p++) p,
    });
    final Map<int, int> ep = await TranslationStore.loadExtractPages(
      'book',
      'zh',
    );
    expect(ep.length, 12);
  });
}
