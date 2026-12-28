// 表格双击打开正文表格的放大镜（用户 2026-11-08）。
//
// 视图复用真实 LaidOutPage 与 TableItem.crop bounds；selection、marks、ink
// 留在同一张源纸坐标里，窗口只负责裁切、缩放和平移。
//
// 窗口可调大小（用户 2026-11-08：「我想让这个列表弹窗能改变一下窗口大小，
// 现在是改不了的。这样就会遮挡，不能看到正文了」）：右下角抓手拖动改尺寸，
// 尺寸记在 State 里，最小 320×240、最大不超过窗口的 92%。

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

// material 也导出 TableRow / TableCell（它自己的表格组件），与 EPUB 引擎的
// 同名模型冲突 —— 这里把 Flutter 那两个藏掉，只留引擎那一份。
import 'package:flutter/material.dart' hide TableRow, TableCell;

import 'clipboard/rich_clipboard.dart';
import 'clipboard/rich_html.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

// Flutter 的 material 也导出了 TableRow / TableCell（是它自己的组件），
// 与 EPUB 引擎的同名模型冲突 —— 这里只取引擎那一份。
import '../legacy/epub_engine/epub_document.dart'
    show TableData, TableRow, TableCell;
import '../app/log.dart';
import '../legacy/epub_engine/epub_source.dart' show EpubBookSource;
import 'ink/ink_layer.dart' show InkController;
import 'tools/ink_model.dart' show InkTool;
import 'paged/paged_capture_layer.dart' show PagedHoldGate;

import 'package:flutter/gestures.dart' show PointerDeviceKind;

import 'paged/paged_ink_layer.dart' show PagedInkLayer;
import 'paged/paged_selection.dart' show PagedSelection, PagedTextHit;
import 'shell/shell_chrome.dart'
    show SelectionToolbar, SelectionAction, ReaderPalette;
import 'paged/paged_text_selection.dart'
    show
        PagedPaperSelectionLayer,
        PagedMark,
        PagedEnds,
        PagedMarkHandle,
        PagedMarkPainter,
        kPagedLineInsetLegacyPx;
// `PagedPressTarget` 已搬到 paged_press_logic.dart（判据与它依赖的枚举收在一处）。
import 'paged/paged_press_logic.dart' show PagedPressTarget;
import '../legacy/epub_engine/epub_layout.dart';

/// 纸面一点命中的表格（面积最小优先 = 最内层那张）。
///
/// 纸面一点命中的表格（面积最小优先 = 最内层那张）。
///
/// 与 [epubImageHitAt] 同一套判据：坐标是**纸张点**，内部减 contentOrigin
/// 换成正文区坐标再比 —— 少了这一步命中区会整体偏右下（链接那条踩过）。
TableItem? epubTableHitAt(LaidOutPage page, Offset paperPoint) {
  TableItem? best;
  double bestArea = double.infinity;
  final Offset origin = page.contentOrigin;
  for (final PageItem item in page.items) {
    if (item is! TableItem) continue;
    final Rect r = Rect.fromLTWH(
      item.x + origin.dx,
      item.y + origin.dy,
      item.width,
      item.height,
    );
    if (!r.contains(paperPoint)) continue;
    final double area = item.width * item.height;
    if (area <= bestArea) {
      best = item;
      bestArea = area;
    }
  }
  return best;
}

/// 弹出表格放大镜：裁切 [realPage] 的 [cropRect]，不单独重排内容。
///
/// 返回 true = 这一下被表格入口认领（调用方吞掉点击）。
Future<bool> showTableStandalone(
  BuildContext context, {
  required TableData table,
  required LaidOutPage realPage,
  required Rect cropRect,
  Color? background,
  LayoutColors? colors,
  // 弹窗文字/图标颜色（跟随主题；不传就按背景亮度自动选黑/白）。
  //
  // 用户 2026-11-08 第 4 点：「弹窗的文字和icon没有随着主体切换而变色适应，
  // 导致看不见」—— 以前图标是硬编码深灰，深色主题下贴在深色底上等于隐形。
  Color? ink,
  Rect? confine,
  Future<void> Function(Uint8List png)? copyImage,
  Future<void> Function(Uint8List png)? onPrint,
  // 选字通道（用户 2026-11-08：「弹窗里接选字 + 浮窗 + 笔记」）。
  // null = 不挂选字层（纯看图模式）。
  // 额外回传兼容的 cell 集合；source page 的命中和绘制使用同一份 LaidOutPage，
  // 宿主按稳定 block/character anchor 建立标记。
  void Function(
    PagedSelection selection,
    List<Rect> stageRects,
    Offset anchor, {
    bool additive,
    Set<(int, int)> cells,
  })?
  onSelected,
  List<PagedMark> marks = const <PagedMark>[],
  void Function(PagedMark mark, int page)? onMarkTap,
  void Function()? onMarkTapOutside,
  Color selectedColor = const Color(0xFF2563EB),
  // 这张表在**真实书**里的页号（标记层按页挑标记；笔记落位也用它）。
  int pageIndex = 0,
  bool invertBW = false,
  // 蓝点填充色（深色主题下跟纸色，与阅读页同一观感）。
  Color? handlePaper,
  // 蓝点/手柄的描边色。**必须与阅读页同一个值**（宿主传 c.accent）。
  Color handleColor = const Color(0xFFF59E0B),
  // 墨迹直接使用真实page/pane/bookKey和source-page纸张坐标；裁切和缩放只属于视图。
  // **弹窗背后的遮罩强度**（0 = 完全不压暗，让读者还能看清正文）。
  //
  // 用户 2026-11-08：「我本来是不希望这个插图弹窗会让后面的内容变黑的，
  // 但是这个你加个开关在设置里吧，让用户去选」。
  double barrierDim = 0.4,
  // 当前是不是「产墨工具」（笔/橡皮）。与阅读页同一条互斥规则：
  //   产墨 → 墨层接指针、选字层让开；其余 → 选字层接、墨层让开。
  // 两层都接 = 谁先到谁赢（涂鸦画不出来、选字也乱），两层都不接 = 纸是死的。
  bool inkMode = false,
  // 「钉住」：把弹窗变成**非模态浮窗**，可以拖到一边、边看边在正文上做标记。
  //
  // 用户 2026-11-08：「这个弹窗我是想留着的，栏目上给一个 pin 图标把它 pin 住
  // 然后拖到一边不碍事的地方边看边继续阅读做正文标记的」。
  // 回调由宿主实现（关掉 Dialog、改挂一个可拖的 Overlay 条目）。
  void Function(Offset at)? onPin,
  InkController? inkCtl,
  int inkPane = 1,
  String inkBookKey = '',
  Color inkColor = const Color(0xFF111827),
  double inkWidth = 2.0,
  double inkEraserRadius = 12.0,
  // 浮窗需要的调色板与动作回调（弹窗自己挂一套 SelectionToolbar）。
  ReaderPalette? palette,
  void Function(SelectionAction action)? onAction,
  void Function(Color color)? onColor,
}) async {
  final LaidOutPage laid = realPage;
  if (laid.items.isEmpty || cropRect.isEmpty) return false;
  await showDialog<void>(
    context: context,
    // 遮罩强度由宿主给（设置里有开关）。
    barrierColor: Color.fromRGBO(0, 0, 0, barrierDim.clamp(0.0, 0.9)),
    // **点外面就退出**（用户 2026-12-01：「退出逻辑应该正常生效」）。
    // 弹窗边缘的点击由 Dialog 自己吃掉，只有真正落在外面才走这里。
    barrierDismissible: true,
    builder: (BuildContext ctx) => _TableStandaloneDialog(
      laid: laid,
      table: table,
      background: background ?? const Color(0xFFFFFFFF),
      colors: colors,
      barrierDim: barrierDim,
      realPage: realPage,
      cropRect: cropRect,
      inkMode: inkMode,
      onPin: onPin,
      confine: confine,
      copyImage: copyImage,
      onPrint: onPrint,
      onSelected: onSelected,
      marks: marks,
      onMarkTap: onMarkTap,
      onMarkTapOutside: onMarkTapOutside,
      selectedColor: selectedColor,
      pageIndex: pageIndex,
      invertBW: invertBW,
      handlePaper: handlePaper,
      handleColor: handleColor,
      inkCtl: inkCtl,
      inkPane: inkPane,
      inkBookKey: inkBookKey,
      inkColor: inkColor,
      inkWidth: inkWidth,
      inkEraserRadius: inkEraserRadius,
      palette: palette,
      onAction: onAction,
      onColor: onColor,
    ),
  );
  return true;
}

class _TableStandaloneDialog extends StatefulWidget {
  const _TableStandaloneDialog({
    required this.laid,
    required this.table,
    required this.cropRect,
    required this.background,
    this.colors,
    this.barrierDim = 0.4,
    this.realPage,
    this.inkMode = false,
    this.onPin,
    this.confine,
    this.copyImage,
    this.onPrint,
    this.onSelected,
    this.marks = const <PagedMark>[],
    this.onMarkTap,
    this.onMarkTapOutside,
    this.selectedColor = const Color(0xFF2563EB),
    this.pageIndex = 0,
    this.invertBW = false,
    this.handlePaper,
    this.handleColor = const Color(0xFFF59E0B),
    this.ink,
    this.inkCtl,
    this.inkPane = 1,
    this.inkBookKey = '',
    this.inkColor = const Color(0xFF111827),
    this.inkWidth = 2.0,
    this.inkEraserRadius = 12.0,
    this.palette,
    this.onAction,
    this.onColor,
  });

  final LaidOutPage laid;
  final TableData table;
  final Rect cropRect;
  final Color background;

  /// 阅读页同一套主题色（表头底色、网格线由它派生）。null = 默认浅色。
  final LayoutColors? colors;
  final double barrierDim;
  final LaidOutPage? realPage;
  final bool inkMode;
  final void Function(Offset at)? onPin;
  final Color? ink;
  final Rect? confine;
  final Future<void> Function(Uint8List png)? copyImage;
  final Future<void> Function(Uint8List png)? onPrint;
  final void Function(
    PagedSelection selection,
    List<Rect> stageRects,
    Offset anchor, {
    bool additive,
    Set<(int, int)> cells,
  })?
  onSelected;
  final List<PagedMark> marks;
  final void Function(PagedMark mark, int page)? onMarkTap;
  final void Function()? onMarkTapOutside;
  final Color selectedColor;
  final int pageIndex;
  final bool invertBW;
  final Color? handlePaper;
  final Color handleColor;
  final InkController? inkCtl;
  final int inkPane;
  final String inkBookKey;
  final Color inkColor;
  final double inkWidth;
  final double inkEraserRadius;
  final ReaderPalette? palette;
  final void Function(SelectionAction action)? onAction;
  final void Function(Color color)? onColor;

  @override
  State<_TableStandaloneDialog> createState() => _TableStandaloneDialogState();
}

/// 把当前source page包成单页`EpubBookSource`供弹窗选字层使用。
///
/// 适配器保留同一LaidOutPage的item、block/character anchor和真实页号映射；
/// 不重新排版。crop/zoom只由视口矩阵处理。
class _SinglePageBook implements EpubBookSource {
  _SinglePageBook(this.page, this.realPage);

  /// 放大镜要画的纸（真实页；调用方传的就是它）。
  final LaidOutPage page;

  LaidOutPage get view => page;

  /// 这张表在**真实书**里的页号。
  ///
  /// 选字层内部按 pageIndex 认页（日志、标记段、抓手都读它），而弹窗里只有
  /// 一张纸。所以这里把「真实页号」映射到同一张纸 —— 给 0 会让标记段记成
  /// 第 0 页，高亮因此落到第一页（用户 2026-11-08）。
  final int realPage;

  @override
  int get pageCount => 1;

  @override
  LaidOutPage? laidOutAt(int pageIndex) =>
      pageIndex == realPage || pageIndex == 0 ? view : null;

  /// 其余成员一律不支持：真走到就说明有代码路径超出了「单页选字」的边界，
  /// 宁可当场炸掉也不要静默返回错值（那种 bug 最难查）。
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    '表格弹窗只用 laidOutAt / pageCount，不该调 ' + invocation.memberName.toString(),
  );
}

class _TableStandaloneDialogState extends State<_TableStandaloneDialog> {
  final TransformationController _tx = TransformationController();
  final GlobalKey _captureKey = GlobalKey();

  /// 用户拖出来的窗口尺寸（null = 用默认值）。
  Size? _size;

  /// 弹窗**自己的**选区状态（惰性态 + 浮窗）。
  ///
  /// 为什么不复用宿主的 _onPagedSelection：那套依赖宿主的 _pagedFragments /
  /// _sel / _selAnchor，浮窗会挂到**阅读页**上而不是弹窗里 —— 用户看到的
  /// 就是「选中后闪一下就没了」（2026-11-08 第 4 点）。弹窗是独立坐标系，
  /// 必须有自己的选区状态。
  /// 选区矩形（**舞台坐标**，给浮窗与蓝底用）。
  List<Rect> _selRects = const <Rect>[];

  /// 选区矩形（**纸张坐标**，给选字层的 pendingRects 用）。
  ///
  /// 两者不能混：选字层的 pendingRects 期望纸张坐标（它自己乘倍率），
  /// 而浮窗/蓝底画在弹窗 Stack 里、要舞台坐标。以前只存了一份舞台坐标就
  /// 传给 pendingRects ⟹ 蓝点画到纸外、看不见（用户 2026-11-08：
  /// 「蓝点不出现」）。
  List<Rect> _selPaperRects = const <Rect>[];

  Offset? _selAnchor;

  /// 选区末尾的**全局**坐标（浮窗挂在 Overlay 上，用全局坐标）。
  Offset? _selAnchorGlobal;

  /// 涂鸦模式（笔/橡皮）。与图片弹窗同一套交互：工具栏上点一下进/出。
  ///
  /// 用户 2026-11-08：「我根本没法调出来笔迹工具来测试，图片弹窗那边有个
  /// 小笔迹工具栏供我测试的」—— 表格弹窗缺这一条，所以涂鸦根本进不去。
  bool _inkMode = false;
  bool _eraser = false;

  /// 点中的已有标记（弹窗里「再次选中高亮」用）。
  ///
  /// 选字层自己会按它画手柄、按它报 onMarkTap —— 不需要新造控件
  /// （用户 2026-11-08：「我们的控件也能复用不用你瞎做新的」）。
  PagedMark? _selMark;

  /// 惰性选区的两个端点（拖蓝点时「不动的那一端」从这儿取）。
  PagedEnds? _selEnds;

  /// 按住门槛（与阅读页同一个对象类型）。
  ///
  /// **必须传**：选字层的 [_claims] 里，空白处认领的判据是
  /// `gesture && gate != null && !gate.armed`。不传的话 gate == null ⟹
  /// 空白处不认领 ⟹ 手势落到外层 InteractiveViewer ⟹ 选区被 _cancel 掉，
  /// 用户看到的就是「蓝框闪一下就没了、从来没有手柄」（2026-11-08）。
  final PagedHoldGate _holdGate = PagedHoldGate();

  /// 用户拖动标题栏挪出来的位置（null = 居中）。
  ///
  /// 用户 2026-11-08 第 4 点：「弹窗不支持拖拽位置」—— 弹窗挡住正文时，
  /// 光能改大小不够，还得能挪开。
  Offset? _pos;

  /// 表格纸在弹窗里的显示倍率（纸张坐标 × 它 = 局部像素）。
  ///
  /// 选字层的 _toPaper 就是 local / scale，所以这里必须给真实倍率，
  /// 否则选中的字会整体偏移。InteractiveViewer 的缩放由它自己叠在画布变换上，
  /// 这一层只负责「纸 → 屏幕」那一段（默认 1.0 = 纸按原尺寸摆）。
  double _viewScale = 1.0;
  bool _cropTransformApplied = false;

  final GlobalKey _paperKey = GlobalKey();

  /// 单页书替身只建一次：选字层内部按对象认缓存（identical(_linesFor, page)），
  /// 每次 build 新建一个会让缓存永远失效、每帧重算全部行框。
  late final _SinglePageBook _book = _SinglePageBook(_paper, widget.pageIndex);

  /// 纸在弹窗里的舞台矩形（选字层用它把局部点换成舞台点）。
  Rect _measurePaper() {
    final RenderBox? box =
        _paperKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return Rect.zero;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// 全局坐标 → 弹窗 Stack 的局部坐标。
  ///
  /// 选字层报的 anchor / 选区矩形都是**舞台（全局）**坐标，而浮窗与蓝底都画在
  /// 弹窗自己的 Stack 里。不减这一下，浮窗会整体偏移一个弹窗左上角
  /// （用户 2026-11-08 截图：浮窗跑到右下角被挡住）。
  Offset _toDialogLocal(Offset global) {
    final RenderBox? box =
        _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return global;
    return box.globalToLocal(global);
  }

  /// 弹窗内容 Stack 的锚点（浮窗/蓝底的坐标系原点）。
  final GlobalKey _stackKey = GlobalKey();

  /// 弹窗内容 Stack 的实际尺寸（浮窗夹取用）。
  Size get _stackSize {
    final RenderBox? box =
        _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return const Size(400, 300);
    return box.size;
  }

  /// 浮窗：挂在**根 Overlay** 上，高于弹窗。
  ///
  /// 用户 2026-11-08：「你不会把浮窗看成高于该类弹窗的显示设置吗？」
  /// —— 对。浮窗是「显示层」，不是弹窗内容的一部分：
  ///   · 放在弹窗 Stack 里会被弹窗裁剪 ⟹ 临近边缘直接消失；
  ///   · 挂在 Overlay 上就永远在最上层，且坐标用全局坐标（不用再换算）。
  Widget _toolbarOverlay() {
    final Offset? anchor = _selAnchorGlobal;
    if (anchor == null || _selRects.isEmpty) return const SizedBox.shrink();
    final Size screen = MediaQuery.of(context).size;
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: false,
        child: Stack(
          children: <Widget>[
            SelectionToolbar(
              anchor: anchor,
              bounds: screen,
              palette: widget.palette ?? const ReaderPalette(false),
              selectedColor: widget.selectedColor,
              selectionRect: _selRects.isEmpty
                  ? null
                  : _selRects.reduce((Rect a, Rect b) => a.expandToInclude(b)),
              onAction: (SelectionAction a) => widget.onAction?.call(a),
              onColor: (Color c) => widget.onColor?.call(c),
              onDismiss: () => setState(() {
                _selRects = const <Rect>[];
                _selAnchor = null;
                _selAnchorGlobal = null;
                _selEnds = null;
              }),
            ),
          ],
        ),
      ),
    );
  }

  /// 纸张坐标 → 全局坐标（纸的左上角 + 纸张坐标 × 倍率）。
  Offset _paperToGlobal(Offset paper) {
    final RenderBox? box =
        _paperKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return paper;
    return box.localToGlobal(paper);
  }

  @override
  void dispose() {
    // **不要在 dispose 里回传墨**：那时宿主可能正在销毁，commitGroup 会
    // 触发 _notify() → 已 dispose 的墨层重画 ⟹ 原生崩溃
    // （BEX64 / c0000409，2026-11-08 实测）。
    // 回传改在「关闭按钮 / 取消钉住」那两条显式路径上做。
    _tx.dispose();
    super.dispose();
  }

  /// 默认尺寸按当前表格 crop 加边距计算，不超过窗口的 92%。
  /// 选字、标记和墨层都使用真实页坐标；InteractiveViewer 矩阵只改变视图，
  /// cropRect 只限定可见窗口，不创建第二份排版。
  LaidOutPage get _paper => widget.laid;

  Size _defaultSize(Size window) {
    final Size paper = widget.cropRect.size;
    final double w = (paper.width + 48).clamp(320.0, window.width * 0.92);
    final double h = (paper.height + 96).clamp(240.0, window.height * 0.92);
    return Size(w, h);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_cropTransformApplied) return;
    final Size size = _size ?? _defaultSize(MediaQuery.of(context).size);
    final double sx = (size.width - 2) / widget.cropRect.width;
    final double sy = (size.height - 96) / widget.cropRect.height;
    _viewScale = math.min(1.0, math.min(sx, sy)).clamp(0.05, 1.0);
    // The source page is already translated to crop origin in _bodyInner.
    _tx.value = Matrix4.identity()..scale(_viewScale);
    _cropTransformApplied = true;
  }

  @override
  Widget build(BuildContext context) {
    final Size window = MediaQuery.of(context).size;
    final Size size = _size ?? _defaultSize(window);
    // 纸在弹窗里的真实显示倍率：视口装不下就等比缩。
    //
    // 选字层的 _toPaper 是 local / scale，所以这个值必须与实际显示倍率一致，
    // 否则选中的字整体偏移 —— 表头在纸的左上角、偏移量最小所以碰巧能中，
    // 越往下偏得越多（用户 2026-11-08 第 3 点：「表格的文字选中只能从头部
    // 选中，从中间选任意内容都是无法选中的」正是这个症状）。
    final double availW = (size.width - 2).clamp(1.0, double.infinity);
    final double availH = (size.height - 96).clamp(1.0, double.infinity);
    _viewScale = <double>[
      availW / widget.cropRect.width,
      availH / widget.cropRect.height,
      1.0,
    ].reduce((double a, double b) => a < b ? a : b).clamp(0.05, 1.0);
    final Offset pos = _pos ?? Offset.zero;
    // 浮窗挂在弹窗**外面**（同一棵树的更高层），这样它不会被弹窗裁剪。
    return Stack(
      children: <Widget>[
        Dialog(
          // **Dialog 自己必须透明**：它的 backgroundColor 会铺满整个可用区域
          // （insetPadding 以内全部），于是弹窗后面多出一大块纸色矩形
          // （用户 2026-11-08 截图实证：「拖拽弹窗后面还有个矩形框」）。
          // 纸色由里面那层 DecoratedBox 画 —— 它才是「弹窗本体」。
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(16),
          child: Transform.translate(
            offset: pos,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.background,
                  borderRadius: BorderRadius.circular(10),
                  // **不要投影**：24px 模糊 + 8px 偏移在浅色背景上就是一块灰矩形
                  // （用户 2026-11-08：「弹窗后面那块矩形你直接删了不就完了？」）。
                  // 弹窗靠边框区分层次，不靠阴影。
                  border: Border.all(
                    color: widget.handleColor.withValues(alpha: 0.25),
                  ),
                ),
                child: Stack(
                  key: _stackKey,
                  children: <Widget>[
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        _titleBar(context),
                        const Divider(height: 1),
                        Expanded(child: _cropViewer()),
                      ],
                    ),
                    // 笔迹工具栏（用户 2026-11-08：图片弹窗有、表格弹窗缺）。
                    if (widget.inkCtl != null) _inkBar(),
                    // 八条缩放热区（四角 + 四边）铺在边框上。
                    ..._resizeHandles(window),
                  ],
                ),
              ),
            ),
          ),
        ),
        _toolbarOverlay(),
      ],
    );
  }

  Widget _cropViewer() {
    return RepaintBoundary(
      key: const Key('table-source-crop-viewport'),
      child: ClipRect(
        child: InteractiveViewer(
          transformationController: _tx,
          // 与图片弹窗同一套：不把纸塞进视口约束，否则纸比视口大时
          // 缩不动、也拖不利索。
          constrained: false,
          minScale: 0.2,
          maxScale: 8.0,
          // **不能是无限画布**（用户 2026-12-01：「表格被放进无限画布的窗口里了，
          // 应该限制画布范围，按照相对比例进行限制」）。
          // 按 crop 尺寸的 25% 给一圈余量：够拖到边缘，又不会飘到看不见的地方。
          boundaryMargin: EdgeInsets.symmetric(
            horizontal: widget.cropRect.width * 0.25,
            vertical: widget.cropRect.height * 0.25,
          ),
          // 表格是源页裁切视口；空白拖动只改变viewport matrix，
          // 纸上TextItem、mark rect与ink坐标保持原样。
          panEnabled: !_inkMode,
          // **涂鸦模式下连缩放也关掉**：scaleEnabled 的识别器同样默认
          // 收任何按键，会把墨层的 pan 抢走 ⟹ 草稿在 onPanEnd 之前被
          // cancel 丢掉，用户看到的就是「涂鸦上去松手就消失」
          // （2026-11-08）。
          scaleEnabled: !_inkMode,
          child: Center(
            child: SizedBox(
              width: widget.cropRect.width,
              height: widget.cropRect.height,
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  minWidth: _paper.size.width,
                  maxWidth: _paper.size.width,
                  minHeight: _paper.size.height,
                  maxHeight: _paper.size.height,
                  child: Transform.translate(
                    offset: Offset(-widget.cropRect.left, -widget.cropRect.top),
                    child: SizedBox(
                      key: _paperKey,
                      width: _paper.size.width,
                      height: _paper.size.height,
                      child: Stack(
                        children: <Widget>[
                          // 表格本体（导出 PNG 抓的就是这一层）
                          Positioned.fill(
                            child: RepaintBoundary(
                              key: _captureKey,
                              child: CustomPaint(
                                painter: _TableStandalonePainter(
                                  laid: widget.laid,
                                  background: widget.background,
                                  colors: widget.colors,
                                  scale: 1.0,
                                  realPage: widget.realPage,
                                ),
                              ),
                            ),
                          ),
                          // 选字层：与阅读页**同一个组件**（AGENTS §4：不许照抄
                          // 第二份）。它只认 LaidOutPage + scale，所以给一个
                          // 单页书替身就能原样跑起来 —— 选字、浮窗、笔记全通。
                          // 选字层：涂鸦模式下让开（与阅读页同一条互斥）。
                          if (widget.onSelected != null &&
                              !widget.inkMode &&
                              !_inkMode)
                            Positioned.fill(
                              child: PagedPaperSelectionLayer(
                                // 表格独立弹窗与阅读页同一套选字：触摸/笔长按选词。
                                wordLongPress: true,
                                book: _book,
                                // 选字层内部按 pageIndex 认页（日志、标记段、
                                // 抓手都读它）。给 0 会让日志与标记段都记成
                                // 第 0 页 —— 高亮因此落到第一页
                                // （用户 2026-11-08：「高亮也不在正文里显示」）。
                                pageIndex: widget.pageIndex,
                                scale: 1.0,
                                measurePaper: _measurePaper,
                                selectedColor: widget.selectedColor,
                                // 弹窗自己的选区状态：惰性蓝底 + 浮窗都留在
                                // 弹窗里（不再交给宿主，那会把浮窗挂到阅读页）。
                                onSelected:
                                    (
                                      PagedSelection s,
                                      List<Rect> rects,
                                      Offset anchor, {
                                      bool additive = false,
                                    }) {
                                      setState(() {
                                        _selRects = rects;
                                        _selPaperRects = s.rects;
                                        // **锚点要换成弹窗 Stack 的局部坐标**。
                                        //
                                        // 选字层给的 anchor 是**舞台（全局）**坐标
                                        // （pagedRectsBounds(stage).bottomRight），
                                        // 而 SelectionToolbar 的 anchor 要的是它所在
                                        // Stack 的局部坐标。直接用会让浮窗整体偏移
                                        // 一个弹窗左上角 —— 用户截图里浮窗跑到右下角
                                        // 被挡住正是这个（2026-11-08）。
                                        _selAnchor = _toDialogLocal(anchor);
                                        _selAnchorGlobal = anchor;
                                        // 端点也要记：拖蓝点时「不动的那一端」
                                        // 从这儿取（不记的话拖了会回弹）。
                                        _selEnds = PagedEnds(
                                          from: s.hits.isEmpty
                                              ? null
                                              : s.hits.first,
                                          to: s.hits.isEmpty
                                              ? null
                                              : s.hits.last,
                                        );
                                      });
                                      // 返回的cell identity用于选择层反馈；source-page
                                      // 标记端点仍按block/character anchor保存。
                                      final Set<(int, int)> cells =
                                          _cellsOfSelection(s);
                                      widget.onSelected!(
                                        s,
                                        rects,
                                        anchor,
                                        additive: additive,
                                        cells: cells,
                                      );
                                    },
                                // 点纸面空白 = 放弃这一轮选区。
                                onTap: () => setState(() {
                                  _selRects = const <Rect>[];
                                  _selAnchor = null;
                                  _selEnds = null;
                                }),
                                // **惰性态与抓手**：这两样都是本层自己的参数，
                                // 不需要接宿主 —— 传进去就有（用户 2026-11-08：
                                // 「弹窗里选字没有惰性态和手柄，但浮窗正常出现」）。
                                // pendingRects 非空 ⟹ 蓝底常驻 + 一对蓝点可拖。
                                holdGate: _holdGate,
                                pendingRects: _selPaperRects,
                                pendingEnds: _selEnds,
                                // **必须与阅读页同一个颜色**（c.accent）。
                                // 以前传 selectedColor（蓝），阅读页是 accent（琥珀）
                                // ⟹ 用户看到的「颜色都不一样」（2026-11-08）。
                                handleColor: widget.handleColor,
                                handlePaper: widget.handlePaper,
                                marks: widget.marks,
                                // 点已有标记 = 选中它（弹窗自己管，不交给宿主：
                                // 宿主的锚点要量阅读页的纸矩形，弹窗里量不到）。
                                selectedMark: _selMark,
                                onMarkTap: (PagedMark m, int page) {
                                  setState(() {
                                    _selMark = m;
                                    _selRects = const <Rect>[];
                                    _selPaperRects = const <Rect>[];
                                    _selEnds = null;
                                  });
                                  widget.onMarkTap?.call(m, page);
                                },
                                onMarkTapOutside: () {
                                  setState(() => _selMark = null);
                                  widget.onMarkTapOutside?.call();
                                },
                                // **点笔记外任意地方都退出**（约定好的语义）。
                                //
                                // 阅读页走的就是这条：选字层在按下那一刻报
                                // PagedPressTarget，宿主判「按在谁身上」决定收不收。
                                // 我上一版加了个垫底 GestureDetector —— 它被表格
                                // 盖住，点表格区域根本收不到（用户 2026-11-08：
                                // 「这个退出模式之前不是说好了点击除此笔记外的
                                // 任意地方都可以退出吗」）。
                                onPress:
                                    (
                                      PagedPressTarget t,
                                      int page, {
                                      required bool primary,
                                    }) {
                                      if (!primary) return;
                                      // 按在蓝点/选区/标记上：不收（那是在操作它）。
                                      if (t == PagedPressTarget.handle ||
                                          t == PagedPressTarget.selection ||
                                          t == PagedPressTarget.mark) {
                                        return;
                                      }
                                      // 空白：收掉惰性选区与选中态。
                                      if (_selRects.isEmpty &&
                                          _selMark == null) {
                                        return;
                                      }
                                      setState(() {
                                        _selRects = const <Rect>[];
                                        _selPaperRects = const <Rect>[];
                                        _selEnds = null;
                                        _selAnchor = null;
                                        _selAnchorGlobal = null;
                                        _selMark = null;
                                      });
                                    },
                                // 拖蓝点改边界：落回弹窗自己的选区。
                                onLazyEdgeChanged:
                                    (
                                      PagedMarkHandle handle,
                                      List<Rect> paperRects,
                                      String text,
                                      PagedTextHit from,
                                      PagedTextHit to,
                                    ) {
                                      setState(() {
                                        _selPaperRects = paperRects;
                                        _selRects = <Rect>[
                                          for (final Rect r in paperRects)
                                            Rect.fromPoints(
                                              _toDialogLocal(
                                                _paperToGlobal(r.topLeft),
                                              ),
                                              _toDialogLocal(
                                                _paperToGlobal(r.bottomRight),
                                              ),
                                            ),
                                        ];
                                        _selEnds = PagedEnds(
                                          from: from,
                                          to: to,
                                        );
                                      });
                                    },
                              ),
                            ),
                          // **墨层**：涂鸦（用户 2026-11-08：「这个表格弹窗
                          // 还可以支持涂鸦」）。
                          //
                          // 与阅读页同一组件和source-page identity；crop/zoom只改视图，
                          // 墨迹坐标仍是正文源页坐标。
                          if (widget.inkCtl != null)
                            Positioned.fill(
                              child: PagedInkLayer(
                                controller: widget.inkCtl!,
                                // 使用真实source-page identity；视口变换由RenderBox反解，
                                // 落笔点与正文墨迹使用同一纸张坐标。
                                pageIndex: widget.pageIndex,
                                pane: widget.inkPane,
                                scale: 1.0,
                                bookKey: widget.inkBookKey,
                                inkColor: widget.inkColor,
                                invertBW: widget.invertBW,
                                accent: widget.handleColor,
                                penWidth: widget.inkWidth,
                                eraserRadius: widget.inkEraserRadius,
                                // **互斥**：只有涂鸦模式才收指针事件。
                                // 空集合 = 本层一个事件都不收（但仍在命中链上，
                                // 不挡外层手势）—— 与阅读页同一条规则。
                                pointerDevices: _inkMode
                                    ? const <PointerDeviceKind>{
                                        PointerDeviceKind.mouse,
                                        PointerDeviceKind.stylus,
                                        PointerDeviceKind.invertedStylus,
                                        PointerDeviceKind.touch,
                                      }
                                    : const <PointerDeviceKind>{},
                              ),
                            ),
                          // **标记层**：高亮/下划线/波浪要画出来。
                          //
                          // 用户 2026-11-08：「试图高亮后，高亮没有显示在任何
                          // 地方」—— 高亮确实落进了笔记（笔记栏跳转正确），
                          // 但弹窗从来没画过标记层（阅读页那层在宿主那边）。
                          if (widget.marks.isNotEmpty)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: PagedMarkPainter(
                                    marks: widget.marks,
                                    page: widget.pageIndex,
                                    scale: 1.0,
                                    fallbackColor: widget.selectedColor,
                                    lineInsetPx: kPagedLineInsetLegacyPx,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 笔迹工具栏（与图片弹窗同一个交互：笔 / 橡皮 / 颜色 / 粗细）。
  Widget _inkBar() {
    final ReaderPalette p = widget.palette ?? const ReaderPalette(false);
    return Positioned(
      left: 12,
      top: 44,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: p.panel,
              border: Border.all(color: p.line),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _inkBtn(
                  key: const Key('table-ink-pen'),
                  palette: p,
                  icon: Icons.edit,
                  label: '涂鸦：笔',
                  active: _inkMode && !_eraser,
                  onPressed: () => _toggleInk(eraser: false),
                ),
                _inkBtn(
                  key: const Key('table-ink-eraser'),
                  palette: p,
                  icon: Icons.cleaning_services,
                  label: '橡皮：按半径擦',
                  active: _inkMode && _eraser,
                  onPressed: () => _toggleInk(eraser: true),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 选区覆盖到的单元格集合，按当前 source-page TextItem 的 row/col identity 得出。
  Set<(int, int)> _cellsOfSelection(PagedSelection s) {
    final Set<(int, int)> cells = <(int, int)>{};
    final List<PageItem> items = _paper.items;
    if (s.hits.length < 2) return cells;
    final PagedTextHit a = s.hits.first;
    final PagedTextHit b = s.hits.last;
    final int lo = a.itemIndex <= b.itemIndex ? a.itemIndex : b.itemIndex;
    final int hi = a.itemIndex <= b.itemIndex ? b.itemIndex : a.itemIndex;
    for (var i = lo; i <= hi && i < items.length; i++) {
      final PageItem it = items[i];
      if (it is! TextItem || it.cellRow == null || it.cellCol == null) continue;
      if (lo == hi) {
        cells.add((it.cellRow!, it.cellCol!));
        continue;
      }
      final int start = i == lo
          ? (a.itemIndex == lo ? a.charOffset : b.charOffset)
          : 0;
      final int end = i == hi
          ? (a.itemIndex == hi ? a.charOffset : b.charOffset)
          : it.text.length;
      if (end > start) cells.add((it.cellRow!, it.cellCol!));
    }
    return cells;
  }

  /// 把涂鸦模式同步到 InkController —— **这一步漏了就等于没进涂鸦**。
  ///
  /// 与图片弹窗的 _syncInk 逐字同构：墨层只认 controller 的 tool/enabled，
  /// 光把弹窗自己的 _inkMode 置 true 是不够的。
  /// 日志实证（2026-11-08）：INKMODE on=true 但 tool=select enabled=false
  /// ⟹ 墨层根本不产墨 ⟹ 用户看到「笔迹上去松手就消失」。
  void _syncInk() {
    final InkController? c = widget.inkCtl;
    if (c == null) return;
    c.enabled = _inkMode;
    c.tool = _inkMode ? (_eraser ? InkTool.eraser : InkTool.pen) : InkTool.pen;
    c.inkColor = widget.inkColor;
  }

  void _toggleInk({required bool eraser}) {
    setState(() {
      if (_inkMode && _eraser == eraser) {
        _inkMode = false;
      } else {
        _inkMode = true;
        _eraser = eraser;
      }
    });
    // **在 setState 外面同步 controller**：_syncInk 会 notifyListeners()，
    // 监听者（墨层）收到后自己 setState —— 在 setState 回调里做这件事等于
    // 「build 期间 setState」，轻则异常重则原生崩溃。
    _syncInk();
    // 探针：涂鸦模式切换（排查「笔迹上去松手就消失」）。
    Log.instance.info(
      'table',
      'INKMODE on=$_inkMode eraser=$_eraser '
          'tool=${widget.inkCtl?.effectiveTool.name} '
          'enabled=${widget.inkCtl?.enabled}',
    );
  }

  Widget _inkBtn({
    required Key key,
    required ReaderPalette palette,
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      key: key,
      tooltip: label,
      iconSize: 16,
      visualDensity: VisualDensity.compact,
      color: active ? palette.accent : palette.muted,
      onPressed: onPressed,
      icon: Icon(icon),
    );
  }

  /// 弹窗的墨色：优先用宿主给的（跟随主题），否则按背景亮度自动选。
  Color get _ink =>
      widget.ink ??
      (widget.background.computeLuminance() > 0.5
          ? const Color(0xFF1F1F1F)
          : const Color(0xFFEDEDED));

  Widget _titleBar(BuildContext context) {
    return GestureDetector(
      // 拖标题栏挪窗口（用户 2026-11-08 第 4 点）。
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (DragUpdateDetails d) {
        setState(() {
          final Offset cur = _pos ?? Offset.zero;
          _pos = cur + d.delta;
        });
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.move,
        child: IconTheme(
          data: IconThemeData(color: _ink),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 4),
            child: Row(
              children: <Widget>[
                Icon(Icons.table_chart_outlined, size: 15, color: _ink),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '表格（放大视图 · 可缩放拖动）',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: _ink,
                    ),
                  ),
                ),
                // 复制整表（TSV，粘进 Excel/Sheets 直接成表）
                IconButton(
                  key: const Key('table-standalone-copy'),
                  tooltip: '复制整表（制表符分隔，可直接粘进表格软件）',
                  iconSize: 17,
                  onPressed: _copyTable,
                  icon: const Icon(Icons.copy_all),
                ),
                // 转成图片（PNG 进剪贴板）
                IconButton(
                  key: const Key('table-standalone-image'),
                  tooltip: '复制为图片（PNG）',
                  iconSize: 17,
                  onPressed: widget.copyImage == null ? null : _copyAsImage,
                  icon: const Icon(Icons.image_outlined),
                ),
                // 打印
                IconButton(
                  key: const Key('table-standalone-print'),
                  tooltip: '打印这张表',
                  iconSize: 17,
                  onPressed: widget.onPrint == null ? null : _print,
                  icon: const Icon(Icons.print_outlined),
                ),
                // 钉住：变成非模态浮窗，可拖到一边边看边标记正文。
                if (widget.onPin != null)
                  IconButton(
                    key: const Key('table-standalone-pin'),
                    tooltip: '钉住（变成浮窗，可拖到一边边看边标记）',
                    iconSize: 17,
                    onPressed: () {
                      // 当前弹窗左上角的全局坐标 —— 浮窗从这儿开始，位置不跳。
                      final RenderBox? box =
                          _stackKey.currentContext?.findRenderObject()
                              as RenderBox?;
                      final Offset at = box == null
                          ? const Offset(80, 80)
                          : box.localToGlobal(Offset.zero);
                      widget.onPin!(at);
                    },
                    icon: const Icon(Icons.push_pin_outlined),
                  ),
                IconButton(
                  key: const Key('table-standalone-close'),
                  tooltip: '关闭（ESC）',
                  iconSize: 18,
                  // 关窗前先把墨回传（dispose 里不能做：那时宿主可能正在销毁）。
                  onPressed: () {
                    Navigator.of(context).maybePop();
                  },
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 右下角调大小抓手（用户 2026-11-08：弹窗要能缩小，不然遮挡正文）。
  /// 四边 + 四角经典缩放（用户 2026-11-08 第 5 点）。
  ///
  /// 八条热区贴在边框上（宽 6，角上 14×14 优先）：角同时改宽高，边只改一维。
  /// 位置用 alignment 表示，拖到哪边就往哪边长 —— 与 Windows 窗口同款语义。
  List<Widget> _resizeHandles(Size window) {
    // 热区：**整条边**都是判定区（用户 2026-11-08 第 2 点：「八向其中的四边
    // 为什么只能是中间那一小块可以调整？不是整条边都是判定区吗？」）。
    //
    // 上一版用 Align + SizedBox(12,12) —— 那只在边的**中点**放了一个 12px 的
    // 小方块，边两端完全点不到。现在边用 Positioned 拉满整条（只留 20px 给
    // 角，避免与角抢），角用 20×20 方块。
    Widget grip({
      required Alignment align,
      required MouseCursor cursor,
      required bool dw,
      required bool dh,
      required bool negDx,
      required bool negDy,
      double w = 12,
      double h = 12,
    }) {
      return Align(
        alignment: align,
        child: MouseRegion(
          cursor: cursor,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (DragUpdateDetails d) {
              final Size cur = _size ?? _defaultSize(window);
              setState(() {
                _size = Size(
                  (cur.width + (dw ? (negDx ? -d.delta.dx : d.delta.dx) : 0))
                      .clamp(320.0, window.width * 0.92),
                  (cur.height + (dh ? (negDy ? -d.delta.dy : d.delta.dy) : 0))
                      .clamp(240.0, window.height * 0.92),
                );
              });
            },
            child: SizedBox(width: w, height: h),
          ),
        ),
      );
    }

    // 整条边：横向拉满（左右各让 20 给角），纵向 12。
    Widget edgeH({
      required bool top,
      required MouseCursor cursor,
      required bool negDy,
    }) {
      return Positioned(
        left: 20,
        right: 20,
        top: top ? 0 : null,
        bottom: top ? null : 0,
        height: 12,
        child: MouseRegion(
          cursor: cursor,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (DragUpdateDetails d) {
              final Size cur = _size ?? _defaultSize(window);
              setState(() {
                _size = Size(
                  cur.width,
                  (cur.height + (negDy ? -d.delta.dy : d.delta.dy)).clamp(
                    240.0,
                    window.height * 0.92,
                  ),
                );
              });
            },
          ),
        ),
      );
    }

    // 整条边：纵向拉满（上下各让 20 给角），横向 12。
    Widget edgeV({
      required bool left,
      required MouseCursor cursor,
      required bool negDx,
    }) {
      return Positioned(
        top: 20,
        bottom: 20,
        left: left ? 0 : null,
        right: left ? null : 0,
        width: 12,
        child: MouseRegion(
          cursor: cursor,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (DragUpdateDetails d) {
              final Size cur = _size ?? _defaultSize(window);
              setState(() {
                _size = Size(
                  (cur.width + (negDx ? -d.delta.dx : d.delta.dx)).clamp(
                    320.0,
                    window.width * 0.92,
                  ),
                  cur.height,
                );
              });
            },
          ),
        ),
      );
    }

    return <Widget>[
      // 四边先加（整条拉满），四角后加 ⟹ 角压在边上面，角优先命中。
      edgeH(top: true, cursor: SystemMouseCursors.resizeUpDown, negDy: true),
      edgeH(top: false, cursor: SystemMouseCursors.resizeUpDown, negDy: false),
      edgeV(
        left: true,
        cursor: SystemMouseCursors.resizeLeftRight,
        negDx: true,
      ),
      edgeV(
        left: false,
        cursor: SystemMouseCursors.resizeLeftRight,
        negDx: false,
      ),
      // 四角 20×20
      grip(
        align: Alignment.topLeft,
        cursor: SystemMouseCursors.resizeUpLeft,
        dw: true,
        dh: true,
        negDx: true,
        negDy: true,
        w: 20,
        h: 20,
      ),
      grip(
        align: Alignment.topRight,
        cursor: SystemMouseCursors.resizeUpRight,
        dw: true,
        dh: true,
        negDx: false,
        negDy: true,
        w: 20,
        h: 20,
      ),
      grip(
        align: Alignment.bottomLeft,
        cursor: SystemMouseCursors.resizeDownLeft,
        dw: true,
        dh: true,
        negDx: true,
        negDy: false,
        w: 20,
        h: 20,
      ),
      grip(
        align: Alignment.bottomRight,
        cursor: SystemMouseCursors.resizeDownRight,
        dw: true,
        dh: true,
        negDx: false,
        negDy: false,
        w: 20,
        h: 20,
      ),
    ];
  }

  // ── 三个动作 ──────────────────────────────────────────────────────────

  /// 复制整表：CF_HTML 保留表格，纯文本形态用 TSV。
  Future<void> _copyTable() async {
    final String plain = plainTextFromTableData(widget.table);
    if (plain.isEmpty) return;
    final String html = htmlFromTableData(widget.table);
    if (!writeRichClipboard(fragmentHtml: html, plain: plain)) {
      await Clipboard.setData(ClipboardData(text: plain));
    }
  }

  /// 转成图片：把 RepaintBoundary 渲成 PNG 交给宿主（与「复制图片」同一条通道）。
  Future<void> _copyAsImage() async {
    final Uint8List? png = await _capturePng(2.0);
    if (png == null) return;
    await widget.copyImage!(png);
  }

  /// 打印：把表格渲成 PNG 交给宿主（宿主写临时文件 + 交系统默认程序打开）。
  Future<void> _print() async {
    final Uint8List? png = await _capturePng(3.0);
    if (png == null) return;
    await widget.onPrint!(png);
  }

  /// 导出 PNG：**恒白底**（用户 2026-11-08 第 2 点：「截图不是像图片那样的白底，
  /// 而且还会根据主题变化导出的图片底色也跟着变化」）。
  ///
  /// 为什么不能直接 toImage：RepaintBoundary 抓的是屏幕上那份像素，而弹窗底色
  /// 跟主题走（深色主题下是深纸色）⟹ 导出的图底色也跟着变。这里改成**自己画
  /// 一张白底**，再把表格内容画上去 —— 与主题彻底脱钩。
  Future<Uint8List?> _capturePng(double ratio) async {
    final Size paper = Size(widget.laid.size.width, widget.laid.size.height);
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final Canvas canvas = Canvas(rec);
    canvas.scale(ratio);
    // 白底（不是主题纸色）
    canvas.drawRect(
      Rect.fromLTWH(0, 0, paper.width, paper.height),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    // 表格内容：与屏幕同一条绘制路径，但**先把文字换成浅色一套**。
    //
    // 只传 colors 不够 —— paintLaidOutPage 的 colors 只影响矢量图与列表符号，
    // 正文颜色是排版时烤进 TextPainter 的（深色主题下是浅灰，画在白底上等于
    // 隐形，用户 2026-11-08 第 1 点）。recolorPage 走 withColors 那条路换色。
    paintLaidOutPage(
      canvas,
      recolorPage(widget.laid, _exportColors),
      colors: _exportColors,
    );
    final ui.Picture pic = rec.endRecording();
    final ui.Image img = await pic.toImage(
      (paper.width * ratio).round(),
      (paper.height * ratio).round(),
    );
    pic.dispose();
    final ByteData? data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return data?.buffer.asUint8List();
  }

  /// 导出用的配色：恒浅色（白底黑字），与当前主题无关。
  static const LayoutColors _exportColors = LayoutColors(
    text: Color(0xFF000000),
    muted: Color(0xFF666666),
    link: Color(0xFF0000FF),
    codeBackground: Color(0xFFEEEEEE),
    rule: Color(0xFFCCCCCC),
    quoteBar: Color(0xFF999999),
    paper: Color(0xFFFFFFFF),
    imageDim: 0,
  );
}

class _TableStandalonePainter extends CustomPainter {
  const _TableStandalonePainter({
    required this.laid,
    required this.background,
    this.colors,
    this.scale = 1.0,
    this.realPage,
  });

  final LaidOutPage laid;
  final Color background;

  /// 与阅读页同一个主题配色：表头派生底色、网格线、列表符号都按它算。
  /// null = 用 paintLaidOutPage 的默认值（导出白底那条路）。
  final LayoutColors? colors;

  /// **放大镜**：给了就画这一页（真实排版），否则画重排的表格。
  ///
  /// 用户 2026-11-08：「这个窗口就是个放大镜懂吗？拆分视图的那个逻辑」——
  /// 画真实页 ⟹ 选字/高亮/涂鸦全用同一套纸张坐标，不需要任何映射。
  final LaidOutPage? realPage;

  /// 纸的显示倍率（与选字层的 scale 同一个值）。
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()..color = background,
    );
    // 绘制、选择、marks与ink使用同一份真实LaidOutPage；crop/zoom只变视口矩阵。
    canvas.save();
    canvas.scale(scale);
    paintLaidOutPage(canvas, laid, colors: colors);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TableStandalonePainter old) =>
      !identical(old.laid, laid) ||
      !identical(old.realPage, realPage) ||
      old.background != background ||
      old.colors != colors ||
      old.scale != scale;
}

/// 右下角调大小抓手的斜纹（三条 45° 短线，与 Windows 窗口角同款语义）。
class _ResizeGripPainter extends CustomPainter {
  const _ResizeGripPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint p = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    // 三条从右下往左上排的短线
    for (int i = 0; i < 3; i++) {
      final double off = 6.0 + i * 5.0;
      canvas.drawLine(
        Offset(size.width - off, size.height - 4),
        Offset(size.width - 4, size.height - off),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_ResizeGripPainter old) => old.color != color;
}

/// 弹窗里的惰性选区蓝底（松手后仍然可见）。
///
/// 用户 2026-11-08 第 4 点：「弹窗选字没有惰性态也没有抓手没有浮窗。选中后
/// 闪一下就没了」—— 阅读页那套蓝底由宿主的 PagedMarkPainter 画，弹窗里没有
/// 那一层，所以必须自己画。

/// 钉住的表格浮窗：**非模态**、可拖、不吃正文的指针事件。
///
/// 用户 2026-11-08：「栏目上给一个 pin 图标把它 pin 住然后拖到一边不碍事的
/// 地方边看边继续阅读做正文标记的」。
///
/// 与模态弹窗的区别只有两点：
///   · 没有全屏遮罩 ⟹ 正文照常可交互（能一边看一边选字/高亮）；
///   · 标题栏拖动改的是 Overlay 里的位置，不是弹窗内的 Transform。
/// 内容渲染、选字、标记、涂鸦全部复用同一批组件。
/// 钉住的表格浮窗：**非模态**、可拖、可缩放，不挡正文的指针事件。
///
/// 用户 2026-11-08：「这个弹窗我是想留着的，栏目上给一个 pin 图标把它 pin 住
/// 然后拖到一边不碍事的地方边看边继续阅读做正文标记的」，并且指出第一版
/// 「退不出钉的模式、显示不完整、缩放也缩放不了、也没法拖拽页面」。
///
/// 与模态弹窗的区别：
///   · 没有全屏遮罩 ⟹ 正文照常可交互（能一边看一边选字/高亮）；
///   · 尺寸按表格比例自适应（不是写死的 520×380）；
///   · InteractiveViewer 全开（可缩放可平移，与看图窗同一套手感）；
///   · 标题栏有「取消钉住」按钮 —— 点了回到模态弹窗。
/// **任意页面的钉住浮窗**（表格 / 图片共用）。
///
/// 用户 2026-11-24：「泛化用一套」。
///
/// 早先叫 `PinnedTableWindow`，只服务表格；图片浮窗另写了一套 `_NotePopupCard`，
/// 于是涂鸦、归正视图、Ctrl+滚轮这些能力只有表格有。
///
/// 现在：参数 `laid` 本来就是 `LaidOutPage`（通用），只把**标题与图标**参数化，
/// 图片浮窗传自己的即可。
class PinnedPageWindow extends StatefulWidget {
  const PinnedPageWindow({
    super.key,
    required this.paper,
    this.laid,
    this.cropRect,
    this.content,
    this.scrollable = false,
    this.inkPage = 0,
    this.title = '表格',
    this.icon = Icons.table_chart_outlined,
    required this.background,
    required this.ink,
    this.colors,
    required this.palette,
    required this.pageIndex,
    required this.marks,
    required this.selectedColor,
    required this.handleColor,
    required this.handlePaper,
    required this.inkCtl,
    required this.inkPane,
    required this.inkBookKey,
    required this.inkColor,
    required this.inkWidth,
    required this.inkEraserRadius,
    required this.onMove,
    required this.onClose,
    this.pinned = false,
    this.onPinToggle,
    this.onSizeChanged,
    this.showInkTools = false,
    this.onJump,
    this.notePopupFontSize,
    this.onNotePopupFontStep,
  });

  /// 纸的尺寸（表格 = `laid.size`，图片 = 图片显示尺寸）。
  ///
  /// 用户 2026-11-24：「泛化用一套」。外壳只需要知道「纸多大」就能算
  /// 整页显示与边界；内容由 [content] 或 [laid] 提供。
  final Size paper;

  /// 要画的页（表格走这条；图片为 null）。
  final LaidOutPage? laid;
  final Rect? cropRect;

  /// **内容区**（null = 默认画 `laid`，表格走这条）。
  ///
  /// 用户 2026-11-24：「泛化用一套」。外壳（标题条、拖动、缩放、归正视图、
  /// Ctrl+滚轮、点外关闭）只有一份；内容由调用方注入。
  final Widget? content;

  /// **内容是否自己滚动**（图片浮窗 = true，表格 = false）。
  ///
  /// 表格是「一整页纸」，靠 `InteractiveViewer` 缩放看全；图片浮窗是
  /// 「图 + 长文字」，文字要能滚。外壳（标题条/拖动/缩放窗口/归正视图/
  /// Ctrl+滚轮/点外关闭）仍然只有一份。
  final bool scrollable;

  /// 墨迹页号（表格 / 注释各一套，笔迹不能混栈）。
  final int inkPage;

  /// 标题条文案（表格 / 图片各传各的）。
  final String title;

  /// 标题条图标。
  final IconData icon;

  final Color background;
  final Color? ink;

  /// 阅读页同一套主题色：表格表头底色/网格线由它派生。
  final LayoutColors? colors;
  final ReaderPalette palette;
  final int pageIndex;
  final List<PagedMark> marks;
  final Color selectedColor;
  final Color handleColor;
  final Color? handlePaper;
  final InkController? inkCtl;
  final int inkPane;
  final String inkBookKey;
  final Color inkColor;
  final double inkWidth;
  final double inkEraserRadius;
  final void Function(Offset delta) onMove;
  final VoidCallback onClose;

  /// 是否已钉住。**未钉住时点浮窗外任意处就关闭**；钉住后才「不被点走」。
  ///
  /// 用户 2026-12-01：「它应该是浮窗形态而不是默认pin住的，点击其他地方浮窗会
  /// 消失，pin住后不会消失」。
  final bool pinned;

  /// 切换钉住。null = 不显示钉住按钮（例如纯看图无浮窗语义的场合）。
  final VoidCallback? onPinToggle;

  /// 尺寸变化时上报一次（宿主用它算「点内/点外」，不需要每帧量 RenderBox）。
  final void Function(Size size)? onSizeChanged;

  /// 是否允许出现墨迹工具（笔/橡皮）。
  ///
  /// **默认 false**：注释浮窗是只读阅读用，不要笔和橡皮（用户 2026-12-01：
  /// 「这个浮窗怎么还有笔和橡皮啊？我不是让你删掉了吗？」）。只有表格浮窗
  /// 显式传 true —— 「传了个 controller 就冒出工具」这种隐式规则就是上次的坑。
  final bool showInkTools;

  /// 跳到这张表在书里的位置（用户 2026-11-24：「你没加入那个跳转到对应位置的
  /// 按钮」）。null = 不显示按钮（模态弹窗那条路不需要）。
  final VoidCallback? onJump;
  final double? notePopupFontSize;
  final void Function(double delta)? onNotePopupFontStep;

  @override
  State<PinnedPageWindow> createState() => _PinnedPageWindowState();
}

class _PinnedPageWindowState extends State<PinnedPageWindow> {
  final TransformationController _tx = TransformationController();

  /// 浮窗尺寸（用户可拖角改）。null = 按表格比例自适应。
  Size? _size;

  /// 上一次上报给宿主的尺寸（避免每帧回调）。
  Size? _reportedSize;

  bool _inkMode = false;
  bool _eraser = false;

  /// 把涂鸦模式同步到InkController，墨迹直接落到当前正文页。
  void _syncInk() {
    final InkController? c = widget.inkCtl;
    if (c == null) return;
    c.enabled = _inkMode;
    c.tool = _inkMode ? (_eraser ? InkTool.eraser : InkTool.pen) : InkTool.pen;
    c.inkColor = widget.inkColor;
  }

  @override
  void dispose() {
    // 同模态弹窗：dispose 里不回传墨（宿主可能正在销毁）。
    _tx.dispose();
    super.dispose();
  }

  /// 自适应尺寸：保持表格比例，长边不超过 620。
  Size _defaultSize() {
    final Size paper = Size(widget.paper.width, widget.paper.height);
    if (paper.width <= 0 || paper.height <= 0) return const Size(560, 380);
    const double kMaxW = 620;
    const double kMaxH = 520;
    double w = paper.width;
    double h = paper.height;
    final double kw = kMaxW / w;
    final double kh = kMaxH / h;
    final double k = kw < kh ? kw : kh;
    if (k < 1) {
      w *= k;
      h *= k;
    }
    return Size(w + 2, h + 44); // +44 = 标题栏
  }

  @override
  Widget build(BuildContext context) {
    final Color inkColor = widget.ink ?? const Color(0xFF1F1F1F);
    final Size size = _size ?? _defaultSize();
    // 尺寸变了才通知一次（宿主算「点内/点外」用，不在按下热路径量 RenderBox）。
    if (widget.onSizeChanged != null && _reportedSize != size) {
      _reportedSize = size;
      final void Function(Size)? cb = widget.onSizeChanged;
      WidgetsBinding.instance.addPostFrameCallback((_) => cb?.call(size));
    }
    return Listener(
      // **Ctrl+滚轮缩放**（用户 2026-11-24：「缩放的时候应该是 ctrl+滚轮」）。
      //
      // 与阅读器正文同一条交互：Ctrl 按下时滚轮改缩放，否则不拦（让上层滚）。
      onPointerSignal: (PointerSignalEvent e) {
        if (e is! PointerScrollEvent) return;
        if (!HardwareKeyboard.instance.isControlPressed) return;
        // **改 `InteractiveViewer` 的矩阵**，不是自己存一个倍率 ——
        // 那个 IV 才是真正管缩放的那一层（`_tx` 是它的控制器）。
        final double f = e.scrollDelta.dy > 0 ? 1 / 1.1 : 1.1;
        final Matrix4 m = _tx.value.clone();
        final double cur = m.getMaxScaleOnAxis();
        final double next = (cur * f).clamp(0.2, 8.0);
        if ((next - cur).abs() < 0.001) return;
        // 以指针位置为锚点缩放（与阅读器正文同一条手感）。
        final Offset local = e.localPosition;
        m
          ..translate(local.dx, local.dy)
          ..scale(next / cur)
          ..translate(-local.dx, -local.dy);
        _tx.value = m;
      },
      child: Material(
        type: MaterialType.transparency,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: widget.background,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: widget.handleColor.withValues(alpha: 0.35),
              ),
            ),
            // **右下角手柄用 Stack 浮着**（用户 2026-11-24：「右下角没法用了不能
            // 缩放窗口了」）。
            //
            // 早先把 `_resizeGrip()` 放在 `Column` 里当 `Expanded` 的兄弟 ——
            // `Expanded` 吃掉全部剩余高度 ⟹ 手柄高度 0 ⟹ 拖不到。
            // 与注释浮窗当初那个 bug 完全同型。
            child: Stack(
              children: <Widget>[
                Column(
                  children: <Widget>[
                    _titleBar(inkColor),
                    const Divider(height: 1),
                    Expanded(child: _body()),
                  ],
                ),
                Positioned(right: 0, bottom: 0, child: _resizeGrip()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleBar(Color inkColor) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (DragUpdateDetails d) => widget.onMove(d.delta),
      child: MouseRegion(
        cursor: SystemMouseCursors.move,
        child: IconTheme(
          data: IconThemeData(color: inkColor),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 2, 2),
            child: Row(
              children: <Widget>[
                Icon(widget.icon, size: 14, color: inkColor),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${widget.title}（${widget.pinned ? '已钉住' : '未钉住'} · 可拖 · 可缩放）',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: inkColor,
                    ),
                  ),
                ),
                if (widget.onNotePopupFontStep != null) ...<Widget>[
                  IconButton(
                    key: const Key('note-popup-font-smaller'),
                    tooltip:
                        '注释字号减小 (${widget.notePopupFontSize?.toStringAsFixed(1) ?? ''})',
                    iconSize: 15,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.text_decrease),
                    onPressed: () => widget.onNotePopupFontStep!(-1),
                  ),
                  IconButton(
                    key: const Key('note-popup-font-larger'),
                    tooltip: '注释字号增大',
                    iconSize: 15,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.text_increase),
                    onPressed: () => widget.onNotePopupFontStep!(1),
                  ),
                ],
                // **归正视图 = 整页显示**（用户 2026-11-24：「你的归正视图不应该是
                // 显示所有表格吗？就像 PDF 整页显示那样的视图」）。
                //
                // 早先 `_tx.value = Matrix4.identity()` 只是把倍率重置成 1:1 ——
                // 表格比窗口大时仍然看不全。现在按「纸完整塞进视口」算倍率。
                IconButton(
                  key: const Key('pinned-table-reset'),
                  tooltip: '整页显示',
                  iconSize: 15,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.fit_screen_outlined),
                  onPressed: _fitToView,
                ),
                // **跳到这张表在书里的位置**（用户 2026-11-24：「你没加入那个
                // 跳转到对应位置的按钮」）。
                if (widget.onJump != null)
                  IconButton(
                    key: const Key('pinned-table-jump'),
                    tooltip: '跳到表格位置',
                    iconSize: 15,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.arrow_outward),
                    onPressed: widget.onJump,
                  ),
                // 涂鸦（与模态弹窗同一套：笔/橡皮）。
                if (widget.showInkTools && widget.inkCtl != null) ...<Widget>[
                  IconButton(
                    key: const Key('pinned-table-ink-pen'),
                    tooltip: '涂鸦：笔',
                    iconSize: 15,
                    visualDensity: VisualDensity.compact,
                    color: _inkMode && !_eraser
                        ? widget.handleColor
                        : widget.palette.muted,
                    onPressed: () {
                      setState(() {
                        _inkMode = !(_inkMode && !_eraser);
                        _eraser = false;
                      });
                      _syncInk();
                    },
                    icon: const Icon(Icons.edit),
                  ),
                  IconButton(
                    key: const Key('pinned-table-ink-eraser'),
                    tooltip: '橡皮',
                    iconSize: 15,
                    visualDensity: VisualDensity.compact,
                    color: _inkMode && _eraser
                        ? widget.handleColor
                        : widget.palette.muted,
                    onPressed: () {
                      setState(() {
                        _inkMode = !(_inkMode && _eraser);
                        _eraser = true;
                      });
                      _syncInk();
                    },
                    icon: const Icon(Icons.cleaning_services),
                  ),
                ],
                if (widget.onPinToggle != null)
                  IconButton(
                    key: const Key('pinned-window-pin'),
                    tooltip: widget.pinned ? '取消钉住（点外面会关闭）' : '钉住（点外面不关闭）',
                    iconSize: 15,
                    visualDensity: VisualDensity.compact,
                    color: widget.pinned
                        ? widget.handleColor
                        : widget.palette.muted,
                    onPressed: widget.onPinToggle,
                    icon: Icon(
                      widget.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                    ),
                  ),
                IconButton(
                  key: const Key('pinned-table-close'),
                  tooltip: '关闭',
                  iconSize: 15,
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// **整页显示**：把纸完整塞进视口（与 PDF 的「适合页面」同一条口径）。
  ///
  /// 用户 2026-11-24：「你的归正视图不应该是显示所有表格吗？就像 PDF 整页显示
  /// 那样的视图」。
  void _fitToView() {
    final Size paper = Size(widget.paper.width, widget.paper.height);
    final Size box = _bodyBox;
    if (paper.width <= 0 || paper.height <= 0) return;
    if (box.width <= 0 || box.height <= 0) return;
    // 取两个方向的较小倍率 —— 保证整张纸都在视口内。
    final double k = math.min(
      box.width / paper.width,
      box.height / paper.height,
    );
    // 居中：纸中心对齐视口中心。
    final double dx = (box.width - paper.width * k) / 2;
    final double dy = (box.height - paper.height * k) / 2;
    _tx.value = Matrix4.identity()
      ..translate(dx, dy)
      ..scale(k);
  }

  /// 正文区实际尺寸（`_body()` 里量到的那块）。
  Size _bodyBox = Size.zero;

  /// 首次布局后自动整页显示（用户 2026-11-24：「我要求浮窗表格一开始打开的时候
  /// 就是归正视图状态」）。
  bool _fittedOnce = false;

  Widget _body() {
    final Size paper = Size(widget.paper.width, widget.paper.height);
    // 量出正文区尺寸（`_fitToView` 要用）。
    return LayoutBuilder(
      builder: (BuildContext _, BoxConstraints cons) {
        _bodyBox = Size(cons.maxWidth, cons.maxHeight);
        // **首次布局后自动整页显示**（用户 2026-11-24 要求）。
        if (!_fittedOnce && _bodyBox.width > 0 && _bodyBox.height > 0) {
          _fittedOnce = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _fitToView();
          });
        }
        return _bodyInner(paper);
      },
    );
  }

  Widget _bodyInner(Size paper) {
    final Rect? crop = widget.cropRect;
    final Size source = widget.laid == null
        ? paper
        : Size(widget.laid!.size.width, widget.laid!.size.height);
    // Position the full source page under the crop-sized viewport.
    final double pageLeft = -(crop?.left ?? 0);
    final double pageTop = -(crop?.top ?? 0);
    // **可滚动内容**（图片浮窗）：不套 InteractiveViewer，直接给内容滚动。
    //
    // 表格是「一整页纸」，靠 IV 缩放看全；图片浮窗是「图 + 长文字」，
    // 文字要能滚。外壳（标题条/拖动/缩放窗口/归正视图/Ctrl+滚轮/点外关闭）
    // 仍然只有一份。
    if (widget.scrollable) {
      // **可滚动内容也要能 Ctrl+滚轮缩放**（用户 2026-11-24：「图浮窗为啥没法
      // 进行缩放？」）。
      //
      // 早先直接返回 `content` ⟹ 没有 `InteractiveViewer` ⟹ `_tx` 改了没人用
      // ⟹ Ctrl+滚轮看起来完全没反应。
      // **内容框必须跟可视区同高**（用户 2026-12-01：「图片浮窗里的文字有的时候
      // 会被夹掉」）。写死成 paper（360×300）时，窗口一改小就只会被外层 ClipRect
      // 裁掉，里面的 SingleChildScrollView 仍是 300 高，滚也滚不动。
      final Size contentBox = (_bodyBox.width > 0 && _bodyBox.height > 0)
          ? Size(math.max(paper.width, _bodyBox.width), _bodyBox.height)
          : paper;
      return ClipRect(
        child: InteractiveViewer(
          transformationController: _tx,
          constrained: false,
          minScale: 0.2,
          maxScale: 8.0,
          boundaryMargin: EdgeInsets.symmetric(
            horizontal: paper.width / 2,
            vertical: paper.height / 2,
          ),
          child: SizedBox(
            width: contentBox.width,
            height: contentBox.height,
            child: widget.content ?? const SizedBox.shrink(),
          ),
        ),
      );
    }
    return ClipRect(
      child: InteractiveViewer(
        transformationController: _tx,
        // **不把纸塞进窗口约束里**（与图片弹窗同一套）：constrained: true 时
        // IV 只会在「纸被压进视口」那一小块里缩放，纸比视口大就缩不动 ——
        // 用户报的「一个缩放和拖拽功能都做不利索」（2026-11-08）。
        // **`constrained: false` 不能改**（用户 2026-11-08：「缩放和拖拽都做不利索」）。
        //
        // `constrained: true` 时 IV 只会在「纸被压进视口」那一小块里缩放，
        // 纸比视口大就缩不动。`table_dialog_selection_test` 有源码守卫钉住这条。
        constrained: false,
        minScale: 0.2,
        maxScale: 8.0,
        // **但边界不能是无限**（用户 2026-11-24：「那个表格周围竟然是个无限画布
        // 是啥意思啊？」）。
        //
        // `infinity` 让表格能拖到任意远处、周围全是空白。改成「纸尺寸的一半」
        // —— 够拖动看边缘，又不会飘到看不见的地方。
        boundaryMargin: EdgeInsets.symmetric(
          horizontal: paper.width / 2,
          vertical: paper.height / 2,
        ),
        // 涂鸦模式下关掉缩放/平移：两者的识别器默认收任何按键，会把墨层的
        // pan 抢走 ⟹ 草稿在 onPanEnd 之前被 cancel 丢掉（松手就消失）。
        panEnabled: !_inkMode,
        scaleEnabled: !_inkMode,
        child: Center(
          child: SizedBox(
            width: paper.width,
            height: paper.height,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: <Widget>[
                Positioned(
                  left: pageLeft,
                  top: pageTop,
                  width: source.width,
                  height: source.height,
                  child:
                      widget.content ??
                      CustomPaint(
                        painter: _TableStandalonePainter(
                          laid: widget.laid!,
                          background: widget.background,
                          colors: widget.colors,
                        ),
                      ),
                ),
                if (widget.inkCtl != null)
                  Positioned(
                    left: pageLeft,
                    top: pageTop,
                    width: source.width,
                    height: source.height,
                    child: PagedInkLayer(
                      controller: widget.inkCtl!,
                      // 真实source page身份；墨迹坐标和正文完全一致。
                      pageIndex: widget.inkPage,
                      pane: widget.inkPane,
                      scale: 1.0,
                      bookKey: widget.inkBookKey,
                      inkColor: widget.inkColor,
                      invertBW: widget.palette.dark,
                      accent: widget.handleColor,
                      penWidth: widget.inkWidth,
                      eraserRadius: widget.inkEraserRadius,
                      pointerDevices: _inkMode
                          ? const <PointerDeviceKind>{
                              PointerDeviceKind.mouse,
                              PointerDeviceKind.stylus,
                              PointerDeviceKind.invertedStylus,
                              PointerDeviceKind.touch,
                            }
                          : const <PointerDeviceKind>{},
                    ),
                  ),
                if (widget.marks.isNotEmpty)
                  Positioned(
                    left: pageLeft,
                    top: pageTop,
                    width: source.width,
                    height: source.height,
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: PagedMarkPainter(
                          marks: widget.marks,
                          page: widget.pageIndex,
                          scale: 1.0,
                          fallbackColor: widget.selectedColor,
                          lineInsetPx: kPagedLineInsetLegacyPx,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 右下角改大小（与模态弹窗同一套）。
  Widget _resizeGrip() {
    return Align(
      alignment: Alignment.bottomRight,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeDownRight,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (DragUpdateDetails d) {
            final Size cur = _size ?? _defaultSize();
            setState(() {
              _size = Size(
                (cur.width + d.delta.dx).clamp(240.0, 1400.0),
                (cur.height + d.delta.dy).clamp(160.0, 1200.0),
              );
            });
          },
          child: SizedBox(
            width: 20,
            height: 20,
            child: CustomPaint(
              painter: _ResizeGripPainter(color: widget.palette.muted),
            ),
          ),
        ),
      ),
    );
  }
}
