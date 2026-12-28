// 手动目录页选择器：产品里**唯一**指定目录页的入口。
//
// 为什么只能手动：自动找目录页已经被产品删除（owner 的决定：不做这个了）。
// 所以这里给一条一等人路：左边缩略图墙翻着看，右边放大确认，点选或直接输
// 页码，得到的 1 基页号喂给 TocAddOptions 的目录页覆盖项；页码差值也在这里填
// —— 那串数字是**唯一**的页码来源，没填就只写标题不跳页。
//
// 两条硬约定：
// 1. 页号一律 **1 基**（与 TocAddPreview.tocPages 一致），出本文件不换算；
// 2. 渲染函数可注入 —— widget test 用假渲染，测试进程里永远不碰 pdfium。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'pdf_thumb.dart';
import 'thumb_dialogs.dart';

/// 一页的宽高比（A4 竖版 210/297 ≈ 0.707，取 0.72 让缩略图不显得被压扁）。
const double _kPageAspect = 0.72;

/// 页码输入里被当成"区间符号"的字符：各种破折号、减号、波浪号。
const Set<int> _kDashCodes = <int>{
  0x2D, // hyphen-minus
  0x7E, // tilde
  0x2010, // hyphen
  0x2011, // non-breaking hyphen
  0x2012, // figure dash
  0x2013, // en dash
  0x2014, // em dash
  0x2015, // horizontal bar
  0x2212, // minus sign
  0x301C, // wave dash
  0xFE58, // small em dash
  0xFE63, // small hyphen-minus
  0xFF0D, // fullwidth hyphen-minus
  0xFF5E, // fullwidth tilde
};

final RegExp _kTokenPattern = RegExp(r'(\d+)(?:\s*-\s*(\d+))?');
final RegExp _kDashRunPattern = RegExp('-{2,}');

// ---------------------------------------------------------------- 解析

/// 把用户输入的一串页码解析成 1 基页号列表。
///
/// 支持 11、11-13、11,13、11—13（长破折号）、11-13,15、全角数字
/// １１－１３，逗号/顿号/分号/空格/换行分隔，前后任意空白。
///
/// 对用户可见的承诺（这些规则都有单测）：
/// - 数字之外的字符一律跳过 —— 打错字不会抛异常，也不会清空已输入的有效页；
/// - 倒序区间 13-11 按 11-13 处理；
/// - 越界的单页直接丢弃（0、大于 pageCount 的页）；
/// - 区间只有部分越界时裁到边界（60 页书 1-999 -> 1..60），
///   整段越界则丢弃（60 页书 999-1000 -> 空）；
/// - 结果去重并升序。
List<int> parsePageSpec(String text, {required int pageCount}) {
  if (pageCount <= 0 || text.isEmpty) {
    return <int>[];
  }
  final Set<int> pages = <int>{};
  for (final RegExpMatch m in _kTokenPattern.allMatches(_normalizeSpec(text))) {
    final int? first = _pageOrNull(m.group(1)!);
    if (first == null) {
      continue;
    }
    final String? tail = m.group(2);
    final int? second = tail == null ? first : _pageOrNull(tail);
    if (second == null) {
      continue;
    }
    final int lo = math.min(first, second);
    final int hi = math.max(first, second);
    if (hi < 1 || lo > pageCount) {
      continue; // 整段在书外
    }
    for (int p = math.max(lo, 1); p <= math.min(hi, pageCount); p++) {
      pages.add(p);
    }
  }
  return pages.toList()..sort();
}

/// 反过来：把页号整理成输入框里的紧凑写法（连续 3 页以上才折叠成区间）。
///
/// [11,12,13,15] -> 11-13,15；[11,12] -> 11,12（两页写区间并不更短）。
String formatPageSpec(Iterable<int> pages) {
  final List<int> sorted = pages.toSet().toList()..sort();
  final List<String> parts = <String>[];
  int i = 0;
  while (i < sorted.length) {
    int end = i;
    while (end + 1 < sorted.length && sorted[end + 1] == sorted[end] + 1) {
      end++;
    }
    if (end - i >= 2) {
      parts.add('${sorted[i]}-${sorted[end]}');
    } else {
      for (int k = i; k <= end; k++) {
        parts.add(sorted[k].toString());
      }
    }
    i = end + 1;
  }
  return parts.join(',');
}

/// 全角数字 -> ASCII、各种破折号 -> 连字符，并把连写的破折号收成一个。
String _normalizeSpec(String text) {
  final StringBuffer out = StringBuffer();
  for (final int code in text.codeUnits) {
    if (code >= 0xFF10 && code <= 0xFF19) {
      out.writeCharCode(0x30 + (code - 0xFF10));
    } else if (_kDashCodes.contains(code)) {
      out.write('-');
    } else {
      out.writeCharCode(code);
    }
  }
  return out.toString().replaceAll(_kDashRunPattern, '-');
}

/// 限制位数：既避开 int.parse 在超长数字上的 FormatException，
/// 也顺手把"明显超出页数"的输入挡在外面。
int? _pageOrNull(String digits) {
  if (digits.length > 9) {
    return null;
  }
  return int.tryParse(digits);
}

// ---------------------------------------------------------------- 结果

/// 选择器的三种结局，前两种是本类型，第三种是 null：
///
/// - [TocPagePickerResult.pages]：用户指出了目录页（1 基、升序、去重）；
/// - [TocPagePickerResult.noToc]：用户明确表示这本书没有目录，
///   调用方应当**跳过扫描、直接收工**，而不是当成"没选好"再问一遍；
/// - null（[showTocPagePicker] 返回）：取消 / 点遮罩，什么都没定下来。
///
/// 后两者分开是产品要求：把"没有目录"混进 null 会让调用方无法区分
/// "用户放弃"和"这本书确实没有"，只能再弹一次同样的框。
@immutable
class TocPagePickerResult {
  const TocPagePickerResult._({
    required this.pages,
    required this.bookHasNoToc,
    this.pageOffsetDelta,
    this.deltaText,
  });

  /// 用户填的页码差值：第一章所在 PDF 页 − 目录里写的该章页码。null = 没填
  /// 或填了逗号分隔的多值（多页码体系，见 [deltaText]）。
  final int? pageOffsetDelta;

  /// 差值输入框的原始文本（可含逗号，如 '27, -12'）。调用方回填输入框时
  /// 必须用它，不能拿 [pageOffsetDelta] 重新 toString（多值会被抹掉）。
  final String? deltaText;

  /// 目录页页号，1 基、升序、去重；[bookHasNoToc] 为 true 时是空列表。
  final List<int> pages;

  /// 用户点了「这本书没有目录」。
  final bool bookHasNoToc;

  /// 用户选中了这些目录页。
  const TocPagePickerResult.pages(
    List<int> pages, {
    int? pageOffsetDelta,
    String? deltaText,
  }) : this._(
         pages: pages,
         bookHasNoToc: false,
         pageOffsetDelta: pageOffsetDelta,
         deltaText: deltaText,
       );

  /// 这本书没有目录。
  const TocPagePickerResult.noToc()
    : this._(pages: const <int>[], bookHasNoToc: true);

  @override
  String toString() => bookHasNoToc
      ? 'TocPagePickerResult.noToc()'
      : 'TocPagePickerResult.pages(${pages.join(',')}, delta=$pageOffsetDelta, text=$deltaText)';

  @override
  bool operator ==(Object other) =>
      other is TocPagePickerResult &&
      other.bookHasNoToc == bookHasNoToc &&
      _samePages(other.pages, pages) &&
      other.pageOffsetDelta == pageOffsetDelta &&
      other.deltaText == deltaText;

  @override
  int get hashCode =>
      Object.hash(
        bookHasNoToc,
        Object.hashAll(pages),
        pageOffsetDelta,
        deltaText,
      );

  static bool _samePages(List<int> a, List<int> b) {
    if (identical(a, b)) {
      return true;
    }
    if (a.length != b.length) {
      return false;
    }
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}

// ---------------------------------------------------------------- 入口

/// 打开"手动选择目录页"对话框。
///
/// 返回 [TocPagePickerResult]：选中了页，或用户声明这本书没有目录；
/// 取消 / 点遮罩返回 null。
///
/// [initialPages] 是回填（比如上一次的结果或自动检测猜到的页）；
/// [dpi] 是缩略图渲染密度；[render] 与 [cache] 只为测试注入，
/// 产品路径留空即走后台 isolate 渲染。
Future<TocPagePickerResult?> showTocPagePicker(
  BuildContext context, {
  required String pdfPath,
  required int pageCount,
  List<int> initialPages = const <int>[],
  int? initialDelta,
  String? initialDeltaText,
  double dpi = 60,
  PdfThumbRenderFn? render,
  PdfThumbCache? cache,
}) {
  return showDialog<TocPagePickerResult>(
    context: context,
    barrierDismissible: true,
    builder: (BuildContext ctx) => TocPagePickerDialog(
      pdfPath: pdfPath,
      pageCount: pageCount,
      initialPages: initialPages,
      initialDelta: initialDelta,
      initialDeltaText: initialDeltaText,
      dpi: dpi,
      render: render,
      cache: cache,
    ),
  );
}

/// 选择器本体。单独公开是为了能直接 pump 进 widget test（不必经过路由）。
class TocPagePickerDialog extends StatefulWidget {
  const TocPagePickerDialog({
    super.key,
    required this.pdfPath,
    required this.pageCount,
    this.initialPages = const <int>[],
    this.initialDelta,
    this.initialDeltaText,
    this.dpi = 60,
    this.render,
    this.cache,
  });

  final String pdfPath;
  final int pageCount;

  /// 1 基页号，非法值会被丢掉。
  final List<int> initialPages;

  /// 打开时预填的页码差值（上次填过就带出来）。单值老用法。
  final int? initialDelta;

  /// 打开时预填的差值原始文本（可含逗号）；给了它优先于 [initialDelta]。
  final String? initialDeltaText;
  final double dpi;
  final PdfThumbRenderFn? render;
  final PdfThumbCache? cache;

  @override
  State<TocPagePickerDialog> createState() => _TocPagePickerDialogState();
}

class _TocPagePickerDialogState extends State<TocPagePickerDialog> {
  late final PdfThumbCache _cache = widget.cache ?? PdfThumbCache();
  late final TextEditingController _field;

  /// 页码差值输入框。
  late final TextEditingController _deltaField;
  late final Set<int> _selected;
  late int _preview;

  /// 程序回写输入框时置位，避免"回写 -> 解析 -> 再回写"的抖动。
  bool _writingField = false;

  @override
  void initState() {
    super.initState();
    _selected = <int>{
      for (final int p in widget.initialPages)
        if (p >= 1 && p <= widget.pageCount) p,
    };
    _preview = _selected.isEmpty ? 1 : _selected.reduce(math.min);
    _field = TextEditingController(text: formatPageSpec(_selected));
    _field.addListener(_onFieldChanged);
    _deltaField = TextEditingController(
      text: widget.initialDeltaText ?? widget.initialDelta?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _field.removeListener(_onFieldChanged);
    _field.dispose();
    _deltaField.dispose();
    super.dispose();
  }


  /// 输入框 -> 选中集（用户打字）。
  void _onFieldChanged() {
    if (_writingField) {
      return;
    }
    final List<int> pages = parsePageSpec(
      _field.text,
      pageCount: widget.pageCount,
    );
    if (pages.length == _selected.length && pages.every(_selected.contains)) {
      return;
    }
    setState(() {
      _selected
        ..clear()
        ..addAll(pages);
      if (pages.isNotEmpty) {
        _preview = pages.first;
      }
    });
  }

  /// 选中集 -> 输入框（点缩略图 / 点"选中本页"）。
  void _writeField() {
    _writingField = true;
    try {
      final String text = formatPageSpec(_selected);
      _field.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    } finally {
      _writingField = false;
    }
  }

  void _toggle(int page) {
    setState(() {
      if (!_selected.remove(page)) {
        _selected.add(page);
      }
      _preview = page;
      _writeField();
    });
  }

  void _stepPreview(int delta) {
    final int next = _preview + delta;
    if (next < 1 || next > widget.pageCount) {
      return;
    }
    setState(() => _preview = next);
  }

  void _confirm() {
    if (_selected.isEmpty) {
      return;
    }
    Navigator.of(context).pop(
      TocPagePickerResult.pages(
        <int>[..._selected]..sort(),
        pageOffsetDelta: int.tryParse(_deltaField.text.trim()),
        deltaText: _deltaField.text.trim(),
      ),
    );
  }

  /// 这本书没有目录：不再扫描，直接把结论交回调用方。
  void _reportNoToc() {
    Navigator.of(context).pop(const TocPagePickerResult.noToc());
  }

  void _openFullPreview() {
    final int page = _preview;
    unawaited(
      showPagePreviewDialog(
        context,
        pdfPath: widget.pdfPath,
        cache: _cache,
        pageIndex: page - 1,
        pageCount: widget.pageCount,
        title: '第 $page 页',
        subtitle: '确认这一页是不是目录页',
        render: widget.render,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Size screen = MediaQuery.sizeOf(context);
    const double inset = 24;
    final double width = math.min(
      1080,
      math.max(360, screen.width - inset * 2),
    );
    final double height = math.min(
      792,
      math.max(300, screen.height - inset * 2),
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(inset),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: width,
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _header(theme),
            const Divider(height: 1),
            Expanded(child: _body(theme)),
            const Divider(height: 1),
            _footer(theme),
          ],
        ),
      ),
    );
  }

  Widget _header(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 14, 10),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.menu_book_outlined,
            size: 18,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '手动选择目录页',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '共 ${widget.pageCount} 页',
            maxLines: 1,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const Spacer(),
          Container(
            key: const ValueKey<String>('toc-pick-count'),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: _selected.isEmpty
                  ? theme.colorScheme.surfaceContainerHighest
                  : theme.colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '已选 ${_selected.length} 页',
              style: theme.textTheme.labelSmall?.copyWith(
                color: _selected.isEmpty
                    ? theme.colorScheme.onSurfaceVariant
                    : theme.colorScheme.onPrimaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(ThemeData theme) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(flex: 5, child: _grid(theme)),
        const VerticalDivider(width: 1),
        Expanded(flex: 4, child: _previewPane(theme)),
      ],
    );
  }

  Widget _grid(ThemeData theme) {
    if (widget.pageCount < 1) {
      return Center(
        child: Text('这本书没有可选的页', style: theme.textTheme.bodySmall),
      );
    }
    return GridView.builder(
      key: const ValueKey<String>('toc-pick-grid'),
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 116,
        mainAxisExtent: 158,
        crossAxisSpacing: 8,
        mainAxisSpacing: 10,
      ),
      itemCount: widget.pageCount,
      itemBuilder: (BuildContext ctx, int index) => _cell(theme, index + 1),
    );
  }

  Widget _cell(ThemeData theme, int page) {
    final bool picked = _selected.contains(page);
    final bool current = page == _preview;
    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints c) {
        const double labelHeight = 16;
        final double maxWidth = math.max(16, c.maxWidth - 10);
        final double maxHeight = math.max(16, c.maxHeight - labelHeight - 16);
        double thumbWidth = maxWidth;
        double thumbHeight = thumbWidth / _kPageAspect;
        if (thumbHeight > maxHeight) {
          thumbHeight = maxHeight;
          thumbWidth = thumbHeight * _kPageAspect;
        }
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Container(
              key: ValueKey<String>('toc-pick-$page'),
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: picked
                      ? theme.colorScheme.primary
                      : current
                      ? theme.colorScheme.outline
                      : Colors.transparent,
                  width: picked ? 2.2 : 1.2,
                ),
              ),
              child: Stack(
                children: <Widget>[
                  PdfThumbnail(
                    pdfPath: widget.pdfPath,
                    pageIndex: page - 1,
                    cache: _cache,
                    dpi: widget.dpi,
                    width: thumbWidth,
                    height: thumbHeight,
                    render: widget.render,
                    onTap: () => _toggle(page),
                    tooltip: '第 $page 页（点一下加入 / 取消）',
                  ),
                  if (picked)
                    Positioned(
                      top: 2,
                      right: 2,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.check,
                          size: 11,
                          color: theme.colorScheme.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: labelHeight,
              child: Text(
                page.toString(),
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: picked ? FontWeight.w700 : FontWeight.w400,
                  color: picked
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _previewPane(ThemeData theme) {
    final int page = _preview.clamp(1, math.max(1, widget.pageCount));
    final bool picked = _selected.contains(page);
    final double previewDpi = math.max(widget.dpi * 2, 120);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '当前第 $page 页',
                  key: const ValueKey<String>('toc-pick-preview-page'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: '上一页',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                onPressed: page > 1 ? () => _stepPreview(-1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: '下一页',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                onPressed: page < widget.pageCount
                    ? () => _stepPreview(1)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.35,
                ),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              padding: const EdgeInsets.all(6),
              child: LayoutBuilder(
                builder: (BuildContext ctx, BoxConstraints c) {
                  final double w = math.max(1, c.maxWidth);
                  final double h = math.max(1, c.maxHeight);
                  double imageWidth = w;
                  double imageHeight = imageWidth / _kPageAspect;
                  if (imageHeight > h) {
                    imageHeight = h;
                    imageWidth = imageHeight * _kPageAspect;
                  }
                  return Center(
                    child: PdfThumbnail(
                      key: const ValueKey<String>('toc-pick-preview'),
                      pdfPath: widget.pdfPath,
                      pageIndex: page - 1,
                      cache: _cache,
                      dpi: previewDpi,
                      width: imageWidth,
                      height: imageHeight,
                      render: widget.render,
                      onTap: () => _toggle(page),
                      tooltip: '点一下加入 / 取消第 $page 页',
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: picked
                    ? FilledButton.tonalIcon(
                        key: const ValueKey<String>('toc-pick-toggle-page'),
                        onPressed: () => _toggle(page),
                        icon: const Icon(Icons.check_box, size: 16),
                        label: const Text('本页已选，点此取消'),
                      )
                    : OutlinedButton.icon(
                        key: const ValueKey<String>('toc-pick-toggle-page'),
                        onPressed: () => _toggle(page),
                        icon: const Icon(
                          Icons.check_box_outline_blank,
                          size: 16,
                        ),
                        label: const Text('把本页加进目录页'),
                      ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _openFullPreview,
                icon: const Icon(Icons.zoom_in, size: 16),
                label: const Text('放大'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 页码差值输入行：**唯一**的页码标定入口。
  ///
  /// 为什么放在这里：用户此时正在翻目录页，脑子里刚算出「第一章在 PDF 第 28 页、
  /// 目录写 1」，顺手填 27 就完事。以前这里是一行「这一页印的页码 + 设为正文第一页」，
  /// 那是**让用户替程序猜**：填的数字含义模糊、可以不填、还能指在目录页上，
  /// 实测一次指错就把 363 条书签全带偏（中位差 39 页）且没有任何提示。
  Widget _deltaRow(ThemeData theme) {
    return Row(
      children: <Widget>[
        Text('页码差值', style: theme.textTheme.bodySmall),
        const SizedBox(width: 8),
        SizedBox(
          width: 108,
          child: TextField(
            key: const ValueKey<String>('toc-pick-delta'),
            controller: _deltaField,
            style: theme.textTheme.bodySmall,
            keyboardType: TextInputType.text,
            textAlign: TextAlign.center,
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(),
              hintText: '27, 15',
              contentPadding: EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 10,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '= 第一章所在的 PDF 页 − 目录里写的该章页码。'
            '例：第一章在 PDF 第 28 页、目录写「第1章 …… 1」，就填 27。'
            '填了它，其它页码一律按这个数加，不再做任何自动识别。'
            '多套页码（前言/多卷/附录另起）用逗号填多个，如 27,15：'
            '目录里印刷页码回落一次就切到下一个差值。',
            key: const ValueKey<String>('toc-pick-delta-hint'),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }


  Widget _footer(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            '翻到印着「目录 / Contents」的那几页，点选（可多选），也可以直接输入页码，如 11-13。',
            key: const ValueKey<String>('toc-pick-hint'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          _deltaRow(theme),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              OutlinedButton.icon(
                key: const ValueKey<String>('toc-pick-no-toc'),
                onPressed: _reportNoToc,
                icon: const Icon(Icons.search_off, size: 16),
                label: const Text('这本书没有目录'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '如果这本书真的没有目录页，点这里直接结束，不再花时间扫描找目录。',
                  key: const ValueKey<String>('toc-pick-no-toc-hint'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const ValueKey<String>('toc-pick-field'),
                  controller: _field,
                  style: theme.textTheme.bodyMedium,
                  decoration: const InputDecoration(
                    isDense: true,
                    border: OutlineInputBorder(),
                    labelText: '目录页（页码，1 起）',
                    hintText: '如 11-13 或 11,13',
                    prefixIcon: Icon(Icons.numbers, size: 16),
                    prefixIconConstraints: BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                  ),
                  onSubmitted: (_) => _confirm(),
                ),
              ),
              const SizedBox(width: 10),
              TextButton(
                key: const ValueKey<String>('toc-pick-cancel'),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              const SizedBox(width: 6),
              FilledButton(
                key: const ValueKey<String>('toc-pick-ok'),
                onPressed: _selected.isEmpty ? null : _confirm,
                child: const Text('确定'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
