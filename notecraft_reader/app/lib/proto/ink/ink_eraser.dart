import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'ink_contract.dart';

/// 橡皮擦的四档行为。
///
/// 用户原话（m01296）：「擦掉整笔+布尔运算一个圆形尺寸的笔迹（按橡皮刷笔刷大小判断）
/// +穿透布尔运算（这是为了下一步开发多图层笔迹系统准备的）+擦除所有布尔运算
/// （也就是说这个橡皮擦会把所有碰到的笔记全部擦除，包括高亮、框选笔记等）」。
///
/// 拆成两个**正交**维度，四档只是四个预设：
///   * 深度：[EraserDepth] —— 整笔删 / 圆形裁剪
///   * 穿透：[EraserReach] —— 本层 / 跨层 / 跨类型
///
/// 为什么拆而不是一个枚举四个分支：判据（几何）与范围（数据）是两件事。
/// 档 3 与档 2 现在跑起来完全一样（只有一层），差别全在将来的遍历范围 ——
/// 如果写在一个 switch 里，接多层时要改判据；拆开后只改遍历。
enum EraserDepth {
  /// 碰到就整条删。不裁剪。最不容易擦坏字。
  whole,

  /// 按橡皮直径做圆形布尔裁剪，一笔可能被擦成两段。
  crop,
}

enum EraserReach {
  /// 只擦当前页当前层。
  currentLayer,

  /// 穿透所有图层（多图层笔迹系统就位后才真正有区别）。
  allLayers,

  /// 穿透所有对象类型：笔迹 + 摘录 + 高亮。
  allKinds,
}

enum EraserMode {
  /// 档 1。
  wholeStroke,

  /// 档 2。
  cropCurrentLayer,

  /// 档 3。
  cropAllLayers,

  /// 档 4。
  cropAllKinds,
}

extension EraserModeX on EraserMode {
  EraserDepth get depth =>
      this == EraserMode.wholeStroke ? EraserDepth.whole : EraserDepth.crop;

  EraserReach get reach => switch (this) {
        EraserMode.wholeStroke => EraserReach.currentLayer,
        EraserMode.cropCurrentLayer => EraserReach.currentLayer,
        EraserMode.cropAllLayers => EraserReach.allLayers,
        EraserMode.cropAllKinds => EraserReach.allKinds,
      };

  /// 这一档要不要擦摘录。只有档 4 要。
  bool get touchesExcerpts => reach == EraserReach.allKinds;

  String get label => switch (this) {
        EraserMode.wholeStroke => '整笔',
        EraserMode.cropCurrentLayer => '裁剪',
        EraserMode.cropAllLayers => '穿透',
        EraserMode.cropAllKinds => '全擦',
      };
}

/// 橡皮扫过的一段轨迹：一串圆心 + 一个半径。
///
/// **判定必须是「胶囊链」而不是「一串孤立的圆」。**
/// 指针事件是离散的：快速拖动时相邻两点的间距可能是 20-40px，而橡皮直径只有 12px，
/// 于是两个圆之间留出十几像素的缝，从缝里穿过去的笔迹一点都没擦到 ——
/// 用户看到的是「擦不掉」。这是橡皮擦最常见的 bug，也是最难复现的那个（慢慢擦就没事）。
/// 所以判据是「点到线段距离」，线段是相邻两个圆心连起来的。
class EraserSweep {
  EraserSweep({required List<Offset> centers, required this.radius})
      : assert(radius > 0, '橡皮半径必须 > 0'),
        centers = List<Offset>.unmodifiable(centers) {
    if (centers.isEmpty) return;
    double l = centers.first.dx, t = centers.first.dy;
    double r = l, b = t;
    for (final Offset c in centers) {
      if (c.dx < l) l = c.dx;
      if (c.dy < t) t = c.dy;
      if (c.dx > r) r = c.dx;
      if (c.dy > b) b = c.dy;
    }
    _bounds = Rect.fromLTRB(l - radius, t - radius, r + radius, b + radius);
  }

  final List<Offset> centers;
  final double radius;

  late final Rect _bounds;

  /// 扫过区域的包围盒（已外扩半径）。用来快速排除不可能被擦到的笔迹 ——
  /// 一笔 2000 点、sweep 100 点，不排除的话一次擦除要算 20 万次距离。
  Rect get bounds => _bounds;

  bool get isEmpty => centers.isEmpty;

  /// 某个点是否被扫过。
  bool covers(Offset p) {
    if (centers.isEmpty) return false;
    if (!_bounds.contains(p)) return false;
    if (centers.length == 1) return (p - centers.first).distance <= radius;
    for (int i = 1; i < centers.length; i++) {
      if (_distToSegment(p, centers[i - 1], centers[i]) <= radius) return true;
    }
    return false;
  }

  static double _distToSegment(Offset p, Offset a, Offset b) {
    final double abx = b.dx - a.dx;
    final double aby = b.dy - a.dy;
    final double l2 = abx * abx + aby * aby;
    if (l2 <= 0) return (p - a).distance;
    double u = ((p.dx - a.dx) * abx + (p.dy - a.dy) * aby) / l2;
    if (u < 0) u = 0;
    if (u > 1) u = 1;
    final double dx = p.dx - (a.dx + u * abx);
    final double dy = p.dy - (a.dy + u * aby);
    return math.sqrt(dx * dx + dy * dy);
  }
}

/// 一次擦除的结果。
class EraseResult {
  EraseResult({
    List<InkStroke>? removed,
    List<int>? removedIndices,
    List<InkStroke>? added,
    List<String>? erasedExcerptIds,
  })  : removed = removed ?? <InkStroke>[],
        removedIndices = removedIndices ?? <int>[],
        added = added ?? <InkStroke>[],
        erasedExcerptIds = erasedExcerptIds ?? <String>[];

  /// 被整条删掉的原始笔迹。
  final List<InkStroke> removed;

  /// 与 [removed] 一一对应的原始下标。
  ///
  /// 撤销必须按这个下标插回去，**不能按 createdAt 重排**：同一批笔迹的 createdAt
  /// 常常完全相同（同一次导入、同一毫秒落笔），而 Dart 的 `List.sort` 不稳定 ——
  /// 重排会把用户的笔迹顺序打乱，看起来像「撤销之后笔迹跳了位置」。
  final List<int> removedIndices;

  /// 裁剪后新产生的段（整笔删时为空）。
  final List<InkStroke> added;

  /// 被擦掉的摘录 id。
  final List<String> erasedExcerptIds;

  /// 净减少的笔数。裁剪成两段时是 -1，擦成三段时是 -2。
  int get netChange => added.length - removed.length;

  bool get isEmpty =>
      removed.isEmpty && added.isEmpty && erasedExcerptIds.isEmpty;

  /// 撤销用：把这次擦除造成的改动还原成「要放回去的笔迹」。
  List<InkStroke> get restoreList => removed;
}

/// 橡皮的几何判据。纯函数，不碰存储 —— 存储的改动由调用方做。
abstract final class Eraser {
  /// 整笔是否被扫到。判据是「笔迹中线进圈」——
  /// 点流本来就是描边的中心线，所以这在视觉上等价于「笔迹进圈」。
  static bool hitsWhole(InkStroke stroke, EraserSweep sweep) {
    if (sweep.isEmpty) return false;
    if (!sweep.bounds.overlaps(_strokeBounds(stroke))) return false;
    for (final InkPoint p in stroke.points) {
      if (sweep.covers(p.offset)) return true;
    }
    return false;
  }

  /// 圆形布尔裁剪。返回 0..N 段。
  ///
  /// 两个必须做对的细节：
  ///
  /// 1. **断口要在边界上插值，不能直接删点。** 只删掉落在圆内的点，剩下两段的端点
  ///    会隔着整条橡皮擦的距离，重画时那段是直的 —— 看起来像凭空多了一笔。
  ///    所以 in/out 转换的那条边上要二分找到边界点插进去。
  ///
  /// 2. **插值点的压力也要插值。** 不插的话断口处线宽会突然跳，写粗笔时很明显。
  static List<List<InkPoint>> crop(InkStroke stroke, EraserSweep sweep) {
    final List<InkPoint> raw = stroke.points;
    if (raw.isEmpty || sweep.isEmpty) return <List<InkPoint>>[raw];
    if (!sweep.bounds.overlaps(_strokeBounds(stroke))) {
      return <List<InkPoint>>[raw];
    }

    final List<InkPoint> pts = _densifyCrossings(raw, sweep);

    // 单点笔迹：在圈里就整条没了，不在就原样。
    if (pts.length == 1) {
      return sweep.covers(pts.first.offset)
          ? const <List<InkPoint>>[]
          : <List<InkPoint>>[pts];
    }

    final List<List<InkPoint>> out = <List<InkPoint>>[];
    List<InkPoint>? cur;

    for (int i = 0; i < pts.length; i++) {
      final bool inside = sweep.covers(pts[i].offset);

      if (!inside) {
        if (cur == null) {
          cur = <InkPoint>[];
          // 从「在内」转「在外」：在 (i-1, i) 上找边界，插入一个贴边的起点。
          if (i > 0) {
            final InkPoint? edge = _boundary(pts[i - 1], pts[i], sweep);
            if (edge != null) cur.add(edge);
          }
        }
        cur.add(pts[i]);
      } else {
        if (cur != null) {
          // 从「在外」转「在内」：在 (i-1, i) 上找边界，作为这一段的收尾。
          final InkPoint? edge = _boundary(pts[i], pts[i - 1], sweep);
          if (edge != null) cur.add(edge);
          if (cur.length >= 2) out.add(cur);
          cur = null;
        }
      }
    }
    if (cur != null && cur.length >= 2) out.add(cur);

    return out;
  }

  /// 对「线段穿过扫过区域、但两端点都在区域外」的线段先加密。
  ///
  /// 为什么必须有这一步：抽稀之后的笔迹可以只有 2 个点（一条直线就压成两端）。
  /// 橡皮从中间穿过时，两个端点都 `covers == false` —— 只按顶点判定的话一个点都擦不到，
  /// 用户看到的是「橡皮从笔迹上划过去，什么都没发生」。
  ///
  /// 只加密「包围盒与扫过区域相交」的线段，所以没碰到橡皮的笔迹一个点都不变。
  static List<InkPoint> _densifyCrossings(List<InkPoint> pts, EraserSweep sweep) {
    if (pts.length < 2) return pts;
    final double step = math.max(0.5, sweep.radius / 2);
    final Rect inflated = sweep.bounds;
    List<InkPoint>? out;

    for (int i = 1; i < pts.length; i++) {
      final InkPoint a = pts[i - 1];
      final InkPoint b = pts[i];
      final Rect segBox = Rect.fromLTRB(
        math.min(a.x, b.x),
        math.min(a.y, b.y),
        math.max(a.x, b.x),
        math.max(a.y, b.y),
      );
      final bool crosses = inflated.overlaps(segBox);

      if (!crosses) {
        out?.add(b);
        continue;
      }

      // 这一段的包围盒碰到扫过区域：按 step 加密。
      out ??= <InkPoint>[pts[0]];
      final double len = (b.offset - a.offset).distance;
      final int n = math.max(1, (len / step).ceil());
      for (int k = 1; k <= n; k++) {
        final double t = k / n;
        out.add(InkPoint(
          x: a.x + (b.x - a.x) * t,
          y: a.y + (b.y - a.y) * t,
          pressure: a.pressure + (b.pressure - a.pressure) * t,
          t: a.t + ((b.t - a.t) * t).round(),
          tilt: a.tilt,
          azimuth: a.azimuth,
        ));
      }
    }
    return out ?? pts;
  }

  /// 在 [inside] -> [outside] 之间二分找「刚离开扫过区域」的那个点。
  /// 6 次二分 = 1/64 精度；橡皮直径 12px 时误差 0.2px，看不出来。
  static InkPoint? _boundary(InkPoint inside, InkPoint outside, EraserSweep sweep) {
    if (!sweep.covers(inside.offset) || sweep.covers(outside.offset)) return null;
    double lo = 0; // t=0 在内
    double hi = 1; // t=1 在外
    for (int k = 0; k < 6; k++) {
      final double mid = (lo + hi) / 2;
      final Offset p = Offset(
        inside.x + (outside.x - inside.x) * mid,
        inside.y + (outside.y - inside.y) * mid,
      );
      if (sweep.covers(p)) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final double t = hi;
    return InkPoint(
      x: inside.x + (outside.x - inside.x) * t,
      y: inside.y + (outside.y - inside.y) * t,
      pressure: inside.pressure + (outside.pressure - inside.pressure) * t,
      t: inside.t,
      // 倾斜是姿势不是位置，边界点上不该插值 —— 直接继承在内那一侧。
      tilt: inside.tilt,
      azimuth: inside.azimuth,
    );
  }

  /// 笔迹的外接矩形。只用于粗筛，所以用点范围 + 最大笔宽，不算 taper。
  static Rect _strokeBounds(InkStroke s) {
    if (s.points.isEmpty) return Rect.zero;
    double l = s.points.first.x, t = s.points.first.y;
    double r = l, b = t;
    for (final InkPoint p in s.points) {
      if (p.x < l) l = p.x;
      if (p.y < t) t = p.y;
      if (p.x > r) r = p.x;
      if (p.y > b) b = p.y;
    }
    final double pad = s.brush.maxWidth / 2;
    return Rect.fromLTRB(l - pad, t - pad, r + pad, b + pad);
  }

  /// 对一页里的所有笔迹执行擦除，返回结果。**不改动传入的 page。**
  ///
  /// 分成「算出结果」和「应用结果」两步，是为了撤销栈能拿到完整的前后对照：
  /// 撤销要放回原来的整笔，而不是把裁剪出来的段再拼回去（拼不回去）。
  static EraseResult erasePage(
    InkPage page,
    EraserSweep sweep,
    EraserMode mode, {
    required String Function() nextId,
    String activeLayer = InkStroke.baseLayer,
  }) {
    final EraseResult result = EraseResult();
    if (sweep.isEmpty) return result;

    for (int i = 0; i < page.strokes.length; i++) {
      final InkStroke s = page.strokes[i];
      // 「本层」那几档只碰当前层 —— 这正是「裁剪」与「穿透」的区别所在。
      // 只有一层的时候两档行为完全一样，用户按下去找不到差别（这也是加图层的原因）。
      if (mode.reach == EraserReach.currentLayer && s.layerId != activeLayer) {
        continue;
      }
      if (mode.depth == EraserDepth.whole) {
        if (hitsWhole(s, sweep)) {
          result.removed.add(s);
          result.removedIndices.add(i);
        }
        continue;
      }

      final List<List<InkPoint>> segs = crop(s, sweep);
      if (segs.length == 1 && segs.first.length == s.points.length) {
        continue; // 没擦到，原样留着
      }
      result.removed.add(s);
      result.removedIndices.add(i);
      for (final List<InkPoint> seg in segs) {
        result.added.add(InkStroke(
          id: nextId(),
          pageId: s.pageId,
          brush: s.brush,
          points: seg,
          createdAt: s.createdAt,
          // 裁出来的段留在**原来那一层**：擦过之后它不该跳层。
          layerId: s.layerId,
        ));
      }
    }
    return result;
  }

  /// 把结果写回页里：按原始下标删除，再把裁剪出的段追加到尾部。
  ///
  /// **按下标而不是按 id 删。** 按 id 删在 id 重复时会连带删掉别的笔迹 ——
  /// 而 id 重复不是不可能（导入、复制、撤销重做都可能撞），代价却是用户丢笔迹。
  static void apply(InkPage page, EraseResult result) {
    if (result.isEmpty) return;
    final List<int> drop = <int>[
      for (final int i in result.removedIndices)
        if (i >= 0 && i < page.strokes.length) i,
    ]..sort((int a, int b) => b.compareTo(a)); // 降序，删前面的不影响后面的下标
    for (final int i in drop) {
      page.strokes.removeAt(i);
    }
    page.strokes.addAll(result.added);
  }

  /// 撤销：把 removed 按原始下标插回、把 added 拿走。
  ///
  /// 按**下标**而不是按时间：见 [EraseResult.removedIndices] 的注释。
  /// 撤 added 时按**对象身份**（identical）而不是 id，理由同 [apply]。
  static void revert(InkPage page, EraseResult result) {
    if (result.isEmpty) return;
    final Set<InkStroke> fresh = Set<InkStroke>.identity()..addAll(result.added);
    for (int i = page.strokes.length - 1; i >= 0; i--) {
      if (fresh.contains(page.strokes[i])) page.strokes.removeAt(i);
    }

    // 下标升序插回，后面的插入不会影响前面的位置。
    final List<int> order = List<int>.generate(result.removed.length, (int i) => i)
      ..sort((int a, int b) =>
          result.removedIndices[a].compareTo(result.removedIndices[b]));
    for (final int i in order) {
      final int at = result.removedIndices[i].clamp(0, page.strokes.length);
      page.strokes.insert(at, result.removed[i]);
    }
  }
}

/// 圆形扫过区域与一段矩形是否相交。
///
/// 摘录不是点流，是「若干个矩形」。所以擦摘录只能按矩形相交判断 ——
/// 而且**只能整条删，不能把文字区间拆成两半**：
/// 摘录的语义是「一段话」，拆开后得到两条各自语义残缺的摘录，
/// 用户没法在界面上理解发生了什么。整条删是可解释的。
bool sweepHitsRect(EraserSweep sweep, Rect rect) {
  if (sweep.isEmpty) return false;
  if (!sweep.bounds.overlaps(rect)) return false;
  if (rect.contains(sweep.centers.first)) return true;
  for (final Offset c in sweep.centers) {
    if (rect.contains(c)) return true;
  }
  // 圆心都不在矩形里：检查矩形的四条边是否穿过扫过区域。
  final List<Offset> corners = <Offset>[
    rect.topLeft,
    rect.topRight,
    rect.bottomRight,
    rect.bottomLeft,
  ];
  for (int i = 0; i < 4; i++) {
    final Offset a = corners[i];
    final Offset b = corners[(i + 1) % 4];
    const int steps = 8;
    for (int k = 0; k <= steps; k++) {
      final double t = k / steps;
      if (sweep.covers(Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t))) {
        return true;
      }
    }
  }
  return false;
}