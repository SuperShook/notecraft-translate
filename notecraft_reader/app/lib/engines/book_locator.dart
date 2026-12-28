// Notecraft · 稳定定位契约：把「位置」和「排版」拆开
//
// 为什么不能拿页码当位置 —— 这是整个统一阅读器的地基，想清楚再改：
//
//   PDF 的「页」是纸张自带的，固定不变。EPUB 的「页」是排版算出来的：
//   换字号、换窗宽、换纸张尺寸，同一段文字就会落到不同的页上。如果书签、
//   摘录、阅读进度都按页码存，用户调一次字号，全部错位 —— 这类 bug 修不
//   回来，因为旧页码对应的新位置已经无法还原。
//
//   所以位置用三元组 (chapter, block, charOffset)：它描述的是「第几章的第
//   几个内容块的第几个字」，只跟书的原始内容有关，跟怎么排版无关。
//   页码降级成「当前排版下的派生显示值」，随时可以从 locator 反算。
//
// 两种格式的映射（都满足「同一段文字永远得到同一个 locator」）：
//
//   EPUB → chapter = spine 序号，block = 章内块序号，charOffset = 块内字符偏移
//   PDF  → chapter = 0，        block = 页序号(0 基)，charOffset = 页内字符偏移
//
// 由此得到的直接好处：EPUB 可以「一翻到底没有页」（连续模式下同一叠纸无缝
// 堆叠，文字视觉上连成一篇长文），而定位依然精确；想要翻页模式时，只是同一
// 份排版结果换成「页与页留间距」的画法而已，两种模式共用一份排版，切换不丢位置。

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// 一页的逻辑尺寸，单位 point（1/72 英寸），与 PDF 坐标单位一致。
@immutable
class PageSize {
  const PageSize(this.width, this.height);

  final double width;
  final double height;

  /// 宽高比。纵向堆叠时用它算占位高度。
  double get aspect => height == 0 ? 1 : width / height;

  static const PageSize a4 = PageSize(595.28, 841.89);
  static const PageSize letter = PageSize(612, 792);

  /// 重新排版的电子书用的默认纸张。改这里会改变所有 EPUB 的分页结果，
  /// 别为了「看起来更宽」随手调 —— 分页位置一变，用户的书签和摘录
  /// （按 charOffset 记录）虽然不错位，但「翻到第几页」这个记忆会变。
  /// **EPUB 的纸 = A4**（用户 2026-11-20：「EPUB 的纸改成 A4」）。
  ///
  /// 早先是 420×630（电子书尺寸）。两种格式的纸不一样大，同一个页间距在
  /// 视觉上比例就不同 —— EPUB 的缝明显更宽（3pt 在 630 高的纸上占 0.48%，
  /// 在 842 高的纸上只占 0.36%）。
  ///
  /// 改成 A4 之后两种格式的纸一样大，页间距、缩放、翻页观感全部对齐。
  /// **代价**：整本重排，页码全变（旧存档的页号会偏）。
  static const PageSize ebook = a4;

  @override
  bool operator ==(Object other) =>
      other is PageSize && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'PageSize(${width.toStringAsFixed(1)}×${height.toStringAsFixed(1)})';
}

/// 与排版无关的稳定位置。
///
/// 它**不是**指针也不是索引，而是一个「内容地址」：只要书的内容不变，
/// 同一段文字在换字号、换窗宽、换主题之后都解析回同一个 locator。
@immutable
class BookLocator implements Comparable<BookLocator> {
  const BookLocator({required this.chapter, required this.block, this.charOffset = 0});

  /// 书的开头。打开一本新书时的默认位置。
  static const BookLocator start = BookLocator(chapter: 0, block: 0);

  /// 章序号（EPUB 是 spine 序号；PDF 恒为 0）。
  final int chapter;

  /// 章内块序号（PDF 下就是页序号，0 基）。
  final int block;

  /// 块内字符偏移（PDF 下是页内字符偏移）。定位到字级别才有意义 ——
  /// 摘录的起点终点都在块中间，只到块级别没法画高亮。
  final int charOffset;

  BookLocator copyWith({int? chapter, int? block, int? charOffset}) => BookLocator(
        chapter: chapter ?? this.chapter,
        block: block ?? this.block,
        charOffset: charOffset ?? this.charOffset,
      );

  @override
  int compareTo(BookLocator other) {
    if (chapter != other.chapter) return chapter.compareTo(other.chapter);
    if (block != other.block) return block.compareTo(other.block);
    return charOffset.compareTo(other.charOffset);
  }

  bool operator <(BookLocator other) => compareTo(other) < 0;
  bool operator <=(BookLocator other) => compareTo(other) <= 0;
  bool operator >(BookLocator other) => compareTo(other) > 0;
  bool operator >=(BookLocator other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      other is BookLocator &&
      other.chapter == chapter &&
      other.block == block &&
      other.charOffset == charOffset;

  @override
  int get hashCode => Object.hash(chapter, block, charOffset);

  @override
  String toString() => 'L$chapter:$block+$charOffset';
}

/// 选区在某页上占的一个矩形（页内坐标，单位 point，原点在页面左上角）。
///
/// 一行一个：跨行的选区要画成多个矩形，用一个包围盒会把行间的空白也涂上。
@immutable
class SelectionQuad {
  const SelectionQuad({required this.page, required this.rect});

  /// 这个矩形落在第几页（0 基）。
  final int page;

  /// 页内矩形。
  final ui.Rect rect;

  @override
  String toString() => 'Quad(p$page ${rect.left.toStringAsFixed(0)},${rect.top.toStringAsFixed(0)} '
      '${rect.width.toStringAsFixed(0)}×${rect.height.toStringAsFixed(0)})';
}

/// 一段选中的文字。PDF 与 EPUB 都产出这个形状，所以摘录链路只有一套。
@immutable
class BookSelection {
  const BookSelection({
    required this.start,
    required this.end,
    required this.text,
    required this.quads,
  });

  /// 起点（含）。
  final BookLocator start;

  /// 终点（不含）。
  final BookLocator end;

  /// 选中的纯文本。摘录存的就是它。
  final String text;

  /// 每一行在页面上占的矩形，按阅读顺序。用来画高亮底色。
  final List<SelectionQuad> quads;

  bool get isEmpty => text.trim().isEmpty;

  @override
  String toString() => 'BookSelection($start→$end, ${text.length}字, ${quads.length}行)';
}

/// 排版与配色规格：阅读页调字号 / 切深浅色时，把这一份丢给书重新排版。
///
/// 引擎不 import 界面层的 token，所以规格从外部传进来。EPUB 用它重新排版，
/// PDF 只用其中的配色（PDF 的版面是固定的，字号改不了）。
@immutable
class BookStyle {
  const BookStyle({
    required this.paper,
    required this.bodySize,
    required this.lineHeight,
    required this.background,
    required this.text,
    required this.muted,
    required this.link,
    required this.codeBackground,
    required this.rule,
    required this.quoteBar,
    this.fontFamily,
    this.fontFamilyFallback,
    this.honorPageBreak = true,
  });

  /// 电子书重排用的纸张尺寸。PDF 忽略它（用文档自己的页尺寸）。
  final PageSize paper;

  /// 正文字号（point）。
  final double bodySize;

  /// 行高倍数。
  final double lineHeight;

  /// 正文字体族名。
  ///
  /// 为什么必须由外面指定、不能留空让排版层自己挑：正文排版是自己建
  /// `TextPainter` 的，走不到 `ThemeData.fontFamilyFallback`。留空时取的是
  /// 平台的默认无衬线字体 —— 桌面 Web 上 Flutter 只会带上 Roboto，中文字
  /// 全都落不到字形，满页豆腐块。三端系统里的中文字体也各不相同（微软雅黑 /
  /// 苹方 / 思源），谁命中谁决定行宽，同一本书在三个设备上断页位置就会不一样。
  /// 应用自带一份字体并把族名传进来，版面才在三端完全一致。
  final String? fontFamily;

  /// 正文的字体回落链（多语言）。
  ///
  /// [fontFamily] 只保证「三端版面一致」，不保证「这门语言有字形」：自带的是
  /// Noto Sans SC，韩文 / 阿拉伯 / 泰文 / 天城文覆盖率为 **0%**。回落链是**系统
  /// 字体名**，Flutter 挨个去要，装了就命中，不进安装包。见 `demo/tokens.dart`
  /// 的 `kFontFallback`。
  final List<String>? fontFamilyFallback;

  /// 书里写的分页符要不要生效。
  ///
  /// 电子书的排版方（Sigil、Calibre、各类转换器）习惯在每一章的开头写一句
  /// `break-before: always` —— 有的是让每章另起一页，有的是为了在别的阅读器
  /// 里不被挤成半页。我们本来就按 spine 一章一章排，章与章天然分页，所以这条
  /// 声明的**唯一效果是单章内部的分页**（一章里拆成好几节的常见）。
  ///
  /// 为什么交给读者而不是我们定：它只影响页码，而我们的笔记位置用的是
  /// [BookLocator]（章 + 块 + 字偏移），重排本身不会让笔记挪位 —— 所以这是
  /// 「读者喜欢哪种翻页手感」的问题，不是数据安全问题。
  ///
  /// PDF 忽略它（页是固定的）。
  final bool honorPageBreak;

  final ui.Color background;
  final ui.Color text;
  final ui.Color muted;
  final ui.Color link;
  final ui.Color codeBackground;
  final ui.Color rule;
  final ui.Color quoteBar;

  BookStyle copyWith({
    PageSize? paper,
    double? bodySize,
    double? lineHeight,
    ui.Color? background,
    ui.Color? text,
    ui.Color? muted,
    ui.Color? link,
    ui.Color? codeBackground,
    ui.Color? rule,
    ui.Color? quoteBar,
    String? fontFamily,
    List<String>? fontFamilyFallback,
    bool? honorPageBreak,
  }) =>
      BookStyle(
        paper: paper ?? this.paper,
        bodySize: bodySize ?? this.bodySize,
        lineHeight: lineHeight ?? this.lineHeight,
        background: background ?? this.background,
        text: text ?? this.text,
        muted: muted ?? this.muted,
        link: link ?? this.link,
        codeBackground: codeBackground ?? this.codeBackground,
        rule: rule ?? this.rule,
        quoteBar: quoteBar ?? this.quoteBar,
        fontFamily: fontFamily ?? this.fontFamily,
        fontFamilyFallback: fontFamilyFallback ?? this.fontFamilyFallback,
        honorPageBreak: honorPageBreak ?? this.honorPageBreak,
      );
}

/// 能定位、能选字的书。PDF 与 EPUB 都必须实现它 —— 阅读页只认这个接口，
/// 不认「这是一本 PDF 还是一本 EPUB」。
///
/// 与 [BookSource]（见 book_model.dart）的分工：BookSource 管「怎么画出这一页」，
/// LocatableBook 管「位置怎么表达」。分开是因为 PDF 的定位能力来自 pdfrx 的
/// 文本层，EPUB 的来自自己的排版层，两件事的实现寿命不一样。
abstract class LocatableBook {
  /// 第 [page] 页（当前排版下）的位置。同步 —— 滚动时要实时算进度，
  /// 不能等 IO。
  BookLocator? locatorAtPage(int page);

  /// 页内一点落在哪个字符上。命中测试用，传入的是**页内坐标**
  /// （原点在页面左上角，单位 point），不是屏幕坐标。
  Future<BookLocator?> locatorAt(int page, ui.Offset pagePoint);

  /// 稳定位置在当前排版下落到第几页。目录跳转、恢复阅读进度用。
  Future<int> pageOf(BookLocator locator);

  /// 两点之间的选区（含 [a]，不含 [b]）。顺序反了也要能处理。
  /// 两点之间没有可选的文字时返回 null。
  Future<BookSelection?> selectionBetween(BookLocator a, BookLocator b);

  /// 当前排版与配色规格。
  BookStyle get style;

  /// 按新规格重新排版 / 重新配色。改字号或切深浅色后调用。
  /// 返回后 [pageOf] 给出的就是新排版下的页码。
  Future<void> applyStyle(BookStyle style);

  /// 章数。PDF 视为 1 章。
  int get chapterCount;

  /// 第 [chapter] 章的标题。目录没有它时兜底显示「第 N 章」。
  Future<String> chapterTitle(int chapter);
}

/// 「能重新排版」的书。
///
/// 只有 EPUB 会实现它 —— PDF 的版面是纸张自带的，改不了。阅读器用 `is`
/// 判断来**决定要不要显示字号控件**，而不是去问「你是 PDF 还是 EPUB」：
/// 前者是可扩展的能力询问，后者会把格式判断撒得到处都是。
///
/// 为什么单独一个接口而不是塞进 [BookSource]：PDF 实现它只能是个空函数，
/// 而空函数会被误调用 —— 用户改了字号、界面重排了、PDF 却没动，看起来像坏了。
/// 接口不存在，编译器就替我们挡住了这条路。
abstract class ReflowableBook {
  /// 按新规格重新排版整本。返回后 [BookSource.pageCount] 会变。
  ///
  /// 调用方负责用 [BookLocator] 记住位置再回来 —— 页码一定会变。
  Future<void> reflow(BookStyle style, {void Function(int done, int total)? onProgress});
}
