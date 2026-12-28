# 交接与多人协作上手指南（从"一个人做实验"变成"一个团队维护"）

> 用户 2026-11-13：「把我现在能用的代码梳理一遍，我要开私人 git 多人联合工作，我不会弄」。
> 本文只讲**能照着做**的步骤，以及哪条路坑少。

---

## 0. 先搞清楚：你的代码现在到底在哪（很多人第一步就错在这）

| 路径 | 是什么 | 状态 |
|---|---|---|
| `H:\DSH workspace\notecraft` | **主 git 仓库**（`.git` 112 MB） | 无 remote；HEAD **detached**；下面是 5 个 worktree |
| `H:\DSH workspace\notecraft-merge` | **阅读器的 worktree** = 用户实际用的 exe 的源码 | 分支 `merge/lab-capture`，`main` 指向它 |
| `H:\DSH workspace\wt-dwell-clean` / `wt-epubimg` / `wt-imgview2` … | 实验分支的其它 worktree | 都是历史试验 |

**结论**：现在的结构适合"一个人开分支狂试"，不适合团队。原因有两个：
1. 同一个仓库挂了 5 个 worktree，新人 clone 下来会懵（甚至 `flutter build` 指错目录）；
2. 大量实验性提交/分支混在历史里，review 成本高。

已跟踪文件 1243 个，最大的几个：字体 16.9 MB、示例 PDF 15.4 MB、示例 EPUB 8.4 MB、pdfium.wasm 5 MB。
GitHub 单文件上限 100 MB，**都能直接推**，不必须 LFS。

---

## 1. 推荐做法：开一个**干净的新私有仓库**，老仓库留作备份

**推荐 A（新仓库只放要协作的东西）**
- 进库：`app/lib`、`app/test`、`app/pubspec.*`、`app/vendor/pdfrx`、`tools/`、`docs/`、`AGENTS.md`、`.gitignore`、`README.md`
- 不进库：`app/build/`（466 MB 构建产物）、`_archive/`、`documents/` 里的过程稿
- 好处：新人 clone 小、`flutter analyze/test` 直接能跑；坏处：丢掉今天这些提交历史

**方案 B（直接把老仓库推上去）**
- 112 MB 历史 + 5 个 worktree 分支 + 几十个实验提交
- 好处：历史全在；坏处：新人一上来就被实验分支淹没，且容易误用旧分支

> 我的建议：**A 建新库 + 老目录原样保留**。真需要翻旧历史时，本地老仓库一直都在。

---

## 2. 在 GitHub 建私有库（网页版，不用装任何工具）

1. 浏览器登录 GitHub
2. 右上角 `+` → **New repository**
3. 填名字（例如 `notecraft-reader`）→ 选 **Private**
4. **不要**勾 "Add a README"（我们要推已有内容，勾了会冲突）
5. 点 **Create repository**，页面会给出地址：`https://github.com/<你的用户名>/notecraft-reader.git`

然后本地（新目录已准备好内容的情况下）：

```bash
cd 新的仓库目录
git init -b main
git remote add origin https://github.com/<用户名>/notecraft-reader.git
git add .
git commit -m "init: 阅读器可运行快照（EPUB/PDF，双书，墨迹，笔记）"
git push -u origin main
```

**认证怎么过**（第一次会让你输密码，GitHub 已不接受账号密码）：
- 最省事：装 **GitHub Desktop**（图形界面，登录一次，之后 push 一键完成）；
- 或者用 **PAT**：GitHub → Settings → Developer settings → Personal access tokens →
  Tokens(classic) → Generate new token → 勾 `repo` → 复制那串 token，
  在 push 提示密码时**粘贴 token**。

---

## 3. 制作"新仓库要放的内容"（复制命令）

在 PowerShell 里执行（把目标目录换成你要建库的位置）：

```powershell
$dst = 'H:\DSH workspace\notecraft-reader'
New-Item -ItemType Directory -Force $dst | Out-Null
$src = 'H:\DSH workspace\notecraft-merge'
robocopy "$src\app\lib"        "$dst\app\lib"        /E /NFL /NDL /NJH /NJS /NP
robocopy "$src\app\test"       "$dst\app\test"       /E /NFL /NDL /NJH /NJS /NP
robocopy "$src\app\vendor"     "$dst\app\vendor"     /E /NFL /NDL /NJH /NJS /NP
robocopy "$src\app\assets"     "$dst\app\assets"     /E /NFL /NDL /NJH /NJS /NP
robocopy "$src\docs"           "$dst\docs"           /E /NFL /NDL /NJH /NJS /NP
Copy-Item "$src\app\pubspec.yaml","$src\app\pubspec.lock" "$dst\app\"
Copy-Item "$src\AGENTS.md","$src\.gitignore" $dst
```

**注意**：`robocopy` 永远不要带 `/MIR`（会删目标里已有的东西）。

---

## 4. 推上去之前先做 4 个小整理（10 分钟，能省后面很多事）

1. **补 README.md**：3 行说清"这是什么、怎么构建、怎么测试"：
   ```
   flutter build windows --release -t lib/hybrid_main.dart
   flutter test
   ```
2. **确认 .gitignore** 至少含：`app/build/`、`.dart_tool/`、`*.log`、`app/.dart_tool/`
3. **建 docs/INDEX.md**：把 `READER-BUG-LEDGER.md`、`REVIEW-epub-bottom-up.md`、
   `ROADMAP-vs-readest.md` 列出来 —— 新同事第一周就看这三份。
4. **删掉过程稿**：`docs/LETTER-TO-GPT-*.md` 这类写给 AI 的求助信不用进库。

---

## 5. 三人协作的最小规矩（别一上来就搞复杂流程）

**分支**
- `main` 设为受保护：**只能通过 PR 合并**（Settings → Branches → Add rule）
- 每人：`feat/xxx`、`fix/xxx`，一天一合并到 main
- 谁都不直推 main

**PR 要求（写进 README 三行即可）**
1. `flutter analyze` 无 error
2. `flutter test` 全绿
3. 动阅读器（`app/lib/reader/**`、`hybrid_main.dart`）的，必须在 `docs/READER-BUG-LEDGER.md` 追加一条 `Rxx`

**分工建议（按"文件所有权"分，减少冲突）**

| 人 | 负责目录 | 说明 |
|---|---|---|
| A | `app/lib/reader/paged/**` + `app/lib/reader/epub/**` | 分页引擎、位置换算（bug 最集中） |
| B | `app/lib/hybrid_main.dart` 的 PDF/双书/界面部分 | PDF 集成、双书布局 |
| C | `docs/**`、`tools/**`、测试与 CI | 台账、回归脚本、构建 |

`hybrid_main.dart` 有 23010 行，两个人同时改必冲突 —— 所以 B 独占它，
A 只在 `reader/` 内改，C 不碰代码。

---

## 6. 可选但强烈建议：加一条 CI（免费）

`.github/workflows/ci.yml`：

```yaml
name: ci
on:
  pull_request:
  push:
    branches: [main]
jobs:
  analyze-test:
    runs-on: windows-latest
    defaults:
      run:
        working-directory: app
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
      - run: flutter pub get
      - run: flutter analyze --no-fatal-infos
      - run: flutter test
```

这样别人提 PR 时，GitHub 会自动跑 analyze/test，绿了才合并 —— 比口头约定可靠。

---

## 7. 现在"能用"和"不能用"的清单（给新同事的第一份交接）

### 能用的（可以放心在此基础上开发）
- **EPUB 分页阅读**：单页 / 单页连续 / 双页 / 双页连续；翻页、滚轮、缩放（Ctrl+滚轮）、导轨、目录
- **PDF 阅读**：pdfrx 原生渲染；页内位置记忆（`pdfDoc` 文档锚点）；翻页与缩放
- **双书模式**：左右两格各一本书；进/退双书**不改变页面比例与位置**（R37/R38/R39）
- **拆分视图**：同一本书左右/上下两格；格内再拆两栏（四视图）
- **墨迹**：压感笔迹、橡皮（判据 `pagedStrokeIsInvisible`）、撤销栈（全局栈 + 控件栈分离）
- **标记**：高亮 / 下划线 / 波浪，按书存盘；笔记树（增删改、改名、置顶、拖拽）
- **截图与插图**：框选入笔记、页内图片查看
- **选中与浮窗**：拖选文字（EPUB 自研 + PDF pdfrx）、`SelectionToolbar`
- **阅读状态**：每本书一条存档（页/页内锚点/缩放），滚动 1.2s 防抖落盘

### 已知有问题（新同事别踩）
- **EPUB 页内位置精度**：`epubAnchorY` 已进存档，但"重开是否精确到行"仍在收尾（R40/R41/R43 线上）
- **双书右格的选书**：目前自动取笔记本里另一本，**弹出的选书菜单还没做回来**（原菜单的模态遮罩会吞掉工具栏点击）
- **PDF >100% 进双书**：已按 pdfrx 原生"不动矩阵"，需更多组合验证
- **全文检索 / 词典 / 翻译**：只有笔记搜索；选中菜单里的"翻译"是占位（弹 `翻译还没接`）

### 不要碰的（历史包袱）
- `_archive/`、`documents/`：过程稿
- `app/lib/legacy/**`：旧引擎，仅 EPUB 连续流还在用
- 任何 `LETTER-TO-GPT-*.md`：写给 AI 的求助信，不是规范

---

## 8. 一句话总结

**开一个新的私有仓库、只放"源码 + 测试 + 文档 + 样例资产"，老目录保留做备份；
main 加保护，三人按目录分工，PR 必须过 analyze/test + 台账；CI 加一条 GitHub Actions。**
这样最省心，也最不容易在合并时互相打断。
