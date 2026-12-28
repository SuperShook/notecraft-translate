import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart';

import 'package:perfect_freehand/perfect_freehand.dart';

import '../anchor/anchor.dart';
import 'ink_cells.dart';
import 'ink_contract.dart';

/// 一个点「落在哪个字的格子里、格子内偏哪」。
///
/// [ci] 是区间内第几个字；[u] 是格子内的横向比例（0 = 字的左边界，1 = 右边界）；
/// [v] 是**行箱**内的纵向比例。u / v **允许超出 0..1** —— 用户圈字、画箭头时
/// 笔尖本来就会伸到格子外面，超出的部分正是「圈」的形状，不能钳掉（§C3 ②）。
@immutable
class CellPoint {
  const CellPoint({
    required this.ci,
    required this.u,
    required this.v,
    required this.pressure,
  });

  final int ci;
  final double u;
  final double v;
  final double pressure;

  Map<String, Object?> toJson() => <String, Object?>{
        'i': ci,
        'u': u,
        'v': v,
        'p': pressure,
      };

  static CellPoint fromJson(Map<String, Object?> json) => CellPoint(
        ci: (json['i']! as num).toInt(),
        u: (json['u']! as num).toDouble(),
        v: (json['v']! as num).toDouble(),
        pressure: (json['p']! as num).toDouble(),
      );

  @override
  String toString() => 'CellPoint(c$ci u=${u.toStringAsFixed(2)} v=${v.toStringAsFixed(2)})';
}

/// ② 正文自由笔迹：**按字格分解**地记住一笔（DECISIONS-ink-v1.md §C3 ②）。
///
/// 它和 [InkStroke] 的区别只有一条，但那条决定成败：
///
///   * [InkStroke] 存的是**页框坐标**，重排后只能整笔刚体平移 —— 形状不变，
///     但它不认识文字：字号一变大，圈还是原来那么大，于是套不住那行字了。
///   * [FreehandInk] 存的是 (第几个字, 格内横竖比例)，重排后**每个点各自落到新的格子上**，
///     所以它会跟着文字一起伸缩 —— 这才是「圈住那五个字」这件事的正确表达。
///
/// **这与「大胖子」不矛盾**：那条禁令禁止的是「一个点各自去找最近的字」然后各走各的。
/// 这里的锚是**整笔一个**（一段文字区间），每个点只是在这个区间内取格，
/// 所以笔画该连的地方还连着，只是随文字整体伸缩 —— 这正是用户期望的。
class FreehandInk {
  FreehandInk({
    required this.id,
    required this.docId,
    required this.pageId,
    required this.anchor,
    required this.points,
    required this.brush,
    required this.createdAt,
    required this.lineCount,
    this.layerId = InkStroke.baseLayer,
  }) : assert(points.length > 0, '一笔至少要有一个点'); // ignore: prefer_is_empty

  final String id;
  final String docId;

  /// 「这一笔落在哪一页」的粗索引，不是位置。真正的位置由 [anchor] 负责。
  final String pageId;

  /// 落笔时锚住的那一段文字。**整笔共用一个锚**，不是每个点一个。
  final TextRangeAnchor anchor;

  final List<CellPoint> points;
  final Brush brush;
  final int createdAt;

  /// 这一笔属于哪一层（与 [InkStroke.layerId] 同一套层序）。
  final String layerId;

  /// 落笔时这段文字占了几行。重排后行数变了就说明这一笔**必然走样**，
  /// 要如实告诉用户，而不是假装没事（§F1）。
  final int lineCount;

  int get length => points.length;

  /// 把一笔页框坐标的笔迹分解成字格表示。
  ///
  /// 拿不到字格、或者这一笔一个格子都挨不上时返回 null —— 调用方应当退回
  /// 原来的 [InkStroke]（整笔平移），而不是硬造一个不准的分解。
  static FreehandInk? decompose({
    required String id,
    required String docId,
    required String pageId,
    required InkStroke stroke,
    required TextRangeAnchor anchor,
    required List<CharCell> cells,
    String layerId = InkStroke.baseLayer,
  }) {
    if (cells.isEmpty || stroke.points.isEmpty) return null;

    final List<CellPoint> out = <CellPoint>[];
    for (final InkPoint p in stroke.points) {
      final CharCell cell = _nearestCell(cells, p.offset);
      final double w = cell.rect.width;
      final double h = cell.lineBox.height;
      out.add(CellPoint(
        ci: cell.index,
        u: w == 0 ? 0 : (p.x - cell.rect.left) / w,
        v: h == 0 ? 0 : (p.y - cell.lineBox.top) / h,
        pressure: p.pressure,
      ));
    }
    return FreehandInk(
      id: id,
      docId: docId,
      pageId: pageId,
      anchor: anchor,
      points: out,
      brush: stroke.brush,
      createdAt: stroke.createdAt,
      lineCount: lineCountOf(cells),
      layerId: layerId,
    );
  }

  /// 现在的排版下这一笔该画在哪；解析不出来返回 null（不画）。
  ///
  /// 只有一种失败会被判成 null：**这一段现在比落笔时短了**，有点找不到自己的格子。
  /// 那时把点挪到别的字上是错的（错贴比不画坏），所以整笔不画。
  Future<List<Offset>?> project(AnchorContext ctx) async {
    final List<CharCell> cells = await _cellsNow(ctx);
    if (cells.isEmpty) return null;
    for (final CellPoint p in points) {
      if (p.ci >= cells.length) return null;
    }
    return <Offset>[for (final CellPoint p in points) _place(p, cells[p.ci])];
  }

  /// 投影成画家认识的东西（与 [InkStroke.vectors] 同一种表示）。
  ///
  /// 让这一层直接吐 [PointVector]，是为了把 perfect_freehand 挡在界面层之外 ——
  /// 界面只该知道「有一串点要画」，不该知道轮廓是谁算的。
  Future<List<PointVector>?> projectVectors(AnchorContext ctx) async {
    final List<Offset>? pts = await project(ctx);
    if (pts == null) return null;
    return <PointVector>[
      for (int i = 0; i < pts.length; i++)
        PointVector(pts[i].dx, pts[i].dy, points[i].pressure),
    ];
  }

  /// 现在这段文字占几行。取不到字格时返回 [lineCount]（= 没有新信息）。
  Future<int> lineCountNow(AnchorContext ctx) async {
    final List<CharCell> cells = await _cellsNow(ctx);
    return cells.isEmpty ? lineCount : lineCountOf(cells);
  }

  /// 走样提示：行数变了就是走样了。§F1 的取舍 —— 接受走样，但**不假装没事**。
  Future<bool> drifted(AnchorContext ctx) async =>
      await lineCountNow(ctx) != lineCount;

  Future<List<CharCell>> _cellsNow(AnchorContext ctx) async {
    if (anchor.runs.isEmpty) return const <CharCell>[];
    final TextRange run = anchor.runs.first;
    return cellsFor(ctx.book, run.start, run.end);
  }

  static Offset _place(CellPoint p, CharCell cell) => Offset(
        cell.rect.left + p.u * cell.rect.width,
        cell.lineBox.top + p.v * cell.lineBox.height,
      );

  /// 离点最近的字格。点在格子里面时距离是 0。
  ///
  /// 用「到矩形的距离」而不是「矩形是否包含点」：笔画总会甩到格子外面（圈、箭头、
  /// 上下的勾），那时候必须挑一个最近的格子来记 —— 记成「不属于任何字」就丢了形状。
  static CharCell _nearestCell(List<CharCell> cells, Offset p) {
    CharCell best = cells.first;
    double bestD = _distToRect(p, best.rect);
    for (final CharCell c in cells.skip(1)) {
      final double d = _distToRect(p, c.rect);
      if (d < bestD) {
        bestD = d;
        best = c;
      }
    }
    return best;
  }

  static double _distToRect(Offset p, Rect r) {
    final double dx = p.dx < r.left ? r.left - p.dx : (p.dx > r.right ? p.dx - r.right : 0);
    final double dy = p.dy < r.top ? r.top - p.dy : (p.dy > r.bottom ? p.dy - r.bottom : 0);
    return dx * dx + dy * dy;
  }

  /// 落盘的只有锚与比例。**没有任何页框坐标**（§A 硬规矩）。
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'doc': docId,
        'page': pageId,
        'a': anchorToJson(anchor),
        'brush': brush.toJson(),
        'lines': lineCount,
        't': createdAt,
        if (layerId != InkStroke.baseLayer) 'l': layerId,
        'pts': <Object?>[for (final CellPoint p in points) p.toJson()],
      };

  static FreehandInk fromJson(Map<String, Object?> json) => FreehandInk(
        id: json['id']! as String,
        docId: json['doc']! as String,
        pageId: json['page']! as String,
        anchor: anchorFromJson(json['a'])! as TextRangeAnchor,
        points: <CellPoint>[
          for (final Object? e in json['pts']! as List<Object?>)
            CellPoint.fromJson(e! as Map<String, Object?>),
        ],
        brush: Brush.fromJson(json['brush']! as Map<String, Object?>),
        createdAt: (json['t']! as num).toInt(),
        lineCount: (json['lines']! as num).toInt(),
        layerId: (json['l'] as String?) ?? InkStroke.baseLayer,
      );

  @override
  String toString() => 'FreehandInk($id, ${points.length} 点, ${anchor.runs.length} 段, $lineCount 行)';
}
