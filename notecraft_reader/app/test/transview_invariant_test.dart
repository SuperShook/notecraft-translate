import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src() => File('lib/hybrid_main.dart').readAsStringSync();

String _between(String s, String start, String end) {
  final int a = s.indexOf(start);
  expect(a, greaterThanOrEqualTo(0), reason: '找不到 ' + start);
  final int b = s.indexOf(end, a + start.length);
  expect(b, greaterThan(a), reason: '找不到 ' + end);
  return s.substring(a, b);
}

void main() {
  final String src = _src();

  test('原文窗口不受影响：翻译回调路径不得整屏 setState（只 bump overlay tick）', () {
    final String flush = _between(
      src,
      'void _scheduleTransFlush() {',
      '// ── 后台检测',
    );
    expect(flush.contains('setState('), isFalse, reason: '进度防抖不得整屏 setState');
    expect(flush.contains('_transOverlayTick.value++'), isTrue);
    final String prev = _between(
      src,
      'void _onLivePagePreview(',
      '/// 原页 PNG（预览流式的底图',
    );
    expect(prev.contains('setState('), isFalse, reason: '预览回调不得整屏 setState');
    expect(prev.contains('_transOverlayTick.value++'), isTrue);
    final String pump = _between(
      src,
      'void _pumpTransPageImages() {',
      'void _maybeApplyTransPending()',
    );
    expect(pump.contains('setState('), isFalse, reason: '页图栅格化完成不得整屏 setState');
    expect(pump.contains('_transOverlayTick.value++'), isTrue);
    expect(src.contains('_transOverlayTick = ValueNotifier<int>(0)'), isTrue);
    expect(src.contains('valueListenable: _transOverlayTick'), isTrue);
  });

  test('已译页覆盖图分支不得丢失：preview / done / skipped 三个分支顺序完整', () {
    final int a = src.indexOf('Widget _transBookPageOverlay(');
    expect(a, greaterThanOrEqualTo(0));
    final int b = src.indexOf('Future<String?> _livePdfPath(', a);
    expect(b, greaterThan(a));
    final String body = src.substring(a, b);
    final int preview = body.indexOf('if (_transPreviewPages.contains(idx)) {');
    final int done = body.indexOf('if (_transBookPages.containsKey(idx)) {');
    final int skipped = body.indexOf('if (_transBookSkipped.contains(idx)) {');
    expect(preview, greaterThanOrEqualTo(0), reason: 'preview 分支');
    expect(done, greaterThan(preview), reason: 'done 分支必须在 preview 之后');
    expect(skipped, greaterThan(done), reason: 'skipped 分支必须在 done 之后');
    expect(body.contains('Image.memory('), isTrue);
    expect(body.contains('if (_transPreviewPages.contains(idx)) {'), isTrue);
    expect(
      body
          .split('if (_transPreviewPages.contains(idx)) {')[1]
          .split('if (_transBookPages.containsKey(idx)) {')[0]
          .contains('Image.memory('),
      isTrue,
      reason: '整页预览回退',
    );
  });

  test('状态链路：done 必须进 _onTransBookPage；字体改动必须触发重渲', () {
    final String st = _between(
      src,
      'void _onLivePageState(int page, PageState st) {',
      '// ── V1 PDF facade',
    );
    expect(st.contains('_onTransBookPage(page, st);'), isTrue);
    expect(st.contains('_transPreviewPages.remove(page)'), isTrue);
    final String save = _between(
      src,
      'Future<void> _saveTranslateSettings(TranslateSettings t) async {',
      '/// 嵌字字体/字号改动后',
    );
    expect(save.contains('_onTransFontChanged()'), isTrue);
    expect(src.contains('FONT-RERENDER pages='), isTrue);
  });

  test('段落级对应：悬停/选区不再用句级矩形映射', () {
    expect(
      src.contains('_matchSelectionToSentence(String selText, int page)'),
      isTrue,
    );
    expect(src.contains('段落（块）级对应'), isTrue);
    expect(src.contains('_sentenceRectsFromLines'), isFalse);
    expect(src.contains('_sentenceRectsFromPlacements'), isFalse);
  });

  test('译文页原生选区：透明 SelectionArea 已移除，done 页原位换入真实 PDF', () {
    expect(
      src.contains('_transTextSelectLayer'),
      isFalse,
      reason: '透明 SelectionArea 会按屏幕行序重排且无原生矩形/手柄，必须不再存在',
    );
    expect(src.contains('replacePdfPagesInPlace('), isTrue);
    expect(src.contains('_isTransPageNativeReady(idx)'), isTrue);
    expect(src.contains('_drainTransNativePages()'), isTrue);
    final String loadText = _between(
      src,
      'Future<void> _loadPdfPageText(String key) async {',
      '/// 一串**纸张坐标**矩形',
    );
    expect(
      loadText.contains('final String bookKey = key.substring(0, sep);'),
      isTrue,
      reason: '_loadPdfPageText 必须按书键找所属格，不能读 _activePane',
    );
    expect(loadText.contains('_pdfOf(_activePane)'), isFalse);
    expect(
      src.contains('_pdfTextKey(r.pageNumber - 1, pane: pane)'),
      isTrue,
      reason: '原生选区缓存必须写到选区所在格（右窗格译文）',
    );
  });

  test('本页操作：重新翻译本页 / 手动编辑本页译文 已接线', () {
    expect(
      src.contains('forceRetranslatePages: Set<int>.of(_forceRetransPages)'),
      isTrue,
    );
    expect(src.contains('FORCE-RETRANSLATE-UI page='), isTrue);
    expect(src.contains('重新翻译本页（当前可见页）'), isTrue);
    expect(src.contains('手动编辑本页译文…'), isTrue);
    expect(src.contains('MANUAL-EDIT page='), isTrue);
    final String job = File('lib/translate_view/live_translate.dart')
        .readAsStringSync();
    expect(job.contains('forceRetranslatePages.contains(page)'), isTrue);
    expect(job.contains('FORCE-RETRANSLATE page='), isTrue);
    expect(job.contains('_stripTranslation('), isTrue);
  });

  test('PDF 摘录投影：译文页按当前页字表重算，原文页不动；写回按 uid', () {
    expect(src.contains('_projectPdfMark(m, pane)'), isTrue);
    expect(src.contains('projectPdfMarkSegment('), isTrue);
    expect(src.contains('_onPdfTextChanged'), isTrue);
    expect(src.contains('_dropPdfTextKey(k)'), isTrue);
    expect(src.contains('_pdfMarkTick'), isTrue);
    expect(
      src.contains('pagedMarksReplace(marks, before, after)') &&
          src.contains('_invalidatePdfMarkProjection(after.uid);') &&
          src.contains(
            'final PagedMark committed = _pdfMergeOverlapping(updated);',
          ),
      isTrue,
    );
    expect(src.contains('isTransBook'), isTrue);
  });

  test('译文书框选键：就绪的笔记树可查框（主书或 _notesReadyKeys），外来书键仍拒绝', () {
    expect(src.contains('_notesReadyKeys'), isTrue);
    expect(
      src.contains('bookKey == _dataKey ||') &&
          src.contains(
            '_isKnownBookKey(bookKey) && _notesReadyKeys.contains(bookKey)',
          ),
      isTrue,
    );
    expect(src.contains('_markNotesReady(key)'), isTrue);
    expect(src.contains('!_isKnownBookKey(bookKey)'), isTrue);
  });

  test('译文与主线共用当前书键，迟到任务不能覆盖新窗格', () {
    expect(src, contains('bookKey: _book.translationKey,'));
    expect(src, contains('TranslationStore.load(_book.translationKey,'));
    expect(src, contains('!identical(previous, _pdfByPane[1])'));
    expect(src, contains('request != _paneLoadSeq[1]'));
    expect(src, contains('current() && identical(_liveTrans, job)'));
    expect(src, contains('if (active()) _onLivePageState(p, state);'));
  });

  test('多语言目标与还原默认翻译：接线守卫', () {
    final String job = File('lib/translate_view/live_translate.dart')
        .readAsStringSync();
    expect(job.contains('targetLangPromptName'), isTrue);
    expect(
      job.contains('targetLangName: targetLangPromptName(targetLang)'),
      isTrue,
    );
    expect(job.contains('_zhTraditional'), isTrue);
    expect(src.contains('LANG-CHANGE -> '), isTrue);
    expect(src.contains('_onTransTargetLangChanged'), isTrue);
    expect(src.contains('翻译目标语言…'), isTrue);
    expect(src.contains('_pickTransTargetLang'), isTrue);
    expect(src.contains('还原默认翻译'), isTrue);
    expect(src.contains('_transBlockWithRestoredDefault'), isTrue);
    expect(src.contains('defaultTranslatedText'), isTrue);
    final String store = File('lib/translate_view/translation_store.dart')
        .readAsStringSync();
    expect(store.contains('zh-tw'), isTrue);
    expect(store.contains('default_text'), isTrue);
  });

  test('术语模板/三模式/统一导出源：接线守卫', () {
    expect(src.contains('glossaryBookKey: _book.translationKey'), isTrue);
    expect(src.contains('_applyGlossaryForBook'), isTrue);
    expect(src.contains('buildTranslatedPdfBytesForExport'), isTrue);
    expect(src.contains('contextMode: _translate.transContextMode'), isTrue);
    expect(src.contains('glossaryMode: _translate.transGlossaryMode'), isTrue);
    expect(src.contains('memoryMode: _translate.transMemoryMode'), isTrue);
    final String job = File('lib/translate_view/live_translate.dart')
        .readAsStringSync();
    expect(job.contains('_contextNeeded'), isTrue);
    expect(job.contains('_memoryFor'), isTrue);
    expect(job.contains('exportTranslatedPdfIsolated'), isTrue);
    final String panel = File('lib/reader/lookup/translate_settings_panel.dart')
        .readAsStringSync();
    expect(panel.contains('术语表模板'), isTrue);
    expect(panel.contains('transContextMode'), isTrue);
    expect(panel.contains('transGlossaryMode'), isTrue);
    expect(panel.contains('transMemoryMode'), isTrue);
  });

  test('OCR PDF：书名栏翻译旁按钮、整本/当前页、只走 OCR 文字层不做目录识别、不覆盖源书', () {
    expect(src.contains('_ocrTitleBtn(c)'), isTrue);
    expect(src.contains('OCR PDF：对扫描页做本机 OCR'), isTrue);
    expect(src.contains('仅当前页（第 '), isTrue);
    expect(src.contains('整本 OCR'), isTrue);
    expect(src.contains('runOcrPdfToTextLayer('), isTrue);
    expect(src.contains('pickOcrOutputPath('), isTrue);
    expect(src.contains('ensureOcrModelsDir('), isTrue);
    expect(src.contains('case \'ocr\':'), isTrue);
    final String runner = File('lib/ocr_pdf/ocr_pdf_runner.dart')
        .readAsStringSync();
    expect(runner.contains('ocrSpansByPage('), isTrue);
    expect(runner.contains('injectTextLayer('), isTrue);
    expect(runner.contains('appendOcrpdfMarker('), isTrue);
    expect(runner.contains('previewTocAdd'), isFalse);
    expect(runner.contains('applyTocAdd'), isFalse);
    expect(runner.contains('OCR 输出路径不能与源文件相同'), isTrue);
  });

  test('术语策略收口：缺术语修订（按页一次、缺得更少才采纳）与默认通用模板', () {
    final String job = File('lib/translate_view/live_translate.dart')
        .readAsStringSync();
    expect(job.contains('glossaryMissingTerms('), isTrue);
    expect(job.contains('GLOSSARY-REV page='), isTrue);
    expect(job.contains('Set<String> _glossaryRevised'), isTrue);
    expect(
      job.contains('plan.pageIndex.toString() + \'#\' + k.toString()'),
      isTrue,
    );
    final String tpl = File('lib/reader/lookup/glossary_templates.dart')
        .readAsStringSync();
    expect(tpl.contains('defaultGlossaryTemplate'), isTrue);
    expect(
      tpl.indexOf("id: 'builtin:general'"),
      lessThan(tpl.indexOf("id: 'builtin:quantum'")),
    );
    expect(tpl.contains('parseGlossaryImport('), isTrue);
    final String panel = File('lib/reader/lookup/translate_settings_panel.dart')
        .readAsStringSync();
    expect(panel.contains('parseGlossaryImport('), isTrue);
    expect(panel.contains('术语表 (*.txt, *.md, *.csv, *.tsv, *.json)'), isTrue);
  });

  test('设置面板：默认提示词按当前目标语言生成（不再写死中文）；下拉用统一紧凑弹层；译前准备接线', () {
    final String panel = File('lib/reader/lookup/translate_settings_panel.dart')
        .readAsStringSync();
    expect(panel.contains("targetLang: '中文'"), isFalse);
    expect(panel.contains('targetLangName: name'), isTrue);
    expect(panel.contains('promptNameForCode(code)'), isTrue);
    expect(panel.contains('DropdownButton<T>'), isTrue);
    expect(panel.contains('PopupMenuButton<T>'), isFalse);
    expect(src.contains('data: _c.popupTheme'), isTrue);
    expect(panel.contains('transPreScan'), isTrue);
    expect(src.contains('preScan: _translate.transPreScan'), isTrue);
    final String job = File('lib/translate_view/live_translate.dart')
        .readAsStringSync();
    expect(job.contains('_preparePreScan('), isTrue);
    expect(job.contains('prescanAndReviewTerms('), isTrue);
    expect(job.contains('PRESCAN terms='), isTrue);
    expect(job.contains('_promptWithStyle'), isTrue);
  });

  test('审校+定点修订+QA 接线；下拉用普通 DropdownButton + 外层 popupTheme', () {
    final String job = File('lib/translate_view/live_translate.dart')
        .readAsStringSync();
    expect(job.contains('_reviewPageFix('), isTrue);
    expect(job.contains('reviewTranslations('), isTrue);
    expect(job.contains('buildRefineFixUserPrompt('), isTrue);
    expect(job.contains('applyFixEdits('), isTrue);
    expect(job.contains('runTranslationQa('), isTrue);
    expect(job.contains('REVIEW-RERENDER page='), isTrue);
    expect(job.contains('REVIEW-FIX page='), isTrue);
    expect(src.contains('review: _translate.transReview'), isTrue);
    final String panel = File('lib/reader/lookup/translate_settings_panel.dart')
        .readAsStringSync();
    expect(panel.contains('transReview'), isTrue);
    expect(panel.contains('DropdownButton<T>'), isTrue);
    expect(panel.contains('PopupMenuButton<T>'), isFalse);
    expect(src.contains('data: _c.popupTheme'), isTrue);
    expect(panel.contains('shape: RoundedRectangleBorder('), isFalse);
    expect(job.contains('reviewTranslations('), isTrue);
  });

  test('重试分级/页级复核/跨页 QA 汇总接线', () {
    final String job = File('lib/translate_view/live_translate.dart')
        .readAsStringSync();
    expect(job.contains('enum ApiFailureKind'), isTrue);
    expect(job.contains('ApiFailureKind classifyApiFailure('), isTrue);
    expect(job.contains('API-FATAL page='), isTrue);
    expect(job.contains('lastTransient'), isTrue);
    expect(job.contains('_pageContextReviewFix('), isTrue);
    expect(job.contains('buildPageContextReviewSystemPrompt('), isTrue);
    expect(job.contains('PAGE-REVIEW-FIX page='), isTrue);
    expect(job.contains('QA-ALL pages='), isTrue);
    expect(src.contains('pageReview: _translate.transPageReview'), isTrue);
    final String panel = File('lib/reader/lookup/translate_settings_panel.dart')
        .readAsStringSync();
    expect(panel.contains('transPageReview'), isTrue);
    final String presets = File('lib/reader/lookup/ai_presets.dart')
        .readAsStringSync();
    expect(presets.contains('transPageReview'), isTrue);
  });

  test('公式保护接入：批量与单条都 protect→校验→restore，缺占位符丢弃重试', () {
    final String job = File('lib/translate_view/live_translate.dart')
        .readAsStringSync();
    expect(job.contains('protectFormulas('), isTrue);
    expect(job.contains('restoreFormulas('), isTrue);
    expect(job.contains('FORMULA-PROTECT page='), isTrue);
    expect(job.contains('FORMULA-DROP page='), isTrue);
    expect(job.contains('checkTranslation('), isTrue);
  });

  test(
    '多 wire 协议接入：liveChat 用 wireBody/wireHeaders/parseWireContent；设置面板有协议下拉',
    () {
      final String job = File('lib/translate_view/live_translate.dart')
          .readAsStringSync();
      expect(job.contains('wireProtocolFromString(cfg.wireProtocol)'), isTrue);
      expect(job.contains('wireBody('), isTrue);
      expect(job.contains('wireHeaders('), isTrue);
      expect(job.contains('parseWireContent('), isTrue);
      final String panel = File(
        'lib/reader/lookup/translate_settings_panel.dart',
      ).readAsStringSync();
      expect(panel.contains("'anthropic': 'Anthropic Messages'"), isTrue);
      expect(panel.contains("'responses': 'OpenAI Responses'"), isTrue);
      final String presets = File('lib/reader/lookup/ai_presets.dart')
          .readAsStringSync();
      expect(presets.contains('wireProtocol: transWireProtocol'), isTrue);
    },
  );

  test('EPUB 译文视图：同一窗口左右对照/只看译文，走同一 _transMode/工具栏，从 laidOutAt 抽块翻译', () {
    expect(
      src.contains("import 'translate_view/epub_translate.dart';"),
      isTrue,
    );
    expect(src.contains('_epubTransPane(c)'), isTrue);
    expect(src.contains('_epubTransToolbar(c)'), isTrue);
    expect(src.contains('EpubTranslatedPageView('), isTrue);
    expect(src.contains('_ensureEpubPageTranslated('), isTrue);
    final String ep = File('lib/translate_view/epub_translate.dart')
        .readAsStringSync();
    expect(ep.contains('epubBlocksForPage('), isTrue);
    expect(ep.contains('LaidOutPage? laid'), isTrue);
    expect(ep.contains('final PageItem item = laid.items[itemIdx];'), isTrue);
    expect(ep.contains('buildTranslatedPage('), isTrue);
    expect(ep.contains('paintLaidOutPage('), isTrue);
    expect(
      ep.contains('resolveImage: (String path) => book.blockImageOf(path)'),
      isTrue,
    );
    expect(ep.contains('class EpubTranslationSession'), isTrue);
    expect(ep.contains('class EpubTranslatedPageView'), isTrue);
    expect(ep.contains('buildBatchSystemPrompt(req)'), isTrue);
    expect(ep.contains('parseBatchResponse('), isTrue);
    expect(src.contains("'epubtrans'"), isTrue);
  });

  test('EPUB 译文右栏交互命中层：onTapUp 纸面坐标 -> 宿主 _epubTransPaperTap -> 原表格/图片弹窗', () {
    expect(src.contains('_epubTransPaperTap('), isTrue);
    expect(src.contains('paperPointOverride: paperPoint'), isTrue);
    expect(src.contains('epubImageHitAt(laid, paperPoint)'), isTrue);
    expect(src.contains('Offset? paperPointOverride'), isTrue);
    expect(src.contains('_openEpubBookImage('), isTrue);
    final String ep = File('lib/translate_view/epub_translate.dart')
        .readAsStringSync();
    expect(ep.contains('onPaperTap'), isTrue);
    expect(ep.contains('onTapUp: (TapUpDetails d)'), isTrue);
    expect(ep.contains('d.localPosition'), isTrue);
  });

  test('EPUB 译文：持久化缓存按原文键 + 后台顺序整本预译 + 逐 run 样式映射', () {
    final String ep = File('lib/translate_view/epub_translate.dart')
        .readAsStringSync();
    expect(ep.contains('class EpubTranslationCache'), isTrue);
    expect(ep.contains('epubTranslationCachePath('), isTrue);
    expect(ep.contains("'CACHE-HIT page='"), isTrue);
    expect(ep.contains('mapTranslatedRuns('), isTrue);
    expect(src.contains('epubTranslationCachePath('), isTrue);
    expect(src.contains('_ensureEpubPageTranslated(_epubTransVisiblePage)'), isTrue);
    expect(src.contains('(page + i) % book.pageCount'), isTrue);
    expect(src.contains('session.paused || session.busy.isNotEmpty'), isTrue);
    expect(src.contains('cachePath: epubTranslationCachePath('), isTrue);
  });

  test('EPUB 译文：表格弹窗用译文页 + 链接纸面坐标覆盖 + 缓存签名失效', () {
    final String ep = File('lib/translate_view/epub_translate.dart')
        .readAsStringSync();
    expect(ep.contains('_cacheSig != sig'), isTrue);
    expect(ep.contains("'signature': signature"), isTrue);
    expect(src.contains('translatedPage: translated'), isTrue);
    expect(src.contains('realPage: translatedPage ?? laid'), isTrue);
    expect(src.contains('_epubLinkTap('), isTrue);
    expect(src.contains('Offset? paperPointOverride,'), isTrue);
    expect(src.contains('LaidOutPage? translatedPage,'), isTrue);
  });

  test('EPUB 译文：钉住表格浮窗用译文页 + 整本进度/重译当前页入口 + force 绕过缓存', () {
    expect(src.contains('laidOverride: translatedPage'), isTrue);
    expect(src.contains('LaidOutPage? laidOverride'), isTrue);
    expect(src.contains('_retranslateEpubPage(page)'), isTrue);
    expect(src.contains('force: true'), isTrue);
    expect(src.contains('已译 '), isTrue);
    final String ep = File('lib/translate_view/epub_translate.dart')
        .readAsStringSync();
    expect(ep.contains('bool force = false'), isTrue);
    expect(ep.contains('&& !force'), isTrue);
  });

  test('EPUB 译文：复制本页 + 导出已译 Markdown 入口与纯函数', () {
    final String ep = File('lib/translate_view/epub_translate.dart')
        .readAsStringSync();
    expect(ep.contains('epubTranslatedPageText('), isTrue);
    expect(ep.contains('epubTranslatedMarkdown('), isTrue);
    expect(ep.contains('epubTranslatedExportPath('), isTrue);
    expect(src.contains('_copyEpubPageTranslated(page)'), isTrue);
    expect(src.contains('_exportEpubTranslated'), isTrue);
    expect(
      src.contains('Clipboard.setData(ClipboardData(text: text))'),
      isTrue,
    );
    expect(src.contains('复制本页译文'), isTrue);
    expect(src.contains('导出已译 Markdown'), isTrue);
  });

  test('EPUB 译文回写真 EPUB：collectTranslations + rewriteEpubWithTranslations + 工具条/脚本入口', () {
    final String ep = File('lib/translate_view/epub_translate.dart')
        .readAsStringSync();
    expect(ep.contains('collectTranslations()'), isTrue);
    final String rw = File('lib/translate_view/epub_rewrite.dart')
        .readAsStringSync();
    expect(rw.contains('rewriteEpubWithTranslations('), isTrue);
    expect(rw.contains('epubTranslatedEpubPath('), isTrue);
    expect(src.contains("import 'translate_view/epub_rewrite.dart';"), isTrue);
    expect(src.contains('_exportTranslatedEpub'), isTrue);
    expect(src.contains('导出译文 EPUB'), isTrue);
    expect(src.contains("case 'epubexport':"), isTrue);
  });

  test('EPUB 译文：回写保留行内标签/受保护子树 + 打开译文 EPUB 双书入口', () {
    final String rw = File('lib/translate_view/epub_rewrite.dart')
        .readAsStringSync();
    expect(rw.contains('_kProtectedInlineTags'), isTrue);
    expect(rw.contains('_collectTextNodes(el, texts)'), isTrue);
    expect(src.contains('_openExportedEpub'), isTrue);
    expect(src.contains('openAfter: true'), isTrue);
    expect(src.contains('await _openTranslatedBook(path)'), isTrue);
    expect(src.contains('打开译文 EPUB（双书对照）'), isTrue);
  });

  test('PDF 翻译：扫描页 OCR 回退（文字层 <8 字符 → ocrSpansByPage 单页 + 缓存）', () {
    final String job = File('lib/translate_view/live_translate.dart')
        .readAsStringSync();
    expect(job.contains('textLayerTooEmptyForOcr('), isTrue);
    expect(job.contains('ocrSpansByPage('), isTrue);
    expect(job.contains('ensureOcrModelsDir('), isTrue);
    expect(job.contains("'OCR-FALLBACK page='"), isTrue);
    expect(job.contains('_ocrFallbackCache'), isTrue);
  });
}
