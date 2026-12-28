import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'excerpt/excerpt_contract.dart';
import 'ink/ink_contract.dart';
import 'ink/ink_freehand.dart';

/// 原型阶段的一整本笔记：摘录 + 笔迹。
///
/// 刻意和正式库分开：正式库的 key 是 `notecraft.library.v1`（存的是老的 Markup 模型，
/// 带 page/rects 快照）。原型用 `notecraft.proto.v2`，两边互不干扰，
/// 原型可以随便改结构而不用写迁移。
///
/// v1 -> v2：摘录从「两个点 s/e」变成「若干段 runs」。**不写迁移**（还没有真实用户
/// 数据，DECISIONS-anchor-v1 §F），旧数据直接读不出来 —— 但 key 一起升到 v2，
/// 所以旧库不会与新库互相踩。
class ProtoDoc {
  ProtoDoc({
    this.formatVersion = currentVersion,
    List<Excerpt>? excerpts,
    Map<String, InkPage>? pages,
    Map<String, List<FreehandInk>>? freehands,
  })  : excerpts = excerpts ?? <Excerpt>[],
        pages = pages ?? <String, InkPage>{},
        freehands = freehands ?? <String, List<FreehandInk>>{};

  static const int currentVersion = 2;
  static const String storageKey = 'notecraft.proto.v2';

  final int formatVersion;
  final List<Excerpt> excerpts;

  /// pageId -> 该页的笔迹。键是书里的页标识，不是页码 —— 页码会随字号变。
  final Map<String, InkPage> pages;

  /// pageId -> 该页**按字格分解**的自由笔迹（DECISIONS-ink-v1 §C3 ②）。
  ///
  /// 为什么不并进 [InkPage]：那种笔迹一个页框坐标都不存，存的是一段文字区间 +
  /// 每个点在字格里的比例，画的时候要问书要字格（异步）。而 [InkPage] 存的是
  /// 纯坐标、随时可以同步画。两件事的依赖方向不同，混在一张表里会让「谁去要字格」
  /// 这件事变得含糊。
  final Map<String, List<FreehandInk>> freehands;

  List<FreehandInk> freehandsFor(String pageId) =>
      freehands.putIfAbsent(pageId, () => <FreehandInk>[]);

  int get strokeCount =>
      pages.values.fold(0, (int n, InkPage p) => n + p.strokes.length) +
      freehands.values.fold(0, (int n, List<FreehandInk> f) => n + f.length);

  int get pointCount => pages.values.fold(
        0,
        (int n, InkPage p) => n +
            p.strokes.fold(0, (int m, InkStroke s) => m + s.points.length),
      );

  InkPage pageFor(String pageId) =>
      pages.putIfAbsent(pageId, () => InkPage(pageId: pageId));

  Map<String, Object?> toJson() => <String, Object?>{
        'v': formatVersion,
        'excerpts': <Object?>[for (final Excerpt e in excerpts) e.toJson()],
        'pages': <String, Object?>{
          for (final MapEntry<String, InkPage> e in pages.entries) e.key: e.value.toJson(),
        },
        'freehands': <String, Object?>{
          for (final MapEntry<String, List<FreehandInk>> e in freehands.entries)
            e.key: <Object?>[for (final FreehandInk f in e.value) f.toJson()],
        },
      };

  /// JSON 解出来的 map 是 `Map<String, dynamic>`，但泛型下标拿不到类型收窄，
  /// 所以在这里一次性转成我们认识的形状，不要把 as 散落在调用点上。
  static Iterable<MapEntry<String, Object?>> _pageEntries(Object? raw) {
    if (raw is! Map) return const <MapEntry<String, Object?>>[];
    return raw.entries.map(
      (MapEntry<Object?, Object?> e) => MapEntry<String, Object?>(e.key! as String, e.value),
    );
  }

  static ProtoDoc fromJson(Map<String, Object?> json) {
    final int v = (json['v'] as num?)?.toInt() ?? currentVersion;
    if (v > currentVersion) {
      throw StateError(
        '这份数据来自更新的版本（v$v，本机只认识 v$currentVersion）。'
        '不要静默降级读取 —— 降级会把不认识的字段悄悄丢掉。',
      );
    }
    return ProtoDoc(
      formatVersion: v,
      excerpts: <Excerpt>[
        for (final Object? e in (json['excerpts'] as List<Object?>?) ?? const <Object?>[])
          Excerpt.fromJson(e! as Map<String, Object?>),
      ],
      pages: <String, InkPage>{
        for (final MapEntry<String, Object?> e in _pageEntries(json['pages']))
          e.key: InkPage.fromJson(e.value! as Map<String, Object?>),
      },
      freehands: <String, List<FreehandInk>>{
        for (final MapEntry<String, Object?> e in _pageEntries(json['freehands']))
          e.key: <FreehandInk>[
            for (final Object? f in e.value! as List<Object?>)
              FreehandInk.fromJson(f! as Map<String, Object?>),
          ],
      },
    );
  }
}

/// 存储抽象。原型只有内存和 prefs 两种实现，正式库以后接文件系统。
abstract class ProtoStore {
  Future<ProtoDoc> load();
  Future<void> save(ProtoDoc doc);
  Future<void> clear();
}

class MemoryProtoStore implements ProtoStore {
  MemoryProtoStore([ProtoDoc? initial]) : _doc = initial;

  ProtoDoc? _doc;
  int saveCount = 0;

  @override
  Future<ProtoDoc> load() async => _doc ?? ProtoDoc();

  @override
  Future<void> save(ProtoDoc doc) async {
    _doc = doc;
    saveCount++;
  }

  @override
  Future<void> clear() async {
    _doc = null;
  }
}

class PrefsProtoStore implements ProtoStore {
  @override
  Future<ProtoDoc> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? raw = prefs.getString(ProtoDoc.storageKey);
    if (raw == null || raw.isEmpty) return ProtoDoc();
    try {
      return ProtoDoc.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (_) {
      // 读坏了就当空库开。原型阶段丢数据比崩掉好，但不能悄悄覆盖 ——
      // 所以原样备份到另一个 key 再重置。
      await prefs.setString('${ProtoDoc.storageKey}.broken', raw);
      return ProtoDoc();
    }
  }

  @override
  Future<void> save(ProtoDoc doc) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(ProtoDoc.storageKey, jsonEncode(doc.toJson()));
  }

  @override
  Future<void> clear() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove(ProtoDoc.storageKey);
  }
}