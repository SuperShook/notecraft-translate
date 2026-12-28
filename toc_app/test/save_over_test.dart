// 「保存到原文件」的五步安全流程：.bak 规则、失败不动原文件、成功才替换。
//
// 为什么这些断言值得写：这五步里任何一步顺序错了，用户的孤本就会被写成半截
// 文件——那是**没有第二份**的数据。所以这里逐条钉住"失败时原文件一个字节都没
// 变"，而不是只测 happy path。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/save_over.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('toc_save_over');
  });

  tearDown(() {
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  String pathOf(String name) => '${tmp.path}${Platform.pathSeparator}$name';

  /// 一份"PDF"：这里不解析内容（pdfium 在 flutter test 里没有平台实现），
  /// 只关心字节有没有被改动。
  File writeFakePdf(String name, List<int> bytes) {
    final File f = File(pathOf(name))..writeAsBytesSync(bytes);
    return f;
  }

  List<String> listDir() => tmp
      .listSync()
      .map((FileSystemEntity e) => e.path.split(Platform.pathSeparator).last)
      .toList()
    ..sort();

  group('备份文件名', () {
    test('.bak 不存在就用 .bak', () {
      expect(nextBackupPath(r'C:\x\a.pdf'), 'C:\\x\\a.pdf.bak');
    });

    test('.bak 已存在改用 .bak2、.bak3 …… 绝不覆盖', () {
      final Set<String> taken = <String>{
        'C:\\x\\a.pdf.bak',
        'C:\\x\\a.pdf.bak2',
      };
      expect(
        nextBackupPath(r'C:\x\a.pdf', exists: taken.contains),
        'C:\\x\\a.pdf.bak3',
      );
    });

    test('真文件：连续两次备份各自独立', () {
      final File source = writeFakePdf('a.pdf', <int>[1, 2, 3]);
      expect(nextBackupPath(source.path).endsWith('.bak'), isTrue);
      File('${source.path}.bak').writeAsBytesSync(<int>[9]);
      expect(nextBackupPath(source.path).endsWith('.bak2'), isTrue);
    });
  });

  group('成功路径', () {
    test('备份写下原字节、原文件换成新字节（页数/书签读数来自校验）', () async {
      final File source = writeFakePdf('a.pdf', <int>[
        37,
        80,
        68,
        70,
        1,
        2,
        3,
      ]);
      final List<int> before = source.readAsBytesSync();
      final List<String> steps = <String>[];

      final SaveOverResult result = await saveOverOriginal(
        originalPath: source.path,
        writeTemp: (String temp) async {
          File(temp).writeAsBytesSync(<int>[37, 80, 68, 70, 9, 9, 9]);
        },
        pageCounter: (String p) async => 3,
        bookmarkCounter: (String p) async => 12,
        onStep: steps.add,
      );

      // ① 备份：内容 == 替换前的原文件
      expect(result.backupPath, '${source.path}.bak');
      expect(File(result.backupPath).readAsBytesSync(), before);
      // ④ 原文件已是产物
      expect(source.readAsBytesSync(), <int>[37, 80, 68, 70, 9, 9, 9]);
      // ③ 校验读数
      expect(result.pageCount, 3);
      expect(result.bookmarkCount, 12);
      // 临时文件不留在目录里
      expect(listDir(), <String>['a.pdf', 'a.pdf.bak']);
      expect(steps.first.startsWith('backup:'), isTrue);
      expect(result.summary.contains('a.pdf.bak'), isTrue);
      expect(result.summary.contains('页数 3 页不变'), isTrue);
    });

    test('已有 .bak 时这次写 .bak2，旧 .bak 原样保留', () async {
      final File source = writeFakePdf('b.pdf', <int>[5, 5, 5]);
      File('${source.path}.bak').writeAsBytesSync(<int>[7, 7, 7]);

      final SaveOverResult result = await saveOverOriginal(
        originalPath: source.path,
        writeTemp: (String temp) async => File(temp).writeAsBytesSync(<int>[8]),
        pageCounter: (String p) async => 1,
        bookmarkCounter: (String p) async => 1,
      );

      expect(result.backupPath, '${source.path}.bak2');
      expect(File('${source.path}.bak').readAsBytesSync(), <int>[7, 7, 7]);
      expect(File(result.backupPath).readAsBytesSync(), <int>[5, 5, 5]);
      expect(source.readAsBytesSync(), <int>[8]);
    });
  });

  group('失败路径：原文件一个字节都不许变', () {
    test('页数变了 -> 不替换，临时文件删除', () async {
      final File source = writeFakePdf('c.pdf', <int>[1, 2, 3, 4]);
      final List<int> before = source.readAsBytesSync();

      await expectLater(
        saveOverOriginal(
          originalPath: source.path,
          writeTemp: (String temp) async =>
              File(temp).writeAsBytesSync(<int>[6, 6, 6]),
          pageCounter: (String p) async => p == source.path ? 4 : 5,
          bookmarkCounter: (String p) async => 9,
        ),
        throwsA(
          isA<SaveOverException>()
              .having((SaveOverException e) => e.stage, 'stage', '校验')
              .having(
                (SaveOverException e) => e.friendlyMessage,
                'friendlyMessage',
                contains('页数变了'),
              ),
        ),
      );

      expect(source.readAsBytesSync(), before);
      // 只剩原文件与备份：临时文件被清掉了
      expect(listDir(), <String>['c.pdf', 'c.pdf.bak']);
    });

    test('书签数为 0 -> 不替换（空白书签比没有更糟）', () async {
      final File source = writeFakePdf('d.pdf', <int>[1, 1]);
      final List<int> before = source.readAsBytesSync();

      await expectLater(
        saveOverOriginal(
          originalPath: source.path,
          writeTemp: (String temp) async => File(temp).writeAsBytesSync(<int>[2]),
          pageCounter: (String p) async => 2,
          bookmarkCounter: (String p) async => 0,
        ),
        throwsA(
          isA<SaveOverException>()
              .having((SaveOverException e) => e.stage, 'stage', '校验')
              .having(
                (SaveOverException e) => e.friendlyMessage,
                'friendlyMessage',
                contains('一条书签都没有'),
              ),
        ),
      );

      expect(source.readAsBytesSync(), before);
      expect(listDir(), <String>['d.pdf', 'd.pdf.bak']);
    });

    test('生成阶段抛异常 -> 中文原因 + 备份文件名，原文件不动', () async {
      final File source = writeFakePdf('e.pdf', <int>[1, 2]);
      final List<int> before = source.readAsBytesSync();

      await expectLater(
        saveOverOriginal(
          originalPath: source.path,
          writeTemp: (String temp) async => throw const FileSystemException(
            '写入失败',
            'x',
            OSError('拒绝访问。', 5),
          ),
          pageCounter: (String p) async => 2,
          bookmarkCounter: (String p) async => 1,
        ),
        throwsA(
          isA<SaveOverException>()
              .having((SaveOverException e) => e.stage, 'stage', '生成')
              .having(
                (SaveOverException e) => e.backupPath,
                'backupPath',
                '${source.path}.bak',
              )
              .having(
                (SaveOverException e) => e.friendlyMessage,
                'friendlyMessage',
                contains('原文件未改动'),
              ),
        ),
      );

      expect(source.readAsBytesSync(), before);
      expect(listDir(), <String>['e.pdf', 'e.pdf.bak']);
    });

    test('源文件不存在 -> 立刻失败，不留任何文件', () async {
      final String missing = pathOf('nope.pdf');
      await expectLater(
        saveOverOriginal(
          originalPath: missing,
          writeTemp: (String temp) async {},
        ),
        throwsA(
          isA<SaveOverException>()
              .having((SaveOverException e) => e.stage, 'stage', '检查源文件'),
        ),
      );
      expect(listDir(), isEmpty);
    });

    test('读不出源文件页数 -> 不开始备份', () async {
      final File source = writeFakePdf('f.pdf', <int>[1]);
      await expectLater(
        saveOverOriginal(
          originalPath: source.path,
          writeTemp: (String temp) async {},
          pageCounter: (String p) async => 0,
          bookmarkCounter: (String p) async => 1,
        ),
        throwsA(
          isA<SaveOverException>()
              .having((SaveOverException e) => e.stage, 'stage', '读取源文件'),
        ),
      );
      expect(listDir(), <String>['f.pdf']);
    });
  });
}
