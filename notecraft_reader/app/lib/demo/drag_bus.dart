// Notecraft · 跨窗口拖拽的公共载荷
//
// 书从「书籍库」窗口拖到书架的笔记本卡上，这条路跨两棵互不认识的树：书库窗口
// 浮在 HomeShell 的 Stack 里，书架在它下面。DragTarget<T> 只认**同一个 T**，
// 所以「拖的是什么」必须是两边都 import 的同一个类型 —— 各写一份私有载荷，
// 落点会互相看不见，而且不会有任何报错。
//
// 名字里的 book 是**书籍库里的那本书**（Book），notebook 才是书架上那张笔记本卡。
// 书架内部把笔记本叫 book（_DragKind.book），那套名字只在 shelf_area.dart 里自洽；
// 跨窗口这一层必须说清楚，否则「kind == book」在两边是两个意思。

import 'package:flutter/foundation.dart';

/// 拖的是什么。三种载荷共用一条通道：书架内部的笔记本与文件夹、书籍库里的书。
enum ShelfDragKind { notebook, folder, book }

@immutable
class ShelfDragData {
  const ShelfDragData({required this.kind, required this.id});

  final ShelfDragKind kind;
  final String id;

  @override
  bool operator ==(Object other) => other is ShelfDragData && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  @override
  String toString() => 'ShelfDragData(${kind.name}, $id)';
}

/// 当前正在拖的那一份载荷。
///
/// DragTarget 拿得到 data，但拿不到「这次拖拽从哪儿开始、现在还算不算数」这类
/// 会话状态。起拖的一方（书籍库的行）与落点的一方（书架的笔记本卡）在两棵树里，
/// 共用这么一个小盒子，比各自去猜可靠。
class ShelfDragBus {
  ShelfDragData? _current;

  ShelfDragData? get current => _current;
  bool get isDragging => _current != null;

  void begin(ShelfDragData d) => _current = d;
  void end() => _current = null;
}

/// 全局唯一的那一只。跨窗口，所以只能是全局的。
final ShelfDragBus dragBus = ShelfDragBus();
