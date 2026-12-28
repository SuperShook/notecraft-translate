# 文档总入口（唯一索引，别再到处放）

> 用户 2026-11-15：「以后把你的文档都收到一处。不要到处拉屎。」
> **规矩：新文档一律放本仓库 `docs/`；其他 worktree / 其他仓库的文档只许引用，不许再新建。**

## 0. 接手必读（按顺序）

| 顺序 | 文件 | 为什么 |
|---|---|---|
| 1 | `AGENTS.md` | 硬约束：台账、入口、构建、不确定先问、AI 交接留痕 |
| 2 | **`docs/BUGS.md`** | **全部 bug 的当前状态**（待修/待复现/进行中/已修）；发现即登记，修好即标注 |
| 3 | `docs/READER-BUG-LEDGER.md` | 每个修过的 bug 的「症状→根因→改法→验证→稳定 commit」+ §A 高频误改模式 |
| 4 | `docs/backlog/BACKLOG-7-ITEMS-20261113.md` | **真实待办 7 项**（老窗口逐条查实，含代码位置） |
| 5 | `ai/TASKS.md` | 任务板（T01–T09） |
| 6 | `ai/LEDGER.md` 最后 5 条 | 最近谁改了什么、为什么 |

## 1. 协作与流程

| 文件 | 内容 |
|---|---|
| `docs/GIT-STANDARD.md` | **提交/推送规范**（多窗口统一；含"构建产物可能没被安装"的坑） |
| `ai/PROTOCOL.md` | AI 交接协议（LEDGER 条目格式、任务卡格式） |
| `ai/TO-GPT-20261114.md` | 给 GPT 的任务书（含真实 backlog 与已修清单） |
| `ai/DECISIONS.md` | 已裁定事项（D01 位置属于书 …） |

## 2. 架构与设计

| 文件 | 内容 |
|---|---|
| `docs/EXP-ARCH.md` | **架构实验**（exp/arch 分支）：状态分层 + 9 层路由 + 单击语义 |
| `docs/DESIGN-annotation-box.md` | 页边气球批注（Balloons / Marginalia） |
| `docs/DESIGN-ai-assistant.md` | AI 助手做到什么程度 |
| `docs/EVAL-Deeptutor.md` | DeepTutor 评估（价值在设计不在代码） |
| `docs/EVAL-craft-libs.md` | **WordCraft / PdfCraft 评估**（能抄什么、不能抄什么） |
| `docs/ROADMAP-vs-readest.md` | 以 Readest 为对照的 20 项功能比对 |

## 3. 翻译 / 助手

| 文件 | 内容 |
|---|---|
| `docs/LOOKUP-PROVIDERS.md` | provider 清单与接入方式 |
| `docs/TRANSLATE-OPTIONS.md` | 翻译方案对比 |
| `docs/TRANSLATE-LESSONS-zotero.md` | 从 zotero-pdf-translate 学到的 |

## 4. 其他

| 文件 | 内容 |
|---|---|
| `docs/EXPORT.md` | 导出契约 |
| `docs/MACOS-NOTES.md` | macOS 侧限制（给 GPT） |
| `docs/BRIDGE-DESIGN.md` | 外部桥（urlScheme/剪贴板） |

## 5. 分支现状（2026-11-15）

| 分支 | 状态 | 处置 |
|---|---|---|
| `main` | 唯一交付分支 | — |
| `feat/dict` | ✅ 已全部并入 main | **可删** |
| `fix/ctrl-c-copy` | ✅ 已并入 | **可删** |
| `feat/a11y-semantics` | ✅ 已并入 | **可删** |
| `exp/arch` | 实验（只许改 `lib/exp/**`） | 保留，两周内给"能否搬回"结论 |
| `refactor/epub-pages` | GPT 的 PR 分支 | 合完即删 |
| `archive/merge-20261113` | 历史归档 | 只读，不删 |

## 6. 文档纪律（硬规则）

1. **一处**：新文档只放 `docs/`，并在本索引登记一行；
2. **不复制**：其他仓库的文档**引用路径**，不复制正文（唯一例外：`docs/backlog/` 下已注明来源的迁移件）；
3. **过期即删**：结论被取代的文档，在开头加「（已被 X 取代）」并移到 `docs/archive/`；
4. **代码里的"为什么"**：写在代码注释里，不另开文档（避免文档与代码脱节）。
