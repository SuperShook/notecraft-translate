// Notecraft · 分页舞台的**排布**：一行放几页、页与页隔多远、滚到哪算哪一页
//
// 这个文件只有两件事：纯数学（可单测）与两个「只建可见内容」的位移容器。
// 纸本身怎么画仍归 PagedPageView，页面里的墨迹/标记/选择仍归调用方 ——
// 这里不碰内容，只管把纸摆在哪儿。
//
// 为什么要有它：分页 EPUB 原是
//   ClipRect > InteractiveViewer(constrained: false) > Padding > Center >
//   Column(整本所有页)
// 三个后果全都对得上用户报的现象：
//   1. constrained: false ⇒ 子级拿到**无限**约束，Center 只能按「整本所有页叠
//      起来那个尺寸」居中 ⇒ 纸永远偏左（「缩放偏左」的根因）；
//   2. Column 一次建出整本所有页 ⇒ 万页书开书就卡死（「缩放卡」的根因）；
//   3. 没有任何滚动容器 ⇒ 没有滚动条。
// 中间一版改成 ListView.builder + 只建可见行，1/2/3 没了，却换来第五个：
// ListView 对 offset 有它**自己的主权** —— 同一格滚轮被 Scrollable 与我们的
// Listener 各读一遍（PointerSignal 沿命中链广播给所有注册者），缩放时每格恒定
// 多滚 67px，帧末再拉回也只治标。连续档因此改成 InteractiveViewer +
// TransformationController（**矩阵=唯一真值源**，倍率仍烘在纸里，矩阵只平移），
// 「只建可见行」由这里的行窗口保证（见 PagedScrollStageState._content）。

import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        PointerHoverEvent,
        PointerScrollEvent,
        PointerSignalEvent;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart' show HardwareKeyboard;

import '../../app/log.dart';
import '../../engines/book_model.dart';
import '../hybrid/reader_view.dart';
import 'paged_capture_layer.dart' show PagedCaptureLayer;
import '../reader_controller.dart' show kReaderPad;

import 'middle_pan.dart';
import 'view_constants.dart'
    show kViewMaxScale, kViewMinScale, kViewWheelStepRatio;
// **用 pdfrx fork 的那一份 InteractiveViewer，而不是 SDK 的**。
// 手感差异的根源就在这里：两份实现的惯性阈值不同
// （`_getFinalTime(effectivelyMotionless:)` PDF 侧 0.5 / SDK 侧 10，
// 见 vendor/pdfrx/.../interactive_viewer.dart:1714 与
// H:/dev/flutter/packages/flutter/lib/src/widgets/interactive_viewer.dart:1209），
// 而且 fork 还多出 scrollPhysics / onWheelDelta / onPointerScale /
// scaleGestureSensitivity / onPointerDown 停惯性五个入口 ——
// SDK 那份一个都没有，所以「按下即停」「触控板捏合」在 EPUB 上根本接不上。
import 'package:pdfrx/pdfrx.dart' as pdfiv show InteractiveViewer;
import '../epub/epub_viewport.dart';

/// 与 pdfrx `_isDesktopPlatform` 同口径（桌面 + scrollPhysics 时 constrainPinch=true）。
bool get _isDesktopPlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux);

/// **分页舞台自己的上下留白 = 0**（用户 2026-11-20：「epub 一打开第一页不是
/// 和 pdf 一样一打开页面就贴着窗口没有空隙的」）。
///
/// PDF 侧 `PdfViewerParams.margin = 0` —— 纸贴窗口。EPUB 早先上下各留
/// `kPagedPad`（22px），于是第一页离顶边 22px，两种格式一眼就不一样。
///
/// 为什么不直接改 `kPagedPad`：那是 reader_controller 的全局值，
/// 连续滚动档（非分页舞台）也在用。这里只覆盖分页舞台这一路。
const double kPagedPad = 0;

/// 连续档页与页之间的间隙（逻辑像素，未乘倍率）。
///
/// **两种格式共用这一个数**（用户 2026-11-20：「统一样式」）：
/// `hybrid_main.dart` 的 `kPdfPageGap = kPagedPaperGap`，改这里 PDF 一起变。
///
/// 曾经是 **0** —— 理由是「pdfrx 的 margin 也是 0，纸挨着纸」。但那样两种
/// 格式的页粘成一片：EPUB 靠纸的 1px 边框勉强分得开，PDF 完全没有边界，
/// 只能额外画一条分页线去补。现在改成真间隙，那条线就不必画了。
///
/// 页间距（**point 坐标**，与 PDF 的 `kPdfPageGap` 同一个数）。
///
/// **一切向 PDF 侧看齐**（用户 2026-11-20）。PDF 的间距在 point 坐标里
/// （`y += p.height + gap`），由矩阵统一缩放 —— 这是基准，EPUB 跟它走。
const double kPagedPaperGap = 3.0;

/// 跳转落点：把目标位置抬到**视窗上部三分之一**处。
///
/// 用户 2026-11-20：「笔记跳转落到视窗上部三分之一」。
///
/// **判据只写这一处**（AGENTS §3）：`goToPage` 与 `_jumpToCurrent` 两条跳转
/// 路径共用它，早先各写一遍 `target - vh / 3`。
///
/// [vh] <= 0 时原样返回（量不到视窗高度就不抬，避免把落点算到页外）。
double pagedJumpLandingY(double target, double vh) =>
    vh > 0 ? target - vh / 3 : target;

/// 双页档两张纸之间的横向间隙。
///
/// **与纵向的 [kPagedPaperGap] 同一个数**（用户 2026-11-20：「统一样式」）。
/// 早先写死 1 —— 于是纵向页间距改了、双页档那两张纸之间还是 1，
/// 看起来像「只改了 PDF 没改 EPUB」。
const double pagedPaperGapX = kPagedPaperGap;

/// 边缘自动滚动的单 tick 位移。速度按实际 elapsed 计算，并由 maxSpeed 限界。
Offset pagedEdgeScrollDelta({
  required Offset position,
  required Size viewport,
  required bool horizontal,
  required Duration elapsed,
  double edge = 48,
  double maxSpeed = 600,
}) {
  // 与 pdfrx `_scrollSelectionHandle` 同口径：dt 超过 50ms 不把这一帧当整段位移，
  // 边带也不能超过视口的一半（小窗口仍留中间区域）。
  final double seconds =
      (elapsed.inMicroseconds / Duration.microsecondsPerSecond).clamp(0.0, 0.05);
  if (seconds <= 0 || !seconds.isFinite) return Offset.zero;
  double axis(double value, double extent) {
    final double band = math.min(edge, extent / 2);
    if (band <= 0) return 0;
    if (value < band) {
      final double ratio = ((band - value) / band).clamp(0.0, 1.0);
      return -maxSpeed * ratio * seconds;
    }
    if (value > extent - band) {
      final double ratio = ((value - (extent - band)) / band).clamp(0.0, 1.0);
      return maxSpeed * ratio * seconds;
    }
    return 0;
  }

  return horizontal
      ? Offset(axis(position.dx, viewport.width), 0)
      : Offset(0, axis(position.dy, viewport.height));
}

/// 连续档里一行的步进高度：纸高 × 倍率 + 页间距。
///
/// EPUB 的纸是常数（EpubBookSource.pageSizeAt 恒返回同一张纸），所以整本行高
/// 恒定，「第几行 → 多少像素」一次乘除算完，不必二分也不必逐行累加。
/// 位移容器（InteractiveViewer）的总高度与夹取范围同样一次算完，不必等布局。
/// **间距是相对量**（用户 2026-11-20：「这个页间距我猜应该做成相对距离所以
/// 视觉上才能不变」）。
///
/// 照 PDF 的做法：它的间距在 **point 坐标**里（`y += p.height + gap`），
/// 由矩阵统一缩放 ⟹ 间距与纸的比例恒定，视觉上不随缩放变。
///
/// EPUB 的纸是 `paper.height * zoom` 屏幕像素，所以间距必须写成
/// `paper.height * kPagedPaperGapRatio * zoom` —— 与纸同比例。
/// 早先写成 `paper.height * zoom + kPagedPaperGap`（绝对值），放大时间距
/// 视觉上越来越窄；改成 `(paper.height + gap) * zoom` 只是把绝对值也乘了
/// 倍率，比例仍然随纸高变化（纸高不同、间距就不同）。
double pagedRowStep(PageSize paper, double zoom) =>
    (paper.height + kPagedPaperGap) * zoom;

/// 连续档：第 [row] 行顶部距内容原点的距离（不含外层 padding）。
double pagedRowOffset({
  required PageSize paper,
  required double zoom,
  required int row,
}) => row * pagedRowStep(paper, zoom);

/// 连续档：内容原点往下 [y] 处落在第几行。
///
/// 与 reader_controller.dart 的 pageAtExtent 是同一件事，区别只是折半查找换成
/// 一次除法 —— 前提正是「整本行高恒定」（见 [pagedRowStep]）。
int pagedRowAtExtent({
  required PageSize paper,
  required double zoom,
  required int rows,
  required double y,
}) {
  if (rows <= 0) return 0;
  final double step = pagedRowStep(paper, zoom);
  if (!step.isFinite || step <= 0) return 0;
  final int row = (y / step).floor();
  return row.clamp(0, rows - 1);
}

/// 第 [row] 行该显示哪几页。
///
/// 直接复用 reader_view.dart 的 [pagesInSlot]：它已经处理了「最后一槽不满」和
/// 「越界槽位返回空表」，这里再写一遍只会多一份口径。
///
/// 不打开「封面单独成屏」（coverAlone = false）—— 那是叠在视图上的另一个开关，
/// 分页舞台这一路还没接它。
List<int> pagedPagesInRow({
  required int row,
  required int pageCount,
  required bool twoUp,
}) {
  if (!twoUp) {
    if (row < 0 || row >= pageCount) return const <int>[];
    return <int>[row];
  }
  return pagesInSlot(row, false, pageCount);
}

/// 连续档一共几行（双页 = 页数的一半向上取整）。
int pagedRowCount({required int pageCount, required bool twoUp}) {
  if (pageCount <= 0) return 0;
  return twoUp ? slotCount(pageCount, false) : pageCount;
}

/// 一屏（非连续档）该显示哪几页。
///
/// **末页不满只回一页** —— 这正是「同一页被摆两次」的修法：早先调用方把
/// pair[1] 夹回 pair[0]，于是末页在屏幕上出现两遍。这里让它只回一页，由调用
/// 方单张居中。
List<int> pagedPagesOnScreen({
  required int currentPage,
  required int pageCount,
  required bool twoUp,
}) {
  if (pageCount <= 0) return const <int>[];
  final int cur = currentPage.clamp(0, pageCount - 1);
  if (!twoUp) return <int>[cur];
  // 双页的「当前页」先折到偶数页起跳（与 PDF 侧 _slotPage 的 cur & ~1 同一条
  // 规则），再问这一槽实际有哪几页。
  return pagesInSlot(slotOfPage(cur, false), false, pageCount);
}

/// 一屏能放下几行（= 能同时看到几页；双页档一行两页）。
///
/// 这是「缩放该锚在哪」的**唯一判据**：≥2 行说明缩小之后一屏看得到好几页，
/// 那时按指针锚会让读的位置整块漂走（用户报的「页面会乱跑」），必须回到原页；
/// 只能放 1 行时一屏就是一页，「回到原页」与「指针不动」其实不冲突，但只要纸
/// 高过视口，指针锚才是用户真正想要的那个手感。
///
/// 算式直接由行步进得出，不写死任何百分比：缩小到行步进小于一屏自然就 ≥2。
double pagedRowsPerScreen({
  required PageSize paper,
  required double zoom,
  required double viewportH,
  double pad = kPagedPad,
}) {
  final double step = pagedRowStep(paper, zoom);
  final double usable = viewportH - pad * 2;
  if (!step.isFinite || step <= 0 || !usable.isFinite || usable <= 0) return 0;
  return usable / step;
}

/// 缩放后该滚到哪。返回目标 offset 与走的是哪一支。
///
/// 两支（判据见 [pagedRowsPerScreen]）：
///  · **一屏 ≥2 行 ⇒ 回到原页**：把第 [row] 行的顶摆回 pad 处，与
///    `_jumpToCurrent` 同一条口径。缩放会改行高，所以「原页」指的是**同一行**，
///    不是同一个像素 offset —— 后者在缩放之后没有意义。
///  · **只放得下 1 行 ⇒ 按指针位置缩放**：保住指针底下那一点纸面不动。
///    公式来自「内容坐标里只有纸在缩放，pad 是常数」。
///
/// [pointerDy] 是**相对视口顶部**的指针纵向位置；null（没有指针，比如快捷键
/// 缩放）就按视口中线，等价于「以视野中心缩放」。
///
/// 结果未夹进 [0, maxScrollExtent]：那是调用方拿到新布局之后的事。
({double offset, bool keepRow}) pagedZoomedOffset({
  required PageSize paper,
  required double oldZoom,
  required double newZoom,
  required double viewportH,
  required double offset,
  required int row,
  required double? pointerDy,
  double pad = kPagedPad,
}) {
  final double rows = pagedRowsPerScreen(
    paper: paper,
    zoom: oldZoom,
    viewportH: viewportH,
    pad: pad,
  );
  // **有指针就一律按指针锚定**（用户裁定 2026-11-04：「EPUB 的缩放是假的，
  // 只会固定缩放左上角；学 PDF」）。旧逻辑一屏 ≥2 行就强制回到原行顶部
  // ⟹ 无论鼠标在哪，放大都往左上角缩 —— 那正是"假缩放"的手感。
  // PDF（InteractiveViewer）的口径是「指针底下那一点纸面不动」，下面那条
  // 公式本来就是它；现在只差不再被 rows>=2 截胡。
  // 键盘缩放（没有指针）仍回到原行顶部 —— 没有锚点可用，保持旧行为。
  if (rows >= 2 && (pointerDy == null || !pointerDy.isFinite)) {
    return (
      offset: pagedRowOffset(paper: paper, zoom: newZoom, row: row) + pad,
      keepRow: true,
    );
  }
  final double p = pointerDy != null && pointerDy.isFinite
      ? pointerDy
      : viewportH / 2;
  if (!oldZoom.isFinite || oldZoom <= 0 || !newZoom.isFinite) {
    return (offset: offset, keepRow: false);
  }
  // 纸面那一点在缩放前后的内容坐标只差一个 k，pad 不参与缩放。
  final double k = newZoom / oldZoom;
  final double content = pad + (offset + p - pad) * k;
  return (offset: content - p, keepRow: false);
}

/// 一行（单页/对开）的内容宽度。
double pagedRowWidth(PageSize paper, bool twoUp) =>
    paper.width * (twoUp ? 2 : 1) + (twoUp ? pagedPaperGapX : 0);

/// 一行（单页/对开）的**实际布局**宽度：纸宽 × 倍率，双页之间
/// 使用 PagedScrollStage._content 的 SizedBox(width: pagedPaperGapX)。
///
/// 这里不能把双页缝再乘 zoom：Row 的真实 child gap 是屏幕像素，
/// paperRectOnGlobal 必须与 RenderBox 的实际布局一致。
double pagedRowWidthZoomed(PageSize paper, bool twoUp, double zoom) =>
    paper.width * (twoUp ? 2 : 1) * zoom + (twoUp ? pagedPaperGapX : 0);

/// 缩放后水平偏移该是多少（用户裁定 2026-11-04：「EPUB 缩放学 PDF」的最后
/// 一段——纸比视口宽时横向也跟指针；旧版横向永远居中裁切，指针下的字横着跑）。
///
/// 口径与 PDF 一致：「指针底下那一点纸面不动」。行在视口里居中，再加偏移 o
/// （向右看），行左缘在 (vw - W)/2 - o；指针 p 压在行内容坐标
/// c = p - (vw - W)/2 + o 上。新倍率下同一纸点 c' = c·k，解出 o' 再夹进
/// [0, W' - vw]——新行放得下就回 0（居中）。
double pagedZoomedHorizontalOffset({
  required double rowW,
  required double oldZoom,
  required double newZoom,
  required double viewportW,
  required double offset,
  required double? pointerDx,
}) {
  final double oldW = rowW * oldZoom;
  final double newW = rowW * newZoom;
  final double maxOff = math.max(0.0, newW - viewportW);
  if (maxOff <= 0) return 0; // 新尺寸整个放得下：回居中
  final double p = pointerDx != null && pointerDx.isFinite
      ? pointerDx
      : viewportW / 2;
  // **纸比视口宽时是两侧对称溢出**（行里的 Center 给纸盒松约束，超宽子件
  // 居中摆放 ⟹ 左缘 = (vw - W)/2，负数）。上一版按「钉左缘」算，窗口偏半页，
  // 每滚一格纸乱跳（用户实测「完全不对」）。偏移 o 把行内容左移：
  //   leftEdge = (vw - W)/2 - o。指针 p 压旧内容点 c = p - leftEdge；
  //   新倍率下同一纸点仍在 p：leftEdge' = p - c·k，解出 o'，夹进
  //   ±(newW - vw)/2（左右边缘各到视口边为止——与 PDF 平移范围等价）。
  final double leftEdge = (viewportW - oldW) / 2 - offset;
  final double content = p - leftEdge;
  final double half = (newW - viewportW) / 2;
  final double want = (viewportW - newW) / 2 - (p - content * (newW / oldW));
  return want.clamp(-half, half);
}

/// 一屏的「首个槽位」页号：翻页与滚动条跳转都折到它，一屏一屏地对齐。
int pagedSnapToScreenStart({
  required int page,
  required int pageCount,
  required bool twoUp,
}) {
  if (pageCount <= 0) return 0;
  final int cur = page.clamp(0, pageCount - 1);
  if (!twoUp) return cur;
  final List<int> pages = pagesInSlot(slotOfPage(cur, false), false, pageCount);
  return pages.isEmpty ? cur : pages.first;
}

/// 不给滚动视图自动挂 Scrollbar 的滚动行为。
///
/// Windows 上每个竖向滚动视图都会从 ScrollBehavior 那里白得一条 Scrollbar
/// （MaterialScrollBehavior.buildScrollbar 只在 vertical + windows 时返回
/// Scrollbar）。舞台右缘已经有一条 PageScrollRail（画进度、能拖着跳页），
/// 两条同时出现正是用户报的「两条滚动条」。
class NoAutoBarBehavior extends MaterialScrollBehavior {
  const NoAutoBarBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }

  /// 鼠标/笔**可以**拖动，但只在「没被任何一层认领」的地方生效
  /// （用户裁定 2026-11-04：纸外空白拖拽滚动必须保留）。
  ///
  /// 纸内为什么不会滚：判定已被归一（pagedTextZone 的正面/反面互为补集）
  /// ⟹ 纸内每一点都有一层认领（选字或蓝框），竞技场轮不到 Scrollable。
  /// 纸外没有任何层覆盖 ⟹ 只有这里接，拖动就是滚动。设备过滤做不出这种
  /// 「按位置分工」，所以靠判据覆盖来做。
  @override
  Set<PointerDeviceKind> get dragDevices => <PointerDeviceKind>{
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}

/// 连续档（单页连续 / 双页连续）的位移舞台。
///
/// **只建可见行**由 `PagedScrollStageState._content` 保证：只摆当前视口内（及其
/// ±1 缓冲带）的行，所以万页书在这一层永远只有三五行元素。
///
/// 位移由 InteractiveViewer + TransformationController 承担，**矩阵是唯一真值**：
/// scaleEnabled=false（滚轮不许动矩阵）、倍率烘在纸里、矩阵只平移。这条路上
/// 没有 ListView/Scrollable/Scrollbar —— 有的话同一格滚轮就会被读两遍。
///
/// 行里的内容由 [pageAt] 提供：纸、墨层、标记、选择层都在调用方那边。
class PagedScrollStage extends StatefulWidget {
  const PagedScrollStage({
    super.key,
    required this.paper,
    required this.zoom,
    required this.pageCount,
    required this.twoUp,
    required this.currentPage,
    required this.pageAt,
    required this.onPage,
    this.scrollEnabled = true,
    this.panAllowedAt,
    this.onNativeZoom,
    this.jumpToken = 0,
    this.panKey,
    this.jumpPaperY,
    this.onJumpConsumed,
    this.restorePageAnchor,
    this.contentOriginY = 0,
    this.onAnchorPaper,
    this.suppressStructureJump = false,

    /// **平移真值的外泄口**（2026-11-16）：批注气球层按纸张矩形摆放，
    /// 舞台一滚，纸的屏幕位置就变了 —— 没有这条通知，气球就会"钉在屏幕上"，
    /// 不跟笔记和页面一起滚（用户原话：这不就是纯唬人）。
    this.offsetNotifier,

    /// **内容坐标系里的一层**（2026-11-16）：和纸在同一个 Stack、同一套变换里。
    ///
    /// 批注气球必须挂在这里，而不是在外层 Stack 里靠测量 RenderBox 定位 ——
    /// 测量发生在构建期、拿到的是上一帧的变换值，缩放/滚动必然慢一帧
    /// （用户实测：缩放后气球不跟纸一起进来）。
    /// WordCraft 的气球本来就是**页面布局的一部分**，这里等价。
    ///
    /// 回调参数：`(内容宽, 内容高, 取第 p 页纸在内容坐标里的矩形)`。
    this.contentLayer,

    /// **内容层的版本号**：批注开关、当前页这类"只影响覆盖层"的变化不会改变
    /// 行窗口几何，所以 `_rowSig` 相等 ⟹ 内容不重建 ⟹ 覆盖层停在旧状态
    /// （用户实测：点开批注开关后一个框都不出来，因为层还是 show=false 时那次的）。
    /// 把它并进签名，值一变就重建内容。
    this.contentRevision = 0,

    /// **横向连续**（照 epub.js 的 `settings.axis == "horizontal"`）。
    ///
    /// epub.js 的横向就是 `display:flex; flexDirection:row; flexWrap:nowrap`
    /// （`epub.min.js` 实证），章节横向排列、`scrollLeft` 滚动。
    /// 我们这里等价于：行沿 X 轴排、`_off.dx` 滚动、`_delta = 视口宽`。
    ///
    /// 默认 false = 纵向（现有行为不变）。
    this.horizontal = false,
  });

  /// 横向连续（epub.js 的 `axis == "horizontal"`）。
  final bool horizontal;

  /// **结构变化时不要自己跳页**（宿主正处在"窗口压缩/展开"里）。
  ///
  /// 用户 2026-11-13：进退双书时页面不许动。舞台是同一个（继承），倍率已固化，
  /// 偏移本来就该原样保留；此时若按 currentPage 再跳一次，就是把位置拽回页。
  final bool suppressStructureJump;

  /// 平移真值 [Offset]，随滚动/惯性/跳页更新。批注气球层订阅它重建。
  final ValueNotifier<Offset>? offsetNotifier;

  /// 内容坐标系里的一层：`(contentW, contentH, paperRectOf)` → Widget。
  final Widget Function(
    double contentW,
    double contentH,
    Rect Function(int page) paperRectOf,
  )?
  contentLayer;

  /// 见 [contentRevision]：影响覆盖层、但不影响行几何的变化，用它触发内容重建。
  final int contentRevision;

  /// 上报视口顶部对应的**纸张坐标**（原点 = 纸左上角）。
  /// 纵向档通常是 `(0, y)`；横向档保留 `x`，不再把二维锚点压成一个 Y。
  final void Function(Offset anchor)? onAnchorPaper;

  /// 恢复存档位置的独立输入。它是纸坐标，不是 [jumpPaperY] 的跳转目标。
  /// 结构变化时优先用它重算 offset；普通链接/笔记跳转仍只走 [jumpPaperY]。
  final Offset? restorePageAnchor;

  /// 中键平移通道的键（用户裁定 2026-11-07：按住中键拖 = 平移页面）。
  /// 宿主用它把 [MiddlePan] 包在这一档外面；给了键本层就把自己注册成平移
  /// 目标（initState 注册 / dispose 摘除，与 PagedCaptureLayer.tapHandlers 同范式）。
  final String? panKey;

  /// 「请跳到 [currentPage]」的信号计数器。
  ///
  /// **为什么需要它**：连续档里 `currentPage` 变化本身不能触发跳转 —— 它同时也是
  /// 「用户滚到哪了」的上报（见 didUpdateWidget 里那段）。所以「主动跳页」
  /// （目录 / 导轨 / 键盘翻页）必须有一个**额外的**信号。宿主每次要求跳页就把它
  /// +1，这里只认「它变了」。
  final int jumpToken;

  /// 正文区原点相对纸张的纵向偏移（页上边距）。
  ///
  /// 引擎给的锚点纵向位置是**正文区坐标**（从 0 起），换算到纸张坐标要补这一截。
  final double contentOriginY;

  /// 跳页时**页内纵向落点**（正文区坐标）；null = 落到页顶。
  ///
  /// 用户 2026-11-08：「注解跳转位置根本不正确」—— 以前跳转只算页顶
  /// （pagedRowOffset 只给行起点），锚点落在页中间时就偏了。
  final double? jumpPaperY;

  /// 跳转落点被消费掉了（宿主据此清 `_epubJumpPaperY`）。
  ///
  /// 为什么需要它：`jumpPaperY` 是宿主按格存的，设了就不清 ⟹ 第一次锚点
  /// 跳转之后每次翻页都带着它 ⟹ 每次翻页都被拉到 1/3 处。
  final VoidCallback? onJumpConsumed;

  /// 拿笔时关掉滚动：笔在纸上拖动时，滚动视图会把同一次拖动当成滚屏，
  /// 于是「画了一笔，纸跳了半页」。关掉滚动只影响拖拽/滚轮，纸仍然由翻页、
  /// 导轨、方向键控制。
  final bool scrollEnabled;

  /// 设备×纸面平移许可（照抄 pdfrx 补丁后 `panAllowedAt`）：
  /// 触摸恒可拖；鼠标/触控笔/橡皮端只在纸外可拖，纸内让给选择/墨迹/截图。
  final bool Function(Offset global, PointerDeviceKind? kind)? panAllowedAt;

  /// 原生 IV 捏合/触控板捏合/指针缩放的提交口：参数=倍率因子 + 焦点全局坐标。
  /// 与 PDF 同一条 scale 手势路径；松手由宿主更新纸倍率，矩阵随即回到 scale=1。
  final void Function(double factor, Offset focalGlobal)? onNativeZoom;

  /// 纸的逻辑尺寸。EPUB 整本一张纸，所以整本行高恒定。
  final PageSize paper;

  /// 当前倍率：纸面坐标 × 它 = 屏幕像素。
  final double zoom;

  final int pageCount;

  /// 一行两页。
  final bool twoUp;

  /// 外部（翻页 / 目录 / 滚动条）要求停在这一页所在的那一行。
  final int currentPage;

  /// 造第 [page] 页。调用方保证同一个页号每次拿到同一份 widget 结构。
  final Widget Function(int page) pageAt;

  /// 滚到某一行时回调这一行的首页。调用方据此更新页号。
  final ValueChanged<int> onPage;

  @override
  State<PagedScrollStage> createState() => PagedScrollStageState();
}

class PagedScrollStageState extends State<PagedScrollStage>
    with TickerProviderStateMixin {
  // ── 位移的唯一真值源：矩阵 ─────────────────────────────────────────────
  //
  // **为什么把 ListView 换掉**（五轮修复全灭的结案，2026-11-05）：ListView 对
  // offset 有它自己的主权。PointerSignal 沿命中链广播给**所有**注册者 —— 内层
  // Scrollable 与我们的 Listener 各吃一遍同一格滚轮（本机每格恒定 +67px 幽灵
  // 滚动），帧末 RECLAIM 也只能事后拉回，压不住。
  // InteractiveViewer 这边（flutter-3.47 SDK interactive_viewer.dart）：
  //   · 936-950 → 677-683：scaleEnabled=false 时 kind=mouse 的滚轮**直接 return**，
  //     矩阵一动不动 ⇒ 幽灵滚动从源头消失（不再有第二个读者）；
  //   · 890-930：kind=trackpad 的滚轮走平移分支，会动矩阵 ⇒ 那一格我们**不碰**，
  //     交给 IV 原生平移（同一格两个读者正是老 bug 的形状）；
  //   · 1087：IV 的 build 树 = Listener > GestureDetector > ClipRect > Transform，
  //     树内**没有 Scrollable/ListView** ⇒ 验收标准第 4 条天然成立。
  // 接线方式抄 vendor pdfrx（pdf_viewer.dart 776-793 的 IV 参数、2563-2575 的
  // calcMatrixFor）；**只读参考，vendor 一字未改**。
  //
  // **布局烘焙倍率不变**：纸仍按宿主 zoom 构建（纸尺寸 = 纸宽 × zoom），矩阵
  // 只做平移（scale 恒 1，见上面第一条分支）。所以 pagedZoomedOffset /
  // pagedZoomedHorizontalOffset 这两个纯函数一字未动仍然是对的口径。
  final TransformationController _tx = TransformationController();

  /// 平移真值（已夹进合法范围）：offX∈[0,max(0,rowW-viewW)]、offY∈[0,max(0,totalH-viewH)]。
  ///
  /// 与旧的 ListView `pixels` 是同一个刻度：行顶的屏幕 y = pad + row*step - offY，
  /// 和旧 ListView（padding 上下各一圈 kPagedPad）逐像素等价 —— 所以 pagedRowAtExtent
  /// 吃 `offY - kPagedPad` 这条口径可以原样搬过来。
  Offset _off = Offset.zero;

  /// 视口尺寸（布局期记下）。缩放落位、夹取、行窗口全都问它。
  Size _view = Size.zero;

  /// 由我们自己发起的跳转。跟着来的页码上报不能当成「用户滚到了那一页」。
  bool _syncing = false;

  /// 矩阵变化 -> 读回 _off（IV 的拖拽 / trackpad 平移 / 惯性都从这里进）。
  ///
  /// **只读不回写**：这条回调是 ValueNotifier 的通知链，在这里写 _tx.value 等于
  /// 在自己正在被通知的过程中再通知一次。越界（只可能是「内容刚变小」造成的）
  /// 交给帧末的 [_maybeReclamp]，它本来就管这件事。
  /// 正在 IV 的矩阵通知链里？这条链里**不许**回写 _tx.value（ChangeNotifier 的
  /// 监听迭代被打断是实打实的隐患），需要回写的都挪到帧末。
  bool _inMatrixCallback = false;

  void _onMatrixChanged() {
    _inMatrixCallback = true;
    try {
      _readMatrixBack();
    } finally {
      _inMatrixCallback = false;
    }
  }

  void _readMatrixBack() {
    final Matrix4 m = _tx.value;
    // 原生捏合中：矩阵 scale ≠ 1 是预览态，由 onInteractionEnd 统一提交纸倍率，
    // 这里不读回 _off / 不重排行（否则拖选/滚动会被预览缩放污染）。
    if ((m.getMaxScaleOnAxis() - 1).abs() > 0.001) return;
    // 通知批注气球层：纸的屏幕位置变了（气球要跟着笔记和页面一起滚）。
    // 放在读取之后、夹取之前也没关系 —— 下一帧夹取后会再通知一次。
    void publish() {
      final ValueNotifier<Offset>? n = widget.offsetNotifier;
      if (n != null && n.value != _off) n.value = _off;
    }

    // 纯平移矩阵：storage[12]/[13] 就是 tx/ty。scale 恒 1 由 scaleEnabled=false 保证。
    final Offset next = _clampOff(Offset(-m[12], -m[13]));
    final bool same =
        (next.dx - _off.dx).abs() < 0.001 && (next.dy - _off.dy).abs() < 0.001;
    if (same) return;
    // 用户抓住了场景：跳页动画必须让位（否则下一帧动画又把矩阵抢回去）。
    _anim?.stop();
    _off = next;
    // 矩阵已经由 IV 自己画到屏幕上了，内容那棵树只有「可见行窗口真的挪了」才
    // 需要重建（见 [_syncRows]）。这正是旧 ListView 的节奏：拖一页只在建新行
    // 那一次调用 itemBuilder，而不是每帧把可见行全重摆一遍。
    _syncRows();
    _maybeReclamp();
    _reportRow();
    _notifyScroll();
    publish();
  }

  @override
  void initState() {
    super.initState();
    _registerPan();
    _tx.addListener(_onMatrixChanged);
    // 首帧之后才落位：initState 时还没有 viewport（_view 全 0），夹取没有意义。
    // **落到 `widget.currentPage`**（不是第 0 页）—— 进/退拆分、换档时新舞台
    // 必须继承宿主记着的那一页（用户 2026-11-18：「进退拆分都返回第一页」）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _page = _rowOfPage(widget.currentPage);
      _beginSuppressRowReport();
      final Offset? restore = widget.restorePageAnchor;
      _setOff(
        restore == null ? _offsetForPage(_page) : _offsetForPageAnchor(restore),
        report: false,
      );
    });
  }

  @override
  void didUpdateWidget(covariant PagedScrollStage old) {
    super.didUpdateWidget(old);
    // 只有**结构性变化**才重排到当前页：换纸、换页数、换单双页。
    //
    // currentPage 变化**不能**触发重排 —— 连续档里它本来就是「用户滚到哪了」的
    // 结果（_reportRow 每格上报），再据此把位移拽回去就成了死循环：滚一格
    // → 页号变 → 拽回原行 → 再滚……用户看到的就是「切换页面 epub 乱翻」。
    // 真正需要「跳到某页」的入口（键盘翻页、目录跳转、导轨）自己会调
    // [_jumpToCurrent]，判据在那边，不在这条被动同步上。
    final bool structureChanged =
        old.paper != widget.paper ||
        old.pageCount != widget.pageCount ||
        old.twoUp != widget.twoUp;
    // **主动跳页**：导轨 / 目录 / 键盘翻页把 jumpToken +1。
    // 这一支与 currentPage 的「被动上报」完全分开，不会互相触发。
    final bool jumpRequested = old.jumpToken != widget.jumpToken;
    // 纸的**内容**会不会变？会 —— 墨层/标记层/选择层都在调用方那边，宿主每次
    // setState 都给一个新的 pageAt 闭包（hybrid_main.dart 的 _pagedPaneBody）。
    // 旧 ListView 靠「父级重建 ⇒ itemBuilder 对可见行重跑一遍」把新内容带上来；
    // 这里按行缓存了 Widget，所以同一条失效判据必须显式写：闭包换了就整表作废。
    // （漏掉这一步的后果是「画了一笔、纸不动」——缓存把上一帧的纸钉死。）
    if (structureChanged ||
        !identical(old.pageAt, widget.pageAt) ||
        old.zoom != widget.zoom) {
      _rowWidgets.clear();
      _rowWidgetStep = -1;
      // 「已建出来的那一窗」也要作废。理由：_builtSig 只带窗口两端与几何，
      // **不带** twoUp/pageCount —— 双页↔单页翻面时窗口（比如 0..2）与行高完全
      // 可能一模一样，签名相等就不会重建，纸上留的还是上一档的配对。
      _builtSig = null;
    }
    if (widget.suppressStructureJump && !jumpRequested) {
      // 宿主正在改布局（进退双书）：恢复锚点是唯一允许的程序性落位。
      _anim?.stop();
      if (structureChanged && widget.restorePageAnchor != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _beginSuppressRowReport();
          _setOff(
            _offsetForPageAnchor(widget.restorePageAnchor!),
            report: false,
          );
        });
      }
      return;
    }
    if (structureChanged || jumpRequested) {
      // 帧后落位：那时 _view 与新行高才是新的（夹取范围随之）。
      //
      // **两种变化分开处理**（照 pdfrx 的模型）：
      //   · `jumpRequested`（导轨/目录/键盘翻页）⟹ 命令：`goToPage(currentPage)`
      //   · `structureChanged`（换纸/换页数/换单双页）⟹ **只重算 offset**，
      //     页号不动 —— 布局变化不该改变读到第几页。
      _anim?.stop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final bool explicitAnchorJump = widget.jumpPaperY != null;
        if (jumpRequested &&
            (widget.restorePageAnchor == null || explicitAnchorJump)) {
          goToPage(widget.currentPage);
        } else {
          // 旧jumpToken不能把存档恢复误判为链接/笔记跳转。
          _beginSuppressRowReport();
          final Offset? restore = widget.restorePageAnchor;
          _setOff(
            restore == null
                ? _offsetForPage(_page)
                : _offsetForPageAnchor(restore),
            report: false,
          );
        }
      });
      return;
    }
    // **纯缩放**：宿主已经把 Ctrl+滚轮拦掉并改了 widget.zoom（hybrid_main.dart
    // 的 SIGNAL 分支），这里只算落点。矩阵是唯一真值，几何又全是纯算式，
    // **当帧就落**：没有 jumpTo、没有 RECLAIM、没有帧后追跳。
    if (old.zoom != widget.zoom) {
      _ivRev++;
      // 原生捏合预览在矩阵上留的是临时 scale；宿主提交新 zoom 后，无论
      // _applyZoom 算出的新偏移是否被夹回等于旧 _off（页顶缩小捏合就会），
      // 都必须先无条件把矩阵清回纯平移 scale=1。_setOff 对相同偏移会 early-return，
      // 不能依赖它写矩阵，否则新纸倍率会叠上残留 scale（二次缩放）。
      _syncing = true;
      try {
        _tx.value = _matrixFor(_off);
      } finally {
        _syncing = false;
      }
      _applyZoom(old.zoom);
    }
  }

  // ── 几何：全部是算式，不量 RenderBox ────────────────────────────────────

  int get _rows =>
      pagedRowCount(pageCount: widget.pageCount, twoUp: widget.twoUp);

  /// 当前帧把某个页号投影到**全局屏幕矩形**。
  ///
  /// 这是跨纸选区和 stage owner 的共同几何入口：不依赖该页 widget 是否已建，
  /// 只依赖当前 stage 的 paper/zoom/双页布局/矩阵偏移。
  /// 当前主轴视口起点在当前页内的纸张坐标。
  Offset? get currentPageAnchor => _paperAnchorAtOffset();

  Rect? _paperRectInContent(int page) {
    if (_view.isEmpty || page < 0 || page >= widget.pageCount) return null;
    final int row = _rowOfPage(page);
    final List<int> pages = pagedPagesInRow(
      row: row,
      pageCount: widget.pageCount,
      twoUp: widget.twoUp,
    );
    final int col = pages.indexOf(page);
    if (col < 0) return null;
    // 与 [_content] 的 Positioned + Row 共用同一套实际布局尺寸。
    final double rowW = _rowW;
    final double paperW = widget.paper.width * widget.zoom;
    final double paperH = widget.paper.height * widget.zoom;
    final double crossAt = widget.horizontal
        ? (_totalH - paperH) / 2
        : (_contentW - rowW) / 2;
    final double x = widget.horizontal
        ? kPagedPad +
              row * _step +
              (widget.twoUp ? col * (paperW + pagedPaperGapX) : 0)
        : crossAt + (widget.twoUp ? col * (paperW + pagedPaperGapX) : 0);
    final double y = widget.horizontal ? crossAt : kPagedPad + row * _step;
    return Rect.fromLTWH(x, y, paperW, paperH);
  }

  Rect? paperRectOnGlobal(int page) {
    final Rect? paper = _paperRectInContent(page);
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (paper == null || box == null || !box.hasSize) return null;
    return paper.shift(box.localToGlobal(Offset.zero) - _off);
  }

  /// 按全局指针位置做一次边缘自动滚动。
  ///
  /// 选区层每帧调用；速度按距边缘的比例计算，边带 48px、最大 600px/s，
  /// 与 pdfrx `_scrollSelectionHandle` 的参数口径一致。
  void autoScrollAtGlobal(
    Offset global, {
    Duration elapsed = const Duration(milliseconds: 16),
  }) {
    if (!widget.scrollEnabled || PagedCaptureLayer.frozenSelected.value) return;
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Offset p = box.globalToLocal(global);
    final Offset delta = pagedEdgeScrollDelta(
      position: p,
      viewport: box.size,
      horizontal: widget.horizontal,
      elapsed: elapsed,
    );
    scrollByPixels(delta);
  }

  /// 正值表示视口向右下看，单位为屏幕逻辑像素。
  void scrollByPixels(Offset delta) {
    if (!mounted ||
        !widget.scrollEnabled ||
        PagedCaptureLayer.frozenSelected.value ||
        !delta.dx.isFinite ||
        !delta.dy.isFinite ||
        delta == Offset.zero)
      return;
    _anim?.stop();
    _setOff(_off + delta);
  }

  /// **页号 → 行号**。
  ///
  /// `_page` 是**行号**（`_rows` 的范围），而 `widget.currentPage` /
  /// `goToPage` / `onPage` 收发的都是**页号**。
  ///
  /// 单页档两者相等（一行一页），所以早先直接当行号用碰巧对；
  /// 双页档一行两页 ⟹ 页号 4 是第 2 行，直接当行号用会显示第 8、9 页
  /// （用户 2026-11-20：「双页连续 → 笔记栏点笔记 ⟹ 跳不对位置」）。
  int _rowOfPage(int page) {
    if (!widget.twoUp) return page.clamp(0, math.max(0, _rows - 1));
    return slotOfPage(
      page.clamp(0, math.max(0, widget.pageCount - 1)),
      false,
    ).clamp(0, math.max(0, _rows - 1));
  }

  /// **行号 → 页号**（这一行的第一页）。
  int _pageOfRow(int row) {
    if (!widget.twoUp) return row;
    final List<int> pages = pagedPagesInRow(
      row: row,
      pageCount: widget.pageCount,
      twoUp: true,
    );
    return pages.isEmpty ? row : pages.first;
  }

  /// **主轴步长**（相邻两行在堆叠方向上的间距）。
  ///
  /// 照 pdfrx 的 `layoutPages`（`pdf_viewer_params.dart:136-160`）：
  ///
  /// ```dart
  /// double x = params.margin;
  /// for (final page in pages) {
  ///   pageLayouts.add(Rect.fromLTWH(x, (height - page.height) / 2, page.width, page.height));
  ///   x += page.width + params.margin;   // ← 横向累加的是**页宽**
  /// }
  /// ```
  ///
  /// 纵向累加页高、横向累加页宽 —— 所以步长必须跟着轴走。
  /// 早先恒用 `pagedRowStep`（= 页高 + gap），横向时行间距算成了页高，
  /// 纸会互相压住。
  double get _step => widget.horizontal
      ? pagedRowWidthZoomed(widget.paper, widget.twoUp, widget.zoom) +
            kPagedPaperGap * widget.zoom
      : pagedRowStep(widget.paper, widget.zoom);

  /// 一行（单页/对开）的显示宽度：纸宽 × 倍率。**EPUB 整本一张纸**，所以每一
  /// 行同宽 —— 内容宽只要跟它和视口宽比大小。
  double get _rowW =>
      pagedRowWidthZoomed(widget.paper, widget.twoUp, widget.zoom);

  // ── 轴向中性几何（横向 = 纵向的转置）──────────────────────────────────
  //
  // 照 epub.js 的 `settings.axis`：同一套几何，只换主轴。
  //   · 纵向：行沿 **Y** 堆叠，滚 `_off.dy`，交叉轴是 X（居中）
  //   · 横向：行沿 **X** 堆叠，滚 `_off.dx`，交叉轴是 Y（居中）
  //
  // 只在这几个 getter 里分叉，其余算法不动 —— 这样纵向路径逐字节不变。

  /// 主轴（行堆叠方向）上的总长。
  /// **上下留白归零**（用户 2026-11-20：「epub 一打开第一页不是和 pdf 一样
  /// 一打开页面就贴着窗口没有空隙的」）。
  ///
  /// PDF 侧 `PdfViewerParams.margin = 0` —— 纸贴窗口。EPUB 早先上下各留
  /// `kPagedPad`（22px），于是第一页离顶边 22px，两种格式一眼就不一样。
  double get _mainTotal => _rows * _step;

  /// 主轴上的视口长度。
  double get _mainView => widget.horizontal ? _view.width : _view.height;

  /// 主轴上的当前偏移。
  double get _mainOff => widget.horizontal ? _off.dx : _off.dy;

  /// 交叉轴：一行的高（纵向）/ 宽（横向）。
  double get _crossRow =>
      widget.horizontal ? widget.paper.height * widget.zoom : _rowW;

  /// 交叉轴上的内容长度（至少等于视口，用于夹取）。
  double get _crossContent =>
      math.max(widget.horizontal ? _view.height : _view.width, _crossRow);

  /// 交叉轴方向的可偏移范围（夹取用）。
  double get _maxCross => math.max(
    0.0,
    _crossContent - (widget.horizontal ? _view.height : _view.width),
  );

  /// 交叉轴上的居中位置。
  double get _crossCenter => _maxCross / 2;

  /// 内容总高：纵向是主轴长，横向是交叉轴长。
  double get _totalH => widget.horizontal ? _crossContent : _mainTotal;

  /// 内容总宽：纵向是交叉轴长，横向是主轴长。
  double get _contentW => widget.horizontal ? _mainTotal : _crossContent;

  // ── 一屏步长（照 epub.js 的 `layout.delta`）────────────────────────────
  //
  // epub.js 的模型（`epub.min.js` 的 `layout.calculate`）：
  //
  // ```js
  // calculate(width, height, gap) {
  //   const divisor = (spread && width >= minSpreadWidth) ? 2 : 1;
  //   const columnWidth = divisor > 1 ? width / divisor - gap : width;
  //   this.delta = columnWidth * divisor + gap;   // ← 一屏步长
  //   this.divisor = divisor;
  // }
  // ```
  //
  // 翻页就是 `scrollBy(delta)`（`epub.min.js` 的 `next()`）：
  //
  // ```js
  // container.scrollLeft + container.offsetWidth + layout.delta <= container.scrollWidth
  //   ? this.scrollBy(this.layout.delta, 0, true)
  //   : /* 换章节 */
  // ```
  //
  // **关键**：`delta` 是「一屏」的步长，不是「一行」的步长。
  // 我们原来的 `_step` 是一行 —— 缩小后一屏 3~4 行，翻一页只动 1/3 屏，
  // 用户以为没反应要按两下（用户 2026-11-18 报的正是这个）。

  /// 一屏的步长（epub.js 的 `layout.delta`）。
  ///
  /// **`epub.min.js` 的 `Layout.calculate` 实证**：
  ///
  /// ```js
  /// calculate(width, height, gap) {
  ///   ...
  ///   this.delta = o;   // o = l = t = 原始 width
  /// }
  /// ```
  ///
  /// **`delta` 是视口宽/高，不是页宽。** 纵向 = 视口高；横向 = 视口宽。
  /// 不含 pad —— pad 是内容边距，不是步长的一部分。
  double get _delta => widget.horizontal ? _view.width : _view.height;

  /// 一屏能放几行（epub.js 的 `divisor` 在纵向时的等价物）。
  ///
  /// 只在「一屏多行」时 > 1。翻页用它决定走几行 —— 但**步长仍是 `_delta`**，
  /// 两者是不同概念：`_delta` 是滚多少像素，`_rowsPerScreen` 是滚过几行。
  double get _rowsPerScreen {
    final double d = _delta;
    if (!d.isFinite || d <= 0 || _step <= 0) return 1;
    return d / _step;
  }

  /// 跳到某一屏（epub.js 的 `moveTo`：`Math.floor(t.left / delta) * delta`）。
  void goToScreen(int index) {
    final double d = _delta;
    if (!d.isFinite || d <= 0) return;
    final double at = index * d;
    _setOff(widget.horizontal ? Offset(at, _off.dy) : Offset(_off.dx, at));
  }

  /// 当前在第几屏（0 基）。
  int get screenIndex {
    final double d = _delta;
    if (!d.isFinite || d <= 0) return 0;
    final double at = widget.horizontal ? _off.dx : _off.dy;
    return (at / d).floor();
  }

  /// **程序性滚动标志**（照 epub.js 的 `this.ignore`）。
  ///
  /// `epub.min.js` 实证：
  ///
  /// ```js
  /// scrollBy(x, y, ignore) {
  ///   ignore && (this.ignore = true);
  ///   ...
  /// }
  /// onScroll() {
  ///   ...
  ///   this.ignore ? this.ignore = false : (this.emit(SCROLL, ...), ...);
  /// }
  /// ```
  ///
  /// **程序性滚动置标志，下一次上报跳过。** 精确、无时间窗、不会漏。
  ///
  /// 我前两次用「时间窗 400ms」是猜的 —— 挤压后布局要几帧才稳定，
  /// 400ms 可能不够也可能过头（用户 2026-11-18：「翻页不对」）。
  ///
  /// 与 epub.js 的差别：它只挡**一次**（`ignore = false` 立刻复位）。
  /// 我们一次挤压会同时触发 `_setOff`（重新居中）和 `_maybeReclamp`
  /// （重新夹取），所以用**计数**：置几次就挡几次。
  int _ignoreScrollReports = 0;

  /// 是否处于「程序性滚动」抑制期。
  bool get _suppressRowReport => _ignoreScrollReports > 0;

  /// 置一次抑制（照 `scrollBy(..., ignore=true)`）。
  void _beginSuppressRowReport({int times = 1}) {
    _ignoreScrollReports += times;
  }

  /// 消费一次抑制（照 `onScroll` 里的 `this.ignore = false`）。
  void _consumeSuppress() {
    if (_ignoreScrollReports > 0) _ignoreScrollReports--;
  }

  // ── 页号是**命令的结果**（照 pdfrx 的 `_setCurrentPageNumber`）────────
  //
  // `pdf_viewer.dart` 实证：
  //
  // ```dart
  // Future<void> _goToPage({required int pageNumber, ...}) async {
  //   await _goTo(_calcMatrixForPage(pageNumber: targetPageNumber), ...);
  //   _setCurrentPageNumber(targetPageNumber);   // ★ 页号是命令的结果
  // }
  // ```
  //
  // **这是 PDF 不「挤压翻页」而 EPUB 会的原因**：
  //
  // · pdfrx：布局变了 ⟹ 矩阵重算，但**页号不变**（它是命令设的）。
  // · 我们（改前）：布局变了 ⟹ `_off` 被夹 ⟹ `floor(_off.dy / step)` 变了
  //   ⟹ 页号跟着变（观测模型）。
  //
  // 改成命令模型之后：`_page` 是唯一真值，`_off` 由它反算。
  // 布局变化只重算 `_off`，**不动 `_page`**。
  // 只有用户真的滚动才从 `_off` 反推 `_page`。
  /// **页号真值**（照 pdfrx 的 `_pageNumber`）。
  ///
  /// 初值取 `widget.currentPage` —— 早先写死 0，于是每次新建舞台（进/退拆分、
  /// 换档）都从第一页开始（用户 2026-11-18：「pdf 进退拆分视图怎么都会返回
  /// 第一页」）。
  late int _page = widget.currentPage;

  /// 第 [page] 页在内容坐标里的顶边（纵向）/ 左边（横向）。
  ///
  /// 照 pdfrx 的 `_layoutPages`：每页一个偏移，累加 `纸尺寸 × zoom + gap`。
  double _extentForPage(int page) {
    final int p = page.clamp(0, math.max(0, _rows - 1));
    return kPagedPad + p * _step;
  }

  /// 第 [page] 页对应的 `_off`（照 pdfrx 的 `_calcMatrixForPage`）。
  Offset _offsetForPage(int page) {
    final double at = _extentForPage(page);
    return _clampOff(
      widget.horizontal
          ? Offset(at - kPagedPad, _off.dy)
          : Offset(_off.dx, at - kPagedPad),
    );
  }

  /// 翻译对照：镜像到同一张纸，不把落位当成本格的用户滚动。
  void mirrorPaperAnchor(int page, Offset paperAnchor) {
    if (!mounted || !widget.scrollEnabled || PagedCaptureLayer.frozenSelected.value ||
        widget.zoom <= 0 || !paperAnchor.isFinite) return;
    final Rect? paper = _paperRectInContent(page);
    if (paper == null) return;
    _anim?.stop();
    _page = _rowOfPage(page);
    _setOff(paper.topLeft + paperAnchor * widget.zoom, report: false);
  }

  /// 纸张坐标恢复：不使用 jumpPaperY 的 1/3 目标，只把纸的左上锚点
  /// 放回视口左上对应的位置；新纸坐标不再补正文 contentOrigin。
  Offset _offsetForPageAnchor(Offset anchor) {
    final int page = widget.currentPage.clamp(
      0,
      math.max(0, widget.pageCount - 1),
    );
    final Rect? paper = _paperRectInContent(page);
    return paper == null
        ? _off
        : _clampOff(paper.topLeft + anchor * widget.zoom);
  }

  /// 从 `_off` 反推页号（**只在用户滚动时用**）。
  ///
  /// **对齐 pdfrx 的 `_guessCurrentPageNumber`**（用户 2026-11-25：「EPUB 和 PDF
  /// 的页面判定逻辑都统一成官方 pdfrx 的逻辑」）。
  ///
  /// pdfrx 的判据（`pdf_viewer.dart:1334-1400`）：
  ///   · **粘滞**：当前页**完全可见**时保持当前页，不因滚动微动而跳；
  ///   · 否则按视窗顶部位置 `floor()` 取页。
  ///
  /// 早先这里只有 `round()`：视窗顶部滚过一页的一半就报下一页 ⟹ 比 pdfrx 更容易
  /// 跳，且没有粘滞 ⟹ 两页之间轻微滚动就来回改页号。
  int _pageAtOffset() {
    if (_step <= 0) return _page;
    final double at = (widget.horizontal ? _off.dx : _off.dy) + kPagedPad;
    final int byTop = (at / _step).floor().clamp(0, math.max(0, _rows - 1));
    // **粘滞**：当前页仍完全落在视窗内 ⟹ 保持（pdfrx 的 sticky mode）。
    //
    // 「完全可见」= 页顶 >= 视窗顶 且 页底 <= 视窗底。
    final double viewLen = widget.horizontal ? _view.width : _view.height;
    if (viewLen > 0 && _page >= 0 && _page < _rows) {
      final double curTop = _page * _step;
      final double curBottom = curTop + _step;
      if (curTop >= at - 0.5 && curBottom <= at + viewLen + 0.5) return _page;
    }
    return byTop;
  }

  /// **视窗中心落在哪一页**（用户 2026-11-25：「判定走 A」）。
  ///
  /// 与 [_pageAtOffset] 的区别：那个用**视窗顶部**（滚动上报用，对齐 pdfrx），
  /// 这个用**视窗中心**（插入图片等「用户视觉焦点在哪」的场景用）。
  ///
  /// 为什么插入图要用中心：用户滚到两页之间时，顶部可能还在上一页，但视觉上
  /// 大部分内容已经是下一页 ⟹ 用顶部判会把图插到「看起来已经翻过去」的那页。
  int get pageAtViewportCenter {
    if (_step <= 0) return _page;
    final double viewLen = widget.horizontal ? _view.width : _view.height;
    final double at =
        (widget.horizontal ? _off.dx : _off.dy) + kPagedPad + viewLen / 2;
    return (at / _step).floor().clamp(0, math.max(0, _rows - 1));
  }

  /// **视窗上部三分之一处对应的纸张 y**（用户 2026-11-26：「我觉得应该算页面
  /// 1/3 处重排后依旧在页面 1/3 处最好」）。
  ///
  /// 重排前用它取锚点：记下「1/3 处是哪段文字」，重排后把那段文字再放回 1/3 处
  /// ⟹ 用户读的那一行原地不动。
  ///
  /// 用 1/3 而不是页顶：页顶那一行与用户视线差了大半页，按它换算会整页漂。
  double? get paperYAtViewportThird {
    if (_step <= 0 || widget.zoom <= 0.001 || _rows <= 0) return null;
    final double viewLen = widget.horizontal ? _view.width : _view.height;
    if (viewLen <= 0) return null;
    final int row = _pageAtOffset();
    final EpubViewport vp = EpubViewport(
      rowOffset: pagedRowOffset(
        paper: widget.paper,
        zoom: widget.zoom,
        row: row,
      ),
      zoom: widget.zoom,
      pad: kPagedPad,
      contentOriginY: widget.contentOriginY,
    );
    return vp.anchorPaperYFor(
      (widget.horizontal ? _off.dx : _off.dy) + viewLen / 3,
    );
  }

  /// 当前视口左上可见位置对应的二维纸坐标，不使用正文区坐标。
  Offset? _paperAnchorAtOffset() {
    if (_step <= 0 || widget.zoom <= 0.001 || _rows <= 0) return null;
    final int row = _pageAtOffset();
    final int page = widget.twoUp && _rowOfPage(widget.currentPage) == row
        ? widget.currentPage
        : (widget.twoUp ? row * 2 : row);
    final Rect? paper = _paperRectInContent(page);
    if (paper == null) return null;
    final Offset point = (_off - paper.topLeft) / widget.zoom;
    return Offset(
      point.dx.clamp(0.0, widget.paper.width),
      point.dy.clamp(0.0, widget.paper.height),
    );
  }

  /// **命令：跳到第 [page] 页**（照 pdfrx 的 `goToPage`）。
  ///
  /// 设页号 + 反算 offset + 上报。**布局变化不走这里** —— 那条路只重算 offset。
  void goToPage(int page) {
    final int p = _rowOfPage(page);
    _page = p;
    _beginSuppressRowReport();
    // **落点恒定在视口上部三分之一处**（用户 2026-11-20：「笔记跳转每次定位
    // 都会在屏幕的不同位置……我的要求是都给我跳转到视窗上部三分之一处」）。
    //
    // 早先这段逻辑写在 `_jumpToCurrent` 里，而**跳页走的是这里**
    // （`didUpdateWidget` 的 `jumpRequested` 分支调 `goToPage`）——
    // 那段代码从来没执行过（日志实证：`JUMP row=` 一次都没打）。
    //
    // 现在：先算到页顶，再按「目标行落在 1/3 处」回退。
    // 分页档（`_rows == 1`）不偏移：一屏就是一页，页内没有可滚的余量。
    Offset want = _offsetForPage(p);
    final double vh = _view.height;
    // **只有「带页内落点的跳转」才做 1/3 偏移**（用户 2026-11-20：
    // 「我发现你这个跳转页会触发错误……肯定是你加了个狗屁页内跳转代码」）。
    //
    // 早先这里无条件执行 ⟹ **翻页、拖滚动条、目录跳转**也都被拉到 1/3 处
    // ⟹ 页面位置错乱（用户把表格放到页面边缘时最明显：跳过去看到的是上一页
    // 的尾巴）。
    //
    // 判据：`jumpPaperY != null` 才是「锚点跳转」（宿主在链接/笔记跳转时设它）。
    // 普通翻页 `jumpPaperY` 是 null ⟹ 落页顶。
    // **`jumpPaperY` 用完就清**（用户 2026-11-20：「点击跳转还是错的」）。
    //
    // 它是宿主按格存的，**设了就不清** ⟹ 第一次锚点跳转之后，每次翻页都
    // 带着它 ⟹ 每次翻页都被拉到 1/3 处 ⟹ 页面位置错乱（用户把表格放到页面
    // 边缘时最明显：跳过去看到的是上一页的尾巴）。
    //
    // 判据：`jumpToken` 变了才是「这一次是跳转请求」。翻页也会 `++`
    //（`_setEpubPage` 里 `!fromScroll` 就加），所以不能只看 token ——
    // 必须**消费一次就清**，由宿主在下次锚点跳转时重新设。
    final bool isJump = _lastJumpToken != widget.jumpToken;
    _lastJumpToken = widget.jumpToken;
    final double? paperY = isJump ? widget.jumpPaperY : null;
    if (isJump) widget.onJumpConsumed?.call();
    if (paperY != null && _rows > 1 && vh > 0) {
      final EpubViewport vp = EpubViewport(
        rowOffset: pagedRowOffset(
          paper: widget.paper,
          zoom: widget.zoom,
          row: p,
        ),
        zoom: widget.zoom,
        pad: kPagedPad,
        contentOriginY: widget.contentOriginY,
      );
      final double target = vp.offsetFor(paperY);
      final double targetY = pagedJumpLandingY(target, vh);
      want = _clampOff(Offset(want.dx, targetY));
      Log.instance.info(
        'jump',
        'JUMP to-third page=' +
            page.toString() +
            ' row=' +
            p.toString() +
            ' paperY=' +
            paperY.toStringAsFixed(1) +
            ' target=' +
            target.toStringAsFixed(1) +
            ' vh=' +
            vh.toStringAsFixed(1) +
            ' targetY=' +
            targetY.toStringAsFixed(1),
      );
    }
    // **探针：跳转全链路**（用户 2026-11-21：「这个高亮显示是正常的留在了正确
    // 地方，但是这个跳转是错误的。而且会根据这个东西的在页面中的位置而产生
    // bug」）。
    //
    // 高亮对 ⟹ `top` 对 ⟹ `anchorTops` 对。
    // 跳转错 ⟹ 问题在 `goToPage` 的偏移计算或后续回调。
    //
    // 要看清：请求页 → 行号 → 页顶偏移 → 目标偏移 → 实际设置 → 上报页。
    final Offset pageTop = _offsetForPage(p);
    Log.instance.info(
      'jump',
      'GOTO page=' +
          page.toString() +
          ' row=' +
          p.toString() +
          ' rows=' +
          _rows.toString() +
          ' isJump=' +
          isJump.toString() +
          ' paperY=' +
          (paperY?.toStringAsFixed(1) ?? 'null') +
          ' pageTop=' +
          pageTop.dy.toStringAsFixed(1) +
          ' want=' +
          want.dy.toStringAsFixed(1) +
          ' offBefore=' +
          _off.dy.toStringAsFixed(1) +
          ' vh=' +
          vh.toStringAsFixed(1) +
          ' maxOffY=' +
          _maxOffY.toStringAsFixed(1) +
          ' totalH=' +
          _totalH.toStringAsFixed(1),
    );
    _setOff(want, report: false);
    Log.instance.info(
      'jump',
      'GOTO-AFTER off=' +
          _off.dy.toStringAsFixed(1) +
          ' reportPage=' +
          _pageOfRow(p).toString(),
    );
    widget.onPage(_pageOfRow(p));
  }

  /// 上一次见到的 `jumpToken`（判断「这一次是不是跳转请求」）。
  int _lastJumpToken = -1;

  /// 当前页（命令模型的真值）。
  int get currentPage => _page;

  double get _maxOffX => math.max(0.0, _contentW - _view.width);

  double get _maxOffY => math.max(0.0, _totalH - _view.height);

  /// **交叉轴居中**对应的偏移（纵向档 = 居中 X，横向档 = 居中 Y）。
  ///
  /// 纵向档沿用旧口径 `_hOffset`（0 = 居中）：offX = 居中 + h。
  double get _centeredX => _crossCenter;

  /// 交叉轴居中后的完整 offset（纵向改 dx，横向改 dy）。
  Offset _withCenterCross(double main) => widget.horizontal
      ? Offset(main, _crossCenter)
      : Offset(_crossCenter, main);

  Offset _clampOff(Offset o) =>
      Offset(o.dx.clamp(0.0, _maxOffX), o.dy.clamp(0.0, _maxOffY));

  /// 主轴上的可偏移范围（纵向 = Y，横向 = X）。
  double get _maxMain => math.max(0.0, _mainTotal - _mainView);

  Matrix4 _matrixFor(Offset o) => Matrix4.translationValues(-o.dx, -o.dy, 0);

  // ── 指针记录（三通道原样保留）──────────────────────────────────────────

  /// 指针在这个舞台里的纵向位置（相对视口顶部）。null = 鼠标没进来过。
  ///
  /// 自己记而不是问宿主：只有这里的事件坐标系与位移是同一个参照系，
  /// 宿主那层的坐标还要再换算一次，换算错了没人测得出来。
  /// 全事件指针记录（抄 pdfrx 监听面）：笔的 down/move 也更新锚点。
  DateTime? _lastPenAt;
  /// 这次指针按在哪儿/什么设备：逐次刷新 panAllowedAt。只在结果翻转时
  /// setState，拖动中不重建内容。
  bool _panAllowed = true;
  void _notePanDevice(PointerEvent e) {
    final bool next = widget.panAllowedAt?.call(e.position, e.kind) ?? true;
    if (next == _panAllowed || !mounted) return;
    setState(() => _panAllowed = next);
  }

  void _notePointer(PointerEvent e) {
    _notePanDevice(e);
    _pointerDy = e.localPosition.dy;
    _pointerDx = e.localPosition.dx;
    if (e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      _lastPenAt = DateTime.now();
    }
  }

  double? _pointerDy;

  /// 指针横向位置（相对视口左缘）——水平锚用（见 [pagedZoomedHorizontalOffset]）。
  double? _pointerDx;

  /// 原生 IV 缩放提交：每次 zoom 变化重建 IV 状态，清掉上一手势的 snap 控制。
  int _ivRev = 0;
  Offset? _nativeFocalGlobal;

  void _onNativeInteractionStart(ScaleStartDetails d) {
    _nativeFocalGlobal = d.focalPoint;
  }

  void _onNativeInteractionUpdate(ScaleUpdateDetails d) {
    _nativeFocalGlobal = d.focalPoint;
  }

  void _onNativeInteractionEnd(ScaleEndDetails d) {
    final double s = _tx.value.getMaxScaleOnAxis();
    final Offset? focal = _nativeFocalGlobal;
    _nativeFocalGlobal = null;
    if ((s - 1).abs() <= 0.001 || focal == null) return;
    final cb = widget.onNativeZoom;
    if (cb == null) {
      _tx.value = _matrixFor(_off);
      return;
    }
    Log.instance.info(
      'zoom',
      'NATIVE-SCALE s=${s.toStringAsFixed(3)} ',
    );
    cb(s, focal);
  }

  /// 宿主捏合/Ctrl+滚轮提交缩放前调用：把焦点从全局坐标换成本舞台局部坐标，
  /// [_applyZoom] 就能把指针底下的那个纸面点保持不动（与 pdfrx 同一语义）。
  void setZoomAnchorGlobal(Offset global) {
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Offset lp = box.globalToLocal(global);
    _pointerDx = lp.dx;
    _pointerDy = lp.dy;
  }

  // ── 位移落点 ────────────────────────────────────────────────────────────

  /// 把平移落到 [want]（夹取后）：改 _off + 写矩阵 + 上报页号 + 发滚动通知。
  ///
  /// [report] 关掉给「跳页」用（跳页本身就是**因为**页号变了才发生的，中途
  /// 路过的那几行不能反过来改页号 —— 旧版靠 _syncing 达成，这里用显式参数）。
  void _setOff(Offset want, {bool report = true}) {
    final Offset next = _clampOff(want);
    final bool changed =
        (next.dx - _off.dx).abs() >= 0.001 ||
        (next.dy - _off.dy).abs() >= 0.001;
    if (!changed) return;
    _off = next;
    // 先写 _off 再写矩阵：IV 的监听器读回同一个值，同值不 notify，不会回头咬。
    // 写矩阵会让 IV 自己 setState ⇒ 只有那一条 Transform 换值，我们的内容树
    // **不**跟着重建（同一个 Widget 实例）。窗口真挪了才在这里重建。
    _tx.value = _matrixFor(next);
    if (changed) _syncRows();
    // 视口宽度刚变 ⟹ 这次位移是「重新居中」而不是用户翻页，不上报。
    if (_suppressRowReport) {
      _consumeSuppress();
    } else if (report) {
      _reportRow();
    }
    _notifyScroll();
  }

  /// 「该建哪几行 + 建成什么样」的签名；与已建出来的那份一致就不重建内容。
  ///
  /// 为什么窗口两端之外还要带倍率与尺寸：滚轮一格只改 `_off`，行高/行位/内容宽
  /// 一个都没变 ⇒ 一次 pageAt 都不该再叫；缩放改的是 step 与 left/top，窗口哪怕
  /// 恰好同一批行，**位置也得重算** ⇒ 这三个数必须进签名。
  ({int lo, int hi, double step, double contentW, double totalH, int rev})?
  _rowSig() {
    final ({int lo, int hi})? w = _rowWindow();
    if (w == null) return null;
    return (
      lo: w.lo,
      hi: w.hi,
      step: _step,
      contentW: _contentW,
      totalH: _totalH,
      rev: widget.contentRevision,
    );
  }

  /// 可见行窗口与几何签名和已建出来的那份不一致时才重建内容（滚轮一格通常两者
  /// 都不动 ⇒ 0 次 pageAt；跨过 ±1 缓冲带才建一次）。
  void _syncRows() {
    final ({
      int lo,
      int hi,
      double step,
      double contentW,
      double totalH,
      int rev,
    })?
    s = _rowSig();
    if (s == null) {
      if (_builtSig != null) setState(() => _builtSig = null);
      return;
    }
    if (_builtSig != null && _builtSig == s) return;
    setState(() => _builtSig = s);
  }

  /// 滚到哪算哪一页 + 换行复位横向（旧 NotificationListener 那条路径的等价物）。
  ///
  /// **build 期不许上报**：widget.onPage 会去 setState **祖先**（宿主），而那在
  /// 一帧的 build/layout/paint 期间是禁止的（framework 的
  /// "setState() or markNeedsBuild() called during build"）。这条路是可能被踩到的：
  /// didUpdateWidget（= 宿主正在 build 我们）里落矩阵 ⇒ IV 的监听器同步回调 ⇒
  /// 这里被叫到。所以判一次调度相位，build 期内改成帧后再说。
  void _reportRow({bool horizontalReset = true}) {
    if (_syncing || _rows <= 0) return;
    final SchedulerPhase phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.transientCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      if (_reportScheduled) return;
      _reportScheduled = true;
      final bool reset = horizontalReset;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _reportScheduled = false;
        if (mounted) _reportRow(horizontalReset: reset);
      });
      return;
    }
    // **页号从 `_off` 反推**（照 pdfrx 的 `_setCurrentPageNumber` 只在
    // 用户滚动时被调用）。
    //
    // 改前这里无条件反推 ⟹ 布局一变（挤压/缩放）`_off` 被夹，页号跟着变
    // ⟹ 「EPUB 被挤到就翻页」。改后：程序性位移（`_programmatic` /
    // `_landingRecently` / `_suppressRowReport`）一律不反推。
    final int row = _pageAtOffset();
    // **先上报页内位置**（每次滚动都要报，不能只在换页时报 —— 换页才报就
    // 丢了"同一页内滚到哪儿"这个信息，而那正是双书/换宽度要保住的东西）。
    //
    // 公式与 [_jumpToCurrent] 互逆：
    //   target  = rowOff + kPagedPad + (jumpPaperY + contentOriginY) * zoom
    // ⟹ jumpPaperY = (target - rowOff - kPagedPad) / zoom - contentOriginY
    // 刚落位时算出来的 Y 是过渡值（矩阵还没稳定），与 PDF 一致：
    // **只有用户真的滚过之后才把"页内位置"当观察值上报**。
    if (widget.zoom > 0.001 && !_landingRecently) {
      final Offset? anchor = currentPageAnchor;
      if (anchor != null) widget.onAnchorPaper?.call(anchor);
    }

    // **程序性落位/夹取/刚落位都不算"用户滚到了哪"**（与 PDF 的 _pdfJumpedAt 同规矩）：
    // 这期间引擎算出的 row 常常是上一步的值（夹取差一像素就是 row-1），
    // 写回宿主再落盘 ⟹ 下次开书往上多翻一页（台账 R40）。
    if (_programmatic || _landingRecently) return;
    // 用户滚动 ⟹ 更新页号真值（这是**唯一**从位置反推的地方）。
    _page = row;
    final List<int> pages = pagedPagesInRow(
      row: row,
      pageCount: widget.pageCount,
      twoUp: widget.twoUp,
    );
    if (pages.isEmpty || pages.first == widget.currentPage) return;
    // 滚动里改页号不能再触发「滚到某页」，否则会和手指抢。
    _syncing = true;
    widget.onPage(pages.first);
    _syncing = false;
    // 换了行 = 换了视野：横向平移回居中（与 PDF 纵向滚动不保留横移一致）。
    // 缩放那一支不许复位（锚点刚算出来，复位等于把横向锚丢掉）。
    if (horizontalReset) _centerHorizontally();
  }

  /// **交叉轴回居中**（纵向 = 横向居中，横向 = 纵向居中）。
  ///
  /// 写矩阵；在通知链里则退到帧末，绝不同步回写。
  void _centerHorizontally() {
    final Offset want = _withCenterCross(_mainOff);
    if ((want - _off).distance <= 0.001) return;
    if (_inMatrixCallback) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setOff(want, report: false);
      });
      return;
    }
    _setOff(want, report: false);
  }

  /// **合成 ScrollUpdateNotification** —— 宿主契约，不许删。
  ///
  /// hybrid_main.dart 的 _pagedPaneShell 外层挂着
  /// `NotificationListener<ScrollUpdateNotification>`（:3037），靠它刷新
  /// 「选中态那条笔记浮窗」的锚点。这条路上**已经没有 Scrollable**，SDK 不会
  /// 自己发通知，所以由这里造一条假像素的（FixedScrollMetrics, pixels=offY）。
  /// 派发覆盖 offY 的**全部**变化路径：滚轮、IV 拖拽/trackpad 读回、缩放锚点
  /// 落位、jumpToken 跳页。宿主那一行代码一个字都不改。
  void _notifyScroll() {
    if (!mounted || _view.height <= 0) return;
    final BuildContext? ctx = _shellKey.currentContext;
    if (ctx == null) return;
    ScrollUpdateNotification(
      metrics: FixedScrollMetrics(
        minScrollExtent: 0.0,
        maxScrollExtent: _maxOffY,
        pixels: _off.dy,
        viewportDimension: _view.height,
        axisDirection: AxisDirection.down,
        devicePixelRatio: MediaQuery.maybeOf(ctx)?.devicePixelRatio ?? 1.0,
      ),
      context: ctx,
      scrollDelta: _lastScrollDelta,
    ).dispatch(ctx);
  }

  /// 只给通知的 scrollDelta 字段用（宿主不读它，留着给日志/将来）。
  double _lastScrollDelta = 0;

  /// 帧末检查：视口变了（窗口缩放 / 拆分改动）而当前 _off 已经越界 -> 拉回。
  ///
  /// 绝不在 build 里改 _off / 矩阵：那时 IV 正要按旧矩阵画这一帧。
  void _maybeReclamp() {
    if (_clampScheduled) return;
    if ((_tx.value.getMaxScaleOnAxis() - 1).abs() > 0.001) return;
    if (_off == _clampOff(_off)) return;
    _clampScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _clampScheduled = false;
      if (!mounted) return;
      final Offset fixed = _clampOff(_off);
      if ((fixed.dx - _off.dx).abs() < 0.001 &&
          (fixed.dy - _off.dy).abs() < 0.001) {
        return;
      }
      // **布局变化 ⟹ 重算 offset 到当前页，不是夹取**（照 pdfrx 的模型）。
      //
      // pdfrx：布局变了 ⟹ 矩阵重算，但**页号不变**（它是命令设的）。
      // 我们改前：布局变了 ⟹ `_off` 被夹 ⟹ 页号跟着变 ⟹「EPUB 被挤到就翻页」。
      //
      // 现在：视口变了就把 offset 重算到当前页的顶边，页号一步都不动。
      //
      // **不调 `_beginSuppressRowReport`**：这里直接写 `_off`、不走 `_setOff`，
      // 也就不会触发 `_reportRow`。早先在这里 begin/consume 是空转 —— 而且
      // 一旦某条路径没走到 consume，残留计数会吞掉下一次**真实**翻页的上报
      // （标准审查 2026-11-18 指出的计数泄漏）。
      _off = _offsetForPage(_page);
      _tx.value = _matrixFor(_off);
      _syncRows();
      _notifyScroll();
    });
  }

  bool _clampScheduled = false;

  /// 已经排过一次「帧后再报页号」，不重复排队。
  bool _reportScheduled = false;

  // ── 缩放：用两个现成纯函数算落点 ────────────────────────────────────────

  /// 纯缩放落位（当帧完成，不等帧后）。
  ///
  /// 纵向直接吃 [pagedZoomedOffset]（它的 offset 口径 = 我们的 offY：都含那一圈
  /// kPagedPad）。横向吃 [pagedZoomedHorizontalOffset]：它的 offset 是**相对居中**
  /// 的有符号数，进函数前 offX 减掉居中、出函数后加回居中，再夹进新的溢出范围。
  void _applyZoom(double oldZoom) {
    if (_view.isEmpty || !oldZoom.isFinite || oldZoom <= 0) return;
    final double rowWLogical = pagedRowWidth(widget.paper, widget.twoUp);
    // 「原页」按**当前 offY 反算**，不按 widget.currentPage —— currentPage 是
    // 上报值，缩放时可能还停在上一帧（连续滚动尤其明显），拿它算就「缩放到别处」。
    final int row = pagedRowAtExtent(
      paper: widget.paper,
      zoom: oldZoom,
      rows: _rows,
      y: (_off.dy - kPagedPad).clamp(0.0, double.infinity),
    );
    final ({double offset, bool keepRow}) at = pagedZoomedOffset(
      paper: widget.paper,
      oldZoom: oldZoom,
      newZoom: widget.zoom,
      viewportH: _view.height,
      offset: _off.dy,
      row: row,
      pointerDy: _pointerDy,
    );
    final double oldMaxX = math.max(0.0, rowWLogical * oldZoom - _view.width);
    final double h = pagedZoomedHorizontalOffset(
      rowW: rowWLogical,
      oldZoom: oldZoom,
      newZoom: widget.zoom,
      viewportW: _view.width,
      offset: _off.dx - oldMaxX / 2,
      pointerDx: _pointerDx,
    );
    final double newMaxX = math.max(
      0.0,
      rowWLogical * widget.zoom - _view.width,
    );
    final Offset want = Offset(
      (newMaxX / 2 + h).clamp(0.0, newMaxX),
      at.offset,
    );
    // **探针**（AGENTS §6）：缩放锚点走没走、指针读到没有 —— 用户报
    // 「EPUB 缩放不跟鼠标」时这条日志直接给答案，不再靠猜版本。
    Log.instance.info(
      'zoom',
      'ANCHOR old=' +
          oldZoom.toStringAsFixed(3) +
          ' new=' +
          widget.zoom.toStringAsFixed(3) +
          ' pointerDy=' +
          (_pointerDy?.toStringAsFixed(0) ?? 'null') +
          ' keepRow=' +
          at.keepRow.toString() +
          ' off=' +
          at.offset.toStringAsFixed(0) +
          ' from=' +
          _off.dy.toStringAsFixed(0) +
          ' H dx=' +
          (_pointerDx?.toStringAsFixed(0) ?? 'null') +
          ' off=' +
          h.toStringAsFixed(0),
    );
    _lastScrollDelta = 0;
    // **矩阵当帧就落**：矩阵是唯一真值、几何全是纯算式（行高/行位不靠布局量出来），
    // 所以不需要等帧后重排 —— 这正是「没有 jumpTo、没有 RECLAIM、没有帧后追跳」。
    _setOff(want, report: false);
    // 缩放落位后**必须**确认一次页码：落点变了行，页码标签就得跟着确认（旧
    // _applyPendingZoom 末尾那段等价；横向锚不许被「换行复位」吃掉 ⇒ false）。
    //
    // 但这一支跑在 didUpdateWidget 里 = 正处在宿主的 build 过程中：同步调
    // widget.onPage 会让祖先 setState 撞上「setState() called during build」，
    // 所以页码与日志一起放到帧末（矩阵已经落到位了，这里不产生第二次追跳）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _reportRow(horizontalReset: false);
      // **每次缩放落位一条矩阵读数**（AGENTS §6：判断依据必须在日志里，且打数值）：
      // 「幽灵滚动」结案后，这是唯一能证明「矩阵=真值」真的落到位的证据。
      Log.instance.info(
        'zoom',
        'MATRIX offX=' +
            _off.dx.toStringAsFixed(0) +
            ' offY=' +
            _off.dy.toStringAsFixed(0) +
            ' zoom=' +
            widget.zoom.toStringAsFixed(3),
      );
    });
  }

  // ── 主动跳页 ────────────────────────────────────────────────────────────

  /// 上一次「跳到某页」的时刻。连按检测用（见 [_jumpToCurrent]）。
  DateTime? _lastJumpAt;

  /// 跳页动画：矩阵自己动，_off 每帧跟着落。
  AnimationController? _anim;
  Offset _animFrom = Offset.zero;
  Offset _animTo = Offset.zero;

  void _onAnimTick() {
    final double t = Curves.easeOut.transform(_anim!.value);
    // 动画期间只落矩阵与窗口（页码在最后确认，与旧 animateTo 的 whenComplete 同义）
    _setOff(_animFrom + (_animTo - _animFrom) * t, report: false);
    if (_anim!.isCompleted) _reportRow();
  }

  void _jumpToCurrent() {
    if (!mounted || _rows <= 0) return;
    final int page = widget.currentPage.clamp(
      0,
      math.max(0, widget.pageCount - 1),
    );
    final int row = widget.twoUp ? slotOfPage(page, false) : page;
    // **同步页号真值**：`_jumpToCurrent` 是「宿主命令跳到 currentPage」，
    // 所以 `_page` 必须跟着它走（照 pdfrx 的 `_setCurrentPageNumber`）。
    // 不同步的话，下一次布局变化会按旧的 `_page` 重算 offset ⟹ 跳回旧页。
    _page = page;
    // + kPagedPad：内容原点上面留了一圈 kPagedPad，内容原点不等于视口原点。
    // 少了这一截，跳过去总是「差一点点没到顶」（reader_page.dart:264 的
    // _jumpToPage 踩着同一个坑）。
    // 页内纵向落点（锚点跳转）：纸张坐标 × 倍率 = 屏幕像素。
    //
    // **jumpPaperY 是正文区坐标**（引擎里 blockTops 记的是 cursor，从 0 起、
    // 不含页边距），而 pagedRowOffset 算的是纸张坐标 ⟹ 必须补上 contentOrigin.dy
    // （上边距）。少了这一截，落点整体偏上一条边距 —— 用户报的「跳的都是歪的
    // 地方」正是这个（2026-11-08）。
    // **按档位分开**（用户 2026-11-11）：单页/双页（非连续）只跳到那一页，
    // 不做页内偏移；连续档才把锚点文字喂到视口里。
    // **所有档位都用页内锚点**（用户 2026-11-13：「锁定左上角那个位置不动」）。
    // 旧判据 `_rows > 1` 把分页档的 anchor 直接丢成 0 ⟹ 任何布局变化
    // （进退双书、换档）都跳到页顶 —— 这就是"退出双书往上翻一页"。
    // 连续档（多行）才有"落在中间 70% 带内"的柔和处理；分页档不需要。
    final bool bandMode = _rows > 1;
    // **唯一换算**（EpubViewport）：页内纸张 Y → 视口偏移。
    final EpubViewport vp = EpubViewport(
      rowOffset: pagedRowOffset(
        paper: widget.paper,
        zoom: widget.zoom,
        row: row,
      ),
      zoom: widget.zoom,
      pad: kPagedPad,
      contentOriginY: widget.contentOriginY,
    );
    final double innerY = (widget.jumpPaperY ?? 0) * widget.zoom;
    final double target = vp.offsetFor(widget.jumpPaperY ?? 0);
    // 探针：跳页落点的中间值（排查「差一页 / 落点偏」）。
    Log.instance.info(
      'jump',
      'JUMP row=$row page=$page jumpPaperY=${widget.jumpPaperY} '
          'originY=${widget.contentOriginY} zoom=${widget.zoom.toStringAsFixed(3)} '
          'rowOff=${pagedRowOffset(paper: widget.paper, zoom: widget.zoom, row: row).toStringAsFixed(1)} '
          'innerY=${innerY.toStringAsFixed(1)} target=${target.toStringAsFixed(1)} '
          'curOff=${_off.dy.toStringAsFixed(1)}',
    );
    // 连续档：目标要落在视口**中间 70%** 的带内（15%~85%）；已经在带内就不动，
    // 免得"点一下笔记，页面自己跳一下"（用户 2026-11-11）。
    // **落点恒定在视口上部三分之一处**（用户 2026-11-20：「笔记跳转每次定位
    // 都会在屏幕的不同位置……我的要求是都给我跳转到视窗上部三分之一处」）。
    //
    // 早先是「中间 70% 带内就不动」：已经在带内 ⟹ 直接 return ⟹ 落点取决于
    // 当前滚动位置 ⟹ 同一条笔记每次跳到的屏幕位置都不同。
    //
    // 现在统一成「目标行永远落在视口 1/3 高度处」—— Kindle / Apple Books /
    // Readium 都是这条：读者一眼看到目标，上方留出上下文，下方留出后续。
    //
    // 分页档（`_rows == 1`）不偏移：那一档一屏就是一页，页内没有可滚的余量。
    double targetY = target;
    if (bandMode) {
      // **用 `_view.height` 而不是 `context.size`**（用户 2026-11-20：「笔记
      // 跳转并没有实际改善」）。
      //
      // `_jumpToCurrent` 在帧后回调里跑，那一刻 `context.size` 常常还是 null
      // ⟹ `vh == 0` ⟹ 整段被跳过 ⟹ 落点还是页顶。
      // `_view` 是 LayoutBuilder 量出来的，跳页时必然已有值。
      final double vh = _view.height;
      if (vh > 0) {
        targetY = pagedJumpLandingY(target, vh);
        Log.instance.info(
          'jump',
          'JUMP to-third target=${target.toStringAsFixed(1)}'
              ' vh=${vh.toStringAsFixed(1)}'
              ' targetY=${targetY.toStringAsFixed(1)}',
        );
      }
    }
    final Offset want = _clampOff(Offset(_centeredX, targetY));
    final Offset delta = _off - want;
    if (math.max(delta.dx.abs(), delta.dy.abs()) < 2) return;
    // **连按必须能跟上手速**：220ms 的动画一旦被下一次按键打断，用户就会觉得
    // 「按了半天才动一页」（用户报的「连续页面下快速按住方向键不能快速翻页，
    // 很迟钝；PDF 就不会」—— PDF 那边本来就是 jumpTo）。
    //
    // 判据用「上一次跳转还在 350ms 内」：那说明用户在连按，此时直接落位；
    // 单独按一下仍然走动画（动画驱动的是矩阵，不再是 ScrollController），
    // 观感不丢。
    final DateTime now = DateTime.now();
    final DateTime? last = _lastJumpAt;
    _lastJumpAt = now;
    final bool rapid =
        last != null &&
        now.difference(last) < const Duration(milliseconds: 350);
    _lastLandAt = DateTime.now();
    if (rapid) {
      _anim?.stop();
      _setOff(want, report: false);
      return;
    }
    final AnimationController c = _anim ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(_onAnimTick);
    c.stop();
    _animFrom = _off;
    _animTo = want;
    c.value = 0;
    c.animateTo(1);
  }

  /// 中键平移（用户裁定 2026-11-07）：把屏幕增量落到 _off（矩阵的唯一真值源）。
  ///
  /// 方向（**内容跟手**，与滚轮相反的一侧）：向下拖 d.dy>0 ⇒ 纸往下走 ⇒
  /// _off.dy **减小**。对照本文件 :876 的滚轮：`_setOff(Offset(dx, dy + d))`
  /// 是「滚轮向下 = 往下看 = 内容上移」，抓纸正是它的反号。
  /// 横向同一条：向左拖 ⇒ _off.dx 减小。夹取在 _setOff→_clampOff 里做。
  void _registerPan() {
    final String? key = widget.panKey;
    if (key == null) return;
    MiddlePan.registerPan(key, (Offset d) {
      if (!mounted) return;
      scrollByPixels(-d);
    });
  }

  @override
  void dispose() {
    final String? key = widget.panKey;
    if (key != null) MiddlePan.registerPan(key, null);
    _tx.removeListener(_onMatrixChanged);
    _anim?.removeListener(_onAnimTick);
    _anim?.dispose();
    _tx.dispose();
    super.dispose();
  }

  // ── build ───────────────────────────────────────────────────────────────

  /// 合成通知的派发锚点（挂在最外层，宿主那条 NotificationListener 在它上面）。
  final GlobalKey _shellKey = GlobalKey(debugLabel: 'pagedScrollStage');

  /// 首帧是否已经落位（用户 2026-11-13：**开书/进退双书不许闪**）。
  ///
  /// 台账 R36 记着这条规矩：舞台第一帧就必须按 `currentPage`(+`jumpPaperY`)
  /// 把偏移算好再画，**不许先画第 0 页再 postFrame 跳过去** —— 那一帧就是闪光。
  bool _firstFrameLanded = false;

  /// **程序性落位期间不许上报页号**。
  ///
  /// 用户 2026-11-13：「反复打开 epub，每次往上退一页」。日志实证：
  /// 存档 page=8 → 开书落位 off=9482.4（row 8）→ 但随后 `_maybeReclamp` 按
  /// 实测视口把偏移夹小了一点 → `_reportRow` 算出 row 7 → `onPage(7)` →
  /// 防抖落盘把 7 写回存档 → 下次打开 7，如此每次退一页。
  ///
  /// 规矩：**落位是程序行为，不是用户滚动**；用户真正动过（滚轮/拖动）之前，
  /// 这一格的页号由宿主说了算，舞台只负责画。
  bool _programmatic = true;

  /// **上一次"程序性落位"的时刻**（首帧落位 / 跳页 / 用户翻页）。
  ///
  /// 与 PDF 侧 `_pdfJumpedAt` 完全同一条规矩（用户 2026-11-13：「切页和 PDF 一个标准」）：
  /// 落位是异步的（矩阵/夹取/重建），落位过程中引擎算出来的页号常常是**上一步的值**；
  /// PDF 那边就是靠这条时间窗挡住的，EPUB 也必须一样，否则一次落位就写回 page-1，
  /// 保存下来就是"重开往上多翻一页"。
  DateTime? _lastLandAt;
  bool get _landingRecently =>
      _lastLandAt != null &&
      DateTime.now().difference(_lastLandAt!) <
          const Duration(milliseconds: 600);

  /// 滚轮（由舞台最外层 Listener 统一转来，见 hybrid_main _stageShell）。
  ///
  /// 原先挂在本层自己的 Listener.onPointerSignal 上；指针压在滚动条（rail，
  /// 压在正文上的 Positioned）上时命中链到 rail 就停，本层收不到 ⟹ 滚动条旁
  /// 滚轮失效。舞台最外层 Listener 在命中链最外、总能收到（PDF 也走那一层）。
  void handleWheelSignal(PointerScrollEvent e) {
    if (HardwareKeyboard.instance.isControlPressed) {
      // Ctrl+滚轮 = 缩放：宿主在这一格把倍率改掉，落点走 didUpdateWidget 的
      // _applyZoom。这里只补锚点。
      //
      // 滚轮事件自带位置（鼠标滚轮=鼠标光标处）。但**笔按下期间 Windows 冻结
      // 鼠标光标**：这一下的 position 是落笔前的旧鼠标位，笔尖的真实位置在
      // pen 的 down/move 里。两害相权取**新**者：笔 move 时间戳更近就用记录
      // 值，否则用事件位置。
      final DateTime now = DateTime.now();
      final bool penFresh =
          _lastPenAt != null &&
          now.difference(_lastPenAt!) < const Duration(milliseconds: 1500);
      if (!penFresh) {
        // 事件从舞台层转来 ⟹ `e.localPosition` 是舞台坐标，换算到本层盒子。
        final RenderBox? box = context.findRenderObject() as RenderBox?;
        final Offset lp = box != null && box.hasSize
            ? box.globalToLocal(e.position)
            : e.localPosition;
        _pointerDy = lp.dy;
        _pointerDx = lp.dx;
      }
      return;
    }
    // **trackpad 滚轮不处理**：IV 原生就把它当平移（SDK 890-930 会动矩阵），
    // 我们在这里再吃一遍就是「同一格两个读者」——幽灵滚动的老路。
    if (e.kind == PointerDeviceKind.trackpad) return;
    if (!widget.scrollEnabled) return; // 拿笔：滚轮不滚屏
    // **一格滚轮走多远必须与 pdfrx 同一个数**：pdfrx 是
    // `delta × params.scrollByMouseWheel`，默认 0.2
    //（vendor/pdfrx/.../pdf_viewer.dart:2583-2596、pdf_viewer_params.dart:78）。
    //
    // 早先这里是 1:1（照旧 ListView 的手感），于是同一格滚轮 EPUB 走的是
    // PDF 的 5 倍 —— 两本书并排一滚就露馅。比例常量一直在
    // `view_constants.dart:19`，只是从没接线。
    // **完全复刻 pdfrx `_onWheelDelta` 的换轴顺序**：
    //   1) rawDx/rawDy 取负；
    //   2) Shift+纵向滚轮 ⇒ 转横向；
    //   3) 乘 0.2；
    //   4) 横向连续档交换主轴（与 `scrollHorizontallyByMouseWheel` 同一规则）。
    // PDF 矩阵 translate(delta)；EPUB `_off` 与矩阵位移反号，所以用 `_off - delta`。
    double rawDx = -e.scrollDelta.dx;
    double rawDy = -e.scrollDelta.dy;
    if (HardwareKeyboard.instance.isShiftPressed &&
        rawDy != 0 &&
        rawDx == 0) {
      rawDx = rawDy;
      rawDy = 0;
    }
    final double dx = rawDx * kViewWheelStepRatio;
    final double dy = rawDy * kViewWheelStepRatio;
    if ((dx == 0 && dy == 0) || !dx.isFinite || !dy.isFinite || _view.isEmpty) {
      return;
    }
    _programmatic = false; // 用户滚动了
    _anim?.stop(); // 滚轮抢在跳页动画之前落地，二者不许抢同一格矩阵
    final Offset delta = widget.horizontal
        ? Offset(dy, dx)
        : Offset(dx, dy);
    _lastScrollDelta = widget.horizontal ? delta.dx : delta.dy;
    _setOff(Offset(_off.dx - delta.dx, _off.dy - delta.dy));
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      key: _shellKey,
      // **锚点从事件本身取**（抄 pdfrx 原生 _onWheelDelta 的机制，用户裁定
      // 2026-11-04：「EPUB 笔光标缩放不实时；PDF 完全没这问题」）。
      // MouseRegion.onHover 只覆盖鼠标：笔（stylus）不产生 hover，纸在笔尖
      // 下时 _pointerDy/_pointerDx 还是鼠标上次悬停的**过期值** ⟹ 缩放不跟
      // 笔。PointerScroll 事件自带 position，且 Listener 在命中链上先于宿主
      // 的缩放入口收到（更深的先收）——记下的就是这一下滚轮的真实位置。
      // **监听面抄 pdfrx**（pdf_viewer.dart:766-769：down/move/up/hover 全
      // 记 _pointerOffset）：笔不产生 hover，但产生 down/move——只记 hover
      // 就是「笔模式锚不到笔尖」的真身（用户实测 2026-11-04）。
      onPointerDown: (PointerDownEvent e) {
        _programmatic = false; // 用户接管了：之后的上报才算数
        _notePointer(e);
      },
      onPointerMove: (PointerMoveEvent e) => _notePointer(e),
      // 指针在正文上：滚轮由本层直接处理（与原先一致）。压在滚动条 rail 上时
      // 本层不在命中链 —— 那一路由 rail 外面那层 Listener 转给 handleWheelSignal。
      onPointerSignal: (PointerSignalEvent e) {
        if (e is PointerScrollEvent) handleWheelSignal(e);
      },
      child: MouseRegion(
        // 只记位置、不拦事件（onHover 不参与命中测试的判定）。
        // 鼠标悬停仍走这里：捏合与键盘之外的锚点兜底。
        onHover: (PointerHoverEvent e) {
          _pointerDy = e.localPosition.dy;
          _pointerDx = e.localPosition.dx;
        },
        child: _stageBody(),
      ),
    );
  }

  Widget _stageBody() {
    // ScrollConfiguration 留着：这一层已经没有 Scrollable，但纸里的任何后代
    // 滚动视图仍不该在 Windows 上白得一条系统 Scrollbar（见 NoAutoBarBehavior）。
    return ScrollConfiguration(
      behavior: const NoAutoBarBehavior(),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints cons) {
          // 记下视口尺寸给缩放/跳页/夹取用（都是事件或帧后跑，读到的是上一帧
          // 的值——与旧版问 ScrollPosition.viewportDimension 同一口径）。
          final Size prevView = _view;
          _view = Size(
            cons.maxWidth.isFinite ? cons.maxWidth : 0,
            cons.maxHeight.isFinite ? cons.maxHeight : 0,
          );
          // **视口宽度变了 ⟹ 这一帧不许上报页号。**
          //
          // 为什么：`_maxOffX = _contentW - _view.width`，视口变窄 ⟹ `_maxOffX`
          // 变大 ⟹ `_centeredX` 变大 ⟹ `_off.dx` 被重设 ⟹ `_setOff` 调
          // `_reportRow()` ⟹ 宿主以为用户翻页了。
          //
          // 用户报的现象：「双书打开或者拆分视图了，epub 只要被挤到就会翻页」。
          // 挤压只改视口宽度，**不该改变读到第几页** —— 页号是纵向位置，
          // 与横向居中无关。
          //
          // BookxNote 没有这个问题：它用 QWebEngineView，横向居中由浏览器
          // 自己处理，不经过「上报页号」这条链路。
          if (prevView.width > 0 &&
              (prevView.width - _view.width).abs() > 0.5) {
            _beginSuppressRowReport();
          }
          // **首帧落位**：在算这一帧要建哪几行**之前**就把 `_off` 摆到
          // currentPage(+jumpPaperY)。这样第一帧画出来就是目标位置，
          // 不存在"先画第 0 页再跳"的闪光帧（台账 R36）。
          if (!_firstFrameLanded) {
            _firstFrameLanded = true;
            if (_view.height > 0 && _rows > 0) {
              final int pg = widget.currentPage.clamp(
                0,
                math.max(0, widget.pageCount - 1),
              );
              final int row = widget.twoUp ? slotOfPage(pg, false) : pg;
              final Offset? restore = widget.restorePageAnchor;
              if (restore != null) {
                _off = _offsetForPageAnchor(restore);
              } else {
                final EpubViewport vp = EpubViewport(
                  rowOffset: pagedRowOffset(
                    paper: widget.paper,
                    zoom: widget.zoom,
                    row: row,
                  ),
                  zoom: widget.zoom,
                  pad: kPagedPad,
                  contentOriginY: widget.contentOriginY,
                );
                _off = _clampOff(
                  Offset(_centeredX, vp.offsetFor(widget.jumpPaperY ?? 0)),
                );
              }
              _tx.value = _matrixFor(_off);
              _lastLandAt = DateTime.now();
              Log.instance.info(
                'anchor',
                'ANCHOR-FIRST-FRAME page=$pg '
                    'off=${_off.dy.toStringAsFixed(1)}',
              );
            }
          }
          // 记下「这一帧真的建了哪一窗、什么几何」：_syncRows 拿它作比对。
          _builtSig = _rowSig();
          _maybeReclamp();
          // **只建可见行 ±1**：旧版由 ListView.builder 保证，现在由这里的窗口保证。
          // 内容盒把整本的高度**占死**（SizedBox），所以 IV 的边界夹取、行位置
          // 反算都不依赖「建没建出来」——万页书在这一层永远只有三五行元素。
          // **`panEnabled` 也要吃 `frozenSelected`**（用户 2026-11-25：「EPUB 为啥
          // 还能拖动页面？但是 PDF 没问题？」）。
          //
          // 早先只改了 `SingleChildScrollView.physics`（那条管滚轮/滚动条），
          // 但 EPUB 的拖动走的是这个 `InteractiveViewer.panEnabled` ⟹ 仍然能拖页。
          // PDF 不拖是因为它的滚动容器在 pdfrx 里，不吃这条。
          return ValueListenableBuilder<bool>(
            valueListenable: PagedCaptureLayer.frozenSelected,
            builder: (BuildContext _, bool frozenSel, Widget? __) =>
                pdfiv.InteractiveViewer(
                  // 原生捏合预览：与 PDF 同一条 fork IV scale 手势/焦点/constrainPinch；
                  // zoom 变化时 _ivRev 重建 IV 状态，清掉手势结束的 snap 控制。
                  key: ValueKey<String>('scroll-iv-$_ivRev'),
                  constrained: false,
                  scaleEnabled: true,
                  minScale: kViewMinScale / (widget.zoom > 0 ? widget.zoom : 1.0),
                  maxScale: math.max(
                    kViewMinScale / (widget.zoom > 0 ? widget.zoom : 1.0),
                    kViewMaxScale / (widget.zoom > 0 ? widget.zoom : 1.0),
                  ),
                  scaleGestureSensitivity: 1.0,
                  constrainPinch: _isDesktopPlatform,
                  onInteractionStart: _onNativeInteractionStart,
                  onInteractionUpdate: _onNativeInteractionUpdate,
                  onInteractionEnd: _onNativeInteractionEnd,
                  panEnabled:
                      widget.scrollEnabled && !frozenSel && _panAllowed, // 拿笔/纸内鼠标笔不许拖页
                  boundaryMargin:
                      EdgeInsets.zero, // 边界 = 内容盒 ⇒ 与旧 min/maxExtent 同范围
                  // 与 PDF 同一条惯性通道：pdfrx 宿主传 ClampingScrollPhysics；
                  // 不传时 IV 走老的 FrictionSimulation，松手减速曲线和停点都不同。
                  scrollPhysics: const ClampingScrollPhysics(),
                  // 普通/Shift 滚轮由本舞台自己的 Listener 平移；不给 IV 处理，
                  // 否则 scaleEnabled=true 会把普通滚轮当缩放（幽灵缩放）。
                  // 滚轮入口仅此一处；Ctrl+滚轮由外层 _pagedZoomLayer 接。
                  onWheelDelta: (PointerScrollEvent _) {},
                  transformationController: _tx,
                  child: _content(),
                ),
          );
        },
      ),
    );
  }

  /// 该建的行窗口：可见行 ±1（与旧 ListView 的 cacheExtent 同义 —— 快速连滚
  /// 一两行时先建好，不至于露白底）。null = 这一帧建不了（还没布局/空书）。
  ({int lo, int hi})? _rowWindow() {
    final double step = _step;
    final int n = _rows;
    if (!step.isFinite || step <= 0 || n <= 0 || _view.isEmpty) return null;
    // **主轴偏移**（纵向 `_off.dy` / 横向 `_off.dx`）—— 横向档行沿 X 堆叠。
    //
    // 用 `_step` 直接反推，**不用 `pagedRowAtExtent`**：后者内部恒按页高算
    // （`pagedRowStep`），横向档的步长是页宽，用它会把行号算错。
    int rowAt(double at) => ((at - kPagedPad) / step).floor().clamp(0, n - 1);
    final int lo = math.max(0, rowAt(_mainOff) - 1);
    final int hi = math.min(n - 1, rowAt(_mainOff + _mainView) + 1);
    return (lo: lo, hi: hi);
  }

  /// 已经建出来的那一窗行及其几何。与 [_rowSig] 一比才知道要不要重建。
  ({int lo, int hi, double step, double contentW, double totalH, int rev})?
  _builtSig;

  /// 按行号存的纸。**几何一变就整表作废**（行宽/行位/内容宽都跟着倍率走）。
  ///
  /// 为什么要有它：窗口每挪一格，[_content] 会重摆整窗（±1）那几行。不缓存
  /// 的话，留在窗口里的那些行会被反复叫 pageAt —— 旧 ListView.builder 只对
  /// 「进入缓存区的行」调一次 itemBuilder，这条底线得保住（万页书不许卡）。
  final Map<int, Widget> _rowWidgets = <int, Widget>{};
  int? _selectionRow;

  void retainSelectionPage(int? page) {
    final row = page == null ? null : _rowOfPage(page);
    if (_selectionRow == row || !mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) retainSelectionPage(page);
      });
      return;
    }
    setState(() => _selectionRow = row);
  }

  double _rowWidgetStep = -1;

  /// 整本内容那一张「纸带」：尺寸占死，只摆 [_builtWindow] 那几行。
  Widget _content() {
    final double step = _step;
    final double contentW = _contentW;
    final double rowW = _rowW;
    final double totalH = _totalH;
    // 横向档的交叉轴量（纵向档用不到，但一起算出来让定位代码只有一份）。
    final double contentH = _totalH;
    final double rowH = widget.paper.height * widget.zoom;
    final List<Widget> rows = <Widget>[];
    final ({
      int lo,
      int hi,
      double step,
      double contentW,
      double totalH,
      int rev,
    })?
    sig = _builtSig;
    if (sig != null && step.isFinite && step > 0) {
      if (_rowWidgetStep != step) {
        _rowWidgets.clear();
        _rowWidgetStep = step;
      }
      final rowIndices = <int>{
        for (int row = sig.lo; row <= sig.hi; row++) row,
        if (_selectionRow != null) _selectionRow!,
      }.toList()..sort();
      for (final row in rowIndices) {
        final Widget child = _rowWidgets.putIfAbsent(row, () {
          final List<int> pages = pagedPagesInRow(
            row: row,
            pageCount: widget.pageCount,
            twoUp: widget.twoUp,
          );
          if (pages.length == 1) return widget.pageAt(pages.first);
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (int i = 0; i < pages.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: pagedPaperGapX),
                widget.pageAt(pages[i]),
              ],
            ],
          );
        });
        // **轴向中性定位**：纵向行沿 Y 堆叠、X 居中；横向行沿 X 堆叠、Y 居中。
        final double mainAt = kPagedPad + row * step;
        final double crossAt = widget.horizontal
            ? (contentH - rowH) / 2
            : (contentW - rowW) / 2;
        rows.add(
          Positioned(
            // 测试口径用（只建可见行那条）：行 key 让「这一行的矩形」可寻。
            key: ValueKey<String>('paged-row-$row'),
            left: widget.horizontal ? mainAt : crossAt,
            top: widget.horizontal ? crossAt : mainAt,
            child: child,
          ),
        );
      }
    }
    final Widget Function(double, double, Rect Function(int))? layer =
        widget.contentLayer;
    return SizedBox(
      width: contentW,
      height: totalH,
      child: Stack(
        children: <Widget>[
          ...rows,
          if (layer != null)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: false,
                child: layer(
                  contentW,
                  totalH,
                  // 纸在**内容坐标**里的矩形（与上面 Positioned 的 top/left 同一口径）。
                  (int page) {
                    final int row = widget.twoUp
                        ? slotOfPage(page, false)
                        : page;
                    final double rowW2 =
                        pagedRowWidth(widget.paper, widget.twoUp) * widget.zoom;
                    final double w = widget.twoUp
                        ? (widget.paper.width * 2 + pagedPaperGapX) *
                              widget.zoom
                        : widget.paper.width * widget.zoom;
                    return Rect.fromLTWH(
                      (contentW - rowW2) / 2,
                      kPagedPad + row * step,
                      w,
                      widget.paper.height * widget.zoom,
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 一屏档滚轮翻一屏的累计阈值（逻辑像素）。
///
/// 触控板一次轻扫会连发几十个小 delta，一个 delta 就翻一页会一口气翻十几页。
/// 累计到这个位移才算一格滚轮 —— 接近 Windows 传统滚轮一格（wParam 120）
/// 折算后的量级。
const double kPagedWheelPageStep = 60;

/// 触发一次翻页后的冷却（毫秒）。
///
/// 高精度触控板的惯性事件在手指抬起之后还会继续来一阵；没有冷却，「一翻翻一
/// 整页」会变成连翻。冷却只压住同一阵惯性，不是禁止滚动。
const int kPagedWheelCooldownMs = 120;

/// 滚轮累计量与冷却。跨事件带着走，所以是个对象而不是局部变量。
///
/// 只认「同方向续着滚」：方向一反就清零重算，否则「往下滚一点、再往上滚一点」
/// 会莫名其妙翻一页。
class PagedWheelAccumulator {
  double _dy = 0;

  /// 上一次翻页的时刻。null = 还没翻过 —— 带默认值 0 会让「时钟也从 0 开始」
  /// 的第一格滚轮落进冷却里（测试里就是这么抓到的）。
  int? _firedAt;

  /// 攒了多少（测试要看得见内部状态）。
  double get pending => _dy;

  /// 喂一次滚轮位移，返回这一格滚轮要翻几屏（0 = 还没攒够，不翻）。
  ///
  /// 正值 = 往下滚 = 下一屏，负值 = 上一屏。冷却期内把累计量吃掉但不翻页，
  /// 否则冷却一过会补翻一次（手感是「手已经停了，它自己又翻了一页」）。
  int feed(double dy, {required int nowMs, required double stepPx}) {
    if (dy == 0 || !dy.isFinite) return 0;
    final double step = stepPx.isFinite && stepPx > 0
        ? stepPx
        : kPagedWheelPageStep;
    if (_dy != 0 && dy.sign != _dy.sign) _dy = 0;
    _dy += dy;
    if (_dy.abs() < step) return 0;
    final int dir = _dy > 0 ? 1 : -1;
    final int? fired = _firedAt;
    if (fired != null && nowMs - fired < kPagedWheelCooldownMs) {
      _dy = 0;
      return 0;
    }
    _firedAt = nowMs;
    _dy = 0;
    return dir;
  }

  /// 换书 / 换视图时清零：上一本书最后那半格滚轮不该算到这一本头上。
  void reset() {
    _dy = 0;
    _firedAt = null;
  }
}

/// 翻一屏前进几页。**唯一**的步长口径：[_turn] 与滚轮都问它。
///
/// 一屏档双页 = 2（一屏两页），其余 1。连续档也是 1 —— 它的滚轮不翻页，但
/// 键盘 / 底栏那两个箭头仍然一页一页走（那才是「滚一下看一段」的手感）。
int pagedTurnPages(ReaderViewMode mode) =>
    mode.columns == 2 && !mode.isScroll ? 2 : 1;

/// 一屏档滚轮翻一屏是几页：单页 [pagedTurnPages] = 1、双页 = 2。
///
/// 连续档回 0 —— 那里的滚轮本来就该是滚动（见 [PagedScrollStage]），不是
/// 「翻 0 页」。
int pagedWheelScreenPages(ReaderViewMode mode) {
  if (mode.isScroll) return 0;
  return pagedTurnPages(mode);
}

/// 一屏档（单页 / 双页）的容器：纸**居中**摆好，纵向可滚。
///
/// 居中是横竖两个方向：纸比视口矮时上下留白相等（只横向居中是早先那版的
/// 缺口，截图里双页贴顶、下面一大片空白）；纸比视口高时从顶部排起。
///
/// 为什么一屏档也需要滚动容器：适合宽度下纸恒高过舞台（420×630 的纸在 1400
/// 宽的窗口里被放到约 3 倍，高 1900），没有它就只能看见上半张。这与
/// reader_page.dart 的 _pageStage 是同一个做法（它同样套了 SingleChildScrollView）。
///
/// 它**自己不挂 Scrollbar**：舞台右缘那条 PageScrollRail 就是滚动条，两条同时
/// 出现正是用户报的「两条滚动条」。这里只把系统的自动挂条关掉。
///
/// 控制器归这个组件自己持有：交给调用方（或 primary: true）会在拆分时让两格
/// 抢同一个 PrimaryScrollController。
class PagedPageStage extends StatefulWidget {
  const PagedPageStage({
    super.key,
    required this.child,
    this.zoom = 1,
    this.pageIdentity = 0,
    this.panAllowedAt,
    this.onNativeZoom,
    this.restorePageAnchor,
    this.measurePaperGlobal,
    this.onAnchorPaper,
    this.onWheelTurn,
    this.paperDisplaySize,
    this.scrollEnabled = true,
    this.jumpToken = 0,
    this.jumpToTop = false,
    this.panKey,
    this.horizontal = false,
  });

  /// 中键平移通道的键（见 [PagedScrollStage.panKey] 与 [MiddlePan]）。
  final String? panKey;

  /// 横向一屏档的滚动轴；默认保持纵向行为。
  final bool horizontal;

  final Size? paperDisplaySize;

  final Widget child;
  final double zoom;
  final int pageIdentity;
  /// 同 [PagedScrollStage.panAllowedAt]：设备×纸面平移许可。
  final bool Function(Offset global, PointerDeviceKind? kind)? panAllowedAt;

  /// 同 [PagedScrollStage.onNativeZoom]：IV 原生缩放的提交口。
  final void Function(double factor, Offset focalGlobal)? onNativeZoom;
  final Offset? restorePageAnchor;
  final Rect? Function()? measurePaperGlobal;
  final ValueChanged<Offset>? onAnchorPaper;

  /// 拿笔时关掉滚动，理由同 [PagedScrollStage.scrollEnabled]。
  final bool scrollEnabled;

  /// 「请把这张纸滚回顶部」的信号计数器。
  ///
  /// 一屏档里纸可能比视口高（缩放后），翻页后必须回到纸顶，否则用户看到的是
  /// 上一页那个滚动位置的中间截断。同样用**计数器**而不是 bool：连续两次跳同一页
  /// 也要生效。
  final int jumpToken;

  /// 跳页时是否回到纸顶（一屏档恒为 true；连续档不用这个字段）。
  final bool jumpToTop;

  /// 滚轮把这张纸滚到边之后，再往外滚一格就翻一屏：[-1] 上一屏 / [+1] 下一屏。
  ///
  /// 只在**一屏档**给（连续档的滚轮就该是滚动，见 [PagedScrollStage]）。
  /// 「滚到底了没有」这个判据只有这里判得对：控制器在这个 State 里，外层
  /// 那道 Listener 看到的只是「有滚轮事件」，看不到滚动位置。
  final ValueChanged<int>? onWheelTurn;

  @override
  State<PagedPageStage> createState() => PagedPageStageState();
}

class PagedPageStageState extends State<PagedPageStage> {
  // 与连续档 / pdfrx 同一只 fork InteractiveViewer：矩阵 = 平移真值。
  // 一屏档不再用 SingleChildScrollView（两套滚动物理、鼠标拖页门控、惯性不同源）。
  final TransformationController _tx = TransformationController();
  final PagedWheelAccumulator _wheel = PagedWheelAccumulator();
  /// 内容盒（ConstrainedBox > Center > child）自己量出的尺寸：一屏档的 child
  /// 可能是单页/双页 Row，paperDisplaySize 只给单页，夹取边界必须问真实内容。
  final GlobalKey _contentKey = GlobalKey();
  Offset _off = Offset.zero;
  Size _view = Size.zero;
  bool _syncing = false;
  bool _clampScheduled = false;
  bool _restoringAnchor = false;
  bool _anchorPending = true;
  Size? _anchorViewport;

  /// 捏合/Ctrl+滚轮提交的焦点：全局落点 + 缩放前该点对应的纸面坐标。
  Offset? _zoomFocusGlobal;
  Offset? _zoomFocusPaper;
  bool _zoomFocusPending = false;

  bool _panAllowed = true;
  int _ivRev = 0;
  Offset? _nativeFocalGlobal;
  void _onNativeInteractionStart(ScaleStartDetails d) {
    _nativeFocalGlobal = d.focalPoint;
  }

  void _onNativeInteractionUpdate(ScaleUpdateDetails d) {
    _nativeFocalGlobal = d.focalPoint;
  }

  void _onNativeInteractionEnd(ScaleEndDetails d) {
    final double s = _tx.value.getMaxScaleOnAxis();
    final Offset? focal = _nativeFocalGlobal;
    _nativeFocalGlobal = null;
    if ((s - 1).abs() <= 0.001 || focal == null) return;
    final cb = widget.onNativeZoom;
    if (cb == null) {
      // 没接宿主（测试等）：矩阵还原为当前纯平移，不留预览 scale。
      _syncing = true;
      try {
        _tx.value = _matrixFor(_off);
      } finally {
        _syncing = false;
      }
      return;
    }
    Log.instance.info(
      'zoom',
      'NATIVE-SCALE s=${s.toStringAsFixed(3)} ',
    );
    cb(s, focal);
  }

  void _notePanDevice(PointerEvent e) {
    final bool next = widget.panAllowedAt?.call(e.position, e.kind) ?? true;
    if (next == _panAllowed || !mounted) return;
    setState(() => _panAllowed = next);
  }

  /// 当前平移真值（测试/宿主只读）。
  Offset get scrollOffset => _off;
  double get mainOffset => widget.horizontal ? _off.dx : _off.dy;
  double get maxScrollExtent {
    final Size c = _contentExtent();
    return math.max(
      0.0,
      widget.horizontal ? c.width - _view.width : c.height - _view.height,
    );
  }

  /// 公开的位移命令（旧 ScrollPosition.jumpTo 的等价物；测试与宿主用）。
  void jumpMainTo(double pixels) {
    _setOff(
      widget.horizontal
          ? Offset(pixels, _off.dy)
          : Offset(_off.dx, pixels),
    );
  }

  Size _contentExtent() {
    final RenderBox? ro =
        _contentKey.currentContext?.findRenderObject() as RenderBox?;
    if (ro != null && ro.hasSize) return ro.size;
    final Size? want = widget.paperDisplaySize;
    return Size(
      math.max(_view.width, want?.width ?? 0),
      math.max(_view.height, want?.height ?? 0),
    );
  }

  Offset _clampOff(Offset o) {
    final Size c = _contentExtent();
    final double maxX = math.max(0.0, c.width - _view.width);
    final double maxY = math.max(0.0, c.height - _view.height);
    return Offset(o.dx.clamp(0.0, maxX), o.dy.clamp(0.0, maxY));
  }

  Matrix4 _matrixFor(Offset o) =>
      Matrix4.translationValues(-o.dx, -o.dy, 0);

  void _onMatrixChanged() {
    if (_syncing) return;
    final Matrix4 m = _tx.value;
    // 原生捏合中：scale ≠ 1 是预览态，由 onInteractionEnd 统一提交纸倍率。
    if ((m.getMaxScaleOnAxis() - 1).abs() > 0.001) return;
    final Offset next = _clampOff(Offset(-m[12], -m[13]));
    final bool same = (next.dx - _off.dx).abs() < 0.001 &&
        (next.dy - _off.dy).abs() < 0.001;
    if (same) return;
    _off = next;
    _maybeReclamp();
    _scheduleReportAnchor();
  }

  /// 矩阵/平移改了之后，纸的屏幕位置要等这一帧布局才更新；
  /// `measurePaperGlobal` 只能在帧后读，不能像旧 ScrollController 那样当场报
  /// （否则刚写矩阵时读到的还是旧位置，锚点恒为 0，重开直接回到页顶）。
  bool _reportScheduled = false;
  void _scheduleReportAnchor() {
    if (_reportScheduled) return;
    _reportScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reportScheduled = false;
      if (mounted) _reportAnchor();
    });
  }

  /// 帧末把越界矩阵拉回（只会在内容/视口尺寸变化后发生；拖拽由 IV 自己夹取）。
  void _maybeReclamp() {
    if (_clampScheduled) return;
    if ((_tx.value.getMaxScaleOnAxis() - 1).abs() > 0.001) return;
    final Offset clamped = _clampOff(_off);
    final Matrix4 m = _tx.value;
    final bool matrixOk = (m[12] + clamped.dx).abs() < 0.01 &&
        (m[13] + clamped.dy).abs() < 0.01;
    if (matrixOk) return;
    _clampScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _clampScheduled = false;
      if (!mounted) return;
      final Offset fixed = _clampOff(_off);
      _off = fixed;
      _syncing = true;
      try {
        _tx.value = _matrixFor(fixed);
      } finally {
        _syncing = false;
      }
      _scheduleReportAnchor();
    });
  }

  /// 把平移落到 [want]（夹取后写矩阵）。[report] 关掉给恢复锚点用。
  void _setOff(Offset want, {bool report = true}) {
    final Offset next = _clampOff(want);
    final bool same = (next.dx - _off.dx).abs() < 0.001 &&
        (next.dy - _off.dy).abs() < 0.001;
    if (same) {
      _maybeReclamp();
      return;
    }
    _off = next;
    _syncing = true;
    try {
      _tx.value = _matrixFor(next);
    } finally {
      _syncing = false;
    }
    if (report) _scheduleReportAnchor();
  }

  /// 宿主在提交缩放前调用：记住焦点纸面坐标，新倍率布局后把它送回同一屏幕点。
  void setZoomAnchorGlobal(Offset global) {
    final Rect? paper = widget.measurePaperGlobal?.call();
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (paper == null || box == null || !box.hasSize || widget.zoom <= 0) {
      return;
    }
    _zoomFocusGlobal = global;
    _zoomFocusPaper = (global - paper.topLeft) / widget.zoom;
    _zoomFocusPending = true;
  }

  void _restoreZoomFocus() {
    final Offset? focal = _zoomFocusGlobal;
    final Offset? p = _zoomFocusPaper;
    _zoomFocusGlobal = null;
    _zoomFocusPaper = null;
    _zoomFocusPending = false;
    if (!mounted || focal == null || p == null) return;
    final Rect? paper = widget.measurePaperGlobal?.call();
    if (paper == null) return;
    final Offset current = paper.topLeft + p * widget.zoom;
    final Offset delta = current - focal;
    _restoringAnchor = true;
    try {
      _setOff(_off + delta, report: false);
    } finally {
      _restoringAnchor = false;
      _anchorPending = false;
    }
    _scheduleReportAnchor();
  }

  /// 宿主先切到目标页，布局完成后再由纸面真值换算落位。
  void mirrorPaperAnchor(int page, Offset paperAnchor) {
    if (!mounted || page != widget.pageIdentity || !widget.scrollEnabled ||
        PagedCaptureLayer.frozenSelected.value || widget.zoom <= 0 ||
        !paperAnchor.isFinite) return;
    final Rect? paper = widget.measurePaperGlobal?.call();
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (paper == null || box == null || !box.hasSize) return;
    final Offset shift = paper.topLeft + paperAnchor * widget.zoom - box.localToGlobal(Offset.zero);
    _restoringAnchor = true;
    try {
      _setOff(_off + shift, report: false);
    } finally {
      _restoringAnchor = false;
    }
  }

  void _reportAnchor() {
    if (_restoringAnchor || _anchorPending || !mounted || widget.zoom <= 0) {
      return;
    }
    final Rect? paper = widget.measurePaperGlobal?.call();
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (paper == null || box == null || !box.hasSize) return;
    final Offset point =
        (box.localToGlobal(Offset.zero) - paper.topLeft) / widget.zoom;
    widget.onAnchorPaper?.call(
      Offset(
        point.dx.clamp(0.0, paper.width / widget.zoom),
        point.dy.clamp(0.0, paper.height / widget.zoom),
      ),
    );
  }

  void _restoreAnchor() {
    // initState 与首帧 build 各排过一次帧后恢复；IV 的矩阵位移要到下一帧布局
    // 才反映到 measurePaperGlobal，第二次重入会把同一段位移再加一遍（180→360）。
    if (!mounted || !_anchorPending) return;
    final Offset? anchor = widget.restorePageAnchor;
    if (anchor == null) {
      _anchorPending = false;
      return;
    }
    final Rect? paper = widget.measurePaperGlobal?.call();
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (paper == null || box == null || !box.hasSize) return;
    final Offset delta =
        paper.topLeft + anchor * widget.zoom - box.localToGlobal(Offset.zero);
    final double amount = widget.horizontal ? delta.dx : delta.dy;
    _restoringAnchor = true;
    try {
      _setOff(
        widget.horizontal
            ? Offset(_off.dx + amount, _off.dy)
            : Offset(_off.dx, _off.dy + amount),
        report: false,
      );
    } finally {
      _restoringAnchor = false;
      _anchorPending = false;
    }
    _scheduleReportAnchor();
  }

  void autoScrollAtGlobal(
    Offset global, {
    Duration elapsed = const Duration(milliseconds: 16),
  }) {
    if (!mounted ||
        !widget.scrollEnabled ||
        PagedCaptureLayer.frozenSelected.value) {
      return;
    }
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Offset position = box.globalToLocal(global);
    final Offset delta = pagedEdgeScrollDelta(
      position: position,
      viewport: box.size,
      horizontal: widget.horizontal,
      elapsed: elapsed,
    );
    final double amount = widget.horizontal ? delta.dx : delta.dy;
    if (amount == 0) return;
    scrollByPixels(widget.horizontal ? Offset(amount, 0) : Offset(0, amount));
  }

  void scrollByPixels(Offset delta) {
    if (!mounted ||
        !widget.scrollEnabled ||
        PagedCaptureLayer.frozenSelected.value) {
      return;
    }
    final double amount = widget.horizontal ? delta.dx : delta.dy;
    if (!amount.isFinite || amount == 0) return;
    _setOff(
      widget.horizontal
          ? Offset(_off.dx + amount, _off.dy)
          : Offset(_off.dx, _off.dy + amount),
    );
  }

  /// 中键平移：与连续档同一个矩阵平移真值，方向同旧 ScrollController。
  void _registerPan() {
    final String? key = widget.panKey;
    if (key == null) return;
    MiddlePan.registerPan(key, (Offset d) {
      if (!mounted) return;
      scrollByPixels(-d);
    });
  }

  @override
  void initState() {
    super.initState();
    _registerPan();
    _tx.addListener(_onMatrixChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _restoreAnchor());
  }

  @override
  void didUpdateWidget(covariant PagedPageStage old) {
    super.didUpdateWidget(old);
    if (old.zoom != widget.zoom) {
      _ivRev++;
      // 清掉原生捏合留在矩阵上的 scale：新纸按新 zoom 布局，矩阵只留平移；
      // 帧后 _restoreZoomFocus 再把焦点纸面点钉回同一屏幕位置。
      _syncing = true;
      try {
        _tx.value = _matrixFor(_off);
      } finally {
        _syncing = false;
      }
    }
    if (old.jumpToken != widget.jumpToken && widget.jumpToTop) {
      _anchorPending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _setOff(Offset.zero);
      });
    } else if (old.zoom != widget.zoom ||
        old.pageIdentity != widget.pageIdentity) {
      _anchorPending = true;
      final bool useZoomFocus =
          old.zoom != widget.zoom && _zoomFocusPaper != null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (useZoomFocus) {
          _restoreZoomFocus();
        } else {
          _restoreAnchor();
        }
      });
    }
  }

  @override
  void dispose() {
    final String? key = widget.panKey;
    if (key != null) MiddlePan.registerPan(key, null);
    _tx.removeListener(_onMatrixChanged);
    _tx.dispose();
    super.dispose();
  }

  void handleWheelSignal(PointerScrollEvent e) => _onWheel(e);

  /// 普通滚轮（Ctrl 滚轮 = 缩放，归外层，这里不接）。
  ///
  /// 与连续档同一条换轴公式；纸还能往这个方向滚先滚页（矩阵平移），滚到边
  /// 才按累计量翻页。触摸板滚动交给 IV 原生（不在这里重复吃）。
  void _onWheel(PointerScrollEvent e) {
    final ValueChanged<int>? turn = widget.onWheelTurn;
    if (turn == null) return;
    if (e.kind == PointerDeviceKind.trackpad) return;
    final double wheelY = e.scrollDelta.dy;
    if (!wheelY.isFinite || wheelY == 0) return;
    if (HardwareKeyboard.instance.isControlPressed) return;
    double rawDx = -e.scrollDelta.dx;
    double rawDy = -e.scrollDelta.dy;
    if (HardwareKeyboard.instance.isShiftPressed &&
        rawDy != 0 &&
        rawDx == 0) {
      rawDx = rawDy;
      rawDy = 0;
    }
    final double dx = rawDx * kViewWheelStepRatio;
    final double dy = rawDy * kViewWheelStepRatio;
    final Offset delta =
        widget.horizontal ? Offset(dy, dx) : Offset(dx, dy);
    if (delta.dx != 0 || delta.dy != 0) {
      _setOff(Offset(_off.dx - delta.dx, _off.dy - delta.dy));
    }
    final double maxMain = maxScrollExtent;
    final double curMain = mainOffset;
    if (maxMain > 0.5) {
      final bool more =
          wheelY > 0 ? curMain < maxMain - 0.5 : curMain > 0.5;
      if (more) return;
    }
    final int dir = _wheel.feed(
      wheelY,
      nowMs: DateTime.now().millisecondsSinceEpoch,
      stepPx: kPagedWheelPageStep,
    );
    if (dir == 0) return;
    turn(dir);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(kPagedPad),
      child: ScrollConfiguration(
        behavior: const NoAutoBarBehavior(),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints cons) {
            final double viewportW =
                cons.maxWidth.isFinite ? cons.maxWidth : 0;
            final double viewportH =
                cons.maxHeight.isFinite ? cons.maxHeight : 0;
            final Size viewport = Size(viewportW, viewportH);
            _view = viewport;
            if (_anchorViewport != viewport || _anchorPending) {
              _anchorViewport = viewport;
              _anchorPending = true;
              if (!_zoomFocusPending) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _restoreAnchor(),
                );
              }
            }
            _maybeReclamp();
            return Listener(
              onPointerSignal: (PointerSignalEvent e) {
                if (e is PointerScrollEvent) handleWheelSignal(e);
              },
              onPointerDown: _notePanDevice,
              onPointerMove: _notePanDevice,
              child: ValueListenableBuilder<bool>(
                valueListenable: PagedCaptureLayer.frozenSelected,
                builder: (BuildContext _, bool frozenSel, Widget? __) =>
                    pdfiv.InteractiveViewer(
                      // 接线同连续档/pdfrx：原生捏合预览 + 焦点/约束，zoom 提交后
                      // _ivRev 重建 IV 状态并清掉手势 snap 控制。
                      key: ValueKey<String>('page-iv-$_ivRev'),
                      constrained: false,
                      scaleEnabled: true,
                      minScale: kViewMinScale / (widget.zoom > 0 ? widget.zoom : 1.0),
                      maxScale: math.max(
                        kViewMinScale / (widget.zoom > 0 ? widget.zoom : 1.0),
                        kViewMaxScale / (widget.zoom > 0 ? widget.zoom : 1.0),
                      ),
                      scaleGestureSensitivity: 1.0,
                      constrainPinch: _isDesktopPlatform,
                      onInteractionStart: _onNativeInteractionStart,
                      onInteractionUpdate: _onNativeInteractionUpdate,
                      onInteractionEnd: _onNativeInteractionEnd,
                      panEnabled:
                          widget.scrollEnabled && !frozenSel && _panAllowed,
                      boundaryMargin: EdgeInsets.zero,
                      scrollPhysics: const ClampingScrollPhysics(),
                      // 普通滚轮由本舞台的滚轮平移/翻页按钮接管；不让 IV 缩放。
                      onWheelDelta: (PointerScrollEvent _) {},
                      transformationController: _tx,
                      child: ConstrainedBox(
                        key: _contentKey,
                        constraints: BoxConstraints(
                          minWidth: math.max(
                            viewportW,
                            widget.horizontal
                                ? (widget.paperDisplaySize?.width ?? 0)
                                : 0,
                          ),
                          minHeight: math.max(
                            viewportH,
                            widget.paperDisplaySize?.height ?? 0,
                          ),
                        ),
                        child: Center(child: widget.child),
                      ),
                    ),
              ),
            );
          },
        ),
      ),
    );
  }
}
