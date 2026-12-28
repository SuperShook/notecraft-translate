# GitHub 提交与推送规范（所有窗口 / 所有 AI 统一用这份）

> 定规矩的人：用户（2026-11-14）
> 适用仓库：`https://github.com/SuperShook/notecraft-reader`（私有）
> 目的：**多个窗口、多个 AI 同时往一个仓库提交，格式必须完全一致**，否则
> 冲突、丢代码、追不到责任人。这份文档就是唯一标准，其他窗口照抄即可。
>
> 与 `ai/PROTOCOL.md` 的关系：**那份管"交接信息写什么"，这份管"git 怎么操作"**。
> 两份都要遵守，不冲突。

---

## 0. 一分钟版（照做就不会错）

```bash
# 1) 开工前：确认在正确的分支、且是最新
git rev-parse --abbrev-ref HEAD      # 打印当前分支，别猜
git fetch origin && git status -sb

# 2) 改完先自检（三项缺一不可）
cd app && flutter analyze --no-fatal-warnings --no-fatal-infos lib test
flutter test
flutter build windows --release -t lib/hybrid_main.dart    # 产物 data/app.so ≈ 11 MB

# 3) 提交（格式见 §3，必须带 AI 署名与台账）
git add -A
git commit -F REQ_COMMIT_MSG.txt && rm -f REQ_COMMIT_MSG.txt

# 4) 推送（显式写分支名，永远不要 `git push` 裸命令）
git push origin <你的分支>

# 5) 合并到 main（只在验收通过后，且用 --no-ff）
git checkout main && git fetch origin && git merge --no-ff origin/<你的分支>
git push origin main
```

---

## 1. 分支模型

| 分支 | 用途 | 谁能推 |
|---|---|---|
| `main` | 唯一可交付分支。用户实际构建/使用的是它 | 任何人，但**只在验收通过后** |
| `feat/<topic>` | 一个功能一条分支，可长期并存 | 分支所有者 |
| `fix/<topic>` | 一个 bug 一条分支 | 分支所有者 |
| `archive/*` | 历史归档，**只读，不许再提交** | 无人 |

**硬规则**：

1. **开工前先 `git rev-parse --abbrev-ref HEAD`**，确认自己在哪条分支上。
   （多 worktree 时分支名是仓库级的：在 A worktree 建的分支，B 里也能切到。）
2. **不要在别人的分支上提交**。要改就在自己的 `feat/` 上，或用 worktree。
3. `main` 上**只做合并提交**，不直接写功能代码。

---

## 2. 什么该提交、什么不许提交

### ✅ 必须提交

- `app/lib/**`、`app/test/**`、`docs/**`、`ai/**`、`.github/**`
- 配置：`pubspec.yaml`、`analysis_options.yaml`、`app/windows/**`（构建工程）
- 新增依赖时**连 `pubspec.lock` 一起提交**

### ❌ 不许提交（看到就说明 `.gitignore` 漏了）

| 东西 | 原因 |
|---|---|
| `app/build/**` | 构建产物，几百 MB，且每次构建都变 |
| `app/.dart_tool/**` | 本地缓存 |
| `**/logs/**`、`*.log` | 运行日志（含路径/隐私） |
| `app/assets/books/*.pdf`、`*.epub` 等**版权书** | 不能进仓库 |
| `captures/`、`images/`（用户截图与插图） | 用户数据 |
| `*.exe`、`*.dll`、`*.so` | 二进制 |
| 任何 `*.bak` / `*.orig` / `REQ_*.txt` 临时文件 | 临时垃圾 |

**提交前自查一句**：`git status --short` 里有没有上面这些；有就 `git rm --cached -r <路径>` 并补 `.gitignore`。

### 行尾（`.gitattributes` 已定，别改）

```
* text=auto eol=lf      # 仓库统一 LF，Windows 检出也是 LF
*.bat/*.cmd/*.ps1 eol=crlf
*.png/*.jpg binary
```

⟹ **不要手动改行尾**，也不要在 PR 里包含“整文件换行符”的 diff。

---

## 3. commit message 格式（强制）

```
<type>(<scope>): <一句话结论，不超过 60 字>

AI: <agent-name>

<正文：为什么这么改 / 关键取舍，每行不超过 100 字>

验证：<真实跑过的命令 + 结果，例：analyze 0 error；annotation 相关 38 条测试全过；app.so 11.14 MB>
```

**type 只允许这几个**：`feat` / `fix` / `refactor` / `perf` / `docs` / `test` / `chore` / `style` / `build` / `ci` / `revert`

**scope 用目录名或模块名**：`notes`、`translate`、`assistant`、`reader`、`pdf`、`epub`、`a11y`、`bridge`、`ci`、`docs`

**硬规则**：

1. **第一行是结论不是过程**：`fix(notes): 批注框贴纸边定位` ✅ ；`update code` ❌
2. **`AI: <agent-name>` 必须单独一行**，名字与 `ai/LEDGER.md` 里一致（例：`AI: deepseek-harness`、`AI: claude-code`、`AI: gpt`）
3. **一个提交只做一件事**。一个语义改动 = 一个提交；不要“顺手重构”。
4. **正文必须写"为什么"**。只写"改了哪里"等于没写（下一个 AI 会重复犯错）。
5. **验证必须是真的**。没跑就写“未验证”，**不许编**。

### 示例（可复制）

```
fix(notes): 批注框贴到纸边而不是窗口边缘

AI: deepseek-harness

上一版按"舞台宽 - 栏宽"算 x，纸比舞台窄时框会跑到笔记栏那条带（用户截图）。
改成以纸矩形为基准：右侧 = 纸右缘 + 8，左侧 = 纸左缘 - 栏宽 - 8，
再夹进 [6, 舞台宽 - 栏宽 - 6]；纸还没量到（首帧）退回舞台边缘。

验证：annotationRailX 5 条测试全过；相关 38 条全过；analyze 0 error；构建 exit 0，app.so 11.14 MB。
```

---

## 4. 每次提交必须同步更新 `ai/LEDGER.md`

**只许追加，不许改历史**。格式见 `ai/PROTOCOL.md`（`### L<n> · 时间 · agent · commit`）。

摘要模板：

```markdown
### L<n> · <YYYY-MM-DD HH:MM> · <agent-name> · <commit 短 hash>
- **范围**：改了哪些文件
- **做了什么**：一句话结论
- **为什么**：用户原话或 bug 编号（Rxx）
- **怎么验证的**：命令/日志/测试名（没验证写"未验证"）
- **坑**：下次别再踩的
- **交给下一个 AI**：Txx 或"无交接"
- **未决问题**：需要人拍板的
```

**为什么强制**：`git log` 只回答“改了什么”，回答不了“为什么”和“接下来干什么”。

---

## 5. 推送（最危险的环节，规则最严）

1. **永远显式写分支**：`git push origin feat/xxx`。
   **禁止**裸 `git push`（可能推到 main，也可能推到别人的分支）。
2. **禁止 `--force` / `--force-with-lease`**，除非你确认那是**自己刚推上去、没人拉过**的分支。
3. **推送前先 `git fetch origin`**，落后就先 `git merge origin/<分支>`（不要 rebase 已推送的提交）。
4. **推送后必须回读**：
   ```bash
   git log --oneline -1 origin/<分支>     # 确认远端就是你以为的那个提交
   ```
   这一步不是形式 —— 曾经漏了 `git push origin feat/dict`，`main` 的合并变成
   “Already up to date”，构建产物里根本没有修复，却以为已经交付了。
5. **发现推错**：立刻 `git revert <hash>` 并推送，**不要改写历史**。

---

## 6. 合并到 main

```bash
git checkout main
git fetch origin
git merge --no-ff origin/<分支> -m "merge <分支>: <一句话>"
# 若 ai/LEDGER.md 冲突：两边条目**并集**（按 L 编号排序），不许丢弃任何一边
git push origin main
```

**硬规则**：

1. **`--no-ff` 必带**：保留合并点，历史里看得出“这批改动是一起进来的”。
2. **合并前必须验收通过**（见 §7）。
3. **`ai/LEDGER.md` 冲突用并集**：这是个只追加的文件，冲突几乎必然发生；
   删掉任何一条都是丢历史。
4. **合并后重编一次**：合并可能带来语义冲突（代码不冲突但行为冲突），
   构建通过才算合并完成。

---

## 7. 验收门禁（合并前必须全绿）

| 门禁 | 命令 | 通过标准 |
|---|---|---|
| 静态检查 | `cd app && flutter analyze --no-fatal-warnings --no-fatal-infos lib test` | **0 error** |
| 单元测试 | `flutter test` | 全过 |
| 构建 | `flutter build windows --release -t lib/hybrid_main.dart` | exit 0 |
| 入口正确性 | 看 `app/build/windows/x64/runner/Release/data/app.so` | **≈ 11 MB**（阅读器）；8.6 MB 是软件主体，说明走错入口 |
| 真机 | 启动 exe 并看 `logs/notecraft.log` | 无 `EXCEPTION` / `RenderFlex overflowed` / `Failed assertion` |

> `-t lib/hybrid_main.dart` **不能省**。本仓库只产出阅读器，入口永远是它。

### 7.1 构建产物可能没被安装（2026-11-14 实测的坑）

`flutter build windows` 的 CMake 安装步骤会拿 **`build/windows/app.so`** 去覆盖
`build/windows/x64/runner/Release/data/app.so`。这个中间副本**不一定会刷新** ——
实测出现过「Dart 已重编（`.dart_tool/flutter_build/*/app.so` mtime 是新的），
但 Release 里那份还是旧的」，表现是**改了代码、跑起来没变化**。

**每次构建后必须核一句**：

```bash
ls -l --time-style=+%H:%M:%S build/windows/x64/runner/Release/data/app.so
# mtime 必须是刚才；如果还是旧的，手动补齐：
cp -f .dart_tool/flutter_build/*/app.so build/windows/x64/runner/Release/data/app.so
```

**教训**：不要用「构建 exit 0」当交付证据，要用**产物 mtime** 当证据。
（另外：本仓库多次构建的 `app.so` 字节数可能完全相同，所以**字节数不能用来判断是否重编**。）

---

## 8. 冲突处理速查

| 文件 | 处理方式 |
|---|---|
| `ai/LEDGER.md` | **并集**：两边条目都留，按 `L<n>` 排序 |
| `app/lib/hybrid_main.dart` | 手工合，**合完立刻 analyze + 构建**（这是最大的文件，最容易合出语法错） |
| `pubspec.lock` | 以一边为准，然后 `flutter pub get` 重新生成 |
| 其他 | 优先保留**语义更新**的那边，并在 commit 正文里写明取舍 |

---

## 9. 提交前自查清单（打印出来贴墙上）

- [ ] `git rev-parse --abbrev-ref HEAD` 确认分支
- [ ] `git status --short` 里没有 build/、logs/、书、截图
- [ ] `flutter analyze` **0 error**
- [ ] `flutter test` 全过
- [ ] 构建 exit 0，`app.so` ≈ 11 MB
- [ ] commit 第一行是结论，带 `AI: <name>` 行
- [ ] `ai/LEDGER.md` 已追加一条
- [ ] `git push origin <分支>`（显式分支名）
- [ ] `git log --oneline -1 origin/<分支>` 回读确认

---

## 10. 给"其他窗口"的最短提示（可直接复制给对方）

> 你在这个仓库提交代码，必须遵守 `docs/GIT-STANDARD.md`：
> 1) 在自己 `feat/<topic>` 分支上工作，开工前 `git rev-parse --abbrev-ref HEAD`；
> 2) commit 第一行是结论（`type(scope): ...`），第二段必须有 `AI: <你的名字>`，正文写"为什么"，最后一行写"验证：真实命令+结果"；
> 3) 同一个提交追加 `ai/LEDGER.md` 一条（只追加，不改历史）；
> 4) 不提交 build/、logs/、书籍、截图；
> 5) `git push origin <你的分支>`（显式分支名、不许 force），推完 `git log -1 origin/<分支>` 回读；
> 6) 合并用 `--no-ff`，合并后重编一次并 `flutter analyze` 0 error。
