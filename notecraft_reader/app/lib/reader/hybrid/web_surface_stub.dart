// 不支持的平台上的占位实现（保持接口存在，好让条件导入总是有东西可导）。

import 'web_surface.dart';

WebSurface? createWebSurface() => null;

const bool webSurfaceSupported = false;

const String webSurfaceUnsupportedReason =
    '这个平台还没有接阅读器页的宿主：桌面走 WebView2，web 走 iframe。';

// 这里连表面都没有（createWebSurface() 返回 null），所以没有谁需要实现
// WebSurface.setPageScale —— 只有纹理合成的桌面宿主才有真实缩放。
