import 'package:flutter_test/flutter_test.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:notecraft/translate_view/translation_store.dart';
import 'package:notecraft/hybrid_main.dart' show DemoBook;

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
  test('本地 PDF 的术语、译文和临时文件按书隔离，内置书沿用原键', () {
    final a = DemoBook.local('甲.pdf', Uint8List(4));
    final b = DemoBook.local('乙.pdf', Uint8List(4));
    expect(a.key, b.key);
    expect(a.translationKey, isNot(b.translationKey));
    expect(TranslationStore.fileStem(a.translationKey),
        isNot(TranslationStore.fileStem(b.translationKey)));
    final disk = DemoBook.localFromPath('甲.pdf', 'a/甲.pdf');
    expect(disk.translationKey, disk.key);
    expect(DemoBook.byKey('countries').translationKey, 'countries');
  });

  test('按页替换时保留其它页和本页未重译旧译文，并保存本页未译源块', () {
    final merged = TranslationStore.mergePageScope(
      <TranslateBlock>[
        b('p4_b0', 4, 'text', '旧译文'),
        b('p5_b0', 5, 'other page', '另一页译文'),
      ],
      <TranslateBlock>[
        b('p4_b0', 4, 'text', null),
        b('p4_b1', 4, 'not yet translated', null),
      ],
    );
    expect(merged.map((x) => x.id), <String>['p5_b0', 'p4_b0', 'p4_b1']);
    expect(merged[1].translatedText, '旧译文');
    expect(merged[2].sourceText, 'not yet translated');
    expect(merged[2].translatedText, isNull);
  });

  test('源文变化时不沿用旧译文', () {
    final merged = TranslationStore.mergePageScope(
      <TranslateBlock>[b('p4_b0', 4, 'old source', 'old target')],
      <TranslateBlock>[b('p4_b0', 4, 'changed source', null)],
    );
    expect(merged.single.translatedText, isNull);
  });

  test('手动编辑本页：authoritative 单页保存只替换该页，其它页与未编辑块不动', () {
    final merged = TranslationStore.mergePageScope(
      <TranslateBlock>[
        b('p4_b0', 4, 'text one', '旧译文一'),
        b('p4_b1', 4, 'text two', '旧译文二'),
        b('p5_b0', 5, 'other page', '另一页译文'),
      ],
      <TranslateBlock>[
        b('p4_b0', 4, 'text one', '手改译文一'),
        b('p4_b1', 4, 'text two', '旧译文二'),
      ],
      authoritative: true,
    );
    expect(merged.map((x) => x.id), <String>['p5_b0', 'p4_b0', 'p4_b1']);
    expect(merged[1].translatedText, '手改译文一');
    expect(merged[2].translatedText, '旧译文二');
    expect(merged[0].translatedText, '另一页译文');
  });

  test('目标语言 store 键：简体/繁体分开，en/ja 独立', () {
    expect(TranslationStore.langKeyOf('zh-CN'), 'zh');
    expect(TranslationStore.langKeyOf('zh-TW'), 'zh-tw');
    expect(TranslationStore.langKeyOf('en'), 'en');
    expect(TranslationStore.langKeyOf('ja'), 'ja');
  });

  test('手动编辑保存：默认译文/默认样式随块落盘并能读回', () async {
    final Directory dir = await Directory.systemTemp.createTemp(
      'nc_store_def_',
    );
    TranslationStore.debugDirOverride = dir;
    try {
      final TranslateBlock b0 = TranslateBlock(
        id: 'p1_b0',
        page: 1,
        kind: BlockKind.text,
        bboxPx: const <double>[0, 0, 10, 10],
        bboxPt: const <double>[1, 1, 10, 10],
        sourceText: 'source',
        spanIds: const <String>[],
        translatedText: '手改译文',
        defaultTranslatedText: '<s0>默认机翻</s0>',
        defaultStyleInfo: const <int>[0],
      );
      await TranslationStore.save('bookx', 'zh', <TranslateBlock>[
        b0,
      ], authoritative: true);
      final List<TranslateBlock>? loaded = await TranslationStore.load(
        'bookx',
        'zh',
      );
      expect(loaded, isNotNull);
      expect(loaded!.single.translatedText, '手改译文');
      expect(loaded.single.defaultTranslatedText, '<s0>默认机翻</s0>');
      expect(loaded.single.defaultStyleInfo, const <int>[0]);
    } finally {
      TranslationStore.debugDirOverride = null;
      await dir.delete(recursive: true);
    }
  });
}
