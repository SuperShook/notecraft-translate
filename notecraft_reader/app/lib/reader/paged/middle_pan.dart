// 中键自造 autoscroll（用户裁定 2026-11-07，两轮修正后的最终语义）：
//
//   · **按一下（不拖）= autoscroll**：在按下点立一个四向箭头光标，页面朝
//     「按下点相对视口中心的方向」持续自动滚，再按一下（或按任意键/左键）停。
//     这是 Windows/浏览器那个中键手感，Flutter 桌面没有原生实现，自己造。
//   · **按住拖 = 平移页面**：内容跟手（与上一版一致）。
//   · 两者互斥：位移超过 [_kTapSlop] 就判成「拖」，抬手不立 autoscroll；
//     没超过就是「按一下」，抬手立 autoscroll。
//
// 这一层做四件事：
//   1. 只在**鼠标中键**按下时开 pan；左/右/触控/笔一字不改；
//   2. 平移的目标（哪个滚动容器跟着走）由 [MiddlePan.registerPan] 注册表给出
//      —— 与 [PagedCaptureLayer.tapHandlers] 同一套「build 注册 / dispose 摘除」
//      范式（AGENTS §3：位移只由一处驱动，不许每条路各写一份手感）；
//   3. 按下即在手势竞技场里**认领这一支指针**（[_MiddleClaim]）。
//
// 第 3 条不是保险，是必须：InteractiveViewer 用的是 ScaleGestureRecognizer，
// 它的按键闸默认是**任何按键都收**（SDK gestures/recognizer.dart:185 ⟹
// allowedButtonsFilter 默认 true；widgets/gesture_detector.dart:1227-1229
// 建 ScaleGestureRecognizer 时没传 allowedButtonsFilter）⟹ IV 自己就会拿中键
// 拖页（EPUB 连续档「中键会拖动页面」的真身）。两条平移通道同时跑就是双倍
// 速度，所以中键的平移**只有这里一条**：IV / pdfrx 在竞技场外拿不到这一支。
//
// 判据只写这一处（[middlePanButtons] / [middlePanEvent] / [MiddlePan.isMiddlePointer]），
// 截图层、宿主看门、选择层都引用它 —— 不许各写各的 e.buttons & 0x04。
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;

import '../../app/log.dart';
import 'pointer_policy.dart';

/// 「这几个按键里有中键」的唯一判据（AGENTS §3）。
bool middlePanButtons(int buttons) => (buttons & kMiddleMouseButton) != 0;

/// 事件版判据：还必须是**鼠标**。
///
/// 为什么必须带 kind：kMiddleMouseButton == kTertiaryButton == 0x04，而这同一个
/// 位就是**笔的侧键**（kSecondaryStylusButton，SDK gestures/events.dart:119-142）。
/// 只判按键的话「按住笔侧键在纸上拖」会变成拖页 —— 那是要一字不改的既有交互。
bool middlePanEvent(PointerEvent e) =>
    pagedDevicePansWithMiddleButton(e.kind) && middlePanButtons(e.buttons);

/// 一条平移通道：屏幕逻辑像素增量 → 某个滚动容器的真值源。
///
/// 方向口径只有一句话，三条注册路都照它换算：**内容跟手** —— 把 d 拖向右下，
/// 页面内容就往右下走。各注册点写成注释（EPUB 一屏档 offset 减小、连续档 off
/// 减小、PDF 矩阵 translateByDouble 正号），不许互相猜。
typedef MiddlePanner = void Function(Offset delta);

/// 「按一下」与「按住拖」的分界（屏幕逻辑像素）。
///
/// 取 4：比 kTouchSlop(18) 小得多 —— 中键 autoscroll 是「点一下就走」的手感，
/// 手抖两三个像素不该被判成拖动；而真要平移时用户会明显拖出去。
const double kMiddleTapSlop = 4.0;

/// autoscroll 的滚动速度（逻辑像素 / 秒，按「按下点离视口中心多远」线性放大）。
///
/// 中心附近给一个下限速度（否则点在正中就完全不动，用户以为坏了），
/// 边缘给上限（否则点角落会飞出去）。
const double kMiddleAutoScrollMinPxPerSec = 90.0;
const double kMiddleAutoScrollMaxPxPerSec = 1400.0;

/// autoscroll 一帧的位移（纯函数，供单测钉方向与速度曲线）。
///
/// 语义：**鼠标相对锚点往哪个方向偏，页面就往那个方向滚** —— 页面往下滚等于
/// 内容往上移，所以喂给 panner 的是「方向单位向量 × 速度 × dt」取负。
///
/// 返回 Offset.zero 的情形：鼠标还在锚点上（不到 1px）、dt 非法（掉帧 /
/// 首帧 / 挂起超过 250ms，这一帧不算，免得跳一大段）。
Offset middleAutoScrollStep({
  required Offset anchor,
  required Offset cursor,
  required double dtSeconds,
}) {
  if (dtSeconds <= 0 || dtSeconds > 0.25) return Offset.zero;
  final Offset dir = cursor - anchor;
  final double dist = dir.distance;
  if (dist < 1.0) return Offset.zero;
  final double speed = (dist * 6.0).clamp(
    kMiddleAutoScrollMinPxPerSec,
    kMiddleAutoScrollMaxPxPerSec,
  );
  return -(dir / dist) * (speed * dtSeconds);
}

/// 中键平移宿主层：包在每个阅读槽位（EPUB 两档、PDF 每格）外面。
class MiddlePan extends StatefulWidget {
  const MiddlePan({
    super.key,
    required this.panKey,
    required this.child,
    this.enabled = true,
    this.cursorColor = const Color(0xFF2F6FEB),
  });

  /// 平移通道的键：与要驱动的那个滚动容器注册时用的键同一个字符串。
  final String panKey;

  /// 关掉 = 这一层彻底不存在（不进场、不认领、不喂 panner）。
  ///
  /// 宿主在**出墨工具**下关它（判据 = 墨层与宿主同源的那一条
  /// pagedPointerRouting.ink）：墨层用的是「落笔即接管」的零门槛 pan
  /// 识别器（paged_ink_layer.dart:518-545），中键在这一档**今天就是画一笔**。
  /// 这里若在按下就把竞技场认领走，那条 pan 会被 reject ⟹ 笔迹只剩一个点
  /// —— 用户裁定「左键/右键/触控/笔行为一字不改」，所以出墨档让路到底。
  final bool enabled;

  /// 保留旧调用参数；自动滚动指示器使用固定黑白高对比配色。
  final Color cursorColor;

  final Widget child;

  /// slot → 平移通道。build 时注册、dispose 时摘除（传 null）。
  static final Map<String, MiddlePanner> panners = <String, MiddlePanner>{};

  static void registerPan(String panKey, MiddlePanner? panner) {
    if (panner == null) {
      panners.remove(panKey);
    } else {
      panners[panKey] = panner;
    }
  }

  /// 有一层正在按着中键（宿主的看门光标用它优先显示 move）。
  static bool get panning => _activeCount > 0;
  static int _activeCount = 0;

  /// 正在 autoscroll 的那一层（null = 没在自动滚）。
  ///
  /// 全局只允许一个：autoscroll 是「页面自己在动」，两格同时滚等于用户失去
  /// 对「现在滚的是哪一页」的判断。新的一层开滚时把旧的停掉。
  static _MiddlePanState? _autoScrolling;

  /// 正在 autoscroll 吗（宿主看门据此显示四向箭头光标）。
  static bool get autoScrolling => _autoScrolling != null;

  /// 停掉当前的 autoscroll（按任意键 / 左键点别处 / 换页 / 换书都调它）。
  static void stopAutoScroll() {
    _autoScrolling?._stopAutoScroll('external');
  }

  /// 正在按着中键的指针号。抬手后**微任务里**才摘，见 [_MiddlePanState._end]。
  ///
  /// 为什么需要它而不是只看 buttons：PointerUpEvent.buttons 在真实平台上是
  /// 「抬起之后还剩哪些键」= 0 ⟹ 抬起那一下光看 buttons 分不出中键还是左键，
  /// 而「一次按下只判一次点击」的记账与蓝框收起都挂在抬起上 —— 只判 buttons
  /// 等于没判。抬起的处理者（截图层、宿主看门、选择层）都问这一句。
  static bool isMiddlePointer(int pointer) => _middlePointers.contains(pointer);
  static final Set<int> _middlePointers = <int>{};

  /// 测试兜底：清掉记号，别把下一轮判定咬住。
  static void debugClearMiddle() {
    _middlePointers.clear();
    _activeCount = 0;
  }

  @override
  State<MiddlePan> createState() => _MiddlePanState();
}

class _MiddlePanState extends State<MiddlePan>
    with SingleTickerProviderStateMixin {
  int? _ptr;
  double _accX = 0;
  double _accY = 0;
  bool _noPannerLogged = false;

  /// 这一轮按下之后**累计位移**（判「按一下」还是「按住拖」）。
  double _moved = 0;

  /// 最近一次中键按下的局部坐标（autoscroll 的锚点）与当前鼠标局部坐标
  /// （方向 = 当前 − 锚点）。两者都由本层的 Listener 旁听更新。
  Offset? _lastDownLocal;
  Offset? _autoCursorLocal;

  /// autoscroll 状态：按下点（局部坐标）+ 视口尺寸 + 帧回调句柄。
  Offset? _autoAnchor;
  Size _autoViewport = Size.zero;
  Ticker? _autoTicker;
  Duration _autoLast = Duration.zero;

  bool get _panning => _ptr != null;

  static String _n(double v) => v.toStringAsFixed(0);

  void _onDown(PointerDownEvent e) {
    if (!widget.enabled || !middlePanEvent(e) || _ptr != null) return;
    // 再按一下中键 = 停掉正在跑的 autoscroll（Windows 同款：中键是开关）。
    if (MiddlePan._autoScrolling != null) {
      MiddlePan.stopAutoScroll();
      // 这一下只用来「停」，不再起新的一轮（否则停完立刻又开，等于没停）。
      return;
    }
    _ptr = e.pointer;
    _accX = 0;
    _accY = 0;
    _moved = 0;
    _lastDownLocal = e.localPosition;
    _autoCursorLocal = e.localPosition;
    _noPannerLogged = false;
    MiddlePan._middlePointers.add(e.pointer);
    MiddlePan._activeCount++;
    Log.instance.info(
      'mid',
      'PAN start key=' +
          widget.panKey +
          ' p=' +
          _n(e.localPosition.dx) +
          ',' +
          _n(e.localPosition.dy) +
          ' buttons=' +
          e.buttons.toString() +
          ' panner=' +
          MiddlePan.panners.containsKey(widget.panKey).toString(),
    );
    setState(() {}); // cursor → move
  }

  void _updateAutoCursor(Offset position) {
    if (_autoCursorLocal == position) return;
    setState(() => _autoCursorLocal = position);
  }

  void _onMove(PointerMoveEvent e) {
    // autoscroll 进行中：只更新方向与光标位置，不做平移。
    if (MiddlePan._autoScrolling == this) {
      _updateAutoCursor(e.localPosition);
      return;
    }
    final int? ptr = _ptr;
    if (ptr == null || e.pointer != ptr) return;
    // 中键松掉了（还按着别的键继续动）= 这一轮平移已经过了。
    if (!middlePanButtons(e.buttons)) return;
    final MiddlePanner? panner = MiddlePan.panners[widget.panKey];
    if (panner == null) {
      // 探针（AGENTS §6）：键没对上 / 容器还没注册。一次拖动只报一条。
      if (!_noPannerLogged) {
        _noPannerLogged = true;
        Log.instance.info(
          'mid',
          'PAN no-panner key=' +
              widget.panKey +
              ' d=' +
              _n(e.delta.dx) +
              ',' +
              _n(e.delta.dy),
        );
      }
      return;
    }
    _accX += e.delta.dx;
    _accY += e.delta.dy;
    _moved += e.delta.distance;
    panner(e.delta);
  }

  void _onUp(PointerUpEvent e) => _end(e.pointer, 'up');

  void _onCancel(PointerCancelEvent e) => _end(e.pointer, 'cancel');

  void _end(int pointer, String why) {
    final int? ptr = _ptr;
    if (ptr == null || pointer != ptr) return;
    // 「按一下」= 这一轮几乎没动 ⟹ 抬手立 autoscroll（Windows 中键手感）。
    // 「按住拖」= 动过 ⟹ 只结束平移，不立 autoscroll。
    final bool tap = _moved <= kMiddleTapSlop;
    Log.instance.info(
      'mid',
      'PAN stop why=' +
          why +
          ' key=' +
          widget.panKey +
          ' acc=' +
          _n(_accX) +
          ',' +
          _n(_accY) +
          ' moved=' +
          _n(_moved) +
          ' tap=' +
          tap.toString(),
    );
    if (tap && why == 'up') _startAutoScroll();
    _ptr = null;
    if (MiddlePan._activeCount > 0) MiddlePan._activeCount--;
    // 微任务里摘：抬手这一趟派发是同步的，截图层与宿主看门都要在这一趟里问到
    // 「这一支是中键」；立刻摘等于它们看不见（见 MiddlePan.isMiddlePointer）。
    final Set<int> set = MiddlePan._middlePointers;
    Future<void>.microtask(() => set.remove(pointer));
    if (mounted) setState(() {});
  }

  // ── autoscroll ────────────────────────────────────────────────────────

  /// 在**按下点**立 autoscroll：光标钉在那里，页面朝「按下点相对视口中心」
  /// 的方向持续滚，速度按距离线性放大（中心附近给下限、边缘给上限）。
  ///
  /// 为什么锚点是按下点而不是鼠标当前位置：Windows 的 autoscroll 就是「点一下
  /// 定住一个原点，然后鼠标往哪边偏就往哪边滚」—— 原点不动，用户靠移动鼠标
  /// 控制方向与速度。这里同一条：锚点 = 按下点，方向 = 当前鼠标相对锚点。
  void _startAutoScroll() {
    final Offset? anchor = _lastDownLocal;
    if (anchor == null) return;
    MiddlePan.stopAutoScroll(); // 全局只允许一个
    _autoAnchor = anchor;
    _autoLast = Duration.zero;
    MiddlePan._autoScrolling = this;
    _autoTicker ??= createTicker(_onAutoTick);
    _autoTicker!.start();
    Log.instance.info(
      'mid',
      'AUTO start key=' +
          widget.panKey +
          ' anchor=' +
          _n(anchor.dx) +
          ',' +
          _n(anchor.dy),
    );
    if (mounted) setState(() {});
  }

  void _stopAutoScroll(String why) {
    if (MiddlePan._autoScrolling != this) return;
    MiddlePan._autoScrolling = null;
    _autoTicker?.stop();
    _autoAnchor = null;
    _autoLast = Duration.zero;
    Log.instance.info('mid', 'AUTO stop why=' + why + ' key=' + widget.panKey);
    if (mounted) setState(() {});
  }

  /// 每帧把「方向 × 速度 × 帧间隔」喂给同一条 panner 通道。
  ///
  /// 复用 panner 而不是另开一条：平移与自动滚动的**位移语义完全一样**
  /// （内容跟手），两条通道只会让符号各写一遍（AGENTS §3）。
  void _onAutoTick(Duration elapsed) {
    final Offset? anchor = _autoAnchor;
    final Offset? cursor = _autoCursorLocal;
    if (anchor == null || cursor == null) return;
    final double dt = _autoLast == Duration.zero
        ? 1.0 / 60.0
        : (elapsed - _autoLast).inMicroseconds / 1000000.0;
    _autoLast = elapsed;
    if (dt <= 0 || dt > 0.25) return; // 掉帧/挂起：这一帧不算，别跳一大段
    final Offset step = middleAutoScrollStep(
      anchor: anchor,
      cursor: cursor,
      dtSeconds: dt,
    );
    if (step == Offset.zero) return;
    final MiddlePanner? panner = MiddlePan.panners[widget.panKey];
    if (panner == null) return;
    panner(step);
  }

  @override
  void dispose() {
    if (MiddlePan._autoScrolling == this) MiddlePan._autoScrolling = null;
    _autoTicker?.dispose();
    _autoTicker = null;
    final int? ptr = _ptr;
    if (ptr != null) {
      if (MiddlePan._activeCount > 0) MiddlePan._activeCount--;
      MiddlePan._middlePointers.remove(ptr);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool auto = MiddlePan._autoScrolling == this;
    return MouseRegion(
      opaque: false,
      // 三态：autoscroll期间隐藏系统指针，由CustomPaint绘制圆环和四向箭头指示器，
      // 不声称它映射到某个系统cursor资源；按住拖动/其它状态保留原光标处理。
      cursor: auto
          ? SystemMouseCursors.none
          : (_panning ? SystemMouseCursors.move : MouseCursor.defer),
      // autoscroll 期间靠 hover 追踪鼠标位置（没有按键，move 事件不来）。
      // onHover 不进竞技场，纯旁听 —— 与选字层那条同一个理由。
      onHover: auto
          ? (PointerHoverEvent e) => _updateAutoCursor(e.localPosition)
          : null,
      onExit: auto ? (_) => _stopAutoScroll('exit') : null,
      child: Stack(
        children: <Widget>[
          Positioned.fill(child: _middlePanBody()),
          // 绘制位置跟随当前指针；独立的按下锚点仍用于计算自动滚动方向和速度。
          if (auto && _autoCursorLocal != null)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: MiddleAutoScrollCursorPainter(
                    position: _autoCursorLocal!,
                    color: const Color(0xFF000000),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _middlePanBody() {
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _MiddleClaim: GestureRecognizerFactoryWithHandlers<_MiddleClaim>(
          // enabled 走闭包：识别器活在 State 之外，宿主切工具时不必重建整棵
          // 手势树（重建 = 竞技场内换血 = 正在进行的拖动丢帧）。
          () => _MiddleClaim(() => widget.enabled),
          (_MiddleClaim r) {},
        ),
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: _onUp,
        onPointerCancel: _onCancel,
        child: widget.child,
      ),
    );
  }
}

/// 只为「把中键这一支指针从竞技场里拿走」存在的识别器。
///
/// 机制抄 EagerGestureRecognizer（SDK gestures/eager.dart:26-30）：按下即
/// resolve(accepted) 并停止跟踪 —— 平移本身归 [MiddlePan] 那个旁听 Listener，
/// 这里只保证 IV / pdfrx / 各 tap 与 drag 识别器拿不到这一支。
///
/// 非中键按下**根本不进场**（[isPointerAllowed] 返回 false，也不建竞技场条目），
/// 所以左/右/触控/笔的既有判定一字不改。
class _MiddleClaim extends OneSequenceGestureRecognizer {
  _MiddleClaim(this.enabledOf);

  /// 关掉时**根本不进场**（也不建竞技场条目）：既有判定原封不动。
  final bool Function() enabledOf;
  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      enabledOf() && middlePanEvent(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
    stopTrackingPointer(event.pointer);
  }

  @override
  void handleEvent(PointerEvent event) {}

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'middlePan';
}

/// 自绘的自动滚动光标指示器：圆环、中心点和四向箭头，位于当前鼠标位置。
class MiddleAutoScrollCursorPainter extends CustomPainter {
  const MiddleAutoScrollCursorPainter({
    required this.position,
    required this.color,
  });

  /// 当前指针位置（本层局部坐标）。
  final Offset position;

  final Color color;

  /// 圆环半径（逻辑像素）。
  static const double ringRadius = 11.0;

  /// 箭头长度（从圆环外缘往外）。
  static const double arrowLen = 7.0;

  /// 箭头半宽。
  static const double arrowHalfWidth = 3.2;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint fill = Paint()..color = color;
    final Paint halo = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;
    final Paint ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    // 白描边先画：压在深色纸/照片上也看得见（与抓手同一个理由）。
    canvas.drawCircle(position, ringRadius, halo);
    canvas.drawCircle(position, ringRadius, ring);
    canvas.drawCircle(position, 2.2, halo);
    canvas.drawCircle(position, 2.2, fill);
    // 四个朝外箭头。
    for (int i = 0; i < 4; i++) {
      final double a = i * math.pi / 2;
      final Offset dir = Offset(math.cos(a), math.sin(a));
      final Offset perp = Offset(-dir.dy, dir.dx);
      final Offset base = position + dir * (ringRadius + 1.5);
      final Offset tip = base + dir * arrowLen;
      final Path tri = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(
          (base + perp * arrowHalfWidth).dx,
          (base + perp * arrowHalfWidth).dy,
        )
        ..lineTo(
          (base - perp * arrowHalfWidth).dx,
          (base - perp * arrowHalfWidth).dy,
        )
        ..close();
      canvas.drawPath(tri, halo);
      canvas.drawPath(tri, fill);
    }
  }

  @override
  bool shouldRepaint(MiddleAutoScrollCursorPainter old) =>
      old.position != position || old.color != color;
}
