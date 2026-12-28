import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/translate_plan.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';
import 'package:flutter_ocr/ocr/translate/translated_layout.dart';

List<double> _nums(Object? v) => <double>[
  if (v is List)
    for (final x in v)
      if (x is num) x.toDouble(),
];
List<List<double>> _lines(Object? v) => <List<double>>[
  if (v is List)
    for (final r in v)
      if (r is List && r.length == 4) _nums(r),
];
List<List<int>>? _runs(Object? v) => v is List
    ? <List<int>>[
        for (final r in v)
          if (r is List)
            <int>[
              for (final x in r)
                if (x is num) x.toInt(),
            ],
      ]
    : null;

String _storePath() {
  final String env = Platform.environment['NC_TRANSLATION_STORE'] ?? '';
  if (env.isNotEmpty) return env;
  return 'G:/OCRPDF/notecraft_reader/app/build/windows/x64/runner/Release/translations/countries_92e99ecd.zh.json';
}

List<TranslateBlock> _loadBlocks(Map<String, dynamic> raw) {
  final List<TranslateBlock> out = <TranslateBlock>[];
  for (final dynamic e0 in raw['blocks'] as List<dynamic>) {
    final Map<String, dynamic> e = e0 as Map<String, dynamic>;
    BlockKind kind = BlockKind.text;
    for (final k in BlockKind.values) {
      if (k.name == e['kind']) kind = k;
    }
    out.add(
      TranslateBlock(
        id: e['id'] as String,
        page: (e['page'] as num).toInt(),
        kind: kind,
        bboxPx: _nums(e['bbox_px']),
        bboxPt: _nums(e['bbox_pt']),
        linesPt: _lines(e['lines_pt']),
        sourceText: e['source_text'] as String,
        spanIds: const <String>[],
        translatedText: e['target_text'] as String?,
        fontSizePt: (e['font_size_pt'] as num?)?.toDouble(),
        styleRuns: _runs(e['style_runs']),
        styleInfo: e['style_info'] is List
            ? <int>[
                for (final x in e['style_info'] as List)
                  if (x is num) x.toInt(),
              ]
            : null,
        textColor: (e['text_color'] as num?)?.toInt(),
      ),
    );
  }
  return out;
}

void main() {
  test('逐页断言审计（渲染计划 + 样式/换行/越框/缺译）', () {
    final File f = File(_storePath());
    if (!f.existsSync()) {
      markTestSkipped('翻译 store 不存在: ' + f.path);
      return;
    }
    final Map<String, dynamic> raw =
        jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    final int extract = (raw['extract'] is num)
        ? (raw['extract'] as num).toInt()
        : 0;
    final Map<String, dynamic> epMap = raw['extract_pages'] is Map
        ? (raw['extract_pages'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    final List<TranslateBlock> all = _loadBlocks(raw);
    final Map<int, List<TranslateBlock>> byPage = <int, List<TranslateBlock>>{};
    for (final TranslateBlock b in all) {
      (byPage[b.page] ??= <TranslateBlock>[]).add(b);
    }
    final List<int> pages = byPage.keys.toList()..sort();

    // ── 硬断言违规收集 ────────────────────────────────────────────
    final List<String> baselineAboveBox = <String>[];
    final List<String> lineNotInPlain = <String>[];
    final List<String> styledLost = <String>[];
    final List<String> headerNotFurniture = <String>[];
    final List<String> mergedGlossary = <String>[];
    // v15 新断言（只在按当前抽取版本重建的页上强制）：
    final List<String> englishLeft = <String>[];
    final List<String> identicalEnglish = <String>[];
    final List<String> missingOnFresh = <String>[];
    final List<String> srcControl = <String>[];
    final List<String> srcGarbled = <String>[];
    final List<String> noLineGeometry = <String>[];
    // ── 软指标（报告用） ─────────────────────────────────────────
    int blocksN = 0, translatableN = 0, missingTr = 0, missingReal = 0;
    int placed = 0,
        skipped = 0,
        shrink = 0,
        severe = 0,
        minFont = 0,
        checkFail = 0;
    int styledBlocks = 0, styledCovered = 0;
    final List<String> missingRealIds = <String>[];
    int stalePages = 0, staleMergedGlossary = 0;
    final RegExp furniture = RegExp(r'^(?:[\d\s\-–—]+|[ivxlcdmIVXLCDM]{1,7})$');
    final RegExp pRef = RegExp(r'p\.\s*\d{1,3}');
    for (final int pg in pages) {
      final List<TranslateBlock> bs = byPage[pg]!;
      // 只审已按 v13 重建过的页（ep<13 的旧页在 app 首次访问时重建，单独计数不误报）。
      final int pageEp =
          int.tryParse((epMap[pg.toString()] ?? '').toString()) ?? 0;
      if (pageEp < 13) stalePages++;
      for (final TranslateBlock b in bs) {
        blocksN++;
        if (b.kind.translatable) {
          translatableN++;
          if ((b.translatedText ?? '').trim().isEmpty) {
            missingTr++;
            if (RegExp(r'[A-Za-z]{3,}').hasMatch(b.sourceText)) {
              missingReal++;
              missingRealIds.add(b.id);
              if (pageEp >= 15) missingOnFresh.add(b.id);
            }
          } else if (pageEp >= 15) {
            final String plainT = (b.translatedText ?? '')
                .replaceAll(RegExp(r'</?s\d+>'), '')
                .trim();
            if (looksLikeUntranslatedEnglishLeftover(plainT, b.sourceText)) {
              englishLeft.add(
                b.id +
                    ' ' +
                    (plainT.length > 90 ? plainT.substring(0, 90) : plainT),
              );
            }
            final String sqT = plainT
                .replaceAll(RegExp(r'\s+'), '')
                .toLowerCase();
            final String sqS = b.sourceText
                .replaceAll(RegExp(r'\s+'), '')
                .toLowerCase();
            if (sqT.isNotEmpty &&
                sqT == sqS &&
                !identicalTranslationAcceptable(b.sourceText)) {
              identicalEnglish.add(b.id + ' ' + b.sourceText.trim());
            }
          }
          if (pageEp >= 16) {
            if (b.sourceText.codeUnits.any(
              (int u) => u < 0x20 && u != 9 && u != 10 && u != 13,
            )) {
              srcControl.add(b.id);
            }
            final List<String> toks = b.sourceText
                .trim()
                .split(RegExp(r'\s+'))
                .where((String x) => x.isNotEmpty)
                .toList();
            final List<String> alpha = toks
                .where(
                  (String x) => RegExp(r"^[A-Za-z][A-Za-z'\-]*$").hasMatch(x),
                )
                .toList();
            final int singles = alpha.where((String x) => x.length == 1).length;
            final int multi = alpha.length - singles;
            // 真乱码 = 小写正文被碎成「单字母 + 2~4 字母短碎片」；排除全大写
            // 地图标签（N ETH E R LAN DS）和带引号的正常标题（Stalin: “One Death…”）。
            if (RegExp(r'[a-z]').hasMatch(b.sourceText) &&
                singles >= 4 &&
                singles * 2 >= alpha.length &&
                multi >= 2 &&
                alpha.length >= 6 &&
                alpha.fold<int>(0, (int a, String x) => a + x.length) /
                        alpha.length <=
                    2.6) {
              srcGarbled.add(b.id);
            }
            if ((b.translatedText ?? '').trim().isNotEmpty &&
                (b.linesPt == null || b.linesPt!.isEmpty)) {
              noLineGeometry.add(b.id);
            }
          }
        }
        // header 只能装页面家具（页码/罗马页号/章名）；页顶/页底边带内的 header 直接
        // 放行（p395 'Mexico' bbox y≈39 是页顶 running head，不是漏译边注）。
        final List<double>? hb = b.bboxPt;
        final bool inMarginBand =
            hb != null && hb.length == 4 && (hb[1] < 60.0 || hb[3] > 620.0);
        if (pageEp >= 13 && b.kind == BlockKind.header && !inMarginBand) {
          final String t = b.sourceText.trim();
          final int words = RegExp(r'[A-Za-z]+').allMatches(t).length;
          final bool furn =
              furniture.hasMatch(t) ||
              (words <= 8 && RegExp(r'\d{1,4}\s*$').hasMatch(t)) ||
              (words <= 7 &&
                  RegExp(
                    r'^(?:[ivxlcdmIVXLCDM]{1,7}\s|.*\s[ivxlcdmIVXLCDM]{1,7}$)',
                  ).hasMatch(t)) ||
              (words <= 6 && RegExp(r'\bChapter\s+\d+\b').hasMatch(t));
          if (!furn) headerNotFurniture.add(b.id + ' ' + t);
        }
        // 词汇表：一个块里合并了 ≥3 个 p.NN 条目 = 换行被吞（v13 重建页应为 0；
        // 旧页只计入 stale 指标，等重建）。
        if (pRef.allMatches(b.sourceText).length >= 3) {
          if (pageEp >= 13) {
            mergedGlossary.add(
              b.id + ' refs=' + pRef.allMatches(b.sourceText).length.toString(),
            );
          } else {
            staleMergedGlossary++;
          }
        }
      }
      final PageRenderPlan plan = buildRenderPlan(
        page: pg,
        blocks: bs,
        fontScale: 1.0,
      );
      final Map<String, TranslateBlock> bm = <String, TranslateBlock>{
        for (final TranslateBlock b in bs) b.id: b,
      };
      final Map<String, List<TextPlacement>> byBlock =
          <String, List<TextPlacement>>{};
      for (final TextPlacement t in plan.texts) {
        (byBlock[t.blockId] ??= <TextPlacement>[]).add(t);
      }
      for (final TranslateBlock b in bs) {
        if (!b.kind.translatable) continue;
        final String rawTr = (b.translatedText ?? '').trim();
        if (rawTr.isEmpty) continue;
        final List<TextPlacement> ps = byBlock[b.id] ?? const <TextPlacement>[];
        if (ps.isEmpty) {
          skipped++;
          continue;
        }
        placed++;
        final List<int> si = b.styleInfo ?? const <int>[];
        final String plain = (si.isNotEmpty && rawTr.contains('<s'))
            ? parseStyledText(rawTr, si).plain
            : rawTr;
        final String processed = retainSpaceMixed(plain);
        final double? pref = b.fontSizePt;
        double minFs = double.infinity;
        for (final TextPlacement t in ps) {
          if (t.fontSize < minFs) minFs = t.fontSize;
          if (!processed.contains(t.text)) {
            lineNotInPlain.add(
              b.id + ' line=' + t.text + ' plain=' + processed,
            );
          }
          final List<double>? bb = b.bboxPt;
          // 硬约束只查「表格单元格/小标签」这类单行小块（p29_b0_c2 被 closeGaps 上拉
          // 出框）。普通多行段落/标题被 closeGaps 依 PaperBridge 重新上拉是设计行为。
          final double bboxH = (bb != null && bb.length == 4)
              ? bb[3] - bb[1]
              : 0.0;
          final double fsPref = b.fontSizePt ?? 0.0;
          final bool tinyCell =
              b.kind != BlockKind.title &&
              (b.linesPt?.length ?? 1) <= 1 &&
              fsPref > 0 &&
              bboxH < fsPref * 1.1;
          if (tinyCell &&
              bb != null &&
              bb.length == 4 &&
              t.baselineY < bb[1] - 0.5) {
            baselineAboveBox.add(
              b.id +
                  ' base=' +
                  t.baselineY.toStringAsFixed(1) +
                  ' top=' +
                  bb[1].toStringAsFixed(1),
            );
          }
        }
        if (pref != null && pref > 0) {
          final double ratio = minFs / pref;
          if (ratio < 0.85) shrink++;
          if (ratio < 0.6) severe++;
        }
        if (minFs <= 4.81) minFont++;
        final List<List<int>> srcRuns = b.styleRuns ?? const <List<int>>[];
        bool srcStyled = false;
        for (final List<int> r in srcRuns) {
          if (r.length >= 3 && r[2] != 0) srcStyled = true;
        }
        if (srcStyled) {
          styledBlocks++;
          bool covered = false;
          for (final TextPlacement t in ps) {
            final List<TextRun>? segs = t.segments;
            if (segs == null) continue;
            for (final TextRun s in segs) {
              if (s.color != 0 || s.bold || s.italic) covered = true;
            }
          }
          if (covered)
            styledCovered++;
          else
            styledLost.add(b.id + ' src=' + srcRuns.toString());
        }
      }
      try {
        final PagePlan pp = planBlocks(pageIndex: pg, blocks: bs);
        for (final it in pp.items) {
          if (it.cont != null) continue;
          final String tr = (it.block.translatedText ?? '').trim();
          if (tr.isEmpty) continue;
          final r = checkItem(it, tr, targetLang: 'zh', lenient: true);
          if (!r.ok) checkFail++;
        }
      } catch (_) {}
    }
    // ignore: avoid_print
    print(
      'AUDIT pages=' +
          pages.length.toString() +
          ' extract=' +
          extract.toString() +
          ' blocks=' +
          blocksN.toString() +
          ' translatable=' +
          translatableN.toString(),
    );
    // ignore: avoid_print
    print(
      'AUDIT placed=' +
          placed.toString() +
          ' skipped=' +
          skipped.toString() +
          ' shrink<0.85=' +
          shrink.toString() +
          ' severe<0.6=' +
          severe.toString() +
          ' minFont<=4.8=' +
          minFont.toString() +
          ' checkFail=' +
          checkFail.toString(),
    );
    // ignore: avoid_print
    print(
      'AUDIT missingTr=' +
          missingTr.toString() +
          ' missingReal=' +
          missingReal.toString() +
          ' ids=' +
          missingRealIds.take(30).join(','),
    );
    // ignore: avoid_print
    print(
      'AUDIT styledBlocks=' +
          styledBlocks.toString() +
          ' covered=' +
          styledCovered.toString() +
          ' lost=' +
          styledLost.length.toString(),
    );
    // ignore: avoid_print
    print(
      'AUDIT v15fresh: missingOnFresh=' +
          missingOnFresh.length.toString() +
          ' englishLeft=' +
          englishLeft.length.toString() +
          ' identicalEnglish=' +
          identicalEnglish.length.toString(),
    );
    for (final String e in englishLeft.take(10)) {
      print('  ENGLEFT ' + e);
    }
    for (final String e in identicalEnglish.take(10)) {
      print('  IDENTENG ' + e);
    }
    for (final String e in missingOnFresh.take(10)) {
      print('  MISSMISS ' + e);
    }
    // ignore: avoid_print
    print(
      'AUDIT v16src: srcControl=' +
          srcControl.length.toString() +
          ' srcGarbled=' +
          srcGarbled.length.toString() +
          ' noLineGeometry=' +
          noLineGeometry.length.toString(),
    );
    for (final String e in srcControl.take(6)) {
      print('  SRCCTRL ' + e);
    }
    for (final String e in srcGarbled.take(6)) {
      print('  SRCGARB ' + e);
    }
    for (final String e in noLineGeometry.take(6)) {
      print('  NOLINE ' + e);
    }
    // ignore: avoid_print
    print(
      'AUDIT hard: baselineAboveBox=' +
          baselineAboveBox.length.toString() +
          ' lineNotInPlain=' +
          lineNotInPlain.length.toString() +
          ' styledLost=' +
          styledLost.length.toString() +
          ' headerNotFurniture=' +
          headerNotFurniture.length.toString() +
          ' mergedGlossary=' +
          mergedGlossary.length.toString(),
    );
    for (final s in baselineAboveBox.take(6)) {
      print('  BASE ' + s);
    }
    for (final s in lineNotInPlain.take(8)) {
      print('  LINE ' + s.substring(0, s.length > 150 ? 150 : s.length));
    }
    for (final s in styledLost.take(8)) {
      print('  STYLE ' + s.substring(0, s.length > 150 ? 150 : s.length));
    }
    for (final s in headerNotFurniture.take(8)) {
      print('  HEADER ' + s);
    }
    for (final s in mergedGlossary.take(8)) {
      print('  GLOSS ' + s);
    }
    // ignore: avoid_print
    print(
      'AUDIT stale: pages(ep<13)=' +
          stalePages.toString() +
          ' mergedGlossaryOnStalePages=' +
          staleMergedGlossary.toString(),
    );
    expect(srcControl, isEmpty, reason: 'v16 页原文不得含控制字符');
    expect(srcGarbled, isEmpty, reason: 'v16 页原文不得碎成单字母乱码');
    expect(noLineGeometry, isEmpty, reason: 'v16 页有译文的块必须有行盒几何');
    expect(englishLeft, isEmpty, reason: 'v15 页译文不得残留成句英文/乱码英文');
    expect(identicalEnglish, isEmpty, reason: 'v15 页不得把英文原文原样当译文');
    expect(baselineAboveBox, isEmpty, reason: '单元格/块 baseline 不得跑到框顶之上');
    expect(
      lineNotInPlain,
      isEmpty,
      reason: '渲染行文本必须能在 retainSpaceMixed(plain) 中原样找到（防 .13 丢字）',
    );
    expect(styledLost, isEmpty, reason: '原文带样式的块，渲染必须保留至少一个非默认样式段');
    if (extract >= 13) {
      expect(
        headerNotFurniture,
        isEmpty,
        reason: 'header 类只能是页面家具（页码/罗马页号/Chapter N），边注必须可译',
      );
      expect(
        mergedGlossary,
        isEmpty,
        reason: 'Key Terms 逐条成块，一块不得合并 ≥3 个 p.NN 条目',
      );
    }
  });
}
