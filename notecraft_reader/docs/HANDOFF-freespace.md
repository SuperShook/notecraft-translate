# freespace（自由画布）交接

> 这份是上一个会话写给接手者的：背景、已经铺好的钩子、这个仓库的硬约定，以及**还没定、必须先问用户**的事。

## 一句话

notecraft 里除了「书 + 页」之外的**非书容器**：一块自由画布，素材（截图、插图、摘录）在上面自由摆放，将来再「提纯」成工作区。

## 仓库与运行（照抄即可）

- 主树：`H:/DSH workspace/notecraft-merge`（Flutter Windows），入口 `app/lib/hybrid_main.dart`
- 用户实际在跑的就是 `app/build/windows/x64/runner/Release/notecraft.exe`（**build 即交付**，不再 robocopy 到 demo 目录；`H:/DSH workspace/demo/*` 是别人的实验场，别碰别部署）
- 另有一个窗口在改 `app/lib/proto/ink_pad.dart` 与 `app/windows/runner/*`：**不要提交它们**，提交时只 `git add` 你自己改的文件
- 构建：先跑 `powershell -NoProfile -ExecutionPolicy Bypass -File 'H:/DSH workspace/merge-inbox/_kill2.ps1'` 关掉在跑的 notecraft（否则 `WebView2Loader.dll` 被锁、报 MSB3021），然后
  `cd 'H:/DSH workspace/notecraft-merge/app' && find lib -name '*.dart' -exec touch {} ';' && H:/dev/flutter/bin/flutter.bat build windows --release -t lib/hybrid_main.dart`
  （`| tail` 会把退出码变成 tail 的 0，判成败只能看文本 `√ Built ...` / `Build process failed`）
- 测试：`cd app && H:/dev/flutter/bin/flutter.bat test`（当前基线 **1624 条全绿**）；单跑某个文件用 `flutter test test/xxx_test.dart`
- analyze 门禁：`flutter analyze lib test vendor/pdfrx/lib vendor/pdfrx_engine/lib`，输出里 `grep -E '^ +(error|warning) -'` 必须 0 行。（只写 `flutter analyze` 会扫到 `vendor/pdfrx/example`，报 7 条缺依赖的无关 error）
- 提交：git 必须在**仓库根**执行（在 `app/` 里写 `app/lib/...` 路径 `git add` 会静默失败）；多行提交消息用 `git commit -F 文件`（多行 `-m` 在 bash 里会被拆成多条命令）；提交后 `git branch -f main HEAD` 对齐 main
- 版本判据只认启动横幅：`notecraft.log` 里的 `[build] exe=… appso=…`（不要用二进制 grep 判断 Dart 代码在不在包里，AOT 字符串不是 plain UTF-8）

## 已经为 freespace 铺好的钩子（先读这些，别另起一套）

- `app/lib/reader/history/document_undo.dart:6`：「**文档级撤销的唯一入口**：墨迹、笔记树、摘录、将来的 freespace 都往这里推」⟹ freespace 的每一步编辑必须 `DocumentUndo.push(step, verb: …)`，不要自建撤销栈
- `app/lib/reader/history/undoable_step.dart:21`：`ValueStep<T>` 是最省事的步骤实现；`pages`/`books` 恒空 = 「非书容器」，所以 toast 文案天然不带书和页
- `app/lib/reader/ink/ink_layer.dart:85`：「自由画布（freespace）等『非书容器』的名字；null = 按书+页描述」⟹ `InkController` 已经能把容器描述写成 null，freespace 的墨迹层可以**直接复用**，不要写第二套笔迹引擎
- `app/test/undo_toast_freespace_test.dart`：已经在盯「自由画布与笔记类文案都不带书和页」这条契约，改文案会撞上它
- `web/reader-bridge.js:171`：「要引用走批注卡 / freespace 的引用通道」⟹ 书里的内容一律不许拖出阅读区，引用只能走通道传出去
- `app/lib/demo/area_data.dart:4`：「工作区来自 freespace 提纯」⟹ freespace 是**上游素材池**，工作区是提纯结果，两者不是一层，别混

## 这个仓库的硬约定（踩过的坑）

- `AGENTS.md`：日志优先于推理、探针必须打数值、改完 `lib` 先 `touch` mtime、不要 `flutter clean`
- 几何/颜色这类纯函数一律单独成文件 + 写单测断言具体数值（照 `app/test/capture_corner_test.dart`、`app/test/pdf_page_pixels_test.dart` 的风格）
- 新增设置项必须三处齐动：`_loadGlobalSettings` / `_saveGlobalSettings` / 设置面板 UI；凡是影响位图渲染的（颜色、比例尺）还要进对应 `ValueKey` 或渲染 epoch，否则缓存不会重画
- 先读文档再动手：`docs/VENDOR-PDFRX-PATCHES.md`（vendor 补丁清单）、`docs/PERSISTENCE-NOTES.md`（存档口径）、`docs/DESIGN-ink-layers-and-notes-tree.md`（墨迹层与笔记树的分工）、`docs/HANDOFF-CURRENT.md`

## 还没定的事（**先问用户，不要自己拍**）

1. freespace 的入口在哪：书架一级？笔记栏？还是每本书旁边一扇门？
2. 一张 freespace 的持久化单位：一个文件？一本书一个？还是全局一个？
3. 第一版素材来源只要哪些：截图 / 插入图片 / 摘录卡 / 书内引用，先做哪一两种？
4. 「提纯成工作区」是不是这一轮的范围（若否，只留数据结构不实现）
5. 画布交互：无限画布 + 缩放平移，还是固定纸张尺寸 + 分页？
6. 和现有「笔记树」的关系：freespace 里的东西要不要同时出现在笔记树上？

## 建议接手者的第一句话

```
读 docs/HANDOFF-freespace.md，先按「还没定的事」逐条问我（一次问完一批），
问完给我一版 freespace 的设计页方案：数据模型 / 入口 / 交互 / 撤销与持久化 /
与现有墨迹层和笔记树的关系，以及分几步落地。先不要写代码。
```
