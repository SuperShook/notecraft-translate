// 既不支持 `dart:io` 也不是 web 的平台上的占位（保持接口存在）。
//
// 目前没有这样的平台 —— 桌面/移动走 `web_assets_io.dart`，web 走
// `web_assets_web.dart`。留着它是为了让条件导入永远有东西可导，
// 加第三个宿主时不会因为缺文件而编译不过。

import 'dart:typed_data';


Uri readerEntryUri() => Uri.parse('about:blank');

String? readerHostName() => null;

Future<String> stageBookAsset(String assetPath, String fileName) async => '';

Future<String?> readerAssetFolder() async => null;

Future<String?> stageBookBytes(Uint8List bytes, String fileName) async => null;
