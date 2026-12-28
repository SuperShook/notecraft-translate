/// 阅读位置：**一本书一条**（PDF / EPUB 共用同一个类型）。
///
/// 为什么要有它（2026-11-15 用户裁定「做 A」）：
/// 宿主里曾有**六套平行数组**，各写各的：
///
/// ```dart
/// _pdfPages[4]      // PDF 页号
/// _epubPages[4]     // EPUB 页号
/// _paneZoomMul[4]   // 缩放
/// _scaleFollowsFit[4]
/// _pdfDocAnchor[4]  // PDF 页内锚点（pdfrx 文档坐标）
/// _epubAnchorY[4]   // EPUB 页内锚点（纸张坐标）
/// ```
///
/// 六套数组 = 六个写者 = 双书互串、位置记忆丢、缩放错、书签跳歪
/// （GPT 报告 Q01–Q14 那 14 条「必须修」的共同根因）。
///
/// ## 统一口径：纸张坐标（用户 2026-11-17 裁定「都变成纸」）
///
/// 两种格式的页内锚点**统一用纸张坐标**（原点 = 纸左上角，单位 pt）：
///
/// | 格式 | 原生坐标 | 换算 |
/// |---|---|---|
/// | EPUB | 纸张坐标（我们自己的排版引擎） | 直接就是 |
/// | PDF | pdfrx 原生文档坐标 | 由阅读器适配器换算到纸张坐标 |
///
/// 为什么必须统一：横向连续滚动（`singleScrollHorizontal`）是卖点，
/// 而横向时 **x 决定读到哪一列** —— 和纵向的 y 完全对称。
/// 一个标量表达不了，所以锚点是 [Offset] 而不是 double。
///
/// 为什么能统一：两种格式都保留各自的页面实现，统一接口只约定纸张坐标；
/// PDF 的原生坐标换算集中在阅读器适配边界，EPUB 直接提供纸张坐标。
///
/// 体积控制：纯数据 + 编解码，不依赖 Flutter（`Offset` 用 `dart:ui`），可单测。
library;

import 'dart:ui' show Offset, Rect, Size;

/// 从PDF屏幕矩形反算视口起点对应的纸张坐标（左上原点，pt）。
/// pdfrx负责document/global变换；这里仅处理纸内坐标与实际zoom。
Offset? pdfPaperAnchorFromViewport({
  required Rect pageRectOnScreen,
  required Offset viewportTopLeft,
  required double zoom,
  required Size pageSize,
}) {
  if (!zoom.isFinite || zoom <= 0.01 ||
      !pageRectOnScreen.left.isFinite ||
      !pageRectOnScreen.top.isFinite ||
      pageRectOnScreen.isEmpty ||
      !viewportTopLeft.dx.isFinite ||
      !viewportTopLeft.dy.isFinite) {
    return null;
  }
  final double x =
      ((viewportTopLeft.dx > pageRectOnScreen.left
                  ? viewportTopLeft.dx
                  : pageRectOnScreen.left) -
              pageRectOnScreen.left) /
          zoom;
  final double y =
      ((viewportTopLeft.dy > pageRectOnScreen.top
                  ? viewportTopLeft.dy
                  : pageRectOnScreen.top) -
              pageRectOnScreen.top) /
          zoom;
  return Offset(
    x.clamp(0.0, pageSize.width),
    y.clamp(0.0, pageSize.height),
  );
}

/// 把纸张坐标投影回PDF页面的global屏幕点，再交给pdfrx逆变换成document坐标。
Offset? pdfPaperAnchorToScreen({
  required Rect pageRectOnScreen,
  required Offset pageAnchor,
  required double zoom,
}) {
  if (!zoom.isFinite || zoom <= 0.01 ||
      !pageAnchor.dx.isFinite || !pageAnchor.dy.isFinite) {
    return null;
  }
  return pageRectOnScreen.topLeft + pageAnchor * zoom;
}

/// 一本书的阅读位置（不可变）。
class ReadingState {
  const ReadingState({
    this.page = 0,
    this.pageAnchor,
    this.anchorY,
    this.docAnchor,
    this.zoom = 1.0,
    this.followsFit = true,
  });

  /// 页号（0 基）。
  final int page;

  /// **页内锚点，纸张坐标**（原点 = 纸左上角，单位 pt）。
  ///
  /// 这是**唯一**的页内位置口径，PDF 与 EPUB 共用：
  ///   · 纵向滚动：`dy` 是读到的那一行，`dx` 恒 0；
  ///   · 横向连续：`dx` 是读到的那一列，`dy` 恒 0；
  ///   · 双页/拆分：两者都可能非 0。
  ///
  /// null = 页顶（旧存档没有这个字段时的默认）。
  final Offset? pageAnchor;

  /// **已废弃**：EPUB 的旧锚点（纸张 y）。
  ///
  /// 保留只为读旧存档；新代码一律读 [pageAnchor]。
  /// 删除时机：所有存档都迁移到 `pageAnchor` 之后（见 [migrated]）。
  final double? anchorY;

  /// **已废弃**：PDF 的旧锚点（pdfrx 原生文档坐标）。
  ///
  /// 保留只为读旧存档；新代码一律读 [pageAnchor]。
  final Offset? docAnchor;

  /// 槽级缩放值：跟随适配时是 fit 乘数，脱离适配时是绝对倍率。
  /// 页面来源适配器负责把它解释为实际显示倍率。
  final double zoom;

  /// 是否跟随「适合宽度/适合页面」自动算倍率。
  ///
  /// true 时 [zoom] 是相对 fit 的乘数；false 时是用户显式定的绝对倍率。
  final bool followsFit;

  double visualZoom(double fit) => followsFit ? fit * zoom : zoom;

  ReadingState withVisualZoom(double actual) =>
      copyWith(zoom: actual, followsFit: false);

  ReadingState observedVisualZoom(double actual, double fit) =>
      copyWith(zoom: followsFit ? actual / fit : actual);

  /// 旧存档迁移：把 [anchorY] / [docAnchor] 折算成 [pageAnchor]。
  ///
  /// [paperSize] 是这一页的纸张尺寸（pt）。PDF 的 [docAnchor] 是文档坐标，
  /// 需要调用方先换算成纸张坐标再传进来 —— 本类不认识 pdfrx。
  ///
  /// 已经有 [pageAnchor] 时原样返回（新存档优先）。
  ReadingState migrated({
    Offset? paperAnchorFromDoc,
    double contentOriginY = 0,
  }) {
    if (pageAnchor != null) return this;
    final Offset? a = paperAnchorFromDoc ??
        (anchorY != null ? Offset(0, anchorY! + contentOriginY) : null);
    if (a == null) return this;
    return copyWith(pageAnchor: a);
  }
  /// 合法化：把越界/非法值夹回可用范围。
  ///
  /// 为什么在**解码处**做而不是每个使用点：坏存档（手改、旧版本、写一半断电）
  /// 一旦漏进内存，会在很多地方各炸一次；收在一处，坏数据只在这里被修正。
  ReadingState sanitized() {
    final double z = (zoom.isFinite && zoom > 0.01) ? zoom.clamp(0.05, 8.0) : 1.0;
    final double? ay =
        (anchorY != null && anchorY!.isFinite && anchorY! >= 0) ? anchorY : null;
    final Offset? da = (docAnchor != null &&
            docAnchor!.dx.isFinite &&
            docAnchor!.dy.isFinite)
        ? docAnchor
        : null;
    final Offset? pa = (pageAnchor != null &&
            pageAnchor!.dx.isFinite &&
            pageAnchor!.dy.isFinite)
        ? pageAnchor
        : null;
    return ReadingState(
      page: page < 0 ? 0 : page,
      pageAnchor: pa,
      anchorY: ay,
      docAnchor: da,
      zoom: z,
      followsFit: followsFit,
    );
  }

  ReadingState copyWith({
    int? page,
    Offset? pageAnchor,
    double? anchorY,
    Offset? docAnchor,
    double? zoom,
    bool? followsFit,
    bool clearPageAnchor = false,
    bool clearAnchorY = false,
    bool clearDocAnchor = false,
  }) =>
      ReadingState(
        page: page ?? this.page,
        pageAnchor:
            clearPageAnchor ? null : (pageAnchor ?? this.pageAnchor),
        anchorY: clearAnchorY ? null : (anchorY ?? this.anchorY),
        docAnchor: clearDocAnchor ? null : (docAnchor ?? this.docAnchor),
        zoom: zoom ?? this.zoom,
        followsFit: followsFit ?? this.followsFit,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'p': page,
        // 新口径：纸张坐标锚点。旧键 ay/da 仍写，供旧版本读回。
        if (pageAnchor != null)
          'pa': <double>[pageAnchor!.dx, pageAnchor!.dy],
        if (anchorY != null) 'ay': anchorY,
        if (docAnchor != null) 'da': <double>[docAnchor!.dx, docAnchor!.dy],
        'z': zoom,
        'f': followsFit,
      };

  /// 容错读：缺字段/类型不对一律退回默认值，**不抛**。
  ///
  /// 一条坏记录不该让整本书打不开 —— 位置丢一句是可接受的损失，
  /// 打不开不是（与 `notes_store` 的容错口径一致）。
  static ReadingState fromJson(Object? json) {
    if (json is! Map) return const ReadingState();
    final Object? p = json['p'];
    final Object? pa = json['pa'];
    final Object? ay = json['ay'];
    final Object? da = json['da'];
    final Object? z = json['z'];
    final Object? f = json['f'];
    Offset? pair(Object? v) {
      if (v is List && v.length == 2 && v[0] is num && v[1] is num) {
        return Offset((v[0] as num).toDouble(), (v[1] as num).toDouble());
      }
      return null;
    }
    return ReadingState(
      page: p is int && p >= 0 ? p : 0,
      pageAnchor: pair(pa),
      anchorY: ay is num ? ay.toDouble() : null,
      docAnchor: pair(da),
      zoom: z is num ? z.toDouble() : 1.0,
      followsFit: f is bool ? f : true,
    ).sanitized();
  }

  @override
  String toString() =>
      'ReadingState(page=$page, pa=$pageAnchor, ay=$anchorY, doc=$docAnchor, '
      'zoom=${zoom.toStringAsFixed(3)}, fit=$followsFit)';

  @override
  bool operator ==(Object other) =>
      other is ReadingState &&
      other.page == page &&
      other.pageAnchor == pageAnchor &&
      other.anchorY == anchorY &&
      other.docAnchor == docAnchor &&
      other.zoom == zoom &&
      other.followsFit == followsFit;

  @override
  int get hashCode =>
      Object.hash(page, pageAnchor, anchorY, docAnchor, zoom, followsFit);
}

/// 一本书的**全部**阅读位置：每格每栏一条（双书/拆分时最多 4 条）。
///
/// 为什么不是"一本书一条"就够：同一本书可以同时出现在两格（左第 2 页、右第 40 页），
/// 这是 PdfCraft `panes.rs` 的做法（文档共享、视图各持滚动/缩放/选区）。
/// 所以粒度是 **(书, 槽)**，而槽只是"视图"的编号。
class BookReadingState {
  const BookReadingState(this.slots);

  /// 槽号 → 位置。缺省槽视为 `ReadingState()`（整页起步）。
  final Map<int, ReadingState> slots;

  static const BookReadingState empty = BookReadingState(<int, ReadingState>{});

  ReadingState slot(int index) => slots[index] ?? const ReadingState();

  BookReadingState withSlot(int index, ReadingState state) {
    final Map<int, ReadingState> next = Map<int, ReadingState>.of(slots);
    next[index] = state;
    return BookReadingState(next);
  }

  Map<String, Object?> toJson() => <String, Object?>{
        for (final MapEntry<int, ReadingState> e in slots.entries)
          '${e.key}': e.value.toJson(),
      };

  static BookReadingState fromJson(Object? json) {
    if (json is! Map) return empty;
    final Map<int, ReadingState> out = <int, ReadingState>{};
    for (final MapEntry<Object?, Object?> e in json.entries) {
      final int? k = int.tryParse('${e.key}');
      if (k == null || k < 0 || k >= 4) continue;
      out[k] = ReadingState.fromJson(e.value);
    }
    return BookReadingState(out);
  }
}