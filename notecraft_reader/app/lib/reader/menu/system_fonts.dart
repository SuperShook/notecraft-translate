// 枚举系统已装字体（用户 2026-11-20：「你读取的字体列表都给我拿出来啊，
// word 啥样你就啥样听明白了吗？中文英文其他语言，自己安装的字体包啥的都得
// 显示出来」）。
//
// ## 为什么读注册表而不是硬编码
//
// 硬编码只能列「Windows 默认装的那几个」。用户自己装的字体（思源、霞鹜文楷、
// 各种商业字体）永远看不到 —— 而 Word 能看到，因为它读系统字体表。
//
// ## 读哪里
//
// `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts` 的**值名**就是
// 字体族名（`Microsoft YaHei & Microsoft YaHei UI (TrueType)` 这种），
// 去掉括号里的类型后缀、取 `&` 前那一段就是族名。
//
// 用户字体（`%LOCALAPPDATA%\Microsoft\Windows\Fonts`）也注册在同一处，
// 所以一份注册表就够。
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// 一条系统字体：族名 + 显示名。
class SystemFont {
  const SystemFont(this.family, this.label);

  /// 传给 `TextStyle.fontFamily` 的族名。
  final String family;

  /// 菜单上显示的名字（一般与 [family] 相同）。
  final String label;
}

/// 一条「可嵌入 PDF 的系统字体」：族名 + 显示名 + 字体文件路径（.ttf）。
///
/// 译文视图的「嵌入字体」设置用它：PDF 里必须真正内嵌字形（FPDFText_LoadFont
/// 要 TrueType 文件字节），只有族名没法嵌入。只收 .ttf（OTF/CFF、TTC 集合
/// 在 pdfium 的 FPDFText_LoadFont 里不保证可用，不收）。
class SystemFontFile {
  const SystemFontFile(this.family, this.label, this.path);

  final String family;
  final String label;
  final String path;
}

/// 读注册表值数据拿字体文件名 → 解析成可读的 .ttf 路径（系统字体目录 +
/// 用户字体目录）。失败/非 Windows 返回空表。
List<SystemFontFile> enumerateSystemFontFiles() {
  if (!Platform.isWindows) return const <SystemFontFile>[];
  final Map<String, SystemFontFile> byFamily = <String, SystemFontFile>{};
  final Pointer<IntPtr> hKey = calloc<IntPtr>();
  final Pointer<Utf16> subKey =
      r'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'.toNativeUtf16();
  final Pointer<Uint32> nameLen = calloc<Uint32>();
  final Pointer<Utf16> nameBuf = calloc<Uint16>(512).cast<Utf16>();
  final Pointer<Utf16> dataBuf = calloc<Uint16>(1024).cast<Utf16>();
  final Pointer<Uint32> dataLen = calloc<Uint32>();
  try {
    final int rc = RegOpenKeyEx(HKEY_LOCAL_MACHINE, subKey, 0, KEY_READ, hKey);
    if (rc != ERROR_SUCCESS) return const <SystemFontFile>[];
    final int key = hKey.value;
    final String sysRoot = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final String localApp = Platform.environment['LOCALAPPDATA'] ?? '';
    for (int i = 0; ; i++) {
      nameLen.value = 512;
      dataLen.value = 2048;
      final int r = RegEnumValue(
        key,
        i,
        nameBuf,
        nameLen,
        nullptr,
        nullptr,
        dataBuf.cast<Uint8>(),
        dataLen,
      );
      if (r != ERROR_SUCCESS) break;
      final String raw = nameBuf.toDartString(length: nameLen.value);
      final String? family = _familyOf(raw);
      if (family == null) continue;
      if (byFamily.containsKey(family)) continue;
      final String fileName = dataBuf.toDartString();
      final String lower = fileName.toLowerCase();
      if (!lower.endsWith('.ttf')) continue;
      String? path;
      final File direct = File(fileName);
      if (direct.isAbsolute && direct.existsSync()) {
        path = fileName;
      } else {
        final File f1 = File(sysRoot + r'\Fonts\' + fileName);
        if (f1.existsSync()) {
          path = f1.path;
        } else if (localApp.isNotEmpty) {
          final File f2 = File(
            localApp + r'\Microsoft\Windows\Fonts\' + fileName,
          );
          if (f2.existsSync()) path = f2.path;
        }
      }
      if (path == null) continue;
      byFamily[family] = SystemFontFile(family, _labelOf(family), path);
    }
    RegCloseKey(key);
  } catch (_) {
    // 枚举失败不拦设置面板：返回已拿到的。
  } finally {
    calloc.free(hKey);
    calloc.free(subKey);
    calloc.free(nameLen);
    calloc.free(nameBuf);
    calloc.free(dataBuf);
    calloc.free(dataLen);
  }
  final List<SystemFontFile> cjk = <SystemFontFile>[];
  final List<SystemFontFile> other = <SystemFontFile>[];
  for (final SystemFontFile f in byFamily.values) {
    if (_isCjkFont(f.family)) {
      cjk.add(f);
    } else {
      other.add(f);
    }
  }
  cjk.sort((SystemFontFile a, SystemFontFile b) => a.label.compareTo(b.label));
  other.sort(
    (SystemFontFile a, SystemFontFile b) => a.family.compareTo(b.family),
  );
  return <SystemFontFile>[...cjk, ...other];
}

/// 枚举系统已装字体。失败返回空表（调用方退回内置列表）。
List<SystemFont> enumerateSystemFonts() {
  if (!Platform.isWindows) return const <SystemFont>[];
  final Set<String> names = <String>{};
  final Pointer<IntPtr> hKey = calloc<IntPtr>();
  final Pointer<Utf16> subKey =
      'SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Fonts'.toNativeUtf16();
  final Pointer<Uint32> nameLen = calloc<Uint32>();
  final Pointer<Utf16> nameBuf = calloc<Uint16>(512).cast<Utf16>();
  try {
    final int rc = RegOpenKeyEx(HKEY_LOCAL_MACHINE, subKey, 0, KEY_READ, hKey);
    if (rc != ERROR_SUCCESS) return const <SystemFont>[];
    final int key = hKey.value;
    for (int i = 0; ; i++) {
      nameLen.value = 512;
      final int r = RegEnumValue(
        key,
        i,
        nameBuf,
        nameLen,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
      );
      if (r != ERROR_SUCCESS) break;
      final String raw = nameBuf.toDartString(length: nameLen.value);
      final String? family = _familyOf(raw);
      if (family != null) names.add(family);
    }
    RegCloseKey(key);
  } catch (_) {
    return const <SystemFont>[];
  } finally {
    calloc.free(hKey);
    calloc.free(subKey);
    calloc.free(nameLen);
    calloc.free(nameBuf);
  }
  // **中文优先，各自按 A-Z 排**（用户 2026-11-20：「记得中文排序那里带中文的
  // 都给我拿到前面去，不要只按首字母优先排序。然后再把这个顺序按照 A-Z 各自
  // 排序」）。
  //
  // 判据：族名在 `_kFontLabels` 里（已知中文字体）**或**含中日韩字符 ⟹ 中文组。
  final List<String> cjk = <String>[];
  final List<String> other = <String>[];
  for (final String n in names) {
    if (_isCjkFont(n)) {
      cjk.add(n);
    } else {
      other.add(n);
    }
  }
  cjk.sort((String a, String b) => _labelOf(a).compareTo(_labelOf(b)));
  other.sort();
  return <SystemFont>[
    for (final String n in cjk) SystemFont(n, _labelOf(n)),
    for (final String n in other) SystemFont(n, _labelOf(n)),
  ];
}

/// 这个族名是不是中文字体。
///
/// 两条判据：已知中文族名表里有它，或名字里含中日韩字符。
bool _isCjkFont(String family) {
  if (_kFontLabels.containsKey(family)) return true;
  for (final int c in family.runes) {
    if (c >= 0x4E00 && c <= 0x9FFF) return true;
    if (c >= 0x3400 && c <= 0x4DBF) return true;
    if (c >= 0x3040 && c <= 0x30FF) return true;
    if (c >= 0xAC00 && c <= 0xD7AF) return true;
  }
  return false;
}

/// 英文族名 → 中文显示名（用户 2026-11-20：「你那个字体列表现在怎么都是英文？
/// 我让你做成和 word 一样的」）。
///
/// Word 显示的是字体的**本地化名**（宋体而不是 SimSun）。那个名字存在字体文件
/// 的 name 表里，Dart 侧读不到（没有字体解析库）。
///
/// 折中：常见中文字体用这张表翻成中文，其余保留原名（英文/其他语言字体本来
/// 就该显示原名）。表里没有的不会出错，只是显示英文。
const Map<String, String> _kFontLabels = <String, String>{
  'Microsoft YaHei': '微软雅黑',
  'Microsoft YaHei UI': '微软雅黑 UI',
  'SimSun': '宋体',
  'NSimSun': '新宋体',
  'SimHei': '黑体',
  'KaiTi': '楷体',
  'FangSong': '仿宋',
  'DengXian': '等线',
  'Microsoft JhengHei': '微软正黑',
  'Microsoft JhengHei UI': '微软正黑 UI',
  'STSong': '华文宋体',
  'STKaiti': '华文楷体',
  'STFangsong': '华文仿宋',
  'STHeiti': '华文黑体',
  'STXihei': '华文细黑',
  'STZhongsong': '华文中宋',
  'STXingkai': '华文行楷',
  'STLiti': '华文隶书',
  'STCaiyun': '华文彩云',
  'YouYuan': '幼圆',
  'LiSu': '隶书',
  'FZShuTi': '方正舒体',
  'FZYaoti': '方正姚体',
  'MingLiU': '细明体',
  'PMingLiU': '新细明体',
  'DFKai-SB': '标楷体',
  'MS Gothic': 'MS 哥特',
  'MS Mincho': 'MS 明朝',
  'Yu Gothic': '游哥特',
  'Yu Mincho': '游明朝',
  'Meiryo': '明瞭',
  'Malgun Gothic': 'Malgun 哥特',
};

String _labelOf(String family) => _kFontLabels[family] ?? family;

/// 注册表值名 → 字体族名。
///
/// 值名形如：
///   `Microsoft YaHei & Microsoft YaHei UI (TrueType)`
///   `SimSun & NSimSun (TrueType)`
///   `思源黑体 (OpenType)`
///
/// 规则：去掉末尾括号里的类型；`&` 分隔的取**第一个**（那是主族名）。
String? _familyOf(String raw) {
  String s = raw.trim();
  if (s.isEmpty) return null;
  final int paren = s.lastIndexOf('(');
  if (paren > 0) s = s.substring(0, paren).trim();
  final int amp = s.indexOf('&');
  if (amp > 0) s = s.substring(0, amp).trim();
  if (s.isEmpty) return null;
  if (s.contains('.ttf') || s.contains('.ttc') || s.contains('.otf')) {
    return null;
  }
  return s;
}
