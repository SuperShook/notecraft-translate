// 输出位置与临时文件的端到端（真 pdfium、真写盘；不需要 OCR 插件）。
//
// 覆盖验收里最要命的那条（b）：**保存不了这件事必须发生在 OCR 之前**。
// 这里的输入选的是「没有文字层」的 30 页样本 —— 如果预检没拦住，用例会一路走到
// OCR 然后炸在 MissingPluginException 上（flutter test 里没有原生插件）。
// 所以：这条用例能通过，本身就证明它根本没走到 OCR。
import 'dart:io';

import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

const String _sample30 = 'G:/OCRPDF/.tmp/fullpipe/book3_scan30.pdf';
const String _withText465 = 'G:/OCRPDF/.tmp/e2e_book3/book3_no_outline.pdf';
const String _everyoneSid = r'*S-1-1-0';

final String _sep = Platform.pathSeparator;

String _join(String a, String b) => '$a$_sep$b';

String _baseName(String path) => path.split(RegExp(r'[\\/]')).last;

Future<void> _denyWrite(String dir) async {
  final ProcessResult r = await Process.run('icacls', <String>[
    dir,
    '/deny',
    '$_everyoneSid:(W,D)',
  ]);
  if (r.exitCode != 0) {
    throw StateError('icacls /deny 失败: ${r.stdout}');
  }
}

Future<void> _restoreWrite(String dir) async {
  await Process.run('icacls', <String>[dir, '/remove:d', _everyoneSid]);
}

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
    // 忽略。
  }
}

Directory _tempDir(String prefix) {
  final Directory d = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() => _forceDelete(d));
  return d;
}

/// 目录里的文件名（排序后，便于整份比对）。
List<String> _names(Directory dir) {
  if (!dir.existsSync()) {
    return <String>[];
  }
  return dir
      .listSync()
      .map((FileSystemEntity e) => _baseName(e.path))
      .where((String n) => n.isNotEmpty)
      .toList()
    ..sort();
}

/// 系统临时目录里还有没有这次运行的中间目录（tag = 输出文件名去扩展名）。
List<String> _liveScratchDirs(String tag) {
  final Directory root =
      Directory(_join(Directory.systemTemp.path, RunScratch.rootName));
  if (!root.existsSync()) {
    return <String>[];
  }
  return root
      .listSync()
      .map((FileSystemEntity e) => _baseName(e.path))
      .where((String n) => n.contains(tag))
      .toList();
}

/// 独立算 sha256（Python 标准库）：**不信任 Dart 侧的判断**。
String _sha256(String path) {
  final ProcessResult r = Process.runSync('python', <String>[
    '-c',
    'import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())',
    path,
  ]);
  if (r.exitCode != 0) {
    throw StateError('python sha256 失败 exit=${r.exitCode}');
  }
  return (r.stdout as String).trim();
}

/// 文件是否只读：以**写**方式打开会被系统拒绝 —— 这个判据和 locale 无关，
/// 也不依赖 attrib 的列排版。
bool _isReadOnly(String path) {
  try {
    final RandomAccessFile raf = File(path).openSync(mode: FileMode.append);
    raf.closeSync();
    return false;
  } on FileSystemException {
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    '预检（b）：输出目录不可写 -> 快通道在 OCR 之前就失败，中文 + 建议 + 原始 errno',
    () async {
      final Directory root = _tempDir('toc_io_denied_quick');
      final Directory denied = Directory(_join(root.path, 'ro'))..createSync();
      final String out = _join(denied.path, 'book_bookmarked.pdf');
      await _denyWrite(denied.path);
      addTearDown(() => _restoreWrite(denied.path));

      final List<String> progress = <String>[];
      final Stopwatch wall = Stopwatch()..start();
      Object? caught;
      try {
        await runQuickBookmarkPipeline(
          inputPath: _sample30,
          outputPath: out,
          // 产品里已经没有自动找目录页：目录页必须由用户点名，否则快通道直接拒跑。
          options: const QuickBookmarkOptions(tocPageOverride: <int>[11, 12]),
          onProgress: progress.add,
        );
        fail('不可写目录不该跑通');
      } on Object catch (e) {
        caught = e;
      }
      wall.stop();

      expect(caught, isA<QuickPipelineException>());
      final QuickPipelineException e = caught as QuickPipelineException;
      expect(e.stage, '预检', reason: '失败必须归到「预检」，不是「书签」');
      expect(e.errno, 5, reason: '原始 errno 仍能从 cause 拿到');
      expect(
        e.cause,
        isA<OutputPreflightException>(),
        reason: 'cause 链上留着预检的结论（可展开看）',
      );
      expect(
        (e.cause as OutputPreflightException).cause,
        isA<FileSystemException>(),
        reason: '再往里是那个原始异常',
      );
      expect(
        ((e.cause as OutputPreflightException).cause as FileSystemException)
            .osError!
            .errorCode,
        5,
      );
      expect(e.friendlyMessage, contains('目标文件夹无法写入'));
      expect(e.friendlyMessage, contains('更改…'));
      expect(e.friendlyMessage, contains(denied.path));

      // 关键断言：根本没走到 OCR（没有 OCR 进度行、也没花掉 OCR 的时间）。
      expect(
        // 只看以 'OCR ' 开头的进度行：临时目录可能叫 G:\\OCRPDF\\…，
        // 用 contains('OCR') 一旦 TMP 落在工程目录里就会假阳性。
        progress.where((String m) => m.startsWith('OCR ')),
        isEmpty,
        reason: '跑到 OCR 就说明预检太晚了',
      );
      expect(progress.first, contains('预检'));
      expect(
        wall.elapsedMilliseconds,
        lessThan(5000),
        reason: '用户不能等 OCR 跑完才被告知保存不了',
      );
      // 不可写目录里不该留探测文件，也不该有半成品。
      expect(_names(denied), isEmpty);
    },
    skip: File(_sample30).existsSync() ? false : '缺少样本 $_sample30',
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    '预检（b）：完整流水线（全书 OCR 那条）同样在 OCR 之前失败',
    () async {
      final Directory root = _tempDir('toc_io_denied_full');
      final Directory denied = Directory(_join(root.path, 'ro'))..createSync();
      final String out = _join(denied.path, 'book_full.pdf');
      await _denyWrite(denied.path);
      addTearDown(() => _restoreWrite(denied.path));

      final List<String> progress = <String>[];
      final Stopwatch wall = Stopwatch()..start();
      Object? caught;
      try {
        await runFullPipeline(
          inputPath: _sample30,
          outputPath: out,
          options: const FullPipelineOptions(dpi: 150),
          onProgress: progress.add,
        );
        fail('不可写目录不该跑通');
      } on Object catch (e) {
        caught = e;
      }
      wall.stop();

      expect(caught, isA<FullPipelineException>());
      final FullPipelineException e = caught as FullPipelineException;
      expect(e.stage, '预检');
      expect(e.errno, 5);
      expect(
        (e.cause as OutputPreflightException).friendlyMessage,
        contains('目标文件夹无法写入'),
        reason: 'cause 里是预检那句中文结论',
      );
      expect(e.friendlyMessage, contains('目标文件夹无法写入'));
      expect(e.friendlyMessage, contains('更改…'));
      expect(
        // 只看以 'OCR ' 开头的进度行：临时目录可能叫 G:\\OCRPDF\\…，
        // 用 contains('OCR') 一旦 TMP 落在工程目录里就会假阳性。
        progress.where((String m) => m.startsWith('OCR ')),
        isEmpty,
        reason: '34 分钟的 OCR 一分钟都不该跑',
      );
      expect(wall.elapsedMilliseconds, lessThan(5000));
      expect(File(out).existsSync(), isFalse);
      expect(_names(denied), isEmpty);
    },
    skip: File(_sample30).existsSync() ? false : '缺少样本 $_sample30',
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    '产物位置（d）+ 源文件安全（f）：书目录里只有最终 PDF，源文件一个字节都没变',
    () async {
      final Directory root = _tempDir('toc_io_clean');
      final Directory srcDir = Directory(_join(root.path, 'src'))..createSync();
      final Directory outDir = Directory(_join(root.path, 'out'))..createSync();
      final File src = File(_join(srcDir.path, 'book.pdf'));
      File(_withText465).copySync(src.path);
      // 只读属性：钉住「流水线全程不写输入文件」——真写进去会直接失败。
      Process.runSync('attrib', <String>['+R', src.path]);
      final String shaBefore = _sha256(src.path);
      expect(_isReadOnly(src.path), isTrue, reason: '前置条件：源文件是只读的');

      final String out = _join(outDir.path, 'book_bookmarked.pdf');
      final List<String> progress = <String>[];
      // 运行中每一步都拍一张输出目录 —— 中间文件一次都不许出现在这儿。
      final List<List<String>> snapshots = <List<String>>[];
      final QuickBookmarkResult result = await runQuickBookmarkPipeline(
        inputPath: src.path,
        outputPath: out,
        options: const QuickBookmarkOptions(
          tocPageOverride: <int>[11, 12],
          pageOffsetDelta: 7,
        ),
        onProgress: (String m) {
          progress.add(m);
          if (snapshots.length < 400) {
            snapshots.add(_names(outDir));
          }
        },
      );

      expect(result.bookmarksWritten, greaterThan(0), reason: '快通道要真的写出书签');
      expect(progress.any((String m) => m.contains('预检')), isTrue);

      // d) 输出目录里只有最终 PDF（没有 .tmp.inject.pdf / .tmp / .publishing）
      expect(
        _names(outDir),
        <String>['book_bookmarked.pdf'],
        reason: '书目录不该出现任何中间文件',
      );
      final RegExp tempish =
          RegExp(r'\.tmp|\.publishing|\.inject|\.spans|\.partial|~$');
      for (final List<String> snap in snapshots) {
        for (final String name in snap) {
          expect(
            name,
            isNot(matches(tempish)),
            reason: '运行过程中也不该把中间文件放进书目录：$name',
          );
        }
      }

      // d) 系统临时目录下这次运行的中间目录已经删掉
      expect(
        _liveScratchDirs('book_bookmarked'),
        isEmpty,
        reason: '成功后中间目录必须清掉（不然每次都在系统盘留几十 MB）',
      );

      // f) 源文件：字节 + 只读属性都不变
      expect(_sha256(src.path), shaBefore, reason: '源文件不得被改动');
      expect(_isReadOnly(src.path), isTrue, reason: '只读属性必须原样保留');
      expect(src.lengthSync(), greaterThan(0));

      // e) 断点日志的位置：就算以后有（只有真 OCR 才会写），也贴在输出旁边
      expect(
        _baseName(SpansJournal.pathFor(out)),
        '${_baseName(out)}.toc-resume.jsonl',
        reason: '断点日志留在输出旁边、名字说明它是断点',
      );
      expect(
        _names(outDir),
        isNot(contains(_baseName(SpansJournal.pathFor(out)))),
        reason: '这次是文字层快路径，没有 OCR，因此不该有断点日志',
      );
      Process.runSync('attrib', <String>['-R', src.path]);
    },
    skip: File(_withText465).existsSync() ? false : '缺少样本 $_withText465',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
