// 手动录入目录对话框：粘贴 -> 规则式解析（父子 / 印刷页）-> 填 ± 差值 -> 选 A/B。
//
// 与「选目录页 -> OCR」并列的独立一条路。这里只做展示与编辑，写盘由主页面
// 调 flutter_ocr 的 writeManualToc；做成可注入是为了 widget test 不碰 pdfium。

import 'package:flutter/material.dart';
import 'package:flutter_ocr/toc/manual_toc.dart';
import 'package:flutter_ocr/toc/toc_page_map.dart';

import 'toc_page_picker.dart';

/// 对话框交给主页面的决定。
class ManualTocRequest {
  final List<ManualTocLine> lines;
  final ManualTocMode mode;
  final List<int> tocPages;
  final bool thenFullOcr;
  final String deltaText;

  const ManualTocRequest({
    required this.lines,
    required this.mode,
    required this.tocPages,
    required this.thenFullOcr,
    required this.deltaText,
  });
}

/// 一次写入所需的全部参数。做成单个对象，注入函数签名才不会有默认值/可空性
/// 的函数子类型歧义；widget test 注入假实现时也不必构造 BookmarkWriteResult 之外的东西。
class ManualTocJob {
  final String inputPath;
  final String outputPath;
  final List<ManualTocLine> lines;
  final ManualTocMode mode;
  final List<int> tocPages;
  final double dpi;
  final String? modelsDir;
  final void Function(String message)? onProgress;
  final bool Function()? shouldCancel;
  final int? ortIntraThreads;

  const ManualTocJob({
    required this.inputPath,
    required this.outputPath,
    required this.lines,
    required this.mode,
    required this.tocPages,
    required this.dpi,
    this.modelsDir,
    this.onProgress,
    this.shouldCancel,
    this.ortIntraThreads,
  });
}

/// 主页面只关心写入了多少书签 / 内链和警告，不关心完整写层结果。
class ManualTocRunSummary {
  final int bookmarksWritten;
  final int linksWritten;
  final List<String> warnings;

  const ManualTocRunSummary({
    required this.bookmarksWritten,
    required this.linksWritten,
    this.warnings = const <String>[],
  });
}

/// 产品默认实现：把 job 摊成 writeManualToc 的具名参数，压成界面要的摘要。
Future<ManualTocRunSummary> defaultManualTocFn(ManualTocJob job) async {
  final ManualTocWriteResult result = await writeManualToc(
    inputPath: job.inputPath,
    outputPath: job.outputPath,
    lines: job.lines,
    mode: job.mode,
    tocPages: job.tocPages,
    dpi: job.dpi,
    modelsDir: job.modelsDir,
    onProgress: job.onProgress,
    shouldCancel: job.shouldCancel,
    ortIntraThreads: job.ortIntraThreads,
  );
  return ManualTocRunSummary(
    bookmarksWritten: result.write.bookmarksWritten,
    linksWritten: result.write.linksWritten,
    warnings: <String>[...result.write.warnings, ...result.warnings],
  );
}

Future<ManualTocRequest?> showManualTocDialog(
  BuildContext context, {
  required int pageCount,
  String initialDeltaText = '',
  List<int> initialTocPages = const <int>[],
  String initialText = '',
}) =>
    showDialog<ManualTocRequest>(
      context: context,
      builder: (BuildContext ctx) => ManualTocDialog(
        pageCount: pageCount,
        initialDeltaText: initialDeltaText,
        initialTocPages: initialTocPages,
        initialText: initialText,
      ),
    );

class ManualTocDialog extends StatefulWidget {
  const ManualTocDialog({
    super.key,
    required this.pageCount,
    this.initialDeltaText = '',
    this.initialTocPages = const <int>[],
    this.initialText = '',
  });

  final int pageCount;
  final String initialDeltaText;
  final List<int> initialTocPages;
  final String initialText;

  @override
  State<ManualTocDialog> createState() => _ManualTocDialogState();
}

class _ManualTocDialogState extends State<ManualTocDialog> {
  late final TextEditingController _paste;
  late final TextEditingController _delta;
  late final TextEditingController _pages;
  List<ManualTocLine> _lines = <ManualTocLine>[];
  bool _thenFullOcr = false;
  String _hint = '';

  /// 逐行手改过的目标 PDF 页；差值重算后要盖回去，不能被纯加法抹掉。
  final Map<int, int?> _pdfOverrides = <int, int?>{};

  /// 重新粘贴文字时换一批 key，逼 TextFormField 丢掉上一批行的编辑状态。
  int _version = 0;

  /// 差值 / 印刷页变化时只换 PDF 页那批 key，避免别的可编辑格丢焦点。
  int _pdfVersion = 0;

  @override
  void initState() {
    super.initState();
    _paste = TextEditingController(text: widget.initialText);
    _delta = TextEditingController(text: widget.initialDeltaText);
    _pages = TextEditingController(text: formatPageSpec(widget.initialTocPages));
    if (widget.initialText.trim().isNotEmpty) {
      _parse();
    }
  }

  @override
  void dispose() {
    _paste.dispose();
    _delta.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _applyPdfOverrides() {
    _pdfOverrides.forEach((int i, int? v) {
      if (i >= 0 && i < _lines.length) {
        _lines[i].pdfPage = v;
      }
    });
  }

  void _compute() {
    applyManualTocPages(
      _lines,
      deltas: parsePageOffsetDeltas(_delta.text),
      pageCount: widget.pageCount,
    );
    _applyPdfOverrides();
  }

  void _parse() {
    _pdfOverrides.clear();
    _lines = parseManualTocText(_paste.text);
    _version++;
    _pdfVersion++;
    _compute();
  }

  void _onPasteChanged(String _) => setState(_parse);

  void _onDeltaChanged(String _) => setState(() {
    _pdfVersion++;
    _compute();
  });

  void _onPrintPageChanged(int i, String v) {
    _lines[i].printPage = int.tryParse(v.trim());
    setState(() {
      _pdfVersion++;
      _compute();
    });
  }

  void _onLevelChanged(int i, String v) {
    _lines[i].level = int.tryParse(v.trim()) ?? 1;
  }

  void _onPdfPageChanged(int i, String v) {
    _pdfOverrides[i] = int.tryParse(v.trim());
    setState(_applyPdfOverrides);
  }

  void _finish(ManualTocMode mode) {
    if (_lines.isEmpty) {
      setState(() => _hint = '先在左边粘贴目录文字。');
      return;
    }
    final List<int> pages = parsePageSpec(_pages.text, pageCount: widget.pageCount);
    if (mode == ManualTocMode.ocrReinforce && pages.isEmpty) {
      setState(() => _hint = 'B 模式要填目录页（如 3-5）；只写书签请点 A。');
      return;
    }
    _compute();
    final List<ManualTocLine> copy = <ManualTocLine>[
      for (final ManualTocLine l in _lines)
        ManualTocLine(
          title: l.title,
          level: l.level,
          printPage: l.printPage,
          pdfPage: l.pdfPage,
        ),
    ];
    Navigator.of(context).pop(
      ManualTocRequest(
        lines: copy,
        mode: mode,
        tocPages: pages,
        thenFullOcr: _thenFullOcr,
        deltaText: _delta.text.trim(),
      ),
    );
  }

  Widget _cell({
    required int index,
    required String prefix,
    required String value,
    required int width,
    required void Function(String) onChanged,
    int? version,
  }) =>
      SizedBox(
        width: width.toDouble(),
        child: TextFormField(
          key: Key('$prefix${version ?? _version}_$index'),
          initialValue: value,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.number,
          style: const TextStyle(fontSize: 12),
          decoration: const InputDecoration(
            isDense: true,
            border: OutlineInputBorder(),
            contentPadding: EdgeInsets.symmetric(horizontal: 2, vertical: 6),
          ),
          onChanged: onChanged,
        ),
      );

  Widget _headerCell(String text, int width) => SizedBox(
    width: width.toDouble(),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
    ),
  );

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 900,
      height: 620,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Text(
              '手动录入目录',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              '把出版社 / 豆瓣上的目录文字粘进来：能认编号和缩进就建父子，认不出就平铺。'
              'PDF 页 = 印刷页 + 差值；差值可填负数（往前差），多段用逗号隔开。',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(
                    flex: 4,
                    child: TextField(
                      key: const Key('manual-toc-paste'),
                      controller: _paste,
                      onChanged: _onPasteChanged,
                      maxLines: null,
                      expands: true,
                      textAlignVertical: TextAlignVertical.top,
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        isDense: true,
                        border: OutlineInputBorder(),
                        hintText: '第1章 游戏制作概述 … 1\n1.1 什么是游戏 … 2\n第2章 策划 … 12',
                        contentPadding: EdgeInsets.all(8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 7,
                    child: Column(
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            _headerCell('层级', 48),
                            const Expanded(
                              child: Text(
                                '标题',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            _headerCell('印刷页', 60),
                            _headerCell('PDF 页', 60),
                          ],
                        ),
                        const Divider(height: 6),
                        Expanded(
                          child: _lines.isEmpty
                              ? const Center(
                                  child: Text(
                                    '左边粘贴后，这里逐行显示解析结果；层级和印刷页可以直接改。',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                )
                              : ListView.builder(
                                  itemCount: _lines.length,
                                  itemBuilder: (BuildContext ctx, int i) {
                                    final ManualTocLine l = _lines[i];
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Row(
                                        children: <Widget>[
                                          _cell(
                                            index: i,
                                            prefix: 'lv',
                                            value: l.level.toString(),
                                            width: 48,
                                            onChanged: (String v) =>
                                                _onLevelChanged(i, v),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              l.title,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(fontSize: 12),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          _cell(
                                            index: i,
                                            prefix: 'pp',
                                            value: l.printPage == null
                                                ? ''
                                                : l.printPage.toString(),
                                            width: 60,
                                            onChanged: (String v) =>
                                                _onPrintPageChanged(i, v),
                                          ),
                                          const SizedBox(width: 6),
                                          _cell(
                                            index: i,
                                            prefix: 'pdf',
                                            value: l.pdfPage == null
                                                ? ''
                                                : l.pdfPage.toString(),
                                            width: 60,
                                            version: _pdfVersion,
                                            onChanged: (String v) =>
                                                _onPdfPageChanged(i, v),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                const Text('页码差值  ', style: TextStyle(fontSize: 12)),
                SizedBox(
                  width: 130,
                  child: TextField(
                    key: const Key('manual-toc-delta'),
                    controller: _delta,
                    onChanged: _onDeltaChanged,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                      hintText: '28 / 28,327 / -2',
                      contentPadding: EdgeInsets.all(6),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                const Text('目录页（仅 B）  ', style: TextStyle(fontSize: 12)),
                SizedBox(
                  width: 120,
                  child: TextField(
                    key: const Key('manual-toc-pages'),
                    controller: _pages,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                      hintText: '3-5',
                      contentPadding: EdgeInsets.all(6),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 20,
                  height: 20,
                  child: Checkbox(
                    key: const Key('manual-toc-then-ocr'),
                    value: _thenFullOcr,
                    onChanged: (bool? v) =>
                        setState(() => _thenFullOcr = v ?? false),
                  ),
                ),
                const Text('写完后补全书 OCR（保留书签）', style: TextStyle(fontSize: 12)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _hint.isEmpty
                        ? '层级 / 印刷页 / PDF 页都能逐行改；A 不 OCR、不加页内跳转；B 只 OCR 你点名的目录页，用人工条目修「点哪儿」+「字本身」。'
                        : _hint,
                    style: TextStyle(
                      fontSize: 11,
                      color: _hint.isEmpty
                          ? null
                          : Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
                OutlinedButton(
                  key: const Key('manual-toc-cancel'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  key: const Key('manual-toc-a'),
                  onPressed: () => _finish(ManualTocMode.bookmarksOnly),
                  child: const Text('A · 只写书签'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('manual-toc-b'),
                  onPressed: () => _finish(ManualTocMode.ocrReinforce),
                  child: const Text('B · OCR 目录页补强'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
