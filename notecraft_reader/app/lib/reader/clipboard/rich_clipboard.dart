// 富文本剪贴板：把一段带格式的内容写成 `HTML Format`（CF_HTML）到 Windows 剪贴板。
//
// 用户 2026-11-27：「复制粘贴这里直接用 win32 或者系统剪贴板不就好了？我们图片
// 不也是走的这个吗？」—— 对。本仓读图走的就是 win32 FFI（`_readClipboardImageDirect`
// 用 CF_DIB），写侧是同一套 API 的镜像。
//
// **为什么 Flutter 的 Clipboard 不够**：`ClipboardData` 只有 `text` 一个字段，
// 写进去只有 CF_UNICODETEXT ⟹ 粘到 Word 里是一串纯字符。要「粘过去还带颜色/
// 字号/上下标」，必须自己写 `HTML Format`。
//
// 两个格式同时写：CF_HTML 给支持富文本的程序，CF_UNICODETEXT 给记事本这类。
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io' show Platform;
import 'dart:typed_data' show Uint8List;

import '../../app/log.dart';

import 'package:ffi/ffi.dart' show calloc;
import 'package:win32/win32.dart'
    show
        CF_UNICODETEXT,
        CloseClipboard,
        EmptyClipboard,
        GMEM_MOVEABLE,
        GlobalAlloc,
        GlobalLock,
        GlobalUnlock,
        OpenClipboard,
        RegisterClipboardFormat,
        SetClipboardData,
        TEXT;

/// CF_HTML 的头部模板（偏移量用固定宽度占位，算完再回填）。
const String _kCfHtmlHeader = 'Version:0.9\r\n'
    'StartHTML:0000000105\r\n'
    'EndHTML:0000000000\r\n'
    'StartFragment:0000000000\r\n'
    'EndFragment:0000000000\r\n';

/// 把 [fragmentHtml] 包成合法的 CF_HTML 文档（含正确的四段偏移）。
///
/// 偏移是 **UTF-8 字节偏移**，不是字符下标 —— 中文一个字符占 3 字节，
/// 用 `String.length` 算会整体错位，粘出来就是一堆乱码或截断。
String buildCfHtml(String fragmentHtml) {
  final String head = '<html><body><!--StartFragment-->';
  final String tail = '<!--EndFragment--></body></html>';
  // 头部长度固定（105 字节）：先用占位头算出各段位置，再回填。
  final int headerLen = utf8.encode(_kCfHtmlHeader).length;
  final int startHtml = headerLen;
  final int startFragment = startHtml + utf8.encode(head).length;
  final int endFragment = startFragment + utf8.encode(fragmentHtml).length;
  final int endHtml = endFragment + utf8.encode(tail).length;
  String pad(int v) => v.toString().padLeft(10, '0');
  return 'Version:0.9\r\n'
      'StartHTML:' + pad(startHtml) + '\r\n'
      'EndHTML:' + pad(endHtml) + '\r\n'
      'StartFragment:' + pad(startFragment) + '\r\n'
      'EndFragment:' + pad(endFragment) + '\r\n' +
      head +
      fragmentHtml +
      tail;
}

/// 把纯文本转成最小 HTML（换行变 `<br>`，HTML 特殊字符转义）。
String plainToFragmentHtml(String text) {
  final String esc = text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
  return esc.replaceAll('\n', '<br>');
}

/// 写剪贴板。成功返回 true。
///
/// `fragmentHtml` 是**片段**（不含 `<html>`/`<body>`，由本函数补）；
/// `plain` 是同一内容的纯文本形态，用于 `CF_UNICODETEXT`。
///
/// 非 Windows 平台直接返回 false（本仓只发布 Windows）。
bool writeRichClipboard({required String fragmentHtml, required String plain}) {
  if (!Platform.isWindows) return false;
  final int htmlFmt = _registerHtmlFormat();
  if (htmlFmt == 0) return false;
  if (OpenClipboard(NULL_POINTER) == 0) {
    Log.instance.warn('clip', 'RICH-CLIP open-fail（剪贴板被别的程序占用？）');
    return false;
  }
  try {
    EmptyClipboard();
    // **HTML Format 必须是 UTF-8 字节流，不能按 UTF-16 写**。
    //
    // 第一版的致命错误：`_putText` 一律按 UTF-16 写，剪贴板里的 CF_HTML 于是
    // 每字符后跟一个 0x00。Word / OneNote 按 UTF-8 解码时读到第一个 `V`
    //（`Version:0.9` 的首字母）就当字符串结束，整个 HTML 变成空壳，于是退回
    // 纯文本。实测剪贴板内容 `len=1`，只有 `V`。
    //
    // CF_UNICODETEXT 相反，必须是 UTF-16 —— 两个格式的编码本来就不同。
    _putAnsi(htmlFmt, buildCfHtml(fragmentHtml));
    _putWide(CF_UNICODETEXT, plain);
    // 探针：剪贴板写入是「静默失败」最典型的地方（OpenClipboard 被别的
    // 程序占用就什么都不发生，返回值却看不出来）。
    Log.instance.info('clip',
        'RICH-CLIP ok fmt=' + htmlFmt.toString() +
            ' html=' + fragmentHtml.length.toString() +
            ' plain=' + plain.length.toString());
    return true;
  } finally {
    CloseClipboard();
  }
}

const int NULL_POINTER = 0;

int _htmlFormat = -1;

int _registerHtmlFormat() {
  if (_htmlFormat > 0) return _htmlFormat;
  // `TEXT()` 是 win32 包提供的「转 UTF-16 字面量」助手，省掉手工分配。
  _htmlFormat = RegisterClipboardFormat(TEXT('HTML Format'));
  return _htmlFormat;
}

/// 按 UTF-8 字节写入（CF_HTML 专用）。
void _putAnsi(int format, String text) {
  final Uint8List bytes = Uint8List.fromList(utf8.encode(text));
  final ffi.Pointer<ffi.NativeType> h = GlobalAlloc(GMEM_MOVEABLE, bytes.length);
  if (h.address == 0) return;
  final ffi.Pointer<ffi.Uint8> dst = GlobalLock(h).cast<ffi.Uint8>();
  dst.asTypedList(bytes.length).setAll(0, bytes);
  GlobalUnlock(h);
  SetClipboardData(format, h.address);
}

/// 按 UTF-16 写入（CF_UNICODETEXT 专用）。
void _putWide(int format, String text) {
  final ffi.Pointer<ffi.Uint16> wide =
      calloc<ffi.Uint16>(text.length + 1);
  for (int i = 0; i < text.length; i++) {
    wide[i] = text.codeUnitAt(i);
  }
  wide[text.length] = 0;
  final int bytes = (text.length + 1) * 2;
  final ffi.Pointer<ffi.NativeType> h = GlobalAlloc(GMEM_MOVEABLE, bytes);
  if (h.address == 0) {
    calloc.free(wide);
    return;
  }
  final ffi.Pointer<ffi.Uint8> dst = GlobalLock(h).cast<ffi.Uint8>();
  dst.asTypedList(bytes).setAll(0, wide.cast<ffi.Uint8>().asTypedList(bytes));
  GlobalUnlock(h);
  SetClipboardData(format, h.address);
  calloc.free(wide);
}