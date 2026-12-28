// IO 安全层：瞬时重试 / 错误翻译 / 输出预检 / 中间目录 / 发布。
//
// 这些用例对应三个真实缺陷（用户机器上偶发、我们复现过的那种）：
//   1. 中间文件落在用户的书目录里（RunScratch + publishOutputFile）；
//   2. 失败发生在干完活之后（preflightOutput 必须在重活之前）；
//   3. 原始 errno 直接抛给用户、且没有重试（translateIoError + withIoRetry）。
//
// 用真文件系统、真 errno：icacls 拒绝写入 = 5，PowerShell 以 FileShare.None 占住
// 文件 = 32。打桩 errno 只能证明「走了某个分支」，证明不了那条分支真能修好缺陷。
import 'dart:io';

import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

/// Everyone 的 SID：用 SID 而不是 "Everyone"，避免中文/英文系统的本地化差异。
const String _everyoneSid = r'*S-1-1-0';

Future<void> _denyWrite(String dir) async {
  final ProcessResult r = await Process.run('icacls', <String>[
    dir,
    '/deny',
    _everyoneSid + ':(W,D)',
  ]);
  if (r.exitCode != 0) {
    throw StateError('icacls /deny 失败: ' + r.stdout.toString() + ' ' + r.stderr.toString());
  }
}

Future<void> _restoreWrite(String dir) async {
  await Process.run('icacls', <String>[dir, '/remove:d', _everyoneSid]);
}

/// 先恢复 ACL 再删：别在开发机上留一个删不掉的目录。
Future<void> _forceDelete(Directory dir) async {
  try {
    await _restoreWrite(dir.path);
  } on Object {
    // 忽略。
  }
  try {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  } on FileSystemException {
    // 忽略：系统临时目录本来就会被清理。
  }
}

Directory _tempDir(String prefix) {
  final Directory d = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() => _forceDelete(d));
  return d;
}

void main() {
  group('错误翻译：用户要能照做，而不是看 errno', () {
    test('errno=5 -> 目标文件夹无法写入 + 换位置建议', () {
      final FileSystemException e = FileSystemException(
        'Cannot open file',
        r'E:\书\x.pdf.tmp.quick.pdf',
        const OSError('拒绝访问。', 5),
      );
      final String message = translateIoError(e, path: r'E:\书');
      expect(message, contains('目标文件夹无法写入'));
      expect(message, contains('更改…'));
      expect(message, contains(r'E:\书'), reason: '必须说清是哪个位置');
      expect(ioErrnoOf(e), 5);
    });

    test('errno=32 -> 文件正被其他程序使用', () {
      final FileSystemException e = FileSystemException(
        'Cannot open file',
        r'G:\x.pdf',
        const OSError('另一个程序正在使用此文件。', 32),
      );
      expect(translateIoError(e), contains('文件正被其他程序使用'));
    });

    test('errno=28 -> 磁盘空间不足，并带上所需大小', () {
      final FileSystemException e = FileSystemException(
        'write failed',
        r'G:\x.pdf',
        const OSError('磁盘空间不足。', 28),
      );
      final String message =
          translateIoError(e, needBytes: 3 * 1024 * 1024 * 1024);
      expect(message, contains('磁盘空间不足'));
      expect(message, contains('3.0 GB'));
    });

    test('errno=2/3 -> 目标文件夹不存在', () {
      for (final int errno in <int>[2, 3]) {
        final FileSystemException e = FileSystemException(
          'opendir',
          r'Q:\gone',
          OSError('系统找不到指定的路径。', errno),
        );
        expect(translateIoError(e), contains('目标文件夹不存在'));
      }
    });

    test('原始异常不吞：cause 里的 errno 一直拿得到', () {
      final OutputPreflightException pre = OutputPreflightException(
        '目标文件夹无法写入（可能被杀毒软件占用或被其他程序锁定）。',
        cause: FileSystemException(
          'Cannot open file',
          r'E:\书',
          const OSError('拒绝访问。', 5),
        ),
        path: r'E:\书',
      );
      expect(pre.errno, 5);
      expect(
        (pre.cause as FileSystemException).osError!.errorCode,
        5,
        reason: '界面上可展开的原始错误',
      );
      // 被流水线包一层之后仍然拿得到（用户要能给开发者贴 errno）。
      final QuickPipelineException wrapped = QuickPipelineException('预检', pre);
      expect(wrapped.errno, 5);
      expect(wrapped.friendlyMessage, contains('目标文件夹无法写入'));
      expect(wrapped.toString(), contains('原始错误'), reason: 'toString 带着原始异常');
    });

    test('非 IO 异常按原话给人看（中文提示不被翻译走样）', () {
      final String message = describeFailure(
        StateError('扫描到的前 30 页里没有目录页，请改用「完整处理」。'),
      );
      expect(message, contains('没有目录页'));
      expect(message, isNot(contains('StateError')));
    });
  });

  group('瞬时重试', () {
    test('errno=32 连抛两次后成功：真的重试了，且最终成功', () async {
      var calls = 0;
      final List<int> retried = <int>[];
      final String result = await withIoRetry(
        () {
          calls++;
          if (calls <= 2) {
            throw FileSystemException(
              'Cannot open file',
              'target',
              const OSError('另一个程序正在使用此文件。', 32),
            );
          }
          return 'ok';
        },
        delaysMs: const <int>[1, 1],
        onRetry: (int attempt, int errno) => retried.add(errno),
      );
      expect(result, 'ok');
      expect(calls, 3);
      expect(retried, <int>[32, 32]);
    });

    test('非瞬时错误（errno=13）不重试：重试等不来权限', () async {
      var calls = 0;
      await expectLater(
        withIoRetry(() {
          calls++;
          throw FileSystemException(
            'Cannot open file',
            'target',
            const OSError('权限不够。', 13),
          );
        }),
        throwsA(isA<FileSystemException>()),
      );
      expect(calls, 1);
    });

    test('重试用尽后上抛原异常（不吞成别的类型）', () async {
      var calls = 0;
      await expectLater(
        withIoRetry(
          () {
            calls++;
            throw FileSystemException(
              'Cannot open file',
              'target',
              const OSError('拒绝访问。', 5),
            );
          },
          delaysMs: const <int>[1, 1],
        ),
        throwsA(
          isA<FileSystemException>().having(
            (FileSystemException e) => e.osError?.errorCode,
            'errno',
            5,
          ),
        ),
      );
      expect(calls, 3, reason: '1 次 + 2 次重试');
    });

    test('真实瞬时占用（FileShare.None 持有 300ms）：重试之后写入成功', () async {
      final Directory tmp = _tempDir('io_retry_lock');
      final String sep = Platform.pathSeparator;
      final File target = File(tmp.path + sep + 'locked.bin')
        ..writeAsStringSync('v0');
      final File marker = File(tmp.path + sep + 'lock.marker');
      final File script = File(tmp.path + sep + 'hold.ps1');
      script.writeAsStringSync(
        'param([string]' + '\u0024' + 'Path, [string]' + '\u0024' + 'Marker, [int]' + '\u0024' + 'HoldMs)\n'
        + '\u0024' + "fs = [System.IO.File]::Open(" + '\u0024' + "Path, 'Open', 'ReadWrite', 'None')\n"
        + 'New-Item -ItemType File -Path ' + '\u0024' + 'Marker -Force | Out-Null\n'
        + 'Start-Sleep -Milliseconds ' + '\u0024' + 'HoldMs\n'
        + '\u0024' + 'fs.Close()\n',
      );

      Process holder;
      try {
        holder = await Process.start('powershell', <String>[
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          script.path,
          '-Path',
          target.path,
          '-Marker',
          marker.path,
          '-HoldMs',
          '300',
        ]);
      } on ProcessException {
        stdout.writeln('SKIP: 没有 powershell，无法伪造 FileShare.None 占用');
        return;
      }
      var waited = 0;
      while (!marker.existsSync() && waited < 20000) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        waited += 25;
      }
      expect(marker.existsSync(), isTrue, reason: '占用方必须先真的拿到句柄');

      // 占用期间写一次必然失败 —— 这就是要重试的那个 errno。
      try {
        target.writeAsStringSync('v1');
        fail('占用期间不该写成功，否则这个用例证明不了重试');
      } on FileSystemException catch (e) {
        expect(e.osError?.errorCode, 32,
            reason: 'FileShare.None 在 Dart 侧是 errno=32');
      }

      var calls = 0;
      await withIoRetry(() {
        calls++;
        target.writeAsStringSync('v1');
      });
      expect(calls, greaterThanOrEqualTo(2), reason: '第一次一定失败，必须真的重试过');
      expect(target.readAsStringSync(), 'v1');
      await holder.exitCode;
    });

    test('同步版重试（断点日志用）：注入 wait，不真睡', () {
      var calls = 0;
      final List<int> slept = <int>[];
      final int value = withIoRetrySync(
        () {
          calls++;
          if (calls == 1) {
            throw FileSystemException(
              'Cannot open file',
              'journal',
              const OSError('拒绝访问。', 5),
            );
          }
          return 7;
        },
        delaysMs: const <int>[5],
        wait: slept.add,
      );
      expect(value, 7);
      expect(calls, 2);
      expect(slept, <int>[5]);
    });
  });

  group('输出预检：失败必须发生在重活之前', () {
    test('可写目录：通过，并回报所需空间', () async {
      final Directory tmp = _tempDir('preflight_ok');
      final String sep = Platform.pathSeparator;
      final File input = File(tmp.path + sep + 'in.pdf')
        ..writeAsBytesSync(List<int>.filled(2 * 1024 * 1024, 7));
      final String out = tmp.path + sep + 'out.pdf';

      final OutputPreflight pre = await preflightOutput(
        inputPath: input.path,
        outputPath: out,
      );
      expect(pre.outputDir, tmp.path);
      expect(pre.requiredBytes, 4 * 1024 * 1024, reason: '输入大小 × 2');
      // 探测文件不能留在用户目录里。
      expect(
        tmp
            .listSync()
            .map((FileSystemEntity e) => e.path)
            .where((String p) => p.contains('.ocrpdf-probe-')),
        isEmpty,
      );
      expect(File(out).existsSync(), isFalse, reason: '预检不该产出文件');
    });

    test('不可写目录（icacls 拒绝写入）：预检就失败，errno=5 仍在 cause 里', skip: Platform.isWindows ? null : '需要 Windows icacls', () async {
      final Directory tmp = _tempDir('preflight_denied');
      final String sep = Platform.pathSeparator;
      final File input = File(tmp.path + sep + 'in.pdf')
        ..writeAsBytesSync(List<int>.filled(1024 * 1024, 7));
      final Directory denied = Directory(tmp.path + sep + 'ro')..createSync();
      await _denyWrite(denied.path);
      addTearDown(() => _restoreWrite(denied.path));

      Object? caught;
      try {
        await preflightOutput(
          inputPath: input.path,
          outputPath: denied.path + sep + 'out.pdf',
        );
        fail('不可写目录不该通过预检');
      } on Object catch (e) {
        caught = e;
      }
      expect(caught, isA<OutputPreflightException>());
      final OutputPreflightException e = caught as OutputPreflightException;
      expect(e.errno, 5, reason: '原始 errno 必须能从 cause 拿到');
      expect((e.cause as FileSystemException).osError!.errorCode, 5,
          reason: 'cause 就是那个原始异常');
      expect(e.friendlyMessage, contains('目标文件夹无法写入'));
      expect(e.friendlyMessage, contains('更改…'));
      expect(e.friendlyMessage, contains(denied.path));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('空间不够：预检就失败，errno=28 + 需要多少空间', () async {
      final Directory tmp = _tempDir('preflight_nospace');
      final String sep = Platform.pathSeparator;
      final File input = File(tmp.path + sep + 'in.pdf')
        ..writeAsBytesSync(List<int>.filled(1024 * 1024, 7));
      Object? caught;
      try {
        await preflightOutput(
          inputPath: input.path,
          outputPath: tmp.path + sep + 'out.pdf',
          // 注入：目标盘只剩 1 MB，而需要 2 MB。
          freeBytesOf: (String dir) => 1024 * 1024,
        );
      } on Object catch (e) {
        caught = e;
      }
      expect(caught, isA<OutputPreflightException>());
      final OutputPreflightException e = caught as OutputPreflightException;
      expect(e.errno, 28);
      expect(e.friendlyMessage, contains('磁盘空间不足'));
      expect(e.friendlyMessage, contains('2 MB'));
    });

    test('目标目录不存在：预检负责建出来（建不出来才报错）', () async {
      final Directory tmp = _tempDir('preflight_mkdir');
      final String sep = Platform.pathSeparator;
      final File input = File(tmp.path + sep + 'in.pdf')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      final String nested = <String>[tmp.path, 'a', 'b', 'out.pdf'].join(sep);
      await preflightOutput(inputPath: input.path, outputPath: nested);
      expect(
        Directory(<String>[tmp.path, 'a', 'b'].join(sep)).existsSync(),
        isTrue,
      );
    });
  });

  group('中间目录 / 发布', () {
    test('RunScratch 在系统临时目录下，dispose 之后不在了', () {
      final RunScratch scratch = RunScratch.create(tag: 'book3.pdf');
      final String root = Directory.systemTemp.path;
      expect(scratch.dir.path.startsWith(root), isTrue);
      expect(scratch.dir.path, contains(RunScratch.rootName));
      expect(scratch.dir.existsSync(), isTrue);
      final String inside = scratch.file('inject.pdf');
      expect(inside.startsWith(scratch.dir.path), isTrue);
      File(inside).writeAsBytesSync(<int>[1, 2, 3]);
      scratch.dispose();
      expect(scratch.dir.existsSync(), isFalse);
      expect(File(inside).existsSync(), isFalse);
    });

    test('发布：跨卷（系统 temp -> 别的盘）走拷贝 + 原子改名，覆盖旧输出', () async {
      final Directory tmp = _tempDir('publish_cross_volume');
      final String sep = Platform.pathSeparator;
      final File src = File(
        Directory.systemTemp.path + sep + 'publish_src_' + pid.toString() + '.pdf',
      )..writeAsBytesSync(List<int>.filled(256 * 1024, 42));
      addTearDown(() {
        if (src.existsSync()) {
          src.deleteSync();
        }
      });
      final String out = tmp.path + sep + 'book.pdf';
      File(out).writeAsBytesSync(<int>[9, 9, 9], flush: true); // 旧输出（会被覆盖）

      await publishOutputFile(from: src.path, outputPath: out);

      expect(File(out).lengthSync(), 256 * 1024);
      expect(File(out).readAsBytesSync().first, 42);
      expect(
        File(out + '.publishing').existsSync(),
        isFalse,
        reason: '发布用的同卷临时名必须清掉（用户目录里不能留半成品）',
      );
    });

    test('发布：同卷直接 rename（不留中间名，且原子）', () async {
      final Directory tmp = _tempDir('publish_same_volume');
      final String sep = Platform.pathSeparator;
      final File src = File(tmp.path + sep + 'out.pdf')
        ..writeAsBytesSync(List<int>.filled(1024, 5));
      final String out = tmp.path + sep + 'book.pdf';
      await publishOutputFile(from: src.path, outputPath: out);
      expect(File(out).lengthSync(), 1024);
      expect(src.existsSync(), isFalse, reason: '同卷 rename 是移动');
      expect(File(out + '.publishing').existsSync(), isFalse);
    });

    test('发布：源不存在时明确报错（不静默产出空文件）', () async {
      final Directory tmp = _tempDir('publish_missing');
      final String sep = Platform.pathSeparator;
      await expectLater(
        publishOutputFile(
          from: tmp.path + sep + 'nope.pdf',
          outputPath: tmp.path + sep + 'book.pdf',
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(File(tmp.path + sep + 'book.pdf').existsSync(), isFalse);
    });
  });

  group('断点日志：名字说明它是断点，位置在输出旁边', () {
    test('pathFor 贴输出、不在系统临时目录、文件名带 resume', () {
      const String out = r'E:\书\book_bookmarked.pdf';
      final String journal = SpansJournal.pathFor(out);
      expect(journal, startsWith(out), reason: '必须与输出同目录同卷');
      expect(journal, contains('resume'), reason: '文件名要说明是断点文件');
      expect(journal.contains(Directory.systemTemp.path), isFalse);
    });

    test('写进去的页能原样读回来（续跑靠它）', () {
      final Directory tmp = _tempDir('journal_roundtrip');
      final String sep = Platform.pathSeparator;
      final String out = tmp.path + sep + 'book.pdf';
      final String journalPath = SpansJournal.pathFor(out);
      final SpansJournal journal =
          SpansJournal.read(journalPath, pageCount: 3, dpi: 200);
      expect(journal.found, isFalse);
      journal.append(0, <String, dynamic>{
        'spans': <Object?>[
          <String, dynamic>{'text': '目录', 'box': <double>[1, 2, 3, 4]},
        ],
        'source': <String, dynamic>{'dpi': 200.0},
      });
      journal.close();

      final SpansJournal again =
          SpansJournal.read(journalPath, pageCount: 3, dpi: 200);
      expect(again.found, isTrue);
      expect(again.pages.keys, <int>[0]);
      expect(again.pages[0]!['spans'], isA<List<Object?>>());
      expect(again.badLines, 0);
      expect(again.discardedPages, 0);
    });
  });
}
