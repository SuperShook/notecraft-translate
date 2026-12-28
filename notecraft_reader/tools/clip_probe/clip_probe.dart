// CF_HTML 剪贴板探针（纯 dart:ffi，不依赖 Flutter、不需要 pubspec、不建窗口）。
//
// 用途：Notecraft 要把「网页/Word 粘进来的富文本」升级到第二档模型（段落类型 +
// 段内粗体/斜体/链接），而 Flutter 的 Clipboard.getData 只有纯文本。这个探针直接
// 用 user32/kernel32 读 "HTML Format"（CF_HTML），回答三个问题：
//   1) 这台 Windows 的剪贴板里 CF_HTML 到底长什么样；
//   2) 纯 Dart + FFI 能不能读到它（能的话就不必写平台通道）；
//   3) 按 CF_HTML 规范切 fragment、把最小 HTML 解析成「段落 + 粗体/斜体/链接」的坑。
//
// 子命令（dart run tools\clip_probe\clip_probe.dart <cmd>）：
//   formats              列出剪贴板当前所有格式（CF_HTML 在不在、各多少字节）
//   dump    [--file f]   原样打印 CF_HTML 头部/字段/fragment（默认落盘到 _tmp）
//   parse   [--file f]   取 fragment 并解析成段落/粗体/斜体/链接（--file 可读 dump 的产物）
//   set     --html f     把 f 里的 HTML 包成合规 CF_HTML 写进剪贴板（自检偏移算法）
//   set     --text s     写纯文本（对照组：看纯文本来源有没有 CF_HTML）
//
// 只读写剪贴板，不碰任何产品代码。
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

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
final int Function(int) _emptyClipboard =
    _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('EmptyClipboard');
final int Function(int, int) _setClipboardData = _user32
    .lookupFunction<IntPtr Function(Uint32, IntPtr), int Function(int, int)>('SetClipboardData');
final int Function(int) _getClipboardData =
    _user32.lookupFunction<IntPtr Function(Uint32), int Function(int)>('GetClipboardData');
// 注意：本 SDK 的 dart:ffi 没有 Utf16 类型（实测 `Pointer<Utf16>` 报 non_type_as_type_argument），
// LPCWSTR 直接用 Pointer<Uint16>（ABI 完全相同）。
final int Function(Pointer<Uint16>) _registerClipboardFormatW =
    _user32.lookupFunction<Uint32 Function(Pointer<Uint16>), int Function(Pointer<Uint16>)>(
        'RegisterClipboardFormatW');
final int Function(int, Pointer<Uint16>, int) _getClipboardFormatNameW = _user32.lookupFunction<
    Int32 Function(Uint32, Pointer<Uint16>, Int32),
    int Function(int, Pointer<Uint16>, int)>('GetClipboardFormatNameW');
final int Function(int) _enumClipboardFormats =
    _user32.lookupFunction<Uint32 Function(Uint32), int Function(int)>('EnumClipboardFormats');

final int Function(int, int) _globalAlloc =
    _kernel32.lookupFunction<IntPtr Function(Uint32, IntPtr), int Function(int, int)>('GlobalAlloc');
final int Function(int) _globalFree =
    _kernel32.lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GlobalFree');
final Pointer<Void> Function(int) _globalLock =
    _kernel32.lookupFunction<Pointer<Void> Function(IntPtr), Pointer<Void> Function(int)>('GlobalLock');
final int Function(int) _globalUnlock =
    _kernel32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('GlobalUnlock');
final int Function(int) _globalSize =
    _kernel32.lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GlobalSize');

const int _cfUnicodeText = 13;
const int _gmemMoveable = 0x0002;

/// 这几个格式的剪贴板句柄不是 HGLOBAL（是 GDI 对象），GlobalSize 不能碰。
/// 实测（tools\clip_probe 取证）：对 CF_BITMAP 句柄调 GlobalSize 会让进程
/// 以 STATUS_HEAP_CORRUPTION 崩掉（exit -1073740940），且崩点在之后的堆操作上。
const Set<int> _gdiBackedFormats = <int>{2, 3, 9, 14, 0x0080, 0x0082, 0x0083, 0x008E};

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

int _fmtHtml() {
  final Pointer<Uint16> name = _nativeWide('HTML Format');
  try {
    return _registerClipboardFormatW(name);
  } finally {
    _free(name.cast<Void>());
  }
}

/// 打开剪贴板；Windows 上偶发被别的进程占着，重试（这就是真实抢用表现）。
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

/// 读一个剪贴板格式的原始字节（HGLOBAL 全长，可能带尾部 \0 填充）。剪贴板必须已打开。
Uint8List? _readFormatLocked(int fmt) {
  final int h = _getClipboardData(fmt);
  if (h == 0) return null;
  final int size = _globalSize(h);
  if (size <= 0) return null;
  final Pointer<Void> ptr = _globalLock(h);
  if (ptr == 0) return null;
  try {
    return Uint8List.fromList(ptr.cast<Uint8>().asTypedList(size));
  } finally {
    _globalUnlock(h);
  }
}

Uint8List? readCfHtml() => _withClipboard(() => _readFormatLocked(_fmtHtml()));

List<String> listFormats() => _withClipboard(() {
      final int html = _fmtHtml();
      final List<String> out = <String>[];
      final Pointer<Uint16> buf = _malloc(512).cast<Uint16>();
      try {
        int f = 0;
        while (true) {
          f = _enumClipboardFormats(f);
          if (f == 0) break;
          final int n = _getClipboardFormatNameW(f, buf, 255);
          final String name = n > 0 ? String.fromCharCodes(buf.asTypedList(n)) : '<builtin ' + f.toString() + '>';
          final int h = _getClipboardData(f);
          final int size = (h == 0 || _gdiBackedFormats.contains(f)) ? -1 : _globalSize(h);
          out.add('  #' + f.toString() + '  ' + name + '  ('
              + (size < 0 ? 'GDI/未知' : size.toString() + 'B') + ')'
              + (f == html ? '   <== CF_HTML' : ''));
        }
      } finally {
        _free(buf.cast<Void>());
      }
      return out;
    });

// ── CF_HTML 头 ───────────────────────────────────────────────────────────────
/// CF_HTML 的所有偏移都是**字节**偏移，且从这坨数据自己的第 0 字节算起
/// （含头部 ASCII 文本），既不是从 StartHTML 算起、也不是字符数。
class CfHtml {
  CfHtml(this.bytes, this.header, this.fields);

  final Uint8List bytes;

  /// 头部文本（第一个 '<' 之前的 ASCII）。
  final String header;

  /// Version / StartHTML / EndHTML / StartFragment / EndFragment。
  final Map<String, int> fields;

  int? get startHtml => fields['StartHTML'];
  int? get endHtml => fields['EndHTML'];
  int? get startFragment => fields['StartFragment'];
  int? get endFragment => fields['EndFragment'];

  static final RegExp _line = RegExp(r'^([A-Za-z]+):(-?\d+)\s*' + r'$');

  static CfHtml parse(Uint8List raw) {
    final String headAscii = latin1.decode(raw.sublist(0, raw.length < 400 ? raw.length : 400));
    final int lt = headAscii.indexOf('<');
    final String header = lt >= 0 ? headAscii.substring(0, lt) : headAscii;
    final Map<String, int> fields = <String, int>{};
    for (final String line in const LineSplitter().convert(header)) {
      final RegExpMatch? m = _line.firstMatch(line.trim());
      if (m == null) continue;
      fields[m.group(1)!] = int.tryParse(m.group(2)!) ?? -1;
    }
    return CfHtml(raw, header, fields);
  }

  /// 按规范切：优先 StartFragment/EndFragment，坏值（-1、越界、区间反了）退回整个 HTML。
  ({String text, String how}) fragment() {
    final int? sf = startFragment;
    final int? ef = endFragment;
    if (sf != null && ef != null && sf >= 0 && ef > sf && ef <= bytes.length) {
      return (
        text: utf8.decode(bytes.sublist(sf, ef), allowMalformed: true),
        how: 'StartFragment/EndFragment',
      );
    }
    final int? sh = startHtml;
    final int? eh = endHtml;
    if (sh != null && eh != null && sh >= 0 && eh > sh && eh <= bytes.length) {
      return (
        text: utf8.decode(bytes.sublist(sh, eh), allowMalformed: true),
        how: 'StartHTML/EndHTML（fragment 偏移不可用）',
      );
    }
    return (text: utf8.decode(bytes, allowMalformed: true), how: '整坨（头部偏移全不可用）');
  }

  /// 尾部 \0 填充 / BOM / 注释标记 / 字节-字符差异体检。
  String diagnostics() {
    int trailingNul = 0;
    for (int i = bytes.length - 1; i >= 0 && bytes[i] == 0; i--) {
      trailingNul++;
    }
    final bool bom = bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF;
    final String all = utf8.decode(bytes, allowMalformed: true);
    final int cStart = all.indexOf('<!--StartFragment-->');
    final int cEnd = all.indexOf('<!--EndFragment-->');
    final int sf = startFragment ?? -1;
    final String probe = sf > 0 && sf <= bytes.length
        ? '按字节切 fragment 开头=' + _head(utf8.decode(bytes.sublist(sf), allowMalformed: true), 40)
            + ' ｜ 按字符切同一位置开头=' + (sf <= all.length ? _head(all.substring(sf), 40) : '越界')
        : '无 StartFragment';
    return '总字节=' + bytes.length.toString()
        + ' 尾部NUL填充=' + trailingNul.toString()
        + ' BOM=' + (bom ? '有' : '无')
        + ' 头部字节=' + header.length.toString() + '\n'
        + '    StartFragment=' + sf.toString()
        + ' 注释 <!--StartFragment--> 字符位置=' + (cStart < 0 ? '缺失' : cStart.toString())
        + ' / <!--EndFragment--> 字符位置=' + (cEnd < 0 ? '缺失' : cEnd.toString()) + '\n'
        + '    ' + probe + '\n'
        + '    UTF-8 字符数=' + all.length.toString()
        + ' 字节-字符差=' + (bytes.length - all.length).toString();
  }

  static String _head(String s, int n) {
    final String t = s.length <= n ? s : s.substring(0, n) + '…';
    return t.replaceAll('\r', '\\r').replaceAll('\n', '\\n');
  }
}

// ── 写：把 HTML 包成合规 CF_HTML ─────────────────────────────────────────────
String buildCfHtml(String body) {
  const String marker = '<!--StartFragment-->';
  const String endMarker = '<!--EndFragment-->';
  final String inner = marker + body + endMarker;
  // 偏移是字节偏移；占位宽度固定 10 位 —— 先按 dummy 定头部长度，再算真偏移。
  String header(int sh, int eh, int sf, int ef) =>
      'Version:0.9\r\n'
      'StartHTML:' + sh.toString().padLeft(10, '0') + '\r\n'
      'EndHTML:' + eh.toString().padLeft(10, '0') + '\r\n'
      'StartFragment:' + sf.toString().padLeft(10, '0') + '\r\n'
      'EndFragment:' + ef.toString().padLeft(10, '0') + '\r\n';
  final int headerLen = utf8.encode(header(0, 0, 0, 0)).length;
  final List<int> innerBytes = utf8.encode(inner);
  final int sh = headerLen;
  final int eh = sh + innerBytes.length;
  final int sf = sh + utf8.encode(marker).length;
  final int ef = eh - utf8.encode(endMarker).length;
  return header(sh, eh, sf, ef) + inner;
}

void _putBytesOnClipboard(int fmt, List<int> b) {
  _withClipboard(() {
    _emptyClipboard(0);
    final int h = _globalAlloc(_gmemMoveable, b.length);
    if (h == 0) throw StateError('GlobalAlloc 失败');
    final Pointer<Void> ptr = _globalLock(h);
    if (ptr == 0) throw StateError('GlobalLock 失败');
    ptr.cast<Uint8>().asTypedList(b.length).setAll(0, b);
    _globalUnlock(h);
    // 成功后所有权归剪贴板，不能再 GlobalFree。
    if (_setClipboardData(fmt, h) == 0) {
      _globalFree(h);
      throw StateError('SetClipboardData 失败');
    }
    return true;
  });
}

void setClipboardText(String s) =>
    _putBytesOnClipboard(_cfUnicodeText, <int>[...utf8.encode(s), 0, 0]);

// ── 最小 HTML → 第二档模型 ───────────────────────────────────────────────────
class Run {
  Run(this.text, {this.bold = false, this.italic = false, this.href});
  final String text;
  bool bold;
  bool italic;
  String? href;
}

class Para {
  Para(this.kind);
  final String kind; // para / quote / list
  final List<Run> runs = <Run>[];
}

class HtmlUnescape {
  const HtmlUnescape();
  static const Map<String, String> _map = <String, String>{
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    'nbsp': '\u00a0',
  };
  String convert(String s) => s.replaceAllMapped(RegExp(r'&(#x?[0-9a-fA-F]+|[a-zA-Z]+);'), (Match m) {
        final String k = m.group(1)!;
        if (k.startsWith('#')) {
          final bool hex = k.length > 1 && (k[1] == 'x' || k[1] == 'X');
          final int? v = int.tryParse(hex ? k.substring(2) : k.substring(1), radix: hex ? 16 : 10);
          return v == null ? m.group(0)! : String.fromCharCode(v);
        }
        return _map[k] ?? m.group(0)!;
      });
}

/// 只认第二档要的三件事：块级标签切段、b/strong/i/em 段内样式、a href 链接。
List<Para> parseHtml(String html) {
  final List<Para> out = <Para>[];
  final List<String> stack = <String>[];
  Para cur = Para('para');
  bool bold = false;
  bool italic = false;
  String? href;

  String kindNow() => stack.contains('blockquote') ? 'quote' : (stack.contains('li') ? 'list' : 'para');

  void flush() {
    if (cur.runs.any((Run r) => r.text.trim().isNotEmpty)) out.add(cur);
    cur = Para(kindNow());
  }

  void add(String s) {
    final String t = const HtmlUnescape().convert(s);
    if (t.isEmpty) return;
    cur.runs.add(Run(t, bold: bold, italic: italic, href: href));
  }

  int i = 0;
  while (i < html.length) {
    final int lt = html.indexOf('<', i);
    if (lt < 0) {
      add(html.substring(i));
      break;
    }
    if (lt > i) add(html.substring(i, lt));
    final int gt = html.indexOf('>', lt);
    if (gt < 0) break;
    final String tag = html.substring(lt + 1, gt).trim().toLowerCase();
    final String name = (tag.startsWith('/') ? tag.substring(1) : tag).split(RegExp(r'[\s/>]')).first;
    final bool closing = tag.startsWith('/');
    switch (name) {
      case 'p':
      case 'div':
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
      case 'pre':
      case 'tr':
      case 'table':
        if (closing || cur.runs.isNotEmpty) flush();
        break;
      case 'blockquote':
      case 'ul':
      case 'ol':
      case 'li':
        if (closing) {
          stack.remove(name);
          flush();
        } else {
          if (cur.runs.isNotEmpty) flush();
          stack.add(name);
          cur = Para(kindNow());
        }
        break;
      case 'br':
        flush();
        break;
      case 'b':
      case 'strong':
        bold = !closing;
        break;
      case 'i':
      case 'em':
        italic = !closing;
        break;
      case 'a':
        href = closing
            ? null
            : RegExp(r'''href\s*=\s*"([^"]*)"''', caseSensitive: false).firstMatch(tag)?.group(1);
        break;
      case 'img':
        final String? src = RegExp(r'''src\s*=\s*"([^"]*)"''').firstMatch(tag)?.group(1);
        add('[图片 ' + (src ?? '?') + ']');
        break;
      default:
        break; // span / style 等：第二档不保留，丢标签留文字
    }
    i = gt + 1;
  }
  flush();
  return out;
}

void printParsed(String html, String label) {
  final List<Para> paras = parseHtml(html);
  print(label + ' 解析结果：' + paras.length.toString() + ' 段');
  for (int i = 0; i < paras.length; i++) {
    final Para p = paras[i];
    final String body = p.runs.map((Run r) {
      String t = r.text.replaceAll('\n', ' ').replaceAll('\r', '');
      if (r.bold) t = '**' + t + '**';
      if (r.italic) t = '*' + t + '*';
      if (r.href != null) t = '[' + t + '](' + r.href! + ')';
      return t;
    }).join();
    final String prefix = p.kind == 'quote'
        ? '[引用] '
        : p.kind == 'list'
            ? '[列表] '
            : '[正文] ';
    print('  ' + (i + 1).toString() + '. ' + prefix + body.trim());
  }
}

// ── 命令 ────────────────────────────────────────────────────────────────────
String? _arg(List<String> a, String name) {
  final int i = a.indexOf(name);
  return i >= 0 && i + 1 < a.length ? a[i + 1] : null;
}

void cmdDump(List<String> args) {
  final Uint8List? raw = readCfHtml();
  if (raw == null) {
    print('剪贴板里没有 "HTML Format"（CF_HTML）。当前格式：');
    print(listFormats().join('\n'));
    exitCode = 3;
    return;
  }
  final CfHtml cf = CfHtml.parse(raw);
  final String file = _arg(args, '--file') ??
      'H:\\DSH workspace\\_tmp\\clip_sample_'
          + DateTime.now().millisecondsSinceEpoch.toString() + '.txt';
  File(file).writeAsBytesSync(raw);
  print('=== CF_HTML raw: ' + raw.length.toString() + ' 字节 -> ' + file + ' ===');
  print('--- 原始头部（前 300 字节，latin1 原样）---');
  print(String.fromCharCodes(raw.sublist(0, raw.length < 300 ? raw.length : 300)));
  print('--- 解析出的字段 ---');
  cf.fields.forEach((String k, int v) => print('  ' + k + ' = ' + v.toString()));
  print('--- 体检 ---');
  print('  ' + cf.diagnostics());
  final ({String text, String how}) frag = cf.fragment();
  print('--- fragment（切法：' + frag.how + '）字符数=' + frag.text.length.toString() + ' ---');
  print(frag.text);
}

void cmdParse(List<String> args) {
  final String file = _arg(args, '--file') ?? '';
  final Uint8List? clip = file.isEmpty ? readCfHtml() : null;
  if (file.isEmpty && clip == null) {
    print('剪贴板里没有 CF_HTML，也没给 --file。当前格式：');
    print(listFormats().join('\n'));
    exitCode = 3;
    return;
  }
  final Uint8List raw = file.isEmpty ? clip! : File(file).readAsBytesSync();
  final CfHtml cf = CfHtml.parse(raw);
  final ({String text, String how}) frag = cf.fragment();
  if (file.isNotEmpty) print('（来自文件 ' + file + '）');
  print('字段：' + cf.fields.toString() + '  切法=' + frag.how);
  print('fragment 原文：' + frag.text);
  printParsed(frag.text, 'fragment');
  final int sh = cf.startHtml ?? -1;
  final int eh = cf.endHtml ?? -1;
  if (sh >= 0 && eh > sh && eh <= raw.length) {
    printParsed(utf8.decode(raw.sublist(sh, eh), allowMalformed: true), '整个 html（含 fragment 之外的部分）');
    print('  整个 html 字节区间 [' + sh.toString() + ',' + eh.toString() + ') 字符数='
        + utf8.decode(raw.sublist(sh, eh), allowMalformed: true).length.toString());
  }
}

void cmdSet(List<String> args) {
  final String htmlFile = _arg(args, '--html') ?? '';
  final String text = _arg(args, '--text') ?? '';
  if (htmlFile.isNotEmpty) {
    final String body = File(htmlFile).readAsStringSync();
    final String cf = buildCfHtml(body);
    _putBytesOnClipboard(_fmtHtml(), utf8.encode(cf));
    final CfHtml chk = CfHtml.parse(Uint8List.fromList(utf8.encode(cf)));
    print('已写入 CF_HTML：body ' + utf8.encode(body).length.toString() + ' 字节，整坨 '
        + utf8.encode(cf).length.toString() + ' 字节');
    print('头部：' + chk.header.replaceAll('\r\n', ' | '));
    final ({String text, String how}) f = chk.fragment();
    print('自检切回 fragment（' + f.how + '）：' + f.text);
  } else if (text.isNotEmpty) {
    setClipboardText(text);
    print('已写入纯文本（CF_UNICODETEXT）：' + text);
  } else {
    stderr.writeln('set 需要 --html <文件> 或 --text <字符串>');
    exitCode = 2;
  }
}

void main(List<String> args) {
  final String cmd = args.isEmpty ? 'help' : args.first;
  final List<String> rest = args.skip(1).toList();
  switch (cmd) {
    case 'formats':
      print('剪贴板格式清单：');
      print(listFormats().join('\n'));
      break;
    case 'dump':
      cmdDump(rest);
      break;
    case 'parse':
      cmdParse(rest);
      break;
    case 'set':
      cmdSet(rest);
      break;
    default:
      print('用法: dart run tools\\clip_probe\\clip_probe.dart <formats|dump|parse|set>'
          ' [--file f|--html f|--text s]');
  }
}
