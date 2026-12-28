# 协作规矩（提 PR 前读一遍）

## 分支

- `main` 只接受 PR；不要直推（免费私有库 GitHub 不给强制保护，靠自觉 + reviewers）。
- 每人：`feat/xxx`、`fix/xxx`，短命分支，一天内合并。

## PR 三条硬要求

1. `cd app && flutter analyze` 无 error；
2. `cd app && flutter test` 全绿；
3. 动了阅读器（`app/lib/reader/**`、`app/lib/hybrid_main.dart`）→
   `docs/READER-BUG-LEDGER.md` 追加 `Rxx`，写清**为什么**，不只写"改了哪里"。

模板已经放在 `.github/pull_request_template.md`，提 PR 时自动带上。

## AI / 人交接（必须留痕）

每次提交：

1. commit message 加一行 `AI: <agent-name>`；
2. 在 `ai/LEDGER.md` **末尾追加**一条（只追加，不改历史）；
3. 要交接就开 `ai/TASKS.md` 的卡（`Txx`），写清输入/动作/验收/依赖。

接手顺序：`ai/TASKS.md`（自己名下或未认领）→ `ai/LEDGER.md` 最后 5 条 → 再动手。

## 提交信息格式

```
<type>(<scope>): <一句话结论>

为什么：<台账 Rxx / 用户原话>
怎么验证的：<命令或日志行>
AI: <agent-name>
```

`type`：feat / fix / refactor / docs / test / chore。

## 不要做的事

- 不要 `git add app/build`、不要提交 `*.log`、不要提交 token；
- 不要 `flutter clean`（重编十几分钟）；
- 不要 `--force` 推 `main`。
