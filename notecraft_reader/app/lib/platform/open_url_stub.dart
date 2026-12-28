// Notecraft · 打开外部链接（网页版：不打开任何东西）
//
// 网页版没有「系统默认浏览器」可叫，也不该从页面里 popup 新窗口 —— 恒返回 false，
// 让调用方照常给出「打不开这个链接」的提示。API 形状与 open_url_io.dart 一致。

/// 网页版：永远打不开，恒返回 false。
Future<bool> openUrl(String url) async => false;
