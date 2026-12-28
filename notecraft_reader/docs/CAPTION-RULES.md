# 图注保护规则（CAPTION RULES）

> 用户 2026-11-27：「我建议你这里的图注保护给留个文档给后续用户自定义图注保护规则，
> 我们会后续给用户开放插件。」

## 1. 要解决什么

我们自己分页排版（不是浏览器流式布局），所以会出现**图与图注被拆到两页**：

```
┌─────────────┐        ┌─────────────┐
│  [图片]      │   ⟹   │  [图片]      │
│             │        │             │
│   （空白）    │        │  （整页只有图）│
├─────────────┤        ├─────────────┤
│ 图 3-1 …    │        │ 图 3-1 …    │  ← 图注掉到下一页
└─────────────┘        └─────────────┘
```

BookxNote 用 QWebEngineView 渲染，浏览器自己流式排版，天然没有这个问题。

## 2. 现行判据（两条，都是**结构性**的，不看 class 名）

### 判据① · EPUB3 `<figure>` 语义

```html
<figure>
  <img src="…"/>
  <figcaption>图 1.1 …</figcaption>
</figure>
```

解析层给整组打同一个 `Block.figureGroupId`（`epub_document.dart` 的 `case 'figure'`）。
排版层据此给图注**预留一行**（`reserve`），装不下就整组翻页。

### 判据② · 图 + 文本同容器

```html
<div class="chatu">
  <img src="../Images/07.jpg"/>
  <p class="tushuo center">图1</p>
</div>
```

判据在 `epub_document.dart` 的 `_containerHasImageAndText(el)`：
该元素是 `div/section/article/aside/figure` 之一，且**直接子节点**里既有图片
（`img/svg/image`）又有非空文本（`p/h1-h6/span/em/strong/a`）。

满足则复用 `figureGroupId` 这一套机制（不再单开字段）。

**只看直接子节点**：如果一本书把整章包在一个 `div` 里、图片在更深的层，
不会被误判成图注容器（那会导致整章一个组、满页空白）。

## 3. 明确不做的判据（都有实测反例）

### ❌ 「图片块后面紧跟 heading ⟹ 它是图注」

用户 2026-11-27 指出的三条反例，全部成立：

| 反例 | 后果 |
|---|---|
| **图注在图上方** | 只往后看 ⟹ 直接漏判 |
| **图片下面是下一节标题** | 误判成图注 ⟹ 图和标题绑死一起翻页 ⟹ **章节标题被提前，比不绑更糟** |
| **图注不都是 h5** | `p` / `h4` / `h6` / `div` 都有 ⟹ 判据建立在错误假设上 |

**已删除**（`epub_layout.dart` 预扫描处的注释保留了这段结论）。

### ❌ 正则匹配「图 X-X」「Figure X」

用户 2026-11-27：「文本模式不做」。理由同上：换一本书、换一种编号写法就失效。

## 4. 实测：两本书的结构完全不同

| 书 | 结构 | 判据① | 判据② |
|---|---|---|---|
| 《习惯的力量（精编图文版）》 | `<div class="chatu"><img/></div>` 后跟 `<h5>图1.1</h5>` | ❌ 无 figure | ❌ 图注在 div **外** |
| 《上瘾》 | `<div class="chatu"><img/><p class="tushuo">图1</p></div>` | ❌ 无 figure | ✅ 同容器 |

⟹ **没有完美通用解。判据覆盖「文件里写明了语义」的那部分书，剩下的绑不上。**

## 5. 给后续插件留的扩展点

### 5.1 判据扩展

新增判据只需要在两处之一挂钩：

| 位置 | 能力 |
|---|---|
| `epub_document.dart` → `_containerHasImageAndText(el)` | 换/加「哪些元素算图注容器」 |
| `epub_document.dart` → `_walkElement` 的 `savedGroup` 段 | 换/加「怎么分配分组 id」 |

只要最终让同一组块拿到**相同的 `Block.figureGroupId`**，排版层自动生效
（不要另起字段 —— AGENTS §3：同一语义只写一处）。

### 5.2 排版行为扩展

```dart
// epub_layout.dart 图片分支
double reserve = (typo.imageShrinkToFit && hasCaption) ? … : 0.0;
```

- `typo.imageShrinkToFit`：用户开关（设置 → 图片装不下时缩小塞进当前页）
- `typo.imageShrinkMaxPercent`：用户填的「最多缩小 %」（0-60）
- `reserve`：给图注预留的高度（目前固定 1.5 行）

未来若要「整组预估高度」（图注在图上方也能绑），入口在这里：把 `reserve`
换成「整组预估高 - 图高」，并且需要在排版前 async 预扫图片自然尺寸。

### 5.3 建议的插件接口（未实现）

```dart
/// 用户自定义的图注判据。
abstract class CaptionRule {
  /// 返回 true 表示 [caption] 是 [image] 的图注。
  bool isCaptionOf(Block image, Block caption, List<Block> siblings);
}
```

装载顺序：内置判据①② → 用户规则（任一命中即可）。
用户规则应允许声明「作用于哪些书」，避免一本书的规则污染另一本。

## 6. 当前状态

| 项 | 状态 |
|---|---|
| 判据① `<figure>` | ✅ 生效 |
| 判据② 同容器 | ✅ 生效（《上瘾》这类） |
| 图注在图上方 | ❌ 不支持（需整组预估） |
| 图注在容器外（《习惯的力量》） | ❌ 绑不上 |
| 用户自定义规则 | ❌ 未实现（本文档是扩展点说明） |
