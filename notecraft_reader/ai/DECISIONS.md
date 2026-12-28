# 已裁定事项（给 GPT 看，避免反复问）

> 用户在 2026-11-13 通过对话裁定。**这些是结论，不要再来回问**；有新证据要推翻，先提出来让用户改。

---

## D01 · 位置属于"书"，不属于"视图"

- **一本书记一条阅读状态**：`(page, 页内锚点, 缩放)`。
- 拆分视图 / 双书 / 双页 / 单页 —— 都只是**同一位置的投影**，不各记一份。
- 单书重开 → 恢复**最后一次用户操作的位置**（最后一次滚动/翻页/缩放的位置）。
- 双书时左右两格是**两本书**，各记各的，互不影响。
- 理由：
  1. 用户要求"EPUB 跟 PDF 一样"，而 PDF 就是每本书一条 `localToDocument` 锚点；
  2. BookxNote 的 `manifest.json` 也是每书一条 `{readingPage, readingPageOffset, readingPercent}`；
  3. 按视图分别记 ⟹ 退出双书再进会出现"四个位置"，用户一定会看到"位置又变了"。

**对 T05 的影响**：方案里的"保留完整视图身份进退双书"可以保留（用于布局/投影），
但**落盘的真值只能是每书一条**。

---

## D02 · 保存时机：目标仍是"换书 + 关窗各一次"，但**先把关窗拦截做出来**

- `AGENTS.md` §3「不要做增量持久化」仍然有效，最终态是：
  - 换书时 flush 一次；
  - **正常关窗时 flush 一次**。
- 但现状有个坑：Flutter Windows 点右上角 X 会**直接结束进程**，`dispose()` 里的异步 flush
  常常来不及 ⟹ 这就是"重开回到第一页 / 少一页"的根因（台账 R40/R41）。
  所以必须先用 `window_manager` 的 `setPreventClose(true)` + `onWindowClose`
  → `await flush()` → 再真正关闭。
- **在关窗拦截上线之前，禁止删除现有的 1.2s 防抖保存**（`_scheduleViewStateSave`）：
  它是兜底，救过真实数据。等拦截做好后，防抖可以降为"崩溃兜底"或彻底删除。
- 允许的例外写法：在 AGENTS §3 里注明"唯一的例外是阅读位置的防抖兜底，原因是关窗不可靠"。

---

## D03 · 先交方案，再动代码；方案必须 **push 到仓库**，不能只放本地

- 本地写好的方案（T05 方案与审查清单）请**推到分支**（`refactor/epub-pages`）并开 PR，
  哪怕只是 docs；用户要在 GitHub 上直接看，而不是看截图。
- 在此之前**不要改阅读器代码**。
- 方案里必须包含：
  1. 真值定义（每书一条 ReadingState：page / 页内锚点 / zoomSpec）；
  2. 唯一写入入口与"观察值 vs 真值"的仲裁；
  3. 几何变化的投影计算（纯函数，多视图共用）；
  4. 迁移步骤（每步可独立验证、可回滚）；
  5. Windows 验证矩阵（哪些操作、期望什么现象、看哪行日志）。

---

## D04 · 你的环境（macOS）

- 本机**没有 Flutter SDK** ⇒ 现在跑不了 analyze/test。两条路：
  1. 装：`brew install --cocoapods` 后 `brew install --cask flutter`，或官网下载解压后把 `flutter/bin` 加进 PATH，
     然后 `flutter --version` 自检；
  2. 装不了就**明确声明"未运行任何检查"**，PR 里写清"待 Windows 验证"，不要写成"已验证"。
- 你**不能**构建/运行这个 Windows 应用，也不能做真机点击验证（见 `docs/MACOS-NOTES.md`）。
- 你的仓库副本落后了：同步到最新的 `main`（当前 `63a0fed`，含 `docs/LOOKUP-PROVIDERS.md`、
  `.gitattributes`、`ai/DECISIONS.md`）再动手。

---

## D05 · 词典策略：不内置词库，支持用户导入第三方词典

- 内置只做三类：**在线来源**（有道 suggest 查词 / Google 翻译，免费免 key）、
  **本机应用桥接**（欧路 URL Scheme / GoldenDict / 豆包·元宝 剪贴板回读）、
  **用户导入的本地词典**（用户自己放词库，我们不打包，避免体积）。
- 本地词典先支持 **StarDict**（开放、解析简单），MDX/MDD 后续。
- 所有来源走同一个 `LookupProvider` 接口：换引擎不改 UI。
- 悬停取词只是 UI，真正干活的是 provider。


## D06 · 2026-12-26 主线、职责与恢复

阅读器主线由 lead 管理。旧主窗口只读答疑；翻译/OCR 窗口独立开发并交付增量，不能写阅读器主线。合并前看 ai/TASKS.md T11–T13，主线不覆盖独立窗口。保留主线分页与按键策略，未验收的功能不能按源码存在报完成。

- 本地历史：aa5bb44 后接 773f907（主工作树 R104）、55b9f88（EPUB）、762b77d（三线合并）。独立翻译副本增量起点 650f17cd9e42a42ee655ce814a0917a87151ec25，OCR 915469fe74bac03dd618c67a752f85a434d0a385。不要从旧 main 直接开新功能。
- 恢复：用 Git LFS 检出 SuperShook/notecraft-ocr 的 integration/20261226 到空目录，确认上述 OCR 版本，git lfs fsck；在其下 reader/ 检出 SuperShook/notecraft-reader 的 integration/20261226。两个仓库独立，OCR 仓不要把 reader/ 加入暂存。可改用并列工作树，条件是 reader/app 的 ../../flutter_ocr 与 ../../third_party 可解析。
- 私有离线恢复件 docs/prototypes/windows-x64-engine-243fd89-ort.zip SHA256 0dd47414484df6234670fc935a762a5b300ad02e64c0d86fc30673f61f6f08b8，限 Windows x64 指定引擎；取其中 DirectML.dll、onnxruntime.dll、onnxruntime.lib 放到 OCR 根下 third_party/onnxruntime_dml/lib。不要装到系统。Flutter DLL 仅用于恢复匹配的已验证 AOT 组合，不能盲换 stock 包；新 AOT 用 docs/prototypes/flutter-font-unload-runbook.md 的固定 engine/Skia 重新准备本地引擎。未验证升级版或 Android；不公开分发二进制、样书或模型。
- reader/app 中用 Flutter 3.50.2，先 pub get，再 test --no-pub --exclude-tags live test，隔离 Release 入口 lib/hybrid_main.dart。构建先确认安装目标在构建目录。切勿把旧工具脚本的全局杀进程当操作指令。正式安装、旧副本、已安装 SDK 均不改。
