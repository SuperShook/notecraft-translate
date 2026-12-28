# 输入设备策略（鼠标 / 手指 / 笔）：设计与依据

> 2026-12-02 建立。回答一个问题：**这三类设备的判定该怎么管，才不会越改越乱。**
> 所有结论都有一手出处（Flutter SDK / Flutter 引擎 / 已有调研文档）。

## 1. 问题是什么

点浮窗外是否关闭、能不能落墨、捏合能不能缩放、拖页归谁……这些都要区分设备。
现状是：**同一件事在 8 个文件里各写一遍字面量**，共约 30 处比较。

后果（真实发生过）：
- 我按 Windows 语义读代码，把「笔按下时」误读成「笔工具开着」，结论全错；
- 触控板（trackpad）是独立类型，官方默认不让它触发缩放，我们却以为是 bug；
- 没人说得清「手指到底能做什么」，因为答案散在 30 处。

## 2. 一手事实：三个平台各自怎么上报设备

### Windows（引擎 `shell/platform/windows/flutter_window.cc`）

```cpp
// 传统鼠标消息：靠 GetMessageExtraInfo() 的签名位区分触摸与笔
constexpr LPARAM kTouchOrPenSignature = 0xFF515700;
constexpr LPARAM kTouchSignature = kTouchOrPenSignature | 0x80;
// WM_POINTER 路径：
case PT_TOUCH:    Touch;
case PT_PEN:      is_inverted ? InvertedStylus : Stylus;   // PEN_FLAG_INVERTED
case PT_MOUSE:    Mouse;
case PT_TOUCHPAD: Trackpad;                                // 触控板独立类型
```

### Android（引擎 `AndroidTouchProcessor.java:566-582`）

```java
case TOOL_TYPE_FINGER:  PointerDeviceKind.TOUCH;
case TOOL_TYPE_STYLUS:  PointerDeviceKind.STYLUS;
case TOOL_TYPE_MOUSE:   PointerDeviceKind.MOUSE;
case TOOL_TYPE_ERASER:  PointerDeviceKind.INVERTED_STYLUS;
default:                PointerDeviceKind.UNKNOWN;   // TOOL_TYPE_UNKNOWN 可达
```
压力：`packet.putDouble(event.getPressure(i))` + `pressureMin/Max`（:404-416）。

### iOS（引擎 `FlutterViewController.mm:1097-1111`）

```objc
UITouchTypeDirect / Indirect → Touch
UITouchTypeStylus           → Stylus      // 没有橡皮端类型
UITouchTypeIndirectPointer  → Mouse       // 触控板在 iOS 上就是 mouse
```

### 汇总

| | Windows | Android | iOS |
|---|---|---|---|
| touch | ✅ | ✅ | ✅ |
| stylus / invertedStylus | ✅ / ✅ | ✅ / ✅ | ✅ / ❌ |
| mouse | ✅ | ✅ | ✅（含触控板） |
| **trackpad（独立类型）** | ✅ | ❌ | ❌ |
| unknown | 仅无障碍合成 | ✅ 可达 | ❌ |
| 手指压感 | ❌ 恒 1.0 | ⚠ 有（实测 0..255），无人依赖 | ⚠ 一般 1.0 |

## 3. 我们的分层：两条正交的轴

```
轴 A（行为）：工具 = 选择 / 笔 / 橡皮        → 已有唯一判据 pagedPointerRouting(tool)
轴 B（准入）：设备 = 能不能落墨 / 能不能触发手势 → 本次收敛到 pointer_policy.dart
```

**指针最终归哪一层（文本 / 链接 / 批注 / 图 / 手柄 / 编辑 / 拖动）不由设备决定**，
而由固定层序决定（见 §5）。设备只回答两件事：能不能落墨、能不能触发某个手势。

## 4. 12 个真实概念（全部已归类）

| # | 概念 | 归属 | 依据 |
|---|---|---|---|
| 1 | 报不报压感 | 表 | 只对笔（§2、BookxNote 不用压感） |
| 2 | 精确指针（容差小） | 表 | SDK `computeHitSlop` |
| 3 | 是不是笔（含橡皮端） | 表 | §2 三平台映射 |
| 4 | 是不是橡皮端 | 表 `kPenDevices` + 谓词 | Windows `PEN_FLAG_INVERTED` |
| 5 | 能不能开始多指捏合 | 层（手势识别器） | 现状只认 touch（目标见 §6） |
| 6 | 纸内要不要让给拖页 | 产品决定 | 手指纸内也拖；鼠标/笔让给选字 |
| 7 | 滚轮 / 触控板滚动归谁 | 框架 | SDK `trackpadScrollCausesScale=false` |
| 8 | 能不能落墨 | 表 | 工具轴 + 设备名单 |
| 9 | 笔按下时剥掉合成鼠标 | 层（笔状态机） | Windows 引擎签名位导致 |
| 10 | 中键平移 | 表（buttons） | 按**按钮**分，不按设备 |
| 11 | 文本选择手柄能否被拖动 | 层（手势） | SDK `text_selection.dart:1292` 同款 |
| 12 | 悬停归谁 | 表 | SDK `mouse_tracker.dart:302`：mouse / stylus |

## 5. 借自成熟系统（本仓库已调研，见 `docs/EVAL-craft-libs.md`）

| 来源 | 做法 | 对我们的意义 |
|---|---|---|
| **PdfCraft** `ui-egui/src/canvas/page_cursor.rs:44` | 9 层命中优先级：`ToolArea < Text < Link < Comment < Field < Placed < Handle < Editor < Drag` | 「点归谁」是**一次层判定**，不看设备 |
| **PdfCraft** `canvas/selection.rs` | 选区自管（`Span::Run{anchor,head}` + `line_rects()`），手柄自绘 | 与今天修 PDF 手柄的方向一致 |
| **PdfCraft** `panes.rs` | 文档/编辑/撤销 = 会话级；滚动/缩放/选区 = 视图级 | 双书互串页号的解法 |
| **BookxNote**（`docs/BOOKXNOTE-SPEC.md:555`） | **连笔压感都不用**（反汇编里只调 `pos()`，从不调 `pressure()`） | 压感是可选项，不是必需项 |

共同点：**成熟系统的设备判据极少**（只有「能不能落墨」），其余全交给层序。

## 6. 未决事项（必须真机，不能靠读码）

| # | 问题 | 为什么本机定不了 | 怎么验 |
|---|---|---|---|
| 1 | 手指长按在 Windows 触屏先给 `touch` 还是 `unknown` | 本机无触屏 | Surface Pro 7 |
| 2 | palm rejection（手掌误触）阈值 | 硬件相关 | Surface + 笔 |
| 3 | 笔悬停（proximity）是否上报 | 需 Windows Ink 设备 | Surface + 笔 |
| 4 | 是否支持触控板缩放（`trackpadScrollCausesScale`） | **产品决定** | 你拍板 |
| 5 | `unknown` 走归一化还是 1.0 | 现有墨层走归一化，表写 false | 迁移时单独验证 |

Android 侧已确认：本机测试机（LG G820N / Android 12）**无笔**，触摸屏有
`ABS_MT_PRESSURE 0..255`、无 `ABS_MT_TOOL_TYPE` ⟹ 只能验手指路径。

## 7. 迁移计划（30 处 → 表）

1. 表已落地：`app/lib/reader/paged/pointer_policy.dart`（每条注出处）；
2. 契约测试已落地：`app/test/pointer_policy_test.dart`（6 条，设备类型可合成，不需真机）；
3. 逐个把 30 处字面量改为查表，每改一处跑对应测试；
4. 最后加**源码守卫测试**：除本表外出现设备比较即失败 —— 把纪律变成编译期约束。

## 8. Surface Pro 7 验证清单（做便携 dev build 时用这张表）

| 动作 | 期望日志 | 判据 |
|---|---|---|
| 推进系统单页 PDF，点一条跳页的笔记 | `SETNATIVE-DONE` 有、`REFEED-AFTER-LAYOUT` 出现 | 手柄与选中态同出 |
| 用笔点空白处 | 无 `IMGDlg-dismiss`（图窗）/ 不关闭浮注 | 笔不触发关闭 |
| 用手指点空白处 | 关闭 | 手指触发关闭 |
| 用笔在正文写字（工具=笔） | `[ink] commit`，`kind=stylus` | 笔可落墨 |
| 用笔在正文点字（工具=选择） | 选中文字，不落墨 | 工具轴优先于设备 |
| 用手指捏合 | 缩放变化，无 `commit` | 手指多指 |
| 用笔尾橡皮 | `kind=invertedStylus` | 橡皮端识别 |