# 退役：自研 EPUB 排版引擎

**这批代码不再参与构建。** 它们于 2026-10-17 从 `lib/engines/` 移到这里，
原因是 EPUB 的排版内核换成了**浏览器引擎（foliate-js）跑在 WebView 里**。

完整决策见 **`notecraft/design/DECISIONS-engine-v2.md`**。这里只留三件事：
为什么退役、哪些设计值得参考、为什么没删。

---

## 一、为什么退役

### 死因不是代码量，是缺一个 CSS 引擎

这 6 个文件（约 4700 行）做到了：XHTML → 块模型 → 固定尺寸分页 → 自绘。
字体、行距、分页、目录、图片、矢量 SVG 都跑通了。

做不到的是**书的 CSS**。而 CSS 不是「装饰」——它是书用来表达**结构**的手段：

| 用户看到的抱怨 | 真正的原因 |
|---|---|
| 「装饰物没了」（绿框、彩色标题、居中作者行） | 书用 `border` / `color` / `text-align` 表达结构 |
| 「表格渲染成一小张缩略图」 | 表格布局是 CSS 的活 |
| 「图片大小不对」 | 书用 `width:50%` / `em` 表达**相对**尺寸 |
| 「字体不对」 | `@font-face` |

**判据**：CSS 支持面是一条长尾。补到 80% 也许要 3000 行，补到 95% 要 10000 行，
而且每补一条都是新的 bug 面。这不是「再加把劲」能解决的。

### 反证其实早就摆在手上

对 BookxNote 做过二进制取证，它的分工是：

| BookxNote 的部分 | 引擎 |
|---|---|
| PDF 解析 + 光栅化 | **MuPDF，静态编译进 exe** |
| EPUB 解包 / 解析 | QuaZip + Qt XML |
| **EPUB 排版与显示** | **QtWebEngine（Chromium）** |

**BookxNote 的 PDF 是自己引擎，EPUB 交给浏览器。** 我们照抄了它 PDF 那一半
（自研调度 + 成熟引擎栅格化），EPUB 那一半却自己写 —— 恰好抄反了。

---

## 二、值得参考的东西（否则这批代码就是纯负担）

**删之前请先看这里。** 下面每一条都是踩过坑换来的，且与具体路线无关。

### `epub_css.dart` — CSS 白名单的实现

只认 `display:none`、`font-weight`、`font-style`、`text-decoration`、
`font-family:monospace`，选择器只支持 `tag` / `.class` / `#id` 的复合与空格后代，
其余整条丢掉。

**真正有价值的是它头部写的「为什么不做完整级联」**：我们要的是「三端版面一致 +
页码稳定 + 定位可算」，级联会把这三点全部变成不可预测。

### `svg_raster.dart` — 矢量 SVG 自绘光栅器 ★

**零依赖**，自己实现了 `rect`（含 `rx`/`ry` 圆角）/ `circle` / `ellipse` /
`line` / `polyline` / `polygon` / `path` 全套，`path` 的 `d` 支持
`M L H V C S Q T A Z`（大小写即绝对/相对），以及 `fill` / `stroke` /
`stroke-width` / `opacity` / `transform`（`translate` / `scale` / `rotate` /
`matrix`，可连写可嵌套），颜色支持 `#rgb` / `#rrggbb` / `#rrggbbaa` /
`rgb()` / `rgba()` / 27 个色名。

**两个必须记住的坑**：

1. **本机 Flutter 的 `ui.Path.transform` 是空操作** —— 像素级实测过：喂 4×4
   矩阵与不调用完全一样（列主序 / 行主序 / SkMatrix `set9` 三种布局都试了）。
   所以变换只能在**写点时自己算**，这就是 `_Pen` 这个类存在的原因。
   直接调 `Path.transform` 的代码在这台机器上会静默不生效。
2. **一处故意偏离 SVG 规范**：规范说没写 `fill` 就填黑；这里改成
   「有 `stroke`、没写 `fill` → 不填充」，否则线稿插图糊成一坨黑。

如果将来要往 web 层注入 SVG 处理（比如给 foliate 补矢量插图支持），
这是现成的参照实现。

### `epub_layout.dart` — 固定尺寸分页与字符级换算

- 分页算法：`newPage()` / `remaining()` / 寡行保护（标题离页底太近就整块推下页）
- **行位置 ↔ 字符下标的换算**：`painter.getPositionForOffset(Offset(0, cutY)).offset`
  在切页时算出「这一页排到第几个字符」，再用 `_sliceRuns` 切 run 列表。
  这套东西将来做「按字符区间定位」时还会用到（PDF 侧的 `getBoxesForSelection` 是
  同一类 API）。
- `LaidOutPage.plainText` 的**惰性缓存**（`_plainText ??= _composeText()`）：
  原本每次调用都重拼一遍字符串，热路径上很贵。

### `epub_document.dart` — XHTML → 块模型

- 行内 / 块级图片的分流判据：**整段只有一张图 → 块级**（能占满宽、能整页缩放、
  能翻页、失败有占位块）；夹在文字中间的 → 行内。
- **`U+3000` 占位符方案**（这是最巧的一处）：行内图片在文字流里插一个全角空格，
  然后把**这个字符的字号设成图片的显示宽度**。因为 `U+3000` 的前进宽度恒为
  `1em`，所以「字号 = 宽度」等价于「这个字符宽 W」。于是 `TextPainter` 自己
  完成换行 / 断页 / 缩放，**一行布局代码都不用写**，画的时候用
  `getBoxesForSelection` 问出那个洞的矩形再 `drawImageRect` 把真图塞进去。
  - 为什么不用 `U+FFFC`（对象替换字符，语义更贴切）：多数字体没这个字形，
    会落成豆腐块从图片边上露出来。`U+3000` 一定存在、一定 `1em`、一定不画墨。
- `_mergeAdjacent` 的合并判据（7 个样式位全等才合并），以及**行内图永不参与合并**。
- `_trimBlank` 保留 `vector` 块（它没有 runs，按「没文字就丢」会被整块剪掉）。

### `epub_source.dart` — 资源与容错

- 图片 **LRU + 限解码尺寸**：`LinkedHashMap` 插入序当 LRU（命中后重新插入），
  上限 24 张；解码前只在 `descriptor.width > 1600` 时才传 `targetWidth`。
  - **淘汰时故意不 `dispose()`** —— `ImageItem` 还持有同一个 `ui.Image`。
  - **web 上 `ui.ImageDescriptor.width` 会直接抛**（`Unsupported operation`），
    必须包 try/catch 并在拿不到时按原图解码。降采样只是优化，不能决定图片的生死。
- **warning 的收集与去重**：非致命问题必须让读者看得见（顶栏角标 + 明细弹窗），
  同一条会重复很多次，显示层用 `groupWarnings` 去重计数。
- 重排时要**同时清 `chapterWarnings` / `imageWarnings`**，否则每切一次主题
  角标数字就翻倍。

---

## 三、为什么没删

1. **`DECISIONS-ink-v1.md` 里多处结论是在这批代码的实测数据上得出的**，
   留着可查证。例如「一条高亮 410B」「块序号只在改解析代码时才会变」
   「`TextItem` 加三个 int 就能支持字符级定位」。
2. `svg_raster.dart` 是一个**可独立使用的组件**，与 EPUB 无关。
3. 上面第二节那些坑（尤其是 `Path.transform` 空操作、`U+3000` 占位符、
   `ImageDescriptor.width` 在 web 上抛异常）**在任何路线上都会再遇到一次**。

---

## 四、同时退役 / 仍然有效的

**随这批代码退役的**（见 `DECISIONS-engine-v2.md` §G）：

- `DECISIONS-reader-v1.md` §E 的自研 CSS 白名单
- 把 `PageSize.ebook` 当「全格式统一页框」用
- `anchorPages` 机制（CFI 天然带锚点）
- `_placeText` 的分页细节

**仍然有效的**（不在本目录，别一起删）：

| 东西 | 位置 |
|---|---|
| `BookLocator` / `BookStyle` / `LocatableBook` 契约 | `lib/engines/book_locator.dart` |
| `BookSource` 抽象与 `PageContent` | `lib/engines/book_model.dart` |
| `PdfBookSource`（pdfrx / PDFium） | `lib/engines/pdf_source.dart` |
| 深色反相（`darkRasterMatrix` / `darkImageMatrix`） | `lib/engines/paper_tone.dart` |
| 页面画布 | `lib/engines/page_canvas.dart` |
| 阅读器状态机 | `lib/reader/reader_controller.dart` |
| 标注与书写的全部数据模型 | `design/DECISIONS-ink-v1.md` |

**引用这批代码的活文件**（EPUB 路径接回 Flutter 时要处理）：

```
lib/reader_main.dart
lib/reader/reader_screen.dart
lib/demo/detail_window.dart
test/epub_css_block_test.dart
test/epub_image_path_test.dart
test/epub_image_test.dart
test/epub_layout_test.dart
test/epub_toc_page_test.dart
test/svg_raster_test.dart
```
