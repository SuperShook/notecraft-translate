// Notecraft · EPUB 内容层：把一章 XHTML 拆成可排版的「块」
//
// 为什么不直接把 XHTML 塞给 WebView / Html 控件：
//   那样 PDF 和 EPUB 就会走两套完全不同的渲染路径，缩放、翻页、进度、
//   主题全都要各写一遍，最后两边的手感必然不一样。用户要的是「两种格式
//   阅读体验完全相同」，唯一稳的做法是把 EPUB 也变成「一页一张位图」，
//   和 PDF 走同一条路。所以这里先把 XHTML 降维成结构极简的块序列，
//   再由布局层排成页。
//
// CSS 分两半看：**版式**一律不看（字号、行高、段距、页边距统一由排版层决定 ——
// 电子书的排版权应该交给阅读器，这本来就是 EPUB 的设计意图：它给的是「语义」，
// 不是「版式」）；**语义**那一小撮必须看（`display:none` 的隐藏、class 驱动的
// 粗斜体、下划线、等宽），否则 `class="bold"` 这类写法整段失效。
// 那一撮的解析在 epub_css.dart 里 —— 只认能认的，认不出来就整条丢掉。

import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show debugPrint, listEquals, visibleForTesting;
import 'package:highlight/highlight.dart' show Node, Result, highlight;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../../app/log.dart';
import '../../reader/epub_links.dart'
    show isExternalHref, kInlineNoteHrefPrefix;
import 'epub_css.dart';
import 'epub_fonts.dart';
import 'epub_table.dart';
import 'epub_xhtml_sanitize.dart';

/// 块的类型。排版层按它决定字号、段距、缩进。
enum BlockKind {
  heading,
  paragraph,
  listItem,
  quote,
  pre,
  image,

  /// 有固定尺寸和可绘制背景图的空装饰容器（不是正文图片）。
  backgroundBox,
  hr,

  /// 矢量插图（SVG 的图形本体，里面没有被引用的位图）。
  ///
  /// 排版层会拿 [Block.vectorSvg] 去喂 `svg_raster.dart` 那个极小光栅器：
  /// 认得出的图形（`rect`/`circle`/`path` 等）直接画出来；认不出的（`<text>`、
  /// 渐变…）才落成「矢量插图未能显示」的占位块。**总之不能让它悄悄消失** ——
  /// 一整张插图不见了，读者只会以为这本书本来就没图。
  vector,

  /// 真正的表格（行列网格）。
  ///
  /// 内容层只记「行 / 单元格 / 对齐 / 表头」，列宽、内边距、跨页全在排版层算
  /// （见 epub_layout.dart 的 `_placeTable`）。排不了真网格的表在解析阶段就退回
  /// [paragraph]（见 `_tableDegradeReason`），所以收到这一支就等于「这张表可以
  /// 按网格排」—— 排版层不必再判一次。
  table,

  /// A bounded, textless geometric vector scene (native positioned boxes).
  geometryScene,

  /// 显式分页（CSS 的 page-break-before / 一个空的 section 之类）。
  pageBreak,
}

/// One author box in a bounded geometric scene. Only raw style data and child
/// order are retained; layout computes native coordinates and paint uses Canvas.
class GeometrySceneNode {
  const GeometrySceneNode({
    required this.box,
    required this.decl,
    required this.children,
  });
  final CssBox? box;
  final CssDecl decl;
  final List<GeometrySceneNode> children;
}

class GeometryScene {
  const GeometryScene({
    required this.root,
    required this.timeline,
    required this.durationSeconds,
  });
  final GeometrySceneNode root;
  final CssRotationTimeline timeline;
  final double durationSeconds;
}

/// 一段同样式文字。
class TextRun {
  const TextRun(
    this.text, {
    this.bold = false,
    this.fontWeight,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.overline = false,
    this.decorationColorArgb,
    this.decorationStyle,
    this.textTransform,
    this.textShadow,
    this.textEmphasisStyle,
    this.textEmphasisColorArgb,
    this.textEmphasisPosition,
    this.fontKerning,
    this.fontVariantLigatures,
    this.fontVariantCaps,
    this.fontVariantNumeric,
    this.fontFeatureSettings,
    this.letterSpacingSpec,
    this.wordSpacingSpec,
    this.fontSizeScale,
    this.fontSizeAbsolutePt,
    this.code = false,
    this.fontFamilyStack,
    this.link = false,
    this.href,
    this.small = false,
    this.imagePath,
    this.imageWidth,
    this.imageHeight,
    this.imageText,
    this.imageWidthSpec,
    this.anchorId,
    this.noteRef = false,
    this.colorArgb,
    this.bgArgb,
    this.sup = false,
    this.sub = false,
  });

  final String text;

  /// 上标 / 下标（用户 2026-11-27：「上标与下标没有」）。
  ///
  /// 早先 `sup`/`sub` 和 `<small>` 共用一个 `small: true`（只缩到 0.82 倍、
  /// 没有基线偏移）⟹ 读者**看不出是上下标**，只像「这里字小一点」。
  /// 现在分开记，绘制层用 `FontFeature.superscripts/subscripts` 试真偏移，
  /// 字体没有该 OpenType 特性时至少缩到 0.72 倍（明显小于 small）。
  final bool sup;
  final bool sub;

  /// 作者指定的文字颜色（`0xAARRGGBB`）。null = 用排版层的默认字色。
  ///
  /// 用户 2026-11-27：「书里很多样式它都没有显示出来」—— 书里的红字/彩色标题
  /// 之前全被忽略。**深色纸下是否采用由绘制层按亮度决定**（解析层只如实记录）。
  final int? colorArgb;

  /// Author inline background (`span`/`mark` etc), `0xAARRGGBB`; null = none.
  /// Unlike CSS inheritance this follows the inline formatting context: an
  /// ancestor inline background paints behind its descendants until overridden.
  final int? bgArgb;

  /// **锚点标记**（2026-11-16，方案 A）：这一 run 是某个 `<a id>` 的落点。
  ///
  /// 为什么用"文字里放一个真字符"而不是另记字符偏移：
  /// 另记偏移的话，解析器的计数与排版用的文字是**两套空间**（空白折叠、行内
  /// 图片占位、切片 trim 都会让它们错位），错位量随位置变化 ⟹ 落点忽多忽少地
  /// 偏上。把锚点做成**排版文字里的一个字符**，就只有一套空间，
  /// 与 Rito 的 `node_anchors`（锚点挂在排版树的节点上）是同一个结构。
  final String? anchorId;

  /// 这条 run 是不是**注释引用**（`<a epub:type="noteref">` / `role="doc-noteref"`）。
  ///
  /// 用户 2026-11-21：「你不能根据字段判断啊，我们还有中文名的链接啊，比如图、
  /// 表、表格等。你看看是否存在其他方法来判断这个东西的？」
  ///
  /// 对 —— 靠 id 命名（`-note-` / `-fig-`）是**猜**，中文书、其他出版社的命名
  /// 全不一样。EPUB3 标准给了**语义属性**，那是书自己声明的，不依赖命名约定。
  final bool noteRef;

  final bool bold;
  final int? fontWeight;
  final bool italic;
  final bool underline;
  final bool strike;
  final bool overline;
  final int? decorationColorArgb;
  final String? decorationStyle;

  /// Per-run CSS text-transform; null inherits the block's transform.
  final String? textTransform;
  final String? textShadow;
  final String? textEmphasisStyle;
  final int? textEmphasisColorArgb;
  final String? textEmphasisPosition;
  final String? fontKerning;
  final String? fontVariantLigatures;
  final String? fontVariantCaps;
  final String? fontVariantNumeric;
  final String? fontFeatureSettings;

  /// Raw inline letter-spacing/word-spacing overrides; null uses block spec.
  final String? letterSpacingSpec;
  final String? wordSpacingSpec;

  /// Resolved inline font-size: either a factor of the containing block's
  /// computed size (nested em/% multiply) or an absolute CSS length in pt.
  final double? fontSizeScale;
  final double? fontSizeAbsolutePt;
  final bool code;

  /// 作者 CSS `font-family` 栈（继承到本 run）。null = 没声明 → 读者字体。
  final List<String>? fontFamilyStack;
  final bool link;

  /// 链接目标。站内的已解析成「章文件全路径#锚点」或纯路径，外链保留原文。
  ///
  /// 以前这里只有一个 link 布尔：点一下该去**哪一页**，那个布尔答不出来，
  /// 于是链接在排版层就退化成「蓝色加下划线的字」，点了什么也不会发生。
  final String? href;

  final bool small;

  /// 行内图片占位符：U+3000 表意空格。
  ///
  /// 选它的两个理由：**宽度正好是一个字**（1em），而且**不画任何墨**。
  /// U+FFFC（OBJECT REPLACEMENT CHARACTER）语义上更贴切，但字体多半没有这个
  /// 字形，会落成豆腐块 —— 那个方块会从图片边上露出来。
  static const String imagePlaceholder = '\uFFFC';

  /// 行内图片的 zip 内路径。非 null 时这个 run 不是文字，是一张图。
  ///
  /// 为什么要有它：中文书里不少**生僻字是用图片画的**（作者的字库没有那个字形）。
  /// 以前段落里的 `<img>` 一律被当成块级图片：单独占一整行、按原始像素放大、
  /// 前后再各加一段段间距 —— 于是正文中间插着一个大方块，整段排版全散了。
  final String? imagePath;

  /// 这张行内图的显示宽度（point）。由排版层按图片实际比例填。
  final double? imageWidth;
  final double? imageHeight;

  /// 这张图**代表的那个字**（从 `alt` / `title` 里取）。
  ///
  /// 中文书里用图片画的生僻字，排版软件导出 EPUB 时通常会把原字塞进 `alt`，
  /// 所以这串文字不用 OCR 就能拿到。它的用处有两个：
  ///   * 图挂了的时候，直接把那个字**当文字显示**，比留个洞诚实；
  ///   * 搜索与摘录要拿它把占位符换回真字（否则摘出来是一个全角空格）。
  ///
  /// 注意 `alt` 也常是「图 1-3」这种说明文字，不一定是单个字 —— 调用方自己
  /// 判断值不值得当字用（[isSingleCharacter] 就是干这个的）。
  final String? imageText;

  /// 书里给这张行内图写的宽度（`alt` 那条同款的口径：`"16"` / `"50%"`，原样）。
  ///
  /// 这一条比看上去重要：用图片画字的书**基本都会写**这个属性（排版软件导出
  /// 时算出来的就是「这个字在正文里该占多宽」）。忽略它、改用 PNG 自己的像素
  /// 尺寸，一张 64px 的方图就会显示成 48pt 高 —— 旁边正文才 16pt，于是
  /// 「图片字非常突兀、很大一个，把整个布局都弄烂了」。
  final String? imageWidthSpec;

  bool get isEmpty => text.isEmpty;

  /// 等效文本正好是一个字符 —— 这时把占位符换掉**不会**改变字符下标，
  /// 搜索/摘录的下标映射可以省掉。
  ///
  /// 用 `runes` 而不是 `length`：走图片的老书里，扩展 B 区的生僻字（代理对）
  /// 恰恰是最常见的一类，`length` 会把它们算成 2。
  bool get isSingleCharacter => (imageText?.runes.length ?? 0) == 1;

  TextRun copyWith({
    String? text,
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strike,
    String? href,
    bool? small,
    String? imagePath,
    double? imageWidth,
    double? imageHeight,
    String? imageText,
    String? imageWidthSpec,
    String? anchorId,
    bool? noteRef,
    int? colorArgb,
    int? bgArgb,
    bool? overline,
    int? decorationColorArgb,
    String? decorationStyle,
    String? textTransform,
    String? textShadow,
    String? textEmphasisStyle,
    int? textEmphasisColorArgb,
    String? textEmphasisPosition,
    String? fontKerning,
    String? fontVariantLigatures,
    String? fontVariantCaps,
    String? fontVariantNumeric,
    String? fontFeatureSettings,
    String? letterSpacingSpec,
    String? wordSpacingSpec,
    double? fontSizeScale,
    double? fontSizeAbsolutePt,
    int? fontWeight,
    bool? sup,
    bool? sub,
    List<String>? fontFamilyStack,
    bool clearImage = false,
  }) => TextRun(
    text ?? this.text,
    bold: bold ?? this.bold,
    fontWeight: fontWeight ?? this.fontWeight,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    strike: strike ?? this.strike,
    overline: overline ?? this.overline,
    decorationColorArgb: decorationColorArgb ?? this.decorationColorArgb,
    decorationStyle: decorationStyle ?? this.decorationStyle,
    textTransform: textTransform ?? this.textTransform,
    textShadow: textShadow ?? this.textShadow,
    textEmphasisStyle: textEmphasisStyle ?? this.textEmphasisStyle,
    textEmphasisColorArgb: textEmphasisColorArgb ?? this.textEmphasisColorArgb,
    textEmphasisPosition: textEmphasisPosition ?? this.textEmphasisPosition,
    fontKerning: fontKerning ?? this.fontKerning,
    fontVariantLigatures: fontVariantLigatures ?? this.fontVariantLigatures,
    fontVariantCaps: fontVariantCaps ?? this.fontVariantCaps,
    fontVariantNumeric: fontVariantNumeric ?? this.fontVariantNumeric,
    fontFeatureSettings: fontFeatureSettings ?? this.fontFeatureSettings,
    letterSpacingSpec: letterSpacingSpec ?? this.letterSpacingSpec,
    wordSpacingSpec: wordSpacingSpec ?? this.wordSpacingSpec,
    fontSizeScale: fontSizeScale ?? this.fontSizeScale,
    fontSizeAbsolutePt: fontSizeAbsolutePt ?? this.fontSizeAbsolutePt,
    code: code,
    fontFamilyStack: fontFamilyStack ?? this.fontFamilyStack,
    link: link,
    href: href ?? this.href,
    small: small ?? this.small,
    imagePath: clearImage ? null : (imagePath ?? this.imagePath),
    imageWidth: clearImage ? null : (imageWidth ?? this.imageWidth),
    imageHeight: clearImage ? null : (imageHeight ?? this.imageHeight),
    imageText: imageText ?? this.imageText,
    imageWidthSpec: clearImage ? null : (imageWidthSpec ?? this.imageWidthSpec),
    anchorId: anchorId ?? this.anchorId,
    noteRef: noteRef ?? this.noteRef,
    colorArgb: colorArgb ?? this.colorArgb,
    bgArgb: bgArgb ?? this.bgArgb,
    sup: sup ?? this.sup,
    sub: sub ?? this.sub,
  );

  /// 只保留 [start, end) 范围内的文字，其余样式不变。
  TextRun slice(int start, int end) =>
      copyWith(text: text.substring(start, end));

  @override
  String toString() =>
      'TextRun("${text.length > 24 ? '${text.substring(0, 24)}…' : text}")';
}

/// 一个表格单元格。
///
/// 为什么内容层要单独建模、而不是把一行摊平成一串带分隔符的文字（那是降级路径
/// 的样子）：算列宽需要知道「每一格自己有多长」，摊平之后这个信息就没了 ——
/// 而列宽算错的直接后果是横向溢出纸张，被画布的 ClipRRect 静默裁掉，读者只会
/// 发现右边少了半列。
class TableCell {
  const TableCell({
    required this.runs,
    required this.align,
    required this.isHeader,
    this.colSpan = 1,
    this.rowSpan = 1,
    this.bgArgb,
    this.box,
  });

  final List<TextRun> runs;

  /// 作者要求的对齐（`align` 属性 / `text-align` / class 名，判据见
  /// [tableAlignOf]）。null = 左对齐。
  final TableAlign? align;

  /// 是 `<th>`。
  final bool isHeader;

  /// 横向合并的列数。
  final int colSpan;

  /// 纵向合并的行数（1 = 不合并）。
  ///
  /// 用户 2026-11-08 第 7 点：「EPUB 的 rowspan 表格，这个该怎么做？」
  /// 以前带 rowspan 的表在解析阶段就整体降级成「一行一段」—— 内容全在但不对齐。
  /// 现在按**占位网格**处理：解析时把每个格子放进它左上角那一格，被它盖住的
  /// 位置留 null；排版时格子高度 = 它跨的那几行高度之和。
  /// 格底色（`td`/`th` 的 `background-color`），`0xAARRGGBB`。null = 无。
  ///
  /// 用户 2026-11-27：「表格和图片那里还是错的」—— 表头底色从来没画过，
  /// 因为单元格根本没有地方存它（原先只有 `isHeader` 一个布尔）。
  final int? bgArgb;

  /// The cell's own CSS box; table layout currently consumes its four padding
  /// edges. Null = no author box declarations.
  final CssBox? box;

  final int rowSpan;

  String get plainText => runs.map((r) => r.text).join();
}

/// 一个表格行。
class TableRow {
  const TableRow({required this.cells, required this.isHeader});

  final List<TableCell> cells;

  /// 是表头行（`<thead>` 里的行，或第一行全是 `<th>`）。跨页时要在新页顶端
  /// 重画 —— 否则翻到第二页只看到一堆数字，读者不知道每列是什么。
  final bool isHeader;

  int get columnCount => cells.fold(0, (a, c) => a + c.colSpan);

  String get plainText => cells.map((c) => c.plainText).join('\t');
}

/// 一张排成真网格的表格。
class TableData {
  const TableData({
    required this.rows,
    required this.columnCount,
    this.box,
    this.borderCollapse,
    this.borderSpacing,
  });

  final List<TableRow> rows;

  /// Author declarations on the `<table>` element itself (outer borders etc.).
  final CssBox? box;
  final String? borderCollapse;
  final String? borderSpacing;

  /// 列数（各行 colSpan 累加后的最大值）。比它短的行按左对齐排、右侧留空 ——
  /// HTML 里没有「短行靠右」这回事，留空就是浏览器里的样子。
  final int columnCount;
}

/// 一个排版块。
class Block {
  Block({
    required this.kind,
    this.level = 0,
    this.runs = const [],
    this.imageSrc,
    this.imageAlt,
    this.imageWidthSpec,
    this.backgroundImagePath,
    this.backgroundRepeat,
    this.backgroundPosition,
    this.backgroundSize,
    this.backgroundClip,
    this.backgroundOrigin,
    this.opacity = 1.0,
    this.vectorSvg,
    this.marker,
    this.indent = 0,
    this.anchorId,
    this.quoteDepth = 0,
    this.align,
    this.indentSpec,
    this.marginLeftSpec,
    this.box,
    this.bgArgb,
    this.lineHeightSpec,
    this.letterSpacingSpec,
    this.fontSizeSpec,
    this.resolvedFontSize,
    this.wordSpacingSpec,
    this.textDecorationStyle,
    this.verticalAlign,
    this.listStyleType,
    this.listOrdinal,
    this.textTransform,
    this.pageBreakBefore = false,
    this.pageBreakAfter = false,
    this.orphans,
    this.widows,
    this.breakInsideAvoid,
    this.table,
    this.figureGroupId,
    this.geometryScene,
  });

  final BlockKind kind;

  /// 复制一份并设置 figure 分组 id（其余字段原样）。
  /// **全量拷贝，唯一正确的重建方式**（与 [TextItem.copyWith] 同一个理由）。
  ///
  /// 用户 2026-11-27：「你为什么总是重补啊？我们是自研 epub 你为什么不从根源上
  /// 解决反而去打补丁」。`Block` 原先有**两个**手写全量拷贝：
  ///   · `withCss`（_applyBlockCss 用）—— 漏过 `figureGroupId`；
  ///   · `withFigureGroup`（容器分组用）—— 漏过 marginLeft/bg/lineHeight/
  ///     letterSpacing/fontSize **五个 CSS 字段**，而且它跑在 `_applyBlockCss`
  ///     之后 ⟹ `<figure class="box">` 这类容器的样式被整片抹掉。
  /// 现在两者都走这一个方法，加字段只改这里。
  Block copyWith({
    BlockKind? kind,
    int? level,
    List<TextRun>? runs,
    String? imageSrc,
    String? imageAlt,
    String? imageWidthSpec,
    String? backgroundImagePath,
    String? backgroundRepeat,
    String? backgroundPosition,
    String? backgroundSize,
    String? backgroundClip,
    String? backgroundOrigin,
    double? opacity,
    String? vectorSvg,
    String? marker,
    double? indent,
    String? anchorId,
    int? quoteDepth,
    String? align,
    String? indentSpec,
    String? marginLeftSpec,
    CssBox? box,
    int? bgArgb,
    String? lineHeightSpec,
    String? letterSpacingSpec,
    String? fontSizeSpec,
    BlockFontMetrics? resolvedFontSize,
    String? wordSpacingSpec,
    String? textDecorationStyle,
    String? verticalAlign,
    String? listStyleType,
    int? listOrdinal,
    String? textTransform,
    bool? pageBreakBefore,
    bool? pageBreakAfter,
    int? orphans,
    int? widows,
    bool? breakInsideAvoid,
    TableData? table,
    GeometryScene? geometryScene,
    int? figureGroupId,
  }) => Block(
    kind: kind ?? this.kind,
    level: level ?? this.level,
    runs: runs ?? this.runs,
    imageSrc: imageSrc ?? this.imageSrc,
    imageAlt: imageAlt ?? this.imageAlt,
    imageWidthSpec: imageWidthSpec ?? this.imageWidthSpec,
    backgroundImagePath: backgroundImagePath ?? this.backgroundImagePath,
    backgroundRepeat: backgroundRepeat ?? this.backgroundRepeat,
    backgroundPosition: backgroundPosition ?? this.backgroundPosition,
    backgroundSize: backgroundSize ?? this.backgroundSize,
    backgroundClip: backgroundClip ?? this.backgroundClip,
    backgroundOrigin: backgroundOrigin ?? this.backgroundOrigin,
    opacity: opacity ?? this.opacity,
    vectorSvg: vectorSvg ?? this.vectorSvg,
    marker: marker ?? this.marker,
    indent: indent ?? this.indent,
    anchorId: anchorId ?? this.anchorId,
    quoteDepth: quoteDepth ?? this.quoteDepth,
    align: align ?? this.align,
    indentSpec: indentSpec ?? this.indentSpec,
    marginLeftSpec: marginLeftSpec ?? this.marginLeftSpec,
    box: box ?? this.box,
    bgArgb: bgArgb ?? this.bgArgb,
    lineHeightSpec: lineHeightSpec ?? this.lineHeightSpec,
    letterSpacingSpec: letterSpacingSpec ?? this.letterSpacingSpec,
    fontSizeSpec: fontSizeSpec ?? this.fontSizeSpec,
    resolvedFontSize: resolvedFontSize ?? this.resolvedFontSize,
    wordSpacingSpec: wordSpacingSpec ?? this.wordSpacingSpec,
    textDecorationStyle: textDecorationStyle ?? this.textDecorationStyle,
    verticalAlign: verticalAlign ?? this.verticalAlign,
    listStyleType: listStyleType ?? this.listStyleType,
    listOrdinal: listOrdinal ?? this.listOrdinal,
    textTransform: textTransform ?? this.textTransform,
    pageBreakBefore: pageBreakBefore ?? this.pageBreakBefore,
    pageBreakAfter: pageBreakAfter ?? this.pageBreakAfter,
    orphans: orphans ?? this.orphans,
    widows: widows ?? this.widows,
    breakInsideAvoid: breakInsideAvoid ?? this.breakInsideAvoid,
    table: table ?? this.table,
    geometryScene: geometryScene ?? this.geometryScene,
    figureGroupId: figureGroupId ?? this.figureGroupId,
  );

  /// 打上 figure 分组 id（容器分组用）。
  ///
  /// **只改 id，别的一个字段都不许手工列** —— 之前这里手写了 16 个字段，
  /// 漏了 marginLeft/bg/lineHeight/letterSpacing/fontSize 五个 CSS 字段，
  /// 而它跑在 `_applyBlockCss` **之后** ⟹ `<figure class="box">` 里刚算好的
  /// 底色与字号被整片抹掉。现在只剩这一行。
  Block withFigureGroup(int g) => copyWith(figureGroupId: g);

  /// **figure 分组 id**（用户 2026-11-21：「你可以试试结构性的，毕竟这是我们自研的
  /// epub 组件，想怎么做就怎么做」）。
  ///
  /// 为什么需要它：`<figure>` 里的图片和图注被解析成**两个独立的块**，
  /// 图注浮窗要显示图片就得知道「哪个图片块和我同属一个 figure」。
  /// 早先靠「往前找 N 个块」是**启发式**，figure 结构复杂时失效。
  ///
  /// 现在：`<figure>` 开始时分配一个 id，里面所有块都带上它 ⟹ 按 id 找同组
  /// 图片，是**结构性**的。
  final int? figureGroupId;

  /// 标题层级（1–6）；列表项用作嵌套深度。
  final int level;

  final List<TextRun> runs;

  /// 图片块的 zip 内路径（已相对 zip 根归一化）。
  final String? imageSrc;
  final String? imageAlt;

  /// `<img>` 上写的 `width`，原样存着（`"50%"` / `"300"`）。null = 书里没写。
  ///
  /// **刻意不在这里换算**：百分比要等排版时才知道内容有多宽，像素要按 point
  /// 换算（CSS px 是 96/inch，我们排版用 72/inch，差 0.75），这两件事只有排版
  /// 层知道。这一层只负责如实记下「书里写过什么」。
  ///
  /// 排版时它只当**上限**用，不当目标值 —— 全局规则是「只缩不放」，否则一个
  /// 80pt 的小图标会因为书里写了 `width="100%"` 被拉到满页宽。
  final String? imageWidthSpec;

  /// 作者为固定尺寸装饰盒声明的 CSS 背景图及平铺/定位/缩放。
  final String? backgroundImagePath;
  final String? backgroundRepeat;
  final String? backgroundPosition;
  final String? backgroundSize;
  final String? backgroundClip;
  final String? backgroundOrigin;

  /// Whole fixed decoration box alpha; 1.0 keeps opaque painting.
  final double opacity;

  /// 矢量插图（`BlockKind.vector`）的 SVG 源码，原样存着。
  ///
  /// 为什么在这一层只存字符串、不解析：这一层是纯 DOM 解析，不认识 `dart:ui`
  /// 的 Path；而且**认不出来的 SVG 应该是排版层的降级行为**（画成占位块），
  /// 不是解析错误。真去画它的是 epub_layout 与 svg_raster。
  final String? vectorSvg;

  /// 列表项的符号（`•` 或 `1.`）。普通段落为 null。
  final String? marker;

  /// 左缩进，单位 point，由排版层按 level 换算后填入。
  final double indent;

  /// 元素的 id 属性。目录跳转靠它定位到「块」。
  final String? anchorId;

  /// 引用块嵌套层数，用于画左侧竖线。
  final int quoteDepth;

  /// `text-align`：`left` / `center` / `right` / `justify`，或 null。
  ///
  /// 为什么这一条可以进白名单，而 `font-size` / `margin` 不行：诗的居中、
  /// 铭文与落款的右对齐是**作者的意思**，不是版式；而字号和页边距属于
  /// 「读者自己定」的那一类。所以认这个字段，不认字号。
  final String? align;

  /// `text-indent` 的原样文本（`2em` / `24px` / `10%` / `0`），或 null。
  ///
  /// 与 [imageWidthSpec] 同一个口径：这一层不换算，换算要正文字号。
  /// `'0'` 是有意义的值 —— 它压掉中文默认的首行缩进，所以不能当「没说」。
  final String? indentSpec;

  /// 整段左缩进（`margin-left`，原样 CSS 文本）。与 [indentSpec]（只缩首行）不同。
  final String? marginLeftSpec;

  /// 盒模型（margin/padding/border/尺寸）。
  final CssBox? box;

  /// 块底色（`background-color` / `background`），`0xAARRGGBB`。null = 透明。
  final int? bgArgb;

  /// `line-height` 原样文本（倍数 / % / 长度）。null = 用 [EbookTypo.lineHeight]。
  final String? lineHeightSpec;

  /// `letter-spacing` 原样文本。null = 不额外加字距。
  final String? letterSpacingSpec;

  /// `font-size` 原样文本（`em` / `%` / `px` / `pt`）。null = 正文基准字号。
  final String? fontSizeSpec;

  /// Parse-time computed author font-size inherited from the block tree. Null
  /// for unstyled blocks/manually constructed Blocks (legacy raw-spec path).
  final BlockFontMetrics? resolvedFontSize;

  /// `word-spacing` 原样文本（`0.2em` / `4px` / `50%`）。null = 默认字距。
  ///
  /// 与 [letterSpacingSpec] 同一个口径：只存作者写了什么，不换算成点。
  final String? wordSpacingSpec;

  /// `text-decoration-style`（含 `text-decoration` 简写里的样式词）：
  /// `solid` / `double` / `dotted` / `dashed` / `wavy`。null = 没说。
  final String? textDecorationStyle;

  /// `vertical-align`：关键字（`super` / `sub` / `baseline` / `middle` /
  /// `text-top` / `text-bottom`）或带单位的长度 / 百分比，原样文本。
  ///
  /// null = 基线。这里不换算成上移多少点：换算要看字号与行高。
  final String? verticalAlign;

  /// CSS `list-style-type` resolved for this list item; null until styled or
  /// when the author did not write one.
  final String? listStyleType;

  /// 1-based ordinal of this item in its containing list. Kept separately from
  /// the rendered marker so changing list-style-type can format any counter.
  final int? listOrdinal;

  /// Visual case transform (`uppercase` / `lowercase` / `capitalize` / `none`).
  final String? textTransform;

  /// 作者说「这一块从新的一页开始」（`page-break-before: always`）。
  ///
  /// 由排版层在排这一块之前调用 `newPage()`，**不**在这里插一个
  /// `BlockKind.pageBreak` 块 —— 插块会移动后面所有块的下标，而锚点表
  /// （[ChapterContent] 的 anchors）记的正是块下标。
  final bool pageBreakBefore;

  /// 作者说「这一块结束后另起一页」。解析完成后会在块序列上折算为
  /// 下一块的 [pageBreakBefore]；章首块的 after 因而会正常落到第二页之前。
  final bool pageBreakAfter;

  /// Paged-media line-break controls. null = CSS initial values (2 / 2);
  /// breakInsideAvoid null/false = may split. These are inherited properties
  /// (orphans/widows); break-inside is applied to the blocks of its element.
  final int? orphans;
  final int? widows;
  final bool? breakInsideAvoid;

  /// 真网格表格（[BlockKind.table]）。其余块为 null。
  ///
  /// 与 [runs] 互斥：表格的文字都在单元格里，这一块的 `runs` 是空的 —— 所以
  /// 「没有 runs 就丢掉」那条清理规则必须给表格单开一路（见 `_trimBlank`）。
  final TableData? table;
  final GeometryScene? geometryScene;

  String get plainText {
    // 表格块的文字在单元格里。锚点回查、目录文字、选区搜索全都从 plainText 走，
    // 这里不并出来的话「点目录跳到那张表」会退到章首页去。
    final t = table;
    if (t != null) return t.rows.map((r) => r.plainText).join('\n');
    return runs.map((r) => r.text).join();
  }

  /// 把同一个元素上的块级 CSS 填进来 —— **继承语义**（`??` 而不是覆盖）：
  /// 内层元素自己写过的值要留住，父元素只填那些没被说过的。
  ///
  /// 这也正是「父元素的值在子元素之后写、却不会盖掉子元素」的原因：所有
  /// 块都由内向外依次打标记，父元素进来时子元素的块已经有值了。
  Block withCss({
    String? align,
    String? indentSpec,
    String? marginLeftSpec,
    CssBox? box,
    int? bgArgb,
    String? lineHeightSpec,
    String? letterSpacingSpec,
    String? fontSizeSpec,
    BlockFontMetrics? resolvedFontSize,
    String? wordSpacingSpec,
    String? textDecorationStyle,
    String? verticalAlign,
    String? listStyleType,
    String? textTransform,
    bool? pageBreakBefore,
    bool? pageBreakAfter,
    int? orphans,
    int? widows,
    bool? breakInsideAvoid,
  }) => Block(
    kind: kind,
    level: level,
    runs: runs,
    imageSrc: imageSrc,
    imageAlt: imageAlt,
    imageWidthSpec: imageWidthSpec,
    backgroundImagePath: backgroundImagePath,
    backgroundRepeat: backgroundRepeat,
    backgroundPosition: backgroundPosition,
    backgroundSize: backgroundSize,
    backgroundClip: backgroundClip,
    backgroundOrigin: backgroundOrigin,
    opacity: opacity,
    vectorSvg: vectorSvg,
    marker: marker,
    indent: indent,
    anchorId: anchorId,
    quoteDepth: quoteDepth,
    align: this.align ?? align,
    indentSpec: this.indentSpec ?? indentSpec,
    marginLeftSpec: this.marginLeftSpec ?? marginLeftSpec,
    box: this.box ?? box,
    bgArgb: this.bgArgb ?? bgArgb,
    lineHeightSpec: this.lineHeightSpec ?? lineHeightSpec,
    letterSpacingSpec: this.letterSpacingSpec ?? letterSpacingSpec,
    fontSizeSpec: this.fontSizeSpec ?? fontSizeSpec,
    resolvedFontSize: this.resolvedFontSize ?? resolvedFontSize,
    wordSpacingSpec: this.wordSpacingSpec ?? wordSpacingSpec,
    textDecorationStyle: this.textDecorationStyle ?? textDecorationStyle,
    verticalAlign: this.verticalAlign ?? verticalAlign,
    listStyleType: this.listStyleType ?? listStyleType,
    listOrdinal: listOrdinal,
    textTransform: this.textTransform ?? textTransform,
    pageBreakBefore: this.pageBreakBefore || (pageBreakBefore ?? false),
    pageBreakAfter: this.pageBreakAfter || (pageBreakAfter ?? false),
    orphans: this.orphans ?? orphans,
    widows: this.widows ?? widows,
    breakInsideAvoid: this.breakInsideAvoid ?? breakInsideAvoid,
    table: table,
    // **必须保留 figure 分组 id**（用户 2026-11-24：「你不要瞎改了，停下来和
    // 我说你为什么总是失败」）。
    //
    // 早先这里漏了它 ⟹ `_applyBlockCss` 每次重建块都把 id 清掉 ⟹ 有 CSS 的
    // 书（真实书全都有）`withGid` 恒为 0，而无 CSS 的测试通过。
    // 这就是「测试过、运行时不过」的全部原因。
    figureGroupId: figureGroupId,
  );

  @override
  String toString() =>
      'Block(${kind.name}, L$level, ${plainText.length}字'
      '${imageSrc == null ? '' : ', $imageSrc'})';
}

/// Resolved author `font-size` inherited by text blocks. Parsing does not know
/// the reader's base size, so relative values stay a factor of that base while
/// px/pt values are absolute; nested em/% then resolve against this state.
class BlockFontMetrics {
  const BlockFontMetrics({this.factor, this.absolutePt});

  final double? factor;
  final double? absolutePt;

  double resolve(double readerBase) =>
      absolutePt ?? readerBase * (factor ?? 1.0);
}

/// One author container box spanning several emitted text blocks. Its own
/// background/border/padding belong here, once, rather than being copied onto
/// every child Block as an independent decoration.
class DecoratedBlockGroup {
  const DecoratedBlockGroup({
    this.opacity = 1.0,
    required this.id,
    required this.firstBlock,
    required this.lastBlock,
    required this.box,
    required this.bgArgb,
    required this.fontSizeSpec,
    this.resolvedFontSize,
    this.backgroundImagePath,
    this.backgroundRepeat,
    this.backgroundPosition,
    this.backgroundSize,
    this.backgroundClip,
    this.backgroundOrigin,
  });

  final int id;
  final int firstBlock;
  final int lastBlock;
  final String? backgroundImagePath;
  final String? backgroundRepeat;
  final String? backgroundPosition;
  final String? backgroundSize;
  final String? backgroundClip;
  final String? backgroundOrigin;

  /// Authored group opacity (<1 only enters the supported single-block slice);
  /// 1.0 keeps legacy opaque painting. Paint-only; child blocks never inherit it.
  final double opacity;
  final CssBox? box;
  final int? bgArgb;
  final String? fontSizeSpec;
  final BlockFontMetrics? resolvedFontSize;
}

/// 解析一章 XHTML 得到的块序列。
class ChapterContent {
  ChapterContent({
    required this.blocks,
    required this.titleHint,
    required this.anchors,
    this.anchorChars = const <String, int>{},
    this.warnings = const [],
    this.groups = const <DecoratedBlockGroup>[],
    this.fontFaces = const <EpubFontFace>[],
    this.pageBackground = CssDecl.empty,
  });

  final List<Block> blocks;

  /// Computed author declarations on the root body element. Bounded page background slice
  /// reads only canonical package-local image/repeat/position/size from here; never inherited.
  final CssDecl pageBackground;

  /// 本章 <style>/外链样式表里声明的 `@font-face`（已按所在 CSS 归一化路径）。
  final List<EpubFontFace> fontFaces;
  final List<DecoratedBlockGroup> groups;

  /// 从第一个 h1/h2 或 <title> 猜的章节名。目录里没有它时用它兜底。
  final String? titleHint;

  /// 锚点 id → 块序号。目录跳转用。
  final Map<String, int> anchors;
  final Map<String, int> anchorChars;

  /// 锚点 id → **块内字符偏移**（2026-11-16 新增）。
  ///
  /// 为什么需要（用户：书内注释链接跳转总差一页）：`anchors` 只到**块**粒度，
  /// 行内锚点（`<p>正文<a id="fn1"/>更多</p>`）于是被记成"这一段的开头"。
  /// 段落一旦跨页，脚注号可能在第二页，而跳转落到第一页 ⟹ 差一页。
  ///
  /// 有了块内字符偏移，排版后可以问"这个字符落在第几行/第几页"，
  /// 与浏览器用 `getBoundingClientRect()` 解析 DOM Range 是同一件事
  /// （见 `reader/paged/text_anchor.dart` 的说明）。
  ///
  /// 缺省 0：块级 id（`<p id="x">`）与未知情况都按块首处理，与旧行为一致。

  /// 这一章里「内容掉了但没崩」的记录（SVG 光栅化不了、图片路径找不到…）。
  ///
  /// 存在的理由：这些东西以前是**静默**消失的 —— 封面变全白、整页缺图，
  /// 而调用方一无所知，只能靠用户来报「这本书怎么是白的」。
  final List<String> warnings;
}

// ── 解析 ────────────────────────────────────────────────────────────────

/// 把一章 XHTML 解析成块序列。
///
/// [resolveHref] 把 XHTML 里的相对引用（图片）解析成 zip 内路径；
/// [resolveAnchor] 把 `#id` 形式的站内链接解析成「另一个文件的 锚点」，
/// 现阶段只用于保留链接样式，不做跳转。
/// [readText] 按 zip 内路径读文本，只在两处会用：读外链样式表，
/// 以及把 `<img src="cover.svg">` 里包着的那张位图挖出来。
/// 给不了就跳过这两件事（各记一条 warning，不静默）。
ChapterContent parseChapterHtml(
  String htmlText, {
  required String basePath,
  required String Function(String basePath, String href) resolveHref,
  String? Function(String path)? readText,

  /// 只给回归测试用：跳过自闭合预处理，用来现场复现「修复前」的块数
  /// （8 块 / 0 图片块）。生产调用一律不传。
  @visibleForTesting bool skipSelfClosingSanitize = false,
}) {
  // XHTML 允许把非空元素写成自闭合（`<span epub:type="pagebreak" />`），
  // HTML5 解析器不认：span 会一直开着，把后面的 p / figure / table / 标题
  // 全吞成它的行内内容 —— 同一段 c03.xhtml 因此从 145 块 / 10 图片块塌成
  // 8 块 / 0 图片块（详见 epub_xhtml_sanitize.dart 的说明与实测数字）。
  // 在入口做一次，所有调用方自动受益，调用方不要各自预处理。
  final doc = html_parser.parse(
    skipSelfClosingSanitize ? htmlText : sanitizeXhtmlSelfClosing(htmlText),
  );

  // 样式要在摘掉 <style> 之前收集 —— 摘掉之后就没了。
  final css = CssSheet.fromDocument(
    doc,
    resolvePath: (href) => resolveHref(basePath, href),
    readText: readText,
    basePath: basePath,
  );

  // 解析前先摘掉 script / style：它们既不该显示，文本混进去也会污染排版。
  for (final n in doc.querySelectorAll(
    'script, style, head link, head meta, svg title',
  )) {
    n.remove();
  }

  final body = doc.body ?? doc.documentElement;
  final CssDecl pageBackground = body == null
      ? CssDecl.empty
      : css.declFor(
          body,
          inline: (body.attributes['style'] ?? '').trim().isEmpty
              ? CssDecl.empty
              : CssSheet.parseInline(
                  body.attributes['style']!,
                  basePath: basePath,
                ),
        );
  final blocks = <Block>[];
  final anchors = <String, int>{};

  /// 当前 figure 分组 id（null = 不在 figure 里）。
  int? figureGroup;

  /// 下一个 figure 分组 id。
  int nextFigureGroup = 0;
  final anchorChars = <String, int>{};
  final warnings = <String>[];
  final groups = <DecoratedBlockGroup>[];

  if (body != null) {
    _walk(
      body,
      _Ctx(
        basePath: basePath,
        resolveHref: resolveHref,
        blocks: blocks,
        anchors: anchors,
        anchorChars: anchorChars,
        warnings: warnings,
        css: css,
        readText: readText,
        style: const _InlineStyle(),
        listStack: const [],
        groups: groups,
      ),
    );
  }

  // title 兜底：<title> 是章节名最可靠的来源之一。
  final titleEl = doc.querySelector('title');
  final titleHint =
      _clean(titleEl?.text) ??
      blocks
          .where((b) => b.kind == BlockKind.heading)
          .map((b) => b.plainText.trim())
          .firstOrNull;

  // **锚点的块下标要跟着裁剪重映射**（否则整体错位，落点跑到前一段开头）。
  final ({List<Block> blocks, List<int> remap}) trimmed = _trimBlankWithMap(
    blocks,
  );
  final Map<String, int> fixedAnchors = <String, int>{};
  final Map<String, int> fixedAnchorChars = <String, int>{};
  for (final MapEntry<String, int> a in anchors.entries) {
    final int old = a.value;
    if (old < 0 || old >= trimmed.remap.length) continue;
    final int nw = trimmed.remap[old];
    if (nw < 0) continue; // 它指向的块被裁掉了：这个锚点失效，宁可丢掉
    fixedAnchors[a.key] = nw;
    final int? c = anchorChars[a.key];
    if (c != null) fixedAnchorChars[a.key] = c;
  }
  // `break-after` / `page-break-after` 属于前一块的结束边界；排版层只消费
  // `pageBreakBefore`，所以在保持块数量/下标不变的前提下折算到下一块。
  final List<Block> layBlocks = _applyListStyleToMarkers(
    _foldPageBreakAfter(trimmed.blocks),
  );
  final List<DecoratedBlockGroup> fixedGroups = <DecoratedBlockGroup>[];
  for (final DecoratedBlockGroup g in groups) {
    final List<int> mapped = <int>[
      for (
        int i = g.firstBlock;
        i <= g.lastBlock && i < trimmed.remap.length;
        i++
      )
        if (trimmed.remap[i] >= 0) trimmed.remap[i],
    ];
    if (mapped.isEmpty) continue;
    fixedGroups.add(
      DecoratedBlockGroup(
        id: g.id,
        opacity: g.opacity,
        firstBlock: mapped.reduce(math.min),
        lastBlock: mapped.reduce(math.max),
        box: g.box,
        bgArgb: g.bgArgb,
        fontSizeSpec: g.fontSizeSpec,
        resolvedFontSize: g.resolvedFontSize,
        backgroundImagePath: g.backgroundImagePath,
        backgroundRepeat: g.backgroundRepeat,
        backgroundPosition: g.backgroundPosition,
        backgroundSize: g.backgroundSize,
        backgroundClip: g.backgroundClip,
        backgroundOrigin: g.backgroundOrigin,
      ),
    );
  }
  return ChapterContent(
    blocks: layBlocks,
    titleHint: (titleHint?.isEmpty ?? true) ? null : titleHint,
    anchors: fixedAnchors,
    anchorChars: fixedAnchorChars,
    warnings: warnings,
    groups: fixedGroups,
    fontFaces: css.faces,
    pageBackground: pageBackground,
  );
}

/// 锚点标记字符：零宽空格。
///
/// 解析时插在每个 `<a id>` 的落点上，排版后用它把"锚点"变成"文字里的一个字符"
/// —— 见 [TextRun.anchorId] 的说明。
const String kAnchorMark = '\u200B';

class _InlineStyle {
  const _InlineStyle({
    this.bold = false,
    this.fontWeight,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.overline = false,
    this.decorationColorArgb,
    this.decorationStyle,
    this.textTransform,
    this.textShadow,
    this.textEmphasisStyle,
    this.textEmphasisColorArgb,
    this.textEmphasisPosition,
    this.fontKerning,
    this.fontVariantLigatures,
    this.fontVariantCaps,
    this.fontVariantNumeric,
    this.fontFeatureSettings,
    this.letterSpacingSpec,
    this.wordSpacingSpec,
    this.fontSizeScale,
    this.fontSizeAbsolutePt,
    this.code = false,
    this.fontFamilyStack,
    this.link = false,
    this.small = false,
    this.href,
    this.noteRef = false,
    this.colorArgb,
    this.bgArgb,
    this.sup = false,
    this.sub = false,
  });

  final bool bold, italic, underline, strike, code, link, small;
  final int? fontWeight;

  /// 上标 / 下标（与 [small] 分开：small 只是小一号，这两个要基线偏移）。
  final bool sup;
  final bool sub;

  /// 作者指定的文字颜色（`0xAARRGGBB`）。null = 没说 ⟹ 继承上层。
  final int? colorArgb;

  /// Inline background currently in effect; null = no highlight.
  final int? bgArgb;
  final bool overline;
  final int? decorationColorArgb;
  final String? decorationStyle;
  final String? textTransform;
  final String? textShadow;
  final String? textEmphasisStyle;
  final int? textEmphasisColorArgb;
  final String? textEmphasisPosition;
  final String? fontKerning;
  final String? fontVariantLigatures;
  final String? fontVariantCaps;
  final String? fontVariantNumeric;
  final String? fontFeatureSettings;
  final String? letterSpacingSpec;
  final String? wordSpacingSpec;
  final double? fontSizeScale;
  final double? fontSizeAbsolutePt;

  /// 作者 font-family 栈；null = 未声明（继承外层，否则读者字体）。
  final List<String>? fontFamilyStack;

  /// 当前所在链接的目标；null = 不在链接里。
  ///
  /// 用「没写就继承外层」而不是「没写就清空」：嵌套标记（a > span > sup）
  /// 每一层都会 merge 一次，清空会让锚点在中途丢掉。
  final String? href;

  /// 这条链接是不是注释引用（`epub:type="noteref"` / `role="doc-noteref"`）。
  final bool noteRef;

  _InlineStyle merge({
    bool? bold,
    int? fontWeight,
    int? fontWeightStep,
    bool? italic,
    bool? underline,
    bool? strike,
    bool? overline,
    int? decorationColorArgb,
    String? decorationStyle,
    String? textTransform,
    String? textShadow,
    String? textEmphasisStyle,
    int? textEmphasisColorArgb,
    String? textEmphasisPosition,
    String? fontKerning,
    String? fontVariantLigatures,
    String? fontVariantCaps,
    String? fontVariantNumeric,
    String? fontFeatureSettings,
    String? letterSpacingSpec,
    String? wordSpacingSpec,
    String? fontSizeSpec,
    bool? code,
    List<String>? fontFamilyStack,
    bool clearFontFamily = false,
    bool? link,
    bool? small,
    String? href,
    bool? noteRef,
    int? colorArgb,
    int? bgArgb,
    bool? sup,
    bool? sub,
  }) {
    final bool nextBold = bold ?? this.bold;
    int? nextWeight = fontWeight ?? this.fontWeight;
    if (fontWeightStep != null) {
      nextWeight = _relativeFontWeight(
        this.fontWeight ?? (this.bold ? 700 : 400),
        fontWeightStep,
      );
    }
    double? nextFontScale = fontSizeScale;
    double? nextFontPt = fontSizeAbsolutePt;
    if (fontSizeSpec != null) {
      final ({double? factor, double? absolutePt})? parsed =
          _inlineFontSizeContribution(fontSizeSpec);
      if (parsed != null) {
        if (parsed.absolutePt != null) {
          nextFontPt = parsed.absolutePt;
          nextFontScale = null;
        } else if (parsed.factor != null) {
          if (nextFontPt != null) {
            nextFontPt *= parsed.factor!;
          } else {
            nextFontScale = (nextFontScale ?? 1.0) * parsed.factor!;
          }
        }
      }
    }
    return _InlineStyle(
      bold: nextBold,
      fontWeight: nextWeight,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      strike: strike ?? this.strike,
      overline: overline ?? this.overline,
      decorationColorArgb: decorationColorArgb ?? this.decorationColorArgb,
      decorationStyle: decorationStyle ?? this.decorationStyle,
      textTransform: textTransform ?? this.textTransform,
      textShadow: textShadow ?? this.textShadow,
      textEmphasisStyle: textEmphasisStyle ?? this.textEmphasisStyle,
      textEmphasisColorArgb:
          textEmphasisColorArgb ?? this.textEmphasisColorArgb,
      textEmphasisPosition: textEmphasisPosition ?? this.textEmphasisPosition,
      fontKerning: fontKerning ?? this.fontKerning,
      fontVariantLigatures: fontVariantLigatures ?? this.fontVariantLigatures,
      fontVariantCaps: fontVariantCaps ?? this.fontVariantCaps,
      fontVariantNumeric: fontVariantNumeric ?? this.fontVariantNumeric,
      fontFeatureSettings: fontFeatureSettings ?? this.fontFeatureSettings,
      letterSpacingSpec: letterSpacingSpec ?? this.letterSpacingSpec,
      wordSpacingSpec: wordSpacingSpec ?? this.wordSpacingSpec,
      fontSizeScale: nextFontScale,
      fontSizeAbsolutePt: nextFontPt,
      code: code ?? this.code,
      fontFamilyStack: clearFontFamily
          ? null
          : (fontFamilyStack ?? this.fontFamilyStack),
      link: link ?? this.link,
      small: small ?? this.small,
      href: href ?? this.href,
      noteRef: noteRef ?? this.noteRef,
      colorArgb: colorArgb ?? this.colorArgb,
      bgArgb: bgArgb ?? this.bgArgb,
      sup: sup ?? this.sup,
      sub: sub ?? this.sub,
    );
  }
}

/// CSS Fonts 9-step relative bolder/lighter mapping over inherited weight.
int _relativeFontWeight(int inherited, int step) {
  if (step > 0) {
    if (inherited < 350) return 400;
    if (inherited < 550) return 700;
    return 900;
  }
  if (inherited < 550) return 100;
  if (inherited < 750) return 400;
  return 700;
}

/// Resolve one inline `font-size` declaration against its parent inline style.
/// Relative em/% multiply (including nested spans); px/pt produce an absolute
/// size that following em/% children scale. `rem` is approximated relative to
/// the containing block because parsing does not know the reader's base size.
({double? factor, double? absolutePt})? _inlineFontSizeContribution(
  String spec,
) {
  final String v = spec.trim().toLowerCase();
  final double? n = double.tryParse(
    v.replaceAll(RegExp(r'[a-z%]+$'), '').trim(),
  );
  if (n == null || n <= 0) return null;
  if (v.endsWith('px')) return (factor: null, absolutePt: n * 0.75);
  if (v.endsWith('pt')) return (factor: null, absolutePt: n);
  if (v.endsWith('%')) return (factor: n / 100, absolutePt: null);
  if (v.endsWith('em')) return (factor: n, absolutePt: null); // incl. rem
  return null;
}

/// Apply authored `::first-letter` typography to the first visible grapheme of
/// [runs] by splitting only that run. This is a raised initial (inline enlarged
/// first glyph); true multi-line float drop caps are intentionally separate.
/// The concatenation of all runs stays byte-for-byte identical (UTF-16 offsets
/// used by anchors/selection are unchanged).
List<TextRun> _applyFirstLetter(List<TextRun> runs, CssDecl? d) {
  if (d == null || runs.isEmpty) return runs;
  final bool hasStyle = d.fontSizeSpec != null ||
      d.colorArgb != null ||
      d.bgArgb != null ||
      d.bold != null ||
      d.fontWeight != null ||
      d.italic != null ||
      d.underline != null ||
      d.strike != null ||
      d.textShadow != null ||
      d.fontFamilyStack != null ||
      d.letterSpacingSpec != null;
  if (!hasStyle) return runs;
  final RegExp visible = RegExp(r'[^\s\u200b\ufeff]');
  for (int i = 0; i < runs.length; i++) {
    final TextRun r = runs[i];
    if (r.imagePath != null || r.text.isEmpty) continue;
    final RegExpMatch? m = visible.firstMatch(r.text);
    if (m == null) continue;
    final int start = m.start;
    // CSS first-letter includes opening punctuation immediately before the
    // first letter ("\"Once", "\u201cOnce", "(A)") and any combining marks
    // attached to that first grapheme. Keep these code units together so the
    // enlarged initial does not style only the quote and leave its letter small.
    int end = start;
    const String leadingPunct = '\"\'\u2018\u2019\u201c\u201d\u00ab\u00bb\u2039\u203a'
        '\u300c\u300d\u300e\u300f\uff02\uff07\uff08\uff09'
        '()[]{}<>\u3008\u3009\u300a\u300b\u3010\u3011\u3014\u3015\u3018\u3019\u301a\u301b';
    bool consumedBase = false;
    while (end < r.text.length) {
      final int cu = r.text.codeUnitAt(end);
      if (cu >= 0xD800 && cu <= 0xDBFF && end + 1 < r.text.length) {
        final String pair = r.text.substring(end, end + 2);
        final bool punct = !consumedBase && leadingPunct.contains(pair);
        end += 2;
        if (!punct) consumedBase = true;
        continue;
      }
      final String ch = String.fromCharCode(cu);
      final bool combining = (cu >= 0x0300 && cu <= 0x036F) ||
          (cu >= 0x1AB0 && cu <= 0x1AFF) ||
          (cu >= 0x1DC0 && cu <= 0x1DFF) ||
          (cu >= 0x20D0 && cu <= 0x20FF) ||
          (cu >= 0xFE20 && cu <= 0xFE2F) ||
          cu == 0xFE0E || cu == 0xFE0F;
      if (consumedBase) {
        if (!combining) break;
      } else if (leadingPunct.contains(ch)) {
        // Leading quote/bracket belongs to the first-letter styling run.
      } else {
        consumedBase = true;
      }
      end += ch.length;
    }
    final String ch = r.text.substring(start, end);
    double? scale = r.fontSizeScale;
    double? absPt = r.fontSizeAbsolutePt;
    if (d.fontSizeSpec != null) {
      final ({double? factor, double? absolutePt})? p =
          _inlineFontSizeContribution(d.fontSizeSpec!);
      if (p != null) {
        if (p.absolutePt != null) {
          absPt = p.absolutePt;
          scale = null;
        } else if (p.factor != null) {
          if (absPt != null) {
            absPt *= p.factor!;
          } else {
            scale = (scale ?? 1.0) * p.factor!;
          }
        }
      }
    }
    TextRun styled = r.copyWith(
      text: ch,
      fontSizeScale: scale,
      fontSizeAbsolutePt: absPt,
      bold: d.bold ?? (d.fontWeight != null ? d.fontWeight! >= 600 : null),
      fontWeight: d.fontWeight,
      italic: d.italic,
      underline: d.underline,
      strike: d.strike,
      colorArgb: d.colorArgb,
      bgArgb: d.bgArgb,
      textShadow: d.textShadow,
      fontFamilyStack: d.fontFamilyStack,
      letterSpacingSpec: d.letterSpacingSpec,
    );
    final List<TextRun> out = <TextRun>[
      ...runs.take(i),
      if (start > 0) r.copyWith(text: r.text.substring(0, start)),
      styled,
      if (end < r.text.length) r.copyWith(text: r.text.substring(end)),
      ...runs.skip(i + 1),
    ];
    return out;
  }
  return runs;
}

/// 当前打开列表的计数状态。`index` 是下一项的编号（reversed 时递减）。
class _ListCursor {
  _ListCursor({
    required this.tag,
    required this.index,
    required this.type,
    required this.reversed,
  });

  final String tag;
  int index;
  final String type;
  final bool reversed;
}

class _Ctx {
  _Ctx({
    required this.basePath,
    required this.resolveHref,
    required this.blocks,
    required this.anchors,
    required this.anchorChars,
    required this.warnings,
    required this.css,
    required this.readText,
    required this.style,
    required this.listStack,
    required this.groups,
    this.figureGroup,
    this.blockFont,
    List<int>? figureSeq,
  }) : figureSeq = figureSeq ?? <int>[0];

  final String basePath;
  final String Function(String, String) resolveHref;
  final List<Block> blocks;
  final Map<String, int> anchors;

  /// 锚点 id → 块内字符偏移（2026-11-16）。见 [ChapterContent.anchorChars]。
  final Map<String, int> anchorChars;
  final List<String> warnings;

  /// 当前 figure 分组 id（null = 不在 figure 里）。
  ///
  /// 用户 2026-11-21：「你可以试试结构性的，毕竟这是我们自研的 epub 组件，
  /// 想怎么做就怎么做」。
  int? figureGroup;

  /// 下一个 figure 分组 id。
  /// **共享可变容器**（用户 2026-11-21：「图/表格依旧空白」）。
  ///
  /// 早先是 `int nextFigureGroup = 0` —— 但 `_walkElementBody` 里
  /// `ctx = ctx.withStyle(...)` 会**新建** `_Ctx`，`ctx.nextFigureGroup++`
  /// 改的是新实例，而 `_walkElement` 读的是旧实例 ⟹ 每次 figure 都从 0 开始
  /// ⟹ 所有 figure 拿到同一个 id ⟹ 浮窗按 id 找到的永远是第一张图。
  ///
  /// 用 `List<int>` 当容器：所有 `_Ctx` 副本共享同一个对象，`[0]++` 全局生效。
  final List<int> figureSeq;
  final CssSheet css;

  /// 读 zip 内文本文件。只在「读外链样式表」和「挖 SVG 里包的位图」时用。
  final String? Function(String path)? readText;

  final _InlineStyle style;

  /// 列表嵌套栈：记录每个列表的记号类型、计数方向与下一项编号。
  final List<_ListCursor> listStack;

  /// Shared registry of decorated multi-block containers.
  final List<DecoratedBlockGroup> groups;

  /// Computed author font-size inherited from enclosing block elements during
  /// parsing. Null = no author font-size declaration on any ancestor.
  final BlockFontMetrics? blockFont;

  /// 换一段样式，其它状态（块表、锚点、告警表）原样共享 —— **不能新建**，
  /// 否则新表里的块和锚点就写不回调用方手里了。
  _Ctx withStyle(_InlineStyle style) => _Ctx(
    basePath: basePath,
    resolveHref: resolveHref,
    blocks: blocks,
    anchors: anchors,
    anchorChars: anchorChars,
    warnings: warnings,
    css: css,
    readText: readText,
    style: style,
    listStack: listStack,
    groups: groups,
    blockFont: blockFont,
    // **figure 分组状态必须带过去**（用户 2026-11-21：「图/表格依旧空白」）。
    //
    // 早先 `withStyle` / `copyWith` 新建 `_Ctx` 时没传这两个字段 ⟹ 每次
    // 换样式都重置成 `null` / `0` ⟹ 所有 figure 都拿到同一个 id `0` ⟹
    // 浮窗按 id 找到的永远是**第一张图**。
    figureGroup: figureGroup,
    figureSeq: figureSeq,
  );

  _Ctx copyWith({_InlineStyle? style, List<_ListCursor>? listStack}) => _Ctx(
    basePath: basePath,
    resolveHref: resolveHref,
    blocks: blocks,
    anchors: anchors,
    anchorChars: anchorChars,
    warnings: warnings,
    css: css,
    readText: readText,
    style: style ?? this.style,
    listStack: listStack ?? this.listStack,
    groups: groups,
    blockFont: blockFont,
    // 同上：figure 分组状态必须带过去。
    figureGroup: figureGroup,
    figureSeq: figureSeq,
  );

  _Ctx withBlockFont(BlockFontMetrics? font) => _Ctx(
    basePath: basePath,
    resolveHref: resolveHref,
    blocks: blocks,
    anchors: anchors,
    anchorChars: anchorChars,
    warnings: warnings,
    css: css,
    readText: readText,
    style: style,
    listStack: listStack,
    groups: groups,
    blockFont: font,
    figureGroup: figureGroup,
    figureSeq: figureSeq,
  );
}

/// 块级元素集合。不在其中的按行内元素处理，文字并入当前段落。
const _blockTags = {
  'p',
  'div',
  'section',
  'article',
  'aside',
  'header',
  'footer',
  'main',
  'nav',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'ul',
  'ol',
  'li',
  'dl',
  'dt',
  'dd',
  'blockquote',
  'pre',
  'figure',
  'figcaption',
  'table',
  'tr',
  'td',
  'th',
  'hr',
  'br',
  'img',
  'center',
  'body',
  'html',
  'fieldset',
  'form',
  'address',
};

void _walk(dom.Node node, _Ctx ctx) {
  for (final child in node.nodes) {
    if (child is dom.Text) {
      // 纯空白文本节点不产生内容（XHTML 里缩进换行很常见）。
      if (child.text.trim().isEmpty) continue;
      _emitText(_clean(child.text) ?? '', ctx);
      continue;
    }
    if (child is! dom.Element) continue;
    _walkElement(child, ctx);
  }
}

/// Resolve one element's `font-size` against inherited computed author state.
/// Relative em/% multiply the parent's computed size; px/pt become absolute;
/// rem is relative to the reader's root base (author `<html>` rules are not
/// parsed here, so this is intentionally the root approximation). Invalid or
/// positive-size-unsupported values preserve the parent state.
BlockFontMetrics? _advanceBlockFont(BlockFontMetrics? parent, String? spec) {
  final String? raw = spec?.trim();
  if (raw == null || raw.isEmpty) return parent;
  final String v = raw.toLowerCase();
  if (!v.endsWith('rem') &&
      !v.endsWith('em') &&
      !v.endsWith('%') &&
      !v.endsWith('px') &&
      !v.endsWith('pt')) {
    return parent;
  }
  final double? n = double.tryParse(
    v.replaceAll(RegExp(r'[a-z%]+$'), '').trim(),
  );
  if (n == null || !n.isFinite || n <= 0) return parent;
  if (v.endsWith('rem')) return BlockFontMetrics(factor: n);
  if (v.endsWith('px')) return BlockFontMetrics(absolutePt: n * 0.75);
  if (v.endsWith('pt')) return BlockFontMetrics(absolutePt: n);
  final double ratio = v.endsWith('%') ? n / 100.0 : n;
  if (parent?.absolutePt != null) {
    return BlockFontMetrics(absolutePt: parent!.absolutePt! * ratio);
  }
  return BlockFontMetrics(factor: (parent?.factor ?? 1.0) * ratio);
}

void _applyBlockFont(List<Block> out, int from, BlockFontMetrics? font) {
  if (font == null) return;
  for (int i = from; i < out.length; i++) {
    out[i] = out[i].withCss(resolvedFontSize: font);
  }
}

/// 把一个元素（连同它的子树）翻成块。
///
/// 这一层壳只做两件事：算出这一层元素身上的 CSS，然后**给这次调用产生的
/// 所有块打上块级标记**。真正的分派在 [_walkElementBody]。
///
/// 为什么要在外面套一层：`text-align` / `text-indent` / `page-break-before`
/// 写在哪个元素上是不一定的 —— 可能写在 `<p>` 上，也可能写在一个包住整节
/// 的 `<div class="poem">` 上。后者要求「这次调用产出的每一块都继承它」，
/// 而那需要知道这次调用从第几块开始写起。放在里面做的话，每个 `case` 都得
/// 自己记一遍、自己 return 一遍。
/// Recognizes a small, textless, pure-CSS geometric illustration with one
/// bounded rotation timeline. It becomes one atomic block rather than being
/// flattened into unrelated leaf backgrounds.
GeometryScene? _tryBuildGeometryScene(
  dom.Element root,
  _Ctx ctx,
  CssDecl rootDecl,
) {
  if (ctx.css.rotationKeyframes.isEmpty ||
      (root.localName?.toLowerCase() ?? '') != 'div')
    return null;
  final String? anim = rootDecl.animationName;
  final CssRotationTimeline? timeline = anim == null
      ? null
      : ctx.css.rotationKeyframes[anim];
  final double? duration = rootDecl.animationDurationSeconds;
  if (timeline == null || duration == null || duration <= 0 || duration > 60)
    return null;
  int count = 0;
  final Set<int> colors = <int>{};
  GeometrySceneNode? build(dom.Element el, int depth, CssDecl? precomputed) {
    if (depth > 8 || ++count > 32) return null;
    if ((el.localName?.toLowerCase() ?? '') != 'div') return null;
    for (final dom.Node n in el.nodes) {
      if (n is dom.Text &&
          n.text.replaceAll(RegExp(r'[\s\u00a0\u3000]+'), '').isNotEmpty)
        return null;
      if (n is dom.Element && n.localName?.toLowerCase() != 'div') return null;
    }
    final CssDecl d =
        precomputed ??
        ctx.css.declFor(
          el,
          inline: el.attributes['style'] == null
              ? CssDecl.empty
              : CssSheet.parseInline(el.attributes['style']!),
        );
    final CssBox? b = d.box;
    if (b?.width == null || b?.height == null || d.bgArgb == null) return null;
    colors.add(d.bgArgb!);
    final List<GeometrySceneNode> children = <GeometrySceneNode>[];
    for (final dom.Element c in el.children) {
      final GeometrySceneNode? child = build(c, depth + 1, null);
      if (child == null) return null;
      children.add(child);
    }
    return GeometrySceneNode(box: b, decl: d, children: children);
  }

  final GeometrySceneNode? tree = build(root, 0, rootDecl);
  if (tree == null || count < 3 || colors.length < 2) return null;
  return GeometryScene(
    root: tree,
    timeline: timeline,
    durationSeconds: duration,
  );
}

void _walkElement(dom.Element el, _Ctx ctx) {
  final rawInline = el.attributes['style'];
  final decl = ctx.css.declFor(
    el,
    inline: rawInline == null ? CssDecl.empty : CssSheet.parseInline(rawInline),
  );
  if (decl.hidden == true) return;
  final GeometryScene? geometry = _tryBuildGeometryScene(el, ctx, decl);
  if (geometry != null) {
    ctx.blocks.add(
      Block(kind: BlockKind.geometryScene, geometryScene: geometry),
    );
    return;
  }
  // 不是观感问题：以前它会漏出来，读者会看到本该藏起来的答案与旁注。
  if (decl.hidden == true) return;

  // Inherited author font-size is computed before descending so nested blocks
  // multiply against their parent's resolved size, not every level against the
  // reader baseline. Blocks emitted below record this computed state; the
  // parent's later post-order write cannot overwrite a child's own value.
  final BlockFontMetrics? nextFont = _advanceBlockFont(
    ctx.blockFont,
    decl.fontSizeSpec,
  );
  ctx = ctx.withBlockFont(nextFont);

  final from = ctx.blocks.length;
  // **进入前记下当前 figure 分组**（用户 2026-11-21：「图和表格现在都不显示在
  // 浮窗里了」）。
  //
  // 早先在 `_walkElementBody` **之后**读 `ctx.figureGroup` —— 但 `<figure>`
  // 分支在返回前已经把它恢复成 `prevGroup`（null）⟹ 出口读到的是 null ⟹
  // 一个块都没打上分组 id ⟹ 浮窗找不到图片和表格。
  //
  // 现在：**进入前**记下，出口用它。`<figure>` 分支自己也会设置，但那是给
  // 子树用的；这一层要的是「我这次调用属于哪个 figure」。
  // **容器组**（用户 2026-11-27：「没有 <figure> 格式它咋写的格式我看看能不能
  // 通用化」）。
  //
  // `<figure>` 之外，大量中文书把图和图注放在**同一个普通容器**里，实测两本书：
  //   · `<div class="chatu"><img/><p class="tushuo center">图1</p></div>`
  //   · `<div class="chatu"><img class="width40"/></div>` 后跟 `<h5>图1.1</h5>`
  // 前者同容器、后者跨容器 —— 所以「同容器」能覆盖一部分，不是全部。
  //
  // 判据（结构性，**不看 class 名**）：该元素是块容器、直接子节点里既有图片
  // 又有文本 ⟹ 给它一个分组 id，这次调用产出的块都带上。
  //
  // 只在「图 + 文本同容器」时分组：普通正文 `<div>` 不分组 —— 否则整章一个
  // 组，组高永远装不下，会满页空白。
  final int? savedGroup = ctx.figureGroup;
  if (savedGroup == null && _containerHasImageAndText(el)) {
    ctx.figureGroup = ctx.figureSeq[0]++;
  }

  final int? g = ctx.figureGroup;
  _walkElementBody(el, ctx, decl);
  final String tagName = el.localName?.toLowerCase() ?? '';
  // Fixed-size empty author boxes can be visible even with no text or <img>:
  // their pixels come entirely from CSS background-image. Keep them as native
  // decoration blocks instead of letting _walk produce nothing and vanish.
  final String? bgPath = decl.backgroundImagePath;
  final bool hasPaintedBackground =
      (bgPath != 'none' && bgPath != null) || decl.bgArgb != null;
  final bool hasPaintedBorder = decl.box?.hasBorder == true;
  final bool hasPaintedOutline = decl.box?.hasOutline == true;
  final String? shadow = decl.box?.boxShadow;
  final bool hasPaintedShadow = shadow != null && shadow != 'none';
  final bool isBlankDecoration =
      tagName == 'div' &&
      (hasPaintedBackground ||
          hasPaintedBorder ||
          hasPaintedOutline ||
          hasPaintedShadow) &&
      ctx.blocks.length == from &&
      decl.box?.width != null &&
      decl.box?.height != null &&
      el.text.replaceAll(RegExp(r'[\s\u00a0\u3000]+'), '').isEmpty;
  if (isBlankDecoration) {
    ctx.blocks.add(
      Block(
        kind: BlockKind.backgroundBox,
        backgroundImagePath: bgPath,
        backgroundRepeat: decl.backgroundRepeat,
        backgroundPosition: decl.backgroundPosition,
        backgroundSize: decl.backgroundSize,
        backgroundClip: decl.backgroundClip,
        backgroundOrigin: decl.backgroundOrigin,
        opacity: decl.opacity ?? 1.0,
      ),
    );
  }
  final int last = ctx.blocks.length - 1;
  bool grouped = false;
  // Bounded opacity slice: only a decorating container that emitted EXACTLY ONE visible
  // flowing text block (the guide's div.opacity-N > p demo) becomes a paint group. Children
  // never inherit opacity; multi-block/image/inline/nested cases stay legacy opaque here.
  final bool opacityEligible =
      decl.opacity != null &&
      decl.opacity! < 1.0 &&
      from >= 0 &&
      last == from &&
      _isDecorationContainer(tagName) &&
      _isFlowingTextBox(ctx.blocks[from]);
  // Any supported decorated container owns one structural box, even when it
  // emits a single paragraph. Sending only single-paragraph containers down
  // the old per-TextItem path dropped parent borders/padding whenever the
  // child already had its own margin box (same .tip rendered differently).
  final bool legacyDecorationGroup =
      from >= 0 &&
      last >= from &&
      _isDecorationContainer(tagName) &&
      (decl.box?.isNotEmpty == true ||
          decl.bgArgb != null ||
          (decl.backgroundImagePath != null &&
              decl.backgroundImagePath != 'none'));
  // A singly-decorated div<p> carrying a supported package-local border-image also owns one
  // group box so the nine-slice paints once on the box, not on each text fragment.
  final bool borderImageEligible =
      decl.box?.borderImageSource != null &&
      decl.box!.borderImageSource != 'none' &&
      from >= 0 &&
      last == from &&
      _isDecorationContainer(tagName) &&
      _isFlowingTextBox(ctx.blocks[from]);
  if (legacyDecorationGroup || opacityEligible || borderImageEligible) {
    final List<Block> groupBlocks = ctx.blocks.sublist(from, last + 1);
    final bool supported = groupBlocks.every(
      (Block b) => _isFlowingTextBox(b) || b.kind == BlockKind.image,
    );
    if (supported) {
      // Nested supported containers are registered as a stack. Groups with
      // identical block ranges keep inner-before-outer registration order;
      // layout sorts by range size so outer opens first.
      ctx.groups.add(
        DecoratedBlockGroup(
          id: ctx.groups.length,
          opacity: opacityEligible ? decl.opacity! : 1.0,
          firstBlock: from,
          lastBlock: last,
          box: decl.box,
          bgArgb: decl.bgArgb,
          fontSizeSpec: decl.fontSizeSpec,
          resolvedFontSize: ctx.blockFont,
          backgroundImagePath: decl.backgroundImagePath,
          backgroundRepeat: decl.backgroundRepeat,
          backgroundPosition: decl.backgroundPosition,
          backgroundSize: decl.backgroundSize,
          backgroundClip: decl.backgroundClip,
          backgroundOrigin: decl.backgroundOrigin,
        ),
      );
      grouped = true;
    }
  }
  _applyBlockCss(ctx.blocks, from, decl, skipDecoration: grouped);
  _applyBlockFont(ctx.blocks, from, ctx.blockFont);
  // **探针**：块级声明到底有没有落进 Block（用户 2026-11-27 截图：
  // `text-align:center` 的那几段全部左对齐显示）。
  if (decl.align != null || decl.marginLeftSpec != null) {
    Log.instance.layoutTrace(
      'font',
      'CSS-BLOCK tag=' +
          (el.localName ?? '?') +
          ' cls=' +
          (el.attributes['class'] ?? '-') +
          ' align=' +
          (decl.align ?? '-') +
          ' ml=' +
          (decl.marginLeftSpec ?? '-') +
          ' affects=' +
          decl.affectsBlock.toString(),
    );
  }
  if (g != null) {
    for (var i = from; i < ctx.blocks.length; i++) {
      if (ctx.blocks[i].figureGroupId == null) {
        ctx.blocks[i] = ctx.blocks[i].withFigureGroup(g);
      }
    }
  }
  // **必须恢复**：不清掉的话，这个容器的分组会传染给它的**兄弟节点**。
  ctx.figureGroup = savedGroup;
}

bool _isDecorationContainer(String tag) => const <String>{
  'div',
  'section',
  'article',
  'aside',
  'blockquote',
}.contains(tag);

bool _isFlowingTextBox(Block b) =>
    b.kind == BlockKind.heading ||
    b.kind == BlockKind.paragraph ||
    b.kind == BlockKind.listItem ||
    b.kind == BlockKind.quote ||
    b.kind == BlockKind.pre;

/// 该元素是不是「图 + 文本同容器」的图注容器。
///
/// 判据只用**标签结构 + 有无图片**，**不看 class 名**（`chatu` / `tushuo` /
/// `sigilnotintoc*` 都是出版社特有的，换一本书就失效）。
bool _containerHasImageAndText(dom.Element el) {
  const Set<String> containers = <String>{
    'div',
    'section',
    'article',
    'aside',
    'figure',
  };
  if (!containers.contains(el.localName?.toLowerCase() ?? '')) return false;
  bool hasImg = false;
  bool hasTxt = false;
  const Set<String> textTags = <String>{
    'p',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'span',
    'em',
    'strong',
    'a',
  };
  for (final dom.Element c in el.children) {
    final String t = c.localName?.toLowerCase() ?? '';
    if (t == 'img' || t == 'svg' || t == 'image') {
      hasImg = true;
    } else if (textTags.contains(t) && c.text.trim().isNotEmpty) {
      hasTxt = true;
    }
    if (hasImg && hasTxt) return true;
  }
  return false;
}

/// Apply author `list-style-type` after the inherited block declarations have
/// settled. The marker stays a separate paint-time decoration (never part of
/// runs), so changing its glyph cannot affect selection or note offsets.
List<Block> _applyListStyleToMarkers(List<Block> blocks) {
  return <Block>[
    for (final Block b in blocks)
      if (b.kind == BlockKind.listItem &&
          b.marker != null &&
          b.listStyleType != null)
        b.copyWith(
          marker: _listMarkerText(b.listStyleType!, b.listOrdinal ?? 1),
        )
      else
        b,
  ];
}

/// HTML `ol/ul type` presentational hints. Author CSS `list-style-type` is
/// applied later and overrides these initial marker styles.
String _htmlListMarkerType(String tag, String? raw) {
  final String attr = raw?.trim() ?? '';
  if (tag == 'ul') {
    return switch (attr.toLowerCase()) {
      'circle' => 'circle',
      'square' => 'square',
      _ => 'disc',
    };
  }
  return switch (attr) {
    'a' => 'lower-alpha',
    'A' => 'upper-alpha',
    'i' => 'lower-roman',
    'I' => 'upper-roman',
    _ => 'decimal',
  };
}

String _listMarkerText(String type, int ordinal) {
  switch (type) {
    case 'none':
      return '';
    case 'disc':
      return '•';
    case 'circle':
      return '◦';
    case 'square':
      return '▪';
    case 'decimal-leading-zero':
      return '${ordinal >= 0 && ordinal < 10 ? '0' : ''}$ordinal.';
    case 'lower-alpha':
      return '${_alphaCounter(ordinal).toLowerCase()}.';
    case 'upper-alpha':
      return '${_alphaCounter(ordinal).toUpperCase()}.';
    case 'lower-roman':
      return '${_romanCounter(ordinal).toLowerCase()}.';
    case 'upper-roman':
      return '${_romanCounter(ordinal)}.';
    case 'lower-greek':
      return '${_greekCounter(ordinal)}.';
    case 'decimal':
    default:
      return '$ordinal.';
  }
}

String _alphaCounter(int ordinal) {
  if (ordinal <= 0) return '$ordinal';
  var n = ordinal;
  final List<String> out = <String>[];
  while (n > 0) {
    n--;
    out.add(String.fromCharCode(0x61 + n % 26));
    n ~/= 26;
  }
  return out.reversed.join();
}

String _romanCounter(int ordinal) {
  if (ordinal <= 0 || ordinal >= 4000) return '$ordinal';
  const List<(int, String)> table = <(int, String)>[
    (1000, 'M'),
    (900, 'CM'),
    (500, 'D'),
    (400, 'CD'),
    (100, 'C'),
    (90, 'XC'),
    (50, 'L'),
    (40, 'XL'),
    (10, 'X'),
    (9, 'IX'),
    (5, 'V'),
    (4, 'IV'),
    (1, 'I'),
  ];
  var n = ordinal;
  final StringBuffer out = StringBuffer();
  for (final (int value, String glyph) in table) {
    while (n >= value) {
      out.write(glyph);
      n -= value;
    }
  }
  return out.toString();
}

String _greekCounter(int ordinal) {
  const String letters = 'αβγδεζηθικλμνξοπρςστυφχψω';
  if (ordinal <= 0 || ordinal > letters.length) return '$ordinal';
  return letters[ordinal - 1];
}

/// 把每个块的 `pageBreakAfter` 折到紧随其后的块上；块数、块下标、锚点均不变。
/// 最后一个块之后的强制分页不产生可见内容，因此不凭空生成尾空白页。
List<Block> _foldPageBreakAfter(List<Block> blocks) {
  final List<Block> out = List<Block>.of(blocks);
  for (var i = 0; i + 1 < out.length; i++) {
    if (!out[i].pageBreakAfter) continue;
    out[i + 1] = out[i + 1].copyWith(pageBreakBefore: true);
  }
  return out;
}

/// 把 [decl] 里那几条**块级**声明填进 [out] 的 `[from, out.length)` 区间。
///
/// 内外顺序天然正确：子元素先打自己的标记，父元素后打 —— 而 [Block.withCss]
/// 是继承语义（`??`），所以子元素写过的值不会被父元素盖掉。
void _applyBlockCss(
  List<Block> out,
  int from,
  CssDecl decl, {
  bool skipDecoration = false,
}) {
  if (!decl.affectsBlock) return;
  for (var i = from; i < out.length; i++) {
    out[i] = out[i].withCss(
      align: decl.align,
      indentSpec: decl.indentSpec,
      // Container box decoration is carried once by DecoratedBlockGroup; it is
      // not inherited by children as their own independent borders/background.
      marginLeftSpec: skipDecoration ? null : decl.marginLeftSpec,
      box: skipDecoration ? null : decl.box,
      bgArgb: skipDecoration ? null : decl.bgArgb,
      lineHeightSpec: decl.lineHeightSpec,
      letterSpacingSpec: decl.letterSpacingSpec,
      fontSizeSpec: decl.fontSizeSpec,
      wordSpacingSpec: decl.wordSpacingSpec,
      textDecorationStyle: decl.textDecorationStyle,
      verticalAlign: decl.verticalAlign,
      listStyleType: decl.listStyleType,
      textTransform: decl.textTransform,
      // 换页只对**第一块**有意义：一个 <div> 上写着 page-break-before，
      // 意思是「这个 div 从新页开始」，不是「div 里每段都换页」。
      pageBreakBefore: i == from ? decl.pageBreakBefore : null,
      // after 属于这个元素生成的最后一个块：容器 div 包多段时，分页在该 div 之后，
      // 不能放到第一段就断；单独一个 p 时 last == first。
      pageBreakAfter: i == out.length - 1 ? decl.pageBreakAfter : null,
      orphans: decl.orphans,
      widows: decl.widows,
      breakInsideAvoid: decl.breakInsideAvoid,
    );
  }
}

void _walkElementBody(dom.Element el, _Ctx ctx, CssDecl decl) {
  final tag = el.localName?.toLowerCase() ?? '';
  final anchor = el.id.isNotEmpty ? el.id : null;

  // 这一层元素身上的样式先并进来（class/id 选择器 + 行内 style），再往下走。
  ctx = ctx.withStyle(
    ctx.style.merge(
      bold: decl.bold,
      fontWeight: decl.fontWeight,
      fontWeightStep: decl.fontWeightStep,
      italic: decl.italic,
      underline: decl.underline,
      strike: decl.strike,
      overline: decl.overline,
      decorationColorArgb: decl.decorationColorArgb,
      decorationStyle: decl.textDecorationStyle,
      textTransform: decl.textTransform,
      textShadow: decl.textShadow,
      textEmphasisStyle: decl.textEmphasisStyle,
      textEmphasisColorArgb: decl.textEmphasisColorArgb,
      textEmphasisPosition: decl.textEmphasisPosition,
      fontKerning: decl.fontKerning,
      fontVariantLigatures: decl.fontVariantLigatures,
      fontFeatureSettings: decl.fontFeatureSettings,
      fontVariantCaps: decl.fontVariantCaps,
      fontVariantNumeric: decl.fontVariantNumeric,
      letterSpacingSpec: decl.letterSpacingSpec,
      wordSpacingSpec: decl.wordSpacingSpec,
      code: decl.code,
      fontFamilyStack: decl.fontFamilyStack,
      // 颜色进 `_InlineStyle` ⟹ 行内 run 就能带上它（块底色另走 Block.bgArgb）。
      colorArgb: decl.colorArgb,
      // 块元素的 background 由 _applyBlockCss 走整块底色；这里只把非块级
      // 行内元素的底色传给其中的文字，避免同一块被刷两遍。
      bgArgb: _blockTags.contains(tag) ? null : decl.bgArgb,
    ),
  );

  switch (tag) {
    case 'h1':
    case 'h2':
    case 'h3':
    case 'h4':
    case 'h5':
    case 'h6':
      final level = int.parse(tag.substring(1));
      final runs = _applyFirstLetter(
        _collectInline(el, ctx),
        ctx.css.firstLetterDeclFor(el),
      );
      if (runs.isNotEmpty) {
        if (anchor != null) ctx.anchors[anchor] = ctx.blocks.length;
        ctx.blocks.add(
          Block(
            kind: BlockKind.heading,
            level: level,
            runs: runs,
            anchorId: anchor,
          ),
        );
      } else if (anchor != null) {
        // 空标题但带 id —— 目录可能就指向它。记成零高度锚点。
        ctx.anchors[anchor] = ctx.blocks.length;
      }
      return;

    case 'p':
      final runs = _applyFirstLetter(
        _collectInline(el, ctx),
        ctx.css.firstLetterDeclFor(el),
      );
      if (anchor != null) ctx.anchors[anchor] = ctx.blocks.length;
      if (runs.isNotEmpty) {
        // **块级锚点不插零宽字符**（我试过，被测试拦下来了）。
        //
        // 插入会让 `blockFragments.start` 与 `blockText` 错开 1 个字符，
        // 破坏「片段起点 = 块内字符偏移」这个不变量：
        //   `epub_anchor_chars_test` 报「期望以「​编号0的那句话」开头，
        //   实际是「编号0的那句话，用来把这」」。
        //
        // 块级锚点的位置由 `Block.anchorId` 在排版时上报（见
        // `epub_layout.dart` 的 `_reportBlockAnchor`），不需要零宽字符。
        ctx.blocks.add(
          Block(kind: BlockKind.paragraph, runs: runs, anchorId: anchor),
        );
      }
      return;

    case 'blockquote':
      if (anchor != null) ctx.anchors[anchor] = ctx.blocks.length;
      // 引用块里的段落整体加深引用层级。多摘一层不影响阅读，但少摘一层
      // 嵌套引用就看不出层次了。
      final before = ctx.blocks.length;
      _walk(el, ctx);
      // 把刚产生的块标成引用。
      for (var i = before; i < ctx.blocks.length; i++) {
        final b = ctx.blocks[i];
        ctx.blocks[i] = b.copyWith(
          kind: b.kind == BlockKind.heading || b.kind == BlockKind.paragraph
              ? BlockKind.quote
              : b.kind,
          quoteDepth: b.quoteDepth + 1,
        );
      }
      return;

    case 'ul':
    case 'ol':
      if (anchor != null) ctx.anchors[anchor] = ctx.blocks.length;
      final bool reversed = tag == 'ol' && (el.attributes['reversed'] != null);
      final int? explicitStart = int.tryParse(
        el.attributes['start']?.trim() ?? '',
      );
      // HTML reversed list defaults to counting its own direct items down to 1.
      // Nested lists have their own cursor and do not contribute to this count.
      final int start =
          explicitStart ??
          (reversed
              ? el.children
                    .where(
                      (dom.Element c) => c.localName?.toLowerCase() == 'li',
                    )
                    .length
              : 1);
      _walk(
        el,
        ctx.copyWith(
          listStack: <_ListCursor>[
            ...ctx.listStack,
            _ListCursor(
              tag: tag,
              index: start,
              type: _htmlListMarkerType(tag, el.attributes['type']),
              reversed: reversed,
            ),
          ],
        ),
      );
      return;

    case 'li':
      if (anchor != null) ctx.anchors[anchor] = ctx.blocks.length;
      final depth = ctx.listStack.isEmpty ? 1 : ctx.listStack.length;
      final top = ctx.listStack.isEmpty ? null : ctx.listStack.last;
      int ordinal = top?.index ?? 1;
      if (top?.tag == 'ol') {
        final int? value = int.tryParse(el.attributes['value']?.trim() ?? '');
        if (value != null) ordinal = value;
      }
      final marker = top == null ? null : _listMarkerText(top.type, ordinal);
      // The li value overrides this item's number, and following siblings count
      // from it in the list's direction. Unordered lists still advance ordinal
      // so author CSS can turn them into any counter style.
      if (top != null) top.index = ordinal + (top.reversed ? -1 : 1);
      final runs = _applyFirstLetter(
        _collectInline(el, ctx, skipNestedLists: true),
        ctx.css.firstLetterDeclFor(el),
      );
      if (runs.isNotEmpty) {
        ctx.blocks.add(
          Block(
            kind: BlockKind.listItem,
            level: depth,
            runs: runs,
            marker: marker,
            listOrdinal: ordinal,
            indent: (depth - 1) * 14.0,
            anchorId: anchor,
          ),
        );
      }
      // li 里可能嵌着子列表，继续往下走（子列表的 li 会自己成为块）。
      for (final sub in el.children) {
        final t = sub.localName?.toLowerCase();
        if (t == 'ul' || t == 'ol') _walkElement(sub, ctx);
      }
      return;

    case 'pre':
      // 预排版内容保留原始换行与空白。
      final text = el.text.replaceAll('\r\n', '\n');
      if (text.trim().isNotEmpty) {
        if (anchor != null) ctx.anchors[anchor] = ctx.blocks.length;
        // **走语法着色**（用户 2026-11-27：「各种代码好像还有各种颜色」）。
        //
        // 早先这里直接 `[TextRun(text, code: true)]` —— 一段代码只有一种颜色，
        // 看起来和普通段落只差一个等宽字体。网页那边是 highlight.js / Prism
        // 往 DOM 里插 `<span class="keyword">`，我们换成「切成多个带 colorArgb
        // 的 TextRun」，等价且不用 DOM。
        //
        // 末尾换行先去掉再切分：切分要长度守恒，尾部空白留给排版层处理。
        ctx.blocks.add(
          Block(
            kind: BlockKind.pre,
            // 语言提示优先取 `<pre>` 自己的 class，其次取里面 `<code>` 的
            // （`<pre><code class="language-python">` 是最常见的写法）。
            runs: <TextRun>[
              for (final TextRun r in highlightCodeRuns(
                text.replaceAll(RegExp(r'\n+$'), ''),
                languageHint:
                    _hlLanguageOf(el.attributes['class']) ??
                    _hlLanguageOf(
                      el.querySelector('code')?.attributes['class'],
                    ),
              ))
                // 只有 <pre> 自己/祖先明确声明的作者字体栈才带到代码 run；
                // 作者给 <pre> 写了嵌入等宽字体时按它画，否则仍是 Consolas。
                r.copyWith(fontFamilyStack: decl.fontFamilyStack),
            ],
            anchorId: anchor,
          ),
        );
      }
      return;

    case 'hr':
      ctx.blocks.add(Block(kind: BlockKind.hr));
      return;

    case 'br':
      // 顶层 br 当作一次换段。段落内部的 br 由 _collectInline 处理。
      return;

    case 'img':
      _emitImage(el, ctx);
      return;

    case 'table':
      _emitTable(el, ctx, anchor, decl);
      return;

    case 'figure':
      if (anchor != null) ctx.anchors[anchor] = ctx.blocks.length;
      // **给整个 figure 分配一个分组 id**（用户 2026-11-21 要求结构性方案）。
      // 里面所有块（图片、图注、来源说明）都带上它 ⟹ 图注浮窗按 id 找同组图片。
      final int? prevGroup = ctx.figureGroup;
      ctx.figureGroup = ctx.figureSeq[0]++;
      _walk(el, ctx);
      ctx.figureGroup = prevGroup;
      return;

    case 'svg':
      // 内联 SVG 光栅化不了，但**它引用位图时能救** —— EPUB3 封面最常见的
      // 写法就是 `<svg viewBox="…"><image xlink:href="cover.jpg"/></svg>`。
      // 这里原本直接 return，于是这类封面整张变白。
      _emitSvgImages(el, ctx, block: true);
      return;

    default:
      if (_blockTags.contains(tag)) {
        // div/section 这类纯容器：带 id 就记锚点，然后继续往下走。
        if (anchor != null) ctx.anchors[anchor] = ctx.blocks.length;
        _walk(el, ctx);
        return;
      }
      // 行内元素出现在块级位置（少见但合法），并入一个隐式段落。
      final runs = _collectInline(el, ctx);
      if (runs.isNotEmpty) {
        ctx.blocks.add(Block(kind: BlockKind.paragraph, runs: runs));
      }
      return;
  }
}

/// 从 `style="width:60%"` 里抠出宽度说明。
///
/// 只认 width，别的声明一律不看（我们整条 CSS 白名单都是这个口径：只认能改变
/// 「文字流」的那几项，版面类声明一概不认）。`auto` 与解析不出来的值都返回
/// null，表示「书里没说」。
String? _styleWidthSpec(String? style) {
  if (style == null) return null;
  final m = RegExp(
    r'width\s*:\s*([0-9.]+(?:%|rem|em|px|pt)?|auto)',
    caseSensitive: false,
  ).firstMatch(style);
  final v = m?.group(1)?.trim();
  if (v == null || v.isEmpty || v.toLowerCase() == 'auto') return null;
  return v;
}

void _emitImage(dom.Element el, _Ctx ctx) {
  final src = _hrefOf(el);
  if (src == null || src.trim().isEmpty) return;
  _emitImageAt(
    src.trim(),
    _clean(el.attributes['alt']),
    ctx,
    widthSpec:
        _clean(el.attributes['width']) ??
        _styleWidthSpec(el.attributes['style']),
  );
}

/// 取一个元素的图片地址。
///
/// 不能只写 `attributes['xlink:href']`：SVG 里的 `xlink:href` 是**带命名空间
/// 前缀**的属性，html 解析器把它存成 `AttributeName('xlink', 'href')` 而不是
/// 普通字符串键，用字符串直接查会得到 null —— 于是 `<image xlink:href="cover.png"/>`
/// 明明在 DOM 里，取值却是空的。所以这里按名字挨个比一遍。
/// 这个 `<a>` 是不是**注释引用**（书自己声明的语义，不靠命名猜）。
///
/// 用户 2026-11-21：「你不能根据字段判断啊，我们还有中文名的链接啊，比如图、
/// 表、表格等。你看看是否存在其他方法来判断这个东西的？」
///
/// 判据（按可靠性排序）：
///   ① `epub:type="noteref"` —— EPUB3 标准，书自己声明
///   ② `role="doc-noteref"` —— ARIA 标准，同上
///   ③ `epub:type="backlink"` / `role="doc-backlink"` —— 回链（**不是**注释引用）
///
/// 三条都不命中 ⟹ 不是注释引用（普通链接）。
bool _isNoteRef(dom.Element el) {
  bool has(String attr, String token) {
    for (final e in el.attributes.entries) {
      // `el.attributes` 是 `Map<String, String>`（见 `el.attributes['style']`
      // 的用法），所以 `e.key` 就是 String。
      //
      // 比对规则：全名相等，或**以 `:attr` 结尾**（命名空间前缀可能是
      // `epub` / `ops` / 空）。
      final String name = e.key.toString().toLowerCase();
      if (name != attr && !name.endsWith(':' + attr)) continue;
      if (e.value.toLowerCase().split(RegExp(r'\s+')).contains(token)) {
        return true;
      }
    }
    return false;
  }

  // **回链一律排除**（`role="doc-backlink"` / `epub:type="backlink"`）。
  // 那是「从注释页跳回正文」的出口，必须照常跳转 —— 用户明确要求。
  if (has('role', 'doc-backlink')) return false;
  if (has('type', 'backlink')) return false;

  // **注释引用**：EPUB3 / ARIA 标准声明。
  if (has('type', 'noteref')) return true;
  if (has('role', 'doc-noteref')) return true;

  // **其余站内锚点链接也算**（用户 2026-11-21：「都失灵了，所有的蓝色链接点击
  // 都是跳转到对应位置了」+「注意做这个东西的时候要有通用性，别只按照这一个
  // epub 做」）。
  //
  // 实证：这本书里 figure / table 的引用**没有** `epub:type`，只有
  // `<a href="#c07-fig-0001" id="R_c07-fig-0001">` —— 靠 `noteref` 判会全漏。
  //
  // 通用判据：**有 href 且指向站内锚点**（`#...` 或 `xxx.xhtml#...`）就算。
  // 外链（http/https/mailto）不算 —— 那是浏览器的事。
  final String? href = _hrefOf(el)?.trim();
  if (href == null || href.isEmpty) return false;
  if (isExternalHref(href)) return false;
  // **探针：把属性全打出来**（用户 2026-11-21：日志实证 `noteRef=false`，
  // 要看清 `attributes` 里到底有什么）。
  final StringBuffer sb = StringBuffer();
  for (final e in el.attributes.entries) {
    sb.write(e.key.toString());
    sb.write('=');
    sb.write(e.value);
    sb.write(' ');
  }
  Log.instance.layoutTrace('link', 'NOTE-ATTRS ' + sb.toString());
  if (!href.contains('#')) return false;
  // **排除「章节/小节标题」锚点**（用户 2026-11-24：点目录里带锚点的项弹了浮窗）。
  //
  // 日志实证：`NOTE-CHECK on=true noteRef=true href=OPS/c09.xhtml#head-2-63` ——
  // `head-2-63` 是**小节标题**，不是注释。点它应该跳转，不该弹窗。
  //
  // 判据：锚点 id 以 `head-` / `chapter-` / `sec-` 开头 ⟹ 是标题，不是注释。
  // 这是**结构性**的（标题锚点由排版器生成，命名固定），不是猜。
  final String frag = href.substring(href.lastIndexOf('#') + 1);
  const List<String> headingPrefixes = <String>[
    'head-',
    'chapter-',
    'chap-',
    'sec-',
    'section-',
  ];
  for (final String p in headingPrefixes) {
    if (frag.startsWith(p)) return false;
  }
  return true;
}

String? _hrefOf(dom.Element el) {
  final direct = el.attributes['src'] ?? el.attributes['data-src'];
  if (direct != null && direct.trim().isNotEmpty) return direct;
  for (final e in el.attributes.entries) {
    final name = e.key.toString();
    if (name == 'href' || name.endsWith(':href')) return e.value;
  }
  return null;
}

/// 链接的 href，解析成「章内全路径#锚点」/ 站内纯路径 / 外链原文。
///
/// 为什么现在就把路径拼好：点击那一刻手上只有一个字符串，宿主拿不到
/// 「当前章 + 相对路径」这一对；提前拼好，跨章跳转才是查表而不是再算一遍路径。
String? _linkHrefOf(dom.Element el, _Ctx ctx) {
  final String? raw = _hrefOf(el)?.trim();
  if (raw == null || raw.isEmpty) return null;
  // 纯 fragment 只能自己拼：resolveHref 会把 '#x' 当成一段相对路径接在章目录
  // 后面，得到 'text/#x' —— 那个锚点永远查不到（见 epub_parser.dart 的 _join）。
  if (raw.startsWith('#')) return '${ctx.basePath}$raw';
  // 外链原样留着、不猜着丢：跳转层看到它会打日志说明「这条跳不了」。
  if (isExternalHref(raw)) return raw;
  return ctx.resolveHref(ctx.basePath, raw);
}

/// 把一条图片引用解析成 zip 内路径；解析不出来就记 warning 并返回 null。
///
/// `data:` 内联图原样返回 —— 它不在 zip 里，由加载器自己认。
String? _resolveImageRef(String raw0, _Ctx ctx) {
  final raw = raw0.trim();
  if (raw.isEmpty) return null;
  // `data:` 内联图**不能**走路径解析 —— 它会被当成相对路径揉烂，zip 里也
  // 不会有它。有些书把小图标直接内联在 XHTML 里，以前这类图一律消失。
  if (raw.startsWith('data:')) return raw;

  var resolved = ctx.resolveHref(ctx.basePath, raw);

  // `.svg` 本身光栅化不了，但它十有八九只是一层壳：真正的图就在旁边，
  // 由 `<image xlink:href="…"/>` 指着。剥一层就能救回整张封面。
  if (resolved.toLowerCase().endsWith('.svg')) {
    final svg = ctx.readText?.call(resolved);
    final inner = svg == null ? null : rasterInsideSvg(svg);
    if (inner == null) {
      ctx.warnings.add('跳过无法光栅化的 SVG：$resolved');
      return null;
    }
    resolved = ctx.resolveHref(resolved, inner);
    if (resolved.toLowerCase().endsWith('.svg')) {
      ctx.warnings.add('SVG 里套的还是 SVG，放弃：$resolved');
      return null;
    }
  }
  return resolved;
}

/// 把一条图片引用落成图片块（已做过「解路径 → 必要时剥壳」）。
void _emitImageAt(String raw, String? alt, _Ctx ctx, {String? widthSpec}) {
  final path = _resolveImageRef(raw, ctx);
  if (path == null) return;
  ctx.blocks.add(
    Block(
      kind: BlockKind.image,
      imageSrc: path,
      imageAlt: alt,
      imageWidthSpec: widthSpec,
    ),
  );
}

/// 内联 `<svg>` 里被引用的位图，逐个落成图片块。
///
/// [block] 为真表示这个 `<svg>` 处在块级位置（整张插图）。那种情况下如果它
/// 里面没有被引用的位图，就把 SVG 源码原样交给排版层 —— 那里有个极小的矢量
/// 光栅器（svg_raster.dart）能把 `rect`/`circle`/`path` 这类图形画出来，画不出
/// 来的才落占位块。**不能让整张插图悄悄消失**：读者只会以为这本书本来就没图。
/// 行内的小装饰（分隔线、下拉首字）不占位，否则满页都是告示。
void _emitSvgImages(dom.Element el, _Ctx ctx, {bool block = false}) {
  var found = false;
  for (final img in el.querySelectorAll('image, img')) {
    final raw = _hrefOf(img);
    if (raw == null || raw.trim().isEmpty) continue;
    _emitImageAt(
      raw.trim(),
      _clean(img.attributes['alt']),
      ctx,
      widthSpec:
          _clean(img.attributes['width']) ??
          _styleWidthSpec(img.attributes['style']),
    );
    found = true;
  }
  if (!found && block) {
    ctx.blocks.add(
      Block(
        kind: BlockKind.vector,
        vectorSvg: el.outerHtml,
        imageWidthSpec:
            _clean(el.attributes['width']) ??
            _styleWidthSpec(el.attributes['style']),
        imageAlt:
            _clean(el.attributes['aria-label']) ??
            _clean(el.querySelector('title')?.text),
      ),
    );
  }
}

/// 从一段 SVG 文本里找出第一张被引用的位图路径。
///
/// 抽成顶层函数是为了能直接测：EPUB 的封面经常长成
/// `cover.svg` 里只有一行 `<image xlink:href="cover.jpg"/>`。
String? rasterInsideSvg(String svgText) {
  if (svgText.isEmpty) return null;
  final m = RegExp(
    r'''<(?:image|img)\b[^>]*?\b(?:xlink:href|href)\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  ).firstMatch(svgText);
  final href = m?.group(1)?.trim();
  if (href == null || href.isEmpty) return null;
  // 内联数据不做二次剥壳，交给图片层直接解码。
  if (href.startsWith('data:')) return null;
  return href;
}

// ── 代码块语法着色（highlight.js 的 Dart 移植）──────────────────────────
//
// 用户 2026-11-27：「你说你去找那种 dart 库专门管这种代码渲染的你能直接用进
// epub 里面吗？」—— 能，而且不需要 widget：`package:highlight` 的 `parse()`
// 返回 **Node 树**（`className` + `value`），不是 widget。我们把它拍平成带
// `colorArgb` 的 `TextRun`，正好接上自研排版。
//
// **铁律：长度守恒**。所有输出 run 拼起来必须与输入一字不差 —— 块内锚点、
// `blockFragments.start`、选区几何全按字符下标算。highlight 只做切分、不改写
// 字符，所以这个不变量天然成立；代码里仍做一次长度校验，不符就放弃着色。

/// highlight.js 的 className → 颜色（浅色主题，对齐 GitHub / VS Code）。
const Map<String, int> _kHlColors = <String, int>{
  'keyword': 0xFF0000FF,
  'built_in': 0xFF267F99,
  'type': 0xFF267F99,
  'literal': 0xFF0000FF,
  'string': 0xFFA31515,
  'regexp': 0xFF811F3F,
  'comment': 0xFF008000,
  'quote': 0xFF008000,
  'doctag': 0xFF008000,
  'number': 0xFF098658,
  'title': 0xFF795E26,
  'function': 0xFF795E26,
  'class': 0xFF267F99,
  'attr': 0xFF795E26,
  'attribute': 0xFF795E26,
  'variable': 0xFF001080,
  'template-variable': 0xFF001080,
  'params': 0xFF001080,
  'symbol': 0xFF0000FF,
  'meta': 0xFF808080,
  'meta-keyword': 0xFF0000FF,
  'meta-string': 0xFFA31515,
  'tag': 0xFF008000,
  'name': 0xFF008000,
  'selector-tag': 0xFF008000,
  'selector-class': 0xFF795E26,
  'selector-id': 0xFF795E26,
  'emphasis': 0xFF0000FF,
  'strong': 0xFF0000FF,
};

const int _kCodePlainColor = 0xFF24292E;

/// 从 `<pre class="language-python">` / `<code class="lang-js">` 取语言名。
///
/// 只认 `highlight.languages` 里真有的名字 —— `line-numbers` 这类插件类名
/// 不能被当成语言。取不到就返回 null，交给 autoDetection。
String? _hlLanguageOf(String? cls) {
  if (cls == null || cls.isEmpty) return null;
  for (final String raw in cls.split(RegExp(r'\s+'))) {
    final String c = raw.toLowerCase();
    String? name;
    if (c.startsWith('language-')) {
      name = c.substring('language-'.length);
    } else if (c.startsWith('lang-')) {
      name = c.substring('lang-'.length);
    } else if (c.startsWith('brush:')) {
      name = c.substring('brush:'.length);
    }
    if (name == null || name.isEmpty) continue;
    // **不在这里校验语言是否存在**：`highlight` 的语言表是私有的。
    // 名字不认识时 `parse(language:)` 会抛 ArgumentError，由调用方 catch 后
    // 退回 autoDetection —— 比在这里白查一遍更省事。
    return name;
  }
  return null;
}

/// 把 highlight 的 Node 树拍平成 TextRun。
///
/// **颜色要能继承**：highlight 的树是「外层 span 挂 className、内层只放 value」
/// 的形状；子节点自己不画颜色就会大片掉回近黑色。
List<TextRun> _runsFromHlNodes(List<Node> nodes, {int? inheritColor}) {
  final List<TextRun> out = <TextRun>[];
  for (final Node n in nodes) {
    final int? own = n.className == null ? null : _kHlColors[n.className];
    final int color = own ?? inheritColor ?? _kCodePlainColor;
    final String? v = n.value;
    if (v != null && v.isNotEmpty) {
      out.add(TextRun(v, code: true, colorArgb: color));
    }
    final List<Node>? kids = n.children;
    if (kids != null && kids.isNotEmpty) {
      out.addAll(_runsFromHlNodes(kids, inheritColor: color));
    }
  }
  return out;
}

/// 把一段代码切成「同样式连续段」。
///
/// 优先用 `package:highlight`（190 种语言）；解析失败、语言不认识、或长度对不上
/// 时**整段回退成普通色** —— 宁可没有颜色，也绝不丢字符、绝不抛。
List<TextRun> highlightCodeRuns(String text, {String? languageHint}) {
  if (text.isEmpty) return const <TextRun>[];
  // ① 书里标了语言就按它来；② 否则自动检测；③ 都不行就整段普通色。
  if (languageHint != null) {
    final List<TextRun>? r = _tryHl(text, languageHint);
    if (r != null) return r;
  }
  final List<TextRun>? auto = _tryHl(text, null);
  if (auto != null) return auto;
  return <TextRun>[TextRun(text, code: true, colorArgb: _kCodePlainColor)];
}

/// 试一次高亮。**失败返回 null**（不抛），由调用方决定怎么退化。
List<TextRun>? _tryHl(String text, String? language) {
  try {
    final Result r = language == null
        ? highlight.parse(text, autoDetection: true)
        : highlight.parse(text, language: language);
    final List<Node>? nodes = r.nodes;
    if (nodes == null || nodes.isEmpty) return null;
    final List<TextRun> runs = _runsFromHlNodes(nodes);
    int n = 0;
    for (final TextRun t in runs) {
      n += t.text.length;
    }
    if (n != text.length) {
      Log.instance.warn(
        'font',
        'HL-LEN-MISMATCH want=' +
            text.length.toString() +
            ' got=' +
            n.toString() +
            ' lang=' +
            (language ?? 'auto'),
      );
      return null;
    }
    return runs;
  } catch (e) {
    Log.instance.info(
      'font',
      'HL-PARSE-FAIL lang=' + (language ?? 'auto') + ' ' + e.toString(),
    );
    return null;
  }
}

void _emitText(String text, _Ctx ctx) {
  final s = ctx.style;
  if (s.code) {
    // 块级位置上的等宽文字当成预排版。
    // 代码块走**语法着色**（用户 2026-11-27：「各种代码好像还有各种颜色」）。
    ctx.blocks.add(
      Block(
        kind: BlockKind.pre,
        runs: <TextRun>[
          for (final TextRun r in highlightCodeRuns(text))
            r.copyWith(fontFamilyStack: s.fontFamilyStack),
        ],
      ),
    );
    return;
  }
  ctx.blocks.add(
    Block(
      kind: BlockKind.paragraph,
      runs: [
        TextRun(
          text,
          bold: s.bold,
          fontWeight: s.fontWeight,
          italic: s.italic,
          small: s.small,
          link: s.link,
          colorArgb: s.colorArgb,
          bgArgb: s.bgArgb,
          overline: s.overline,
          decorationColorArgb: s.decorationColorArgb,
          decorationStyle: s.decorationStyle,
          textTransform: s.textTransform,
          textShadow: s.textShadow,
          textEmphasisStyle: s.textEmphasisStyle,
          textEmphasisColorArgb: s.textEmphasisColorArgb,
          textEmphasisPosition: s.textEmphasisPosition,
          fontKerning: s.fontKerning,
          fontVariantLigatures: s.fontVariantLigatures,
          fontFeatureSettings: s.fontFeatureSettings,
          fontVariantCaps: s.fontVariantCaps,
          fontVariantNumeric: s.fontVariantNumeric,
          letterSpacingSpec: s.letterSpacingSpec,
          wordSpacingSpec: s.wordSpacingSpec,
          fontSizeScale: s.fontSizeScale,
          fontSizeAbsolutePt: s.fontSizeAbsolutePt,
          fontFamilyStack: s.fontFamilyStack,
        ),
      ],
    ),
  );
}

/// 收集一个元素里的行内文字，合并成 runs。
///
/// [skipNestedLists] 为真时不下钻 ul/ol —— li 里的子列表要单独成为块，
/// 否则子列表文字会先被并进父项，然后又被走一遍，出现重复。
/// 一串 run 的字符总长（与 `epub_layout.dart` 里 `_totalLength` 同口径：
/// 行内图片占位算**一个字符**，因为它排版时占一个全角宽的空格位）。
/// 块内字符数（**含锚点标记**）。
///
/// 我一度改成「跳过 `anchorId != null` 的 run」，理由是「零宽字符不是原文」。
/// **那是错的** —— `epub_anchor_chars_test` 当场拦下来：
///   期望 7，实际 6。
///
/// 原因：`anchorChars` 与 `blockFragments.start` 必须用**同一个字符空间**。
/// 排版时 `_totalLength(runs)` 数的是**含零宽字符**的总长（它遍历所有 run），
/// 所以 `anchorChars` 也必须含 —— 两边一致，锚点才能和片段起点对上。
///
/// 跳过零宽字符会让两个空间错开 1 个字符/锚点，越靠后偏得越多。
int _runsLength(List<TextRun> runs) {
  int n = 0;
  for (final TextRun r in runs) {
    n += r.text.length;
  }
  return n;
}

List<TextRun> _collectInline(
  dom.Element el,
  _Ctx ctx, {
  bool skipNestedLists = false,
  bool keepSoleImage = false,
}) {
  final out = <TextRun>[];
  String? lastImageAlt;

  void add(String text, _InlineStyle st) {
    if (text.isEmpty) return;
    out.add(
      TextRun(
        text,
        bold: st.bold,
        fontWeight: st.fontWeight,
        italic: st.italic,
        underline: st.underline,
        strike: st.strike,
        overline: st.overline,
        decorationColorArgb: st.decorationColorArgb,
        decorationStyle: st.decorationStyle,
        textTransform: st.textTransform,
        textShadow: st.textShadow,
        textEmphasisStyle: st.textEmphasisStyle,
        textEmphasisColorArgb: st.textEmphasisColorArgb,
        textEmphasisPosition: st.textEmphasisPosition,
        fontKerning: st.fontKerning,
        fontVariantLigatures: st.fontVariantLigatures,
        fontFeatureSettings: st.fontFeatureSettings,
        fontVariantCaps: st.fontVariantCaps,
        fontVariantNumeric: st.fontVariantNumeric,
        letterSpacingSpec: st.letterSpacingSpec,
        wordSpacingSpec: st.wordSpacingSpec,
        fontSizeScale: st.fontSizeScale,
        fontSizeAbsolutePt: st.fontSizeAbsolutePt,
        code: st.code,
        fontFamilyStack: st.fontFamilyStack,
        link: st.link,
        href: st.href,
        small: st.small,
        noteRef: st.noteRef,
        colorArgb: st.colorArgb,
        bgArgb: st.bgArgb,
        sup: st.sup,
        sub: st.sub,
      ),
    );
    // **探针**：`<sup>2</sup>` 的 sup 有没有到 run（用户 2026-11-27：
    // 日志里只有 `<sup><a>[1]</a></sup>` 那两条，`mc<sup>2</sup>` 的 `2` 没出现）。
    if (st.sup || st.sub) {
      Log.instance.info(
        'font',
        'PARSE-SUP sup=' +
            st.sup.toString() +
            ' sub=' +
            st.sub.toString() +
            ' text=' +
            (text.length > 6 ? text.substring(0, 6) : text),
      );
    }
  }

  /// 行内图片：在文字里占一个全角空格的位置（宽度是一个字），真实显示宽度
  /// 留到排版时按图片比例算。
  ///
  /// [alt] 是「这张图代表哪个字」—— 用图片画生僻字的书会把原字写在这里。
  void addImage(String path, String? alt, String? widthSpec, _InlineStyle st) {
    out.add(
      TextRun(
        TextRun.imagePlaceholder,
        imagePath: path,
        imageText: alt,
        imageWidthSpec: widthSpec,
        fontSizeScale: st.fontSizeScale,
        fontSizeAbsolutePt: st.fontSizeAbsolutePt,
        // An image wrapped by an anchor is still the same clickable link. Keep
        // its target and note semantics when the visual placeholder is emitted.
        link: st.link,
        href: st.href,
        noteRef: st.noteRef,
      ),
    );
  }

  void visit(dom.Node n, _InlineStyle st) {
    if (n is dom.Text) {
      final cleaned = st.code
          ? n.text.replaceAll('\r\n', '\n')
          : (_clean(n.text) ?? '');
      if (cleaned.isNotEmpty) add(cleaned, st);
      return;
    }
    if (n is! dom.Element) return;
    final tag = n.localName?.toLowerCase() ?? '';

    // 链接目标常常只挂在行内元素上：脚注条目是 <li><a id="c03-note-0003">，
    // 图注是 <figcaption><p><a id="c03-fig-0003">。只认块级 id 时这些锚点整片
    // 消失，点脚注只能退到章首页。此刻 blocks.length 正是本块即将写入的下标
    // （块要收集完才 append），与块级 id 的口径一致。
    final String inlineId = n.id;
    if (inlineId.isNotEmpty) {
      ctx.anchors[inlineId] = ctx.blocks.length;
      ctx.anchorChars[inlineId] = _runsLength(out);
      // **把锚点写进文字流**（2026-11-16 方案 A）。
      //
      // 插入一个**零宽空格** run，并挂上 anchorId。从此锚点是排版文字里的一个
      // 真实字符：排版怎么切页、怎么 trim 空白、怎么展开行内图片，它都跟着走，
      // 永远不会和"另一套字符计数"错位（那正是落点忽多忽少地偏上的原因）。
      //
      // 用 U+200B 而不是空格：零宽，不影响换行与字距；`plainText` 仍保留它，
      // 所以排版后可以在 item 文字里直接找到它的下标。
      out.add(TextRun(kAnchorMark, anchorId: inlineId));
    }

    if (skipNestedLists && (tag == 'ul' || tag == 'ol')) return;
    if (tag == 'script' || tag == 'style') return;

    // 行内元素也要过一遍样式：`<span class="bold">` 是 EPUB 里最常见的粗体
    // 写法，只认 `<b>` 标签根本覆盖不到 —— 这是「粗斜体整片丢失」的主因。
    final rawInline = n.attributes['style'];
    final decl = ctx.css.declFor(
      n,
      inline: rawInline == null
          ? CssDecl.empty
          : CssSheet.parseInline(rawInline),
    );
    if (decl.hidden == true) return;
    st = st.merge(
      bold: decl.bold,
      fontWeight: decl.fontWeight,
      fontWeightStep: decl.fontWeightStep,
      italic: decl.italic,
      underline: decl.underline,
      strike: decl.strike,
      overline: decl.overline,
      decorationColorArgb: decl.decorationColorArgb,
      decorationStyle: decl.textDecorationStyle,
      textTransform: decl.textTransform,
      textShadow: decl.textShadow,
      textEmphasisStyle: decl.textEmphasisStyle,
      textEmphasisColorArgb: decl.textEmphasisColorArgb,
      textEmphasisPosition: decl.textEmphasisPosition,
      fontKerning: decl.fontKerning,
      fontVariantLigatures: decl.fontVariantLigatures,
      fontFeatureSettings: decl.fontFeatureSettings,
      fontVariantCaps: decl.fontVariantCaps,
      fontVariantNumeric: decl.fontVariantNumeric,
      letterSpacingSpec: decl.letterSpacingSpec,
      wordSpacingSpec: decl.wordSpacingSpec,
      fontSizeSpec: decl.fontSizeSpec,
      code: decl.code,
      fontFamilyStack: decl.fontFamilyStack,
      // **行内颜色也要传**（用户 2026-11-27：`<span style="color:#cc0000">红</span>`
      // 和紧邻的绿 span 被合并成一条黑字）。
      //
      // 早先这里只传 bold/italic/underline/strike/code ⟹ 行内 `color` 永远丢，
      // 而且因为两个 run 的 colorArgb 都是 null，`_mergeAdjacent` 顺手把它们并了。
      colorArgb: decl.colorArgb,
      bgArgb: decl.bgArgb,
    );

    if (tag == 'svg') {
      _emitSvgImages(n, ctx);
      return;
    }

    switch (tag) {
      case 'br':
        add('\n', st);
        return;
      case 'img':
        // 段落里的 `<img>` 是**行内**元素：中文书拿图片画生僻字，西文书拿它
        // 插公式、示意图、装饰分隔符。留一个全角空格占位，宽度交给排版层按
        // 图片真实比例算 —— 这样它才会跟着文字一起换行，不再独占一整行。
        final path = _resolveImageRef(_hrefOf(n) ?? '', ctx);
        if (path != null) {
          final alt =
              _clean(n.attributes['alt']) ?? _clean(n.attributes['title']);
          lastImageAlt = alt;
          addImage(
            path,
            alt,
            _clean(n.attributes['width']) ??
                _styleWidthSpec(n.attributes['style']) ??
                decl.box?.width,
            st,
          );
        }
        return;
      case 'hr':
        ctx.blocks.add(Block(kind: BlockKind.hr));
        return;
      case 'b':
      case 'strong':
        return _visitChildren(
          n,
          st.merge(
            bold: true,
            fontWeight: (decl.fontWeight != null || decl.fontWeightStep != null)
                ? st.fontWeight
                : 700,
          ),
          visit,
        );
      case 'i':
      case 'em':
      case 'cite':
      case 'dfn':
        return _visitChildren(n, st.merge(italic: true), visit);
      case 'u':
      case 'ins':
        return _visitChildren(n, st.merge(underline: true), visit);
      case 's':
      case 'del':
      case 'strike':
        return _visitChildren(n, st.merge(strike: true), visit);
      case 'code':
      case 'kbd':
      case 'samp':
      case 'tt':
        // 旧等宽语义：code 元素没自己声明 font-family 时不吃祖先的作者字体栈
        //（祖先 Times 不该把 <code> 从 Consolas 抢走）；自己声明了就尊重作者。
        return _visitChildren(
          n,
          st.merge(code: true, clearFontFamily: decl.fontFamilyStack == null),
          visit,
        );
      case 'a':
        // href 必须一路带到 TextRun 上：排版层要靠它算命中矩形，
        // 宿主再靠它换算目标页 —— 只留一个 link 布尔，点了就无处可去。
        //
        // **同时记下「这是不是注释引用」**（用户 2026-11-21：「你不能根据字段
        // 判断啊，我们还有中文名的链接啊，比如图、表、表格等」）。
        // 判据见 [_isNoteRef]：EPUB3/ARIA 语义属性优先，站内锚点兜底。
        String? href = _linkHrefOf(n, ctx);
        bool isNote = _isNoteRef(n);
        // Legacy Duokan inline footnote: the red 注 image sits inside an <a>
        // with no href and the note itself is the image's alt text. Carry that
        // text in a private, non-navigating href so the tap handler can show
        // the same draggable note popup as EPUB noterefs.
        if (href == null &&
            (n.classes.contains('duokan-footnote') ||
                n.classes.contains('epub-noteref'))) {
          final dom.Element? img = n.querySelector('img');
          final String alt = _clean(img?.attributes['alt']) ?? '';
          if (alt.isNotEmpty) {
            href = kInlineNoteHrefPrefix + Uri.encodeComponent(alt);
            isNote = true;
          }
        }
        return _visitChildren(
          n,
          st.merge(link: true, underline: true, href: href, noteRef: isNote),
          visit,
        );
      case 'small':
        return _visitChildren(n, st.merge(small: true), visit);
      case 'sup':
        // **与 `<small>` 分开**（用户 2026-11-27：「上标与下标没有」）。
        //
        // 早先 sup/sub/small 共用 `small: true` ⟹ 只缩到 0.82 倍、无基线偏移
        // ⟹ 读者根本看不出是上下标。现在单独记，绘制层试 OpenType
        // `superscripts/subscripts`（字体有该特性就是真上标），没有也缩到 0.72。
        return _visitChildren(n, st.merge(sup: true), visit);
      case 'sub':
        return _visitChildren(n, st.merge(sub: true), visit);
      default:
        return _visitChildren(n, st, visit);
    }
  }

  void visitChildren(dom.Element e, _InlineStyle st) =>
      _visitChildren(e, st, visit);

  visitChildren(el, ctx.style);
  final merged = _mergeAdjacent(out);
  // 整段只有一张图 → 它不是「图片字」，是插图。交回块级图片处理：能占满宽度、
  // 能整页缩放、能翻页，加载失败还有占位块。只有夹在文字中间的图才走行内。
  if (!keepSoleImage && merged.length == 1 && merged.first.imagePath != null) {
    ctx.blocks.add(
      Block(
        kind: BlockKind.image,
        imageSrc: merged.first.imagePath,
        imageAlt: lastImageAlt,
        // 书里写的宽度要一路带过来：块级那条路也要认它。整段只有一张图时它
        // 多半是插图，而插图恰恰是最常写 width 的（`width="100%"` 的跨栏图）。
        imageWidthSpec: merged.first.imageWidthSpec,
      ),
    );
    return const [];
  }
  return merged;
}

void _visitChildren(
  dom.Element e,
  _InlineStyle st,
  void Function(dom.Node, _InlineStyle) visit,
) {
  for (final c in e.nodes) {
    visit(c, st);
  }
}

/// 表格：能排成网格就产出 [BlockKind.table]，排不了就退回「一行一段」。
///
/// 为什么必须留降级：读到一半崩掉比排版难看糟得多；而有些表本来就「没有网格
/// 以外的信息可浪费」—— 嵌套表、合并单元格、格子里放图，硬排只会错位。
void _emitTable(dom.Element el, _Ctx ctx, String? anchor, CssDecl decl) {
  final trs = el.querySelectorAll('tr');
  if (trs.isEmpty) return;

  final reason = _tableDegradeReason(el, trs);
  if (reason != null) {
    _addDegradedTable(el, ctx, reason);
    return;
  }

  final rows = <TableRow>[];
  var cols = 0;
  for (final tr in trs) {
    final cells = _tableCells(tr);
    if (cells.isEmpty) continue;
    final out = <TableCell>[];
    for (final c in cells) {
      final decl = _declOf(c, ctx);
      // 格子自己身上的样式（`<td style="font-weight:bold">`、`class="b"`）要算进
      // 格内文字：正文那条路是 _walkElementBody 把 decl merge 进 ctx.style 再往下
      // 走，这里直接调 _collectInline，不补这一步格子级的粗斜体就丢了。
      final cellCtx = ctx.withStyle(
        ctx.style.merge(
          bold: decl.bold,
          fontWeight: decl.fontWeight,
          fontWeightStep: decl.fontWeightStep,
          italic: decl.italic,
          underline: decl.underline,
          strike: decl.strike,
          overline: decl.overline,
          decorationColorArgb: decl.decorationColorArgb,
          decorationStyle: decl.textDecorationStyle,
          textTransform: decl.textTransform,
          textShadow: decl.textShadow,
          textEmphasisStyle: decl.textEmphasisStyle,
          textEmphasisColorArgb: decl.textEmphasisColorArgb,
          textEmphasisPosition: decl.textEmphasisPosition,
          fontKerning: decl.fontKerning,
          fontVariantLigatures: decl.fontVariantLigatures,
          fontFeatureSettings: decl.fontFeatureSettings,
          fontVariantCaps: decl.fontVariantCaps,
          fontVariantNumeric: decl.fontVariantNumeric,
          letterSpacingSpec: decl.letterSpacingSpec,
          wordSpacingSpec: decl.wordSpacingSpec,
          fontSizeSpec: decl.fontSizeSpec,
          code: decl.code,
          fontFamilyStack: decl.fontFamilyStack,
          colorArgb: decl.colorArgb,
        ),
      );
      out.add(
        TableCell(
          runs: _trimRuns(_collectInline(c, cellCtx, keepSoleImage: true)),
          align: _cellAlignOf(c, ctx),
          isHeader: c.localName?.toLowerCase() == 'th',
          colSpan: _spanOf(c, 'colspan'),
          rowSpan: _spanOf(c, 'rowspan'),
          bgArgb: decl.bgArgb,
          box: decl.box,
        ),
      );
    }
    final row = TableRow(
      cells: out,
      isHeader: tr.parent?.localName?.toLowerCase() == 'thead',
    );
    if (row.columnCount > cols) cols = row.columnCount;
    rows.add(row);
  }
  if (rows.isEmpty || cols <= 0) return;

  // 没有 thead 的书，第一行全是 `<th>` 也算表头 —— 这是 HTML 里表头行的另一种
  // 标准写法，本书的财务表正是这样（`<tr><th scope="col">…`）。
  if (!rows.any((r) => r.isHeader) &&
      rows.first.cells.every((c) => c.isHeader)) {
    rows[0] = TableRow(cells: rows[0].cells, isHeader: true);
  }

  if (anchor != null) ctx.anchors[anchor] = ctx.blocks.length;
  // **表格块也要带 `anchorId`**（用户 2026-11-20：「table 2.4 那一页有仨，
  // 中间那个是真正的 table2.4……你的注释跳转逻辑怎么写的啊？」）。
  //
  // 早先这里只记 `ctx.anchors[anchor] = 块下标`，`Block` 不带 `anchorId` ⟹
  // 排版时 `_reportAnchors` 找不到它 ⟹ `anchorRecords` 缺条目 ⟹
  // `anchorTops` 退回 `blockTops`（块首页的 y）⟹ 落点偏。
  //
  // 表格块没有 runs，所以零宽字符插不进去；改由 `Block.anchorId` 让排版器
  // 在块起点上报一次（见 `epub_layout.dart` 的 `_reportBlockAnchor`）。
  ctx.blocks.add(
    Block(
      kind: BlockKind.table,
      table: TableData(
        rows: rows,
        columnCount: cols,
        box: decl.box,
        borderCollapse: decl.borderCollapse,
        borderSpacing: decl.borderSpacing,
      ),
      anchorId: anchor,
    ),
  );
}

/// 排不了真网格时退回旧的「一行一段」，并记一条 warning 说明原因。
///
/// 这一支是**兜底**，不是「另一种排版」：它至少保证文字都在、顺序对、不会崩。
void _addDegradedTable(dom.Element el, _Ctx ctx, String reason) {
  ctx.warnings.add('表格按「一行一段」降级：$reason');
  debugPrint('[epub] 表格降级：$reason');
  for (final tr in el.querySelectorAll('tr')) {
    final cells = tr.children
        .where((c) => const {'td', 'th'}.contains(c.localName?.toLowerCase()))
        .map((c) => _clean(c.text) ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    if (cells.isNotEmpty) {
      ctx.blocks.add(
        Block(
          kind: BlockKind.paragraph,
          runs: [TextRun(cells.join('   ·   '), small: true)],
        ),
      );
    }
  }
}

/// 排不了真网格的原因；null = 能排。
///
/// 判据只有一条主线：**这些形态没有列宽可言，或者网格信息已经丢了**。宁可降级
/// 成「一行一段」（内容全在、只是不对齐），也不要排出一张错位的表。
String? _tableDegradeReason(dom.Element el, List<dom.Element> trs) {
  // 嵌套表格：querySelectorAll('tr') 会把内层的行一起捞进来，行列关系立刻错乱。
  if (el.querySelectorAll('table').isNotEmpty) return '表格里套了表格';
  var cols = 0;
  for (final tr in trs) {
    var rowCols = 0;
    for (final c in _tableCells(tr)) {
      // rowspan 不再降级（用户 2026-11-08 第 7 点）：按占位网格排，
      // 见下面 _buildTableGrid。这里只数列。
      rowCols += _spanOf(c, 'colspan');
      for (final tag in _tableHardChildren) {
        if (c.querySelector(tag) != null) return '单元格里含 <$tag>';
      }
    }
    if (rowCols > cols) cols = rowCols;
  }
  if (cols > kTableGridMaxColumns) {
    return '列数 $cols 超过 $kTableGridMaxColumns';
  }
  return null;
}

/// 格子里出现这些块级子结构就放弃真网格。
///
/// 图片和子表放进去，要么丢内容、要么需要一整套嵌套排版；列表 / 引用块在格子
/// 里极少，一旦出现说明这张表被当成了「版面容器」，不是数据表 —— 那种表本来
/// 就该按块流排。
const _tableHardChildren = <String>[
  'table',
  'ul',
  'ol',
  'dl',
  'svg',
  'figure',
  'pre',
  'blockquote',
];

List<dom.Element> _tableCells(dom.Element tr) => tr.children
    .where((c) => const {'td', 'th'}.contains(c.localName?.toLowerCase()))
    .toList();

/// `colspan` / `rowspan` 的值。只认正整数，其余按 1（HTML 的默认值）。
int _spanOf(dom.Element el, String name) {
  final v = int.tryParse(el.attributes[name]?.trim() ?? '') ?? 1;
  return v < 1 ? 1 : v;
}

CssDecl _declOf(dom.Element el, _Ctx ctx) {
  final raw = el.attributes['style'];
  return ctx.css.declFor(
    el,
    inline: raw == null ? CssDecl.empty : CssSheet.parseInline(raw),
  );
}

/// 单元格的对齐。
///
/// 先看格子自己（`align` 属性 / `text-align` / class 名）；格子自己什么都没说、
/// 又只有一个元素子节点时，再看那个子节点 —— 本书的写法就是
/// `<td><span class="center">…</span></td>`，对齐写在 span 上。多子节点时不猜：
/// 不知道作者说的是哪一个，猜错会让整列数字左右乱跳。
TableAlign? _cellAlignOf(dom.Element cell, _Ctx ctx) {
  final own = tableAlignOf(
    alignAttr: cell.attributes['align'],
    cssAlign: _declOf(cell, ctx).align,
    classes: cell.classes,
  );
  if (own != null) return own;
  if (cell.children.length != 1) return null;
  final inner = cell.children.first;
  return tableAlignOf(
    alignAttr: inner.attributes['align'],
    classes: inner.classes,
  );
}

/// 去掉单元格内容首尾的空白（含首尾 run 内部的空白）。
///
/// 为什么格子里要 trim、正文段落不 trim：`<td>\n   <span>12</span>\n</td>` 的
/// 缩进空白经 _clean 之后是一个空格，会留在 run 里。左对齐的格子多一个前导空格
/// 看不出来，右对齐的数字列却会整体左移一格 —— 财务表最刺眼的就是这个。
List<TextRun> _trimRuns(List<TextRun> runs) {
  final out = List<TextRun>.of(runs);
  while (out.isNotEmpty) {
    final first = out.first;
    if (first.imagePath != null) break;
    final t = first.text.replaceFirst(RegExp(r'^\s+'), '');
    if (t.isEmpty) {
      out.removeAt(0);
      continue;
    }
    if (t != first.text) out[0] = first.copyWith(text: t);
    break;
  }
  while (out.isNotEmpty) {
    final last = out.last;
    if (last.imagePath != null) break;
    final t = last.text.replaceFirst(RegExp(r'\s+$'), '');
    if (t.isEmpty) {
      out.removeAt(out.length - 1);
      continue;
    }
    if (t != last.text) out[out.length - 1] = last.copyWith(text: t);
    break;
  }
  return out;
}

/// 相邻同样式的 run 合并成一个 —— run 太多会让 TextSpan 树变深、排版变慢。
///
/// 行内图片（`imagePath != null`）永远不参与合并：它的 `text` 只是一个全角空格
/// 占位符，两个占位符合起来会把两张图并成一张，而且合并后 `imagePath` 只剩一个。
List<TextRun> _mergeAdjacent(List<TextRun> runs) {
  final out = <TextRun>[];
  for (final r in runs) {
    if (r.text.isEmpty) continue;
    if (out.isNotEmpty && r.imagePath == null) {
      final last = out.last;
      // **判据必须覆盖 `TextRun` 的每一个「影响显示」的字段**。
      //
      // 用户 2026-11-27 的真 bug：`<p>E = mc<sup>2</sup> 和 H<sub>2</sub>O</p>`
      // 解析出一条 run `text=[E = mc2 和 H2O] sup=false` —— 上标/下标整段消失。
      // 根因就在这里：`sup` / `sub` 没进比较，于是 `<sup>2</sup>` 的 run
      // 被判成「和前面的 `mc` 同样式」⟹ 合并成一条 ⟹ sup 丢了。
      //
      // `colorArgb` 同理（`<span style="color:red">` 会被并进黑字）。
      // **以后往 TextRun 加显示字段，必须同时加到这里** —— 否则就是「加了不生效」，
      // 而且没有任何报错，只有肉眼看出来的差异。
      final same =
          last.imagePath == null &&
          last.bold == r.bold &&
          last.fontWeight == r.fontWeight &&
          last.italic == r.italic &&
          last.underline == r.underline &&
          last.strike == r.strike &&
          last.overline == r.overline &&
          last.decorationColorArgb == r.decorationColorArgb &&
          last.decorationStyle == r.decorationStyle &&
          last.textTransform == r.textTransform &&
          last.textShadow == r.textShadow &&
          last.fontKerning == r.fontKerning &&
          last.fontVariantLigatures == r.fontVariantLigatures &&
          last.fontFeatureSettings == r.fontFeatureSettings &&
          last.fontVariantCaps == r.fontVariantCaps &&
          last.fontVariantNumeric == r.fontVariantNumeric &&
          last.letterSpacingSpec == r.letterSpacingSpec &&
          last.wordSpacingSpec == r.wordSpacingSpec &&
          last.fontSizeScale == r.fontSizeScale &&
          last.fontSizeAbsolutePt == r.fontSizeAbsolutePt &&
          last.code == r.code &&
          listEquals(last.fontFamilyStack, r.fontFamilyStack) &&
          last.link == r.link &&
          last.href == r.href &&
          last.small == r.small &&
          last.sup == r.sup &&
          last.sub == r.sub &&
          last.colorArgb == r.colorArgb &&
          last.bgArgb == r.bgArgb &&
          last.noteRef == r.noteRef;
      if (same) {
        out[out.length - 1] = last.copyWith(text: last.text + r.text);
        continue;
      }
    }
    out.add(r);
  }
  return out;
}

/// 去掉开头/结尾的空白 run，以及连续多个分隔线。
List<Block> _trimBlank(List<Block> blocks) => _trimBlankWithMap(blocks).blocks;

/// [_trimBlank] 的完整版：**顺带给出"旧下标 → 新下标"的映射**。
///
/// 为什么必须给（2026-11-16 找到的真 bug）：`ctx.anchors[id]` 记的是
/// **裁剪前**的块下标，而 `ChapterContent.blocks` 是**裁剪后**的列表。
/// 裁剪会丢掉空块 / 连续 hr / 首尾 hr ⟹ 之后所有锚点的块下标**整体错位**，
/// 于是锚点查到的是**前一个块**，落点跑到那一段开头 —— 用户反复报的
/// "注释跳转偏上"就是这个（页号常常还对，因为相邻块通常同页）。
List<int> _blockRemap(List<Block> blocks) => _trimBlankWithMap(blocks).remap;

({List<Block> blocks, List<int> remap}) _trimBlankWithMap(List<Block> blocks) {
  final out = <Block>[];
  final remap = List<int>.filled(blocks.length, -1);
  for (int i = 0; i < blocks.length; i++) {
    final b = blocks[i];
    if (b.kind == BlockKind.hr &&
        out.isNotEmpty &&
        out.last.kind == BlockKind.hr)
      continue;
    // `vector` 也要留下 —— 它没有 runs，按「没文字就丢」的规则会被整块剪掉，
    // 那正是「插图悄悄消失」的另一种写法。
    if (b.runs.isNotEmpty ||
        b.kind == BlockKind.table ||
        b.kind == BlockKind.image ||
        b.kind == BlockKind.backgroundBox ||
        b.kind == BlockKind.geometryScene ||
        b.kind == BlockKind.vector ||
        b.kind == BlockKind.hr) {
      remap[i] = out.length;
      out.add(b);
    }
  }
  // 首尾 hr 再各剪一次：剪掉后要**同步修 remap**（否则又错位）。
  int removedHead = 0;
  while (out.isNotEmpty && out.first.kind == BlockKind.hr) {
    out.removeAt(0);
    removedHead++;
  }
  int removedTail = 0;
  while (out.isNotEmpty && out.last.kind == BlockKind.hr) {
    out.removeLast();
    removedTail++;
  }
  if (removedHead != 0 || removedTail != 0) {
    final int n = out.length;
    for (int i = 0; i < remap.length; i++) {
      final int v = remap[i];
      if (v < 0) continue;
      final int shifted = v - removedHead;
      remap[i] = (shifted >= 0 && shifted < n) ? shifted : -1;
    }
  }
  return (blocks: out, remap: remap);
}

/// 把 XHTML 里的连续空白压成一个空格。
///
/// 只折叠 HTML 可折叠的 ASCII 空白（空格、Tab、换行、换页）；U+3000 表意空格
/// 是作者有意的全角缩进，尤其树形代码、诗歌行，不能当普通空白吞掉。
///
/// 注意这里**不能**直接 trim 掉首尾空格：`<b>粗</b>体` 这种紧贴的标签，
/// 左边 run 尾部、右边 run 头部的空格是有意义的。所以首尾各保留一个空格
/// 由后续处理，真正拼接时再看上下文。
String? _clean(String? s) {
  if (s == null) return null;
  final t = s.replaceAll(RegExp(r'[ \t\r\n\f]+'), ' ');
  return t;
}
