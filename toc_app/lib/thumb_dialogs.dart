// 预览对话框：单页放大（条目目标页 / 目录页）与"输出文件抽查"。
//
// 审查诉求是"这条书签跳到的页对不对"，所以放大必须大（dpi 100~120）、
// 必须能翻页连续看，而且每页仍然走 [PdfThumbCache] + 后台渲染：
// 打开对话框只渲染当前这一页，翻到哪渲染到哪。
//
// 放大对话框的版式（2026-10 改）：**图为主体**。图片占满窗口、等比缩放
// （BoxFit.contain），窗口默认接近全屏（屏幕 90%+）；工具栏收窄成顶部一行
// （页号 + 上一页/下一页 + 缩放 + 关闭）；背景深色，扫描件看起来更清楚。
// 支持鼠标滚轮缩放（以指针为中心）与拖动平移（InteractiveViewer）。
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'pdf_thumb.dart';

/// 深色预览背景：扫描件是"纸 + 字"，深底最不抢眼。
const Color _kPreviewBg = Color(0xFF0B0D10);
const Color _kPreviewChrome = Color(0xFF171B22);
const double _kMinScale = 1.0;
const double _kMaxScale = 8.0;

/// 输出文件抽查列表里的一项。
class PdfPreviewTarget {
  const PdfPreviewTarget({required this.pageIndex, required this.label});

  /// 0 基页号。
  final int pageIndex;
  final String label;
}

/// 单页放大：顶部一行工具栏 + 占满窗口的图。
Future<void> showPagePreviewDialog(
  BuildContext context, {
  required String pdfPath,
  required PdfThumbCache cache,
  required int pageIndex,
  required int pageCount,
  required String title,
  String? subtitle,
  PdfThumbRenderFn? render,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: 0.86),
    builder: (BuildContext ctx) => _PagePreviewDialog(
      pdfPath: pdfPath,
      cache: cache,
      pageIndex: pageIndex,
      pageCount: pageCount,
      title: title,
      subtitle: subtitle,
      render: render,
    ),
  );
}

class _PagePreviewDialog extends StatefulWidget {
  const _PagePreviewDialog({
    required this.pdfPath,
    required this.cache,
    required this.pageIndex,
    required this.pageCount,
    required this.title,
    this.subtitle,
    this.render,
  });

  final String pdfPath;
  final PdfThumbCache cache;
  final int pageIndex;
  final int pageCount;
  final String title;
  final String? subtitle;
  final PdfThumbRenderFn? render;

  @override
  State<_PagePreviewDialog> createState() => _PagePreviewDialogState();
}

class _PagePreviewDialogState extends State<_PagePreviewDialog> {
  late int _page = widget.pageIndex;
  final TransformationController _transform = TransformationController();
  double _scale = _kMinScale;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _resetZoom() {
    if (_scale == _kMinScale) {
      return;
    }
    setState(() => _scale = _kMinScale);
    _transform.value = Matrix4.identity();
  }

  void _step(int delta) {
    final int next = _page + delta;
    if (next < 0 || next >= widget.pageCount) {
      return;
    }
    _resetZoom();
    setState(() => _page = next);
  }

  /// 滚轮缩放：以指针位置为中心（不是以窗口中心），放大看局部时手感才对。
  void _zoomAbout(double factor, Offset focus) {
    final double target = (_scale * factor).clamp(_kMinScale, _kMaxScale);
    if ((target - _scale).abs() < 1e-6) {
      return;
    }
    // 只合成「等比缩放 + 平移」（InteractiveViewer 的矩阵不含旋转），
    // 所以直接改 4 个元素，不必用已弃用的 Matrix4.translate / scale。
    final Matrix4 m = _transform.value.clone();
    final double s = target / _scale;
    m.setEntry(0, 0, m.entry(0, 0) * s);
    m.setEntry(1, 1, m.entry(1, 1) * s);
    m.setEntry(0, 3, m.entry(0, 3) * s + focus.dx * (1 - s));
    m.setEntry(1, 3, m.entry(1, 3) * s + focus.dy * (1 - s));
    setState(() => _scale = target);
    _transform.value = m;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) {
      return;
    }
    _zoomAbout(math.exp(-event.scrollDelta.dy / 420), event.localPosition);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Size screen = MediaQuery.sizeOf(context);
    // 接近全屏：留一圈黑边是为了让用户知道"点外面就关掉"。
    final double width = math.max(320, screen.width * 0.94);
    final double height = math.max(240, screen.height * 0.94);
    return Center(
      child: SizedBox(
        width: width,
        height: height,
        child: Material(
          color: _kPreviewBg,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _toolbar(theme),
              Expanded(child: _viewer()),
            ],
          ),
        ),
      ),
    );
  }

  /// 工具栏只有一行（46 px）：标题/页号在左，翻页与缩放在右。
  Widget _toolbar(ThemeData theme) {
    const TextStyle small = TextStyle(color: Colors.white70, fontSize: 11);
    return Container(
      height: 46,
      color: _kPreviewChrome,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: <Widget>[
          const Icon(Icons.image_outlined, size: 16, color: Colors.white54),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (widget.subtitle != null) ...<Widget>[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                widget.subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: small,
              ),
            ),
          ],
          const Spacer(),
          Text(
            '第 ${_page + 1} / ${widget.pageCount} 页',
            key: const ValueKey<String>('preview-page-label'),
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
          IconButton(
            tooltip: '上一页',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: Colors.white70,
            onPressed: _page > 0 ? () => _step(-1) : null,
            icon: const Icon(Icons.chevron_left),
          ),
          IconButton(
            tooltip: '下一页',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: Colors.white70,
            onPressed: _page < widget.pageCount - 1 ? () => _step(1) : null,
            icon: const Icon(Icons.chevron_right),
          ),
          const SizedBox(
            height: 22,
            child: VerticalDivider(width: 10, color: Colors.white24),
          ),
          IconButton(
            tooltip: '缩小',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: Colors.white70,
            onPressed: () => _zoomAbout(1 / 1.25, _center),
            icon: const Icon(Icons.zoom_out),
          ),
          Text(
            '${(_scale * 100).round()}%',
            key: const ValueKey<String>('preview-zoom-label'),
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
          IconButton(
            tooltip: '放大',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: Colors.white70,
            onPressed: () => _zoomAbout(1.25, _center),
            icon: const Icon(Icons.zoom_in),
          ),
          IconButton(
            tooltip: '还原',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: Colors.white70,
            onPressed: _resetZoom,
            icon: const Icon(Icons.center_focus_strong_outlined),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  /// 以视口中心为锚点：这里拿不到布局尺寸，用 MediaQuery 的近似值即可
  /// （只是工具栏按钮的锚点，滚轮那条路径用的是真实指针坐标）。
  Offset get _center {
    final Size screen = MediaQuery.sizeOf(context);
    return Offset(screen.width * 0.47, screen.height * 0.47);
  }

  /// 图为主体：InteractiveViewer 负责拖动平移与双指缩放，
  /// Listener 只补一条鼠标滚轮（Flutter 的 InteractiveViewer 不处理滚轮）。
  Widget _viewer() {
    return ClipRect(
      child: Listener(
        onPointerSignal: _onPointerSignal,
        child: InteractiveViewer(
          transformationController: _transform,
          minScale: _kMinScale,
          maxScale: _kMaxScale,
          panEnabled: true,
          scaleEnabled: true,
          child: _PageImageArea(
            key: const ValueKey<String>('preview-image-area'),
            pdfPath: widget.pdfPath,
            pageIndex: _page,
            cache: widget.cache,
            render: widget.render,
            dpi: 140,
          ),
        ),
      ),
    );
  }
}

/// 占满给定区域的一页渲染图：等比缩放（BoxFit.contain），不再有固定 600x600
/// 那种"图片缩在对话框中间"的约束。
class _PageImageArea extends StatefulWidget {
  const _PageImageArea({
    super.key,
    required this.pdfPath,
    required this.pageIndex,
    required this.cache,
    this.render,
    this.dpi = 140,
  });

  final String pdfPath;
  final int pageIndex;
  final PdfThumbCache cache;
  final PdfThumbRenderFn? render;
  final double dpi;

  @override
  State<_PageImageArea> createState() => _PageImageAreaState();
}

class _PageImageAreaState extends State<_PageImageArea> {
  ui.Image? _image;
  String? _error;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_PageImageArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pdfPath != widget.pdfPath ||
        oldWidget.pageIndex != widget.pageIndex ||
        oldWidget.dpi != widget.dpi) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _token++;
    _image?.dispose();
    _image = null;
    super.dispose();
  }

  Future<void> _load() async {
    final int token = ++_token;
    if (mounted) {
      setState(() => _error = null);
    }
    try {
      final PdfThumbData data = await widget.cache.load(
        pdfPath: widget.pdfPath,
        pageIndex: widget.pageIndex,
        dpi: widget.dpi,
        render: widget.render ?? renderThumbInBackground,
      );
      final ui.Image image = await decodeRgbToImage(data);
      if (!mounted || token != _token) {
        image.dispose();
        return;
      }
      final ui.Image? old = _image;
      setState(() => _image = image);
      old?.dispose();
    } on Object catch (e) {
      if (!mounted || token != _token) {
        return;
      }
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        final double w = constraints.maxWidth;
        final double h = constraints.maxHeight;
        final ui.Image? image = _image;
        final Widget body;
        if (image != null && w > 0 && h > 0) {
          body = RawImage(
            image: image,
            fit: BoxFit.contain,
            width: w,
            height: h,
            filterQuality: FilterQuality.medium,
          );
        } else if (_error != null) {
          body = Center(
            child: Text(
              '这一页渲染失败：$_error',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          );
        } else {
          body = const Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        return SizedBox(
          width: w,
          height: h,
          child: ColoredBox(color: _kPreviewBg, child: body),
        );
      },
    );
  }
}

/// 输出文件抽查：左边是"目录页 + 前几个书签目标页"，右边是选中页的大图。
Future<void> showOutputPreviewDialog(
  BuildContext context, {
  required String pdfPath,
  required PdfThumbCache cache,
  required List<PdfPreviewTarget> targets,
  required int pageCount,
  PdfThumbRenderFn? render,
  VoidCallback? onOpenWithSystem,
}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext ctx) => _OutputPreviewDialog(
      pdfPath: pdfPath,
      cache: cache,
      targets: targets,
      pageCount: pageCount,
      render: render,
      onOpenWithSystem: onOpenWithSystem,
    ),
  );
}

class _OutputPreviewDialog extends StatefulWidget {
  const _OutputPreviewDialog({
    required this.pdfPath,
    required this.cache,
    required this.targets,
    required this.pageCount,
    this.render,
    this.onOpenWithSystem,
  });

  final String pdfPath;
  final PdfThumbCache cache;
  final List<PdfPreviewTarget> targets;
  final int pageCount;
  final PdfThumbRenderFn? render;
  final VoidCallback? onOpenWithSystem;

  @override
  State<_OutputPreviewDialog> createState() => _OutputPreviewDialogState();
}

class _OutputPreviewDialogState extends State<_OutputPreviewDialog> {
  int _selected = 0;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<PdfPreviewTarget> targets = widget.targets;
    final PdfPreviewTarget? current =
        targets.isEmpty ? null : targets[_selected.clamp(0, targets.length - 1)];
    return AlertDialog(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Text('输出文件抽查'),
          const SizedBox(height: 2),
          Text(
            widget.pdfPath,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 860,
        height: 580,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: 260,
              child: targets.isEmpty
                  ? Center(
                      child: Text(
                        '没有可抽查的页：分析结果里没有目录页与书签目标页。',
                        style: theme.textTheme.bodySmall,
                      ),
                    )
                  : ListView.builder(
                      itemCount: targets.length,
                      itemBuilder: (BuildContext ctx, int i) => ListTile(
                        dense: true,
                        selected: i == _selected,
                        title: Text(
                          targets[i].label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                        onTap: () => setState(() => _selected = i),
                      ),
                    ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: current == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: PdfThumbnail(
                        key: ValueKey<String>(
                          'out-preview-${current.pageIndex}',
                        ),
                        pdfPath: widget.pdfPath,
                        pageIndex: current.pageIndex,
                        cache: widget.cache,
                        dpi: 100,
                        width: 560,
                        height: 560,
                        render: widget.render,
                        tooltip: current.label,
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        if (widget.onOpenWithSystem != null)
          TextButton.icon(
            onPressed: widget.onOpenWithSystem,
            icon: const Icon(Icons.open_in_new, size: 18),
            label: const Text('用系统默认程序打开'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
