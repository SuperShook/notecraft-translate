# EPUB 上下标：Flutter 实现调查

日期：2026-11-27。调查记录，不修改生产实现。

## 结论
更好的低风险方案存在：只替换绘制用文本，保留逻辑 run 原文。常见映射如数字 2→²（U+00B2）和 2→₂（U+2082）。源与目标都是单个 BMP 字符时 UTF-16 长度仍为 1，能保住当前字符偏移。TextItem.runs / TextItem.text 仍应保存原始字符用于搜索、复制、锚点、自愈；只把 TextPainter 的显示 span 替换为 Unicode 上下标字形。

这适用于常见数字、部分运算符和部分拉丁字母；Unicode 没有完整的上下标字母集，未映射字符需要退回 OpenType 特性（字体支持时）或当前缩字号。它不是任意文本的通用基线偏移。

## Flutter API 事实

- FontFeature.superscripts()/subscripts() 请求当前字体的 OpenType 上/下标特性；若字体没有对应特性，不能保证视觉偏移。官方：[superscripts](https://api.flutter.dev/flutter/dart-ui/FontFeature/FontFeature.superscripts.html)、[subscripts](https://api.flutter.dev/flutter/dart-ui/FontFeature/FontFeature.subscripts.html)。
- TextStyle.textBaseline 指 span 与父 span / 行盒对齐的 baseline 类型，不是逐 run 的 shift。官方：[TextStyle.textBaseline](https://api.flutter.dev/flutter/painting/TextStyle/textBaseline.html)。
- WidgetSpan/PlaceholderSpan 会在 plainText 里以 U+FFFC 表示；一个多字符上标 run 换成一个 WidgetSpan 会改变索引长度。逐字符 placeholder 加映射还要自定义 placeholder 尺寸、绘制和 selection 映射，风险高。官方：[WidgetSpan](https://api.flutter.dev/flutter/widgets/WidgetSpan-class.html)、[InlineSpan.toPlainText](https://api.flutter.dev/flutter/painting/InlineSpan/toPlainText.html)。
- Unicode 只编码了部分上/下标字母；数字覆盖较好。官方：[Unicode 17 Core Specification, Chapter 22](https://unicode.org/versions/Unicode17.0.0/core-spec/chapter-22/)。

## 项目约束

项目用 TextRun/TextItem.text 的字符下标做块内锚点、片段投影和选择几何。当前 TextItem.text 来自 painter.plainText。显示替换后必须把 TextItem.text 改存原文，并验证替换前后的 UTF-16 code-unit 长度完全相等。

建议：仅映射单个 UTF-16 code unit 到单个 UTF-16 code unit；未知字符不拆不丢，回退 OpenType/缩字号；不使用 WidgetSpan。测试应覆盖显示 mc²/H₂O、逻辑文本仍为 mc2/H2O、长度相等、selection box 可取、切页后标记不丢。

## 已确认的既有 bug

真机日志曾显示 sup 解析成功但绘制层没有对应 run。单测定位为 _mergeAdjacent 的同样式比较漏了 sup/sub/colorArgb，导致相邻 run 合并并丢标记。此根因已修，由 test/epub_run_merge_test.dart 覆盖。剩下的只缩小不抬升，是字体 OpenType 支持问题，不是 run 再次丢失。