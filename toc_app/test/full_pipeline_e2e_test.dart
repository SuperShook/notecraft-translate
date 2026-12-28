// 一键流水线端到端（真书、真 pdfium、真 OCR、真写盘）。
//
// 三条：
//   1. 30 页样本（无文字层）—— 完整跑 OCR -> 注入文字层 -> 书签/内链，证明链路与顺序；
//      全书 OCR 要 31 分钟，用样本验证正确性，报告里会写明"这是样本"。
//   2. 真书 465 页（本来就有文字层）—— 快路径：跳过 OCR 与注入，只补书签；
//      这条给出"真书规模"的书签/内链/文字层数字，几秒就能跑。
//   3. 真书 465 页（无文字层）—— 真·全书 OCR，默认跳过，只有设了 FULLPIPE_BIG=1 才跑。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/pdf/text_spans.dart';
import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

const String _sample30 = 'G:/OCRPDF/.tmp/fullpipe/book3_scan30.pdf';
const String _scan465 = 'G:/OCRPDF/.tmp/fullpipe/book3_scan465.pdf';
const String _withText465 = 'G:/OCRPDF/.tmp/e2e_book3/book3_no_outline.pdf';
const String _outDir = 'G:/OCRPDF/.tmp/fullpipe/out';

/// 独立算 sha256（Python 标准库 hashlib）：**不信任 Dart 侧的判断**。
String _sha256(String path) {
  final ProcessResult r = Process.runSync('python', <String>[
    '-c',
    'import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())',
    path,
  ]);
  if (r.exitCode != 0) {
    throw StateError('python sha256 失败 exit=${r.exitCode} ${r.stderr}');
  }
  return (r.stdout as String).trim();
}

String _outlineHead(List<TocNode> nodes, int take) => nodes
    .take(take)
    .map((TocNode n) => 'L${n.level} ${n.title}->p${n.page ?? 0}')
    .join(' | ');

void main() {
  // OCR 模型从 assets 读（rootBundle），必须先初始化 binding。
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory(_outDir).createSync(recursive: true);

  test('30 页样本（无文字层）：OCR -> 注入文字层 -> 书签/内链，一个输出文件', () async {
    final String shaBefore = _sha256(_sample30);
    final String out = '$_outDir/sample30_out.pdf';
    if (File(out).existsSync()) {
      File(out).deleteSync();
    }

    final List<String> progress = <String>[];
    final Stopwatch wall = Stopwatch()..start();
    final FullPipelineResult result = await runFullPipeline(
      inputPath: _sample30,
      outputPath: out,
      // 产品里没有自动找目录页了：目录页由用户点名（这份样本是 book3 的 30 页前缀）。
      options: const FullPipelineOptions(
        dpi: 150,
        tocPageOverride: <int>[11, 12],
        pageOffsetDelta: 7,
      ),
      onProgress: progress.add,
    );
    wall.stop();

    stdout.writeln(
      'E2E sample30: ${jsonEncode(<String, Object?>{
        'pages': result.pageCount,
        'pagesOcr': result.pagesOcr,
        'pagesStamped': result.pagesStamped,
        'bookmarks': result.bookmarksWritten,
        'links': result.linksWritten,
        'tocPages': result.tocPages,
        'entries': result.entryCount,
        'selfBookmarkAdded': result.selfBookmarkAdded,
        'stageMs': result.stageMs,
        'charsSampled': result.textLayerCharsSampled,
        'elapsedMs': result.elapsedMs,
        'wallMs': wall.elapsedMilliseconds,
        'progressCalls': progress.length,
      })}',
    );

    // ---- 源文件一个字节都没变（独立 Python 校验）
    expect(_sha256(_sample30), shaBefore, reason: '源文件不得被改动');

    // ---- 输出存在、页数一致
    expect(File(out).existsSync(), isTrue);
    expect(result.pageCount, 30);
    expect(result.pagesOcr, 30, reason: '无文字层的输入必须全书 OCR');
    expect(result.pagesStamped, greaterThan(0), reason: '必须真的注入文字层');
    expect(result.spansSource, 'ocr');

    // ---- 文字层可读：pdfium FPDFText_CountChars 抽 5 页 > 0
    final TextLayerScan scan = scanTextLayer(out);
    expect(scan.pageCount, 30);
    final List<int> sampled = result.textLayerCharsSampled;
    expect(sampled.length, 5, reason: '必须抽查 5 页');
    for (final int chars in sampled) {
      expect(chars, greaterThan(0), reason: '输出里这页的文字层必须可读');
    }
    expect(
      scan.pagesWithTextLayer,
      greaterThanOrEqualTo(20),
      reason: '注入后大部分页都该有文字层',
    );

    // ---- 书签写进了输出文件（从输出回读，不看返回值）
    final List<TocNode> outline = readOutline(out);
    expect(outline, isNotEmpty, reason: '输出必须带书签');
    stdout.writeln('E2E sample30 outline: ${_outlineHead(outline, 6)}');

    // ---- 进度回调：分阶段 + 页级（OCR 与 书签 两个阶段字样都必须出现）
    expect(progress.length, greaterThanOrEqualTo(10));
    expect(progress.any((String m) => m.contains('OCR')), isTrue);
    expect(progress.any((String m) => m.contains('注入文字层')), isTrue);
    expect(progress.any((String m) => m.contains('书签')), isTrue);
    expect(
      progress.any((String m) => RegExp(r'OCR 第 \d+/\d+ 页').hasMatch(m)),
      isTrue,
      reason: 'OCR 必须报页级进度',
    );
    expect(
      progress.any((String m) => RegExp(r'注入文字层 \d+/\d+').hasMatch(m)),
      isTrue,
      reason: '注入文字层必须报页级进度',
    );
  },
      timeout: const Timeout(Duration(minutes: 30)),
      // OCR 需要 flutter_onnxruntime 把模型解压到系统 temp（path_provider 插件），
      // flutter test 里没有插件实现 —— 这条只能用真进程跑（见报告里的 app 取证），
      // 所以默认跳过，设 FULLPIPE_OCR=1 才尝试。
      skip: Platform.environment['FULLPIPE_OCR'] == '1' && File(_sample30).existsSync()
          ? false
          : 'OCR 依赖 flutter_onnxruntime 插件（真进程），flutter test 下默认跳过');

  test('真书 465 页（本来就有文字层）：跳过 OCR/注入，只补书签 + 目录页自书签', () async {
    final String shaBefore = _sha256(_withText465);
    final String out = '$_outDir/book3_withtext_out.pdf';
    if (File(out).existsSync()) {
      File(out).deleteSync();
    }

    final List<String> progress = <String>[];
    final FullPipelineResult result = await runFullPipeline(
      inputPath: _withText465,
      outputPath: out,
      // 手动口径：目录页 p11-12，页码差值 +7（这本书实测的差值）。
      options: const FullPipelineOptions(
        tocPageOverride: <int>[11, 12],
        pageOffsetDelta: 7,
      ),
      onProgress: progress.add,
    );
    stdout.writeln(
      'E2E book3(text): ${jsonEncode(<String, Object?>{
        'pages': result.pageCount,
        'pagesOcr': result.pagesOcr,
        'pagesStamped': result.pagesStamped,
        'bookmarks': result.bookmarksWritten,
        'links': result.linksWritten,
        'dupes': result.linksSkippedAsDuplicate,
        'tocPages': result.tocPages,
        'entries': result.entryCount,
        'selfBookmarkAdded': result.selfBookmarkAdded,
        'stageMs': result.stageMs,
        'charsSampled': result.textLayerCharsSampled,
        'elapsedMs': result.elapsedMs,
      })}',
    );

    expect(_sha256(_withText465), shaBefore, reason: '源文件不得被改动');
    expect(File(out).existsSync(), isTrue);
    expect(result.pageCount, 465);
    expect(result.pagesOcr, 0, reason: '已有文字层：不该再 OCR');
    expect(result.pagesStamped, 0, reason: '已有文字层：不该重复注入');
    expect(result.bookmarksWritten, greaterThan(20));
    expect(result.linksWritten, greaterThan(20));

    // 文字层仍然可读（源文件本来就有，输出是增量的书签/内链）。
    final TextLayerScan scan = scanTextLayer(out);
    expect(scan.pagesWithTextLayer, 465);
    for (final int chars in result.textLayerCharsSampled) {
      expect(chars, greaterThan(0));
    }

    // 目录页自书签：书签树第一条就是「目录」，目标 = 第一个目录页。
    final List<TocNode> outline = readOutline(out);
    expect(outline, isNotEmpty);
    expect(outline.first.title, '目录', reason: '第一条必须是目录页自身书签（我们新增）');
    expect(outline.first.page, result.tocPages.first);
    stdout.writeln('E2E book3(text) outline head: ${_outlineHead(outline, 5)}');
    // 不重复：只有一条指向目录页的顶层条目。
    expect(
      outline
          .where((TocNode n) => n.level == 1 && n.page == result.tocPages.first)
          .length,
      1,
    );

    // ---- 进度回调：分阶段（OCR / 注入文字层 / 书签 三个阶段字样都要出现）
    expect(progress.length, greaterThanOrEqualTo(4));
    expect(progress.any((String m) => m.contains('OCR')), isTrue);
    expect(progress.any((String m) => m.contains('注入文字层')), isTrue);
    expect(progress.any((String m) => m.contains('书签')), isTrue);
    expect(progress.last, contains('完成'));
    stdout.writeln('E2E book3(text) progress[0..3]: ${progress.take(4).toList()}');
  }, timeout: const Timeout(Duration(minutes: 15)), skip: !File(_withText465).existsSync());


  test('注入警告合并：每页两条的 MediaBox 噪声合成一条，真警告原样保留', () {
    final List<String> merged = compactInjectionWarnings(<String>[
      'page 0: 文档 /MediaBox=[0.0, 0.0, 398.16, 627.36] 与 spans.json media_box=[0.0, 0.0, 395.52, 626.4] 不一致，按文档真值排版',
      'page 0: 声明的 display 395.52x626.40 != 文档推导 398.16x627.36，按文档推导值排版',
      'page 1: 文档 /MediaBox=[0.0, 0.0, 396.66, 669.68] 与 spans.json media_box=[0.0, 0.0, 396.0, 669.6] 不一致，按文档真值排版',
      '无法映射的码位 2 个（这些字的文字层会丢）：〇〇',
    ]);
    expect(merged.length, 2);
    expect(merged.first, contains('3 条'));
    expect(merged.last, contains('无法映射的码位'), reason: '真警告不能被吞掉');
    expect(
      compactInjectionWarnings(const <String>['别的警告']).length,
      1,
      reason: '没有 MediaBox 噪声时不该凭空多一条',
    );
  });

  test('真书 465 页（无文字层）：真·全书 OCR 跑通（FULLPIPE_BIG=1 才跑）', () async {
    final String out = '$_outDir/book3_scan465_out.pdf';
    if (File(out).existsSync()) {
      File(out).deleteSync();
    }
    final String shaBefore = _sha256(_scan465);
    final List<String> progress = <String>[];
    var lastLog = 0;
    final Stopwatch wall = Stopwatch()..start();
    final FullPipelineResult result = await runFullPipeline(
      inputPath: _scan465,
      outputPath: out,
      options: const FullPipelineOptions(
        tocPageOverride: <int>[11, 12],
        pageOffsetDelta: 7,
      ),
      onProgress: (String m) {
        progress.add(m);
        final int now = DateTime.now().millisecondsSinceEpoch;
        if (now - lastLog > 30000) {
          lastLog = now;
          stdout.writeln('BIG ${(wall.elapsedMilliseconds / 1000).toStringAsFixed(0)}s $m');
        }
      },
    );
    wall.stop();
    stdout.writeln(
      'E2E book3(scan465): ${jsonEncode(<String, Object?>{
        'pages': result.pageCount,
        'pagesOcr': result.pagesOcr,
        'pagesStamped': result.pagesStamped,
        'bookmarks': result.bookmarksWritten,
        'links': result.linksWritten,
        'tocPages': result.tocPages,
        'entries': result.entryCount,
        'selfBookmarkAdded': result.selfBookmarkAdded,
        'stageMs': result.stageMs,
        'charsSampled': result.textLayerCharsSampled,
        'elapsedMs': result.elapsedMs,
        'wallSeconds': (wall.elapsedMilliseconds / 1000).round(),
        'progressCalls': progress.length,
      })}',
    );
    expect(_sha256(_scan465), shaBefore);
    expect(File(out).existsSync(), isTrue);
    expect(result.pagesOcr, 465);
    expect(result.pagesStamped, greaterThan(300));
    final TextLayerScan scan = scanTextLayer(out);
    expect(scan.pagesWithTextLayer, greaterThan(300));
    final List<TocNode> outline = readOutline(out);
    expect(outline, isNotEmpty);
    stdout.writeln('E2E book3(scan465) outline head: ${_outlineHead(outline, 5)}');
  },
      timeout: const Timeout(Duration(minutes: 180)),
      skip: Platform.environment['FULLPIPE_BIG'] == '1' && File(_scan465).existsSync()
          ? false
          : '全书 OCR 依赖 flutter_onnxruntime 插件 + 约 40 分钟：FULLPIPE_BIG=1 才跑');
}
