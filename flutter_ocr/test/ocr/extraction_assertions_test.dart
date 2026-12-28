import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/layout_detect.dart';
import 'package:flutter_ocr/ocr/translate/page_render_plan.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/pdf/text_spans.dart';

const String _pdf =
    'G:/OCRPDF/notecraft_reader/app/build/windows/x64/runner/Release/pdfcache/real-countries.pdf';
const String _dll =
    'G:/OCRPDF/notecraft_reader/app/build/windows/x64/runner/Release/pdfium.dll';

void main() {
  test('抽取层断言：ToC 粗体/学习目标分段/Key Terms 逐条/footer 边注/紧行距不并', () {
    if (!File(_pdf).existsSync() || !File(_dll).existsSync()) {
      markTestSkipped('样本 PDF 或 pdfium.dll 不存在，跳过抽取断言');
      return;
    }
    try {
      PdfiumFfi.instance.initLibrary();
    } catch (e) {
      markTestSkipped('pdfium 初始化失败: ' + e.toString());
      return;
    }
    final int textId = kLayoutLabels.indexOf('text');
    final List<LayoutBox> onebox = <LayoutBox>[
      LayoutBox(<double>[0, 0, 2000, 2400], 0.9, textId),
    ];

    // 1) ToC：'Democracy:' 是 HelveticaNeueLTStd-BdCn（粗体压缩体），必须整条标题都粗
    final List<Map<String, dynamic>> sp15 = spansFromTextLayer(
      _pdf,
      15,
      dpi: 200,
    );
    final List<TranslateBlock> bl15 = blocksFromSpans(
      page: 15,
      spans: sp15,
      layoutBoxes: onebox,
      dpi: 200,
    )!;
    final TranslateBlock tocEntry = bl15.firstWhere(
      (b) => b.sourceText.contains('Economy Connection'),
    );
    final List<List<int>>? runs = tocEntry.styleRuns;
    expect(runs, isNotNull, reason: 'ToC 条目应有字符级样式 runs');
    final bool hasBulletColor = runs!.any(
      (r) => r[0] == 0 && r[1] <= 2 && (r[2] & 0xFFFFFF) == 0xF7931D,
    );
    final bool labelBold = runs.any(
      (r) => r[0] <= 2 && r[1] >= 10 && (r[2] & (1 << 24)) != 0,
    );
    expect(hasBulletColor, isTrue, reason: '行首彩色 ■ 保留原色（不再被并成整行灰粗体）');
    expect(labelBold, isTrue, reason: "'Democracy:' 粗体压缩体必须判为 bold");

    // 2) 学习目标：1.1–1.7 各自成块（'1 .1' 空格 bug 回归会并成一段）
    final List<Map<String, dynamic>> sp26 = spansFromTextLayer(
      _pdf,
      26,
      dpi: 200,
    );
    final List<TranslateBlock> bl26 = blocksFromSpans(
      page: 26,
      spans: sp26,
      layoutBoxes: onebox,
      dpi: 200,
    )!;
    final List<TranslateBlock> objectives = bl26
        .where((b) => RegExp(r'^1\.[1-7]\s').hasMatch(b.sourceText.trim()))
        .toList();
    expect(
      objectives.length,
      greaterThanOrEqualTo(6),
      reason: '学习目标 1.1–1.7 应逐条成块',
    );
    expect(
      objectives.every(
        (b) => !RegExp(
          r'1\.[1-7].*1\.[1-7]',
        ).hasMatch(b.sourceText.trim().substring(3)),
      ),
      isTrue,
      reason: '一块不得同时含两条学习目标',
    );

    // 3) Key Terms：每行条目独立成块（'absolutism, p.N' 不与下一条并）
    final List<Map<String, dynamic>> sp47 = spansFromTextLayer(
      _pdf,
      47,
      dpi: 200,
    );
    final List<TranslateBlock> bl47 = blocksFromSpans(
      page: 47,
      spans: sp47,
      layoutBoxes: onebox,
      dpi: 200,
    )!;
    final List<TranslateBlock> entries = bl47
        .where(
          (b) => RegExp(r',\s*p\.\s*\d+\s*$').hasMatch(b.sourceText.trim()),
        )
        .toList();
    expect(
      entries.length,
      greaterThanOrEqualTo(3),
      reason: 'Key Terms 条目应各自成块',
    );
    expect(
      entries.any(
        (b) => RegExp(
          r'p\.\s*\d+.*p\.\s*\d+',
          dotAll: true,
        ).hasMatch(b.sourceText.trim()),
      ),
      isFalse,
      reason: '单块不得含多条 p.NN 条目',
    );

    // 4) footer 标签按内容区分：页底边注可译（footnote），页码/章名不译（header）
    final List<Map<String, dynamic>> sp50 = spansFromTextLayer(
      _pdf,
      50,
      dpi: 200,
    );
    final int footId = kLayoutLabels.indexOf('footer');
    final int headId = kLayoutLabels.indexOf('header');
    final List<LayoutBox> boxes50 = <LayoutBox>[
      LayoutBox(<double>[0, 150, 2000, 1660], 0.9, textId),
      LayoutBox(<double>[95, 1665, 420, 1780], 0.9, footId),
      LayoutBox(<double>[95, 95, 280, 140], 0.9, headId),
    ];
    final List<TranslateBlock> bl50 = blocksFromSpans(
      page: 50,
      spans: sp50,
      layoutBoxes: boxes50,
      dpi: 200,
    )!;
    TranslateBlock byText(String t) =>
        bl50.firstWhere((b) => b.sourceText.replaceAll('\n', ' ').trim() == t);
    expect(
      byText('Celts').kind,
      BlockKind.footnote,
      reason: "页底边注 'Celts' 必须可译",
    );
    expect(byText('Pre-Roman inhabitants of Europe.').kind, BlockKind.footnote);
    expect(
      bl50.any(
        (b) => b.sourceText.contains('Chapter 2') && b.kind == BlockKind.header,
      ),
      isTrue,
      reason: '页眉章名/页码保持不译',
    );

    // 5) p53 紧行距两行边注不得被 bbox 重叠误并成交错乱码
    final List<Map<String, dynamic>> sp53 = spansFromTextLayer(
      _pdf,
      53,
      dpi: 200,
    );
    final String all53 = sp53.map((s) => s['text'] as String).join(' | ');
    expect(all53.contains('Leloew'), isFalse, reason: '两行被并后按 x 排序的乱码不得再出现');
    expect(all53.contains('Lower house of Parliament'), isTrue);
    expect(all53.contains('important chamber'), isTrue);

    // 6) 竖排文字（p129 图表 y 轴 "Percent"，PDFium 字符角 4.71rad）：整词一个旋转 span，
    //    成块 rotation=90，翻译后按旋转 placement 排版（不再横排/被单元格切碎成乱码）
    final List<Map<String, dynamic>> sp129 = spansFromTextLayer(
      _pdf,
      129,
      dpi: 200,
    );
    final List<Map<String, dynamic>> rotSpans = sp129
        .where((s) => s['rotation'] == 90)
        .toList();
    expect(
      rotSpans.any((s) => (s['text'] as String).trim() == 'Percent'),
      isTrue,
      reason: 'p129 y 轴竖排 Percent 应识别为 rotation=90 的单个 span',
    );
    final List<TranslateBlock> bl129 = blocksFromSpans(
      page: 129,
      spans: sp129,
      layoutBoxes: onebox,
      dpi: 200,
    )!;
    final TranslateBlock rotBlk = bl129.firstWhere(
      (b) => b.rotation == 90 && b.sourceText.trim().contains('Percent'),
    );
    final PageRenderPlan rotPlan = buildRenderPlan(
      page: 129,
      blocks: <TranslateBlock>[rotBlk.withTranslation('百分比')],
      fontScale: 1.0,
    );
    expect(
      rotPlan.texts.any((t) => t.text.contains('百分比') && t.rotationDeg != 0),
      isTrue,
      reason: '竖排块译文必须按旋转 placement 输出（rotationDeg != 0）',
    );

    // 7) 图表/插图框里的文字层（p132 党派示意图 Communists/Greens/… 可选可拷）可译：
    //    image 框不再回落 BlockKind.other，框内文字按可译块输出
    final List<Map<String, dynamic>> sp131 = spansFromTextLayer(
      _pdf,
      131,
      dpi: 200,
    );
    final int imageId = kLayoutLabels.indexOf('image');
    final List<LayoutBox> boxes131 = <LayoutBox>[
      LayoutBox(<double>[0, 0, 1700, 1580], 0.9, textId),
      LayoutBox(<double>[90, 1600, 1250, 1740], 0.9, imageId),
      LayoutBox(<double>[0, 1760, 1700, 2400], 0.9, textId),
    ];
    final List<TranslateBlock> bl131 = blocksFromSpans(
      page: 131,
      spans: sp131,
      layoutBoxes: boxes131,
      dpi: 200,
    )!;
    final List<TranslateBlock> diag = bl131
        .where(
          (b) =>
              b.kind.translatable &&
              (b.sourceText.contains('Communists') ||
                  b.sourceText.contains('Socialists') ||
                  b.sourceText.contains('Neo-Gaullists')),
        )
        .toList();
    expect(
      diag.any((b) => b.sourceText.contains('Communists')),
      isTrue,
      reason: 'p132 示意图文字应成为可译块（以前 image 框文字 kind=other 不译）',
    );
    expect(
      diag.any((b) => b.sourceText.contains('Socialists')),
      isTrue,
      reason: 'p132 示意图 Socialists 标签应成为可译块',
    );

    // 8) 连字符断行控制字符（p17 文字层 "compara\x02 tive" / "popu\x02"）：
    //    提取时不能把 0x02 留在原文里，必须还原并拼回完整单词 comparative
    final List<Map<String, dynamic>> sp17 = spansFromTextLayer(
      _pdf,
      17,
      dpi: 200,
    );
    final String all17 = sp17.map((s) => s['text'] as String).join('|');
    expect(
      all17.codeUnits.any(
        (int u) => u < 0x20 && u != 0x09 && u != 0x0A && u != 0x0D,
      ),
      isFalse,
      reason: '提取文字层不得残留 0x02 等控制字符',
    );
    final List<TranslateBlock> bl17 = blocksFromSpans(
      page: 17,
      spans: sp17,
      layoutBoxes: onebox,
      dpi: 200,
    )!;
    expect(
      bl17.any(
        (b) =>
            b.sourceText.contains('comparative politics') &&
            !b.sourceText.contains('compara tive'),
      ),
      isTrue,
      reason: '跨行连字符词必须拼回 comparative（不是 compara tive）',
    );
    expect(
      bl17.every((b) => !b.sourceText.contains('\u0002')),
      isTrue,
      reason: '块原文不得含 0x02 控制字符',
    );

    // 9) p56 小标题 "Prime Ministers and Democracy"：升部字（P/i/M/i）按基线归回本行，
    //    不再被塞进上一行拆成 "P i"/"Mi i"/"r me n sters and Democracy" 乱码
    final List<Map<String, dynamic>> sp56 = spansFromTextLayer(
      _pdf,
      56,
      dpi: 200,
    );
    final List<TranslateBlock> bl56 = blocksFromSpans(
      page: 56,
      spans: sp56,
      layoutBoxes: onebox,
      dpi: 200,
    )!;
    expect(
      bl56.any((b) => b.sourceText.trim() == 'Prime Ministers and Democracy'),
      isTrue,
      reason: 'p56 小标题必须完整成一个块',
    );
    expect(
      bl56.any(
        (b) =>
            b.sourceText.contains('P i') ||
            b.sourceText.contains('Mi i') ||
            b.sourceText.contains('r me n sters'),
      ),
      isFalse,
      reason: 'p56 小标题不得被拆成乱码碎片',
    );
    // 10) p56 侧栏旁续行连字符词：b16 行尾 "the pres-" 接 b5 "ent royal family"，
    //     必须并在同一块里还原为 present（不再拆成两块、译成 "ent（系）"）
    expect(
      bl56.any((b) => b.sourceText.contains('the present royal family')),
      isTrue,
      reason: '绕排续行连字符词应拼回 present 并在同一块',
    );
    expect(
      bl56.any((b) => b.sourceText.trimLeft().startsWith('ent royal family')),
      isFalse,
      reason: '不得再有从词中间开始的 "ent royal family..." 碎片块',
    );
  });
}
