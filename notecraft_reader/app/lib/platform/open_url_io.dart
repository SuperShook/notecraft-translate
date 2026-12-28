// Notecraft · 打开外部链接（桌面实现）
import 'dart:io';

/// 交给系统默认浏览器打开 [url]。成功返回 true，失败返回 false（**不抛**）。
///
/// 只放行 http / https：地址来自用户粘贴的文本，别的协议（file:、自定义
/// handler）能把本机别的程序叫起来，一律拒绝 —— 打不开比乱开强。
Future<bool> openUrl(String url) async {
  final String u = url.trim();
  if (!u.startsWith('http://') && !u.startsWith('https://')) return false;
  try {
    if (Platform.isWindows) {
      // start 的第一个参数是窗口标题，给空串占位；URL 里的 & 由 Process 直接
      // 传参，不经过 shell 拼接，不会被解释成命令连接符。
      return (await Process.run('cmd', <String>['/c', 'start', '', u])).exitCode == 0;
    }
    if (Platform.isMacOS) {
      return (await Process.run('open', <String>[u])).exitCode == 0;
    }
    return (await Process.run('xdg-open', <String>[u])).exitCode == 0;
  } on ProcessException {
    return false;
  }
}
