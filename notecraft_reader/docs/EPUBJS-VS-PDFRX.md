# epub.js 与 pdfrx 的完整构造逻辑分析

> 用户 2026-11-18：「你给我从头解释一下 epub.js 的整个构造逻辑。特别是给我详细讲清楚
> 它本身的分页逻辑。pdfrx 也是这样给我好好分析一遍。」

源码：`app/web/vendor/epub.min.js`（223 KB）、`app/vendor/pdfrx/lib/src/widgets/pdf_viewer.dart`（6185 行）。

---

# 第一部分：epub.js

## 1.1 五层构造

```
Book（EPUB 容器解析：ZIP + OPF + Spine）
  └── Spine（章节序列，spine.get(target) → Section）
        └── Section（一章，有 cfiBase / href / index）
              └── Contents（一章的 DOM + CSS 分栏）

Rendition（对外 API：display / next / prev / currentLocation / resize）
  └── ViewManager（DefaultViewManager：滚动容器 + 视图池）
        └── View / IframeView（一个 iframe = 一个视图）

Layout（纯几何计算，无 DOM）
Mapping（位置 ↔ CFI 双向映射）
Queue（串行任务队列）
```

**关键：`Layout` 是纯数据，`ViewManager` 管滚动，`Rendition` 是对外 API。**

## 1.2 Layout 的分页逻辑（核心）

### `calculate(width, height, gap)`

```js
calculate(t, e, i) {
  var n, s, r, o, a = 1, h = i || 0, l = t, c = e, u = Math.floor(l / 12);

  // ① divisor：一屏几页
  a = this._spread && l >= this._minSpreadWidth ? 2 : 1;

  // ② gap：栏间距（没显式给就按 width/12 偶数化）
  "reflowable" !== this.name || "paginated" !== this._flow || i >= 0 ||
    (h = u % 2 == 0 ? u : u - 1);
  "pre-paginated" === this.name && (h = 0);

  // ③ columnWidth / pageWidth
  a > 1 ? r = (n = l / a - h) + h : (n = l, r = l);
  //  a > 1: columnWidth = width/2 - gap, pageWidth = columnWidth + gap
  //  a = 1: columnWidth = width,       pageWidth = width

  "pre-paginated" === this.name && a > 1 && (l = n);

  // ④ spreadWidth / delta
  s = n * a + h;   // spreadWidth = columnWidth * divisor + gap
  o = l;           // delta = width（★ 视口宽，不是页宽）

  this.width = l;
  this.height = c;
  this.spreadWidth = s;
  this.pageWidth = r;
  this.delta = o;
  this.columnWidth = n;
  this.gap = h;
  this.divisor = a;
}
```

**四个关键量：**

| 量 | 含义 | 算式 |
|---|---|---|
| `divisor` | 一屏几页 | `spread && width >= 800 ? 2 : 1` |
| `columnWidth` | 一栏多宽 | `width/divisor - gap` |
| `pageWidth` | 一页多宽 | `columnWidth + gap` |
| **`delta`** | **一屏步长** | **`width`（视口宽）** |

**`delta = width`，不是 `pageWidth`。** 这是翻页滚动的距离。

### `count(length, delta)` —— 页数

```js
count(t, e) {
  let i, n;
  if ("pre-paginated" === this.name) { i = 1; n = 1; }
  else if ("paginated" === this._flow) {
    e = e || this.delta;
    i = Math.ceil(t / e);        // spreads = ceil(内容长 / delta)
    n = i * this.divisor;        // pages = spreads * divisor
  } else {
    e = e || this.height;
    i = Math.ceil(t / e);
    n = i;
  }
  return { spreads: i, pages: n };
}
```

**页数 = `ceil(内容长度 / delta) × divisor`。**

### `format(view, width, height, axis)` —— 怎么排

```js
format(t, e, i) {
  return "pre-paginated" === this.name
    ? t.fit(this.columnWidth, this.height, e)
    : "paginated" === this._flow
      ? t.columns(this.width, this.height, this.columnWidth, this.gap, this.settings.direction)
      : i && "horizontal" === i
        ? t.size(null, this.height)
        : t.size(this.width, null);
}
```

**分页 = `Contents.columns(...)` = CSS 多栏。**

## 1.3 Contents.columns —— CSS 分栏（分页的物理实现）

```js
columns(t, e, i, n, s) {   // width, height, columnWidth, gap, direction
  let o = prefixed("column-axis"),
      a = prefixed("column-gap"),
      h = prefixed("column-width"),
      l = prefixed("column-fill");
  let c = 0 === this.writingMode().indexOf("vertical") ? "vertical" : "horizontal";

  this.layoutStyle("paginated");
  this.width(t);
  this.height(e);
  this.viewport({ width: t, height: e, scale: 1, scalable: "no" });
  this.css("overflow-y", "hidden");
  this.css("margin", "0", !0);

  if ("vertical" === c) {
    this.css("padding-top", n/2 + "px", !0);
    this.css("padding-bottom", n/2 + "px", !0);
    this.css(o, "vertical");
  } else {
    this.css("padding-top", "20px");
    this.css("padding-bottom", "20px");
    this.css(o, "horizontal");
  }

  this.css("box-sizing", "border-box");
  this.css("max-width", "inherit");
  this.css(l, "auto");              // column-fill: auto
  this.css(a, n + "px");            // column-gap
  this.css(h, i + "px");            // column-width
}
```

**分页的物理实现 = CSS `column-width` + `column-gap` + `column-fill:auto`。**

**浏览器把内容排成多栏，每栏宽 `columnWidth`。视口宽 `width` 恰好显示 `divisor` 栏。**

## 1.4 ViewManager 的滚动逻辑

### `next()` —— 翻页

```js
next() {
  ...
  } else if (this.isPaginated && "vertical" === this.settings.axis) {
    // ★ 纵向
    this.scrollTop = this.container.scrollTop;
    this.container.scrollTop + this.container.offsetHeight < this.container.scrollHeight
      ? this.scrollBy(0, this.layout.height, !0)   // 滚一屏高
      : t = this.views.last().section.next();      // 换章节
  }
  ...
}
```

**纵向翻页 = `scrollBy(0, layout.height)` —— 滚一个视口高。**

### `scrollBy` / `scrollTo` / `onScroll`

```js
scrollBy(t, e, i) {
  i && (this.ignore = !0);                    // ★ 置 ignore
  t && (this.container.scrollLeft += t);
  e && (this.container.scrollTop += e);
  this.scrolled = !0;
}

onScroll() {
  let t = this.container.scrollTop, e = this.container.scrollLeft;
  this.scrollTop = t;
  this.scrollLeft = e;
  this.ignore
    ? this.ignore = !1                          // ★ 程序性滚动：跳过上报
    : (this.emit(SCROLL, { top: t, left: e }),
       clearTimeout(this.afterScrolled),
       this.afterScrolled = setTimeout(() => {
         this.emit(SCROLLED, { top: this.scrollTop, left: this.scrollLeft });
       }, 20));                                  // ★ 20ms 防抖
}
```

### `moveTo(target)` —— 跳转

```js
moveTo(t, e) {
  this.isPaginated
    ? ((i = Math.floor(t.left / this.layout.delta) * this.layout.delta),
       (n = Math.floor(t.top / this.layout.delta) * this.layout.delta))
    : (i = t.left, n = t.top);
}
```

**跳转对齐到 `delta` 的整数倍。**

## 1.5 横向连续

```js
"horizontal" === s && (
  a.style.display = "flex",
  a.style.flexDirection = "row",
  a.style.flexWrap = "nowrap"
)
```

## 1.6 Queue —— 串行任务

```js
enqueue() {
  var i = [].shift.call(arguments), s = arguments;
  e = "function" == typeof i
    ? { task: i, args: s, deferred: t = new defer, promise: t.promise }
    : { promise: i };
  this._q.push(e);
  0 != this.paused || this.running || this.run();
  return e.promise;
}
```

**`Rendition.next()` = `q.enqueue(manager.next)`。连按串行执行。**

---

# 第二部分：pdfrx

## 2.1 三层构造

```
PdfViewer（Widget）
  └── _PdfViewerState（状态 + 布局 + 矩阵）
        ├── PdfPageLayout（每页的文档坐标矩形）
        ├── Matrix4（当前变换：平移 + 缩放）
        └── PdfViewerController（对外 API）
```

## 2.2 布局：`_layoutPages`

```dart
PdfPageLayout _layoutPages(List<PdfPage> pages, PdfViewerParams params) {
  final width = pages.fold(0.0, (w, p) => max(w, p.width)) + params.margin * 2;

  final pageLayout = <Rect>[];
  var y = params.margin;
  for (var i = 0; i < pages.length; i++) {
    final page = pages[i];
    final rect = Rect.fromLTWH((width - page.width) / 2, y, page.width, page.height);
    pageLayout.add(rect);
    y += page.height + params.margin;
  }

  return PdfPageLayout(pageLayouts: pageLayout, documentSize: Size(width, y));
}
```

**纵向堆叠：每页一个 `Rect`，`y` 累加 `page.height + margin`。**

**横向版本（`layoutPages` 回调的官方示例）**：

```dart
layoutPages: (pages, params) {
  final height = pages.fold(0.0, (prev, p) => max(prev, p.height)) + params.margin * 2;
  final pageLayouts = <Rect>[];
  double x = params.margin;
  for (final page in pages) {
    pageLayouts.add(Rect.fromLTWH(x, (height - page.height) / 2, page.width, page.height));
    x += page.width + params.margin;
  }
  return PageLayout(pageLayouts: pageLayouts, documentSize: Size(x, height));
}
```

## 2.3 翻页：`_goToPage`

```dart
Future<void> _goToPage({
  required int pageNumber,
  PdfPageAnchor? anchor,
  Duration duration = const Duration(milliseconds: 200),
}) async {
  final pageCount = _document!.pages.length;
  final int targetPageNumber;
  if (pageNumber < 1) {
    targetPageNumber = 1;
  } else if (pageNumber != 1 && pageNumber >= pageCount) {
    targetPageNumber = pageNumber = pageCount;
    anchor ??= widget.params.pageAnchorEnd;
  } else {
    targetPageNumber = pageNumber;
  }
  _gotoTargetPageNumber = pageNumber;

  await _goTo(
    _calcMatrixForClampedToNearestBoundary(
      _calcMatrixForPage(pageNumber: targetPageNumber, anchor: anchor),
      viewSize: _viewSize!,
      anchor: anchor,
    ),
    duration: duration,
    anchor: anchor,
  );
  _setCurrentPageNumber(targetPageNumber);
}
```

**翻页 = 算一个矩阵 + 动画过去 + 设页号。**

## 2.4 矩阵计算链（核心）

```dart
// ① 页 → 矩阵
Matrix4 _calcMatrixForPage({required int pageNumber, PdfPageAnchor? anchor}) {
  final effectiveAnchor = anchor ?? widget.params.pageAnchor;
  final pageRect = _layout!.pageLayouts[pageNumber - 1].inflate(widget.params.margin);
  if (effectiveAnchor == PdfPageAnchor.center) {
    return _calcMatrixFor(pageRect.center, zoom: _currentZoom, viewSize: _viewSize!);
  }
  final boundaryMargin = anchor == null ? _adjustedBoundaryMargins : widget.params.boundaryMargin ?? EdgeInsets.zero;
  final targetRect = boundaryMargin.inflateRectIfFinite(pageRect);
  return _calcMatrixForArea(rect: targetRect, anchor: effectiveAnchor, zoomMax: _currentZoom);
}

// ② 区域 → 矩形（按 anchor 决定取哪一块）
Rect _calcRectForArea({required Rect rect, required PdfPageAnchor anchor}) {
  final viewSize = _visibleRect.size;
  final w = min(rect.width, viewSize.width);
  final h = min(rect.height, viewSize.height);
  switch (anchor) {
    case PdfPageAnchor.top:
      return Rect.fromLTWH(rect.left, rect.top, rect.width, h);
    case PdfPageAnchor.center:
      return Rect.fromCenter(center: rect.center, width: w, height: h);
    case PdfPageAnchor.all:
      return rect;
    // ... 共 13 种 anchor
  }
}

// ③ 矩形 → 矩阵
Matrix4 _calcMatrixForRect(Rect rect, {double? zoomMax, double? margin}) {
  margin ??= 0;
  var zoom = min(
    (_viewSize!.width - margin * 2) / rect.width,
    (_viewSize!.height - margin * 2) / rect.height,
  );
  if (zoomMax != null && zoom > zoomMax) zoom = zoomMax;
  return _calcMatrixFor(rect.center, zoom: zoom, viewSize: _viewSize!);
}
```

**翻页的本质：算出「目标页应该占视口哪一块」的矩阵，然后动画过去。**

## 2.5 页号上报

```dart
void _setCurrentPageNumber(int pageNumber) {
  if (_pageNumber == pageNumber) return;
  _pageNumber = pageNumber;
  widget.onPageChanged?.call(pageNumber);
}
```

**关键：pdfrx 的页号是「命令的结果」，不是「滚动的观测」。**

---

# 第三部分：两者的本质差异

| | epub.js | pdfrx |
|---|---|---|
| 内容单位 | CSS 分栏（浏览器排版） | 每页一个 `Rect`（预计算） |
| 一屏步长 | `delta = 视口宽/高` | 无此概念（用矩阵） |
| 翻页 | `scrollBy(delta)` 滚一屏 | `goToPage` 算矩阵 + 动画 |
| 页号来源 | 从滚动位置反推（`paginatedLocation`） | **命令的结果**（`_setCurrentPageNumber`） |
| 缩放 | CSS `column-width` 重排 | 矩阵 `zoom` |
| 横向 | `flex row` | `layoutPages` 回调 |
| 程序性滚动 | `ignore` 标志 | 无（矩阵直接设） |

## 最关键的差异

**epub.js 的页号是「观测」的**：滚动位置 → `Math.floor(offset / pageWidth)` → 页号。

**pdfrx 的页号是「命令」的**：`goToPage(n)` → 算矩阵 → 设页号。

**这就是为什么 PDF 不会「挤压翻页」而 EPUB 会**：

· PDF：布局变了，矩阵重算，但**页号不变**（页号是命令设的）。
· EPUB：布局变了，滚动位置被夹，`Math.floor(offset/pageWidth)` 变了 ⟹ **页号跟着变**。

---

# 第四部分：我们该怎么做

## 结论：抄 pdfrx 的模型，不是 epub.js 的

**因为你要的是「和 PDF 一样的控制」。**

| 能力 | 抄谁 | 为什么 |
|---|---|---|
| 页号是命令的结果 | **pdfrx** | 布局变化不影响页号 |
| 翻页 = 页号 ±1 | **pdfrx** | 不随缩放变化 |
| 布局 = 每页一个 Rect | **pdfrx** | 预计算，不依赖滚动 |
| 程序性滚动抑制 | epub.js 的 `ignore` | 用户滚动时才上报 |
| 串行队列 | epub.js 的 `Queue` | 连按不打架 |
| 横向连续 | pdfrx 的 `layoutPages` | 官方扩展点 |

## 具体做法

### ① 页号是命令的结果（不是观测）

```dart
// 现在（错）：从滚动位置反推
void _reportRow() {
  final int row = pagedRowAtExtent(paper: ..., zoom: ..., rows: ..., offset: _off.dy);
  widget.onPage(row);   // ← 布局一变，row 就变
}

// 应该（pdfrx 模型）：页号由命令设，滚动只改 offset
int _page = 0;   // 真值
void goToPage(int page) {
  _page = page;
  _off = _offsetForPage(page);   // 反算 offset
  widget.onPage(page);
}

void _onUserScroll() {
  // 用户滚动 ⟹ 更新页号（这是唯一从位置反推的地方）
  _page = _pageAtOffset(_off.dy);
  widget.onPage(_page);
}
```

**关键区别：布局变化时 `_off` 重算，但 `_page` 不变。**

### ② 翻页 = 页号 ±1 + 滚到那页顶部

```dart
void nextPage() {
  goToPage(_page + 1);   // 页号 +1，然后滚到那页顶部
}
```

**不是 `_off += delta`。**

### ③ 布局 = 每页一个 Rect（照 pdfrx）

```dart
// 纵向
double y = pad;
for (int i = 0; i < pageCount; i++) {
  rects[i] = Rect.fromLTWH(0, y, paperW * zoom, paperH * zoom);
  y += paperH * zoom + gap;
}

// 横向
double x = pad;
for (int i = 0; i < pageCount; i++) {
  rects[i] = Rect.fromLTWH(x, 0, paperW * zoom, paperH * zoom);
  x += paperW * zoom + gap;
}
```

**`_off` 由 `page` 反算：`_off = rects[page].topLeft - pad`。**

### ④ 保留 epub.js 的两条

· `ignore` 标志（程序性滚动不上报）
· `Queue` 串行（连按不打架）