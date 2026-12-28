# 外部应用桥接（Bridge）：词典 / AI 对话 / 自定义命令

> 用户要求（2026-11-13）：先做桥接；能不能桥到豆包、元宝这类 AI 应用，
> 单开一个对话问它，然后自动把回答复制回我们软件里显示。
> 本文写清楚**哪条路稳、哪条路能做但脆**，以及先做什么。

---

## 一、桥接要解决的问题

选中一段文字 → 交给"外部能力" → 结果回到我们的阅读器里显示。

外部能力分三类：

| 类别 | 例子 | 结果怎么拿回来 |
|---|---|---|
| **词典类** | 欧路词典、GoldenDict、灵格斯 | 不一定要拿回来（用户在那边的窗口看） |
| **AI 对话类** | 豆包、元宝、ChatGPT 桌面版 | 需要"回读"：把答案文本抓回来显示 |
| **自定义命令** | 用户自己写的脚本/程序 | 看脚本输出 |

---

## 二、四种桥接方式（按稳定性排序）

### 方式 1：URL Scheme（最稳，零维护）

```csharp
eudic://dict/<word>            // 欧路词典官方支持
```

```dart
Process.run('cmd', ['/c', 'start', '', 'eudic://dict/$word']);
```

优点：不碰账号、不碰 UI、不怕改版。缺点：只有提供 scheme 的应用能用。

### 方式 2：命令行启动（稳）

```dart
Process.run('goldendict.exe', [word]);
```

用户自己在设置里填命令模板（`%s` 占位），我们只负责拼参数并启动。

### 方式 3：剪贴板 + 激活窗口（AI 应用现实里唯一好用的半自动方案）

豆包、元宝这类**没有公开的"带参数提问"URL scheme**，所以现实做法是：

```
① 我们把问题写进系统剪贴板
② 激活目标窗口（按窗口标题/进程名找，Win32 SetForegroundWindow）
③ 用户按 Ctrl+V + Enter（粘贴发送）
④ 用户按我们的"取回"快捷键 → 我们向该窗口发 Ctrl+A、Ctrl+C
   → 读剪贴板 → 解析 → 显示在我们的面板里
```

这是**半自动**：中间按一下回车。稳定、不依赖客户端内部结构，先做这个。

### 方式 4：UI Automation 全自动（能做，但脆）

Windows 有 UI Automation COM 接口，可以通过一个 PowerShell/.NET 辅助进程：
找窗口 → 找输入框 → 写入文本 → 点"发送" → 轮询读取回答区文本。

- 可行性：**可以**（豆包/元宝的桌面客户端都是 Chromium 壳或原生控件，UIA 能看到文本节点）；
- 代价：每次客户端改版都可能失效；需要写 ~300 行 C#/PowerShell 辅助程序；跨不同应用要各写一份适配；
- 结论：作为**实验特性**放到最后，不要作为主路径。

### 方式 5（不推荐）：内嵌 WebView 登录后注入 JS

技术上最"全自动"，但等于抓别人网页、并且要用户在我们这里登录 AI 账号 —— 风险最高，**不做**。

---

## 三、AI 对话回读的关键设计

用户要的是：**问一句 → 答案自动回到我们软件里**。

拆成两步，可以分别做好：

```
BridgeTarget { 
  id, name,
  mode: urlScheme | command | clipboard,
  template: 命令模板 or scheme,
  windowHint: '豆包' | '元宝' | 'ChatGPT',   // 激活哪个窗口
  readBack: bool,                             // 是否支持取回答案
}
```

**取回答案的两种实现**：

1. **剪贴板回读**（先做）：`Ctrl+A, Ctrl+C` → 读剪贴板 → 文本。
   - 优点：任何应用都能用；缺点：需要用户切到那个窗口按一次提交。
2. **UIAutomation 回读**（后做）：直接读文本节点，不用抢焦点。

**解析**：AI 回答常常带 Markdown / 代码块 / 引用，我们只做最小清洗（去掉多余空行、保留代码块），
然后以一个"卡片"显示在阅读器右侧（或浮窗），**不自动改写笔记**。

---

## 四、抽象接口（换实现不改 UI）

```dart
enum BridgeMode { urlScheme, command, clipboard }

class BridgeTarget {
  final String id;          // 'eudic' / 'doubao' / 'custom'
  final String name;
  final BridgeMode mode;
  final String template;    // '%s' 由文本替换
  final String? windowHint;
  final bool supportsReadBack;
}

abstract class BridgeRunner {
  Future<BridgeResult> invoke(BridgeTarget target, String text);
  Future<String?> readBack(BridgeTarget target);
}
```

- `invoke`：拼参数 → 启动进程 / 写剪贴板 / 激活窗口；
- `readBack`：剪贴板回读或 UIA 回读；
- 全部失败 → `BridgeResult.failure(reason)`，**不抛异常、不弹错误框**，只提示"没取到内容"。

**可测试性**：进程启动与剪贴板读写都通过注入的函数完成，
单测里用假实现，**测试不启动任何真实进程、不碰系统剪贴板**。

---

## 五、预置目标（开箱可用）

| id | 名称 | 模式 | 模板 | 能回读 |
|---|---|---|---|---|
| `eudic` | 欧路词典 | urlScheme | `eudic://dict/%s` | ❌ |
| `goldendict` | GoldenDict | command | `goldendict.exe "%s"` | ❌ |
| `doubao` | 豆包 | clipboard | — | ✅（剪贴板） |
| `yuanbao` | 元宝 | clipboard | — | ✅（剪贴板） |
| `chatgpt` | ChatGPT 桌面版 | clipboard | — | ✅（剪贴板） |
| `custom` | 自定义 | command | 用户填 | 可选 |

> 词典类不需要回读（用户看那边的窗口）；AI 类才需要回读。

---

## 六、实现顺序

1. **`BridgeTarget` + `ExternalBridge`（urlScheme / command / clipboard invoke）** ← 现在做；
2. **剪贴板回读 + 结果卡片**（宿主接入等 GPT 的重构合并后）；
3. **预置目标 + 设置界面**（用户可改模板、选窗口）；
4. **UIAutomation 全自动**（实验特性，单独评估）。

## 七、风险与合规

- AI 应用由**用户自己登录**，我们不保存任何账号/cookie；
- 不回读时不上传任何内容到第三方以外的地址；
- 剪贴板是系统级共享：发送前提示"已复制到剪贴板"，避免覆盖用户内容而不告知；
- UIA 全自动属于"操作他人软件"，可能违反某些客户端的用户协议 —— 默认关闭，需用户显式开启。
