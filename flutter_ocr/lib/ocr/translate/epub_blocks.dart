// ocr/translate/epub_blocks.dart
// EPUB 适配器：把排版后的文本块（对应 Notecraft 的 TextItem，只取需要的字段）
// 转成 TranslateBlock。
//
// 坐标：页内 pt、左上原点。TextItem 的 x/y 相对正文区 —— 调用方要先加
// LaidOutPage.contentOrigin 再传进来。
// EPUB 是 box 式排版：每个块给 (x, y, width=availW, height) 的框 + 字号 specSize；
// 译文用同一个框走拟合器（装不下逐档缩字号）。重排后框会变，需要按新页重新调用。
library;

import '../translate_block.dart';

/// 一个排版后的 EPUB 文本块（Notecraft TextItem 的字段子集）。
class EpubTextItem {
  const EpubTextItem({
    required this.text,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.fontSize,
    this.lineHeightRatio = 1.25,
    this.fontFamily,
    this.kind = BlockKind.text,
    this.blockIndex,
  });

  /// 段落纯文本（TextItem.text）。
  final String text;

  /// 页内坐标（已含 contentOrigin）。
  final double x;
  final double y;

  /// 可用宽度（TextItem.availW）。
  final double width;

  /// 排版后的块高（TextItem.height）。
  final double height;

  /// 字号（TextItem.specSize）。
  final double fontSize;

  /// 行高倍数（TextItem.specLineHeightRatio）。
  final double lineHeightRatio;

  /// 字体族（TextItem.fontFamily）。
  final String? fontFamily;

  /// 块类型：表格单元格用 BlockKind.table；其余默认 text。
  final BlockKind kind;

  /// 稳定序号（TextItem.blockIndex）。没有就用列表下标。
  final int? blockIndex;
}

/// 把一页的 EPUB 文本块转成 [TranslateBlock]。
///
/// EPUB 没有位图像素坐标：bboxPx 填与 bboxPt 相同的框（只为字段齐全）。
List<TranslateBlock> blocksFromEpubItems({
  required int page,
  required List<EpubTextItem> items,
  double fallbackFontSize = 12.0,
}) {
  final out = <TranslateBlock>[];
  for (var i = 0; i < items.length; i++) {
    final it = items[i];
    final text = it.text.trim();
    if (text.isEmpty) continue;
    if (it.width <= 0 || it.height <= 0) continue;
    final idx = it.blockIndex ?? i;
    final fs = it.fontSize > 0 ? it.fontSize : fallbackFontSize;
    final box = <double>[it.x, it.y, it.x + it.width, it.y + it.height];
    out.add(TranslateBlock(
      id: 'p' + page.toString() + '_b' + idx.toString(),
      page: page,
      kind: it.kind,
      bboxPx: box,
      bboxPt: box,
      sourceText: text,
      spanIds: const <String>[],
      fontSizePt: fs,
      lineHeightRatio: it.lineHeightRatio,
      fontFamily: it.fontFamily,
    ));
  }
  return out;
}
