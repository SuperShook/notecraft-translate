# epub.js 与我们自研 EPUB 阅读器的对比清单

> 用户 2026-11-18：「好好抄 epub.js 的所有你能抄到的地方。现在给我研究 epub.js，
> 并且把我们现在自研 epub 阅读器和它进行比较列出一个清单给我看」

源码：`app/web/vendor/epub.min.js`（223 KB，压缩版）。以下全部有源码出处。

---

## 一、epub.js 的架构（5 层）

```
Book（解析 EPUB 容器）
  └── Spine（章节序列）
        └── Section（一章）
              └── Contents（一章的 DOM + CSS 分栏）

Rendition（渲染器，对外 API）
  └── ViewManager（DefaultViewManager：滚动容器 + 视图池）
        └── View / IframeView（一个 iframe = 一个视图）

Layout（几何计算，纯数据）
```

**关键：`Layout` 是纯几何，`ViewManager` 是滚动容器，`Rendition` 是对外 API。**
三层职责分明，我们的 `PagedScrollStage` 把三层揉在一起。

---

## 二、`Layout` 的几何模型（`epub.min.js` 的 `class c`）

```js
calculate(width, height, gap) {
  const u = Math.floor(width / 12);
  const divisor = (this._spread && width >= this._minSpreadWidth) ? 2 : 1;
  // reflowable + paginated + 没显式给 gap ⟹ gap = 偶数化(width/12)
  if (reflowable && paginated && gap < 0) gap = (u % 2 === 0) ? u : u - 1;
  if (pre-paginated) gap = 0;

  if (divisor > 1) {
    columnWidth = width / divisor - gap;
    pageWidth   = columnWidth + gap;
  } else {
    columnWidth = width;
    pageWidth   = width;
  }
  spreadWidth = columnWidth * divisor + gap;
  delta       = width;          // ★ 一屏步长 = 视口宽（不是页宽！）
  this.width = width;
  this.height = height;
  this.divisor = divisor;
}
```

**`delta = width`（视口宽）。** 我上次读成 `pageWidth`，错了。

### `count(textLength)` —— 页数

```js
count(length, delta) {
  delta = delta || this.delta;
  const spreads = Math.ceil(length / delta);
  const pages   = spreads * this.divisor;
  return { spreads, pages };
}
```

**页数 = ceil(内容长度 / 一屏步长) × divisor。**

---

## 三、`ViewManager` 的滚动模型

### 翻页（`next()`）

```js
next() {
  if (horizontal) {
    if (container.scrollLeft + container.offsetWidth + layout.delta <= container.scrollWidth)
      this.scrollBy(layout.delta, 0, true);   // ★ 滚一个 delta
    else
      section.next();                         // 换章节
  } else if (vertical) {
    if (container.scrollTop + container.offsetHeight + layout.delta <= container.scrollHeight)
      this.scrollBy(0, layout.delta, true);
    else
      section.next();
  }
}
```

### 滚动（`scrollBy` / `scrollTo`）

```js
scrollBy(x, y, ignore) {
  ignore && (this.ignore = true);        // ★ 程序性滚动置标志
  if (x) container.scrollLeft += x;
  if (y) container.scrollTop  += y;
  this.scrolled = true;
}

scrollTo(x, y, ignore) {
  ignore && (this.ignore = true);
  container.scrollLeft = x;
  container.scrollTop  = y;
}
```

### 滚动上报（`onScroll`）

```js
onScroll() {
  const top = container.scrollTop, left = container.scrollLeft;
  this.scrollTop = top; this.scrollLeft = left;
  if (this.ignore) {
    this.ignore = false;                 // ★ 程序性滚动：跳过上报
  } else {
    this.emit(SCROLL, { top, left });
    clearTimeout(this.afterScrolled);
    this.afterScrolled = setTimeout(() => {
      this.emit(SCROLLED, { top: this.scrollTop, left: this.scrollLeft });
    }, 20);                              // ★ 20ms 防抖
  }
}
```

**这是「挤压翻页」的正解**：不是时间窗抑制，是**一个显式 `ignore` 标志**。

### 跳转（`moveTo`）

```js
moveTo(target) {
  if (this.isPaginated) {
    let left = Math.floor(target.left / layout.delta) * layout.delta;
    if (left + layout.delta > container.scrollWidth)
      left = container.scrollWidth - layout.delta;
    let top = Math.floor(target.top / layout.delta) * layout.delta;
    ...
  }
}
```

**跳转对齐到 `delta` 的整数倍。**

---

## 四、`Contents.columns` 的 CSS 分栏

```js
columns(width, height, columnWidth, gap, direction) {
  const axis = prefixed('column-axis');
  this.layoutStyle('paginated');
  this.width(width); this.height(height);
  this.viewport({ width, height, scale: 1, scalable: 'no' });
  this.css('overflow-y', 'hidden');
  this.css('margin', '0', true);
  if (vertical) {
    this.css('padding-top', gap/2 + 'px', true);
    this.css('padding-bottom', gap/2 + 'px', true);
    this.css(axis, 'vertical');
  } else {
    this.css('padding-top', '20px');
    this.css('padding-bottom', '20px');
    this.css(axis, 'horizontal');
  }
  this.css('box-sizing', 'border-box');
  this.css('max-width', 'inherit');
  this.css('column-fill', 'auto');
  this.css('column-gap', gap + 'px');
  this.css('column-width', columnWidth + 'px');
}
```

**分页 = CSS 多栏（`column-width` + `column-gap` + `column-fill:auto`）。**

---

## 五、横向连续（`epub.min.js` 实证）

```js
if ('horizontal' === direction) {
  container.style.display = 'flex';
  container.style.flexDirection = 'row';
  container.style.flexWrap = 'nowrap';
}
```

**横向连续 = flex row + nowrap。** 章节横向排列，`scrollLeft` 滚动。

---

## 六、对比清单

| # | 能力 | epub.js | 我们 | 差距 |
|---|---|---|---|---|
| 1 | **一屏步长** | `layout.delta = 视口宽/高` | `_step` = **一行**高 | ❌ **根本差异** |
| 2 | **翻页** | `scrollBy(delta)` 滚一屏 | `_setOff(off ± step)` 滚一行 | ❌ 滚一行不是一屏 |
| 3 | **页数** | `ceil(内容长 / delta) × divisor` | `pagedRowCount` 按行数 | ⚠️ 口径不同 |
| 4 | **程序性滚动抑制** | `ignore` 标志（一次） | 时间窗 400ms | ❌ 我们的会漏 |
| 5 | **滚动上报** | `SCROLL` 立即 + `SCROLLED` 20ms 防抖 | `_reportRow` 直接上报 | ⚠️ 无防抖 |
| 6 | **跳转对齐** | `floor(pos/delta)*delta` | 按页号算 | ⚠️ 口径不同 |
| 7 | **分栏** | CSS `column-width` + `column-gap` | 自绘行布局 | ⚠️ 实现不同 |
| 8 | **横向连续** | `flex row + nowrap` | **没有** | ❌ 未实现 |
| 9 | **divisor（一屏几页）** | `spread && width >= 800 ? 2 : 1` | `twoUp` 参数 | ✅ 等价 |
| 10 | **gap（栏间距）** | `width/12` 偶数化 | `kPagedPaperGap` 常量 | ⚠️ 我们写死 |
| 11 | **对外 API** | `display/next/prev/currentLocation/resize` | 无（改参数让舞台猜） | ❌ **结构性缺失** |
| 12 | **视图池** | `views` 数组 + `append/prepend/find` | 无（每帧重建行） | ⚠️ 性能差异 |
| 13 | **章节切换** | `section.next()` 自动 | 无（整本一次排版） | ⚠️ 大书内存 |
| 14 | **CFI 定位** | `epubcfi` 完整实现 | 无 | ⚠️ 位置精度 |

---

## 七、最该抄的三条（按影响排序）

### ① `delta` = 一屏步长（不是一行）

**这是「按两下才翻页」和「缩小后翻过头」的共同根因。**

我们的 `_step` 是一行高。缩小后一屏 3~4 行，翻一页只动 1/3 屏。
我 L64 用 `pagedRowsPerScreen` 算「一屏几行」再乘页数 —— **绕了，而且翻过头**
（用户 2026-11-18：「缩放过小翻页后会把整个视图的页面都翻过去」）。

**正解**：`_delta = 视口高（纵向）/ 视口宽（横向）`，翻页就是 `_off ± _delta`。

### ② `ignore` 标志（不是时间窗）

```js
scrollBy(x, y, ignore) { ignore && (this.ignore = true); ... }
onScroll() { this.ignore ? this.ignore = false : this.emit(SCROLL, ...); }
```

**程序性滚动置标志，下一次 onScroll 跳过上报。** 精确、无时间窗、不会漏。

我们的时间窗 400ms 是猜的 —— 挤压后布局要几帧才稳定，400ms 可能不够也可能过头。

### ③ 对外 API（`display` / `next` / `prev`）

宿主**命令**舞台，不是改参数让它猜。我已经加了 `nextScreen` / `prevScreen` /
`goToScreen` / `screenIndex`，但 `_delta` 还没改成「一屏」。

---

## 八、不该抄的

| 能力 | 为什么不抄 |
|---|---|
| CSS 多栏（`column-width`） | 我们是 Flutter 自绘，没有 CSS 引擎 |
| iframe 视图池 | 我们不用 iframe |
| 章节懒加载 | 我们的书不大，整本排版够用 |
| CFI | 我们用页号 + 页内锚点，够用 |

**抄的是「几何模型 + 滚动模型 + 对外 API」，不是「CSS + iframe」。**
---

## 九、补充：又挖到的三条（2026-11-18 第二轮）

### ⑨ `Queue` —— 所有翻页/跳转串行排队

```js
enqueue(task, ...args) {
  const deferred = new defer();
  this._q.push({ task, args, deferred });
  if (!this.paused && !this.running) this.run();
  return deferred.promise;
}

run() {
  this.running = true;
  requestAnimationFrame(() => {
    if (this._q.length) this.dequeue().then(() => this.run());
    else { this.defered.resolve(); this.running = undefined; }
  });
}
```

**`Rendition.next()` 的实现**：

```js
next() {
  return this.q.enqueue(this.manager.next.bind(this.manager))
    .then(this.reportLocation.bind(this));
}
```

**为什么重要**：连按三次翻页键，epub.js 保证**串行执行**（一次一帧），不会三个滚动
同时抢 `scrollLeft`。我们的 `_setOff` 是同步的，连按会互相覆盖 —— 这也是「按两下」
的一个来源。

### ⑩ `mapping` —— 位置 ↔ CFI 双向映射

```js
this.mapping = new Mapping(layout.props, direction, axis);
// 用法
mapping.page(contents, cfiBase, start, end)   // 屏幕区间 → 页码
mapping.start / mapping.end                    // 页码 → CFI
```

**`paginatedLocation()` 用它算当前页**：

```js
const page = Math.floor(offset / layout.pageWidth);
const mapping = this.mapping.page(contents, cfiBase, start, end);
```

**我们对应的是**：页号 + 页内锚点（`_pdfPageAnchor`）。够用，但**没有双向映射**
（从屏幕位置反推页号只能靠 `_reportRow` 猜）。

### ⑪ `isVisible` —— 可见性判定

```js
isVisible(view, margin, margin2, bounds) {
  const pos = view.position();
  const b = bounds || this.bounds();
  return (horizontal && pos.right > b.left - margin && pos.left < b.right + margin2)
      || (vertical && pos.bottom > b.top - margin && pos.top < b.bottom + margin2);
}
```

**判定一个视图是否在视口内（带 margin 容差）。** 我们对应的是 `_rowWindow()`
（算该建哪几行），逻辑等价但没抽成独立判据。

---

## 十、最终清单（17 项）

| # | 能力 | 抄不抄 | 理由 |
|---|---|---|---|
| 1 | `delta` = 视口宽/高 | ✅ **必抄** | 「按两下」「翻过头」的根因 |
| 2 | 翻页 = `scrollBy(delta)` | ✅ **必抄** | 滚一屏不是滚一行 |
| 3 | `ignore` 标志 | ✅ **必抄** | 精确替代时间窗 |
| 4 | `Queue` 串行排队 | ✅ **必抄** | 连按不打架 |
| 5 | 对外 API（`next/prev/display`） | ✅ **必抄** | 宿主命令而非猜 |
| 6 | `SCROLL` + `SCROLLED` 20ms 防抖 | ✅ 抄 | 减少重建 |
| 7 | 跳转对齐 `floor(pos/delta)*delta` | ✅ 抄 | 位置精确 |
| 8 | 横向连续 `flex row + nowrap` | ✅ 抄（等价物） | EPUB 水平连续 |
| 9 | `count()` 页数口径 | ✅ 抄 | `ceil(长/delta)×divisor` |
| 10 | `gap = width/12` 偶数化 | ✅ 抄 | 栏间距自适应 |
| 11 | `isVisible` 可见性判据 | ⚠️ 可选 | 我们已有 `_rowWindow` |
| 12 | `mapping` 双向映射 | ⚠️ 可选 | 我们用页号+锚点够用 |
| 13 | CSS 多栏 | ❌ 不抄 | Flutter 自绘无 CSS |
| 14 | iframe 视图池 | ❌ 不抄 | 不用 iframe |
| 15 | 章节懒加载 | ❌ 不抄 | 书不大 |
| 16 | CFI | ❌ 不抄 | 页号+锚点够用 |
| 17 | `hooks`（52 处） | ❌ 不抄 | 插件系统，我们不需要 |