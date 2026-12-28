// 译文 EPUB 回写（把 EPUB 译文画布变成真 EPUB）：
//   · 输入原 EPUB 字节 + 按原文文本归一化键的译文表（EpubTranslationCache/会话）；
//   · 解 zip，逐 XHTML/HTML 文档做 DOM 级文字块替换：只换「纯文字块」的文本内容，
//     保留元素自身 class/id/style 与整份 CSS、图片、表格结构、OPF、NCX、字体；
//     跳过含链接/图片/表格/公式/嵌套块/注音的元素（避免破坏链接、图文、公式与 TOC）；
//   · 重新打包为 .epub 字节（mimetype 排第一位且不压缩），供原生 EPUB 阅读器打开，
//     从而天然保留选区/摘录/双击弹窗/CSS 布局等全部阅读能力。
//
// 限制（诚实边界）：块内行内样式（b/i/span 等）在整块替换时会扁平化为一段
// 纯文本（块的 class/id 与外部 CSS 全保留）；表格单元格 td/th 可换文但单元格内
// 行内标签按比例保留；目录/导航 XHTML 也回写（href 保留）；公式/图片块原样保留。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// 单个 XHTML 文档的改写结果。
class EpubXhtmlRewrite {
  const EpubXhtmlRewrite({
    required this.html,
    required this.matched,
    required this.changed,
  });
  final String html;
  final int matched;
  final bool changed;
}

/// 整本 EPUB 的回写结果。
class EpubRewriteResult {
  const EpubRewriteResult({
    required this.bytes,
    required this.matchedBlocks,
    required this.changedFiles,
    required this.scannedFiles,
  });
  final Uint8List bytes;
  final int matchedBlocks;
  final int changedFiles;
  final int scannedFiles;
}

/// 可整块替换文字的 HTML 元素（不含 div/section 等容器；容器含嵌套块会被跳过）。
const Set<String> _kTextBlockTags = <String>{
  'p',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'li',
  'dt',
  'dd',
  'blockquote',
  'figcaption',
  'caption',
  'pre',
  'td',
  'th',
};

/// 子元素里出现这些块级标签 → 父元素不是「纯文字块」，整块不替换（交给子块）。
const Set<String> _kNestedBlockTags = <String>{
  'p',
  'div',
  'section',
  'article',
  'aside',
  'header',
  'footer',
  'main',
  'nav',
  'ul',
  'ol',
  'dl',
  'li',
  'table',
  'thead',
  'tbody',
  'tfoot',
  'tr',
  'blockquote',
  'pre',
  'figure',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
};

/// 含这些元素的块不整块替换：链接/图片/表格/公式/矢量/媒体/注音/脚本。
const String _kProtectedSelector =
    'img, picture, svg, table, math, ruby, video, audio, canvas, '
    'iframe, object, script, style, input, button, select, textarea';

String normalizeBlockText(String raw) =>
    raw.replaceAll(RegExp(r'\s+'), ' ').trim();

/// 判断一个 XHTML 条目是否应跳过（导航/目录等结构性文件不改字）。
bool _skipXhtmlEntry(String name) {
  final String lower = name.toLowerCase();
  if (!(lower.endsWith('.xhtml') ||
      lower.endsWith('.html') ||
      lower.endsWith('.htm'))) {
    return true;
  }
  // 目录/导航 XHTML 也回写：链接文字按 inline 文本节点替换，href 与 ol/li 结构
  // 保留（rewriteXhtmlText 的 li 候选 + inline 文本分配）。
  return false;
}

/// 把一个 XHTML 文档里的文字块替换成译文（键 = 归一化后的原文纯文本）。
EpubXhtmlRewrite rewriteXhtmlText(
  String xhtml,
  Map<String, String> translations,
) {
  if (translations.isEmpty || xhtml.trim().isEmpty) {
    return EpubXhtmlRewrite(html: xhtml, matched: 0, changed: false);
  }
  dom.Document doc;
  try {
    doc = html_parser.parse(xhtml);
  } catch (_) {
    return EpubXhtmlRewrite(html: xhtml, matched: 0, changed: false);
  }
  final dom.Element? body = doc.body;
  if (body == null) {
    return EpubXhtmlRewrite(html: xhtml, matched: 0, changed: false);
  }
  int matched = 0;
  final List<dom.Element> snapshot = body.querySelectorAll('*').toList();
  for (final dom.Element el in snapshot) {
    final String tag = el.localName ?? '';
    if (!_kTextBlockTags.contains(tag)) continue;
    // 含嵌套块 → 父块不换（让内层块各自匹配）。
    if (el.children.any(
      (dom.Element c) => _kNestedBlockTags.contains(c.localName),
    )) {
      continue;
    }
    // 收集可替换的文本节点（跳过受保护元素子树：图片/公式/表格/脚本等）。
    // 块内若有行内图/公式：只换文字节点，受保护元素原样留在原位。
    final List<dom.Text> texts = <dom.Text>[];
    _collectTextNodes(el, texts);
    if (texts.isEmpty) continue;
    final String plain = normalizeBlockText(
      texts.map((dom.Text t) => t.data).join(),
    );
    if (plain.isEmpty) continue;
    final String? tr = translations[plain];
    if (tr == null || tr.trim().isEmpty) continue;
    final String out = normalizeBlockText(tr);
    if (out.isEmpty || out == plain) continue;
    // 保留块内行内标签（b/i/em/strong/span/a[href] 等）：按原文各文本节点的
    // 字符长度比例把译文切给对应节点（近似，不拆词；不会把 b 扁平成纯文本）。
    final List<int> lens = <int>[
      for (final dom.Text t in texts) normalizeBlockText(t.data).length,
    ];
    int total = 0;
    for (final int n in lens) {
      total += n;
    }
    if (total <= 0) continue;
    int pos = 0;
    int acc = 0;
    for (int k = 0; k < texts.length; k++) {
      acc += lens[k];
      final int end = k == texts.length - 1
          ? out.length
          : ((acc / total) * out.length).round().clamp(pos, out.length);
      String piece = out.substring(pos, end).trim();
      final String raw = texts[k].data;
      if (piece.isNotEmpty && RegExp(r'\s$').hasMatch(raw)) {
        piece = piece + ' ';
      }
      texts[k].data = piece;
      pos = end;
    }
    matched++;
  }
  if (matched == 0) {
    return EpubXhtmlRewrite(html: xhtml, matched: 0, changed: false);
  }
  return EpubXhtmlRewrite(html: doc.outerHtml, matched: matched, changed: true);
}

/// 回写整本 EPUB：复制全部条目，仅改 XHTML 中的文字块，返回新 EPUB 字节。
///
/// translations 键为 normalizeBlockText 归一化后的原文文本（与译文缓存键一致）。
EpubRewriteResult rewriteEpubWithTranslations(
  Uint8List originalEpubBytes,
  Map<String, String> translations,
) {
  final Archive zip = ZipDecoder().decodeBytes(originalEpubBytes);
  final List<ArchiveFile> files = zip.files
      .where((ArchiveFile f) => f.isFile)
      .toList();
  // mimetype 必须第一个条目（EPUB 规范），保持不压缩。
  files.sort((ArchiveFile a, ArchiveFile b) {
    final bool am = a.name.toLowerCase() == 'mimetype';
    final bool bm = b.name.toLowerCase() == 'mimetype';
    if (am == bm) return 0;
    return am ? -1 : 1;
  });
  final Archive out = Archive();
  int matched = 0;
  int changedFiles = 0;
  int scanned = 0;
  for (final ArchiveFile f in files) {
    final String name = f.name;
    final Uint8List data = f.readBytes() ?? Uint8List(0);
    Uint8List next = data;
    final String lower = name.toLowerCase();
    if (!_skipXhtmlEntry(lower)) {
      scanned++;
      try {
        final String text = utf8.decode(data, allowMalformed: true);
        final EpubXhtmlRewrite rw = rewriteXhtmlText(text, translations);
        if (rw.changed) {
          matched += rw.matched;
          changedFiles++;
          next = Uint8List.fromList(utf8.encode(rw.html));
        }
      } catch (_) {
        // 单个文档解析失败 → 保留原文档，不破坏整本。
      }
    }
    final ArchiveFile nf = ArchiveFile.bytes(name, next);
    if (lower == 'mimetype') {
      nf.compression = CompressionType.none;
    } else if (f.compression != null) {
      nf.compression = f.compression;
    }
    out.addFile(nf);
  }
  final Uint8List bytes = Uint8List.fromList(ZipEncoder().encodeBytes(out));
  return EpubRewriteResult(
    bytes: bytes,
    matchedBlocks: matched,
    changedFiles: changedFiles,
    scannedFiles: scanned,
  );
}

/// 译文 EPUB 输出路径：与缓存同目录同前缀 _trans.epub。
String epubTranslatedEpubPath({
  required String exeBaseDir,
  required String bookKey,
  required String lang,
}) {
  String safe(String raw) {
    final String t = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return t.isEmpty ? 'x' : (t.length > 40 ? t.substring(0, 40) : t);
  }

  final String sep = Platform.pathSeparator;
  return exeBaseDir +
      sep +
      'transview' +
      sep +
      'epub_trans_' +
      safe(bookKey) +
      '_' +
      safe(lang) +
      '_trans.epub';
}

/// 收集一个块内全部非空文本节点（跳过 br；块内受保护元素已在调用前排除）。
const Set<String> _kProtectedInlineTags = <String>{
  'img',
  'picture',
  'svg',
  'table',
  'math',
  'ruby',
  'video',
  'audio',
  'canvas',
  'iframe',
  'object',
  'script',
  'style',
  'input',
  'button',
  'select',
  'textarea',
};

void _collectTextNodes(dom.Node node, List<dom.Text> out) {
  for (final dom.Node c in node.nodes) {
    if (c is dom.Text) {
      if (normalizeBlockText(c.data).isNotEmpty) out.add(c);
    } else if (c is dom.Element) {
      final String tag = c.localName ?? '';
      if (tag == 'br') continue;
      if (_kProtectedInlineTags.contains(tag)) continue;
      _collectTextNodes(c, out);
    }
  }
}
