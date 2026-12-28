// 防覆盖这条底线的单测：不经过界面，直接打 validateOutputPath / assertOutputWritable。
// 覆盖"看起来不一样、其实同一个文件"的几种写法（大小写、.. 折叠），
// 以及必须放行的正常情况。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/output_path.dart';

void main() {
  late Directory tmp;
  late File pdf;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('toc_app_path');
    pdf = File('${tmp.path}${Platform.pathSeparator}book.pdf')
      ..writeAsBytesSync(const <int>[1, 2, 3, 4]);
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  group('规范化与默认输出', () {
    test('默认输出是源文件同目录的 <原名>_bookmarked.pdf', () {
      final String out = defaultOutputPath(pdf.path);
      expect(baseName(out), 'book_bookmarked.pdf');
      expect(parentDirectory(out), parentDirectory(pdf.path));
    });

    test('没有 .pdf 后缀时自动补上', () {
      expect(ensurePdfExtension('C:/tmp/out'), 'C:/tmp/out.pdf');
      expect(ensurePdfExtension('C:/tmp/out.PDF'), 'C:/tmp/out.PDF');
      // 目录里的点不算扩展名
      expect(ensurePdfExtension('C:/tmp/a.b/out'), 'C:/tmp/a.b/out.pdf');
    });

    test('.. 折叠后与直接给的路径相同', () {
      final String parent = parentDirectory(pdf.path);
      final String dotted = joinPath(parent, '..') +
          Platform.pathSeparator +
          baseName(parent) +
          Platform.pathSeparator +
          baseName(pdf.path);
      expect(normalizeForCompare(dotted), normalizeForCompare(pdf.path));
    });

    test('大小写不同的同一路径在 Windows 上视为同一文件', () {
      if (!Platform.isWindows) {
        return;
      }
      expect(
        normalizeForCompare(pdf.path.toUpperCase()),
        normalizeForCompare(pdf.path.toLowerCase()),
      );
    });
  });

  group('写入前的硬闸', () {
    test('输出 == 输入：拒绝并给出明确原因', () {
      final String? bad = validateOutputPath(input: pdf.path, output: pdf.path);
      expect(bad, isNotNull);
      expect(bad!, contains('输出不能与源文件相同'));
    });

    test('输出 == 输入（大小写不同 / 带 .. 的写法）：同样拒绝', () {
      final String fancy = Platform.isWindows
          ? pdf.path.toUpperCase()
          : joinPath(parentDirectory(pdf.path), '..') +
                Platform.pathSeparator +
                baseName(parentDirectory(pdf.path)) +
                Platform.pathSeparator +
                baseName(pdf.path);
      expect(validateOutputPath(input: pdf.path, output: fancy), isNotNull);
    });

    test('assertOutputWritable 对相同路径抛 OutputPathException', () {
      expect(
        () => assertOutputWritable(input: pdf.path, output: pdf.path),
        throwsA(isA<OutputPathException>()),
      );
    });

    test('同目录不同名：放行', () {
      expect(
        validateOutputPath(input: pdf.path, output: defaultOutputPath(pdf.path)),
        isNull,
      );
    });

    test('完全不同的目录：放行', () {
      final Directory other = Directory.systemTemp.createTempSync('toc_app_out');
      addTearDown(() => other.deleteSync(recursive: true));
      expect(
        validateOutputPath(
          input: pdf.path,
          output: joinPath(other.path, 'out.pdf'),
        ),
        isNull,
      );
    });

    test('输出目录不存在：拒绝（否则写盘时才炸）', () {
      final String? bad = validateOutputPath(
        input: pdf.path,
        output: joinPath(joinPath(tmp.path, 'nope'), 'out.pdf'),
      );
      expect(bad, isNotNull);
      expect(bad!, contains('输出目录不存在'));
    });

    test('输出是目录：拒绝', () {
      final String dir = joinPath(tmp.path, 'adir');
      Directory(dir).createSync();
      final String? bad = validateOutputPath(input: pdf.path, output: dir);
      expect(bad, isNotNull);
      expect(bad!, contains('目录'));
    });

    test('空输出 / 不存在的源文件：拒绝', () {
      expect(validateOutputPath(input: pdf.path, output: '  '), isNotNull);
      expect(
        validateOutputPath(
          input: joinPath(tmp.path, 'nope.pdf'),
          output: pdf.path,
        ),
        isNotNull,
      );
    });
  });
}
