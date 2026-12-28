// 批量处理界面：多选 PDF → 只做「仅 OCR」→ 串行跑完 → 一张总表。
//
// 为什么没有「目录书签」档：写书签必须先由用户逐本点名目录页 + 填页码差值，
// 批量问不了这个问题，产品也不做任何自动猜测（自动找目录页已删除）。
//
// owner 的三条硬要求直接决定了这里的形状：
//   1. **不逐本弹框**：跑的过程中只有一行进度 + 一个取消按钮，没有任何需要点
//      的对话框；输出名一律唯一，绝不覆盖已有文件；
//   2. **两本之间取消**：按下取消后当前这本跑完才停，已完成的书保留；
//   3. **全部跑完才弹总表**：每行 = 文件名 / 状态 / 书签数 / 文字层 / 耗时 / 备注，
//      可滚动、可复制、可另存 .txt。
import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'batch_queue.dart';
import 'batch_runner.dart';
import 'main.dart' show kMonoFontFamily, kMonoFontFallback;

/// 非交互（自动化取证）用的环境变量名。
const String kBatchFilesEnv = 'TOC_APP_BATCH_FILES';
const String kBatchModeEnv = 'TOC_APP_BATCH_MODE';
const String kBatchReportEnv = 'TOC_APP_BATCH_REPORT';

class BatchPage extends StatefulWidget {
  const BatchPage({
    super.key,
    this.initialFiles = const <String>[],
    this.initialMode = BatchMode.ocrOnly,
    this.runner,
    this.autoStart = false,
  });

  final List<String> initialFiles;
  final BatchMode initialMode;

  /// 注入点：默认真的跑流水线（[runOneInBatch]），测试传假 runner。
  final BatchRunner? runner;
  final bool autoStart;

  @override
  State<BatchPage> createState() => _BatchPageState();
}

class _BatchPageState extends State<BatchPage> {
  late BatchMode _mode = widget.initialMode;
  late final List<String> _files = <String>[...widget.initialFiles];
  bool _running = false;
  bool _cancelRequested = false;
  BatchProgress? _progress;
  BatchQueueResult? _result;
  Timer? _ticker;
  int _startedAt = 0;
  final String _logPath = Platform.environment['TOC_APP_LOG'] ?? '';
  int _exitCode = 0;

  BatchRunner get _runner =>
      widget.runner ??
      (String path, BatchMode mode) => runOneInBatch(
        path,
        mode,
        modelsDir: _env('TOC_APP_MODELS'),
        fontPath: _env('TOC_APP_FONT'),
      );

  static String? _env(String name) {
    final String v = Platform.environment[name] ?? '';
    return v.isEmpty ? null : v;
  }

  void _note(String line) {
    if (_logPath.isEmpty) {
      return;
    }
    try {
      File(_logPath).writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    } on FileSystemException {
      // 日志写不进去不影响跑批。
    }
  }

  @override
  void initState() {
    super.initState();
    // 批量只做「仅 OCR」：环境变量里的其它档位一律忽略，并留一条日志。
    final BatchMode? envMode = batchModeFromWire(
      Platform.environment[kBatchModeEnv] ?? '',
    );
    _mode = BatchMode.ocrOnly;
    if (envMode != null && envMode != BatchMode.ocrOnly) {
      _note(
        'batch mode ignored: ${envMode.wire} -> ${BatchMode.ocrOnly.wire}'
        '（批量无法逐本指定目录页，不写目录书签）',
      );
    }
    final String envFiles = Platform.environment[kBatchFilesEnv] ?? '';
    for (final String part in envFiles.split(RegExp(r'[;\n]'))) {
      final String p = part.trim();
      if (p.isNotEmpty && !_files.contains(p)) {
        _files.add(p);
      }
    }
    if (widget.autoStart || (_files.isNotEmpty && _autoMode)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_start()));
    }
  }

  bool get _autoMode =>
      (Platform.environment['TOC_APP_AUTO'] ?? '').trim() == 'batch';

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    if (_running) {
      return;
    }
    try {
      final List<XFile> picked = await openFiles(
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(label: 'PDF', extensions: <String>['pdf']),
        ],
      );
      if (picked.isEmpty || !mounted) {
        return;
      }
      setState(() {
        for (final XFile file in picked) {
          if (!_files.contains(file.path)) {
            _files.add(file.path);
          }
        }
        _result = null;
      });
    } on Exception catch (e) {
      _note('batch pick failed: $e');
    }
  }

  Future<void> _start() async {
    if (_running || _files.isEmpty) {
      return;
    }
    final List<String> inputs = <String>[..._files];
    _note(
      'batch start: mode=${_mode.wire} files=${inputs.join(';')} '
      'nonInteractive=$_autoMode',
    );
    setState(() {
      _running = true;
      _cancelRequested = false;
      _result = null;
      _progress = BatchProgress(
        index: 1,
        total: inputs.length,
        inputPath: inputs.first,
        elapsedMs: 0,
      );
    });
    _startedAt = DateTime.now().millisecondsSinceEpoch;
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (Timer t) {
      if (!mounted || !_running) {
        return;
      }
      setState(() {
        final BatchProgress? p = _progress;
        if (p != null) {
          _progress = BatchProgress(
            index: p.index,
            total: p.total,
            inputPath: p.inputPath,
            elapsedMs: DateTime.now().millisecondsSinceEpoch - _startedAt,
          );
        }
      });
    });
    final BatchQueueResult result = await runBatchQueue(
      inputs: inputs,
      mode: _mode,
      runner: _runner,
      shouldCancel: () => _cancelRequested,
      onProgress: (BatchProgress p) {
        if (!mounted) {
          return;
        }
        setState(() => _progress = p);
        _note('batch progress: ${p.line}');
      },
    );
    _ticker?.cancel();
    _ticker = null;
    if (!mounted) {
      return;
    }
    setState(() {
      _running = false;
      _result = result;
      _progress = null;
    });
    _note('batch done: ${result.reportText().replaceAll('\n', ' | ')}');
    _exitCode = result.items.any(
      (BatchItemResult i) =>
          i.status == BatchStatus.failed ||
          i.status == BatchStatus.noPageNumbers,
    )
        ? 1
        : 0;
    if (result.cancelled) {
      _exitCode = 2;
    }
    _writeAutoReport(result);
    if (!_autoMode && mounted) {
      await showBatchReportDialog(context, result);
    }
    if (_autoMode) {
      _note('exit code: $_exitCode (0=全部成功 1=有失败 2=取消)');
      exit(_exitCode);
    }
  }

  /// 自动化取证：总表原文写到 TOC_APP_BATCH_REPORT 指向的文件。
  void _writeAutoReport(BatchQueueResult result) {
    final String path = Platform.environment[kBatchReportEnv] ?? '';
    if (path.isEmpty) {
      return;
    }
    try {
      File(path).writeAsStringSync(result.reportText(), flush: true);
    } on FileSystemException catch (e) {
      _note('batch report write failed: $e');
    }
  }

  void _cancel() {
    if (!_running || _cancelRequested) {
      return;
    }
    setState(() => _cancelRequested = true);
    _note('batch cancel requested: 当前这本跑完就停');
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  IconButton(
                    onPressed: _running
                        ? null
                        : () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back),
                    tooltip: '返回单本界面',
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '批量处理',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '一次选多本，后台串行跑完再给你一张总表',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  // 只有一档：批量不能逐本问目录页，所以不提供「加书签」。
                  SegmentedButton<BatchMode>(
                    segments: const <ButtonSegment<BatchMode>>[
                      ButtonSegment<BatchMode>(
                        value: BatchMode.ocrOnly,
                        label: Text('仅 OCR（写隐形文字层）'),
                      ),
                    ],
                    selected: const <BatchMode>{BatchMode.ocrOnly},
                    onSelectionChanged: null,
                  ),
                  OutlinedButton.icon(
                    onPressed: _running ? null : _pickFiles,
                    icon: const Icon(Icons.library_add_outlined, size: 18),
                    label: const Text('选择 PDF（可多选）'),
                  ),
                  if (!_running && _files.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() {
                        _files.clear();
                        _result = null;
                      }),
                      child: const Text('清空'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '批量只写隐形文字层（仅 OCR）：写目录书签要逐本指定目录页和页码差值，'
                '批量问不了，请回到单本界面一本一本做。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _files.isEmpty
                    ? '还没有选择文件。选完点「开始批量处理」。'
                    : '已选 ${_files.length} 本 · 模式：${_mode.label} · '
                          '批量内部一律用唯一输出名，绝不覆盖已有文件',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Divider(height: 20),
              Expanded(child: _body(theme)),
              const SizedBox(height: 8),
              _actions(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(ThemeData theme) {
    if (_running) {
      final BatchProgress? p = _progress;
      return Align(
        alignment: Alignment.topLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    p?.line ?? '准备中 …',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _cancelRequested
                  ? '正在取消：这一本跑完就停，已完成的书会保留。'
                  : '跑的过程中不会弹任何对话框；要停就点右下角「取消」。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }
    final BatchQueueResult? result = _result;
    if (result != null) {
      return BatchReportView(result: result);
    }
    return _fileList(theme);
  }

  Widget _fileList(ThemeData theme) {
    if (_files.isEmpty) {
      return const SizedBox.shrink();
    }
    return ListView.separated(
      itemCount: _files.length,
      separatorBuilder: (BuildContext context, int index) =>
          const Divider(height: 1),
      itemBuilder: (BuildContext context, int index) => ListTile(
        dense: true,
        leading: Text('${index + 1}'),
        title: Text(
          _files[index],
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall,
        ),
        trailing: IconButton(
          tooltip: '移除',
          onPressed: _running
              ? null
              : () => setState(() => _files.removeAt(index)),
          icon: const Icon(Icons.close, size: 16),
        ),
      ),
    );
  }

  Widget _actions(ThemeData theme) {
    if (_running) {
      return Row(
        children: <Widget>[
          const Spacer(),
          OutlinedButton.icon(
            onPressed: _cancelRequested ? null : _cancel,
            icon: const Icon(Icons.stop_circle_outlined, size: 18),
            label: const Text('取消'),
          ),
        ],
      );
    }
    return Row(
      children: <Widget>[
        if (_result != null) ...<Widget>[
          OutlinedButton.icon(
            onPressed: () => _copyReport(_result!),
            icon: const Icon(Icons.copy_all_outlined, size: 18),
            label: const Text('复制总表'),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: () => _saveReport(_result!),
            icon: const Icon(Icons.save_alt_outlined, size: 18),
            label: const Text('另存为 .txt'),
          ),
          const SizedBox(width: 8),
        ],
        const Spacer(),
        FilledButton.icon(
          onPressed: _files.isEmpty ? null : _start,
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: Text(_result == null ? '开始批量处理' : '再跑一次'),
        ),
      ],
    );
  }

  Future<void> _copyReport(BatchQueueResult result) async {
    await ClipboardBridge.copy(context, result.reportText());
  }

  Future<void> _saveReport(BatchQueueResult result) async {
    final FileSaveLocation? picked = await getSaveLocation(
      acceptedTypeGroups: const <XTypeGroup>[
        XTypeGroup(label: '文本', extensions: <String>['txt']),
      ],
      suggestedName: 'batch_report.txt',
    );
    if (picked == null) {
      return;
    }
    final String path = picked.path;
    if (path.isEmpty) {
      return;
    }
    try {
      final String target = path.toLowerCase().endsWith('.txt')
          ? path
          : '$path.txt';
      File(target).writeAsStringSync(result.reportText(), flush: true);
      _note('batch report saved: $target');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('总表已保存：$target')));
      }
    } on FileSystemException catch (e) {
      _note('batch report save failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败：${e.message}')));
      }
    }
  }
}

/// 总表：滚动 + 等宽文本（能选中复制），一眼能看出哪几本要手动补。
class BatchReportView extends StatelessWidget {
  const BatchReportView({super.key, required this.result});

  final BatchQueueResult result;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            _Chip('合计', '${result.total} 本'),
            _Chip('成功', '${result.succeeded}'),
            _Chip('没有目录页', '${result.count(BatchStatus.noTocPage)}'),
            _Chip('页码没算出', '${result.count(BatchStatus.noPageNumbers)}'),
            _Chip('失败', '${result.count(BatchStatus.failed)}'),
            _Chip('取消', '${result.count(BatchStatus.cancelled)}'),
            _Chip('耗时', formatDuration(result.elapsedMs)),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.35,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            padding: const EdgeInsets.all(10),
            child: Scrollbar(
              child: SingleChildScrollView(
                scrollDirection: Axis.vertical,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText(
                    result.reportText(),
                    style: const TextStyle(
                      fontFamily: kMonoFontFamily,
                      fontFamilyFallback: kMonoFontFallback,
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 5, 9, 5),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$label $value',
        style: theme.textTheme.bodySmall?.copyWith(fontSize: 12),
      ),
    );
  }
}

/// 跑完才弹的那一张总表。
Future<void> showBatchReportDialog(
  BuildContext context,
  BatchQueueResult result,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (BuildContext dialogContext) => AlertDialog(
      title: Row(
        children: <Widget>[
          const Icon(Icons.checklist_rtl, size: 20),
          const SizedBox(width: 8),
          const Text('批量处理总表'),
          const Spacer(),
          Text(
            formatDuration(result.elapsedMs),
            style: Theme.of(dialogContext).textTheme.bodySmall,
          ),
        ],
      ),
      content: SizedBox(
        width: 900,
        height: 460,
        child: BatchReportView(result: result),
      ),
      actions: <Widget>[
        TextButton.icon(
          onPressed: () => ClipboardBridge.copy(dialogContext, result.reportText()),
          icon: const Icon(Icons.copy_all_outlined, size: 18),
          label: const Text('复制'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}

/// 剪贴板：只在真界面里点得到；flutter test 里没有平台实现，所以把
/// 异常吞掉并如实回报，而不是让一次复制把整页弄崩。
class ClipboardBridge {
  static Future<bool> copy(BuildContext context, String text) async {
    var ok = true;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } on Object {
      ok = false;
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok ? '总表已复制到剪贴板' : '复制失败（无剪贴板），请用「另存为 .txt」'),
        ),
      );
    }
    return ok;
  }
}
