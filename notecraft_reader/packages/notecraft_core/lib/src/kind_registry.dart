/// Notecraft 数据层 · 笔记类目注册表
///
/// ## 为什么要有它
///
/// 现在能记的东西都写死在两个 enum 里（[MarkupKind]、[MarkupBlockKind]）。
/// 加一个新类目要改 enum，而 enum 是穷举的：分析器会逼着改每一处 switch，
/// 已经落盘的旧文件也被绑死在枚举值上。等真要做「闪卡」「freespace 卡片」
/// 「手写页」的时候，这条路会越走越窄。
///
/// 注册表把「类目」变成**运行期的一张表**：类目 = 一个 id + 一个中文名。
/// 以后加类目只是往表里注册一条，不碰任何已有类。落盘只写 id 字符串。
///
/// ## 三条约定
///
/// 1) **id 是落盘契约**：写进 JSON，只增不改。label 是给人看的，随时能改。
/// 2) **认不出的 id 不许崩**：别人用新版本写的库，老版本打开只能把它当
///    「未知类目」显示 —— 抛异常就是整库打不开。
/// 3) **enum 一个都不删**：注册表是加在枚举旁边的一层，不是替换。老代码
///    继续用 `MarkupKind.highlight`，新代码可以只认字符串 id。
library;

import 'models.dart';

/// 一个笔记类目的**身份**。
///
/// 只有 id 与 label 两个字段，是故意的：类目自己的属性（有哪些字段、用什么
/// 编辑器、怎么渲染）不该塞进数据层的注册表，否则每加一个类目都要改这里 ——
/// 那就又回到「加类目 = 改已有类」的老路上了。
abstract interface class NoteKind {
  /// 落盘用的稳定字符串。**只增不改** —— 改一次，所有旧文件里的这类笔记
  /// 就变成了「未知类目」。
  String get id;

  /// 给人看的中文名。随时能改，不影响已存的数据。
  String get label;
}

/// 最简单的类目：一个 id 配一个名字。
///
/// 加新类目时不需要为它写一个 class —— 用这个就行。真要挂行为（比如自带
/// 校验、自带默认字段），再实现 [NoteKind] 自己那一份。
class SimpleNoteKind implements NoteKind {
  const SimpleNoteKind(this.id, this.label);

  @override
  final String id;

  @override
  final String label;

  @override
  String toString() => 'NoteKind($id)';
}

/// 认不出的类目：id 原样留着，label 明确告诉用户「这个版本不认识它」。
///
/// 关键点是**不丢 id**：等用户升级到认得的版本，数据自己就好了。
class UnknownNoteKind implements NoteKind {
  const UnknownNoteKind(this.id);

  @override
  final String id;

  @override
  String get label => '未知类目（' + id + '）';

  @override
  String toString() => 'UnknownNoteKind(' + id + ')';
}

/// 类目表。
///
/// 用 id 当键而不是枚举值，这样「类目」就能在运行期长出来 —— 插件、测试、
/// 以后的自定义类目都能往同一个表里注册。
class KindRegistry {
  final Map<String, NoteKind> _byId = <String, NoteKind>{};

  /// 注册（或替换）一个类目。
  ///
  /// 同 id 后注册的覆盖先注册的，**不抛异常**：注册表在启动路径上，为了
  /// 「有人重复注册了」把程序弄崩不划算。
  void register(NoteKind kind) {
    _byId[kind.id] = kind;
  }

  /// 批量注册，保持传入顺序。
  void registerAll(Iterable<NoteKind> kinds) {
    for (final NoteKind k in kinds) {
      register(k);
    }
  }

  /// 认不出的 id 返回 null，**不抛**。调用方要显示的话用 [fallbackKind]。
  NoteKind? byId(String id) => _byId[id];

  bool contains(String id) => _byId.containsKey(id);

  /// 已注册的全部类目，按注册顺序。
  List<NoteKind> get all => List<NoteKind>.unmodifiable(_byId.values);

  int get length => _byId.length;
}

/// 全库共用的类目表。
///
/// 里面先塞好现有的两批：7 个摘录类型、6 个子块类型。**顺序与 label 都照抄
/// 界面上已经在用的那套词**（app 侧 `markupKindLabel` / `markupBlockKindLabel`），
/// 免得同一个东西在设置页叫「高亮摘录」、在数据层叫「高亮」。
final KindRegistry noteKinds = KindRegistry()
  ..registerAll(const <NoteKind>[
    SimpleNoteKind('highlight', '高亮摘录'),
    SimpleNoteKind('underline', '下划线圈注'),
    SimpleNoteKind('wavy', '波浪线圈注'),
    SimpleNoteKind('strike', '删除线'),
    SimpleNoteKind('boxComment', '方框批注'),
    SimpleNoteKind('imageExcerpt', '图片摘录'),
    SimpleNoteKind('ink', '手写墨迹'),
    SimpleNoteKind('text', '正文'),
    SimpleNoteKind('heading', '小标题'),
    SimpleNoteKind('quote', '引用'),
    SimpleNoteKind('listItem', '列表项'),
    SimpleNoteKind('image', '图片'),
    SimpleNoteKind('formula', '公式'),
    // 用 GenericNoteRecord 装的「非摘录类目」。加新类目就在这里加一行 ——
    // 不要改 models.dart 里的任何类（那是可扩展地基的全部意义）。
    SimpleNoteKind('reviewState', '复习状态'),
  ]);

/// 按 id 拿一个类目，认不出就给占位。
///
/// 显示路径一律走这个，不要直接 [KindRegistry.byId] 再自己判空 —— 判空漏一处，
/// 界面上就会出现一个空白名字的类目。
NoteKind fallbackKind(String id) => noteKinds.byId(id) ?? UnknownNoteKind(id);
