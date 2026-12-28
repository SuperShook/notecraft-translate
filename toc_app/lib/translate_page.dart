// 翻译页：照 retain-pdf 的操作流程——
//   选 PDF -> 填接口 -> 选项（语言 / 页码）-> 五步进度（可取消）-> 完成打开译文。
//
// 只做界面与流程；真正的流水线在 translate_job.dart（再下接 flutter_ocr 的
// translatePdf）。写死注入点（job / fontLoader / pickFile）给 widget 测试用。
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'package:flutter_ocr/ocr/translate_block.dart';
import 'package:flutter_ocr/ocr/translate/translated_page_view.dart'
    show textPainterMeasurer;
import 'package:flutter_ocr/pdf/text_spans.dart' show pdfPageCount;

import 'translate_job.dart';
import 'translate_preview.dart';

class TranslatePage extends StatefulWidget {
  const TranslatePage({
    super.key,
    this.initialPdfPath,
    this.job = runTranslateJob,
    this.fontLoader = loadDefaultFontBytes,
    this.pickFile,
    this.initialEndpoint,
    this.initialApiKey,
    this.initialModel,
    this.modelsDir,
    this.previewLoader = loadTranslatePreview,
    this.liveBaseLoader,
  });

  final String? initialPdfPath;
  final TranslateJobFn job;

  /// 译文要真字形字体；返回 null 时界面提示找不到字体。
  final Uint8List? Function() fontLoader;
  final Future<String?> Function()? pickFile;
  final String? initialEndpoint;
  final String? initialApiKey;
  final String? initialModel;
  final String? modelsDir;

  /// 译文预览加载器（测例可注入）。
  final TranslatePreviewLoader previewLoader;

  /// 实时预览的页底图加载器（测例可注入）；null 时走 pdfium 120dpi 渲染。
  final TranslatePageBaseLoader? liveBaseLoader;

  @override
  State<TranslatePage> createState() => _TranslatePageState();
}

class _TranslatePageState extends State<TranslatePage> {
  late final TextEditingController _endpointCtrl;
  late final TextEditingController _keyCtrl;
  late final TextEditingController _modelCtrl;
  final TextEditingController _pagesCtrl = TextEditingController();

  late String _pdfPath = (widget.initialPdfPath ?? '').trim();
  String _sourceLang = 'en';
  String _targetLang = 'zh';

  bool _running = false;
  bool _cancelRequested = false;
  final List<StepStatus> _status =
      List<StepStatus>.filled(TranslateStep.values.length, StepStatus.idle);
  final List<String?> _notes =
      List<String?>.filled(TranslateStep.values.length, null);
  int _done = 0;
  int _total = 0;
  TranslateJobOutcome? _outcome;
  TranslatePreviewData? _preview;
  String? _previewPdf;
  List<TranslateBlock>? _previewBlocks;
  double _previewDpi = 200.0;
  int _previewPages = 1;
  TranslateLiveSource? _live;
  String _message = '';

  @override
  void initState() {
    super.initState();
    final env = Platform.environment;
    _endpointCtrl = TextEditingController(
      text: widget.initialEndpoint ?? env['DSH_TRANSLATE_ENDPOINT'] ?? '',
    );
    _keyCtrl = TextEditingController(
      text: widget.initialApiKey ?? env['DSH_TRANSLATE_KEY'] ?? '',
    );
    _modelCtrl = TextEditingController(
      text: widget.initialModel ?? env['DSH_TRANSLATE_MODEL'] ?? '',
    );
  }

  @override
  void dispose() {
    _live?.dispose();
    _endpointCtrl.dispose();
    _keyCtrl.dispose();
    _modelCtrl.dispose();
    _pagesCtrl.dispose();
    super.dispose();
  }

  void _resetSteps() {
    for (var i = 0; i < _status.length; i++) {
      _status[i] = StepStatus.idle;
      _notes[i] = null;
    }
    _done = 0;
    _total = 0;
  }

  Future<void> _pickPdf() async {
    String? path;
    final picker = widget.pickFile;
    if (picker != null) {
      path = await picker();
    } else {
      final XFile? file = await openFile(
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(label: 'PDF', extensions: <String>['pdf']),
        ],
      );
      path = file?.path;
    }
    if (!mounted) return;
    if (path == null || path.trim().isEmpty) return;
    setState(() {
      _pdfPath = path!.trim();
      _outcome = null;
      // 预览图片由 TranslatePreview 自己 dispose（卸载时）；这里只丢引用。
      _preview = null;
      _message = '';
      _resetSteps();
    });
  }

  Future<void> _start() async {
    if (_running) return;
    final pdf = _pdfPath.trim();
    if (pdf.isEmpty) {
      setState(() => _message = '先选一份 PDF。');
      return;
    }
    final endpoint = _endpointCtrl.text.trim();
    final apiKey = _keyCtrl.text.trim();
    final model = _modelCtrl.text.trim();
    if (endpoint.isEmpty || apiKey.isEmpty || model.isEmpty) {
      setState(() => _message = '填好翻译接口（地址 / API Key / 模型）。');
      return;
    }
    try {
      parsePageSpec(_pagesCtrl.text);
    } on FormatException catch (e) {
      setState(() => _message = e.message);
      return;
    }
    final font = widget.fontLoader();
    if (font == null) {
      setState(() => _message = '找不到中文字体（simhei.ttf / msyh.ttc）。');
      return;
    }
    final outPath = defaultTranslateOutputPath(pdf, _targetLang);
    final req = TranslateJobRequest(
      pdfPath: pdf,
      outPath: outPath,
      endpoint: endpoint,
      apiKey: apiKey,
      model: model,
      fontBytes: font,
      sourceLang: _sourceLang,
      targetLang: _targetLang,
      pageSpec: _pagesCtrl.text.trim(),
      modelsDir: widget.modelsDir,
    );
    setState(() {
      _running = true;
      _cancelRequested = false;
      _outcome = null;
      _preview = null;
      final oldLive = _live;
      _live = null;
      if (oldLive != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => oldLive.dispose());
      }
      _message = '';
      _resetSteps();
    });
    final outcome = await widget.job(
      req,
      onStep: (TranslateStep step, StepStatus st, [String? note]) {
        if (!mounted) return;
        setState(() {
          _status[step.index] = st;
          if (note != null && note.isNotEmpty) _notes[step.index] = note;
        });
      },
      onCollected: (List<TranslateBlock> blocks, Set<int> scanPages) {
        if (!mounted) return;
        var pages = 1;
        try {
          pages = pdfPageCount(pdf);
        } catch (_) {
          // 假路径（测试）或读页数失败时至少显示第 1 页。
        }
        final oldLive = _live;
        final src = TranslateLiveSource(
          blocks: blocks,
          pageCount: pages,
          loadBase: widget.liveBaseLoader ??
              (int page) => loadTranslatePageBase(pdf, page, blocks, req.dpi),
          measureWidth: textPainterMeasurer(),
        );
        setState(() {
          _live = src;
        });
        if (oldLive != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => oldLive.dispose());
        }
      },
      onProgress: (item, done, total) {
        _live?.onItem(item, done, total);
        if (!mounted) return;
        setState(() {
          _done = done;
          _total = total;
        });
      },
      shouldCancel: () => _cancelRequested,
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _outcome = outcome;
      if (outcome.cancelled) {
        for (final s in TranslateStep.values) {
          final st = _status[s.index];
          if (st == StepStatus.idle || st == StepStatus.running) {
            _status[s.index] = StepStatus.skipped;
          }
        }
        _message = '已取消（未导出）。';
      } else if (!outcome.ok) {
        _message = '失败：' + (outcome.error ?? '未知错误');
      } else {
        _status[TranslateStep.done.index] = StepStatus.done;
        final failed = outcome.failed > 0
            ? '，失败 ' + outcome.failed.toString() + ' 块'
            : '';
        _message = '完成：' +
            outcome.blocks.toString() +
            ' 块 / 成功 ' +
            outcome.translated.toString() +
            ' 块' +
            failed +
            (outcome.qaNote == null ? '' : '；' + outcome.qaNote!);
      }
    });
    // 完成后准备译文预览（原文 / 译文 / 对照）；预览失败不影响完成。
    final doneBlocks = outcome.doneBlocks;
    if (outcome.ok && doneBlocks != null && doneBlocks.isNotEmpty && mounted) {
      try {
        final pageIndex = doneBlocks.first.page;
        final data = await widget.previewLoader(pdf, pageIndex, doneBlocks, outcome.dpi);
        if (!mounted) {
          data.baseImage.dispose();
          return;
        }
        setState(() {
          _preview = data;
          _previewPdf = pdf;
          _previewBlocks = doneBlocks;
          _previewDpi = outcome.dpi;
          _previewPages = outcome.pages;
        });
      } catch (_) {
        // 留空：预览卡不出现
      }
    }
  }

  void _cancel() {
    setState(() {
      _cancelRequested = true;
      _message = '正在取消（当前这一步跑完就停）…';
    });
  }

  Future<void> _openPath(String path) async {
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', <String>['/c', 'start', '', path]);
      } else if (Platform.isMacOS) {
        await Process.start('open', <String>[path]);
      } else {
        await Process.start('xdg-open', <String>[path]);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '打不开：' + e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final outcome = _outcome;
    final showOpen = outcome != null && outcome.ok && outcome.outPath.isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('翻译 PDF')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          _card(theme, '1 · 文件', <Widget>[
            Row(
              children: <Widget>[
                OutlinedButton.icon(
                  key: const Key('translate_pick'),
                  onPressed: _running ? null : _pickPdf,
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: const Text('选择 PDF'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _pdfPath.isEmpty ? '尚未选择文件' : _pdfPath,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ]),
          _card(theme, '2 · 翻译接口（与阅读器共用配置）', <Widget>[
            TextField(
              key: const Key('translate_endpoint'),
              controller: _endpointCtrl,
              enabled: !_running,
              decoration: const InputDecoration(
                labelText: '接口地址（OpenAI 兼容 chat/completions）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('translate_key'),
              controller: _keyCtrl,
              enabled: !_running,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'API Key',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('translate_model'),
              controller: _modelCtrl,
              enabled: !_running,
              decoration: const InputDecoration(
                labelText: '模型',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ]),
          _card(theme, '3 · 选项', <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: ValueKey<String>('src-' + _sourceLang),
                    initialValue: _sourceLang,
                    decoration: const InputDecoration(
                      labelText: '源语言',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem<String>(value: 'en', child: Text('英文')),
                      DropdownMenuItem<String>(value: 'zh', child: Text('中文')),
                    ],
                    onChanged: _running
                        ? null
                        : (String? v) {
                            if (v != null) setState(() => _sourceLang = v);
                          },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: ValueKey<String>('dst-' + _targetLang),
                    initialValue: _targetLang,
                    decoration: const InputDecoration(
                      labelText: '目标语言',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem<String>(value: 'zh', child: Text('中文')),
                      DropdownMenuItem<String>(value: 'en', child: Text('英文')),
                    ],
                    onChanged: _running
                        ? null
                        : (String? v) {
                            if (v != null) setState(() => _targetLang = v);
                          },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('translate_pages'),
              controller: _pagesCtrl,
              enabled: !_running,
              decoration: const InputDecoration(
                labelText: '页码范围（留空 = 全部；例 1-5,8）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ]),
          _card(theme, '4 · 进度（五步）', <Widget>[
            for (final step in TranslateStep.values)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: _statusIcon(_status[step.index]),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(step.label),
                          if (_notes[step.index] != null)
                            Text(
                              _notes[step.index]!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    Text(
                      _statusLabel(_status[step.index]),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            if (_running && _total > 0) ...<Widget>[
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: _total == 0 ? null : (_done / _total).clamp(0.0, 1.0),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                if (!_running)
                  FilledButton.icon(
                    key: const Key('translate_start'),
                    onPressed: _start,
                    icon: const Icon(Icons.translate, size: 18),
                    label: const Text('开始翻译'),
                  )
                else
                  OutlinedButton.icon(
                    key: const Key('translate_cancel'),
                    onPressed: _cancelRequested ? null : _cancel,
                    icon: const Icon(Icons.stop, size: 18),
                    label: Text(_cancelRequested ? '正在取消…' : '取消'),
                  ),
                const SizedBox(width: 12),
                if (showOpen)
                  OutlinedButton.icon(
                    key: const Key('translate_open'),
                    onPressed: () => _openPath(outcome.outPath),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('打开译文 PDF'),
                  ),
              ],
            ),
            if (_message.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(_message),
            ],
            if (showOpen)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '输出：' + outcome.outPath,
                  style: theme.textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ]),
          if (_running && _live != null)
            _card(theme, '实时译文（逐块刷新）', <Widget>[
              TranslateLivePreview(
                source: _live!,
                initialMode: TranslatePreviewMode.compare,
              ),
            ]),
          if (_preview != null)
            _card(theme, '5 · 译文预览（原文 / 译文 / 对照）', <Widget>[
              TranslatePreview(
                initialData: _preview!,
                pageCount: _previewPages,
                loadPage: (int page) => widget.previewLoader(
                  _previewPdf!,
                  page,
                  _previewBlocks!,
                  _previewDpi,
                ),
              ),
            ]),
        ],
      ),
    );
  }

  Widget _statusIcon(StepStatus st) {
    switch (st) {
      case StepStatus.idle:
        return const Icon(Icons.radio_button_unchecked, size: 18);
      case StepStatus.running:
        return const CircularProgressIndicator(strokeWidth: 2);
      case StepStatus.done:
        return const Icon(Icons.check_circle, size: 18, color: Color(0xFF2E7D32));
      case StepStatus.failed:
        return Icon(Icons.error, size: 18, color: Theme.of(context).colorScheme.error);
      case StepStatus.skipped:
        return const Icon(Icons.remove_circle_outline, size: 18);
    }
  }

  String _statusLabel(StepStatus st) {
    switch (st) {
      case StepStatus.idle:
        return '等待';
      case StepStatus.running:
        return '处理中';
      case StepStatus.done:
        return '已完成';
      case StepStatus.failed:
        return '失败';
      case StepStatus.skipped:
        return '已跳过';
    }
  }

  Widget _card(ThemeData theme, String title, List<Widget> children) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              title,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}
