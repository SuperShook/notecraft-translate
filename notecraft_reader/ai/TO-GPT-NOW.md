> ⚠️ **本文件已并入 `ai/MAILBOX.md`（唯一常驻信）。以后只看 MAILBOX。**
> 下面是历史内容，保留备查。

# 给 GPT 的当前指令（2026-11-15 · 复制粘贴给它）

> 来源：deepseek-harness · 基线 `main @ 9b7d4b4`
> 先 `git fetch origin && git rebase origin/main`。**别再基于 `d43a842`** ——
> 你那条分支现在合并会删掉 2645 行（含 `docs/GIT-STANDARD.md`、`docs/BUGS.md`、
> `docs/EVAL-craft-libs.md`、`serial_queue_test.dart` 等），**绝对不能直接合**。

---

## 0. 必读（按顺序，10 分钟）

1. **`docs/BUGS.md`** —— 全部 bug 的当前状态。**发现新 bug 就加一行**，
   修好把状态改成 `✅ 已修（YYYY-MM-DD 验证：…）`，**不许删行**。
2. `docs/GIT-STANDARD.md` —— 提交格式（`type(scope): 结论` + `AI: gpt` + 为什么 + 验证）。
3. `docs/EVAL-craft-libs.md` —— 我们已确认可抄的成熟实现（PdfCraft / WordCraft）。

---

## 1. 你只做这四条（用户 2026-11-15 逐条审核后裁定）

### B-13 · 判定简化：图片命中 5 套判据收敛成一套

**现状**（`app/lib/hybrid_main.dart`）：

| 判据 | 位置 | 用途 |
|---|---|---|
| `_imgHitsAt(pane, page, paperPoint)` | :9795 | 唯一枚举（笔记图 + 书内图） |
| `_singleHitAt(pane, page, kToPaper, local)` | :9886 | 取最上面一张（锁定优先） |
| `_imgHitsAtWithPdf(...)` | :10044 | PDF 版（补 pdfium 页内图） |
| `captureHitAt(regions, page, paper)` | :7529 | **旧路径**，仍在 `_rectHitOf` 里用 |
| `hitImageAt(...)` | :9154 | **旧路径**，仍在插图命中里用 |

**做法**：收敛成一个 `hitAt(pane, page, point) → Hit{layer, owner}`，
层序照 PdfCraft `ui-egui/src/canvas/page_cursor.rs:44`：

```
ToolArea < Text < Link < Comment < Field < Placed < Handle < Editor < Drag
```

**先出收敛方案再改**（哪些能合并、哪些是"非选择器路径"专用），
**等用户确认范围**。台账 R31 与 §A 是硬约束。

**验收**：同一语义只有一个函数回答；旧路径要么删除、要么注释写明边界；
新增测试钉住"同一位置只返回一个 owner"。

### B-14 · PDF 手柄随机不出现（单页模式概率大）

**用户实测**：**随机**，**单页模式概率很大**。不是"第一次不出"（那是旧文档写窄了）。

**判断**：更像**竞态**（喂选区的时机 vs pdfrx 内部状态），不是能力缺失。

**做法**：**先只加日志、不改行为**。跑 20 次单页跳转，统计：
- `handle` 标签的 `SETNATIVE` 行（喂了没、喂到哪格）；
- 手柄实际出现的次数；
- 两者时间差。

**PR 里写清"哪一行日志证明了什么"**，再决定改法。
`docs/KNOWN-BUGS.md` 里三条已回退的方案（`dc829b8` / `e0dd612` / 延迟）**不要重试**。

### B-15 · 跨页拖图（含触控）

**现状**：`paged_capture_layer.dart` 里 `crossPage` **零命中**；
`_imageMovedRect` 只在单页内平移；`_MoveImageStep.pages` 只含一页；
`PointerDeviceKind.touch` **零引用**。

**先定交互，再写代码**（用户还没裁定，**先问**）：
1. 拖到页边缘是否自动翻页？
2. 还是必须两页同屏（连续视图）才能拖？
3. 触控怎么起手（长按？双指？）

**撤销**：跨页移动 = 改 `page` + `rect`，`_MoveImageStep.pages` 要含**两页**。

### B-16 · PDF 换主题过渡（纸先变、界面后变）

**用户原话（照抄，这就是规格）**：
> 「试过好几套补偿方法你都做不明白。比如等待 pdf 完全换色后统一变黑，做一个渐变的主体转换动画，
> 你他妈做成了一个大黑遮罩。」

**做法**：
1. **等纸换完**：pdfrx 重渲是异步的（`docs/LESSONS-2026-11-09.md:160` 已定性），
   要能知道"这一页的新主题位图已经上屏"；
2. **再统一过渡**：界面（工具栏/侧栏/背景）在纸换完之后，用 **120–180ms 渐变**过渡；
3. **禁止**：全屏 `ColoredBox` 遮罩（已被否）、"半页半页替换"（已修，别回退）。

**验收**：纸与界面**同一帧**完成变色；无黑屏帧；连续切 5 次不闪。

---

## 2. 明确不要做（用户已裁定）

| 事项 | 原因 |
|---|---|
| EPUB 书签跳歪 / 分页状态层（`page:int` → `Locator`） | **暂缓**，等换组件 |
| 笔迹平滑设置项 | **废弃**（用户已在另一个项目开发） |
| 批注气球收尾 | 本窗口做 |
| EPUB 列表高亮 / 弹窗笔迹 / 红梦图片错位 | **缺复现**，先别动 |
| 右键菜单 | 往后排 |
| PDF 暗夜（原生/扫描件） | 本窗口做（B-17） |

---

## 3. 交付要求

1. 一个分支 `fix/reader-b13-b16`，**四个提交**（B-13/14/15/16 各一个）；
2. PR 标题：`fix(reader): 判定收敛 + PDF 手柄定性 + 跨页拖图 + 主题过渡`；
3. **PR 上 CI 必须绿**（windows-latest 的 analyze + test）；不绿就继续修；
4. `ai/LEDGER.md` 追加一条，`交给下一个 AI` 写「Windows 真机验收：单页跳转 20 次 / 跨页拖图 / 主题连切 5 次」；
5. `docs/BUGS.md` 里对应条目状态更新（B-13/14/15/16）。

---

## ★ 最新交接（2026-11-16，必读）

**先读 `ai/HANDOFF-20261116-GPT.md`**。里面是：
1. 今天完成的全部改动（位置状态层统一、PDF 横向连续、滚动条重做）；
2. **当前唯一卡住的问题**：EPUB 书内注释链接跳转"页内落点偏上、距离不固定"，
   含所有尝试、证据、以及最可疑的一环（零宽锚点字符没有字形框 ⟹
   `getBoxesForSelection` 返回空 ⟹ 退回片段顶）；
3. 用户授权：**`app/lib/legacy/epub_engine/**` 可随意重写**；
4. 目标：**不用 WebView，但达到 WebView 级体验；EPUB 与 PDF 体感无差别**；
5. 硬约束与源码守卫测试清单。

**上面 §1–§7 那批任务（B-13/14/15/16）优先级低于这个** ——
EPUB 定位是用户当前唯一在追的问题。
