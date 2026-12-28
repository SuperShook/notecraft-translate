// Notecraft · 分页纸上的墨层：笔迹落在**页坐标系**里
//
// 连续流那套墨层（reader/ink/ink_layer.dart）的坐标契约是「笔迹点 = 窗格局部
// 坐标，paneRects = 舞台坐标下的窗格矩形」。分页舞台看着像同一件事（每张纸都
// 是一个矩形），其实是另一件事：
//
//   * 窗格是**稳定的**：连续流里 pane 1 永远是那一块网页，墨挂在它上面就对了。
//   * 纸是**流动的**：pane 1 今天是第 3 页、翻一下就变成第 4 页。只按窗格记，
//     第三页写的字会跟着跑到第四页上去。
//
// 所以分页这一层在窗格之上多记一个**页号**，并且把点存成**纸张坐标**（point，
// 原点在纸左上角）而不是屏幕像素：纸张坐标不随缩放与平移变，只有「显示时乘
// 倍率」这一步跟它们有关。换页、缩放、平移因此都不需要任何补偿。
//
// 三条与连续流刻意的差异，都是上面那条决定的：
//   1. 落笔点除以显示倍率存（纸张坐标），画的时候再乘回去 —— 否则 200% 缩放下
//      写的字，缩回 100% 会缩水一半。
//   2. 每一笔打上 page，画的时候只画本页的那些。
//   3. 橡皮擦的扫掠也带 page，只能擦到本页的墨。
//
// 另外两件事也归这一层自己，不指望宿主：
//   4. 墨迹夹在纸内。落笔与每个采样点入栈前就夹进纸张矩形（数据合法），画面上
//      再套一层与纸同圆角的裁剪（视觉不越界）。只做一半迟早露馅：只裁剪的话，
//      纸外的点仍存着，缩放 / 换排版后又会从别处冒出来；只夹数据的话，笔宽与
//      抗锯齿还有半个像素压在圆角外。
//   5. 橡皮擦是**圆形笔刷**，不是框选。圆心跟着指针，半径内的墨整条擦掉。
//      分页舞台上没有「拖出矩形」那一档（EraserMode.block 到这里退化成本笔刷）。
//
// 撤销栈不在这里：整条栈还是宿主那一个 [InkController]，分页只是「另一种落点」。

import 'dart:async';

import '../ink/gif_frames.dart';

import 'dart:ui' as ui;

import '../input/wintab_client.dart';

import 'package:flutter/gestures.dart'
    show
        DragStartBehavior,
        DragEndDetails,
        DragStartDetails,
        DragUpdateDetails,
        PanGestureRecognizer,
        PointerCancelEvent,
        PointerDeviceKind,
        PointerDownEvent,
        PointerExitEvent,
        PointerHoverEvent,
        PointerMoveEvent,
        PointerUpEvent;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:clipper2/clipper2.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

import '../../app/log.dart';
import '../ink/image_painter.dart';
import '../ink/image_stroke.dart';
import '../ink/ink_display_color.dart';
import '../ink/ink_layer.dart';
import '../tools/ink_model.dart';
import 'pointer_policy.dart';

/// **矩形留痕框的颜色兜底**（用户裁定 2026-11-04）。
///
/// 留痕框本质是笔记摘录，**与高亮同级**：颜色必须与主题解耦。高亮之所以不变色，
/// 是因为颜色存在 PagedMark.color 里、画的时候直接用；矩形框走的是墨层，而墨层
/// 在色值为空时用 inkColor（主题墨色）兜底 —— 于是深色主题一来就跟着变。
/// 这里只给 rect 工具一个固定色兜底；手写等其余工具保持原样（本就该随主题走）。
const Color kRectTraceColor = Color(0xFF2F6FEB);

Color _inkFallbackFor(Stroke s, Color inkColor) => s.tool == InkTool.rect
    ? (s.color ?? kRectTraceColor)
    : (s.color ?? inkColor);

/// 解析出最终**显示**色：兜底色 + （深色主题时）中性色明度反转。
Color _inkOf(Stroke s, Color inkColor, bool invertBW) {
  final Color c = _inkFallbackFor(s, inkColor);
  return invertBW ? invertBlackWhiteColor(c) : c;
}

// ── 分页舞台上「这一支工具由哪一层接指针」──────────────────────────────────
//
// 分页纸上有两层互相盖着的指针层：文字选择层（拖选出选区）与墨层（落笔画墨）。
// 同一时刻**只能有一层**接指针：两层都接 = 谁先到谁赢，两层都不接 = 纸是死的。
//
// 判据只在这一处，因为它是双向的：说「选择层接」等于说「墨层让开」，分成两个
// 函数写就必然有一天一个改了另一个没改。返回值用**具名字段**而不是两个布尔，
// 调用方读 `.selection` / `.ink`，没有中间那个 bool 可以顺手取反 ——
// 这里曾经在宿主里被写成 `active: !_selectable`，默认工具是「指针」，
// 于是分页舞台的文字选择一次都没进过场，而单测全绿（测试直接构造组件，
// 没有经过宿主这个判据）。

/// 两层覆盖层的指针归属。
class PagedPointerRouting {
  const PagedPointerRouting({required this.selection, required this.ink});

  /// 文字选择层接指针（拖选、按点命中）。
  final bool selection;

  /// 墨层接指针。**不含**笔模式开关：那个是 [InkController.enabled] 的事。
  final bool ink;
}

/// 这一支工具归哪一层。全项目唯一的判据 —— 宿主与墨层都读它。
PagedPointerRouting pagedPointerRouting(InkTool tool) {
  // 橡皮擦不产墨（[InkTool.drawsInk] 为 false）但确实要吃指针，单独拎出来；
  // 其余「不产墨」的工具（指针、文本高亮、下划线、插入类）都归选择层。
  final bool selection = tool != InkTool.eraser && !tool.drawsInk;
  return PagedPointerRouting(selection: selection, ink: !selection);
}

// ── 纸的形状与橡皮笔刷的尺寸 ────────────────────────────────────────────────

/// 纸的圆角，与纸张自己那一层（engines/page_canvas.dart 的 `NRadius.r6`）同值。
///
/// 墨层的裁剪必须与纸**同一个圆角**：切方了会在纸的四个圆角外留下一小块墨，
/// 切小了墨会盖住纸的圆角描边。所以这个数与画布那边是硬耦合的 —— 改一边就得
/// 改另一边，这里写死并注明出处，免得有人以为是随手取的 6。
const BorderRadius kPagedPaperClip = BorderRadius.all(Radius.circular(6));

/// 橡皮笔刷的默认半径（**纸张点**，不是显示像素）—— 与纸上的坐标同一口径，
/// 缩放时不需要任何补偿。
const double kPagedEraserRadius = 12.0;

/// 把一个**纸张坐标**的点夹进 [paper] 矩形。
///
/// [paper] 不是一张量得出来的纸（零 / 负 / 非有限）时**原样返回**：宁可让墨稍微
/// 越界，也不能把一整张纸的点全挤到同一个角落 —— 那看起来是「画了但什么都没有」，
/// 比越界更难查。这条判据单独成一个纯函数，是为了能直接测它（不必去构造一个
/// 量不到纸的糟糕布局）。
/// 这个点是不是在纸**范围内**。
///
/// 与 [pagedClampToPaper] 的区别是「问」而不是「改」：越界的点不该被夹回边界
/// 继续画（那会在纸边拖出一条假的直线），而应该让这一笔到此为止 ——
/// 用户的要求是「笔迹超过页面范围时断绝输入，只有超链接笔可以豁免」。
///
/// 量不到纸时返回 true（放行）：那种情况下没有可信的边界，拒绝一切输入会让
/// 「画了但什么都没有」，比越界更难查。
bool pagedInsidePaper(ui.Offset p, ui.Size paper) {
  if (!paper.width.isFinite ||
      !paper.height.isFinite ||
      paper.width <= 0 ||
      paper.height <= 0) {
    return true;
  }
  const double kSlack = 0.5;
  return p.dx >= -kSlack &&
      p.dy >= -kSlack &&
      p.dx <= paper.width + kSlack &&
      p.dy <= paper.height + kSlack;
}

/// 越界时要**切断**当前笔迹的工具。
///
/// 超链接笔（[InkTool.link]）豁免：它是「连到纸外一个目标」的动作，本来就该允许
/// 拖出去（用户原话「只有后续的超链接笔可以豁免」）。其余产墨工具越界即断。
bool pagedBreaksOnLeavingPaper(InkTool tool) => tool != InkTool.link;

ui.Offset pagedClampToPaper(ui.Offset p, ui.Size paper) {
  if (!paper.width.isFinite ||
      !paper.height.isFinite ||
      paper.width <= 0 ||
      paper.height <= 0) {
    return p;
  }
  return ui.Offset(
    p.dx.clamp(0.0, paper.width).toDouble(),
    p.dy.clamp(0.0, paper.height).toDouble(),
  );
}

/// 橡皮笔刷半径的全局可调口。
///
/// 为什么不是 [InkController] 上的字段：那一个类不属于本层（连续流、PDF、宿主
/// 都在读它），分页笔刷的尺寸是分页舞台自己的事。为什么是全局而不是纯私有状态：
/// 宿主以后接「橡皮大小」的 UI 时，只需要写 [radius] 这一个值，不必改
/// [PagedInkLayer] 的调用点。改成 [ValueNotifier] 是为了让开着的那几层**自动
/// 重画**，否则宿主改完半径得等下一次悬停才看得见新尺寸。
/// 橡皮的形状档位。
///
/// 只有两档：用户能感知的差别就是「圆」还是「方圆」，再多的档位在设置面板里
/// 只会变成一排看不懂的图标；长宽比由 [PagedEraserSettings.aspect] 单独调，
/// 那是连续量，不该混进枚举。
enum EraserShape { round, square }

class PagedEraserSettings {
  PagedEraserSettings._();

  /// 长宽比的合法区间：0 会把笔刷压成一条线（擦不掉也画不出来，用户只会以为
  /// 「橡皮坏了」），过大等于「一碰擦掉半页」，两头都不是能用的手感。
  static const double minAspect = 0.25;
  static const double maxAspect = 4.0;

  /// 方形橡皮的圆角 = 短边 × 这个比例（「圆角=小」）。
  ///
  /// 不留尖角：屏幕上那个半透明光标一旦有直角，看着就像选择框而不是笔刷，
  /// 用户会以为自己在框选（这正是以前那个 bug 的来源）。
  static const double squareCornerRatio = 0.15;

  /// 半径（纸张点）= **半宽**。写非法值（NaN / 0 / 负数）时回落到默认值。
  static final ValueNotifier<double> radius = ValueNotifier<double>(
    kPagedEraserRadius,
  );

  /// 形状。默认圆 = 改动前的老行为。
  static final ValueNotifier<EraserShape> shape = ValueNotifier<EraserShape>(
    EraserShape.round,
  );

  /// 长宽比（高 / 宽）。默认 1.0；只有 [EraserShape.square] 会用到它。
  static final ValueNotifier<double> aspect = ValueNotifier<double>(1.0);

  /// 三个设置合并后的**唯一**通知源。
  ///
  /// 合并放在这里而不是每个调用点各写一遍 `Listenable.merge`：调用点每 build
  /// 造一个新的 merge 对象，监听者会被反复注销再注册；而且以前只挂了 [radius]，
  /// 改形状/比例时那几层根本不会重画（用户改完设置却看不到光圈变样）。
  static final Listenable changes = Listenable.merge(<Listenable>[
    radius,
    shape,
    aspect,
  ]);

  /// 改半径并夹到合法范围。返回夹完之后真正生效的值。
  static double setRadius(double v) {
    radius.value = (v.isFinite && v > 0) ? v : kPagedEraserRadius;
    return radius.value;
  }

  /// 改形状。返回改完之后真正生效的值。
  static EraserShape setShape(EraserShape v) {
    shape.value = v;
    return shape.value;
  }

  /// 改长宽比并夹到 [minAspect]..[maxAspect]。返回夹完之后真正生效的值。
  static double setAspect(double v) {
    aspect.value = v.isFinite ? v.clamp(minAspect, maxAspect).toDouble() : 1.0;
    return aspect.value;
  }

  /// 生效的长宽比（读的时候再夹一次：宿主可以直接写 [aspect]，绕过 setAspect）。
  static double get effectiveAspect {
    final double a = aspect.value;
    return a.isFinite ? a.clamp(minAspect, maxAspect).toDouble() : 1.0;
  }

  /// 在 [center] 处生成一个笔刷形状 —— **全仓唯一的形状/比例判据**。
  ///
  /// 为什么必须有这个工厂：擦除遮罩（画布裁剪）、橡皮光标、（宿主的）命中判定
  /// 读的是同一片区域。只要有一处自己拼 `Rect/圆心+半径`，那条路就会悄悄
  /// 变回圆 —— 表现是「改方形后擦的是圆」或「光圈是方的但擦出来是圆的」。
  ///
  /// [halfW] 是给"生效半径"留的覆盖口：调用方可能被 widget 参数覆盖了半径
  /// （[PagedInkLayer.eraserRadius]），尺寸必须跟着那个数走，否则光标与擦除
  /// 范围不再相等。形状与比例仍然只有这一处判据。
  static EraseCircle blotAt(Offset center, {double? halfW}) {
    final double r = halfW ?? radius.value;
    final double w = (r.isFinite && r > 0) ? r : kPagedEraserRadius;
    if (shape.value == EraserShape.round) {
      // 半高 = 圆角 = 半宽 ⟹ 圆角矩形退化成圆，与改动前逐像素一致。
      return EraseCircle(center, w);
    }
    final double h = w * effectiveAspect;
    final double small = (w < h ? w : h) * squareCornerRatio;
    return EraseCircle(center, w, halfH: h, corner: small);
  }
}

/// [EraseCircle] → 画得出来的圆角矩形。
///
/// 圆（半高 == 圆角 == 半宽）时四角半径 = 半边长，四条边的圆弧互相接上，
/// 与 [Path.addOval] 是同一个形状 —— 这是"圆时与改动前完全等价"的落点。
/// [scale] 只用于光标（屏幕像素）；裁剪走 canvas.scale，传 1。
RRect pagedBlotRRect(EraseCircle blot, {double scale = 1}) {
  final double k = (scale.isFinite && scale > 0) ? scale : 1.0;
  final double hw = blot.halfW * k;
  final double hh = blot.halfH * k;
  final double maxC = (hw < hh ? hw : hh);
  final double raw = blot.corner * k;
  final double c = raw.isFinite
      ? raw.clamp(0.0, maxC > 0 ? maxC : 0.0).toDouble()
      : 0.0;
  return RRect.fromRectAndRadius(
    Rect.fromCenter(center: blot.center * k, width: hw * 2, height: hh * 2),
    Radius.circular(c),
  );
}

/// 裁剪用的擦除形状：**比存储的形状外扩 0.5pt**。
///
/// 裁剪是抗锯齿的，正好切在圆上会留下半透明的一圈墨边（用户看到「光标边缘
/// 没擦掉」）。外扩半个点把那一圈一起切掉，视觉上就等于「光标多大、擦多大」。
EraseCircle pagedClipBlot(EraseCircle e) => EraseCircle(
  e.center,
  e.halfW + 0.5,
  halfH: e.halfH + 0.5,
  corner: e.corner + 0.5,
);

/// 实时擦除的插值步长（纸张点）：0.4×短半轴，再夹到 0.75..8。
///
/// **≤0.5×短半轴是连续性判据，不是手感偏好**：步长超过半个笔刷，相邻两个形状
/// 之间就会留下一段没擦到的墨 —— 用户看到的就是「擦除一蹦一蹦的」。
/// 上下限只为了成本：下限让极小笔刷不至于插出成百个形状（一次拖动会变成上千
/// 步撤销），上限让大笔刷的步数与手速同量级。下限不能突破那条判据，所以最后
/// 与 0.5×短半轴取小 —— 判据压过成本。
///
/// 做成顶层函数是为了能直接单测「步长 ≤ 0.5×短半轴」这条不变量，不必合成手势。
double pagedEraseStepFor(EraseCircle blot) {
  final double shortSide = blot.halfW < blot.halfH ? blot.halfW : blot.halfH;
  if (!shortSide.isFinite || shortSide <= 0) return 1.0;
  final double soft = (shortSide * 0.4).clamp(0.75, 8.0).toDouble();
  final double hard = shortSide * 0.5;
  return soft < hard ? soft : hard;
}

/// **笔的粗细设置**（与 [PagedEraserSettings] 同一套做法）。
///
/// 值 = 笔的基础宽度（纸张点），落笔时写进 [Stroke.width] —— 所以**改粗细只
/// 影响以后画的笔迹**，已经画好的不会回溯变粗（那会破坏用户已排好的版面）。
/// 笔尖光标的直径直接读它 ⟹「光标多大 = 笔多粗」。
class PagedPenSettings {
  PagedPenSettings._();

  static const double minWidth = 0.6;
  static const double maxWidth = 16.0;

  /// 笔的宽度（纸张点）。默认 [kInkFreehandWidth]。
  static final ValueNotifier<double> width = ValueNotifier<double>(
    kInkFreehandWidth,
  );

  /// 改宽度并夹到合法范围。返回夹完之后真正生效的值。
  static double setWidth(double v) {
    final double clamped = v.clamp(minWidth, maxWidth);
    width.value = clamped.isFinite ? clamped : kInkFreehandWidth;
    return width.value;
  }
}

/// 一页纸上的墨层。
///
/// 外壳把它塞进**这张纸自己的** Stack 里（与标记层、选择层同一层），所以它的
/// 局部坐标就是纸的显示像素 —— 换算成纸张坐标只需要除以 [scale]。
class PagedInkLayer extends StatefulWidget {
  const PagedInkLayer({
    super.key,
    required this.controller,
    required this.pageIndex,
    required this.pane,
    required this.scale,
    this.bookKey = '',
    required this.inkColor,
    required this.accent,
    this.paperSize,
    this.eraserRadius,
    this.penWidth,
    this.pointerDevices,
    this.clipRect,
    this.images = const <ImageElement>[],
    this.imageBytesOf,
    this.liveImageRects = const <String, Rect>{},
    this.liveTick = 0,
    this.liveImageRepaint,
    this.liveRectStroke,
    this.liveRectBox,
    this.skipStroke,
    this.animateGif = false,
    this.invertBW = false,
    this.imageDimMatrix,
  }) : assert(pane >= 1, '窗格号 1 基（与 Stroke.pane / EraserSweep.pane 同口径）');

  /// 全局唯一的那一份。撤销 / 重做 / 工具 / 颜色都读它 —— 分页不另开一条栈。
  final InkController controller;

  /// 这张纸是第几页（0 基）。落笔时写进 [Stroke.page]，画的时候按它过滤。
  final int pageIndex;

  /// 这张纸在**哪一格**（1 基，与 [Stroke.pane] / [EraserSweep.pane] 同口径）。
  ///
  /// 为什么以前写死 1 是错的：双书时左右两格是**不同的书**，但页码会重合；
  /// 书键 + 页号虽然暂时分得开，可「同一本书拆成左右两格看同一页」时两格的
  /// 墨其实挂在同一个 (bookKey, page) 上 —— 只按书与页过滤，左格写的字会
  /// 同时浮到右格，橡皮在右格一擦也会擦掉左格。窗格号才是「这一格」的身份，
  /// 所以它必须由挂载处给，不接受默认值（默认值就是漏改的那一处）。
  final int pane;

  /// 这张纸属于哪本书（笔记书键）。落笔盖章、绘制过滤、橡皮范围都用它 ——
  /// 早先只有页号，双书里 A 书第 3 页的墨会画到 B 书第 3 页上（用户实测）。
  final String bookKey;

  /// 这张纸的显示倍率：纸张坐标 × 它 = 本层局部像素。
  ///
  /// 与纸自己、「纸上矩形换算到舞台」读的是同一个数（外壳的 `_pagedScaleFor`）：
  /// 三处各算一遍，缩放之后必然有一处对不上。
  final double scale;

  /// 普通墨色。荧光笔色从 controller 上取（那是全局设置）。
  final ui.Color inkColor;

  /// 橡皮擦与草稿的提示色。
  final ui.Color accent;

  /// 纸张尺寸（**纸张点**，与墨迹点同一口径）。null = 用本层实测尺寸 ÷ [scale]。
  ///
  /// 本层在纸上永远是「与纸严格重合」的一格（外壳把它 Positioned.fill 到纸的
  /// Stack 上），所以实测就够了，宿主不必传。留这个参数是给「本层比纸大一圈」
  /// 的将来（比如加出血边）：那时实测会把墨夹在错的矩形里。
  final ui.Size? paperSize;

  /// 橡皮笔刷半径（纸张点）。null = 读 [PagedEraserSettings.radius]。
  final double? eraserRadius;

  /// 本层自己的笔宽（纸张点）。null = 读 [PagedPenSettings.width]。
  ///
  /// 为什么要它：看图窗的「粗细」滑杆是**图片像素**口径（1..8 像素的笔），
  /// 写进全局 [PagedPenSettings] 会把阅读器的笔一起改粗 —— 两处共用一个
  /// 数字，用户调完图里的笔再回书里写字，字会莫名变粗。所以宽度可以由
  /// 挂载处给，而且只影响本层：落笔写进 [Stroke.width] 的那个数、绘制
  /// 时的 nominal 宽度、笔尖光标直径，三处同源。
  final double? penWidth;

  /// 本层只收这些设备（null = 全收，与老行为一致）。
  ///
  /// 为什么不用 IgnorePointer 从外面关掉整层：关掉之后「笔一落就进墨」
  /// 那一笔的 down 就收不到，后续 move/up 也没有对应指针号，第一笔必丢。
  /// 看图窗要的是「鼠标先在工具条点笔，触摸板/笔落下就算」——同一次手势
  /// 里模式会翻转，所以让让与否必须逐事件判（见 [_PagedInkLayerState._wants]）。
  /// 为空集合 = 本层一个事件都不收（但仍在命中链上，不挡外层手势）。
  final Set<PointerDeviceKind>? pointerDevices;

  /// 只把墨裁到这个「纸上的矩形」里（纸张坐标）。null = 裁到本层盒子并带
  /// 纸的圆角（老行为）。
  ///
  /// 为什么看图窗要传：那里本层挂在**图片框**里，图没有纸的 6px 圆角，
  /// 圆角裁剪会把图角上的墨啃掉一块。视觉裁剪只是第二道保险 —— 数据那一半
  /// 由 [_clampToPaper] 保证（只裁不夹的话，矩形外的点仍存着，缩放或换排版
  /// 之后又会从别处冒出来）。
  final ui.Rect? clipRect;

  /// 这本书的插入图片**全表**（B4c 接线）。元素自带 page/pane/bookKey，
  /// 本层绘制时按这三条过滤 —— 与笔迹的可见性判据一字不差（同一条规则只写一处）。
  final List<ImageElement> images;

  /// relPath → 原图字节（同步读；书资产目录的根只有宿主知道，读法由它给）。
  /// null = 宿主没给口子：插图永远画缺图占位框，不猜路径、不抛。
  final Uint8List? Function(String relPath)? imageBytesOf;

  /// 拖拽/缩放进行中的实时几何：relPath → 纸坐标矩形（空 = 用存档几何）。
  /// 理由见 [PagedInkPainter.liveImageRects]：图必须跟着手走。
  final Map<String, Rect> liveImageRects;

  /// 上面那个 Map 是**就地改**的（每帧改一次，重建 Map 太贵），identical 判不出
  /// 变化；宿主每次改都 +1，绘图层拿它当重画依据（少了这条 → 图不跟手）。
  final int liveTick;

  /// 实时图片几何的局部重绘通知。Map 仍由宿主原地修改；通知只触发
  /// [PagedInkPainter] 重画，不重建宿主 widget 树。null = 兼容旧的 [liveTick] 路径。
  final Listenable? liveImageRepaint;

  /// 拖拽中的留痕框：要**替画**的那条笔画（identity 判等）+ 纸坐标矩形。
  ///
  /// 框是墨层画的（截图层只画蓝框）。不替画的话：拖的时候蓝框跟着手、
  /// 纸上那条框钉在原地，松手才跳过去 —— 用户 2026-11-06 报的「框不实时」。
  final Object? liveRectStroke;
  final Rect? liveRectBox;

  /// 这一层**不许画**的笔画（用户裁定 2026-11-06：截图留痕框归笔记、不归墨）。
  /// 老存档里框是一条 rect 笔画 —— 不滤掉就会与新画笔各画一遍（双线）。
  final bool Function(Stroke stroke)? skipStroke;

  /// GIF 插图是否播放动画（设置项）。关 = 只画第一帧，开着才挂节拍器。
  /// 只有**可见的**动图才跑：这条层只画当前页，滚出屏幕层就不在树上了。
  final bool animateGif;

  /// 深色（反色）主题下把**中性色**墨迹换成反色明度：只有黑/白/灰动，
  /// 红蓝绿紫橙这些不动（用户裁定）。只影响显示，存档颜色不变。
  final bool invertBW;

  /// 插入图片的压暗矩阵（`darkImageMatrix()` 的输出，与 EPUB 插图、PDF 页内
  /// 图片同一个函数）。null = 不压暗。用户 2026-11-07：「插入的图片也会受到
  /// 图片变暗开关的影响」。
  final List<double>? imageDimMatrix;

  @override
  State<PagedInkLayer> createState() => _PagedInkLayerState();
}

/// 正在画 / 正在擦的草稿，**纸张坐标**。它不进撤销栈 —— 抬笔才成了编辑。
class PagedInkDraft {
  PagedInkDraft({
    required this.tool,
    required this.points,
    required this.isEraser,
    required this.eraserMode,
    this.pointer,
  });

  /// 发起这条草稿的 **pointer id**。
  ///
  /// Windows 给同一支笔同时发 `stylus` 与合成的 `mouse`，同一次落笔会有两个
  /// pan 手势在跑。谁先结束谁就把草稿提交并置空，另一个还在 update —— 笔迹于是
  /// 断在半途，下一笔又接不上（用户报的「第一笔完整、第二笔只有一半、第三笔没
  /// 显示」正是这种交错）。草稿记住发起者，别的指针的 update/end 一律不理。
  final int? pointer;

  final InkTool tool;
  final List<ui.Offset> points;
  final bool isEraser;
  final EraserMode eraserMode;

  /// 每个点的压力（0..1），与 [points] 等长。落笔那一刻就定下这一笔「有没有压感」：
  /// 鼠标进来是 1.0，于是整条笔迹的压力全等于 1，绘制走「无压感」那一条老路。
  final List<double> pressures = <double>[];
}

/// 墨层的拖动识别器：**比滚动更早接受**。
///
/// 用户报的「用笔时界面总是乱跑」，根因不是谁抢了指针，而是**判定阈值不对**：
/// `PanGestureRecognizer` 的 slop 是 `kPanSlop = 36`，而竖向滚动
/// （`VerticalDragGestureRecognizer`）的 slop 是 `kTouchSlop = 18` —— 竖着画一笔时
/// 滚动**总是先到达自己的阈值**，于是笔迹只画到一半，纸被滚走半页。
///
/// 这里把 slop 压到 4：落笔 4 像素就认下来，滚动再也不会先赢。与此同时**不关**
/// 滚动容器（那是我上一版的偷懒做法：拿笔就没法翻动了），用户仍然可以滚轮、
/// 导轨、方向键翻页；手指/鼠标不拿笔时拖动照常滚动。
class _PagedInkPanRecognizer extends PanGestureRecognizer {
  /// **零距离：落笔即接管（用户裁定「画笔不需要初始距离判断」）。**
  ///
  /// 早先 4px（防触屏滚动误判的量级）：鼠标短笔画常在 4px 内抬笔 ⟹ 竞技场
  /// 没人 declare ⟹ tap 胜出 ⟹ 「鼠标写不了字」；0.5px 仍会吞掉纯落点的
  /// 第一帧。用户点名要零距离 —— 任何 down 都立即 declare，墨层即刻独占
  /// 手势，后续 move 全归笔迹；「点一下」也走 onStart（单点在 onStart
  /// 就进草稿，抬笔提交，不依赖位移）。
  ///
  /// 判据取的是**总位移**而不是某一轴的位移：斜着画也照样先赢，否则斜向笔迹
  /// 会先被竖向滚动吃掉。
  /// 接管手势所需的最小位移（纸张前、本层像素）。
  ///
  /// 笔 = 0：落笔即接管（用户裁定「画笔不需要初始距离判断」，鼠标短笔画
  /// 也常在几像素内抬笔）。
  /// 橡皮 = 2：**纯点击要让给界面**（用户实测：笔切到橡皮状态后点不动任何
  /// 东西 —— 零门槛识别器把所有按下都吃掉了）。擦除本来就需要移动，
  /// 2px 的门槛不影响擦，却让「点一下」回到 UI。
  final double minDistance;

  _PagedInkPanRecognizer({this.minDistance = 0});

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) => minDistance <= 0 || globalDistanceMoved.abs() >= minDistance;
}

/// 有压感的手写笔迹：**逐段**画，每段宽度按两端压力的平均插值。
///
/// 为什么逐段而不是整条一个宽度：整条取平均会把一笔的轻重抹平，压感就白接了。
/// 段数 = 点数 - 1，与采样同密度；数位板 60-120Hz 采样下每段只有几像素，
/// 接缝看不出来（圆头圆角也帮忙遮住了）。
///
/// 只在 `tool == pen` 且 `pressures` 与 `points` 等长时调用 —— 其它情况一律走
/// [paintInkStroke] 那条共享的老路，保证「没有压感」的观感逐像素不变。
void paintPagedPressureStroke(
  Canvas canvas,
  Stroke s, {
  required Color inkColor,

  /// 深色主题的黑白互换（[invertBlackWhiteColor]）：只碰中性色。
  bool invertBW = false,
}) {
  final List<Offset> pts = s.points;
  if (pts.isEmpty) return;
  // **单点与草稿单轨**（用户裁定「渲染什么样落到纸上就什么样，不搞双轨」）：
  // 草稿和定稿都走 [paintPagedSmoothStroke] 的同一个单点分支 —— 提交侧
  // 把 Stroke 的 (points, pressures, nominal) 原样传进去，两边画出来必然
  // 一样，不存在「口径对齐」这种缝合。旧双轨（两边各画一个圆、各读各的
  // 压力）正是「落笔后变小」的根源，已删。
  if (pts.length == 1) {
    paintPagedSmoothStroke(
      canvas,
      smooth: false,
      points: pts,
      pressures: s.pressures ?? const <double>[1.0],
      color: _inkOf(s, inkColor, invertBW),
      nominalWidth: (s.width ?? kInkFreehandWidth) * kPagedPenBaseScale,
    );
    return;
  }
  // 压力表缺失或长度对不上就造一份恒 1.0 的：宽度改由笔速决定，不会退化成
  // 「整笔一个宽度」—— 那正是「没压感」的观感。
  final List<double>? ps = s.pressures;
  if (ps == null || ps.length != pts.length) {
    paintInkStroke(
      canvas,
      s,
      inkColor: inkColor,
      highlightColor: inkColor,
      invertBlackWhite: invertBW,
    );
    return;
  }
  final Color base = _inkOf(s, inkColor, invertBW);
  // 基础宽度取「手写基准 × [kPagedPenBaseScale]」：2.0 pt 的笔在压感曲线上
  // 永远做不出「明显」的轻重（上限也是 2.0），必须先把绝对尺寸抬起来。
  final double nominal = (s.width ?? kInkFreehandWidth) * kPagedPenBaseScale;
  paintPagedSmoothStroke(
    canvas,
    // 已提交笔迹：提交时已平滑，这里不能再按“当前强度”二次滤波。
    smooth: false,
    points: pts,
    pressures: ps,
    color: base,
    nominalWidth: nominal,
  );
}

/// 一条手写笔迹的最终画法：**抽稀 → 平滑 → 曲线 → 按压力分段上色**。
///
/// 草稿与已提交笔迹**共用这一个函数**，所以「笔还在板上时」与「抬笔之后」
/// 的观感完全一致（用户之前报的「抬笔才看到压感」就是两条路径分家造成的）。
///
/// 为什么逐段而不是一整条路径：线宽要随压力变，而一条 Path 只能有一个
/// strokeWidth。做法是把曲线切成小段、每段用两端压力的平均值设宽度 ——
/// 接缝由 [StrokeCap.round] 盖住，看不出来。
/// 压力表整体「薄到看不见」时的兜底（纸点单位）。
///
/// **为什么必须有**：perfect_freehand 的半径 = size × 压力（thinning=1.0，
/// 见 design/CONTRACT-perfect-freehand-v1.md §3），库内**没有任何钳制** ——
/// 数位笔驱动偶尔整笔都报 0/近 0 压力（落笔那一瞬设备没准备好），此时轮廓
/// 是零面积多边形，drawPath 一个像素都不画：用户「写了却没有」。
/// （proto 引擎那边同类坑见 Brush.inkVanishesAt —— 两条链同一原则：
/// **用户写下去的墨一定看得见**，线宽略粗远好于「写了没有」。）
///
/// 判据：全笔**最大**直径 < 0.5pt（2 × nominalWidth × maxP）⟹ 会消失。
/// 兜底：压力整体抬到 0.5（中等力度）—— 几何仍交给 perfect_freehand，
/// 宽度回到「正常写字」那一档；只要有一点像样的压力就不干预（部分薄的
/// 段落本来就是轻笔的观感，不该被整体加粗）。
List<double> pagedVisiblePressures(
  List<double> pressures,
  double nominalWidth,
) {
  double maxP = 0;
  for (final double v in pressures) {
    if (v.isFinite && v > maxP) maxP = v;
  }
  if (2 * nominalWidth * maxP >= 0.5) return pressures;
  return List<double>.filled(pressures.length, 0.5);
}

/// 抖点去重的唯一判据：相邻点相距 < 0.75pt 视为同一个点。
///
/// 驱动抖动让相邻点相距 0.1~1px，perfect_freehand 对**近乎重合的点**算出的轮廓
/// 会自交，产出尖刺状多边形（用户截图里那些带锯齿的小团）。去重之后要么退化成
/// 单点（画圆），要么剩下的点本身有意义。
///
/// 压力按**原下标**跟着走（只丢点、不重排），所以返回值仍然一一对应。
(List<Offset>, List<double>) _pagedDedup(
  List<Offset> points,
  List<double> pressures,
) {
  final List<Offset> pts = <Offset>[];
  final List<double> ps = <double>[];
  for (int i = 0; i < points.length; i++) {
    final Offset p = points[i];
    if (pts.isNotEmpty && (p - pts.last).distance < 0.75) continue;
    pts.add(p);
    ps.add(i < pressures.length ? pressures[i] : 1.0);
  }
  return (pts, ps);
}

/// 一条笔迹的**最大压力**（非有限值与负值一律不算）。兜底 1.0。
double _pagedMaxPressure(List<double> pressures) {
  double maxP = 0;
  for (final double v in pressures) {
    if (v.isFinite && v > maxP) maxP = v;
  }
  return maxP <= 0 ? 1.0 : maxP;
}

/// 有一条笔迹时 perfect_freehand 的**唯一参数表**。
///
/// 以下六个参数**全部显式写死**，理由见 design/CONTRACT-perfect-freehand-v1.md
/// §3/§4：
///   ① 库默认值是可变的 static（进程级全局状态），别人写一句
///      StrokeOptions.defaultThinning = 0.8 就会让全 app 的笔迹悄悄变样；
///   ② 不显式给，行为会随库版本漂。
///
/// 绘制与擦除的布尔切除**必须**读同一份参数：各写一份的第一个后果就是轮廓
/// 微差 —— 切出来的洞与画出来的墨对不上，边缘露出 1px 的旧墨。
StrokeOptions pagedStrokeOptionsFor(
  double nominalWidth, {
  bool isComplete = true,
}) => StrokeOptions(
  // size = 直径 = 满压力时的线宽。
  size: nominalWidth,
  // thinning 1.0：库的半径是 size * easing(0.5 - thinning*(0.5-p))。
  // 填 1.0 后括号内恰好 = p，于是「压力值本身就是线宽比例」。
  thinning: 1.0,
  // smoothing 0：它决定轮廓点最小间距（size * smoothing），间距随点密度走
  // ⟹ 抽稀会改变形状。
  smoothing: 0.0,
  // streamline 0：按点数做指数平滑，平滑总量 ∝ 点数（实测 17 倍偏差）。
  // **防抖不交给它做**，我们在采集/送库之前用 pagedSmoothByTime 做。
  streamline: 0.0,
  // simulatePressure false：库注释原话「If true, the input point's pressures
  // are not used at all」—— 留着它等于真压感全丢。
  simulatePressure: false,
  // isComplete 显式写死（不依赖默认值）。
  isComplete: isComplete,
  // customTaper 必须显式给：不给时 taper 长度会退化成整笔总长
  // （get_stroke_outline_points.dart:33/36），短笔被收成橄榄形。
  // 这里两个方向都不开 taper，交给圆头 cap。
  start: StrokeEndOptions.start(cap: true, taperEnabled: false),
  end: StrokeEndOptions.end(cap: true, taperEnabled: false),
);

/// 一条笔迹的**轮廓多边形**（纸张坐标）—— 全仓唯一来源。
///
/// 绘制（[paintPagedSmoothStroke]）与擦除的布尔切除（[PagedInkPainter] 里的
/// 局部差集）都读这一处：轮廓一旦有第二份实现，切出来的洞与画出来的墨就会
/// 分叉（表现：擦过之后边缘残留一圈旧墨，或者洞比画出来的墨大一圈）。
///
/// 三种形态各走一条明确的路，没有第四种：
///   · 去重后只剩一个点 → 圆多边形（半径 = 直径 × 最大压力）；
///   · 其余 → perfect_freehand 的轮廓（它自己按压力变宽，一次成型）。
/// 轮廓缓存命中/未命中计数（只出数字，生产无读者）。
int pagedOutlineHits = 0;
int pagedOutlineMisses = 0;

final Map<String, Map<String, List<Offset>>> _outlineMemo =
    <String, Map<String, List<Offset>>>{};

/// 记忆化包装：**不改原实现**，命中直接返回，未命中调用下面的 Uncached。
///
/// 键 = points 列表身份（FreehandStroke 的 points 是 unmodifiable，擦除走 withCuts
/// 复用同一列表 ⟹ 身份不变）+ 宽度/完整性/平滑 三项参数。
/// **把多边形按矩形裁一遍**（Sutherland-Hodgman，线性时间）。
///
/// 只做"窗口内保留"：不做差集、不填充、不回拼、不写缓存。
/// 裁完去掉连续近重复点，返回 < 3 点表示该窗口内没有可用几何。
/// 局部窗口布尔开关：不行就翻 false（判定层与整条路径都保留）。
const bool kLocalWindowCut = false;

/// 判「已被完全擦掉」：小图里 alpha 总和小于它就当空（约两三个 alpha=1 像素）。
const int kEraseEmptyAlphaMass = 4;

/// 遮罩橡皮：只裁剪不布尔（先把东西跑通）。
const bool kMaskOnlyErase = true;

int _ledgerSeq = 0;

/// **擦除结果的矢量压平缓存**：键含 version（每次擦除必变），所以不会复用旧几何。
final Map<String, ui.Path> _cutPathCache = <String, ui.Path>{};

int _paintEraseCount = 0;

/// 真正跑过 clipper 的次数（缓存命中不算）。探针与测试用。
int pagedCutRuns = 0;

/// 回放链被压平的次数（探针）。
int pagedFlattens = 0;

/// 清空增量缓存（测试用：让下一帧重新做一次真实切割）。
void pagedResetIncrementalCuts() => _incrementalCuts.clear();

/// 基座几何图片缓存：键 = 轮廓列表身份（记忆化会返回同一个列表）+ 颜色。
/// 键**不含 cuts** —— 拖动橡皮时几何不变，这张图只录一次。
class _IncrementalCut {
  const _IncrementalCut(this.cutCount, this.color, this.picture, this.chained);
  final int cutCount;
  final int color;
  final ui.Picture picture;

  /// 这张图叠在「上一帧图」之上几层（回放链深度）。
  final int chained;
}

final Map<String, _IncrementalCut> _incrementalCuts =
    <String, _IncrementalCut>{};

ui.Picture _recordCutPicture(
  List<Offset> outline,
  List<Path64> clip,
  Color color,
) {
  final Stopwatch sw = Stopwatch()..start();
  final Paths64 cut = Clipper.difference(
    subject: <Path64>[_pagedPath64Of(outline)],
    clip: clip,
    fillRule: FillRule.nonZero,
  );
  sw.stop();
  pagedLastCutUs = sw.elapsedMicroseconds;
  pagedCutRuns++;
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas c = Canvas(rec);
  final ui.Path? p = _pathOfCut(cut);
  if (p != null) c.drawPath(p, Paint()..color = color);
  return rec.endRecording();
}

final Map<List<Offset>, Map<int, ui.Picture>> _baseOutlinePictures =
    <List<Offset>, Map<int, ui.Picture>>{};

/// 把所有 cut 的窗口合成一个（重叠的并在一起；窗口过散时调用方会被顶点数门槛挡回）。
ui.Rect pagedLocalWindowOf(List<EraseCircle> blots, double nominal) {
  ui.Rect r = blots.first.bounds;
  for (final EraseCircle e in blots.skip(1)) {
    r = r.expandToInclude(e.bounds);
  }
  return r.inflate(math.max(nominal, 4) * 2 + 6);
}

/// clipper 结果 → 一条即使偶数填充也正确的路径（外环 + 孔）。
ui.Path? _pathOfCut(Paths64 cut) {
  if (cut.isEmpty) return null;
  final ui.Path p = ui.Path()..fillType = ui.PathFillType.evenOdd;
  int kept = 0;
  for (final Path64 piece in cut) {
    if (piece.length < 3) continue;
    p.moveTo(piece.first.x / 100, piece.first.y / 100);
    for (int i = 1; i < piece.length; i++) {
      p.lineTo(piece[i].x / 100, piece[i].y / 100);
    }
    p.close();
    kept++;
  }
  return kept == 0 ? null : p;
}

List<Offset> pagedRectClipPolygon(List<Offset> poly, ui.Rect r) {
  if (poly.length < 3) return const <Offset>[];
  List<Offset> out = _clipEdge(
    List<Offset>.of(poly),
    (Offset p) => p.dx >= r.left,
    (Offset a, Offset b) => _cutX(a, b, r.left),
  );
  if (out.length < 3) return const <Offset>[];
  out = _clipEdge(
    out,
    (Offset p) => p.dx <= r.right,
    (Offset a, Offset b) => _cutX(a, b, r.right),
  );
  if (out.length < 3) return const <Offset>[];
  out = _clipEdge(
    out,
    (Offset p) => p.dy >= r.top,
    (Offset a, Offset b) => _cutY(a, b, r.top),
  );
  if (out.length < 3) return const <Offset>[];
  out = _clipEdge(
    out,
    (Offset p) => p.dy <= r.bottom,
    (Offset a, Offset b) => _cutY(a, b, r.bottom),
  );
  final List<Offset> clean = <Offset>[];
  for (final Offset p in out) {
    if (clean.isEmpty || (clean.last - p).distance > 0.01) clean.add(p);
  }
  if (clean.length >= 2 && (clean.first - clean.last).distance <= 0.01)
    clean.removeLast();
  return clean.length < 3 ? const <Offset>[] : clean;
}

Offset _cutX(Offset a, Offset b, double x) {
  final double t = (x - a.dx) / (b.dx - a.dx);
  return Offset(x, a.dy + (b.dy - a.dy) * t);
}

Offset _cutY(Offset a, Offset b, double y) {
  final double t = (y - a.dy) / (b.dy - a.dy);
  return Offset(a.dx + (b.dx - a.dx) * t, y);
}

List<Offset> _clipEdge(
  List<Offset> poly,
  bool Function(Offset) inside,
  Offset Function(Offset, Offset) cut,
) {
  final List<Offset> out = <Offset>[];
  for (int i = 0; i < poly.length; i++) {
    final Offset cur = poly[i];
    final Offset prev = poly[(i + poly.length - 1) % poly.length];
    final bool ci = inside(cur);
    final bool pi = inside(prev);
    if (ci) {
      if (!pi) out.add(cut(prev, cur));
      out.add(cur);
    } else if (pi) {
      out.add(cut(prev, cur));
    }
  }
  return out;
}

/// 内容键：不依赖 list 身份（每次擦除都会重建包装对象，身份必变）。
String _geomKeyOf(List<Offset> pts, double w, bool complete, bool smooth) {
  if (pts.isEmpty) return 'e';
  final Offset a = pts.first;
  final Offset b = pts.last;
  return '${pts.length};${a.dx.toStringAsFixed(1)},${a.dy.toStringAsFixed(1)};'
      '${b.dx.toStringAsFixed(1)},${b.dy.toStringAsFixed(1)};'
      '${w.toStringAsFixed(2)};$complete;$smooth';
}

ui.Path pagedEraserClipPath(ui.Rect bounds, List<FreehandStroke> traces) {
  final ui.Path hole = ui.Path()..fillType = ui.PathFillType.evenOdd;
  hole.addRect(bounds);
  for (final FreehandStroke t in traces) {
    final List<double>? pr = t.pressures;
    final List<Offset> outline = pagedStrokeOutline(
      points: t.points,
      pressures: pr ?? List<double>.filled(t.points.length, 1),
      nominalWidth: t.width ?? 8,
      smooth: false,
    );
    if (outline.length < 3) continue;
    hole.moveTo(outline.first.dx, outline.first.dy);
    for (int i = 1; i < outline.length; i++) {
      hole.lineTo(outline[i].dx, outline[i].dy);
    }
    hole.close();
  }
  return hole;
}

List<Offset> pagedStrokeOutline({
  required List<Offset> points,
  required List<double> pressures,
  required double nominalWidth,
  bool isComplete = true,
  bool smooth = true,
}) {
  // 草稿的点列是同一列表原地增长（画的时候 append），键必须带长度与末点，
  // 否则会把第一帧的轮廓记一辈子 —— 表现为只出开头一小段、抬笔才显示全部。
  final Offset tail = points.isEmpty
      ? const Offset(double.nan, double.nan)
      : points.last;
  final String k2 =
      nominalWidth.toStringAsFixed(3) +
      '|' +
      isComplete.toString() +
      '|' +
      smooth.toString() +
      '|' +
      points.length.toString() +
      '|' +
      tail.dx.toStringAsFixed(2) +
      ',' +
      tail.dy.toStringAsFixed(2);
  final String gk = _geomKeyOf(points, nominalWidth, isComplete, smooth);
  final Map<String, List<Offset>> per = _outlineMemo.putIfAbsent(
    gk,
    () => <String, List<Offset>>{},
  );
  final List<Offset>? hit = per[k2];
  if (hit != null) {
    pagedOutlineHits++;
    return hit;
  }
  pagedOutlineMisses++;
  if (_outlineMemo.length > 256) _outlineMemo.clear();
  final List<Offset> out = _pagedStrokeOutlineUncached(
    points: points,
    pressures: pressures,
    nominalWidth: nominalWidth,
    isComplete: isComplete,
    smooth: smooth,
  );
  per[k2] = out;
  return out;
}

List<Offset> _pagedStrokeOutlineUncached({
  required List<Offset> points,
  required List<double> pressures,
  required double nominalWidth,
  bool isComplete = true,

  /// 是否在绘制时做平滑。草稿为 true；已提交笔迹为 false（提交时已烤进点列）。
  bool smooth = true,
}) {
  if (points.isEmpty) return const <Offset>[];
  final (List<Offset> pts, List<double> _) = _pagedDedup(points, pressures);
  if (pts.isEmpty) return const <Offset>[];
  if (pts.length == 1) {
    // 单点：半径 = 直径 × 最大压力（与 paint 的单点分支同一个表达式）。
    return _pagedCirclePolygon(
      pts.first,
      nominalWidth * _pagedMaxPressure(pressures),
    );
  }
  // **防抖在这里做**（送进几何层之前）：时间域指数滤波，与点密度无关。
  // 强度读**设置**（工具浮窗可调），与笔宽同一个道理：渲染什么样落纸就什么样。
  // **已提交的笔迹不再二次平滑**（smooth=false）：平滑在提交那一刻已经烤进
  // 点列里了。早先每次 paint 都按"当前强度"滤波，于是拖平滑滑杆会把**画布上
  // 已有的笔迹一起改形状** —— 那在数据上是假的（存的点和显示的对不上）。
  final List<Offset> smoothed = smooth
      ? pagedSmoothByTime(
          points,
          pressures,
          strength: pagedSmoothStrength.value,
        )
      : points;
  // 说明：pagedSmoothByTime 保持点表长度不变（只改位置），所以压力可直接按同
  // 下标取；_indexForRatio 只是兜底，正常情况下二者等长。
  final List<double> pressuresFor = pagedVisiblePressures(
    pressures.length == points.length
        ? pressures
        : List<double>.filled(points.length, 1.0),
    nominalWidth,
  );
  final List<PointVector> input = <PointVector>[
    for (int i = 0; i < smoothed.length; i++)
      PointVector(
        smoothed[i].dx,
        smoothed[i].dy,
        pressuresFor[_indexForRatio(i, smoothed.length, pressuresFor.length)],
      ),
  ];
  // **绝对不能按 list 身份缓存轮廓**：草稿复用的是同一个 points 列表，
  // 缓存一次之后每帧都会拿到「最早那 200 点」的旧轮廓 —— 表现正是
  // 「实时只画了前一段，其余要等抬笔（提交时是新列表）才出现」。
  // 已提交笔迹的缓存由 _pagedStrokePictures（Picture）承担，这里不需要缓存。
  return getStroke(
    input,
    options: pagedStrokeOptionsFor(nominalWidth, isComplete: isComplete),
  );
}

/// 单点笔迹 = 一个圆（用多边形表示，供布尔运算使用）。
///
/// 为什么不是 drawCircle：布尔差集要的是**多边形**。32 边内接多边形与真圆的
/// 偏差是半径的 0.5%（12pt 半径 ≈ 0.06pt），任何屏幕上都是同一个圆。
List<Offset> _pagedCirclePolygon(Offset center, double radius) {
  const int steps = 32;
  if (!radius.isFinite || radius <= 0) return const <Offset>[];
  return <Offset>[
    for (int i = 0; i < steps; i++)
      Offset(
        center.dx + radius * math.cos(i * 2 * math.pi / steps),
        center.dy + radius * math.sin(i * 2 * math.pi / steps),
      ),
  ];
}

void paintPagedSmoothStroke(
  Canvas canvas, {
  required List<Offset> points,
  required List<double> pressures,
  required Color color,
  required double nominalWidth,
  bool isComplete = true,

  /// 是否在绘制时做平滑。草稿为 true；已提交笔迹为 false（提交时已烤进点列）。
  bool smooth = true,
}) {
  if (points.isEmpty) return;
  // ① **抖点去重**（锯齿的结构性根治）：判据只有 [_pagedDedup] 一处。
  final (List<Offset> pts, List<double> ps) = _pagedDedup(points, pressures);
  if (pts.isEmpty) return;
  double maxTravel = 0;
  for (int i = 0; i < pts.length; i++) {
    final double d = (pts[i] - pts.first).distance;
    if (d > maxTravel) maxTravel = d;
  }
  final double maxP = _pagedMaxPressure(ps);
  // ② **单点就是圆**（半径 = 名义宽 × 该笔最大压力）：草稿与提交同一条路。
  if (pts.length == 1) {
    canvas.drawCircle(pts.first, nominalWidth * maxP, Paint()..color = color);
    return;
  }
  // ③ **短笔画用 Flutter 自己的描边**（干净抗锯齿），不走 freehand 多边形。
  //
  // 用户实测：「点不动就没锯齿，点一动（哪怕几像素）就有」。原因是 freehand
  // 的轮廓在**极细**时（压力 0.2 ⟹ 线宽 1.3pt ≈ 1px）多边形顶点直接暴露。
  // Flutter 的 stroke 渲染在任意宽度都是平滑曲线，所以短笔画（位移 < 2 倍
  // 线宽）改走它；长笔画仍交给 freehand（压力变宽与专业轮廓是它的价值）。
  if (maxTravel < nominalWidth * 2) {
    final Path shortPath = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (int i = 1; i < pts.length; i++) {
      shortPath.lineTo(pts[i].dx, pts[i].dy);
    }
    canvas.drawPath(
      shortPath,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = nominalWidth * maxP
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    return;
  }
  // ④ **轮廓只有一处来源**（[pagedStrokeOutline]）：擦除时的布尔切除读的就是
  // 同一个多边形 —— 各写一份的话，切出来的洞与画出来的墨迟早分叉。
  final List<Offset> outline = pagedStrokeOutline(
    points: points,
    pressures: pressures,
    nominalWidth: nominalWidth,
    isComplete: isComplete,
    smooth: smooth,
  );
  if (outline.isEmpty) return;
  // 轮廓是**多边形**：填成实心，而不是描边。
  final ui.Path path = ui.Path()..moveTo(outline.first.dx, outline.first.dy);
  for (int i = 1; i < outline.length; i++) {
    path.lineTo(outline[i].dx, outline[i].dy);
  }
  path.close();
  canvas.drawPath(path, Paint()..color = color);
}

/// 这条笔迹是否已被遮罩擦到肉眼看不见（判据来自渲染本身：alpha 总量 < 阈值）。
///
/// 从 State 里提出来是为了能单独测：它只依赖笔迹与墨色，不依赖 widget。
Future<bool> pagedStrokeIsInvisible(FreehandStroke s, Color inkColor) async {
  final ui.Rect box = s.bounds.toRect().inflate((s.width ?? 2) + 4);
  final double m = math.max(box.width, box.height);
  if (m <= 0) return true;
  // 分辨率要看得见墨：太高会慢，太低会把细墨平均掉（曾因此误删只剩 4pt 的笔迹）。
  // **分辨率要保证"墨至少有 2px 宽"**：只按包围盒缩放时，细长笔迹的墨会细到
  // 一像素都占不满 ⟹ 两次渲染都接近 0 ⟹ 判不了（于是永远不删，或者更糟：误判）。
  // 先算"按盒子缩放"，再算"按笔宽缩放"，取大者；再受位图上限 256 约束。
  final double byBox = 96 / m;
  final double byInk = 2.0 / math.max(0.5, (s.width ?? 2));
  final double scale = math.min(math.max(byBox, byInk), 256 / m);
  final int w = (box.width * scale).ceil().clamp(1, 160).toInt();
  final int h = (box.height * scale).ceil().clamp(1, 160).toInt();

  Future<int> mass({required bool clip}) async {
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final Canvas c = Canvas(rec);
    c.scale(scale);
    c.translate(-box.left, -box.top);
    c.save();
    c.clipRect(box);
    if (clip) {
      for (final EraseCircle e in eraseCirclesOf(s)) {
        final ui.Path one = ui.Path()..fillType = ui.PathFillType.evenOdd;
        one.addRect(box);
        one.addRRect(pagedBlotRRect(pagedClipBlot(e)));
        c.clipPath(one);
      }
    }
    paintPagedPressureStroke(c, s, inkColor: inkColor);
    c.restore();
    final ui.Image img = await rec.endRecording().toImage(w, h);
    final ByteData? bd = await img.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    if (bd == null) return 0;
    int sum = 0;
    for (int k = 3; k < bd.lengthInBytes; k += 4) {
      sum += bd.getUint8(k);
    }
    return sum;
  }

  // **比例判据**：同一个缩放比下比较"原有墨"与"剩余墨"，与分辨率无关。
  // 绝对值判据在低分辨率下会把细墨平均成 0 ⟹ 误删（实测：剩 4pt 也被判死）。
  final int all = await mass(clip: false);
  // **量不出来就保留**：极细的笔迹在这个分辨率下可能两次都几乎为 0，
  // 那不是"没有墨"，是"看不出来"。误删的代价远大于留一条看不见的笔迹。
  if (all <= 0) return false;
  final int left = await mass(clip: true);
  Log.instance.info(
    'ink',
    'ERASE-MASS left=' +
        left.toString() +
        ' all=' +
        all.toString() +
        ' ratio=' +
        (left / all).toStringAsFixed(4) +
        ' pts=' +
        s.points.length.toString(),
  );
  return left <= 0 || left / all < 0.005;
}

/// 一个擦除形状是否画得出来（NaN / 半径非正一律丢掉）。
bool _blotUsable(EraseCircle e) =>
    e.halfW.isFinite && e.halfH.isFinite && e.halfW > 0 && e.halfH > 0;

/// 这条笔迹画出来是不是**一个填充多边形**（与 [paintPagedPressureStroke] 同一条判据）。
///
/// 只有它是的笔迹才走 clipper2 差集后填多边形；荧光笔 / 套索那类走画布裁剪 ——
/// 它们的线宽、透明度、混合都在 [paintInkStroke] 里，重拼一份就是第二套墨。
bool _fillsPolygon(Stroke s) =>
    s.tool == InkTool.pen &&
    s.pressures != null &&
    s.pressures!.length == s.points.length;

/// 擦除形状 → 多边形（顺时针，纸张坐标）。
///
/// **擦除形状的唯一离散化**：与 [pagedBlotRRect] 是同一个圆角矩形（直边精确、
/// 四角按圆弧离散）。每角 [arcSteps] 段 ⟹ 圆是 32 边形，内接多边形与真圆的最大
/// 偏差是半径的 0.5%（12pt 半径 ≈ 0.06pt），远小于一个像素：切口边缘看不出来。
List<Offset> pagedBlotPolygon(EraseCircle blot, {int arcSteps = 8}) {
  final double hw = blot.halfW;
  final double hh = blot.halfH;
  if (!hw.isFinite || !hh.isFinite || hw <= 0 || hh <= 0) {
    return const <Offset>[];
  }
  final double rc = blot.corner.clamp(0.0, math.min(hw, hh)).toDouble();
  final double ix = hw - rc;
  final double iy = hh - rc;
  final double cx = blot.center.dx;
  final double cy = blot.center.dy;
  final int steps = arcSteps < 1 ? 1 : arcSteps;
  final List<Offset> out = <Offset>[];
  // 右上 → 右下 → 左下 → 左上；每个角从「上一条直边」扫到下一条直边。
  const List<List<double>> corners = <List<double>>[
    <double>[1, -1],
    <double>[1, 1],
    <double>[-1, 1],
    <double>[-1, -1],
  ];
  for (int c = 0; c < 4; c++) {
    final double ccx = cx + corners[c][0] * ix;
    final double ccy = cy + corners[c][1] * iy;
    final double a0 = -math.pi / 2 + c * math.pi / 2;
    for (int s = 0; s <= steps; s++) {
      final double a = a0 + (math.pi / 2) * s / steps;
      out.add(Offset(ccx + rc * math.cos(a), ccy + rc * math.sin(a)));
    }
  }
  return out;
}

/// 擦除形状 → clipper2 的整数多边形（×100 = 0.01 纸张点）。
Path64 pagedBlotPath64(EraseCircle blot, {int arcSteps = 8}) => <Point64>[
  for (final Offset o in pagedBlotPolygon(blot, arcSteps: arcSteps))
    Point64((o.dx * 100).round(), (o.dy * 100).round()),
];

/// 轮廓多边形 → clipper2 的整数多边形（×100 = 0.01 纸张点）。
Path64 _pagedPath64Of(List<Offset> poly) => <Point64>[
  for (final Offset o in poly)
    Point64((o.dx * 100).round(), (o.dy * 100).round()),
];

/// 最近一次单笔切割的耗时（微秒）。测试读数，生产路径没有读者。
///
/// 为什么要这个数：擦除的代价全部压在「一次布尔差集」上，而它是**可以量出来**
/// 的 —— 有数字才谈得上「拖橡皮不卡」，不靠推理。
int pagedLastCutUs = 0;

/// **笔迹 → ui.Picture 缓存**（Skia display list，业界通行做法）。
///
/// 笔迹不可变 ⟹ 一条笔迹只需录一次，之后每帧 drawPicture 交给 GPU，
/// 代价与笔迹长度无关。这是「长笔迹不卡」的关键：缓存中间结果（轮廓）
/// 不行 —— 长笔迹提交那一刻仍要算一整遍。
/// 键是**绘制签名**（[_PagedStrokeSig]），不是对象身份 —— 理由见文件末
/// [_PagedStrokeSig] 的注释：擦除会换掉 Stroke 对象，身份键必然失效。
/// 探针：本帧重录 / 命中 / 画了多少条笔迹。只用于定位"擦除后闪烁"。
int _paintRecCount = 0;
int _paintHitCount = 0;
int _paintStrokeCount = 0;

/// 逐帧墨迹缓存诊断（paint 热路径上的同步文件写）。
/// 只有 `NC_TRACE_INK=1` 才开 —— 常开会把弹窗拖到没有响应。
final bool _traceInk = (Platform.environment['NC_TRACE_INK'] ?? '0') == '1';
int _paintFrameCount = 0;
_PagedStrokeSig? _lastHitSig;
final DateTime _paintProbeStart = DateTime.now();

final Map<_PagedStrokeSig, ui.Picture> _pagedStrokePictures =
    <_PagedStrokeSig, ui.Picture>{};

/// 缓存容量：插入顺序淘汰最旧的一条（**不整表清空** —— 清空会让下一帧重录
/// 全页笔迹，那是一次半秒级停顿，用户实测「切完光标卡半秒」）。
const int _kStrokePictureCap = 1024;

/// Picture 录制次数（只增；排查与测试读数，生产路径没有读者）。
///
/// 为什么要有这个数：擦除时每条被擦笔迹都会被换成**新的 Stroke 对象**
/// （FreehandStroke.withErased 新建一条），缓存若按对象身份命中就永不命中 ——
/// 于是每帧把整条长笔迹重录一遍。这个计数器是「卡在哪里」的唯一量化依据，
/// 测试数它，不靠推理。
int pagedStrokeRecordCount = 0;

/// 归零 [pagedStrokeRecordCount]（测试用；生产不调）。
void pagedResetStrokeRecordCount() => pagedStrokeRecordCount = 0;

/// 一条笔迹**画出来长什么样**的全部判据，装成一把缓存键。
///
/// 为什么不用对象身份：擦除把被擦笔迹换成 FreehandStroke.withErased 造出的
/// **新对象**（连点列都重新包了一层不可变副本），身份键于是每移动一次就失效，
/// 表现为「整条长笔迹每帧重录」。几何一样的两条笔迹画出来必然逐像素一样，
/// 所以按几何签名共用一张 Picture 是正确的。
///
/// 刻意**不用 erased 的列表身份**、只用它的内容摘要（[masks]）：擦一次会换掉
/// 整条笔迹的对象（连点列都重新包一层），按列表身份比就等于每次擦都算变。
/// 刻意**含 inkColor/highlightColor**：它们也决定像素 —— 早先按身份缓存时这是
/// 个漏，切主题后已缓存的笔迹还留着旧颜色。
final class _PagedStrokeSig {
  const _PagedStrokeSig({
    required this.tool,
    required this.width,
    required this.color,
    required this.page,
    required this.bookKey,
    required this.pointCount,
    required this.pressureCount,
    required this.geomHash,
    required this.masks,
    required this.ink,
    required this.highlight,
    required this.invert,
  });

  factory _PagedStrokeSig.of(
    Stroke s,
    int ink,
    int highlight, {
    int invert = 0,
  }) => _PagedStrokeSig(
    tool: s.tool.index,
    // 宽度/颜色参与像素：NaN 归一成 null（NaN != NaN 会让键永不命中）。
    width: (s.width != null && s.width!.isFinite) ? s.width : null,
    color: s.color?.toARGB32(),
    page: s.page ?? -1,
    bookKey: s.bookKey,
    pointCount: s.points.length,
    pressureCount: s.pressures?.length ?? -1,
    geomHash: _pagedStrokeGeomHashOf(s),
    masks: _pagedEraseSigOf(s),
    ink: ink,
    highlight: highlight,
    invert: invert,
  );

  final int tool;
  final double? width;
  final int? color;
  final int page;
  final String bookKey;
  final int pointCount;
  final int pressureCount;
  final int geomHash;

  /// 擦除形状的摘要（[FreehandStroke.erased]，0 = 没被擦过）。
  ///
  /// **必须进签名**：擦一次换掉的是这一条笔迹画出来的像素，签名不含它就等于
  /// 「擦了不重录」—— 屏幕上一切照旧，直到碰巧因为别的原因重录。
  final int masks;

  final int ink;
  final int highlight;

  /// 反色标记（0/1）：主题一换像素就变了，不进签名就是「切深色不重录」。
  final int invert;

  /// 探针用：把标签展开成一行可比对的文本。
  String dump() =>
      'tool=$tool w=$width c=$color page=$page book=$bookKey n=$pointCount '
      'pn=$pressureCount gh=$geomHash m=$masks ink=$ink hl=$highlight ibw=$invert';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _PagedStrokeSig &&
          other.tool == tool &&
          other.width == width &&
          other.color == color &&
          other.page == page &&
          other.bookKey == bookKey &&
          other.pointCount == pointCount &&
          other.pressureCount == pressureCount &&
          other.geomHash == geomHash &&
          other.masks == masks &&
          other.ink == ink &&
          other.highlight == highlight &&
          other.invert == invert);

  @override
  int get hashCode => Object.hash(
    tool,
    width,
    color,
    page,
    bookKey,
    pointCount,
    pressureCount,
    geomHash,
    masks,
    ink,
    highlight,
    invert,
  );
}

/// 点列 + 压力的内容哈希（按对象身份记忆，一条笔迹只算一次）。
///
/// 为什么要记忆：干净笔迹（没被擦过）同一个对象会一直画下去，第一次之后零成本
/// —— 用户最在意的「画长笔迹别卡」这条路一个字节都没多花。
/// 被擦过的笔迹每步都是新对象，于是每帧重算一次 O(n) 整数哈希：2000 点约
/// 十微秒级，换掉的是整条轮廓重算 + 整条重录（实测 0.4ms 以上、且随点数涨）。
/// Expando 按身份存、对象回收即消失，不需要自己淘汰。
final Expando<int> _pagedStrokeGeomHash = Expando<int>('pagedInkGeomHash');

int _pagedStrokeGeomHashOf(Stroke s) {
  final int? memo = _pagedStrokeGeomHash[s];
  if (memo != null) return memo;
  // FNV-1a 折叠（64 位整数自然回绕）：逐点混入，不做采样 —— 采样会让两条
  // 只在未采样处不同的笔迹撞键，那是「画错笔迹」级别的错。
  int h = 0x811C9DC5;
  for (final ui.Offset o in s.points) {
    h = (h ^ o.dx.hashCode) * 0x01000193;
    h = (h ^ o.dy.hashCode) * 0x01000193;
  }
  // **刻意不含 erased**：形状进的是同一把签名里的 [masks] 摘要，不进几何哈希 ——
  // 几何哈希按对象身份记忆，一条干净笔迹只算一次；形状折进来就得每次擦都重算。

  final List<double>? ps = s.pressures;
  if (ps != null) {
    // 压力决定逐段宽度 ⟹ 必须进键，否则「同点列不同压力」会共用一张图。
    for (final double v in ps) {
      h = (h ^ v.hashCode) * 0x01000193;
    }
  }
  return _pagedStrokeGeomHash[s] = h;
}

/// 擦除形状的内容摘要（0 = 没被擦过）。
///
/// 每个分量都必须进：少一个就会漏掉「原地挪一点」「只改圆角」这种看得见的改动，
/// 表现是擦了不重录（屏幕上没变化）。
int _pagedEraseSigOf(Stroke s) {
  if (s is! FreehandStroke) return 0;
  // **必须算上轨迹**：现在遮罩存的是轨迹（erased 常为空），只算 erased 会让缓存
  // 永远命中旧图 —— 擦除看起来毫无反应。
  final int traceCount = s.traces.length;
  final List<EraseCircle> masks = eraseCirclesOf(s);
  if (masks.isEmpty) return traceCount == 0 ? 0 : (0x811C9DC5 ^ traceCount);
  int h = 0x811C9DC5 ^ masks.length;
  for (final EraseCircle e in masks) {
    h = (h ^ e.center.dx.hashCode) * 0x01000193;
    h = (h ^ e.center.dy.hashCode) * 0x01000193;
    h = (h ^ e.halfW.hashCode) * 0x01000193;
    h = (h ^ e.halfH.hashCode) * 0x01000193;
    h = (h ^ e.corner.hashCode) * 0x01000193;
  }
  for (final EraseTrace t in s.traces) {
    h = (h ^ t.points.length) * 0x01000193;
    h = (h ^ t.width.hashCode) * 0x01000193;
    // **必须算坐标**：只算点数与宽度时，两次采样数相同的拖动摘要一样，
    // 缓存会把上一刀的图当新的用 ⟹ 第二刀看不见（实测）。
    if (t.points.isNotEmpty) {
      h = (h ^ t.points.first.dx.hashCode) * 0x01000193;
      h = (h ^ t.points.first.dy.hashCode) * 0x01000193;
      h = (h ^ t.points[t.points.length ~/ 2].dx.hashCode) * 0x01000193;
      h = (h ^ t.points[t.points.length ~/ 2].dy.hashCode) * 0x01000193;
      h = (h ^ t.points.last.dx.hashCode) * 0x01000193;
      h = (h ^ t.points.last.dy.hashCode) * 0x01000193;
    }
  }
  return h;
}

int _drawProbeCount = 0;
int _drawProbePts = 0;
double _drawProbeLastX = 0;
double _drawProbeLastY = 0;

/// hover 计数（每秒重置）：区分「画布没刷新」与「没有 hover」。
int pagedHoverProbe = 0;
DateTime _drawProbeSince = DateTime.now();

/// 探针：画的时候手里的点是不是最新的（每秒一行）。
ui.Size pagedLastPaintSize = ui.Size.zero;

void _drawProbe(PagedInkDraft d, ui.Size size) {
  _drawProbeCount++;
  _drawProbePts = d.points.length;
  if (d.points.isNotEmpty) {
    _drawProbeLastX = d.points.last.dx;
    _drawProbeLastY = d.points.last.dy;
  }
  final DateTime now = DateTime.now();
  final int ms = now.difference(_drawProbeSince).inMilliseconds;
  if (ms < 1000) return;
  Log.instance.info(
    'perf',
    'DRAW ${ms}ms n=$_drawProbeCount pts=$_drawProbePts '
        'lastX=${_drawProbeLastX.toStringAsFixed(0)} '
        'lastY=${_drawProbeLastY.toStringAsFixed(0)} hover=$pagedHoverProbe '
        'size=${size.width.toStringAsFixed(0)}x${size.height.toStringAsFixed(0)}',
  );
  _drawProbeCount = 0;
  _drawProbeSince = now;
}
// ── 笔迹平滑（防抖 + 曲线插值）──────────────────────────────────────────────
//
// 用户的原话：「这个字迹一直在抖动，你是否加了防抖算法或者说顺滑系数？参考
// 专业软件 ps，krita 那种的」。答案是：之前**什么滤波都没做** ——
// 原始采样点直接 drawLine，于是两头一起抖：
//   · 笔自身有几十个单位的定位抖动；
//   · 采样稀疏（实测一笔 300ms 只有 32 个点），折线转角肉眼可见。
//
// 专业软件那套这里分两步落地，两步做的事不同、不能互相替代：
//   1 **输入滤波**（本段的 [smoothPagedPoints]）：先对原始点做低通，把高频抖动
//     压掉。PS/Krita 的「防抖（stabilizer）」就是这一层，强度可调。
//   2 **曲线插值**（[pagedStrokePath]）：折线换成 Catmull-Rom 三次曲线，转角
//     变成圆弧。Krita 叫「启用笔迹平滑」，本质同一条。
//
// 只做 1 会「抖但软」，只做 2 会「平滑但仍然起伏」——两个都要。

/// 防抖强度（0 = 关闭，1 = 最强）——**这是我们自己的滤波参数，不是库的 streamline**。
///
/// 依据 `design/CONTRACT-perfect-freehand-v1.md` §8：`streamline` 是「每个点向上一个
/// 平滑点混合固定比例」，平滑总量 ∝ 点数 —— 采样率一变形状就变（实测 0.04px →
/// 0.67px，17 倍），而且有滞后、末端会跳。所以它被写死为 0，防抖改由我们在
/// **采集期**做一次（见 [pagedSmoothByTime]）。
///
/// 0.55 是权衡后的取值：太低（<0.3）压不住笔的抖动；太高（>0.75）会「粘笔」——
/// 笔尖已经拐弯了线还在后面追，写汉字时收笔会糊成一团。
const double kPagedSmoothStrength = 0.55;

/// 平滑强度的**唯一来源**（工具浮窗可调；只影响之后画的笔迹）。
///
/// 为什么放在墨层而不是宿主：宿主不能反向被墨层 import（会成环），而墨层必须
/// 在采集/绘制时读它。所以它和 `PagedPenSettings.width` 一样住在墨层，宿主只读写。
final ValueNotifier<double> pagedSmoothStrength = ValueNotifier<double>(
  kPagedSmoothStrength,
);

const double kPagedSmoothStrengthMin = 0.0;
const double kPagedSmoothStrengthMax = 1.0;

/// 改平滑强度并夹到 0..1。返回夹完之后真正生效的值。
double setPagedSmoothStrength(double v) {
  pagedSmoothStrength.value = v.isFinite
      ? v.clamp(kPagedSmoothStrengthMin, kPagedSmoothStrengthMax).toDouble()
      : kPagedSmoothStrength;
  return pagedSmoothStrength.value;
}

/// 防抖的时间常数（毫秒）。
///
/// **用时间而不是点数**：`CONTRACT §8.3` 要求滤波与点密度无关。按时间常数衰减
/// 满足 exp(-a)·exp(-b) = exp(-(a+b))，采样率翻倍时两个半步≈原来的一步。
/// 12 ms ≈ 60Hz 下一帧的量级：压得住手抖，又不至于让墨明显落后于笔尖。
const double kPagedSmoothTauMs = 12.0;

// ── 防抖：时间域滤波（与点密度无关）────────────────────────────────────────

/// 时间域指数滤波。**这是我们的防抖实现，不是 perfect_freehand 的 streamline。**
///
/// 为什么必须是时间域（CONTRACT §8.3 / §8.4）：
///   按「每点混合固定比例」做（= streamline 那一族），平滑总量 ∝ 点数；同一次手抖，
///   200 点与抽稀成 40 点，强度差 5 倍。CONTRACT 给的判据是「采样率翻倍，形状必须
///   不变」，那一族过不了（实测 17 倍偏差）。
///
/// 这里按 **dt / tau** 衰减：采样率翻倍时，两次半步的合成 ≈ 原来的一步，形状与
/// 点密度无关。
///
/// [points] 与 [pressures] 平行；压力跟着点走（滤波只改位置，不改压力）。
/// 首点不动（起笔必须准），末点不动（收笔落在笔尖停的地方）。
List<Offset> pagedSmoothByTime(
  List<Offset> points,
  List<double> pressures, {
  double tauMs = kPagedSmoothTauMs,
  double strength = kPagedSmoothStrength,
  double assumedDtMs = 8.0,
}) {
  if (points.length < 3 || strength <= 0 || tauMs <= 0) return points;
  // 我们没有逐点时间戳（Stroke 里只存坐标与压力），所以按实测中位采样间隔
  // 8ms 估算 dt —— 日志实测 p50 = 8ms（125Hz）。
  //
  // 这不是「密度相关」：dt 是**估算的物理时间**，不随点数变化。将来若把时间戳
  // 存进 Stroke（InkPoint 已有 t 字段），改成真实 dt 即可，算法不变。
  final double dt = assumedDtMs <= 0 ? 8.0 : assumedDtMs;
  final double a = 1 - math.exp(-dt / tauMs);
  final double mix = a * strength.clamp(0.0, 1.0);
  final List<Offset> out = <Offset>[points.first];
  Offset last = points.first;
  for (int i = 1; i < points.length - 1; i++) {
    last = Offset(
      last.dx + (points[i].dx - last.dx) * mix,
      last.dy + (points[i].dy - last.dy) * mix,
    );
    out.add(last);
  }
  out.add(points.last);
  return out;
}

/// PointerDown 时要不要丢掉旧草稿。
///
/// **只在同一设备又按下时丢**：那是「上一笔没收尾就重按」，留着新笔画会接在旧
/// 尾巴上。
///
/// stylus 与 mouse **不能算重按**：Windows 会给同一支笔同时发 `stylus` 与合成的
/// `mouse`（Windows Ink 指针提升）。无条件清草稿的话，笔尖一落第二下就把刚建立
/// 的那一笔清掉了 —— 用户看到「下笔一刹那有显示，很快就没了」，而且草稿没了之后
/// _onPanUpdate 直接 return，后续笔画完全不响应。
bool pagedShouldDropDraftOnDown(
  PointerDeviceKind? previous,
  PointerDeviceKind incoming,
) {
  if (previous == null) return false;
  if (previous == incoming) return true;
  final bool promoted =
      (previous == PointerDeviceKind.stylus &&
          incoming == PointerDeviceKind.mouse) ||
      (previous == PointerDeviceKind.mouse &&
          incoming == PointerDeviceKind.stylus);
  return !promoted;
}

/// 两个不同长度的平行表之间取下标（按比例映射，避免越界）。
int _indexForRatio(int i, int fromLen, int toLen) {
  if (toLen <= 0) return 0;
  if (fromLen <= 1) return 0;
  final double t = i / (fromLen - 1);
  return (t * (toLen - 1)).round().clamp(0, toLen - 1);
}

/// 分页手写的**绝对基准缩放**。
///
/// [kInkFreehandWidth] = 2.0 pt 是连续流那边的基准（那些页面小、贴近 CSS 像素）。
/// 分页这边的纸是 420×630 并被缩放到整屏，同样的 2 pt 在屏幕上偏细、压感区间
/// 也就拉不开。×[1.6] 后基准是 3.2 pt，配合 [pagedPressureWidthFactor] 的
/// 0.15–1.0 区间，一笔之内从 0.48 pt 到 3.2 pt —— 轻重一眼能看出来。
///
/// 只影响**分页**这一条路；连续流与 PDF 的墨不受影响（它们不走这个函数）。
const double kPagedPenBaseScale = 1.6;

/// 「这就是一个点」的位移上限（纸张点，**固定值、不乘压力**）。
///
/// 为什么固定：驱动抖动是绝对像素（1~5px），与压力无关；旧判据乘压力后
/// 在轻压笔（0.2）时阈值只剩 0.6pt，抖动全部漏过 ⟹ 胶囊轮廓 + 锯齿
///（用户截图：鼠标正圆、数位笔又小又锯）。取 3pt ≈ 一次落笔的手抖幅度。
const double kPagedDotTravel = 3.0;

/// 压力 → 线宽倍率。1.0 = 不用压感时的宽度。
///
/// **为什么下限压到 0.15**：笔的基础线宽只有 [kInkFreehandWidth] = 2.0 pt，
/// 而上一版是 0.45–1.0 —— 实际线宽 0.9–2.0 pt，两端只差 1 个像素。用户的原话
/// 是「有一点点粗细变化，但很不明显」，那是这条曲线的必然结果，不是他看错了。
/// 现在给 0.15–1.0（6.7 倍）：实际线宽 0.3–2.0 pt，轻按是发丝、重按是正常
/// 笔宽，一笔之内就能看出轻重。
///
/// 端点行为（这两条别改，各有理由）：
///   · **p = 1.0 → 倍率正好 1.0**：鼠标 / 触屏的压力恒为 1.0，所以它们的
///     观感与接入压感之前**逐像素一致**。若让 p=1 时倍率 > 1，所有鼠标用户的
///     线会整体变粗 —— 那是悄悄改别人的观感。
///   · **p → 0 → 0.15（不归零）**：轻按不能画出断笔。
///
/// 想换手感只改这两个常数，别在绘制处再乘一次。
double pagedPressureWidthFactor(double pressure) {
  final double p = (pressure.isFinite && pressure > 0)
      ? pressure.clamp(0.0, 1.0)
      : 1.0;
  return 0.15 + 0.85 * p;
}

/// 从指针事件里取压力。
///
/// 鼠标恒为 1.0（Windows 上鼠标的 pressure 常常是 0 或 0.5 这种无意义值，
/// 直接采信会让鼠标画的线忽粗忽细）；触摸屏同理按 1.0。只有数位笔才采信它自己的
/// 压力值。
/// 强制采信压力（环境变量 `NC_PRESSURE=1`）。
///
/// 为什么要有这个开关：Windows 上关了「Windows Ink」的笔，系统把它当**鼠标**
/// 上报，`kind` 是 mouse、`pressure` 也没有意义 —— 那种情况下按鼠标处理才是对的。
/// 但用户想验证「我的板子到底给不给压力」时，需要一条不看设备类型的路。
bool forcePagedPressure = false;

/// **手指与笔功能分离**（用户命名的开关）。
///
/// false（默认）= 触摸当鼠标：手指点击 / 拖拽 / 文本操作全走指针那套，
/// 不会留笔迹；true = 触摸独立：单指触摸可当笔画（手指画画），
/// 双指捏合等仍由阅读器的缩放手势处理（墨层只在单指时接管 —— 第二指
/// 落下时捏合识别器与墨层 pan 在竞技场竞争，捏合先成立，墨层收到 cancel）。
bool pagedTouchIsTouch = false;

/// 自绘光标的**唯一**种类（系统光标是否隐藏、画圆点还是圆环，全看它）。
///
/// 为什么做成一个函数：此前宿主层与墨层各写一套判据，结果两套不一致 ——
/// 一处隐藏系统光标、另一处没隐藏，屏幕上就同时出现两个光标；一处切了、
/// 另一处没切，就是“切橡皮光标不出现/卡住”。判据只准写一处。
enum PagedCursorKind {
  /// 不画任何自绘光标（系统光标照常显示）。
  none,

  /// 笔：半透明笔尖圆点。
  dot,

  /// 橡皮：半透明圆环，半径 = 擦除半径。
  ring,
}

/// 由工具与「笔尾橡皮」状态推出光标种类 —— **唯一实现**。
PagedCursorKind pagedCursorKind({
  required InkTool tool,
  required bool deviceEraser,
}) {
  if (deviceEraser || tool == InkTool.eraser) return PagedCursorKind.ring;
  if (tool == InkTool.pen) return PagedCursorKind.dot;
  return PagedCursorKind.none;
}

/// 笔接触是否正在进行（stylus / invertedStylus 按着）。
///
/// Windows 笔在接触过程中会额外合成一串 mouse 事件。那些 mouse down 会进手势
/// 竞技场，而 PanGestureRecognizer 一次只跟一个指针 —— 它一旦跟上了那个迟迟
/// 不收尾的合成 mouse，后续 stylus down 就进不了场：没有 panStart、没有 move
/// 更新，表现就是「不许录入」（日志实证 panEnd ptr=14 owner=null）。
/// 笔按着时把 mouse 摘掉，合成流就不再捣乱。
bool pagedPenContactActive = false;

/// **最后一次指针的全局坐标**（宿主的舞台 MouseRegion 写入）。
///
/// 为什么放在全局而不是墨层自己记：墨层在鼠标/选择模式下整棵在 IgnorePointer
/// 里，hover 一个都收不到；而 opaque:false 的 MouseRegion 也只有孩子被命中时
/// 才进命中链 —— 两条路都拿不到位置。宿主舞台层一定有孩子被命中，所以由它
/// 记全局坐标，墨层需要时自己换算成纸坐标。
ui.Offset? pagedLastGlobalPointer;

/// 上面那个坐标的写入时刻（两个来源取新者用）。
DateTime pagedLastGlobalPointerAt = DateTime.fromMillisecondsSinceEpoch(0);

/// 光标位置变更信号：**专门用来触发重绘**。
///
/// 为什么必须有它：墨层的重绘只由 `_bump()` 驱动，而 `_bump()` 只在墨层自己收到
/// 事件时调用。舞台层收到 hover 时只更新了坐标变量 —— 画面不会重画，于是
/// 「指针一直在动、圈却停在原地」（用户实测）。舞台层每次 hover 递增这里，
/// painter 监听它：位置一变就重画。
final ValueNotifier<int> pagedCursorTick = ValueNotifier<int>(0);

void pagedNoteCursorMoved() => pagedCursorTick.value++;

/// 墨层的手势识别器该收哪些设备（见 [pagedTouchIsTouch] 的注释）。
Set<PointerDeviceKind> pagedInkDevices() => pagedPenContactActive
    ? const <PointerDeviceKind>{
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      }
    : pagedTouchIsTouch
    ? const <PointerDeviceKind>{
        PointerDeviceKind.mouse,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.touch,
      }
    : const <PointerDeviceKind>{
        PointerDeviceKind.mouse,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      };

/// 把一次指针事件的压力**归一化到 0..1**。
///
/// 关键在「归一化」而不是「夹取」：数位板报的 often 是设备原始量程，不是 0..1。
/// 实测这台 XP-Pen 报的是 `pressure=91..1024`、`pressureMin=0`、`pressureMax=1024`
/// —— 早先代码直接 `clamp(0,1)`，于是**每一个值都被夹成 1.0**，压感看起来
/// 完全没生效（用户报的「依旧没压感」就是这么来的，数据一直都在）。
///
/// 所以必须按设备自己的量程折算：
///   normalized = (p - min) / (max - min)
/// 量程退化（max <= min，鼠标常见）时返回 1.0。
double pagedNormalizedPressure(PointerEvent e) {
  final double p = e.pressure;
  final double lo = e.pressureMin;
  final double hi = e.pressureMax;
  if (!p.isFinite) return 1.0;
  // 量程无效（鼠标、触屏这类不报压感的设备）⇒ 恒 1.0，与加压感之前一致。
  if (!lo.isFinite || !hi.isFinite || hi <= lo) return 1.0;
  final double t = (p - lo) / (hi - lo);
  if (!t.isFinite) return 1.0;
  return t.clamp(0.0, 1.0);
}

double pagedPressureOf(PointerEvent e) {
  // **WinTab 桥优先**：实验台的参数只有 lab 自己用得到，正式链此前一行
  // 都没读（用户点破「你启用的是软件入口，不是阅读区」）。驱动勾掉
  // Windows Ink 后笔是以 kind=mouse 上报的，走下面的分支会恒返回 1.0 ——
  // 阅读区从来没有压感就是这个原因。桥锁定且样本新鲜（250ms 内）时
  // 用它的 8192 级真实压力；拿不到就原样退回指针事件，行为与并入前一致。
  final double? wtP = WintabClient.instance.pressureNow();
  if (wtP != null) return wtP;
  // **WinTab 桥优先**（用户：并入后要的是阅读区，不是软件入口）。
  //
  // 驱动勾掉 Windows Ink 后，笔是以 mouse 身份上报的 —— Flutter 的
  // pressure 对 mouse 没有意义，下面那段「鼠标恒 1.0」正是为此写的。
  // 结果就是阅读区压感恒满、粗细不动。桥锁定且这一包新鲜时，用它的
  // 8192 级真实压力覆盖；拿不到（Ink 模式 / 桥不可用 / 笔已停）就原样
  // 走指针逻辑，行为与并入前逐字节一致。
  final double? wt = WintabClient.instance.pressureNow();
  if (wt != null) return wt;
  // 鼠标 / 触屏 / 触控板不报压感：恒 1.0（判据在 pointer_policy，见规则 §3）。
  if (!pagedDeviceReportsPressure(e.kind)) return 1.0;
  return pagedNormalizedPressure(e);
}

/// 把「纸上的一个矩形」裁成直角（纸张坐标 → 本层局部像素）。
///
/// 为什么不用 [ClipRRect] 的 6px 圆角：纸有圆角，图没有 —— 看图窗把本层
/// 挂在图片框里，圆角会把图角上的墨啃掉一块（用户看得见）。
class _PagedInkRectClipper extends CustomClipper<RRect> {
  const _PagedInkRectClipper(this.rect, this.scale);

  /// 裁剪矩形（纸张坐标）。
  final ui.Rect rect;

  /// 纸张坐标 × 它 = 本层局部像素。
  final double scale;

  @override
  RRect getClip(Size size) => RRect.fromRectAndRadius(
    ui.Rect.fromLTWH(
      rect.left * scale,
      rect.top * scale,
      rect.width * scale,
      rect.height * scale,
    ),
    Radius.zero,
  );

  @override
  bool shouldReclip(_PagedInkRectClipper oldClipper) =>
      oldClipper.rect != rect || oldClipper.scale != scale;
}

class _PagedInkLayerState extends State<PagedInkLayer> {
  /// 橡皮拖动是否已经开了一次「批量擦除」（一次拖动 = 一步撤销）。
  bool _eraserBatchOpen = false;

  /// 正在播放的 GIF（relPath → 帧表 / 当前帧）。只有[PagedInkLayer.animateGif]
  /// 开着、且这张纸上有动图时才挂节拍器（40ms 一跳，比 60fps 省）。
  final Map<String, GifAnimation> _gifs = <String, GifAnimation>{};
  final Map<String, ui.Image> _gifNow = <String, ui.Image>{};
  final Set<String> _gifAsked = <String>{};
  final Stopwatch _gifClock = Stopwatch();
  Timer? _gifTimer;
  int _gifTick = 0;
  PagedInkDraft? _draft;

  /// 草稿是**原地改点**的（每帧新建 List 太亏），对象身份不变，
  /// 绘制层只能靠这个计数知道该重画了。
  int _draftTick = 0;

  /// 草稿变化信号。**只触发 CustomPaint 重绘，不重建 widget 树**。
  ///
  /// 为什么不用 setState：手写时每个 PointerMove 都会走到这里（实测中位间隔
  /// 8ms ≈ 125Hz），而 setState 会重建整棵子树（ClipRRect → RawGestureDetector
  /// → CustomPaint …）。125 次/秒的树重建是纯粹的浪费，也是延迟与卡顿的来源。
  /// 改成 ValueNotifier + RepaintBoundary 后，每帧只重跑 paint()。
  final ValueNotifier<int> _repaint = ValueNotifier<int>(0);

  /// 标记草稿变了：值加一即触发重绘。
  void _bump() {
    _draftTick++;
    _repaint.value = _draftTick;
  }

  /// 橡皮的圆环位置（纸张坐标）。null = 不画圆环。
  ///
  /// 鼠标用 [MouseRegion.onHover] 喂它；拖动时由 pan 回调顺手更新 ——
  /// 按下之后 onHover 就不再来了，只靠 hover 的话「按住拖动」时圆环会定住。
  ui.Offset? _cursor;

  /// 纸张尺寸（纸张点）。由 [LayoutBuilder] 每次布局刷新 —— 它只是把「上一帧
  /// 已经量到的尺寸」记下来给手势回调读，所以不在 build 里 setState。
  ui.Size _paper = ui.Size.zero;

  /// 最近一次指针事件报上来的压力（0..1）。
  ///
  /// 为什么要这样一个「旁听值」：GestureDetector 的 onPanStart/onPanUpdate 给的
  /// 是 DragStartDetails / DragUpdateDetails，**里面没有 pressure** —— 压感只在
  /// 原始 PointerEvent 上。所以手势仍归 GestureDetector（它要参与竞技场，否则
  /// 拖笔时纸会跟着滚），压力由一个完全旁听的 Listener 记下来。
  ///
  /// 代价是一个事件的滞后（Listener 与手势回调在同一次派发里，顺序差一层），
  /// 60Hz 下约十几毫秒，笔迹上看不出来。
  double _lastPressure = 1.0;

  /// 当前草稿是被哪种设备画起来的（stylus / mouse / touch）。
  ///
  /// 用来区分「同一支笔的提升事件」与「真的换了输入设备」—— 见 _onPointerDown
  /// 里那段注释（无条件清草稿会把刚建立的那一笔清掉）。
  PointerDeviceKind? _draftKind;

  /// 最近一次 PointerDown 的设备类型（panStart 要用它给草稿记来源）。
  PointerDeviceKind? _lastDownKind;

  /// 最近一次 PointerDown 的指针 id（panStart 用它认领草稿）。
  int? _lastDownPointer;

  void _setDraftKind(PointerDeviceKind? k) => _draftKind = k;

  /// 上一次写进日志的压力（只为减少日志量）。
  double _lastLoggedPressure = -1;

  double get _k =>
      (widget.scale.isFinite && widget.scale > 0) ? widget.scale : 1.0;

  /// 生效的橡皮半径（纸张点）。参数优先，其次是全局设置。
  double get _eraserRadius {
    final double r = widget.eraserRadius ?? PagedEraserSettings.radius.value;
    return (r.isFinite && r > 0) ? r : kPagedEraserRadius;
  }

  /// 交给下层（InkController）的遮罩形状：尺寸用**生效半径**，形状/比例仍是
  /// [PagedEraserSettings.blotAt] 那一处判据。
  EraseCircle _eraserBlotAt(ui.Offset center) =>
      PagedEraserSettings.blotAt(center, halfW: _eraserRadius);

  /// 把一个**纸张坐标**的点夹进纸张矩形。
  ///
  /// 上界是纸张尺寸（point），不是它的显示像素 —— 局部像素除以 [_k] 之后才
  /// 是纸张坐标，这一步一旦弄反，缩放比越大能画出去的越远。
  /// 量不到纸（还没布局 / 约束无界）时**不夹，原样放行**：那会儿夹等于把一整张
  /// 纸的点全挤到同一个角落，用户看到的是「画了但什么都没有」—— 比不夹更糟。
  /// 这也是为什么 [_build] 在量不到纸时会把 `_paper` 清成 zero 而不是留着旧值。
  ui.Offset _clampToPaper(ui.Offset p) => pagedClampToPaper(p, _paper);

  /// 当前工具要不要吃指针。
  ///
  /// 判据与连续流同源（[InkController.enabled] 由宿主按工具派生），但「让开」
  /// 这一半必须与选择层**互补**：选择层在 `!_tool.drawsInk` 时进场，这里就得在
  /// 那同一时刻退场。两层都接指针 = 谁先到谁赢，两层都不接 = 纸是死的。
  ///
  /// 判据读 [pagedPointerRouting]，与宿主是同一份 —— 两层各写一套判据迟早
  /// 会同时接指针或同时让开。
  /// **判据只有一个**：[pagedPointerRouting]。宿主用它决定谁接指针，这里用它
  /// 决定要不要让开 —— 两边读同一个函数，不存在第二套判据。
  ///
  /// 橡皮擦不再单列一条：它不产墨（`drawsInk == false`），但 `pagedPointerRouting`
  /// 里它是 `ink: true`（它确实要吃指针），所以走下面这行就自然成立。早先这里
  /// 额外写了一条 `if (t == InkTool.eraser) return false` —— 那正是第二套判据的
  /// 雏形，两处迟早各说一套。
  ///
  /// 产墨 / 橡皮工具要让开的唯一情形是「笔模式关着」（[InkController.enabled]）：
  /// 那是宿主的显式开关，不是工具属性。
  /// 当前按着屏幕的指针集合（区分「同一次接触的重复 down」与「新接触」，
  /// 见 onPointerDown 的注释）。
  /// 草稿最后一次被更新的时刻（判断「同一次接触的重复 down」，见 onPointerDown）。
  DateTime _draftTouchedAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    // WinTab 桥客户端（幂等单例）：正式链与实验台共用同一个 handler，
    // 谁先起都一样；偏好为 WinTab 且桥可用时才接管压力。
    WintabClient.instance.start();
    // **切换笔/橡皮的那一帧就把光标摆出来**：系统光标在切换瞬间被隐藏，而
    // 自绘圈要靠下一次 hover 才知道位置 —— 笔停着不动就会「光标消失」
    // （用户实测，且首次必定出现）。监听 controller，切换时用最后已知位置
    // 预热并重画，不必等 hover、也不必等 widget 重建。
    widget.controller.addListener(_warmCursor);
    _ensureGifs();
    // **卡死取证器**：每 200ms 查一次「笔还按着，但已 400ms 没有指针事件」。
    // 触发时把当时所有可能阻断输入的判据一起打出来（快照，不是推断）：
    // 三个计数谁先停、draft.pointer 与 _lastDownPointer 是否相等、接触标志、
    // passThrough、工具、点数。
    _stallTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!pagedPenContactActive || _stallReported) return;
      final int since = DateTime.now()
          .difference(_lastAnyPointerAt)
          .inMilliseconds;
      if (since < 400) return;
      _stallReported = true;
      final PagedInkDraft? d = _draft;
      Log.instance.info(
        'perf',
        'STALL sinceMs=$since evMove=$_evMove evPanUpd=$_evPanUpdate ' +
            'evAppend=$_evAppend evDown=$_evDown evUp=$_evUp ' +
            'hasDraft=${d != null} draftPtr=${d?.pointer} ' +
            'lastDownPtr=$_lastDownPointer pts=${d?.points.length} ' +
            'penContact=$pagedPenContactActive passThrough=$_passThrough ' +
            'tool=${widget.controller.effectiveTool.name} ' +
            'enabled=${widget.controller.enabled}',
      );
    });
  }

  // ── 卡死取证计数 ────────────────────────────────────────────────────
  Timer? _stallTimer;
  DateTime _lastAnyPointerAt = DateTime.now();
  bool _stallReported = false;
  int _evMove = 0;
  int _evPanUpdate = 0;
  int _evAppend = 0;
  int _evDown = 0;
  int _evUp = 0;

  /// 幽灵抬笔自愈：move 说「还按着」，但我们手上已经没有草稿了。
  ///
  /// 这说明系统提前发过 up（草稿当场被提交/清空），而笔并未真正离开。
  /// 处理：立刻重建草稿并把当前点喂进去 —— 笔迹从断点继续，不再等下一笔。
  /// 同时也留一行证据（GHOST-UP），下次可以直接看到发生了几次。
  void _ghostUpRecover(PointerMoveEvent e) {
    if (e.buttons == 0) return;
    if (e.kind != PointerDeviceKind.stylus &&
        e.kind != PointerDeviceKind.invertedStylus) {
      return;
    }
    if (_draft != null) return;
    final ui.Offset paper = _clampToPaper(e.localPosition / _k);
    final InkTool tool = widget.controller.effectiveTool;
    Log.instance.info(
      'ink',
      'GHOST-UP kind=${e.kind.name} buttons=${e.buttons} at=$paper',
    );
    _draft = PagedInkDraft(
      tool: tool,
      points: <ui.Offset>[paper],
      isEraser: tool == InkTool.eraser,
      eraserMode: widget.controller.eraserMode,
      pointer: e.pointer,
    )..pressures.add(_lastPressure);
    _lastDownPointer = e.pointer;
    _lastDownKind = e.kind;
    _draftTouchedAt = DateTime.now();
    pagedPenContactActive = true;
    _cursor = paper;
    _bump();
  }

  // ── 原始路径 vs 落纸路径 ───────────────────────────────────────────
  int _rawMove = 0;
  int _rejNull = 0;
  int _rejPtr = 0;
  int _rejPaper = 0;
  int _rejShape = 0;
  ui.Offset? _lastRawPaper;
  DateTime _rawPathSince = DateTime.now();

  void _evHitMove() {
    _evMove++;
    _lastAnyPointerAt = DateTime.now();
    _stallReported = false;
  }

  void _evHitPan() {
    _evPanUpdate++;
    _lastAnyPointerAt = DateTime.now();
  }

  void _evHitAppend() => _evAppend++;

  void _evHitDown() {
    _evDown++;
    _lastAnyPointerAt = DateTime.now();
    _stallReported = false;
  }

  void _evHitUp() {
    _evUp++;
    _lastAnyPointerAt = DateTime.now();
    _stallReported = false;
  }

  @override
  /// 有动图就挂节拍器；没有就绝不挂（每帧多一次 setState 的代价不该白付）。
  void _ensureGifs() {
    if (!widget.animateGif) return;
    for (final ImageElement el in widget.images) {
      if (!_gifAsked.add(el.relPath)) continue;
      final Uint8List? b = widget.imageBytesOf?.call(el.relPath);
      if (b == null || !isGifBytes(b)) continue;
      unawaited(() async {
        final GifAnimation? g = await decodeGifAnimation(b);
        if (g == null || !mounted) return;
        _gifs[el.relPath] = g;
        _startGifClock();
      }());
    }
  }

  void _startGifClock() {
    if (_gifTimer != null || _gifs.isEmpty) return;
    _gifClock.start();
    _gifTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (!mounted || _gifs.isEmpty) return;
      final int ms = _gifClock.elapsedMilliseconds;
      bool changed = false;
      _gifs.forEach((String rel, GifAnimation g) {
        final ui.Image f = g.frames[gifFrameIndexAt(g, ms)];
        if (!identical(_gifNow[rel], f)) {
          _gifNow[rel] = f;
          changed = true;
        }
      });
      if (!changed) return;
      setState(() => _gifTick++);
    });
  }

  void dispose() {
    widget.controller.removeListener(_warmCursor);
    _gifTimer?.cancel();
    _gifTimer = null;
    for (final GifAnimation g in _gifs.values) {
      for (final ui.Image f in g.frames) {
        f.dispose();
      }
    }
    _gifs.clear();
    _gifNow.clear();
    // 取证定时器必须撤销：widget 测试里留着 pending timer 会直接判失败。
    _stallTimer?.cancel();
    _stallTimer = null;
    // 桥客户端按引用计数释放（实验台可能还在用，最后一个 dispose 才停）。
    WintabClient.instance.stop();
    super.dispose();
  }

  // ── 光标切换取证（卡住时必须有依据）─────────────────────────────────
  DateTime? _cursorSwitchAt;
  int _cursorHoverAfterSwitch = 0;

  ui.Offset? _cursorWarmAt;
  ui.Offset? _cursorFirstHoverAt;

  /// 光标位置：**两个 hover 来源取新者**（墨层自己的 + 舞台层的）。
  ///
  /// 为什么需要：只有 hover 会更新位置，而墨层的 hover 在某些工具/命中状态下
  /// 收不到（它在 IgnorePointer 里）。舞台层一定有孩子被命中，两者互为备份，
  /// 取“更晚写入”的那一个，就不会出现“一边在动、圈却停着”。
  ui.Offset? _liveCursor() {
    final ui.Offset? local = _cursor;
    final ui.Offset? g = pagedLastGlobalPointer;
    if (g != null && pagedLastGlobalPointerAt.isAfter(_lastPointerPaperAt)) {
      final RenderBox? box = context.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        final ui.Offset inBox = box.globalToLocal(g);
        // **判越界要用「纸」的范围，不能用图层范围**：墨层按契约铺满整个舞台
        // （那样指针坐标就是舞台坐标，paneRects 不用二次换算），所以图层边界
        // 永远框不住“离开阅读区”。舞台层在侧栏上也持续发 hover ⟹ 必须拿纸
        // 尺寸判：纸外就不画（用户实测：鼠标移到侧栏，圈还留在阅读区里）。
        if (_paper.width > 0 && _paper.height > 0) {
          final ui.Offset paperPt = inBox / _k;
          if (paperPt.dx < 0 ||
              paperPt.dy < 0 ||
              paperPt.dx > _paper.width ||
              paperPt.dy > _paper.height) {
            return null;
          }
          return paperPt;
        }
        return _clampToPaper(inBox / _k);
      }
    }
    return local;
  }

  void _noteCursorMove(String source, ui.Offset paper) {
    final DateTime? at = _cursorSwitchAt;
    if (at == null || _cursorHoverAfterSwitch >= 3) return;
    _cursorHoverAfterSwitch++;
    final int dt = DateTime.now().difference(at).inMilliseconds;
    if (source == 'warm') _cursorWarmAt = paper;
    if (source == 'hover' && _cursorFirstHoverAt == null) {
      _cursorFirstHoverAt = paper;
    }
    final ui.Offset? w = _cursorWarmAt;
    final double? d = w == null ? null : (paper - w).distance;
    // **数值**，不是对象：X/Y 与「相对预热位置的偏移」都要有。
    Log.instance.info(
      'perf',
      'CURSOR-MOVE dt=${dt}ms src=$source ' +
          'x=${paper.dx.toStringAsFixed(1)} y=${paper.dy.toStringAsFixed(1)} ' +
          'dWarm=${d == null ? 'na' : d.toStringAsFixed(1)}',
    );
  }

  void _warmCursor() {
    final InkTool et = widget.controller.effectiveTool;
    if (et != InkTool.pen && et != InkTool.eraser) return;
    _cursorSwitchAt = DateTime.now();
    _cursorHoverAfterSwitch = 0;
    // **只在「还没有位置」时预热**：早先无条件执行，于是每次 controller 通知
    //（切换、擦除提交…）都把光标拽回那个**旧的**最后位置 —— 圈出现后被反复
    // 拽回去，看起来就是「卡在原地半秒才跟上鼠标」。有位置之后交给 hover。
    if (_cursor != null) return;
    // **优先用宿主记录的全局坐标**：它由「触发切换的那个笔事件」刷新，
    // 就是当前真实位置；而 _lastPointerPaper 可能还停在上一次鼠标 hover 的地方
    // —— 用它会先出现在错的位置、等下一次 hover 才跳回，看起来就是卡半秒。
    ui.Offset? last;
    final ui.Offset? g = pagedLastGlobalPointer;
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (g != null && box != null && box.hasSize) {
      last = _clampToPaper(box.globalToLocal(g) / _k);
    }
    last ??= _lastPointerPaper;
    if (last == null) return;
    if (_cursor != last) _cursor = last;
    _noteCursorMove('warm', last);
    _bump();
  }

  /// 上一次收到的指针位置（纸张坐标）。
  ///
  /// 切换笔/橡皮时系统光标会立刻隐藏，而自绘圈靠 hover 事件定位 —— 若笔此刻
  /// 停着不动就没有新 hover，圈会一直不出现（用户实测：首次切换必定「光标
  /// 消失」）。记住最后位置，切换时用它预热光标。
  ui.Offset? _lastPointerPaper;

  /// 局部 hover 的写入时刻（与舞台层的全局坐标比新）。
  DateTime _lastPointerPaperAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 自绘光标画成什么。指定设备集合且**不含鼠标**时恒 none。
  ///
  /// 为什么：那时鼠标只负责平移与点工具条，跟着它跑一个笔尖圆点/橡皮圈
  /// 是错的（用户看到的是「我只想挪图，却一直有个圈跟着」）。
  PagedCursorKind get _cursorKind {
    final Set<PointerDeviceKind>? only = widget.pointerDevices;
    if (only != null && !only.contains(PointerDeviceKind.mouse)) {
      return PagedCursorKind.none;
    }
    return pagedCursorKind(
      tool: widget.controller.effectiveTool,
      deviceEraser: widget.controller.deviceEraser,
    );
  }

  /// 本层收不收这一路指针。默认全收（与老行为逐字节一致）。
  bool _wants(PointerDeviceKind kind) {
    final Set<PointerDeviceKind>? only = widget.pointerDevices;
    return only == null || only.contains(kind);
  }

  bool get _passThrough {
    // 指定了设备集合 ⟹ 本层恒定留在命中链上，让开与否交给 [_wants] 逐事件判
    // （理由见 [PagedInkLayer.pointerDevices]）。
    if (widget.pointerDevices != null) return false;
    final InkTool t = widget.controller.effectiveTool;
    if (!pagedPointerRouting(t).ink) return true;
    // 橡皮擦不看笔模式开关：擦是用户主动挑的事（连续流那边也是这个口径）。
    if (t == InkTool.eraser) return false;
    return !widget.controller.enabled;
  }

  void _onPanStart(DragStartDetails d) {
    final InkTool tool = widget.controller.effectiveTool;
    Log.instance.debug(
      'ink',
      'panStart tool=${tool.name} at=${d.localPosition}',
    );
    // 落笔点先夹再存：存储即合法，画的时候不必再判一次。
    final ui.Offset paper = _clampToPaper(d.localPosition / _k);
    if (widget.controller.effectiveTool == InkTool.eraser ||
        widget.controller.effectiveTool == InkTool.pen) {
      // 同上：圆环 / 笔尖圆点走 widget 状态。
      _cursor = paper;
      _bump();
    }
    final int pid = _lastDownPointer ?? -1;
    final PagedInkDraft? live = _draft;
    // 同一支笔的第二个手势（合成的 mouse）不另起草稿：沿用已有的那一条。
    if (live != null && live.pointer != pid) {
      Log.instance.debug('ink', 'panStart 忽略 ptr=$pid owner=${live.pointer}');
      return;
    }
    Log.instance.debug(
      'ink',
      'panStart kind=${_lastDownKind?.name} ptr=$pid live=${live != null}',
    );
    // 草稿已在 down 时建立（见 Listener.onPointerDown 的注释）—— pan 接管
    // **沿用那一份，不覆盖**：落笔点与压力就是用户真实按下的那一下。
    if (live != null && live.pointer == pid) {
      Log.instance.debug('ink', 'panStart 沿用 down 草稿');
      _setDraftKind(_lastDownKind);
      return;
    }
    _setDraftKind(_lastDownKind);
    // 笔尾橡皮与工具无关：那一端报的是 invertedStylus —— 这一笔按橡皮处理，
    // 宿主的当前工具不动（所以抬笔也不用恢复）。
    final InkTool draftTool = widget.controller.effectiveTool;
    _draft = PagedInkDraft(
      tool: draftTool,
      points: <ui.Offset>[paper],
      isEraser: draftTool == InkTool.eraser,
      eraserMode: widget.controller.eraserMode,
      pointer: pid,
    )..pressures.add(_lastPressure);
    _bump();
  }

  /// **把纸面上的一个点喂进当前草稿**（唯一实现）。
  ///
  /// 由**旁听层**（Listener.onPointerMove）驱动：日志实证，笔画中途
  /// 手势识别器会停止派发更新（raw 仍每秒 248 次、四个拒绝计数全 0、
  /// 点数却冻住），也就是竞技场把这一笔弄丢了。旁听层与竞技场无关，
  /// 事件一定到；手势路径保留作为兜底，重复点由 0.01 点的精确去重挡掉。
  void _feedPoint(ui.Offset paper, int pointer) {
    final PagedInkDraft? d = _draft;
    if (d == null || d.pointer != pointer) return;
    if (d.tool.isTwoPointShape) return;
    if (d.points.isNotEmpty) {
      if ((paper - d.points.last).distance < 0.01) return;
    }
    d.points.add(paper);
    d.pressures.add(_lastPressure);
    _evHitAppend();
    _draftTouchedAt = DateTime.now();
    _bump();
  }

  void _onPanUpdate(DragUpdateDetails d) {
    _evHitPan();
    final PagedInkDraft? draft = _draft;
    // 只让**发起这条草稿的指针**更新它。
    if (draft == null || draft.pointer != _lastDownPointer) {
      if (draft == null) {
        _rejNull++;
      } else {
        _rejPtr++;
      }
      // **橡皮例外**：橡皮不需要草稿（用户裁定「根本没必要那么复杂」）。
      // 擦除是即时几何操作 —— 驱动在拖动中会反复重发 down（日志实证：连续
      // invertedStylus down 每 0.3~0.6s 一个、pointer id 各不相同），
      // 草稿被反复重建 ⟹ 卡顿 + 漏墨全来自它。橡皮的 move 直接按当前位置擦。
      if (widget.controller.effectiveTool == InkTool.eraser) {
        _feedEraser(_clampToPaper(d.localPosition / _k));
      }
      return;
    }
    final ui.Offset rawPaper = d.localPosition / _k;
    // **越界即断**（超链接笔豁免）：不把点夹回边界继续画 —— 夹回去会在纸边
    // 拖出一条用户没画过的直线。断法是把这一笔当场收尾（与抬手同一条路）。
    if (pagedBreaksOnLeavingPaper(draft.tool) &&
        !pagedInsidePaper(rawPaper, _paper)) {
      _rejPaper++;
      Log.instance.info(
        'ink',
        'BREAK-PAPER at=$rawPaper paper=$_paper pts=${draft.points.length}',
      );
      _draft = null;
      _bump();
      _settle(draft);
      return;
    }
    final ui.Offset paper = _clampToPaper(rawPaper);
    _draftTouchedAt = DateTime.now();
    // **橡皮实时擦除**（用户裁定：不要等抬笔才擦）：每移动一小段就按当前
    // 扫掠轨迹擦一次，手感与主流绘画软件一致。
    if (draft.isEraser) {
      // 与旁听层（onPointerMove）走**同一条**插值路径：擦除连续与否只准有一处
      // 判据（[_feedEraser]）。两条各写一遍时，改了一条另一条就悄悄退化。
      _feedEraser(paper);
    }
    if (draft.isEraser || draft.tool == InkTool.pen) {
      // 圆环 / 笔尖圆点是 **widget 层状态**（painter 的 cursor 参数），
      // 必须走 setState 才能传下去。
      //
      // **笔也要更新**（用户实测：落笔后圆点定在下笔位置不动、抬笔才跳回来）
      // —— 拖动期间没有 hover 事件，位置只能在这里跟。
      _cursor = paper;
      _bump();
    }
    if (draft.tool.isTwoPointShape) {
      _rejShape++;
      // 两点形状只关心终点：起点在落笔那一刻就定了。
      if (draft.points.length < 2) {
        draft.points.add(paper);
        draft.pressures.add(_lastPressure);
      } else {
        draft.points[1] = paper;
        if (draft.pressures.length > 1) draft.pressures[1] = _lastPressure;
      }
    } else {
      // 与旁听层共用同一条追加路径（0.01 点精确去重，重复调用不会重复加点）。
      _feedPoint(paper, draft.pointer ?? _lastDownPointer ?? -1);
    }
    _bump();
  }

  void _onPanEnd() {
    final PagedInkDraft? draft = _draft;
    Log.instance.debug(
      'ink',
      'panEnd ptr=$_lastDownPointer owner=${draft?.pointer} '
          'pts=${draft?.points.length}',
    );
    // 只有**发起这条草稿的指针**能收尾；合成 mouse 的那次结束不能提交半条。
    if (draft == null || draft.pointer != _lastDownPointer) return;
    _draft = null;
    _bump();
    _settle(draft);
  }

  void _onPanCancel() {
    Log.instance.debug(
      'ink',
      'panCancel ptr=$_lastDownPointer owner=${_draft?.pointer}',
    );
    if (_draft == null || _draft!.pointer != _lastDownPointer) return;
    // **单点不在 cancel 里丢**：竞技场把纯点击判给 tap 时 pan 收 onCancel，
    // 草稿还只有落笔那一个点 —— 它正是「戳一下」的笔迹，交给 Listener 的
    // onPointerUp 兜底提交（见那里的注释）；这里清掉就等于把点扔了。
    if (_draft!.points.length == 1 && !_draft!.isEraser) return;
    _draft = null;
    _bump();
  }

  /// 上一次实时擦除的落点（用于节流，见 _onPanUpdate 的注释）。
  ui.Offset? _lastEraseAt;

  /// 本次橡皮拖动累积的点，以及给 painter 的实时轨迹预览。
  final List<ui.Offset> _eraserTracePts = <ui.Offset>[];
  EraserTraceStroke? _eraserLiveTrace;

  /// 实时擦除一次：与抬笔那条路走同一个模型口径（同样的档位、同样的半径）。
  /// **沿轨迹擦到当前位置**（唯一实现，旁听层与手势层共用）。
  ///
  /// 为什么要插值：早先按「移动超过半个笔刷才擦一次」节流，两个采样点之间的墨
  /// 就漏掉，用户看到的是「擦除一蹦一蹦」。这里按 0.4×短半轴把两点之间补满，
  /// 覆盖连续，成本仍是每个采样点一个形状。
  /// **这条笔迹是否已经被擦到肉眼看不见**：把它连同遮罩画进一张小图，统计 alpha 总量。
  /// 小于 [kEraseEmptyAlphaMass] 即判定为空（判据来自渲染本身，不是几何近似）。
  Future<bool> _strokeInvisible(FreehandStroke s) =>
      pagedStrokeIsInvisible(s, widget.inkColor);

  /// 橡皮指针是否按着：抬笔后迟到的移动事件不许再开一批（那会多出一步）。
  bool _eraserPointerDown = false;

  void _feedEraser(ui.Offset paper) {
    if (!_eraserPointerDown) return;
    if (!_eraserBatchOpen) {
      widget.controller.beginEraseBatch();
      _eraserBatchOpen = true;
      // **每次新拖动必须先清空上一次的点**：不清的话，这条轨迹会跨两次拖动，
      // 起点落在上一处 ⟹ 一落笔就沿着错误的连线裁掉一大片（用户实测）。
      _eraserTracePts.clear();
      _eraserLiveTrace = null;
      _lastEraseAt = null;
    }
    ui.Offset? last = _lastEraseAt;
    // **断线保护**：抬笔事件有时收不到，上一次的落点会留下来，这一笔的第一个
    // lerp 就会横跨整页 ⟹ 一落笔裁掉一大片（用户实测）。采样间距不可能这么大，
    // 超过 120pt 就当新的一笔，丢掉旧点。
    if (last != null && (paper - last).distance > 120) {
      _eraserTracePts.clear();
      _eraserLiveTrace = null;
      _lastEraseAt = null;
      last = null;
    }
    final EraseCircle probe = PagedEraserSettings.blotAt(
      paper,
      halfW: _eraserRadius,
    );
    final double step = pagedEraseStepFor(probe);
    final List<ui.Offset> path = <ui.Offset>[];
    if (last == null) {
      path.add(paper);
    } else {
      final double dist = (paper - last).distance;
      if (dist >= step) {
        final int n = (dist / step).floor();
        for (int i = 1; i <= n; i++) {
          path.add(ui.Offset.lerp(last, paper, i / (n + 1))!);
        }
        path.add(paper);
      }
    }
    if (path.isEmpty) return;
    _lastEraseAt = paper;
    // **橡皮写遮罩**：定位口径与笔迹完全相同（同一张纸、同一套坐标），
    // 遮罩由 _paintStroke 内部裁剪，位置天然正确。
    _liveErase(path);
  }

  void _liveErase(List<ui.Offset> points) {
    // **单点也要擦。** 判据写成 < 2 时，实时擦除每次都直接返回 ——
    // 这正是「所有橡皮都不擦」的最后一环：Listener 传进来的是**单点扫掠**
    // （每次移动一个采样点），被这一行全数丢掉了。单点 = 笔刷圆压在该点，
    // 语义与拖动完全一致。
    final InkController c = widget.controller;
    final EraserSweep sweep = EraserSweep(
      pane: widget.pane,
      page: widget.pageIndex,
      bookKey: widget.bookKey,
      points: points,
    );
    if (c.eraserMode == EraserMode.block) {
      // 按块擦 = **遮罩擦除**（不切点，形状不变、边缘是笔刷轮廓）。
      // blotAt 由本层提供：InkController 不认识分页设置（反向依赖会把两层缠死），
      // 但它需要"同一个形状工厂"，否则遮罩与光标会各画一套。
      c.eraseMaskAlong(sweep, tolerance: _eraserRadius, blotAt: _eraserBlotAt);
    } else {
      c.eraseAlong(sweep, tolerance: _eraserRadius);
    }
  }

  void _settle(PagedInkDraft draft) {
    final InkController c = widget.controller;
    if (draft.isEraser) {
      // 分页舞台上橡皮擦**是圆形笔刷**：整条拖动轨迹交给「按笔划擦」那一档，
      // tolerance = 笔刷半径。eraserTargets 的 stroke 判据是
      // 「扫掠路径到笔迹路径的最近距离 ≤ tolerance」，把它读成圆就是：
      // 圆心沿轨迹走一圈，凡被这个圆扫过的墨整条消失。这正是用户要的手感。
      //
      // 为什么不用 block：block 的判据是「目标包围盒完全落在扫过的矩形里」，
      // 它存在的意义就是鼠标拖出一个矩形去框选 —— 那正是用户抱怨的那件事。
      // 分页这层不再有矩形框选：block 到这里退化成本笔刷（连续流那边的老行为
      // 不动，那边仍按 controller.eraserMode 走）。
      //
      // 为什么 through 原样保留：它的语义是「压到包围盒也擦，且不分工具类别」，
      // 那是用户显式选的穿透擦，不是框选；压掉它会悄悄改变 user 的选择。
      //
      // 半径为什么直接当 tolerance：笔刷圆扫过 = 轨迹到笔迹的距离 ≤ 半径，
      // 与 eraserTargets 的 stroke 判据是同一个式子，不需要新分支。
      // **接触即擦**：点一下也要擦得掉（用户实测「橡皮擦不掉东西」）。
      // 早先这里要求至少两个点，于是轻点/短擦什么都不发生。
      // 界面点击不受影响 —— 工具栏与笔记栏不在墨层覆盖范围内，事件本来就到不了这里。
      if (draft.points.isEmpty) return;
      // **三种擦法各走各的**（用户实测：以前三个档位都只会按笔划擦）。
      // 判据全在模型的 eraserTargets 里（stroke = 路径距离、block = 包围盒
      // 完全落入框内、through = 压到包围盒就擦且不分工具类别），这里只负责
      // 把真实的 eraserMode 传下去 —— 早先那笔「临时换成 stroke」正是这个
      // bug 的根：它把用户选的档位吃掉了。
      final EraserSweep sweep = EraserSweep(
        pane: widget.pane,
        page: widget.pageIndex,
        bookKey: widget.bookKey,
        points: draft.points,
      );
      _lastEraseAt = null;
      // 拖动过程中已经实时擦过（见 _onPanUpdate），这里再擦一次只是收尾对齐
      // 最后一个点；幂等，不会多删东西。
      // **按块擦 = 布尔差**（用户裁定）：橡皮是半径 = 笔刷尺寸的圆，沿轨迹
      // 扫过，把扫到的那一段从笔迹里挖掉，其余保留 —— 不是整条消失，也不是
      // 拖矩形框选。其余两档仍按「命中就整条删」的语义走 eraserTargets。
      if (c.eraserMode == EraserMode.block) {
        // **抬笔也用遮罩，不用切点**（用户实测：「擦完笔迹还是变形了」）。
        // 早先这里走 erasePartialAlong —— 它重建几何（切点），于是拖动时看着
        // 正常（遮罩），一抬笔整条笔迹被重算成折线，形状就变了。
        // 收尾只需要把最后一个点补压一次；遮罩是幂等的，不会多擦。
        final ui.Offset? tailPt = draft.points.isNotEmpty
            ? draft.points.last
            : null;
        if (tailPt != null) {
          c.eraseMaskAlong(
            EraserSweep(
              pane: widget.pane,
              page: widget.pageIndex,
              bookKey: widget.bookKey,
              points: <ui.Offset>[tailPt],
            ),
            tolerance: _eraserRadius,
            blotAt: _eraserBlotAt,
          );
        }
      } else {
        c.eraseAlong(sweep, tolerance: _eraserRadius);
      }
      return;
    }
    if (draft.tool.isTwoPointShape) {
      final ui.Offset start = draft.points.first;
      final ui.Offset end = draft.points.length > 1 ? draft.points[1] : start;
      // 点一下不留一个零面积框：那既看不见，又白占一步撤销。
      if (start == end) return;
      c.commit(
        ShapeStroke(
          tool: draft.tool,
          pane: widget.pane,
          page: widget.pageIndex,
          bookKey: widget.bookKey,
          start: start,
          end: end,
        ),
      );
      return;
    }
    // **单点 = 一个墨点**（与主流软件一致：戳一下是一条真实笔迹）。
    //
    // 老行为是 length < 2 直接 return —— 「点一下」什么都不留（所谓防误触，
    // 实际把正常操作也防没了，用户实测「要么不记录、要么特别小」）。
    // 正解不是造第二点：[paintInkPolyline] 本就有单点分支
    // （drawPoints + 圆帽）—— 存 [p] 一个点，画出来就是直径=笔宽的圆。
    final List<ui.Offset> pts = draft.points;
    if (pts.isEmpty) return;
    // **提交前量一遍几何**（证据，不是推断）：屏幕上「断成几段」最直接的可能是
    // 点列里存在一次**大跳变**（某点来自别的位置/坐标系）。一跳即实锤。
    {
      double maxSeg = 0;
      int maxAt = -1;
      for (int i = 1; i < pts.length; i++) {
        final double seg = (pts[i] - pts[i - 1]).distance;
        if (seg > maxSeg) {
          maxSeg = seg;
          maxAt = i;
        }
      }
      // **只在异常时记**：maxSeg 超过 24 个纸张点＝点列里有一次明显跳变
      //（正常手写相邻点间距是 1~5）。这样 release 里它只在真出问题时留一行。
      if (maxSeg > 24) {
        Log.instance.info(
          'ink',
          'SETTLE-JUMP pts=${pts.length} maxSeg=${maxSeg.toStringAsFixed(1)} '
              'at=$maxAt',
        );
      }
    }
    // **平滑在提交这一刻烤进点列**（用户裁定：改滑杆不能影响已经画好的笔迹）。
    // 草稿在绘制时按当前强度平滑，提交时用同一个函数、同一个强度算一次存下来，
    // 之后绘制不再二次滤波 ⟹ 已落纸的形状固定，滑杆只对**新笔迹**生效。
    List<ui.Offset> bakedPts = pts;
    List<double>? bakedPressures = draft.pressures.length == draft.points.length
        ? List<double>.of(draft.pressures)
        : null;
    if (draft.tool == InkTool.pen &&
        pts.length >= 3 &&
        bakedPressures != null) {
      bakedPts = pagedSmoothByTime(
        pts,
        bakedPressures,
        strength: pagedSmoothStrength.value,
      );
    }
    // **「点」的归一在绘制层做（见 paintPagedSmoothStroke 的 kPagedDotTravel）。**
    // 这里**不再动数据**：草稿与提交都存真实点集，绘制时按固定位移阈值
    // 折叠成正圆 —— 数据保真、渲染一致，也不会因为「提交时折叠」而让
    // 草稿（多点胶囊）与提交（圆）又不一致（那正是上一版的错）。
    Log.instance.debug(
      'ink',
      'commit 点=${pts.length} 压力=${draft.pressures.length} '
          'page=${widget.pageIndex} bk=${widget.bookKey} '
          'tool=${draft.tool.name} kind=${_lastDownKind?.name ?? '-'} '
          'dev-eraser=${widget.controller.deviceEraser}',
    );
    // 探针：单点提交的压力值（定位「落笔缩小一圈」—— 与草稿显示对比）。
    if (pts.length == 1) {
      Log.instance.info(
        'ink',
        'DOT-COMMIT p=${draft.pressures.isNotEmpty ? draft.pressures.first.toStringAsFixed(2) : "none"} '
            'nominal=${(kInkFreehandWidth * kPagedPenBaseScale).toStringAsFixed(1)}',
      );
    }
    c.commit(
      FreehandStroke(
        tool: draft.tool,
        pane: widget.pane,
        page: widget.pageIndex,
        bookKey: widget.bookKey,
        points: bakedPts,
        // 长度必须与 points 等长，否则绘制那边会当成「没有压感」：
        // 那比错一行数据安全（宁可整条笔迹回到老宽度，也不要画出锯齿）。
        pressures: bakedPressures,
        // 落笔那一刻的粗细写进笔迹：以后调设置不会把旧笔迹一起改粗。
        width: widget.penWidth ?? PagedPenSettings.width.value,
      ),
    );
  }

  /// 鼠标悬停：只记位置。
  ///
  /// **笔模式也记**（用户要 Surface 那样的笔尖圆点）：系统光标被隐藏
  ///（舞台层设 none），指针的可视就是这里画的那个圆点，位置必须实时跟上。
  /// 橡皮同理 —— 换成橡皮那一刻就有现成的圆环位置，不必先动一下鼠标。
  void _onHover(PointerHoverEvent e) {
    final InkTool t = widget.controller.effectiveTool;
    if (t != InkTool.eraser && t != InkTool.pen) return;
    _cursor = _clampToPaper(e.localPosition / _k);
    _bump();
  }

  /// 指针整片离开纸：圆环跟着消失，免得停在边缘上像个残留。
  void _onExit(PointerExitEvent _) {
    if (_cursor == null) return;
    _cursor = null;
    // 局部位置也一起清：否则舞台层的全局坐标一旦变旧，会回退到这个残值。
    _lastPointerPaper = null;
    _bump();
  }

  @override
  Widget build(BuildContext context) {
    // 全局设置（半径 / 形状 / 比例）变化也要重画：外层那个 ListenableBuilder
    // 只认 controller。三者合成一个通知源，改形状时才不会漏掉重画。
    return ListenableBuilder(
      listenable: PagedEraserSettings.changes,
      builder: (BuildContext context, Widget? _) {
        return LayoutBuilder(
          builder: (BuildContext context, BoxConstraints cons) => _build(
            cons.hasBoundedWidth
                ? cons.maxWidth / _k
                : widget.paperSize?.width ?? _paper.width,
            cons.hasBoundedHeight
                ? cons.maxHeight / _k
                : widget.paperSize?.height ?? _paper.height,
          ),
        );
      },
    );
  }

  Widget _build(double paperWidth, double paperHeight) {
    // **切换到笔/橡皮时预热光标**：系统光标在切换瞬间就被隐藏，而自绘圈要等
    // 下一次 hover 才定位 —— 笔停着不动就会出现「光标消失」（用户实测首次
    // 必定发生）。用最后已知指针位置把圈先摆出来。
    final InkTool et0 = widget.controller.effectiveTool;
    if (_cursor == null &&
        _lastPointerPaper != null &&
        (et0 == InkTool.pen || et0 == InkTool.eraser)) {
      _cursor = _lastPointerPaper;
    }
    // 纸张尺寸（point）：显式参数优先，否则用本次布局实测 ÷ 倍率。
    final double w = (widget.paperSize?.width ?? paperWidth);
    final double h = (widget.paperSize?.height ?? paperHeight);
    if (w.isFinite && h.isFinite && w > 0 && h > 0) {
      // 只记不改状态：这是给手势回调读的，记下来不会让本帧重排。
      _paper = ui.Size(w, h);
    } else {
      // 量不到纸（0 / 无界 / 第一帧还没布局）：**忘掉旧值**，别拿上一帧的尺寸
      // 去夹这一帧的点。夹错的后果比不夹严重得多 —— 一整张纸的点会被压成一个小
      // 方块，看起来像「画了但什么都没有」。忘掉它，[_clampToPaper] 就会原样放行。
      _paper = ui.Size.zero;
    }
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (BuildContext context, Widget? child) {
        final InkController c = widget.controller;
        final bool eraser = c.effectiveTool == InkTool.eraser && !_passThrough;
        // **记录 hover 的 MouseRegion 必须在 IgnorePointer 外面**：
        // 鼠标/选择模式下 `_passThrough` 为 true，里层整棵被 IgnorePointer 掐掉，
        // hover 事件根本到不了 —— `_lastPointerPaper` 永远是 null，切到橡皮时
        // 没有位置可以热光标，于是「光标消失」（用户实测：笔模式好的、从鼠标
        // 切过去必现）。这层 opaque:false 只旁听，不参与命中、不挡滚轮。
        return MouseRegion(
          opaque: false,
          onHover: (PointerHoverEvent e) {
            _lastPointerPaper = _clampToPaper(e.localPosition / _k);
          },
          child: IgnorePointer(
            ignoring: _passThrough,
            child: RepaintBoundary(
              child: MouseRegion(
                // **opaque 只在拿橡皮时开，其余工具必须 false（滚轮根因之二）。**
                //
                // MouseRegion 默认 opaque: true —— 它在 RawGestureDetector
                // 之外、包着整个墨层。上一轮把 detector 改成 translucent 之后
                // 命中测试仍被这层截停（opaque 的 MouseRegion hitTest 返回 true，
                // viewer 顶层 Stack 就不再往下测 InteractiveViewer 分支），笔模式
                // 滚轮依旧失效（用户实测 translucent 版仍滚不动）。
                // opaque:false 时不参与命中测试 ⟹ 命中链穿透到 pdfrx 的 IV
                // ⟹ 滚轮回到原生路径。
                // 橡皮例外：刷圈光标需要 hover（hover 也走命中测试），拿橡皮时
                // 保持 opaque —— 那一档下滚轮暂不可用（用户主诉求是「拿着笔滚」；
                // 橡皮模式先切回指针再滚，权衡记录在此）。
                opaque: eraser,
                // 光标只在拿橡皮时用：产墨工具由指针自己表现（连续流那边也是这么
                // 留白的），这里是唯一会被用户当成「笔刷半径」的那个圈。
                // 橡皮 = 精确光标（它自带圆环，系统光标保留没坏处）；
                // 笔 = 隐藏 —— 指针的可视由笔尖圆点承担（Surface / Windows
                // Ink 那种半透明小圆）。
                // **橡皮也隐藏系统光标**（用户裁定：只留橙色半透明圈，不要
                // 十字）。圈由 [_paintEraserCursor] 自己画。
                // 与宿主层、painter 共用 pagedCursorKind：有自绘光标就隐藏系统光标。
                cursor: _cursorKind == PagedCursorKind.none
                    ? MouseCursor.defer
                    : SystemMouseCursors.none,
                onHover: eraser ? _onHover : null,
                onExit: _onExit,
                // 视觉不越界：与纸同一个圆角的裁剪。**数据**那一半由
                // [_clampToPaper] 保证 —— 只裁剪的话纸外的点仍然存着，缩放或
                // 换排版之后又会从别处冒出来。
                // 传了 clipRect（看图窗的图片框）就改成**直角**裁剪：图没有纸的
                // 6px 圆角，圆角会把图角上的墨啃掉一块。
                child: ClipRRect(
                  borderRadius: widget.clipRect == null
                      ? kPagedPaperClip
                      : BorderRadius.zero,
                  clipper: widget.clipRect == null
                      ? null
                      : _PagedInkRectClipper(widget.clipRect!, _k),
                  // 压力只能从原始指针事件读（DragUpdateDetails 里没有）。
                  // 这层 Listener **完全旁听**：不参与竞技场、不消费事件、不挡
                  // GestureDetector —— 它只把最新压力记进 [_lastPressure]。
                  child: Listener(
                    onPointerDown: (PointerDownEvent e) {
                      // 设备闸放在最前面：被排除的设备连橡皮批次都不该开。
                      if (!_wants(e.kind)) return;
                      _evHitDown();
                      // **橡皮的批次在按下这一刻就开**：早先懒到第一次移动才开，
                      // 只要有一刀赶在批次外（erasing=false）就会多出一步，
                      // 于是「撤销第一下没反应」（日志实证：同一次拖动两步）。
                      _eraserPointerDown = true;
                      if (widget.controller.effectiveTool == InkTool.eraser &&
                          !_eraserBatchOpen) {
                        widget.controller.beginEraseBatch();
                        _eraserBatchOpen = true;
                        _eraserTracePts.clear();
                        _lastEraseAt = null;
                      }
                      // 手指与笔分离：关的时候 touch 不进墨层（当鼠标用），
                      // 这里直接不记 —— 后面的点击兜底 / 草稿都不会为它建立。
                      if (e.kind == PointerDeviceKind.touch &&
                          !pagedTouchIsTouch) {
                        return;
                      }
                      // **合成 mouse down 必须在最前面就丢掉**（日志实证的卡死根因，
                      // 08:12:17.914 / 08:12:18.197 两次 mouse down 之后 pts 冻结在
                      // 1068 达 5 秒，直到抬笔）：
                      // Windows 给同一支笔并行发一路 mouse。只要它走到下面的
                      // `_lastDownPointer = e.pointer`，而 _onPanUpdate 的判据是
                      // `draft.pointer != _lastDownPointer`，本笔后续更新就全部被丢弃
                      // —— 光标不动、笔迹不再增长，下一笔才恢复。
                      // 之前这个判断放在赋值之后，等于没起作用。
                      if (e.kind == PointerDeviceKind.mouse &&
                          pagedPenContactActive) {
                        return;
                      }
                      _draftTouchedAt = DateTime.now();
                      if (e.kind == PointerDeviceKind.stylus ||
                          e.kind == PointerDeviceKind.invertedStylus) {
                        pagedPenContactActive = true;
                      }
                      _lastDownKind = e.kind;
                      _lastDownPointer = e.pointer;
                      _lastPressure = pagedPressureOf(e);
                      Log.instance.debug(
                        'ink',
                        'down kind=${e.kind.name} raw=${e.pressure} '
                            'min=${e.pressureMin} max=${e.pressureMax} '
                            'norm=$_lastPressure',
                      );
                      // **down 的第一件事：清掉一切旧草稿**（用户裁定「换个角度重写」）。
                      //
                      // 探针实证（commit tool=pen dev-eraser=true）：漏墨的草稿是
                      // **跨按压残留** —— 上一次按压的稿没被任何路径清掉，这次 up
                      // 兜底把它当新笔提交。任何新 down 都意味着「上一笔已结束」
                      //（无论它有没有正式收尾），残留草稿只可能是脏状态。
                      // 一次清空，永绝后患 —— 旧的那套「只在同设备重按时才丢」
                      // 精确得毫无意义：它放过的恰恰就是跨设备残留这条路。
                      // **但重复 down 绝不能清草稿**（笔迹消失的根因，日志实证
                      // commit 点=1）：Windows 笔在一次接触里会重复发 down（新
                      // pointer id、间隔 0.3~0.6s）。旧写法「down 就清草稿」于是
                      // 长笔画被反复清空重建，最后只提交了新生草稿的那 1 个点。
                      // 判据 = 活跃指针集合：已有指针按着 → 这是同一次接触的重复
                      // 上报，既不清也不新建；上一支确实已抬起 → 才清残留。
                      // 判据用「草稿是否还很新」而不是活跃指针集合 —— 集合一旦漏掉
                      // 一个 up（kind 变化 / cancel 丢失）就永远非空，之后每个 down
                      // 都被忽略：表现是「完全画不出笔迹」（用户实测）。
                      final bool dupDown =
                          _draft != null &&
                          _draft!.pointer != e.pointer &&
                          DateTime.now().difference(_draftTouchedAt) <
                              const Duration(milliseconds: 500);
                      if (dupDown) {
                        // **绝不能改 _lastDownPointer**：_onPanUpdate 的判据是
                        // `draft.pointer != _lastDownPointer → return`。早先这里把
                        // 它改成新 pointer id，于是从下一个 move 起全部被拒 ——
                        // 笔迹断在半路、光标停住、后续输入全无（用户实测）。
                        return;
                      }
                      if (_draft != null) {
                        Log.instance.debug(
                          'ink',
                          'down 清残留草稿 pts=${_draft!.points.length} '
                              'tool=${_draft!.tool.name}',
                        );
                        _draft = null;
                        _setDraftKind(null);
                        _bump();
                      }
                      // **橡皮短路**：橡皮态下 down 不建稿、只重置擦除节流点。
                      if (widget.controller.effectiveTool == InkTool.eraser) {
                        _lastEraseAt = null;
                        return;
                      }
                      if (pagedShouldDropDraftOnDown(_draftKind, e.kind)) {
                        _draft = null;
                        _setDraftKind(null);
                        _bump();
                      }
                      // **down 即建草稿（用户裁定：点必须显示，不依赖任何位移）。**
                      //
                      // 日志实证：纯点击（down→up 无 move）连零门槛识别器都不
                      // 会接管 —— declare 的询问由 move 触发，没有 move 就没有
                      // 询问 ⟹ 竞技场判 tap ⟹ 草稿从未建立 ⟹ 点消失。所以
                      // 草稿的**诞生**放在 down（旁听层无条件收到）；pan 接管
                      // 时沿用同一份（_onPanStart 只在草稿为空时新建，不覆盖）；
                      // 抬笔在 onPointerUp 统一提交（panEnd 也走 _settle 同一条
                      // 路，两边不冲突 —— 谁先到谁提交，后来者看到 _draft 已空）。
                      final PagedInkDraft? live = _draft;
                      final bool samePtr =
                          live != null && live.pointer == e.pointer;
                      final InkTool draftTool = widget.controller.effectiveTool;
                      if (live == null || !samePtr) {
                        _draft = PagedInkDraft(
                          tool: draftTool,
                          points: <ui.Offset>[
                            _clampToPaper(e.localPosition / _k),
                          ],
                          isEraser: draftTool == InkTool.eraser,
                          eraserMode: widget.controller.eraserMode,
                          pointer: e.pointer,
                        )..pressures.add(_lastPressure);
                        _setDraftKind(e.kind);
                        _bump();
                      }
                    },
                    onPointerHover: (PointerHoverEvent e) {
                      if (!_wants(e.kind)) return;
                      // 笔尖圆点的位置（笔模式下系统光标已隐藏，这个圆点就是
                      // 指针的全部可视）。MouseRegion.onHover 在笔模式不可靠：
                      // 那层 MouseRegion 是 opaque:false（为了不挡滚轮），
                      // 命中链里未必有它；这层 Listener 一定在（down/move 都到）。
                      // **橡皮也要跟踪 hover**（用户实测：刚切到橡皮时系统光标已隐藏，
                      // 但自绘圆圈要等落笔才出现 —— 因为这里把非笔工具全 return 了）。
                      // **位置无条件记录**（不管当前工具）：切换工具时要用它预热
                      // 光标。早先这条记录在工具判断之后，鼠标模式下永远是 null
                      // ⟹ 从鼠标切到橡皮时预热无效、光标消失（用户实测）。
                      final ui.Offset p = _clampToPaper(e.localPosition / _k);
                      _lastPointerPaper = p;
                      _lastPointerPaperAt = DateTime.now();
                      pagedHoverProbe++;
                      final InkTool et = widget.controller.effectiveTool;
                      if (et != InkTool.pen && et != InkTool.eraser) return;
                      _noteCursorMove('hover', p);
                      if (_cursor == p) return;
                      _cursor = p;
                      _bump();
                    },
                    onPointerMove: (PointerMoveEvent e) {
                      if (!_wants(e.kind)) return;
                      _evHitMove();
                      _lastPressure = pagedPressureOf(e);
                      // **幽灵抬笔自愈**（本笔卡死的最可能机制）：系统先发了 up，
                      // 草稿已被提交/清空，但笔其实还按着 —— 之后每个 move 都没有
                      // 草稿可写：光标不动、笔迹不长，直到下一笔重新 down 才恢复。
                      // 判据很硬：move 的 buttons != 0（还按着）却已经没有草稿。
                      _ghostUpRecover(e);
                      // **墨迹点也在这里追加**（主驱动）：raw=248/秒 一直在到、
                      // 四个拒绝计数全 0，点数却冻结 —— 说明手势识别器中途不再派发
                      // 更新，而旁听层一定有事件。追加挪到这里，竞技场不再参与。
                      if (e.buttons != 0 &&
                          (e.kind == PointerDeviceKind.stylus ||
                              e.kind == PointerDeviceKind.invertedStylus)) {
                        _feedPoint(
                          _clampToPaper(e.localPosition / _k),
                          e.pointer,
                        );
                      }
                      // **橡皮在这里擦，不走手势识别器**（用户实测「任何橡皮都
                      // 擦不了」的结构根因）。擦除是纯几何操作，不需要竞技场裁决；
                      // 而 pan 识别器在橡皮态下常常拿不到 pointer（重建/被抢），
                      // 一旦它没 declare，整条擦除链就是死的。旁听层与竞技场无关。
                      if (widget.controller.effectiveTool == InkTool.eraser) {
                        final ui.Offset paper = _clampToPaper(
                          e.localPosition / _k,
                        );
                        // **光标每次移动都要重画**：擦不到墨时 _liveErase 不会
                        // 触发 controller 通知，光标会定在起点、抬笔才跳过去。
                        _cursor = paper;
                        _bump();
                        // 与手势层共用同一条插值路径（拖动中真正可靠的来源）。
                        _feedEraser(paper);
                      }
                      // **笔实际走过的路**（用户建议的对照实验）：只要笔按着，
                      // 每个 move 都记一笔原始位置（不做任何夹取），每秒与
                      // 「真正落到纸上的点数」并排打一行 —— 就能看出是输入停了，
                      // 还是输入还在、被某个分支挡掉了。
                      if (e.buttons != 0 &&
                          (e.kind == PointerDeviceKind.stylus ||
                              e.kind == PointerDeviceKind.invertedStylus)) {
                        _rawMove++;
                        _lastRawPaper = e.localPosition / _k;
                      }
                      // **单点草稿：压力跟着实际按压更新（用户裁定「渲染什么样
                      // 落纸就什么样」）。**
                      //
                      // 落笔那一瞬驱动只报 ~0.2，按住之后压力才升到 0.5~0.9。
                      // 草稿只有一个点时，把它的压力**往上**更新（只升不降）：
                      // 圆随用力变大，抬笔提交沿用同一个值 ⟹ 按住看到多大、
                      // 落纸就多大，不再「落笔缩小一圈」。
                      // （多点草稿不在这里动：压力由 pan 更新逐个追加。）
                      final PagedInkDraft? live = _draft;
                      if (live != null &&
                          live.pointer == e.pointer &&
                          live.points.length == 1 &&
                          live.pressures.length == 1 &&
                          _lastPressure.isFinite &&
                          _lastPressure > live.pressures.first) {
                        live.pressures[0] = _lastPressure;
                        _bump();
                      }
                      // 只记「压力确实变化」的那些，避免一行一条把日志刷满。
                      if ((_lastLoggedPressure - _lastPressure).abs() > 0.05) {
                        _lastLoggedPressure = _lastPressure;
                        // 热点路径（每帧都走）——日志限流：NC_LOG=1 时每条都是一次
                        // fsync，会把画笔直接拖住。
                        Log.instance.debug(
                          'ink',
                          'move raw=${e.pressure} norm=$_lastPressure',
                        );
                      }
                    },
                    onPointerUp: (PointerUpEvent e) {
                      if (!_wants(e.kind)) return;
                      // 橡皮没有草稿，提交只能在抬笔这里做：整段拖动合成一步。
                      _eraserPointerDown = false;
                      if (_eraserBatchOpen) {
                        // **先判定、再提交**：判死（看不见）的笔迹不进这一步的替换品，
                        // 于是「擦除 + 删除」合成**一步**。多出一步的话，那一步在屏幕上
                        // 没有任何变化 —— 用户看到的就是「撤销要按两下」。
                        //
                        // 批次要留到判定跑完才关：判空是引擎异步（Picture.toImage），
                        // 等待期间只要还有一刀落进来，替换品就换成新对象，拿等待前
                        // 抓到的旧对象去 drop 等于没删（实测：整条扫过之后纸上仍留着
                        // 一条看不见却删不掉的笔迹）。所以候选在 Future 里现读，
                        // 读完立刻关批、提交。
                        Future<void>(() async {
                          // **按身份收集**：drop 说的是「刚才这一批里的这几个对象」，
                          // 不是「内容相等的那几条」。FreehandStroke 的 == 是内容比较，
                          // 擦痕一路追加后候选与历史里的实例不再相等 ⟹ 用值集合会把
                          // 「已经擦空的笔迹」判成没命中。
                          final Set<Stroke> gone = Set<Stroke>.identity();
                          final List<FreehandStroke> cands = widget
                              .controller
                              .eraseBatchStrokes
                              .where(
                                (FreehandStroke s) =>
                                    s.pane == widget.pane &&
                                    s.page == widget.pageIndex &&
                                    eraseCirclesOf(s).isNotEmpty,
                              )
                              .toList(growable: false);
                          for (final FreehandStroke s in cands) {
                            if (await _strokeInvisible(s)) gone.add(s);
                          }
                          _eraserBatchOpen = false;
                          widget.controller.endEraseBatch(drop: gone);
                          if (gone.isNotEmpty) {
                            Log.instance.info(
                              'ink',
                              'ERASE-DELETE n=' + gone.length.toString(),
                            );
                          }
                        });
                      }
                      _evHitUp();
                      Log.instance.info(
                        'ink',
                        'UP kind=${e.kind.name} buttons=${e.buttons} '
                            'pts=${_draft?.points.length ?? -1} '
                            'ptr=${e.pointer} draftPtr=${_draft?.pointer}',
                      );
                      _evHitUp();
                      Log.instance.debug(
                        'ink',
                        'pointerUp kind=${e.kind.name}',
                      );
                      if (e.kind == PointerDeviceKind.stylus ||
                          e.kind == PointerDeviceKind.invertedStylus) {
                        pagedPenContactActive = false;
                      }
                      // **点击成点的兜底入口（用户裁定：单点必须显示）。**
                      //
                      // 为什么需要这里：pan 手势要超过 slop（4px）才 resolve，
                      // 纯点击零位移 ⟹ 竞技场判给 tap ⟹ 墨层 pan 收 onCancel，
                      // _settle 永远不会被调 —— 「点一下」什么都不留（鼠标与
                      // 数位笔同样中招；日志实证：6 次 down 无一次 panStart）。
                      // Listener（旁听层）不管竞技场输赢都收 up，在这里补交。
                      // **抬笔就是收尾的唯一依据**（不再要求「只有一个点」）。
                      //
                      // 用户实测「画一笔、再画一笔，上一笔消失」：panEnd 有时候
                      // 根本不来（竞技场把这一笔判给别的识别器 / 合成指针时序），
                      // 而这里只收单点 ⟹ 多点草稿永远没被提交，只以草稿形式活到
                      // 下一笔把它顶掉。落盘与显示都只认 strokes，于是「上一笔消失」。
                      // 抬笔是可靠的（旁听层不受竞技场输赢影响），就以它为准。
                      // panEnd 与这里谁先到都能收：后到者看到 _draft 已空，什么都不做。
                      final PagedInkDraft? d = _draft;
                      if (d != null && d.pointer == e.pointer) {
                        _draft = null;
                        _bump();
                        // 橡皮草稿也走 _settle（isEraser 分支知道怎么擦）。
                        // 早前「橡皮 up 提交出墨点」的真凶是 300ms 去抖把
                        // deviceEraser 翻回了 false ⟹ 草稿 tool=pen；arm 逻辑
                        // 修好后草稿天然是 eraser，这里统一收尾即可。
                        _settle(d);
                      }
                      _lastPressure = 1.0;
                    },
                    onPointerCancel: (PointerCancelEvent e) {
                      if (!_wants(e.kind)) return;
                      Log.instance.debug(
                        'ink',
                        'pointerCancel kind=${e.kind.name}',
                      );
                      if (e.kind == PointerDeviceKind.stylus ||
                          e.kind == PointerDeviceKind.invertedStylus) {
                        pagedPenContactActive = false;
                      }
                      _lastPressure = 1.0;
                    },
                    child: RawGestureDetector(
                      // **必须 translucent，不能用 opaque（PDF 滚轮的根因）。**
                      //
                      // pdfrx 的页覆盖层挂在 viewer 顶层 Stack 里，与
                      // InteractiveViewer（IV）是**兄弟**而不是它的子树 —— IV 的
                      // 滚轮 Listener（onPointerSignal → 原生平移）长在它自己那一
                      // 分支上。Stack 的命中测试从最上层孩子开始、**命中一个就停**：
                      // 墨层若是 opaque，命中即返回 true，IV 分支永远不会被测到
                      // ⟹ IV 的滚轮 Listener 不在命中链上 ⟹ 笔模式下滚轮彻底失效
                      //（日志实证：pen=true 时 controller 矩阵零变化；pen=false 时
                      // 能滚，正是因为标记层是 translucent、命中测试落到了 IV 分支）。
                      // translucent 的两个性质正好都要：自己仍进命中链（照样收落笔），
                      // 但 hitTest 返回 false 让 Stack 继续往下测到 IV 分支 ——
                      // 滚轮回到 pdfrx 原生路径，不需要任何接管代码。
                      // （pdfrx 自家的覆盖层控件 PdfOverlayInteractionRegion 干脆整层
                      //  IgnorePointer，其文档原话「workaround certain widgets eating
                      //  wheel events」—— 同一个坑的官方回避法。）
                      // EPUB 侧无风险：纸面没有 tap 处理器，穿透无副作用。
                      behavior: HitTestBehavior.translucent,
                      gestures: <Type, GestureRecognizerFactory>{
                        _PagedInkPanRecognizer:
                            GestureRecognizerFactoryWithHandlers<
                              _PagedInkPanRecognizer
                            >(
                              () => _PagedInkPanRecognizer(
                                // 橡皮也零门槛：擦除本来就要「落笔即生效」。
                                minDistance: 0.0,
                              ),
                              (_PagedInkPanRecognizer r) {
                                // down 而不是 start：落笔点就是起点（纸坐标才准）。
                                r.dragStartBehavior = DragStartBehavior.down;
                                r.onStart = _onPanStart;
                                r.onUpdate = _onPanUpdate;
                                r.onEnd = (DragEndDetails _) {
                                  _onPanEnd();
                                };
                                r.onCancel = _onPanCancel;
                                // 手指与笔功能分离（见 pagedTouchIsTouch 的注释）：
                                // 关 = 触摸不进墨层（手指当鼠标，不会留笔迹）。
                                // supportedDevices 须在每次构造时重取 —— 开关切了
                                // 要重建识别器才生效，构造闭包每帧重跑正好保证这点。
                                // ignore: invalid_use_of_protected_member
                                r.supportedDevices =
                                    widget.pointerDevices ?? pagedInkDevices();
                              },
                            ),
                      },
                      // **CustomPaint 单独进一个 ListenableBuilder**：手势链
                      // （Listener→RawGestureDetector）在外层，controller 每次
                      // notify（工具切换、擦除的 revision+1）只重画这一块，
                      // **不再重建识别器** —— 识别器一换，竞技场挂在旧实例上的
                      // down 就随 dispose 消失，于是没有 panStart、任何手势都
                      // 不发生（用户实测「切完橡皮擦不了、手动橡皮也擦不了」）。
                      child: ListenableBuilder(
                        listenable: widget.controller,
                        builder: (BuildContext ctx2, Widget? _) {
                          final InkController c2 = widget.controller;
                          return CustomPaint(
                            painter: PagedInkPainter(
                              strokes: c2.strokes,
                              page: widget.pageIndex,
                              pane: widget.pane,
                              bookKey: widget.bookKey,
                              images: widget.images,
                              imageBytesOf: widget.imageBytesOf,
                              liveImageRects: widget.liveImageRects,
                              liveTick: widget.liveTick,
                              liveRectStroke: widget.liveRectStroke,
                              liveRectBox: widget.liveRectBox,
                              skipStroke: widget.skipStroke,
                              invertBW: widget.invertBW,
                              imageDimMatrix: widget.imageDimMatrix,
                              gifNow: _gifNow,
                              gifTick: _gifTick,
                              scale: _k,
                              inkColor: widget.inkColor,
                              highlightColor: c2.highlightColor,
                              accent: widget.accent,
                              draft: _draft,
                              draftTick: _draftTick,
                              revision: c2.revision,
                              eraserRadius: _eraserRadius,
                              penWidth: widget.penWidth,
                              // 橡皮画圆环、笔画笔尖圆点 —— 位置同一个（_cursor），
                              // 由 painter 按工具决定画成什么。
                              cursor:
                                  (eraser ||
                                      widget.controller.effectiveTool ==
                                          InkTool.pen)
                                  ? _cursor
                                  : null,
                              cursorSource: _liveCursor,
                              // 光标种类只由这一个函数决定（宿主层用的是同一个）。
                              cursorKind: _cursorKind,
                              // 实时草稿：paint() 每次都从这里取当前值。
                              draftSource: () => _draft,
                              // 拖动中的橡皮轨迹：同样每帧取一次 ⟹ 擦除实时可见。
                              eraserTraceDraftSource: () => _eraserLiveTrace,
                              // **两个重绘源**：笔迹/草稿（_repaint）与光标位置（pagedCursorTick）。
                              // 只挂 _repaint 时，舞台层更新坐标不会重画 ⟹ 圈停在原地。
                              // 设置变化也接在这里：光标形状/比例是 paint 时读的全局值，
                              // 不挂上来就只有等下一次指针移动才看得见新形状。
                              repaint: Listenable.merge(<Listenable>[
                                _repaint,
                                pagedCursorTick,
                                PagedEraserSettings.changes,
                                pagedImageTick,
                                if (widget.liveImageRepaint != null)
                                  widget.liveImageRepaint!,
                              ]),
                            ),
                            child: const SizedBox.expand(),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── 插入图片的位图缓存（B4c）──────────────────────────────────────────────
//
// 进程级一张表，键 [imageCacheKey]（`书键|相对路径`）：同一张图复制到几页也只
// 解码一次。与笔迹 Picture 缓存同一待遇 —— 文件级全局、插入顺序 LRU 淘汰并
// dispose，**不整表清空**（清空 = 下一帧全部重解码，一次卡顿）。
final Map<String, ui.Image> _pagedImageBitmaps = <String, ui.Image>{};

/// 正在解码的键（防同一张图一帧内被 N 个层实例各解一遍）。
final Set<String> _pagedImageInFlight = <String>{};

/// 解码失败 / 字节取不到的键：占位框画着，但不再每帧重读文件（那才是风暴）。
final Set<String> _pagedImageFailed = <String>{};

/// 位图缓存容量（ui.Image 一张几 MB，32 张已经上百 MB，够翻几页用）。
const int _kPagedImageCap = 32;

/// 解码完成 / 失败时 +1：接进 painter 的 repaint merge，占位框才会换成真图。
final ValueNotifier<int> pagedImageTick = ValueNotifier<int>(0);

void _kickPagedImageDecode(
  String key,
  String relPath,
  Uint8List? Function(String)? bytesOf,
) {
  if (bytesOf == null) return; // 宿主没给读字节的口子：占位框，不空转
  if (_pagedImageBitmaps.containsKey(key) ||
      _pagedImageInFlight.contains(key) ||
      _pagedImageFailed.contains(key)) {
    return;
  }
  _pagedImageInFlight.add(key);
  unawaited(_decodePagedImage(key, relPath, bytesOf));
}

Future<void> _decodePagedImage(
  String key,
  String relPath,
  Uint8List? Function(String) bytesOf,
) async {
  ui.Image? img;
  try {
    // 读盘也丢进事件循环里做：kick 发生在 paint 回调里，同步 readAsBytes
    // 会在这一帧里卡 UI（大图几 MB 起）。
    final Uint8List? bytes = await Future<Uint8List?>(() => bytesOf(relPath));
    if (bytes != null && bytes.isNotEmpty) {
      final ui.Codec codec = await ui.instantiateImageCodec(bytes);
      try {
        img = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    }
  } catch (_) {
    img = null;
  }
  _pagedImageInFlight.remove(key);
  if (img == null) {
    _pagedImageFailed.add(key);
  } else {
    while (_pagedImageBitmaps.length >= _kPagedImageCap) {
      _pagedImageBitmaps.remove(_pagedImageBitmaps.keys.first)?.dispose();
    }
    _pagedImageBitmaps[key] = img;
  }
  pagedImageTick.value++;
}

/// 清空调插图位图缓存（测试收尾 dispose 用；生产路径没有读者）。
@visibleForTesting
void pagedInsertedImageCacheClear() {
  for (final ui.Image img in _pagedImageBitmaps.values) {
    img.dispose();
  }
  _pagedImageBitmaps.clear();
  _pagedImageInFlight.clear();
  _pagedImageFailed.clear();
}

/// 把本页的墨画出来。原点 = 纸左上角，单位 = 纸的显示像素。
class PagedInkPainter extends CustomPainter {
  PagedInkPainter({
    required this.strokes,
    required this.page,
    required this.pane,
    this.bookKey = '',
    required this.scale,
    required this.inkColor,
    required this.highlightColor,
    required this.accent,
    required this.draft,
    required this.draftTick,
    required this.revision,
    this.eraserRadius = kPagedEraserRadius,
    this.cursor,
    this.cursorSource,
    this.useCache = true,
    this.eraserTraceDraftSource,
    this.perfTap,
    this.cursorKind = PagedCursorKind.none,
    this.draftSource,
    this.penWidth,
    this.images = const <ImageElement>[],
    this.imageBytesOf,
    this.liveImageRects = const <String, Rect>{},
    this.liveTick = 0,
    this.liveRectStroke,
    this.liveRectBox,
    this.skipStroke,
    this.gifNow = const <String, ui.Image>{},
    this.gifTick = 0,
    this.invertBW = false,
    this.imageDimMatrix,
    super.repaint,
  });

  final List<Stroke> strokes;

  /// 只画这一页的墨（[Stroke.page] 与它不等的跳过）。
  final int page;

  /// 只画这一格的墨（[Stroke.pane] 与它不等的跳过，1 基）。
  ///
  /// 单靠书键 + 页号分不开「同一本书左右两格看同一页」：那种情况下两格的墨
  /// 是同一个 (bookKey, page)，只有窗格号不同。
  final int pane;

  /// 只画这本书的墨（[Stroke.bookKey] 与它不等的跳过）。两本书页码会重合。
  final String bookKey;

  /// 纸张坐标 × 它 = 本层局部像素。
  final double scale;

  final ui.Color inkColor;
  final ui.Color highlightColor;

  /// 深色主题的黑白互换：中性色（黑/白/灰，含不纯的石灰黑）明度取反，
  /// 有饱和度的颜色不动。见 [invertBlackWhiteColor]。
  final bool invertBW;

  /// 插入图片的压暗矩阵；null = 原色。见 [PagedInkLayer.imageDimMatrix]。
  final List<double>? imageDimMatrix;

  /// 矩阵按值比较：调用方每帧都可能新建一个等值列表（只比 identity 会每帧判
  /// 「变了」而重画）。
  static bool _sameMatrix(List<double>? a, List<double>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (int i = 0; i < a.length; i += 1) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// 解析一条笔迹的显示色（兜底色 + 反色）。
  ui.Color _inkOfP(Stroke s) => _inkOf(s, inkColor, invertBW);
  final ui.Color accent;

  /// 构造时那份草稿（**可能过期**：repaint 优化之后 widget 不一定重建）。
  ///
  /// 真正的实时草稿走 [draftSource]；这个字段只在没有来源时兜底。
  final PagedInkDraft? draft;
  final int draftTick;

  /// 实时草稿来源。paint() 每次都问它要**当前**草稿。
  ///
  /// 为什么必须有它：repaint 优化之后 widget 不重建（那正是提速的关键），
  /// 于是构造参数里的 [draft] 永远停在旧值 —— 手写时 canvas 明明重画了，
  /// 读到的却是 `null`，屏幕上空白一片，直到抬笔把草稿变成 strokes 才显示。
  /// 用户报的「只有笔离开数位板时才显示」就是这个。
  final PagedInkDraft? Function()? draftSource;
  final int revision;

  /// 橡皮笔刷半径（纸张点）。擦除范围与光标圆环用的是同一个数 ——
  /// 两个数一分开，画出来的圈就不再是「会擦掉的范围」，那是骗人的。
  final double eraserRadius;

  /// 本层自己的笔宽（纸张点）。null = 读 [PagedPenSettings.width]。
  ///
  /// 与 [PagedInkLayer.penWidth] 同一个数：落笔写进 [Stroke.width] 的、
  /// 绘制读的、光标直径读的，三处必须同源，否则「看着多粗画出来多细」。
  final double? penWidth;

  /// 笔的 nominal 宽度（纸张点 × 基础视觉倍率）。绘制与光标共用一个数。
  double get _penNominal =>
      (penWidth ?? PagedPenSettings.width.value) * kPagedPenBaseScale;

  /// 圆环 / 笔尖圆点的圆心（纸张坐标）。构造时那份（不实时，见 [cursorSource]）。
  final ui.Offset? cursor;

  /// 光标的**实时**来源：paint 每次都问它要当前位置。
  ///
  /// 为什么不能只靠构造参数：光标每一帧都在动，用 setState 传下去等于每个
  /// 指针事件重建整棵墨层子树（120~240Hz），用户实测「切橡皮后卡」。走这个
  /// 回调 + [repaint] 通知，只重画画布、不重建 widget。
  final ui.Offset? Function()? cursorSource;

  /// 是否使用「笔迹 → Picture」缓存。
  ///
  /// 生产路径恒为 true（长笔迹不卡的关键）。几何测试把它关掉：那些用例用
  /// 探针画布断言「画布上出现了哪些绘制调用」，出缓存时第一次录的是
  /// PictureRecorder，探针看不到内层 —— 关掉缓存，它们测的仍然是几何本身。
  /// 缓存正确性由 paged_ink_picture_cache_test 用真实光栅化钉住。
  final bool useCache;

  /// 拖动中的橡皮轨迹：每次 paint 取一次，参与裁剪（擦除实时可见）。
  final EraserTraceStroke? Function()? eraserTraceDraftSource;

  /// 这本书的插入图片全表（与 [PagedInkLayer.images] 同一份引用，不拷贝）。
  final List<ImageElement> images;

  /// relPath → 字节（缺图/解码都靠它；判据见 [PagedInkLayer.imageBytesOf]）。
  final Uint8List? Function(String relPath)? imageBytesOf;

  /// 拖拽/缩放**进行中**的实时几何：relPath → 纸坐标矩形。
  ///
  /// 没有它，拖动时只有蓝框在动、图本身要等松手才更新（用户 2026-11-06 报
  /// 『拖拽圆点或者蓝框或者那个移动把手都不是实时的』）。有它之后目标矩形
  /// 每帧都变，图跟着手走；松手提交后由宿主清空，回到存档几何。
  final Map<String, Rect> liveImageRects;

  /// 拖动中几何的版本号（同 Map 就地改，只能靠计数判断要不要重画）。
  final int liveTick;

  /// 拖拽中的留痕框：要**替画**的那条笔画（identity 判等）+ 纸坐标矩形。
  ///
  /// 框是墨层画的（截图层只画蓝框）。不替画的话：拖的时候蓝框跟着手、
  /// 纸上那条框钉在原地，松手才跳过去 —— 用户 2026-11-06 报的「框不实时」。
  final Object? liveRectStroke;
  final Rect? liveRectBox;

  /// 不画的笔画（见 [PagedInkLayer.skipStroke]）。
  final bool Function(Stroke stroke)? skipStroke;

  /// 正在播放的 GIF：relPath → 当前该显示的帧。空表 = 没有动图（静态路）。
  final Map<String, ui.Image> gifNow;

  /// 动画帧序号（每换一帧 +1）：`shouldRepaint` 靠它知道要重画。
  final int gifTick;

  /// 帧耗时回传（度量探针用；null = 不测）。
  final void Function(int us)? perfTap;

  /// 笔模式：把 [cursor] 画成**半透明笔尖圆点**（Surface / Windows Ink 的
  /// 笔尖指示）而不是橡皮圆环。系统光标在笔模式下已被隐藏（舞台层设
  /// [SystemMouseCursors.none]）——系统光标里没有「半透明圆点」这一档，
  /// 只能自绘。
  final PagedCursorKind cursorKind;

  /// 兼容旧调用点/测试：圆点 = 笔。
  bool get penCursorDot => cursorKind == PagedCursorKind.dot;

  // 草稿变化的通知走 CustomPainter 的 repaint 通道（构造里传给 super）：
  // 它只让这一层重新 paint()，不重建 widget 树。

  @override
  /// 探针：每 30 帧打一行缓存情况。rec 每帧都 > 0 = 缓存在反复重录（闪的机制）。
  void _paintProbeLog() {
    _paintFrameCount++;
    if (_paintFrameCount % 30 != 0) return;
    final int ms = DateTime.now().difference(_paintProbeStart).inMilliseconds;
    Log.instance.info(
      'ink',
      'PAINT-CACHE frames=$_paintFrameCount ms=$ms rec=$_paintRecCount '
              'hit=$_paintHitCount cache=' +
          _pagedStrokePictures.length.toString() +
          ' cap=' +
          _kStrokePictureCap.toString(),
    );
  }

  void paint(Canvas canvas, ui.Size size) {
    _paintStrokeCount = 0; // 本帧已打印的 miss 对数（每帧重置）
    if (perfTap == null) {
      _paintInner(canvas, size);
      _paintProbeLog();
      return;
    }
    final Stopwatch sw = Stopwatch()..start();
    try {
      _paintInner(canvas, size);
    } finally {
      perfTap!(sw.elapsedMicroseconds);
    }
  }

  void _paintInner(Canvas canvas, ui.Size size) {
    pagedLastPaintSize = size;
    final double k = (scale.isFinite && scale > 0) ? scale : 1.0;

    // 本页、本册的墨。**书是过滤的第一身份**：两本书页码会重合，只按页判会把
    // A 书的墨画到 B 书同一页上（用户实测：笔迹不跟着书走）。
    final List<Stroke> visible = <Stroke>[];
    for (final Stroke s in strokes) {
      if (s.page != page) continue;
      if (s.pane != pane) continue;
      if (s.bookKey.isNotEmpty && bookKey.isNotEmpty && s.bookKey != bookKey) {
        continue;
      }
      if (skipStroke != null && skipStroke!(s)) continue;
      visible.add(s);
    }

    // **同一条笔迹一帧只画一次**：visible 里若出现重复，第二次绘制会把墨重新画
    // 在已经挖过的洞上 —— 帧间顺序略有差别就是成片闪。
    //
    // 这里**没有整页 saveLayer、没有 dstOut/clear**：擦除是每条笔迹自己的事
    // （见 [_drawErasedStroke]），页面这一层永远是「一条一条画上去」。
    final Set<Stroke> drawnOnce = <Stroke>{};
    final List<Stroke> order = visible;
    final EraserTraceStroke? liveTrace = eraserTraceDraftSource?.call();
    // **橡皮 = 一条普通笔迹**：绘制时它把"画上颜色"换成"清除"，顺序决定它影响谁。
    // 因此整页开一层（只在本页真的有橡皮轨迹时开），画完再合层。
    // **矩形留痕框恒在笔迹之上**（用户裁定 2026-11-04）：两趟画 ——
    // 先画普通墨，再画 rect 工具痕迹。截图框是"摘录的记号"，被手写盖住
    // 就找不到边了；它自己不透明、也不参与擦除语义，最后画没有副作用。
    // **层序（用户裁定 2026-11-07）：笔迹 > 插图 > 框/高亮笔画**。
    // 「垫底趟」= 矩形留痕框 + 荧光笔画：框是摘录记号、高亮是底纹，都该在
    // 图之下；手写墨是内容，压在图之上（图不该挡住字）。
    bool _isRectTrace(Stroke s) =>
        (s is ShapeStroke && s.tool == InkTool.rect) ||
        (s is FreehandStroke && s.tool == InkTool.highlighter);
    // 趟 1 垫底（框/高亮）→ 插图 → 趟 2 手写：图压在摘录记号之上、字之下。
    for (final Stroke s in order) {
      if (!drawnOnce.add(s)) continue;
      if (!_isRectTrace(s)) continue;
      // 拖拽中的那条框：按宿主递来的矩形替画（不重录笔画、不压撤销步）。
      final Rect? liveBox = identical(s, liveRectStroke) ? liveRectBox : null;
      if (liveBox != null && s is ShapeStroke) {
        _paintRectLive(canvas, s, k, liveBox);
        continue;
      }
      _paintStroke(canvas, s, k);
    }

    // **插入图片：框/高亮之后、手写笔迹之前**（B4c/层序裁定）。过滤判据 = (书, 页)：
    // bookKey 缺判据会双书串图，page 缺判据会跨页浮现；pane **不入判据**（见下）。
    // 已解码的走缓存直接画；没解码的画缺图占位框并 kick 一次异步解码
    // （完成时 pagedImageTick 触发重画）。占位与真图都**不许抛**。
    if (images.isNotEmpty) {
      final ui.Size paper = ui.Size(size.width / k, size.height / k);
      canvas.save();
      canvas.scale(k);
      for (final ImageElement el in images) {
        // 身份只有 (书, 页)：pane 是**显示期的槽位**，当年存的是槽位序号
        // （双书换格、拆分视图都会变），拿它过滤 ⟹「同一本书挪到右格，
        // 图就凭空消失」（用户 2026-11-06 报，调查员 0b7c6c28 实证：存档
        // pn=1、层算出 pane=2）。槽位仍在 el.pane 里存档，只是不再参与判据。
        if (el.page != page) continue;
        if (el.bookKey.isNotEmpty &&
            bookKey.isNotEmpty &&
            el.bookKey != bookKey) {
          continue;
        }
        final Rect? live = liveImageRects[el.relPath];
        final ImagePaintPlan? plan = live == null
            ? planForImage(el, pageSize: paper)
            : planForImageAt(el, live, pageSize: paper);
        if (plan == null) continue;
        final String key = imageCacheKey(el);
        // 动图优先：这一帧由图层按节拍算好递进来（静态路不受影响）。
        final ui.Image? anim = gifNow[el.relPath];
        final ui.Image? bmp = anim ?? _pagedImageBitmaps[key];
        if (bmp == null) {
          _kickPagedImageDecode(key, el.relPath, imageBytesOf);
          paintMissingPlaceholder(canvas, plan.dst);
          continue;
        }
        // drawImageRect 对 src 越界是 assert（release 下是未定义行为）：px 与
        // 真图解出的宽高在 EXIF 旋转这类场合会对不上。这种位图**一次性退役**
        // （剔缓存 + 记进失败表）——留着每帧重解码才是真风暴。
        final ui.Rect src = plan.src;
        if (src.left < 0 ||
            src.top < 0 ||
            src.right > bmp.width + 0.5 ||
            src.bottom > bmp.height + 0.5) {
          // 动画帧是共享的（由图层持有并统一释放），这里只退役静态位图。
          if (anim == null) _pagedImageBitmaps.remove(key)?.dispose();
          _pagedImageFailed.add(key);
          paintMissingPlaceholder(canvas, plan.dst);
          continue;
        }
        paintImageElement(
          canvas,
          plan,
          bmp,
          filter: imageDimMatrix == null
              ? null
              : ui.ColorFilter.matrix(imageDimMatrix!),
        );
      }
      canvas.restore();
    }

    // 趟 2 手写墨：图之上（图不许挡字）。橡皮轨迹两趟都不在这画 ——
    // 它们走后面自己的合层路（原代码同样在这两个循环里 continue 掉它们）。
    for (final Stroke s in order) {
      if (!drawnOnce.contains(s)) continue;
      if (s is EraserTraceStroke) continue;
      if (s is FreehandStroke && s.isEraserTrace) continue;
      if (_isRectTrace(s)) continue;
      _paintStroke(canvas, s, k);
    }

    // **每次 paint 都问一次**：不能信构造时那份（见 [draftSource] 的注释）。
    final PagedInkDraft? d = draftSource?.call() ?? draft;
    if (d != null) {
      // 草稿画在层外：它是「正在写的墨」。橡皮没有草稿，而笔的草稿不该被
      // 上一刀的洞切掉 —— 那是「新写的一笔缺一块」。
      canvas.save();
      canvas.scale(k);
      _paintDraft(canvas, d);
      canvas.restore();
    }
    _paintEraserCursor(canvas, k);
  }

  /// 画一条笔迹：命中缓存就 drawPicture，否则按需录一张。
  ///
  /// 录进去的是**切完之后的样子**（几何 + 这条笔迹自己的擦除形状）——
  /// 见 [_drawStrokeGeometry]。
  /// 拖拽中的留痕框：同一套样式、只换几何（不重录笔画、不压撤销步）。
  void _paintRectLive(Canvas canvas, ShapeStroke s, double k, Rect box) {
    canvas.save();
    canvas.scale(k);
    paintInkStroke(
      canvas,
      ShapeStroke(
        tool: s.tool,
        pane: s.pane,
        start: box.topLeft,
        end: box.bottomRight,
        page: s.page,
        bookKey: s.bookKey,
        color: s.color,
        width: s.width,
      ),
      inkColor: inkColor,
      highlightColor: highlightColor,
      invertBlackWhite: invertBW,
    );
    canvas.restore();
  }

  void _paintStroke(Canvas canvas, Stroke s, double k) {
    _ledgerSeq++;
    if (_ledgerSeq <= 400) {
      Log.instance.info(
        'ink',
        'PAINT-LEDGER seq=' +
            _ledgerSeq.toString() +
            ' chain=paged ver=' +
            (s is FreehandStroke ? s.version.toString() : '-') +
            ' erased=' +
            (s is FreehandStroke ? s.erased.length.toString() : '-') +
            ' id=' +
            identityHashCode(s).toString(),
      );
    }
    canvas.save();
    // 纸张坐标 → 本层像素：整体乘倍率，原点就是纸左上角。
    canvas.scale(k);
    if (useCache) {
      final _PagedStrokeSig sig = _PagedStrokeSig.of(
        s,
        inkColor.toARGB32(),
        highlightColor.toARGB32(),
        invert: invertBW ? 1 : 0,
      );
      final ui.Picture? hit = _pagedStrokePictures[sig];
      if (hit != null) {
        _paintHitCount++;
      } else {
        _paintRecCount++;
        // 未命中时把"这次没认出来的标签"和"上一张认出来的标签"各打一行，
        // 每帧只打前 2 对 —— 两行一比，变的那一个字段就是元凶。
        //
        // **必须开 NC_TRACE_INK=1 才打**：这是 paint 热路径上的同步文件写，
        // 弹窗里有笔迹时每帧两行，实测能把界面拖到没有响应。
        if (_traceInk && _paintStrokeCount < 2) {
          _paintStrokeCount++;
          Log.instance.info('ink', 'CACHE-MISS ' + sig.dump());
          if (_lastHitSig != null) {
            Log.instance.info('ink', 'CACHE-LAST ' + _lastHitSig!.dump());
          }
        }
      }
      if (hit != null) _lastHitSig = sig;
      if (hit != null) {
        canvas.drawPicture(hit);
        canvas.restore();
        return;
      }
      // 短笔迹不值得录：录制本身比画一次贵，而且下一帧还会再画一遍。
      if (s.points.length > 60 ||
          (s is FreehandStroke && eraseCirclesOf(s).isNotEmpty)) {
        final ui.PictureRecorder rec = ui.PictureRecorder();
        final Canvas recCanvas = Canvas(rec);
        // **录的是「切完之后」的样子**：几何 + 这一条笔迹自己的擦除形状。
        // 形状摘要进了签名（[_PagedStrokeSig.masks]），所以擦一次重录一次、
        // 之后每帧命中同一张图 —— 静止时两帧逐字节相同（不闪）。
        _drawStrokeGeometry(recCanvas, s);
        final ui.Picture pic = rec.endRecording();
        pagedStrokeRecordCount++;
        _storeStrokePicture(sig, pic);
        canvas.drawPicture(pic);
        canvas.restore();
        return;
      }
    }
    // 逐条画。useCache=false 时**直接画在传入的画布上**（几何测试的探针画布要
    // 看到 drawPath/drawCircle 这些调用；包一层 recorder 就只剩一个 drawPicture，
    // 什么都测不到了）。
    _drawStrokeGeometry(canvas, s);
    canvas.restore();
  }

  /// 一条笔迹的几何 —— 录制与直画共用同一个口径（唯一实现）。
  ///
  /// 分流只有一处判据：这条笔迹**有没有擦除形状**。没有 ⟹ 原样画（像素与加
  /// 擦除之前逐字节一致）；有 ⟹ 只切它自己（[_drawErasedStroke]）。
  void _drawStrokeGeometry(Canvas cv, Stroke s) {
    if (s is FreehandStroke && eraseCirclesOf(s).isNotEmpty) {
      _drawErasedStroke(cv, s);
      return;
    }
    _drawUncutStroke(cv, s);
  }

  /// 没被擦过的笔迹：原样交给绘制层。
  void _drawUncutStroke(Canvas cv, Stroke s) {
    if (s.tool == InkTool.pen && s.pressures != null) {
      paintPagedPressureStroke(cv, s, inkColor: inkColor, invertBW: invertBW);
    } else {
      paintInkStroke(
        cv,
        s,
        inkColor: inkColor,
        highlightColor: highlightColor,
        invertBlackWhite: invertBW,
      );
    }
  }

  /// **被擦过的笔迹：只切它自己**（clipper2 局部布尔差集）。
  ///
  /// 为什么必须是这样、而不是整页 clear / dstOut：
  ///   · 整页擦会把同一页上**别的**笔迹一起挖掉 —— 用户在洞心新写一笔，那一笔
  ///     也跟着消失（基线实测 CUT3 atHole=0 就是这个 bug）；
  ///   · 整页擦还要求 saveLayer + 混合模式，那一层每帧都要重新合成，洞边 alpha
  ///     在帧之间抖 = 用户看到的「擦过的地方在闪」。
  /// 这里动的只有这一条笔迹的画布：别的笔迹一个像素都不受影响，也没有任何
  /// 混合模式参与。
  ///
  /// 代价：一次布尔差集（实测 0.3~1.1ms / 条，见 pagedLastCutUs）。它只在
  /// **签名变化时**发生一次，结果进 [_pagedStrokePictures] 复用。
  /// 计时包装：把一条被擦笔迹的整段绘制时间打出来（每 20 次一行）。
  void _drawErasedStroke(Canvas cv, FreehandStroke s) {
    final Stopwatch psw = Stopwatch()..start();
    try {
      _drawErasedStrokeInner(cv, s);
    } finally {
      _paintEraseCount++;
      if (_paintEraseCount % 20 == 0) {
        Log.instance.info(
          'ink',
          'ERASE-PAINT n=' +
              _paintEraseCount.toString() +
              ' us=' +
              psw.elapsedMicroseconds.toString() +
              ' cuts=' +
              eraseCirclesOf(s).length.toString(),
        );
      }
    }
  }

  void _drawErasedStrokeInner(Canvas cv, FreehandStroke s) {
    // **遮罩橡皮（先把东西跑通）**：不跑布尔，画整条 + 用 mask 裁。
    // 同一次擦除给每条被碰到的笔迹挂同样的形状 ⟹ 重叠处同时出缺口；
    // 之后写的新墨在列表后面，天然不受影响。
    if (kMaskOnlyErase) {
      double reach = 0;
      final List<EraseCircle> masks = eraseCirclesOf(s);
      for (final EraseCircle e in masks) {
        reach = math.max(reach, math.max(e.halfW, e.halfH));
      }
      final ui.Rect box = s.bounds.toRect().inflate(
        reach + math.max(s.width ?? 0, kInkHighlighterWidth) + 4,
      );
      // **逐个形状嵌套裁剪**：一条 evenOdd 路径里放多个形状会互相抵消（XOR），
      // 那会让重叠的擦除露出墨；嵌套 clip 求交才是并集。
      cv.save();
      cv.clipRect(box);
      for (final EraseCircle e in masks) {
        final ui.Path one = ui.Path()..fillType = ui.PathFillType.evenOdd;
        one.addRect(box);
        one.addRRect(pagedBlotRRect(pagedClipBlot(e)));
        cv.clipPath(one);
      }
      _drawUncutStroke(cv, s);
      cv.restore();
      return;
    }
    // **烘焙后的显示几何优先**：这就是"被擦掉的部分根本不画"——没有裁剪、没有布尔。
    final List<List<Offset>>? geo = s.displayGeometry;
    if (geo != null && geo.isNotEmpty) {
      final ui.Path p = ui.Path()..fillType = ui.PathFillType.evenOdd;
      for (final List<Offset> poly in geo) {
        if (poly.length < 3) continue;
        p.moveTo(poly.first.dx, poly.first.dy);
        for (int i = 1; i < poly.length; i++) {
          p.lineTo(poly[i].dx, poly[i].dy);
        }
        p.close();
      }
      cv.drawPath(p, Paint()..color = _inkOfP(s));
      return;
    }
    // 入口探针：真机上这条到底有没有被走到、走了哪一支。
    Log.instance.info(
      'ink',
      'ERASE-DRAW in=1 blots=' +
          s.erased.length.toString() +
          ' fills=' +
          _fillsPolygon(s).toString() +
          ' local=' +
          kLocalWindowCut.toString() +
          ' fallback=' +
          (s.erased.isEmpty
              ? 'na'
              : shouldFallbackToWholeStroke(s, s.erased).toString()),
    );
    final List<EraseCircle> blots = <EraseCircle>[
      for (final EraseCircle e in s.erased)
        if (_blotUsable(e)) e,
    ];
    if (blots.isEmpty) {
      // **有遮罩但一个都用不了**（存档里的脏数据：半径 0 / NaN）：
      // 画成未擦版会让一条早就擦干净的笔迹重新冒出来（用户实测见过）。
      // 按用户裁定：这种笔迹就该消失，所以不画，并留日志等着清理。
      if (eraseCirclesOf(s).isNotEmpty) {
        Log.instance.info(
          'ink',
          'ERASE-BADMASK n=${s.erased.length} pts=${s.points.length}',
        );
        return;
      }
      _drawUncutStroke(cv, s);
      return;
    }
    // 荧光笔 / 套索那类：线宽、透明度、混合全在 [paintInkStroke] 里。再拼一份
    // 填充色就是第二套墨（颜色迟早分叉），所以只给画布加一道「这些形状里画不
    // 上去」的裁剪 —— 裁剪不带混合模式，也不影响别的笔迹。
    if (!_fillsPolygon(s)) {
      double reach = 0;
      for (final EraseCircle e in blots) {
        reach = math.max(reach, math.max(e.halfW, e.halfH));
      }
      // 外框必须**包住这条笔迹的全部墨**（漏出去的那一截会被框切一刀）：
      // 取「所有工具里最粗的线宽」而不是当前工具的，因为这里是「够大就行」，
      // 多算几像素不花代价；按工具各算一套才是错的方向。
      final ui.Rect box = s.bounds.toRect().inflate(
        reach + math.max(s.width ?? 0, kInkHighlighterWidth) + 4,
      );
      // evenOdd：外框算 1 层、形状再算 1 层 ⟹ 形状内部变成「洞」。
      final ui.Path hole = ui.Path()..fillType = ui.PathFillType.evenOdd;
      hole.addRect(box);
      for (final EraseCircle e in blots) {
        hole.addRRect(pagedBlotRRect(e));
      }
      cv.save();
      cv.clipPath(hole);
      _drawUncutStroke(cv, s);
      cv.restore();
      return;
    }
    final double nominal = (s.width ?? kInkFreehandWidth) * kPagedPenBaseScale;
    // **轮廓的唯一来源**：与画出来那条墨是同一个多边形。
    final List<Offset> outline = pagedStrokeOutline(
      points: s.points,
      pressures: s.pressures!,
      nominalWidth: nominal,
      isComplete: true,
      smooth: false,
    );
    if (outline.isEmpty) {
      _drawUncutStroke(cv, s);
      return;
    }
    // **只算局部**：压不到这条笔迹的形状进不了布尔运算。离得远的形状对结果没有
    // 任何贡献，却会让 clipper2 的扫描线多扫一遍（实测多 20 个形状 ≈ ×1.7）。
    final ui.Rect reachBox = Bounds.fromPoints(outline)
        .toRect()
        .inflate(nominal + 2);
    // **按需构造 clip**：把上千个形状各离散成 32 边形本身就很贵，
    // 而增量路径只需「本帧新增」那一小撮；整条重算才需要全量。
    List<Path64>? clipMemo;
    List<Path64> clipNow() {
      final List<Path64>? hit = clipMemo;
      if (hit != null) return hit;
      final List<Path64> out = <Path64>[];
      for (final EraseCircle e in blots) {
        if (!e.bounds.overlaps(reachBox)) continue;
        final Path64 pp = pagedBlotPath64(e);
        if (pp.length >= 3) out.add(pp);
      }
      clipMemo = out;
      return out;
    }

    // **局部窗口**：只在判定允许时启用（闭合 seam / 太短 / 覆盖过大一律整条）。
    //
    // 省钱的地方不在 clip，而在喂给 clipper 的顶点数：先用线性矩形裁剪把
    // outline 压成窗口内的一小段，再对这个小的做差集。窗口外直接画 base。
    // **增量合成**：每帧只处理「这一帧新增的 cut」，窗口恒定大小。
    //
    // 早先把所有 cut 并成一个窗口 —— 拖得越久窗口越大，矩形预裁拿到的多边形
    // 又退回整条，clipper 于是越来越慢（探针实测 winW 52 → 79 / 10 帧）。
    // 现在把上一帧的结果存成图片，本帧只在新窗口里补一刀。
    // **不再用 shouldFallbackToWholeStroke 当门**：真机日志 ERASE-DRAW blots=1168
    // fallback=true —— 擦一次拖出上千个形状，判定必然「窗口覆盖整条」，于是每帧
    // 都退回整条布尔 x 1168 个形状，那才是越擦越卡的真正原因。
    // 增量合成只需要「本帧新增」那几个形状，安全且与形状总数无关。
    if (kLocalWindowCut) {
      final int colorKey = (_inkOfP(s)).toARGB32();
      // 键必须带上页/格/书/颜色：不同笔迹可以几何完全相同（测试里就是这样）。
      final String incKey =
          _geomKeyOf(outline, nominal, true, false) +
          '|' +
          (s.page ?? -1).toString() +
          '|' +
          (s.bookKey ?? '') +
          '|' +
          colorKey.toString();
      final _IncrementalCut? prev = _incrementalCuts[incKey];
      if (prev != null &&
          prev.cutCount == blots.length &&
          prev.color == colorKey) {
        Log.instance.info(
          'ink',
          'ERASE-SKIP reason=noNewCuts cutCount=' + blots.length.toString(),
        );
        cv.drawPicture(prev.picture);
        return;
      }
      if (prev == null ||
          prev.color != colorKey ||
          blots.length < prev.cutCount) {
        Log.instance.info(
          'ink',
          'ERASE-SKIP reason=' +
              (prev == null
                  ? 'noPrev'
                  : (prev.color != colorKey
                        ? 'colorChanged'
                        : 'cutBackwards')) +
              ' all=' +
              blots.length.toString() +
              ' prev=' +
              (prev?.cutCount ?? -1).toString(),
        );
        final ui.Picture whole = _recordCutPicture(
          outline,
          clipNow(),
          _inkOfP(s),
        );
        if (_incrementalCuts.length > 64) _incrementalCuts.clear();
        _incrementalCuts[incKey] = _IncrementalCut(
          blots.length,
          colorKey,
          whole,
          0,
        );
        cv.drawPicture(whole);
        return;
      }
      if (prev.chained >= 16) {
        // **压平回放链**：每帧都录「上一帧图 + 新 patch」，链会无限拉长，
        // 最后 drawPicture 要回放整条链 —— 这才是「越擦越卡」的最后一段。
        pagedFlattens++;
        final ui.Picture flat = _recordCutPicture(
          outline,
          clipNow(),
          _inkOfP(s),
        );
        if (_incrementalCuts.length > 64) _incrementalCuts.clear();
        _incrementalCuts[incKey] = _IncrementalCut(
          blots.length,
          colorKey,
          flat,
          0,
        );
        cv.drawPicture(flat);
        return;
      }
      final List<EraseCircle> fresh = blots.sublist(prev.cutCount);
      final ui.Rect win = pagedLocalWindowOf(fresh, nominal);
      final List<Offset> local = pagedRectClipPolygon(outline, win);
      if (local.length < 3) {
        Log.instance.info(
          'ink',
          'ERASE-SKIP reason=localTooSmall localPts=' +
              local.length.toString() +
              ' winW=' +
              win.width.toStringAsFixed(1),
        );
        cv.drawPicture(prev.picture);
        return;
      }
      Log.instance.info(
        'ink',
        'ERASE-WIN new=' +
            fresh.length.toString() +
            ' all=' +
            blots.length.toString() +
            ' winW=' +
            win.width.toStringAsFixed(1) +
            ' winH=' +
            win.height.toStringAsFixed(1) +
            ' outlinePts=' +
            outline.length.toString(),
      );
      final List<Path64> localClip = <Path64>[];
      for (final EraseCircle e in fresh) {
        final Path64 p = pagedBlotPath64(e);
        if (p.length >= 3) localClip.add(p);
      }
      final Stopwatch lsw = Stopwatch()..start();
      final Paths64 localCut = Clipper.difference(
        subject: <Path64>[_pagedPath64Of(local)],
        clip: localClip,
        fillRule: FillRule.nonZero,
      );
      lsw.stop();
      pagedLastCutUs = lsw.elapsedMicroseconds;
      final ui.Path? patch = _pathOfCut(localCut);
      final ui.PictureRecorder rec = ui.PictureRecorder();
      final Canvas rc = Canvas(rec);
      final ui.Path outside = ui.Path()..fillType = ui.PathFillType.evenOdd;
      outside.addRect(reachBox.inflate(8));
      outside.addRect(win);
      rc.save();
      rc.clipPath(outside);
      rc.drawPicture(prev.picture);
      rc.restore();
      if (patch != null) {
        rc.save();
        rc.clipRect(win);
        rc.drawPath(patch, Paint()..color = _inkOfP(s));
        rc.restore();
      }
      final ui.Picture next = rec.endRecording();
      if (_incrementalCuts.length > 64) _incrementalCuts.clear();
      _incrementalCuts[incKey] = _IncrementalCut(
        blots.length,
        colorKey,
        next,
        prev.chained + 1,
      );
      cv.drawPicture(next);
      return;
    }
    // 撤销/回退时不删（键已含页与颜色），这里保留原行为：什么都不做。

    if (clipNow().isEmpty) {
      _fillOutline(cv, outline, _inkOfP(s));
      return;
    }

    final String pkey =
        s.version.toString() +
        '|' +
        blots.length.toString() +
        '|' +
        outline.length.toString() +
        '|' +
        (_inkOfP(s)).toARGB32().toString() +
        '|' +
        (s.page ?? -1).toString() +
        '|' +
        (s.bookKey ?? '');
    final ui.Path? baked = _cutPathCache[pkey];
    if (baked != null) {
      cv.drawPath(baked, Paint()..color = _inkOfP(s));
      return;
    }
    final Stopwatch sw = Stopwatch()..start();
    final Paths64 cut = Clipper.difference(
      subject: <Path64>[_pagedPath64Of(outline)],
      clip: clipNow(),
      fillRule: FillRule.nonZero,
    );
    sw.stop();
    pagedLastCutUs = sw.elapsedMicroseconds;
    pagedCutRuns++;
    // 整条被擦光：一个像素都不画。
    if (cut.isEmpty) return;
    // **结果必须装成「外环 + 孔」的一条路径，用 evenOdd 填。**
    //
    // clipper2 的差集结果里，一个孔是**独立**的一条 Path64（面积为负）。早先逐条
    // drawPath（默认 nonZero）等于把每个孔都当成一个独立的外环 ⟹ 孔被填成实心。
    // 用户实测正是这个：画一个圈，橡皮在它旁边**蹭**一下（贴边蹭只吃掉环的外
    // 半边，环仍然闭合），圈内整片变黑。
    //
    // evenOdd 按嵌套深度决定填不填：外环（深 0）填、孔（深 1）空、孔里的岛
    // （深 2）又填 —— 与 nonZero 解析出来的形状逐像素一致，深度再深也不会错。
    final ui.Path geometry = ui.Path()..fillType = ui.PathFillType.evenOdd;
    int kept = 0;
    for (final Path64 piece in cut) {
      if (piece.length < 3) continue;
      geometry.moveTo(piece.first.x / 100, piece.first.y / 100);
      for (int i = 1; i < piece.length; i++) {
        geometry.lineTo(piece[i].x / 100, piece[i].y / 100);
      }
      geometry.close();
      kept++;
    }
    if (kept == 0) return;
    // **压平**：这份几何一旦算好就按 (version, cuts 数, 轮廓长度, 颜色) 存住，
    // 之后的重复绘制直接填它，不再跑布尔（松手后每帧都命中）。
    if (_cutPathCache.length > 64) _cutPathCache.clear();
    _cutPathCache[pkey] = geometry;
    cv.drawPath(geometry, Paint()..color = _inkOfP(s));
  }

  /// 轮廓多边形 → 实心路径（与 [paintPagedSmoothStroke] 的填充同一个口径）。
  void _fillOutline(Canvas cv, List<Offset> outline, Color color) {
    if (outline.length < 3) return;
    final ui.Path path = ui.Path()..moveTo(outline.first.dx, outline.first.dy);
    for (int i = 1; i < outline.length; i++) {
      path.lineTo(outline[i].dx, outline[i].dy);
    }
    path.close();
    cv.drawPath(path, Paint()..color = color);
  }

  void _storeStrokePicture(_PagedStrokeSig sig, ui.Picture pic) {
    // 插入顺序淘汰最旧的一条（**不整表清空** —— 清空会让下一帧重录全页笔迹，
    // 那是一次半秒级停顿，用户实测「切完光标卡半秒」）。
    while (_pagedStrokePictures.length >= _kStrokePictureCap) {
      final _PagedStrokeSig oldest = _pagedStrokePictures.keys.first;
      _pagedStrokePictures.remove(oldest)?.dispose();
    }
    _pagedStrokePictures[sig] = pic;
  }

  /// 橡皮的「刷圈」：**只有 1px 描边，不再填色**，中心 = 指针位置。
  ///
  /// 1px 是要它像光标而不像墨：线宽跟着倍率缩放会给人「擦得更粗」的错觉，
  /// 而擦除范围是不随缩放变的纸张量。
  ///
  /// 为什么不填色：圈里**什么都不改**（擦除只发生在按下的那几刀，且只作用于
  /// 被擦的那条笔迹）。填一层半透明会把圈下的字盖住，却换不来任何信息 ——
  /// 圈本身就是「这一片会被擦掉」的全部反馈。
  ///
  /// 尺寸与形状**必须与擦除范围严格一致**：两边各算一遍，迟早一处漏改，
  /// 表现就是「光圈是方的，擦出来是圆的」。所以这里也走 [PagedEraserSettings.blotAt]。
  void _paintEraserCursor(Canvas canvas, double k) {
    final ui.Offset? p = cursorSource?.call() ?? cursor;
    if (p == null) return;
    if (cursorKind == PagedCursorKind.none) return;
    final ui.Offset screen = p * k;
    // **笔：半透明笔尖圆点**。直径 = 当前笔宽的屏幕尺寸 —— 用户明确要
    // 「光标随着笔刷尺寸变大」，同时它跟缩放联动，因为屏幕上覆盖多大就画多大。
    if (cursorKind == PagedCursorKind.dot) {
      final double r = _penNominal * k;
      if (!r.isFinite || r <= 0) return;
      _paintCursorShape(
        canvas,
        screen: screen,
        circleR: r,
        tint: inkColor,
        filled: true,
      );
      return;
    }
    // **橡皮：形状/比例与遮罩同源**（blotAt 是唯一实现）。
    // **半径必须与擦除同一个来源**：早先这里读 widget 参数、擦除读 _eraserRadius，
    // 两者一旦不同，光标圈就比实际擦除范围大/小（用户看到「边缘擦不掉」）。
    // 再往里让半个描边宽：圈的外沿 = 擦除边界。
    final EraseCircle blot = PagedEraserSettings.blotAt(p, halfW: eraserRadius);
    if (!blot.halfW.isFinite ||
        !blot.halfH.isFinite ||
        blot.halfW <= 0 ||
        blot.halfH <= 0) {
      return;
    }
    // 圆仍用 drawCircle：与 RRect 几何等价，但圆是 Skia 的原生图元，边缘 AA
    // 更匀（也保住改动前那一版像素级的观感）。
    if (blot.halfH == blot.halfW && blot.corner >= blot.halfW) {
      _paintCursorShape(
        canvas,
        screen: screen,
        circleR: blot.halfW * k,
        tint: accent,
        filled: false,
      );
      return;
    }
    _paintCursorShape(
      canvas,
      screen: screen,
      rrect: pagedBlotRRect(blot, scale: k),
      tint: accent,
      filled: false,
    );
  }

  /// 光标外形：可选的半透明填充（笔尖看得出压在哪）+ 一圈细边（深浅纸面都
  /// 看得见，压在正文上也不抢字）。圆与方角形状只在这里分一次流。
  void _paintCursorShape(
    Canvas canvas, {
    required ui.Offset screen,
    required Color tint,
    required bool filled,
    double? circleR,
    RRect? rrect,
  }) {
    final Paint edge = Paint()
      ..color = tint.withValues(alpha: 0.55)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    final Paint? fill = filled
        ? (Paint()
            ..color = tint.withValues(alpha: 0.16)
            ..style = PaintingStyle.fill)
        : null;
    if (circleR != null) {
      if (fill != null) canvas.drawCircle(screen, circleR, fill);
      canvas.drawCircle(screen, circleR, edge);
      return;
    }
    final RRect rr = rrect!;
    if (fill != null) canvas.drawRRect(rr, fill);
    canvas.drawRRect(rr, edge);
  }

  void _paintDraft(Canvas canvas, PagedInkDraft d) {
    // **paint 里抛异常 = 画面停在最后一帧成功的样子**，而 Flutter 每帧继续抛，
    // 外部只看到「只渲染一段、后面要等抬笔」。抓成一行日志，让这件事有据可查。
    try {
      _paintDraftInner(canvas, d);
    } catch (error) {
      Log.instance.info('ink', 'PAINT-DRAFT 异常 $error');
    }
  }

  void _paintDraftInner(Canvas canvas, PagedInkDraft d) {
    _drawProbe(d, pagedLastPaintSize);
    if (d.isEraser) {
      // **橡皮不画轨迹**（用户裁定）：它现在只有一个跟随指针的圆点光标，
      // 擦的过程不需要再叠一条半透明带 —— 那既挡字，又让人以为擦出了新墨。
      return;
    }
    if (d.tool.isTwoPointShape && d.points.length > 1) {
      paintInkStroke(
        canvas,
        ShapeStroke(
          tool: d.tool,
          pane: pane,
          page: page,
          start: d.points.first,
          end: d.points[1],
        ),
        inkColor: inkColor,
        highlightColor: highlightColor,
        invertBlackWhite: invertBW,
      );
      return;
    }
    // 荧光笔是「一条等宽的半透明带」，压感对它没有意义（用户也不期望），
    // 继续用等宽折线；铅笔/手写必须走**和已提交笔迹完全同一套**的逐段宽度，
    // 否则就是「抬笔才看到压感」——用户报的正是这个：笔尖还在板上时看到的
    // 是草稿，草稿等宽，抬笔换成提交态的逐段宽度，才突然有了粗细。
    //
    // 「实施渲染」= 草稿与成品用同一个函数、同一组常数。这里**不另写一份**
    // 宽度逻辑，直接复用 [pagedPressureWidthFactor]。
    if (d.tool == InkTool.highlighter) {
      paintInkPolyline(
        canvas,
        d.points,
        Paint()
          ..color = highlightColor.withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = kInkHighlighterWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      return;
    }
    // 手写草稿走**和已提交笔迹同一个函数**：平滑、曲线插值、逐段压力宽度
    // 三件事都在里面。共用一处的意义不只是「看起来一致」—— 早先草稿是另一条
    // 等宽折线路径，于是「笔还在板上时没有压感、也没有平滑」，抬笔之后才突然
    // 变好看（用户连着报过这两条）。
    final List<double> ps = d.pressures;
    // 宽度读**设置**（不是常量）：宿主调粗细后草稿立刻跟着变，
    // 与提交时写进 Stroke.width 的是同一个数 ⟹ 渲染什么样落纸什么样。
    final double nominal = _penNominal;
    // 压力表长度对不上（理论上不该发生）时给一份恒 1.0 的：形状仍然平滑，
    // 只是宽度不随压力变 —— 比退回折线好。
    final List<double> safe = ps.length == d.points.length
        ? ps
        : List<double>.filled(d.points.length, 1.0);
    // 草稿用完整点集画（用户裁定：抽稀影响观感，已撤销）。
    // 每帧成本确实随笔画长度上涨，但那是「画长笔画时略慢」，比分步抽稀
    // 带来的形状跳动可接受 —— 用户明确选前者。
    paintPagedSmoothStroke(
      canvas,
      points: d.points,
      pressures: safe,
      color: invertBW ? invertBlackWhiteColor(inkColor) : inkColor,
      nominalWidth: nominal,
    );
  }

  @override
  bool shouldRepaint(PagedInkPainter old) =>
      old.revision != revision ||
      old.draftTick != draftTick ||
      old.draft != draft ||
      old.page != page ||
      old.pane != pane ||
      old.scale != scale ||
      old.inkColor != inkColor ||
      old.highlightColor != highlightColor ||
      old.accent != accent ||
      old.invertBW != invertBW ||
      !_sameMatrix(old.imageDimMatrix, imageDimMatrix) ||
      old.eraserRadius != eraserRadius ||
      old.cursorKind != cursorKind ||
      old.cursor != cursor ||
      // 插图表是宿主 setState 换引用/增删的：身份变了就要重画。
      !identical(old.images, images) ||
      // 拖动中的插图几何（同 Map 就地改，只能靠计数）⟹ 没有这条图就不跟手。
      old.liveTick != liveTick ||
      !identical(old.liveRectStroke, liveRectStroke) ||
      old.liveRectBox != liveRectBox ||
      !identical(old.skipStroke, skipStroke) ||
      // 动图换帧（每帧 +1）。
      old.gifTick != gifTick;
}
