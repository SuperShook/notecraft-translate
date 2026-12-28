# notecraft · 阅读器（阅读引擎 + 批注）

Windows 桌面阅读器。EPUB（自研分页引擎）与 PDF（pdfrx），支持双书并排、拆分视图、
压感墨迹、高亮/下划线/波浪标记、笔记树、截图与插页图片、每本书独立的阅读位置记忆。

> 本仓库**只包含阅读器**。软件主体（书架/工作区外壳）在另一个仓库。

## 构建

```powershell
cd app
flutter pub get
flutter build windows --release -t lib/hybrid_main.dart
```

产物：`app/build/windows/x64/runner/Release/notecraft.exe`
（判据：阅读器 `data/app.so` 约 11 MB；软件主体约 8.6 MB，走错入口一眼就能看出来。）

## 测试

```powershell
cd app
flutter analyze
flutter test
```

## 目录

```
app/lib/                源码（入口 hybrid_main.dart）
  reader/paged/         EPUB 分页舞台、墨层、标记层、选择层
  reader/epub/          页内位置换算（唯一实现）
  reader/hybrid/        阅读器外壳与桥
  reader/history/       全局撤销栈
  legacy/               旧引擎（仅 EPUB 连续流还在用）
app/test/               测试（含源码守卫）
app/vendor/             vendored pdfrx 及其补丁
app/assets/             字体与示例书（测试用）
ai/                     AI 交接协议与日志（见 ai/PROTOCOL.md）
docs/                   台账、设计、审查、路线图
tools/                  构建与验证脚本
```

## 协作规矩（先读这两份）

1. **`AGENTS.md`** —— 本仓库硬约束（入口、构建、判据、撤销栈边界、提问纪律）。
2. **`ai/PROTOCOL.md`** —— AI/人交接留痕：每次提交 `AI: <名字>` + `ai/LEDGER.md` 一条；
   要交接就开 `ai/TASKS.md` 的卡。接手时先看 TASKS，再看 LEDGER 最后 5 条。

改阅读器（`app/lib/reader/**`、`app/lib/hybrid_main.dart`）必须同时追加一条
`docs/READER-BUG-LEDGER.md` 的 `Rxx`：写清**为什么**，不只写"改了哪里"。

## 文档入口

见 `docs/INDEX.md`。
