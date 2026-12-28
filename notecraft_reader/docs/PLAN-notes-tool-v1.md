# 计划 · 笔记工具第一轮（笔记栏能写 / 能查 / 能存盘 + 笔迹持久化）

> 写于 2026-10-21。上一轮交接点：阅读框架已稳定（`docs/HANDOFF-paged-epub.md`）。
> 本文件是这一轮的**计划与决策记录**，由调度会话维护；实现会话只读不改。

---

## 0. 基线（当场跑过，不是引用文档）

| 项 | 结果 | 命令 |
|---|---|---|
| `flutter test` | **927 全过**，rc=0 | 后台 + `*> 日志` |
| `flutter analyze lib` | **No issues found** | 同上 |

⚠ 环境：沙箱在坏的时候 `dart analyze` 会死在 `ProcessException: 拒绝访问`
（它要 spawn `dartaotruntime` + analysis server）。跑不通先看是不是这个问题，
别改代码。

---

## 1. 用户裁定（2026-10-21，这一轮的边界）

| # | 问题 | 裁定 |
|---|---|---|
| Q1 | 先做哪条线 | **A：先做厚现有笔记栏**（能写、能查、能存盘）；proto 那条链的引擎接缝 S1/S2/S4 本轮不动 |
| Q2 | 笔记存哪 | **SharedPreferences**，照 `lib/proto/proto_store.dart` 的形状（含读坏备份） |
| Q3 | 验收环境 | 授权跑真基线（已跑：927 全过） |
| Q4 | 笔迹 | **一起做，含持久化** |
| R2 | 「能写」形态 | **纯文本正文 + 右侧详情面板编辑** |
| R2 | 「能查」范围 | **笔记 + 书正文**（要建全文索引） |
| R2 | 笔迹落盘粒度 | **按「书 + 页」，一个 key 一本** |

---

## 2. 现状（读代码核实，不是猜）

| 事实 | 位置 |
|---|---|
| 笔记模型 `NotesNote`/`NotesTree` 住在 6400 行的宿主里 | `hybrid_main.dart:152-470` |
| **没有正文字段**，只有 `label`（摘录原文截断） | `NotesNote` 构造参数表 |
| `NotesTree.toJson/fromJson` 写好了，**一个调用者都没有** | `:375-414` |
| 关窗口即丢：`_notes = NotesTree.empty` 之后没有任何 File/Prefs 调用 | `:1263` |
| 搜索是假的：`onSearch: () => _snack('只查笔记还没做')` | `:4018` |
| `app/lib/notes_tree.dart` 是 export 兼容层，**全仓零 importer**（死文件） | grep 结果 |
| 笔迹 `InkController` 只有 push/undo/erase/clear/reset，**没有「整批替换」** | `reader/ink/ink_layer.dart:33-166` |
| `Stroke` 是 sealed（FreehandStroke / ShapeStroke），**没有任何序列化** | `reader/tools/ink_model.dart:197-313` |
| 书正文可取：`BookSource.pageCount` + `Future<String> textAt(page)` | `engines/book_model.dart:128-148` |
| 局部文件的书 key 恒为 `'@local'` —— **不同文件会撞同一棵树** | `hybrid_main.dart:577` |

---

## 3. 决定（我定的，附理由）

### 3.1 把笔记模型搬出宿主，新文件 `lib/reader/notes/notes_model.dart`
理由：正文字段、持久化、搜索三件事都要改模型。留在 6400 行宿主里，
任何并行工作都会在同一段文本上互相踩。
`app/lib/notes_tree.dart` 改为 re-export 新文件（它没有 importer，风险为零）。

### 3.2 存储键按书隔离，且**局部文件不能都用 `@local`**
`notesBookKeyOf(DemoBook)`：
- 内置书 → `book.key`（`fogg` / `countries` / `epub3` / `mixed`）
- 局部文件 → `local:<fileName>:<byteLength>`

理由：现在 `DemoBook.local()` 把 key 写死成 `'@local'`，两本不同的书会共用一份
笔记和墨迹 —— 这是**会丢用户数据**的那类 bug，趁落盘前修掉。

### 3.3 键名与清洗
| 用途 | key |
|---|---|
| 一本书的笔记树 | `notecraft.notes.v1.<safe(bookKey)>` |
| 笔记库 index（跨书清单，暂时只写不读） | `notecraft.notes.v1.index` |
| 一本书的全部墨迹 | `notecraft.ink.v1.<safe(bookKey)>` |

`safe()`：只留 `[A-Za-z0-9_-]`，其余换成 `_`（SharedPreferences 的 key 带 `.` 会串味，
归档的 `annotation_store.dart` 踩过）。读坏 → 原文备份到 `<key>.broken`，返回空，**绝不覆盖**。

### 3.4 墨迹 JSON：`{ "pages": { "3": [stroke...] } }`
`stroke = { "t": tool.name, "k": "free"|"shape", "pg": page, "pn": pane,
"c": colorARGB?, "w": width?, "pts": [[x,y,pressure?]...] }`
- `color` 只在显式覆盖时写（跟随主题的笔迹不写死色，否则切主题不变色 —— 上一轮刚修的 bug）
- `pressures` 与 `points` 等长才写；不等长或缺失一律按 null（绘制走老路，逐像素不变）
- 坐标存**窗格局部坐标**（现状契约），不在这里归一化 —— 归一化等 S3/落库那条线

### 3.5 `InkController` 加一个 `hydrate(List<Stroke>)`
语义：整批替换当前墨迹，**清空两套撤销栈**（打开一本书时不该能撤销到「载入」）。
必须和 `clear()`（可撤销的编辑）语义分开写清楚。

### 3.6 搜索索引：按页建，懒加载，可中断
`BookSearchIndex`：`pageCount` + `textAt` → 逐页缓存小写文本 → 子串命中 → `(page, snippet)`。
不引入新依赖（pubspec 不许动）。已排到的页先出结果，不阻塞 UI。

---

## 4. 任务拆分与文件归属（**谁也不能越界改别人的文件**）

| 任务 | 归属文件 | 依赖 |
|---|---|---|
| **W1** 抽模型 + 加 `body` | `lib/reader/notes/notes_model.dart`(新)、`lib/notes_tree.dart`、`hybrid_main.dart`（只删模型那一段 + 加 import） | — |
| **W2** 笔记持久化 | `lib/reader/notes/notes_store.dart`(新) + `test/notes_store_test.dart`(新) | W1 的模型 API |
| **W3** 全文搜索索引 | `lib/reader/notes/book_search.dart`(新) + `test/book_search_test.dart`(新) | 只依赖 `BookSource` 接口 |
| **W4** 墨迹序列化 + 落盘 | `lib/reader/ink/ink_store.dart`(新)、`reader/tools/ink_model.dart`(只加 codec)、`reader/ink/ink_layer.dart`(只加 `hydrate`) + 测试 | — |
| **W5** 宿主接线（**串行，最后**） | `hybrid_main.dart` | W1–W4 全部落地 |

W1–W4 文件互不重叠，可并行。W5 独占宿主，必须等。

---

## 5. W5 要接的线（给实现者的清单，不是实现方案）

1. **正文**：`NotesNote.body`；笔记栏底部/右侧详情面板（`TextField`，多行，失焦 + 防抖保存）
2. **落盘**：`_boot()` 里按书读；`_notes` 每次变更后防抖写（**不要每帧写**）
3. **搜索**：`onSearch` 接真界面 —— tab 分「笔记」/「书正文」，点结果跳页（复用 `_setEpubPage`）
4. **墨迹**：`_boot()` 里按书 `_ink.hydrate(...)`；落笔/擦除/撤销后防抖写回
5. **书身份**：改用 `notesBookKeyOf`（`@local` 那条必须换）

---

## 6. 验收（我这边的，不是子代理自报）

- `flutter analyze lib` 干净
- `flutter test` 全绿，且**新增测试逐条能反向验证**（把实现退回去必须变红）
- 关键行为我用真程序验：写一条笔记 → 关窗口 → 重开还在；画一笔 → 重开还在；
  换书 → 不串
- 部署：`robocopy ... /E`（**永不 /MIR**）+ 核对 `data\app.so` 的 SHA256

---

## 7. 已知坑（写进每份任务书）

1. `flutter test` / `build` **不能前台管道捕获** —— 会挂死。必须后台 + `*> 日志` 再读。
2. **不要 `flutter clean`**（删掉已恢复的 NuGet 包，构建直接坏）。
3. `ops_*edit` 保留 mtime → Flutter 增量构建会 no-op，改完要 touch 文件。
4. **不要用 `Set-Content` 改 .dart**（会把 LF 写坏）。
5. 部署后核对 `data\app.so` SHA256，否则用户开的还是旧版。
6. 不新增 pubspec 依赖。
7. 新类**必须留注释**（用户明确要求：debug 时好排查）。
---

## 8. 执行记录与两处被接受的收紧（2026-10-21，调度方）

### 8.1 W1–W4 已落地并验收

| 任务 | 产物 | 我的独立验证 |
|---|---|---|
| W1 | `reader/notes/notes_model.dart`（452 行）、`notes_tree.dart` 改 re-export、宿主 -417 行 | 17 条测试绿；`paged_in_host_test.dart` 通过（宿主仍能编译） |
| W2 | `reader/notes/notes_store.dart`（267 行） | 11 条测试绿 |
| W3 | `reader/notes/book_search.dart`（277 行） | 8 条测试绿 |
| W4 | `reader/ink/ink_store.dart` + `InkCodec` + `InkController.hydrate` | 13 条 + 既有 ink 50 条绿 |

合并后全量：**976 全过**（927 + 49 新增）。

### 8.2 收紧一：存储键改成**单射编码**（采纳 W2，改本文件 §3.3 的写法）

原写法「非法字符一律换成 `_`」**会让 `a.b` 与 `a_b` 落到同一个键** —— 两本不同的书共用一份存档，
打开第二本就把第一本的笔记覆盖掉，而且不报错。
现在：`[A-Za-z0-9-]` 原样保留，**其余每个字符（含 `_` 自己）** 写成 `_` + 4 位十六进制码元。
输出字符集仍是 `[A-Za-z0-9_-]`，且可反解、不碰撞。另加保留字避让：清洗结果若正好是 `index`，
落成 `_index`（否则会覆盖跨书清单）。

### 8.3 收紧二：`InkHistory` 新增「基线区」，`hydrate` 靠它才不会变成可撤销编辑（采纳 W4）

任务书原本只允许「加 codec + 加 hydrate」。实测结论：`clear() + pushAll()` 做不到
「载入后 canUndo == false」；而把载入的墨塞进撤销栈底部更糟 —— 200 步上限会从栈底挤，
用户画够 200 笔后再打开这本书，**存进去的整本墨会消失**。

所以 `InkHistory` 加了 `_base`（0 或 1 步，永不参与撤销额度）+ `resetTo()`，
`strokes / strokeCount / clear / erase / restoreErased` 都认它；`_ErasedSlot` 加 `inBase`。
**无基线时所有既有路径逐条不变**（新分支全部以 `_base`/`inBase` 为前提），由既有
`ink_model_test.dart` + `ink_layer_test.dart` 50 条兜住。
---

## 9. 真程序验收（2026-10-21，调度方亲自跑，不是子代理自报）

产物：`flutter build windows --release -t lib/hybrid_main.dart` → robocopy `/E` 到
`H:\DSH workspace\demo\notecraft-demo`，`data\app.so` 与 `notecraft.exe` 的 SHA256
与构建产物**逐个相等**（否则用户开的还是旧版）。

存档位置（实测）：`%APPDATA%\com.notecraft\notecraft\shared_preferences.json`

| 验收项 | 怎么做的 | 结果 |
|---|---|---|
| 笔记正文能写 | 点笔记栏里「福格行为模型」那行 → 详情区出现输入框 → 输入 | 键 `flutter.notecraft.notes.v1.fogg` 出现，正文写在 `"b"` 字段里 |
| 关窗口再开还在 | 杀进程 → 重开 → 点同一行 → 继续输入 | 正文从 `a'b'c` 变成 `a'b'cz`（说明**先读回、再编辑、再存**） |
| 墨迹能存 | `NC_PEN=1` 起，模拟鼠标拖一笔 | 键 `flutter.notecraft.ink.v1.fogg` 出现，形状是 `{"v":1,"pages":{"29":[{"t":"pen","k":"free","pn":1,"pg":29,"pts":[[x,y,p]...]}]}}` |
| 墨迹重开后还在 | 重开 → 再画第二笔 | 该键从 **1 条变 2 条**（旧那条没被覆盖也没丢 ⟹ `hydrate` 真的载入了） |
| 换书不串 | `NC_BOOK=epub3 NC_PEN=1` 再画一笔 | `ink.v1.fogg` 仍是 2 条，新出现 `ink.v1.epub3` 1 条 |

**踩坑记录（下次别再花时间）**：模拟拖拽要让 Flutter 真的收到指针，必须
「先用 wincu 点一下目标窗口（它负责把窗口激活）→ 紧接着 SendInput 拖拽」。
单纯的 `SetCursorPos + mouse_event` 在窗口未激活时会被「第一次点击只激活」吃掉；
`PostMessage` 的鼠标消息 Flutter 直接不理。另外**没开 `NC_PEN=1` 时拖拽是选字，不是画笔**。

## 10. 这一轮**没做**的（写清楚，别当成已完成）

1. **详情区不是真正固定在面板底部**：外壳 `NotesPanel` 把 `child` 塞进 `SingleChildScrollView`（无界高度），
   `Expanded` 会抛。现在是「固定 170 高、跟着行列表一起滚」。要真固定必须改 `reader/shell/shell_chrome.dart`。
2. **笔记栏为空（只有空态）时看不到详情区** —— 同样是外壳只画空态、不渲染 child。
3. **正文命中的「跳到该处并高亮」只做到跳页**：`BookHit.startInPage` 已经带出来了，还没用于高亮。
4. **跨书清单 `NotesStore.writeIndex` 没接**：接口有、有测试，宿主没调用（本轮不要求）。
5. **连续流 / PDF 的墨（无 `page`）不进存档**：`pages` 分组只收有页号的笔迹。
6. **宿主 UI 没有自动化测试覆盖**：全仓没有测试 pump `HybridScreen`（initState 就要 WebView2 / pdfrx），
   详情区与搜索对话框只经过编译 + 复核 + 本节的真程序手验。
7. **笔迹参数 UI（交接文档 3.3 / 3.6）、tilt（3.5）、段落级笔记正文富文本**：仍然没做。
