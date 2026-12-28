# 重构安全网（Oracle）与基线

> 建立于 2026-12-02。**动任何大改之前先读这一页**，改完按这里的四层逐一验。

## 为什么需要它

用户原话：「没有辅助工具或者 Oracle 我是不敢做的。」
本仓库逻辑断言有 7,345 条，但**界面没有 Oracle**；而重构（尤其搬 widget / 搬画笔）
最怕的正是「画出来的东西悄悄变了」。

仓库既有决定：**不做 pixel golden**（见 `test/epub_render_snapshot_test.dart` 开头，
理由：基准图在不同机器/字体上不稳定）。这条保留。

## 四层安全网

| 层 | 是什么 | 怎么用 |
|---|---|---|
| ① 分析器 | `flutter analyze`。Dart 静态分析就是搬类/改签名/漏 import 的第一道 Oracle | 每批必须 **0 error** |
| ② 移动检测 | `git diff -M --stat` 识别「文件被移动/复制」 | 纯移动批次：相似度 ≥ 90%、净行数变化 ≈ 0；否则说明"顺手改了东西" |
| ③ 全量测试 | `flutter test`（344 个文件） | 失败集合必须与下面基线**完全一致** |
| ④ 绘制指令 golden | `test/refactor_draw_oracle_test.dart` | 录 Canvas 调用序列（方法+矩形+颜色+线宽+顺序），与字体无关；基准在 `test/oracle/*.ops.json` |

## 基线（2026-12-02 全量跑）

```
+2258 -3
```

**已知失败 3 条（与重构无关，属既有问题，不要"顺手修"）**：

1. `capture_grip_claim_test.dart` — 选字层的 `_claims` 必须先问 `anyGripAt`（源码级守卫）
2. `img_viewer_ink_test.dart` — 涂鸦层与手势互斥 / 点图外空白关闭也回传
3. `invert_bw_wiring_test.dart` — 宿主：两处挂载都传 `invertBW: _dark`

> 判据：重构后**仍然只有这 3 条红**。多一条 = 回归；少一条 = 有人顺手修了别的（要单独确认）。

## 绘制指令 golden 怎么更新

基准文件：`app/test/oracle/*.ops.json`（当前 6 份：高亮普通/选中、下划线、波浪、真抓手、幽灵抓手）。

- 正常情况：**不要更新**。红了先回退那次改动。
- 确实有意改了绘制行为：删掉对应 `.ops.json` 重跑该测试即重新生成，并在提交信息里写明「绘制行为变更」。
- 新增被保护的面：在 `refactor_draw_oracle_test.dart` 里加一条 `_record` + `_compareOrCreate`。

## 检查点

```
0a4c789  tag: refactor-checkpoint-20261202   （git stash create 生成，未动工作树）
```

任何一批重构出问题：`git checkout 0a4c789 -- <文件>` 或 `git stash apply 0a4c789` 取回。

## 切分口径（用户 2026-12-02 定）

判据不是「哪个简单」，而是「**哪条缝将来要暴露给第三方插件**」。所以顺序是
③ 屏幕区域 → ② 功能域 → ① 分层，**每一步都要顺带把一条将来的插件接口定下来**，
而不是单纯把文件搬小。
