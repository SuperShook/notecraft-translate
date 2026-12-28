// Notecraft · 统一书籍模型：PDF 与 EPUB 在阅读器眼里是同一种东西
//
// 设计要点（想清楚了再改，改错了两种格式的体验就会分叉）：
//
//   * 阅读器只认 [BookSource]。它不知道也不该知道内容是从 PDF 里来的，
//     还是从 EPUB 的 XHTML 排版来的。翻页、缩放、目录、进度、主题这些
//     全都只跟这一层打交道 —— 这是「PDF 和 EPUB 阅读体验完全相同」的
//     唯一稳的做法：不是把两套界面调得像，而是压根只有一套界面。
//
//   * 页面统一用 [PageSize] 描述，单位是 **point（1/72 英寸）**，和 PDF 的
//     坐标单位一致。PDF 页直接拿真实尺寸；EPUB 给一张虚拟的纸（见
//     epub_layout.dart 里的纸张尺寸说明），两边在同一个尺度上被摆放。
//
//   * 渲染结果有两种形态，见 [PageContent]：
//       - PDF  → [RasterPage]（pdfrx 渲染出的位图）
//       - EPUB → [VectorPage]（已经排好版的绘制指令，缩放时重新描一遍）
//     两者**都被绘制进同一个页面外框**，所以版面、翻页、缩放的操作方式
//     完全一致；区别只在「这一页的内容以什么方式产生像素」。EPUB 走矢量
//     不是偷工减料，恰恰相反：文字重新描边比放大位图清晰，放大后两边
//     都是锐利的（PDF 在缩放时也是按新倍率重新渲染的，pdfrx 本来就这么做）。

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'book_locator.dart';

// PageSize / BookLocator / BookStyle / LocatableBook 都在 book_locator.dart，
// 这里转出去，调用方只 import 本文件也能拿到。
export 'book_locator.dart';

/// 目录里的一条。
@immutable
class TocEntry {
  const TocEntry({
    required this.title,
    required this.page,
    this.level = 0,
    this.locator,
    this.targetHref,
    this.targetFragment,
    this.targetHeadingKey,
  });

  /// 排版无关的稳定位置。有它才能在做完「恢复阅读进度」之后重新回到这里 ——
  /// [page] 是排版算出来的，换字号就变了，不能拿它做持久化。
  final BookLocator? locator;

  /// EPUB navigation identity; page is only its current-layout projection.
  final String? targetHref;
  final String? targetFragment;
  final String? targetHeadingKey;

  /// 显示用标题。空标题会被上层替换成「未命名章节」。
  final String title;

  /// 指向的页码，**0 基**（与 BookSource 的页码口径一致）。
  final int page;

  /// 层级，0 是顶层。缩进就是按它算的。
  final int level;

  @override
  String toString() => 'TocEntry("$title" → p$page, L$level)';
}

/// 页面底色。
///
/// 之所以要把它传进渲染层而不是事后叠一层色：PDF 页本身可能带透明背景，
/// 事后叠色会把页面内容也一起染了。让引擎自己用这个色打底才干净。
@immutable
class PageStyle {
  const PageStyle({required this.background});

  final ui.Color background;

  @override
  bool operator ==(Object other) =>
      other is PageStyle && other.background == background;

  @override
  int get hashCode => background.hashCode;
}

/// 渲染请求：一页 + 缩放 + 底色。
@immutable
class RenderRequest {
  const RenderRequest({
    required this.page,
    required this.scale,
    required this.style,
    this.animateGif = true,
  });

  /// 0 基页码。
  final int page;

  /// 缩放倍数。1.0 = 逻辑尺寸本身的像素（即 72dpi）。
  final double scale;

  final PageStyle style;

  /// Existing reader setting: false keeps animated GIFs on their first frame.
  final bool animateGif;
}

/// 渲染好的一页内容。见文件头关于两种形态的说明。
sealed class PageContent {
  const PageContent({required this.size});

  /// 这一页的逻辑尺寸（point）。
  final PageSize size;
}

/// 位图页。PDF 走这条。
class RasterPage extends PageContent {
  const RasterPage({
    required super.size,
    required this.image,
    required this.pixelRatio,
  });

  /// 位图。调用方不要 dispose —— 它的所有权归 [BookSource]
  /// （由 BookSource 自己缓存与回收，否则翻页时反复解码会把内存吃光）。
  final ui.Image image;

  /// 像素 / point。用于判断当前位图是否够清晰。
  final double pixelRatio;

  /// 这张位图在给定缩放下是否已经够清晰（误差 15% 以内就不重渲）。
  bool isSharpEnoughFor(double scale) => pixelRatio >= scale * 0.85;
}

/// 矢量页。EPUB 走这条，缩放时重新描一遍，永远清晰。
class VectorPage extends PageContent {
  const VectorPage({required super.size, required this.draw, this.repaint});

  /// Optional repaint signal for native in-page animation (no widget rebuild).
  final Listenable? repaint;

  /// True when [repaint] drives temporal overlays (geometry rotation/GIF frame).
  /// Legacy cached pages return false; only the wrapper that owns a live clock
  /// overrides it. Used by PagedPageView to run its ticker only while visible.
  bool get hasAnimatedScene => false;

  /// 绘制回调。[canvas] 的坐标系原点在页面左上角，单位是 point；
  /// 调用方已经按 zoom 缩放好画布，这里直接按 point 坐标画即可。
  ///
  /// 用回调而不是让调用方去遍历内部结构：页面内部的表示（TextPainter、
  /// 图片、分隔线）是排版层的私事，不该漏到阅读器里。
  final void Function(ui.Canvas canvas) draw;
}

/// 阅读器能读的一本书的抽象。
///
/// 实现者：`PdfBookSource`（pdfrx）、`EpubBookSource`（见 epub_source.dart）。
abstract class BookSource {
  /// 书名。EPUB 从 OPF 的 dc:title 取，PDF 从文档信息或文件名取。
  String get title;

  /// 作者。取不到就空串，**不要**用「未知」之类的占位 —— 显示层再决定怎么兜。
  String get author;

  /// 语言标签（如 zh-CN）。取不到为 null。EPUB 的排版风格按它选。
  String? get language;

  /// 总页数。翻页器的上限就是它。
  int get pageCount;

  /// 第 [page] 页的逻辑尺寸。PDF 是页面真实尺寸，EPUB 是排版纸张尺寸。
  PageSize pageSizeAt(int page);

  /// 目录。没有目录返回空列表，不要返回 null。
  Future<List<TocEntry>> outline();

  /// 该页的纯文本。现阶段用于状态栏/调试，之后做摘录与检索靠它。
  Future<String> textAt(int page);

  /// 渲染第 [page] 页。
  ///
  /// 实现里应当做缓存：翻页来回、缩放微调都会重复请求同一页。
  Future<PageContent> render(RenderRequest request);

  /// 该页是否已经准备好（不需要等待 IO）。
  ///
  /// 用于滚动时决定「先显示占位还是直接画」—— 慢一点没关系，
  /// 但不要出现「一片空白闪一下再出内容」的闪烁感。
  bool isReady(int page);

  /// 打开这本书时遇到的问题 —— **能读，但有些地方读不干净**。
  ///
  /// 这些都不是致命错误（致命错误在 [open] 那一层就抛了），所以它们不会挡住
  /// 阅读；但**必须让读者看得见**：一张图画不出来、一段 SVG 画不出来、一章的
  /// HTML 有怪东西 —— 不报的话，读者会以为「这本书本来就是这样」，然后去怀疑
  /// 自己的书是坏的。宁可显示「这本书有 3 处读不出来」，也不能静默。
  ///
  /// 同一条会重复很多次（比如整本的图都挂），显示层自己去重、去计数。
  List<String> get warnings => const [];

  /// 释放。调过之后不应再调用其他成员。
  void dispose();
}

/// 阅读器在布局时需要的「页」的抽象信息，不触发任何 IO。
///
/// 单独抽出来是因为滚动定位要**同步**拿到每一页的尺寸来算总高度：
/// 如果这里也返回 Future，滚动条就得等所有页都解析完才能算出来。
@immutable
class PageMetrics {
  const PageMetrics({required this.size, required this.index});

  final PageSize size;
  final int index;
}

/// 能把「页面上的一段文字」翻译成页面矩形的书。
/// 拿不到字框的书不实现它，调用方按类型判断。
abstract interface class HighlightableBook {
  /// 返回 [text] 在第 [page] 页上出现的所有矩形。
  /// 坐标系与 VectorPage.draw 相同：原点页面左上角，单位 point。
  /// 找不到返回空列表，不抛异常。
  Future<List<ui.Rect>> rectsForTextOn(int page, String text);
}
