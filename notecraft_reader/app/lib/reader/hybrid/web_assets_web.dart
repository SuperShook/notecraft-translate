// web 宿主的资源策略：**什么都不用准备**。
//
// `flutter build web` 会把 `app/web/` 原样发布到站点根（`reader.html` →
// `/reader.html`），书的 asset 也在站点里，所以这一支只需要老老实实把
// 地址拼出来即可 —— 不解盘、不落盘、不要虚拟域名。

import 'dart:typed_data';

/// web 上阅读器页就在站点根下（`app/web/reader.html` → `/reader.html`）。
///
/// 用 `Uri.base` 解析而不是写 `/reader.html`：web 版可能被部署在子路径下
/// （`flutter build web --base-href /notecraft/`），写死根路径会 404。
Uri readerEntryUri() => Uri.base.resolve('reader.html');

/// web 没有虚拟域名这回事（同源 iframe 直接跑）。
String? readerHostName() => null;

/// 书也走站点里的 asset 地址。
///
/// `flutter build web` 会把 pubspec 里登记的 `assets/books/` 发布到
/// `assets/assets/books/` —— 前缀里的第一个 `assets/` 是站点目录，第二个是
/// pubspec 里写的那个键，这是 Flutter 的固定布局。所以直接把 asset 键
/// （`assets/books/x.epub`）相对站点根解析就是对的。
Future<String> stageBookAsset(String assetPath, String fileName) async =>
    Uri.base.resolve(assetPath).toString();

/// web 不需要资源目录。
Future<String?> readerAssetFolder() async => null;

/// web 上没有「用户本地文件的可 fetch 地址」这回事：浏览器给的是内存里的
/// blob，落不了盘也拿不到 URL。返回 null，调用方改走 `open(bytes:)`
/// —— 那条路在 web 上是同进程的 postMessage，没有 WebView2 那种大小限制。

Future<String?> stageBookBytes(Uint8List bytes, String fileName) async => null;
