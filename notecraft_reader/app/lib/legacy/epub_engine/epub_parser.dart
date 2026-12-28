// Notecraft · EPUB 解析：把一个 .epub 字节流拆成「元数据 + 章节列表 + 目录」
//
// EPUB 就是一个 zip，规矩藏在里面三层：
//   1. META-INF/container.xml  → 告诉你 OPF 文件在哪（不要假设它是 OEBPS/content.opf）
//   2. OPF (package document)  → metadata / manifest / spine
//   3. spine 里 itemref 的顺序 → 就是正文阅读顺序（这是唯一的权威顺序）
//
// 两个最容易写错的地方，这里都按规范处理了：
//   * **所有路径必须相对 OPF 所在目录解析**，而不是相对 zip 根。很多书把
//     OPF 放在 OEBPS/ 下，manifest 里却写 `Text/ch1.xhtml`，拼出来必须是
//     `OEBPS/Text/ch1.xhtml`。这是最经典的「图片全裂、章节全 404」的原因。
//   * **zip 里的文件名是 URL 编码过的**（空格写成 %20，中文常常是 UTF-8
//     百分号编码）。要用 Uri.decodeComponent 还原再比对，否则含空格或中文
//     的章节永远找不到。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:xml/xml.dart';

import 'epub_fonts.dart';

/// 解析失败。带上足够定位的信息，不要只给一句「解析失败」。
class EpubParseException implements Exception {
  EpubParseException(this.message, {this.detail});

  final String message;
  final String? detail;

  @override
  String toString() => detail == null ? 'EpubParseException: $message' : 'EpubParseException: $message\n$detail';
}

/// manifest 里的一项（一个资源文件）。
class EpubManifestItem {
  EpubManifestItem({
    required this.id,
    required this.href,
    required this.mediaType,
    required this.properties,
    required this.fullPath,
  });

  final String id;

  /// OPF 里写的原始 href（未解码）。
  final String href;
  final String mediaType;

  /// OPF 的 `properties` 属性拆成的集合，用来识别 `nav`。
  final Set<String> properties;

  /// 相对 zip 根的完整路径，已解码。取不到对应文件时为 href 本身。
  final String fullPath;

  bool get isNav => properties.contains('nav');
  bool get isXhtml =>
      mediaType == 'application/xhtml+xml' ||
      mediaType == 'text/html' ||
      mediaType == 'application/x-dtbook+xml';
  bool get isImage => mediaType.startsWith('image/');
  bool get isCss => mediaType == 'text/css';
}

/// spine 里的一项（正文的一节，按顺序构成阅读顺序）。
class EpubSpineItem {
  EpubSpineItem({required this.idref, required this.item, this.linear = true});

  final String idref;

  /// 对应的 manifest 项。idref 指向不存在的项时为 null（这种书是坏的，
  /// 但不要因此整本打不开 —— 跳过它，记一条警告）。
  final EpubManifestItem? item;

  /// `linear="no"` 的项按规范不属于主线阅读顺序（常见于封面、
  /// 版权页、附录）。这里保留标记，由上层决定要不要显示。
  final bool linear;
}

/// OPF 的元数据。
class EpubMetadata {
  EpubMetadata({
    required this.title,
    required this.author,
    required this.language,
    required this.identifier,
    this.publisher,
    this.description,
    this.coverId,
  });

  final String title;
  final String author;
  final String? language;
  final String? identifier;
  final String? publisher;
  final String? description;

  /// `<meta name="cover" content="...">` 指向的 manifest id。
  final String? coverId;
}

/// 解析结果。
class EpubBook {
  /// EpubBook 的单调计数（见 [imageEpoch]）。
  static int _bookEpochCounter = 0;

  EpubBook({
    required this.metadata,
    required this.spine,
    required this.manifest,
    required this.toc,
    required this.warnings,
    required this.epubVersion,
    required this.archive,
    this.sourcePath,
    Uint8List? sourceBytes,
    InputStream? sourceStream,
    required this.opfDir,
    required this.imageEpoch,
    EpubFontRegistry? fontRegistry,
  }) : _sourceStream = sourceStream,
       _sourceBytes = sourceBytes,
       fontRegistry = fontRegistry ?? EpubFontRegistry(bookId: imageEpoch);
  final Uint8List? _sourceBytes;

  final EpubMetadata metadata;
  final List<EpubSpineItem> spine;
  final Map<String, EpubManifestItem> manifest;

  /// 目录。EPUB3 优先读 nav 文档，EPUB2 读 NCX；两个都没有就是空表。
  final List<EpubTocNode> toc;

  /// 解析过程中遇到的、但不致命的问题。上层可以展示，也可以忽略。
  final List<String> warnings;

  /// "2.0" / "3.0"，从 package 的 version 属性取。取不到为 "3.0"。
  final String epubVersion;

  /// 解压后的 zip。资源要按需从里面取，不做全量解压
  /// （有些书几百 MB，全解压到内存会直接 OOM）。
  final Archive archive;

  /// 这本书的磁盘路径（null = 只有字节）。[releaseArchive] 之后只保留它。
  final String? sourcePath;

  /// 从磁盘解析时那条 InputFileStream 的句柄（entry 的字节从这里按偏移读）。
  InputStream? _sourceStream;

  /// archive 是否已经释放；释放后 [readFile] 按路径重开、读完即弃。
  bool _zipReleased = false;

  bool get zipReleased => _zipReleased;

  /// 本**解析实例**的单调编号：官方 ImageCache 的键用它区分「哪本书」。
  ///
  /// 为什么不用 identityHashCode：EpubBook 跨 relayout 复用，但两次
  /// parseEpub（换书）的旧实例释放后，新实例完全可能落在同一地址 ——
  /// 哈希碰撞就是你们在 Picture 缓存上踩过的「纸变了字没变」。
  /// 单调递增物理上不可能重复。
  final int imageEpoch;

  int _sourceRefCount = 0;

  /// 同一解析实例可被多个 EpubBookSource 共用（换字号/换字体/换色）。只有
  /// 最后一个排版实例销毁，才允许归还本书记账的嵌入字体租约。
  void retainFontSource() {
    _sourceRefCount++;
  }

  /// Returns true when this was the last live source of this parsed book.
  bool releaseFontSource() {
    if (_sourceRefCount <= 0) return false;
    _sourceRefCount--;
    return _sourceRefCount == 0;
  }

  /// 本书的嵌入字体账本（运行时族名带 imageEpoch；跨 relayout/reflowWith 复用）。
  final EpubFontRegistry fontRegistry;

  /// OPF 所在目录，相对 zip 根，带结尾斜杠；在根目录时为空串。
  final String opfDir;

  /// 按 zip 路径取文件内容。路径要先按解析规则归一化。
  Uint8List? readFile(String path) {
    if (_zipReleased) return _readFromDisk(path);
    return findFile(path)?.readBytes();
  }

  /// 放掉 zip 与已解压的 entry 副本，只留 [sourcePath]。
  ///
  /// 为什么必须放：字节版里每个 entry 的 rawContent 都是整块 zip buffer 上的
  /// 视图（钉住整本），解压过的副本还被 entry 永久缓存着；路径版虽然按偏移
  /// 懒读、不复制，但也只有关掉才会释放那条文件句柄。一本 80MB 的书排完版
  /// 之后，这些一份都还不回去。[Archive.clearSync] 把每个 ArchiveFile 的
  /// rawContent/content 都 closeSync 掉，随后整个文件表清空。
  ///
  /// 没有路径的书（assets 样书）不释放：释放了就再也读不回来。
  int releaseArchive() {
    if (_zipReleased) return 0;
    final int n = archive.files.length;
    final String? path = sourcePath;
    if (path == null && _sourceBytes == null) {
      debugPrint('[epub zip] release skipped entries=$n (no reopen source)');
      return 0;
    }
    archive.clearSync();
    _sourceStream?.closeSync();
    _sourceStream = null;
    _lowerCaseIndex = null;
    _zipReleased = true;
    debugPrint('[epub zip] release entries=$n path=$path');
    return n;
  }

  /// 释放后按路径重开 zip、读这一条、立刻关掉。
  ///
  /// 图片是按桶懒解码的，这条路会被反复走到 —— 所以探针打时间：一次重开
  /// 若在毫秒级，就不值得为它再把整本 zip 常驻回来。
  Uint8List? _readFromDisk(String path) {
    final String? p = sourcePath;
    final Uint8List? bytes = _sourceBytes;
    if (p == null && bytes == null) return null;
    final bool fromMemory = p == null;
    final Stopwatch sw = Stopwatch()..start();
    InputFileStream? input;
    Archive? zip;
    try {
      if (fromMemory) {
        zip = ZipDecoder().decodeBytes(bytes!);
      } else {
        input = InputFileStream(p);
        zip = ZipDecoder().decodeStream(input);
      }
      final ArchiveFile? f = _lookup(zip, path, null);
      return f?.readBytes();
    } catch (e) {
      debugPrint('[epub zip] reopen failed path=$path（$e）');
      return null;
    } finally {
      zip?.clearSync();
      input?.closeSync();
      debugPrint('[epub zip] reopen path=$path fromMemory=$fromMemory ms=${sw.elapsedMilliseconds}');
    }
  }

  /// 按 zip 路径取文件。
  ///
  /// 先按原样找，再试百分号解码后的；都不中时**忽略大小写**再找一遍。
  /// 最后那一步不是洁癖：不少书（尤其 Windows 上生成、或从 PDF 转过一道的）
  /// manigest 里写 `Images/Cover.jpg`，zip 里存的却是 `images/cover.jpg`，
  /// 原先只做百分号解码，这类书里的图会**整张**消失。
  ArchiveFile? findFile(String path) {
    if (_zipReleased) return null; // 已释放：要字节走 readFile 的重开那条路
    return _lookup(archive, path, _lowerIndex);
  }

  /// 在一份已解开的 zip 里按路径找条目。三条规则只写这一处：
  /// 原样 → 百分号解码 → 忽略大小写。
  static ArchiveFile? _lookup(
    Archive a,
    String path,
    Map<String, ArchiveFile>? lowerIndex,
  ) {
    final String decodedPath = _decodeUriPart(path);
    final direct = a.find(path) ?? a.find(decodedPath);
    if (direct != null) return direct;

    final key = path.toLowerCase();
    final decoded = decodedPath.toLowerCase();
    if (lowerIndex != null) {
      final hit = lowerIndex[key] ?? lowerIndex[decoded];
      if (hit != null) return hit;
    }
    // 索引为 null（重开的那份 zip）时退回线性找：只读一次，不建表。
    for (final f in a.files) {
      final n = f.name.toLowerCase();
      if (n == key || n == decoded) return f;
    }
    return null;
  }

  Map<String, ArchiveFile>? _lowerCaseIndex;

  /// 小写路径 → 文件。第一次用到才建，之后一直复用。
  ///
  /// 不加索引而是每次都 `archive.files` 线性扫的话，一本几百个条目的书
  /// 每取一张图都要重扫一遍。
  Map<String, ArchiveFile> get _lowerIndex => _lowerCaseIndex ??= <String, ArchiveFile>{
        for (final f in archive.files) f.name.toLowerCase(): f,
      };

  /// 按 manifest id 取。
  EpubManifestItem? itemById(String id) => manifest[id];

  /// spine 里 linear=yes 的项，即真正的正文顺序。
  List<EpubSpineItem> get linearSpine =>
      spine.where((s) => s.linear && s.item != null).toList(growable: false);
}

/// 目录节点，可以嵌套（EPUB 的 nav/NCX 都是树）。
class EpubTocNode {
  EpubTocNode({
    required this.title,
    required this.href,
    this.anchor,
    required this.children,
  });

  final String title;

  /// 目标文件，形如 `Text/ch1.xhtml`，相对 OPF 目录。**不含 `#` 锚点**。
  final String href;

  /// href 里 `#` 后面那段元素 id，没有就是 null。
  ///
  /// 必须单独留着：同一处 `href` 会被一章下面的所有小节共用，光靠文件路径
  /// 只能定位到章首页。不过实测不少中文书的目录连 `#` 都没有（小节只是
  /// 同一个文件的兄弟条目），所以它只是**优先**手段，不是唯一手段 ——
  /// 拿不到锚点时上层还要退回按标题文字找页。
  final String? anchor;

  final List<EpubTocNode> children;

  /// 展平成 (标题, 路径, 层级) 三元组，方便和「按页的目录」对接。
  void flatten(int level, void Function(String title, String href, int level) out) {
    out(title, href, level);
    for (final c in children) {
      c.flatten(level + 1, out);
    }
  }
}

/// 解析入口。
///
/// 抛 [EpubParseException] 表示这根本不是一本能读的 EPUB；
/// 只是「某些资源缺失 / 某个 idref 指向空」这类问题走 warnings。
/// 从**字节**解析（assets 里的样书、拖进来的文件都走这条）。
///
/// 没有磁盘路径 ⟹ [EpubBook.releaseArchive] 不会真的释放 zip（释放了就再也
/// 读不回来）。有路径的书用 [parseEpubFile]：那条路不走常驻字节。
EpubBook parseEpub(Uint8List bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (e) {
    throw EpubParseException('这不是一个能解开的 zip 包', detail: '$e');
  }
  return _parseArchive(archive, null, null, bytes);
}

/// 从**磁盘路径**解析：zip 由 InputFileStream 按需读，entry 只在解析时取。
///
/// 与字节版的唯一区别是 archive 的来源，以及解析结果记住了路径 ——
/// 排版完成后可以把 zip 整个放掉、需要时按路径重开（见 [EpubBook.releaseArchive]）。
EpubBook parseEpubFile(String path) {
  final InputFileStream input;
  try {
    input = InputFileStream(path);
  } catch (e) {
    throw EpubParseException('打不开这个文件：$path', detail: '$e');
  }
  try {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(input);
    } catch (e) {
      throw EpubParseException('这不是一个能解开的 zip 包', detail: '$e');
    }
    // 句柄**必须**留着：archive 4.5.2 里每个 entry 的 rawContent 是这条
    // InputFileStream 上的一个视图（InputFileStream.readBytes 返回子流，不是
    // 拷贝），真正的字节要到 readBytes 时才按偏移去读。
    return _parseArchive(archive, path, input);
  } catch (e) {
    // 解析失败就把句柄放掉，别留一条占着文件的流。
    input.closeSync();
    rethrow;
  }
}

EpubBook _parseArchive(Archive archive, String? sourcePath,
    [InputStream? sourceStream, Uint8List? sourceBytes]) {

  final warnings = <String>[];

  // ── 1. container.xml ───────────────────────────────────────────────
  final containerFile = archive.find('META-INF/container.xml') ??
      archive.find('meta-inf/container.xml');
  if (containerFile == null) {
    throw EpubParseException('缺少 META-INF/container.xml，不像是一本 EPUB');
  }

  final containerXml = _parseXml(utf8.decode(containerFile.readBytes()!, allowMalformed: true),
      what: 'META-INF/container.xml');
  final rootfile = containerXml.findAllElements('rootfile').firstOrNull;
  if (rootfile == null) {
    throw EpubParseException('container.xml 里没有 rootfile，找不到 OPF');
  }

  final opfPath = _normalize(rootfile.getAttribute('full-path') ?? '');
  if (opfPath.isEmpty) {
    throw EpubParseException('container.xml 的 rootfile 没写 full-path');
  }

  final opfFile = archive.find(opfPath);
  if (opfFile == null) {
    throw EpubParseException('container.xml 指向的 OPF 不存在：$opfPath');
  }

  // OPF 所在目录（带结尾斜杠）。所有相对路径都相对它解析。
  final slash = opfPath.lastIndexOf('/');
  final opfDir = slash < 0 ? '' : opfPath.substring(0, slash + 1);

  // ── 2. OPF ────────────────────────────────────────────────────────
  final opf = _parseXml(utf8.decode(opfFile.readBytes()!, allowMalformed: true), what: opfPath);

  final packageEl = opf.findAllElements('package').firstOrNull;
  final version = packageEl?.getAttribute('version') ?? '3.0';

  final manifest = <String, EpubManifestItem>{};
  final manifestEl = opf.findAllElements('manifest').firstOrNull;
  if (manifestEl == null) {
    throw EpubParseException('OPF 里没有 manifest');
  }
  for (final item in manifestEl.findElements('item')) {
    final id = item.getAttribute('id');
    final href = item.getAttribute('href');
    if (id == null || href == null) {
      warnings.add('manifest 有一项缺 id 或 href，已跳过');
      continue;
    }
    final decoded = _decodeUriPart(href);
    final fullPath = _join(opfDir, decoded);
    manifest[id] = EpubManifestItem(
      id: id,
      href: href,
      mediaType: item.getAttribute('media-type') ?? '',
      properties: (item.getAttribute('properties') ?? '').split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toSet(),
      fullPath: fullPath,
    );
    if (archive.find(fullPath) == null && !fullPath.contains('#')) {
      warnings.add('manifest 里的文件在 zip 中不存在：$fullPath（id=$id）');
    }
  }

  final spine = <EpubSpineItem>[];
  final spineEl = opf.findAllElements('spine').firstOrNull;
  if (spineEl == null) {
    throw EpubParseException('OPF 里没有 spine，无法确定阅读顺序');
  }
  for (final ref in spineEl.findElements('itemref')) {
    final idref = ref.getAttribute('idref');
    if (idref == null) {
      warnings.add('spine 有一项缺 idref，已跳过');
      continue;
    }
    final item = manifest[idref];
    if (item == null) {
      // 坏书常见：itemref 指向不存在的 manifest id。跳过比整本打不开好。
      warnings.add('spine 引用了 manifest 里不存在的 id：$idref');
      continue;
    }
    spine.add(EpubSpineItem(
      idref: idref,
      item: item,
      linear: (ref.getAttribute('linear') ?? 'yes').toLowerCase() != 'no',
    ));
  }
  if (spine.isEmpty) {
    throw EpubParseException('spine 是空的，这本书没有正文');
  }

  // ── 3. metadata ───────────────────────────────────────────────────
  final metadataEl = opf.findAllElements('metadata').firstOrNull;
  final coverId = _findCoverId(metadataEl, manifest);
  final metadata = EpubMetadata(
    title: _firstText(metadataEl, 'title') ?? _fallbackTitle(opfPath),
    author: _firstText(metadataEl, 'creator') ?? '',
    language: _firstText(metadataEl, 'language'),
    identifier: _firstText(metadataEl, 'identifier'),
    publisher: _firstText(metadataEl, 'publisher'),
    description: _firstText(metadataEl, 'description'),
    coverId: coverId,
  );

  // ── 4. 目录 ───────────────────────────────────────────────────────
  // EPUB3 用 manifest 里 properties="nav" 的那一项；EPUB2 用 spine 的 toc 属性
  // 指向的 NCX。优先 nav（信息更全），没有才退 NCX。
  List<EpubTocNode> toc = const [];
  final navItem = manifest.values.where((i) => i.isNav).firstOrNull;
  if (navItem != null) {
    final navBytes = archive.find(navItem.fullPath)?.readBytes();
    if (navBytes != null) {
      try {
        toc = _parseNavDocument(utf8.decode(navBytes, allowMalformed: true), navItem.fullPath, archive);
      } catch (e) {
        warnings.add('nav 文档解析失败，将尝试 NCX：$e');
      }
    } else {
      warnings.add('manifest 标了 nav 但文件不存在：${navItem.fullPath}');
    }
  }

  if (toc.isEmpty) {
    final ncxId = spineEl.getAttribute('toc');
    final ncxItem = (ncxId != null ? manifest[ncxId] : null) ??
        manifest.values.where((i) => i.mediaType == 'application/x-dtbncx+xml').firstOrNull;
    if (ncxItem != null) {
      final ncxBytes = archive.find(ncxItem.fullPath)?.readBytes();
      if (ncxBytes != null) {
        try {
          toc = _parseNcx(utf8.decode(ncxBytes, allowMalformed: true), ncxItem.fullPath);
        } catch (e) {
          warnings.add('NCX 解析失败：$e');
        }
      }
    }
  }

  if (toc.isEmpty) {
    // 没有目录不算错误，很多书如此。上层会退化成「按章节标题生成」。
    warnings.add('这本书没有可用的目录（既没有 nav 也没有 NCX）');
  }

  return EpubBook(
    metadata: metadata,
    spine: spine,
    manifest: manifest,
    toc: toc,
    warnings: warnings,
    epubVersion: version,
    archive: archive,
    sourcePath: sourcePath,
    sourceBytes: sourceBytes,
    sourceStream: sourceStream,
    opfDir: opfDir,
    imageEpoch: ++EpubBook._bookEpochCounter,
  );
}

// ── 目录解析 ────────────────────────────────────────────────────────────

/// 解析 EPUB3 nav 文档，取出 `epub:type="toc"` 那个 `<nav>` 里的 `<ol>`。
List<EpubTocNode> _parseNavDocument(String xmlText, String navPath, Archive archive) {
  final doc = _parseXml(xmlText, what: navPath);
  final slash = navPath.lastIndexOf('/');
  final navDir = slash < 0 ? '' : navPath.substring(0, slash + 1);

  // epub:type 前缀可能写成 `epub:type`，也可能用默认命名空间省略前缀 ——
  // 两种都在真实书里见过，所以这里按「属性本地名」匹配，不写死前缀。
  XmlElement? tocNav;
  for (final nav in doc.findAllElements('nav')) {
    final type = _attrByLocalName(nav, 'type');
    if (type != null && type.split(RegExp(r'\s+')).contains('toc')) {
      tocNav = nav;
      break;
    }
  }
  // 没标 type 就退而取第一个 nav —— 比什么都不给强。
  tocNav ??= doc.findAllElements('nav').firstOrNull;
  if (tocNav == null) return const [];

  final ol = tocNav.findAllElements('ol').firstOrNull;
  if (ol == null) return const [];

  return _parseOl(ol, navDir);
}

List<EpubTocNode> _parseOl(XmlElement ol, String baseDir) {
  final nodes = <EpubTocNode>[];
  for (final li in ol.findElements('li')) {
    final a = li.findElements('a').firstOrNull ?? li.findElements('span').firstOrNull;
    if (a == null) continue;
    final title = _cleanText(a.innerText);
    final href = a.getAttribute('href') ?? '';
    // li 里可能有嵌套的 ol（子节点）。也可能被包在别的元素里。
    final childOl = li.findElements('ol').firstOrNull;
    final parts = href.isEmpty ? null : _splitFragment(href);
    nodes.add(EpubTocNode(
      title: title,
      href: parts == null || parts.path.isEmpty
          ? ''
          : _join(baseDir, _decodeUriPart(parts.path)),
      anchor: parts?.anchor,
      children: childOl == null ? const [] : _parseOl(childOl, baseDir),
    ));
  }
  return nodes;
}

/// 解析 EPUB2 的 NCX。结构是 navMap 下递归的 navPoint。
List<EpubTocNode> _parseNcx(String xmlText, String ncxPath) {
  final doc = _parseXml(xmlText, what: ncxPath);
  final slash = ncxPath.lastIndexOf('/');
  final ncxDir = slash < 0 ? '' : ncxPath.substring(0, slash + 1);

  final navMap = doc.findAllElements('navMap').firstOrNull;
  if (navMap == null) return const [];

  List<EpubTocNode> readPoints(XmlElement parent) {
    final out = <EpubTocNode>[];
    for (final navPoint in parent.findElements('navPoint')) {
      final label = navPoint
          .findAllElements('navLabel')
          .expand((n) => n.findElements('text'))
          .firstOrNull
          ?.innerText;
      final src = navPoint.findElements('content').firstOrNull?.getAttribute('src');
      var children = const <EpubTocNode>[];
      // 子 navPoint 可能在 navPoint 内直接嵌套，也可能被包在别的容器里。
      final nested = navPoint.findElements('navPoint').toList();
      if (nested.isNotEmpty) {
        children = readPoints(navPoint);
      }
      out.add(EpubTocNode(
        title: _cleanText(label ?? ''),
        href: src == null || _splitFragment(src).path.isEmpty
            ? ''
            : _join(ncxDir, _decodeUriPart(_splitFragment(src).path)),
        anchor: src == null ? null : _splitFragment(src).anchor,
        children: children,
      ));
    }
    return out;
  }

  return readPoints(navMap);
}

// ── 路径与 XML 小工具 ───────────────────────────────────────────────────

/// 把 `Text/ch1.xhtml#sec2` 拆成路径与锚点两段。
///
/// 锚点必须留住 —— 一章下面的小节共用同一个文件路径，只留路径的话它们
/// 全都得落在章首页。百分号编码在这里就解掉，`#` 后面的部分也一样编码过。
({String path, String? anchor}) _splitFragment(String href) {
  final i = href.indexOf('#');
  if (i < 0) return (path: href, anchor: null);
  final frag = href.substring(i + 1);
  return (path: href.substring(0, i), anchor: frag.isEmpty ? null : _decodeUriPart(frag));
}

/// Decode URL-escaped path/fragment bytes while tolerating EPUBs that put raw
/// non-ASCII text (commonly CJK filenames) in href instead of percent-encoding
/// it. Dart's strict decoder rejects raw UTF-8 with "Illegal percent encoding".
/// Normalize only non-ASCII bytes to %HH, preserving existing escapes; malformed
/// percent sequences from dirty books stay literal rather than aborting a book.
String _decodeUriPart(String raw) {
  if (raw.codeUnits.every((int c) => c < 128)) {
    try {
      return Uri.decodeComponent(raw);
    } catch (_) {
      return raw;
    }
  }
  final StringBuffer normalized = StringBuffer();
  for (final int b in utf8.encode(raw)) {
    if (b < 128) {
      normalized.writeCharCode(b);
    } else {
      normalized.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  try {
    return Uri.decodeComponent(normalized.toString());
  } catch (_) {
    return raw;
  }
}

/// 把 [base]（带结尾斜杠或空）和相对 [rel] 拼成 zip 内路径，并消掉 `../`。
///
/// 必须自己消 `../`：zip 里的条目名是规范化的（没有 `..`），
/// 而 OPF/NCX 里的 href 可能写成 `../Images/x.png`。
/// 把 EPUB 里的相对引用解析成 zip 内路径。
///
/// 对外暴露是因为解析完章节后还要用它取图片：XHTML 里写的是相对 href，
/// 而 zip 里存的是完整路径，两边必须用**同一套**解析规则，
/// 否则图片会「解析时找得到、加载时找不到」。这一层不该各写一份。
/// 把 EPUB 里的相对引用解析成 zip 内路径。
///
/// 对外暴露是因为解析完章节后还要用它取图片：XHTML 里写的是相对 href，
/// 而 zip 里存的是完整路径，两边必须用**同一套**解析规则，
/// 否则图片会「解析时找得到、加载时找不到」。这一层不该各写一份。
///
/// [basePath] 既接受**目录**（`OEBPS/text/`，内部调用都传这种），也接受
/// **文件**（`OEBPS/text/ch1.xhtml`，解析章节时手上只有这一种）。后者要先
/// 把文件名摘掉再拼 —— 这里正是「章内图片整片消失」的根因：以前会把图片
/// 拼成 `OEBPS/text/ch1.xhtml../images/chart.png`，zip 里当然没有这一项，
/// 于是每本书的插图都静静地不见了。
String resolveHref(String basePath, String href) {
  if (href.startsWith('/')) return _normalize(href.substring(1));
  final base = basePath.isEmpty || basePath.endsWith('/')
      ? basePath
      : '${_dirname(basePath)}/';
  return _join(base, href);
}

/// 去掉最后一段（文件名）。没有 `/` 时返回空串（表示 zip 根目录）。
String _dirname(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

String _join(String base, String rel) {
  if (rel.startsWith('/')) return _normalize(rel.substring(1));
  final parts = <String>[];
  for (final seg in (base + rel).split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(seg);
  }
  return parts.join('/');
}

String _normalize(String path) {
  final p = path.replaceAll('\\', '/');
  return p.startsWith('/') ? p.substring(1) : p;
}

XmlDocument _parseXml(String text, {required String what}) {
  try {
    return XmlDocument.parse(text);
  } catch (e) {
    throw EpubParseException('XML 格式错误：$what', detail: '$e');
  }
}

/// 按**本地名**找属性，忽略命名空间前缀。
///
/// 为什么要这样：`epub:type="toc"` 和 `type="toc"`（声明了默认 epub 命名空间）
/// 都存在，写死 `getAttribute('epub:type')` 会漏掉后者。
String? _attrByLocalName(XmlElement el, String local) {
  for (final a in el.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

/// 取 metadata 下第一个 <dc:xxx> 的文本。
///
/// 用 findElements 的本地名匹配，因为 dc: 前缀理论上可以绑到别的 URL 上。
String? _firstText(XmlElement? metadata, String localName) {
  if (metadata == null) return null;
  for (final child in metadata.childElements) {
    if (child.name.local == localName) {
      final t = _cleanText(child.innerText);
      if (t.isNotEmpty) return t;
    }
  }
  return null;
}

String _fallbackTitle(String opfPath) {
  final name = opfPath.split('/').last;
  return name.replaceAll(RegExp(r'\.opf$', caseSensitive: false), '');
}

/// 找封面：优先 EPUB3 的 `properties="cover-image"`，退 EPUB2 的
/// `<meta name="cover" content="id">`，再退 id/href 里带 cover 的图片。
String? _findCoverId(XmlElement? metadata, Map<String, EpubManifestItem> manifest) {
  for (final item in manifest.values) {
    if (item.properties.contains('cover-image')) return item.id;
  }
  if (metadata != null) {
    for (final meta in metadata.childElements) {
      if (meta.name.local == 'meta' && (meta.getAttribute('name') == 'cover')) {
        final content = meta.getAttribute('content');
        if (content != null && manifest.containsKey(content)) return content;
      }
    }
  }
  for (final item in manifest.values) {
    if (item.isImage && item.id.toLowerCase().contains('cover')) return item.id;
  }
  return null;
}

/// XML 文本里把连续空白压成一个空格。
///
/// XHTML 里段落的换行会让 innerText 出现大段空白，直接显示会很难看。
/// 注意这只用于「标题」这类短文本，正文排版不走这里。
String _cleanText(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
