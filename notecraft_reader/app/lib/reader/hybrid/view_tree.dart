// 视窗树 —— 照 BookxNote 的 QSplitter 嵌套。
//
// ## 出处（PE 反编译）
//
// `0x3AC6E0`：
// ```c
// QSplitter* inner = new QSplitter(parent);
// inner->setOrientation(Vertical);
// inner->insertWidget(0, new QBKView);   // 0x49B330
// inner->insertWidget(1, new QBKView);
// param_1[0x12] = inner;
//
// QSplitter* outer = new QSplitter(parent);
// outer->setOrientation(Horizontal);
// outer->addWidget(inner);
// param_1[0x11] = outer;
// ```
//
// 两层嵌套 ⟹ 4 格。QSplitter 天然递归，架构上没有上限。
//
// ## 与宿主的关系（迁移期）
//
// **`_splitter` 是投影，不是真值。** 真值仍是 `_mode` / `_dualBook` /
// `_paneInnerMode` —— 因为它们的**赋值时机**被下游依赖（`_epubByPane` 的登记
// 依赖 `_dualBook` 变 true 的那一帧，见 docs/POSTMORTEM-view-model.md）。
//
// 所以本文件只提供**结构**，宿主在写旧字段时同步写它。等所有读点都改成读它、
// 且时机问题解决之后，才反过来让旧字段变成它的投影。
library;

import 'reader_view.dart' show ReaderViewMode;

/// 拆分主轴。与 `dart:ui` 的 `Axis` 同义，但本文件不 import Flutter。
enum SplitAxis {
  horizontal,
  vertical;

  /// 照 `muldoc_layout`：0 = 纵向，其余 = 横向（`0x342100`）。
  static SplitAxis fromLayoutSetting(int value) =>
      value == 0 ? SplitAxis.vertical : SplitAxis.horizontal;

  int get layoutSetting => this == SplitAxis.vertical ? 0 : 1;
}

/// 视窗树的一个节点：一个视图，或另一层 splitter。
sealed class ViewNode {
  const ViewNode();

  Map<String, Object?> toJson();

  static ViewNode fromJson(Object? json) {
    if (json is! Map) return const ViewSpec();
    if (json.containsKey('children')) return ViewSplitter.fromJson(json);
    return ViewSpec.fromJson(json);
  }
}

/// 一个视图 = BookxNote 的 `QBKView`。
class ViewSpec extends ViewNode {
  const ViewSpec({this.mode = ReaderViewMode.single});

  final ReaderViewMode mode;

  ViewSpec copyWith({ReaderViewMode? mode}) =>
      ViewSpec(mode: mode ?? this.mode);

  @override
  Map<String, Object?> toJson() => <String, Object?>{'mode': mode.name};

  static ViewSpec fromJson(Object? json) {
    if (json is! Map) return const ViewSpec();
    final Object? m = json['mode'];
    return ViewSpec(
      mode: m is String ? ReaderViewMode.byName(m) : ReaderViewMode.single,
    );
  }

  @override
  bool operator ==(Object other) => other is ViewSpec && other.mode == mode;

  @override
  int get hashCode => mode.hashCode;
}

/// 一层 `QSplitter`。**可递归**。
class ViewSplitter extends ViewNode {
  const ViewSplitter({
    required this.children,
    this.axis = SplitAxis.horizontal,
    this.sizes = const <double>[],
  });

  final List<ViewNode> children;
  final SplitAxis axis;
  final List<double> sizes;

  bool get isSplit => children.length > 1;



  ViewNode? child(int i) =>
      (i >= 0 && i < children.length) ? children[i] : null;

  ViewSplitter copyWith({
    List<ViewNode>? children,
    SplitAxis? axis,
    List<double>? sizes,
  }) =>
      ViewSplitter(
        children: children ?? this.children,
        axis: axis ?? this.axis,
        sizes: sizes ?? this.sizes,
      );

  /// 拆开第 [i] 个子项（照 `QSplitter::insertWidget`）。已经拆开就原样返回。
  ///
  /// 用于「格内拆分」：把一格的单个视图换成内层 splitter。
  ViewSplitter splitChild(int i, {SplitAxis? axis}) {
    if (i < 0 || i >= children.length) return this;
    final ViewNode c = children[i];
    if (c is ViewSplitter && c.isSplit) {
      // 已有内层 splitter：换方向只改轴（保留子树与比例）。
      // 旧版直接 `return this` ⟹ 左右↔上下切了没反应。
      if (axis != null && axis != c.axis) return withChild(i, c.withAxis(axis));
      return this;
    }
    final ReaderViewMode mode = c is ViewSpec ? c.mode : ReaderViewMode.single;
    return withChild(
      i,
      ViewSplitter(
        children: <ViewNode>[ViewSpec(mode: mode), ViewSpec(mode: mode)],
        axis: axis ?? SplitAxis.horizontal,
        sizes: const <double>[1, 1],
      ),
    );
  }

  /// 合起第 [i] 个子项（收成它第一个视图）。
  ViewSplitter unsplitChild(int i) {
    if (i < 0 || i >= children.length) return this;
    final ViewNode c = children[i];
    if (c is! ViewSplitter) return this;
    if (c.children.isEmpty) return withChild(i, const ViewSpec());
    return withChild(i, c.children.first);
  }

  /// 加一个子项（照 `QSplitter::addWidget`）。
  ViewSplitter addChild({ViewNode? node}) {
    final List<ViewNode> next = <ViewNode>[...children, node ?? const ViewSpec()];
    return copyWith(
      children: next,
      sizes: List<double>.filled(next.length, 1),
    );
  }

  /// 删第 [i] 个子项。只剩一个时不许删。
  ViewSplitter removeChild(int i) {
    if (i < 0 || i >= children.length || children.length <= 1) return this;
    final List<ViewNode> next = <ViewNode>[...children]..removeAt(i);
    return copyWith(
      children: next,
      sizes: List<double>.filled(next.length, 1),
    );
  }

  ViewSplitter withChild(int i, ViewNode n) {
    if (i < 0 || i >= children.length) return this;
    final List<ViewNode> next = <ViewNode>[...children];
    next[i] = n;
    return copyWith(children: next);
  }

  ViewSplitter withAxis(SplitAxis a) => copyWith(axis: a);







  @override
  Map<String, Object?> toJson() => <String, Object?>{
        'children': <Object?>[for (final ViewNode c in children) c.toJson()],
        'axis': axis.name,
        'sizes': sizes,
      };

  static ViewSplitter fromJson(Object? json) {
    if (json is! Map) return const ViewSplitter(children: <ViewNode>[ViewSpec()]);
    final Object? cs = json['children'];
    List<ViewNode> list = cs is List
        ? <ViewNode>[for (final Object? c in cs) ViewNode.fromJson(c)]
        : const <ViewNode>[];
    if (list.isEmpty) list = const <ViewNode>[ViewSpec()];
    final Object? ax = json['axis'];
    final SplitAxis a = ax is String && ax == SplitAxis.vertical.name
        ? SplitAxis.vertical
        : SplitAxis.horizontal;
    final Object? sz = json['sizes'];
    List<double> sizes = List<double>.filled(list.length, 1);
    if (sz is List && sz.length == list.length) {
      final List<double> parsed = <double>[
        for (final Object? v in sz) if (v is num) v.toDouble(),
      ];
      if (parsed.length == list.length &&
          parsed.every((double v) => v.isFinite && v > 0)) {
        sizes = parsed;
      }
    }
    return ViewSplitter(children: list, axis: a, sizes: sizes);
  }

  @override
  bool operator ==(Object other) {
    if (other is! ViewSplitter) return false;
    if (other.axis != axis) return false;
    if (other.children.length != children.length) return false;
    for (int i = 0; i < children.length; i++) {
      if (other.children[i] != children[i]) return false;
    }
    if (other.sizes.length != sizes.length) return false;
    for (int i = 0; i < sizes.length; i++) {
      if (other.sizes[i] != sizes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(children), axis, Object.hashAll(sizes));
}