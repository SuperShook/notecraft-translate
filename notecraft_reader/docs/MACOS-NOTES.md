# 在 macOS 上协作的注意事项（给 GPT / Mac 上的同事）

本项目是 **Windows 桌面应用**（`windows/` 是唯一平台工程，依赖里有 `webview_flutter_windows`）。
因此 Mac 上能做和不能做的事必须分清，否则会得出错误结论。

## 能做的

| 事情 | 命令 | 说明 |
|---|---|---|
| 读/改 Dart 代码 | — | 全部源码都是纯 Dart/Flutter，跨平台可读可改 |
| 静态检查 | `cd app && flutter analyze --no-fatal-warnings --no-fatal-infos lib test` | **能用**，这是最快的回归网 |
| 单元/组件测试 | `cd app && flutter test` | **大部分能用**；见下方"预期失败" |
| 提交与 PR | `git push origin <分支>` | 流程与 Windows 完全一样 |

## 不能做的

1. **不能构建/运行这个应用**：`flutter build windows` 只在 Windows 上成立；Mac 上也没有 macOS 平台工程。
   ⟹ **任何"界面/交互"的结论，Mac 上都无法验证**。
2. 不能做真机点击验证。本项目大量 bug 属于"点击后位置跑了"，必须在 Windows 上用真鼠标点。

## 预期失败（不要当成你的 bug）

- 依赖里有 `webview_flutter_windows`（仅 Windows）：`flutter pub get` 可能告警或该插件在 Mac 上不可用；
- 测试里涉及平台通道（`window_manager`、`path_provider`、`webview`）的用例，在 Mac 上可能失败；
- `pdfrx` 相关测试需要 pdfium 原生库，Mac 上可能缺。

**处理方式**：跑 `flutter test`，把失败分成两类——
"平台导致" vs "我改坏了"；只对后者负责，并在 PR 里写明"以下用例在 Mac 上因平台失败"。

## 行尾

仓库已加 `.gitattributes`：统一存 LF。Mac 检出是 LF，Windows 也是 LF（脚本 .bat/.ps1 除外）。
如果你看到"整个文件都变了"的 diff，先 `git diff --stat` 确认是不是行尾问题，**不要提交这种 diff**。

## 路径

文档里出现 `H:\...` 的是 Windows 机器上的路径，Mac 上忽略即可；
仓库内相对路径（`app/lib/...`）两边一致。

## 验证分工（重要）

- GPT（Mac）：写代码 + 单测 + `flutter analyze`，**并在提交信息/PR 里注明"未在 Windows 上验证"**；
- 用户 / DeepSeek（Windows）：跑真机、看日志、做鼠标点击回归。
- 所以 GPT 的交付标准是：**逻辑正确 + 测试通过 + 明确的"待 Windows 验证点"清单**。

## 不要做的事

- 不要 `flutter clean`（Windows 侧重编十几分钟）；
- 不要改 `app/windows/**`（平台工程，Mac 上没法验证）；
- 不要为了让 Mac 上测试通过而删掉/跳过 Windows 专属逻辑。
