// Notecraft · 粘贴用的剪贴板读取入口（**测试注入点**）
//
// 为什么要有这个文件：粘贴这条链在界面上是「点按钮 → 读系统剪贴板」，
// 一旦直连真剪贴板，测试就既写不了也读不了（还会把用户剪贴板里的东西换掉）。
// 所以把两个「读剪贴板」的动作提成文件级可替换的函数变量：
// 测试里赋值成假的，产品运行时保持默认值 —— 默认值就是原来那两行，行为一个字不变。
//
// 规矩：**产品代码任何地方都不许给这两个变量赋值**，只有测试可以。
// 界面层（demo/markup_editor.dart 的 _pasteRich）只调用、不设置。
import 'package:flutter/services.dart';

import 'clipboard_html.dart';

/// 读剪贴板里的 CF_HTML 片段；没有就返回 null（桌面 FFI / 网页恒 null）。
typedef HtmlClipboardReader = String? Function();

/// 读剪贴板里的纯文本；没有就返回 null。异步是因为 Flutter 的剪贴板通道是异步的。
typedef TextClipboardReader = Future<String?> Function();

/// 默认 = 真剪贴板里的 HTML Format。
HtmlClipboardReader htmlClipboardReader = ClipboardHtml.read;

/// 默认 = 真剪贴板里的纯文本（CF_UNICODETEXT）。
TextClipboardReader textClipboardReader = _readSystemPlainText;

Future<String?> _readSystemPlainText() async {
  final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
  return data?.text;
}
