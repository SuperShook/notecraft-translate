// Notecraft · EPUB 嵌入字体（@font-face）——解析与按书注册的纯 Dart 层
//
// 范围（刻意很小）：
//   · 只认 EPUB 包内的 TTF / OTF（truetype / opentype，或省略 format 时看扩展名）。
//   · `local(...)` 只记名字、从不加载系统字体；WOFF/WOFF2/EOT/SVG/remote/data: 一律跳过。
//   · 路径相对**声明它的那份 CSS**解析：外链样式表相对 .css 文件，<style> 相对章节。
//   · 每本书一个 [EpubFontRegistry] 保存作者别名 → 字面的映射；真正交给 FontLoader 的
//     运行时族名由进程级 [EpubProcessFontCache] 按**实际字体字节的 SHA-256** 分配。
//     相同字节（重开同书/第二本书复用同一文件）沿用第一次的族名，不再注册；不同字节
//     即使作者 alias 相同也各用各的运行时族名。第一本加载的书仍以 bookId 命名，便于诊断。
//
// 原版 Flutter 的 FontLoader 只能加载、不能卸载；接入定制引擎的原生注销桥时，
// 每份成功注册的字体由 [EpubProcessFontCache] 记使用者租约，最后一本书退出才注销。
// 无桥时沿用原版行为：源 dispose 不减计数、不清缓存，缓存只留摘要/族名/字节数，
// 不扣着原始 Uint8List；各 registry 的 loadedFaceCount/loadedBytes 只记自己新交给
// loader 的部分，reusedFaceCount 记复用已验证字体的部分。失败不缓存，下次可重试。

import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

typedef EpubFontFamilyLoader = Future<void> Function(
  String family,
  Uint8List bytes,
);

typedef EpubFontBytesReader = Uint8List? Function(String path);

/// Native unregister + font-cache trim. Supplied only by a custom engine
/// exposing the unload bridge; null keeps stock Flutter's load-only behavior.
typedef EpubFontUnloader = void Function(String runtimeFamily);

class EpubFontSource {
  const EpubFontSource({
    required this.url,
    required this.path,
    required this.format,
  });

  /// CSS 里写的原始地址（去掉引号/空白）。
  final String url;

  /// 相对声明 CSS 归一化后的 zip 内路径。
  final String path;

  /// `ttf` 或 `otf`。
  final String format;
}

class EpubFontFace {
  const EpubFontFace({
    required this.family,
    required this.weight,
    required this.style,
    required this.sources,
    required this.localNames,
    this.ignoredSources = 0,
  });

  /// 作者 CSS 的 font-family 名（去掉引号，保留原大小写）。
  final String family;

  /// 100..900；缺省 400，normal=400 / bold=700。
  final int weight;

  /// `normal` 或 `italic`。
  final String style;

  /// 支持的包内 TTF/OTF 候选，按 src 顺序；前一个读不到就试下一个。
  final List<EpubFontSource> sources;

  /// `local(...)` 名字 —— 只做诊断，不加载。
  final List<String> localNames;

  /// 被忽略的 src 项数（local 不计入；woff/外链/坏格式计入）。
  final int ignoredSources;
}

/// 相对声明它的 CSS 文件解析 URL。[baseFilePath] 是 CSS 自己的 zip 路径
/// （内联 `<style>` 时是章节路径）。越出包根、远程地址返回 null。
String? epubRelativeResourcePath(String baseFilePath, String rawUrl) {
  String url = rawUrl.trim();
  if (url.length >= 2 &&
      ((url.startsWith('"') && url.endsWith('"')) ||
          (url.startsWith("'") && url.endsWith("'")))) {
    url = url.substring(1, url.length - 1).trim();
  }
  if (url.isEmpty) return null;
  final String lower = url.toLowerCase();
  if (lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('file:') ||
      lower.startsWith('data:') ||
      lower.startsWith('//')) {
    return null;
  }
  // 去掉 ?query / #fragment 再走路径。
  final int q = url.indexOf(RegExp(r'[?#]'));
  if (q >= 0) url = url.substring(0, q);
  url = url.replaceAll('\\', '/');
  try {
    url = Uri.decodeComponent(url);
  } catch (_) {
    // 非法百分号序列：按字面处理。
  }
  final List<String> out = <String>[];
  if (!url.startsWith('/')) {
    final String baseDir = baseFilePath.contains('/')
        ? baseFilePath.substring(0, baseFilePath.lastIndexOf('/'))
        : '';
    for (final String seg in baseDir.split('/')) {
      if (seg.isNotEmpty) out.add(seg);
    }
  }
  for (final String seg in url.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (out.isEmpty) return null;
      out.removeLast();
    } else {
      out.add(seg);
    }
  }
  return out.isEmpty ? null : out.join('/');
}

/// CSS `font-family` 值 → 作者栈（按逗号切，去引号；泛名保留由注册表忽略）。
List<String>? parseFontFamilyStack(String value) {
  final List<String> out = <String>[];
  final List<String> parts = splitCssTopLevel(value, ',');
  for (final String raw in parts) {
    String s = raw.trim();
    if (s.isEmpty) continue;
    if (s.length >= 2 &&
        ((s.startsWith('"') && s.endsWith('"')) ||
            (s.startsWith("'") && s.endsWith("'")))) {
      s = s.substring(1, s.length - 1).trim();
      s = s.replaceAll(r'\"', '"').replaceAll(r"\'", "'");
    }
    if (s.isEmpty) continue;
    if (!out.contains(s)) out.add(s);
  }
  return out.isEmpty ? null : out;
}

/// 按顶层分隔符切 CSS 片段：括号/引号里的分隔符不算。
List<String> splitCssTopLevel(String input, String separator) {
  final List<String> out = <String>[];
  final StringBuffer buf = StringBuffer();
  int depth = 0;
  String? quote;
  for (int i = 0; i < input.length; i++) {
    final String ch = input[i];
    if (quote != null) {
      buf.write(ch);
      if (ch == r'\' && i + 1 < input.length) {
        buf.write(input[++i]);
      } else if (ch == quote) {
        quote = null;
      }
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
      buf.write(ch);
    } else if (ch == '(') {
      depth++;
      buf.write(ch);
    } else if (ch == ')') {
      if (depth > 0) depth--;
      buf.write(ch);
    } else if (ch == separator && depth == 0) {
      out.add(buf.toString());
      buf.clear();
    } else {
      buf.write(ch);
    }
  }
  out.add(buf.toString());
  return out;
}

String _unquote(String s) {
  String v = s.trim();
  if (v.length >= 2 &&
      ((v.startsWith('"') && v.endsWith('"')) ||
          (v.startsWith("'") && v.endsWith("'")))) {
    v = v.substring(1, v.length - 1).trim();
  }
  return v.replaceAll(r'\"', '"').replaceAll(r"\'", "'");
}

int _faceWeight(String raw) {
  final String v = raw.trim().toLowerCase();
  if (v == 'bold' || v == 'bolder') return 700;
  if (v == 'normal' || v == 'lighter' || v.isEmpty) return 400;
  final RegExpMatch? m = RegExp(r'^\d+(?:\.\d+)?').firstMatch(v);
  if (m == null) return 400;
  final double? n = double.tryParse(m.group(0)!);
  if (n == null) return 400;
  // 可变字重范围（`font-weight: 100 900`）取常规实例 400。
  if (v.contains(' ') && v.split(RegExp(r'\s+')).length >= 2) return 400;
  return n.round().clamp(100, 1000);
}

String _faceStyle(String raw) {
  final String v = raw.trim().toLowerCase();
  if (v.startsWith('italic') || v.startsWith('oblique')) return 'italic';
  return 'normal';
}

/// 解析一段 CSS 里所有的 `@font-face`。不认识/坏掉的块静默跳过（不抛）。
List<EpubFontFace> parseEpubFontFaces(String css, {String basePath = ''}) {
  final String src = css.replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '');
  final List<EpubFontFace> out = <EpubFontFace>[];
  final RegExp head = RegExp(r'@font-face\b', caseSensitive: false);
  int from = 0;
  while (from < src.length) {
    final RegExpMatch? m = head.firstMatch(src.substring(from));
    if (m == null) break;
    int i = from + m.end;
    from = i;
    while (i < src.length && src[i].trim().isEmpty) {
      i++;
    }
    if (i >= src.length || src[i] != '{') continue;
    final int start = i + 1;
    int depth = 1;
    String? quote;
    int j = start;
    for (; j < src.length; j++) {
      final String ch = src[j];
      if (quote != null) {
        if (ch == r'\' && j + 1 < src.length) {
          j++;
        } else if (ch == quote) {
          quote = null;
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        quote = ch;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) break;
      }
    }
    if (depth != 0) break;
    from = j + 1;
    final EpubFontFace? face = _parseFontFaceBlock(
      src.substring(start, j),
      basePath,
    );
    if (face != null) out.add(face);
  }
  return out;
}

EpubFontFace? _parseFontFaceBlock(String body, String basePath) {
  String? familyRaw;
  String? weightRaw;
  String? styleRaw;
  String? srcRaw;
  // 声明按顶层 `;` 切；值里可能带引号/括号（src 的 url(...)）。
  for (final String decl in splitCssTopLevel(body, ';')) {
    final int colon = decl.indexOf(':');
    if (colon < 0) continue;
    final String prop = decl.substring(0, colon).trim().toLowerCase();
    final String value = decl.substring(colon + 1).trim();
    if (value.isEmpty) continue;
    switch (prop) {
      case 'font-family':
        familyRaw = value;
      case 'font-weight':
        weightRaw = value;
      case 'font-style':
        styleRaw = value;
      case 'src':
        srcRaw = value;
    }
  }
  if (familyRaw == null || srcRaw == null) return null;
  final String family = _unquote(splitCssTopLevel(familyRaw, ',').first);
  if (family.isEmpty) return null;

  final List<EpubFontSource> sources = <EpubFontSource>[];
  final List<String> localNames = <String>[];
  int ignored = 0;
  for (final String rawItem in splitCssTopLevel(srcRaw, ',')) {
    final String item = rawItem.trim();
    if (item.isEmpty) continue;
    final String lower = item.toLowerCase();
    if (lower.startsWith('local(')) {
      final int close = item.indexOf(')');
      if (close > 6) {
        final String name = _unquote(item.substring(6, close));
        if (name.isNotEmpty) localNames.add(name);
      }
      continue;
    }
    if (!lower.startsWith('url(')) {
      ignored++;
      continue;
    }
    // url(...) 的参数可能在引号里带 ')'：逐字符找配对的 ')'。
    int close = -1;
    String? q;
    for (int k = 4; k < item.length; k++) {
      final String ch = item[k];
      if (q != null) {
        if (ch == r'\' && k + 1 < item.length) {
          k++;
        } else if (ch == q) {
          q = null;
        }
      } else if (ch == '"' || ch == "'") {
        q = ch;
      } else if (ch == ')') {
        close = k;
        break;
      }
    }
    if (close < 0) {
      ignored++;
      continue;
    }
    final String url = _unquote(item.substring(4, close));
    final String rest = item.substring(close + 1).trim();
    String? format;
    final RegExpMatch? fm = RegExp(
      r'format\(\s*([^)]*)\)',
      caseSensitive: false,
    ).firstMatch(rest);
    if (fm != null) {
      format = _unquote(fm.group(1)!.split(',').first).toLowerCase();
    }
    // 没写 format 时只看扩展名；写了就只认 truetype/opentype 且扩展名仍须 ttf/otf。
    const Set<String> okFormats = <String>{
      'truetype',
      'opentype',
      'ttf',
      'otf',
    };
    if (format != null && !okFormats.contains(format)) {
      ignored++;
      continue;
    }
    final String pathOnly = url.split(RegExp(r'[?#]')).first.toLowerCase();
    final String ext = pathOnly.endsWith('.ttf')
        ? 'ttf'
        : pathOnly.endsWith('.otf')
        ? 'otf'
        : '';
    if (ext.isEmpty) {
      ignored++;
      continue;
    }
    final String? path = epubRelativeResourcePath(basePath, url);
    if (path == null) {
      ignored++;
      continue;
    }
    sources.add(EpubFontSource(url: url, path: path, format: ext));
  }
  return EpubFontFace(
    family: family,
    weight: _faceWeight(weightRaw ?? ''),
    style: _faceStyle(styleRaw ?? ''),
    sources: List<EpubFontSource>.unmodifiable(sources),
    localNames: List<String>.unmodifiable(localNames),
    ignoredSources: ignored,
  );
}

class _EpubCachedFont {
  _EpubCachedFont({required this.runtimeFamily, required this.byteLength});

  final String runtimeFamily;
  final int byteLength;
  int leases = 0;
}

class _EpubFontLease {
  const _EpubFontLease({
    required this.cacheKey,
    required this.runtimeFamily,
    required this.freshlyLoaded,
  });

  final String cacheKey;
  final String runtimeFamily;
  final bool freshlyLoaded;
}

class _EpubFontLoadFailure implements Exception {
  const _EpubFontLoadFailure(this.runtimeFamily, this.cause);

  final String runtimeFamily;
  final Object cause;

  @override
  String toString() => '$cause';
}

/// 进程级嵌入字体注册缓存：内容（长度 + SHA-256）→ 已成功注册的 Flutter 运行时族名。
///
/// 只缓存成功结果；在途的同一内容共享一次 loader 调用（single-flight），失败即撤掉在途项，
/// 不写成功表，后续可重试。每个成功注册的字面有使用者租约；[unloader] 存在时最后使用者在
/// [release] 注销。无原生注销桥（原版 Flutter）则保留成功表，沿用只加载行为。
class EpubProcessFontCache {
  EpubProcessFontCache({this.unloader});

  /// 无原生桥（原版 SDK / 旧测试）的默认内存账本。

  /// 生产默认实例。测试可给 registry 注入独立 cache，或 resetShared 隔离用例。
  static final EpubProcessFontCache shared = EpubProcessFontCache();

  /// 仅供测试隔离：丢掉摘要/族名账本并清零本实例统计。不影响引擎里已加载字体。
  static void resetShared() => shared._reset();

  /// 原生注销桥；只有定制引擎可用时由应用入口设置。
  EpubFontUnloader? unloader;

  /// Optional native counters installed with [unloader] for lifecycle logs.
  int Function()? nativeRetainedFontBytes;
  int Function()? nativeRetainedFontBuffers;
  int Function()? nativeDynamicTypefaces;
  void Function()? nativeGpuCachePurge;

  String get nativeFontStats {
    final int Function()? types = nativeDynamicTypefaces;
    if (types == null) return '';
    return ' nativeTypes=${types()} nativeBytes=${nativeRetainedFontBytes?.call()}'
        ' nativeBuffers=${nativeRetainedFontBuffers?.call()}';
  }

  final Map<String, _EpubCachedFont> _byDigest = <String, _EpubCachedFont>{};
  final Map<String, Future<_EpubCachedFont>> _inFlight =
      <String, Future<_EpubCachedFont>>{};
  final List<String> _pendingTrim = <String>[];
  int _loadedFaceCount = 0;
  int _loadedBytes = 0;
  int _unloadedFaceCount = 0;
  int _trimmedFaceCount = 0;

  /// 本实例自创建/上次 reset 起，真正成功交给 loader 的字面数（每份不同内容一次）。
  int get loadedFaceCount => _loadedFaceCount;

  /// 这些成功加载的原始字体字节总数。
  int get loadedBytes => _loadedBytes;

  /// 已成功注册、仍在使用或等待 trim 的不同字体数。
  int get uniqueFontCount => _byDigest.length;

  /// 已从查找表注销的不同字体次数。
  int get unloadedFaceCount => _unloadedFaceCount;

  /// 已执行过延迟 cache trim 的次数（诊断用）。
  int get trimmedFaceCount => _trimmedFaceCount;

  /// 已注销、等待旧排版/图片引用退场后再次清字形缓存的族数。
  int get pendingTrimCount => _pendingTrim.length;

  /// 原生注销桥存在时才启用租约回收；否则保留只加载缓存。
  bool get canUnload => unloader != null;

  /// Current lease holders for [runtimeFamily] (diagnostic/test).
  int leasesForFamily(String runtimeFamily) {
    int total = 0;
    for (final _EpubCachedFont e in _byDigest.values) {
      if (e.runtimeFamily == runtimeFamily) total += e.leases;
    }
    return total;
  }

  void _reset() {
    _byDigest.clear();
    _inFlight.clear();
    _pendingTrim.clear();
    _loadedFaceCount = 0;
    _loadedBytes = 0;
    _unloadedFaceCount = 0;
    _trimmedFaceCount = 0;
  }

  Future<_EpubFontLease> _acquire(
    Uint8List bytes, {
    required String Function() allocateRuntime,
    required EpubFontFamilyLoader loader,
  }) async {
    final String digest = sha256.convert(bytes).toString();
    final String key = '${bytes.length}:$digest';
    final _EpubCachedFont? hit = _byDigest[key];
    if (hit != null) {
      hit.leases++;
      return _EpubFontLease(
        cacheKey: key,
        runtimeFamily: hit.runtimeFamily,
        freshlyLoaded: false,
      );
    }
    final Future<_EpubCachedFont>? existing = _inFlight[key];
    if (existing != null) {
      final _EpubCachedFont entry = await existing;
      entry.leases++;
      return _EpubFontLease(
        cacheKey: key,
        runtimeFamily: entry.runtimeFamily,
        freshlyLoaded: false,
      );
    }
    final String runtime = allocateRuntime();
    final Future<_EpubCachedFont> own = _load(key, runtime, bytes, loader);
    _inFlight[key] = own;
    try {
      final _EpubCachedFont entry = await own;
      entry.leases++;
      return _EpubFontLease(
        cacheKey: key,
        runtimeFamily: entry.runtimeFamily,
        freshlyLoaded: true,
      );
    } finally {
      _inFlight.remove(key)?.ignore();
    }
  }

  Future<_EpubCachedFont> _load(
    String key,
    String runtime,
    Uint8List bytes,
    EpubFontFamilyLoader loader,
  ) async {
    try {
      await loader(runtime, bytes);
    } catch (e) {
      // 不写 _byDigest：失败不缓存；在途 future 以带族名的失败结束，等待者各自记失败。
      throw _EpubFontLoadFailure(runtime, e);
    }
    final _EpubCachedFont entry = _EpubCachedFont(
      runtimeFamily: runtime,
      byteLength: bytes.length,
    );
    _byDigest[key] = entry;
    _loadedFaceCount++;
    _loadedBytes += bytes.length;
    return entry;
  }

  /// Drop one registry's lease on [key]. The last lease unregisters the family;
  /// font bytes held by old paragraphs/pictures can only release after those
  /// owners are gone, so a later [trimPending] is still required.
  void release(String key) {
    final _EpubCachedFont? entry = _byDigest[key];
    if (entry == null) return;
    if (entry.leases > 0) entry.leases--;
    final EpubFontUnloader? unload = unloader;
    if (entry.leases > 0 || unload == null) return;
    _byDigest.remove(key);
    _unloadedFaceCount++;
    unload(entry.runtimeFamily);
    if (!_pendingTrim.contains(entry.runtimeFamily)) {
      _pendingTrim.add(entry.runtimeFamily);
    }
  }

  /// Bytes belonging to fonts that still hold a live lease.
  int get activeFontBytes {
    int total = 0;
    for (final _EpubCachedFont e in _byDigest.values) {
      total += e.byteLength;
    }
    return total;
  }

  /// Old paragraphs/pictures can outlive their book until Dart GC releases
  /// them. Native counters distinguish that transient retention from active
  /// registered fonts so trim can be retried at the right time.
  bool get hasRetiredNativeFonts {
    final int Function()? bytes = nativeRetainedFontBytes;
    final int Function()? buffers = nativeRetainedFontBuffers;
    if (bytes == null || buffers == null) return false;
    return bytes() > activeFontBytes || buffers() > _byDigest.length;
  }

  /// Second-pass cache trim after the retired widgets/pictures released their
  /// references. Safe to call repeatedly; no-op on stock Flutter. With native
  /// counters, keep pending while unreachable old owners still pin font data.
  int trimPending() {
    final EpubFontUnloader? unload = unloader;
    if (unload == null || _pendingTrim.isEmpty) return 0;
    final List<String> trim = List<String>.of(_pendingTrim);
    _pendingTrim.clear();
    for (final String family in trim) {
      unload(family);
      _trimmedFaceCount++;
    }
    if (hasRetiredNativeFonts) {
      _pendingTrim.addAll(trim);
      nativeGpuCachePurge?.call();
    }
    return trim.length;
  }
}

/// 已成功解析并可用的一个字面。运行时族名按内容由进程缓存分配：首次加载时带 bookId 单调，
/// 相同字体字节跨 registry 复用同一个族名。
class EpubRegisteredFace {
  const EpubRegisteredFace({
    required this.family,
    required this.weight,
    required this.style,
    required this.runtimeFamily,
    required this.path,
    required this.byteLength,
  });

  final String family;
  final int weight;
  final String style;
  final String runtimeFamily;
  final String path;
  final int byteLength;

  Map<String, Object?> toJson() => <String, Object?>{
    'family': family,
    'weight': weight,
    'style': style,
    'runtimeFamily': runtimeFamily,
    'path': path,
    'bytes': byteLength,
  };
}

/// 一个实际要排版/测量的文字 run 对作者字体栈的需求（来自解析后保留的 TextRun，
/// 权重是排版层最终生效值：显式 font-weight、<b>/标题/表头的块级默认都已折算）。
///
/// 只描述需求，不持有文字或字体字节。作者栈里每个已声明的嵌入族都可能成为回退链的一环，
/// 因此选择时逐个族保留它会用的那个字面——不是只取栈首。
class EpubFontUsage {
  const EpubFontUsage({
    required this.stack,
    required this.weight,
    required this.italic,
  });

  final List<String>? stack;
  final int weight;
  final bool italic;
}

/// 每本书一份。纯 Dart：真正的加载动作由注入的 [loader] 完成（生产是 Flutter FontLoader）。
class EpubFontRegistry {
  EpubFontRegistry({
    required this.bookId,
    this.loader,
    EpubProcessFontCache? cache,
  }) : cache = cache ?? EpubProcessFontCache.shared;

  /// 书的单调编号（EpubBook.imageEpoch）——首次实际注册新字体时用于命名运行时族名。
  final int bookId;

  EpubFontFamilyLoader? loader;

  /// 进程级已加载字体账本；默认全进程共享，测试可注入独立实例。
  final EpubProcessFontCache cache;

  final List<EpubRegisteredFace> _faces = <EpubRegisteredFace>[];
  final Map<String, List<EpubRegisteredFace>> _byFamily =
      <String, List<EpubRegisteredFace>>{};
  final Set<String> _seenDescriptors = <String>{};
  final List<String> diagnostics = <String>[];
  final List<String> _leaseKeys = <String>[];

  int _nextIndex = 0;
  int _freshLoads = 0;
  int _reused = 0;

  /// 本 registry 实际新交给 FontLoader 的字面数（不含复用进程缓存中的族）。只增不减。
  int get loadedFaceCount => _freshLoads;

  /// 兼容别名：同 [loadedFaceCount]。
  int get freshlyLoadedFaceCount => _freshLoads;

  /// 本 registry 直接复用既有进程缓存、没有再调用 loader 的字面数。
  int get reusedFaceCount => _reused;

  /// 本 registry 已可用的全部字面数（新加载 + 复用）；按书别名/字重/斜体仍各自可查。
  int get totalFaceCount => _faces.length;

  /// 本 registry 新交给 FontLoader 的原始字体字节总数（复用部分不计）。
  int loadedBytes = 0;

  /// 调用 loader 但抛异常的次数。
  int failedLoads = 0;

  /// 读过但被跳过的声明数（文件缺失/不是 TTF/OTF、格式不支持、无 loader……）。
  int skippedFaces = 0;

  /// [register] 传了 usedBy 时，声明存在但实际排版需求没有选中的声明数：不读字节、不注册、
  /// 不调用 loader，也不计入 skippedFaces（那是坏声明）。逐章重复声明会重复计数。
  int unusedFaces = 0;

  List<EpubRegisteredFace> get registeredFaces =>
      List<EpubRegisteredFace>.unmodifiable(_faces);

  bool get isEmpty => _faces.isEmpty;

  static String _descriptorKey(EpubFontFace face) {
    final String family = face.family.trim();
    return '${family.toLowerCase()}|${face.weight}|${face.style}';
  }

  /// 对每个实际 usage、作者栈里的每个已声明嵌入族，按与最终注册后选面完全相同的规则
  /// （先同字形，再最近字重，平局取更重）选出唯一字面。返回这次声明中真正会被用到的描述符。
  static Set<String> _usedDescriptorKeys(
    List<EpubFontFace> declared,
    Iterable<EpubFontUsage> usedBy,
  ) {
    final Map<String, List<({String key, EpubFontFace face})>> byFamily =
        <String, List<({String key, EpubFontFace face})>>{};
    final Set<String> firstDeclared = <String>{};
    for (final EpubFontFace face in declared) {
      final String key = _descriptorKey(face);
      if (!firstDeclared.add(key)) continue; // 同描述符重复声明：第一份胜，旧语义不变。
      byFamily
          .putIfAbsent(
            face.family.trim().toLowerCase(),
            () => <({String key, EpubFontFace face})>[],
          )
          .add((key: key, face: face));
    }
    final Set<String> needed = <String>{};
    for (final EpubFontUsage usage in usedBy) {
      final List<String>? stack = usage.stack;
      if (stack == null || stack.isEmpty) continue;
      for (final String raw in stack) {
        final List<({String key, EpubFontFace face})>? candidates =
            byFamily[raw.trim().toLowerCase()];
        if (candidates == null || candidates.isEmpty) continue;
        final String wantStyle = usage.italic ? 'italic' : 'normal';
        List<({String key, EpubFontFace face})> same = candidates
            .where(
              (({String key, EpubFontFace face}) c) =>
                  c.face.style == wantStyle,
            )
            .toList();
        if (same.isEmpty)
          same = List<({String key, EpubFontFace face})>.of(candidates);
        same.sort((
          ({String key, EpubFontFace face}) a,
          ({String key, EpubFontFace face}) b,
        ) {
          final int da = (a.face.weight - usage.weight).abs();
          final int db = (b.face.weight - usage.weight).abs();
          if (da != db) return da.compareTo(db);
          return b.face.weight.compareTo(a.face.weight);
        });
        needed.add(same.first.key);
      }
    }
    return needed;
  }

  /// 把解析到的 @font-face 注册进本书记忆。同一 (family, weight, style) 只处理第一次
  /// （同一份 CSS 每章重解析不会重复加载）。不同字节用新族名；相同内容走进程缓存。
  /// 单条失败只记诊断，不抛。
  ///
  /// [usedBy] 为 null 保留旧语义：本次声明的每个字面都尝试注册（直接调 register 的调用者/
  /// 测试不变）。真实排版路径传入解析后保留的可见文字 run 需求：仅注册某个实际需求会选中的
  /// 字面；未用声明不读字节、不占描述符，之后章节真用到时仍可加载。新注册进 `_byFamily`
  /// 的集合是旧全量集合的子集，且对每个实际需求都包含旧算法会选的那一个，因此最终
  /// `authorFamilyChain` 对实际文字逐族选出的字面与全量注册相同。
  Future<void> register(
    Iterable<EpubFontFace> faces, {
    required EpubFontBytesReader readBytes,
    Iterable<EpubFontUsage>? usedBy,
  }) async {
    final List<EpubFontFace> declared = faces is List<EpubFontFace>
        ? faces
        : faces.toList();
    final Set<String>? needed = usedBy == null
        ? null
        : _usedDescriptorKeys(declared, usedBy);
    for (final EpubFontFace face in declared) {
      final String family = face.family.trim();
      final String key = _descriptorKey(face);
      if (needed != null && !needed.contains(key)) {
        unusedFaces++;
        continue;
      }
      if (!_seenDescriptors.add(key)) continue;
      final EpubFontFamilyLoader? load = loader;
      if (load == null) {
        skippedFaces++;
        diagnostics.add('no-loader: $family (${face.weight}/${face.style})');
        continue;
      }
      if (face.sources.isEmpty) {
        skippedFaces++;
        diagnostics.add(
          'no-supported-source: $family (${face.weight}/${face.style})'
          ' local=${face.localNames.length} ignored=${face.ignoredSources}',
        );
        continue;
      }
      Uint8List? bytes;
      String? usedPath;
      for (final EpubFontSource s in face.sources) {
        Uint8List? b;
        try {
          b = readBytes(s.path);
        } catch (_) {
          b = null;
        }
        if (b == null || b.isEmpty) continue;
        if (!_looksLikeSfnt(b)) {
          diagnostics.add('not-sfnt: ${s.path}');
          continue;
        }
        bytes = b;
        usedPath = s.path;
        break;
      }
      if (bytes == null) {
        skippedFaces++;
        diagnostics.add(
          'no-readable-source: $family (${face.weight}/${face.style})'
          ' tried=${face.sources.map((EpubFontSource s) => s.path).join('|')}',
        );
        continue;
      }
      final _EpubFontLease lease;
      try {
        lease = await cache._acquire(
          bytes,
          allocateRuntime: () => 'NotecraftEpubFont_${bookId}_${_nextIndex++}',
          loader: load,
        );
      } on _EpubFontLoadFailure catch (f) {
        failedLoads++;
        diagnostics.add('load-failed: ${f.runtimeFamily} $usedPath ${f.cause}');
        continue;
      }
      final String runtime = lease.runtimeFamily;
      _leaseKeys.add(lease.cacheKey);
      if (lease.freshlyLoaded) {
        _freshLoads++;
        loadedBytes += bytes.length;
      } else {
        _reused++;
      }
      final EpubRegisteredFace reg = EpubRegisteredFace(
        family: family,
        weight: face.weight,
        style: face.style,
        runtimeFamily: runtime,
        path: usedPath!,
        byteLength: bytes.length,
      );
      _faces.add(reg);
      _byFamily
          .putIfAbsent(family.toLowerCase(), () => <EpubRegisteredFace>[])
          .add(reg);
    }
  }

  static bool _looksLikeSfnt(Uint8List b) {
    if (b.length < 12) return false;
    final int tag = (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
    // 0x00010000 (TrueType), 'OTTO' (CFF OpenType), 'true', 'typ1'.
    return tag == 0x00010000 ||
        tag == 0x4F54544F ||
        tag == 0x74727565 ||
        tag == 0x74797031;
  }

  /// 最后一个使用该书的排版实例退出时调用。有原生注销桥才真正归还租约；
  /// 没有桥时保留原版 Flutter 的已加载表，不影响兼容行为。
  void releaseFonts() {
    if (!cache.canUnload) return;
    final List<String> keys = List<String>.of(_leaseKeys);
    _leaseKeys.clear();
    _faces.clear();
    _byFamily.clear();
    _seenDescriptors.clear();
    for (final String key in keys) {
      cache.release(key);
    }
  }

  /// 作者 font-family 栈 + 当前字重/字形 → 按书运行时族名链。
  ///
  /// 只包含已注册的嵌入字面；未声明/缺文件/仅 local() 的族跳过。整条栈都不可用
  /// 时返回 null，调用方保持读者字体（默认行为不变）。
  List<String>? authorFamilyChain(
    List<String>? stack, {
    int weight = 400,
    bool italic = false,
  }) {
    if (stack == null || stack.isEmpty || _byFamily.isEmpty) return null;
    final List<String> out = <String>[];
    for (final String raw in stack) {
      final List<EpubRegisteredFace>? faces =
          _byFamily[raw.trim().toLowerCase()];
      if (faces == null || faces.isEmpty) continue;
      final EpubRegisteredFace? pick = _selectFace(
        faces,
        weight: weight,
        italic: italic,
      );
      if (pick != null && !out.contains(pick.runtimeFamily)) {
        out.add(pick.runtimeFamily);
      }
    }
    return out.isEmpty ? null : out;
  }

  /// 基础 CSS Fonts 匹配：先找同字形（italic 首选 italic；normal 首选 normal），
  /// 没有同字形才用另一种；同组里取字重最近者，平局取更重的一档。
  static EpubRegisteredFace? _selectFace(
    List<EpubRegisteredFace> faces, {
    required int weight,
    required bool italic,
  }) {
    final String wantStyle = italic ? 'italic' : 'normal';
    List<EpubRegisteredFace> same = faces
        .where((EpubRegisteredFace f) => f.style == wantStyle)
        .toList();
    if (same.isEmpty) same = List<EpubRegisteredFace>.of(faces);
    same.sort((EpubRegisteredFace a, EpubRegisteredFace b) {
      final int da = (a.weight - weight).abs();
      final int db = (b.weight - weight).abs();
      if (da != db) return da.compareTo(db);
      return b.weight.compareTo(a.weight);
    });
    return same.first;
  }
}
