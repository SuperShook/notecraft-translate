// Notecraft · 读剪贴板里的 CF_HTML（桌面实现，纯 dart:ffi）
//
// 为什么自己调 FFI 而不走 Flutter 平台通道：Flutter 的 Clipboard 只给得到
// CF_UNICODETEXT，浏览器复制过来的粗体/斜体/链接全在 CF_HTML 里。而 CF_HTML
// 是注册格式（RegisterClipboardFormatW 返回的 id 随会话变化，不能写死），
// 平台通道拿不到。OleGetClipboard 那套要多引 COM、还要改 app\windows\**，
// 代价不值 —— 见 design\DECISIONS-clipboard-v1.md（Q2/Q4 都有实测）。
//
// 三条实测约束（照 clip_probe 的取证写死在这里，别改成「看起来更顺」的写法）：
//   1) 本 SDK 的 dart:ffi 没有 Utf16 类型：LPCWSTR 用 Pointer<Uint16>；
//   2) 通用包装必须写成泛型 T _withClipboard<T>(T Function() body)；
//   3) 只有 HTML Format 的句柄确定是 HGLOBAL。**别的格式（CF_BITMAP 之类是 GDI
//      句柄）绝不能碰 GlobalSize** —— 实测会让进程 STATUS_HEAP_CORRUPTION 崩，
//      崩点还在之后的某次堆操作上，极难查。本文件只读 HTML Format，所以安全；
//      将来若有人在这里加「枚举所有格式」的代码，必须照 clip_probe 的
//      _gdiBackedFormats 跳过非 HGLOBAL 格式。
import 'dart:convert';
import 'dart:ffi';
import 'dart:io'; // sleep：剪贴板被别的进程占着时要等一下
import 'dart:typed_data';

/// 读剪贴板里的 HTML Format。读不到 / 剪贴板被占 / 任何 FFI 出错 → 一律 null，不抛。
class ClipboardHtml {
  ClipboardHtml._();

  /// 返回 CF_HTML 里**切好的 fragment HTML 串**（不是整坨带头部的字节）。
  /// 没有 HTML Format（记事本式来源）返回 null，调用方据此退回纯文本。
  static String? read() {
    try {
      final Uint8List? raw = _withClipboard(() => _readFormatLocked(_fmtHtml()));
      if (raw == null || raw.isEmpty) return null;
      return cfHtmlFragment(raw);
    } catch (_) {
      // 剪贴板是别的进程的东西，读它本来就可能失败：这里一句话都不往外抛。
      return null;
    }
  }
}

/// 把 CF_HTML 那一坨字节切成 HTML 串（头部偏移按**字节**、从第 0 字节算）。
///
/// 三层兜底（与 clip_probe 的 fragment() 一致）：
///   1) StartFragment / EndFragment；
///   2) 坏值就退到 StartHTML / EndHTML；
///   3) 头部整个不可用（老 WinForms 连头部都不写）→ 整坨当 HTML。
/// 公开出来是为了能拿真实样本字节直接测 —— 它不碰剪贴板，是纯函数。
String? cfHtmlFragment(Uint8List raw) {
  if (raw.isEmpty) return null;
  // 剪贴板里的长度可能带尾部 NUL 填充；头部偏移按「没有填充」的内容长度算，
  // 所以越界判断用去掉尾部 NUL 之后的长度。
  int len = raw.length;
  while (len > 0 && raw[len - 1] == 0) {
    len--;
  }
  if (len == 0) return null;

  final Map<String, int> f = _headerFields(raw);
  final int? sf = f['StartFragment'];
  final int? ef = f['EndFragment'];
  if (sf != null && ef != null && sf >= 0 && ef > sf && ef <= len) {
    return _decode(raw, sf, ef);
  }
  final int? sh = f['StartHTML'];
  final int? eh = f['EndHTML'];
  if (sh != null && eh != null && sh >= 0 && eh > sh && eh <= len) {
    return _decode(raw, sh, eh);
  }
  return _decode(raw, 0, len);
}

/// 头部字段表。头部是 ASCII，且一定在最前面：只看前 1KB，遇到第一个 '<' 就停。
Map<String, int> _headerFields(Uint8List raw) {
  final int cap = raw.length < 1024 ? raw.length : 1024;
  final String head = latin1.decode(Uint8List.sublistView(raw, 0, cap));
  final int lt = head.indexOf('<');
  final String text = lt >= 0 ? head.substring(0, lt) : head;
  final Map<String, int> out = <String, int>{};
  for (final String line in const LineSplitter().convert(text)) {
    final int c = line.indexOf(':');
    if (c <= 0) continue;
    final int? v = int.tryParse(line.substring(c + 1).trim());
    if (v != null) out[line.substring(0, c).trim()] = v;
  }
  return out;
}

String? _decode(Uint8List raw, int from, int to) {
  final Uint8List part = Uint8List.sublistView(raw, from, to);
  try {
    return utf8.decode(part);
  } on FormatException {
    // 老 WinForms(.NET Framework) 写的是系统 ANSI 代码页（本机 936），不是 UTF-8。
    // 用系统自己的转换表解，中文才不会变乱码；实在不行最后退回 allowMalformed。
    return _decodeAnsi(part) ?? utf8.decode(part, allowMalformed: true);
  }
}

// ── FFI ──────────────────────────────────────────────────────────────────────
final DynamicLibrary _user32 = DynamicLibrary.open('user32.dll');
final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');

/// dart:ffi 的核心库没有分配器，从 CRT 借一个（Windows 10+ 必有 ucrtbase）。
final DynamicLibrary _crt = () {
  for (final String name in <String>['ucrtbase.dll', 'msvcrt.dll']) {
    try {
      final DynamicLibrary d = DynamicLibrary.open(name);
      d.lookupFunction<Pointer<Void> Function(IntPtr), Pointer<Void> Function(int)>('malloc');
      return d;
    } catch (_) {}
  }
  throw StateError('找不到带 malloc 的 CRT');
}();

final Pointer<Void> Function(int) _malloc =
    _crt.lookupFunction<Pointer<Void> Function(IntPtr), Pointer<Void> Function(int)>('malloc');
final void Function(Pointer<Void>) _free = _crt
    .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free');

final int Function(int) _openClipboard =
    _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('OpenClipboard');
final int Function() _closeClipboard =
    _user32.lookupFunction<Int32 Function(), int Function()>('CloseClipboard');
final int Function(int) _getClipboardData =
    _user32.lookupFunction<IntPtr Function(Uint32), int Function(int)>('GetClipboardData');
final int Function(Pointer<Uint16>) _registerClipboardFormatW =
    _user32.lookupFunction<Uint32 Function(Pointer<Uint16>), int Function(Pointer<Uint16>)>(
        'RegisterClipboardFormatW');
final int Function(int) _globalSize =
    _kernel32.lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GlobalSize');
final Pointer<Void> Function(int) _globalLock =
    _kernel32.lookupFunction<Pointer<Void> Function(IntPtr), Pointer<Void> Function(int)>('GlobalLock');
final int Function(int) _globalUnlock =
    _kernel32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('GlobalUnlock');
final int Function(int, int, Pointer<Uint8>, int, Pointer<Uint16>, int) _multiByteToWideChar =
    _kernel32.lookupFunction<
        Int32 Function(Uint32, Uint32, Pointer<Uint8>, Int32, Pointer<Uint16>, Int32),
        int Function(int, int, Pointer<Uint8>, int, Pointer<Uint16>, int)>('MultiByteToWideChar');

/// 把 Dart 字符串拷进 C 堆（UTF-16，给 *W API 用）。调用方负责 _free。
Pointer<Uint16> _nativeWide(String s) {
  final int n = s.length;
  final Pointer<Uint16> p = _malloc((n + 1) * 2).cast<Uint16>();
  for (int i = 0; i < n; i++) {
    p[i] = s.codeUnitAt(i);
  }
  p[n] = 0;
  return p;
}

/// HTML Format 的注册 id：**随会话变化，不能写死**（实测 49265）。
int _fmtHtml() {
  final Pointer<Uint16> name = _nativeWide('HTML Format');
  try {
    return _registerClipboardFormatW(name);
  } finally {
    _free(name.cast<Void>());
  }
}

/// 打开剪贴板；别的进程占着是常态，重试 20 × 100ms。拿不到就抛（由 read() 吞掉）。
T _withClipboard<T>(T Function() body) {
  for (int i = 0; i < 20; i++) {
    if (_openClipboard(0) != 0) {
      try {
        return body();
      } finally {
        _closeClipboard();
      }
    }
    sleep(const Duration(milliseconds: 100));
  }
  throw StateError('OpenClipboard 失败（别的进程一直占着剪贴板）');
}

/// 读一个剪贴板格式的原始字节（HGLOBAL 全长，可能带尾部 NUL 填充）。剪贴板必须已打开。
Uint8List? _readFormatLocked(int fmt) {
  final int h = _getClipboardData(fmt);
  if (h == 0) return null;
  final int size = _globalSize(h);
  if (size <= 0) return null;
  final Pointer<Void> ptr = _globalLock(h);
  if (ptr == nullptr) return null;
  try {
    return Uint8List.fromList(ptr.cast<Uint8>().asTypedList(size));
  } finally {
    _globalUnlock(h);
  }
}

/// 用系统 ANSI 代码页（CP_ACP=0）解码；失败返回 null。
String? _decodeAnsi(Uint8List bytes) {
  if (bytes.isEmpty) return '';
  final Pointer<Uint8> src = _malloc(bytes.length).cast<Uint8>();
  if (src == nullptr) return null;
  try {
    src.asTypedList(bytes.length).setAll(0, bytes);
    final int need = _multiByteToWideChar(0, 0, src, bytes.length, nullptr, 0);
    if (need <= 0) return null;
    final Pointer<Uint16> dst = _malloc(need * 2).cast<Uint16>();
    if (dst == nullptr) return null;
    try {
      final int got = _multiByteToWideChar(0, 0, src, bytes.length, dst, need);
      if (got <= 0) return null;
      return String.fromCharCodes(dst.asTypedList(got));
    } finally {
      _free(dst.cast<Void>());
    }
  } finally {
    _free(src.cast<Void>());
  }
}
