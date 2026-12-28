# 交接：现在接手该做什么

> 这是**权威交接文档**，写在仓库里（不受交接包 24000 字截断影响）。
> 自动生成的交接包只是索引，内容以本文 + 两份配套文档为准。

## 0. 先读这三份（按顺序）

1. RULES-reader-state.md —— 铁律 + 评估清单。动手前必读。
2. HANDOFF-dual-book-postmortem.md —— 双书为什么彻底失败、代价清单、维修逻辑。
3. 本文 —— 当前状态与下一步。

## 1. 仓库与运行状态

| 项 | 值 |
|---|---|
| 仓库 | H:/DSH workspace/notecraft |
| 分支 | master |
| 双书完整尝试 | 标签 v1.1-dualbook-attempt（可 diff / 可挑提交，不要直接 reset 回去用） |
| 测试 | flutter test = 999 通过 |
| dart analyze lib | 干净 |

### 构建与部署（每次都一样）

```powershell
cd H:/DSH workspace/notecraft/app
set CMAKE_INSTALL_PREFIX=H:/DSH workspace/notecraft/app/build/windows/x64/runner/Release
flutter build windows --release -t lib/hybrid_main.dart

robocopy "H:/DSH workspace/notecraft/app/build/windows/x64/runner/Release" "H:/DSH workspace/demo/notecraft-demo" /E /NFL /NDL /NJH /NJS /NP

Get-FileHash ".../Release/data/app.so"
Get-FileHash ".../notecraft-demo/data/app.so"
```

运行：进入 demo/notecraft-demo，设环境变量 NC_LOG=1，再执行 notecraft.exe。
日志：demo/notecraft-demo/logs/notecraft.log

注意：

- 改了 lib 下的 dart 文件之后**先 touch mtime** 再构建，否则增量构建可能跳过。
- 永远不要 flutter clean（vendored pdfrx 重编很久）。
- flutter 命令要后台跑 + 重定向到日志，再读 tail。

## 2. 现在有什么 / 没有什么

**可用（999 条测试覆盖）**

- 单书阅读：EPUB（分页排版 / 连续流）、PDF（pdfrx）
- 拆分视图：左右 / 上下两种方向，两格各自独立翻页与缩放
- 文字选中、手柄拖拽（PDF 手柄契约见 PDF-HANDLE-DRAG-CONTRACT.md）
- 笔记 / 高亮 / 下划线 / 波浪线、笔记树、目录跳转、书内搜索
- 墨迹（笔 / 橡皮 / 撤销重做）、主题明暗切换

**没有**

- 双书阅读（已整块回退）
- 格内再拆分（四视图）

## 3. 下一步两条候选（二选一，不要同时做）

### A. 先补一个单书上的已知缺陷（小，1 小时内）

点 EPUB 页面边距会误进文本选中。修法与验收见 postmortem 2.1：
抽 _onText(paperPoint)（纵向贴行 + 横向在 [left-12, right+4]），
_claims 与 _start **都用它**，onText == false 不建立起点。

警告：必须两步一起做。只改 _claims 等于没修（起点仍会建立）。
警告：不要用「文字长度 < 2」或「位移 < kTouchSlop」来挡 —— 会挡住单字选中（已经踩过）。

### B. 按 ViewSession 重做（大，需要多轮）

按 RULES-reader-state.md 第 4 节的五步走，每步独立验收。
第 1 步只做「抽 ViewSession，单书行为不变」，不要顺手加界面。

推荐顺序：先 A 后 B。A 小且能立刻验证构建/部署链路是通的。

## 4. 关键文件地图

| 文件 | 内容 | 规模 |
|---|---|---|
| app/lib/hybrid_main.dart | 宿主：舞台、手势路由、笔记/墨迹接线、菜单。所有状态都在这个 State 上 | 约 12k 行 |
| app/lib/reader/paged/paged_text_selection.dart | 分页纸上的文字选择 + 标记绘制 + 手柄 | 约 3.2k 行 |
| app/lib/engines/pdf_source.dart | PDF 引擎封装（openFile / openData） | |
| app/lib/legacy/epub_engine/ | EPUB 排版（layoutAll 排整本） | |
| vendor/pdfrx/ | vendored pdfrx（手柄拖拽改过，见契约文档） | |

## 5. 踩过的坑（省时间用）

1. _book.isPdf 这类判据：只要存在多个格/多个视图，它就是错的（读的是主格）。要么传显式对象，要么别用。
2. PDF 手柄必须用 Listener，不能用 GestureDetector（会被 InteractiveViewer 抢走手势）。不要重新试。
3. EPUB 的纸用 GlobalKey（键是 slot+pane+index）。同一页渲染两遍会抛重复键 —— 这是「四视图」必须先解决的问题。
4. EpubBookSource.layoutAll() 排整本，换书有明显耗时；同一本书的两个视图应共享实例。
5. 日志：Log.instance.info(tag, ...) 才写文件；debugPrint 不进日志。
6. 重绘：PagedMarkPainter.shouldRepaint 只看 revision / page / scale / selectedUid / marks.length，改别的不会重绘。

## 6. 用户的工作方式（重要）

验收权完全在用户手上，他只看结果。明确要求：

- 能在现有代码上解决就绝不加新判定；多余的门槛本身就是新 bug 的来源。
- 不要重复造轮子；现成的代码直接套。
- 不要偷偷改已经稳定的功能。
- 统一化：同一个语义不要散落在多处。
- 先查证再动手：需要事实就去看代码/日志，不要猜。
- 改 bug 要交原因，不是补丁。

违反这些会直接触发返工。尤其「在收尾处加判定消症状」已被明确否定多次。

## 7. 接手前的验证命令

```powershell
cd H:/DSH workspace/notecraft/app
flutter analyze lib
flutter test
```

两条都过（无 error / 999 passed），说明基线可用。
