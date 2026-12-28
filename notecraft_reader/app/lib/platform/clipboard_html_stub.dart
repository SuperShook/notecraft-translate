// Notecraft · 读剪贴板里的 CF_HTML（网页版：没有这件事）
//
// 网页版没有 dart:ffi，浏览器剪贴板也拿不到 CF_HTML（只能拿到 text/html 字符串，
// 那条路以后要用 paste 事件再说）。恒返回 null，调用方自然会退回纯文本粘贴。
// API 形状与 clipboard_html_io.dart 完全一致。

class ClipboardHtml {
  ClipboardHtml._();

  /// 网页版：永远读不到 CF_HTML。
  static String? read() => null;
}
