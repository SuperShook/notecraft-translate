// 阅读器页资源 + 书的定位方式。
//
// 同一份 `reader.html` 在两种宿主下的「地址」不同：
//   - 桌面（Windows / WebView2）：资源藏在 `assets/web/` 里，而 WebView2 的
//     **虚拟域名映射要的是一个真实文件夹** —— 所以运行时要落一次盘，页面
//     再从一个 https 虚拟域名去 fetch（`file://` 是拿不到安全上下文的，
//     ES module 与 Range API 都会被挡）。
//   - web（iframe）：`flutter build web` 会把 `app/web/` 原样发布到站点根，
//     资源本来就是一个可 fetch 的 URL，书的 asset 也在 `assets/assets/...`，
//     于是这一支什么都不用解、什么都不用落盘。
//
// 所以这套东西必须是条件导入的：`dart:io` 在 web 上编不过。

import 'dart:typed_data';
import 'web_assets_stub.dart'
    if (dart.library.io) 'web_assets_io.dart'
    if (dart.library.js_interop) 'web_assets_web.dart' as impl;

/// 阅读器页面地址（宿主加载它）。
///
/// 桌面是虚拟域名下的绝对地址；web 是相对站点根的路径。用 [Uri.base] 解析，
/// 因为 web 版可能被部署在子路径下（`--base-href`）。
Uri readerEntryUri() => impl.readerEntryUri();

/// 桌面要给 WebView 映射的虚拟域名；web 不需要，返回 null。
String? readerHostName() => impl.readerHostName();

/// 把页面能 fetch 到的「这本书」的地址准备好，并返回它。
///
/// 桌面：把 asset 字节落到资源目录里，返回虚拟域名下的地址。
/// web：返回站点根下的 asset 地址（`assets/assets/books/…`）。
Future<String> stageBookAsset(String assetPath, String fileName) =>
    impl.stageBookAsset(assetPath, fileName);

/// 桌面需要：资源目录（给虚拟域名映射用）。web 返回 null。
Future<String?> readerAssetFolder() => impl.readerAssetFolder();

/// 用户从本地挑的那本书（字节已经在内存里）。
///
/// 桌面：落到资源目录下、返回虚拟域名地址，书页自己 fetch —— 8 MB 的书
/// base64 之后 11 MB，塞进 WebView2 的消息通道很危险。
/// web：没有可 fetch 的地址，返回 null，调用方改走 `open(bytes:)`。
Future<String?> stageBookBytes(Uint8List bytes, String fileName) =>
    impl.stageBookBytes(bytes, fileName);
