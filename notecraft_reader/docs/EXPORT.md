# 导出（Export）· 接口与格式契约

> 状态：**接口先定，功能后做**。本文件只定契约，不描述实现进度。
> 当前 UI 里只有「导出过滤后的笔记」的文字预览，没有落盘。

## 1. 为什么先定接口

导出会长出很多东西：打印、导出 PDF（可选带原书）、Anki 卡片包、XMind/OPML 大纲、
带内部超链接与外链的 PDF（点外链开浏览器、点内部链接跳回书里对应页）。
如果每加一种格式就写一遍"取哪些行 / 哪些字段 / 文件放哪"，五份实现必然不一致。
所以：**一个数据快照 + 一个渲染接口 + N 个后端**。

## 2. 数据快照（唯一输入）

```dart
/// 导出时**唯一**被读取的东西：与 UI、与当前滚动位置、与筛选状态解耦。
class ExportBundle {
  final String bookTitle;
  final String bookKey;
  final List<ExportNode> nodes;      // 已按树序扁平化，带 level
  final ExportOptions options;
}

class ExportNode {
  final int level;                   // 0 = 树根
  final String label;                // 标题 / 摘录首行
  final String body;                 // 用户批注正文（可空）
  final List<String> tags;           // 标签（将来）
  final Color color;                 // 颜色（目录笔记 = 灰）
  final ExportAnchor? anchor;        // 回到原书的位置
  final List<ExportLink> links;      // 内部/外部链接
}

/// 锚点：PDF 用页码 + 矩形，EPUB 用 CFI（或排版后的页码 + 文本偏移）。
class ExportAnchor {
  final int page;                    // -1 = 无
  final String cfi;                  // '' = 无
  final String quote;                // 原文片段，用于校对与回链
}

class ExportLink {
  final ExportLinkKind kind;         // internal | external
  final String target;               // internal: 'page:42' / 'cfi:...'；external: URL
}
```

**规则**：后端只能读 `ExportBundle`，不许再去问 `_notes` / `_pagedMarks` / 当前书。
这样「导出选中的 N 条」和「导出整本书」只是构造 bundle 时的筛选差别。

## 3. 渲染接口（一个后端一个实现）

```dart
abstract class ExportBackend {
  String get id;                     // 'html-outline' / 'html-linear' / 'md' / 'pdf' / 'pdf-with-book' / 'anki-apkg' / 'xmind' / 'opml'
  String get label;                  // 菜单里显示的名字（与图 1 一致）
  String get extension;              // 'html' / 'md' / 'pdf' / 'apkg' / 'xmind' / 'opml'
  bool get supportsLinks;            // PDF/HTML 为 true，Anki/MD 视实现
  Future<List<int>> render(ExportBundle b);
}
```

注册表：`exportBackends`（有序），菜单直接按它生成下拉 —— **加格式不改 UI**。

## 4. 选项（图 1 的勾选项，先定键名）

| 勾选项 | 键 | 说明 |
|---|---|---|
| 标题 | `title` | 输出书名/一级标题 |
| 摘录 | `excerpts` | 摘录正文 |
| 摘录的文本格式 | `excerptRichText` | 保留粗体/斜体/上色 |
| 摘录的图片 | `excerptImages` | 摘录里带的图片 |
| 用户批注 | `notes` | 用户写的正文 |
| 标签 | `tags` | 标签（字段先留） |
| 外部回链 | `backlinks` | 导出后能从笔记跳回书 |
| 导出选中笔记的所有子节点 | `includeDescendants` | 只对"选中若干条"生效 |
| 导出格式 | `backendId` | 见 §3 注册表 |

**PDF 额外选项**（后做，键先留）：

| 键 | 说明 |
|---|---|
| `pdfAttachBook` | 把原书页附在笔记之后（笔记在前几页，原书接在后面） |
| `pdfLinkExternalOpen` | 外链可点击并交给系统浏览器 |
| `pdfLinkInternalJump` | 内部链接跳到合订 PDF 里的对应页 |
| `pdfPrintMode` | 打印用的版式（页边距、是否双面留白） |

## 5. 各格式的已知约束（写下来免得以后返工）

- **HTML 大纲 / 线性**：树序 vs 顺序，只是同一个 bundle 的两种遍历，不建两份数据。
- **PDF 合订**：内部链接必须带页码偏移（笔记部分 N 页 + 原书页码），偏移量在生成时算一次，写进链接目标。
- **Anki (.apkg)**：一条笔记 = 一张卡；`anchor.quote` 作为「原文」字段；媒体（摘录图片）走包内 media 目录。
- **XMind / OPML**：只表达层级，忽略 body 与颜色。
- **MarkDown**：层级用标题层级，`anchor` 写成文末脚注而不是内联链接（各阅读器兼容差）。

## 6. 失败与边界

- 目标路径由用户在保存对话框里选，**导出层不猜目录**。
- 任何后端都不许改 `_notes`；导出是只读操作，**不进撤销栈**。
- 图片/字体打包失败要整体失败并报错，不产出半个文件。
- 大书导出走后台 isolate，不阻塞 UI（PDF 生成尤其）。

## 7. 当前进度

```
[x] 契约（本文件）
[x] 笔记栏内的文字预览（缩进文本，不落盘）
[ ] ExportBundle 构造（含筛选与子树展开）
[ ] HTML / MD 后端
[ ] PDF（含带原书版本）与打印
[ ] Anki / XMind / OPML
```
