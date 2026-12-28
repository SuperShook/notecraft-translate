// PDFium 动态库加载、库级生命周期与错误码转可读信息。
//
// 只做"把 pdfium 用起来"这一层：模块解析、InitLibrary/DestroyLibrary、
// FPDF_ERR_* 错误码翻译，以及 pdfium_dart 绑定里缺失的几个符号的补 lookup。
//
// 实测事实（chromium/7811 win-x64，pdfium.dll 7176704 字节，457 个导出）：
//   * FPDF_GetVersion **不存在**——既不在 fpdfview.h 里，导出表里也没有；
//     lookup 会抛 error code 127。因此 [version] 的兜底是读 DLL 的 PE
//     VS_VERSIONINFO 资源（该 DLL 里有，FileVersion=149.0.7811.0）。
//   * FPDFText_ClosePage / FPDF_Font_CloseFont 在 ffigen 生成的 bindings 里
//     同样缺失，这里手工 lookup。
//
// 平台差异（Android 是 ELF，与 Windows 的 PE 无关）：
//   * 库名按平台取（[pdfiumLibraryFileName]）：Android 用裸名 libpdfium.so，
//     让动态链接器在 APK 的 lib/<abi>/ 里命中 pdfium_dart build hook 打进去的
//     那一份——同一个 soname 会复用已加载映射，也就共用同一个 FPDF_DOCUMENT
//     空间。Windows 仍是 pdfium.dll，候选顺序与 PDFIUM_DLL 覆盖保持原样。
//   * 非 Windows 平台不解析 PE（ELF 里没有 VS_VERSIONINFO），版本只能给构建期
//     pin 的常量，见 [PdfiumFfi.version]。
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;

/// Windows 侧 pdfium 的默认文件名。
///
/// 这是历史常量，保留导出以兼容既有引用（Windows 上它确实等于实际库名）；
/// 取"当前平台的库名"请用 [pdfiumLibraryFileName]。
const String kPdfiumLibraryFileName = 'pdfium.dll';

/// 构建期 pin 的 pdfium 版本号。
///
/// pdfium_dart 的 native asset 固定是 chromium/7811 → PDFium 149.0.7811.0，
/// 与 Windows 侧 pdfium.dll 的 PE FileVersion 一致。非 Windows 平台没有可靠的
/// 读取途径（见 [PdfiumFfi.version]），只能标注这个构建期常量。
const String kPdfiumPinnedVersion = '149.0.7811.0';

/// 当前平台 pdfium 动态库的默认文件名（或裸名）。
///
/// Android 必须是裸名：库被 build hook 打进 APK 的 `lib/<abi>/`，那正是
/// 动态链接器的默认搜索路径；拼绝对路径反而必然失败。
String get pdfiumLibraryFileName {
  if (Platform.isAndroid) return 'libpdfium.so';
  if (Platform.isWindows) return kPdfiumLibraryFileName;
  if (Platform.isMacOS) return 'libpdfium.dylib';
  return 'libpdfium.so';
}

/// FPDF_ERR_* 错误码，以及到可读文本的映射。
abstract final class FpdfErrorCode {
  static const int success = 0;
  static const int unknown = 1;
  static const int file = 2;
  static const int format = 3;
  static const int password = 4;
  static const int security = 5;
  static const int page = 6;
  static const int content = 7;

  /// 数字码 + 符号名 + 中文说明。
  static String describe(int code) {
    switch (code) {
      case success:
        return 'FPDF_ERR_SUCCESS(0) 成功';
      case unknown:
        return 'FPDF_ERR_UNKNOWN(1) 未知错误';
      case file:
        return 'FPDF_ERR_FILE(2) 文件无法打开或读取';
      case format:
        return 'FPDF_ERR_FORMAT(3) 不是 PDF 或已损坏';
      case password:
        return 'FPDF_ERR_PASSWORD(4) 密码错误或缺失';
      case security:
        return 'FPDF_ERR_SECURITY(5) 不支持的加密方案';
      case page:
        return 'FPDF_ERR_PAGE(6) 页面不存在或内容错误';
      case content:
        return 'FPDF_ERR_CONTENT(7) 内容错误或长度不符';
      default:
        return 'FPDF_ERR_?(code=' + code.toString() + ') 未知错误码';
    }
  }
}

/// 一次 pdfium 模块解析失败。
class PdfiumLoadException implements Exception {
  PdfiumLoadException(this.attempts, this.lastError);

  /// 逐个候选路径的尝试记录，便于定位部署问题。
  final List<String> attempts;
  final Object lastError;

  @override
  String toString() =>
      'PdfiumLoadException: 无法加载 ' +
      pdfiumLibraryFileName +
      '\n' +
      attempts.map((a) => '  - ' + a).join('\n') +
      '\n  last: ' +
      lastError.toString();
}

/// 已加载的 pdfium 模块 + 绑定。
///
/// 单例：pdfium 的全局状态（InitLibrary 分配的字体缓存等）不能重复初始化，
/// 因此进程内只保留一份。
final class PdfiumFfi {
  PdfiumFfi._(this.modulePath, this._module, this._api);

  /// 实际加载成功的模块路径（诊断用）。
  final String modulePath;
  final DynamicLibrary _module;
  final pdfium.PDFium _api;

  /// pdfium_dart 生成的原始绑定。
  pdfium.PDFium get api => _api;

  static PdfiumFfi? _instance;

  /// 进程级单例。
  static PdfiumFfi get instance => _instance ??= _create();

  /// 候选路径的尝试记录（诊断用）。
  static final List<String> resolutionLog = <String>[];

  /// 清掉单例（仅测试用）。
  static void resetForTest() {
    _instance = null;
    resolutionLog.clear();
  }

  /// 按平台给出候选路径，顺序即优先级。
  ///
  /// Windows 的顺序是既有的、不能变的：PDFIUM_DLL → exe 旁边的 pdfium.dll
  /// （Flutter 把 code asset 拷在那里，是主路径）→ 系统 DLL 搜索路径 →
  /// native_assets.yaml 记的绝对路径（dart run / dart test 用）。
  static List<String> _candidatePaths(String? explicit) {
    final candidates = <String>[
      if (explicit != null && explicit.isNotEmpty) explicit,
    ];
    if (Platform.isAndroid) {
      // 设备上没有 exe 目录、没有 PATH 搜索：只有 APK 的 lib/<abi>/。
      // 裸名 dlopen 即可，与 pdfium_dart 的 loader 用的是同一个名字。
      candidates.add(pdfiumLibraryFileName);
      return candidates;
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    if (Platform.isWindows) {
      candidates
        ..add(_join(exeDir, pdfiumLibraryFileName))
        ..add(pdfiumLibraryFileName);
    } else {
      // Linux/macOS 的 Flutter 包把库放在 exe 同级的 lib/ 下；
      // 再退到 exe 同级、最后交给系统搜索路径。
      candidates
        ..add(_join(_join(exeDir, 'lib'), pdfiumLibraryFileName))
        ..add(_join(exeDir, pdfiumLibraryFileName))
        ..add(pdfiumLibraryFileName);
    }
    final fromAssets = _dllPathFromNativeAssets();
    if (fromAssets != null) candidates.add(fromAssets);
    return candidates;
  }

  static PdfiumFfi _create() {
    final attempts = <String>[];
    final candidates = _candidatePaths(Platform.environment['PDFIUM_DLL']);

    Object lastError = 'no candidate';
    for (final candidate in candidates) {
      try {
        final module = DynamicLibrary.open(candidate);
        attempts.add('ok   ' + candidate);
        resolutionLog
          ..clear()
          ..addAll(attempts);
        return PdfiumFfi._(candidate, module, pdfium.PDFium(module));
      } catch (e) {
        lastError = e;
        attempts.add('fail ' + candidate + ' :: ' + e.toString());
      }
    }

    resolutionLog
      ..clear()
      ..addAll(attempts);
    throw PdfiumLoadException(attempts, lastError);
  }

  static String _join(String dir, String name) {
    if (dir.endsWith(r'\') || dir.endsWith('/')) return dir + name;
    return dir + (Platform.isWindows ? r'\' : '/') + name;
  }

  /// 从当前目录向上找 .dart_tool/native_assets.yaml，取第一个 absolute 资源。
  static String? _dllPathFromNativeAssets() {
    try {
      var dir = Directory.current;
      while (true) {
        final f = File(
          _join(_join(dir.path, '.dart_tool'), 'native_assets.yaml'),
        );
        if (f.existsSync()) {
          final text = f
              .readAsLinesSync()
              .where((l) => !l.trimLeft().startsWith('#'))
              .join('\n');
          final json = jsonDecode(text) as Map<String, Object?>;
          final assets = json['native-assets'] as Map<String, Object?>?;
          for (final target in assets?.values ?? const <Object?>[]) {
            final map = target as Map<String, Object?>?;
            for (final entry
                in map?.entries ?? const <MapEntry<String, Object?>>[]) {
              final v = entry.value;
              if (v is List && v.length == 2 && v[0] == 'absolute') {
                final path = v[1] as String;
                if (File(path).existsSync()) return path;
              }
            }
          }
          return null;
        }
        final parent = dir.parent;
        if (parent.path == dir.path) return null;
        dir = parent;
      }
    } catch (_) {
      return null;
    }
  }

  // --- 绑定里缺失的符号，手工 lookup ---------------------------------------

  String? _versionCache;

  /// pdfium 版本号，例如 "149.0.7811.0"。
  ///
  /// Windows：先试 FPDF_GetVersion（该导出在 chromium/7811 里不存在），再读
  /// DLL 的 PE VS_VERSIONINFO 资源，最后才退化成带原因的占位串——这条链路
  /// 保持原样。
  ///
  /// 非 Windows：pdfium 是 ELF/Mach-O，PE 解析必然读不到东西且无意义，直接
  /// 返回构建期 pin 的版本并注明来源，不伪造"从二进制读出来的"。
  String get version {
    final cached = _versionCache;
    if (cached != null) return cached;
    _versionCache = Platform.isWindows
        ? (_nativeVersion() ?? _peFileVersion() ?? _unavailableVersion())
        : _pinnedVersion();
    return _versionCache!;
  }

  /// 非 Windows 平台的版本串：值来自构建期常量，来源写在串里。
  String _pinnedVersion() =>
      kPdfiumPinnedVersion +
      ' (build-time pin: pdfium_dart native asset chromium/7811; ' +
      Platform.operatingSystem +
      ' 侧没有 FPDF_GetVersion 导出，二进制里读不到版本)';

  String? _nativeVersion() {
    try {
      final lookup = _module
          .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
            'FPDF_GetVersion',
          );
      final s = lookup().toDartString();
      return s.isEmpty ? null : s;
    } catch (_) {
      return null;
    }
  }

  String? _peFileVersion() {
    try {
      var path = modulePath;
      if (!File(path).existsSync()) {
        final fromAssets = _dllPathFromNativeAssets();
        if (fromAssets == null) return null;
        path = fromAssets;
      }
      return readPeFileVersion(File(path).readAsBytesSync());
    } catch (_) {
      return null;
    }
  }

  String _unavailableVersion() => 'unavailable (FPDF_GetVersion 未导出，PE 资源也读不到)';

  late final void Function(pdfium.FPDF_TEXTPAGE) _closeTextPage = _module
      .lookupFunction<
        Void Function(pdfium.FPDF_TEXTPAGE),
        void Function(pdfium.FPDF_TEXTPAGE)
      >('FPDFText_ClosePage');

  // 真实导出名是 FPDFFont_Close；FPDF_Font_CloseFont / FPDF_Font_Close 只是
  // 历史上出现过的写法。两个都试，都失败就静默跳过（文档关闭时 pdfium
  // 会自己回收字体对象）。
  void Function(pdfium.FPDF_FONT)? _closeFontLookup;

  void Function(pdfium.FPDF_FONT)? _resolveCloseFont() {
    for (final name in const <String>[
      'FPDFFont_Close',
      'FPDF_Font_CloseFont',
      'FPDF_Font_Close',
    ]) {
      try {
        return _module.lookupFunction<
          Void Function(pdfium.FPDF_FONT),
          void Function(pdfium.FPDF_FONT)
        >(name);
      } catch (_) {
        // 试下一个名字
      }
    }
    return null;
  }

  // --- 逐字定位（实验性 API，pdfium 158+ 才有）-----------------------------
  //
  // FPDFText_SetPositions(text_object, const float* positions, size_t count)：
  // 为一个 text object 的**每个字符**设置相对对象原点的位置（点单位）。首字
  // 有隐含位置 0，所以 N 个字符要给 N-1 个位置。这是唯一能在「一行一个文字
  // 对象」前提下精确落位的接口；手写 TJ/Tm/Td 都会被阅读器切成多行。
  //
  // pdfium_dart 生成的绑定没有它（0.4.x 的 ffigen 头里还没有），这里手工 lookup。
  int Function(Pointer<Void>, Pointer<Float>, int)? _setPositionsLookup;

  /// 是否支持逐字定位（旧 dll 没有这个导出）。
  bool get supportsSetPositions {
    _setPositionsLookup ??= _resolveSetPositions();
    return _setPositionsLookup != null;
  }

  int Function(Pointer<Void>, Pointer<Float>, int)? _resolveSetPositions() {
    try {
      return _module.lookupFunction<
        Int Function(Pointer<Void>, Pointer<Float>, IntPtr),
        int Function(Pointer<Void>, Pointer<Float>, int)
      >('FPDFText_SetPositions');
    } catch (_) {
      return null;
    }
  }

  /// 给 [textObject] 设置逐字位置；[positions] 长度必须等于字符数 - 1。
  /// [positions] 是相对对象原点的点单位横坐标（首字隐含 0，故传的是第 2..N 字）。
  /// 返回 false 表示该 dll 不支持或调用失败（调用方应退回均匀铺字）。
  bool setTextPositions(pdfium.FPDF_PAGEOBJECT textObject, Float32List positions) {
    final fn = _setPositionsLookup ??= _resolveSetPositions();
    if (fn == null || positions.isEmpty) return false;
    final buf = calloc<Float>(positions.length);
    try {
      for (var i = 0; i < positions.length; i++) {
        buf[i] = positions[i];
      }
      return fn(textObject.cast<Void>(), buf, positions.length) != 0;
    } finally {
      calloc.free(buf);
    }
  }

  // --- 生命周期 -------------------------------------------------------------

  bool _initialized = false;

  /// 进程级"已经 InitLibrary 过"的标记。
  ///
  /// FPDF_InitLibrary 是进程全局初始化，其幂等性未经证实（调研报告 §3 明确
  /// 标注未验证），所以不依赖幂等：即使换了一个 [PdfiumFfi] 实例
  /// （[resetForTest] 之后），进程内也只有第一次真正调下去。
  static bool _libraryInitialized = false;

  /// FPDF_InitLibrary()。返回值是 void，所以"成功"只能用 [lastErrorCode]
  /// 是否为 SUCCESS 来判定。
  void initLibrary() {
    if (_initialized) return;
    if (!_libraryInitialized) {
      _api.FPDF_InitLibrary();
      _libraryInitialized = true;
    }
    _initialized = true;
  }

  /// FPDF_DestroyLibrary()。
  void destroyLibrary() {
    if (!_initialized) return;
    _api.FPDF_DestroyLibrary();
    _initialized = false;
    _libraryInitialized = false;
  }

  bool get initialized => _initialized;

  /// FPDF_GetLastError() 的原始值。
  int get lastErrorCode => _api.FPDF_GetLastError();

  /// 错误码的可读文本。
  String get lastErrorMessage => FpdfErrorCode.describe(lastErrorCode);

  // --- 便捷包装 -------------------------------------------------------------

  void closeTextPage(pdfium.FPDF_TEXTPAGE textPage) => _closeTextPage(textPage);

  /// 释放 FPDFText_LoadFont 造的字体对象（找不到导出时静默跳过）。
  void closeFont(pdfium.FPDF_FONT font) {
    final close = _closeFontLookup ??= _resolveCloseFont();
    close?.call(font);
  }

  /// 读取整个 text page 的文本（UTF-16 缓冲 -> Dart String）。
  String textPageToString(pdfium.FPDF_TEXTPAGE textPage) {
    final count = _api.FPDFText_CountChars(textPage);
    if (count <= 0) return '';
    final buf = calloc<UnsignedShort>(count + 1);
    try {
      final written = _api.FPDFText_GetText(textPage, 0, count, buf);
      if (written <= 0) return '';
      // written 含结尾 NUL。
      return String.fromCharCodes(buf.cast<Uint16>().asTypedList(written - 1));
    } finally {
      calloc.free(buf);
    }
  }
}

// ---------------------------------------------------------------------------
// PE VS_VERSIONINFO 读取（只为一个数字：pdfium 自己的 FileVersion）
// ---------------------------------------------------------------------------

class _PeSection {
  const _PeSection(
    this.virtualAddress,
    this.virtualSize,
    this.rawOffset,
    this.rawSize,
  );

  final int virtualAddress;
  final int virtualSize;
  final int rawOffset;
  final int rawSize;
}

/// 从 PE 映像里读出 "主.次.构建.修订" 形式的 FileVersion；读不到返回 null。
String? readPeFileVersion(Uint8List bytes) {
  if (bytes.length < 0x40) return null;
  final bd = ByteData.sublistView(bytes);
  final pe = bd.getUint32(0x3C, Endian.little);
  if (pe + 24 > bytes.length) return null;
  if (bytes[pe] != 0x50 || bytes[pe + 1] != 0x45) return null; // 'PE'
  final coff = pe + 4;
  final numSections = bd.getUint16(coff + 2, Endian.little);
  final optSize = bd.getUint16(coff + 16, Endian.little);
  final opt = coff + 20;
  if (opt + 2 > bytes.length) return null;
  final magic = bd.getUint16(opt, Endian.little);
  final dataDir = opt + (magic == 0x20B ? 112 : 96);
  if (dataDir + 20 > bytes.length) return null;
  final rsrcRva = bd.getUint32(dataDir + 16, Endian.little);
  if (rsrcRva == 0) return null;

  final sections = <_PeSection>[];
  final sectionTable = opt + optSize;
  for (var i = 0; i < numSections; i++) {
    final o = sectionTable + i * 40;
    if (o + 40 > bytes.length) return null;
    sections.add(
      _PeSection(
        bd.getUint32(o + 12, Endian.little),
        bd.getUint32(o + 8, Endian.little),
        bd.getUint32(o + 20, Endian.little),
        bd.getUint32(o + 16, Endian.little),
      ),
    );
  }

  int? rvaToOffset(int rva) {
    for (final s in sections) {
      final size = s.virtualSize > s.rawSize ? s.virtualSize : s.rawSize;
      if (rva >= s.virtualAddress && rva < s.virtualAddress + size) {
        return s.rawOffset + (rva - s.virtualAddress);
      }
    }
    return null;
  }

  final base = rvaToOffset(rsrcRva);
  if (base == null) return null;

  // 资源树三层：类型 -> 名字 -> 语言，最后一层的叶子指向数据项。
  List<_ResEntry> entries(int dirOffset) {
    final out = <_ResEntry>[];
    if (dirOffset + 16 > bytes.length) return out;
    final named = bd.getUint16(dirOffset + 12, Endian.little);
    final ids = bd.getUint16(dirOffset + 14, Endian.little);
    for (var i = 0; i < named + ids; i++) {
      final e = dirOffset + 16 + i * 8;
      if (e + 8 > bytes.length) break;
      final nameField = bd.getUint32(e, Endian.little);
      final offField = bd.getUint32(e + 4, Endian.little);
      final isSubdir = (offField & 0x80000000) != 0;
      out.add(
        _ResEntry(
          (nameField & 0x80000000) != 0 ? null : (nameField & 0xFFFF),
          isSubdir ? base + (offField & 0x7FFFFFFF) : null,
          isSubdir ? null : base + offField,
        ),
      );
    }
    return out;
  }

  const rtVersion = 16;
  int? dir;
  for (final t in entries(base)) {
    if (t.id == rtVersion && t.subdir != null) {
      dir = t.subdir;
      break;
    }
  }
  if (dir == null) return null;

  dir = entries(
    dir,
  ).where((e) => e.subdir != null).map((e) => e.subdir!).firstOrNull;
  if (dir == null) return null;

  final dataEntry = entries(
    dir,
  ).where((e) => e.data != null).map((e) => e.data!).firstOrNull;
  if (dataEntry == null) return null;

  final dataRva = bd.getUint32(dataEntry, Endian.little);
  final dataSize = bd.getUint32(dataEntry + 4, Endian.little);
  final blob = rvaToOffset(dataRva);
  if (blob == null || blob + dataSize > bytes.length || dataSize < 40) {
    return null;
  }

  // VS_FIXEDFILEINFO 签名 0xFEEF04BD，紧跟 strucVersion、fileVersionMS/LS。
  for (var o = blob; o + 24 <= blob + dataSize; o += 4) {
    if (bd.getUint32(o, Endian.little) != 0xFEEF04BD) continue;
    final ms = bd.getUint32(o + 8, Endian.little);
    final ls = bd.getUint32(o + 12, Endian.little);
    return '${ms >> 16}.${ms & 0xFFFF}.${ls >> 16}.${ls & 0xFFFF}';
  }
  return null;
}

class _ResEntry {
  const _ResEntry(this.id, this.subdir, this.data);

  /// 数字 id；字符串名字的项为 null。
  final int? id;

  /// 子目录的绝对文件偏移。
  final int? subdir;

  /// 数据项的绝对文件偏移。
  final int? data;
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final it = iterator;
    return it.moveNext() ? it.current : null;
  }
}
