// 墨迹 / 批注的纯数据模型：工具集、笔迹、全局撤销栈、擦除命中。
//
// 为什么单独成文件：宿主 lib/hybrid_main.dart 里那套
// Map<int, List<List<Offset>>> _strokesByPane 只画得了同色自由线 —— 没有工具、
// 没有撤销，也没有「一步 = 一条笔迹」的语义。模型搬出来之后可以脱离控件跑单测
// （test/ink_model_test.dart）。
//
// 坐标契约（与宿主现行做法一致，别改）：
//   * 笔迹点是**窗格局部坐标** —— 相对该窗格左上角的偏移。宿主落笔时做
//     p - paneRect.topLeft，绘制时再加回 paneRect.topLeft。
//   * 窗格号 **1 基**：宿主的 _paneAt() 返回 i + 1，0 表示「判不出窗格」。
//   * 颜色 / 线宽默认不存（跟随宿主主题），只有显式覆盖时才落在笔迹上。
//
// 只依赖 dart:ui 的三个值类型（Offset / Color / Rect），不碰控件层。

import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Rect;

import '../ink/image_stroke.dart';

// ── 工具 ────────────────────────────────────────────────────────────────────

/// 工具作用的对象：自己产墨 / 作用于文字 / 作用于内容。
enum InkToolKind {
  /// 产生墨迹（手写、荧光笔、直线、矩形、椭圆、套索）。
  ink,

  /// 作用于文字（文本高亮、下划线）。范围来自文字，不是笔迹。
  text,

  /// 作用于内容（选中、插入文字、插入图片、超链接、橡皮擦）。
  content,
}

/// BookxNote 左侧工具栏的全部工具。
enum InkTool {
  select('鼠标与文本选中', 'Esc', InkToolKind.content),
  pen('手写', 'P', InkToolKind.ink),
  highlighter('荧光笔', 'H', InkToolKind.ink),
  line('直线', 'L', InkToolKind.ink),
  rect('矩形框', 'R', InkToolKind.ink),
  oval('圆形框', 'O', InkToolKind.ink),
  lasso('套索', 'S', InkToolKind.ink),
  textHighlight('文本高亮', 'T', InkToolKind.text),
  underline('下划线', 'U', InkToolKind.text),
  textBox('插入文字', 'X', InkToolKind.content),
  imageBox('插入图片', 'I', InkToolKind.content),
  link('超链接', 'K', InkToolKind.content),
  eraser('橡皮擦', 'E', InkToolKind.content);

  const InkTool(this.label, this.shortcut, this.kind);

  /// 工具栏显示名（中文，与 BookxNote 对齐）。
  final String label;

  /// 快捷键提示。只喂工具栏浮层，真正绑键在宿主。
  final String shortcut;

  /// 这个工具作用于什么。
  final InkToolKind kind;

  /// true = 产出的东西是墨迹（[Stroke]）。
  bool get drawsInk => kind == InkToolKind.ink;

  /// true = 形状只由起点 / 终点决定，调用方不必铺一整串点。
  bool get isTwoPointShape =>
      this == InkTool.line || this == InkTool.rect || this == InkTool.oval;
}

/// 橡皮擦的三种擦法（BookxNote 的三档）。
enum EraserMode {
  /// 按笔划擦：只擦笔尖真正压到的墨迹，整条消失，不做部分擦除。
  stroke('按笔划擦', '笔尖扫过的墨迹整条擦掉；文字高亮 / 下划线不动'),

  /// 按块擦：拖动出一个矩形，只擦完全落在矩形里的笔迹。
  block('按块擦', '拖动出的矩形内、完全被包住的批注才擦'),

  /// 穿透擦：压到包围盒就擦，并且穿透上层墨迹，把底下的高亮 / 框选批注一起擦。
  through('穿透擦', '包围盒压到就擦，不分图层也不分工具类别');

  const EraserMode(this.label, this.description);

  final String label;

  final String description;
}

// ── 包围盒 ──────────────────────────────────────────────────────────────────

/// 轴对齐包围盒（窗格局部坐标）。
///
/// 不用 Rect 是为了让「空 / 退化」这件事能用 == 直接断言，也免得模型层
/// 处处 import flutter 的 painting 层。
class Bounds {
  const Bounds({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  /// 空集合的包围盒（尺寸为 0，位于原点）。
  static const Bounds zero = Bounds(left: 0, top: 0, right: 0, bottom: 0);

  /// 由一串点求外接矩形；点为空时返回 [zero]。
  factory Bounds.fromPoints(Iterable<Offset> points) {
    final Iterator<Offset> it = points.iterator;
    if (!it.moveNext()) return zero;
    double l = it.current.dx;
    double t = it.current.dy;
    double r = l;
    double b = t;
    while (it.moveNext()) {
      final Offset p = it.current;
      l = math.min(l, p.dx);
      r = math.max(r, p.dx);
      t = math.min(t, p.dy);
      b = math.max(b, p.dy);
    }
    return Bounds(left: l, top: t, right: r, bottom: b);
  }

  /// 由两个对角点求包围盒（顺序任意，自动归一化）。
  factory Bounds.fromCorners(Offset a, Offset b) => Bounds(
        left: math.min(a.dx, b.dx),
        top: math.min(a.dy, b.dy),
        right: math.max(a.dx, b.dx),
        bottom: math.max(a.dy, b.dy),
      );

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;

  double get height => bottom - top;

  Offset get topLeft => Offset(left, top);

  Offset get bottomRight => Offset(right, bottom);

  Offset get center => Offset((left + right) / 2, (top + bottom) / 2);

  bool get isEmpty => width == 0 && height == 0;

  /// 点是否落在盒内（含边界）。
  bool contains(Offset p) =>
      p.dx >= left && p.dx <= right && p.dy >= top && p.dy <= bottom;

  /// [other] 是否完全在本盒内（含边界）。
  bool containsBounds(Bounds other) =>
      other.left >= left &&
      other.right <= right &&
      other.top >= top &&
      other.bottom <= bottom;

  /// 两个盒是否有交集（含边界相切）。
  bool overlaps(Bounds other) =>
      left <= other.right &&
      other.left <= right &&
      top <= other.bottom &&
      other.top <= bottom;

  /// 四边各外扩 [delta]（负值收缩）。
  Bounds inflate(double delta) => Bounds(
        left: left - delta,
        top: top - delta,
        right: right + delta,
        bottom: bottom + delta,
      );

  /// 交给宿主画布用。
  Rect toRect() => Rect.fromLTRB(left, top, right, bottom);

  @override
  bool operator ==(Object other) =>
      other is Bounds &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() => 'Bounds($left, $top, $right, $bottom)';
}

// ── 笔迹 ────────────────────────────────────────────────────────────────────

/// 一条笔迹 / 一处批注。不可变。
///
/// 两种几何形态各有一个子类，调用方不必为了「两点形状」去铺数组：
///   * [FreehandStroke]：一串点（手写、荧光笔、套索、文本高亮）。
///   * [ShapeStroke]：只有起点和终点（直线、矩形框、圆形框）。
sealed class Stroke {
  const Stroke({
    required this.tool,
    required this.pane,
    this.page,
    this.bookKey = '',
    this.color,
    this.width,
    this.pressures,
    this.brushId = 0,
  }) : assert(pane >= 1, '窗格号 1 基（0 表示判不出窗格）');

  /// 画下它的工具。
  final InkTool tool;

  /// 所属窗格，1 基。
  final int pane;

  /// 所属**页号**（0 基）。null = 这条墨没有页身份。
  ///
  /// 为什么是可空的：连续流与 PDF 的「窗格」本身就是一个固定的视口，pane 已经
  /// 唯一确定了墨在哪；分页舞台不一样 —— 每张纸都是一个新窗格，pane 只说得出
  /// 「在这一格」，说不出「在第几页」，换页之后墨就会挂到新页上去。所以分页那
  /// 条路额外记页号，老的两条路不传，行为一个字都不变。
  final int? page;

  /// 换书键的副本。读盘时给老存档补归属用（那时还没有 bookKey 这个字段）。
  Stroke withBookKey(String key);

  /// 这条墨属于**哪本书**（笔记书键，见 notesBookKeyOf）。
  ///
  /// 为什么必须有：早先只按 [page] 过滤，于是「A 书第 3 页画一笔、B 书翻到
  /// 第 3 页」会看到同一笔（双书两格尤其明显），落盘时两本还会混进同一份
  /// 存档 —— 用户报的「笔迹不跟着书走」就是这个。空串 = 老数据，读盘时由
  /// `InkStore.load` 按存档键补上，所以运行时不会长期存在空值。
  final String bookKey;

  /// 颜色覆盖；null = 跟随宿主主题。
  final Color? color;

  /// 线宽覆盖；null = 跟随宿主主题。
  final double? width;

  /// 每个点的压力（0..1），与 [points] 等长。null = 没有压感数据。
  ///
  /// 为什么是可空的：鼠标、触屏都不给有意义的压力，老数据也没有这一列。
  /// null 时绘制必须与加这个字段**之前完全一致**（逐像素），否则所有既有笔迹
  /// 的观感都会变 —— 那正是这条字段用「可空 + 等长」而不是「默认 1.0 列表」的
  /// 理由：省内存是次要的，主要是让「没有压感」与「压力恰好全是 1」在绘制上
  /// 走同一条老路。
  final List<double>? pressures;

  /// 落笔那一刻的笔刷快照编号（见 reader/ink/brush_preset.dart）。
  /// 0 = 旧存档 / 圆珠笔。必须跟着笔画一起存，否则改全局笔刷会让旧笔迹变样。
  final int brushId;

  /// 整条笔迹的点（窗格局部坐标）。两点形状固定是 [start, end]。
  List<Offset> get points;

  /// 起点（笔尖落点 / 形状的第一个角）。
  Offset get start;

  /// 终点（抬笔点 / 形状的对角）。
  Offset get end;

  /// 由 [points] 算出的外接矩形。
  Bounds get bounds;
}

/// 一次擦除在纸面留下的「挖掉」区域（圆心 + 半宽/半高/圆角，纸张坐标）。
///
/// **为什么存遮罩而不是切点**：笔迹只记点与压力，切点重画会让短线段/曲线段
/// 被重新平滑 —— 形状就变了。改成「原几何一个点都不动 + 渲染时按形状剪掉」，
/// 形状绝对保真，切口也精确等于笔刷扫过的轮廓（OneNote/GoodNotes 的做法）。
///
/// **为什么圆角矩形而不是再拆一个「方橡皮」类型**：方形只是同一套判据里
/// 半高≠半宽那一档。拆类型的话，每个「按半径判命中」的调用点都要分流一遍，
/// 迟早有一处漏了，表现是「方橡皮擦不掉某一类笔迹」。
/// 一次橡皮拖动 = 一条轨迹（点列 + 宽度）。存储用这个，**渲染时展开成圆**。
///
/// 为什么要它：一次拖动原本存几十~几百个 [EraseCircle]（每片 10 字节），
/// 轨迹只需点列；展开成圆的那一步用的是已验证正确的遮罩裁剪，位置不受影响。
final class EraseTrace {
  const EraseTrace(this.points, this.width);

  /// 轨迹采样点（纸张坐标）。
  final List<Offset> points;

  /// 橡皮直径（与光标圈一致）。展开成圆时半径 = width / 2。
  final double width;

  /// 展开成遮罩圆：沿折线按 [step] 补点，保证相邻圆心距 ≤ step。
  List<EraseCircle> toCircles({double stepFactor = 0.4}) {
    final double r = width / 2;
    if (points.isEmpty || r <= 0) return const <EraseCircle>[];
    final double step = math.max(0.5, r * stepFactor);
    final List<EraseCircle> out = <EraseCircle>[];
    out.add(EraseCircle(points.first, r));
    for (int i = 1; i < points.length; i++) {
      final Offset a = points[i - 1];
      final Offset b = points[i];
      final double d = (b - a).distance;
      final int n = d <= step ? 1 : (d / step).ceil();
      for (int k = 1; k <= n; k++) {
        out.add(EraseCircle(Offset.lerp(a, b, k / n)!, r));
      }
    }
    return out;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'w': width,
        'p': <double>[
          for (final Offset o in points) o.dx,
          for (final Offset o in points) o.dy,
        ],
      };

  static EraseTrace fromJson(Map<String, Object?> j) {
    final List<double> flat = <double>[
      for (final Object? v in (j['p'] as List<Object?>? ?? const <Object?>[]))
        (v as num).toDouble(),
    ];
    final int n = flat.length ~/ 2;
    return EraseTrace(
      <Offset>[for (int i = 0; i < n; i++) Offset(flat[i], flat[n + i])],
      (j['w'] as num?)?.toDouble() ?? 0,
    );
  }
}

final class EraseCircle {
  EraseCircle(this.center, this.radius, {double? halfH, double? corner})
      : halfH = halfH ?? radius,
        corner = _cornerOf(corner, radius, halfH ?? radius);

  /// 圆心（也是外接矩形的中心）。
  final Offset center;

  /// 半宽。名字保留 `radius`：老调用点表达的就是「圆半径」，语义一字未变。
  final double radius;

  /// 半高。等于 [radius] 时是圆（或正方形）。
  final double halfH;

  /// 圆角半径。0 = 直角矩形；等于 min(半宽, 半高) 时四边全是半圆。
  final double corner;

  double get halfW => radius;

  /// 外接矩形（纸张坐标）。
  Rect get bounds => Rect.fromCenter(
        center: center,
        width: halfW * 2,
        height: halfH * 2,
      );

  /// [p] 是否落在这个形状内。外扩等价于把三个尺寸同时加上 [grow]。
  ///
  /// 必须按圆角矩形判，不能按外接矩形判：方形橡皮的四个角是圆的，
  /// 按矩形判会把角外那点墨一起擦掉，压边时肉眼就能看出「多擦了一块」。
  bool containsPoint(Offset p, {double grow = 0}) {
    final double hw = halfW + grow;
    final double hh = halfH + grow;
    if (hw <= 0 || hh <= 0) return false;
    final double dx = (p.dx - center.dx).abs();
    final double dy = (p.dy - center.dy).abs();
    if (dx > hw || dy > hh) return false;
    // 外扩后的圆角半径同样变大（直角矩形外扩仍是直角，所以 corner==0 时不加）。
    final double rc = corner <= 0
        ? 0
        : math.min(corner + (grow > 0 ? grow : 0), math.min(hw, hh));
    if (rc <= 0) return true; // 已是矩形，且 dx/dy 都没越界
    final double band = hw - rc;
    final double bandY = hh - rc;
    if (dx <= band || dy <= bandY) return true; // 落在直边带里
    final double ex = dx - band;
    final double ey = dy - bandY;
    return ex * ex + ey * ey <= rc * rc;
  }

  @override
  String toString() => 'EraseCircle(cx: ${center.dx}, cy: ${center.dy}, '
      'halfW: $halfW, halfH: $halfH, corner: $corner)';
}

/// 把圆角夹到「画得出来」的范围：超过半边长时四个圆角会互相吃掉，
/// 形状会莫名其妙地变形，不如当场收敛成胶囊/圆。
double _cornerOf(double? corner, double hw, double hh) {
  if (corner == null || !corner.isFinite || corner <= 0) {
    return corner == null ? math.min(hw, hh) : 0;
  }
  final double maxC = math.min(hw.abs(), hh.abs());
  return corner > maxC ? maxC : corner;
}

/// [a] 是否**完全盖住** [b]（同一坐标系，纸张点）。
///
/// 判据取 [b] 边界上的 8 个外凸极点（4 条直边中点 + 4 段圆角弧的中点）：圆角
/// 矩形的边界只有这两段，极值只可能落在它们上面；再加上 a 的外接矩形包住 b 的
/// 外接矩形，就等于「b 一个像素都跑不出 a」。
///
/// 为什么要求「包住外接矩形」：8 点里没有直边的两个端点，靠外接矩形那句补齐。
/// 误判的代价不对称 —— 误以为盖住 = 丢一个还有用的形状 = **擦过的地方又冒出墨**，
/// 所以这里宁可保守。
/// **把 cuts 规范成 canonical 集合**（纯输入归一化，不改语义）。
///
/// 规则两条：
///   1. 完全相同的形状只留一个；
///   2. 被**后面**某个形状完全盖住的旧形状直接丢掉（(P−A)−B 与 P−(A∪B) 等价）。
/// 宁可多留一个，也不误丢 —— 误丢的表现是"擦过的地方又冒出墨"。
/// **局部窗口法是否必须回退到整条轮廓**（纯判定，不碰绘制）。
///
/// 三条回退理由，任意一条成立就返回 true —— 宁慢勿错：
///   1. 笔迹太短（点数 ≤ 2×context），窗口法没有意义；
///   2. 窗口（命中点段 + 前后各 context 点）已覆盖整条的 70% 以上；
///   3. **闭合笔迹**（首尾距离 < 2×笔宽）且窗口贴近 seam（首或尾一段）；
/// 其余情况返回 false（可以安全地只算局部）。
bool shouldFallbackToWholeStroke(
  FreehandStroke s,
  List<EraseCircle> cuts, {
  int contextPts = 8,
}) {
  final List<Offset> pts = s.points;
  final int n = pts.length;
  if (n <= contextPts * 2) return true;
  if (cuts.isEmpty) return true;
  final double w = s.width ?? 2.0;

  // 命中点段：点落在「任一 cut 包围盒按 笔宽/2+2 外扩」之内。
  int? lo;
  int? hi;
  for (int i = 0; i < n; i++) {
    bool hit = false;
    for (final EraseCircle c in cuts) {
      final Rect r = c.bounds.inflate(w * 0.5 + 2);
      if (r.contains(pts[i])) {
        hit = true;
        break;
      }
    }
    if (hit) {
      lo ??= i;
      hi = i;
    }
  }
  if (lo == null || hi == null) return true;

  // 2) 覆盖率过高
  final int windowLen = (hi - lo + 1) + contextPts * 2;
  if (windowLen >= (n * 0.7).round()) return true;

  // 3) 闭合笔迹命中 seam
  final bool closed = (pts.first - pts.last).distance < w * 2;
  if (closed && (lo <= contextPts || hi >= n - 1 - contextPts)) return true;

  return false;
}

List<EraseCircle> normalizeCuts(List<EraseCircle> all) {
  if (all.length <= 1) return List<EraseCircle>.unmodifiable(all);
  final List<EraseCircle> out = <EraseCircle>[];
  // **只看后面有限个形状**：覆盖是局部现象（同一端连擦几刀）。
  // 全量两两比较是 O(n²)：上千形状时每帧几百万次包围盒判断，
  // 那才是「越擦越卡」的真凶（与绘制无关）。
  const int kNormalizeLookahead = 32;
  for (int i = 0; i < all.length; i++) {
    final EraseCircle c = all[i];
    bool covered = false;
    final int jEnd = math.min(all.length, i + 1 + kNormalizeLookahead);
    for (int j = i + 1; j < jEnd; j++) {
      if (_coversBlot(all[j], c)) {
        covered = true;
        break;
      }
    }
    if (covered) continue;
    final bool dup = out.any((EraseCircle e) =>
        (e.center - c.center).distance < 0.01 &&
        (e.radius - c.radius).abs() < 0.01 &&
        (e.halfH - c.halfH).abs() < 0.01 &&
        (e.corner - c.corner).abs() < 0.01);
    if (!dup) out.add(c);
  }
  return List<EraseCircle>.unmodifiable(out);
}

bool _coversBlot(EraseCircle a, EraseCircle b) {
  final Offset bTL = b.bounds.topLeft;
  final Offset bBR = b.bounds.bottomRight;
  if (!a.bounds.contains(bTL) ||
      !a.bounds.contains(bBR) ||
      !a.bounds.contains(b.bounds.topRight) ||
      !a.bounds.contains(b.bounds.bottomLeft)) {
    return false;
  }
  final double hw = b.halfW;
  final double hh = b.halfH;
  final double rc = b.corner.clamp(0.0, math.min(hw, hh)).toDouble();
  final double cx = b.center.dx;
  final double cy = b.center.dy;
  // 圆角圆心相对形状中心的偏移；圆的弧中点就在 45 度方向上。
  final double ix = hw - rc;
  final double iy = hh - rc;
  final double d = rc * math.sqrt1_2;
  final List<Offset> probes = <Offset>[
    Offset(cx - hw, cy),
    Offset(cx + hw, cy),
    Offset(cx, cy - hh),
    Offset(cx, cy + hh),
    Offset(cx + ix + d, cy - iy - d),
    Offset(cx + ix + d, cy + iy + d),
    Offset(cx - ix - d, cy + iy + d),
    Offset(cx - ix - d, cy - iy - d),
  ];
  for (final Offset p in probes) {
    if (!a.containsPoint(p)) return false;
  }
  return true;
}

/// 自由折线：手写、荧光笔、套索、文本高亮都是它。

/// 可见区间：**只是索引 + 段内比例**，不是新笔迹、不复制 points。
class Run {
  const Run(this.startIndex, this.startT, this.endIndex, this.endT);
  final int startIndex;
  final double startT;
  final int endIndex;
  final double endT;

  @override
  bool operator ==(Object o) =>
      o is Run &&
      o.startIndex == startIndex &&
      o.startT == startT &&
      o.endIndex == endIndex &&
      o.endT == endT;

  @override
  int get hashCode => Object.hash(startIndex, startT, endIndex, endT);

  @override
  String toString() => 'Run($startIndex+$startT .. $endIndex+$endT)';
}

/// **擦除只切区间，不新建对象**（唯一实现）。
///
/// 输入一条笔迹与一个橡皮形状，输出这条笔迹**自己的**可见区间表：
///   · 没被碰到 → 返回原来的 runs（null 表示整条可见，调用方走快路径）
///   · 被碰到   → 按「点是否在形状内」切段，跨界处二分到边界（误差 ≤0.5pt）
/// 不复制 points、不产生新 FreehandStroke。
/// 可见区间数的软上限：超过它就不再继续细分（cuts 照记，视觉仍然正确）。
///
/// 这是**性能保护**，不是正确性规则：自交/乱涂一刀能切出几十段，
/// 每段都要一张 Picture、一次布尔 —— 那才是把渲染顶爆的原因。
const int kMaxRuns = 8;

/// cuts 超过这个数就整体规范化一次（惰性压缩，避免内存与全量重算成本无上限）。
const int kCutsCompactAt = 2048;

/// 多刀一次算：任一形状覆盖即视为不可见（一次拖动会带来几十个形状）。
List<Run>? splitRunsAll(FreehandStroke s, List<EraseCircle> blots) {
  if (blots.isEmpty) return s.runs;
  final List<Offset> pts = s.points;
  if (pts.isEmpty) return s.runs;
  final List<Run> base = s.runs ?? <Run>[Run(0, 0, pts.length - 1, 1)];
  final List<Run> out = <Run>[];
  for (final Run r in base) {
    int? startIndex;
    double startT = 0;
    for (int i = r.startIndex; i <= r.endIndex; i++) {
      bool inside = false;
      for (final EraseCircle b in blots) {
        if (b.containsPoint(pts[i])) {
          inside = true;
          break;
        }
      }
      if (!inside && startIndex == null) {
        startIndex = i;
        startT = i == r.startIndex ? r.startT : 0;
      } else if (inside && startIndex != null) {
        out.add(Run(startIndex, startT, i - 1, 0));
        startIndex = null;
      }
    }
    if (startIndex != null) {
      out.add(Run(startIndex, startT, r.endIndex, r.endT));
    }
  }
  if (out.isEmpty) return const <Run>[];
  // 超过软上限：不再细分，退回原值（cuts 已经记上，视觉照样是被擦掉的）。
  if (out.length > kMaxRuns) return s.runs;
  bool same = out.length == base.length;
  if (same) {
    for (int q = 0; q < out.length; q++) {
      if (out[q] != base[q]) {
        same = false;
        break;
      }
    }
  }
  if (same) return s.runs;
  return out;
}

/// 一条笔迹当前生效的遮罩圆：旧的圆 + 轨迹展开出来的圆。
///
/// **渲染与判空都必须走这里**：这样"存轨迹、渲染用圆"只有一处展开。
List<EraseCircle> eraseCirclesOf(FreehandStroke s) {
  if (s.traces.isEmpty) return s.erased;
  final List<EraseCircle> out = <EraseCircle>[...s.erased];
  for (final EraseTrace t in s.traces) {
    out.addAll(t.toCircles());
  }
  return out;
}

List<Run>? splitRuns(FreehandStroke s, EraseCircle blot) {
  return splitRunsAll(s, <EraseCircle>[blot]);
}
final class FreehandStroke extends Stroke {
  FreehandStroke({
    required super.tool,
    required super.pane,
    required List<Offset> points,
    super.page,
    super.bookKey,
    super.color,
    super.width,
    super.pressures,
    super.brushId,
    List<EraseCircle> erased = const <EraseCircle>[],
    List<EraseTrace> traces = const <EraseTrace>[],
    List<EraseCircle> trim = const <EraseCircle>[],
    /// true = 橡皮轨迹（在墨迹图层里把下面的墨挖掉，自己不产墨）。
    bool isEraserTrace = false,
    /// 抬笔烘焙后的显示几何（多边形列表）。null = 未烘焙，按 mask 裁剪画。
    List<List<Offset>>? displayGeometry,
    /// 所属墨迹图层（现在恒为 0，多图层时生效）。
    int layer = 0,
    List<Run>? runs,
    int version = 0,
  })  : _points = List<Offset>.unmodifiable(points),
        erased = List<EraseCircle>.unmodifiable(erased),
        traces = List<EraseTrace>.unmodifiable(traces),
        trim = List<EraseCircle>.unmodifiable(trim),
        runs = runs == null ? null : List<Run>.unmodifiable(runs),
        version = version,
        isEraserTrace = isEraserTrace,
        displayGeometry = displayGeometry == null
            ? null
            : List<List<Offset>>.unmodifiable(displayGeometry
                .map((List<Offset> p) => List<Offset>.unmodifiable(p))),
        layer = layer {
    assert(tool.kind != InkToolKind.content, '内容类工具不产墨迹');
    assert(points.isNotEmpty, '自由折线至少要一个点');
  }

  /// 被橡皮挖掉的区域（纸张坐标）。空 = 没被擦过。
  /// 渲染时按这些形状做差集裁剪，原始点列**一个都不改**。
  final List<EraseCircle> erased;

  /// 一次拖动一条的橡皮轨迹（存储用；渲染前展开成 [erased] 那样的圆）。
  final List<EraseTrace> traces;

  /// 断口形状（**碎片局部坐标**，相对 [points].first）。
  ///
  /// 碎片被擦断后，构成断口的那 1~2 个橡皮形状存在这里；渲染时把它平移回纸张坐标，
  /// 与中心线轮廓做布尔差集，得到锐利断口。空 = 这条碎片没有被擦过。
  final List<EraseCircle> trim;

  /// 由 [trim] 推导的可见区间缓存（**派生**，null = 整条可见，走快路径）。
  final List<Run>? runs;

  /// 修改版本号：任何改动（cuts 变化、样式变化）都要 +1，供缓存键使用。
  final int version;

  /// 橡皮轨迹（挖下层墨，自己不产墨）。
  final bool isEraserTrace;

  /// 墨迹图层号；现在恒为 0，多图层时用它划作用域。
  final int layer;

  /// 烘焙后的显示几何；null = 未烘焙（走 mask + clip）。
  final List<List<Offset>>? displayGeometry;

  /// 追加一批擦除圆，返回新笔迹（不可变，便于进撤销栈）。
  ///
  /// 只用在「必须保住每一个形状」的地方（烘焙时把窗口内的形状搬到片段上）。
  /// 拖橡皮挂新形状走 [withErasedMerged] —— 那条路的形状会不断被后来者盖住。
  FreehandStroke withErased(List<EraseCircle> more) => FreehandStroke(
        tool: tool,
        pane: pane,
        page: page,
        bookKey: bookKey,
        color: color,
        width: width,
        pressures: pressures,
        brushId: brushId,
        points: _points,
        erased: <EraseCircle>[...erased, ...more],
        isEraserTrace: isEraserTrace,
      );

  /// **同一端重复擦 = 只留最后一次的净结果**（新形状盖住的旧形状直接丢掉）。
  ///
  /// 为什么必须有它：拖一次橡皮会给同一条笔迹挂上几十个形状，其中大部分被后来
  /// 那几刀完全盖住。留着它们，每次绘制都要多做几十个顶点的布尔差集（实测 ×3
  /// 的开销），而屏幕上**一个像素都不会变** —— 差集对并集可分配：
  /// (P − (A∪B)) == ((P−A) − B)。
  ///
  /// 判据是「盖住」（[_coversBlot]）：只丢证据确凿被盖住的。**宁可多留一个形状
  /// 也不能误丢** —— 误丢的表现是「擦过的地方又冒出墨」。
  FreehandStroke withErasedMerged(List<EraseCircle> more) {
    if (more.isEmpty) return this;
    final List<EraseCircle> out = <EraseCircle>[...erased];
    bool changed = false;
    for (final EraseCircle n in more) {
      // 已经有一个更大的同一个洞：这一刀不带来新形状，屏幕上也不会有变化
      // （差集对并集可分配），所以什么都不挂。
      if (out.any((EraseCircle old) => _coversBlot(old, n))) continue;
      // 被它盖住的旧形状（含同一刀里先前递进来的）从此再也不会起作用。
      final int before = out.length;
      out.removeWhere((EraseCircle old) => _coversBlot(n, old));
      out.add(n);
      changed = true;
      if (out.length == before) continue; // 只换了个更大的，长度没变
    }
    if (!changed) return this;
    return FreehandStroke(
      tool: tool,
      pane: pane,
      page: page,
      bookKey: bookKey,
      color: color,
      width: width,
      pressures: pressures,
      brushId: brushId,
      points: _points,
      erased: out,
    );
  }

  final List<Offset> _points;

  @override
  List<Offset> get points => _points;

  @override
  Offset get start => _points.first;

  @override
  Offset get end => _points.last;

  @override
  Bounds get bounds => Bounds.fromPoints(_points);

  @override
  /// 只换书键，**其余一律原样保留**（尤其是 [erased]）。
  ///
  /// 曾经漏传 erased：读盘补书键那一步会把擦除记录静默丢掉 ——
  /// 表现就是「擦过的笔迹换页/切模式后又完整冒出来」，而且没有任何报错。
  /// **擦除只改这一个方法**：追加切口形状、换上重算后的可见区间、版本 +1。
  ///
  /// 不复制 points（用的是同一份列表），不产生新的笔迹对象语义。
  /// 记下一条橡皮轨迹（一次拖动一条）：渲染时展开成圆，见 [eraseCirclesOf]。
  FreehandStroke withTraces(List<EraseTrace> next) => FreehandStroke(
        tool: tool, pane: pane, points: points, page: page, bookKey: bookKey,
        color: color, width: width, pressures: pressures, brushId: brushId,
        erased: erased, trim: trim, traces: next, runs: runs,
        version: version + 1,
      );

  FreehandStroke withCuts(List<EraseCircle> nextCuts, {List<Run>? nextRuns}) =>
      FreehandStroke(
        tool: tool,
        pane: pane,
        points: points,
        page: page,
        bookKey: bookKey,
        color: color,
        width: width,
        pressures: pressures,
        brushId: brushId,
        erased: nextCuts,   // 绘制路径仍读 erased（单一数据两份名字，值永远相同）
        trim: nextCuts,
        runs: nextRuns,
        version: version + 1,
      );

  /// 取某个可见区间的点与压力，做成一条**临时**笔迹用于绘制（不进存档、不进撤销栈）。
  ///
  /// 只切点列、不复制到存储层：trim 原样带走，所以断口在每一段上仍然生效。
  FreehandStroke sliceRun(Run r) {
    final int a = r.startIndex.clamp(0, points.length - 1);
    final int b = r.endIndex.clamp(a, points.length - 1);
    final List<double>? pr = pressures;
    return FreehandStroke(
      tool: tool,
      pane: pane,
      points: points.sublist(a, b + 1),
      page: page,
      bookKey: bookKey,
      color: color,
      width: width,
      pressures: (pr != null && pr.length == points.length)
          ? pr.sublist(a, b + 1)
          : null,
      brushId: brushId,
      trim: trim,
      version: version,
    );
  }

  Stroke withBookKey(String key) => FreehandStroke(
        tool: tool,
        pane: pane,
        points: _points,
        page: page,
        bookKey: key,
        color: color,
        width: width,
        pressures: pressures,
        brushId: brushId,
        erased: erased,
        traces: traces,
        // **标记必须跟着复制走**：commit / 换书都会重建笔迹，
        // 丢了它橡皮轨迹就会退化成一条普通（且很粗）的墨迹。
        isEraserTrace: isEraserTrace,
      );

  @override
  String toString() =>
      'FreehandStroke(${tool.name}, pane $pane, ${_points.length} pts)';
}


/// **橡皮轨迹**：和墨迹同构（点列 + 宽度 + 可选压力），但没有"被擦"语义，
/// 也不参与任何复制链（没有 withErased / withCuts / sliceRun）。
///
/// 语义：绘制时它把轮廓累加进裁剪路径，只影响**排在它前面**的墨迹；
/// 它自己不产生墨，也擦不到别的橡皮轨迹。
final class EraserTraceStroke extends Stroke {
  EraserTraceStroke({
    required super.pane,
    required List<Offset> points,
    super.page,
    super.bookKey,
    super.width,
    super.pressures,
  })  : assert(points.isNotEmpty, '橡皮轨迹至少要一个点'),
        points = List<Offset>.unmodifiable(points),
        super(tool: InkTool.eraser);

  @override
  final List<Offset> points;

  // 压力走基类字段（super.pressures）：非空 = 压感橡皮，空 = 固定线宽。

  @override
  Offset get start => points.first;

  @override
  Offset get end => points.last;

  @override
  Bounds get bounds => Bounds.fromPoints(points);

  @override
  Stroke withBookKey(String key) => EraserTraceStroke(
        pane: pane,
        points: points,
        page: page,
        bookKey: key,
        width: width,
        pressures: pressures,
      );

  @override
  String toString() => 'EraserTraceStroke(pane $pane, ${points.length} pts)';
}
/// 两点形状：直线、矩形框、圆形框。起点 / 终点就是全部几何。
final class ShapeStroke extends Stroke {
  ShapeStroke({
    required super.tool,
    required super.pane,
    required this.start,
    required this.end,
    super.page,
    super.bookKey,
    super.color,
    super.width,
  }) {
    assert(tool.isTwoPointShape, '只有 line / rect / oval 用两点表示');
  }

  @override
  final Offset start;

  @override
  final Offset end;

  /// 每次调用现造一对，调用方别指望拿到同一个 List 实例。
  @override
  List<Offset> get points => List<Offset>.unmodifiable(<Offset>[start, end]);

  @override
  Bounds get bounds => Bounds.fromCorners(start, end);

  @override
  Stroke withBookKey(String key) => ShapeStroke(
        tool: tool,
        pane: pane,
        start: start,
        end: end,
        page: page,
        bookKey: key,
        color: color,
        width: width,
      );

  @override
  String toString() =>
      'ShapeStroke(${tool.name}, pane $pane, $start -> $end)';
}

// ── 撤销栈 ──────────────────────────────────────────────────────────────────

/// 一步撤销单元：一条笔迹，或者一组笔迹（复合 / 事务步）。
///
/// 复合步存在的原因：将来「粘贴一批批注」「整页导入墨迹」必须一次撤干净，
/// 而不是撤成 N 次半截状态。
final class InkStep {
  /// 一条笔迹 = 一步。
  InkStep.single(Stroke stroke)
      : strokes = List<Stroke>.unmodifiable(<Stroke>[stroke]);

  /// 空步：**占位**用。擦光一步时留着它，下标才不会整体前移（撤销要点回原位）。
  InkStep.empty() : strokes = const <Stroke>[];

  /// 一组笔迹 = 一步（原子）。
  InkStep.composite(Iterable<Stroke> group)
      : assert(group.isNotEmpty, '复合步至少要一条笔迹'),
        strokes = List<Stroke>.unmodifiable(group);

  final List<Stroke> strokes;

  int get length => strokes.length;

  bool get isComposite => strokes.length > 1;

  @override
  String toString() => 'InkStep(${strokes.length} stroke(s))';
}

/// [_ErasedStep] 里的一段：这一刀从**哪一步**（栈内下标）切走了哪些笔迹。
///
/// 为什么要记 original 而不只记 victims：部分擦除（一步 2 条、只擦掉 1 条）
/// 只有把原步整条还回去才能保住顺序 —— 只知道被擦那条，撤销后就会变成
/// 「被擦的插回最前面」，三条笔迹 A,B,C 会读成 B,A,C。
final class _ErasedSlot {
  const _ErasedSlot({
    required this.index,
    required this.victims,
    required this.original,
    required this.partial,
    this.inBase = false,
  });

  /// 原步在「载入基线 + _undoSteps」这条可见链里的绝对下标（擦除当下的快照）。
  ///
  /// 为什么算上基线：可见链才是用户眼里的顺序。分两段各记一套下标的话，
  /// 基线后面每一步的位置都得再加一次偏移，迟早有一处漏掉。
  final int index;

  /// 本次真正被擦走的笔迹（统计 / 调试用）。
  final List<Stroke> victims;

  /// 原步擦之前的完整内容，撤销时整条还回去。
  final List<Stroke> original;

  /// true = 原步还剩一部分留在栈里（下标 [index] 上就是那一半），
  /// false = 原步被整条擦光，还原时要新插一步。
  final bool partial;

  /// true = 这一刀切的是**载入基线**（不是撤销步）。
  ///
  /// 撤销擦除时要据此把它还回基线区，否则它会变成一段可撤销的历史 ——
  /// 用户擦掉一笔再撤销，就能继续撤销到「载入」之前，把整本已存的墨撤不见。
  final bool inBase;
}

/// 「擦掉了一些笔迹」这一步。
///
/// 单独一个子类而非给 [InkStep] 加布尔字段，是为了让「擦除」这个概念留在
/// 私有命名空间里：粘贴 / 导入那条路径拿到的 [InkStep] 永远不可能是它。
final class _ErasedStep extends InkStep {
  _ErasedStep(List<_ErasedSlot> slots)
      : slots = List<_ErasedSlot>.unmodifiable(slots),
        super.composite(<Stroke>[
          for (final _ErasedSlot slot in slots) ...slot.victims,
        ]);

  /// 每一刀切在哪、切走了什么、原本是什么；[restoreErased] 全靠它还原。
  final List<_ErasedSlot> slots;

  /// **遮罩擦除**的替换结果（被擦笔迹的新版本：原几何 + 擦除圆）。
  ///
  /// 为什么放在这一步里：遮罩擦除本质是「删掉旧的几条、放上新的几条」。如果
  /// 分两次入栈，撤销就要按两次，而且第一次按下去屏幕上会一片空白（旧的已删、
  /// 新的被撤）。合并成一步之后：撤销一次 = 回到擦除前（还原原笔迹），
  /// 重做一次 = 重新擦掉。
  List<Stroke> replacement = const <Stroke>[];

  /// 被这一刀替换掉的旧笔迹（重放时隐藏它们）。
  List<Stroke> replaced = const <Stroke>[];

  /// 标记步对**可见笔迹**没有任何贡献，重写成空表。
  ///
  /// 不重写就会出事：_undoSteps 里存在的每一步都会被 strokes / strokeCount
  /// 摊平，标记里那批「已经擦掉的受害者」会被重新算进去，屏幕上凭空复现墨迹。
  /// 可见内容 = 替换结果（普通擦除时为空的，行为与以前完全一致）。
  @override
  List<Stroke> get strokes => replacement;

  /// 这一次擦掉了几条。
  int get victimCount {
    int n = 0;
    for (final _ErasedSlot slot in slots) {
      n += slot.victims.length;
    }
    return n;
  }

  @override
  String toString() =>
      '_ErasedStep(${slots.length} slot(s), '
      '$victimCount stroke(s))';
}

/// 全局撤销 / 重做栈。
///
/// 为什么是「全局」而不是每窗格一份：工具状态是全局的（同一时刻只有一个工具），
/// 用户心里的「上一步」也是按时间顺序的，不分他在哪一格落的笔。所以只有一个
/// 按时间排的栈，撤销时不管那一步落在哪个窗格。
///
/// 不变式：
///   * 一个 [InkStep] 是撤销粒度，复合步整步进出；
///   * [push] / [pushStep] / [pushAll] 会清空 redo；
///   * 撤销栈最多 [maxDepth] 步，超了从最旧那头丢。
class InkHistory {
  InkHistory({this.maxDepth = 200}) : assert(maxDepth > 0, '深度必须为正');

  /// 撤销栈上限（默认 200 步）。
  final int maxDepth;

  final List<InkStep> _undoSteps = <InkStep>[];
  final List<InkStep> _redoSteps = <InkStep>[];

  /// 编辑序号：每推进一步、每擦一次 +1。
  ///
  /// 为什么需要它：遮罩一挂上笔迹就跟着笔迹到处走（擦 → 撤销 → 重做 → 再擦），
  /// 它的年龄不再能用「躺在那一步里」说清楚。有了序号，[bakeErased] 才答得上
  /// 「这一片遮罩还在撤销窗口里吗」。
  int _editEpoch = 0;

  /// 每片遮罩落下来时的编辑序号。identity 键：同圆心同半径的两片也是两片。
  ///
  /// 没有条目 = 来源不明（从存档读进来的，或撤销把旧版本又还了回来），一律按
  /// 「已经撤不回来了」处理 —— 宁可多烘焙一次，也不留一堆没人能撤的遮罩。
  final Map<EraseCircle, int> _maskEpoch = Map<EraseCircle, int>.identity();

  /// 载入基线：从存档里整批读进来的墨，**不算一步可撤销的编辑**。
  ///
  /// 为什么不塞进 _undoSteps 底部：
  ///   * 塞进去它就成了一段历史 —— 打开一本书按几下撤销就能撤到「刚载入」甚至
  ///     「什么都没载入」，而那个状态用户从没见过；
  ///   * 200 步上限是从栈底挤的，基线会被画得多的人挤掉 —— 表现是「画得久了，
  ///     关掉书再打开，以前存的墨全没了」，那是丢数据。
  /// 所以它只参与「当前可见笔迹」，不参与撤销 / 重做。至多一步（一次载入 = 一段）。
  InkStep? _base;

  bool get canUndo => _undoSteps.isNotEmpty;

  bool get canRedo => _redoSteps.isNotEmpty;

  /// 还能撤几步。
  int get undoDepth => _undoSteps.length;

  /// 还能重做几步。
  int get redoDepth => _redoSteps.length;

  /// **重放可见链**：draw 步加笔迹，erase 步隐藏被替换者、显示替换品。
  /// 撤销 = 弹步后重放，不需要任何下标簿记。
  List<Stroke> replayVisible() {
    final List<Stroke> out = <Stroke>[];
    final Set<Stroke> hidden = Set<Stroke>.identity();
    final InkStep? base = _base;
    if (base != null) {
      for (final Stroke st in base.strokes) {
        if (!hidden.contains(st)) out.add(st);
      }
    }
    for (final InkStep step in _undoSteps) {
      if (step is _ErasedStep) {
        for (final Stroke st in step.replaced) {
          hidden.add(st);
        }
        out.removeWhere(hidden.contains);
        for (final Stroke st in step.replacement) {
          out.add(st);
        }
        continue;
      }
      for (final Stroke st in step.strokes) {
        if (!hidden.contains(st)) out.add(st);
      }
    }
    return List<Stroke>.unmodifiable(out);
  }
  /// 当前可见的全部笔迹，按落笔先后（跨窗格混排）。
  ///
  /// 载入的基线排在最前面：它们是最早的墨，之后画的都排在后面。
  List<Stroke> get strokes {
    final List<Stroke> out = <Stroke>[];
    final InkStep? base = _base;
    if (base != null) out.addAll(base.strokes);
    for (final InkStep step in _undoSteps) {
      out.addAll(step.strokes);
    }
    return List<Stroke>.unmodifiable(out);
  }

  /// 当前可见笔迹条数（含载入基线）。
  int get strokeCount {
    int n = _base?.strokes.length ?? 0;
    for (final InkStep step in _undoSteps) {
      n += step.strokes.length;
    }
    return n;
  }

  /// 只看某一格（1 基）的笔迹，顺序仍是落笔先后。
  List<Stroke> strokesInPane(int pane) => List<Stroke>.unmodifiable(<Stroke>[
        for (final Stroke s in strokes)
          if (s.pane == pane) s,
      ]);

  /// 推进一步（一条笔迹）。
  void push(Stroke stroke) => pushStep(InkStep.single(stroke));

  /// 把一组笔迹作为**一步**推进去（粘贴 / 导入用）。
  ///
  /// 空集合不入栈 —— 否则会出现「按了一次撤销什么都没变」。
  void pushAll(Iterable<Stroke> group) {
    final List<Stroke> list = group.toList();
    if (list.isEmpty) return;
    pushStep(InkStep.composite(list));
  }

  /// 直接推进一步已经拼好的事务。
  void pushStep(InkStep step) {
    _undoSteps.add(step);
    _redoSteps.clear();
    _editEpoch++;
    final int extra = _undoSteps.length - maxDepth;
    if (extra > 0) _undoSteps.removeRange(0, extra);
  }

  /// 撤销一步，返回被撤掉的那步；没得撤返回 null。
  InkStep? undo() {
    // SKIP-EMPTY：占位步（擦光后留下的空步）不该吃掉一次撤销。
    while (_undoSteps.isNotEmpty) {
      final InkStep step = _undoSteps.removeLast();
      _redoSteps.add(step);
      if (step is _ErasedStep) return step;
      if (step.strokes.isNotEmpty) return step;
    }
    return null;
  }

  /// 重做一步，返回被放回的那步；没得重做返回 null。
  InkStep? redo() {
    if (_redoSteps.isEmpty) return null;
    final InkStep step = _redoSteps.removeLast();
    _undoSteps.add(step);
    return step;
  }

  /// 把若干条笔迹从「已落盘」里拿掉，作为**一步**返回（橡皮擦用）。
  ///
  /// 撤销栈不是「只进不出」的：擦掉也是编辑，也必须能撤。做法是把被擦掉的
  /// 笔迹从原来的步里摘掉，再拼一个 [_ErasedStep] **压到 _undoSteps 栈顶** ——
  /// 这样签名固定的 [undo] 一弹就弹到它，[restoreErased] 再把笔迹原样还回去，
  /// 「擦 → 后悔 → 撤销」完整还原。
  ///
  /// 为什么标记放在 undo 侧：只有这里会被 [undo] 弹到。标记若只躺在 redo 里，
  /// 撤销弹出来的永远是「擦之前落的最后一笔」，擦除这一步就永远撤不掉。
  ///
  /// 标记方案选的是**私有标记类 [_ErasedStep]**，不是给 [InkStep] 加字段：
  ///   * [InkStep] 是宿主也会拿的公开类型（粘贴 / 导入那条路径也用它），给它加
  ///     一个 erase 字段等于把「擦除」泄漏给根本不该看见它的调用方；
  ///   * 私有子类还能多带一份 [_ErasedStep.slots]，公开类型不必为内部簿记付代价。
  /// 判断「这是不是擦除」只剩一次 `is _ErasedStep` 检查。
  ///
  /// 部分擦除：一步里有 3 条、只擦掉 1 条时不能整步丢。把该步拆成「留下的」
  /// （原地回填）+「被切走的」，后者连同原步的完整内容和下标记进 slots ——
  /// 撤销后笔迹的**内容和顺序**与擦之前一模一样。
  ///
  /// [victims] 为空、或 victims 一条都不在本栈里时返回 null 且**栈不变**
  /// （一次空扫不该产生一步撤销）。
  InkStep? erase(Iterable<Stroke> victims) {
    // 用 identity 集合：Stroke 没有值相等语义，同一位置画两条就是两条，
    // 按值比较会把「另一条长得一样的笔迹」误伤掉。
    final Set<Stroke> gone = Set<Stroke>.identity()..addAll(victims);
    if (gone.isEmpty) return null;

    final List<InkStep> nextBase = <InkStep>[];
    final List<InkStep> nextUndo = <InkStep>[];
    final List<_ErasedSlot> slots = <_ErasedSlot>[];

    // 自旧到新扫一遍。没被碰到的步原对象透传 —— 换掉它等于把宿主手里那份
    // 引用变成孤儿，而它们本来就一个字节都不用改。
    //
    // 基线区与撤销区分开扫：[indexBase] 是这一段在可见链上的起点下标，
    // [_ErasedSlot.index] 记的是可见链上的绝对下标。
    void scan(
      List<InkStep> source,
      List<InkStep> sink,
      int indexBase, {
      required bool inBase,
    }) {
      for (final InkStep step in source) {
        final List<Stroke> kept = <Stroke>[];
        final List<Stroke> taken = <Stroke>[];
        for (final Stroke s in step.strokes) {
          (gone.contains(s) ? taken : kept).add(s);
        }
        if (taken.isEmpty) {
          sink.add(step);
          continue;
        }
        final int at = indexBase + sink.length;
        // **擦光也要留位**：整步摘掉会让后面所有步的下标前移，撤销就点不回原位。
        sink.add(kept.isEmpty
            ? InkStep.empty()
            : InkStep.composite(kept));
        slots.add(_ErasedSlot(
          index: at,
          victims: List<Stroke>.unmodifiable(taken),
          original: step.strokes,
          partial: true,
          inBase: inBase,
        ));
      }
    }

    final InkStep? base = _base;
    if (base != null) scan(<InkStep>[base], nextBase, 0, inBase: true);
    // 基线区扫完才知道撤销区的起点下标（基线可能整条被擦光）。
    scan(_undoSteps, nextUndo, nextBase.length, inBase: false);
    if (slots.isEmpty) return null;

    // 上限要给擦除标记留一格：maxDepth 很小时标记若被挤掉，笔迹却已经删了,
    // 那就成了一次撤不回来的删除。
    //
    // 上限只压撤销步 —— **基线绝不能被挤掉**：挤掉的后果是「画得够多之后，
    // 关掉书再打开，以前存的整本墨全没了」，那是丢数据，不是丢一个撤销档位。
    final int cap = maxDepth - 1;
    int dropped = 0;
    if (nextUndo.length > cap) {
      dropped = nextUndo.length - cap;
      nextUndo.removeRange(0, dropped);
    }
    final List<_ErasedSlot> live = <_ErasedSlot>[];
    for (final _ErasedSlot slot in slots) {
      // 被上限挤出栈的那些步已经不在栈里了，还回去只会凭空插一条重复笔迹。
      // 基线区在可见链最前面，不受撤销区裁剪的影响。
      final int at = slot.inBase ? slot.index : slot.index - dropped;
      if (!slot.inBase && at < 0) continue;
      live.add(_ErasedSlot(
        index: at,
        victims: slot.victims,
        original: slot.original,
        partial: slot.partial,
        inBase: slot.inBase,
      ));
    }
    if (live.isEmpty) return null;

    final _ErasedStep erased = _ErasedStep(live);
    _base = nextBase.isEmpty ? null : nextBase.first;
    _undoSteps
      ..clear()
      ..addAll(nextUndo)
      ..add(erased);
    // 擦除是一次新编辑，跟 [pushStep] 一样清掉 redo：那些重做步是按「擦之前」
    // 的栈算出来的，留着它们重做只会把笔迹插到错误的位置。
    _redoSteps.clear();
    _editEpoch++;
    return erased;
  }

  /// **遮罩擦除的原子版本**：删掉旧笔迹 + 放上替换笔迹，**一步**、一次撤销。
  ///
  /// 与 `erase()` 后接 `pushAll()` 的区别只在撤销粒度：那种写法是两步，
  /// 第一次撤销屏幕上会一片空白（旧的已删、新的被撤），用户要按两次才回到
  /// 擦除前。这里把替换内容挂到擦除步上，撤销一次就恢复原笔迹。
  InkStep? eraseWithReplacement(
    Iterable<Stroke> victims,
    List<Stroke> replacement,
  ) {
    // 先落成表：擦除要读一遍受害者，给新遮罩盖章还要再读一遍。
    final List<Stroke> list = victims.toList();
    final InkStep? step = erase(list);
    if (step is _ErasedStep) {
      step.replacement = List<Stroke>.unmodifiable(replacement);
      _stampNewMasks(list, replacement);
    }
    return step;
  }

  /// 给「这一刀新挂上去的遮罩」盖上当前编辑序号。
  ///
  /// 用 identity 差集而不是按下标配对：[FreehandStroke.withErased] 只是把旧遮罩
  /// 原样搬过去、新的接在后面，配对关系没有承诺；但「旧遮罩的实例一定也在受害者
  /// 身上」是成立的（withErased 搬的就是同一批实例）。
  void _stampNewMasks(List<Stroke> victims, List<Stroke> replacement) {
    final Set<EraseCircle> known = Set<EraseCircle>.identity();
    for (final Stroke v in victims) {
      if (v is FreehandStroke) known.addAll(v.erased);
    }
    for (final Stroke r in replacement) {
      if (r is! FreehandStroke) continue;
      for (final EraseCircle m in r.erased) {
        if (known.contains(m)) continue;
        _maskEpoch[m] = _editEpoch;
      }
    }
  }

  /// [erase] 的逆运算（撤销一次擦除）。
  ///
  /// 调用约定：把 [undo] 的返回值原样喂进来。不是擦除的步在这里什么都不做 ——
  /// 普通步本来就是撤进 redo 就完事，所以传错也不会破坏栈。
  ///
  /// 还原顺序的算法：slots 的下标记的是**擦除后**那个栈里的位置，按升序回放，
  /// 并用 shift 累计「已经因为整步被擦光而多插了几次」。
  ///   * 部分擦除（partial）：擦除后原位留着的是「剩下的那一半」，替换它；
  ///   * 整步擦光：原步根本不在栈里，插回去。
  /// 升序 + shift 才能同时照顾「擦光了尾巴」和「擦光了一堆」这两种情况：
  /// 单纯倒序插入在栈被擦空之后会把所有下标都钳到 0，顺序就反了。
  /// 下标相同的两个 slot（一步被擦光、紧跟着下一步被部分擦）按擦除时的先后
  /// 处理，所以这里用的是稳定排序。
  ///
  /// 撤销擦除之后**不能再重做这次擦除**：标记被摘掉了。原因是 [redo] 只把步搬
  /// 回 undo 侧，它不会重跑擦除判定；标记若留在 redo 里，一次重做就会让标记与
  /// 笔迹同时存在于栈里，再撤一次就把同一批笔迹插两遍。少一个重做档位，
  /// 换一个永远不会失真的栈。
  void restoreErased(InkStep step) {
    if (step is! _ErasedStep) return;
    _redoSteps.remove(step);

    final List<_ErasedSlot> slots = List<_ErasedSlot>.of(step.slots);
    // List.sort 不保证稳定，而「同下标」时 full 必须先于 partial 处理，
    // 所以按 (index, 原始次序) 显式比较。
    final List<int> order = List<int>.generate(slots.length, (int i) => i)
      ..sort((int a, int b) {
        final int byIndex = slots[a].index.compareTo(slots[b].index);
        return byIndex != 0 ? byIndex : a.compareTo(b);
      });

    // 基线与撤销步先拼成一条可见链，再按槽位下标回放：slots 里记的就是这条链
    // 上的位置，分两段各自回放会让基线后面每一步都错位。
    final InkStep? base = _base;
    final List<InkStep> merged = <InkStep>[
      ?base,
      ..._undoSteps,
    ];

    int shift = 0;
    for (final int i in order) {
      final _ErasedSlot slot = slots[i];
      final List<Stroke> original = slot.original;
      final InkStep rebuilt = original.length == 1
          ? InkStep.single(original.first)
          : InkStep.composite(original);
      final int pos = slot.index + shift;
      if (slot.partial && pos < merged.length) {
        merged[pos] = rebuilt;
      } else {
        merged.insert(pos > merged.length ? merged.length : pos, rebuilt);
        shift++;
      }
    }

    // 基线永远只有 0 或 1 步、永远排在可见链最前面：这次擦除动到过它（有 inBase
    // 槽位）或它本来就在，那 merged[0] 就是它。其余全是撤销步。
    final bool hasBase = base != null || slots.any((_ErasedSlot s) => s.inBase);
    final int baseLen = hasBase && merged.isNotEmpty ? 1 : 0;
    _base = baseLen == 1 ? merged.first : null;
    _undoSteps
      ..clear()
      ..addAll(merged.skip(baseLen));
    if (_undoSteps.length > maxDepth) {
      _undoSteps.removeRange(0, _undoSteps.length - maxDepth);
    }
  }

  /// **烘焙**：把已经撤不回来的擦除遮罩合并进几何，返回烘焙掉了几片。
  ///
  /// 判据只有一条：**只有还落在撤销窗口里的遮罩才保持「遮罩」身份**。窗口按
  /// [keepDepth] 步编辑算（[InkHistory.maxDepth] 就是 200，调用方通常原样传进来）；
  /// 比它更早盖下的、以及来路不明的（从存档读进来的，撤销栈里根本没有它的步），
  /// 都合并进点列本身 —— 那些遮罩再也不可能被撤销掉，留着只是每次绘制多背一次
  /// 差集、撤销栈多背一批形状。
  ///
  /// 为什么烘焙安全：遮罩的效果是「从笔迹里减掉这些形状」，减法对并集可分配
  /// （先减 A 再减 B = 一次减 A∪B）。所以把旧遮罩变成点列形状、新遮罩继续挂着，
  /// 屏幕上的墨一个像素都不会变；撤销旧步骤仍然还原它自己那份槽位里的原始笔迹。
  ///
  /// 返回烘焙掉的遮罩片数。0 = 没有可烘焙的东西（此时栈里一个对象都没被换掉）。
  int bakeErased({required int keepDepth}) {
    assert(keepDepth >= 0, '撤销窗口不能为负');
    final int windowStart = _editEpoch - keepDepth;
    int baked = 0;

    // 逐条烘焙一个容器的可见内容。没改动时原样返回同一个 List ——
    // 调用方靠 identity 判断「这一步不用换」。
    List<Stroke> bakeList(List<Stroke> src) {
      List<Stroke>? out;
      for (int i = 0; i < src.length; i++) {
        final Stroke s = src[i];
        final (List<Stroke> pieces, int n) = _bakeStroke(s, windowStart);
        if (n == 0) {
          out?.add(s);
          continue;
        }
        baked += n;
        out ??= src.sublist(0, i);
        out.addAll(pieces);
      }
      return out ?? src;
    }

    void bakeStep(InkStep step, void Function(List<Stroke> next) put) {
      final List<Stroke> next = bakeList(step.strokes);
      if (identical(next, step.strokes)) return;
      put(next);
    }

    final InkStep? base = _base;
    if (base != null) {
      bakeStep(base, (List<Stroke> next) {
        _base = InkStep.composite(next);
      });
    }
    for (int i = 0; i < _undoSteps.length; i++) {
      final InkStep step = _undoSteps[i];
      bakeStep(step, (List<Stroke> next) {
        if (step is _ErasedStep) {
          // **原地换可见内容**：撤销栈认的是对象身份（restoreErased 要按同一个
          // 对象在 redo 里找到它），换一个新步进去，撤销擦除就成了空操作。
          step.replacement = List<Stroke>.unmodifiable(next);
        } else {
          _undoSteps[i] = InkStep.composite(next);
        }
      });
    }
    for (int i = 0; i < _redoSteps.length; i++) {
      final InkStep step = _redoSteps[i];
      bakeStep(step, (List<Stroke> next) {
        if (step is _ErasedStep) {
          step.replacement = List<Stroke>.unmodifiable(next);
        } else {
          _redoSteps[i] = InkStep.composite(next);
        }
      });
    }
    if (baked > 0) _pruneMaskEpoch();
    return baked;
  }

  /// 烘焙一条笔迹：窗口内的遮罩留下，其余合并进几何。
  (List<Stroke>, int) _bakeStroke(Stroke s, int windowStart) {
    if (s is! FreehandStroke || s.erased.isEmpty) return (<Stroke>[s], 0);
    final List<EraseCircle> keep = <EraseCircle>[];
    final List<EraseCircle> baked = <EraseCircle>[];
    for (final EraseCircle m in s.erased) {
      final int? at = _maskEpoch[m];
      if (at != null && at > windowStart) {
        keep.add(m);
      } else {
        baked.add(m);
      }
    }
    if (baked.isEmpty) return (<Stroke>[s], 0);
    final List<Stroke> pieces = bakeErasedMasks(s, baked);
    if (keep.isEmpty) return (pieces, baked.length);
    // 没被烘焙的遮罩继续挂在每一段上：它们还是「遮罩」，还要照旧剪掉。
    return (<Stroke>[
      for (final Stroke p in pieces)
        p is FreehandStroke ? p.withErased(keep) : p,
    ], baked.length);
  }

  /// 只保留还挂在可见笔迹上的印章：印章表不能跟着「擦了几次」无限长。
  void _pruneMaskEpoch() {
    if (_maskEpoch.isEmpty) return;
    final Set<EraseCircle> alive = Set<EraseCircle>.identity();
    void scan(Iterable<InkStep> steps) {
      for (final InkStep step in steps) {
        for (final Stroke s in step.strokes) {
          if (s is FreehandStroke) alive.addAll(s.erased);
        }
      }
    }

    final InkStep? base = _base;
    if (base != null) scan(<InkStep>[base]);
    scan(_undoSteps);
    scan(_redoSteps);
    _maskEpoch.removeWhere((EraseCircle m, int _) => !alive.contains(m));
  }

  /// 整批替换成 [strokes]：两套栈都清空，这批笔迹作为**基线**（不是一步编辑）。
  ///
  /// 为什么需要它：打开一本书时墨迹来自存档，不是用户一笔一笔画出来的。
  /// 当普通步骤推进栈里，用户按几下撤销就能撤到「刚载入」甚至「什么都没载入」，
  /// 而那些状态他从没见过；200 步上限还会把基线从栈尾挤掉（见 [_base]）。
  ///
  /// 空集合 = 载入了一本没有墨的书：基线清空，两套栈也清空。
  void resetTo(Iterable<Stroke> strokes) {
    final List<Stroke> list = strokes.toList();
    _base = list.isEmpty ? null : InkStep.composite(list);
    _undoSteps.clear();
    _redoSteps.clear();
    // 载入的墨不是用户这一会儿擦的：印章全部作废，它们都算「撤不回来」。
    _maskEpoch.clear();
  }

  /// 清空（宿主「清空本页墨迹」用）。基线也一起丢 —— 换书 / 关书之后它代表的
  /// 已经不是当前这本书的墨，留着只会串到下一本上去。
  void clear() {
    _base = null;
    _undoSteps.clear();
    _redoSteps.clear();
    _maskEpoch.clear();
  }
}

// ── 命中判定 ────────────────────────────────────────────────────────────────

/// 命中判定的最小集合：橡皮擦要用，宿主将来做「点一下选中一条批注」也用得上。
///
/// 判据刻意做得简单 —— 折线按**线段**近似（矩形 / 椭圆框只取对角那条边），
/// 不做曲线拟合。批注交互要的是「压到了没有」，不是数学上的精确距离。
abstract final class InkHit {
  /// 点到线段的最短距离（[a] == [b] 时退化成点到点）。
  static double pointToSegment(Offset p, Offset a, Offset b) {
    final double dx = b.dx - a.dx;
    final double dy = b.dy - a.dy;
    final double len2 = dx * dx + dy * dy;
    if (len2 == 0) return (p - a).distance;
    final double t = math.min(
      1.0,
      math.max(0.0, ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / len2),
    );
    final double qx = a.dx + dx * t;
    final double qy = a.dy + dy * t;
    return math.sqrt((p.dx - qx) * (p.dx - qx) + (p.dy - qy) * (p.dy - qy));
  }

  /// 线段到线段的最短距离；两条线段相交时为 0。
  static double segmentToSegment(Offset a1, Offset a2, Offset b1, Offset b2) {
    if (_crosses(a1, a2, b1, b2)) return 0;
    return math.min(
      math.min(pointToSegment(a1, b1, b2), pointToSegment(a2, b1, b2)),
      math.min(pointToSegment(b1, a1, a2), pointToSegment(b2, a1, a2)),
    );
  }

  /// 两串点是否靠得比 [tolerance] 更近（含相交）。单点按点到折线算。
  static bool pathsWithin(List<Offset> a, List<Offset> b, double tolerance) {
    final List<Offset> pa = a;
    final List<Offset> pb = b;
    if (pa.length == 1 && pb.length == 1) {
      return (pa.first - pb.first).distance <= tolerance;
    }
    for (int i = 0; i + 1 < pa.length; i++) {
      for (int j = 0; j + 1 < pb.length; j++) {
        if (segmentToSegment(pa[i], pa[i + 1], pb[j], pb[j + 1]) <= tolerance) {
          return true;
        }
      }
      if (pb.length == 1 &&
          pointToSegment(pb.first, pa[i], pa[i + 1]) <= tolerance) {
        return true;
      }
    }
    for (int j = 0; j + 1 < pb.length; j++) {
      if (pa.length == 1 &&
          pointToSegment(pa.first, pb[j], pb[j + 1]) <= tolerance) {
        return true;
      }
    }
    return false;
  }

  /// 两条线段是否真交叉（共线重叠不算，交给端点距离兜底）。
  static bool _crosses(Offset a1, Offset a2, Offset b1, Offset b2) {
    final double d1 = _side(b1, b2, a1);
    final double d2 = _side(b1, b2, a2);
    final double d3 = _side(a1, a2, b1);
    final double d4 = _side(a1, a2, b2);
    return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
        ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0));
  }

  static double _side(Offset o, Offset a, Offset b) =>
      (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);
}

// ── 橡皮擦 ──────────────────────────────────────────────────────────────────

/// 橡皮擦一次拖动扫过的路径（窗格局部坐标）。
///
/// 它不是 [Stroke]：橡皮擦不产墨迹，也永远不该进撤销栈。单独一个值类型，
/// 才不会有人把橡皮擦的路径当笔迹存下来。
final class EraserSweep {
  EraserSweep({required this.pane, this.page, this.bookKey = '',
      required List<Offset> points})
      : assert(pane >= 1, '窗格号 1 基（0 表示判不出窗格）'),
        assert(points.isNotEmpty, '橡皮擦至少要一个点'),
        _points = List<Offset>.unmodifiable(points);

  /// 扫过的窗格，1 基 —— 跨窗格的批注一律不擦。
  final int pane;

  /// 扫过的页号（0 基）。null = 不看页（连续流 / PDF，窗格已经唯一确定了范围）。
  ///
  /// 分页舞台必须带上它：那里每一页都是 pane 1，只按窗格判就会把别的页的墨
  /// 一起擦掉 —— 用户在第三页擦一下，第五页的笔记消失。
  final int? page;

  /// 扫过的书（笔记书键）。空串 = 不看书（单书老口径）。
  final String bookKey;

  final List<Offset> _points;

  List<Offset> get points => _points;

  Offset get start => _points.first;

  Offset get end => _points.last;

  Bounds get bounds => Bounds.fromPoints(_points);

  @override
  String toString() =>
      'EraserSweep(pane $pane${page == null ? '' : ', page $page'}, '
      '${_points.length} pts)';
}

/// 一次橡皮擦动作会擦掉 [candidates] 里的哪些批注。
///
/// 三种模式的判据各不相同，这是它们存在的意义：
///   * [EraserMode.stroke]：只认墨迹类工具（[InkTool.drawsInk]），且要求扫过的
///     路径与目标路径的最近距离不超过 [tolerance]；文字高亮 / 下划线不动。
///   * [EraserMode.block]：目标包围盒完全落在扫过矩形外扩 [tolerance] 之后的范围里。
///   * [EraserMode.through]：路径压到就算，**或者**包围盒与扫过矩形有交集 ——
///     后半句就是「穿透」：不分工具类别，把下层的高亮 / 框选批注一起带走。
///
/// 跨窗格永远不会被擦掉（[EraserSweep.pane] 与 [Stroke.pane] 不同的直接跳过）。
List<Stroke> eraserTargets({
  required EraserSweep sweep,
  required Iterable<Stroke> candidates,
  required EraserMode mode,
  double tolerance = 6,
  /// 不算「墨」的东西：截图留痕框是**笔记**的几何，橡皮一律不许碰它
  /// （用户 2026-11-06：『这个框已经是笔记类的了，它不会被橡皮擦除，也不是墨迹』）。
  bool Function(Stroke stroke)? skip,
}) {
  final Bounds rect = sweep.bounds;
  final List<Stroke> hit = <Stroke>[];
  for (final Stroke s in candidates) {
    if (skip != null && skip(s)) continue;
    if (s.pane != sweep.pane) continue;
    // 书也是范围的一部分：双书里两本书的页码会重合，只按 pane/page 判
    // 会把另一本的墨一起擦掉（与渲染过滤同一条判据，不能只修一边）。
    if (sweep.bookKey.isNotEmpty && s.bookKey.isNotEmpty &&
        s.bookKey != sweep.bookKey) {
      continue;
    }
    // 分页舞台：页也是范围的一部分。sweep 没带页就还是老口径（只看窗格）。
    if (sweep.page != null && s.page != sweep.page) continue;
    final bool touched;
    switch (mode) {
      case EraserMode.stroke:
        touched = s.tool.drawsInk &&
            InkHit.pathsWithin(sweep.points, s.points, tolerance);
      case EraserMode.block:
        touched = rect.inflate(tolerance).containsBounds(s.bounds);
      case EraserMode.through:
        touched = InkHit.pathsWithin(sweep.points, s.points, tolerance) ||
            rect.overlaps(s.bounds);
    }
    if (touched) hit.add(s);
  }
  return hit;
}


/// 点到线段的距离（布尔差的判定基础）。
double _distPointSegment(Offset p, Offset a, Offset b) {
  final double dx = b.dx - a.dx;
  final double dy = b.dy - a.dy;
  final double len2 = dx * dx + dy * dy;
  if (len2 <= 1e-9) return (p - a).distance;
  double t = ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / len2;
  t = t.clamp(0.0, 1.0);
  return (p - Offset(a.dx + dx * t, a.dy + dy * t)).distance;
}

/// 点到笔刷扫掠轨迹的最近距离。
double _distToSweep(Offset p, List<Offset> sweep) {
  if (sweep.isEmpty) return double.infinity;
  if (sweep.length == 1) return (p - sweep.first).distance;
  double best = double.infinity;
  for (int i = 0; i + 1 < sweep.length; i++) {
    final double d = _distPointSegment(p, sweep[i], sweep[i + 1]);
    if (d < best) best = d;
  }
  return best;
}

/// 在「留着」与「被擦掉」之间二分，逼近真实的切口点。
///
/// 20 次二分在 0.5~3pt 的段上能把误差压到 1e-5 量级，视觉上就是「整齐的切口」，
/// 而不是「跟着采样点走的锯齿」。
///
/// [cut] 是**唯一判据**（这个点会不会被擦掉）：扫掠擦与遮罩烘焙都编成同一个
/// 回调，于是两种擦法切出的是同一种边界 —— 同一语义只有一处实现。
///
/// 调用约定：[outside] 必须是**没被擦到**的那个采样点、[inside] 是被擦到的那个。
/// 反了也不会报错，但二分的不变式就崩了 —— 返回的会退化成原始采样点（切口重新
/// 跟着点距抖动，正是这层逼近当初要解决的问题）。
Offset _boundaryPoint(
  Offset outside,
  Offset inside,
  bool Function(Offset) cut,
) {
  Offset lo = outside;
  Offset hi = inside;
  for (int k = 0; k < 20; k++) {
    final Offset mid = Offset((lo.dx + hi.dx) / 2, (lo.dy + hi.dy) / 2);
    if (cut(mid)) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return lo;
}

/// **布尔差的核心实现**：把「[culled] 判为被擦掉」的段落从笔迹里去掉。
///
/// [sample] 是加密步长：[densifyIn] 覆盖到的段先插值到这个间距再判定 —— 手写点
/// 距可能远大于橡皮尺寸（一根直线只有两个端点），只按原点打掩码会「线穿过橡皮
/// 却没被擦掉」。null = 整条都加密（扫掠擦的老口径）。
/// [erased] 是留给片段的遮罩：只烘焙一部分遮罩时，剩下那些还要继续生效。
///
/// 返回值三种含义：[s] 一点没擦到（原样返回，调用方靠它判「没有改动」）、
/// 空表 = 整条擦光、多个 = 剩下的段（按原顺序）。
List<Stroke> _carveStroke(
  Stroke s, {
  required bool Function(Offset) culled,
  required double sample,
  Bounds? densifyIn,
  List<EraseCircle>? erased,
}) {
  final List<Offset> src = s.points;
  if (src.isEmpty) return <Stroke>[s];
  final List<double>? srcP = s.pressures;
  // 压力表必须**同长同序**地跟着点表一起加密：长度对不上时绘制会退回等宽
  // 路径，用户看到的就是「被擦过的笔迹变细」（上一版正是这个 bug）。
  final bool hasP = srcP != null && srcP.length == src.length;
  final List<Offset> pts;
  final List<double>? ptsP;
  if (!sample.isFinite || sample <= 0 || src.length < 2) {
    pts = src;
    ptsP = hasP ? srcP : null;
  } else {
    final List<Offset> dense = <Offset>[src.first];
    final List<double> denseP = <double>[];
    if (hasP) denseP.add(srcP.first);
    for (int i = 1; i < src.length; i++) {
      final Offset a = src[i - 1];
      final Offset b = src[i];
      final double d = (b - a).distance;
      // 只在掩码/扫掠范围附近加密：整条加密会把一条长直线的点数放大几十倍。
      final bool near =
          densifyIn == null || Bounds.fromCorners(a, b).overlaps(densifyIn);
      final int n = !near || d <= sample ? 1 : (d / sample).ceil();
      for (int k = 1; k <= n; k++) {
        final double t = k / n;
        dense.add(Offset.lerp(a, b, t)!);
        if (hasP) denseP.add(srcP[i - 1] + (srcP[i] - srcP[i - 1]) * t);
      }
    }
    pts = dense;
    ptsP = hasP ? denseP : null;
  }
  final List<bool> keep = <bool>[
    for (final Offset p in pts) !culled(p),
  ];
  if (!keep.contains(false)) {
    // 一点都没擦到：原样返回，调用方靠 identity 判「没有改动」。
    // erased 非 null 表示「片段要带这份遮罩」（烘焙会传空表来把遮罩摘掉）。
    if (erased == null) return <Stroke>[s];
    return <Stroke>[_inkPiece(s, src, hasP ? srcP : null, erased)];
  }
  if (!keep.contains(true)) return <Stroke>[];
  final List<Stroke> pieces = <Stroke>[];
  int i = 0;
  while (i < pts.length) {
    if (!keep[i]) {
      i++;
      continue;
    }
    int j = i;
    while (j < pts.length && keep[j]) {
      j++;
    }
    final List<Offset> seg = pts.sublist(i, j);
    final List<double>? segP =
        ptsP != null && ptsP.length == pts.length ? ptsP.sublist(i, j) : null;
    // **把切口挪到真正的几何边界上**（用户实测：擦过的边缘是锯齿状）。
    //
    // 掩码只按采样点判定 ⟹ 切口落在「最后一个被留住的采样点」上，边界随点距
    // 抖动，看起来就是毛毛的锯齿。这里在切口两端做二分逼近，让切口落在掩码
    // 与笔迹的真实交点上，与采样密度无关。压力表同长同序地跟着加两点。
    final List<Offset> cutSeg = <Offset>[]..addAll(seg);
    final List<double>? cutP = segP == null ? null : List<double>.of(segP);
    if (i > 0) {
      // pts[i] 是保留下来的那头，pts[i-1] 是被擦掉的那头。
      cutSeg.insert(0, _boundaryPoint(pts[i], pts[i - 1], culled));
      cutP?.insert(0, segP!.first);
    }
    if (j < pts.length) {
      // 同上：pts[j-1] 保留、pts[j] 被擦。
      cutSeg.add(_boundaryPoint(pts[j - 1], pts[j], culled));
      cutP?.add(segP!.last);
    }
    if (cutSeg.length >= 2) {
      pieces.add(_inkPiece(s, cutSeg, cutP, erased ?? const <EraseCircle>[]));
    }
    i = j;
  }
  return pieces;
}

/// 由原笔迹的属性 + 新的点列造一条片段（窗格/页/书/颜色/线宽全部继承）。
FreehandStroke _inkPiece(
  Stroke s,
  List<Offset> points,
  List<double>? pressures,
  List<EraseCircle> erased,
) =>
    FreehandStroke(
      tool: s.tool,
      pane: s.pane,
      page: s.page,
      bookKey: s.bookKey,
      color: s.color,
      width: s.width,
      brushId: s.brushId,
      points: points,
      pressures: pressures,
      erased: erased,
    );

/// **布尔差（扫掠圆）**：把一条笔迹里「被笔刷扫过的部分」整段去掉，剩下没扫到的段。
///
/// 这就是用户说的「按块擦 = 从笔迹中除去橡皮光标走过的轨迹」：橡皮是一个
/// 半径 = 笔刷尺寸的圆，沿拖动轨迹扫过，扫到哪段就掉哪段（不是整条消失，
/// 也不是拖矩形框选）。橡皮**不看压感** —— 半径就是当前笔刷尺寸，与笔画
/// 自身的压力无关。
///
/// 判据与切割都在 [_carveStroke] 里（与遮罩烘焙同一份实现），这里只负责把
/// 「扫掠圆」编成那个判据。
List<Stroke> subtractSweep(
  Stroke s, {
  required List<Offset> sweep,
  required double radius,
}) =>
    _carveStroke(
      s,
      culled: (Offset p) => _distToSweep(p, sweep) <= radius,
      sample: radius * 0.5,
    );

/// **烘焙**：把一批擦除遮罩合并进几何，返回挖掉它们之后剩下的片段。
///
/// 什么时候用：遮罩已经撤不回来了（掉出撤销窗口 / 从存档读进来的）。一直挂着
/// 它们，每次绘制都要多做一次差集，撤销栈里也一直背着这些形状；烘焙之后切口
/// 成为点列本身的形状，视觉结果不变，遮罩可以丢掉。
///
/// 形状判据只有 [EraseCircle.containsPoint] 一处（与渲染层同一个圆角矩形），
/// 布尔差只有 [_carveStroke] 一处（与扫掠擦同一份实现）。
List<Stroke> bakeErasedMasks(Stroke s, List<EraseCircle> masks) {
  if (s is! FreehandStroke || masks.isEmpty) return <Stroke>[s];
  // 加密步长跟着最小的那片遮罩走：太大判漏切口，太小在纸上撒一堆点。
  double minSide = double.infinity;
  double left = double.infinity;
  double top = double.infinity;
  double right = -double.infinity;
  double bottom = -double.infinity;
  for (final EraseCircle m in masks) {
    final double side = math.min(m.halfW, m.halfH);
    if (side > 0 && side < minSide) minSide = side;
    final Rect box = m.bounds;
    left = math.min(left, box.left);
    top = math.min(top, box.top);
    right = math.max(right, box.right);
    bottom = math.max(bottom, box.bottom);
  }
  final double sample =
      (minSide.isFinite ? minSide * 0.5 : 2.0).clamp(0.5, 8.0).toDouble();
  final Bounds dirty = Bounds(left: left, top: top, right: right, bottom: bottom)
      .inflate(sample);
  return _carveStroke(
    s,
    culled: (Offset p) {
      for (final EraseCircle m in masks) {
        if (m.containsPoint(p)) return true;
      }
      return false;
    },
    sample: sample,
    densifyIn: dirty,
    erased: const <EraseCircle>[],
  );
}
// ── 序列化 ──────────────────────────────────────────────────────────────────

/// 笔迹 ↔ JSON 的编解码（形状见 docs/PLAN-notes-tool-v1.md 第 3.4 节）。
///
/// 为什么编解码住在模型层、而不是落盘层（reader/ink/ink_store.dart）：形状只由
/// [Stroke] 自己决定，后端换成文件 / 数据库 / 云盘都得一字不差地复用同一份。
/// 放进某个后端里，第二个后端就会照抄一份，然后两份迟早不一致 —— 表现是
/// 「同一份墨，从这个入口打开有，从那个入口打开没了」。
///
/// 形状：
///     { "v": 1, "pages": { "3": [ stroke, ... ] } }
///     stroke = { "t": "pen", "k": "free" | "shape", "pn": 2, "pg": 3,
///                "c": ARGB 整数, "w": 线宽, "pts": [[x, y] 或 [x, y, 压力], ...],
///                "e": [[x, y, 半宽, 半高, 圆角], ...] }
///     后四个键都是可选的（有值才写）。
/// 三条硬规则：
/// 1. c / w / pg **只在有值时写**。跟随主题的笔迹写死颜色，切主题就不变色了 ——
///    那正是上一轮刚修掉的 bug。
/// 2. 压力（pts 的第三个数字）**只在 pressures 与 points 等长时**写，否则一个都不写；
///    解码回来 pressures 必须还是 null。理由见 [Stroke.pressures]：null 与「全 1.0」
///    必须在绘制上走同一条老路，否则所有既有笔迹的观感都会变。
/// 3. pg 为 null 的笔迹**不进 pages 分组**：那是连续流 / PDF 那条渲染路径的墨，
///    pane 已经说清它在哪，硬塞一个页号等于把它挂到别的页上去。
///
/// 读坏（未知工具名 / 未知 k / 点数不够 / 类型不对）一律**跳过这一条**：
/// 一条读不出来的笔迹不该让整页、整本书的墨一起消失。
abstract final class InkCodec {
  /// 存档结构版本。
  ///
  /// v1 = **整页遮罩**时代的墨迹：一条笔迹的 `e` 描述的是「整页上挖掉哪块」。
  /// v2 = 现在这份：`e` 是**这条笔迹自己**的局部切除形状（clipper2 差集用）。
  ///
  /// 两者的**字段形状一模一样**（都是 5 元组），所以「这句 e 是哪一代写下的」
  /// 只能靠顶层 v 判：v1 且带 e 的存档一律走「备份 + 清空」那条路
  /// （[legacyEraseStrokeCount] + `InkStore.load`）。用户裁定：不写转换代码。
  static const int version = 2;

  /// 还读得动的旧版本号。字段形状与 [version] 相同，只是 `e` 的语义不同；
  /// 没有 `e` 的 v1 存档按当前语义解出来与当年一模一样，所以照旧读。
  static const int legacyVersion = 1;

  /// k 的两个取值：自由折线 / 两点形状。
  static const String kindFree = 'free';
  static const String kindShape = 'shape';

  /// 一条笔迹 → JSON 对象。
  static Map<String, Object?> encodeStroke(Stroke s) {
    final Map<String, Object?> out = <String, Object?>{
      't': s.tool.name,
      'k': s is ShapeStroke ? kindShape : kindFree,
      'pn': s.pane,
    };
    // 只有分页那条路的墨才有页号；null 不写（写进去解回来还是 null，白占字节）。
    final int? page = s.page;
    if (page != null) out['pg'] = page;
    // 颜色 / 线宽只在显式覆盖时写：写死颜色 = 切主题不变色。
    final Color? color = s.color;
    if (color != null) out['c'] = color.toARGB32();
    final double? width = s.width;
    if (width != null) out['w'] = width;
    // 橡皮轨迹与图层号：默认值不写（老档缺键 = 普通墨迹 / 图层 0）。
    if (s is FreehandStroke && s.isEraserTrace) out['pz'] = 1;
    if (s is FreehandStroke && s.layer != 0) out['l'] = s.layer;
    if (s.brushId != 0) out['b'] = s.brushId;
    // 擦除遮罩：只在被擦过时写（旧存档没有这个键 = 没擦过，天然兼容）。
    if (s is FreehandStroke && s.erased.isNotEmpty) {
      out['e'] = <List<double>>[
        for (final EraseCircle e in s.erased)
          <double>[e.center.dx, e.center.dy, e.halfW, e.halfH, e.corner],
      ];
    }
    // 橡皮轨迹：一次拖动一条。旧存档没有这个键 ⟹ 天然兼容。
    if (s is FreehandStroke && s.traces.isNotEmpty) {
      out['et'] = <Map<String, Object?>>[
        for (final EraseTrace t in s.traces) t.toJson(),
      ];
    }
    out['pts'] = _encodePoints(s);
    return out;
  }

  /// 点列 → [[x, y], ...] 或 [[x, y, 压力], ...]。
  ///
  /// 压力长度与点数不等就**一项都不写**：半个压力列表解回来只能靠猜，猜出来的值
  /// 会改变绘制结果 —— 宁可整条当没有压感，走和以前一模一样的老路。
  static List<List<num>> _encodePoints(Stroke s) {
    final List<Offset> points = s.points;
    final List<double>? pressures = s.pressures;
    final bool withPressure =
        pressures != null && pressures.length == points.length;
    return <List<num>>[
      for (int i = 0; i < points.length; i++)
        if (withPressure)
          <num>[points[i].dx, points[i].dy, pressures[i]]
        else
          <num>[points[i].dx, points[i].dy],
    ];
  }

  /// JSON → 一条笔迹。读不出来返回 null（调用方跳过这一条，别抛）。
  ///
  /// [groupPage] 是它在 pages 分组里的页号：分组键是权威 —— 真出现「分组里有它、
  /// 但 pg 没写」的存档（手写 JSON / 老版本写的），按分组页号认；解成 null 的话，
  /// 下次保存它就会掉出所有分组，静静消失。
  static Stroke? decodeStroke(Object? raw, {int? groupPage}) {
    if (raw is! Map) return null;

    final Object? name = raw['t'];
    if (name is! String) return null;
    final InkTool? tool = _toolByName(name);
    if (tool == null) return null;

    final Object? pane = raw['pn'];
    if (pane is! int || pane < 1) return null; // 窗格号 1 基（0 = 判不出窗格）

    int? page;
    final Object? rawPage = raw['pg'];
    if (rawPage != null) {
      if (rawPage is! int || rawPage < 0) return null;
      page = rawPage;
    } else {
      page = groupPage;
    }

    Color? color;
    final Object? rawColor = raw['c'];
    if (rawColor != null) {
      if (rawColor is! int) return null;
      // 只认 32 位：存档里出现更大的数说明写入端已经坏了，截到 ARGB 再画。
      color = Color(rawColor & 0xFFFFFFFF);
    }

    double? width;
    final Object? rawWidth = raw['w'];
    if (rawWidth != null) {
      if (rawWidth is! num) return null;
      width = rawWidth.toDouble();
    }

    final Object? kind = raw['k'];
    if (kind != kindFree && kind != kindShape) return null;
    final bool shape = kind == kindShape;

    final Object? rawPts = raw['pts'];
    if (rawPts is! List) return null;
    final (List<Offset>, List<double>?)? decoded =
        _decodePoints(rawPts, shape: shape);
    if (decoded == null) return null;

    // 构造器的 assert 只在 debug 生效；release 里坏数据会造出一条根本画不出来的
    // 笔迹（两点形状却配了个不产形状的工具）。所以在解码处按同一条规则拦掉。
    if (shape ? !tool.isTwoPointShape : tool.kind == InkToolKind.content) {
      return null;
    }

    final List<Offset> points = decoded.$1;
    if (shape) {
      return ShapeStroke(
        tool: tool,
        pane: pane,
        page: page,
        color: color,
        width: width,
        start: points.first,
        end: points.last,
      );
    }
    return FreehandStroke(
      tool: tool,
      pane: pane,
      page: page,
      color: color,
      width: width,
      pressures: decoded.$2,
      brushId: (raw['b'] as num?)?.toInt() ?? 0,
      points: points,
      erased: _decodeErase(raw['e']),
      traces: <EraseTrace>[
        for (final Object? t in (raw['et'] as List<Object?>? ?? const <Object?>[]))
          EraseTrace.fromJson(t as Map<String, Object?>),
      ],
      isEraserTrace: raw['pz'] == 1,
      layer: (raw['l'] as int?) ?? 0,
    );
  }

  /// 解擦除遮罩。形状不对的项直接跳过 —— 一条坏数据不该让整页墨丢失。
  static List<EraseCircle> _decodeErase(Object? raw) {
    if (raw is! List) return const <EraseCircle>[];
    final List<EraseCircle> out = <EraseCircle>[];
    for (final Object? item in raw) {
      if (item is! List || item.length < 3) continue;
      final Object? x = item[0];
      final Object? y = item[1];
      final Object? r = item[2];
      if (x is! num || y is! num || r is! num) continue;
      final double radius = r.toDouble();
      if (!radius.isFinite || radius <= 0) continue;
      // 5 元组是方形橡皮之后的新形状；3 元组是圆时代的老存档，按圆解回，
      // 否则每条老笔迹的切口都会从圆变成方块 —— 那是改了已有存档的外观。
      double? halfH;
      double? corner;
      if (item.length >= 5) {
        final Object? rawH = item[3];
        final Object? rawC = item[4];
        if (rawH is! num || rawC is! num) continue;
        final double h = rawH.toDouble();
        final double k = rawC.toDouble();
        if (!h.isFinite || h <= 0) continue;
        if (!k.isFinite || k < 0) continue;
        halfH = h;
        corner = k;
      }
      out.add(EraseCircle(
        Offset(x.toDouble(), y.toDouble()),
        radius,
        halfH: halfH,
        corner: corner,
      ));
    }
    return out;
  }

  /// 解点列，返回 (点, 压力)。null = 这一条读不出来。
  ///
  /// 形状固定两点、自由折线至少两点：单点笔迹本来就不该存在（墨层的落笔逻辑会
  /// 把它丢掉），存档里出现它只说明数据坏了。
  static (List<Offset>, List<double>?)? _decodePoints(
    List<Object?> raw, {
    required bool shape,
  }) {
    if (shape) {
      if (raw.length != 2) return null;
    } else if (raw.length < 2) {
      return null;
    }
    final List<Offset> points = <Offset>[];
    final List<double> pressures = <double>[];
    bool everyHasPressure = true;
    for (final Object? item in raw) {
      if (item is! List || item.length < 2 || item.length > 3) return null;
      final Object? x = item[0];
      final Object? y = item[1];
      if (x is! num || y is! num) return null;
      points.add(Offset(x.toDouble(), y.toDouble()));
      if (item.length == 3) {
        final Object? p = item[2];
        if (p is! num) return null;
        pressures.add(p.toDouble());
      } else {
        everyHasPressure = false;
      }
    }
    // 只要有一个点没带压力就整条不要压力：等长是硬要求（见 Stroke.pressures）。
    return (points, everyHasPressure ? pressures : null);
  }

  /// 按页分组（页内保持落笔先后）。page == null 的笔迹**不属于任何一页**。
  static Map<int, List<Stroke>> groupByPage(Iterable<Stroke> strokes) {
    final Map<int, List<Stroke>> byPage = <int, List<Stroke>>{};
    for (final Stroke s in strokes) {
      final int? page = s.page;
      if (page == null) continue;
      byPage.putIfAbsent(page, () => <Stroke>[]).add(s);
    }
    return byPage;
  }

  /// 插图旁挂通道：一批 [ImageElement] → JSON map 列表（空表 → 空表）。
  ///
  /// 为什么不塞进 strokes：ImageElement 不是 Stroke（ink/image_stroke.dart 文件头
  /// 写了 sealed 的原因），硬进 pages 会让每个 `s is FreehandStroke` 分支多一处空转。
  /// 字段形状直接用 [encodeImageElement]，一个字节都不改 —— 与 InkCodec 同族短键 map。
  static List<Map<String, Object?>> encodeImages(List<ImageElement> images) =>
      <Map<String, Object?>>[
        for (final ImageElement e in images) encodeImageElement(e),
      ];

  /// 存档顶层 `imgs` 的值 → 插图列表。
  ///
  /// 缺键 / null / 不是表 ⟹ 空表：**老存档没有这个键，照常打开**（与 `e`/`et`
  /// 同一套兼容规矩）。坏一条只跳一条，与 [decodeStroke] 完全一致 —— 一条读不出
  /// 来的插图不该让整本书打不开。
  ///
  /// 身份字段用 map 自己的 pn/pg/bk：InkCodec 场景没有外部容器权威
  /// （page_file 那条路才有分组键），所以 [decodeImageElement] 的三个参数就从
  /// map 里取；取不出合法值（pn < 1 / pg < 0 / bk 非字符串）按坏条目跳过。
  static List<ImageElement> decodeImages(Object? raw) {
    if (raw is! List) return const <ImageElement>[];
    final List<ImageElement> out = <ImageElement>[];
    for (final Object? item in raw) {
      if (item is! Map) continue;
      final Object? pane = item['pn'];
      final Object? page = item['pg'];
      final Object? book = item['bk'];
      if (pane is! int || pane < 1) continue;
      if (page is! int || page < 0) continue;
      if (book is! String) continue;
      final ImageElement? e =
          decodeImageElement(item, page: page, bookKey: book, pane: pane);
      if (e != null) out.add(e);
    }
    return out;
  }

  /// 一批笔迹 → 存档 JSON（页号升序，写出来的键稳定，diff 和排查都好看）。
  ///
  /// [images] 是这本书的插图（旁挂 `imgs`）；默认空表，所以现有调用点一个字都不必改。
  static Map<String, Object?> encodePages(Iterable<Stroke> strokes,
      {List<ImageElement> images = const <ImageElement>[]}) {
    final Map<int, List<Stroke>> byPage = groupByPage(strokes);
    final List<int> pages = byPage.keys.toList()..sort();
    final Map<String, Object?> out = <String, Object?>{
      'v': version,
      'pages': <String, Object?>{
        for (final int page in pages)
          '$page': <Object?>[
            for (final Stroke s in byPage[page]!) encodeStroke(s),
          ],
      },
    };
    // `imgs` 只在非空时写：缺键 = 没有插图，于是「没有插图的存档」字节形状与
    // 改动前一模一样，老读取端也不会因为多一个空数组而变样。
    if (images.isNotEmpty) out['imgs'] = encodeImages(images);
    return out;
  }

  /// 一份**旧语义存档**里挂着擦除形状的笔迹条数（[legacyVersion] 且 `e` 非空）。
  ///
  /// 非 0 ⟹ 这份存档不能用：v1 的 `e` 是「整页挖洞」的形状，按现在的「只切
  /// 自己」去画会得到**不一样的墨**（该擦的地方冒出墨、新写的笔迹被吃掉）。
  /// 与其猜一份半对半错的墨，不如备份原文 + 清空（用户裁定：不写转换代码）。
  static int legacyEraseStrokeCount(Object? raw) {
    if (raw is! Map) return 0;
    if (raw['v'] != legacyVersion) return 0;
    final Object? pages = raw['pages'];
    if (pages is! Map) return 0;
    int n = 0;
    for (final Object? list in pages.values) {
      if (list is! List) continue;
      for (final Object? item in list) {
        if (item is! Map) continue;
        final Object? e = item['e'];
        if (e is List && e.isNotEmpty) n++;
      }
    }
    return n;
  }

  /// 存档 JSON → 全部笔迹（页号升序，页内保持存档顺序）。
  ///
  /// v 缺失或不认识 → 空表：宁可当作这本还没存过墨，也不要按一个未来版本去硬解
  /// 字段 —— 解出来的是半对半错的墨，比没有更糟（用户会以为笔迹丢了，然后拿
  /// 这份半成品覆盖掉原档）。
  static List<Stroke> decodePages(Object? raw) {
    if (raw is! Map) return const <Stroke>[];
    final Object? v = raw['v'];
    if (v is! int || (v != version && v != legacyVersion)) {
      return const <Stroke>[];
    }
    final Object? pages = raw['pages'];
    if (pages is! Map) return const <Stroke>[];

    final List<int> keys = <int>[];
    for (final Object? k in pages.keys) {
      if (k is! String) continue;
      final int? page = int.tryParse(k);
      if (page == null || page < 0) continue; // 坏页键：整页跳过
      keys.add(page);
    }
    keys.sort();

    final List<Stroke> out = <Stroke>[];
    for (final int page in keys) {
      final Object? list = pages['$page'];
      if (list is! List) continue;
      for (final Object? item in list) {
        // 单条读不出来只丢这一条，同页其它笔迹照旧留下。
        final Stroke? s = decodeStroke(item, groupPage: page);
        if (s != null) out.add(s);
      }
    }
    return out;
  }

  /// 名字 → 工具。不用 InkTool.values.byName：它对未知名字**抛异常**，而这里要的
  /// 是「认不出来就当没有」—— 一条坏笔迹不该炸掉整页、整本书。
  static InkTool? _toolByName(String name) {
    for (final InkTool t in InkTool.values) {
      if (t.name == name) return t;
    }
    return null;
  }
}
