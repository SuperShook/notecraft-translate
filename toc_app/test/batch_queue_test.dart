// 批量队列的语义：顺序、两本之间生效的取消、状态归类、总表汇总。
//
// 全部用假 runner：真 OCR 不能在 flutter test 里跑（插件没有平台实现），
// 而这里要证明的恰好是"队列本身"对不对。
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/batch_queue.dart';

void main() {
  group('队列顺序', () {
    test('严格按传入顺序串行跑，每本都拿到同一个 mode', () async {
      final List<String> calls = <String>[];
      final List<BatchMode> modes = <BatchMode>[];
      final List<BatchProgress> progress = <BatchProgress>[];

      final BatchQueueResult result = await runBatchQueue(
        inputs: <String>['a.pdf', 'b.pdf', 'c.pdf'],
        mode: BatchMode.ocrOnly,
        runner: (String path, BatchMode mode) async {
          calls.add(path);
          modes.add(mode);
          return BatchItemResult(
            inputPath: path,
            status: BatchStatus.success,
            bookmarkCount: 3,
            outputPath: '$path.out.pdf',
          );
        },
        onProgress: progress.add,
      );

      expect(calls, <String>['a.pdf', 'b.pdf', 'c.pdf']);
      expect(modes.every((BatchMode m) => m == BatchMode.ocrOnly), isTrue);
      expect(result.total, 3);
      expect(result.succeeded, 3);
      expect(result.cancelled, isFalse);
      // 进度是一行一句话，且带"第 x/y 本"
      expect(progress.length, 3);
      expect(progress.first.line.startsWith('第 1/3 本：a.pdf'), isTrue);
      expect(progress.last.line.startsWith('第 3/3 本：c.pdf'), isTrue);
    });

    test('一本失败不影响后面的书', () async {
      final List<String> calls = <String>[];
      final BatchQueueResult result = await runBatchQueue(
        inputs: <String>['bad.pdf', 'ok.pdf'],
        mode: BatchMode.ocrOnly,
        runner: (String path, BatchMode mode) async {
          calls.add(path);
          if (path == 'bad.pdf') {
            throw const FormatException('boom');
          }
          return BatchItemResult(
            inputPath: path,
            status: BatchStatus.success,
            bookmarkCount: 1,
          );
        },
      );
      expect(calls, <String>['bad.pdf', 'ok.pdf']);
      expect(result.items.first.status, BatchStatus.failed);
      expect(result.items.first.note.contains('boom'), isTrue);
      expect(result.items.last.status, BatchStatus.success);
    });
  });

  group('取消语义（两本之间）', () {
    test('当前这本跑完才停，后面的记"取消"，已完成的结果保留', () async {
      final List<String> calls = <String>[];
      var stop = false;

      final BatchQueueResult result = await runBatchQueue(
        inputs: <String>['1.pdf', '2.pdf', '3.pdf', '4.pdf'],
        mode: BatchMode.ocrOnly,
        runner: (String path, BatchMode mode) async {
          calls.add(path);
          if (path == '2.pdf') {
            // 用户在第二本"跑的过程中"点了取消：不该打断这一本
            stop = true;
          }
          return BatchItemResult(
            inputPath: path,
            status: BatchStatus.success,
            textLayer: BatchTextLayer.written,
          );
        },
        shouldCancel: () => stop,
      );

      expect(calls, <String>['1.pdf', '2.pdf']);
      expect(result.cancelled, isTrue);
      expect(result.items.map((BatchItemResult i) => i.status).toList(), <BatchStatus>[
        BatchStatus.success,
        BatchStatus.success,
        BatchStatus.cancelled,
        BatchStatus.cancelled,
      ]);
      expect(result.items[2].note, '已取消（未开始）');
      expect(result.succeeded, 2);
    });

    test('一开始就取消：一本都不跑', () async {
      final List<String> calls = <String>[];
      final BatchQueueResult result = await runBatchQueue(
        inputs: <String>['a.pdf', 'b.pdf'],
        mode: BatchMode.ocrOnly,
        runner: (String path, BatchMode mode) async {
          calls.add(path);
          return BatchItemResult(inputPath: path, status: BatchStatus.success);
        },
        shouldCancel: () => true,
      );
      expect(calls, isEmpty);
      expect(result.cancelled, isTrue);
      expect(result.count(BatchStatus.cancelled), 2);
    });
  });

  group('状态归类', () {
    test('没有目录页 / 页码没算出 / 其它失败', () {
      expect(
        classifyBatchFailure('TocPrescanEmpty: 这本书没有目录页'),
        BatchStatus.noTocPage,
      );
      expect(classifyBatchFailure('需要手动指定目录页'), BatchStatus.noTocPage);
      expect(
        classifyBatchFailure('页码没算出（只有标题）'),
        BatchStatus.noPageNumbers,
      );
      expect(classifyBatchFailure('文件不存在'), BatchStatus.failed);
    });

    test('批量只剩仅 OCR：零书签就是成功（它本来不写书签）', () {
      expect(
        classifyBatchSuccess(mode: BatchMode.ocrOnly, bookmarkCount: 0),
        BatchStatus.success,
      );
      expect(
        classifyBatchSuccess(mode: BatchMode.ocrOnly, bookmarkCount: 2),
        BatchStatus.success,
      );
    });

    test('模式与环境变量的对应：只认仅 OCR，老的 both/bookmarks 一律不认', () {
      expect(batchModeFromWire('ocr'), BatchMode.ocrOnly);
      expect(batchModeFromWire('textlayer'), BatchMode.ocrOnly);
      // 老取值不静默跑成别的活：返回 null，调用方按「被忽略」处理并写日志。
      expect(batchModeFromWire('both'), isNull);
      expect(batchModeFromWire('bookmarks'), isNull);
      expect(batchModeFromWire(''), isNull);
      expect(batchModeFromWire('nonsense'), isNull);
      expect(BatchMode.ocrOnly.wire, 'ocr');
    });
  });

  group('总表', () {
    test('每行有文件名/状态/书签数/文字层/耗时/备注，并且给出要手动补的清单', () async {
      final BatchQueueResult result = await runBatchQueue(
        inputs: <String>[r'C:\books\scan30.pdf', r'C:\books\ok.pdf'],
        mode: BatchMode.ocrOnly,
        runner: (String path, BatchMode mode) async {
          if (path.endsWith('scan30.pdf')) {
            throw const FormatException('TocPrescanEmpty: 没有目录页');
          }
          return BatchItemResult(
            inputPath: path,
            status: BatchStatus.success,
            bookmarkCount: 28,
            textLayer: BatchTextLayer.written,
            elapsedMs: 252000,
            note: '目录页 57/58',
          );
        },
        shouldCancel: () => false,
      );

      final String report = result.reportText();
      expect(report.contains('序号'), isTrue);
      expect(report.contains('文件名'), isTrue);
      expect(report.contains('状态'), isTrue);
      expect(report.contains('书签'), isTrue);
      expect(report.contains('文字层'), isTrue);
      expect(report.contains('备注'), isTrue);
      expect(report.contains('scan30.pdf'), isTrue);
      expect(report.contains('没有目录页（需手动指定）'), isTrue);
      expect(report.contains('成功'), isTrue);
      expect(report.contains('写入'), isTrue);
      expect(report.contains('4 分 12 秒'), isTrue);
      expect(report.contains('需要手动指定目录页'), isTrue);
      expect(report.contains(r'C:\books\scan30.pdf'), isTrue);
    });

    test('取消的那批总表里写明"当前那本跑完才停"', () async {
      final BatchQueueResult result = await runBatchQueue(
        inputs: <String>['a.pdf'],
        mode: BatchMode.ocrOnly,
        runner: (String path, BatchMode mode) async =>
            BatchItemResult(inputPath: path, status: BatchStatus.success),
        shouldCancel: () => true,
      );
      expect(result.reportText().contains('中途取消'), isTrue);
      expect(result.reportText().contains('取消'), isTrue);
    });

    test('耗时格式', () {
      expect(formatDuration(0), '0.0 秒');
      expect(formatDuration(12300), '12.3 秒');
      expect(formatDuration(252000), '4 分 12 秒');
      expect(formatDuration(3725000), '1 小时 2 分 5 秒');
    });

    test('CJK 对齐：中文按两格算', () {
      expect(displayWidth('成功'), 4);
      expect(displayWidth('ok'), 2);
      expect(padRightDisplay('成功', 6), '成功  ');
      expect(displayWidth(padRightDisplay('成功', 6)), 6);
    });
  });
}
