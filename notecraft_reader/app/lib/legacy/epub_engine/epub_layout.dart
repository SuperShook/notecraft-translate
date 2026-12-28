// Notecraft · EPUB 排版层：把块序列排成固定尺寸的「页」
//
// 这是让 EPUB 和 PDF 体验一致的关键一步。PDF 天生就是一张张固定尺寸的页面，
// 而 EPUB 是「可重排」的活字流。要两边的翻页、页码、进度、缩放全都一样，
// 就得先把 EPUB 也变成固定尺寸的页 —— 给它一张虚拟的纸，把章节内容排上去，
// 满了就切下一页。切完之后，EPUB 和 PDF 在阅读器眼里就都是
// 「N 页 × 每页一张位图」，后面所有的交互都只有一套实现。
//
// 纸张尺寸选 420×630pt（2:3）。这个比例的考虑：
//   * 手机上按整页适配（fit page）缩到 390 宽时缩放约 0.93，17.5pt 正文
//     渲染出来约 16px —— 中文在手机上正好。
//   * 桌面上按高度适配到 800px 时缩放约 1.27，正文约 22px —— 也正好。
//   * 2:3 接近 32 开本，和纸质书一致，看久了不别扭。
//
// 断页发生在行边界上：先让 Flutter 的 TextPainter 按正文宽度排一遍，
// 拿到每行的高度，攒到装不下为止，再用 getPositionForOffset 问出「下一行
// 是从第几个字开始」，把段落切成两半，剩下的一半留到下一页。
// 这样切出来的断点**就是**排版引擎自己的断点，不会出现「半行」或者
// 「上一页末尾和下一页开头差一个字」这类错位。自己实现断行算法是
// 走不通的：中文断行规则、标点挤压、西文连字符都是排版引擎在管。

import 'dart:math' as math;
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../engines/book_model.dart';
import '../../app/log.dart';
import '../../reader/epub_links.dart';
import 'epub_document.dart';
import 'epub_css.dart';
import 'epub_fonts.dart';
import 'epub_block_border.dart';
import 'epub_table.dart';
import 'epub_table_border.dart';
import '../../engines/paper_tone.dart';
import '../../reader/ink/ink_display_color.dart' show invertBlackWhiteColor;
import '../../reader/ink/gif_frames.dart' show GifAnimation, gifFrameIndexAt;
import 'svg_raster.dart';

/// 电子书的排版规格。
///
/// 为什么参数全在这里、而不是散在渲染代码里：之后要做「字号调节」这个功能，
/// 只要换一份 EbookTypo 重新排版即可，渲染层一行都不用动。
@immutable
class EbookTypo {
  const EbookTypo({
    this.bodySize = 17.5,
    this.lineHeight = 1.72,
    this.paragraphGap = 0.62,
    this.indentFirstLine = false,
    this.indentOverridesAuthorZero = false,
    this.headingScale = const <double>[2.0, 1.6, 1.32, 1.15, 1.06, 1.0],
    this.headingGapTop = 0.9,
    this.headingGapBottom = 0.45,
    this.marginTop = 46,
    this.marginBottom = 48,
    this.marginLeft = 42,
    this.marginRight = 42,
    this.listIndent = 16,
    this.quoteIndent = 18,
    this.imageMaxHeight = 0.82,
    this.imageShrinkToFit = false,
    this.imageShrinkMaxPercent = 30,
    this.footnoteShrink = true,
    this.ruleGap = 0.9,
    this.preSize = 0.82,
    this.fontFamily,
    this.fontFamilyFallback,
    this.latinFontFamily,
    this.digitFontFamily,
    this.fonts,
    this.honorPageBreak = true,
  });

  /// 正文字号（point）。
  final double bodySize;

  /// 行高倍数。
  final double lineHeight;

  /// 段间距，单位是正文字号的倍数。
  final double paragraphGap;

  /// 段落是否首行缩进。中文书缩进两字宽（排版时按 bodySize 算），西文书不缩进。
  final bool indentFirstLine;

  /// Reader typography (CJK default) overrides an authored zero indent on
  /// ordinary paragraphs, like a later-injected reader stylesheet. Nonzero
  /// authored indents and centered/right/table/list content remain respected.
  final bool indentOverridesAuthorZero;

  /// h1–h6 相对正文字号的倍数。
  final List<double> headingScale;
  final double headingGapTop;
  final double headingGapBottom;

  final double marginTop;
  final double marginBottom;
  final double marginLeft;
  final double marginRight;

  final double listIndent;
  final double quoteIndent;

  /// 图片最大高度占正文区高度的比例（超过就缩放，不跨页）。
  final double imageMaxHeight;

  /// **图片装不下时，是否允许缩小塞进当前页**（用户 2026-11-27 裁定：做成开关，
  /// 关=默认排版，开=我们的规则）。
  ///
  /// 关（默认）⟹ 装不下就整张翻页。
  /// 开 ⟹ 剩余空间 ≥ 图高 70% 时缩小塞入（最多缩 30%）；书里声明过宽度、或
  /// 整页型竖版图一律不动。
  final bool imageShrinkToFit;

  /// 最多允许缩小多少百分比（0..60）。判据：剩余 ≥ 图高 × (1 - pct/100)。
  final int imageShrinkMaxPercent;

  /// **脚注/上标标记是否缩小显示**（用户 2026-11-27 裁定：做成开关）。
  ///
  /// 开（默认）⟹ `<sup>` / `<sub>` 的 run 缩到 0.72 倍；关 ⟹ 与正文同字号、
  /// 同基线，完全正常显示。这样 `[1]` 这类没有完整上标字形的标记也有了退路。
  final bool footnoteShrink;

  final double ruleGap;

  /// 等宽/预排版文字相对正文字号的比例。
  final double preSize;

  /// 正文字体族名。null 表示交给平台默认字体。
  ///
  /// 单独抽出来的原因：正文排版在这里自己建 `TextPainter`，走不到
  /// `ThemeData.fontFamilyFallback`。桌面 Web 上 Flutter 默认只带 Roboto，
  /// 中文字全落不到字形，满页豆腐块；三端系统的中文字体也各不相同，
  /// 谁命中谁决定行宽，同一本书断页位置就会漂移。由外面传入应用自带的
  /// 字体族名，三端版面才一致。
  final String? fontFamily;

  /// 正文的字体回落链（多语言）。
  ///
  /// [fontFamily] 只解决「三端版面一致」，不解决「这门语言有没有字形」：自带的
  /// 是 Noto Sans SC，韩文 / 阿拉伯 / 泰文 / 天城文的覆盖率是 **0%**，只给一个
  /// 族名的话那些文字整篇是豆腐块。回落链里排的是**系统字体名** —— Flutter 挨个
  /// 去问系统，装了就命中、没装就跳过，一个字节都不进安装包。
  /// 见 `demo/tokens.dart` 的 `kFontFallback`。
  final List<String>? fontFamilyFallback;

  /// **英文字体**（用户 2026-11-24：「你把这个中英两套字体也给接入进项目里我看看
  /// 效果吧」）。
  ///
  /// null / 空 / 与 [fontFamily] 相同 ⟹ 不切分，整段用 [fontFamily]。
  ///
  /// 为什么需要它：`fontFamilyFallback` 是**按字形缺失**回退，不是按语言。
  /// 中文字体（微软雅黑等）自带拉丁字形 ⟹ 英文永远用不到英文字体。
  /// 要真正中英分开，必须在排版层按字符切 span。
  final String? latinFontFamily;

  /// **数字用哪个字体**（用户 2026-11-24：「把数字跟着中英文哪个字体交给用户，
  /// 或者是数字可以用第三种字体」）。
  ///
  ///   · null / 空 ⟹ 数字跟**英文字体**（默认，中文书里数字用西文字体更整齐）
  ///   · 与 [fontFamily] 相同 ⟹ 数字跟**中文字体**
  ///   · 其它 ⟹ 数字用**第三种字体**
  ///
  /// 只影响半角数字 `0-9`。全角数字（`０-９`）永远归中文字体 —— 它们是全角
  /// 宽度的，换字体会让版面错乱。
  final String? digitFontFamily;

  /// 本书的嵌入字体账本（作者 font-family 栈 → 按书唯一运行时族名）。
  /// null = 不启用作者嵌入字体，行为与旧版逐像素相同。
  final EpubFontRegistry? fonts;

  /// 书里写的分页符（`break-before: always` / `page-break-before: always`）
  /// 要不要生效。关掉时那些声明被当成没写过。
  ///
  /// 章与章之间本来就分页（一章一个 spine 项、各自排各自的），所以这条管的是
  /// **一章内部**的分页 —— 一章里拆成好几节的书很常见。开关放在阅读器里由读者
  /// 定，理由见 `book_locator.dart` 的 [BookStyle.honorPageBreak]。
  final bool honorPageBreak;

  EbookTypo copyWith({
    double? bodySize,
    double? lineHeight,
    double? marginTop,
    double? marginBottom,
    double? marginLeft,
    double? marginRight,
    bool? indentFirstLine,
    bool? indentOverridesAuthorZero,
    double? paragraphGap,
    String? fontFamily,
    String? latinFontFamily,
    String? digitFontFamily,
    List<String>? fontFamilyFallback,
    EpubFontRegistry? fonts,
    bool? honorPageBreak,
    bool? imageShrinkToFit,
    int? imageShrinkMaxPercent,
    bool? footnoteShrink,
    double? imageMaxHeight,
  }) => EbookTypo(
    bodySize: bodySize ?? this.bodySize,
    lineHeight: lineHeight ?? this.lineHeight,
    paragraphGap: paragraphGap ?? this.paragraphGap,
    indentFirstLine: indentFirstLine ?? this.indentFirstLine,
    indentOverridesAuthorZero:
        indentOverridesAuthorZero ?? this.indentOverridesAuthorZero,
    headingScale: headingScale,
    headingGapTop: headingGapTop,
    headingGapBottom: headingGapBottom,
    marginTop: marginTop ?? this.marginTop,
    marginBottom: marginBottom ?? this.marginBottom,
    marginLeft: marginLeft ?? this.marginLeft,
    marginRight: marginRight ?? this.marginRight,
    listIndent: listIndent,
    quoteIndent: quoteIndent,
    imageMaxHeight: imageMaxHeight ?? this.imageMaxHeight,
    imageShrinkToFit: imageShrinkToFit ?? this.imageShrinkToFit,
    imageShrinkMaxPercent: imageShrinkMaxPercent ?? this.imageShrinkMaxPercent,
    footnoteShrink: footnoteShrink ?? this.footnoteShrink,
    ruleGap: ruleGap,
    preSize: preSize,
    fontFamily: fontFamily ?? this.fontFamily,
    fontFamilyFallback: fontFamilyFallback ?? this.fontFamilyFallback,
    latinFontFamily: latinFontFamily ?? this.latinFontFamily,
    digitFontFamily: digitFontFamily ?? this.digitFontFamily,
    fonts: fonts ?? this.fonts,
    honorPageBreak: honorPageBreak ?? this.honorPageBreak,
  );

  /// 按语言习惯挑排版风格。
  ///
  /// 中文书的传统是「首行缩进两字 + 段间不加空」，西文书是「不缩进 + 段间空一行」。
  /// 这不是小事：中文书按西文规则排出来会显得松散、段落界限还反而不清。
  static EbookTypo forLanguage(String? lang) {
    final l = (lang ?? '').toLowerCase();
    if (l.startsWith('zh') || l.startsWith('ja') || l.startsWith('ko')) {
      return const EbookTypo(
        indentFirstLine: true,
        indentOverridesAuthorZero: true,
        // 中文排版惯例：段间几乎不留空，靠首行缩进分清段落。
        paragraphGap: 0.12,
      );
    }
    return const EbookTypo();
  }

  double get contentWidth => 0; // 占位，实际由 PageSize 决定（见 layoutChapter）
}

/// 排版时用的颜色。引擎不依赖 UI 的 token，所以从这里传。
@immutable
class LayoutColors {
  const LayoutColors({
    required this.text,
    required this.muted,
    required this.link,
    required this.codeBackground,
    required this.rule,
    required this.quoteBar,
    this.paper = const ui.Color(0xFFFFFFFF),
    this.imageDim = kDarkImageDim,
  });

  final ui.Color text;
  final ui.Color muted;
  final ui.Color link;
  final ui.Color codeBackground;
  final ui.Color rule;
  final ui.Color quoteBar;

  /// 纸张底色。矢量插图里画成纯白的部分要换成它 —— 否则深色主题下一张带白底
  /// 的线稿会留一块亮白。默认白（浅色主题下等于不换）。
  final ui.Color paper;

  /// 深色纸上位图压暗的强度（0 = 不压，0.30 = 默认）。
  ///
  /// 默认值保住旧行为：深色纸上一律压 [kDarkImageDim]。设置里的「图片变暗」
  /// 开关与强度由宿主编进这里（见 _pagedColors），关掉就是 0。
  final double imageDim;

  /// 这张纸算不算深色。深色纸上照片要压暗，见 [paintLaidOutPage]。
  bool get onDarkPaper => paperIsDark(paper);
}

/// 页面上一个已经摆好位置的物件。
sealed class PageItem {
  const PageItem({required this.x, required this.y});

  final double x;
  final double y;
}

/// One physical piece of a logical [TextItem]. A paragraph with a positive
/// first-line indent owns two pieces (indented first line + remaining lines),
/// while the item still carries one continuous logical text and character range.
class _TextPiece {
  const _TextPiece({
    required this.start,
    required this.runs,
    required this.layoutRuns,
    required this.length,
    required this.dx,
    required this.dy,
    required this.maxWidth,
    required this.align,
    this.singleLine = false,
  });

  /// This physical piece's own logical runs (used for links, anchors, rich text).
  final List<TextRun> runs;

  /// Runs handed to TextPainter. For a justified wrapped first line this contains
  /// the following text too, so Flutter knows the line is not the paragraph's
  /// last line and stretches it. Only [length] characters belong to this piece.
  final List<TextRun>? layoutRuns;

  /// Number of logical characters in this piece.
  final int length;

  /// Logical character start inside [TextItem.text].
  final int start;

  /// Offset relative to the item's block origin.
  final double dx;
  final double dy;

  /// Painter layout width. Only the first line is narrowed by text-indent.
  final double maxWidth;
  final TextAlign align;

  /// A first line ending in a hard newline must not create an empty second line
  /// in its own painter.
  final bool singleLine;
}

/// Laid-out, read-only geometry for one [_TextPiece].
class TextPaintFragment {
  const TextPaintFragment({
    required this.start,
    required this.runs,
    required this.painter,
    required this.dx,
    required this.dy,
    required this.align,
    required this.length,
  });

  /// Logical character offset inside [TextItem.text].
  final int start;

  /// Number of logical characters in this fragment. This can be smaller than
  /// `painter.plainText.length` for a justified first line whose painter also
  /// carries following runs only to keep the first line a non-final line.
  final int length;
  final List<TextRun> runs;
  final TextPainter painter;

  /// Offset relative to the owning item's block origin.
  final double dx;
  final double dy;
  final TextAlign align;

  int get end => start + length;
}

/// 一段文字。painter 已经 layout 过了，绘制时直接用。
class TextItem extends PageItem {
  // 实验田：不再持有 TextPainter，只持有「重建它需要的规格」。
  // 排好版的段落（native Paragraph）是全量排版常驻的最大头：786 页的书
  // 约几万个，每个都抱一份字形缓冲。改成按 [painterFor] 的 LRU 池重建后，
  // 常驻从「全书」缩到「池子上限 + 在世 Picture 引用到的那些」。
  //
  // 淘汰**只从池子里丢引用，绝不 dispose** —— 已经录进 Picture 的
  // drawParagraph 还攥着那个段落，dispose 会让那一页画崩。丢引用让 GC
  // 在 Picture 也淘汰之后自然回收，与 paged_picture_cache.dart 第 3 条
  // 硬约定同一个模式（「淘汰只丢引用，不 dispose」）。
  TextItem({
    required super.x,
    required super.y,
    required List<TextRun> runs,
    required _BlockSpec spec,
    required LayoutColors colors,
    required double availW,
    required double lineIndent,
    required TextAlign align,
    required this.fontFamily,
    required this.fontFamilyFallback,
    this.latinFontFamily,
    this.digitFontFamily,
    required this.text,
    required this.height,
    this.boxInsetTop = 0,
    this.boxInsetBottom = 0,
    this.boxInsetLeft = 0,
    this.boxInsetRight = 0,
    this.boxWidth,
    this.boxFirstFragment = true,
    this.boxLastFragment = true,
    this.bgArgb,
    this.isTableHeader = false,
    this.imageSlots = const <(int, ui.Image?)>[],
    this.fonts,
    this.poolOwner,
    this.isTableCell = false,
    this.marker,
    this.cellRow,
    this.cellCol,
    this.blockIndex,
    this.blockCharOffset,
    this.cssBox,
    this.isCodeBlock = false,
    double? paintWidth,
    List<_TextPiece>? pieces,
  }) : _runs = runs,
       _spec = spec,
       _colors = colors,
       _availW = availW,
       _lineIndent = lineIndent,
       _align = align,
       _pieces =
           pieces ??
           <_TextPiece>[
             _TextPiece(
               runs: runs,
               layoutRuns: null,
               length: _totalLength(runs),
               start: 0,
               dx: 0,
               dy: 0,
               maxWidth: paintWidth ?? (availW - lineIndent),
               align: align,
             ),
           ];

  final List<TextRun> _runs;
  final List<_TextPiece> _pieces;
  final _BlockSpec _spec;

  /// 池治理用的来源标记（layoutChapter 的 poolOwner 传入）：换书 dispose 时
  /// 按它精准摘除本实例在池里的条目（[painterPoolPurge]）—— 池是进程级
  /// static，不清就跨书滞留旧段落。换色派生（[withColors]）继承同键。
  Object? poolOwner;
  final LayoutColors _colors;
  final double _availW;
  final double _lineIndent;
  final TextAlign _align;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  /// 英文字体（中英双字体切分用，见 [EbookTypo.latinFontFamily]）。
  final String? latinFontFamily;

  /// 数字字体（见 [EbookTypo.digitFontFamily]）。
  final String? digitFontFamily;

  /// 嵌入字体账本：池子重建/换色/链接命中重排时，作者字体栈仍按同一份映射解析。
  final EpubFontRegistry? fonts;

  /// 这一段文字的纯文本，排版时顺手存下的。
  ///
  /// **为什么单独存**：检索、目录回查、选区偏移只要「字」，不需要排版好的
  /// 段落。以前这些路径隔着 painter 问 plainText —— 现在 painter 是池里
  /// 按需重建的，让全书回查去触发几万次 native layout 等于没省。text 不
  /// 变（换主题不动字），存一份字符串远比重建一个段落便宜。
  final String text;

  /// 块底色（`background-color`），`0xAARRGGBB`。null = 不画。
  ///
  /// 用户 2026-11-27：「代码块做成默认的那种样子，你明白什么意思对吧」——
  /// 网页里代码块 / 提示框的第一件视觉标识就是一块底色。
  final int? bgArgb;

  /// 这一段是不是**代码块**（`<pre>`）。
  ///
  /// 用户 2026-11-27：「你先把代码块那个经典的 block 块画上去」—— 与普通
  /// 提示框的区别只在绘制层：代码块要圆角、外扩内边距、左侧一条强调竖条。
  final bool isCodeBlock;

  /// 排好的段落本体。走 [painterFor] 的 LRU 池；每次取都是「最近用过」。
  /// 这一段的 run 列表（排版期给"锚点落点"回调用；外部只读）。
  List<TextRun> get runs => _runs;

  /// 兼容入口：单片段（未缩进的普通段落、表格格等）就是它唯一的 painter。
  /// 多片段段落必须用 [paintFragments] 取全部几何；不要拿首行 painter 当全文。
  TextPainter get painter => paintFragments.first.painter;

  /// 这一项的全部物理片段（带各自的 painter、逻辑起点与偏移）。
  List<TextPaintFragment> get paintFragments => _fragmentsFor(this);

  final double height;

  /// Distance from this item's border-box top to its first line box: the
  /// block's own padding-top + border-top. [y] is the content top, so painted
  /// backgrounds/borders start at `y - boxInsetTop`. Zero for un-styled blocks.
  double boxInsetTop;

  /// padding-bottom + border-bottom, added below the last line box of the block.
  double boxInsetBottom;

  /// Left/right border widths occupying the border box. [x] is the content
  /// left edge, so the painted box starts at `x - boxInsetLeft`.
  double boxInsetLeft;

  /// Right border width included in the painted border box.
  double boxInsetRight;

  /// Exact painted border-box width (content width + both horizontal borders).
  /// Null falls back to the legacy [availW] for items outside styled blocks.
  double? boxWidth;

  /// Whether this item owns the original box's start/end edge. Paragraphs split
  /// across pages keep left/right edges on every slice, but top only on the
  /// first slice and bottom only on the last (box-decoration-break: slice).
  bool boxFirstFragment;
  bool boxLastFragment;

  /// 行内图片的落点：`(占位符在 text 里的下标, 图片)`。
  /// 第二项为 null 表示这张没加载出来 —— 位置照占，只是不画。
  final List<(int, ui.Image?)> imageSlots;

  /// 这一项是表格单元格里的文字（不是正文段落）。
  ///
  /// 为什么要标记：版面自检（单元格矩形有没有越出正文区）和表格测试都要能从
  /// 排版结果里认出「哪些文字属于表格」—— 否则只能靠 y 坐标猜，猜不准。
  final bool isTableCell;

  /// 表格格子的**行号 / 列号**（0 基）；非表格格子为 null。
  ///
  /// 用户 2026-11-08：「你要是实在困难记住，那就把它的行列数记下来再反选文字呢？」
  /// —— 表格是**固定大小**的（不像正文会重排），所以行列坐标是稳定标识：
  /// 弹窗里选中第 3 行第 2 列，真实页上就是同一个格子。
  /// 按文字反查会重复命中（同一段文字在表里出现多次），按行列不会。
  final int? cellRow;
  final int? cellCol;

  /// 这一块来自章节内容里的第几个 block（块下标）。
  ///
  /// **这是能跨重排存活的坐标**（2026-11-17）：`itemIndex` 是本页 items 数组
  /// 的下标 —— 换个字号，同一段文字在新排版里可能是第 0 个也可能第 3 个 item，
  /// 于是「按 itemIndex 回查锚点」必然指到别的段落上。块下标只在**章节内容
  /// 变化**时才变，重排不变。
  ///
  /// null = 排版器没给（表格派生块、withColors 派生等），这时退回 itemIndex。
  final int? blockIndex;

  /// 此 item 在 block.plainText 中的字符起点，供表格多单元格锚点使用。
  final int? blockCharOffset;

  /// 这一块的 CSS 盒模型（边框 / 圆角 / 右内边距等）。null = 作者没写。
  ///
  /// 只存**作者写的那份**，不在这里算颜色：深色纸的边框色要在绘制期按纸色
  /// 派生，烤进来就会像 `bgArgb` 那次一样切主题不反色。
  final CssBox? cssBox;

  /// 列表项的项目符号 / 编号（`•` / `1.`），非列表项为 null。
  ///
  /// **为什么挂在 TextItem 上而不是塞进 runs**：塞进正文会让它参与断行、
  /// 参与选区、参与「复制本页」的纯文本 —— 用户复制一段列表会得到
  /// 「• 第一项」。它是一列**版面装饰**，与正文分属两列（用户裁定
  /// 2026-11-07：「列表限制要靠列」）：符号占左列、正文占右列，各自对齐。
  ///
  /// 排版期由 [_placeText] 从 Block.marker 传下来；绘制期由
  /// [paintLaidOutPage] 单独画在正文左侧。
  final String? marker;

  /// 可用宽度（格宽减去左右内边距）。表格的列宽/内边距自检用。
  double get availW => _availW;

  /// 首行缩进（从 `x` 里减掉它才是块盒子的左沿）。边框与底色都按块盒子铺。
  double get lineIndent => _lineIndent;

  /// 这一项要求的对齐。财务表的右对齐数字列靠它验证。
  TextAlign get align => _align;

  /// 换主题：规格全同，只换色。不重建任何段落 —— 下一次 [painterFor]
  /// 没命中池子时自然按新色重建（与旧的 recolor 就地重排等价，且更省：
  /// 没被再画到的段落连重建都不发生）。
  /// **全量拷贝，唯一正确的重建方式**。
  ///
  /// 为什么必须有它（用户 2026-11-27：「你为什么总是重补啊？我们是自研 epub 你
  /// 为什么不从根源上解决反而去打补丁」）：
  ///
  /// 在此之前，凡是「换主题」「换页偏移」「缩放」都要**手写一份完整的 TextItem
  /// 构造**，于是每加一个显示字段就必然漏一处，症状还各不相同：
  ///   · `withColors` 漏 bgArgb/isCodeBlock ⟹ 切主题后代码块底色消失；
  ///   · `_shiftItem` 漏 bgArgb/cellRow  ⟹ 表头底色消失、表格格子丢行列号；
  ///   · `_mergeAdjacent` 漏 sup/sub    ⟹ 上下标被并进普通文字。
  /// 同一个 bug 换个字段就会再犯一次，补丁永远补不完。
  ///
  /// 有 copyWith 之后，**新增字段只需要改这里一处**，三个重建点自动带上。
  /// 这一段是**表格表头格**（`<th>`）。
  ///
  /// 底色**不烤进 bgArgb**：`bgArgb` 只存书里写的值，表头的默认底色由绘制期
  /// 按当前纸色派生（`_derivedBlockBg`）—— 否则切主题不反色。
  final bool isTableHeader;

  /// 诊断/测试用：这一段的字号（可能被作者 `font-size` 改过）。
  double get specSize => _spec.size;

  /// 诊断/测试用：行高倍数（作者 `line-height` 会改写它）。
  double get specLineHeightRatio => _spec.heightRatio;

  /// 诊断/测试用：每字符额外字距（作者 `letter-spacing`）。
  double? get specLetterSpacing => _spec.letterSpacing;

  TextItem copyWith({
    double? x,
    double? y,
    List<TextRun>? runs,
    _BlockSpec? spec,
    LayoutColors? colors,
    double? availW,
    double? lineIndent,
    TextAlign? align,
    String? fontFamily,
    List<String>? fontFamilyFallback,
    String? latinFontFamily,
    String? digitFontFamily,
    EpubFontRegistry? fonts,
    String? text,
    double? height,
    double? boxInsetTop,
    double? boxInsetBottom,
    double? boxInsetLeft,
    double? boxInsetRight,
    double? boxWidth,
    bool? boxFirstFragment,
    bool? boxLastFragment,
    int? bgArgb,
    bool? isTableHeader,
    List<(int, ui.Image?)>? imageSlots,
    bool? isTableCell,
    String? marker,
    int? cellRow,
    int? cellCol,
    int? blockIndex,
    int? blockCharOffset,
    CssBox? cssBox,
    bool? isCodeBlock,
    List<_TextPiece>? pieces,
    bool rebuildFragments = false,
  }) => TextItem(
    x: x ?? this.x,
    y: y ?? this.y,
    runs: runs ?? _runs,
    spec: spec ?? _spec,
    colors: colors ?? _colors,
    availW: availW ?? _availW,
    lineIndent: lineIndent ?? _lineIndent,
    align: align ?? _align,
    fontFamily: fontFamily ?? this.fontFamily,
    fontFamilyFallback: fontFamilyFallback ?? this.fontFamilyFallback,
    latinFontFamily: latinFontFamily ?? this.latinFontFamily,
    digitFontFamily: digitFontFamily ?? this.digitFontFamily,
    fonts: fonts ?? this.fonts,
    text: text ?? this.text,
    height: height ?? this.height,
    boxInsetTop: boxInsetTop ?? this.boxInsetTop,
    boxInsetBottom: boxInsetBottom ?? this.boxInsetBottom,
    boxInsetLeft: boxInsetLeft ?? this.boxInsetLeft,
    boxInsetRight: boxInsetRight ?? this.boxInsetRight,
    boxWidth: boxWidth ?? this.boxWidth,
    boxFirstFragment: boxFirstFragment ?? this.boxFirstFragment,
    boxLastFragment: boxLastFragment ?? this.boxLastFragment,
    bgArgb: bgArgb ?? this.bgArgb,
    isTableHeader: isTableHeader ?? this.isTableHeader,
    imageSlots: imageSlots ?? this.imageSlots,
    isTableCell: isTableCell ?? this.isTableCell,
    marker: marker ?? this.marker,
    cellRow: cellRow ?? this.cellRow,
    cellCol: cellCol ?? this.cellCol,
    blockIndex: blockIndex ?? this.blockIndex,
    blockCharOffset: blockCharOffset ?? this.blockCharOffset,
    cssBox: cssBox ?? this.cssBox,
    isCodeBlock: isCodeBlock ?? this.isCodeBlock,
    // A changed glyph size / width invalidates the cached physical fragments.
    // Keeping the old pieces here made shrunk body-table text paint at its
    // original larger width (right-hand cells ran past the paper edge even
    // though height/availW had been recomputed).
    pieces:
        pieces ??
        ((rebuildFragments || spec != null || availW != null || lineIndent != null)
            ? null
            : _pieces),
  )..poolOwner = poolOwner;

  /// 换主题时重建（只换颜色，几何与内容全带上）。
  ///
  /// **每加一个字段都必须补到这里** —— 它是一次手写的全量拷贝，漏一个就
  /// 表现为「切主题后那个东西消失」。用户 2026-11-27 报的「切换一次黑白主题
  /// 后代码块区域消失」就是 `bgArgb` / `isCodeBlock` 没带过来。
  TextItem withColors(LayoutColors next) => copyWith(colors: next);
}

// ── 段落排版池（TextItem → 已 layout 的 TextPainter）──────────────────────

/// 池子上限（段落条数）。一页正文平均约 2–3 个 TextItem。
///
/// 2026-12-19 实测（fogg、字号 36/KaiTi、1346 页、3161 个 TextItem）：原 1600
/// 条会持有约 2500 个原生段落片段；顺序翻完整本时 400 条相比 1600 条少占
/// 约 117 MiB 专用内存，翻页窗口的缓存命中/未命中次数完全相同。400 条约
/// 覆盖最近一百多页，仍大于 96 页 Picture 缓存窗口的需求。命中未命中只决定
/// 是否按同一组规格重建 TextPainter，不改变任何排版、分页或绘制结果。
const int kPainterPoolCap = 400;

/// Opt-in cap for the experimental managed-image mode. Continuous scrolling
/// with 16pt fogg filled the default 400-entry pool; a bidirectional scroll
/// A/B showed 128 retains most of the resident-memory saving while avoiding
/// the extra rebuild cost of a more aggressive cap. OFF mode keeps 400.
const int kManagedExperimentPainterPoolCap = 128;

/// Effective LRU bound. Only the managed experiment changes this; the stable
/// default and all non-experimental callers stay on [kPainterPoolCap].
int _painterPoolCap = kPainterPoolCap;

/// Current effective paragraph-pool bound (read-only diagnostics / tests).
int get painterPoolCap => _painterPoolCap;

/// Select the LRU bound for the optional managed experiment. Dropping old
/// entries only releases pool references; it never disposes painters that a
/// recorded Picture or another owner may still be using. Restoring 400 does
/// not eagerly refill the pool; later misses refill up to the new bound.
void painterPoolSetCap(int cap) {
  if (cap < 1) throw ArgumentError.value(cap, 'cap', 'must be >= 1');
  _painterPoolCap = cap;
  while (_painterPool.length > _painterPoolCap) {
    _painterPool.remove(_painterPool.keys.first);
  }
}

/// 插入序即 LRU 序（Dart LinkedHashMap 保序；命中时先删再插 = 挪到队尾）。
/// 与 paged_picture_cache.dart 同一个范式。
final Map<TextItem, List<TextPaintFragment>> _painterPool =
    <TextItem, List<TextPaintFragment>>{};
final List<TextPainter> _retiredPainters = <TextPainter>[];

int get painterRetiredCount => _retiredPainters.length;

/// Move an entire retired book's pooled TextPainters to the deferred-dispose
/// queue. Their native Paragraphs can pin embedded fonts until released.
int painterPoolRetire(Object owner) {
  int retired = 0;
  final List<TextItem> doomed = <TextItem>[];
  for (final MapEntry<TextItem, List<TextPaintFragment>> e
      in _painterPool.entries) {
    if (e.key.poolOwner == owner) doomed.add(e.key);
  }
  for (final TextItem k in doomed) {
    final List<TextPaintFragment>? fragments = _painterPool.remove(k);
    if (fragments == null) continue;
    for (final TextPaintFragment f in fragments) {
      _retiredPainters.add(f.painter);
      retired++;
    }
  }
  return retired;
}

/// Called after the replacement frame with no retired Picture still drawing.
int disposeRetiredPainters() {
  if (_retiredPainters.isEmpty) return 0;
  final List<TextPainter> doomed = List<TextPainter>.of(_retiredPainters);
  _retiredPainters.clear();
  for (final TextPainter p in doomed) {
    // TextPainter.paint replaces its layout paragraph with a paint-styled copy.
    // Explicitly invalidate that live layout before dispose so the native
    // Paragraph releases every embedded-typeface reference deterministically.
    p.markNeedsLayout();
    p.dispose();
  }
  return doomed.length;
}

/// 取（或重建）这一段的排版结果。
///
/// 重建 = [_buildPainter] + layout，参数全部来自 [TextItem] 里存的规格 ——
/// 断行、行高、字重轴与当初排版时逐参数一致（同一个函数、同一组入参），
/// 所以「占位框与画出来的字」不可能错位。
List<TextPaintFragment> _fragmentsFor(TextItem item) {
  final List<TextPaintFragment>? hot = _painterPool.remove(item);
  if (hot != null) {
    _painterPool[item] = hot;
    return hot;
  }
  final List<TextPaintFragment> fresh = _buildFreshFragments(item);
  _painterPool[item] = fresh;
  // 只丢引用，不 dispose（见 TextItem 的注释）。
  while (_painterPool.length > _painterPoolCap) {
    _painterPool.remove(_painterPool.keys.first);
  }
  return fresh;
}

/// Build detached fragments for one-shot metadata reads (link hit boxes and
/// line tops). The caller owns these TextPainters and must dispose them; they
/// never enter [_painterPool], so reading metadata does not retain a second
/// generation of native Paragraphs.
List<TextPaintFragment> _buildFreshFragments(TextItem item) {
  final List<TextPaintFragment> fresh = <TextPaintFragment>[];
  for (final _TextPiece piece in item._pieces) {
    final TextPainter tp = _buildPainter(
      piece.layoutRuns ?? piece.runs,
      item._spec,
      item._colors,
      piece.maxWidth,
      fontFamily: item.fontFamily,
      fontFamilyFallback: item.fontFamilyFallback,
      latinFontFamily: item.latinFontFamily,
      digitFontFamily: item.digitFontFamily,
      fonts: item.fonts,
      textAlign: piece.align,
      isBlockCode: item._spec.isCodeBlock,
      maxLines: piece.singleLine ? 1 : null,
    );
    // **`minWidth` 必须一起给**。只传 `maxWidth` 时 Flutter 按内容取宽，
    // `textAlign` 就退化成左对齐（用户 2026-11-27：「缩进对齐依旧失败」）。
    // 测试证据：三种对齐的首字 x 全是 0.0。
    tp.layout(minWidth: piece.maxWidth, maxWidth: piece.maxWidth);
    fresh.add(
      TextPaintFragment(
        start: piece.start,
        runs: piece.runs,
        painter: tp,
        dx: piece.dx,
        dy: piece.dy,
        align: piece.align,
        length: piece.length,
      ),
    );
  }
  return fresh;
}

void _disposeDetachedFragments(List<TextPaintFragment> fragments) {
  for (final TextPaintFragment fragment in fragments) {
    fragment.painter.dispose();
  }
}

/// 兼容旧调用：返回首片段的 painter。多片段排版必须遍历 [TextItem.paintFragments]。
TextPainter painterFor(TextItem item) => _fragmentsFor(item).first.painter;

/// 池子当前条目数（诊断/测试用）。
int get painterPoolSize => _painterPool.length;

int get painterPoolFragmentCount {
  int total = 0;
  for (final List<TextPaintFragment> fragments in _painterPool.values) {
    total += fragments.length;
  }
  return total;
}

/// 摘除某个主人（一次排版实例）在池里的全部条目，返回摘除数。
///
/// 池是进程级 static，键是 [TextItem]。换书 dispose、同实例 relayout 前
/// 必须按 [TextItem.poolOwner] 精准清 —— 不清就跨实例滞留（旧书的段落与其
/// span 树一直被池引用，直到池满才被 LRU 挤掉；换书频繁就是慢性占用）。
///
/// 只从池丢引用，不 dispose 段落：此刻可能仍有 Picture 引用它（与淘汰同纪律）。
int painterPoolCountOwnedBy(Object owner) {
  int n = 0;
  for (final MapEntry<TextItem, List<TextPaintFragment>> e
      in _painterPool.entries) {
    if (e.key.poolOwner == owner) n++;
  }
  return n;
}

int painterPoolPurge(Object owner) {
  final List<TextItem> doomed = <TextItem>[];
  for (final MapEntry<TextItem, List<TextPaintFragment>> e
      in _painterPool.entries) {
    if (e.key.poolOwner == owner) doomed.add(e.key);
  }
  for (final TextItem k in doomed) {
    _painterPool.remove(k);
  }
  return doomed.length;
}

/// 1 CSS px 折算成多少 point。
///
/// CSS 的 1px = 1/96 英寸，而排版里的 1pt = 1/72 英寸，所以 1px = 0.75pt。
/// EPUB 里 `<img>` 的尺寸是 CSS px（`width` 属性或 CSS），不是 point —— 以前
/// 直接把像素当 point 用，等于把所有图片都放大了 1/3，小图和「用图片画的字」
/// 上尤其明显。
const double kCssPxToPt = 0.75;

/// 把 `w × h` 缩到 `maxW × maxH` 以内，返回缩放比例。
///
/// 宽和高两条上限必须**同时**满足，所以比例取两者的较小值。取较大值就会突破
/// 其中一条：比上限区域更瘦高的图（w/h < maxW/maxH）会冲过高度上限，下半截
/// 画到纸张外面，被画布的 `ClipRRect` 悄悄裁掉 —— 画布裁剪不会报错，测试也
/// 不看画布，所以这个错误只能靠这一条注释和下面的测试盯着。
///
/// 只缩不放：两条上限以内的图一律返回 1.0，否则一张 32px 的装饰图会被拉成
/// 满页宽。
/// 图片块在版面上的尺寸。**唯一计算点**。
///
/// 两处共用（AGENTS §3「同一语义只写一处」）：
///   · `_placeBlock` 的图片分支（真正排版）；
///   · 「整组预估」（图前图注保护要提前知道组总高）。
///
/// 早先这两处如果各写一份，改上限/改规则必然漂 —— 那正是「图注保护时灵时不灵」
/// 这类 bug 的来源。
({double w, double h, bool pageLike, double? declared}) imageBoxSize({
  required Block block,
  required double contentW,
  required double contentH,
  required EbookTypo typo,
  required (double, double) nat,
}) {
  final double maxH = contentH * typo.imageMaxHeight;
  double w = nat.$1 * kCssPxToPt;
  double h = nat.$2 * kCssPxToPt;
  // 书里写了宽度就按它来 —— 写了 `width="100%"` 的装饰分隔图本来就该占满一行。
  final double? declared = _declaredWidth(
    block.imageWidthSpec,
    contentW,
    typo.bodySize,
  );
  if (declared != null) {
    h *= declared / w;
    w = declared;
  }
  // 竖版图（高 ≥ 宽）多半是整页插图/扫描页 ⟹ 高度上限放宽到 98%；横版仍守 82%。
  final bool pageLike = h >= w;
  final double capH = pageLike ? contentH * 0.98 : maxH;
  final double scale = _fitScale(w, h, contentW, capH);
  return (w: w * scale, h: h * scale, pageLike: pageLike, declared: declared);
}

/// 文本块的高度估算（「整组预估」用）。
///
/// 只求「够不够一页」这个量级，不追求与真排版逐点一致 —— 图前图注保护要的是
/// 「整组会不会装不下」，误差一两行不影响判断。
///
/// 按「字数 × 字号 ÷ 可用宽度」估行数：中文等宽、西文偏窄，混排时略保守（估多），
/// 保守方向是安全的（宁可提前翻页，也不要把表题和图拆开）。
/// 这段文字像不像「章节编号标题」（`1.2.2 电阻的并联`、`第三章 方法`、`Part 4`）。
///
/// **只用于排除**，不用于认图注：判据③ 用「图后紧跟短 heading」，而实测有 26%
/// 的命中是下一节的编号标题 ⟹ 排掉它们能把误伤压下去。
///
/// 图注本身很少以数字编号开头（它写的是「图 1-1」「表 2-3」，前面有个字）。
bool _looksLikeSectionNumber(String t) {
  // 1 / 1.2 / 1.2.2 / 1．2（全角点）开头，且后面跟空白或汉字
  if (RegExp(r'^\s*[0-9]+(\s*[.．]\s*[0-9]+)*\s*[\u4e00-\u9fff]').hasMatch(t)) {
    return true;
  }
  // 第三章 / 第 12 节 / 第一篇
  if (RegExp(r'^\s*第\s*[0-9一二三四五六七八九十百]+\s*[章节篇回]').hasMatch(t)) {
    return true;
  }
  // Part 4 / Chapter 3 / Section 2.1
  if (RegExp(
    r'^\s*(part|chapter|section|appendix)\s+[0-9ivxlc]+',
    caseSensitive: false,
  ).hasMatch(t)) {
    return true;
  }
  return false;
}

double _estimateTextHeight(Block b, double contentW, EbookTypo typo) {
  final int lv = b.kind == BlockKind.heading ? b.level.clamp(1, 6) : 0;
  final double font = lv > 0
      ? typo.bodySize * typo.headingScale[lv - 1]
      : typo.bodySize;
  final int len = math.max(1, b.plainText.length);
  final int lines = math.max(1, (len * font / math.max(1.0, contentW)).ceil());
  final double extra = lv > 0 ? typo.bodySize * typo.headingGapTop : 0;
  return extra + lines * font * typo.lineHeight;
}

/// Unicode 上标数字。全部落在 BMP，与源字符一样只占 1 个 UTF-16 code unit。
///
/// 为什么用「字符替换」而不是让字体做 OpenType 上标（`FontFeature.superscripts`）：
/// 中文阅读字体（微软雅黑 / 楷体）**没有 `sups`/`subs` 特性**，特性被静默忽略，
/// 结果就是「字号缩了、基线没抬」—— 用户 2026-11-27 的截图正是这个。
/// Unicode 里这些字形是**独立的码位**，任何字体缺字形都还能走回落链。
const Map<int, int> _kSupChars = <int, int>{
  0x30: 0x2070, // 0
  0x31: 0x00B9, // 1
  0x32: 0x00B2, // 2
  0x33: 0x00B3, // 3
  0x34: 0x2074, // 4
  0x35: 0x2075, // 5
  0x36: 0x2076, // 6
  0x37: 0x2077, // 7
  0x38: 0x2078, // 8
  0x39: 0x2079, // 9
  0x2B: 0x207A, // +
  0x2D: 0x207B, // -
  0x3D: 0x207C, // =
  0x28: 0x207D, // (
  0x29: 0x207E, // )
  0x6E: 0x207F, // n
  0x69: 0x2071, // i
};

/// Unicode 下标数字/字母。同样全部 BMP 单码位。
const Map<int, int> _kSubChars = <int, int>{
  0x30: 0x2080, 0x31: 0x2081, 0x32: 0x2082, 0x33: 0x2083,
  0x34: 0x2084, 0x35: 0x2085, 0x36: 0x2086, 0x37: 0x2087,
  0x38: 0x2088, 0x39: 0x2089,
  0x2B: 0x208A, 0x2D: 0x208B, 0x3D: 0x208C,
  0x28: 0x208D, 0x29: 0x208E,
  0x61: 0x2090, // a
  0x65: 0x2091, // e
  0x6F: 0x2092, // o
  0x78: 0x2093, // x
  0x68: 0x2095, // h
  0x6B: 0x2096, // k
  0x6C: 0x2097, // l
  0x6D: 0x2098, // m
  0x6E: 0x2099, // n
  0x70: 0x209A, // p
  0x73: 0x209B, // s
  0x74: 0x209C, // t
};

/// 把上/下标 run 的**显示文本**换成 Unicode 上下标字形。
///
/// **不变量：返回值与入参长度完全相同**（一个 UTF-16 code unit 换一个）。
/// 排版层所有按字符下标做的事（块内锚点、`blockFragments.start`、片段投影、
/// 选区几何）都建立在这个不变量的基础上，长度一变，锚点就会整体漂移。
///
/// 没有对应字形的字符**原样保留**：宁可它看起来还是普通字符，也绝不删字、
/// 绝不用多个码位拼一个上标。
String _substituteSupSub(String text, {required bool sup}) {
  final Map<int, int> map = sup ? _kSupChars : _kSubChars;
  // **全有或全无**（用户 2026-11-27：「脚注要么数字+符号都跟着变成上标，要么就
  // 全都一样正常显示」）。
  //
  // 逐字符替换会把 `<sup><a>[1]</a></sup>` 变成「[ 正常 + ¹ 上标 + ] 正常」——
  // 因为方括号没有 Unicode 上标形式。视觉上像是坏了。
  //
  // 所以先扫一遍：只要有一个字符没有对应字形，**整串都不替换**，退回「整串缩小
  // 到 0.72 倍」（`.sup-w` 那条 fallback）—— 三个字符一样大，观感一致。
  for (final int cu in text.codeUnits) {
    if (!map.containsKey(cu)) return text;
  }
  final StringBuffer out = StringBuffer();
  for (final int cu in text.codeUnits) {
    out.writeCharCode(map[cu]!);
  }
  return out.toString();
}

double _fitScale(double w, double h, double maxW, double maxH) {
  if (w <= maxW && h <= maxH) return 1.0;
  final sw = maxW / w;
  final sh = maxH / h;
  return sw < sh ? sw : sh;
}

/// 边框 / 圆角长度（`1px` / `0.1em` / `1pt`）换算成点。
///
/// 只在绘制期调用：`em` 基准取这一段的实际字号（作者可能用 `font-size` 改过），
/// 用正文字号会算偏。解析不出来就当 0 —— 宁可不画线，也不画一条宽度错的线。
double _borderLenPt(String? spec, double emSize) {
  final String? s = spec?.trim().toLowerCase();
  if (s == null || s.isEmpty) return 0;
  if (s == 'thin') return 1 * kCssPxToPt;
  if (s == 'medium') return 3 * kCssPxToPt;
  if (s == 'thick') return 5 * kCssPxToPt;
  final RegExpMatch? m = RegExp(r'^([0-9.]+)\s*([a-z%]*)$').firstMatch(s);
  if (m == null) return 0;
  final double? n = double.tryParse(m.group(1)!);
  if (n == null || n <= 0) return 0;
  final String unit = m.group(2) ?? '';
  if (unit == 'em' || unit == 'rem') return n * emSize;
  if (unit == 'px') return n * kCssPxToPt;
  if (unit == 'pt' || unit.isEmpty) return n;
  return 0;
}

/// 一张图片。**实验田改动**：不再持有 ui.Image，只持有「取货单」——
/// 路径 + 文件头自然尺寸。解码推迟到画这一页时（render 前按页预取进池子）。
///
/// 版面只依赖 [naturalWidth]/[naturalHeight]（排版期从 ImageDescriptor 读头
/// 拿到，零像素分配）与 [width]/[height]（排好的 pt 矩形，就是占位框本身）。
/// 画的时候图被 drawImageRect 塞进这个矩形 —— 所以版面与解码器彻底脱钩，
/// 占位是定义上的精确（0 误差），不依赖两条取数路径的一致性。
class ImageItem extends PageItem {
  const ImageItem({
    required super.x,
    required super.y,
    required this.path,
    required this.naturalWidth,
    required this.naturalHeight,
    required this.width,
    required this.height,
    this.boxShadow,
  });

  final String path;
  final double naturalWidth;
  final double naturalHeight;
  final double width;
  final double height;

  /// Canonical outer CSS box-shadow from the image element's own computed box.
  /// Paint-only: never changes layout size, image protection, anchors or selection.
  final String? boxShadow;
}

/// 图片加载失败时的占位块。
///
/// 以前 `imageLoader` 返回 null 就 `continue` —— 那一块从版面上整个消失，读者
/// 只会以为「这本书本来就没有图」。宁可占位，也不静默。
class MissingImageItem extends PageItem {
  MissingImageItem({
    required super.x,
    required super.y,
    required this.width,
    required this.height,
    required this.label,
    required this.color,
    required this.textColor,
    required this.fontSize,
  });

  final double width;
  final double height;
  final String label;
  final ui.Color color;
  final ui.Color textColor;
  final double fontSize;

  /// 占位块的内容不变，但每帧重绘都新建 TextPainter 太浪费，缓一份。
  TextPainter? _cached;

  TextPainter get painter => _cached ??= (TextPainter(
    text: TextSpan(
      text: label,
      style: TextStyle(fontSize: fontSize, color: textColor),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: width - 16));

  /// 占位框的描边与说明文字都是**主题色**（rule + muted）：换色必须重取，

  /// 且新建一份（缓存 painter 里烘着旧字色，不能沿用）。

  MissingImageItem withColors(LayoutColors colors) => MissingImageItem(
    x: x,

    y: y,

    width: width,

    height: height,

    label: label,

    color: colors.rule,

    textColor: colors.muted,

    fontSize: fontSize,
  );
}

/// 一张表在页面上的**占位矩形**（只用于命中和「双击放大」，不参与绘制）。
///
/// 为什么需要它：表格排出来的是一堆 TextItem + RuleItem，没有一个「这是同一张表」
/// 的对象。双击放大必须知道「这一点落在哪张表上、那张表是哪份数据」——
/// 所以排版时把表的 bbox + 原始 TableData 一起记下来（用户 2026-11-08：
/// 「能不能像识别图片一样识别表格，可以双击表格弹出来使得其完全显示出来？」）。
///
/// 跨页的表每页记一条（same [tableId]），弹窗拿到的是同一份 TableData ——
/// 放大看的是**整张表**，不是这一页那一段。
class TableItem extends PageItem {
  const TableItem({
    required super.x,
    required super.y,
    required this.width,
    required this.height,
    required this.table,
    required this.tableId,
    this.blockIndex,
    this.shrink = 1.0,
  });

  final double width;
  final double height;

  /// 原始表格数据；双击入口用它识别表格，放大镜仍绘制当前页上的实际 items。
  final TableData table;

  /// 同一张表在跨页时共用这个 id（取「章内第几张表」的序号）。
  final int tableId;
  final int? blockIndex;

  /// 整表缩小到一页时的缩放比（1.0 = 原尺寸排）。
  ///
  /// 用户 2026-11-08：「我想把这个 epub 表格直接就是缩小化到整个显示」——
  /// 装不下一页的表按这个比例整体缩小（画布变换，不是改字号）。
  final double shrink;
}

/// 一条分隔线，或引用块的左侧竖线。
class RuleItem extends PageItem {
  const RuleItem({
    required super.x,

    required super.y,

    required this.width,

    required this.height,

    required this.color,

    this.tone = RuleTone.rule,
  });

  final double width;

  final double height;

  final ui.Color color;

  /// 这条线的**语义**：正文分隔线取 [LayoutColors.rule]，引用块左竖条取

  /// [LayoutColors.quoteBar]。换色必须按语义重取 —— 沿用旧色会留下一根

  /// 主题反着的线（深色纸上一条 #E4DFD3，浅色纸上一条 #332C25，都刺眼）。

  final RuleTone tone;

  RuleItem withColors(LayoutColors colors) => RuleItem(
    x: x,

    y: y,

    width: width,

    height: height,

    color: tone == RuleTone.quoteBar ? colors.quoteBar : colors.rule,

    tone: tone,
  );
}

/// [RuleItem] 的语义种类：换色时按它重新取色。

enum RuleTone { rule, quoteBar }

/// Author-painted background rectangle for one table cell, including padding
/// and the full row (or rowspan) height. Kept separate from TextItem so empty
/// cells and cells shorter than their row still get the complete fill.
class CellBackgroundItem extends PageItem {
  const CellBackgroundItem({
    required super.x,
    required super.y,
    required this.width,
    required this.height,
    this.argb,
    this.top,
    this.right,
    this.bottom,
    this.left,
    this.backgroundImage,
    this.backgroundRepeat,
    this.backgroundPosition,
    this.backgroundSize,
    this.backgroundGradient,
    this.backgroundLayers,
    this.colorClipLeft = 0,
    this.colorClipRight = 0,
    this.colorClipTop = 0,
    this.colorClipBottom = 0,
    this.backgroundClipLeft = 0,
    this.backgroundClipRight = 0,
    this.backgroundClipTop = 0,
    this.backgroundClipBottom = 0,
    this.backgroundAreaLeft = 0,
    this.backgroundAreaRight = 0,
    this.backgroundAreaTop = 0,
    this.backgroundAreaBottom = 0,
    this.radiusTopLeftX = 0,
    this.radiusTopLeftY = 0,
    this.radiusTopRightX = 0,
    this.radiusTopRightY = 0,
    this.radiusBottomRightX = 0,
    this.radiusBottomRightY = 0,
    this.radiusBottomLeftX = 0,
    this.radiusBottomLeftY = 0,
    this.outline,
    this.outlineOffset = 0,
    this.boxShadow,
    this.opacity = 1.0,
    this.fontSize = 16.0,
    this.remSize = 16.0,
    this.sceneId,
    this.sceneCenterX = 0,
    this.sceneCenterY = 0,
    this.sceneFromDegrees = 0,
    this.sceneToDegrees = 0,
    this.sceneDurationMs = 0,
  });

  /// Non-null when this rounded box is one layer of an animated native scene.
  final int? sceneId;
  final double sceneCenterX, sceneCenterY;
  final double sceneFromDegrees, sceneToDegrees;
  final int sceneDurationMs;
  final double width;
  final double height;
  final double opacity;
  final double fontSize;
  final double remSize;
  final BlockBorderSide? outline;
  final double outlineOffset;
  final String? boxShadow;

  /// Elliptical outer-box corner radii in points (already CSS-normalized).
  final double radiusTopLeftX, radiusTopLeftY;
  final double radiusTopRightX, radiusTopRightY;
  final double radiusBottomRightX, radiusBottomRightY;
  final double radiusBottomLeftX, radiusBottomLeftY;

  /// Insets of the background-color painting area from the outer border box.
  /// Zero = CSS border-box; border widths = padding-box; plus padding = content-box.
  final double colorClipLeft;
  final double colorClipRight;
  final double colorClipTop;
  final double colorClipBottom;

  /// Insets for painting background-image (clip area) and positioning/scaling
  /// it (origin area); independent just like CSS background-clip/origin.
  final double backgroundClipLeft;
  final double backgroundClipRight;
  final double backgroundClipTop;
  final double backgroundClipBottom;
  final double backgroundAreaLeft;
  final double backgroundAreaRight;
  final double backgroundAreaTop;
  final double backgroundAreaBottom;

  /// Authored CSS background pixels for a fixed-size decorative box. The image
  /// is borrowed from the source's image cache; null falls back to solid fill.
  final ui.Image? backgroundImage;
  final String? backgroundRepeat;
  final String? backgroundPosition;
  final String? backgroundSize;
  final String? backgroundGradient;

  /// Authored background-image layers, topmost first (multi-layer boxes).
  final List<BackgroundLayer>? backgroundLayers;

  /// Authored cell fill (`null` for a border-only decoration item).
  final int? argb;

  /// Collapsed CSS cell border edges. Each painted width is inside this item's
  /// rect, which is expanded by half the effective border width at each edge.
  final BlockBorderSide? top;
  final BlockBorderSide? right;
  final BlockBorderSide? bottom;
  final BlockBorderSide? left;

  bool get hasBorder =>
      top != null || right != null || bottom != null || left != null;
}

/// 矢量插图。
///
/// 存的是解析好的 [SvgDoc]（图形已经烘焙好变换），绘制时按 `scale` 放大 ——
/// 和整页的缩放同一套：**缩放只是画布变换，指令每次用同样的用户坐标重放**，
/// 所以放大到 300% 也不会糊。
class VectorArtItem extends PageItem {
  const VectorArtItem({
    required super.x,
    required super.y,
    required this.doc,
    required this.width,
    required this.height,
  });

  final SvgDoc doc;
  final double width;
  final double height;

  /// 用户单位 → point 的倍率。
  double get scale => doc.width <= 0 ? 1 : width / doc.width;
}

/// 排好的一页。
/// One page slice of an author container box spanning multiple text blocks.
/// Stored outside `items` so it paints behind text without shifting hit indices.
class ContainerBackdropItem {
  const ContainerBackdropItem({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.box,
    required this.argb,
    required this.fontSize,
    this.remSize = 16.0,
    required this.startsBox,
    required this.endsBox,
    this.opacity = 1.0,
    this.opacityBlockIndex,
    this.borderImage,
    this.backgroundImage,
    this.backgroundGradient,
    this.backgroundLayers,
    this.backgroundRepeat,
    this.backgroundPosition,
    this.backgroundSize,
    this.backgroundClipLeft = 0,
    this.backgroundClipRight = 0,
    this.backgroundClipTop = 0,
    this.backgroundClipBottom = 0,
    this.backgroundAreaLeft = 0,
    this.backgroundAreaRight = 0,
    this.backgroundAreaTop = 0,
    this.backgroundAreaBottom = 0,
    this.fullBox,
    this.radiusTopLeftX = 0,
    this.radiusTopLeftY = 0,
    this.radiusTopRightX = 0,
    this.radiusTopRightY = 0,
    this.radiusBottomRightX = 0,
    this.radiusBottomRightY = 0,
    this.radiusBottomLeftX = 0,
    this.radiusBottomLeftY = 0,
  });

  /// Complete unfragmented border box mapped to this page's coordinates.
  /// Used to slice full-box backgrounds/shadows at page breaks.
  final ui.Rect? fullBox;
  final double radiusTopLeftX, radiusTopLeftY;
  final double radiusTopRightX, radiusTopRightY;
  final double radiusBottomRightX, radiusBottomRightY;
  final double radiusBottomLeftX, radiusBottomLeftY;
  final double x;
  final double y;
  final double width;
  final double height;
  final CssBox? box;
  final int? argb;
  final double fontSize;
  final double remSize;
  final bool startsBox;
  final bool endsBox;
  final ui.Image? backgroundImage;
  final String? backgroundRepeat;
  final String? backgroundPosition;
  final String? backgroundSize;
  final String? backgroundGradient;

  /// Authored background-image layers, topmost first (multi-layer boxes).
  final List<BackgroundLayer>? backgroundLayers;

  /// Insets from the group border box for background clipping and origin.
  final double backgroundClipLeft;
  final double backgroundClipRight;
  final double backgroundClipTop;
  final double backgroundClipBottom;
  final double backgroundAreaLeft;
  final double backgroundAreaRight;
  final double backgroundAreaTop;
  final double backgroundAreaBottom;

  /// Group alpha (<1) for the bounded single-text-item opacity slice; 1.0 legacy opaque.
  final double opacity;

  /// Owning visible text block (opacity groups only). Used at paint time to composite the
  /// backdrop and that block's one TextItem together in a saveLayer; never changes geometry.
  final int? opacityBlockIndex;

  /// Decoded package-local border-image for this complete group box (authored stretch slice).
  /// Borrowed from the source decoration cache; null = legacy CSS border path.
  final ui.Image? borderImage;
}

/// Decoded package-local decorative page background, painted by [paintLaidOutPage] behind
/// the entire page content. Owned by the source's bounded decoration cache; pages only borrow.
class DecorativePageBackground {
  const DecorativePageBackground({required this.path, required this.image});
  final String path;
  final ui.Image image;
}

class LaidOutPage {
  LaidOutPage({
    required this.size,
    required this.items,
    this.contentOrigin = ui.Offset.zero,
    this.links = const <PageLinkRect>[],
    this.backdrops = const <ContainerBackdropItem>[],
    this.pageBackground,
  });

  /// Optional authored page-canvas decoration (supported root no-repeat/100% auto/bottom center).
  final DecorativePageBackground? pageBackground;

  final PageSize size;
  final List<PageItem> items;

  /// Author container decorations painted behind [items] in list order.
  final List<ContainerBackdropItem> backdrops;

  /// 这一页上所有链接的可点矩形（文案与坐标口径同 [items]：相对正文区）。
  ///
  /// 为什么排版时就算好并存下来：点击那一刻只有「纸面一点」，要回答
  /// 「点中了哪条链接」就得知道每条链接落在哪；而段落本体是按需从 LRU 池
  /// 重建的，到那时再算等于把整段重排一遍。
  final List<PageLinkRect> links;

  /// 正文区左上角在纸张里的位置 = `(typo.marginLeft, typo.marginTop)`。
  ///
  /// **所有 [PageItem] 的坐标都是相对正文区、不是相对纸张的** —— 排版的宽度算的是
  /// `paper.width - marginLeft - marginRight`，所以 x 从 0 到 contentW 就是正文区内部。
  /// 纸张靠 `paintLaidOutPage` 开头的 translate 把它挪到正确位置。
  ///
  /// 为什么把偏移放在这一层而不是布局时加到每个 item 上：加一次就行、只有一处会错，
  /// 而且正文区一旦要跟着「边注带」变宽变窄（见设计文档 §F5），只需要改这一个数。
  final ui.Offset contentOrigin;

  /// 缓存。页面一旦排完就不会再变（换字号是重排 → 新的 LaidOutPage），
  /// 所以这里存一次是安全的。
  ///
  /// 为什么要缓存：`textAt(page)` 是按页取的，而翻页、检索、目录预览会
  /// 反复问同一页。以前每次都在拼 StringBuffer + 逐 item 取 TextPainter
  /// 的 plainText（那本身又是遍历 TextSpan 树），一本 300 页的书翻一遍就是
  /// 几万次字符串拼接。
  String? _plainText;

  /// 这一页的纯文本。检索、摘录、以及「复制本页」都要用它。
  ///
  /// 直接从 TextPainter 上取而不是另存一份字符串：另存一份就多一处
  /// 需要跟排版结果同步的状态，迟早会不一致。但「不另存」不等于「每次重算」
  /// —— 结果缓存在这里，来源依旧是 TextPainter。
  String get plainText => _plainText ??= _composeText();

  String _composeText() {
    final buf = StringBuffer();
    for (final it in items) {
      if (it is TextItem) {
        // 用存下的 text，不走池化 getter —— 合成整页纯文本绝不该触发
        // 几十个段落的 native 重建（那正是这次要省的东西）。
        if (buf.isNotEmpty) buf.write('\n');
        buf.write(it.text);
      }
    }
    return buf.toString();
  }
}

/// 把一页的文字颜色**原地换掉**，不重新排版。
///
/// 为什么需要：换主题只改颜色，字号/行高/断行全都不变 —— 页切分结果与排版前
/// 完全一致。整本重排（`layoutAll`）会把每一章的每一段重新测量断行，786 页的
/// 书要一秒左右，用户能直接感到卡。
///
/// 这里只重建 [TextPainter] 并复用**原来的断行结果**（[TextPainter] 的 layout
/// 仍然要跑一次，但 span 树是现成的、字数一样，比从 Block 重新测量快得多）。
///
/// 返回新的一页（原页不动 —— 屏幕上可能还在画它）。
// （_recolorSpan 已删除：让子 span 继承根色之后，换色只需改根一处。）
LaidOutPage recolorLaidOutPage(LaidOutPage page, LayoutColors colors) {
  final List<PageItem> items = <PageItem>[];
  for (final PageItem item in page.items) {
    switch (item) {
      case TextItem():
        // 实验田：规格化之后换色不需要重建段落 —— 换掉 item 的 colors 规格即可，
        // 下一次 painterFor 未命中池子时自然按新色重建。旧 item 连同它的池内
        // 段落失去引用，由 LRU 上限兜底回收（淘汰只丢引用，见 TextItem 注释）。
        items.add(item.withColors(colors));
        continue;

      case RuleItem():

        // 分隔线/引用条：色烘在字段里，按语义重取（[RuleTone]）。

        items.add(item.withColors(colors));

        continue;

      case MissingImageItem():

        // 缺图占位框：描边与说明文字同样是主题色。

        items.add(item.withColors(colors));

        continue;

      default:

        // 位图 / 矢量插图：沿用原对象不会错 —— 位图按 colors.onDarkPaper

        // 现场套压暗滤镜，矢量的墨色/纸色每次由 paintLaidOutPage 传进 doc.paint。

        items.add(item);

        break;
    }
  }
  return LaidOutPage(
    size: page.size,
    items: items,
    contentOrigin: page.contentOrigin,
    // 矩形只跟字的位置有关，换色不动排版 —— 原样带过去，省一次重算。
    links: page.links,
    backdrops: page.backdrops,
    pageBackground: page.pageBackground,
  );
}

/// Animation metadata for a native geometric scene on one laid-out page.
class NativeSceneMotion {
  const NativeSceneMotion({
    required this.sceneId,
    required this.centerX,
    required this.centerY,
    required this.fromDegrees,
    required this.toDegrees,
    required this.durationMs,
    required this.layers,
  });
  final int sceneId;
  final double centerX, centerY, fromDegrees, toDegrees;
  final int durationMs;
  final List<CellBackgroundItem> layers;
}

/// Motions for all animated native geometry scenes on [page], in paint order.
/// Shared by both the default vector path and the optional managed renderer.
List<NativeSceneMotion> nativeSceneMotionsFor(LaidOutPage page) {
  final Map<int, List<CellBackgroundItem>> groups =
      <int, List<CellBackgroundItem>>{};
  for (final CellBackgroundItem c
      in page.items.whereType<CellBackgroundItem>()) {
    if (c.sceneId != null && c.sceneDurationMs > 0) {
      groups.putIfAbsent(c.sceneId!, () => <CellBackgroundItem>[]).add(c);
    }
  }
  return <NativeSceneMotion>[
    for (final MapEntry<int, List<CellBackgroundItem>> e in groups.entries)
      NativeSceneMotion(
        sceneId: e.key,
        centerX: e.value.first.sceneCenterX,
        centerY: e.value.first.sceneCenterY,
        fromDegrees: e.value.first.sceneFromDegrees,
        toDegrees: e.value.first.sceneToDegrees,
        durationMs: e.value.first.sceneDurationMs,
        layers: List<CellBackgroundItem>.unmodifiable(e.value),
      ),
  ];
}

/// One animated GIF image placed on a laid-out page. The frames are shared by
/// the borrowed page vectors and owned (disposed) by EpubBookSource.
class GifPageOverlay {
  const GifPageOverlay({
    required this.path,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.animation,
  });
  final String path;
  final double x, y, width, height;
  final GifAnimation animation;
}

/// Draw the current frame of each GIF overlay. Called only on visible animated
/// pages; static cached pages already painted the paper/text/other images.
void paintGifOverlays(
  ui.Canvas canvas,
  Iterable<GifPageOverlay> overlays,
  ui.Offset origin,
  LayoutColors? colors,
  int elapsedMs,
) {
  if (overlays.isEmpty) return;
  final imageFilter =
      (colors != null && colors.onDarkPaper && colors.imageDim > 0)
      ? ui.ColorFilter.matrix(
          darkImageMatrix(paper: colors.paper, strength: colors.imageDim),
        )
      : null;
  final ui.Paint paint = ui.Paint()
    ..filterQuality = ui.FilterQuality.medium
    ..colorFilter = imageFilter;
  canvas.save();
  canvas.translate(origin.dx, origin.dy);
  for (final GifPageOverlay g in overlays) {
    final GifAnimation a = g.animation;
    if (!a.isAnimated) continue;
    final ui.Image frame = a.frames[gifFrameIndexAt(a, elapsedMs)];
    canvas.drawImageRect(
      frame,
      ui.Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
      ui.Rect.fromLTWH(g.x, g.y, g.width, g.height),
      paint,
    );
  }
  canvas.restore();
}

/// Linear rotation phase, looping over the authored duration. Deterministic and
/// independent of wall clock; the visible-page ticker supplies elapsed ms.
double nativeSceneAngleDegrees(NativeSceneMotion m, int elapsedMs) {
  if (m.durationMs <= 0 || elapsedMs <= 0) return m.fromDegrees;
  final double t = (elapsedMs % m.durationMs) / m.durationMs;
  return m.fromDegrees + (m.toDegrees - m.fromDegrees) * t;
}

/// 把排好的一页画到画布上。
///
/// 坐标系：原点在页面左上角，单位 point。调用方负责把画布缩放成当前 zoom，
/// 这里只管按 point 坐标画 —— 缩放与排版彻底解耦，是 EPUB 放大后依旧清晰的
/// 前提：缩放只是画布变换，绘制指令每次都用同样的 point 坐标重放。
///
/// [colors] 有两种用处。矢量插图要拿主题的墨色/纸色把「近黑 / 近白」换掉
/// （书里画成纯黑的线稿在深色纸上会整个看不见；彩色保留 —— 那是内容）。另外，
/// 深色纸上的**位图**（插图、行内图片字）要压暗一层 —— 见下面的 imageFilter。
void paintLaidOutPage(
  ui.Canvas canvas,
  LaidOutPage page, {
  LayoutColors? colors,
  ImageResolver? resolveImage,
  Map<int, double>? sceneAngles,
  bool skipAnimatedScenes = false,
  Set<String>? skipImagePaths,
}) {
  // 深色主题下图片的处理：**压暗，不反相**。照片反相就成了底片；深色主题要的是
  // 「图印在深色纸上」，不是「一块发光的屏幕」。矢量图不套这一层 —— 它的墨色
  // 已经在上面的 _remap 里换过了，再压一次反而把线稿压糊。
  // 强度由 colors.imageDim 给（0 = 不压）；浅色纸不压 —— 朝纸色压只会把图洗白。
  final imageFilter =
      (colors != null && colors.onDarkPaper && colors.imageDim > 0)
      ? ui.ColorFilter.matrix(
          darkImageMatrix(paper: colors.paper, strength: colors.imageDim),
        )
      : null;

  // 正文区整体挪进纸张。没有这一步，正文会贴在纸张左上角 —— 右边和下面各空出
  // 一条固定的白边，看起来像「正文没有居中」，其实是左边距和上边距从来没加上去。
  final origin = page.contentOrigin;

  // Authored page-canvas decoration (bounded root body slice): behind EVERYTHING, in paper
  // coordinates before contentOrigin translation. Only no-repeat + bottom center + 100% auto
  // reaches here. Fill width, preserve aspect height, anchor bottom center; authored colors are
  // not theme-inverted and no layout/hit/selection geometry changes. Missing decode => null.
  final DecorativePageBackground? pageBg = page.pageBackground;
  if (pageBg != null) {
    final ui.Image im = pageBg.image;
    if (im.width > 0 &&
        im.height > 0 &&
        page.size.width > 0 &&
        page.size.height > 0) {
      final double tw = page.size.width;
      final double th = tw * im.height / im.width;
      final ui.Rect dst = ui.Rect.fromLTWH(0, page.size.height - th, tw, th);
      canvas.drawImageRect(
        im,
        ui.Rect.fromLTWH(0, 0, im.width.toDouble(), im.height.toDouble()),
        dst,
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
    }
  }

  canvas.save();
  canvas.translate(origin.dx, origin.dy);
  // Bounded group opacity: only a whole single-page, single-TextItem group is composited.
  // The backdrop + its text item are painted together into a transparent layer and then
  // blended once with alpha (background, glyphs, inline images, marker all multiply together).
  // Anything split across pages/items, nested, or otherwise not this exact shape stays legacy
  // opaque rather than faking per-child alpha. Geometry/text/hit targets are never touched.
  final Map<TextItem, ContainerBackdropItem> opacityGroups =
      <TextItem, ContainerBackdropItem>{};
  final Map<int, int> opacityTargetCount = <int, int>{};
  for (final ContainerBackdropItem bd in page.backdrops) {
    final int? bi = bd.opacityBlockIndex;
    if (bd.opacity < 1.0 && bi != null)
      opacityTargetCount[bi] = (opacityTargetCount[bi] ?? 0) + 1;
  }
  for (final ContainerBackdropItem bd in page.backdrops) {
    final int? bi = bd.opacityBlockIndex;
    if (bd.opacity >= 1.0 ||
        bi == null ||
        opacityTargetCount[bi] != 1 ||
        !bd.startsBox ||
        !bd.endsBox)
      continue;
    final List<TextItem> own = page.items
        .whereType<TextItem>()
        .where((TextItem t) => t.blockIndex == bi)
        .toList();
    if (own.length == 1 && !opacityGroups.containsKey(own.single))
      opacityGroups[own.single] = bd;
  }
  for (final ContainerBackdropItem bd in page.backdrops) {
    if (opacityGroups.containsValue(bd)) continue;
    _paintContainerBackdrop(canvas, bd, colors);
  }
  // Outer image box-shadows are painted in a separate pass before ANY text/image item, so a
  // blurred/offset shadow can never tint or obscure glyph pixels or captions; it also keeps
  // the paint-only property (no PageItem geometry changes). Undeclared/none does zero drawing.
  for (final item in page.items) {
    if (item is ImageItem && item.boxShadow != null) {
      _paintImageBoxShadow(canvas, item, colors);
    }
  }
  for (final item in page.items) {
    switch (item) {
      // 实验田：painter 现在是池化 getter —— 对象模式按 getter 匹配，画哪页
      // 才重建哪页的段落；一次 painter 取值贯穿本行（不再重复触发池）。
      case TextItem(:final x, :final y, :final imageSlots, :final marker):
        {
          final ContainerBackdropItem? opacityGroup = opacityGroups[item];
          if (opacityGroup != null) {
            canvas.saveLayer(
              null,
              ui.Paint()
                ..color = ui.Color.fromARGB(
                  (opacityGroup.opacity.clamp(0.0, 1.0) * 255).round(),
                  0xFF,
                  0xFF,
                  0xFF,
                ),
            );
            _paintContainerBackdrop(canvas, opacityGroup, colors);
          }
          // **块底色先画**（用户 2026-11-27：「代码块做成默认的那种样子」）。
          //
          // 画在文字**下面**：文字本体、行内图片、列表符号都在它之后画，所以
          // 底色不会盖住任何东西。矩形宽度用整块可用宽（`availW`）而不是
          // `painter.width` —— 后者是「最宽那一行」的宽，遇到短的末行会让底色
          // 右边参差不齐；块背景本来就该铺满整块。
          // **块底色统一在这里决定**（书里写了用书的；代码块没写就按纸色派生）。
          //
          // 判据两条（用户 2026-11-27：「代码块切换黑暗主题也不反色」）：
          //   ① 书里写的浅底在**深色纸**上不可用（浅底 + 浅字看不见）⟹ 弃用它，
          //      改用派生的深底；
          //   ② 代码块没写底色 ⟹ 从纸色派生（浅纸稍暗、深纸稍亮）。
          // 派生而不是写死，是为了让底色的**冷暖跟着纸走**：米黄纸上不会出现
          // 一块发蓝的冷灰（写死 #F6F8FA 就会那样）。
          final ui.Color paperColor =
              colors?.paper ?? const ui.Color(0xFFFFFFFF);
          final bool paperDark = paperColor.computeLuminance() < 0.4;
          // Authored table-cell fills are painted by a CellBackgroundItem that
          // covers the full cell box, including empty cells and padding.
          final bool backgroundPaintedByCell =
              item.isTableCell && item.bgArgb != null;
          ui.Color? blockBg;
          if (!backgroundPaintedByCell) {
            if (item.bgArgb != null) {
              final ui.Color bookBg = ui.Color(item.bgArgb!);
              if (paperDark && bookBg.computeLuminance() > 0.6) {
                // **深色纸：书的浅底要压暗，不能丢**（用户 2026-11-27：
                // 「带背景色的代码块黑暗主题下丢背景色了」）。
                //
                // 早先这里直接弃用 ⟹ 深色主题下所有书写的底色都消失，读者就
                // 分不出「这是提示框 / 这是代码块」。现在保色相、压亮度：
                // 米黄 `#f0e6d2` → 暗米褐，与中性深灰的代码块仍有区别。
                final HSLColor hsl = HSLColor.fromColor(bookBg);
                blockBg = hsl
                    .withLightness(0.16)
                    .withSaturation((hsl.saturation * 0.6).clamp(0.0, 0.5))
                    .toColor();
              } else {
                blockBg = bookBg;
              }
            }
            if (blockBg == null && item.isCodeBlock) {
              blockBg = _derivedBlockBg(paperColor);
            }
            // 表头格：同样在绘制期派生（比代码块稍强一档，让表头看得出来）。
            if (blockBg == null && item.isTableHeader) {
              blockBg = _derivedBlockBg(paperColor, stronger: true);
            }
          }
          if (blockBg != null) {
            final ui.Paint bg = ui.Paint()
              ..color = blockBg
              ..style = ui.PaintingStyle.fill;
            final ui.Rect box = ui.Rect.fromLTWH(
              x - item.boxInsetLeft,
              y - item.boxInsetTop,
              item.boxWidth ?? item.availW,
              item.height + item.boxInsetTop + item.boxInsetBottom,
            );
            if (item.isCodeBlock) {
              // **代码块：外扩内边距 + 圆角 + 左侧强调竖条**（用户 2026-11-27：
              // 「你先把代码块那个经典的 block 块画上去」）。
              //
              // 外扩 8pt 是因为 `<pre>` 的文本行起点贴着内容区左沿；不外扩的话
              // 底色会紧贴字形，看起来像「给每段文字刷了一层漆」而不是一个块。
              final ui.RRect rr = ui.RRect.fromRectAndRadius(
                box.inflate(10),
                const ui.Radius.circular(8),
              );
              canvas.drawRRect(rr, bg);
              // **1px 描边**（用户 2026-11-27：「没有边框只有底色」）。
              //
              // 边色也从**底色**派生（而不是写死两个灰）⟹ 换主题、换纸色都协调：
              // 深底往白偏一点、浅底往黑偏一点。
              final bool bgDark = blockBg.computeLuminance() < 0.4;
              canvas.drawRRect(
                rr.deflate(0.5),
                ui.Paint()
                  ..color = bgDark
                      ? ui.Color.lerp(
                          blockBg,
                          const ui.Color(0xFFFFFFFF),
                          0.18,
                        )!
                      : ui.Color.lerp(
                          blockBg,
                          const ui.Color(0xFF000000),
                          0.14,
                        )!
                  ..style = ui.PaintingStyle.stroke
                  ..strokeWidth = 1.0,
              );
              // **右上角复制按钮**（用户 2026-11-27：「我不是想要竖条的」）。
              //
              // 只画图形、不改排版：按钮叠在背景右上角内侧。命中判定在
              // `CaptureActions.codeCopyAt` 里用**同一套几何**复算（宿主按 TextItem
              // 的 x/y/availW/height 算，见 hybrid_main）。
              //
              // 太窄的代码块（< 80pt）不画：按钮会压到代码上。
              if (rr.outerRect.width >= 80) {
                final ui.Rect btn = ui.Rect.fromLTWH(
                  rr.outerRect.right - 28,
                  rr.outerRect.top + 6,
                  22,
                  22,
                );
                // 按钮也跟着深浅走：深底用浅色按钮，浅底用深色按钮。
                canvas.drawRRect(
                  ui.RRect.fromRectAndRadius(btn, const ui.Radius.circular(4)),
                  ui.Paint()
                    ..color = bgDark
                        ? const ui.Color(0x22FFFFFF)
                        : const ui.Color(0x14000000),
                );
                final ui.Paint icon = ui.Paint()
                  ..color = bgDark
                      ? const ui.Color(0xFFC8C8C8)
                      : const ui.Color(0xFF6A6A6A)
                  ..style = ui.PaintingStyle.stroke
                  ..strokeWidth = 1.3;
                // 复制图标 = 两个错位的小方框。
                canvas.drawRect(
                  ui.Rect.fromLTWH(btn.left + 6, btn.top + 7, 7, 8),
                  icon,
                );
                canvas.drawRect(
                  ui.Rect.fromLTWH(btn.left + 9, btn.top + 4, 7, 8),
                  icon,
                );
              }
            } else {
              canvas.drawRect(box, bg);
            }
          }
          // **作者写的块边框**（`border` / `border-radius`）。
          //
          // 位置与底色同源：都铺「整块」，不是「最宽那一行」—— 否则短末行会让
          // 边框右边参差不齐。左侧要减掉首行缩进：`x` 里含 `lineIndent`，
          // 而块盒子从缩进之前开始。
          final CssBox? cb = item.cssBox;
          if (cb != null && cb.hasBorder) {
            final ui.Rect borderBox = ui.Rect.fromLTWH(
              x - item.boxInsetLeft,
              y - item.boxInsetTop,
              item.boxWidth ?? item.availW,
              item.height + item.boxInsetTop + item.boxInsetBottom,
            );
            BlockBorderSide? resolveSide(CssBorderSide? side, double width) {
              if (width <= 0) return null;
              final ui.Color bookBorder = side?.colorArgb != null
                  ? ui.Color(side!.colorArgb!)
                  : (colors?.rule ?? const ui.Color(0xFF999999));
              final ui.Color color = paperDark
                  ? invertBlackWhiteColor(bookBorder)
                  : bookBorder;
              return BlockBorderSide(
                width: width,
                style: (side?.style ?? 'solid').toLowerCase(),
                color: color,
              );
            }

            // Default box-decoration-break is slice: a continued paragraph keeps
            // its side borders but does not grow a fresh top/bottom border on
            // every page. Only the actual first/last fragments own those edges.
            final BlockBorderSide? btRaw = resolveSide(
              cb.borderTop,
              _visibleBorderWidth(cb.borderTop, item.specSize),
            );
            final BlockBorderSide? brRaw = resolveSide(
              cb.borderRight,
              _visibleBorderWidth(cb.borderRight, item.specSize),
            );
            final BlockBorderSide? bbRaw = resolveSide(
              cb.borderBottom,
              _visibleBorderWidth(cb.borderBottom, item.specSize),
            );
            final BlockBorderSide? blRaw = resolveSide(
              cb.borderLeft,
              _visibleBorderWidth(cb.borderLeft, item.specSize),
            );
            final BlockBorderSide? bt = item.boxFirstFragment ? btRaw : null;
            final BlockBorderSide? br = brRaw;
            final BlockBorderSide? bb = item.boxLastFragment ? bbRaw : null;
            final BlockBorderSide? bl = blRaw;
            final bool uniformRing =
                bt != null &&
                br != null &&
                bb != null &&
                bl != null &&
                bt.width == br.width &&
                bt.width == bb.width &&
                bt.width == bl.width &&
                bt.style == br.style &&
                bt.style == bb.style &&
                bt.style == bl.style &&
                bt.color == br.color &&
                bt.color == bb.color &&
                bt.color == bl.color;
            if (uniformRing) {
              if (bt.style != 'none' && bt.style != 'hidden') {
                paintBlockBorder(
                  canvas: canvas,
                  rect: borderBox,
                  style: bt.style,
                  width: bt.width,
                  color: bt.color,
                  radius: _borderLenPt(cb.borderRadius, item.specSize),
                );
              }
            } else {
              paintBlockBorderSides(
                canvas: canvas,
                rect: borderBox,
                top: bt,
                right: br,
                bottom: bb,
                left: bl,
              );
            }
          }
          for (final TextPaintFragment piece in item.paintFragments) {
            final ui.Offset at = ui.Offset(x + piece.dx, y + piece.dy);
            piece.painter.paint(canvas, at);
            _paintVectorBoxDrawing(
              canvas,
              piece.painter,
              at.dx,
              at.dy,
              item._spec.size,
              item.height,
            );
            if (imageSlots.isNotEmpty) {
              final List<(int, ui.Image?)> localSlots = <(int, ui.Image?)>[
                for (final (int atLogical, ui.Image? img) in imageSlots)
                  if (atLogical >= piece.start && atLogical < piece.end)
                    (atLogical - piece.start, img),
              ];
              _paintInlineImages(
                canvas,
                piece.painter,
                at.dx,
                at.dy,
                localSlots,
                filter: imageFilter,
              );
            }
          }
          // 列表符号：画在正文**左侧那一列**里，右对齐贴着正文左沿（用户裁定
          // 2026-11-07「列表限制要靠列」）。它不进 runs ⟹ 不参与断行、选区、
          // 「复制本页」的纯文本。
          if (marker != null && marker.isNotEmpty) {
            _paintListMarker(canvas, item, marker, colors);
          }
          _paintTextEmphasis(canvas, item, colors);
          if (opacityGroup != null) canvas.restore();
        }
      case VectorArtItem(:final x, :final y, :final doc, :final scale):
        canvas.save();
        canvas.translate(x, y);
        doc.paint(canvas, scale, ink: colors?.text, paper: colors?.paper);
        canvas.restore();
      case ImageItem(
        :final x,
        :final y,
        :final path,
        :final naturalWidth,
        :final naturalHeight,
        :final width,
        :final height,
      ):
        {
          if (skipImagePaths != null && skipImagePaths.contains(path)) {
            break;
          }
          final ui.Image? img = resolveImage?.call(path);
          // 池子里没有就跳过：版面（占位框）不依赖图在场，文字照常排。
          if (img == null) break;
          canvas.drawImageRect(
            img,
            ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            ui.Rect.fromLTWH(x, y, width, height),
            ui.Paint()
              ..filterQuality = ui.FilterQuality.medium
              ..colorFilter = imageFilter,
          );
          // 注：naturalWidth/naturalHeight 不参与绘制 —— 源矩形用 img 真实
          // 帧尺寸（可能是降采样后的），dst 是排版占位框。图塞进框，比例
          // 天然一致（帧与框都源自同一自然宽高）。
          assert(naturalWidth > 0 && naturalHeight > 0);
        }
      case MissingImageItem(
        :final x,
        :final y,
        :final width,
        :final height,
        :final painter,
        :final color,
      ):
        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(x, y, width, height),
            const ui.Radius.circular(6),
          ),
          ui.Paint()
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = color,
        );
        painter.paint(
          canvas,
          ui.Offset(
            x + (width - painter.width) / 2,
            y + (height - painter.height) / 2,
          ),
        );
      case CellBackgroundItem(
        :final x,
        :final y,
        :final width,
        :final height,
        :final argb,
        :final top,
        :final right,
        :final bottom,
        :final left,
        :final backgroundImage,
        :final backgroundRepeat,
        :final backgroundPosition,
        :final backgroundSize,
        :final backgroundGradient,
        :final backgroundLayers,
        :final colorClipLeft,
        :final colorClipRight,
        :final colorClipTop,
        :final colorClipBottom,
        :final backgroundClipLeft,
        :final backgroundClipRight,
        :final backgroundClipTop,
        :final backgroundClipBottom,
        :final backgroundAreaLeft,
        :final backgroundAreaRight,
        :final backgroundAreaTop,
        :final backgroundAreaBottom,
        :final radiusTopLeftX,
        :final radiusTopLeftY,
        :final radiusTopRightX,
        :final radiusTopRightY,
        :final radiusBottomRightX,
        :final radiusBottomRightY,
        :final radiusBottomLeftX,
        :final radiusBottomLeftY,
        :final outline,
        :final outlineOffset,
        :final boxShadow,
        :final opacity,
        :final fontSize,
        :final remSize,
        :final sceneId,
        :final sceneCenterX,
        :final sceneCenterY,
      ):
        final double sceneRadians = sceneId == null
            ? 0
            : (sceneAngles?[sceneId] ?? 0);
        if (!(skipAnimatedScenes && sceneId != null)) {
          final ui.Rect box = ui.Rect.fromLTWH(x, y, width, height);
          if (sceneRadians != 0) {
            canvas.save();
            canvas.translate(sceneCenterX, sceneCenterY);
            canvas.rotate(sceneRadians);
            canvas.translate(-sceneCenterX, -sceneCenterY);
          }
          final double alpha = opacity.clamp(0.0, 1.0).toDouble();
          final bool translucent = alpha < 0.999;
          if (translucent) {
            canvas.saveLayer(
              canvas.getLocalClipBounds(),
              ui.Paint()
                ..color = ui.Color.fromARGB(
                  (alpha * 255).round(),
                  0xFF,
                  0xFF,
                  0xFF,
                ),
            );
          }
          if (boxShadow != null && boxShadow != 'none') {
            _paintCellBoxShadow(
              canvas,
              box,
              radiusTopLeftX,
              radiusTopLeftY,
              radiusTopRightX,
              radiusTopRightY,
              radiusBottomRightX,
              radiusBottomRightY,
              radiusBottomLeftX,
              radiusBottomLeftY,
              boxShadow,
              colors,
            );
          }
          final bool rounded =
              radiusTopLeftX +
                  radiusTopLeftY +
                  radiusTopRightX +
                  radiusTopRightY +
                  radiusBottomRightX +
                  radiusBottomRightY +
                  radiusBottomLeftX +
                  radiusBottomLeftY >
              0.001;
          if (rounded) {
            canvas.save();
            canvas.clipPath(
              _roundedBoxPath(
                box,
                tlX: radiusTopLeftX,
                tlY: radiusTopLeftY,
                trX: radiusTopRightX,
                trY: radiusTopRightY,
                brX: radiusBottomRightX,
                brY: radiusBottomRightY,
                blX: radiusBottomLeftX,
                blY: radiusBottomLeftY,
              ),
            );
          }
          if (argb != null) {
            final ui.Color paper = colors?.paper ?? const ui.Color(0xFFFFFFFF);
            final ui.Rect fillBox = ui.Rect.fromLTRB(
              box.left + colorClipLeft,
              box.top + colorClipTop,
              box.right - colorClipRight,
              box.bottom - colorClipBottom,
            );
            if (fillBox.width > 0 && fillBox.height > 0) {
              canvas.drawRect(
                fillBox,
                ui.Paint()..color = _inlineBackgroundColor(argb, paper),
              );
            }
          }
          final List<BackgroundLayer> paintLayers =
              backgroundLayers ??
              ((backgroundImage != null || backgroundGradient != null)
                  ? <BackgroundLayer>[
                      BackgroundLayer(
                        image: backgroundImage,
                        gradient: backgroundGradient,
                        repeat: backgroundRepeat ?? 'repeat',
                        position: backgroundPosition ?? 'left top',
                        size: backgroundSize ?? 'auto auto',
                        areaLeft: backgroundAreaLeft,
                        areaRight: backgroundAreaRight,
                        areaTop: backgroundAreaTop,
                        areaBottom: backgroundAreaBottom,
                        clipLeft: backgroundClipLeft,
                        clipRight: backgroundClipRight,
                        clipTop: backgroundClipTop,
                        clipBottom: backgroundClipBottom,
                      ),
                    ]
                  : const <BackgroundLayer>[]);
          // CSS lists paint back-to-front: the first authored layer is on top.
          for (final BackgroundLayer layer in paintLayers.reversed) {
            final ui.Rect origin = ui.Rect.fromLTRB(
              box.left + layer.areaLeft,
              box.top + layer.areaTop,
              box.right - layer.areaRight,
              box.bottom - layer.areaBottom,
            );
            final ui.Rect clip = ui.Rect.fromLTRB(
              box.left + layer.clipLeft,
              box.top + layer.clipTop,
              box.right - layer.clipRight,
              box.bottom - layer.clipBottom,
            );
            _paintAuthorBackground(
              canvas,
              origin,
              layer.image,
              gradientSpec: layer.gradient,
              repeat: layer.repeat,
              position: layer.position,
              size: layer.size,
              fontSize: fontSize,
              remSize: remSize,
              clipRect: clip,
            );
          }
          if (top != null || right != null || bottom != null || left != null) {
            paintBlockBorderSides(
              canvas: canvas,
              rect: box,
              top: top,
              right: right,
              bottom: bottom,
              left: left,
            );
          }
          if (rounded) canvas.restore();
          if (outline != null) {
            if (rounded) {
              _paintRoundedOutline(
                canvas,
                box,
                tlX: radiusTopLeftX,
                tlY: radiusTopLeftY,
                trX: radiusTopRightX,
                trY: radiusTopRightY,
                brX: radiusBottomRightX,
                brY: radiusBottomRightY,
                blX: radiusBottomLeftX,
                blY: radiusBottomLeftY,
                offset: outlineOffset,
                width: outline.width,
                style: outline.style,
                color: outline.color,
              );
            } else {
              paintBlockBorder(
                canvas: canvas,
                rect: box.inflate(outlineOffset + outline.width),
                style: outline.style,
                width: outline.width,
                color: outline.color,
                radius: 0,
              );
            }
          }
          if (translucent) canvas.restore();
          if (sceneRadians != 0) canvas.restore();
        }
      case RuleItem(
        :final x,
        :final y,
        :final width,
        :final height,
        :final color,
      ):
        canvas.drawRect(
          ui.Rect.fromLTWH(x, y, width, height),
          ui.Paint()..color = color,
        );
      // 表格占位只用于命中与双击放大，**不画任何东西**（表的内容由它那些
      // TextItem / RuleItem 画）。
      case TableItem():
        break;
    }
  }
  canvas.restore();
}

/// 画列表项的项目符号 / 编号。
///
/// 位置：正文左沿（`item.x`）往左让出 `spec.markerColumnW` 那一列，**右对齐**
/// 贴着正文 —— 这样 `•` 与 `12.` 的右边缘都在同一条竖线上，正文起点不动。
/// 列宽只是正文让出的标称空位，不是编号的裁剪宽度：编号必须单行绘制，两位以上
/// 编号可向左伸入页边距。限制 maxWidth=列宽会把 `1.` 折成 `1` 和 `.` 两行，
/// KaiTi/Arial 等真实阅读字体下编号就会飘到正文上方、句点掉到下一行。
///
/// 为什么单独画而不是塞进 runs：塞进去会参与断行（长编号把正文挤下去）、
/// 参与选区（选中一段列表会带上符号）、参与「复制本页」的纯文本。它是版面
/// 装饰，与正文分属两列。
///
/// 字号取正文的 0.92：符号比正文略小一点才不抢视线（与图注同一档）。
/// 字色/字族跟正文首行实际使用的样式（如深色代码框的浅色字、作者嵌入等宽体），
/// 不再固定用主题正文墨色——否则代码行号会在深底上变成几乎看不见的黑字。
void _paintListMarker(
  ui.Canvas canvas,
  TextItem item,
  String marker,
  LayoutColors? colors,
) {
  final double colW = item._spec.markerColumnW;
  if (colW <= 0) return;
  TextStyle style = TextStyle(
    fontSize: item._spec.size * 0.92,
    height: item._spec.heightRatio,
    color: colors?.text,
    fontFamily: item.fontFamily,
    fontFamilyFallback: item.fontFamilyFallback,
  );
  final InlineSpan? root = item.painter.text;
  if (root is TextSpan) {
    for (final InlineSpan child in root.children ?? const <InlineSpan>[]) {
      if (child is! TextSpan) continue;
      final String t = child.text ?? '';
      if (t.trim().isEmpty) continue;
      final TextStyle? s = child.style;
      if (s != null && s.color != null && s.color!.a > 0) {
        style = style.copyWith(
          color: s.color,
          fontFamily: s.fontFamily ?? style.fontFamily,
          fontFamilyFallback: s.fontFamilyFallback ?? style.fontFamilyFallback,
          fontWeight: s.fontWeight ?? style.fontWeight,
          fontStyle: s.fontStyle ?? style.fontStyle,
        );
      }
      break;
    }
  }
  final TextPainter tp = TextPainter(
    text: TextSpan(text: marker, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  // Align the marker's real first-line baseline to the body's first baseline.
  // No finite maxWidth: list labels are one line even when wider than colW.
  double top =
      item.y + (item._spec.size * item._spec.heightRatio - tp.height) / 2;
  final List<ui.LineMetrics> bodyLines = item.painter.computeLineMetrics();
  final List<ui.LineMetrics> markerLines = tp.computeLineMetrics();
  if (bodyLines.isNotEmpty && markerLines.isNotEmpty) {
    top = item.y + bodyLines.first.baseline - markerLines.first.baseline;
  }
  // Keep a small optical gap to the body. `item.x` is the body's left edge;
  // anchoring right on it makes wide code faces visually touch the code.
  final double gap = item._spec.size * 0.4;
  tp.paint(canvas, ui.Offset(item.x - gap - tp.width, top));
  tp.dispose();
}

/// Paint CSS text-emphasis marks for explicitly styled inline runs. Marks are
/// overlay decoration only: glyphs, shaping, selection boxes and offsets are
/// never changed. Guide styles include filled/open dot/circle/triangle,
/// double-circle and a literal character, above or below the glyph.
void _paintTextEmphasis(ui.Canvas canvas, TextItem item, LayoutColors? colors) {
  int offset = 0;
  final TextPainter painter = item.painter;
  final ui.Color fallback = colors?.text ?? const ui.Color(0xFF000000);
  final ui.Color paper = colors?.paper ?? const ui.Color(0xFFFFFFFF);
  final bool paperDark = paper.computeLuminance() < 0.4;
  for (final TextRun run in item._runs) {
    final int len = run.text.length;
    final String? style = run.textEmphasisStyle;
    if (style != null && style != 'none' && len > 0 && run.imagePath == null) {
      final ui.Color authored = run.textEmphasisColorArgb == null
          ? fallback
          : ui.Color(run.textEmphasisColorArgb!);
      // Preserve chromatic authored emphasis; invert only near-black ink on dark paper.
      final bool neutralInk = authored.computeLuminance() < 0.2;
      final ui.Color ink = paperDark && neutralInk
          ? invertBlackWhiteColor(authored)
          : authored;
      final bool under = run.textEmphasisPosition != 'over';
      for (int i = 0; i < len; i++) {
        final String ch = run.text[i];
        if (ch.trim().isEmpty || ch == TextRun.imagePlaceholder) continue;
        final List<ui.TextBox> boxes = painter.getBoxesForSelection(
          TextSelection(baseOffset: offset + i, extentOffset: offset + i + 1),
        );
        for (final ui.TextBox box in boxes) {
          if (box.right <= box.left + 0.05 || box.bottom <= box.top + 0.05)
            continue;
          final double cx = item.x + (box.left + box.right) / 2;
          final double size = (box.bottom - box.top)
              .clamp(6.0, 80.0)
              .toDouble();
          final double markY =
              item.y +
              (under ? box.bottom - size * 0.12 : box.top + size * 0.12);
          final ui.Offset at = ui.Offset(cx, markY);
          final ui.Paint fill = ui.Paint()
            ..color = ink
            ..isAntiAlias = true;
          final ui.Paint stroke = ui.Paint()
            ..color = ink
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = math.max(0.7, size * 0.055)
            ..isAntiAlias = true;
          void circle(double radius, {required bool filled}) {
            canvas.drawCircle(at, radius, filled ? fill : stroke);
          }

          void triangle(double radius, {required bool filled}) {
            final ui.Path path = ui.Path()
              ..moveTo(cx, markY - radius)
              ..lineTo(cx + radius * 0.9, markY + radius * 0.75)
              ..lineTo(cx - radius * 0.9, markY + radius * 0.75)
              ..close();
            canvas.drawPath(path, filled ? fill : stroke);
          }

          if (style.startsWith('string:') && style.length == 8) {
            final TextPainter tp = TextPainter(
              text: TextSpan(
                text: style.substring(7),
                style: TextStyle(
                  fontSize: size * 0.6,
                  height: size * 0.6,
                  color: ink,
                ),
              ),
              textDirection: TextDirection.ltr,
            )..layout();
            tp.paint(
              canvas,
              ui.Offset(cx - tp.width / 2, markY - tp.height / 2),
            );
            tp.dispose();
            continue;
          }
          final bool open = style.startsWith('open ');
          switch (style.replaceFirst(RegExp(r'^(filled|open) '), '')) {
            case 'dot':
              circle(size * 0.10, filled: !open);
            case 'circle':
              circle(size * 0.135, filled: !open);
            case 'double-circle':
              circle(size * 0.16, filled: false);
              circle(size * 0.07, filled: !open);
            case 'triangle':
              triangle(size * 0.145, filled: !open);
          }
        }
      }
    }
    offset += len;
  }
}

/// Paint light box-drawing characters as geometry, not font glyphs.
///
/// Native TextSpans remain in place (transparent) so advances, text offsets,
/// selection and anchors are unchanged. Glyphs from body fonts or fallback
/// terminals rasterize independently per line, which lets fractional line
/// heights and zoom produce hairline gaps or a zigzag. Drawing joined filled
/// strokes over the same glyph boxes fixes that without inserting characters.
void _paintVectorBoxDrawing(
  ui.Canvas canvas,
  TextPainter painter,
  double dx,
  double dy,
  double fontSize,
  double lineHeight,
) {
  final String plain = painter.plainText;
  if (!plain.codeUnits.any(_isVectorBoxDrawing)) return;
  const ui.Color transparent = ui.Color(0x00000000);
  final Map<int, ui.Color> ink = <int, ui.Color>{};
  int cursor = 0;
  void collect(InlineSpan span) {
    if (span is TextSpan) {
      final String t = span.text ?? '';
      final TextStyle? st = span.style;
      if (t.isNotEmpty && st?.color == transparent) {
        final ui.Color c = st?.decorationColor ?? const ui.Color(0xFFFFFFFF);
        for (int i = 0; i < t.length; i++) {
          ink[cursor + i] = c;
        }
      }
      cursor += t.length;
      for (final InlineSpan child in span.children ?? const <InlineSpan>[]) {
        collect(child);
      }
    } else {
      cursor += span.toPlainText().length;
    }
  }

  final InlineSpan? root = painter.text;
  if (root != null) collect(root);
  final double thickness = math.min(2.4, math.max(1.25, fontSize * 0.11));
  final double half = thickness / 2;
  final double join = thickness * 0.5;
  final ui.Paint paint = ui.Paint()
    ..color = const ui.Color(0xFFFFFFFF)
    ..style = ui.PaintingStyle.fill
    ..isAntiAlias = true;
  for (int i = 0; i < plain.length; i++) {
    final int cp = plain.codeUnitAt(i);
    if (!_isVectorBoxDrawing(cp)) continue;
    if (cp >= 0xD800 && cp <= 0xDFFF) continue;
    for (final ui.TextBox tb in painter.getBoxesForSelection(
      TextSelection(baseOffset: i, extentOffset: i + 1),
    )) {
      final double left = dx + tb.left;
      final double right = dx + tb.right;
      final double top = dy + tb.top;
      final double bottom = dy + tb.bottom;
      if (right <= left || bottom <= top) continue;
      final double cx = (left + right) / 2;
      paint.color = ink[i] ?? const ui.Color(0xFFFFFFFF);
      // Selection boxes hug the glyph ink and their vertical offset varies by
      // fallback font. Branches use the line-cell centre, independent of it.
      final bool singleLine = painter.computeLineMetrics().length == 1;
      final double cellTop = singleLine ? dy : top - thickness;
      final double cellBottom = singleLine
          ? dy + math.max(lineHeight, painter.height)
          : bottom + thickness;
      final double mid = (cellTop + cellBottom) / 2;
      void horizontal(double x0, double x1) {
        canvas.drawRect(
          ui.Rect.fromLTRB(x0, mid - half, x1, mid + half),
          paint,
        );
      }

      void vertical(double y0, double y1) {
        canvas.drawRect(ui.Rect.fromLTRB(cx - half, y0, cx + half, y1), paint);
      }

      final bool verticalFull =
          cp == 0x2502 || cp == 0x251C || cp == 0x2524 || cp == 0x2540;
      final bool stemDown = cp == 0x250C || cp == 0x2510 || cp == 0x252C;
      final bool stemUp = cp == 0x2514 || cp == 0x2518 || cp == 0x2534;
      // Vertical strokes span the actual line cell, with a tiny join overlap,
      // so successive lines meet without hairline cracks at any zoom.
      if (verticalFull) {
        vertical(cellTop - join, cellBottom + join);
      } else {
        if (stemDown) vertical(mid - half, cellBottom + join);
        if (stemUp) vertical(cellTop - join, mid + half);
      }
      if (cp == 0x2500 || cp == 0x252C || cp == 0x2534 || cp == 0x2540) {
        horizontal(left - half, right + half);
      } else if (cp == 0x250C || cp == 0x2514 || cp == 0x251C) {
        horizontal(cx - half, right + half);
      } else if (cp == 0x2510 || cp == 0x2518 || cp == 0x2524) {
        horizontal(left - half, cx + half);
      }
    }
  }
}

/// 把行内图片画进它们各自占位符的字框里。
///
/// 占位符就是一个 U+3000，它的矩形由 `getBoxesForSelection` 给 —— 那是**同一个
/// TextPainter** 算出来的，所以图片与文字永远同步：翻页、缩放、改字号、改窗宽，
/// 图片都待在它那个字旁边，不会漂。图片等比塞进字框并垂直居中。
void _paintInlineImages(
  ui.Canvas canvas,
  TextPainter painter,
  double x,
  double y,
  List<(int, ui.Image?)> slots, {
  ui.ColorFilter? filter,
}) {
  for (final (at, img) in slots) {
    if (img == null ||
        img.height <= 0 ||
        at < 0 ||
        at >= painter.plainText.length)
      continue;
    final boxes = painter.getBoxesForSelection(
      TextSelection(baseOffset: at, extentOffset: at + 1),
    );
    if (boxes.isEmpty) continue;
    final b = boxes.first.toRect();
    if (b.width <= 0 || b.height <= 0) continue;
    final aspect = img.width / img.height;
    var w = b.width;
    var h = w / aspect;
    // The object-replacement glyph's selection box is its full em square
    // (fontSize = image width), not the shrunk line box set by TextStyle.height.
    // Position from the caret line's top so wide images don't overlap the line above.
    final ui.TextPosition pos = ui.TextPosition(offset: at);
    final ui.Offset caret = painter.getOffsetForCaret(pos, ui.Rect.zero);
    final double lineHeight = painter.getFullHeightForCaret(pos, ui.Rect.zero);
    final double top = caret.dy + (lineHeight - h) / 2;
    canvas.drawImageRect(
      img,
      ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      ui.Rect.fromLTWH(x + b.left + (b.width - w) / 2, y + top, w, h),
      ui.Paint()
        ..filterQuality = ui.FilterQuality.medium
        ..colorFilter = filter,
    );
  }
}

/// 一组 run 里所有行内图片的「占位符下标 → 图片」，按出现顺序。
///
/// 下标必须相对**这一份** run 列表算：正文被切页时 run 会被切片，同一张图在
/// 前一段和后一段里的下标是不同的。
List<(int, ui.Image?)> _inlineImageSlots(
  List<TextRun> runs,
  Map<String, ui.Image> loaded,
) {
  final out = <(int, ui.Image?)>[];
  var off = 0;
  for (final r in runs) {
    final path = r.imagePath;
    if (path != null) out.add((off, loaded[path]));
    off += r.text.length;
  }
  return out;
}

/// 把行内图片 run 变成「宽度已知的占位符 run」，顺便返回解好的图。
///
/// 显示高度按正文字号封顶（最多两行高）—— 「图片字」本来就是跟文字一样大的
/// 东西；真正的大图多半独占一段，那时走的是块级图片那条路（能占满宽度、
/// 能整页缩放、能翻页）。
Future<(List<TextRun>, Map<String, ui.Image>)> _expandInlineImages(
  List<TextRun> runs,
  ImageLoader load,
  double availW,
  EbookTypo typo, {
  required double emSize,
}) async {
  if (!runs.any((r) => r.imagePath != null)) {
    return (runs, const <String, ui.Image>{});
  }
  final loaded = <String, ui.Image>{};
  final out = <TextRun>[];
  final hCap = typo.bodySize * 2.0;
  for (final r in runs) {
    final path = r.imagePath;
    if (path == null) {
      out.add(r);
      continue;
    }
    if (!loaded.containsKey(path)) {
      final img = await load(path);
      if (img != null) loaded[path] = img;
    }
    final img = loaded[path];
    if (img == null || img.width <= 0 || img.height <= 0) {
      // 图解不出来。等效文本正好是一个字时，就把那个字**当文字显示** ——
      // 读者要的是那个字，「这里本该有个字」远比一个空白洞诚实，而且不再
      // 占着一个按图片算的洞，行内宽度自然也对。alt 是「图 1-3」这类说明
      // 文字时不这么做（那会把半句话插进正文）。
      out.add(
        r.isSingleCharacter
            ? r.copyWith(text: r.imageText, clearImage: true)
            : r.copyWith(imageWidth: typo.bodySize, imageHeight: typo.bodySize),
      );
      continue;
    }
    final aspect = img.width / img.height;

    // 书里写了宽度就按它来。这一条是「图片字非常大」的主因：图片字**几乎
    // 都写了** width（排版软件导出的就是「这个字在正文里该占多宽」），而我们
    // 一直忽略它、改用 PNG 自己的像素尺寸 —— 一张 64px 的方图于是显示成
    // 48pt 高，旁边正文才 16pt，一个字顶三行高。
    final double runEm =
        r.fontSizeAbsolutePt ?? emSize * (r.fontSizeScale ?? 1.0);
    final declared = _declaredWidth(
      r.imageWidthSpec,
      availW,
      typo.bodySize,
      emSize: runEm,
    );
    if (declared != null) {
      var w = declared;
      var h = w / aspect;
      if (h > hCap) {
        h = hCap;
        w = h * aspect;
      }
      out.add(r.copyWith(imageWidth: w, imageHeight: h));
      continue;
    }

    // 书里没说宽度 → 按图片自己的像素尺寸，只缩不放。
    var h = img.height.toDouble() * kCssPxToPt;
    if (h > hCap) h = hCap;
    var w = h * aspect;
    final wCap = availW * 0.9;
    if (w > wCap) w = wCap;
    out.add(r.copyWith(imageWidth: w, imageHeight: h));
  }
  return (out, loaded);
}

Future<(TableData, Map<String, ui.Image>)> _expandTableInlineImages(
  TableData source,
  ImageLoader load,
  EbookTypo typo,
) async {
  final Map<String, ui.Image> all = <String, ui.Image>{};
  final List<TableRow> rows = <TableRow>[];
  for (final TableRow row in source.rows) {
    final List<TableCell> cells = <TableCell>[];
    for (final TableCell cell in row.cells) {
      final (
        List<TextRun> runs,
        Map<String, ui.Image> loaded,
      ) = await _expandInlineImages(
        cell.runs,
        load,
        typo.bodySize * 20,
        typo,
        emSize: typo.bodySize,
      );
      all.addAll(loaded);
      cells.add(
        TableCell(
          runs: runs,
          align: cell.align,
          isHeader: cell.isHeader,
          colSpan: cell.colSpan,
          rowSpan: cell.rowSpan,
          bgArgb: cell.bgArgb,
          box: cell.box,
        ),
      );
    }
    rows.add(TableRow(cells: cells, isHeader: row.isHeader));
  }
  return (
    TableData(
      rows: rows,
      columnCount: source.columnCount,
      box: source.box,
      borderCollapse: source.borderCollapse,
      borderSpacing: source.borderSpacing,
    ),
    all,
  );
}

/// 解析书里写的图片宽度，换算成 point。
///
/// 支持 `50%`（相对可用的内容宽）、`300` / `300px`（CSS px，1px = 0.75pt）、
/// `2em` / `1.5rem`（相对正文字号）。
///
/// 返回 null = 书里没说，或写了个看不懂的值 —— 两种情况对调用方是同一件事：
/// 按图片自己的尺寸来。
/// 把书里写的长度（`"16"` / `"50%"` / `"2em"` / `"24px"`）换算成点。
///
/// 解析不出来、或者是个没意义的值（负数）时返回 null，调用方回落到默认值。
///
/// [allowZero] 只在 `text-indent: 0` 这一处传 true —— 见 [_declaredIndent]。
double? _declaredWidth(
  String? spec,
  double contentW,
  double bodySize, {
  double? emSize,
  bool allowZero = false,
  bool allowNegative = false,
}) {
  final s = spec?.trim();
  if (s == null || s.isEmpty) return null;
  final lower = s.toLowerCase();

  /// 剥掉单位取数值。零长度按 [allowZero] 决定算不算数。
  double? magnitude(String suffix) {
    final t = suffix.isEmpty
        ? s
        : s.substring(0, s.length - suffix.length).trim();
    final v = double.tryParse(t);
    if (v == null || (!allowNegative && v < 0)) return null;
    if (v == 0) return allowZero ? 0.0 : null;
    return v;
  }

  if (lower.endsWith('%')) {
    final v = magnitude('%');
    if (v == null) return null;
    if (v == 0) return 0.0;
    // Negative text-indent hangs to the left by a percentage of the containing
    // block width. Positive widths keep their historical clamp.
    if (allowNegative && v < 0) return contentW * (v / 100);
    return contentW * (v / 100).clamp(0.01, 1.0);
  }
  // em 用**我们的**正文字号算，不用书里写的 font-size：我们整条 CSS 白名单都
  // 不认字号声明（那是读者自己决定的事），拿书里的字号算会自相矛盾。
  if (lower.endsWith('rem')) {
    final v = magnitude('rem');
    return v == null ? null : v * bodySize;
  }
  if (lower.endsWith('em')) {
    final v = magnitude('em');
    return v == null ? null : v * (emSize ?? bodySize);
  }
  final v = magnitude(lower.endsWith('px') ? 'px' : '');
  return v == null ? null : v * kCssPxToPt;
}

/// `text-indent` 的换算。
///
/// 与 [_declaredWidth] 只差一点：**`text-indent: 0` 是一个有效值**，意思是
/// 「这一段明确不要首行缩进」—— 它要能压掉中文默认的两字缩进（题记、引文、
/// 目录行都靠它）。而 `width: 0` 对一张图是没有意义的值，当「没说」更安全，
/// 所以零长度算不算数由调用方决定。
double? _declaredIndent(
  String? spec,
  double contentW,
  double bodySize, {
  bool allowNegative = false,
}) => _declaredWidth(
  spec,
  contentW,
  bodySize,
  allowZero: true,
  allowNegative: allowNegative,
);

/// CSS 2.2 §8.3/8.4: em is relative to THIS element's computed font-size, rem
/// to the root font-size, and percentages of vertical margins/padding use the
/// containing block's WIDTH. Invalid / unsupported values contribute zero.
double _boxLength(
  String? spec, {
  required double em,
  required double rem,
  required double percentBasis,
  bool allowNegative = false,
}) {
  final String? raw = spec?.trim();
  if (raw == null || raw.isEmpty) return 0;
  final String v = raw.toLowerCase();
  final RegExpMatch? m = RegExp(
    r'^([+-]?(?:\d+\.?\d*|\.\d+))\s*(px|pt|em|rem|%)?$',
  ).firstMatch(v);
  if (m == null) return 0;
  final double? n = double.tryParse(m.group(1)!);
  if (n == null || n.isNaN || n.isInfinite) return 0;
  if (n < 0 && !allowNegative) return 0;
  double out;
  switch (m.group(2) ?? '') {
    case 'px':
      out = n * kCssPxToPt;
    case 'pt':
      out = n;
    case 'em':
      out = n * em;
    case 'rem':
      out = n * rem;
    case '%':
      out = n / 100 * percentBasis;
    default:
      // Unitless zero is valid; other unitless numbers are not CSS lengths.
      out = 0;
  }
  return out;
}

/// CSS 2.2 §8.3.1 for adjoining positive/negative margins: largest positive
/// plus most negative. With non-negative input this is simply max(a, b).
double _collapseVerticalMargins(double a, double b) {
  if (a >= 0 && b >= 0) return math.max(a, b);
  if (a <= 0 && b <= 0) return math.min(a, b);
  return a + b;
}

/// CSS 2.2 §13.3.3 / CSS Fragmentation: choose how many of a paragraph's
/// remaining lines stay on the current page. `canFit` is the room available.
/// satisfied=false means the minimum constraints cannot both be met here;
/// caller should move the whole block to a fresh page when it fits one.
({int keep, bool satisfied}) _fragmentPlan({
  required int totalLines,
  required int canFit,
  required int orphans,
  required int widows,
}) {
  if (totalLines <= 0 || canFit <= 0) return (keep: 0, satisfied: false);
  if (canFit >= totalLines) return (keep: totalLines, satisfied: true);
  final int byWidows = math.max(0, totalLines - widows);
  final int k = math.min(canFit, byWidows);
  if (k >= orphans) return (keep: k, satisfied: true);
  // Infeasible on this page (e.g. tiny page or constraints larger than block).
  // CSS permits relaxing them; keep as many as fit, but always make progress.
  return (keep: math.max(1, canFit), satisfied: false);
}

/// CSS border-side used width: none/hidden consume no space and paint nothing.
/// A declared width without a style keeps the legacy solid fallback; a bare
/// colour with neither width nor style does not invent a border.
double _visibleBorderWidth(CssBorderSide? side, double emSize) {
  if (side == null) return 0;
  final String? inferred = side.style ?? (side.width != null ? 'solid' : null);
  if (inferred == null) return 0;
  final String style = inferred.toLowerCase();
  if (style == 'none' || style == 'hidden') return 0;
  return _borderLenPt(side.width ?? 'medium', emSize);
}

bool _hasVisibleBorder(CssBox? box, double emSize) {
  if (box == null) return false;
  return _visibleBorderWidth(box.borderTop, emSize) > 0 ||
      _visibleBorderWidth(box.borderRight, emSize) > 0 ||
      _visibleBorderWidth(box.borderBottom, emSize) > 0 ||
      _visibleBorderWidth(box.borderLeft, emSize) > 0;
}

double _resolvedFontSize(Block block, EbookTypo typo) {
  final BlockFontMetrics? authored = block.resolvedFontSize;
  if (authored != null) return authored.resolve(typo.bodySize);
  return _cssFontSize(block.fontSizeSpec, typo.bodySize) ?? typo.bodySize;
}

/// A text block's own border+padding insets (content edge relative to border box).
({double top, double bottom, double left, double right}) _textBlockInsets(
  Block block,
  EbookTypo typo,
  _BlockSpec spec, {
  required double containingWidth,
}) {
  final CssBox? b = block.box;
  if (b == null) {
    return (top: 0, bottom: 0, left: 0, right: 0);
  }
  final double em = spec.size;
  final double rem = typo.bodySize;
  final double basis = containingWidth;
  double pad(String? s) => _boxLength(s, em: em, rem: rem, percentBasis: basis);
  return (
    top: pad(b.paddingTop) + _visibleBorderWidth(b.borderTop, em),
    bottom: pad(b.paddingBottom) + _visibleBorderWidth(b.borderBottom, em),
    left: _visibleBorderWidth(b.borderLeft, em),
    right: _visibleBorderWidth(b.borderRight, em),
  );
}

/// 块右边界吃掉的宽度：`margin-right` 与 `padding-right` 都让正文变窄。
///
/// 之所以合成一处：两者对「这一块能排多宽」的作用相同，分开算迟早漂。
/// 零值一律当「没说」，保证没写这两条的页与改动前逐像素一致。
double _contentWidthAfterMarginRight(
  CssBox? box,
  double contentW,
  double bodySize,
) {
  final double margin =
      _declaredWidth(box?.marginRight, contentW, bodySize) ?? 0;
  final double padding =
      _declaredWidth(box?.paddingRight, contentW, bodySize) ?? 0;
  final double right = margin + padding;
  if (right <= 0) return contentW;
  return math.max(math.min(contentW, 20.0), contentW - right);
}

/// 一章排完的结果。
class ChapterLayout {
  ChapterLayout({
    required this.pages,
    this.blockFragments = const {},
    this.anchorDebug = const {},
    this.anchorRecords = const {},
    this.anchorBlocks = const {},
    this.anchorNoteTexts = const {},
    this.anchorNoteImages = const {},
    this.anchorNoteTables = const {},
    this.anchorNoteTableData = const {},
    required this.anchorPages,
    this.headingPages = const {},
    this.headingTops = const {},
    this.anchorTops = const <String, double>{},
  });

  final List<LaidOutPage> pages;

  /// 每个块的"片段几何表"：`块下标 → [(页号, 块内字符起点, 该页 items 下标)]`。
  ///
  /// 锚点定位靠它查表（见 `anchorPages/anchorTops` 的计算），
  /// **也是可测试的不变量**：`块文字.substring(start)` 必须与那一页那个 item
  /// 的文字对得上（trim 掉断点空格之后）。
  final Map<int, List<({int page, int start, int itemIndex})>> blockFragments;

  /// 锚点解析的**中间量**（排查"注释跳转偏上"用）。
  ///
  /// 格式：`p=页 start=片段起点 ch=块内偏移 iy=片段y lt=行顶 ins=片段内偏移 iLen=片段长`。
  /// 只在链接跳转时打一行日志，不进任何热路径。
  final Map<String, String> anchorDebug;

  /// 锚点在排版结果里的落点：`锚点 id → (页, item 下标, item 内字符偏移)`。
  /// 来自"文字里的零宽锚点字符"（方案 A），是真值，不是推算。
  final Map<String, ({int page, int itemIndex, int ch})> anchorRecords;

  /// 锚点 id → 它所在的**块下标**（章内）。
  ///
  /// 用户 2026-11-21 要求「点正文注释弹窗显示详情」—— 弹窗要的是**文字**，
  /// 而 `anchorRecords` 那套 `(页, item, ch)` 是给跳转用的坐标。
  /// 块下标 → 块 → `plainText` 是现成的，所以这里抄一份 `content.anchors`。
  final Map<String, int> anchorBlocks;

  /// 锚点 id → 它所在块的**纯文本**（注释浮窗的正文）。
  ///
  /// 排版时一次抄好：`content.blocks[b].plainText`。
  /// 为什么不在消费端现取：排版会把块切成多片，那时 `runs` 只剩最后一片，
  /// 事后取到的文字是残缺的。
  final Map<String, String> anchorNoteTexts;

  /// 锚点 id → 它所在块引用的**图片路径**（图注浮窗要显示图）。
  ///
  /// 用户 2026-11-21：「figure/table 等这种是不是和常规的注释一个类别？点击它们
  /// 依旧没法显示对应的列表和图片啊？」
  ///
  /// 图注（`<figcaption><p><a id="c03-fig-0003">`）的锚点在 figcaption 里，
  /// 而图片在**同一个 figure** 的 `<img>` 里。排版时按块扫一遍 runs 就能拿到。
  final Map<String, String> anchorNoteImages;

  /// 锚点 id → 同 figure 分组里的**表格块下标**（表格浮窗要显示它）。
  ///
  /// 用户 2026-11-21：「表格依旧是没法显示进来」。
  final Map<String, int> anchorNoteTables;

  /// 锚点 id → 同 figure 分组里的**表格数据**（浮窗直接用它重排）。
  ///
  /// 用户 2026-11-24：「点 table 链接 ⟹ 浮窗不显示表格」。
  /// 存 `TableData` 而不是下标：消费端拿不到 `ChapterContent`（`_ChapterSlot`
  /// 只有 `layout`），存下标等于存了个查不到的东西。
  final Map<String, TableData> anchorNoteTableData;

  /// 锚点 id → 本章内的页序号（0 基，相对本章第一页）。
  final Map<String, int> anchorPages;

  /// **标题文本 → 本章内的页序号**（0 基）。
  ///
  /// 为什么需要它：目录里的「小节」经常只给一个文件路径、连 `#锚点` 都没有
  /// （实测某本中文书 51 条目录里 0 条带锚点），而一个章文件下面挂十几个小节。
  /// 只靠路径的话这些小节的页码全都等于章首页 —— 点哪个都跳同一页。
  /// 排完版后页面上的文字是现成的，用它按标题回查即可拿到真实页码。
  /// 键是 [normalizeHeadingText] 归一化过的标题。
  final Map<String, int> headingPages;

  /// 标题文本 → 正文区内的行顶 Y（无 fragment 的目录小节回退用）。
  final Map<String, double> headingTops;

  /// 锚点 id → 它在**那一页里的纵向起点**（纸张坐标，相对正文区）。
  ///
  /// 用户 2026-11-08 第 1 点：「跳转位置应该像书签跳转位置对齐」——
  /// 只有页号的话，锚点落在页中间时跳过去停在页顶，看起来就偏了。
  /// 缺这条（锚点没记到 y）时调用方按页顶处理，行为与以前一致。
  final Map<String, double> anchorTops;
}

/// 目录标题与章内标题对不上时最常见的差异是空白（换行、全角空格、制表符），
/// 所以两边都先过这一道再比对。
String normalizeHeadingText(String s) =>
    s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// 图片加载器：给 zip 内路径，返回解码好的图片；取不到返回 null。
typedef ImageLoader = Future<ui.Image?> Function(String path);

/// 渲染期解析器：把「取货单」上的路径换成池子里现成的 ui.Image。
/// 返回 null（池子里没有）时这一页跳过该图 —— 正常流程下 render 前
/// 已按页预取，不该发生；真发生了就是预取清单漏了，不崩、不白屏。
typedef ImageResolver = ui.Image? Function(String path);

/// 排版期取数器：只读文件头拿自然尺寸，**不摊平任何像素**。
/// 返回 null = 这张图读不出（坏图/缺文件）→ 调用方走 MissingImageItem 占位。
typedef ImageSizeLoader = Future<(double w, double h)?> Function(String path);

/// Mutable layout state for one decorated multi-block container on this page
/// stream. Only the outer box owns its edges; child blocks own only their text.
class _LayoutGroup {
  _LayoutGroup({
    required this.meta,
    required this.em,
    required this.boxX,
    required this.boxWidth,
    required this.marginTop,
    required this.marginBottom,
    required this.topInset,
    required this.bottomInset,
    required this.contentLeft,
    required this.contentWidth,
  });

  final DecoratedBlockGroup meta;
  final double em;
  double boxX;
  final double boxWidth;
  final double marginTop;
  final double marginBottom;
  final double topInset;
  final double bottomInset;
  double contentLeft;
  final double contentWidth;
  int page = 0;
  double top = 0;
  bool started = false;
  final List<({int page, double top, double bottom})> segments =
      <({int page, double top, double bottom})>[];
}

_LayoutGroup _makeLayoutGroup(
  DecoratedBlockGroup meta,
  EbookTypo typo,
  double containingWidth,
) {
  final double em =
      meta.resolvedFontSize?.resolve(typo.bodySize) ??
      _cssFontSize(meta.fontSizeSpec, typo.bodySize) ??
      typo.bodySize;
  final CssBox? b = meta.box;
  double len(String? spec, {bool allowNegative = false}) => _boxLength(
    spec,
    em: em,
    rem: typo.bodySize,
    percentBasis: containingWidth,
    allowNegative: allowNegative,
  );
  final bool leftAuto = b?.marginLeft?.trim().toLowerCase() == 'auto';
  final bool rightAuto = b?.marginRight?.trim().toLowerCase() == 'auto';
  final double mL = leftAuto ? 0 : len(b?.marginLeft);
  final double mR = rightAuto ? 0 : len(b?.marginRight);
  final double bt = _visibleBorderWidth(b?.borderTop, em);
  final double br = _visibleBorderWidth(b?.borderRight, em);
  final double bb = _visibleBorderWidth(b?.borderBottom, em);
  final double bl = _visibleBorderWidth(b?.borderLeft, em);
  final double pT = len(b?.paddingTop);
  final double pR = len(b?.paddingRight);
  final double pB = len(b?.paddingBottom);
  final double pL = len(b?.paddingLeft);
  final double declaredContentW = b?.width == null ? 0 : len(b?.width);
  final double horizontalExtras = bl + br + pL + pR;
  final double bw = declaredContentW > 0
      ? math.max(20.0, declaredContentW + horizontalExtras)
      : math.max(20.0, containingWidth - mL - mR);
  double boxX = mL;
  if (leftAuto && rightAuto) {
    boxX = math.max(0, (containingWidth - bw) / 2);
  } else if (leftAuto) {
    boxX = math.max(0, containingWidth - bw - mR);
  }
  return _LayoutGroup(
    meta: meta,
    em: em,
    boxX: boxX,
    boxWidth: bw,
    marginTop: len(b?.marginTop, allowNegative: true),
    marginBottom: len(b?.marginBottom, allowNegative: true),
    topInset: bt + pT,
    bottomInset: bb + pB,
    contentLeft: boxX + bl + pL,
    contentWidth: math.max(20.0, bw - horizontalExtras),
  );
}

// ── 主入口 ──────────────────────────────────────────────────────────────

/// 把一章排成若干页。
Future<ChapterLayout> layoutChapter({
  required ChapterContent content,
  required PageSize paper,
  required EbookTypo typo,
  required LayoutColors colors,
  required ImageLoader imageLoader,
  // 传了 sizeLoader → 块级图排版期只读文件头（零解码）；不传 → 沿用
  // imageLoader 全解拿尺寸（旧行为）。生产路径传，测试路径可以不传。
  ImageSizeLoader? sizeLoader,
  // 段落池治理键：生产路径传入「本次排版的主人」（EpubBookSource 的 owner
  // token），盖在每个排出的 TextItem 上；换书/重排时按键精准摘除旧条目。
  // 不传（测试路径）就是永不清理的匿名条目，与旧行为同。
  Object? poolOwner,
  // Optional dedicated loader for authored page-background decorations (bounded source cache).
  // When omitted tests/legacy callers use imageLoader; no declaration => never called.
  ImageLoader? pageBackgroundLoader,
  // Optional dedicated loader for package-local border-image decorations; defaults to imageLoader.
  ImageLoader? borderImageLoader,
  bool yieldToUi = false,
}) async {
  final Stopwatch? uiSlice = yieldToUi ? (Stopwatch()..start()) : null;
  // **被锚点指向的那些块，原文要在排版前抄下来**（2026-11-16）。
  //
  // 排版过程中块会被 `_sliceRuns` 逐页切开，事后 `content.blocks[b].runs` 可能
  // 只剩最后一片 —— 那时再取"块内第 N 个字符"就已经越界，锚点定位自然失效。
  final anchorBlockTexts = <int, String>{
    for (final int b in content.anchors.values.toSet())
      if (b >= 0 && b < content.blocks.length)
        b: _blockPlainText(content.blocks[b]),
  };

  final contentW = paper.width - typo.marginLeft - typo.marginRight;
  final contentH = paper.height - typo.marginTop - typo.marginBottom;
  // 正文区在纸张里的位置。item 坐标是正文区内部的，由 paintLaidOutPage 统一平移。
  final contentOrigin = ui.Offset(typo.marginLeft, typo.marginTop);

  final pages = <LaidOutPage>[];
  // 一页正在收集的绘制项。**这个列表对象自始至终不换**，翻页时只 clear()。
  // 原因见 newPage() 的注释：换表会让正在排的那个块写进已经提交的页。
  final items = <PageItem>[];
  // 正在收集的链接矩形。与 items 同生共死：翻页时由 newPage() 复制并清空，
  // 列表对象同样自始至终不换（理由与 items 相同）。
  final links = <PageLinkRect>[];
  var cursor = 0.0;
  // 章内表格序号（TableItem.tableId 用；跨页的同一张表共用一个号）。
  var tableSeq = 0;

  // Bounded root page-background decoration: only an explicitly complete guide-style set
  // (package-local image + no-repeat + bottom center + 100% auto) is decoded. Other
  // combinations/remote/none/missing are treated as no decoration, never as a guessed default.
  ui.Image? pageBgImage;
  String? pageBgPath;
  final CssDecl pbg = content.pageBackground;
  if (pbg.backgroundImagePath != null &&
      pbg.backgroundImagePath != 'none' &&
      !_isGradientSpec(pbg.backgroundImagePath) &&
      !_isBackgroundLayerList(pbg.backgroundImagePath) &&
      pbg.backgroundRepeat == 'no-repeat' &&
      pbg.backgroundPosition == 'bottom center' &&
      pbg.backgroundSize == '100% auto') {
    pageBgPath = pbg.backgroundImagePath;
    try {
      final ui.Image? im = await (pageBackgroundLoader ?? imageLoader)(
        pageBgPath!,
      );
      if (im != null && im.width > 0 && im.height > 0) pageBgImage = im;
    } catch (_) {
      pageBgImage =
          null; // decorative only: transparent fallback, never break reading.
    }
  }

  /// 章内锚点 id → 它那一段的可辨认文字（用于排完版后回查页码）。
  ///
  /// 为什么不在翻页那一刻顺手记页号：锚点元素常常挂在**标题外层的容器**上，
  /// 容器从上一页的末尾就开始排，而标题本身被寡行保护推到下一页 —— 按翻页时刻
  /// 推算出来的页号就会比读者看到的那个标题早一整页（实测真书每一条小节都差一页）。
  /// 排完之后页面上的文字是现成的，按文字回查就不会有这种偏差。
  final anchorOrder = <String>[];
  final anchorTexts = <String, String>{};
  final waitingAnchors = <String>[];

  void newPage() {
    // 只有排过东西的页才提交，避免出现空白页。
    if (items.isNotEmpty) {
      // ★ 必须**复制**一份交给页面，然后清空原表、**不换表**。
      //
      // 早先这里是 `pages.add(LaidOutPage(items: items)); items = <PageItem>[];`
      // —— 两个错误叠在一起：一是交出去的是同一个列表对象，页面提交之后还被
      // 后续写入改（已经排好的页会长出新内容）；二是换表之后，正在进行中的
      // _placeText 手里那份引用就成了孤儿，它接着往「已经提交的旧表」里加，
      // 于是本该翻到下一页的续排段落被追加到上一页、y 从 0 重新开始，
      // 直接盖在标题上 —— 就是「标题重叠」那个现象。
      //
      // 复制 + 原地清空，两个问题一起解决：页面拿到独立快照，在排的那份
      // 引用始终有效。
      pages.add(
        LaidOutPage(
          size: paper,
          items: List<PageItem>.of(items),
          contentOrigin: contentOrigin,
          links: List<PageLinkRect>.of(links),
        ),
      );
      items.clear();
      links.clear();
    }
    cursor = 0;
  }

  // 中文默认首行缩进按字号的两倍算；它只属于「首行」，与整段 margin-left 分开。
  final double firstLineDefault = typo.indentFirstLine
      ? typo.bodySize * 2
      : 0.0;

  // 收集章内的标题文字，排完版后按它回查页码（目录里的小节常常只有标题可用）。
  final headingTexts = <String>[];

  // 每一块落在第几页。文字块由 _placeText 精确回报首页（它可能先换页、也可能
  // 跨页，事后回推会偏后一页）；其它块直接在分派前记下当前页。
  final blockPages = List<int>.filled(content.blocks.length, -1);
  // 每个块的"片段几何表"：`(页号, 块内字符起点, 该页 items 下标)`。
  // 锚点定位靠它**查表**，不再拿文字去猜页/猜行。
  final blockFragments = <int, List<({int page, int start, int itemIndex})>>{};
  // **锚点在排版结果里的落点**（方案 A，2026-11-16）。
  // 锚点是文字里的一个零宽字符：排版把它放到哪个 item、第几个字符，就是真值。
  final anchorRecords = <String, ({int page, int itemIndex, int ch})>{};
  final anchorBlocks = <String, int>{};
  final anchorNoteTexts = <String, String>{};
  final anchorNoteImages = <String, String>{};
  final anchorNoteTables = <String, int>{};
  final anchorNoteTableData = <String, TableData>{};

  // 每个块的页内纵向起点（与 blockPages 平行；-1 = 没记到）。
  final List<double> blockTops = List<double>.filled(content.blocks.length, -1);

  // **哪些 figure 组里有图注文字**（用户 2026-11-27：「只做 figureGroupId 这一条
  // （规范内），文本模式不做」）。
  //
  // EPUB3 规范里图注是 `<figure><img><figcaption>…</figcaption></figure>`，
  // 解析层给整组打同一个 `figureGroupId`（`epub_document.dart` 的 `case 'figure'`）
  // ⟹ 「图 + 图注」的归属是**结构性**的，不是「往前找 N 个块」那种启发式。
  //
  // 判据要求「同组里既有图又有非空文本」：只有 figure 没有 figcaption 的书不算 ——
  // 那种书我们**绑不上**，也不去猜（文本模式按你说的不做）。
  final Set<int> figureGroupsWithCaption = <int>{};
  {
    final Map<int, bool> hasImg = <int, bool>{};
    final Map<int, bool> hasTxt = <int, bool>{};
    for (final Block b in content.blocks) {
      final int? g = b.figureGroupId;
      if (g == null) continue;
      if (b.kind == BlockKind.image) hasImg[g] = true;
      if ((b.kind == BlockKind.paragraph ||
              b.kind == BlockKind.listItem ||
              b.kind == BlockKind.quote) &&
          b.plainText.trim().isNotEmpty) {
        hasTxt[g] = true;
      }
    }
    for (final int g in hasImg.keys) {
      if (hasTxt[g] ?? false) figureGroupsWithCaption.add(g);
    }
  }

  // **图注的第二个判据：图片块之后紧跟的 heading 块**（用户 2026-11-27：
  // 「那你告诉我这本书的图片格式是什么？没有 <figure> 格式它咋写的格式我看看
  // 能不能通用化」）。
  //
  // 实测这本书（calibre + Sigil 转换）的结构是：
  //     <div class="chatu"><img src="…/00002.jpeg"/><br/></div>
  //     <h5 class="sigilnotintoc3">图1.1</h5>          ← 图注是 h5
  //     <p class="calibre14">笼子的结构……</p>
  // 有的还在 img 后夹一个空段落 `<p class="kaiti"><br/></p>`。
  //
  // **这仍是结构判据，不是文本模式**：不认识 `图1.1` 这种字样，只认「图片块
  // 之后第一个非空块是 heading」。class 名（chatu / sigilnotintoc*）是这本书
  // 特有的，一律不看，所以对其它 calibre 书同样成立。
  // **判据③：图片块之后紧跟的「短 heading」当图注**。
  //
  // 实测《习惯的力量（精编图文版）》的结构（`text/part0011.html`）：
  //     <div class="chatu1"><img src="…/00026.jpeg"/><br/></div>
  //     <h5 class="sigilnotintoc5">图3.5</h5>        ← 图注在容器**外面**
  // 判据②（同容器）对它无效，只能用「紧随其后」这条。
  //
  // **已知代价**（用户 2026-11-27 指出的三条反例）：
  //   ① 图注在图**上方** ⟹ 只往后看会漏判（不误伤，只是不保护）；
  //   ② 图片下面是**下一节标题** ⟹ 会被当成图注 ⟹ 图和标题一起翻页，
  //      标题被提前。**这是本条判据的已知代价**：用「文本 ≤ 40 字」限制，
  //      真正的节标题（通常更短，但图片在章节末尾的情况很少）仍有小概率误伤。
  //   ③ 图注不都是 h5 ⟹ 所以认 h1-h6 全部，不写死级别。
  //
  // 为什么不靠 class（`chatu` / `tushuo` / `sigilnotintoc*`）：那些是转换器
  // 特有的，换一本书就失效。
  final Map<int, int> imageCaptionAfter = <int, int>{};
  {
    for (int i = 0; i < content.blocks.length; i++) {
      if (content.blocks[i].kind != BlockKind.image) continue;
      for (int j = i + 1; j < content.blocks.length; j++) {
        final Block b = content.blocks[j];
        if (b.kind == BlockKind.image) break; // 连续两张图 ⟹ 前一张无图注
        if (b.kind == BlockKind.heading) {
          final String t = b.plainText.trim();
          // 空标题不算；超长的更可能是真节标题 ⟹ 不当图注。
          //
          // **再排除「编号小标题」**（用户 2026-11-27 的数据统计：判据③抓到的
          // heading 里 26% 是「1.2.2 电阻的并联」这类**下一节标题**，不是图注 ——
          // 那正是用户早先反对的误伤）。
          //
          // 注意这与「用正则认图注」方向**相反**：这里不靠文字判断「谁是图注」，
          // 只是排除「明显是章节编号」的标题，属于**降低误判**。
          if (t.isNotEmpty && t.length <= 40 && !_looksLikeSectionNumber(t)) {
            imageCaptionAfter[i] = j;
          }
          break;
        }
        if (b.plainText.trim().isEmpty) continue; // 空段落（<p><br/></p>）不算隔断
        break; // 遇到正文 ⟹ 这张图没有图注
      }
    }
  }

  // **图注在图片「之后」的图块**（用户 2026-11-27：「你新加的这个正文判据会不会
  // 把图注也给踢了？」—— 会，这里就是修它）。
  //
  // 「整页图独占一页」那条会把 cursor 推到页底 ⟹ 如果这张图后面还有图注，
  // 图注必被踢到下一页。所以推之前必须知道「后面还有没有图注」，
  // 有就不能推（让图注挤进剩余空间，或由 reserve 提前把图翻到新页）。
  final Set<int> imageCaptionFollows = <int>{};
  for (int i = 0; i < content.blocks.length; i++) {
    if (content.blocks[i].kind != BlockKind.image) continue;
    // 判据③：图后紧跟短 heading。
    if (imageCaptionAfter.containsKey(i)) {
      imageCaptionFollows.add(i);
      continue;
    }
    // 判据②：同一个 `figureGroupId` 组里，图**之后**还有非空文本块。
    final int? g = content.blocks[i].figureGroupId;
    if (g == null) continue;
    for (
      int j = i + 1;
      j < content.blocks.length && content.blocks[j].figureGroupId == g;
      j++
    ) {
      final Block b = content.blocks[j];
      if (b.kind != BlockKind.image && b.plainText.trim().isNotEmpty) {
        imageCaptionFollows.add(i);
        break;
      }
    }
  }

  // CSS 2.2 §8.3.1 vertical margins of adjoining in-flow blocks collapse.
  // `pendingBottom` is the previous block's margin-bottom (not yet consumed).
  // Reader fallbacks only participate when the author did NOT declare that side.
  final Map<int, List<DecoratedBlockGroup>> groupStarts =
      <int, List<DecoratedBlockGroup>>{};
  for (final DecoratedBlockGroup g in content.groups) {
    (groupStarts[g.firstBlock] ??= <DecoratedBlockGroup>[]).add(g);
  }
  for (final List<DecoratedBlockGroup> gs in groupStarts.values) {
    gs.sort((DecoratedBlockGroup a, DecoratedBlockGroup b) {
      final int byRange = (b.lastBlock - b.firstBlock).compareTo(
        a.lastBlock - a.firstBlock,
      );
      // Same range: the ancestor registered later has the larger id and must
      // open its outer frame before the descendant.
      return byRange != 0 ? byRange : b.id.compareTo(a.id);
    });
  }
  final List<_LayoutGroup> activeStack = <_LayoutGroup>[];
  final List<_LayoutGroup> finishedGroups = <_LayoutGroup>[];
  double pendingBottom = 0;

  List<({_LayoutGroup g, bool wasStarted})> snapshotGroups() =>
      <({_LayoutGroup g, bool wasStarted})>[
        for (final _LayoutGroup g in activeStack) (g: g, wasStarted: g.started),
      ];

  /// Space already promised to container bottom padding/borders and to positive
  /// margins that will be folded into enclosing boxes when they close. Text and
  /// images must fit above this reserve so a decorated box never grows into
  /// the bottom page margin just to paint its trailing decoration.
  double closingReserveFor(double pending) {
    if (activeStack.isEmpty) return 0;
    double reserve = math.max(0.0, pending);
    for (int i = 0; i < activeStack.length; i++) {
      final _LayoutGroup g = activeStack[i];
      reserve += g.bottomInset;
      if (i < activeStack.length - 1) {
        reserve += math.max(0.0, g.marginBottom);
      }
    }
    return reserve;
  }

  /// Remaining usable height, excluding reserved closing decoration.
  double remaining() =>
      math.max(0.0, contentH - cursor - closingReserveFor(pendingBottom));

  void finishGroupChild(_LayoutGroup g, int idx) {
    if (idx != g.meta.lastBlock) return;
    if (pendingBottom != 0) {
      double trailing = pendingBottom;
      if (trailing > 0) {
        final double room = math.max(0.0, contentH - cursor - g.bottomInset);
        if (trailing > room) trailing = room;
      }
      cursor += trailing;
      if (cursor < 0) cursor = 0;
    }
    cursor += g.bottomInset;
    // Defensive guard for rounding and a single oversized inset: the painted
    // box must never use the bottom margin as extra box height.
    if (cursor > contentH) cursor = contentH;
    if (cursor < g.top) cursor = g.top;
    g.segments.add((page: g.page, top: g.top, bottom: cursor));
    finishedGroups.add(g);
    activeStack.remove(g);
    pendingBottom = g.marginBottom;
  }

  void trackImageInsideGroup(
    List<({_LayoutGroup g, bool wasStarted})> during,
    int idx,
  ) {
    for (final ({_LayoutGroup g, bool wasStarted}) e in during.reversed) {
      final _LayoutGroup g = e.g;
      if (!e.wasStarted) {
        g.started = true;
        if (pages.length > g.page) {
          // The opening image moved as a whole to a fresh page before placement.
          g.page = pages.length;
          g.top = 0;
        }
      } else {
        while (g.page < pages.length) {
          g.segments.add((page: g.page, top: g.top, bottom: contentH));
          g.page++;
          g.top = 0;
        }
      }
      finishGroupChild(g, idx);
    }
  }

  void trackFlowInsideGroup(
    List<({_LayoutGroup g, bool wasStarted})> during,
    int idx,
  ) {
    for (final ({_LayoutGroup g, bool wasStarted}) e in during.reversed) {
      final _LayoutGroup g = e.g;
      if (!e.wasStarted) {
        g.started = true;
        if (pages.length > g.page) {
          if (blockPages[idx] == g.page) {
            g.segments.add((page: g.page, top: g.top, bottom: contentH));
            for (int p = g.page + 1; p < pages.length; p++) {
              g.segments.add((page: p, top: 0, bottom: contentH));
            }
          }
          g.page = pages.length;
          g.top = 0;
        }
      } else {
        while (g.page < pages.length) {
          g.segments.add((page: g.page, top: g.top, bottom: contentH));
          g.page++;
          g.top = 0;
        }
      }
      finishGroupChild(g, idx);
    }
  }

  for (var blockIndex = 0; blockIndex < content.blocks.length; blockIndex++) {
    // A chapter can take seconds. Let input/frames run between complete
    // blocks without changing the pagination state or publishing partial pages.
    if (uiSlice != null && uiSlice.elapsedMilliseconds >= 12) {
      await Future<void>.delayed(Duration.zero);
      uiSlice.reset();
    }
    final block = content.blocks[blockIndex];
    // Open every container whose first child starts here, outer boxes first.
    for (final DecoratedBlockGroup startingMeta
        in groupStarts[blockIndex] ?? const <DecoratedBlockGroup>[]) {
      final _LayoutGroup? parent = activeStack.isEmpty
          ? null
          : activeStack.last;
      final _LayoutGroup g = _makeLayoutGroup(
        startingMeta,
        typo,
        parent?.contentWidth ?? contentW,
      );
      if (parent != null) {
        g.boxX += parent.contentLeft;
        g.contentLeft += parent.contentLeft;
      }
      final double collapsed = _collapseVerticalMargins(
        pendingBottom,
        g.marginTop,
      );
      if (collapsed != 0) cursor += collapsed;
      if (cursor < 0) cursor = 0;
      g.page = pages.length;
      g.top = cursor;
      cursor += g.topInset;
      pendingBottom = 0;
      activeStack.add(g);
    }
    final _LayoutGroup? frame = activeStack.isEmpty ? null : activeStack.last;
    final CssBox? bx = block.box;
    final double blockContentW = _contentWidthAfterMarginRight(
      bx,
      frame?.contentWidth ?? contentW,
      typo.bodySize,
    );
    if (block.anchorId != null) {
      anchorOrder.add(block.anchorId!);
      waitingAnchors.add(block.anchorId!);
    }
    // 锚点那一段的可辨认文字。锚点自己那一个块常常是空的（整块只有一个
    // `<a id=...>`），这时往后借第一段有字的块 —— 读者点目录想看到的正是那段文字。
    if (waitingAnchors.isNotEmpty) {
      final t = normalizeHeadingText(block.plainText);
      if (t.isNotEmpty) {
        for (final a in waitingAnchors) {
          anchorTexts[a] = t;
        }
        waitingAnchors.clear();
      }
    }
    if (block.kind == BlockKind.heading) {
      final t = normalizeHeadingText(block.plainText);
      if (t.isNotEmpty && !headingTexts.contains(t)) headingTexts.add(t);
    }

    // 作者说「这一块从新的一页开始」（`page-break-before: always`）。
    // 只在当前页已经有东西时才换 —— 页刚开头再换会凭空多出一张空白页。
    // [EbookTypo.honorPageBreak] 是读者的开关：关掉时这条声明等于没写过，
    // 正文顺着往下流（一章里被拆成好几个半页的碎节就是这么来的）。
    if (typo.honorPageBreak && block.pageBreakBefore && items.isNotEmpty)
      newPage();
    // **图前图注保护：整组预估**（用户 2026-11-27：「图前图注保护做了」）。
    //
    // `reserve` 只能给「图之后」的块留空间。图注在图**前面**时（《福格行为模型》
    // 的 `<div class="table_img"><p class="biaoti">表3-1…</p><img/></div>`），
    // 那段文字已经排完了，图放不下只能自己翻页 ⟹ 表题留在上一页、图跑到下一页。
    //
    // 解法：在**组的第一个块**排版之前，把整组（图 + 图注）总高算出来；
    // 「一页放得下、当前页放不下」⟹ 整组翻到新页。只对**含图**的组做
    //（纯文本组没有「图注」概念，做了只会白翻页）。
    if (typo.imageShrinkToFit) {
      final int? gid = block.figureGroupId;
      final bool isGroupStart =
          gid != null &&
          (blockIndex == 0 ||
              content.blocks[blockIndex - 1].figureGroupId != gid);
      if (isGroupStart) {
        double groupH = 0;
        bool hasImage = false;
        for (
          int k = blockIndex;
          k < content.blocks.length && content.blocks[k].figureGroupId == gid;
          k++
        ) {
          final Block b = content.blocks[k];
          final double groupContentW = _contentWidthAfterMarginRight(
            b.box,
            contentW,
            typo.bodySize,
          );
          if (b.kind == BlockKind.image) {
            final String? p = b.imageSrc;
            if (p == null) continue;
            final (double, double)? n2 = sizeLoader != null
                ? await sizeLoader(p)
                : null;
            if (n2 == null) {
              groupH += typo.bodySize * 2.6; // 与「图片未能显示」占位块同高
              continue;
            }
            hasImage = true;
            groupH += imageBoxSize(
              block: b,
              contentW: groupContentW,
              contentH: contentH,
              typo: typo,
              nat: n2,
            ).h;
            groupH += typo.bodySize * typo.paragraphGap;
          } else {
            groupH += _estimateTextHeight(b, groupContentW, typo);
          }
        }
        if (hasImage &&
            groupH > 0 &&
            groupH <= contentH &&
            groupH > remaining()) {
          newPage();
          Log.instance.info(
            'font',
            'GROUP-FLIP idx=' +
                blockIndex.toString() +
                ' gid=' +
                gid.toString() +
                ' groupH=' +
                groupH.toStringAsFixed(1) +
                ' rem=' +
                remaining().toStringAsFixed(1) +
                ' contentH=' +
                contentH.toStringAsFixed(1),
          );
        }
      }
    }

    final bool isTextBlock =
        block.kind == BlockKind.heading ||
        block.kind == BlockKind.paragraph ||
        block.kind == BlockKind.listItem ||
        block.kind == BlockKind.quote ||
        block.kind == BlockKind.pre;
    final _BlockSpec? textSpec = isTextBlock ? _specFor(block, typo) : null;
    final double em = textSpec?.size ?? _resolvedFontSize(block, typo);
    // Author-declared margins (including explicit zero) win per side; otherwise
    // the reader's typographic spacing is the fallback margin.
    final double frameW = frame?.contentWidth ?? contentW;
    final double marginTop = bx?.marginTop != null
        ? _boxLength(
            bx!.marginTop,
            em: em,
            rem: typo.bodySize,
            percentBasis: frameW,
            allowNegative: true,
          )
        : (textSpec?.gapTop ?? 0);
    final double marginBottom = bx?.marginBottom != null
        ? _boxLength(
            bx!.marginBottom,
            em: em,
            rem: typo.bodySize,
            percentBasis: frameW,
            allowNegative: true,
          )
        : (textSpec?.gapBottom ?? 0);
    final double collapsed = _collapseVerticalMargins(pendingBottom, marginTop);
    if (collapsed != 0) cursor += collapsed;
    if (cursor < 0) cursor = 0;
    // Only text blocks participate in content-edge padding/border geometry here;
    // non-text page items have their own intrinsic sizing paths.
    final ({double top, double bottom, double left, double right}) insets =
        isTextBlock
        ? _textBlockInsets(block, typo, textSpec!, containingWidth: frameW)
        : (top: 0.0, bottom: 0.0, left: 0.0, right: 0.0);
    pendingBottom = marginBottom;

    blockPages[blockIndex] = pages.length;
    // 块的页内纵向起点 = 内容顶（含自身 border/padding 之后），跳转落到首行。
    blockTops[blockIndex] = cursor + insets.top;
    cursor += insets.top;
    // Keep trailing padding/border of this text box and enclosing boxes inside
    // the content rectangle; the reserve is whitespace, not content.
    final double flowH = math.max(
      1.0,
      contentH - closingReserveFor(pendingBottom) - insets.bottom,
    );

    switch (block.kind) {
      case BlockKind.pageBreak:
        // 读者把「按书里的分页符分页」关掉时，这条声明就等于没写过 ——
        // 整块跳过，连一个空页都不留。
        if (typo.honorPageBreak) newPage();
        continue;

      case BlockKind.hr:
        final gap = typo.bodySize * typo.ruleGap;
        if (remaining() < gap * 2) newPage();
        cursor += gap * 0.6;
        items.add(
          RuleItem(
            x: blockContentW * 0.28,
            y: cursor,
            width: blockContentW * 0.44,
            height: 1,
            color: colors.rule,
          ),
        );
        cursor += gap * 0.6;
        continue;

      case BlockKind.table:
        final TableData? rawGrid = block.table;
        if (rawGrid == null) continue;
        final (TableData grid, Map<String, ui.Image> tableImages) =
            await _expandTableInlineImages(rawGrid, imageLoader, typo);
        // 正文表格先在宽纸上计算共享列宽，再等比缩到当前正文列宽。
        // 这样 8-11 列不会因直接塞进约336pt而把字号压到下限、撕开长英文词；
        // 双击放大镜则复用最终缩小后的真实页几何。
        final TableBorderSpacing sp = resolveTableBorderSpacing(
          raw: grid.borderSpacing,
          borderCollapse: grid.borderCollapse,
          fontSize: typo.bodySize,
        );
        final bool spacingActive =
            sp.isActive &&
            grid.columnCount > 0 &&
            kTableStandaloneWidth - sp.horizontal * (grid.columnCount + 1) > 0;
        Rect? wideBounds;
        final LaidOutPage wide = layoutTableStandalone(
          table: grid,
          inlineImages: tableImages,
          typo: typo,
          colors: colors,
          blockIndex: blockIndex,
          borderColor: block.box?.borderColorArgb == null
              ? null
              : ui.Color(block.box!.borderColorArgb!),
          borderWidth: _borderLenPt(block.box?.borderWidth, typo.bodySize),
          onTableBounds: (Rect r) {
            wideBounds = r;
          },
        );
        if (wide.items.isEmpty) continue;
        // 整表缩到正文宽（宽度方向也缩 —— 这里缩的是「宽纸 → 正文宽」这一步，
        // 不是上一版那种「缩完还留白」）。
        // 缩放比按**表格实际宽度**算，不是纸宽（wide.size.width 是 900 的纸，
        // 表可能居中且更窄）。用纸宽算会把窄表放大到溢出（实测 161 vs 125）。
        double tableRight = 0;
        for (final PageItem it in wide.items) {
          final double w = switch (it) {
            TextItem t => t.x + t.availW,
            RuleItem r => r.x + r.width,
            ImageItem i => i.x + i.width,
            MissingImageItem m => m.x + m.width,
            VectorArtItem v => v.x + v.width,
            TableItem t => t.x + t.width,
            CellBackgroundItem c => c.x + c.width,
          };
          if (w > tableRight) tableRight = w;
        }
        // For active separate spacing the table's outer box (including the
        // trailing outer gap) defines the fitted width; zero-spacing tables
        // keep the historical item-derived right edge exactly.
        final Rect? wideBounds0 = wideBounds;
        if (spacingActive && wideBounds0 != null && wideBounds0.right > 0) {
          tableRight = wideBounds0.right;
        }
        final double kx = tableRight > 0 ? blockContentW / tableRight : 1.0;
        if (cursor > 0 && cursor + wide.size.height * kx > flowH + 0.01) {
          newPage();
          cursor = 0;
        }
        // 缩放后重排一次再量实际高度：缩窄可用宽会让字折更多行，高度不是线性的
        // （实测线性估计差 12pt）。按实测高度再压一档，最多两轮。
        List<PageItem> laid = <PageItem>[
          for (final PageItem it in wide.items) _scaledItem(it, kx, 0),
        ];
        double usedK = kx;
        double usedH = _bottomOf(laid);
        for (var iter = 0; iter < 4; iter++) {
          final double room = flowH - cursor;
          if (usedH <= room + 0.01) break;
          final double fix = (room / usedH) * 0.985;
          laid = <PageItem>[
            for (final PageItem it in laid) _scaledItem(it, fix, 0),
          ];
          usedK *= fix;
          usedH = _bottomOf(laid);
        }
        // **TableItem 只记表格的真实范围**，不是整页宽。
        //
        // 用户 2026-11-08：「你画的那些框都被一个隐形的大表格占着，我强制
        // 关闭软件的时候看到了」—— 以前这里写 width: contentW、x: 0，
        // 于是 TableItem 覆盖整页宽，把整片区域都占了（命中测试、双击放大、
        // 高亮命中全被它吃掉）。
        // 现在按 laid 里条目的实际包围盒算。
        double tblLeft = double.infinity;
        double tblTop = double.infinity;
        double tblRight = double.negativeInfinity;
        double tblBottom = double.negativeInfinity;
        for (final PageItem it in laid) {
          final Rect? bounds = switch (it) {
            TextItem t => Rect.fromLTWH(t.x, t.y, t.availW, t.height),
            RuleItem r => Rect.fromLTWH(r.x, r.y, r.width, r.height),
            CellBackgroundItem c => Rect.fromLTWH(c.x, c.y, c.width, c.height),
            _ => null,
          };
          if (bounds == null) continue;
          tblLeft = math.min(tblLeft, bounds.left);
          tblTop = math.min(tblTop, bounds.top);
          tblRight = math.max(tblRight, bounds.right);
          tblBottom = math.max(tblBottom, bounds.bottom);
        }
        // **先记下 TableItem 的下标**（用户 2026-11-20：「你他妈那几个 table
        // 标签跳转就是糊弄人假的。你怎么索引的啊？」）。
        //
        // 早先锚点写的是 `itemIndex: items.length - 1` —— 那是**最后一个** item
        //（表格内容的最后一个 TextItem），不是 TableItem。
        // 日志实证：`dbg=MARK p=16 item=2 ch=0 iy=258.3` —— `item=2` 是 TextItem，
        // 于是 `lineTopInItem` 按「行」算，落点偏 7.8pt。
        if (spacingActive && wideBounds != null) {
          // Include all outer gaps in the table hit/popup geometry, scaled by
          // the actual cumulative shrink that was applied to the laid items.
          tblLeft = wideBounds!.left * usedK;
          tblTop = wideBounds!.top * usedK;
          tblRight = wideBounds!.right * usedK;
          tblBottom = wideBounds!.bottom * usedK;
        }
        final int tableItemIndex = items.length;
        final bool hasTableBounds =
            tblLeft.isFinite &&
            tblTop.isFinite &&
            tblRight.isFinite &&
            tblBottom.isFinite &&
            tblRight > tblLeft &&
            tblBottom > tblTop;
        items.add(
          TableItem(
            x: hasTableBounds ? tblLeft : 0,
            y: cursor + (hasTableBounds ? tblTop : 0),
            width: hasTableBounds ? tblRight - tblLeft : blockContentW,
            height: hasTableBounds ? tblBottom - tblTop : usedH,
            table: grid,
            tableId: tableSeq++,
            blockIndex: blockIndex,
            shrink: kx,
          ),
        );
        for (final PageItem it in laid) {
          final PageItem shifted = _shiftItem(it, cursor);
          final int itemIndex = items.length;
          items.add(shifted);
          if (shifted is TextItem &&
              shifted.blockIndex == blockIndex &&
              shifted.blockCharOffset != null) {
            (blockFragments[blockIndex] ??=
                    <({int page, int start, int itemIndex})>[])
                .add((
                  page: pages.length,
                  start: shifted.blockCharOffset!,
                  itemIndex: itemIndex,
                ));
          }
        }
        // **表格块级锚点直接写 `anchorRecords`**（用户 2026-11-20：「table 2.4
        // 那一页有仨，中间那个是真正的 table2.4」）。
        //
        // 表格块没有 runs，`_reportAnchors` 找不到它；而 `onAnchor` 是
        // `_placeText` 的参数，这一支拿不到 ⟹ 直接写 `anchorRecords`
        //（它是 `layoutChapter` 的局部变量，这里在作用域内）。
        //
        // `ch = 0`：块内第 0 个字符 = 块起点。`itemIndex` 取刚加的 `TableItem`。
        final String? tblAnchor = block.anchorId;
        if (tblAnchor != null && tblAnchor.isNotEmpty) {
          anchorRecords[tblAnchor] = (
            page: pages.length - 1,
            // **指向 TableItem 本身**，不是表格内容的最后一个 item。
            itemIndex: tableItemIndex,
            ch: 0,
          );
        }
        cursor += usedH + typo.bodySize * 0.55;
        continue;

      case BlockKind.vector:
        // 矢量插图：交给极小光栅器试着画。画得出来就画（中文书里的章节装饰、
        // 简笔小图、流程图大多是 `rect`/`line`/`path`）；画不出来才落占位块 ——
        // 绝不能静默消失。
        final doc = parseSvg(block.vectorSvg ?? '');
        if (doc == null || !doc.isDrawable) {
          final vh = typo.bodySize * 2.6;
          if (remaining() < vh) newPage();
          items.add(
            MissingImageItem(
              x: 0,
              y: cursor,
              width: blockContentW,
              height: vh,
              label: (block.imageAlt?.isNotEmpty ?? false)
                  ? '矢量插图未能显示 · ${block.imageAlt}'
                  : '矢量插图未能显示',
              color: colors.rule,
              textColor: colors.muted,
              fontSize: typo.bodySize * 0.78,
            ),
          );
          cursor += vh + typo.bodySize * typo.paragraphGap;
          continue;
        }
        // 用户单位按 CSS px 口径换算（和位图同一条规则），之后同样只缩不放。
        var vw = doc.width * kCssPxToPt;
        var vh2 = doc.height * kCssPxToPt;
        final declaredV = _declaredWidth(
          block.imageWidthSpec,
          blockContentW,
          typo.bodySize,
        );
        if (declaredV != null) {
          vh2 *= declaredV / vw;
          vw = declaredV;
        }
        final vCap = vh2 >= vw ? flowH * 0.98 : flowH * typo.imageMaxHeight;
        final vScale = _fitScale(vw, vh2, blockContentW, vCap);
        vw *= vScale;
        vh2 *= vScale;
        if (vh2 > remaining() && vh2 <= flowH) newPage();
        items.add(
          VectorArtItem(
            x: _alignedImageX(block.align, blockContentW, vw),
            y: cursor,
            doc: doc,
            width: vw,
            height: vh2,
          ),
        );
        cursor += vh2 + typo.bodySize * typo.paragraphGap;
        continue;

      case BlockKind.geometryScene:
        final GeometryScene? scene = block.geometryScene;
        if (scene == null) continue;
        final double em = typo.bodySize;
        double gl(String? s, double basis) => _boxLength(
          s,
          em: em,
          rem: typo.bodySize,
          percentBasis: basis,
          allowNegative: true,
        );
        double gw(GeometrySceneNode n, double basis) => _boxLength(
          n.box?.width,
          em: em,
          rem: typo.bodySize,
          percentBasis: basis,
        );
        double gh(GeometrySceneNode n, double basis) => _boxLength(
          n.box?.height,
          em: em,
          rem: typo.bodySize,
          percentBasis: basis,
        );
        final double rW = gw(scene.root, blockContentW);
        final double rH = gh(scene.root, flowH);
        if (rW <= 0 || rH <= 0 || rW > blockContentW + 0.1 || rH > flowH + 0.1)
          continue;
        final CssBox? rb = scene.root.box;
        final bool autoL = rb?.marginLeft == 'auto',
            autoR = rb?.marginRight == 'auto';
        final double rootX = autoL && autoR
            ? (blockContentW - rW) / 2
            : gl(rb?.marginLeft, blockContentW);
        final double mt = gl(rb?.marginTop, blockContentW);
        final double mb = gl(rb?.marginBottom, blockContentW);
        final double outerH = mt + rH + mb;
        if (cursor > 0 && outerH > remaining() && outerH <= flowH) newPage();
        final double rootY = cursor + mt;
        final List<
          ({GeometrySceneNode n, double x, double y, double w, double h})
        >
        shapes =
            <({GeometrySceneNode n, double x, double y, double w, double h})>[];
        void place(
          GeometrySceneNode n,
          double x,
          double y,
          double w,
          double h,
          bool isRoot,
        ) {
          shapes.add((n: n, x: x, y: y, w: w, h: h));
          final CssBox? b = n.box;
          double flowY = 0;
          for (final GeometrySceneNode c in n.children) {
            final CssBox? cb = c.box;
            final double cw = gw(c, w);
            final double ch = gh(c, h);
            if (cw <= 0 || ch <= 0) continue;
            double cx, cy;
            if (c.decl.position == 'absolute') {
              cx = x + gl(c.decl.insetLeft, w);
              cy = y + gl(c.decl.insetTop, h);
            } else {
              cx = x + gl(cb?.marginLeft, w);
              cy = y + flowY + gl(cb?.marginTop, w);
              flowY = cy + ch - y;
              if (c.decl.position == 'relative') {
                cx += gl(c.decl.insetLeft, w);
                cy += gl(c.decl.insetTop, h);
              }
            }
            place(c, cx, cy, cw, ch, false);
          }
        }
        place(scene.root, rootX, rootY, rW, rH, true);
        final int sceneId = identityHashCode(scene);
        final double sceneCx = rootX + rW / 2, sceneCy = rootY + rH / 2;
        for (final s in shapes) {
          final CssBox? b = s.n.box;
          final _CornerRadii rr = _normalizedCornerRadii(
            b,
            em: em,
            rem: typo.bodySize,
            width: s.w,
            height: s.h,
          );
          items.add(
            CellBackgroundItem(
              x: s.x,
              y: s.y,
              width: s.w,
              height: s.h,
              argb: s.n.decl.bgArgb,
              radiusTopLeftX: rr.tlX,
              radiusTopLeftY: rr.tlY,
              radiusTopRightX: rr.trX,
              radiusTopRightY: rr.trY,
              radiusBottomRightX: rr.brX,
              radiusBottomRightY: rr.brY,
              radiusBottomLeftX: rr.blX,
              radiusBottomLeftY: rr.blY,
              boxShadow: b?.boxShadow,
              fontSize: em,
              remSize: typo.bodySize,
              sceneId: sceneId,
              sceneCenterX: sceneCx,
              sceneCenterY: sceneCy,
              sceneFromDegrees: scene.timeline.fromDegrees,
              sceneToDegrees: scene.timeline.toDegrees,
              sceneDurationMs: (scene.durationSeconds * 1000).round(),
            ),
          );
        }
        cursor = rootY + rH + mb;
        continue;

      case BlockKind.backgroundBox:
        final CssBox? box = block.box;
        final String? bgPath = block.backgroundImagePath;
        final double declaredW = _boxLength(
          box?.width,
          em: em,
          rem: typo.bodySize,
          percentBasis: frameW,
        );
        final double declaredH = _boxLength(
          box?.height,
          em: em,
          rem: typo.bodySize,
          percentBasis: flowH,
        );
        if (declaredW <= 0 ||
            declaredH <= 0 ||
            (bgPath == null &&
                block.bgArgb == null &&
                box?.hasBorder != true &&
                box?.hasOutline != true &&
                (box?.boxShadow == null || box?.boxShadow == 'none')))
          continue;
        final double borderL = _visibleBorderWidth(box!.borderLeft, em);
        final double borderR = _visibleBorderWidth(box.borderRight, em);
        final double borderT = _visibleBorderWidth(box.borderTop, em);
        final double borderB = _visibleBorderWidth(box.borderBottom, em);
        final double pLeft = _boxLength(
          box.paddingLeft,
          em: em,
          rem: typo.bodySize,
          percentBasis: frameW,
        );
        final double pRight = _boxLength(
          box.paddingRight,
          em: em,
          rem: typo.bodySize,
          percentBasis: frameW,
        );
        final double pTop = _boxLength(
          box.paddingTop,
          em: em,
          rem: typo.bodySize,
          percentBasis: flowH,
        );
        final double pBottom = _boxLength(
          box.paddingBottom,
          em: em,
          rem: typo.bodySize,
          percentBasis: flowH,
        );
        final double bl = borderL + pLeft;
        final double br = borderR + pRight;
        final double bt = borderT + pTop;
        final double bb = borderB + pBottom;
        final double outerW = declaredW + bl + br;
        final double outerH = declaredH + bt + bb;
        if (!outerW.isFinite || !outerH.isFinite) continue;
        BlockBorderSide? borderSide(CssBorderSide? s) {
          final double w = _visibleBorderWidth(s, em);
          if (w <= 0) return null;
          return BlockBorderSide(
            width: w,
            style: (s?.style ?? 'solid').toLowerCase(),
            color: s?.colorArgb != null
                ? ui.Color(s!.colorArgb!)
                : (colors.rule ?? const ui.Color(0xFF999999)),
          );
        }
        (double, double, double, double) fixedClip(String c) =>
            c == 'content-box'
            ? (bl, br, bt, bb)
            : c == 'padding-box'
            ? (borderL, borderR, borderT, borderB)
            : (0.0, 0.0, 0.0, 0.0);
        (double, double, double, double) fixedArea(String o) =>
            o == 'border-box'
            ? (0.0, 0.0, 0.0, 0.0)
            : o == 'content-box'
            ? (bl, br, bt, bb)
            : (borderL, borderR, borderT, borderB);
        final List<String> layerSpecs = _backgroundSpecs(bgPath);
        final List<BackgroundLayer> bgLayers = <BackgroundLayer>[];
        for (int li = 0; li < layerSpecs.length; li++) {
          final String spec = layerSpecs[li];
          final bool grad = _isGradientSpec(spec);
          ui.Image? layerImage;
          if (!grad) {
            try {
              layerImage = await imageLoader(spec);
            } catch (_) {
              layerImage = null;
            }
          }
          final (double, double, double, double) ci = fixedClip(
            _backgroundLayerProperty(block.backgroundClip, li, 'border-box'),
          );
          final (double, double, double, double) ai = fixedArea(
            _backgroundLayerProperty(block.backgroundOrigin, li, 'padding-box'),
          );
          bgLayers.add(
            BackgroundLayer(
              image: layerImage,
              gradient: grad ? spec : null,
              repeat: _backgroundLayerProperty(
                block.backgroundRepeat,
                li,
                'repeat',
              ),
              position: _backgroundLayerProperty(
                block.backgroundPosition,
                li,
                'left top',
              ),
              size: _backgroundLayerProperty(
                block.backgroundSize,
                li,
                'auto auto',
              ),
              areaLeft: ai.$1,
              areaRight: ai.$2,
              areaTop: ai.$3,
              areaBottom: ai.$4,
              clipLeft: ci.$1,
              clipRight: ci.$2,
              clipTop: ci.$3,
              clipBottom: ci.$4,
            ),
          );
        }
        final BackgroundLayer? firstLayer = bgLayers.isEmpty
            ? null
            : bgLayers.first;
        final (double, double, double, double) colorCi = fixedClip(
          _backgroundLayerProperty(block.backgroundClip, 0, 'border-box'),
        );
        final (double, double, double, double) firstAi = fixedArea(
          _backgroundLayerProperty(block.backgroundOrigin, 0, 'padding-box'),
        );
        final double clipL = colorCi.$1, clipR = colorCi.$2;
        final double clipT = colorCi.$3;
        final double clipB = colorCi.$4;
        final double areaL = firstAi.$1;
        final double areaR = firstAi.$2;
        final double areaT = firstAi.$3;
        final double areaB = firstAi.$4;
        final ui.Image? bgImage = firstLayer?.image;
        final String? firstGradient = firstLayer?.gradient;
        final String? firstRepeat = firstLayer?.repeat;
        final String? firstPosition = firstLayer?.position;
        final String? firstSize = firstLayer?.size;
        final bool autoCenter =
            box.marginLeft?.trim().toLowerCase() == 'auto' &&
            box.marginRight?.trim().toLowerCase() == 'auto';
        final double xLeft = frame?.contentLeft ?? 0;
        final double x = autoCenter
            ? xLeft + math.max(0, (blockContentW - outerW) / 2)
            : xLeft +
                  _boxLength(
                    box.marginLeft,
                    em: em,
                    rem: typo.bodySize,
                    percentBasis: frameW,
                    allowNegative: true,
                  );
        if (outerH > remaining() && outerH <= flowH && cursor > 0) {
          newPage();
        }
        (double, double) radiusOf(String? spec) {
          if (spec == null) return (0, 0);
          final List<String> t = spec.split(' ');
          double len(String s, double basis) =>
              _boxLength(s, em: em, rem: typo.bodySize, percentBasis: basis);
          final double rx = len(t[0], outerW);
          final double ry = len(t.length > 1 ? t[1] : t[0], outerH);
          return (rx.isFinite && ry.isFinite && rx >= 0 && ry >= 0)
              ? (rx, ry)
              : (0, 0);
        }
        final (double, double) rTL = radiusOf(box.borderTopLeftRadius);
        final (double, double) rTR = radiusOf(box.borderTopRightRadius);
        final (double, double) rBR = radiusOf(box.borderBottomRightRadius);
        final (double, double) rBL = radiusOf(box.borderBottomLeftRadius);
        double rf = 1;
        double fit(double sum, double extent) =>
            sum > extent && sum > 0 ? extent / sum : 1;
        rf = math.min(rf, fit(rTL.$1 + rTR.$1, outerW));
        rf = math.min(rf, fit(rBL.$1 + rBR.$1, outerW));
        rf = math.min(rf, fit(rTL.$2 + rBL.$2, outerH));
        rf = math.min(rf, fit(rTR.$2 + rBR.$2, outerH));
        final double outlineOffsetPt = _boxLength(
          box.outlineOffset,
          em: em,
          rem: typo.bodySize,
          percentBasis: outerW,
          allowNegative: true,
        );
        BlockBorderSide? outlineSide(CssBorderSide? s) {
          if (s == null || s.isEmpty) return null;
          final double w = _visibleBorderWidth(s, em);
          final String style = (s.style ?? 'none').toLowerCase();
          if (w <= 0 || style == 'none' || style == 'hidden') return null;
          final ui.Color c = s.colorArgb != null
              ? ui.Color(s.colorArgb!)
              : (colors.rule ?? const ui.Color(0xFF999999));
          return BlockBorderSide(width: w, style: style, color: c);
        }
        items.add(
          CellBackgroundItem(
            x: x,
            y: cursor,
            width: outerW,
            height: outerH,
            argb: block.bgArgb,
            radiusTopLeftX: rTL.$1 * rf,
            radiusTopLeftY: rTL.$2 * rf,
            radiusTopRightX: rTR.$1 * rf,
            radiusTopRightY: rTR.$2 * rf,
            radiusBottomRightX: rBR.$1 * rf,
            radiusBottomRightY: rBR.$2 * rf,
            radiusBottomLeftX: rBL.$1 * rf,
            radiusBottomLeftY: rBL.$2 * rf,
            outline: outlineSide(box.outline),
            outlineOffset: outlineOffsetPt,
            boxShadow: box.boxShadow,
            opacity: block.opacity,
            fontSize: em,
            remSize: typo.bodySize,
            top: borderSide(box.borderTop),
            right: borderSide(box.borderRight),
            bottom: borderSide(box.borderBottom),
            left: borderSide(box.borderLeft),
            backgroundImage: bgImage,
            backgroundGradient: firstGradient,
            backgroundLayers: bgLayers.isEmpty
                ? null
                : List<BackgroundLayer>.unmodifiable(bgLayers),
            backgroundRepeat: firstRepeat,
            backgroundPosition: firstPosition,
            backgroundSize: firstSize,
            colorClipLeft: clipL,
            colorClipRight: clipR,
            colorClipTop: clipT,
            colorClipBottom: clipB,
            backgroundClipLeft: clipL,
            backgroundClipRight: clipR,
            backgroundClipTop: clipT,
            backgroundClipBottom: clipB,
            backgroundAreaLeft: areaL,
            backgroundAreaRight: areaR,
            backgroundAreaTop: areaT,
            backgroundAreaBottom: areaB,
          ),
        );
        blockPages[blockIndex] = pages.length;
        blockTops[blockIndex] = cursor;
        cursor += outerH;
        continue;

      case BlockKind.image:
        final List<({_LayoutGroup g, bool wasStarted})> imageGroups =
            snapshotGroups();
        final path = block.imageSrc;
        if (path == null) continue;
        // 实验田：排版期只读尺寸，不摊平像素（img 不再存在，下面两处
        // img.width/img.height 换成 natural 尺寸）。
        // 自然尺寸来源：sizeLoader（只读文件头）优先；
        // 没传就退回 imageLoader 全解码拿尺寸（旧行为，留给测试与逃生门）。
        final (double, double)? nat = sizeLoader != null
            ? await sizeLoader(path)
            : await imageLoader(path).then(
                (ui.Image? img) => img == null || img.width <= 0
                    ? null
                    : (img.width.toDouble(), img.height.toDouble()),
              );
        if (nat == null) {
          // 加载失败要留下痕迹：一个虚线框 + 一行说明。
          final phH = typo.bodySize * 2.6;
          if (phH > remaining() && phH <= flowH) newPage();
          items.add(
            MissingImageItem(
              x: frame?.contentLeft ?? 0,
              y: cursor,
              width: blockContentW,
              height: phH,
              label: (block.imageAlt?.isNotEmpty ?? false)
                  ? '图片未能显示 · ${block.imageAlt}'
                  : '图片未能显示',
              color: colors.rule,
              textColor: colors.muted,
              fontSize: typo.bodySize * 0.78,
            ),
          );
          cursor += phH + typo.bodySize * typo.paragraphGap;
          trackImageInsideGroup(imageGroups, blockIndex);
          continue;
        }
        // **尺寸计算走 `imageBoxSize`（唯一计算点）**：整组预估那边用的是同一个
        // 函数，规则不会漂。
        final ({double w, double h, bool pageLike, double? declared}) box =
            imageBoxSize(
              block: block,
              contentW: blockContentW,
              contentH: flowH,
              typo: typo,
              nat: nat,
            );
        double w = box.w;
        double h = box.h;
        final bool pageLike = box.pageLike;
        final double? declared = box.declared;
        // 装不下时：**先试「缩小塞进当前页」**（用户 2026-11-26 裁定）。
        //
        // 早先一律 `newPage()` ⟹ 图比剩余空间高 1pt 就整张推走 ⟹ 页尾留大片
        // 空白（82% 的图在页首 6 行之后就放不下，那页下面 80% 全空）。
        //
        // 现在的判据（**最多缩 30%**，不是按剩余空间比例）：
        //   · `rem >= h * 0.7` ⟹ 最多损失 30% 显示尺寸，缩进去；
        //   · 否则翻页（缩太多会糊，不如留白）。
        //
        // **绝不强制安排**：书里自己写了宽度（`declared`）、或这是整页型竖版图
        // （`pageLike`，扫描页/整页插图）⟹ 作者的意图优先，一律不缩，直接翻页。
        // 图片不切分 —— 切一半的图没有意义。
        final double rem = remaining();
        // **图 + 图注同组不拆页**：给图注预留一行高，装不下就整组翻页。
        //
        // 用户 2026-11-27：「图 + 紧随的图注块绑成一组一起翻当然是好」。
        // 判据只用 `figureGroupId`（EPUB3 `<figure>`/`<figcaption>` 规范内），
        // 书里没包 figure 的绑不上，也不猜。
        // 两条结构性判据，任一成立就算「有图注」：
        //   ① EPUB3 `<figure>` 组里有非空文本（`figureGroupId` 同组）；
        //   ② 图片块之后紧跟 heading 块（calibre/Sigil 转换书的写法）。
        // 三条判据任一成立即算「有图注」：
        //   ① EPUB3 `<figure>` 同组有文本；
        //   ② 图 + 文本同容器（解析层已把两者打上同一个 `figureGroupId`）；
        //   ③ 图片块之后紧跟短 heading（calibre/Sigil 把图注写在容器外面时）。
        // ①② 都体现在 `figureGroupId` 上，③ 走 `imageCaptionAfter`。
        final bool hasCaption =
            (block.figureGroupId != null &&
                figureGroupsWithCaption.contains(block.figureGroupId)) ||
            imageCaptionAfter.containsKey(blockIndex);
        // **按图注块的实际字号与字数精算预留高**（用户 2026-11-27：
        // 「失败看98页」 —— 上一版固定给 1.5 行 ≈ 36pt，而一行 h5 图注实际要
        // `gapTop(0.9×bodySize) + 字号×行高` ≈ 40pt ⟹ 差 4pt 就翻页）。
        double reserve = 0.0;
        if (typo.imageShrinkToFit && hasCaption) {
          final int? capIdx = imageCaptionAfter[blockIndex];
          if (capIdx != null) {
            final Block cap = content.blocks[capIdx];
            final int lv = cap.level.clamp(1, 6);
            final double capFont = typo.bodySize * typo.headingScale[lv - 1];
            final double gapTop = typo.bodySize * typo.headingGapTop;
            final int lines = math.max(
              1,
              (cap.plainText.length *
                      capFont /
                      _contentWidthAfterMarginRight(
                        cap.box,
                        contentW,
                        typo.bodySize,
                      ))
                  .ceil(),
            );
            reserve = gapTop + lines * capFont * typo.lineHeight;
          } else {
            // 判据①②（figure / 同容器）：不知道具体是哪块 ⟹ 按 2 行正文粗估。
            reserve = typo.bodySize * typo.lineHeight * 2;
          }
        }
        // **reserve 不能把「图 + 图注」顶过一整页**（用户 2026-11-27 截图实证：
        // 页 100 整页空白、图 3-2 落到页 101）。
        //
        // 根因：竖版整页图 `h = contentH * 0.98`，再加一行 reserve ⟹
        // `h + reserve > contentH` ⟹ `newPage()` 之后**仍然放不下** ⟹ 又翻一页 ⟹
        // 一张图吃掉两页（一页空白 + 一页图）。
        final double maxReserve = flowH - h;
        if (maxReserve <= 0) {
          reserve = 0; // 图本身就占满一页 ⟹ 没空间给图注预留
        } else if (reserve > maxReserve) {
          reserve = maxReserve;
        }
        final double avail = rem - reserve;
        // **探针**：图片排版的关键量（判断「空页」到底是谁翻出来的）。
        Log.instance.info(
          'font',
          'IMG-LAYOUT idx=' +
              blockIndex.toString() +
              ' h=' +
              h.toStringAsFixed(1) +
              ' w=' +
              w.toStringAsFixed(1) +
              ' rem=' +
              rem.toStringAsFixed(1) +
              ' reserve=' +
              reserve.toStringAsFixed(1) +
              ' avail=' +
              avail.toStringAsFixed(1) +
              ' contentH=' +
              flowH.toStringAsFixed(1) +
              ' gid=' +
              (block.figureGroupId?.toString() ?? '-') +
              ' cap=' +
              (hasCaption ? 'Y' : 'N') +
              ' lv=' +
              (imageCaptionAfter[blockIndex] == null
                  ? '-'
                  : content.blocks[imageCaptionAfter[blockIndex]!].level
                        .toString()),
        );
        if (h > avail && h <= flowH) {
          final bool selfDeclared = declared != null || pageLike;
          // 阈值由用户填（默认最多缩 30%）：`avail >= h × (1 - pct%)`。
          final double maxShrink =
              typo.imageShrinkMaxPercent.clamp(0, 60) / 100.0;
          final bool canShrink =
              typo.imageShrinkToFit &&
              !selfDeclared &&
              avail > 0 &&
              avail >= h * (1.0 - maxShrink);
          if (canShrink) {
            final double s2 = avail / h;
            w *= s2;
            h *= s2;
          } else {
            newPage();
          }
        }
        items.add(
          ImageItem(
            x:
                _alignedImageX(block.align, blockContentW, w) +
                (frame?.contentLeft ?? 0),
            y: cursor,
            path: path,
            naturalWidth: nat.$1,
            naturalHeight: nat.$2,
            width: w,
            height: h,
            boxShadow: block.box?.boxShadow,
          ),
        );
        cursor += h + typo.bodySize * typo.paragraphGap;
        trackImageInsideGroup(imageGroups, blockIndex);
        // **整页图独占一页**（用户 2026-11-27：「这个图片本身不就是一章开头应该
        // 独占一页的吗？」）。
        //
        // 现象：章节扉页那类「几乎占满一整页」的图，排完后下面还剩几十点，
        // 于是下一段正文的第一行挤在图下面（截图里「没有提示，」就挂在 TINY
        // HABITS 扉页图底下）。
        //
        // 判据用高度而不是识别「扉页」：图已经吃掉 ≥ 90% 正文区 ⟹ 这张纸就是
        // 给它一个人的，剩余空间直接作废。**不额外 newPage**（否则最后一张图
        // 后面会凭空多一张白页），只是把 cursor 推到页底，下一块自然起新页。
        // **后面还有图注就不许推**（否则图注必被踢到下一页 —— 用户 2026-11-27
        // 指出的正是这一点）。有图注时交给上面的 `reserve` 处理：装不下就整张
        // 翻到新页，图和图注一起走。
        if (h >= flowH * 0.9 &&
            !imageCaptionFollows.contains(blockIndex) &&
            frame == null) {
          cursor = contentH;
        }
        continue;

      case BlockKind.heading:
      case BlockKind.paragraph:
      case BlockKind.listItem:
      case BlockKind.quote:
      case BlockKind.pre:
        final List<({_LayoutGroup g, bool wasStarted})> textGroups =
            snapshotGroups();
        double freshTop = insets.top;
        for (int i = activeStack.length - 1; i >= 0; i--) {
          if (activeStack[i].started) break;
          freshTop += activeStack[i].topInset;
        }
        cursor = await _placeText(
          block: block,
          blockIndex: blockIndex,
          items: items,
          links: links,
          cursor: cursor,
          // _placeText's contentW is the available outer width; indent shifts
          // both x and available width. Add the container content offset back
          // so children fill contentWidth - their own margins exactly.
          contentW: blockContentW + (frame?.contentLeft ?? 0),
          contentH: flowH,
          freshPageTop: freshTop,
          textIndentBasisW: frameW,
          typo: typo,
          colors: colors,
          // **整段左缩进 = list/quote 的层级缩进 + 书里写的 `margin-left`**
          // （用户 2026-11-27：「段落缩进没有」）。
          //
          // `text-indent`（首行缩进）是另一个量，在 `_placeText` 内部按
          // `block.indentSpec` 单独算，两者叠加而非互相覆盖。
          // 这里只传整段左缩进；首行缩进单独走 firstLineDefault / text-indent，
          // 绝不混进块盒子的 x 与宽度。
          indent:
              (_declaredIndent(block.marginLeftSpec, frameW, em) ?? 0) +
              (frame?.contentLeft ?? 0),
          firstLineDefault: firstLineDefault,
          newPage: newPage,
          remaining: remaining,
          pageIndex: () => pages.length,
          // 段落被切开跨页时，真正的首页由 _placeText 内部回调告知。
          // **blockTops 必须跟着作废**：它记的是「块在原来那一页的 y」，
          // 页号一换，那个 y 就属于上一页了 ⟹ 跳转落点整体偏一页
          // （用户 2026-11-08：「注释跳回正文还是差了一页，跳到这页之前了」）。
          onFirstPage: (p) {
            // 段落被切开跨页：真正的首页由 _placeText 内部回调告知。
            //
            // **top 要跟着改成新页的起点**，不能置 -1。
            // 置 -1 会让这个锚点没有 top ⟹ 只能按页跳（用户 2026-11-08：
            // 「注释跳正文是按页跳的」）。探针实证：c02 章 20 个锚点因此缺 top。
            // 新页的起点就是 0（段落从页顶续排）。
            if (blockPages[blockIndex] != p) {
              blockTops[blockIndex] = insets.top;
            }
            blockPages[blockIndex] = p;
          },
          onAnchor: (String id, int page, int itemIndex, int ch) =>
              anchorRecords[id] = (page: page, itemIndex: itemIndex, ch: ch),
          onFragment: (int page, int start, int itemIndex) {
            (blockFragments[blockIndex] ??=
                    <({int page, int start, int itemIndex})>[])
                .add((page: page, start: start, itemIndex: itemIndex));
          },
          imageLoader: imageLoader,
          poolOwner: poolOwner,
        );
        trackFlowInsideGroup(textGroups, blockIndex);
        // The block's padding/border surrounds its content on the first/last
        // fragment only. `items` is the active page; earlier pages are snapshots.
        final List<({int page, int start, int itemIndex})> tfrag =
            blockFragments[blockIndex] ?? const [];
        PageItem textAt(({int page, int start, int itemIndex}) f) =>
            f.page == pages.length
            ? items[f.itemIndex]
            : pages[f.page].items[f.itemIndex];
        if (tfrag.isNotEmpty) {
          final PageItem first = textAt(tfrag.first);
          final PageItem last = textAt(tfrag.last);
          final bool hasVisibleBorder = _hasVisibleBorder(
            block.box,
            textSpec!.size,
          );
          for (final ({int page, int start, int itemIndex}) f in tfrag) {
            final PageItem item = textAt(f);
            if (item is! TextItem) continue;
            final bool startsBox = identical(item, first);
            final bool endsBox = identical(item, last);
            if (startsBox) item.boxInsetTop = insets.top;
            if (endsBox) item.boxInsetBottom = insets.bottom;
            item.boxFirstFragment = startsBox;
            item.boxLastFragment = endsBox;
            item.boxInsetLeft = insets.left;
            item.boxInsetRight = insets.right;
            if (hasVisibleBorder) {
              item.boxWidth = math.max(
                0,
                blockContentW - (item.x - insets.left),
              );
            }
          }
        }
        cursor += insets.bottom;
        continue;
    }
  }
  if (items.isNotEmpty) {
    pages.add(
      LaidOutPage(
        size: paper,
        items: List<PageItem>.of(items),
        contentOrigin: contentOrigin,
        links: List<PageLinkRect>.of(links),
      ),
    );
  }
  // 一章一个字都排不出来时，给一张空页，避免页码错位。
  if (pages.isEmpty) {
    pages.add(
      LaidOutPage(size: paper, items: const [], contentOrigin: contentOrigin),
    );
  }
  if (finishedGroups.isNotEmpty) {
    // Decode each distinct authored border/background image once per chapter.
    final Map<String, ui.Image?> borderImages = <String, ui.Image?>{};
    for (final _LayoutGroup g in finishedGroups) {
      final CssBox? bx = g.meta.box;
      final String? src = bx?.borderImageSource;
      if (src == null ||
          src == 'none' ||
          bx?.borderImageSlice == null ||
          bx?.borderImageRepeat != 'stretch' ||
          borderImages.containsKey(src)) {
        // fall through to group background loading below
      } else {
        try {
          borderImages[src] = await (borderImageLoader ?? imageLoader)(src);
        } catch (_) {
          borderImages[src] = null;
        }
      }
      for (final String bgSpec in _backgroundSpecs(
        g.meta.backgroundImagePath,
      )) {
        if (_isGradientSpec(bgSpec) || borderImages.containsKey(bgSpec))
          continue;
        try {
          borderImages[bgSpec] = await (borderImageLoader ?? imageLoader)(
            bgSpec,
          );
        } catch (_) {
          borderImages[bgSpec] = null;
        }
      }
    }
    final Map<int, List<ContainerBackdropItem>> byPage =
        <int, List<ContainerBackdropItem>>{};
    // Groups finish inner-first; paint ancestors first so inner backgrounds and
    // borders sit on top of outer ones.
    final List<_LayoutGroup> orderedGroups = <_LayoutGroup>[
      ...finishedGroups,
    ]..sort((_LayoutGroup a, _LayoutGroup b) => b.meta.id.compareTo(a.meta.id));
    for (final _LayoutGroup g in orderedGroups) {
      final List<({int page, double top, double bottom})> segs = g.segments
          .where(
            (({int page, double top, double bottom}) s) =>
                s.bottom > s.top + 0.01,
          )
          .toList();
      final double totalH = segs.fold(
        0.0,
        (double a, ({int page, double top, double bottom}) s) =>
            a + s.bottom - s.top,
      );
      final _CornerRadii fullRadii = _normalizedCornerRadii(
        g.meta.box,
        em: g.em,
        rem: typo.bodySize,
        width: g.boxWidth,
        height: totalH,
      );
      final CssBox? layerBox = g.meta.box;
      double layerLen(String? spec) => _boxLength(
        spec,
        em: g.em,
        rem: typo.bodySize,
        percentBasis: g.boxWidth,
      );
      final double lbl = _visibleBorderWidth(layerBox?.borderLeft, g.em);
      final double lbr = _visibleBorderWidth(layerBox?.borderRight, g.em);
      final double lbt = _visibleBorderWidth(layerBox?.borderTop, g.em);
      final double lbb = _visibleBorderWidth(layerBox?.borderBottom, g.em);
      final double lpl = layerLen(layerBox?.paddingLeft);
      final double lpr = layerLen(layerBox?.paddingRight);
      final double lpt = layerLen(layerBox?.paddingTop);
      final double lpb = layerLen(layerBox?.paddingBottom);
      (double, double, double, double) layerArea(String origin) =>
          origin == 'border-box'
          ? (0.0, 0.0, 0.0, 0.0)
          : origin == 'content-box'
          ? (lbl + lpl, lbr + lpr, lbt + lpt, lbb + lpb)
          : (lbl, lbr, lbt, lbb);
      (double, double, double, double) layerClip(String clip) =>
          clip == 'content-box'
          ? (lbl + lpl, lbr + lpr, lbt + lpt, lbb + lpb)
          : clip == 'padding-box'
          ? (lbl, lbr, lbt, lbb)
          : (0.0, 0.0, 0.0, 0.0);
      final List<BackgroundLayer> groupLayers = <BackgroundLayer>[];
      final List<String> groupLayerSpecs = _backgroundSpecs(
        g.meta.backgroundImagePath,
      );
      for (int li = 0; li < groupLayerSpecs.length; li++) {
        final String spec = groupLayerSpecs[li];
        final (double, double, double, double) ai = layerArea(
          _backgroundLayerProperty(g.meta.backgroundOrigin, li, 'padding-box'),
        );
        final (double, double, double, double) ci = layerClip(
          _backgroundLayerProperty(g.meta.backgroundClip, li, 'border-box'),
        );
        groupLayers.add(
          BackgroundLayer(
            image: _isGradientSpec(spec) ? null : borderImages[spec],
            gradient: _isGradientSpec(spec) ? spec : null,
            repeat: _backgroundLayerProperty(
              g.meta.backgroundRepeat,
              li,
              'repeat',
            ),
            position: _backgroundLayerProperty(
              g.meta.backgroundPosition,
              li,
              'left top',
            ),
            size: _backgroundLayerProperty(
              g.meta.backgroundSize,
              li,
              'auto auto',
            ),
            areaLeft: ai.$1,
            areaRight: ai.$2,
            areaTop: ai.$3,
            areaBottom: ai.$4,
            clipLeft: ci.$1,
            clipRight: ci.$2,
            clipTop: ci.$3,
            clipBottom: ci.$4,
          ),
        );
      }
      double priorHeight = 0;
      for (int i = 0; i < segs.length; i++) {
        final ({int page, double top, double bottom}) s = segs[i];
        final double segH = s.bottom - s.top;
        final ui.Rect fullBox = ui.Rect.fromLTWH(
          g.boxX,
          s.top - priorHeight,
          g.boxWidth,
          totalH,
        );
        priorHeight += segH;
        if (s.page < 0 || s.page >= pages.length) continue;
        final CssBox? gb = g.meta.box;
        double bgLen(String? spec) => _boxLength(
          spec,
          em: g.em,
          rem: typo.bodySize,
          percentBasis: g.boxWidth,
        );
        final double gbl = _visibleBorderWidth(gb?.borderLeft, g.em);
        final double gbr = _visibleBorderWidth(gb?.borderRight, g.em);
        final double gbt = _visibleBorderWidth(gb?.borderTop, g.em);
        final double gbb = _visibleBorderWidth(gb?.borderBottom, g.em);
        final double gpl = bgLen(gb?.paddingLeft);
        final double gpr = bgLen(gb?.paddingRight);
        final double gpt = bgLen(gb?.paddingTop);
        final double gpb = bgLen(gb?.paddingBottom);
        final String originBox = g.meta.backgroundOrigin ?? 'padding-box';
        final (double, double, double, double) areaInsets =
            originBox == 'border-box'
            ? (0.0, 0.0, 0.0, 0.0)
            : originBox == 'content-box'
            ? (gbl + gpl, gbr + gpr, gbt + gpt, gbb + gpb)
            : (gbl, gbr, gbt, gbb);
        final String clip = g.meta.backgroundClip ?? 'border-box';
        final (double, double, double, double) clipInsets =
            clip == 'content-box'
            ? (gbl + gpl, gbr + gpr, gbt + gpt, gbb + gpb)
            : clip == 'padding-box'
            ? (gbl, gbr, gbt, gbb)
            : (0.0, 0.0, 0.0, 0.0);
        final BackgroundLayer? firstG = groupLayers.isEmpty
            ? null
            : groupLayers.first;
        (byPage[s.page] ??= <ContainerBackdropItem>[]).add(
          ContainerBackdropItem(
            x: g.boxX,
            y: s.top,
            width: g.boxWidth,
            height: s.bottom - s.top,
            box: g.meta.box,
            argb: g.meta.bgArgb,
            fontSize: g.em,
            remSize: typo.bodySize,
            startsBox: i == 0,
            endsBox: i == segs.length - 1,
            opacity: g.meta.opacity,
            opacityBlockIndex: g.meta.opacity < 1.0 ? g.meta.firstBlock : null,
            borderImage: g.meta.box?.borderImageSource == null
                ? null
                : borderImages[g.meta.box!.borderImageSource],
            backgroundImage: firstG?.image,
            backgroundGradient: firstG?.gradient,
            backgroundLayers: groupLayers.isEmpty
                ? null
                : List<BackgroundLayer>.unmodifiable(groupLayers),
            backgroundRepeat: firstG?.repeat ?? g.meta.backgroundRepeat,
            backgroundPosition: firstG?.position ?? g.meta.backgroundPosition,
            backgroundSize: firstG?.size ?? g.meta.backgroundSize,
            backgroundClipLeft: firstG?.clipLeft ?? 0,
            backgroundClipRight: firstG?.clipRight ?? 0,
            backgroundClipTop: firstG?.clipTop ?? 0,
            backgroundClipBottom: firstG?.clipBottom ?? 0,
            backgroundAreaLeft: firstG?.areaLeft ?? 0,
            backgroundAreaRight: firstG?.areaRight ?? 0,
            backgroundAreaTop: firstG?.areaTop ?? 0,
            backgroundAreaBottom: firstG?.areaBottom ?? 0,
            fullBox: fullBox,
            radiusTopLeftX: fullRadii.tlX,
            radiusTopLeftY: fullRadii.tlY,
            radiusTopRightX: fullRadii.trX,
            radiusTopRightY: fullRadii.trY,
            radiusBottomRightX: fullRadii.brX,
            radiusBottomRightY: fullRadii.brY,
            radiusBottomLeftX: fullRadii.blX,
            radiusBottomLeftY: fullRadii.blY,
          ),
        );
      }
    }
    for (int i = 0; i < pages.length; i++) {
      final List<ContainerBackdropItem>? bds = byPage[i];
      if (bds == null || bds.isEmpty) continue;
      final LaidOutPage p = pages[i];
      pages[i] = LaidOutPage(
        size: p.size,
        items: p.items,
        contentOrigin: p.contentOrigin,
        links: p.links,
        backdrops: List<ContainerBackdropItem>.unmodifiable(bds),
      );
    }
  }

  // 锚点落在第几页：和标题一样，排完版后按页面现成的文字回查（理由见上面的
  // [anchorTexts]）。锚点与标题在章内都是文档顺序，所以游标只往前推。
  final anchorPages = <String, int>{};
  final anchorTops = <String, double>{};
  final anchorDebug = <String, String>{};
  // 内容层的锚点表记的是「锚点落在第几块」（行内 <a id> 与块级 id 都收
  // 在这里），有块页号就能直接换算。只认块级 anchorId 的文字回查会漏掉
  // 全部行内锚点 —— 脚注条目与图注正是这种，点击一律退到章首页。
  for (final e in content.anchors.entries) {
    final int b = e.value;
    if (b < 0 || b >= blockPages.length || blockPages[b] < 0) continue;
    anchorBlocks[e.key] = b;
    if (b >= 0 && b < content.blocks.length) {
      anchorNoteTexts[e.key] = content.blocks[b].plainText;
      // **按 figure 分组 id 找同组图片**（用户 2026-11-21：「你可以试试结构性的，
      // 毕竟这是我们自研的 epub 组件，想怎么做就怎么做」）。
      //
      // 早先靠「往前找 N 个块」是**启发式**，figure 结构复杂时失效。
      // 现在解析层给 `<figure>` 里所有块打了同一个 `figureGroupId`，
      // 按 id 找是**结构性**的。
      //
      // 两个来源都查：
      //   · `Block.imageSrc` —— 块级图片（`<figure><img>` 走这条）
      //   · `TextRun.imagePath` —— 行内图片（`<p>文字<img>文字</p>`）
      final int? gid = content.blocks[b].figureGroupId;
      // **探针：分组 id 到底有没有打上**（用户 2026-11-21：「表格和图片依旧没有，
      // 检查你的结构化代码，肯定是它有问题」）。
      // 探针走 `anchorDebug`（`debugPrint` 在 release 下不输出）。
      // **追加不覆盖**：后面还有 MARK / p= 等赋值会盖掉它。
      final String gidDbg =
          'GID b=' +
          b.toString() +
          ' gid=' +
          (gid?.toString() ?? 'null') +
          ' total=' +
          content.blocks.length.toString() +
          ' withGid=' +
          content.blocks
              .where((Block x) => x.figureGroupId != null)
              .length
              .toString();
      anchorDebug[e.key] = gidDbg;
      // **探针：排版层直接打**（用户 2026-11-21：「你自己按照当前系统推演一遍不
      // 就知道卡在哪了」）。
      Log.instance.layoutTrace('link', 'LAYOUT-' + gidDbg + ' frag=' + e.key);
      if (gid != null) {
        for (final Block bk in content.blocks) {
          if (bk.figureGroupId != gid) continue;
          if (bk.imageSrc != null && bk.imageSrc!.isNotEmpty) {
            anchorNoteImages[e.key] = bk.imageSrc!;
            break;
          }
          for (final TextRun r in bk.runs) {
            if (r.imagePath != null && r.imagePath!.isNotEmpty) {
              anchorNoteImages[e.key] = r.imagePath!;
              break;
            }
          }
          if (anchorNoteImages.containsKey(e.key)) break;
        }
      }
      // **表格**：同组里如果有表格块，记下它的下标（浮窗要显示表格）。
      if (gid != null) {
        for (int k = 0; k < content.blocks.length; k++) {
          final Block bk = content.blocks[k];
          if (bk.figureGroupId != gid) continue;
          if (bk.kind == BlockKind.table && bk.table != null) {
            anchorNoteTables[e.key] = k;
            anchorNoteTableData[e.key] = bk.table!;
            break;
          }
        }
      }
    }
    anchorPages[e.key] = blockPages[b];
    // 页内纵向起点：跳转要落到这一行（用户 2026-11-08 第 1 点）。
    if (b < blockTops.length && blockTops[b] >= 0) {
      // `blockTops` 本来就是正文区坐标，直接用（消费端会加 margin）。
      anchorTops[e.key] = blockTops[b];
    }
    // **块内锚点：块首页只是"起点所在页"，不是锚点所在页**（2026-11-16）。
    //
    // 用户报了很多轮的「注释跳转差一页」根因就在这里：`<p>……<a id="fn1"/>……</p>`
    // 这类行内锚点只记到"块"，于是跳的是**这一段开头所在的页**。段落一旦跨页，
    // 脚注号其实在下一页 ⟹ 差一页。
    //
    // 现在解析器给了块内字符偏移（`ChapterContent.anchorChars`），这里用它截
    // 一小段**锚点附近的原文**，在「这一块所占的那几页」里找：
    //   · 只在块首页就是最后一页时跳过（没有歧义，省一次搜索）；
    //   · 命中就覆盖页号与页内 Y —— 与浏览器用 Range.getBoundingClientRect()
    //     解析 DOM 是同一件事：锚点解析发生在**排版之后、字符粒度**上。
    // **方案 A 首选**：锚点是文字里的零宽字符，排版已经把它放到了确切的
    // (页, item, item 内字符下标) —— 直接取，不推算、不搜索、不可能错位。
    final ({int page, int itemIndex, int ch})? rec = anchorRecords[e.key];
    if (rec != null && rec.page >= 0 && rec.page < pages.length) {
      final List<PageItem> pitems = pages[rec.page].items;
      if (rec.itemIndex >= 0 && rec.itemIndex < pitems.length) {
        final PageItem pit = pitems[rec.itemIndex];
        // **`TableItem` / `ImageItem` 也要处理**（用户 2026-11-20：「table 2.4
        // 那一页有仨，中间那个是真正的 table2.4……你告诉我这页的三条 table2.4
        // 链接它们的链接内容是什么？为什么你还是会错？」）。
        //
        // 早先这里是 `if (pit is TextItem)` —— 表格锚点的 `itemIndex` 指向
        // `TableItem`，不是 `TextItem` ⟹ 整个 MARK 分支被跳过 ⟹ 退回 `blockTops`
        //（块顶）⟹ 落点偏。
        //
        // 非文字 item 没有「行」的概念，直接用它的 `y`（item 顶）。
        if (pit is TextItem) {
          anchorPages[e.key] = rec.page;
          final ({double? top, String debug}) details = _lineTopAndDebug(
            pit,
            rec.ch,
          );
          final double? ltop = details.top;
          // **必须加 `contentOrigin.dy`**（用户 2026-11-20：「B31 没有修好，
          // 依旧有偏差」）。
          //
          // `pit.y` 是 item 相对**正文区**的 y，而 `_epubJumpPaperY` 要的是
          // **纸张坐标**（原点 = 纸左上角）。两者差一个 `marginTop`。
          // 早先这里只写 `pit.y + ltop` ⟹ 每次跳转都偏上 marginTop（26pt）。
          // **`anchorTops` 是正文区坐标，不是纸张坐标**（用户 2026-11-20：
          // 「为啥你那个傻逼高亮还是歪的？」）。
          //
          // 我一度在这里加 `contentOrigin.dy`，理由是「`_epubJumpPaperY` 要纸张
          // 坐标」。**那是错的** —— 消费端 `EpubViewport.offsetFor()` 内部已经
          // 加了 `contentOriginY`（见 `paged_stage.dart:1298` 的注释：
          // 「jumpPaperY 是正文区坐标（引擎里 blockTops 记的是 cursor，从 0 起、
          // 不含页边距）」）。
          //
          // 加两次 margin ⟹ 落点偏 46pt ⟹ 高亮和跳转都歪。
          anchorTops[e.key] = pit.y + (ltop ?? 0);
          anchorDebug[e.key] =
              (anchorDebug[e.key] ?? '') +
              ' | MARK p=${rec.page} item=${rec.itemIndex} '
                  'ch=${rec.ch} iy=${pit.y.toStringAsFixed(1)} '
                  'lt=${(ltop ?? -1).toStringAsFixed(1)} '
                  'top=${(pit.y + (ltop ?? 0)).toStringAsFixed(1)} '
                  '${details.debug}';
          continue;
        }
        // **非文字 item（表格 / 图片）**：没有「行」，用 item 顶。
        anchorPages[e.key] = rec.page;
        anchorTops[e.key] = _itemTop(pit);
        anchorDebug[e.key] =
            (anchorDebug[e.key] ?? '') +
            ' | MARK-NONTEXT p=${rec.page} '
                'item=${rec.itemIndex} iy=${_itemTop(pit).toStringAsFixed(1)}';
        continue;
      }
    }
    final int ch = content.anchorChars[e.key] ?? 0;
    if (ch <= 0) continue;
    // **首选：查片段几何表**（排版时记下的真值，不猜）。
    //
    // 与 Rito 同构：`anchor_top` 直接在 fragment 树里按 source 节点找，
    // 返回 `parent_y + rect.y`；我们有 `(页号, 块内起点, item 下标)`，
    // 于是"锚点在第几页的第几行"是一次查表 + 一次字符定位。
    final List<({int page, int start, int itemIndex})>? frags =
        blockFragments[b];
    if (frags != null && frags.isNotEmpty) {
      ({int page, int start, int itemIndex})? hit;
      for (final ({int page, int start, int itemIndex}) f in frags) {
        if (f.start <= ch) hit = f;
      }
      hit ??= frags.first;
      final int page = hit.page;
      if (page >= 0 && page < pages.length) {
        final List<PageItem> items = pages[page].items;
        if (hit.itemIndex >= 0 && hit.itemIndex < items.length) {
          final PageItem it = items[hit.itemIndex];
          if (it is TextItem) {
            anchorPages[e.key] = page;
            // **页内行用"锚点附近的文字"去这一页的 item 里定位**（用户 2026-11-16）。
            //
            // 只用字符偏移 `ins` 不可靠：解析器的字符计数与排版用的文字之间隔着
            // 空白折叠、行内图片占位、列表标记等，两套空间一旦错位，落点就会
            // 忽多忽少地偏上（实测"距离不固定"）。
            // 页号已经由片段表算准了，所以在**这一页之内**用文字定位行最稳 ——
            // 这正是 Readest/浏览器那边"锚点落在 DOM 元素上"的等价做法：
            // 元素（我们这里是"那段文字"）在排版结果里找自己。
            final int ins = _charInFragment(
              anchorBlockTexts[b] ?? '',
              ch,
              hit.start,
              it.text,
            );
            final double? lineTop = lineTopInItem(it, ins);
            anchorTops[e.key] = it.y + (lineTop ?? 0);
            // **两边的字符空间是否一致**（用户 2026-11-16：落点忽多忽少地偏上）。
            // 左边 = 解析器空间（块原文，锚点字符下标 ch）；
            // 右边 = 排版空间（这一页这个 item 的文字，下标 ins）。
            // 二者若对不上，说明"块内偏移"跨越了两套字符计数（如空白折叠/
            // 行内图片占位/列表标记），落点自然偏，而且偏移量随位置变化。
            String around(String t, int at, int back, int fwd) {
              final int a = (at - back).clamp(0, t.length);
              final int b = (at + fwd).clamp(0, t.length);
              return t.substring(a, b).replaceAll('\n', '⏎');
            }

            final String exp0 = around(anchorBlockTexts[b] ?? '', ch, 6, 12);
            final String got0 = around(it.text, ins, 6, 12);
            anchorDebug[e.key] =
                (anchorDebug[e.key] ?? '') +
                ' | p=$page start=${hit.start} ch=$ch '
                    'iy=${it.y.toStringAsFixed(1)} '
                    'lt=${(lineTop ?? -1).toStringAsFixed(1)} ins=$ins '
                    'iLen=${it.text.length} frags=${frags.length} '
                    'exp=[$exp0] got=[$got0]';
            continue;
          }
        }
      }
    }
    // 兜底：没有片段表（老路径/表格内块）才退回文字匹配。
    final String blockText = anchorBlockTexts[b] ?? '';
    if (blockText.isEmpty) continue;
    final int lo = ch.clamp(0, blockText.length);
    if (lo >= blockText.length) continue;
    // 12 个字足够定位且几乎不会跨页重复；不够就用剩下的。
    final String snippet = blockText.substring(
      lo,
      math.min(blockText.length, lo + 12),
    );
    if (snippet.isEmpty) continue;
    final int startPage = blockPages[b];
    // 这一块最多往后占几页：取"下一块的起始页"，没有就只看到下一页。
    int endPage = startPage;
    for (int k = b + 1; k < blockPages.length && k <= b + 6; k++) {
      if (blockPages[k] >= 0) {
        endPage = math.max(startPage, blockPages[k]);
        break;
      }
    }
    // 没有下一个块时（整章就一段），往后看到章末，但最多 6 页 ——
    // 不设上限的话一本 5000 页的书会把打开书的这一刻卡住。
    if (endPage <= startPage) {
      endPage = math.min(pages.length - 1, startPage + 6);
    }
    if (endPage <= startPage) continue;
    // **匹配要忽略空白**：`plainText` 是"各 item 用换行拼起来"的，
    // 12 个字的片段很容易跨行 ⟹ 直接 `contains` 会失败（实测全落回块首页）。
    final String needle = _squashSpaces(snippet);
    if (needle.isEmpty) continue;
    for (int i = startPage; i <= math.min(endPage, pages.length - 1); i++) {
      final bool hit = _squashSpaces(pages[i].plainText).contains(needle);
      if (!hit) continue;
      anchorPages[e.key] = i;
      // 页内 Y 用**片段开头 6 个字**去找行（6 个字几乎不会跨行），
      // 找不到就退回块首页的 top —— 页号已经对了，Y 差一点可以接受。
      // **页内定位必须用原文**：`it.text` 里是有空格/换行的，拿压掉空白的串去
      // `indexOf` 会找不到 ⟹ 退回片段顶 ⟹ 落点偏上若干行（用户实测约 4 行）。
      final String head = blockText.substring(
        lo,
        math.min(blockText.length, lo + 6),
      );
      final double? ty = head.isEmpty ? null : _topOfTextOnPage(pages[i], head);
      if (ty != null) anchorTops[e.key] = ty;
      break;
    }
  }
  var anchorSearchFrom = 0;
  for (final a in anchorOrder) {
    final t = anchorTexts[a];
    if (t == null) continue;
    // **块级已经给出精确页号时，文字回查不许覆盖。**
    //
    // 用户 2026-11-08：「注释回跳依旧差一页。是你的问题还是它的问题，怎么这么
    // 多轮下来还没修对」—— 是我的问题，而且真凶就在这一行：
    //   · 块级路径（content.anchors → blockPages）是**精确**的：解析器直接
    //     给出「这个锚点落在第几块」，块页号是排版时记的真值；
    //   · 文字回查（plainText.contains）是**模糊**的：它按文字找页，同一段文字
    //     可能跨页出现，命中的常常是**下一页**。
    // 以前无条件让模糊值覆盖精确值 ⟹ 页号被推后一页 ⟹ 「跳到这页之前了」。
    // 现在：有精确值就用精确值，只有精确值缺失（行内锚点没进 content.anchors）
    // 才退回文字回查。
    if (anchorPages.containsKey(a)) continue;
    for (var i = anchorSearchFrom; i < pages.length; i++) {
      if (pages[i].plainText.contains(t)) {
        anchorPages[a] = i;
        // **文字回查也要给 top**，否则这些锚点只能按页跳。
        //
        // 用户 2026-11-08：「正文跳注释是按行跳的，注释跳正文是按页跳的」——
        // 探针实证：c02 章 182 个锚点里只有 162 个有 top，缺的那 20 个正是
        // 走文字回查的（R_c02-note-0008 / R_c02-fig-0004 / R_c02-tbl-0005 …）。
        // 它们跳过去只能落到页顶。
        //
        // 这里按「锚点文字在这一页的哪一行」算 top：在该页的 TextItem 里找
        // 包含这段文字的那一项，取它的 y。
        final double? ty = _topOfTextOnPage(pages[i], t);
        if (ty != null) anchorTops[a] = ty;
        anchorSearchFrom = i;
        break;
      }
    }
  }

  // 章内标题落在第几页。排完版后页面上就有现成的文字，按标题回查即可 ——
  // 目录里的小节常常连 `#锚点` 都没有，只能靠这个把它们指到真正的位置。
  // 标题在章内是有序的，所以搜索游标只往前推，不必每回都从头扫。
  final headingPages = <String, int>{};
  final headingTops = <String, double>{};
  var searchFrom = 0;
  for (final h in headingTexts) {
    for (var i = searchFrom; i < pages.length; i++) {
      if (pages[i].plainText.contains(h)) {
        headingPages[h] = i;
        final double? top = _topOfTextOnPage(pages[i], h);
        if (top != null) headingTops[h] = top;
        searchFrom = i;
        break;
      }
    }
  }

  if (pageBgImage != null) {
    final DecorativePageBackground deco = DecorativePageBackground(
      path: pageBgPath!,
      image: pageBgImage,
    );
    for (int i = 0; i < pages.length; i++) {
      final LaidOutPage p = pages[i];
      pages[i] = LaidOutPage(
        size: p.size,
        items: p.items,
        contentOrigin: p.contentOrigin,
        links: p.links,
        backdrops: p.backdrops,
        pageBackground: deco,
      );
    }
  }

  return ChapterLayout(
    pages: pages,
    anchorPages: anchorPages,
    headingTops: headingTops,
    anchorTops: anchorTops,
    anchorDebug: anchorDebug,
    anchorRecords: anchorRecords,
    anchorBlocks: anchorBlocks,
    anchorNoteTexts: anchorNoteTexts,
    anchorNoteImages: anchorNoteImages,
    anchorNoteTables: anchorNoteTables,
    anchorNoteTableData: anchorNoteTableData,
    blockFragments: blockFragments,
    headingPages: headingPages,
  );
}

/// 排一个文字块，必要时切开跨页。返回新的 cursor。
Future<double> _placeText({
  required Block block,
  required List<PageItem> items,
  required List<PageLinkRect> links,
  required double cursor,
  required double contentW,
  required double contentH,

  /// Top edge used when this block moves to a fresh page before emitting any
  /// fragment: own top padding/border plus first-fragment container padding.
  /// Once content has been emitted, continuation pages restart at zero.
  double freshPageTop = 0,
  double? textIndentBasisW,
  required EbookTypo typo,
  required LayoutColors colors,
  required double indent,
  double firstLineDefault = 0,
  required void Function() newPage,
  required double Function() remaining,
  required int Function() pageIndex,
  required void Function(int page) onFirstPage,

  /// 每落下一段（整块或跨页切片）报一次：`(页号, 该片段在块内的字符起点, item 下标)`。
  ///
  /// 抄的是 Rito 的思路（`fragment_backend.rs` 的 `node_anchors` + `anchor_top`）：
  /// 锚点几何要在**排版过程中**记下来，之后按字符位置查表即可 ——
  /// 不要事后再拿文字去反查页面（那既慢又不准，遇到重复句子直接认错）。
  void Function(int page, int start, int itemIndex)? onFragment,

  /// 报告 item 里出现的锚点标记：`(锚点 id, 页, item 下标, item 内字符偏移)`。
  void Function(String id, int page, int itemIndex, int ch)? onAnchor,
  required ImageLoader imageLoader,
  Object? poolOwner,

  /// 这个块在章节内容里的下标（能跨重排存活的锚点坐标，见 [TextItem.blockIndex]）。
  int? blockIndex,
}) async {
  final spec = _specFor(block, typo);
  final double borderLeft = _visibleBorderWidth(
    block.box?.borderLeft,
    spec.size,
  );
  final double borderRight = _visibleBorderWidth(
    block.box?.borderRight,
    spec.size,
  );
  // item.availW keeps its existing public meaning: block width after right-side
  // insets and structural leftPad, before the author's margin-left. The actual
  // line width subtracts margin-left and both horizontal border widths too.
  final double boxAvailW = contentW - spec.leftPad;
  final double leftPad = spec.leftPad + indent + borderLeft;
  final double availW = contentW - leftPad - borderRight;
  if (availW <= 20) return cursor;

  // 行内图片要先知道尺寸，才能算出占位符该有多宽。图在这里解一次，之后每次
  // 切页都复用同一份 runs 与同一张已解码的图。
  final (expandedRuns, loadedImages) = await _expandInlineImages(
    block.runs,
    imageLoader,
    availW,
    typo,
    emSize: spec.size,
  );
  // 整块文字的原始长度：片段起点 = 它 − 当前剩余长（见 onFragment 调用处）。
  final int _blockLen0 = _totalLength(expandedRuns);
  var runs = expandedRuns;
  var y = cursor;

  // 块的首页只有它第一件东西真排进版面那一刻才知道：块自己可能先触发换页
  // （寡行保护、上一页刚好满），也可能跨页。事后拿排完的页号回推会偏后一页，
  // 脚注就指到「下一页的页首」去。
  var firstPageNoted = false;
  double nextPageTop() => firstPageNoted ? 0.0 : freshPageTop;
  void noteFirstPage() {
    if (firstPageNoted) return;
    firstPageNoted = true;
    onFirstPage(pageIndex());
  }

  // 标题不要单独留在页尾（寡行）。标题高度 + 两行正文的高度如果放不下，
  // 就先把标题推到下一页。这是排版的硬规矩，不做的话经常出现
  // 「一页最后一行只有一个孤零零的标题」。
  // 纵向 margin 已由外层块流按 CSS 2.2 §8.3.1 折叠后放在 cursor 里。
  // 这里只排内容本身，不再私自加 gapTop / gapBottom。
  if (block.kind == BlockKind.heading) {
    // `spec.lineHeight` is already in points (size × ratio). Multiplying it
    // by size again inflated the requirement beyond a whole page. Quotes are
    // ordinary flowing text here: treating an epigraph's attribution as a
    // heading pushed it to a new page and left the chapter opener almost blank.
    final need = spec.lineHeight + typo.bodySize * typo.lineHeight * 2;
    if (remaining() < need && y > 0) {
      newPage();
      y = nextPageTop();
    }
  }

  // 引用块的左侧竖线：整块画一条，高度后面按实际排出来的内容补。
  final quoteBar = block.quoteDepth > 0
      ? (x: leftPad - typo.quoteIndent * 0.55, startY: y)
      : null;

  // `text-align`：作者说了就照它来（诗行、铭文、落款）。
  final align = _alignOf(block.align);
  // **探针**：块上的 align 到底是什么（用户 2026-11-27 截图：`text-align:center`
  // 的那几段全部左对齐；而 `CSS-BLOCK` 已证明 decl.align 到了 center）。
  if (block.align != null) {
    Log.instance.layoutTrace(
      'font',
      'TEXT-ALIGN block=' +
          block.align.toString() +
          ' -> ' +
          align.toString() +
          ' text=' +
          (block.plainText.length > 8
              ? block.plainText.substring(0, 8)
              : block.plainText),
    );
  }
  // 首行缩进：书里写 `text-indent` 就以书里为准。`text-indent: 0` 解析出来是
  // 0.0（不是 null），所以它能压掉中文默认的两字缩进 —— 这正是我们要的：
  // 一本书里特意声明「不要缩进」的段落，多半是题记、引文、目录行。
  final double? declaredFirst = _declaredIndent(
    block.indentSpec,
    textIndentBasisW ?? contentW,
    spec.size,
    allowNegative: true,
  );
  final double firstIndent =
      (declaredFirst == 0 &&
          spec.useFirstLineIndent &&
          firstLineDefault > 0 &&
          typo.indentOverridesAuthorZero)
      ? firstLineDefault
      : (declaredFirst ?? (spec.useFirstLineIndent ? firstLineDefault : 0.0));

  // 非零首行缩进统一走物理片段：正值缩入、负值悬挂（首行更宽并向左出挑，
  // 续行仍从块左沿起排）。没有占位字符，逻辑 TextItem / 原文 / 字符偏移不变。
  // 居中/右对齐不适用左起首行缩进；负值不得把首行推到纸外。
  final bool hangingInsidePage =
      firstIndent >= 0 || leftPad + firstIndent >= -0.01;
  if (firstIndent != 0 &&
      firstIndent < availW - typo.bodySize &&
      hangingInsidePage &&
      (align == TextAlign.left || align == TextAlign.justify) &&
      runs.isNotEmpty) {
    return await _placeIndentedText(
      block: block,
      spec: spec,
      typo: typo,
      colors: colors,
      align: align,
      leftPad: leftPad,
      availW: availW,
      availH: contentH,
      firstPageTop: freshPageTop,
      firstIndent: firstIndent,
      y0: y,
      runs0: runs,
      items: items,
      links: links,
      newPage: newPage,
      noteFirstPage: noteFirstPage,
      onFragment: onFragment,
      onAnchor: onAnchor,
      blockIndex: blockIndex,
      startOffset: _blockLen0 - _totalLength(runs),
      imageSlotsLoaded: loadedImages,
      poolOwner: poolOwner,
      pageIndex: pageIndex,
      itemAvailW: boxAvailW,
    );
  }

  // CSS 2.2 §13.3.3 defaults: at least two lines at a page bottom (orphans)
  // and at least two at the top of the next page (widows), unless constraints
  // are impossible on the available paper.
  final int minOrphans = math.max(1, math.min(1000, block.orphans ?? 2));
  final int minWidows = math.max(1, math.min(1000, block.widows ?? 2));
  final bool avoidInside = block.breakInsideAvoid == true;
  while (runs.isNotEmpty) {
    // 旧路径只排「没有首行缩进」的剩余行 / 无缩进块。首行缩进已由上面的
    // 多片段路径接管，这里不再把缩进写进整段 x 或宽度。
    const double lineIndent = 0.0;
    final painter = _buildPainter(
      runs,
      spec,
      colors,
      availW - lineIndent,
      fontFamily: typo.fontFamily,
      fontFamilyFallback: typo.fontFamilyFallback,
      latinFontFamily: typo.latinFontFamily,
      digitFontFamily: typo.digitFontFamily,
      fonts: typo.fonts,
      textAlign: align,
      isBlockCode: block.kind == BlockKind.pre,
    );
    painter.layout(
      minWidth: availW - lineIndent,
      maxWidth: availW - lineIndent,
    );

    final blockH = painter.height;
    final space = contentH - y;

    // break-inside: avoid only forbids a split; if the whole block fits a fresh
    // page but not the remainder here, move it intact. Taller-than-page blocks
    // and blocks already at page top must still split.
    if (blockH > space + 0.01 &&
        avoidInside &&
        y > 0.01 &&
        blockH <= contentH + 0.01) {
      newPage();
      y = nextPageTop();
      painter.dispose();
      continue;
    }

    if (blockH <= space) {
      // 整块放得下。
      final item = TextItem(
        x: leftPad + lineIndent,
        y: y,
        runs: runs,
        spec: spec,
        colors: colors,
        availW: boxAvailW,
        paintWidth: availW,
        lineIndent: lineIndent,
        align: align,
        fontFamily: typo.fontFamily,
        fontFamilyFallback: typo.fontFamilyFallback,
        latinFontFamily: typo.latinFontFamily,
        digitFontFamily: typo.digitFontFamily,
        fonts: typo.fonts,
        text: painter.plainText,
        // 代码块即使书里没写 `background` 也给一层底色（用户 2026-11-27：
        // 「代码块做成默认的那种样子」）—— 用主题的 codeBackground。
        // **只存书里写的底色**（`background-color`）。代码块的默认底色**不在这里算**。
        //
        // 为什么：`withColors`（切主题）只做字段拷贝，不重算 —— 构造期算死的默认
        // 底色会被原样搬到新主题下 ⟹ 深色主题仍是浅底（用户 2026-11-27：
        // 「代码块切换黑暗主题也不反色」）。
        // 现在默认底色在**绘制时**按当前纸色派生，切主题自然跟着变。
        bgArgb: block.bgArgb,
        isCodeBlock: block.kind == BlockKind.pre,
        height: blockH,
        imageSlots: _inlineImageSlots(runs, loadedImages),
        poolOwner: poolOwner,
        marker: block.marker,
        blockIndex: blockIndex,
        blockCharOffset: _blockLen0 - _totalLength(runs),
        cssBox: block.box,
      );
      noteFirstPage();
      items.add(item);
      _collectLinkRects(item, links);
      // 片段起点 = **原始总长 − 当前剩余长**（不靠累加）。
      //
      // 累加版本会漏掉 `_trimLeadingSpace` 丢掉的字符、也会被行内图片占位
      // 影响的长度变化带偏；一跨页就少算几个字，锚点于是落到更早的行 ——
      // 用户实测的"偏上"就是这个。
      onFragment?.call(
        pageIndex(),
        _blockLen0 - _totalLength(runs),
        items.length - 1,
      );
      _reportAnchorsForItem(onAnchor, item, pageIndex(), items.length - 1);
      y += blockH;
      runs = const [];
      painter.dispose();
      break;
    }

    // 放不下，找断点：累加行高，装到装不下为止。
    final lines = painter.computeLineMetrics();
    if (lines.isEmpty) {
      // 一行都没有 —— 空块，直接跳过，别死循环。
      runs = const [];
      painter.dispose();
      break;
    }

    var acc = 0.0;
    var keep = 0;
    for (final lm in lines) {
      if (acc + lm.height > space) break;
      acc += lm.height;
      keep++;
    }

    if (keep == 0) {
      // 这一页连一行都放不下。
      if (y > 0 || items.isNotEmpty) {
        newPage();
        y = nextPageTop();
        painter.dispose();
        continue;
      }
      // 空页都放不下一行（页太小），强行放一行，否则永远排不完。
      keep = 1;
      acc = lines.first.height;
    }

    final ({int keep, bool satisfied}) plan = _fragmentPlan(
      totalLines: lines.length,
      canFit: keep,
      orphans: minOrphans,
      widows: minWidows,
    );
    if (!plan.satisfied && y > 0.01 && blockH <= contentH + 0.01) {
      // Moving the whole paragraph to a fresh page satisfies both minima.
      newPage();
      y = nextPageTop();
      painter.dispose();
      continue;
    }
    keep = plan.keep;
    if (keep < 1) keep = 1;

    // 断点位置：问第 keep 行（下一行）的起点是第几个字。
    final cutY = _lineTop(lines, keep);
    final cutPos = painter
        .getPositionForOffset(Offset(0, cutY))
        .offset
        .clamp(0, painter.plainText.length);
    if (cutPos <= 0) {
      // 问不出断点（极端窄宽度），强行整块放，至少内容不丢。
      final item = TextItem(
        x: leftPad + lineIndent,
        y: y,
        runs: runs,
        spec: spec,
        colors: colors,
        availW: boxAvailW,
        paintWidth: availW,
        lineIndent: lineIndent,
        align: align,
        fontFamily: typo.fontFamily,
        fontFamilyFallback: typo.fontFamilyFallback,
        latinFontFamily: typo.latinFontFamily,
        digitFontFamily: typo.digitFontFamily,
        fonts: typo.fonts,
        text: painter.plainText,
        // 代码块即使书里没写 `background` 也给一层底色（用户 2026-11-27：
        // 「代码块做成默认的那种样子」）—— 用主题的 codeBackground。
        // **只存书里写的底色**（`background-color`）。代码块的默认底色**不在这里算**。
        //
        // 为什么：`withColors`（切主题）只做字段拷贝，不重算 —— 构造期算死的默认
        // 底色会被原样搬到新主题下 ⟹ 深色主题仍是浅底（用户 2026-11-27：
        // 「代码块切换黑暗主题也不反色」）。
        // 现在默认底色在**绘制时**按当前纸色派生，切主题自然跟着变。
        bgArgb: block.bgArgb,
        isCodeBlock: block.kind == BlockKind.pre,
        height: blockH,
        imageSlots: _inlineImageSlots(runs, loadedImages),
        poolOwner: poolOwner,
        marker: block.marker,
        blockIndex: blockIndex,
        blockCharOffset: _blockLen0 - _totalLength(runs),
        cssBox: block.box,
      );
      noteFirstPage();
      items.add(item);
      _collectLinkRects(item, links);
      y += blockH;
      runs = const [];
      painter.dispose();
      break;
    }

    // 保留前 keep 行：把 painter 截到 cutPos，用同一套参数重排一次，
    // 这样交界处的行高与原来完全一致（直接用原 painter 画会带出下面的行）。
    final head = _sliceRuns(runs, 0, cutPos);
    final headPainter = _buildPainter(
      head,
      spec,
      colors,
      availW - lineIndent,
      fontFamily: typo.fontFamily,
      fontFamilyFallback: typo.fontFamilyFallback,
      latinFontFamily: typo.latinFontFamily,
      digitFontFamily: typo.digitFontFamily,
      fonts: typo.fonts,
      textAlign: align,
      isBlockCode: block.kind == BlockKind.pre,
    );
    headPainter.layout(
      minWidth: availW - lineIndent,
      maxWidth: availW - lineIndent,
    );
    final headItem = TextItem(
      x: leftPad + lineIndent,
      y: y,
      runs: head,
      spec: spec,
      colors: colors,
      availW: boxAvailW,
      paintWidth: availW,
      lineIndent: lineIndent,
      align: align,
      fontFamily: typo.fontFamily,
      fontFamilyFallback: typo.fontFamilyFallback,
      latinFontFamily: typo.latinFontFamily,
      digitFontFamily: typo.digitFontFamily,
      fonts: typo.fonts,
      text: headPainter.plainText,
      height: headPainter.height,
      bgArgb: block.bgArgb,
      isCodeBlock: block.kind == BlockKind.pre,
      imageSlots: _inlineImageSlots(head, loadedImages),
      marker: block.marker,
      blockIndex: blockIndex,
      blockCharOffset: _blockLen0 - _totalLength(runs),
      cssBox: block.box,
    );
    noteFirstPage();
    items.add(headItem);
    _collectLinkRects(headItem, links);
    onFragment?.call(
      pageIndex(),
      _blockLen0 - _totalLength(runs),
      items.length - 1,
    );
    _reportAnchorsForItem(onAnchor, headItem, pageIndex(), items.length - 1);
    if (quoteBar != null) {
      items.add(
        RuleItem(
          x: quoteBar.x,
          y: quoteBar.startY,
          width: 2.5,
          height: (y + headPainter.height) - quoteBar.startY,
          color: colors.quoteBar,
          tone: RuleTone.quoteBar,
        ),
      );
    }
    headPainter.dispose();

    final List<TextRun> beforeTrim = _sliceRuns(
      runs,
      cutPos,
      _totalLength(runs),
    );
    // 去掉切完之后开头多余的空格（中文里常有一个空格在断点处）。
    runs = _trimLeadingSpace(beforeTrim);
    // **字符起点要把"被 trim 掉的空格"算进去**（2026-11-16）。
    //
    // 锚点几何表记的是"这一段从块内第几个字符开始"。`_trimLeadingSpace` 会丢掉
    // 断点处的空格/换行，若只加 `cutPos`，**每跨一页就少算几个字符**，累积起来
    // 锚点就会被定位到更早的行 —— 用户实测"偏上几行"正是这个。
    if (_totalLength(runs) == 0) break;

    newPage();
    y = 0;
    // 续排的部分不再有首行缩进，也不再计入块间距。
    if (runs.isEmpty) break;
  }

  return y;
}

/// 排一个带正首行缩进的段落：原文不增删，逻辑上仍是一个 [TextItem]；
/// 物理上首行与其余行各用独立 TextPainter，首行独占缩进后的较窄宽度，
/// 后续行从块左沿按完整宽度排。这样不会产生 WidgetSpan/U+FFFC，也不改任何
/// TextPainter 字符偏移；选区、复制、锚点仍只见一份连续原文。
Future<double> _placeIndentedText({
  required Block block,
  required _BlockSpec spec,
  required EbookTypo typo,
  required LayoutColors colors,
  required TextAlign align,
  required double leftPad,
  required double availW,
  required double itemAvailW,
  required double availH,
  required double firstPageTop,
  required double firstIndent,
  required double y0,
  required List<TextRun> runs0,
  required List<PageItem> items,
  required List<PageLinkRect> links,
  required void Function() newPage,
  required void Function() noteFirstPage,
  required int Function() pageIndex,
  required void Function(int page, int start, int itemIndex)? onFragment,
  required void Function(String id, int page, int itemIndex, int ch)? onAnchor,
  required int? blockIndex,
  required int startOffset,
  required Map<String, ui.Image> imageSlotsLoaded,
  required Object? poolOwner,
}) async {
  double y = y0;
  bool emittedAny = false;
  double nextPageTop() => emittedAny ? 0.0 : firstPageTop;
  final int total0 = _totalLength(runs0);
  final double reducedW = availW - firstIndent;
  final bool code = block.kind == BlockKind.pre;
  final int minOrphans = math.max(1, math.min(1000, block.orphans ?? 2));
  final int minWidows = math.max(1, math.min(1000, block.widows ?? 2));
  final bool avoidInside = block.breakInsideAvoid == true;
  final List<TextPainter> _temps = <TextPainter>[];
  void _releaseTemps() {
    for (final TextPainter p in _temps) {
      p.dispose();
    }
    _temps.clear();
  }

  TextPainter layFirst(List<TextRun> rs) {
    final TextPainter p = _buildPainter(
      rs,
      spec,
      colors,
      reducedW,
      fontFamily: typo.fontFamily,
      fontFamilyFallback: typo.fontFamilyFallback,
      latinFontFamily: typo.latinFontFamily,
      digitFontFamily: typo.digitFontFamily,
      fonts: typo.fonts,
      textAlign: align,
      isBlockCode: code,
      maxLines: 1,
    )..layout(minWidth: reducedW, maxWidth: reducedW);
    _temps.add(p);
    return p;
  }

  TextPainter layFull(List<TextRun> rs) {
    final TextPainter p = _buildPainter(
      rs,
      spec,
      colors,
      availW,
      fontFamily: typo.fontFamily,
      fontFamilyFallback: typo.fontFamilyFallback,
      latinFontFamily: typo.latinFontFamily,
      digitFontFamily: typo.digitFontFamily,
      fonts: typo.fonts,
      textAlign: align,
      isBlockCode: code,
    )..layout(minWidth: availW, maxWidth: availW);
    _temps.add(p);
    return p;
  }

  // 先量出首行在较窄宽度下的断点；它只看前缀，因此随后独立重排余下全文
  // 不会改变第一行归属。首行只保留第一行的 painter，不能把整段 painter 当首行。
  final TextPainter narrowMeasure = _buildPainter(
    runs0,
    spec,
    colors,
    reducedW,
    fontFamily: typo.fontFamily,
    fontFamilyFallback: typo.fontFamilyFallback,
    latinFontFamily: typo.latinFontFamily,
    digitFontFamily: typo.digitFontFamily,
    fonts: typo.fonts,
    textAlign: align,
    isBlockCode: code,
  )..layout(minWidth: reducedW, maxWidth: reducedW);
  _temps.add(narrowMeasure);
  List<TextRun> firstRuns;
  List<TextRun> restRuns;
  final List<ui.LineMetrics> nlines = narrowMeasure.computeLineMetrics();
  if (nlines.length <= 1) {
    // 缩进后正好只有一行；或不得不在首行结束。整段就是首行。
    firstRuns = runs0;
    restRuns = const <TextRun>[];
  } else {
    final double cutY = _lineTop(nlines, 1);
    final int cut = narrowMeasure
        .getPositionForOffset(Offset(0, cutY))
        .offset
        .clamp(0, total0);
    if (cut <= 0 || cut >= total0) {
      firstRuns = runs0;
      restRuns = const <TextRun>[];
    } else {
      final List<TextRun> rawRest = _sliceRuns(runs0, cut, total0);
      final List<TextRun> trimmed = _trimLeadingSpace(rawRest);
      final int dropped = _totalLength(rawRest) - _totalLength(trimmed);
      firstRuns = _sliceRuns(runs0, 0, cut);
      if (dropped > 0) {
        firstRuns = <TextRun>[...firstRuns, ..._sliceRuns(rawRest, 0, dropped)];
      }
      restRuns = trimmed;
    }
  }
  final int firstLen = _totalLength(firstRuns);
  final TextPainter firstPainter = layFirst(firstRuns);
  final double h1 = firstPainter.height;

  // A long indented paragraph can exceed one page, so moveWhole below cannot
  // help. If even its first line does not fit the current page remainder it
  // must start on a fresh page instead of spilling into the bottom margin.
  if (h1 > availH - y + 0.01 && y > 0.01) {
    newPage();
    y = nextPageTop();
  }

  TextItem makeItem({
    required double top,
    required double height,
    required List<TextRun> runs,
    required List<_TextPiece> pieces,
    required String text,
    required int blockOffset,
  }) => TextItem(
    x: leftPad,
    y: top,
    runs: runs,
    spec: spec,
    colors: colors,
    availW: itemAvailW,
    lineIndent: 0,
    align: align,
    fontFamily: typo.fontFamily,
    fontFamilyFallback: typo.fontFamilyFallback,
    latinFontFamily: typo.latinFontFamily,
    digitFontFamily: typo.digitFontFamily,
    fonts: typo.fonts,
    text: text,
    height: height,
    bgArgb: block.bgArgb,
    isCodeBlock: code,
    imageSlots: _inlineImageSlots(runs, imageSlotsLoaded),
    poolOwner: poolOwner,
    marker: block.marker,
    blockIndex: blockIndex,
    blockCharOffset: blockOffset,
    cssBox: block.box,
    pieces: pieces,
  );

  void emit(TextItem item, int blockOffset) {
    emittedAny = true;
    noteFirstPage();
    items.add(item);
    _collectLinkRects(item, links);
    onFragment?.call(pageIndex(), blockOffset, items.length - 1);
    _reportAnchorsForItem(onAnchor, item, pageIndex(), items.length - 1);
  }

  final _TextPiece firstPiece = _TextPiece(
    runs: firstRuns,
    // Justify only stretches non-final lines. Give Flutter the following runs
    // (maxLines:1 still paints the first line only) so this line is stretched
    // to the narrowed first-line width; [length] keeps its logical extent exact.
    layoutRuns: align == TextAlign.justify && restRuns.isNotEmpty
        ? runs0
        : null,
    length: firstLen,
    start: 0,
    dx: firstIndent,
    dy: 0,
    maxWidth: reducedW,
    align: align,
    singleLine: true,
  );

  if (restRuns.isEmpty) {
    if (h1 > availH - y + 0.01 && y > 0.01) {
      newPage();
      y = nextPageTop();
    }
    final TextItem item = makeItem(
      top: y,
      height: h1,
      runs: firstRuns,
      pieces: <_TextPiece>[firstPiece],
      text: firstPainter.plainText,
      blockOffset: startOffset,
    );
    emit(item, startOffset);
    _releaseTemps();
    return y + h1;
  }

  final int restTotal = _totalLength(restRuns);
  final TextPainter restFull = layFull(restRuns);
  final List<ui.LineMetrics> restLines = restFull.computeLineMetrics();
  double spaceAfterFirst = availH - (y + h1);

  int fitRest(double room) {
    double used = 0;
    int n = 0;
    for (final ui.LineMetrics lm in restLines) {
      if (used + lm.height > room + 0.01) break;
      used += lm.height;
      n++;
    }
    return n;
  }

  // First-line painter height + all continuation lines on a fresh page.
  final double totalH = h1 + restFull.height;
  final bool totalFitsFresh = totalH <= availH + 0.01;

  // break-inside: avoid → move whole paragraph to a fresh page when it can fit
  // there. Orphans/widows infeasibility gets the same treatment.
  bool moveWhole =
      avoidInside && y > 0.01 && totalFitsFresh && totalH > availH - y + 0.01;
  if (!moveWhole &&
      restFull.height > spaceAfterFirst + 0.01 &&
      y > 0.01 &&
      totalFitsFresh) {
    final ({int keep, bool satisfied}) trial = _fragmentPlan(
      totalLines: 1 + restLines.length,
      canFit: 1 + fitRest(spaceAfterFirst),
      orphans: minOrphans,
      widows: minWidows,
    );
    if (!trial.satisfied) moveWhole = true;
  }
  if (moveWhole) {
    newPage();
    y = nextPageTop();
    spaceAfterFirst = availH - h1;
  }

  List<TextRun> headRuns;
  List<TextRun> tailRuns;
  TextPainter headPainter;
  if (restFull.height <= spaceAfterFirst + 0.01) {
    // Whole paragraph (first line + all rest) fits on this page.
    headRuns = restRuns;
    tailRuns = const <TextRun>[];
    headPainter = restFull;
  } else {
    final int maxRest = fitRest(spaceAfterFirst);
    final ({int keep, bool satisfied}) plan = _fragmentPlan(
      totalLines: 1 + restLines.length,
      canFit: 1 + maxRest,
      orphans: minOrphans,
      widows: minWidows,
    );
    final int keepRest = plan.keep - 1;
    int cut = 0;
    if (keepRest > 0) {
      cut = restFull
          .getPositionForOffset(Offset(0, _lineTop(restLines, keepRest)))
          .offset
          .clamp(0, restTotal);
    }
    if (cut <= 0 || cut >= restTotal) {
      // 当前页余高容不下满足约束的续行（或 orphans=1 只留首行）：
      // 首行单独留在本页，其余另起一页继续按同一套 orphans/widows 切。
      if (y < 0.01) y = nextPageTop();
      final TextItem onlyFirst = makeItem(
        top: y,
        height: h1,
        runs: firstRuns,
        pieces: <_TextPiece>[firstPiece],
        text: firstPainter.plainText,
        blockOffset: startOffset,
      );
      emit(onlyFirst, startOffset);
      y = 0;
      newPage();
      int tailStart = startOffset + firstLen;
      List<TextRun> tail = restRuns;
      while (tail.isNotEmpty) {
        final int oldLen = _totalLength(tail);
        final TextPainter p = layFull(tail);
        if (p.height <= availH + 0.01) {
          final TextItem item = makeItem(
            top: 0,
            height: p.height,
            runs: tail,
            pieces: <_TextPiece>[
              _TextPiece(
                runs: tail,
                layoutRuns: null,
                length: _totalLength(tail),
                start: 0,
                dx: 0,
                dy: 0,
                maxWidth: availW,
                align: align,
              ),
            ],
            text: p.plainText,
            blockOffset: tailStart,
          );
          emit(item, tailStart);
          y = p.height;
          break;
        }
        final List<ui.LineMetrics> ls = p.computeLineMetrics();
        double a = 0;
        int fit = 0;
        for (final ui.LineMetrics m in ls) {
          if (a + m.height > availH + 0.01) break;
          a += m.height;
          fit++;
        }
        final ({int keep, bool satisfied}) plan = _fragmentPlan(
          totalLines: ls.length,
          canFit: fit,
          orphans: minOrphans,
          widows: minWidows,
        );
        final int k = plan.keep < 1 ? 1 : plan.keep;
        int cp = p
            .getPositionForOffset(Offset(0, _lineTop(ls, k)))
            .offset
            .clamp(0, oldLen);
        if (cp <= 0 || cp >= oldLen) cp = oldLen;
        final List<TextRun> rawTail = _sliceRuns(tail, cp, oldLen);
        final List<TextRun> trimmedTail = _trimLeadingSpace(rawTail);
        final int dropped = _totalLength(rawTail) - _totalLength(trimmedTail);
        List<TextRun> head = _sliceRuns(tail, 0, cp);
        if (dropped > 0)
          head = <TextRun>[...head, ..._sliceRuns(rawTail, 0, dropped)];
        final TextPainter hp = layFull(head);
        final TextItem item = makeItem(
          top: 0,
          height: hp.height,
          runs: head,
          pieces: <_TextPiece>[
            _TextPiece(
              runs: head,
              layoutRuns: null,
              length: _totalLength(head),
              start: 0,
              dx: 0,
              dy: 0,
              maxWidth: availW,
              align: align,
            ),
          ],
          text: hp.plainText,
          blockOffset: tailStart,
        );
        emit(item, tailStart);
        y = hp.height;
        tail = trimmedTail;
        tailStart = tailStart + oldLen - _totalLength(tail);
        if (tail.isNotEmpty) {
          newPage();
          y = 0;
        }
      }
      _releaseTemps();
      return y;
    }
    final List<TextRun> rawTail = _sliceRuns(restRuns, cut, restTotal);
    final List<TextRun> trimmedTail = _trimLeadingSpace(rawTail);
    final int dropped = _totalLength(rawTail) - _totalLength(trimmedTail);
    headRuns = _sliceRuns(restRuns, 0, cut);
    if (dropped > 0)
      headRuns = <TextRun>[...headRuns, ..._sliceRuns(rawTail, 0, dropped)];
    tailRuns = trimmedTail;
    headPainter = layFull(headRuns);
  }

  final List<TextRun> combinedRuns = <TextRun>[...firstRuns, ...headRuns];
  final double combinedH = h1 + headPainter.height;
  final TextItem firstItem = makeItem(
    top: y,
    height: combinedH,
    runs: combinedRuns,
    pieces: <_TextPiece>[
      firstPiece,
      _TextPiece(
        runs: headRuns,
        layoutRuns: null,
        length: _totalLength(headRuns),
        start: firstLen,
        dx: 0,
        dy: h1,
        maxWidth: availW,
        align: align,
      ),
    ],
    text: firstPainter.plainText + headPainter.plainText,
    blockOffset: startOffset,
  );
  emit(firstItem, startOffset);
  y += combinedH;
  if (tailRuns.isEmpty) {
    _releaseTemps();
    return y;
  }

  newPage();
  y = 0;
  int tailStart = startOffset + firstLen + _totalLength(headRuns);
  List<TextRun> tail = tailRuns;
  while (tail.isNotEmpty) {
    final int oldLen = _totalLength(tail);
    final TextPainter p = layFull(tail);
    if (p.height <= availH + 0.01) {
      final TextItem item = makeItem(
        top: 0,
        height: p.height,
        runs: tail,
        pieces: <_TextPiece>[
          _TextPiece(
            runs: tail,
            layoutRuns: null,
            length: _totalLength(tail),
            start: 0,
            dx: 0,
            dy: 0,
            maxWidth: availW,
            align: align,
          ),
        ],
        text: p.plainText,
        blockOffset: tailStart,
      );
      emit(item, tailStart);
      final double resultHeight = p.height;
      _releaseTemps();
      return resultHeight;
    }
    final List<ui.LineMetrics> ls = p.computeLineMetrics();
    double a = 0;
    int fit = 0;
    for (final ui.LineMetrics m in ls) {
      if (a + m.height > availH + 0.01) break;
      a += m.height;
      fit++;
    }
    final ({int keep, bool satisfied}) plan = _fragmentPlan(
      totalLines: ls.length,
      canFit: fit,
      orphans: minOrphans,
      widows: minWidows,
    );
    final int k = plan.keep < 1 ? 1 : plan.keep;
    int cp = p
        .getPositionForOffset(Offset(0, _lineTop(ls, k)))
        .offset
        .clamp(0, oldLen);
    if (cp <= 0 || cp >= oldLen) cp = oldLen;
    final List<TextRun> rawTail = _sliceRuns(tail, cp, oldLen);
    final List<TextRun> trimmedTail = _trimLeadingSpace(rawTail);
    final int dropped = _totalLength(rawTail) - _totalLength(trimmedTail);
    List<TextRun> head = _sliceRuns(tail, 0, cp);
    if (dropped > 0)
      head = <TextRun>[...head, ..._sliceRuns(rawTail, 0, dropped)];
    final TextPainter hp = layFull(head);
    final TextItem item = makeItem(
      top: 0,
      height: hp.height,
      runs: head,
      pieces: <_TextPiece>[
        _TextPiece(
          runs: head,
          layoutRuns: null,
          length: _totalLength(head),
          start: 0,
          dx: 0,
          dy: 0,
          maxWidth: availW,
          align: align,
        ),
      ],
      text: hp.plainText,
      blockOffset: tailStart,
    );
    emit(item, tailStart);
    y = hp.height;
    tail = trimmedTail;
    tailStart = tailStart + oldLen - _totalLength(tail);
    if (tail.isNotEmpty) {
      newPage();
      y = 0;
    }
  }
  _releaseTemps();
  return y;
}

/// 把一个段落里的链接文字范围换算成纸面上的命中矩形。
///
/// 必须在**排版这一刻**算：段落本体按需从 LRU 池重建（见 [painterFor]），
/// 点击时再问「这一行那几个字在哪」等于把整段重排一遍。
/// 行内图片的 run 直接跳过 —— 它不是文字，没有可选的字符范围。
bool _hasLinkTextRun(TextItem item) {
  for (final _TextPiece piece in item._pieces) {
    for (final TextRun r in piece.runs) {
      final String? href = r.href;
      if (href == null || href.isEmpty) continue;
      // Linked inline images (e.g. the red 注 icon) occupy a visible glyph
      // box too; skipping imagePath made every such link unclickable.
      if (r.imagePath == null && r.text.trim().isEmpty) continue;
      return true;
    }
  }
  return false;
}

void _collectLinkRects(TextItem item, List<PageLinkRect> out) {
  // Only linked text needs selection boxes. Building native paragraphs for
  // every plain text item during layout fills the LRU with objects nobody
  // displays yet and raises native memory sharply.
  if (!_hasLinkTextRun(item)) return;
  final List<TextPaintFragment> fragments = _buildFreshFragments(item);
  try {
    for (final TextPaintFragment piece in fragments) {
      var offset = 0;
      final TextPainter painter = piece.painter;
      for (final r in piece.runs) {
        final start = offset;
        offset += r.text.length;
        final href = r.href;
        if (href == null || href.isEmpty) continue;
        if (r.imagePath == null && r.text.trim().isEmpty) continue;
        final boxes = painter.getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: offset),
          // max：矩形撑满行高。用默认的 tight 只有字身那一截，短链接的可点高度
          // 不到正文行高的一半，鼠标稍微偏一点就点不中。
          boxHeightStyle: ui.BoxHeightStyle.max,
        );
        for (final b in boxes) {
          if (b.right <= b.left || b.bottom <= b.top) continue;
          out.add(
            PageLinkRect(
              rect: ui.Rect.fromLTWH(
                item.x + piece.dx + b.left,
                item.y + piece.dy + b.top,
                b.right - b.left,
                b.bottom - b.top,
              ),
              href: href,
              noteRef: r.noteRef,
            ),
          );
        }
      }
    }
  } finally {
    _disposeDetachedFragments(fragments);
  }
}

/// 一个文字块的排版参数。
/// 列表符号列宽（正文字号的倍数）。
///
/// 0.9em 装得下 `•` 与两位编号（`12.`）；三位以上编号会略微压进正文左沿，
/// 但那种列表在真书里极少，为它把整列加宽会让所有列表都显得松。
const double kListMarkerColumnEm = 0.9;

class _BlockSpec {
  const _BlockSpec({
    required this.size,
    required this.lineHeight,
    required this.gapTop,
    required this.gapBottom,
    required this.leftPad,
    required this.weight,
    required this.heightRatio,
    this.useFirstLineIndent = false,
    this.markerColumnW = 0,
    this.letterSpacing,
    this.wordSpacing,
    this.decorationStyle,
    this.supScale = 0.72,
    this.isCodeBlock = false,
    this.textTransform,
  });

  final double size;
  final double lineHeight;
  final double gapTop;
  final double gapBottom;
  final double leftPad;

  /// 允许 null（默认字重）。
  final FontWeight? weight;

  /// line-height 倍数；用 TextStyle.height 表达。
  final double heightRatio;

  /// 每字符额外字距（pt）。null = 不加。
  final double? letterSpacing;

  /// 词间距（pt）：只加在词与词之间（英文），汉字之间不受影响。null = 不加。
  final double? wordSpacing;

  /// 装饰线样式原文（`wavy` / `dotted` / ...）。null = 实线。
  final String? decorationStyle;

  /// Visual case transform inherited for the block; null/none = unchanged.
  final String? textTransform;

  /// 上/下标 run 的字号倍率。1.0 = 与正文同大（读者选了「正常显示」）。
  ///
  /// 存进 spec 而不是现读 `EbookTypo`：`TextItem` 只持有 spec，重建 painter
  /// （池化路径）时拿不到 typo，倍率必须跟着 spec 走，否则重绘一次就变大小。
  final double supScale;

  /// 这一段是**块级代码**（`<pre>`）。
  ///
  /// 只用在绘制：行内 `<code>` 要给自己刷一层小底色，块级代码**不刷** ——
  /// 块已经有整块底色，再刷就变成「每行文字后面跟一块矩形」（用户 2026-11-27 截图）。
  final bool isCodeBlock;

  final bool useFirstLineIndent;

  /// 列表符号列的宽度（0 = 不是列表项）。正文从 `leftPad` 起排，符号画在
  /// `leftPad - markerColumnW` 到 `leftPad` 这一列里、右对齐贴着正文左沿。
  final double markerColumnW;

  /// 全量拷贝（表格缩小时用）。**加字段必须改这里** —— 手写构造漏一个字段，
  /// 表现就是「表格里那项样式悄悄丢了」，与 `TextItem.copyWith` 同一个坑。
  _BlockSpec copyWith({
    double? size,
    double? lineHeight,
    double? gapTop,
    double? gapBottom,
    double? leftPad,
    FontWeight? weight,
    double? heightRatio,
    bool? useFirstLineIndent,
    double? markerColumnW,
    double? letterSpacing,
    double? wordSpacing,
    String? decorationStyle,
    double? supScale,
    bool? isCodeBlock,
    String? textTransform,
  }) => _BlockSpec(
    size: size ?? this.size,
    lineHeight: lineHeight ?? this.lineHeight,
    gapTop: gapTop ?? this.gapTop,
    gapBottom: gapBottom ?? this.gapBottom,
    leftPad: leftPad ?? this.leftPad,
    weight: weight ?? this.weight,
    heightRatio: heightRatio ?? this.heightRatio,
    useFirstLineIndent: useFirstLineIndent ?? this.useFirstLineIndent,
    markerColumnW: markerColumnW ?? this.markerColumnW,
    letterSpacing: letterSpacing ?? this.letterSpacing,
    wordSpacing: wordSpacing ?? this.wordSpacing,
    decorationStyle: decorationStyle ?? this.decorationStyle,
    supScale: supScale ?? this.supScale,
    isCodeBlock: isCodeBlock ?? this.isCodeBlock,
    textTransform: textTransform ?? this.textTransform,
  );
}

/// 一个 run 在给定块级默认字重下真正送给排版的字重。注册嵌入字体时收集需求也走这里，
/// 避免“收集按 r.bold、渲染却还吃标题/表头 spec.weight”两套判据漂移。
FontWeight? _effectiveFontWeight(TextRun r, FontWeight? blockWeight) =>
    _cssFontWeight(r.fontWeight) ??
    (r.bold ? (blockWeight ?? FontWeight.w700) : blockWeight);

/// 解析后的实际可见内容会引用的作者字体需求（仅用于 EpubFontRegistry 按需注册）。
///
/// 遍历的就是随后 layoutChapter/_buildPainter 要排的同一批 Block/TextRun：正文、标题、
/// 嵌套 inline span 合并后的 run、列表项文字、引用、pre/code、脚注都已在 blocks[].runs；
/// 表格文字不在 Block.runs 而在每个 TableCell.runs，这里逐格收集，表头用与表格排版相同
/// 的 w700 块级字重。parseChapterHtml 在遍历时已丢弃 display:none 子树，故隐藏文字不在
/// blocks 中、不会产生需求。作者栈里每个声明了嵌入字体的族都产出需求，保留回退链，
/// 不会只取首族。返回的是逐 run 原始需求（可能重复），由注册表按描述符归并。
List<EpubFontUsage> collectEpubFontUsages(
  ChapterContent content,
  EbookTypo typo,
) {
  final List<EpubFontUsage> out = <EpubFontUsage>[];
  void addRuns(List<TextRun> runs, FontWeight? blockWeight) {
    for (final TextRun r in runs) {
      final List<String>? stack = r.fontFamilyStack;
      if (stack == null || stack.isEmpty) continue;
      final FontWeight? weight = _effectiveFontWeight(r, blockWeight);
      out.add(
        EpubFontUsage(
          stack: stack,
          weight: weight?.value ?? 400,
          italic: r.italic,
        ),
      );
    }
  }

  for (final Block b in content.blocks) {
    final TableData? table = b.table;
    if (table != null) {
      for (final TableRow row in table.rows) {
        for (final TableCell cell in row.cells) {
          addRuns(cell.runs, cell.isHeader ? FontWeight.w700 : null);
        }
      }
      continue;
    }
    addRuns(b.runs, _specForDefault(b, typo).weight);
  }
  return out;
}

FontWeight? _cssFontWeight(int? value) {
  if (value == null) return null;
  final int snapped = ((value / 100).round() * 100).clamp(100, 900);
  return switch (snapped) {
    100 => FontWeight.w100,
    200 => FontWeight.w200,
    300 => FontWeight.w300,
    400 => FontWeight.w400,
    500 => FontWeight.w500,
    600 => FontWeight.w600,
    700 => FontWeight.w700,
    800 => FontWeight.w800,
    _ => FontWeight.w900,
  };
}

/// `font-size` 文本 → pt。
///
/// **相对正文基准，不是相对父元素**：我们没有维护 CSS 继承链（书里 `em` 套 `em`
/// 的层级很浅，实测超过两层的极少）。宁可按基准算，也不引入整条继承链的复杂度。
double? _cssFontSize(String? spec, double bodySize) {
  if (spec == null) return null;
  final String v = spec.trim().toLowerCase();
  final double? n = double.tryParse(
    v.replaceAll(RegExp(r'[a-z%]+$'), '').trim(),
  );
  if (n == null || n <= 0) return null;
  if (v.endsWith('em')) return n * bodySize;
  if (v.endsWith('%')) return n / 100 * bodySize;
  if (v.endsWith('pt')) return n;
  if (v.endsWith('px')) return n * kCssPxToPt;
  return null;
}

/// `line-height` 文本 → 倍数（相对该块字号）。
double? _cssLineHeightRatio(String? spec, double size) {
  if (spec == null || size <= 0) return null;
  final String v = spec.trim().toLowerCase();
  final double? n = double.tryParse(
    v.replaceAll(RegExp(r'[a-z%]+$'), '').trim(),
  );
  if (n == null || n <= 0) return null;
  if (v.endsWith('%')) return n / 100;
  if (v.endsWith('px')) return (n * kCssPxToPt) / size;
  if (v.endsWith('pt')) return n / size;
  // 纯数字与 `em` 都是倍数。
  return n;
}

/// `letter-spacing` 文本 → pt（每个字符额外加的间距）。
/// `text-decoration-style` 原文 → Flutter 的 `TextDecorationStyle`。
///
/// 认不出来就当实线：宁可线是直的，也不要整条下划线消失。
TextDecorationStyle _decorationStyleOf(String? spec) => switch (spec) {
  'double' => TextDecorationStyle.double,
  'dotted' => TextDecorationStyle.dotted,
  'dashed' => TextDecorationStyle.dashed,
  'wavy' => TextDecorationStyle.wavy,
  _ => TextDecorationStyle.solid,
};

/// `word-spacing` 文本 → pt（词间距，不是字距）。
double? _cssWordSpacing(String? spec, double size) {
  if (spec == null) return null;
  final String v = spec.trim().toLowerCase();
  final double? n = double.tryParse(
    v.replaceAll(RegExp(r'[a-z%]+$'), '').trim(),
  );
  if (n == null || n == 0) return null;
  if (v.endsWith('em') || v.endsWith('rem')) return n * size;
  if (v.endsWith('px')) return n * kCssPxToPt;
  if (v.endsWith('pt')) return n;
  if (v.endsWith('%')) return n / 100 * size;
  return null;
}

/// Canonical text-shadow length token → paper pt, relative to the current run's
/// CSS font size for em/rem. Bare zero is valid; nonzero unitless/percentage is
/// rejected by the parser already. Returns null if somehow malformed.
double? _cssShadowLengthPt(String raw, double cssFontSize) {
  final RegExpMatch? m = RegExp(
    r'^([+-]?(?:(?:\d+(?:\.\d*)?)|(?:\.\d+)))(px|pt|em|rem)?$',
  ).firstMatch(raw.trim().toLowerCase());
  if (m == null) return null;
  final double? n = double.tryParse(m.group(1)!);
  if (n == null || !n.isFinite) return null;
  switch (m.group(2)) {
    case null:
      return n == 0 ? 0.0 : null;
    case 'px':
      return n * kCssPxToPt;
    case 'pt':
      return n;
    case 'em':
    case 'rem':
      return n * cssFontSize;
    default:
      return null;
  }
}

/// Actual dart:ui.Shadow in this SDK has only a `blurRadius` field (no
/// `blurSigma` constructor arg). Skia converts that field to Gaussian sigma as
/// `convertRadiusToSigma(r) = r * 0.57735 + 0.5` for r > 0, else 0; the same
/// conversion is used by `Shadow.blurSigma` and by ui.TextStyle shadow
/// encoding. CSS defines text-shadow blur radius R as Gaussian sigma = R/2.
/// Invert that conversion so the native sigma equals CSS R/2: field
/// `(R/2 - 0.5) / 0.57735`. For 0 < R <= 1 pt, sigma <= 0.5 is unrepresentable
/// (r=0 disables blur, any r>0 yields sigma > 0.5), so map to 0 (sharp).
double _cssShadowNativeBlurField(double cssBlurPt) {
  if (cssBlurPt <= 0) return 0.0;
  final double sigma = cssBlurPt / 2.0;
  if (sigma <= 0.5) return 0.0;
  return (sigma - 0.5) / 0.57735;
}

/// Canonical `text-shadow` → native ui.Shadows for one run. Returns null for
/// unspecified/none/empty so TextStyle.shadows stays null by default. Explicit
/// colors get the same dark-paper neutral inversion as decorationColor;
/// `currentColor` uses the run's actual inherited/inverted/theme ink.
List<ui.Shadow>? _cssTextShadows(
  String? spec,
  double cssFontSize,
  ui.Color currentTextColor,
  ui.Color paper,
) {
  if (spec == null || spec == 'none') return null;
  final List<ui.Shadow> out = <ui.Shadow>[];
  for (final String layer in spec.split(', ')) {
    final List<String> toks = layer.split(RegExp(r'\s+'));
    if (toks.length != 4) return null;
    final double? dx = _cssShadowLengthPt(toks[0], cssFontSize);
    final double? dy = _cssShadowLengthPt(toks[1], cssFontSize);
    final double? blurPt = _cssShadowLengthPt(toks[2], cssFontSize);
    if (dx == null || dy == null || blurPt == null || blurPt < 0) return null;
    ui.Color color;
    final String tok = toks[3];
    if (tok == 'currentColor') {
      color = currentTextColor;
    } else {
      final String hex = tok.startsWith('#') ? tok.substring(1) : '';
      int? argb;
      if (hex.length == 6) {
        final int? n = int.tryParse(hex, radix: 16);
        if (n != null) argb = 0xFF000000 | n;
      } else if (hex.length == 8) {
        final int? rgb = int.tryParse(hex.substring(0, 6), radix: 16);
        final int? a = int.tryParse(hex.substring(6, 8), radix: 16);
        if (rgb != null && a != null) argb = (a << 24) | rgb;
      }
      if (argb == null) return null;
      final ui.Color c = Color(argb);
      // Same dark-paper protection as explicit decorationColor: neutral ink
      // is flipped, chromatic author colors remain as authored.
      color = paper.computeLuminance() < 0.4 ? invertBlackWhiteColor(c) : c;
    }
    out.add(
      ui.Shadow(
        color: color,
        offset: ui.Offset(dx, dy),
        blurRadius: _cssShadowNativeBlurField(blurPt),
      ),
    );
  }
  return out.isEmpty ? null : out;
}

double? _cssLetterSpacing(String? spec, double size) {
  if (spec == null) return null;
  final String v = spec.trim().toLowerCase();
  final double? n = double.tryParse(
    v.replaceAll(RegExp(r'[a-z%]+$'), '').trim(),
  );
  if (n == null) return null;
  if (v.endsWith('em')) return n * size;
  if (v.endsWith('px')) return n * kCssPxToPt;
  if (v.endsWith('pt')) return n;
  return null;
}

/// 块级排版规格。
///
/// 外面这层只做一件事：把作者写的 `font-size` / `line-height` / `letter-spacing`
/// 覆盖到「按块类型算出来的默认规格」上 —— 免得每个 `case` 里各写一遍。
_BlockSpec _specFor(Block block, EbookTypo typo) {
  final _BlockSpec raw = _specForDefault(block, typo);
  // Parsed blocks carry inherited computed author sizing (nested div/p em and
  // % compound, px/pt parents provide children's basis). Manually-constructed
  // Blocks without it keep the legacy raw spec-relative-to-reader path.
  final double? fs = block.resolvedFontSize != null
      ? _resolvedFontSize(block, typo)
      : _cssFontSize(block.fontSizeSpec, typo.bodySize);
  final double size = fs ?? raw.size;
  final double? lh = _cssLineHeightRatio(block.lineHeightSpec, size);
  final double ratio = lh ?? raw.heightRatio;
  final double? ls = _cssLetterSpacing(block.letterSpacingSpec, size);
  final double? ws = _cssWordSpacing(block.wordSpacingSpec, size);
  // 上/下标倍率由**全局开关**决定，与块级 CSS 无关 ⟹ 每次都要过一遍。
  final double supScale = typo.footnoteShrink ? 0.72 : 1.0;
  // 探针：开关到底有没有进排版（用户 2026-12-01：「这个开关点了没有响应」）。
  // 打印的是**数值**：shrink 的值与算出来的倍率，一次运行就能定死。
  Log.instance.layoutTrace(
    'font',
    'SUP-SPEC shrink=' +
        typo.footnoteShrink.toString() +
        ' scale=' +
        supScale.toStringAsFixed(2) +
        ' size=' +
        size.toStringAsFixed(1),
  );
  return _BlockSpec(
    size: size,
    // `lineHeight` 是行高像素，必须与 `size × ratio` 一起变，否则首行位置会错。
    lineHeight: size * ratio,
    gapTop: raw.gapTop,
    gapBottom: raw.gapBottom,
    leftPad: raw.leftPad,
    weight: raw.weight,
    heightRatio: ratio,
    useFirstLineIndent: raw.useFirstLineIndent,
    markerColumnW: raw.markerColumnW,
    letterSpacing: ls,
    wordSpacing: ws,
    decorationStyle: block.textDecorationStyle,
    supScale: supScale,
    isCodeBlock: raw.isCodeBlock,
    textTransform: block.textTransform,
  );
}

_BlockSpec _specForDefault(Block block, EbookTypo typo) {
  final base = typo.bodySize;
  switch (block.kind) {
    case BlockKind.heading:
      final idx = (block.level - 1).clamp(0, typo.headingScale.length - 1);
      final size = base * typo.headingScale[idx];
      return _BlockSpec(
        size: size,
        lineHeight: size * 1.32,
        gapTop: base * (idx == 0 ? 1.5 : typo.headingGapTop),
        gapBottom: base * typo.headingGapBottom,
        leftPad: 0,
        weight: idx <= 1 ? FontWeight.w700 : FontWeight.w600,
        heightRatio: 1.32,
      );
    case BlockKind.listItem:
      // 列表 = **两列**（用户裁定 2026-11-07：「列表限制要靠列」）：
      //   左列 = 项目符号/编号（markerColumnW 宽，右对齐贴着正文左沿）
      //   右列 = 正文（leftPad 之后）
      // leftPad 里已经含 typo.listIndent（每层缩进），marker 列再往外让出
      // markerColumnW —— 符号落在缩进里，正文起点与普通段落对齐。
      return _BlockSpec(
        size: base,
        lineHeight: base * typo.lineHeight,
        gapTop: base * 0.16,
        gapBottom: base * 0.16,
        leftPad: block.indent + typo.listIndent,
        weight: null,
        heightRatio: typo.lineHeight,
        markerColumnW: base * kListMarkerColumnEm,
      );
    case BlockKind.quote:
      return _BlockSpec(
        size: base * 0.95,
        lineHeight: base * 0.95 * typo.lineHeight,
        gapTop: base * 0.5,
        gapBottom: base * 0.5,
        leftPad: block.quoteDepth * typo.quoteIndent,
        weight: null,
        heightRatio: typo.lineHeight,
      );
    case BlockKind.pre:
      return _BlockSpec(
        size: base * typo.preSize,
        lineHeight: base * typo.preSize * 1.5,
        gapTop: base * 0.5,
        gapBottom: base * 0.5,
        leftPad: base * 0.6,
        weight: null,
        heightRatio: 1.5,
        isCodeBlock: true,
      );
    case BlockKind.paragraph:
    default:
      return _BlockSpec(
        size: base,
        lineHeight: base * typo.lineHeight,
        gapTop: base * typo.paragraphGap,
        gapBottom: 0,
        leftPad: 0,
        weight: null,
        heightRatio: typo.lineHeight,
        useFirstLineIndent: true,
      );
  }
}

/// CSS `text-transform` for inline text. Only one-code-unit -> one-code-unit
/// mappings are applied; expansions such as German ß -> SS fall back to the
/// original character so UTF-16 offsets and note anchors never move.
/// `atWordStart` is carried across runs so `hello <b>world</b>` capitalizes both.
({String text, bool wordStart}) _applyTextTransform(
  String input,
  String? mode,
  bool atWordStart,
) {
  bool wordStartAfterOriginal() {
    var next = atWordStart;
    for (final int cu in input.codeUnits) {
      final String ch = String.fromCharCode(cu);
      final bool cased = ch.toLowerCase() != ch.toUpperCase();
      final bool digit = cu >= 0x30 && cu <= 0x39;
      final bool connector = cu == 0x27 || cu == 0x2019;
      if (cased || digit) {
        next = false;
      } else if (!connector) {
        next = true;
      }
    }
    return next;
  }

  if (input.isEmpty) return (text: input, wordStart: atWordStart);
  if (mode == null || mode == 'none') {
    // Even an untransformed run must update wordStart for a following
    // capitalized span in the same paragraph.
    return (text: input, wordStart: wordStartAfterOriginal());
  }
  if (mode == 'full-width') {
    // CSS Text full-width: printable ASCII -> fullwidth forms; typing space ->
    // ideographic space. One code unit in, one out preserves anchors and slices.
    final List<int> units = List<int>.of(input.codeUnits);
    for (int i = 0; i < units.length; i++) {
      final int cu = units[i];
      if (cu == 0x20) {
        units[i] = 0x3000;
      } else if (cu >= 0x21 && cu <= 0x7E) {
        units[i] = cu + 0xFEE0;
      }
    }
    return (
      text: String.fromCharCodes(units),
      wordStart: wordStartAfterOriginal(),
    );
  }
  final StringBuffer out = StringBuffer();
  var start = atWordStart;
  for (final int cu in input.codeUnits) {
    final String original = String.fromCharCode(cu);
    final String lower = original.toLowerCase();
    final String upper = original.toUpperCase();
    final bool cased = lower != upper;
    final bool digit = cu >= 0x30 && cu <= 0x39;
    final bool connector = cu == 0x27 || cu == 0x2019; // apostrophe inside word
    if (mode == 'uppercase' || mode == 'lowercase') {
      final String mapped = mode == 'uppercase' ? upper : lower;
      out.write(mapped.length == 1 ? mapped : original);
      if (cased || digit) {
        start = false;
      } else if (!connector) {
        start = true;
      }
    } else if (mode == 'capitalize') {
      if (cased) {
        final String mapped = start ? upper : original;
        out.write(mapped.length == 1 ? mapped : original);
        start = false;
      } else {
        out.write(original);
        if (digit) {
          start = false;
        } else if (!connector) {
          start = true;
        }
      }
    } else {
      out.write(original);
      if (cased || digit) {
        start = false;
      } else if (!connector) {
        start = true;
      }
    }
  }
  return (text: out.toString(), wordStart: start);
}

/// 第 [index] 行的顶部 y 坐标。index 用行高累加算，
/// 比读 LineMetrics.baseline 稳（baseline 受 leading 分配影响，
/// 不同平台下可能偏几像素，累积起来就对不上断点了）。
double _lineTop(List<LineMetrics> lines, int index) {
  var y = 0.0;
  for (var i = 0; i < index && i < lines.length; i++) {
    y += lines[i].height;
  }
  return y;
}

TextPainter _buildPainter(
  List<TextRun> runs,
  _BlockSpec spec,
  LayoutColors colors,
  double maxWidth, {
  String? fontFamily,
  List<String>? fontFamilyFallback,
  String? latinFontFamily,
  String? digitFontFamily,
  EpubFontRegistry? fonts,
  TextAlign textAlign = TextAlign.left,

  /// 这一段属于**块级代码**（`<pre>`）⟹ 不再逐 run 刷行内 code 底色。
  bool isBlockCode = false,
  // 量「一行到底有多宽」时要换成 longestLine：parent 的宽度恒等于约束宽度，
  // 拿来估算列宽会得到「每列都想要整页宽」这种没用的数。
  TextWidthBasis textWidthBasis = TextWidthBasis.parent,
  int? maxLines,
}) {
  // 可变字体的字重轴。不加这一句，`NotoSansSC-VF.ttf` 会拿它的**默认实例
  // （Thin 100）**出图：Flutter 只按 fontWeight 挑字面，从不主动去动 `wght` 轴，
  // 于是整本书都印成了最细的那一档。详见 `demo/tokens.dart` 的 `kFontVariations`。
  final double rootWeight = (spec.weight ?? FontWeight.w400).value.toDouble();
  List<FontVariation> vf(double w) => <FontVariation>[FontVariation('wght', w)];

  final spans = <TextSpan>[];
  var wordStart = true;
  for (final r in runs) {
    // 行内图片的占位符不是可变换文字，并中断当前单词。
    final bool isImage = r.imagePath != null;
    final String? transform = r.textTransform ?? spec.textTransform;
    final ({String text, bool wordStart}) shownRun = isImage
        ? (text: r.text, wordStart: wordStart)
        : _applyTextTransform(r.text, transform, wordStart);
    final String shownText = shownRun.text;
    wordStart = isImage ? true : shownRun.wordStart;
    // 上/下标缩到 0.72（比 `<small>` 的 0.82 更小，肉眼能分辨），
    // 同时交给 OpenType 去抬/降基线（字体有 `sups`/`subs` 特性时是真上下标）。
    final bool isSupSub = r.sup || r.sub;
    // **探针**：上下标有没有传到绘制层（用户 2026-11-27 截图：`mc2` 看不出上标）。
    if (r.sup || r.sub) {
      // 打**实际生效**的字号：早先这里写死 `spec.size * 0.72`，不管开关都
      // 报 0.72，把「开关没反应」的判断带偏了两轮（用户 2026-12-01）。
      Log.instance.info(
        'font',
        'SUP-RUN sup=' +
            r.sup.toString() +
            ' sub=' +
            r.sub.toString() +
            ' shrink=' +
            spec.supScale.toStringAsFixed(2) +
            ' text=' +
            (r.text.length > 6 ? r.text.substring(0, 6) : r.text) +
            ' size=' +
            (spec.size * spec.supScale).toStringAsFixed(1),
      );
    }
    final double cssFontSize =
        r.fontSizeAbsolutePt ??
        (r.fontSizeScale != null ? spec.size * r.fontSizeScale! : spec.size);
    final double size = isImage
        ? (r.imageWidth ?? spec.size)
        : (isSupSub
              ? cssFontSize * spec.supScale
              : (r.small ? cssFontSize * 0.82 : cssFontSize));
    // **只有链接需要自带颜色**（它要与正文不同）；其余 run 一律不写 color，
    // 直接继承根 span。这样「换主题」只需要改根一处 —— 不必递归整棵 span 树。
    //
    // 早先每个 run 都写死 color: colors.text，于是换色必须逐层递归改，漏一层
    // 就出现「探针读到新色、屏幕还是旧色」。让继承来负责，这个坑就不存在了。
    // **书的颜色也要带上**（用户 2026-11-27：「书里很多样式它都没有显示出来」）。
    //
    // 优先级：链接色 > 作者写的 `color:` > 不写（继承根 span 的主题色）。
    //
    // **深色纸保护**：作者写的固定颜色是按白纸设计的，深纸上一律用会把黑字
    // 写在深底上（看不见）。判据用亮度而不是「主题是否深色」：浅色也分暗黄纸，
    // 而书里写 `#333` 在暗黄纸上仍然可读。
    // 只挡「太暗」的：亮度 < 0.28 且纸本身也暗 ⟹ 放弃作者颜色，退回主题色。
    Color? bookColor;
    if (r.colorArgb != null) {
      final Color c = Color(r.colorArgb!);
      // Explicit neutral colors use the same black/white display mapping as ink.
      // Chromatic author colors remain unchanged.
      bookColor = colors.paper.computeLuminance() < 0.4
          ? invertBlackWhiteColor(c)
          : c;
    }
    final Color? ownColor = r.link ? colors.link : bookColor;
    // Actual ink for currentColor shadows: authored/inverted/link color when
    // set, otherwise the root span's theme text color (never null).
    final ui.Color currentTextColor = ownColor ?? colors.text;
    Color? explicitDecoration;
    if (r.decorationColorArgb != null) {
      final Color c = Color(r.decorationColorArgb!);
      explicitDecoration = colors.paper.computeLuminance() < 0.4
          ? invertBlackWhiteColor(c)
          : c;
    }
    // 次要文字（图注之类）压暗一档，视线才不会在装饰文字上停留。
    final FontWeight? weight = _effectiveFontWeight(r, spec.weight);
    final List<ui.FontFeature> features = <ui.FontFeature>[];
    if (isSupSub) {
      features.add(
        r.sup
            ? const ui.FontFeature.superscripts()
            : const ui.FontFeature.subscripts(),
      );
    }
    if (!isImage) {
      if (r.fontKerning == 'none') {
        features.add(const ui.FontFeature.disable('kern'));
      } else if (r.fontKerning == 'normal') {
        features.add(const ui.FontFeature.enable('kern'));
      }
      final String? ligatures = r.fontVariantLigatures;
      if (ligatures != null && ligatures != 'normal') {
        final Map<String, bool> states = <String, bool>{};
        for (final String token in ligatures.split(RegExp(r'\s+'))) {
          if (token == 'none') {
            for (final String tag in <String>[
              'liga',
              'clig',
              'dlig',
              'hlig',
              'calt',
            ]) {
              states[tag] = false;
            }
          } else if (token == 'common-ligatures') {
            states['liga'] = true;
            states['clig'] = true;
          } else if (token == 'no-common-ligatures') {
            states['liga'] = false;
            states['clig'] = false;
          } else if (token == 'discretionary-ligatures') {
            states['dlig'] = true;
          } else if (token == 'no-discretionary-ligatures') {
            states['dlig'] = false;
          } else if (token == 'historical-ligatures') {
            states['hlig'] = true;
          } else if (token == 'no-historical-ligatures') {
            states['hlig'] = false;
          } else if (token == 'contextual') {
            states['calt'] = true;
          } else if (token == 'no-contextual') {
            states['calt'] = false;
          }
        }
        for (final MapEntry<String, bool> e in states.entries) {
          features.add(
            e.value
                ? ui.FontFeature.enable(e.key)
                : ui.FontFeature.disable(e.key),
          );
        }
      }
      // High-level font-variant-caps -> standard OpenType case features.
      // Explicit `normal` reset sentinel is simply absent from this map, so a
      // child normal produces no inherited caps tag. Independent from numeric.
      const Map<String, List<String>> capsTags = <String, List<String>>{
        'small-caps': <String>['smcp'],
        'all-small-caps': <String>['smcp', 'c2sc'],
        'petite-caps': <String>['pcap'],
        'all-petite-caps': <String>['pcap', 'c2pc'],
        'unicase': <String>['unic'],
        'titling-caps': <String>['titl'],
      };
      final List<String>? caps = capsTags[r.fontVariantCaps];
      if (caps != null) {
        for (final String tag in caps) {
          features.add(ui.FontFeature.enable(tag));
        }
      }
      // High-level font-variant-numeric -> standard OpenType figures/fractions
      // /ordinal/zero features. Parser has already normalized combos and held
      // `normal` as an explicit reset sentinel (no tags emitted here). This is
      // independent from caps and kerning/ligatures.
      const Map<String, String> numericTags = <String, String>{
        'lining-nums': 'lnum',
        'oldstyle-nums': 'onum',
        'proportional-nums': 'pnum',
        'tabular-nums': 'tnum',
        'diagonal-fractions': 'frac',
        'stacked-fractions': 'afrc',
        'ordinal': 'ordn',
        'slashed-zero': 'zero',
      };
      final String? numeric = r.fontVariantNumeric;
      if (numeric != null && numeric != 'normal') {
        for (final String token in numeric.split(RegExp(r'\s+'))) {
          final String? tag = numericTags[token];
          if (tag != null) features.add(ui.FontFeature.enable(tag));
        }
      }
      // Low-level OpenType settings take precedence for matching tags over
      // high-level kerning/ligature/caps/numeric properties on the same run.
      // It removes+replaces same-tag high-level entries below; unrelated tags
      // from other independent high-level properties stay intact.
      final String? rawSettings = r.fontFeatureSettings;
      if (rawSettings != null && rawSettings != 'normal') {
        for (final String entry in rawSettings.split(', ')) {
          final List<String> pair = entry.split(' ');
          if (pair.length != 2) continue;
          final int? value = int.tryParse(pair[1]);
          if (value == null) continue;
          features.removeWhere((ui.FontFeature f) => f.feature == pair[0]);
          features.add(ui.FontFeature(pair[0], value));
        }
      }
    }
    // 作者 font-family 栈 → 本书已注册的嵌入字面（按 run 字重/斜体选面）。
    // 只认嵌入字体：未声明/缺文件/仅 local() 的族跳过；整栈不可用 → 旧行为原样。
    final List<String>? authorFonts = fonts?.authorFamilyChain(
      r.fontFamilyStack,
      weight: weight?.value ?? 400,
      italic: r.italic,
    );
    final bool authorStyled = authorFonts != null && authorFonts.isNotEmpty;
    final TextStyle runStyle = TextStyle(
      fontSize: size,
      // Author inline overrides apply per run; otherwise inherit block spacing.
      letterSpacing: isImage
          ? null
          : (r.letterSpacingSpec != null
                ? _cssLetterSpacing(r.letterSpacingSpec, cssFontSize)
                : spec.letterSpacing),
      // 作者写的 `word-spacing`：只影响词间距（英文单词之间），汉字之间不受影响
      // —— 这与浏览器一致，也是它能和 letter-spacing 分工的原因。
      wordSpacing: isImage
          ? null
          : (r.wordSpacingSpec != null
                ? _cssWordSpacing(r.wordSpacingSpec, cssFontSize)
                : spec.wordSpacing),
      height: isImage
          ? ((r.imageHeight ?? size) / size).clamp(0.01, 1000.0)
          : spec.heightRatio,
      color: isImage ? const Color(0x00000000) : ownColor,
      fontWeight: weight,
      fontStyle: r.italic ? FontStyle.italic : FontStyle.normal,
      // 上下标：字体支持 OpenType `sups`/`subs` 就渲染成真上/下标；
      // 不支持时至少字号已缩到 0.72（明显小于正文与 `<small>`）。
      fontFeatures: features.isEmpty ? null : features,
      // Native text shadows are glyph paint only: they never affect advances,
      // line breaking or pagination geometry. Inline image placeholders ignore
      // them just like decoration.
      shadows: isImage
          ? null
          : _cssTextShadows(
              r.textShadow,
              cssFontSize,
              currentTextColor,
              colors.paper,
            ),
      decoration: isImage ? null : _decoration(r),
      // 作者写的线条样式（`wavy` / `dotted` / `dashed` / `double`）。
      // 只有真的画了线才给样式，否则 Flutter 会为无装饰的 run 也建一条样式。
      decorationStyle: (isImage || _decoration(r) == null)
          ? null
          : _decorationStyleOf(r.decorationStyle ?? spec.decorationStyle),
      decorationColor: explicitDecoration ?? ownColor,
      // 正文字体必须显式给：这里是自建 TextPainter，不经过 ThemeData，
      // 留空就会落到平台默认字体 —— 桌面 Web 上只有 Roboto，中文全是豆腐块。
      // 等宽字体必须给**具体族名**（用户 2026-11-27：「代码块这里为啥没有那种
      // widget 可以单独渲染代码的」—— 截图里 `if (x < 3)` 的字符宽窄不一，
      // 说明当下根本没走到等宽字体）。
      //
      // Flutter 在 Windows 上不解析 CSS 泛名 `monospace`（它不是系统里注册的族名）
      // ⟹ 静默回落到正文字体 ⟹ 看起来跟普通段落一样。Consolas 是 Windows 自带，
      // 找不到时再依次试 Courier New / 通用 monospace。
      // 作者声明了可用的嵌入字体时它优先（含作者给代码块指定的嵌入等宽字体）；
      // 否则保持旧的 r.code→Consolas / 读者字体，逐像素不变。
      fontFamily: authorStyled
          ? authorFonts.first
          : (r.code ? 'Consolas' : fontFamily),
      // 光有族名不够。自带的那一份只覆盖中日韩，韩文 / 阿拉伯 / 泰文 / 天城文
      // 要交给系统字体 —— 回落链必须在这里也给一遍，否则这一层的 fontFamily
      // 会把根样式上的回落链顶掉，非中文的书还是整篇豆腐块。
      // 嵌入字面缺字形时：同栈后面的嵌入字面 → 读者字体 → 读者回落链；
      // 代码 run 仍保留 Consolas 等宽链兜底。
      fontFamilyFallback: authorStyled
          ? <String>[
              ...authorFonts.skip(1),
              if (!r.code && fontFamily != null && fontFamily.isNotEmpty)
                fontFamily,
              if (r.code) ...const <String>[
                'Consolas',
                'Courier New',
                'monospace',
              ],
              if (fontFamilyFallback != null) ...fontFamilyFallback,
            ]
          : (r.code
                ? const <String>['Consolas', 'Courier New', 'monospace']
                : fontFamilyFallback),
      fontVariations: vf(weight?.value.toDouble() ?? rootWeight),
      // 行内背景：作者 span/mark 的底色优先；没有作者底色时，行内代码才用主题
      // codeBackground。块级代码不刷逐 run 底色（由 TextItem.bgArgb 负责）。
      background: !isImage
          ? (r.bgArgb != null
                ? (Paint()
                    ..color = _inlineBackgroundColor(r.bgArgb!, colors.paper))
                : (r.code && !isBlockCode
                      ? (Paint()..color = colors.codeBackground)
                      : null))
          : null,
    );
    // **中英双字体切分**（用户 2026-11-24）。
    //
    // 两条硬防护：
    //   · 行内图片（`isImage`）**不切** —— 占位符 U+3000 的字号被设成图片宽度，
    //     切走会让宽度不再是 1em ⟹ 图片位置漂。
    //   · 行内代码（`r.code`）**不切** —— monospace 不能被英文字体覆盖。
    // **上/下标走 Unicode 字形替换**（用户 2026-11-27：「我不相信上下标只能这么
    // 选择，肯定还有更好的办法」）。
    //
    // 为什么不用 `FontFeature.superscripts()` 独扛：中文阅读字体没有 `sups`/`subs`
    // 特性，特性被静默忽略 ⟹ 只剩「字号缩小」，基线不动 ⟹ 看不出是上标。
    // Unicode 的 ² ³ ₂ 是**独立码位**，任何字体缺字形都能走回落链。
    //
    // **必须和 `isImage || r.code` 一样跳过字体切分**：`_splitByScript` 会按
    // 「数字走 digitFont、拉丁走 latinFont」重新分配字体，而上/下标字符属于
    // U+2070..U+209C（既不是数字也不是拉丁），会被分到正文字体上 —— 那样
    // 同一个上标里 `2` 和 `+` 可能落到两种字体，大小与基线都不一致。
    if (isImage || r.code || isSupSub) {
      final String shown = isImage
          ? r.text
          : isSupSub
          ? _substituteSupSub(shownText, sup: r.sup)
          : shownText;
      spans.add(TextSpan(text: shown, style: runStyle));
    } else {
      spans.addAll(
        _splitByScript(
          shownText,
          runStyle,
          // 作者嵌入字体整段用它（latin/digit 同主族 → 普通文字不切）；制表符仍由
          // _splitByScript 的 symbol 分支走原矢量/透明 span 逻辑。读者字体路径不动。
          authorStyled ? runStyle.fontFamily : latinFontFamily,
          digit: authorStyled ? runStyle.fontFamily : digitFontFamily,
          fallbackColor: currentTextColor,
        ),
      );
    }
  }
  return TextPainter(
    text: TextSpan(
      style: TextStyle(
        fontSize: spec.size,
        height: spec.heightRatio,
        color: colors.text,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
        fontVariations: vf(rootWeight),
      ),
      children: spans,
    ),
    textDirection: TextDirection.ltr,
    textAlign: textAlign,
    textWidthBasis: textWidthBasis,
    maxLines: maxLines,
  );
}

// ── 表格 ────────────────────────────────────────────────────────────────

/// 这个字符该用中文字体吗？（中英双字体切分用）
///
/// 用户 2026-11-24 定的规则：CJK / 中文标点 → 中文字体；数字 / 拉丁 → 英文字体。
///
/// **顺序有讲究：全角判断在最前**。全角数字（U+FF10-FF19）和全角字母
/// （U+FF21-FF3A）看着像「数字/字母」，但它们是全角宽度的 —— 归英文字体会
/// 让宽度从全角变半角，整段版面错乱。
/// 这个字符该用哪一类字体？（中英双字体 + 数字字体切分用）
///
/// 用户 2026-11-24 定的规则：CJK / 中文标点 → 中文字体；数字 → 数字字体
/// （默认跟英文）；其余 → 英文字体。
///
/// **顺序有讲究：全角判断在最前**。全角数字（U+FF10-FF19）和全角字母
/// （U+FF21-FF3A）看着像「数字/字母」，但它们是全角宽度的 —— 归英文字体会
/// 让宽度从全角变半角，整段版面错乱。
const String _kBoxDrawingFontFamily = 'Cascadia Mono';
const List<String> _kBoxDrawingFallback = <String>[
  'Cascadia Mono',
  'Cascadia Code',
  'Consolas',
];

bool _isBoxDrawingChar(int c) => c >= 0x2500 && c <= 0x257F;

/// Light box-drawing glyphs painted as exact strokes. Their transparent
/// native spans still supply advances and selection boxes; coloured strokes
/// are drawn over those boxes so scaling/zoom never breaks junctions.
bool _isVectorBoxDrawing(int c) =>
    c == 0x2500 || // ─ horizontal
    c == 0x2502 || // │ vertical
    c == 0x250C || // ┌
    c == 0x2510 || // ┐
    c == 0x2514 || // └
    c == 0x2518 || // ┘
    c == 0x251C || // ├
    c == 0x2524 || // ┤
    c == 0x252C || // ┬
    c == 0x2534 || // ┴
    c == 0x2540; // ┼

_FontClass _fontClassOf(int c) {
  // Box-drawing/alignment glyphs need a tall, consistent terminal font. The
  // regular reader fonts draw U+2502 as a short em-height stroke, leaving
  // visible gaps between successive 17pt code lines (tree cannot connect).
  if (_isBoxDrawingChar(c)) return _FontClass.symbol;
  // 全角字符（含全角数字/字母/标点）一律中文。
  if (c >= 0xFF00 && c <= 0xFFEF) return _FontClass.cjk;
  // CJK 标点（含 U+3000 表意空格）—— 与汉字同类，避免断行切开。
  if (c >= 0x3000 && c <= 0x303F) return _FontClass.cjk;
  // 汉字。
  if (c >= 0x4E00 && c <= 0x9FFF) return _FontClass.cjk; // 统一表意
  if (c >= 0x3400 && c <= 0x4DBF) return _FontClass.cjk; // 扩展 A
  if (c >= 0xF900 && c <= 0xFAFF) return _FontClass.cjk; // 兼容表意
  // 假名。
  if (c >= 0x3040 && c <= 0x30FF) return _FontClass.cjk;
  // 谚文。
  if (c >= 0xAC00 && c <= 0xD7AF) return _FontClass.cjk;
  // **半角数字**（用户 2026-11-24：「把数字跟着中英文哪个字体交给用户，或者是
  // 数字可以用第三种字体」）。全角数字已在最前面归中文，走不到这里。
  if (c >= 0x30 && c <= 0x39) return _FontClass.digit;
  return _FontClass.latin;
}

/// 字符的字体归属。
enum _FontClass { cjk, latin, digit, symbol }

/// 把一段文字按脚本切成多个 [TextSpan]（中英双字体 + 数字字体）。
///
/// [base] 是原样式（含字号/行高/颜色/装饰/字重），切分**只改 fontFamily**，
/// 其余全部继承 —— 否则链接会半截变色、行高会跳。
///
/// [latin] 为 null / 空 / 与 [base.fontFamily] 相同时**不切**，直接返回单 span。
///
/// [digit] 是数字字体：null / 空 ⟹ 跟 [latin]；与 [base.fontFamily] 相同 ⟹
/// 跟中文；其它 ⟹ 第三种字体。
///
/// **只切不改**：一个字符都不增删（选区/锚点靠扁平字符索引）。
List<TextSpan> _splitByScript(
  String text,
  TextStyle base,
  String? latin, {
  String? digit,
  ui.Color? fallbackColor,
}) {
  final bool hasSymbol = text.runes.any(_isBoxDrawingChar);
  if ((latin == null || latin.isEmpty || latin == base.fontFamily) &&
      !hasSymbol) {
    return <TextSpan>[TextSpan(text: text, style: base)];
  }
  if (text.isEmpty) return <TextSpan>[TextSpan(text: text, style: base)];

  // 数字字体解析：空 ⟹ 跟英文；等于中文字体 ⟹ 跟中文；其它 ⟹ 第三种。
  final String? digitFont = (digit == null || digit.isEmpty) ? latin : digit;
  final String latinFont = (latin == null || latin.isEmpty)
      ? (base.fontFamily ?? '')
      : latin;

  String fontOf(_FontClass k) {
    switch (k) {
      case _FontClass.cjk:
        return base.fontFamily ?? '';
      case _FontClass.latin:
        return latinFont;
      case _FontClass.digit:
        return digitFont ?? latinFont;
      case _FontClass.symbol:
        return _kBoxDrawingFontFamily;
    }
  }

  final List<TextSpan> out = <TextSpan>[];
  final StringBuffer buf = StringBuffer();
  _FontClass? cur;

  void flush() {
    if (buf.isEmpty) return;
    final String f = fontOf(cur!);
    TextStyle style;
    if (cur == _FontClass.symbol) {
      style = base.copyWith(
        fontFamily: f,
        fontFamilyFallback: _kBoxDrawingFallback,
      );
      final bool vector = buf.toString().runes.every(_isVectorBoxDrawing);
      if (vector) {
        // Native glyph only advances layout/selection; paintLaidOutPage draws
        // the actual strokes. Stash the real ink colour in decorationColor
        // (decoration is cleared) because transparent text has no ink colour.
        style = style.copyWith(
          color: const ui.Color(0x00000000),
          decoration: TextDecoration.none,
          decorationColor:
              base.color ?? fallbackColor ?? const ui.Color(0xFFFFFFFF),
          shadows: const <ui.Shadow>[],
        );
      }
    } else {
      style = (f.isEmpty || f == base.fontFamily)
          ? base
          : base.copyWith(fontFamily: f);
    }
    out.add(TextSpan(text: buf.toString(), style: style));
    buf.clear();
  }

  for (final int ch in text.runes) {
    final _FontClass k = _fontClassOf(ch);
    if (cur != null && k != cur) flush();
    cur = k;
    buf.writeCharCode(ch);
  }
  flush();
  return out;
}

/// 表格里一行排好的结果。
class _TableRowBox {
  _TableRowBox({
    required this.cells,
    required this.height,
    required this.boundaries,
  });

  final List<_TableCellBox> cells;

  /// 行高 = 最高格子 + 上下内边距。
  final double height;

  /// 这一行的列边界（长度 cols+1），true = 这里该画竖线。
  ///
  /// colspan 跨过的中间边界必须为 false：否则竖线会从合并格的正中间劈过去，
  /// 看起来像「这一格被切成了两格」。
  final List<bool> boundaries;

  /// 加高这一行（rowspan 摊高度用）：行高加 [extra]，格子的可用高度也加。
  ///
  /// 只加行高不改格子高度的话，跨行格子的文字仍按原高度排 —— 看起来就是
  /// 「格子变高了但字挤在顶上」。
  _TableRowBox withExtraHeight(double extra) => _TableRowBox(
    cells: <_TableCellBox>[
      for (final _TableCellBox c in cells)
        _TableCellBox(
          x: c.x,
          width: c.width,
          runs: c.runs,
          text: c.text,
          align: c.align,
          height: c.height + extra,
          spec: c.spec,
          bgArgb: c.bgArgb,
          isHeader: c.isHeader,
          row: c.row,
          col: c.col,
          rowSpan: c.rowSpan,
          colSpan: c.colSpan,
          cssBox: c.cssBox,
          padLeft: c.padLeft,
          padRight: c.padRight,
          padTop: c.padTop,
          padBottom: c.padBottom,
          blockCharOffset: c.blockCharOffset,
        ),
    ],
    height: height + extra,
    boundaries: boundaries,
  );
}

/// 表格里的一个格子。
class _TableCellBox {
  _TableCellBox({
    required this.x,
    required this.width,
    required this.runs,
    required this.text,
    required this.align,
    required this.height,
    required this.spec,
    this.bgArgb,
    this.isHeader = false,
    required this.row,
    required this.col,
    this.rowSpan = 1,
    this.colSpan = 1,
    this.cssBox,
    required this.padLeft,
    required this.padRight,
    required this.padTop,
    required this.padBottom,
    this.blockCharOffset,
  });

  /// 左边界（**不含**内边距）；文字从 x + padLeft 起排。
  final double x;
  final double width;
  final List<TextRun> runs;
  final String text;
  final TextAlign align;

  /// 文字自己排出来的高度（不含上下内边距）。
  final double height;

  /// 格底色（`th`/`td` 的 `background-color`）。null = 无。
  final int? bgArgb;

  /// 是 `<th>`（表头格）：没写底色时用主题派生的表头色。
  final bool isHeader;
  final int row;
  final int col;
  final int rowSpan;
  final int colSpan;
  final CssBox? cssBox;
  final double padLeft;
  final double padRight;
  final double padTop;
  final double padBottom;
  final int? blockCharOffset;

  /// 排这一格用的规格（表头格是加粗那一份）。存在格子上而不是回建成员的头上：
  /// 表头行会被复制到每一页，复制品必须和原件同样式。
  final _BlockSpec spec;
}

/// 排一张表，返回排完后的游标。
///
/// 为什么整张表一次排完而不是逐格走通用段落流：列宽是**全表共享**的决定 ——
/// 每一列的宽度取决于这一列所有格子（含下面的行）里最长的那一个。先算列宽、
/// 再逐行排，才可能让同一列的上下两格宽度一致（对不齐的表格等于没排）。
/// Resolve one cell's padding against the fallback UA padding. `em` uses the
/// cell's computed font size, `rem` the root body size; author explicit zero
/// and per-side overrides win. Percentages use the table's containing width.
({double left, double right, double top, double bottom}) _tableCellPadding(
  CssBox? box, {
  required double cellSize,
  required double bodySize,
  required double containingWidth,
  required double fallback,
}) {
  if (box == null) {
    return (left: fallback, right: fallback, top: fallback, bottom: fallback);
  }
  double side(String? spec) => spec == null
      ? fallback
      : _boxLength(
          spec,
          em: cellSize,
          rem: bodySize,
          percentBasis: containingWidth,
        );
  return (
    left: side(box.paddingLeft),
    right: side(box.paddingRight),
    top: side(box.paddingTop),
    bottom: side(box.paddingBottom),
  );
}

double _placeTable({
  required TableData table,
  required List<PageItem> items,
  required double cursor,
  required double contentW,
  required double contentH,
  required EbookTypo typo,
  required LayoutColors colors,
  required void Function() newPage,
  Object? poolOwner,

  /// 章内第几张表（跨页时同一张表共用它，弹窗据此认出「整张表」）。
  int tableId = -1,
  int? blockIndex,

  /// 作者在 `table` / `td` 上写的边框（颜色 + 线宽）。null = 用主题色。
  ///
  /// 为什么不直接用 `CssBox`：表格的线是**逐条 RuleItem** 画出来的，绘制期
  /// 已经拿不到 block，所以这里就得把「用什么颜色、多粗」定下来。
  Color? borderColor,
  double? borderWidth,
  Map<String, ui.Image> inlineImages = const <String, ui.Image>{},

  /// Optional read-only report of the table's outer box (including outer
  /// border-spacing when active). Used by the body-table scaler so spacing is
  /// part of the fitted width/TableItem bounds; no layout side effects.
  void Function(Rect bounds)? onTableBounds,
}) {
  final Color ruleColor = borderColor ?? colors.rule;
  final double ruleW = (borderWidth != null && borderWidth > 0)
      ? borderWidth
      : kTableRuleWidth;
  final CssBox? tableBox = table.box;
  final int cols = table.columnCount;
  // Explicit separate-model border-spacing (t29): resolve lengths first so the
  // legacy grid decision below also sees whether spacing is actually active.
  // Default/zero/collapse/invalid declarations resolve to zero and leave every
  // historical computation untouched.
  final TableBorderSpacing authoredSpacing = resolveTableBorderSpacing(
    raw: table.borderSpacing,
    borderCollapse: table.borderCollapse,
    fontSize: typo.bodySize,
  );
  double gapX = authoredSpacing.horizontal;
  double gapY = authoredSpacing.vertical;
  double columnsW = contentW - gapX * (cols + 1);
  if (!authoredSpacing.isActive ||
      cols <= 0 ||
      contentW <= 0 ||
      !columnsW.isFinite ||
      columnsW <= 0) {
    // The table cannot fit any column budget once spacing is subtracted:
    // conservatively ignore the declaration rather than emit negative widths.
    gapX = 0;
    gapY = 0;
    columnsW = contentW;
  }
  final bool hasSpacing = gapX > 0 || gapY > 0;
  final bool hasAuthoredBorder =
      tableBox?.hasBorder == true ||
      table.rows.any(
        (TableRow r) => r.cells.any((TableCell c) => c.box?.hasBorder == true),
      );
  // Explicit border declarations (or border-collapse itself) opt into CSS
  // collapsed-border rendering. Tables with no author border CSS keep the
  // engine's legacy grid so existing books/tests look the same. Active spacing
  // also selects the CSS grid path (separate cells separated by paper gaps).
  final bool useCssBorders =
      table.borderCollapse != null || hasAuthoredBorder || hasSpacing;
  final Map<(int, int), int> blockOffsets = <(int, int), int>{};
  int blockOffset = 0;
  for (int r = 0; r < table.rows.length; r++) {
    final List<TableCell> row = table.rows[r].cells;
    for (int c = 0; c < row.length; c++) {
      blockOffsets[(r, c)] = blockOffset;
      blockOffset += row[c].plainText.length;
      if (c + 1 < row.length) blockOffset++;
    }
    if (r + 1 < table.rows.length) blockOffset++;
  }
  final double pad = typo.bodySize * kTableCellPadRatio;
  if (cols <= 0 || contentW <= 0) return cursor;

  // 格子字号：只用来保证「10 列 × 最小列宽 + 内边距」还装得进内容宽。
  // 列宽本身由下面的分配算法决定 —— 不是靠缩字号把内容硬塞进去。
  final double cellSize = tableCellFontSize(
    columns: cols,
    bodySize: typo.bodySize,
    contentW: columnsW,
    pad: pad,
  );

  ({double left, double right, double top, double bottom}) padOf(
    TableCell cell,
  ) => _tableCellPadding(
    cell.box,
    cellSize: cellSize,
    bodySize: typo.bodySize,
    containingWidth: contentW,
    fallback: pad,
  );

  _BlockSpec specOf(bool header) => _BlockSpec(
    size: cellSize,
    lineHeight: cellSize * kTableCellLineHeight,
    gapTop: 0,
    gapBottom: 0,
    leftPad: 0,
    weight: header ? FontWeight.w700 : null,
    heightRatio: kTableCellLineHeight,
  );
  final _BlockSpec bodySpec = specOf(false);
  final _BlockSpec headSpec = specOf(true);

  double textWidth(
    List<TextRun> runs,
    _BlockSpec spec,
    double limit,
    TextWidthBasis basis,
  ) {
    if (runs.isEmpty) return 0;
    final p = _buildPainter(
      runs,
      spec,
      colors,
      limit,
      fontFamily: typo.fontFamily,
      fontFamilyFallback: typo.fontFamilyFallback,
      latinFontFamily: typo.latinFontFamily,
      digitFontFamily: typo.digitFontFamily,
      fonts: typo.fonts,
      textWidthBasis: basis,
    );
    p.layout(maxWidth: limit <= 0 ? 0.01 : limit);
    final double result = basis == TextWidthBasis.longestLine ? p.width : 0;
    p.dispose();
    return result;
  }

  double textHeight(List<TextRun> runs, _BlockSpec spec, double limit) {
    final p = _buildPainter(
      runs,
      spec,
      colors,
      limit,
      fontFamily: typo.fontFamily,
      fontFamilyFallback: typo.fontFamilyFallback,
      latinFontFamily: typo.latinFontFamily,
      digitFontFamily: typo.digitFontFamily,
      fonts: typo.fonts,
    );
    p.layout(maxWidth: limit <= 0 ? 0.01 : limit);
    final double result = p.height;
    p.dispose();
    return result;
  }

  // ① 每一列「想要多宽」：让这一列所有格子都排成一行所需的宽度（含内边距），
  //    封顶是内容宽的 40%。一行排不下时至少要装得下「最长不可断词」——
  //    比它还窄的话，西文单词会被从中间撕开。
  final double capW = columnsW * kTableCellMaxFraction;
  final natural = List<double>.filled(cols, 0);
  // 每列的**硬地板**：这一列里最长那个不可断词（英文单词 / 数字串）的宽度。
  //
  // 为什么必须单独算：以前下限是固定 kTableCellMinEm(2.5em)，英文表里
  // 「Non-performing」「established」这种长词装不下就被从中间撕开 ——
  // 用户截图里「Non-perfor / ming」「establi / shed」正是这个（2026-11-08）。
  // 中文没有词边界，一个字就是最小单位，所以这条对中文表无害。
  final wordFloor = List<double>.filled(cols, 0);
  for (final row in table.rows) {
    var c = 0;
    for (final cell in row.cells) {
      if (cell.colSpan == 1 && c < cols) {
        final spec = cell.isHeader ? headSpec : bodySpec;
        final ({double left, double right, double top, double bottom}) p =
            padOf(cell);
        final double horizontalPad = p.left + p.right;
        var want =
            textWidth(
              cell.runs,
              spec,
              double.infinity,
              TextWidthBasis.longestLine,
            ) +
            horizontalPad;
        // 最长不可断词：limit=1 时 TextPainter 会把每个词单独成行，
        // longestLine 就是最长那个词的宽度。
        final word =
            textWidth(cell.runs, spec, 1, TextWidthBasis.longestLine) +
            horizontalPad;
        if (word > wordFloor[c]) wordFloor[c] = word;
        if (want > capW) want = word > capW ? word : capW;
        if (want > natural[c]) natural[c] = want;
      }
      c += cell.colSpan;
    }
  }

  // ② 分配：总和恒 ≤ contentW（见 allocateTableColumnWidths 的后置条件）。
  //    绝不横向溢出纸张 —— 溢出会被页面的裁剪静默吃掉，读者只会觉得「右边少了」。
  //
  //    下限取 max(2.5em, 该列最长词宽)：装下最长词是**硬要求**（否则单词被
  //    撕成两半），2.5em 只是「短列别窄到看不见」的兜底。总和装不下时仍按
  //    原有规则整体退让 —— 那时宁可挤，也不能横向溢出纸张。
  final double minEm = cellSize * kTableCellMinEm;
  final List<double> colMin = <double>[
    for (var i = 0; i < cols; i++) wordFloor[i] > minEm ? wordFloor[i] : minEm,
  ];
  final double minSum = colMin.fold<double>(0, (double a, double b) => a + b);
  final List<double> widths = minSum <= columnsW
      ? allocateTableColumnWidths(
          natural: natural,
          total: columnsW,
          minW: minEm,
          maxW: capW,
          colMin: colMin,
        )
      : allocateTableColumnWidths(
          natural: natural,
          total: columnsW,
          minW: minEm,
          maxW: capW,
        );
  final edges = List<double>.filled(cols + 1, 0);
  for (var i = 0; i < cols; i++) {
    edges[i + 1] = edges[i] + widths[i];
  }
  // 分配结果可能比内容区窄（只有一两列、而且都短到顶）。窄表居中：贴着左边排
  // 会让人以为它是正文的一段，居中了才像一张表。
  // Separate border-spacing uses the CSS sequence [gap][cell][gap]...[gap]:
  // outer gaps are part of the table box, interior gaps join adjacent columns.
  // With gaps zero this is exactly the historical edges[cols] value.
  final tableW = edges[cols] + gapX * (cols + 1);
  final double dx = tableW < contentW ? (contentW - tableW) / 2 : 0;

  // 占位网格：rowspan 的格子会「占住」它下面那几行的同一列，那些行里不该
  // 再放格子。occupied[r][c] = true 表示这一格被上面某行的 rowspan 盖住了。
  final List<List<bool>> occupied = <List<bool>>[
    for (var r = 0; r < table.rows.length; r++) List<bool>.filled(cols, false),
  ];

  _TableRowBox buildRow(TableRow row, int rowIndex) {
    final spec = row.isHeader ? headSpec : bodySpec;
    final boxes = <_TableCellBox>[];
    final boundaries = List<bool>.filled(cols + 1, false);
    boundaries[0] = true;
    boundaries[cols] = true;
    var c = 0;
    var cellIndex = 0;
    var tallest = 0.0;
    for (final cell in row.cells) {
      // 跳过被上面 rowspan 占住的列（HTML 里那些位置本来就没有 <td>）。
      while (c < cols && occupied[rowIndex][c]) {
        c++;
      }
      if (c >= cols) break;
      final span = cell.colSpan.clamp(1, cols - c);
      // 登记这个格子占住的格子（含 rowspan 往下那几行）。
      final int rs = cell.rowSpan.clamp(1, table.rows.length - rowIndex);
      for (var k = 0; k < rs; k++) {
        for (var j = 0; j < span; j++) {
          if (c + j < cols) occupied[rowIndex + k][c + j] = true;
        }
      }
      // A colspan cell spans the internal column gaps as well; span=1 has zero
      // internal gaps so the historical width is unchanged when spacing is 0.
      final w = edges[c + span] - edges[c] + gapX * (span - 1);
      final ({double left, double right, double top, double bottom}) rawPad =
          padOf(cell);
      // Extremely padded cells in a fallback-squeezed column must still leave
      // room for one glyph; scale the two horizontal paddings down together.
      double pl = rawPad.left;
      double pr = rawPad.right;
      final double maxHorizontalPad = math.max(0, w - cellSize);
      if (pl + pr > maxHorizontalPad && pl + pr > 0) {
        final double f = maxHorizontalPad / (pl + pr);
        pl *= f;
        pr *= f;
      }
      final double pt = rawPad.top;
      final double pb = rawPad.bottom;
      final double inner = w - pl - pr;
      // 空格子也要占一行高：HTML 里空格子照样把行撑起来，排成 0 高会让表格
      // 上下行的线叠在一起。
      var h = cell.runs.isEmpty
          ? cellSize * kTableCellLineHeight
          : textHeight(cell.runs, spec, inner);
      if (h <= 0) h = cellSize * kTableCellLineHeight;
      final double outerH = h + pt + pb;
      if (outerH > tallest) tallest = outerH;
      boxes.add(
        _TableCellBox(
          x: edges[c] + dx + gapX * (c + 1),
          width: w,
          runs: cell.runs,
          text: cell.plainText,
          align: switch (cell.align) {
            TableAlign.center => TextAlign.center,
            TableAlign.right => TextAlign.right,
            _ => TextAlign.left,
          },
          height: h,
          spec: spec,
          bgArgb: cell.bgArgb,
          isHeader: cell.isHeader,
          row: rowIndex,
          col: c,
          rowSpan: rs,
          colSpan: span,
          cssBox: cell.box,
          padLeft: pl,
          padRight: pr,
          padTop: pt,
          padBottom: pb,
          blockCharOffset: blockOffsets[(rowIndex, cellIndex)],
        ),
      );
      cellIndex++;
      c += span;
      if (c < cols) boundaries[c] = true;
    }
    return _TableRowBox(cells: boxes, height: tallest, boundaries: boundaries);
  }

  // ── rowspan：两遍 ────────────────────────────────────────────────────
  //
  // 第一遍按「不跨行」算每行的基础高度；第二遍把跨行格子的高度摊到它跨的
  // 那几行上（不够就加高那几行）。这样跨行格子的文字有足够空间，而它盖住的
  // 那几行也不会被压扁。
  //
  // 用户 2026-11-08 第 7 点：「EPUB 的 rowspan 表格，这个该怎么做？」——
  // 以前整表降级成「一行一段」，现在按占位网格排。
  final List<_TableRowBox> boxes = <_TableRowBox>[
    for (var r = 0; r < table.rows.length; r++) buildRow(table.rows[r], r),
  ];
  // 第二遍：跨行格子要求的高度 = 它自己排出来的高度；把差额摊给下面几行。
  for (var ri = 0; ri < table.rows.length; ri++) {
    final TableRow row = table.rows[ri];
    var ci = 0;
    for (final TableCell cell in row.cells) {
      final int rs = cell.rowSpan.clamp(1, table.rows.length - ri);
      if (rs > 1) {
        // 这个格子跨 rs 行：它需要的高度是 boxes[ri].cells[ci] 的 height
        // （第一遍按单行算出来的），而它实际能拿到的是 ri..ri+rs-1 这几行的
        // 高度之和。不够就把差额平均加到那几行上。
        double have = gapY * (rs - 1);
        for (var k = 0; k < rs; k++) {
          have += boxes[ri + k].height;
        }
        final double need =
            boxes[ri].cells[ci].height +
            boxes[ri].cells[ci].padTop +
            boxes[ri].cells[ci].padBottom;
        if (need > have + 0.01) {
          final double extra = (need - have) / rs;
          for (var k = 0; k < rs; k++) {
            boxes[ri + k] = boxes[ri + k].withExtraHeight(extra);
          }
        }
      }
      ci += cell.colSpan.clamp(1, cols - ci);
    }
  }
  if (boxes.isEmpty) return cursor;

  // CSS 2.2 §17.6.2.1 collapsed borders: compute one winning border per shared
  // grid edge from table/cell declarations. Older tables with no author border
  // declarations skip this and keep the legacy RuleItem grid below.
  final Map<
    _TableCellBox,
    ({
      TableBorderCandidate? top,
      TableBorderCandidate? right,
      TableBorderCandidate? bottom,
      TableBorderCandidate? left,
    })
  >
  cssBorders =
      <
        _TableCellBox,
        ({
          TableBorderCandidate? top,
          TableBorderCandidate? right,
          TableBorderCandidate? bottom,
          TableBorderCandidate? left,
        })
      >{};
  if (useCssBorders) {
    final bool paperDark = colors.paper.computeLuminance() < 0.4;
    final int fallbackColor = colors.text.toARGB32();
    TableBorderCandidate? candidate(
      CssBorderSide? side,
      double fontSize, {
      required bool isCell,
    }) {
      TableBorderCandidate? c = tableBorderCandidateFromCss(
        side,
        fontSize,
        fallbackColorArgb: fallbackColor,
        isCell: isCell,
      );
      if (c != null && side?.colorArgb != null && paperDark) {
        c = c.withColor(
          invertBlackWhiteColor(ui.Color(c.colorArgb)).toARGB32(),
        );
      }
      return c;
    }

    final List<List<_TableCellBox?>> owners = <List<_TableCellBox?>>[
      for (int r = 0; r < boxes.length; r++)
        List<_TableCellBox?>.filled(cols, null),
    ];
    for (int r = 0; r < boxes.length; r++) {
      for (final _TableCellBox cell in boxes[r].cells) {
        for (int k = 0; k < cell.rowSpan && r + k < boxes.length; k++) {
          for (int j = 0; j < cell.colSpan && cell.col + j < cols; j++) {
            owners[r + k][cell.col + j] = cell;
          }
        }
      }
    }

    final TableBorderCandidate? tableTop = candidate(
      tableBox?.borderTop,
      typo.bodySize,
      isCell: false,
    );
    final TableBorderCandidate? tableBottom = candidate(
      tableBox?.borderBottom,
      typo.bodySize,
      isCell: false,
    );
    final TableBorderCandidate? tableLeft = candidate(
      tableBox?.borderLeft,
      typo.bodySize,
      isCell: false,
    );
    final TableBorderCandidate? tableRight = candidate(
      tableBox?.borderRight,
      typo.bodySize,
      isCell: false,
    );

    for (int r = 0; r < boxes.length; r++) {
      for (final _TableCellBox cell in boxes[r].cells) {
        final CssBox? cb = cell.cssBox;
        final double em = cell.spec.size;
        final TableBorderCandidate? ownTop = candidate(
          cb?.borderTop,
          em,
          isCell: true,
        );
        final TableBorderCandidate? ownBottom = candidate(
          cb?.borderBottom,
          em,
          isCell: true,
        );
        final TableBorderCandidate? ownLeft = candidate(
          cb?.borderLeft,
          em,
          isCell: true,
        );
        final TableBorderCandidate? ownRight = candidate(
          cb?.borderRight,
          em,
          isCell: true,
        );

        // Top boundary is owned by the lower cell (or outer top edge here).
        TableBorderCandidate? top;
        if (cell.row == 0) {
          top = resolveTableBorderConflict(<TableBorderCandidate?>[
            ownTop,
            tableTop,
          ]);
        } else {
          final Set<_TableCellBox> above = <_TableCellBox>{};
          for (int j = 0; j < cell.colSpan && cell.col + j < cols; j++) {
            final _TableCellBox? n = owners[cell.row - 1][cell.col + j];
            if (n != null) above.add(n);
          }
          top = resolveTableBorderConflict(<TableBorderCandidate?>[
            ownTop,
            for (final _TableCellBox n in above)
              candidate(n.cssBox?.borderBottom, n.spec.size, isCell: true),
          ]);
        }

        // Internal bottom/right edges are emitted once by the lower/right
        // neighbour's top/left pass. Only outer bottom/right are resolved here.
        final bool atBottom = cell.row + cell.rowSpan >= boxes.length;
        final TableBorderCandidate? bottom = atBottom
            ? resolveTableBorderConflict(<TableBorderCandidate?>[
                ownBottom,
                tableBottom,
              ])
            : null;
        final bool atRight = cell.col + cell.colSpan >= cols;
        final TableBorderCandidate? right = atRight
            ? resolveTableBorderConflict(<TableBorderCandidate?>[
                ownRight,
                tableRight,
              ])
            : null;

        final TableBorderCandidate? left;
        if (cell.col == 0) {
          left = resolveTableBorderConflict(<TableBorderCandidate?>[
            ownLeft,
            tableLeft,
          ]);
        } else {
          final Set<_TableCellBox> before = <_TableCellBox>{};
          for (
            int k = 0;
            k < cell.rowSpan && cell.row + k < boxes.length;
            k++
          ) {
            final _TableCellBox? n = owners[cell.row + k][cell.col - 1];
            if (n != null) before.add(n);
          }
          left = resolveTableBorderConflict(<TableBorderCandidate?>[
            ownLeft,
            for (final _TableCellBox n in before)
              candidate(n.cssBox?.borderRight, n.spec.size, isCell: true),
          ]);
        }
        cssBorders[cell] = (top: top, right: right, bottom: bottom, left: left);
      }
    }
  }

  BlockBorderSide? paintable(TableBorderCandidate? c) {
    if (c == null || c.hidden) return null;
    return BlockBorderSide(
      width: c.widthPt,
      style: tableBorderPaintStyle(c.style),
      color: ui.Color(c.colorArgb),
    );
  }

  // 表头 = 开头连续的表头行（通常就一行）。跨页时在新页顶端重画一次。
  final headerCount = table.rows.takeWhile((r) => r.isHeader).length;
  var headerH = 0.0;
  for (var i = 0; i < headerCount; i++) {
    headerH += boxes[i].height + (i > 0 ? gapY : 0);
  }
  // 表头比半页还高时不重复：重复一份反而把正文全挤走，而且极端情况下
  // 「表头 + 一行」永远装不下，会退化成每页只有表头。
  final canRepeat = headerCount > 0 && headerH < contentH * 0.5;

  var y = cursor;
  if (y > 0) y += typo.bodySize * 0.45; // 表格上方的呼吸空间
  // CSS separated model begins with outer top spacing before the first row.
  // gapY is exactly zero for default/zero/collapse/invalid spacing.
  final double tableTop = y;
  y += gapY;
  var segTop = true; // 本页这一段表格的第一行 —— 画顶线

  void emitRow(_TableRowBox box, bool firstInSeg, int rowIndex) {
    // CSS cell backgrounds cover the whole cell box (padding included), the
    // tallest-cell row height, and any rowspan area. Emit before rules/text.
    for (final _TableCellBox cell in box.cells) {
      final int? authorBg = cell.bgArgb;
      if (authorBg == null) continue;
      final int endRow = math.min(boxes.length, cell.row + cell.rowSpan);
      double bgH = gapY * (endRow - cell.row > 1 ? endRow - cell.row - 1 : 0);
      for (int r = cell.row; r < endRow; r++) {
        bgH += boxes[r].height;
      }
      if (bgH <= 0) bgH = box.height;
      items.add(
        CellBackgroundItem(
          x: cell.x,
          y: y,
          width: cell.width,
          height: bgH,
          argb: authorBg,
        ),
      );
    }
    if (useCssBorders) {
      for (final _TableCellBox cell in box.cells) {
        final ({
          TableBorderCandidate? top,
          TableBorderCandidate? right,
          TableBorderCandidate? bottom,
          TableBorderCandidate? left,
        })?
        rb = cssBorders[cell];
        if (rb == null) continue;
        final BlockBorderSide? top = paintable(rb.top);
        final BlockBorderSide? right = paintable(rb.right);
        final BlockBorderSide? bottom = paintable(rb.bottom);
        final BlockBorderSide? left = paintable(rb.left);
        if (top == null && right == null && bottom == null && left == null) {
          continue;
        }
        final double tw = top?.width ?? 0;
        final double rw = right?.width ?? 0;
        final double bw = bottom?.width ?? 0;
        final double lw = left?.width ?? 0;
        final int endRow = math.min(boxes.length, cell.row + cell.rowSpan);
        double cellH =
            gapY * (endRow - cell.row > 1 ? endRow - cell.row - 1 : 0);
        for (int r = cell.row; r < endRow; r++) {
          cellH += boxes[r].height;
        }
        if (cellH <= 0) cellH = box.height;
        // Expand by half each winning border width so collapsed edges are
        // centered on the grid boundary rather than only inside one cell.
        items.add(
          CellBackgroundItem(
            x: cell.x - lw / 2,
            y: y - tw / 2,
            width: cell.width + (lw + rw) / 2,
            height: cellH + (tw + bw) / 2,
            top: top,
            right: right,
            bottom: bottom,
            left: left,
          ),
        );
      }
    }
    if (!useCssBorders && firstInSeg) {
      items.add(
        RuleItem(x: dx, y: y, width: tableW, height: ruleW, color: ruleColor),
      );
    }
    // 列号：按格子的 x 反推（edges 是列边界表）。合并格取它起始那一列。
    int colOf(_TableCellBox c) {
      for (var j = 0; j < cols; j++) {
        if ((edges[j] + dx + gapX * (j + 1) - c.x).abs() < 0.5) return j;
      }
      return 0;
    }

    for (final cell in box.cells) {
      if (cell.runs.isNotEmpty) {
        items.add(
          TextItem(
            x: cell.x + cell.padLeft,
            y: y + cell.padTop,
            runs: cell.runs,
            spec: cell.spec,
            colors: colors,
            availW: cell.width - cell.padLeft - cell.padRight,
            lineIndent: 0,
            align: cell.align,
            fontFamily: typo.fontFamily,
            fontFamilyFallback: typo.fontFamilyFallback,
            latinFontFamily: typo.latinFontFamily,
            digitFontFamily: typo.digitFontFamily,
            fonts: typo.fonts,
            text: cell.text,
            imageSlots: _inlineImageSlots(cell.runs, inlineImages),
            // **表头只打标记，不算底色**（审查意见 2026-11-27：这行原先把颜色
            // 按当时的纸色烤死存进 bgArgb，正是几行之外 `_derivedBlockBg` 注释里
            // 明确禁止的写法 —— 切主题不反色）。
            //
            // `bgArgb` 只装书里写的 `background-color`；表头默认底色由绘制期派生。
            bgArgb: cell.bgArgb,
            isTableHeader: cell.isHeader,
            height: cell.height,
            isTableCell: true,
            // 行列号：表格是固定大小的，行列是稳定标识（用户 2026-11-08）。
            cellRow: cell.row,
            cellCol: cell.col,
            blockIndex: blockIndex,
            blockCharOffset: cell.blockCharOffset,
            poolOwner: poolOwner,
          ),
        );
      }
    }
    final bottom = y + box.height;
    // 竖线：只画这一行真正的边界（合并格中间不劈）
    if (!useCssBorders) {
      for (var j = 0; j <= cols; j++) {
        if (!box.boundaries[j]) continue;
        var lx = edges[j] + dx;
        if (lx < 0) lx = 0;
        if (lx > contentW - kTableRuleWidth) lx = contentW - kTableRuleWidth;
        items.add(
          RuleItem(
            x: lx,
            y: y,
            width: ruleW,
            height: box.height,
            color: ruleColor,
          ),
        );
      }
      // 行线：画在行的下边界上（线宽从上往下吃，不侵占下一行）
      items.add(
        RuleItem(
          x: dx,
          y: bottom - kTableRuleWidth,
          width: tableW,
          height: ruleW,
          color: ruleColor,
        ),
      );
    }
    // Trailing row spacing (also the outer bottom gap after the last row).
    y = bottom + gapY;
  }

  // 这一段（本页）表格的起点 y：换页时用它算这一段的 bbox，记一条 TableItem。
  double segStartY = y;
  void noteSegment() {
    if (tableId < 0) return;
    final double h = y - segStartY;
    if (h <= 0) return;
    items.add(
      TableItem(
        x: dx,
        y: segStartY,
        width: tableW,
        height: h,
        table: table,
        tableId: tableId,
        blockIndex: blockIndex,
      ),
    );
  }

  for (var i = 0; i < boxes.length; i++) {
    final box = boxes[i];
    // 整行不拆：装不下就连行带格一起搬到下一页。半行留在一页上，
    // 读者会以为那一行本来就缺几格。
    if (y - gapY > 0 && y + box.height > contentH + 0.01) {
      noteSegment(); // 这一页那一段的 bbox（跨页表每页一条，同一个 tableId）
      newPage();
      y = gapY;
      segTop = true;
      if (i >= headerCount &&
          canRepeat &&
          box.height + headerH <= contentH + 0.01) {
        for (var h = 0; h < headerCount; h++) {
          emitRow(boxes[h], segTop, h);
          segTop = false;
        }
      }
      segStartY = y;
    }
    emitRow(box, segTop, i);
    segTop = false;
  }
  noteSegment(); // 最后一段
  onTableBounds?.call(Rect.fromLTWH(dx, tableTop, tableW, y - tableTop));
  return y + typo.bodySize * 0.55;
}

/// `text-align` 的枚举值 → `TextAlign`。
///
/// 认这四条是有选择的：`center` / `right` 在中文书里几乎总是**作者的意思**
/// （诗行、铭文、题记、落款、表格里的对齐），不是版式。`justify` 我们照做，
/// 虽然中日韩正文本来就该两端对齐。其余（含 null）一律左对齐。
TextAlign _alignOf(String? align) => switch (align) {
  'center' => TextAlign.center,
  'right' => TextAlign.right,
  'justify' => TextAlign.justify,
  _ => TextAlign.left,
};

/// 纸够不够暗？（深色主题的唯一判据）
///
/// 审查意见 2026-11-27：「`<0.4` 写了三处」—— 同一语义在多处各写一遍，
/// 将来调阈值必然改漏一处。现在只在这里定义。
bool _isDarkPaper(ui.Color paper) => paper.computeLuminance() < 0.4;

/// 由纸色派生「块的默认底色」：浅纸稍暗、深纸稍亮。
///
/// **必须在绘制期调用**（不能烤进 TextItem.bgArgb）：切主题时 TextItem 只是
/// 被 copyWith 复制，预先算死的值不会重算，深色主题仍是浅底。
ui.Color _derivedBlockBg(ui.Color paper, {bool stronger = false}) =>
    _isDarkPaper(paper)
    ? ui.Color.lerp(paper, const ui.Color(0xFFFFFFFF), stronger ? 0.14 : 0.10)!
    : ui.Color.lerp(paper, const ui.Color(0xFF000000), stronger ? 0.07 : 0.05)!;

/// Native outer CSS box-shadow for a block image: offset + blur + spread + color, multiple
/// layers allowed (first listed painted last/on top). Only the outside of the image box is
/// painted via clip-difference; no fake solid plate, no layout mutation, no resource request.
void _paintImageBoxShadow(
  ui.Canvas canvas,
  ImageItem item,
  LayoutColors? colors,
) {
  final String? spec = item.boxShadow;
  if (spec == null || spec == 'none') return;
  final ui.Rect imageRect = ui.Rect.fromLTWH(
    item.x,
    item.y,
    item.width,
    item.height,
  );
  if (imageRect.isEmpty) return;
  final List<ui.Paint> layers = <ui.Paint>[];
  final List<ui.Rect> rects = <ui.Rect>[];
  for (final String layer in spec.split(', ')) {
    final List<String> toks = layer.split(RegExp(r'\s+'));
    if (toks.length != 5)
      return; // malformed canonical value: draw nothing, never half a shadow.
    final double? dx = _cssShadowLengthPt(toks[0], 0);
    final double? dy = _cssShadowLengthPt(toks[1], 0);
    final double? blur = _cssShadowLengthPt(toks[2], 0);
    final double? spread = _cssShadowLengthPt(toks[3], 0);
    if (dx == null || dy == null || blur == null || spread == null || blur < 0)
      return;
    ui.Color color;
    final String tok = toks[4];
    if (tok == 'currentColor') {
      color = colors?.text ?? const ui.Color(0xFF000000);
    } else {
      final String hex = tok.startsWith('#') ? tok.substring(1) : '';
      final int? rgb = hex.length >= 6
          ? int.tryParse(hex.substring(0, 6), radix: 16)
          : null;
      final int a = hex.length == 8
          ? int.tryParse(hex.substring(6, 8), radix: 16) ?? -1
          : 255;
      if (rgb == null || a < 0 || (hex.length != 6 && hex.length != 8)) return;
      color = ui.Color((a << 24) | rgb);
    }
    final ui.Rect r = ui.Rect.fromLTRB(
      imageRect.left + dx - spread,
      imageRect.top + dy - spread,
      imageRect.right + dx + spread,
      imageRect.bottom + dy + spread,
    );
    if (r.isEmpty) return;
    final ui.Paint paint = ui.Paint()..color = color;
    if (blur > 0) {
      paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur / 2.0);
    }
    rects.add(r);
    layers.add(paint);
  }
  canvas.save();
  canvas.clipRect(imageRect, clipOp: ui.ClipOp.difference);
  for (int i = rects.length - 1; i >= 0; i--) {
    canvas.drawRect(rects[i], layers[i]);
  }
  canvas.restore();
}

/// Paint an authored stretch-only CSS border-image as a native nine-slice into
/// this page fragment's border box. Returns false (caller uses legacy border)
/// for unsupported/invalid metadata, missing images, or slices that cannot fit.
///
/// A box split across pages is painted with box-decoration-break: slice. The
/// first fragment owns both top corners/top edge; the last owns both bottom
/// corners/bottom edge; every fragment continues the left/right edge strips.
/// Previously only whole boxes (`startsBox && endsBox`) were painted, so a
/// decorated result that crossed a page boundary lost its visual frame.
bool _paintGroupBorderImage(
  ui.Canvas canvas,
  ui.Rect box,
  CssBox cb,
  double em,
  ui.Image img, {
  required bool starts,
  required bool ends,
}) {
  final String? spec = cb.borderImageSlice;
  final String? rep = cb.borderImageRepeat;
  if (spec == null || rep != 'stretch' || img.width <= 0 || img.height <= 0)
    return false;
  final List<String> sv = spec.split(' ');
  if (sv.length != 4) return false;
  final List<double> sl = <double>[];
  for (final String t in sv) {
    final double? v = double.tryParse(t);
    if (v == null || v < 0) return false;
    sl.add(v);
  }
  final double mult = cb.borderImageWidth == null
      ? 1.0
      : (double.tryParse(cb.borderImageWidth!) ?? 0);
  if (mult <= 0) return false;
  final double iw = img.width.toDouble(), ih = img.height.toDouble();
  final double st = sl[0], sr = sl[1], sb = sl[2], slft = sl[3];
  if (st + sb > ih || slft + sr > iw) return false;
  final double dt = _visibleBorderWidth(cb.borderTop, em) * mult;
  final double dr = _visibleBorderWidth(cb.borderRight, em) * mult;
  final double db = _visibleBorderWidth(cb.borderBottom, em) * mult;
  final double dl = _visibleBorderWidth(cb.borderLeft, em) * mult;
  if (dt <= 0 && dr <= 0 && db <= 0 && dl <= 0) return false;
  if ((dl > 0 || dr > 0) && dl + dr > box.width + 0.01) return false;
  final bool drawTop = starts && dt > 0;
  final bool drawBottom = ends && db > 0;
  final double horizontalNeed = (drawTop ? dt : 0) + (drawBottom ? db : 0);
  if (horizontalNeed > box.height + 0.01) return false;
  // Bilinear sampling: cubic's wider kernel bleeds corner colors several pixels
  // into a highly magnified side strip where the source middle strip ends.
  final ui.Paint p = ui.Paint()
    ..filterQuality = ui.FilterQuality.low
    ..isAntiAlias = true;
  void draw(ui.Rect src, ui.Rect dst) {
    if (src.width <= 0 || src.height <= 0 || dst.width <= 0 || dst.height <= 0)
      return;
    canvas.drawImageRect(img, src, dst, p);
  }

  final double x = box.left, y = box.top, r = box.right, b = box.bottom;
  // Stay one source pixel inside each shared slice boundary. GPU bilinear
  // sampling of a hugely stretched strip otherwise blends in the neighbouring
  // corner region over its last screen pixels (colored fringes at page breaks).
  final double qt = math.min(1.0, st / 4), qr = math.min(1.0, sr / 4);
  final double qb = math.min(1.0, sb / 4), ql = math.min(1.0, slft / 4);
  final ui.Rect srcTL = ui.Rect.fromLTRB(ql, qt, slft - ql, st - qt);
  final ui.Rect srcTR = ui.Rect.fromLTRB(iw - sr + qr, qt, iw - qr, st - qt);
  final ui.Rect srcBL = ui.Rect.fromLTRB(ql, ih - sb + qb, slft - ql, ih - qb);
  final ui.Rect srcBR = ui.Rect.fromLTRB(
    iw - sr + qr,
    ih - sb + qb,
    iw - qr,
    ih - qb,
  );
  final ui.Rect srcTop = ui.Rect.fromLTRB(slft + ql, qt, iw - sr - qr, st - qt);
  final ui.Rect srcBottom = ui.Rect.fromLTRB(
    slft + ql,
    ih - sb + qb,
    iw - sr - qr,
    ih - qb,
  );
  final ui.Rect srcLeft = ui.Rect.fromLTRB(
    ql,
    st + qt,
    slft - ql,
    ih - sb - qb,
  );
  final ui.Rect srcRight = ui.Rect.fromLTRB(
    iw - sr + qr,
    st + qt,
    iw - qr,
    ih - sb - qb,
  );
  canvas.save();
  canvas.clipRect(box);
  // Only true outer corners/edges of the unsplit box exist across fragments.
  if (drawTop) {
    draw(srcTL, ui.Rect.fromLTRB(x, y, x + dl, y + dt));
    draw(srcTR, ui.Rect.fromLTRB(r - dr, y, r, y + dt));
    draw(srcTop, ui.Rect.fromLTRB(x + dl, y, r - dr, y + dt));
  }
  if (drawBottom) {
    draw(srcBL, ui.Rect.fromLTRB(x, b - db, x + dl, b));
    draw(srcBR, ui.Rect.fromLTRB(r - dr, b - db, r, b));
    draw(srcBottom, ui.Rect.fromLTRB(x + dl, b - db, r - dr, b));
  }
  // Side strips continue across fragments: from below the true top edge to the
  // fragment bottom, then from fragment top to above the true bottom edge.
  final double sideTop = y + (drawTop ? dt : 0);
  final double sideBottom = b - (drawBottom ? db : 0);
  draw(srcLeft, ui.Rect.fromLTRB(x, sideTop, x + dl, sideBottom));
  draw(srcRight, ui.Rect.fromLTRB(r - dr, sideTop, r, sideBottom));
  canvas.restore();
  return true;
}

typedef _CornerRadii = ({
  double tlX,
  double tlY,
  double trX,
  double trY,
  double brX,
  double brY,
  double blX,
  double blY,
});

_CornerRadii _normalizedCornerRadii(
  CssBox? box, {
  required double em,
  required double rem,
  required double width,
  required double height,
}) {
  (double, double) radiusOf(String? spec) {
    if (spec == null || width <= 0 || height <= 0) return (0, 0);
    final List<String> t = spec.split(' ');
    double len(String s, double basis) =>
        _boxLength(s, em: em, rem: rem, percentBasis: basis);
    final double rx = len(t[0], width);
    final double ry = len(t.length > 1 ? t[1] : t[0], height);
    return (rx.isFinite && ry.isFinite && rx >= 0 && ry >= 0)
        ? (rx, ry)
        : (0, 0);
  }

  final (double, double) tl = radiusOf(box?.borderTopLeftRadius);
  final (double, double) tr = radiusOf(box?.borderTopRightRadius);
  final (double, double) br = radiusOf(box?.borderBottomRightRadius);
  final (double, double) bl = radiusOf(box?.borderBottomLeftRadius);
  double rf = 1;
  double fit(double sum, double extent) =>
      sum > extent && sum > 0 ? extent / sum : 1;
  rf = math.min(rf, fit(tl.$1 + tr.$1, width));
  rf = math.min(rf, fit(bl.$1 + br.$1, width));
  rf = math.min(rf, fit(tl.$2 + bl.$2, height));
  rf = math.min(rf, fit(tr.$2 + br.$2, height));
  return (
    tlX: tl.$1 * rf,
    tlY: tl.$2 * rf,
    trX: tr.$1 * rf,
    trY: tr.$2 * rf,
    brX: br.$1 * rf,
    brY: br.$2 * rf,
    blX: bl.$1 * rf,
    blY: bl.$2 * rf,
  );
}

/// CSS elliptical border-radius outline for a fixed decoration box. Caller
/// computes normalized radii against the border box before painting.
ui.Path _roundedBoxPath(
  ui.Rect r, {
  required double tlX,
  required double tlY,
  required double trX,
  required double trY,
  required double brX,
  required double brY,
  required double blX,
  required double blY,
}) {
  final ui.Path p = ui.Path();
  p.moveTo(r.left + tlX, r.top);
  p.lineTo(r.right - trX, r.top);
  if (trX > 0 && trY > 0) {
    p.arcToPoint(
      ui.Offset(r.right, r.top + trY),
      radius: ui.Radius.elliptical(trX, trY),
      clockwise: true,
    );
  } else {
    p.lineTo(r.right, r.top);
  }
  p.lineTo(r.right, r.bottom - brY);
  if (brX > 0 && brY > 0) {
    p.arcToPoint(
      ui.Offset(r.right - brX, r.bottom),
      radius: ui.Radius.elliptical(brX, brY),
      clockwise: true,
    );
  } else {
    p.lineTo(r.right, r.bottom);
  }
  p.lineTo(r.left + blX, r.bottom);
  if (blX > 0 && blY > 0) {
    p.arcToPoint(
      ui.Offset(r.left, r.bottom - blY),
      radius: ui.Radius.elliptical(blX, blY),
      clockwise: true,
    );
  } else {
    p.lineTo(r.left, r.bottom);
  }
  p.lineTo(r.left, r.top + tlY);
  if (tlX > 0 && tlY > 0) {
    p.arcToPoint(
      ui.Offset(r.left + tlX, r.top),
      radius: ui.Radius.elliptical(tlX, tlY),
      clockwise: true,
    );
  } else {
    p.lineTo(r.left, r.top);
  }
  return p..close();
}

/// Stroke an authored outline that follows elliptical border-radius corners.
/// The whole decorative path is defined in box coordinates; page clipping is
/// intentionally left to the canvas for fragmented group boxes.
void _paintRoundedOutline(
  ui.Canvas canvas,
  ui.Rect box, {
  required double tlX,
  required double tlY,
  required double trX,
  required double trY,
  required double brX,
  required double brY,
  required double blX,
  required double blY,
  required double offset,
  required double width,
  required String style,
  required ui.Color color,
}) {
  if (width <= 0 || box.isEmpty) return;
  final double d = offset + width / 2;
  final ui.Rect pathBox = box.inflate(d);
  if (pathBox.width <= 0.1 || pathBox.height <= 0.1) return;
  double grow(double r) => math.max(0, r + d);
  final String s = style.toLowerCase();
  if (s == 'double') {
    final ui.Rect outer = box.inflate(offset + width);
    final double lineW = width / 3;
    for (final double inset in <double>[width / 6, width * 5 / 6]) {
      final ui.Rect r = outer.deflate(inset);
      if (r.width <= 0.1 || r.height <= 0.1) continue;
      // Ring centerlines lie inside the outline's outer boundary. Their
      // rounded radii therefore grow by the distance from the original
      // border edge to that centerline, not by the inward rectangle inset.
      final double radiusDelta = offset + width - inset;
      double rad(double v) => math.max(0, v + radiusDelta);
      canvas.drawPath(
        _roundedBoxPath(
          r,
          tlX: rad(tlX),
          tlY: rad(tlY),
          trX: rad(trX),
          trY: rad(trY),
          brX: rad(brX),
          brY: rad(brY),
          blX: rad(blX),
          blY: rad(blY),
        ),
        ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = lineW
          ..color = color,
      );
    }
    return;
  }
  final ui.Path path = _roundedBoxPath(
    pathBox,
    tlX: grow(tlX),
    tlY: grow(tlY),
    trX: grow(trX),
    trY: grow(trY),
    brX: grow(brX),
    brY: grow(brY),
    blX: grow(blX),
    blY: grow(blY),
  );
  if (s != 'dotted' && s != 'dashed') {
    canvas.drawPath(
      path,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = ui.StrokeJoin.round
        ..color = color,
    );
    return;
  }
  final bool dotted = s == 'dotted';
  final ui.Paint paint = ui.Paint()
    ..style = dotted ? ui.PaintingStyle.fill : ui.PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = ui.StrokeCap.butt
    ..color = color;
  for (final ui.PathMetric metric in path.computeMetrics()) {
    if (dotted) {
      // Real round dots, spaced so the paper gap stays visible (a rounded
      // dash as long as the stroke width would close into a continuous ring).
      final double spacing = width * 2;
      for (double at = 0; at < metric.length; at += spacing) {
        final ui.Tangent? tangent = metric.getTangentForOffset(at);
        if (tangent != null)
          canvas.drawCircle(tangent.position, width / 2, paint);
      }
      continue;
    }
    double at = 0;
    while (at < metric.length) {
      final double end = math.min(at + 4, metric.length);
      canvas.drawPath(metric.extractPath(at, end), paint);
      at += 7;
    }
  }
}

/// Outer CSS box-shadow for fixed decoration boxes. Layers follow authored
/// order (first on top), spread tracks the rounded outline, and every shadow
/// is clipped outside the element's own border-box shape. Paint-only.
void _paintCellBoxShadow(
  ui.Canvas canvas,
  ui.Rect box,
  double tlX,
  double tlY,
  double trX,
  double trY,
  double brX,
  double brY,
  double blX,
  double blY,
  String spec,
  LayoutColors? colors,
) {
  if (spec == 'none' || box.isEmpty) return;
  final List<String> layers = spec.split(', ');
  ui.Path baseShape() => _roundedBoxPath(
    box,
    tlX: tlX,
    tlY: tlY,
    trX: trX,
    trY: trY,
    brX: brX,
    brY: brY,
    blX: blX,
    blY: blY,
  );
  for (final String layer in layers.reversed) {
    final List<String> toks = layer.split(RegExp(r'\s+'));
    if (toks.length != 5) return;
    final double? dx = _cssShadowLengthPt(toks[0], 0);
    final double? dy = _cssShadowLengthPt(toks[1], 0);
    final double? blur = _cssShadowLengthPt(toks[2], 0);
    final double? spread = _cssShadowLengthPt(toks[3], 0);
    if (dx == null || dy == null || blur == null || spread == null || blur < 0)
      return;
    ui.Color color;
    final String tok = toks[4];
    if (tok == 'currentColor') {
      color = colors?.text ?? const ui.Color(0xFF000000);
    } else {
      final String hex = tok.startsWith('#') ? tok.substring(1) : '';
      final int? rgb = hex.length >= 6
          ? int.tryParse(hex.substring(0, 6), radix: 16)
          : null;
      final int a = hex.length == 8
          ? int.tryParse(hex.substring(6, 8), radix: 16) ?? -1
          : 255;
      if (rgb == null || a < 0 || (hex.length != 6 && hex.length != 8)) return;
      color = ui.Color((a << 24) | rgb);
    }
    final ui.Rect r = box.inflate(spread).shift(ui.Offset(dx, dy));
    if (r.isEmpty) continue;
    double grow(double radius) => math.max(0, radius + spread);
    final ui.Path shadow = _roundedBoxPath(
      r,
      tlX: grow(tlX),
      tlY: grow(tlY),
      trX: grow(trX),
      trY: grow(trY),
      brX: grow(brX),
      brY: grow(brY),
      blX: grow(blX),
      blY: grow(blY),
    );
    final ui.Paint paint = ui.Paint()..color = color;
    if (blur > 0)
      paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur / 2.0);
    final double reach =
        blur * 3 + math.max(dx.abs(), dy.abs()) + spread.abs() + 8;
    final ui.Path outside = ui.Path.combine(
      ui.PathOperation.difference,
      ui.Path()..addRect(box.inflate(reach)),
      baseShape(),
    );
    canvas.save();
    canvas.clipPath(outside);
    canvas.drawPath(shadow, paint);
    canvas.restore();
  }
}

({List<ui.Color> colors, List<double> stops})? _parseGradientStops(String raw) {
  final List<ui.Color> colors = <ui.Color>[];
  final List<double> stops = <double>[];
  for (final String entry in raw.split('|')) {
    final List<String> p = entry.split(':');
    if (p.length != 2) return null;
    final int? argb = int.tryParse(p[0]);
    final double? stop = double.tryParse(p[1]);
    if (argb == null || stop == null) return null;
    colors.add(ui.Color(argb));
    stops.add(stop);
  }
  if (colors.length < 2 || colors.length != stops.length) return null;
  return (colors: colors, stops: stops);
}

ui.Offset? _radialPosition(
  String spec,
  double w,
  double h,
  double em,
  double rem,
) {
  List<String> t = spec.split(' ');
  if (spec == 'bottom center') t = <String>['center', 'bottom'];
  double edge(String tok, double extent, String? offset) {
    if (tok == 'left' || tok == 'top')
      return offset == null ? 0 : _radialLength(offset, extent, em, rem);
    if (tok == 'right' || tok == 'bottom')
      return extent -
          (offset == null ? 0 : _radialLength(offset, extent, em, rem));
    return extent / 2;
  }

  if (t.length >= 3) {
    bool xs = false, ys = false;
    double x = w / 2, y = h / 2;
    bool isOffset(String s) =>
        s != 'left' &&
        s != 'right' &&
        s != 'top' &&
        s != 'bottom' &&
        s != 'center';
    for (int i = 0; i < t.length; i++) {
      final String k = t[i];
      String? off;
      if (i + 1 < t.length && isOffset(t[i + 1])) off = t[++i];
      if ((k == 'left' || k == 'right') && !xs) {
        x = edge(k, w, off);
        xs = true;
      } else if ((k == 'top' || k == 'bottom') && !ys) {
        y = edge(k, h, off);
        ys = true;
      } else if (k == 'center') {
        if (!xs) {
          x = w / 2;
          xs = true;
        } else if (!ys) {
          y = h / 2;
          ys = true;
        } else
          return null;
      } else if (k != 'center') {
        return null;
      }
    }
    return ui.Offset(x, y);
  }
  if (t.length == 1) t = <String>[t[0], 'center'];
  if (t.length != 2) return null;
  double val(String s, double extent) {
    if (s == 'left' || s == 'top') return 0;
    if (s == 'right' || s == 'bottom') return extent;
    if (s == 'center') return extent / 2;
    return _radialLength(s, extent, em, rem);
  }

  return ui.Offset(val(t[0], w), val(t[1], h));
}

double _radialLength(String s, double percentExtent, double em, double rem) {
  final double? n = double.tryParse(
    s.replaceAll(RegExp(r'(px|pt|%|em|rem)$'), ''),
  );
  if (n == null) return 0;
  if (s.endsWith('%')) return percentExtent * n / 100;
  if (s.endsWith('px')) return n * kCssPxToPt;
  if (s.endsWith('rem')) return n * rem;
  if (s.endsWith('em')) return n * em;
  return n;
}

void _paintRadialGradient(
  ui.Canvas canvas,
  ui.Rect rect,
  String spec, {
  required double fontSize,
  required double remSize,
}) {
  final RegExpMatch? m = RegExp(
    r'^radial-gradient\(([^;]+);([^;]+);([^|]+)\|(.+)\)$',
  ).firstMatch(spec);
  if (m == null || rect.isEmpty) return;
  final String shape = m.group(1)!;
  final String sizeSpec = m.group(2)!;
  final ui.Offset? center = _radialPosition(
    m.group(3)!,
    rect.width,
    rect.height,
    fontSize,
    remSize,
  );
  final ({List<ui.Color> colors, List<double> stops})? gs = _parseGradientStops(
    m.group(4)!,
  );
  if (center == null || gs == null) return;
  final double x = rect.left + center.dx, y = rect.top + center.dy;
  double rx, ry;
  if (const <String>{
    'closest-side',
    'closest-corner',
    'farthest-side',
    'farthest-corner',
  }.contains(sizeSpec)) {
    final double dxNear = math.min(center.dx, rect.width - center.dx);
    final double dxFar = math.max(center.dx, rect.width - center.dx);
    final double dyNear = math.min(center.dy, rect.height - center.dy);
    final double dyFar = math.max(center.dy, rect.height - center.dy);
    if (shape == 'circle') {
      rx = ry = switch (sizeSpec) {
        'closest-side' => math.min(dxNear, dyNear),
        'farthest-side' => math.max(dxFar, dyFar),
        'closest-corner' => math.sqrt(dxNear * dxNear + dyNear * dyNear),
        _ => math.sqrt(dxFar * dxFar + dyFar * dyFar),
      };
    } else {
      final double k = sizeSpec.endsWith('corner') ? math.sqrt2 : 1.0;
      rx = (sizeSpec.startsWith('closest') ? dxNear : dxFar) * k;
      ry = (sizeSpec.startsWith('closest') ? dyNear : dyFar) * k;
    }
  } else {
    final List<String> parts = sizeSpec.split(' ');
    rx = _radialLength(parts[0], rect.width, fontSize, remSize);
    ry = shape == 'circle'
        ? rx
        : _radialLength(
            parts.length > 1 ? parts[1] : parts[0],
            rect.height,
            fontSize,
            remSize,
          );
  }
  if (!rx.isFinite || !ry.isFinite || rx <= 0.01 || ry <= 0.01) return;
  if (shape == 'circle' || (rx - ry).abs() < 0.001) {
    final double r = rx;
    canvas.drawRect(
      rect,
      ui.Paint()
        ..shader = ui.Gradient.radial(ui.Offset(x, y), r, gs.colors, gs.stops),
    );
  } else {
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(rx, ry);
    final ui.Rect local = ui.Rect.fromLTRB(
      (rect.left - x) / rx,
      (rect.top - y) / ry,
      (rect.right - x) / rx,
      (rect.bottom - y) / ry,
    );
    canvas.drawRect(
      local,
      ui.Paint()
        ..shader = ui.Gradient.radial(ui.Offset.zero, 1.0, gs.colors, gs.stops),
    );
    canvas.restore();
  }
}

void _paintGradientLayer(
  ui.Canvas canvas,
  ui.Rect rect,
  String spec, {
  required double fontSize,
  required double remSize,
}) {
  if (spec.startsWith('radial-gradient(')) {
    _paintRadialGradient(
      canvas,
      rect,
      spec,
      fontSize: fontSize,
      remSize: remSize,
    );
  } else {
    _paintLinearGradient(canvas, rect, spec);
  }
}

bool _isGradientSpec(String? s) =>
    s != null &&
    (s.startsWith('linear-gradient(') || s.startsWith('radial-gradient('));

const String _kBgListMarker = '\u001fmulti\u001f';
const String _kBgLayerSep = '\u001e';

bool _isBackgroundLayerList(String? s) =>
    s != null && s.startsWith(_kBgListMarker);

List<String> _backgroundSpecs(String? raw) {
  if (raw == null || raw == 'none') return const <String>[];
  if (_isBackgroundLayerList(raw)) {
    return raw.substring(_kBgListMarker.length).split(_kBgLayerSep);
  }
  return <String>[raw];
}

String _backgroundLayerProperty(String? raw, int index, String fallback) {
  if (raw == null || raw.isEmpty) return fallback;
  final List<String> parts = raw.split(', ');
  if (parts.isEmpty) return fallback;
  return parts[index % parts.length];
}

/// Per-layer decoded image or gradient plus its resolved CSS paint metadata.
class BackgroundLayer {
  const BackgroundLayer({
    this.image,
    this.gradient,
    required this.repeat,
    required this.position,
    required this.size,
    required this.areaLeft,
    required this.areaRight,
    required this.areaTop,
    required this.areaBottom,
    required this.clipLeft,
    required this.clipRight,
    required this.clipTop,
    required this.clipBottom,
  });
  final ui.Image? image;
  final String? gradient;
  final String repeat;
  final String position;
  final String size;
  final double areaLeft, areaRight, areaTop, areaBottom;
  final double clipLeft, clipRight, clipTop, clipBottom;
}

/// Native bounded linear-gradient paint. Angle is CSS clockwise from up;
/// gradient line spans the requested rectangle's corners as CSS specifies.
void _paintLinearGradient(ui.Canvas canvas, ui.Rect rect, String spec) {
  final RegExpMatch? m = RegExp(r'^linear-gradient\(([^|]+)\|(.+)\)$')
      .firstMatch(spec);
  if (m == null || rect.isEmpty) return;
  final double? angle = double.tryParse(m.group(1)!);
  if (angle == null || !angle.isFinite) return;
  final List<ui.Color> colors = <ui.Color>[];
  final List<double> stops = <double>[];
  for (final String entry in m.group(2)!.split('|')) {
    final List<String> p = entry.split(':');
    if (p.length != 2) return;
    final int? argb = int.tryParse(p[0]);
    final double? stop = double.tryParse(p[1]);
    if (argb == null || stop == null) return;
    colors.add(ui.Color(argb));
    stops.add(stop);
  }
  if (colors.length < 2 || colors.length != stops.length) return;
  final double rad = angle * math.pi / 180;
  final double dx = math.sin(rad), dy = -math.cos(rad);
  final double length = (rect.width * dx.abs() + rect.height * dy.abs());
  if (length <= 0.01) return;
  final ui.Offset center = rect.center;
  final ui.Shader shader = ui.Gradient.linear(
    ui.Offset(center.dx - dx * length / 2, center.dy - dy * length / 2),
    ui.Offset(center.dx + dx * length / 2, center.dy + dy * length / 2),
    colors,
    stops,
  );
  canvas.drawRect(rect, ui.Paint()..shader = shader);
}

void _paintContainerBackdrop(
  ui.Canvas canvas,
  ContainerBackdropItem bd,
  LayoutColors? colors,
) {
  if (bd.width <= 0 || bd.height <= 0) return;
  final ui.Color paper = colors?.paper ?? const ui.Color(0xFFFFFFFF);
  final bool paperDark = paper.computeLuminance() < 0.4;
  final ui.Rect rect = ui.Rect.fromLTWH(bd.x, bd.y, bd.width, bd.height);
  final CssBox? cb = bd.box;

  // Complete-box outer shadow: use the unfragmented rectangle mapped to this
  // page, so page breaks never create extra shadow edges; the page clips it.
  if (cb?.boxShadow != null && cb!.boxShadow != 'none') {
    final ui.Rect full = bd.fullBox ?? rect;
    _paintCellBoxShadow(
      canvas,
      full,
      bd.radiusTopLeftX,
      bd.radiusTopLeftY,
      bd.radiusTopRightX,
      bd.radiusTopRightY,
      bd.radiusBottomRightX,
      bd.radiusBottomRightY,
      bd.radiusBottomLeftX,
      bd.radiusBottomLeftY,
      cb.boxShadow!,
      colors,
    );
  }

  final CssBorderSide? outline = cb?.outline;
  if (outline != null && outline.isNotEmpty) {
    final double ow = _borderLenPt(outline.width, bd.fontSize);
    final String os = (outline.style ?? 'none').toLowerCase();
    if (ow > 0 && os != 'none' && os != 'hidden') {
      final double offset = _boxLength(
        cb!.outlineOffset,
        em: bd.fontSize,
        rem: bd.fontSize,
        percentBasis: 0,
        allowNegative: true,
      );
      final ui.Color authored = outline.colorArgb != null
          ? ui.Color(outline.colorArgb!)
          : (colors?.rule ?? const ui.Color(0xFF999999));
      final ui.Color ink = paperDark
          ? invertBlackWhiteColor(authored)
          : authored;
      final bool groupRounded =
          bd.radiusTopLeftX +
              bd.radiusTopLeftY +
              bd.radiusTopRightX +
              bd.radiusTopRightY +
              bd.radiusBottomRightX +
              bd.radiusBottomRightY +
              bd.radiusBottomLeftX +
              bd.radiusBottomLeftY >
          0.001;
      if (groupRounded && bd.fullBox != null) {
        _paintRoundedOutline(
          canvas,
          bd.fullBox!,
          tlX: bd.radiusTopLeftX,
          tlY: bd.radiusTopLeftY,
          trX: bd.radiusTopRightX,
          trY: bd.radiusTopRightY,
          brX: bd.radiusBottomRightX,
          brY: bd.radiusBottomRightY,
          blX: bd.radiusBottomLeftX,
          blY: bd.radiusBottomLeftY,
          offset: offset,
          width: ow,
          style: os,
          color: ink,
        );
      } else {
        final ui.Rect outer = rect.inflate(offset + ow);
        if (bd.startsBox && bd.endsBox) {
          paintBlockBorder(
            canvas: canvas,
            rect: outer,
            style: os,
            width: ow,
            color: ink,
            radius: _borderLenPt(cb.borderRadius, bd.fontSize),
          );
        } else {
          final BlockBorderSide side = BlockBorderSide(
            width: ow,
            style: os,
            color: ink,
          );
          paintBlockBorderSides(
            canvas: canvas,
            rect: outer,
            top: bd.startsBox ? side : null,
            bottom: bd.endsBox ? side : null,
            left: side,
            right: side,
          );
        }
      }
    }
  }

  // box-decoration-break: slice — top corners exist only on the first
  // fragment, bottom corners only on the last. Middle fragments are straight.
  final double tlX = bd.startsBox ? bd.radiusTopLeftX : 0;
  final double tlY = bd.startsBox ? bd.radiusTopLeftY : 0;
  final double trX = bd.startsBox ? bd.radiusTopRightX : 0;
  final double trY = bd.startsBox ? bd.radiusTopRightY : 0;
  final double brX = bd.endsBox ? bd.radiusBottomRightX : 0;
  final double brY = bd.endsBox ? bd.radiusBottomRightY : 0;
  final double blX = bd.endsBox ? bd.radiusBottomLeftX : 0;
  final double blY = bd.endsBox ? bd.radiusBottomLeftY : 0;
  final bool rounded = tlX + tlY + trX + trY + brX + brY + blX + blY > 0.001;
  if (rounded) {
    canvas.save();
    canvas.clipPath(
      _roundedBoxPath(
        rect,
        tlX: tlX,
        tlY: tlY,
        trX: trX,
        trY: trY,
        brX: brX,
        brY: brY,
        blX: blX,
        blY: blY,
      ),
    );
  }

  if (bd.argb != null) {
    canvas.drawRect(
      rect,
      ui.Paint()..color = _inlineBackgroundColor(bd.argb!, paper),
    );
  }
  final List<BackgroundLayer> groupPaintLayers =
      bd.backgroundLayers ??
      ((bd.backgroundImage != null || bd.backgroundGradient != null)
          ? <BackgroundLayer>[
              BackgroundLayer(
                image: bd.backgroundImage,
                gradient: bd.backgroundGradient,
                repeat: bd.backgroundRepeat ?? 'repeat',
                position: bd.backgroundPosition ?? 'left top',
                size: bd.backgroundSize ?? 'auto auto',
                areaLeft: bd.backgroundAreaLeft,
                areaRight: bd.backgroundAreaRight,
                areaTop: bd.backgroundAreaTop,
                areaBottom: bd.backgroundAreaBottom,
                clipLeft: bd.backgroundClipLeft,
                clipRight: bd.backgroundClipRight,
                clipTop: bd.backgroundClipTop,
                clipBottom: bd.backgroundClipBottom,
              ),
            ]
          : const <BackgroundLayer>[]);
  final ui.Rect bgBase = bd.fullBox ?? rect;
  for (final BackgroundLayer layer in groupPaintLayers.reversed) {
    // Complete-box coordinate space, then clipped to this page fragment.
    final ui.Rect origin = ui.Rect.fromLTRB(
      bgBase.left + layer.areaLeft,
      bgBase.top + layer.areaTop,
      bgBase.right - layer.areaRight,
      bgBase.bottom - layer.areaBottom,
    );
    final ui.Rect clip = ui.Rect.fromLTRB(
      rect.left + layer.clipLeft,
      rect.top + layer.clipTop,
      rect.right - layer.clipRight,
      rect.bottom - layer.clipBottom,
    );
    _paintAuthorBackground(
      canvas,
      origin,
      layer.image,
      gradientSpec: layer.gradient,
      repeat: layer.repeat,
      position: layer.position,
      size: layer.size,
      fontSize: bd.fontSize,
      remSize: bd.remSize,
      clipRect: clip,
    );
  }

  if (cb == null || !cb.hasBorder) {
    if (rounded) canvas.restore();
    return;
  }
  if (bd.borderImage != null &&
      _paintGroupBorderImage(
        canvas,
        rect,
        cb,
        bd.fontSize,
        bd.borderImage!,
        starts: bd.startsBox,
        ends: bd.endsBox,
      )) {
    if (rounded) canvas.restore();
    return;
  }
  BlockBorderSide? resolve(CssBorderSide? side, double width) {
    if (width <= 0) return null;
    final ui.Color bookBorder = side?.colorArgb != null
        ? ui.Color(side!.colorArgb!)
        : (colors?.rule ?? const ui.Color(0xFF999999));
    return BlockBorderSide(
      width: width,
      style: (side?.style ?? 'solid').toLowerCase(),
      color: paperDark ? invertBlackWhiteColor(bookBorder) : bookBorder,
    );
  }

  final BlockBorderSide? btRaw = resolve(
    cb.borderTop,
    _visibleBorderWidth(cb.borderTop, bd.fontSize),
  );
  final BlockBorderSide? br = resolve(
    cb.borderRight,
    _visibleBorderWidth(cb.borderRight, bd.fontSize),
  );
  final BlockBorderSide? bbRaw = resolve(
    cb.borderBottom,
    _visibleBorderWidth(cb.borderBottom, bd.fontSize),
  );
  final BlockBorderSide? bl = resolve(
    cb.borderLeft,
    _visibleBorderWidth(cb.borderLeft, bd.fontSize),
  );
  final BlockBorderSide? bt = bd.startsBox ? btRaw : null;
  final BlockBorderSide? bb = bd.endsBox ? bbRaw : null;
  final bool uniform =
      !rounded &&
      bt != null &&
      br != null &&
      bb != null &&
      bl != null &&
      bt.width == br.width &&
      bt.width == bb.width &&
      bt.width == bl.width &&
      bt.style == br.style &&
      bt.style == bb.style &&
      bt.style == bl.style &&
      bt.color == br.color &&
      bt.color == bb.color &&
      bt.color == bl.color;
  if (uniform) {
    if (bt.style != 'none' && bt.style != 'hidden') {
      paintBlockBorder(
        canvas: canvas,
        rect: rect,
        style: bt.style,
        width: bt.width,
        color: bt.color,
        radius: _borderLenPt(cb.borderRadius, bd.fontSize),
      );
    }
  } else {
    paintBlockBorderSides(
      canvas: canvas,
      rect: rect,
      top: bt,
      right: br,
      bottom: bb,
      left: bl,
    );
  }
  if (rounded) canvas.restore();
}

/// Paint authored CSS background-image pixels inside a fixed decoration box.
///
/// Supports canonical `auto`, `100% 100%`, `cover` and `contain`; repeat,
/// repeat-x, repeat-y, no-repeat; top-left (default) and center positioning.
/// The source is a package-local decoded image. Everything is clipped to the
/// box so cover/tiling can never leak outside the author's element.
void _paintAuthorBackground(
  ui.Canvas canvas,
  ui.Rect box,
  ui.Image? image, {
  String? gradientSpec,
  String? repeat,
  String? position,
  String? size,
  double insetLeft = 0,
  double insetRight = 0,
  double insetTop = 0,
  double insetBottom = 0,
  double fontSize = 16.0,
  double remSize = 16.0,
  ui.Rect? clipRect,
}) {
  final ui.Rect area = ui.Rect.fromLTRB(
    box.left + insetLeft,
    box.top + insetTop,
    box.right - insetRight,
    box.bottom - insetBottom,
  );
  final ui.Rect paintBounds = clipRect ?? area;
  final bool isGradient = gradientSpec != null;
  if (area.width <= 0.1 ||
      area.height <= 0.1 ||
      (!isGradient &&
          (image == null || image.width <= 0 || image.height <= 0))) {
    return;
  }
  // Gradients have no intrinsic dimensions: auto uses the positioning area.
  // Explicit CSS sizing then transforms this area-sized tile like an image.
  final double naturalW = isGradient ? area.width : image!.width * kCssPxToPt;
  final double naturalH = isGradient ? area.height : image!.height * kCssPxToPt;
  double tileW = naturalW;
  double tileH = naturalH;
  final String sizeSpec = size?.trim().toLowerCase() ?? 'auto auto';
  if (sizeSpec == 'cover') {
    final double k = math.max(area.width / tileW, area.height / tileH);
    tileW *= k;
    tileH *= k;
  } else if (sizeSpec == 'contain') {
    final double k = math.min(area.width / tileW, area.height / tileH);
    tileW *= k;
    tileH *= k;
  } else {
    final List<String> st = sizeSpec.split(RegExp(r'\s+'));
    if (st.length != 2) return;
    double? dim(String t, double natural, double extent) {
      if (t == 'auto') return null;
      final double? n = double.tryParse(
        t.replaceAll(RegExp(r'(px|pt|%|em|rem)$'), ''),
      );
      if (n == null || n < 0) return -1;
      if (t.endsWith('%')) return extent * n / 100;
      if (t.endsWith('px')) return n * kCssPxToPt;
      if (t.endsWith('rem')) return n * remSize;
      if (t.endsWith('em')) return n * fontSize;
      if (t.endsWith('pt')) return n;
      return null;
    }

    final double? w = dim(st[0], naturalW, area.width);
    final double? h = dim(st[1], naturalH, area.height);
    if (w == -1 || h == -1) return;
    if (w != null && h != null) {
      tileW = w;
      tileH = h;
    } else if (w != null) {
      tileW = w;
      tileH = naturalH > 0 ? w * naturalH / naturalW : naturalH;
    } else if (h != null) {
      tileH = h;
      tileW = naturalH > 0 ? h * naturalW / naturalH : naturalW;
    }
  }
  if (tileW <= 0.01 || tileH <= 0.01 || !tileW.isFinite || !tileH.isFinite)
    return;
  double positionOffset(String tok, double extent, double tile) {
    final String t = tok.trim().toLowerCase();
    if (t == 'left' || t == 'top') return 0;
    if (t == 'right' || t == 'bottom') return extent - tile;
    if (t == 'center') return (extent - tile) / 2;
    final double? n = double.tryParse(
      t.replaceAll(RegExp(r'(px|pt|%|em|rem)$'), ''),
    );
    if (n == null) return 0;
    if (t.endsWith('%')) return (extent - tile) * n / 100;
    if (t.endsWith('px')) return n * kCssPxToPt;
    if (t.endsWith('rem')) return n * remSize;
    if (t.endsWith('em')) return n * fontSize;
    if (t.endsWith('pt')) return n;
    return 0;
  }

  List<String> pos = (position ?? 'left top').trim().toLowerCase().split(
    RegExp(r'\s+'),
  );
  double offsetX = 0;
  double offsetY = 0;
  if (pos.length >= 3) {
    bool xSet = false, ySet = false;
    double edgeDelta(String s, double extent) {
      final double? n = double.tryParse(
        s.replaceAll(RegExp(r'(px|pt|%|em|rem)$'), ''),
      );
      if (n == null) return 0;
      if (s.endsWith('%')) return extent * n / 100;
      if (s.endsWith('px')) return n * kCssPxToPt;
      if (s.endsWith('rem')) return n * remSize;
      if (s.endsWith('em')) return n * fontSize;
      return n;
    }

    bool isOffsetToken(String s) =>
        s != 'left' &&
        s != 'right' &&
        s != 'top' &&
        s != 'bottom' &&
        s != 'center';
    for (int i = 0; i < pos.length; i++) {
      final String k = pos[i];
      String? edgeOffset;
      if (i + 1 < pos.length && isOffsetToken(pos[i + 1]))
        edgeOffset = pos[++i];
      if (k == 'left' || k == 'right') {
        if (!xSet) {
          final double d = edgeOffset == null
              ? 0
              : edgeDelta(edgeOffset, area.width);
          offsetX = k == 'left' ? d : area.width - tileW - d;
          xSet = true;
        }
      } else if (k == 'top' || k == 'bottom') {
        if (!ySet) {
          final double d = edgeOffset == null
              ? 0
              : edgeDelta(edgeOffset, area.height);
          offsetY = k == 'top' ? d : area.height - tileH - d;
          ySet = true;
        }
      } else if (k == 'center') {
        if (!xSet) {
          offsetX = (area.width - tileW) / 2;
          xSet = true;
        } else if (!ySet) {
          offsetY = (area.height - tileH) / 2;
          ySet = true;
        }
      }
    }
    if (!xSet) offsetX = 0;
    if (!ySet) offsetY = 0;
  } else {
    if (position == 'bottom center') pos = <String>['center', 'bottom'];
    if (pos.length == 1) pos = <String>[pos[0], 'center'];
    if (pos.length != 2) pos = <String>['left', 'top'];
    offsetX = positionOffset(pos[0], area.width, tileW);
    offsetY = positionOffset(pos[1], area.height, tileH);
  }
  final String mode = repeat ?? 'repeat';
  final List<String> rt = mode.split(' ');
  final String mx = rt.length == 1
      ? (mode == 'repeat-x'
            ? 'repeat'
            : mode == 'repeat-y'
            ? 'no-repeat'
            : mode)
      : rt[0];
  final String my = rt.length == 1
      ? (mode == 'repeat-y'
            ? 'repeat'
            : mode == 'repeat-x'
            ? 'no-repeat'
            : mode)
      : rt[1];
  ({double start, double step, double tile, int? count}) axisTiles(
    String mode,
    double origin,
    double extent,
    double offset,
    double tile,
    double boundMin,
    double boundMax,
  ) {
    if (mode == 'round') {
      final int n = math.max(1, (extent / tile).round());
      final double fitted = extent / n;
      return (start: origin, step: fitted, tile: fitted, count: n);
    }
    if (mode == 'space') {
      final int n = math.max(1, (extent / tile).floor());
      if (n == 1)
        return (start: origin + offset, step: tile, tile: tile, count: 1);
      final double step = tile + (extent - n * tile) / (n - 1);
      return (start: origin, step: step, tile: tile, count: n);
    }
    final bool rep = mode == 'repeat';
    double start = origin + offset;
    if (rep) {
      while (start - tile >= boundMin - 0.01) start -= tile;
      while (start + tile <= boundMin + 0.01) start += tile;
    }
    return (start: start, step: tile, tile: tile, count: rep ? null : 1);
  }

  final ax = axisTiles(
    mx,
    area.left,
    area.width,
    offsetX,
    tileW,
    paintBounds.left,
    paintBounds.right,
  );
  final ay = axisTiles(
    my,
    area.top,
    area.height,
    offsetY,
    tileH,
    paintBounds.top,
    paintBounds.bottom,
  );
  final ui.Paint paint = ui.Paint()
    ..filterQuality = ui.FilterQuality.medium
    ..isAntiAlias = true;
  final ui.Rect? src = isGradient
      ? null
      : ui.Rect.fromLTWH(
          0,
          0,
          image!.width.toDouble(),
          image.height.toDouble(),
        );
  canvas.save();
  canvas.clipRect(paintBounds);
  for (int row = 0; row < 1024; row++) {
    if (ay.count != null && row >= ay.count!) break;
    final double y = ay.start + row * ay.step;
    for (int col = 0; col < 1024; col++) {
      if (ax.count != null && col >= ax.count!) break;
      final double x = ax.start + col * ax.step;
      final ui.Rect tile = ui.Rect.fromLTWH(x, y, ax.tile, ay.tile);
      if (isGradient) {
        _paintGradientLayer(
          canvas,
          tile,
          gradientSpec,
          fontSize: fontSize,
          remSize: remSize,
        );
      } else {
        canvas.drawImageRect(image!, src!, tile, paint);
      }
      if (ax.count == null && x + ax.step >= paintBounds.right - 0.01) break;
    }
    if (ay.count == null && y + ay.step >= paintBounds.bottom - 0.01) break;
  }
  canvas.restore();
}

Color _inlineBackgroundColor(int argb, Color paper) {
  final Color bookBg = Color(argb);
  if (paper.computeLuminance() < 0.4 && bookBg.computeLuminance() > 0.6) {
    final HSLColor hsl = HSLColor.fromColor(bookBg);
    return hsl
        .withLightness(0.16)
        .withSaturation((hsl.saturation * 0.6).clamp(0.0, 0.5))
        .toColor();
  }
  return bookBg;
}

/// 块级图片 / 矢量图的横向位置。
///
/// 默认居中（这也是绝大多数书里插图的样子）；作者写了 `text-align` 就照它来 ——
/// `<img>` 是行内替换元素，父元素的 `text-align` 会影响它，所以这是对的行为。
double _alignedImageX(String? align, double contentW, double w) =>
    switch (align) {
      'left' => 0.0,
      'right' => contentW - w,
      _ => (contentW - w) / 2,
    };

TextDecoration? _decoration(TextRun r) {
  final List<TextDecoration> lines = <TextDecoration>[
    if (r.underline) TextDecoration.underline,
    if (r.strike) TextDecoration.lineThrough,
    if (r.overline) TextDecoration.overline,
  ];
  if (lines.isEmpty) return null;
  return lines.length == 1 ? lines.single : TextDecoration.combine(lines);
}

// ── run 切分 ────────────────────────────────────────────────────────────

int _totalLength(List<TextRun> runs) {
  var n = 0;
  for (final r in runs) {
    n += r.text.length;
  }
  return n;
}

/// 按字符下标切开 runs，返回 [start, end) 范围。
List<TextRun> _sliceRuns(List<TextRun> runs, int start, int end) {
  final out = <TextRun>[];
  var pos = 0;
  for (final r in runs) {
    final len = r.text.length;
    final s = pos;
    final e = pos + len;
    pos = e;
    if (e <= start || s >= end) continue;
    final from = (start - s).clamp(0, len);
    final to = (end - s).clamp(0, len);
    if (to > from) out.add(r.slice(from, to));
  }
  return out;
}

/// 去掉开头连续的空白（切页处经常留下一个孤立空格）。
List<TextRun> _trimLeadingSpace(List<TextRun> runs) {
  final out = <TextRun>[];
  var trimming = true;
  for (final r in runs) {
    if (!trimming) {
      out.add(r);
      continue;
    }
    final t = r.text.replaceFirst(RegExp(r'^[ \t\n]+'), '');
    if (t.isEmpty) continue;
    trimming = false;
    out.add(r.copyWith(text: t));
  }
  return out;
}

// ── 正文表格宽页排版工具 ──────────────────────────────────────────────

/// 把一张表按 [contentW] 排进不跨页的宽纸，供正文缩到当前列宽前复用。
///
/// 这个工具不用于弹窗：表格放大镜复用正文 LaidOutPage，按 TableItem.cropRect
/// 裁切显示。返回页的 [contentOrigin] 为 Offset.zero。
LaidOutPage layoutTableStandalone({
  required TableData table,
  required EbookTypo typo,
  required LayoutColors colors,
  double contentW = kTableStandaloneWidth,
  int? blockIndex,
  Color? borderColor,
  double? borderWidth,
  Map<String, ui.Image> inlineImages = const <String, ui.Image>{},

  /// Optional read-only outer table bounds, including outer border-spacing
  /// when active. Does not alter the returned page or any item by itself.
  void Function(Rect bounds)? onTableBounds,
}) {
  // 不换页：整表排进一张无限高的纸里，最后按实际用掉的高度裁。
  final List<PageItem> items = <PageItem>[];
  Rect? tableBounds;
  void noopNewPage() {}
  _placeTable(
    table: table,
    items: items,
    cursor: 0,
    contentW: contentW,
    // **不给 tableId**：layoutTableStandalone 只是「按给定宽度排一遍」的工具，
    // 它产出的 TableItem 会被调用方再包一层 —— 给了就重复两条
    // （探针实证：同一页出现两个 TableItem，几何完全相同）。
    // 调用方（layoutChapter 的表格分支）自己加那一条。
    tableId: -1,
    blockIndex: blockIndex,
    borderColor: borderColor,
    borderWidth: borderWidth,
    inlineImages: inlineImages,
    // 给一个足够大的高度，任何表都不会触发换页逻辑（它只在 h > remaining
    // 且 h <= contentH 时换页；这里 contentH 无限大 ⟹ 永不换页）。
    contentH: double.infinity,
    typo: typo,
    colors: colors,
    newPage: noopNewPage,
    onTableBounds: (Rect r) {
      tableBounds = r;
      onTableBounds?.call(r);
    },
  );
  // 实际高度 = 所有 item 的最低点（含线）。空表给一个最小高度，免得弹窗里
  // 出现一个零高的白框。
  double bottom = 0;
  double right = 0;
  for (final PageItem it in items) {
    final double h = switch (it) {
      TextItem t => t.height,
      RuleItem r => r.height,
      ImageItem i => i.height,
      MissingImageItem m => m.height,
      VectorArtItem v => v.height,
      TableItem t => t.height,
      CellBackgroundItem c => c.height,
    };
    final double w = switch (it) {
      TextItem t => t.availW,
      RuleItem r => r.width,
      ImageItem i => i.width,
      MissingImageItem m => m.width,
      VectorArtItem v => v.width,
      TableItem t => t.width,
      CellBackgroundItem c => c.width,
    };
    if (it.y + h > bottom) bottom = it.y + h;
    if (it.x + w > right) right = it.x + w;
  }
  // Outer border-spacing has no painted cell item; include the full table box
  // in the standalone page extent. With spacing zero these are no larger than
  // the existing item extents and the historical values are preserved.
  if (tableBounds != null) {
    if (tableBounds!.right > right) right = tableBounds!.right;
    if (tableBounds!.bottom > bottom) bottom = tableBounds!.bottom;
  }
  return LaidOutPage(
    size: PageSize(
      (right > contentW ? right : contentW),
      bottom > 0 ? bottom : typo.bodySize * 3,
    ),
    items: items,
    contentOrigin: ui.Offset.zero,
  );
}

/// 正文表格先用宽页排版，再缩进正文列宽；弹窗放大镜复用缩小后的源页几何。
const double kTableStandaloneWidth = 900;

/// 把一个 PageItem 按 [k] 缩放并平移到 [dy]（整表缩小到一页用）。
///
/// 只缩几何、不改字号：TextItem 的 spec 原样带过去，绘制时由外层画布变换
/// 承担缩放 —— 与 EPUB 放大后依然清晰是同一个机制（绘制指令是 point 坐标）。
PageItem _scaledItem(PageItem it, double k, double dy) {
  switch (it) {
    case TextItem t:
      // **只缩字号与行高，宽度保持原样**（用户 2026-11-08 第 1 点）。
      //
      // 表格该像图片一样自适应正文宽：缩的是字，不是纸。宽度跟着缩会让
      // 表变窄、右边留一大片空白（上一版就是这么错的）。
      //
      // 字号必须缩：只缩宽度的话字号不变 ⟹ 行高不变 ⟹ 折行变多 ⟹ 整表
      // 反而更高，迭代永远收敛不了（实测缩到 0.2 仍越界）。
      final _BlockSpec spec = t._spec.copyWith(
        size: t._spec.size * k,
        lineHeight: t._spec.lineHeight * k,
        gapTop: t._spec.gapTop * k,
        gapBottom: t._spec.gapBottom * k,
        leftPad: t._spec.leftPad * k,
        markerColumnW: t._spec.markerColumnW * k,
        letterSpacing: t._spec.letterSpacing == null
            ? null
            : t._spec.letterSpacing! * k,
        wordSpacing: t._spec.wordSpacing == null
            ? null
            : t._spec.wordSpacing! * k,
      );
      // 正文缩小后 cell 的 availW 必须同步缩，否则右沿会溢出内容区。
      // 弹窗复用这一组已经缩小的source items，不在这里额外重新排版。
      final double w = t.availW * k;
      final double indent = t._lineIndent * k;
      final List<TextRun> scaledRuns = <TextRun>[
        for (final TextRun r in t._runs)
          if (r.imageWidth != null)
            r.copyWith(
              imageWidth: r.imageWidth! * k,
              imageHeight: (r.imageHeight ?? r.imageWidth!) * k,
            )
          else
            r,
      ];
      final TextPainter tp = _buildPainter(
        scaledRuns,
        spec,
        t._colors,
        w - indent,
        fontFamily: t.fontFamily,
        fontFamilyFallback: t.fontFamilyFallback,
        latinFontFamily: t.latinFontFamily,
        digitFontFamily: t.digitFontFamily,
        fonts: t.fonts,
        textAlign: t.align,
      );
      tp.layout(maxWidth: w - indent);
      final double scaledHeight = tp.height;
      tp.dispose();
      return t.copyWith(
        x: t.x * k,
        y: t.y * k + dy,
        runs: scaledRuns,
        spec: spec,
        availW: w,
        lineIndent: indent,
        height: scaledHeight,
      );
    case RuleItem r:
      // 线也要缩 x/width：表格是「宽纸排完再缩到正文宽」，线不缩就会比格子
      // 宽出一大截（实测线 720 宽、格子只有 145）。
      return RuleItem(
        x: r.x * k,
        y: r.y * k + dy,
        width: r.width * k,
        height: r.height * k,
        color: r.color,
        tone: r.tone,
      );
    case CellBackgroundItem c:
      BlockBorderSide? scaled(BlockBorderSide? side) => side == null
          ? null
          : BlockBorderSide(
              width: side.width * k,
              style: side.style,
              color: side.color,
            );
      return CellBackgroundItem(
        x: c.x * k,
        y: c.y * k + dy,
        width: c.width * k,
        height: c.height * k,
        argb: c.argb,
        backgroundImage: c.backgroundImage,
        backgroundRepeat: c.backgroundRepeat,
        backgroundPosition: c.backgroundPosition,
        backgroundSize: c.backgroundSize,
        backgroundGradient: c.backgroundGradient,
        backgroundLayers: c.backgroundLayers,
        colorClipLeft: c.colorClipLeft * k,
        colorClipRight: c.colorClipRight * k,
        colorClipTop: c.colorClipTop * k,
        colorClipBottom: c.colorClipBottom * k,
        backgroundClipLeft: c.backgroundClipLeft * k,
        backgroundClipRight: c.backgroundClipRight * k,
        backgroundClipTop: c.backgroundClipTop * k,
        backgroundClipBottom: c.backgroundClipBottom * k,
        backgroundAreaLeft: c.backgroundAreaLeft * k,
        backgroundAreaRight: c.backgroundAreaRight * k,
        backgroundAreaTop: c.backgroundAreaTop * k,
        backgroundAreaBottom: c.backgroundAreaBottom * k,
        radiusTopLeftX: c.radiusTopLeftX * k,
        radiusTopLeftY: c.radiusTopLeftY * k,
        radiusTopRightX: c.radiusTopRightX * k,
        radiusTopRightY: c.radiusTopRightY * k,
        radiusBottomRightX: c.radiusBottomRightX * k,
        radiusBottomRightY: c.radiusBottomRightY * k,
        radiusBottomLeftX: c.radiusBottomLeftX * k,
        radiusBottomLeftY: c.radiusBottomLeftY * k,
        outline: scaled(c.outline),
        outlineOffset: c.outlineOffset * k,
        boxShadow: c.boxShadow,
        opacity: c.opacity,
        fontSize: c.fontSize * k,
        remSize: c.remSize * k,
        top: scaled(c.top),
        right: scaled(c.right),
        bottom: scaled(c.bottom),
        left: scaled(c.left),
      );
    case ImageItem i:
      // 图等比缩（宽高都乘 k），否则会变形。
      return ImageItem(
        x: i.x * k,
        y: i.y * k + dy,
        path: i.path,
        naturalWidth: i.naturalWidth,
        naturalHeight: i.naturalHeight,
        width: i.width * k,
        height: i.height * k,
        boxShadow: i.boxShadow,
      );
    case MissingImageItem m:
      return MissingImageItem(
        x: m.x * k,
        y: m.y * k + dy,
        width: m.width * k,
        height: m.height * k,
        label: m.label,
        color: m.color,
        textColor: m.textColor,
        fontSize: m.fontSize * k,
      );
    case VectorArtItem v:
      return VectorArtItem(
        x: v.x * k,
        y: v.y * k + dy,
        doc: v.doc,
        width: v.width * k,
        height: v.height * k,
      );
    case TableItem t:
      return TableItem(
        x: t.x * k,
        y: t.y * k + dy,
        width: t.width * k,
        height: t.height * k,
        table: t.table,
        tableId: t.tableId,
        blockIndex: t.blockIndex,
        shrink: t.shrink * k,
      );
  }
}

/// 把一个 PageItem 整体下移 [dy]（整表缩小后落位用；几何不再缩放）。
PageItem _shiftItem(PageItem it, double dy) {
  if (dy == 0) return it;
  switch (it) {
    case TextItem t:
      return t.copyWith(y: t.y + dy);
    case RuleItem r:
      return RuleItem(
        x: r.x,
        y: r.y + dy,
        width: r.width,
        height: r.height,
        color: r.color,
        tone: r.tone,
      );
    case CellBackgroundItem c:
      return CellBackgroundItem(
        x: c.x,
        y: c.y + dy,
        width: c.width,
        height: c.height,
        argb: c.argb,
        backgroundImage: c.backgroundImage,
        backgroundRepeat: c.backgroundRepeat,
        backgroundPosition: c.backgroundPosition,
        backgroundSize: c.backgroundSize,
        backgroundGradient: c.backgroundGradient,
        backgroundLayers: c.backgroundLayers,
        colorClipLeft: c.colorClipLeft,
        colorClipRight: c.colorClipRight,
        colorClipTop: c.colorClipTop,
        colorClipBottom: c.colorClipBottom,
        backgroundClipLeft: c.backgroundClipLeft,
        backgroundClipRight: c.backgroundClipRight,
        backgroundClipTop: c.backgroundClipTop,
        backgroundClipBottom: c.backgroundClipBottom,
        backgroundAreaLeft: c.backgroundAreaLeft,
        backgroundAreaRight: c.backgroundAreaRight,
        backgroundAreaTop: c.backgroundAreaTop,
        backgroundAreaBottom: c.backgroundAreaBottom,
        radiusTopLeftX: c.radiusTopLeftX,
        radiusTopLeftY: c.radiusTopLeftY,
        radiusTopRightX: c.radiusTopRightX,
        radiusTopRightY: c.radiusTopRightY,
        radiusBottomRightX: c.radiusBottomRightX,
        radiusBottomRightY: c.radiusBottomRightY,
        radiusBottomLeftX: c.radiusBottomLeftX,
        radiusBottomLeftY: c.radiusBottomLeftY,
        outline: c.outline,
        outlineOffset: c.outlineOffset,
        boxShadow: c.boxShadow,
        opacity: c.opacity,
        fontSize: c.fontSize,
        remSize: c.remSize,
        top: c.top,
        right: c.right,
        bottom: c.bottom,
        left: c.left,
      );
    case ImageItem i:
      return ImageItem(
        x: i.x,
        y: i.y + dy,
        path: i.path,
        naturalWidth: i.naturalWidth,
        naturalHeight: i.naturalHeight,
        width: i.width,
        height: i.height,
        boxShadow: i.boxShadow,
      );
    case MissingImageItem m:
      return MissingImageItem(
        x: m.x,
        y: m.y + dy,
        width: m.width,
        height: m.height,
        label: m.label,
        color: m.color,
        textColor: m.textColor,
        fontSize: m.fontSize,
      );
    case VectorArtItem v:
      return VectorArtItem(
        x: v.x,
        y: v.y + dy,
        doc: v.doc,
        width: v.width,
        height: v.height,
      );
    case TableItem t:
      return TableItem(
        x: t.x,
        y: t.y + dy,
        width: t.width,
        height: t.height,
        table: t.table,
        tableId: t.tableId,
        blockIndex: t.blockIndex,
        shrink: t.shrink,
      );
  }
}

/// 把一页的**所有文字**换成另一套配色（导出白底图用）。
///
/// 为什么需要：`paintLaidOutPage` 的 `colors` 参数只影响矢量图与列表符号 ——
/// 正文 TextItem 的颜色是排版时烤进 TextPainter 的（`_buildPainter` 里按
/// `LayoutColors.text` 建）。深色主题下正文是浅灰，直接画在白底上等于隐形
/// （用户 2026-11-08 第 1 点：「黑暗主题下导出图片字体没有做反色」）。
///
/// 所以导出前先把这一页的 TextItem 全部 `withColors` 换一遍 —— 与换主题走
/// 同一条路（`TextItem.withColors` 只换色、不重排，段落池按新色重建）。
LaidOutPage recolorPage(LaidOutPage page, LayoutColors colors) {
  return LaidOutPage(
    size: page.size,
    contentOrigin: page.contentOrigin,
    items: <PageItem>[
      for (final PageItem it in page.items)
        if (it is TextItem) it.withColors(colors) else it,
    ],
    backdrops: page.backdrops,
    pageBackground: page.pageBackground,
  );
}

/// 一组条目的最低点（整表缩到一页时量实际高度用）。
double _bottomOf(List<PageItem> items) {
  double bottom = 0;
  for (final PageItem it in items) {
    final double h = switch (it) {
      TextItem t => t.height,
      RuleItem r => r.height,
      ImageItem i => i.height,
      MissingImageItem m => m.height,
      VectorArtItem v => v.height,
      TableItem t => t.height,
      CellBackgroundItem c => c.height,
    };
    if (it.y + h > bottom) bottom = it.y + h;
  }
  return bottom;
}

/// 一段文字在某一页里的纵向起点（正文区坐标）；找不到返回 null。
///
/// 文字回查路径用它补 top —— 没有 top 的锚点只能按页跳（用户 2026-11-08：
/// 「注释跳正文是按页跳的」）。
/// 一个块的纯文字（与排版测量用的同一串字符：行内图片占位算一个字符）。
///
/// 只给"块内字符偏移 → 页"这条链路用（锚点定位），不参与排版。
/// 去掉所有空白（空格/换行/制表）—— 跨页文字匹配用。
///
/// 各页的 `plainText` 是"item 之间用换行拼起来"的，直接 `contains` 一个跨行片段
/// 必然失败；两边都压掉空白才能可靠比较。
String _squashSpaces(String s) => s.replaceAll(RegExp(r'\s+'), '');

/// 报告一个逻辑 item 的各物理片段里的锚点标记；偏移始终是 item 内逻辑偏移。
void _reportAnchorsForItem(
  void Function(String id, int page, int itemIndex, int ch)? onAnchor,
  TextItem item,
  int page,
  int itemIndex,
) {
  if (onAnchor == null) return;
  // Anchor reporting only needs logical offsets, which are already stored in
  // _pieces. Reading them must not eagerly build native Paragraphs.
  for (final _TextPiece piece in item._pieces) {
    int c = 0;
    for (final TextRun r in piece.runs) {
      final String? id = r.anchorId;
      if (id != null && id.isNotEmpty) {
        onAnchor(id, page, itemIndex, piece.start + c);
      }
      c += r.text.length;
    }
  }
}

/// 任意 `PageItem` 的顶部 y（正文区坐标）。
///
/// 表格 / 图片这类非文字 item 没有「行」的概念，锚点就落在它的顶边。
double _itemTop(PageItem it) => switch (it) {
  TextItem t => t.y,
  RuleItem r => r.y,
  ImageItem i => i.y,
  MissingImageItem m => m.y,
  VectorArtItem v => v.y,
  TableItem t => t.y,
  CellBackgroundItem c => c.y,
};

/// 块级锚点上报：块起点就是锚点位置（表格 / 图片这类没有 runs 的块）。
///
/// 用户 2026-11-20：「table 2.4 那一页有仨，中间那个是真正的 table2.4……你的
/// 注释跳转逻辑怎么写的啊？」
///
/// 早先只有 `_reportAnchors`（遍历 runs 找 `anchorId`），而表格块没有 runs ⟹
/// `anchorRecords` 缺条目 ⟹ `anchorTops` 退回 `blockTops`（块首页的 y）⟹ 偏。
///
/// 现在块级锚点在**块起点**上报一次：`ch = 0`（块内第 0 个字符 = 块起点）。
void _reportBlockAnchor(
  void Function(String id, int page, int itemIndex, int ch)? onAnchor,
  String? anchorId,
  int page,
  int itemIndex,
) {
  if (onAnchor == null) return;
  if (anchorId == null || anchorId.isEmpty) return;
  onAnchor(anchorId, page, itemIndex, 0);
}

String _blockPlainText(Block b) {
  final StringBuffer sb = StringBuffer();
  for (final TextRun r in b.runs) {
    sb.write(r.text);
  }
  return sb.toString();
}

/// 文字片段在某一页上的**行顶**（正文区坐标）。
///
/// 这是「锚点落到哪儿」的最后一步：只返回 `it.y`（块/片段顶）是不够的 ——
/// 段落占满整页时，锚点在第 20 行也会被画到页面最上面，看起来"位置不准"。
///
/// 抄的是 Rito 的做法（`rito-core/src/runtime/fragment_backend.rs` 的
/// `anchor_top`）：它在**排版后的 fragment 树**里按 source 节点递归找，
/// 返回 `parent_y + fragment.rect().y` —— 即**锚点那个片段自己的上边缘**。
/// 我们没有 fragment 树，但等价物在手边：`TextPainter.getBoxesForSelection`
/// 能给出「某个字符落在第几行的哪个矩形」，加上片段自身的 y 就是同一个东西。
/// 返回**纸张坐标**（含 `contentOrigin.dy`）—— 与 `anchorTops` 的消费方
/// `_epubJumpPaperY` 同一口径。
///
/// 用户 2026-11-20：「我点了好几次这个跳转，高亮现在有时候在上面一行，在下面
/// 一行，也有时候正好对的上位置」—— 根因是 5 处 `anchorTops` 赋值里有的加了
/// 原点、有的没加，不同锚点走不同路径 ⟹ 偏差量随锚点变化。
double? _topOfTextOnPage(LaidOutPage page, String needle) {
  if (needle.isEmpty) return null;
  for (final PageItem it in page.items) {
    if (it is! TextItem) continue;
    final int at = _indexOfPrefix(it.text, needle);
    if (at < 0) continue;
    final double? lineTop = lineTopInItem(it, at);
    return it.y + (lineTop ?? 0);
  }
  return null;
}

/// 在 [text] 里找 [needle]；找不到就逐步缩短 [needle] 再找（最短 2 字）。
///
/// 为什么要退化：片段文字里夹着行内图片占位、软连字符、以及在断页处被切掉的
/// 半个词 —— 6 个字的片段未必原样出现，但 2–4 个字几乎总能命中。命中就够定行了。
int _indexOfPrefix(String text, String needle) {
  int n = needle.length;
  while (n >= 2) {
    final int at = text.indexOf(needle.substring(0, n));
    if (at >= 0) return at;
    n--;
  }
  final int whole = needle.isNotEmpty ? text.indexOf(needle) : -1;
  return whole;
}

/// 片段内第 [charOffset] 个字符所在行的**行顶**（相对片段自身）。
///
/// 取一个字符的选区框就够了：它天然带着该行的 top。取不到（例如行内图片
/// 占位、或被 LRU 淘汰后重建失败）就返回 null，调用方退回片段顶。
/// 探针：把 `lineTopInItem` 的中间量摊开（只给 `anchorDebug` 用）。
///
/// 用户 2026-11-21：「加探针」。要看清三件事：
///   · `glyph` = `BoxHeightStyle.tight` 给的字形框（旧实现直接用它当行顶）
///   · `lines` = `computeLineMetrics()` 给的行框（新实现用它找行顶）
///   · `prefH` = `preferredLineHeight`（行高）
///
/// 三者对不上就说明「行顶」的算法有问题；对得上但落点还偏，说明问题在消费端。
/// 同一组临时片段同时求锚点行顶与诊断串；不再为诊断重建第二遍。
({double? top, String debug}) _lineTopAndDebug(TextItem it, int charOffset) {
  List<TextPaintFragment>? fragments;
  try {
    fragments = _buildFreshFragments(it);
    return (
      top: _lineTopWithFragments(it, charOffset, fragments),
      debug: _debugLineTop(it, charOffset, fragments),
    );
  } catch (_) {
    return (top: null, debug: 'dbg=err');
  } finally {
    if (fragments != null) _disposeDetachedFragments(fragments);
  }
}

String _debugLineTop(
  TextItem it,
  int charOffset,
  List<TextPaintFragment> fragments,
) {
  try {
    final int len = it.text.length;
    if (len == 0) return 'dbg=empty';
    final int a = charOffset.clamp(0, len - 1);
    final TextPaintFragment? found = _pieceAt(it, a, fragments);
    if (found == null) return 'dbg=nopiece';
    final TextPainter p = found.painter;
    final int local = (a - found.start).clamp(0, found.length - 1);
    final List<TextBox> boxes = p.getBoxesForSelection(
      TextSelection(baseOffset: local, extentOffset: local + 1),
      boxHeightStyle: ui.BoxHeightStyle.tight,
    );
    if (boxes.isEmpty) return 'dbg=nobox';
    final StringBuffer sb = StringBuffer();
    sb.write('glyph=');
    sb.write(boxes.first.top.toStringAsFixed(1));
    sb.write('..');
    sb.write(boxes.first.bottom.toStringAsFixed(1));
    sb.write(' lines=');
    final List<ui.LineMetrics> ms = p.computeLineMetrics();
    for (int i = 0; i < ms.length && i < 3; i++) {
      final ui.LineMetrics m = ms[i];
      sb.write('[');
      sb.write((m.baseline - m.ascent).toStringAsFixed(1));
      sb.write('..');
      sb.write((m.baseline + m.descent).toStringAsFixed(1));
      sb.write(' asc=');
      sb.write(m.ascent.toStringAsFixed(1));
      sb.write(']');
    }
    sb.write(' prefH=');
    sb.write(p.preferredLineHeight.toStringAsFixed(1));
    return sb.toString();
  } catch (e) {
    return 'dbg=err';
  }
}

TextPaintFragment? _pieceAt(
  TextItem it,
  int logicalOffset,
  List<TextPaintFragment> fragments,
) {
  for (final TextPaintFragment piece in fragments) {
    if (logicalOffset >= piece.start && logicalOffset < piece.end) return piece;
  }
  return null;
}

/// Metadata-only read: detached painters are disposed immediately and never
/// enter the display paragraph pool. The returned line top is unchanged.
double? lineTopInItem(TextItem it, int charOffset) {
  List<TextPaintFragment>? fragments;
  try {
    fragments = _buildFreshFragments(it);
    return _lineTopWithFragments(it, charOffset, fragments);
  } catch (_) {
    return null;
  } finally {
    if (fragments != null) _disposeDetachedFragments(fragments);
  }
}

double? _lineTopWithFragments(
  TextItem it,
  int charOffset,
  List<TextPaintFragment> fragments,
) {
  try {
    final int len = it.text.length;
    if (len == 0) return null;
    final int a = charOffset.clamp(0, len - 1);
    final TextPaintFragment? found = _pieceAt(it, a, fragments);
    if (found == null) return null;
    final TextPainter p = found.painter;
    if (p.plainText.isEmpty) return null;
    final int local = (a - found.start).clamp(0, found.length - 1);
    final List<TextBox> boxes = p.getBoxesForSelection(
      TextSelection(baseOffset: local, extentOffset: local + 1),
      boxHeightStyle: ui.BoxHeightStyle.tight,
    );
    if (boxes.isEmpty) return null;
    final double glyphTop = boxes.first.top;
    // **返回「行顶」，不是「字形顶」**：取包含这个字形的那一行的
    // `baseline - ascent`，再加该物理片段相对整个 item 的纵向偏移。
    final List<ui.LineMetrics> metrics = p.computeLineMetrics();
    for (final ui.LineMetrics m in metrics) {
      final double lineTop = m.baseline - m.ascent;
      final double lineBottom = m.baseline + m.descent;
      if (glyphTop >= lineTop - 1.0 && glyphTop <= lineBottom + 1.0) {
        return found.dy + lineTop;
      }
    }
    return found.dy + glyphTop;
  } catch (_) {
    // 段落池里被淘汰/重建失败时不要炸：锚点位置差一点，比跳转崩掉好。
    return null;
  }
}

/// 把"块内字符偏移"映射成"这一页这个 item 内的字符偏移"。
///
/// 首选：用锚点附近的一小段文字在 item 里找（从预期位置附近开始搜，避免同段
/// 重复文字被前面的行抢走）；找不到才退回 `ch - start`。
///
/// 为什么不能只用 `ch - start`（用户 2026-11-16：落点忽多忽少地偏上、距离不固定）：
/// 解析器的字符计数（块原文）与排版的文字之间隔着空白折叠、行内图片占位、
/// 列表标记 —— 两套空间会错位，且错位量随位置变化。
/// 页号已经由片段表算准，所以在**这一页之内**用文字定位行最稳 —— 等价于
/// Readest/浏览器那边"锚点落在 DOM 元素上，由排版结果自己找回位置"。
int _charInFragment(String blockText, int ch, int fragStart, String itemText) {
  final int naive = ch - fragStart;
  if (blockText.isEmpty || itemText.isEmpty) return naive;
  final int len = blockText.length;
  final int lo = ch.clamp(0, len);
  final int hi = math.min(len, lo + 10);
  if (hi <= lo) return naive;
  final String snippet = blockText.substring(lo, hi);
  // **从"预期位置"开始找**，找不到再从头找。
  //
  // 不能先从头找：段落里重复的句子会让它命中**更早**的一行（用户实测
  // "落点偏上、距离不固定"）。字符偏移虽然可能整体错位，但错位量远小于一段
  // 文字的长度，所以"从它附近往后找"是最稳的起点。
  final int from = naive.clamp(0, itemText.length);
  int at = itemText.indexOf(snippet, from);
  if (at < 0) at = itemText.indexOf(snippet);
  if (at >= 0) return at;
  final String head = blockText.substring(lo, math.min(len, lo + 4));
  if (head.isNotEmpty) {
    at = itemText.indexOf(head, from);
    if (at < 0) at = itemText.indexOf(head);
    if (at >= 0) return at;
  }
  return naive;
}
