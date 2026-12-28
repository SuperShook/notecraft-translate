// 真书端到端：这条链走 flutter_ocr 真实的 previewTocAdd / applyTocAdd，
// 证明（1）输出 == 源文件时被硬闸拒绝、（2）另存为的自定义路径真的写出来了、
// （3）整个过程源文件字节不变（sha256 由外部脚本前后各算一次，见报告）。
import 'dart:io';

import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/output_path.dart';

const String _source = 'G:/OCRPDF/.tmp/e2e_book3/book3_no_outline.pdf';
const String _outDir = 'G:/OCRPDF/.tmp/preview_evidence/real_out';

void main() {
  test('真书：同路径被拒 + 自定义路径真的写出来 + 源文件不变', () async {
    final File source = File(_source);
    final int sourceLength = source.lengthSync();
    final DateTime sourceMtime = source.lastModifiedSync();

    // ---- 1. 防覆盖：输出 == 源文件必须被拒，且不会走到写盘
    expect(
      () => assertOutputWritable(input: _source, output: _source),
      throwsA(isA<OutputPathException>()),
    );
    expect(validateOutputPath(input: _source, output: _source), isNotNull);
    expect(source.lengthSync(), sourceLength, reason: '被拒后源文件不得变化');

    // ---- 2. 分析（只读，文字层路径，不跑 OCR）
    final TocAddPreview preview = await previewTocAdd(
      _source,
      const TocAddOptions(
        ocrMode: OcrMode.skipIfTextLayer,
        outlineMode: OutlineMode.replaceExisting,
        // 手动口径：目录页自己点（p11-12），页码差值自己填（+7）。
        tocPageOverride: <int>[11, 12],
        pageOffsetDelta: 7,
      ),
    );
    stdout.writeln(
      'PREVIEW pages=${preview.pageCount} tocPages=${preview.tocPages} '
      'entries=${preview.entryCount} spans=${preview.spansSource} '
      'existingOutline=${preview.existingOutlineCount}',
    );
    expect(preview.pageCount, greaterThan(0));
    expect(preview.entryCount, greaterThan(0));

    // ---- 3. 另存为：输出到源目录之外
    Directory(_outDir).createSync(recursive: true);
    final String out = '$_outDir/chosen_out.pdf';
    if (File(out).existsSync()) {
      File(out).deleteSync();
    }
    expect(validateOutputPath(input: _source, output: out), isNull);
    expect(
      parentDirectory(out).toLowerCase(),
      isNot(parentDirectory(_source).toLowerCase()),
      reason: '输出必须在源目录之外，才算"另存为"',
    );

    final TocAddResult result = await applyTocAdd(
      _source,
      out,
      preview,
      const TocAddOptions(
        ocrMode: OcrMode.skipIfTextLayer,
        outlineMode: OutlineMode.replaceExisting,
        tocPageOverride: <int>[11, 12],
        pageOffsetDelta: 7,
      ),
    );
    final File written = File(out);
    expect(written.existsSync(), isTrue);
    expect(written.lengthSync(), greaterThan(0));
    // 增量写入：体积只会略增（书签 + 内链的对象），不会把原书重写一遍。
    expect(written.lengthSync(), greaterThanOrEqualTo(sourceLength));
    expect(written.lengthSync() - sourceLength, lessThan(sourceLength * 0.05 + 65536));
    stdout.writeln(
      'APPLY out=${result.outputPath} bookmarks=${result.bookmarksWritten} '
      'links=${result.linksWritten} bytes=${written.lengthSync()} '
      'elapsedMs=${result.elapsedMs}',
    );

    // ---- 4. 源文件没被动过
    expect(source.lengthSync(), sourceLength);
    expect(source.lastModifiedSync(), sourceMtime);
  }, timeout: const Timeout(Duration(minutes: 10)), skip: !File(_source).existsSync());
}
