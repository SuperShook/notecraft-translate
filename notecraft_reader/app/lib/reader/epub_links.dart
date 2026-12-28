// Notecraft · EPUB 正文链接的纯函数层
//
// 三件事各自独立，所以都不塞进排版层或宿主：
//   · 一条 href 是站内还是站外、拆成「章 + 锚点」是什么形状；
//   · (当前章, href) 换算成全局页号；
//   · 纸面一点命中了哪条链接矩形。
// 全是不碰 Flutter 组件的纯函数 —— 「跳得对不对」才能不依赖真书单测。

import 'dart:ui' show Offset, Rect;

/// 一条链接在某一页上的命中矩形。
///
/// 坐标口径与 PageItem 一致：**相对正文区**，纸张偏移由 paintLaidOutPage 的
/// translate 统一加，这里绝不掺进 marginLeft / marginTop。
class PageLinkRect {
  const PageLinkRect({
    required this.rect,
    required this.href,
    this.noteRef = false,
  });

  final Rect rect;

  /// 解析过的目标：「章文件全路径#锚点」/ 纯路径 / 外链原文。
  final String href;

  /// 这条链接是不是**注释引用**（书自己声明的 `epub:type="noteref"`）。
  ///
  /// 用户 2026-11-21：「你不能根据字段判断啊，我们还有中文名的链接啊，比如图、
  /// 表、表格等。你看看是否存在其他方法来判断这个东西的？」
  ///
  /// 靠 href 里的 `-note-` / `-fig-` 是**猜**；这个字段是解析时从
  /// `epub:type` / `role` 读出来的**语义声明**，中文书同样有效。
  final bool noteRef;

  @override
  String toString() => 'PageLinkRect('
      '${rect.left.toStringAsFixed(1)},${rect.top.toStringAsFixed(1)} '
      '${rect.width.toStringAsFixed(1)}x${rect.height.toStringAsFixed(1)}'
      ' -> $href)';
}

/// 行内注释图片自己携带的弹窗文字（例如杜侃 `duokan-footnote` 把注文放在
/// `<img alt="...">` 而没有独立脚注页）。这不是磁盘链接，命中后只弹窗不跳页。
const String kInlineNoteHrefPrefix = 'notecraft-inline-note:';

/// 取回行内注释图片携带的注文；普通 href 返回 null。
String? inlineNoteTextFromHref(String href) {
  if (!href.startsWith(kInlineNoteHrefPrefix)) return null;
  final String raw = href.substring(kInlineNoteHrefPrefix.length);
  try {
    return Uri.decodeComponent(raw);
  } catch (_) {
    return raw;
  }
}

/// 站外协议前缀。mailto: / tel: 也归这里 —— 它们同样没有「页」可跳。
const List<String> _externalSchemes = <String>[
  'http://',
  'https://',
  'mailto:',
  'tel:',
  'ftp://',
];

/// 是不是站外链接。跳转层遇到它只打日志 —— 猜着丢掉等于替用户决定这本书没有外链。
bool isExternalHref(String href) {
  final String h = href.trim().toLowerCase();
  // 协议相对 URL（//host/path）也是站外。
  if (h.startsWith('//')) return true;
  for (final String s in _externalSchemes) {
    if (h.startsWith(s)) return true;
  }
  return false;
}

/// 把 href 拆成「章路径 + 锚点」。锚点做百分号解码：书里常把非 ASCII 的 id 编码过。
///
/// 返回 null 只代表「这条 href 没有可跳的目标」（空串、只有 #）。
({String path, String? fragment})? splitEpubHref(String href) {
  final String h = href.trim();
  if (h.isEmpty) return null;
  final int i = h.indexOf('#');
  final String path = i < 0 ? h : h.substring(0, i);
  final String rawFrag = i < 0 ? '' : h.substring(i + 1);
  String? fragment = rawFrag.isEmpty ? null : rawFrag;
  if (fragment != null) {
    try {
      fragment = Uri.decodeComponent(fragment);
    } on ArgumentError {
      // 编码坏掉的锚点按原文查一次：至少还能命中那些 id 里本来就有 % 的书。
      fragment = rawFrag;
    }
  }
  if (path.isEmpty && fragment == null) return null;
  return (path: path, fragment: fragment);
}

/// (当前章, href) → 全局页号（0 基）。null = 这一下不该跳。
///
/// 回退规则全在这里，宿主不再各判一遍：
///   · 外链 / 空 href / 目标章不在这本排版里 → 不跳；
///   · 同章不带锚点 → 不跳（本来就在这一章）；
///   · 跨章不带锚点 → 那一章的第一页；
///   · 锚点在这本排版里不存在（换版本书常见 id 漂移）→ 退回章首页，不崩。
int? resolveEpubLinkPage({
  required String fromChapterPath,
  required String href,
  required Map<String, int> chapterFirstPage,
  required Map<String, Map<String, int>> chapterAnchors,
}) {
  if (isExternalHref(href)) return null;
  final ({String path, String? fragment})? at = splitEpubHref(href);
  if (at == null) return null;
  final String path = at.path.isEmpty ? fromChapterPath : at.path;
  final int? first = chapterFirstPage[path];
  if (first == null) return null;
  final String? fragment = at.fragment;
  if (fragment == null) return path == fromChapterPath ? null : first;
  final int? within = chapterAnchors[path]?[fragment];
  if (within == null) return first;
  return first + within;
}

/// 纸面一点命中的链接矩形；没有就是 null。
///
/// 取**最后**一条命中的：同一处叠了两条链接时读者看到的是后画的那个。
/// Rect.contains 左闭右开，两条相邻链接的接缝因此不会同时命中。
PageLinkRect? linkAt(Iterable<PageLinkRect> links, Offset point) {
  PageLinkRect? hit;
  for (final PageLinkRect l in links) {
    if (l.rect.contains(point)) hit = l;
  }
  return hit;
}

/// 目录与正文链接共用的一张「章 → 页」索引。
///
/// 为什么要抽成一个对象：跳转与目录必须是同一套换算，各自建一份迟早会对
/// 「跨章 href 该落到哪一页」给出不同答案（真书上表现为目录对、链接差一页）。
class EpubJumpIndex {
  const EpubJumpIndex({
    required this.firstPage,
    required this.anchors,
    required this.headings,
    this.headingTops = const <String, Map<String, double>>{},
    this.anchorTops = const <String, Map<String, double>>{},
    this.anchorDebug = const <String, Map<String, String>>{},
  });

  /// 章文件全路径 → 该章第一页（全局页号）。
  final Map<String, int> firstPage;

  /// 章文件全路径 → (锚点 id → 章内页序号，0 基)。
  final Map<String, Map<String, int>> anchors;

  /// 章文件全路径 → (标题文字 → 章内页序号)，目录节点没有锚点时的退路。
  final Map<String, Map<String, int>> headings;

  /// 章文件全路径 → (标题文字 → 正文区内行顶 Y)，无fragment目录落点。
  final Map<String, Map<String, double>> headingTops;

  /// 章文件全路径 → (锚点 id → 该锚点在**那一页里的纵向起点**，纸张坐标)。
  ///
  /// 用户 2026-11-08 第 3 点：「链接跳转位置依旧不和书签跳转位置一样」——
  /// 只有页号的话，锚点落在页中间时跳过去停在页顶，看起来就偏了。
  final Map<String, Map<String, double>> anchorTops;

  /// 锚点解析的中间量（详见 `epub_layout.dart` 的 `anchorDebug`）。排查用。
  final Map<String, Map<String, String>> anchorDebug;

  /// 某个链接目标锚点的排查串。**没有就是 null**（契约见上一行注释）。
  ///
  /// 早先这里查不到时返回 `'MISS frag=… anchorKeys=…'` 串 ⟹ 调用方的
  /// `?? '-'` 永远不生效，而且「有没有」这个语义被诊断信息污染了。
  /// 诊断串挪到 [debugDumpOf]，两者各司其职。
  String? debugOf(String fromChapterPath, String href) {
    if (isExternalHref(href)) return null;
    final ({String path, String? fragment})? at = splitEpubHref(href);
    if (at == null || at.fragment == null) return null;
    final String path = at.path.isEmpty ? fromChapterPath : at.path;
    return anchorDebug[path]?[at.fragment];
  }

  /// 查不到锚点时把这一章的锚点表 dump 出来（**纯诊断**，不参与任何判据）。
  ///
  /// 用户 2026-11-20：「你好好看看日志，你的标签跳转明显就是错的。没有 dom
  /// 我们有其他索引代替啊」—— 只看「有没有这个锚点」不够，要分清是「锚点表里
  /// 根本没有」还是「有但没算出 Y」。dump 出全部 key 就能一眼看出来。
  String debugDumpOf(String fromChapterPath, String href) {
    final ({String path, String? fragment})? at = splitEpubHref(href);
    if (at == null || at.fragment == null) return 'MISS frag=-';
    final String path = at.path.isEmpty ? fromChapterPath : at.path;
    final Map<String, int>? pages = anchors[path];
    final Map<String, double>? tops = anchorTops[path];
    return 'MISS frag=' +
        at.fragment! +
        ' anchorKeys=' +
        (pages?.keys.take(30).toList().toString() ?? 'null') +
        ' topKeys=' +
        (tops?.keys.take(30).toList().toString() ?? 'null');
  }

  /// 跳转后该落在目标页的哪个纵向位置（纸张坐标，相对正文区）。
  ///
  /// 返回 null = 没有锚点 y 信息，调用方按页顶处理（与以前一致）。
  double? linkTop(String fromChapterPath, String href) {
    if (isExternalHref(href)) return null;
    final ({String path, String? fragment})? at = splitEpubHref(href);
    if (at == null) return null;
    final String path = at.path.isEmpty ? fromChapterPath : at.path;
    final String? fragment = at.fragment;
    if (fragment == null) return null;
    return anchorTops[path]?[fragment];
  }

  int? linkPage(String fromChapterPath, String href) => resolveEpubLinkPage(
        fromChapterPath: fromChapterPath,
        href: href,
        chapterFirstPage: firstPage,
        chapterAnchors: anchors,
      );
}
