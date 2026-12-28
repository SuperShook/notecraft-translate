// 墨迹落盘：按「书 + 页」把笔迹存进键值后端，读回来时按页分组还原。
//
// 为什么单独一层：InkController 只懂内存里的编辑，它不知道「书」是什么。
// 按书隔离（换书就换格子）、读坏不许炸开、坏一条只丢一条 —— 这三件事都不该
// 塞进控件层的控制器里。
//
// 一本书只占**一个键**：存档形状（InkCodec.encodePages）自己就带 pages 分组。
// 一页一个键的话，打开一本书要读 N 次、写要写 N 次，而且「删掉某一页的墨」
// 会变成一串删键操作 —— 中途失败就留下一半旧一半新的墨。
//
// 依赖：键规则与「读坏备份」的后缀都来自 notes_store.dart（笔记那条线定的规矩），
// 墨迹这边复用同一份，免得两处各写一个常量、然后有一天拼出来的键不一样。

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../app/log.dart';
import '../notes/notes_store.dart'
    show brokenStorageKeySuffix, inkMigrateBackupSuffix, inkStorageKey;
import '../tools/ink_model.dart';
import 'image_stroke.dart';
import 'page_ink_store.dart';

/// 分页后端下插图独立键的后缀：`<墨迹键>.images`。
///
/// **刻意不用** `.broken` / `.bak`（那两个是「读坏备份」「旧语义迁移备份」，
/// 内容是原文快照、语义上是垃圾回收的对象）—— 插图是活数据，走自己的键。
const String inkImagesStorageKeySuffix = '.images';

// ── 存储后端 ────────────────────────────────────────────────────────────────

/// 键值后端抽象（读 / 写 / 删）。
///
/// 为什么要抽这一层：flutter test 里没有 SharedPreferences 的平台实现，
/// 直接用一行测试都跑不动；prod 代码也不该为了可测性去接一个全局单例。
///
/// 为什么不复用 notes_store.dart 的 NotesKv：那一层属于笔记存档，墨迹自己一份
/// 接口，两边的改动就不会互相牵连（谁要换后端，只换自己那份实现）。
abstract class InkKv {
  /// 没存过返回 null（**不是**空串）：「没存过」和「存了一个空的」在语义上是两件事。
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> remove(String key);
}

/// SharedPreferences 实现（正式运行用）。
///
/// 每次调用都取一次 getInstance：它内部缓存单例、重复取不读盘，但能保证
/// 「进程早启动、prefs 后初始化」时不会拿到一个还没就绪的实例。
class PrefsInkKv implements InkKv {
  @override
  Future<String?> read(String key) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(key);
  }

  @override
  Future<void> write(String key, String value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }

  @override
  Future<void> remove(String key) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  }
}

// ── 存档 ────────────────────────────────────────────────────────────────────

/// 墨迹存档：一本书一个键（键规则见 [inkStorageKey]）。
///
/// 三条语义，谁接这一层都别改：
/// 1. 没存过 → [load] 返回空表（不是 null）；存了一本没有墨的书也返回空表。
/// 2. 读坏 → 原文备份到 键 + brokenStorageKeySuffix，然后返回空表，**绝不静默覆盖**
///    （下一次保存才不会把用户手写的墨迹一声不响地删掉）。
/// 3. 后端本身报错不吞：吞掉等于把「读不到」伪装成「没存过」，紧接着那次保存
///    就会用一份空墨覆盖用户原有的笔迹 —— 那是我们最不想要的后果。
class InkStore {
  InkStore(this._kv, {this.pages});

  final InkKv _kv;

  /// 非空时走**页文件**后端（一页一文件、只写变过的页）。
  final PageInkStore? pages;

  /// 读回一本书的全部墨迹（跨页，按页号升序）。
  /// 页文件优先；页里还没有这本书就把旧 JSON 迁过来（原文备份成 .bak，不删）。
  Future<List<Stroke>> load(String bookKey) async {
    final PageInkStore? p = pages;
    if (p != null) {
      final List<Stroke> fromPages = await p.load(bookKey);
      if (fromPages.isNotEmpty) return fromPages;
      final List<Stroke> legacy = await _loadJson(bookKey);
      if (legacy.isEmpty) return fromPages;
      await p.save(bookKey, legacy);
      final String key = inkStorageKey(bookKey);
      final String? raw = await _kv.read(key);
      if (raw != null && raw.isNotEmpty) {
        await _kv.write(key + inkMigrateBackupSuffix, raw);
        await _kv.remove(key);
      }
      Log.instance.info('ink',
          'INK-MIGRATE pages book=' + bookKey +
              ' strokes=' + legacy.length.toString());
      return legacy;
    }
    return _loadJson(bookKey);
  }

  Future<List<Stroke>> _loadJson(String bookKey) async {
    final String key = inkStorageKey(bookKey);
    final String? raw = await _kv.read(key);
    if (raw == null || raw.isEmpty) return const <Stroke>[];
    try {
      final Object? json = jsonDecode(raw);
      // **旧语义存档不转换，只搬走**：v1 的 `e` 是「整页挖洞」的形状，按现在
      // 的「只切这条笔迹自己」去画会得到不一样的墨。备份原文 → 清空这本的墨 →
      // 留一行日志（用户裁定：不写转换代码）。
      final int stale = InkCodec.legacyEraseStrokeCount(json);
      if (stale > 0) {
        final String backup = '$key$inkMigrateBackupSuffix';
        await _kv.write(backup, raw);
        // 写一份**空的**存档而不是删键：与「存了一批空的」同一条语义
        // （这本确实没有墨），下次打开才不会被上一次的旧墨顶回来。
        await _kv.write(
            key, jsonEncode(InkCodec.encodePages(const <Stroke>[])));
        Log.instance.info('ink',
            'INK-MIGRATE cleared book=$bookKey strokes=$stale backup=$backup');
        return const <Stroke>[];
      }
      // **读盘即认书**：老存档的笔迹没有书键（那时只按页号判），这里按
      // 存档键补上 —— 于是运行时不存在「不知道属于哪本书」的墨，渲染与
      // 橡皮擦都只用 bookKey 一条判据。
      return <Stroke>[
        for (final Stroke s in InkCodec.decodePages(json))
          if (s.bookKey.isEmpty) s.withBookKey(bookKey) else s,
      ];
    } catch (_) {
      // jsonDecode 抛 = 存档被写坏（截断 / 手改 / 掉电）。原文先备份，
      // 再当「没有墨」返回：备份是唯一的 bug 线索，覆盖掉就永远查不出来了。
      await _kv.write('$key$brokenStorageKeySuffix', raw);
      return const <Stroke>[];
    }
  }

  /// 把一批笔迹按页分组写回这本书。
  ///
  /// 空集也写（{"v":1,"pages":{}}）：那是一份「这本确实没有墨」的明确记录。
  /// 不写的话，「清空整本墨 → 关书 → 重开」会读回上一次存档的旧墨，等于清空没生效。
  ///
  /// [images] 是这本书的插图，走同一份 JSON 的顶层 `imgs`（见 [loadImages]）。
  /// 默认空表 ⟹ 现有调用点一个字都不必改，而且写出来的字节与改动前完全一致。
  Future<void> save(String bookKey, Iterable<Stroke> strokes,
      {Set<int>? onlyPages, List<ImageElement> images = const <ImageElement>[]}) async {
    final PageInkStore? p = pages;
    if (p != null) {
      // 页文件后端只认 FreehandStroke（page_ink_store 的 save 会把其它类型整条丢），
      // 所以分页模式下插图走**独立键** .images（见 [saveImages]）：整表重写。
      // 空表也写 —— 与「空墨迹也写」同一条理由：删掉的那张图不许在重开后复活。
      await saveImages(bookKey, images);
      await p.save(bookKey, strokes, onlyPages: onlyPages);
      return;
    }
    final Map<String, Object?> json =
        InkCodec.encodePages(strokes, images: images);
    await _kv.write(inkStorageKey(bookKey), jsonEncode(json));
  }

  /// 读回这本书的插图。
  ///
  /// **两条落盘路，同一时刻只有一条是活的**（判据是 [pages] 是不是空）：
  ///   · 页文件后端（prod 的形态）：插图在独立键 <墨迹键>.images 里，整表一份；
  ///   · JSON 后端：插图还是顶层 imgs（[save] 的 images 参数写的就是它）。
  /// 判据与 [saveImages] 必须严格对称：一边写在 A、一边读在 B，表现就是
  /// 「存进去的图重开不见了」—— 那是这个函数唯一不许错的性质。
  ///
  /// 语义与 [load] 对齐：没存过 → 空表；**老存档没有插图键 → 空表**（照旧打开）。
  /// 读坏不在这里备份 —— 备份是 [load] 的职责，同一个键不许备份两次。
  Future<List<ImageElement>> loadImages(String bookKey) async {
    if (pages != null) return _loadImagesPaged(bookKey);
    final String? raw = await _kv.read(inkStorageKey(bookKey));
    if (raw == null || raw.isEmpty) return const <ImageElement>[];
    try {
      final Object? json = jsonDecode(raw);
      if (json is! Map) return const <ImageElement>[];
      final Object? v = json['v'];
      if (v is! int || (v != InkCodec.version && v != InkCodec.legacyVersion)) {
        return const <ImageElement>[];
      }
      return InkCodec.decodeImages(json['imgs']);
    } catch (_) {
      return const <ImageElement>[];
    }
  }

  /// 写这本书的插图（整表）。与 [loadImages] 两路对称，判据同一个 [pages]。
  ///
  /// · 页文件后端：写独立键 <墨迹键>.images = jsonEncode(encodeImages(images))。
  ///   空表也写 []：那是「这本确实没有图」的明确记录；删键会留下上一次的影子。
  /// · JSON 后端没有单独的插图键 —— 插图在墨迹 JSON 的顶层 imgs 里，必须
  ///   **整份读出来、改完 imgs 再写回去**（pages 原样保留；写出的字节与 [save]
  ///   带 images 参数时完全一致）。存档不存在时只在非空的情况下补一份最小存档；
  ///   存档读坏了**一个字不碰**（备份与认错是 [load] 的职责，这里覆盖 = 毁线索）。
  Future<void> saveImages(String bookKey, List<ImageElement> images) async {
    final String key = inkStorageKey(bookKey);
    if (pages != null) {
      await _kv.write(
          key + inkImagesStorageKeySuffix,
          jsonEncode(InkCodec.encodeImages(images)));
      return;
    }
    final String? raw = await _kv.read(key);
    if (raw == null || raw.isEmpty) {
      if (images.isEmpty) return; // 没有存档也没有图：什么都不必写
      await _kv.write(
          key,
          jsonEncode(<String, Object?>{
            'v': InkCodec.version,
            'pages': <String, Object?>{},
            'imgs': InkCodec.encodeImages(images),
          }));
      return;
    }
    Object? json;
    try {
      json = jsonDecode(raw);
    } catch (_) {
      json = null;
    }
    if (json is! Map) {
      // 读坏 / 形状不对：不碰它（见上），响一行日志留案底。
      Log.instance.info('ink',
          'IMG-SKIP bad-archive book=' + bookKey +
              ' n=' + images.length.toString());
      return;
    }
    if (images.isEmpty) {
      json.remove('imgs');
    } else {
      json['imgs'] = InkCodec.encodeImages(images);
    }
    await _kv.write(key, jsonEncode(json));
  }

  /// 分页后端的插图读通道：独立键 <墨迹键>.images。
  ///
  /// 没存过 / 读坏 / 形状不对 => 空表，**一律不抛**、不备份（备份是 [load] 对
  /// 墨迹键的职责；插图键坏了最多是图没了，不该牵动墨）。
  Future<List<ImageElement>> _loadImagesPaged(String bookKey) async {
    final String? raw = await _kv
        .read(inkStorageKey(bookKey) + inkImagesStorageKeySuffix);
    if (raw == null || raw.isEmpty) return const <ImageElement>[];
    try {
      return InkCodec.decodeImages(jsonDecode(raw));
    } catch (_) {
      return const <ImageElement>[];
    }
  }

  /// 删掉一本书的墨迹（删书 / 整本清空时用）。
  ///
  /// 与 [save] 传空集不同：那留下一个「空存档」，这是把键整个去掉。
  ///
  /// 分页后端的插图独立键一起删：删一本书不许在磁盘上留下它的插图表
  /// —— 那是一张谁也不认的孤儿键，留着它，同名重开的书会读回旧图。
  Future<void> clear(String bookKey) async {
    await _kv.remove(inkStorageKey(bookKey));
    await _kv.remove(inkStorageKey(bookKey) + inkImagesStorageKeySuffix);
  }
}
