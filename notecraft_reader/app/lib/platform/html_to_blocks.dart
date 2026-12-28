// Notecraft · 剪贴板 HTML → 我们的段落表（纯 Dart，不依赖 Flutter）
//
// 这一层只认三样东西：粗体 / 斜体 / 链接。颜色、字号、字体、缩进、表格结构一律丢掉 ——
// 第二档的模型里没有它们的位置（MarkupBlockKind + InlineRun 装不下，也不该装）。
//
// 不 import Flutter（连 foundation 都不用）：这样能被 dart test 直接跑，也保证网页
// 构建拉进来时不会牵出任何平台东西。依赖只有 package:html（pubspec 里 0.15.6 钉死）
// 与 core 的两个模型类型。
//
// 偏移口径：InlineRun 的 start/length 是**相对该段 text 的 UTF-16 码元偏移**，与
// String.substring / TextEditingController 的 selection 同一套坐标，界面层可以直接用。
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:notecraft_core/notecraft_core.dart';

/// 粘进来的一段：文本 + 段落类型 + 段内 runs。
class HtmlPara {
  const HtmlPara({required this.text, required this.kind, required this.runs});

  final String text;
  final MarkupBlockKind kind;
  final List<InlineRun> runs;

  @override
  String toString() {
    final String r = runs.map((InlineRun x) => x.toString()).join(', ');
    return 'HtmlPara(${kind.name} | $text | [$r])';
  }
}

/// 剪贴板 HTML → 段落表。解析不出东西（空串、纯文本、只有 script/style）就返回空表，
/// 调用方据此给回执并退回纯文本粘贴，不写库。
List<HtmlPara> htmlToParas(String html) {
  final String src = html.trim();
  if (src.isEmpty) {
    return <HtmlPara>[];
  }
  dom.DocumentFragment root;
  try {
    // parseFragment：剪贴板 HTML 是**片段**（没有 <html>/<body> 包裹也行），
    // 用 parse() 反而会把 fragment 包进 body、丢掉上下文。
    root = html_parser.parseFragment(src);
  } catch (_) {
    return <HtmlPara>[];
  }
  final _Builder b = _Builder();
  b.walk(root, MarkupBlockKind.text, const <InlineStyle>{}, null);
  b.flush();
  return b.out;
}

/// 段落类型：只在这里认一次，其余一律 text。
MarkupBlockKind _kindOfTag(String tag) {
  switch (tag) {
    case 'h1':
    case 'h2':
    case 'h3':
    case 'h4':
    case 'h5':
    case 'h6':
      return MarkupBlockKind.heading;
    case 'blockquote':
      return MarkupBlockKind.quote;
    case 'li':
      return MarkupBlockKind.listItem;
    default:
      return MarkupBlockKind.text;
  }
}

/// 会被当成「一段」的标签：块级容器 + 表格行。div 也算（Chrome 复制一张卡片时全是 div）。
bool _isBlock(String tag) {
  switch (tag) {
    case 'p':
    case 'div':
    case 'section':
    case 'article':
    case 'pre':
    case 'h1':
    case 'h2':
    case 'h3':
    case 'h4':
    case 'h5':
    case 'h6':
    case 'blockquote':
    case 'li':
    case 'tr':
    case 'figcaption':
    case 'dt':
    case 'dd':
      return true;
    default:
      return false;
  }
}

/// 存放表格格之间的分隔符（TAB）与段内换行（br 换成它）——写成常量免得正文里出现裸转义。
const String _tab = '\u0009';
const String _lf = '\u000A';

class _Builder {
  final List<HtmlPara> out = <HtmlPara>[];
  final StringBuffer _buf = StringBuffer();
  final List<InlineRun> _runs = <InlineRun>[];

  /// 正在累积的这一段（有没有开段）。块级元素一进来就开、走完就 flush。
  bool _open = false;
  MarkupBlockKind _kind = MarkupBlockKind.text;

  /// 已写入的最后一个字符，用来在**追加时**顺手压掉空白，不必回头改偏移。
  String _tail = '';

  void walk(dom.Node node, MarkupBlockKind inherited, Set<InlineStyle> styles, String? href) {
    if (node is dom.Text) {
      _text(node.text, styles, href);
      return;
    }
    if (node is! dom.Element) {
      // DocumentFragment 之类的容器：**继续往下走**。
      // （parseFragment 返回的就是它，不是 Element；在这里 return 会把整坨丢干净。）
      for (final dom.Node c in node.nodes) {
        walk(c, inherited, styles, href);
      }
      return;
    }
    final String tag = node.localName ?? '';
    switch (tag) {
      case 'script':
      case 'style':
      case 'head':
      case 'meta':
      case 'link':
      case 'title':
      case 'noscript':
      case 'template':
        return; // 这些里面的「文本」不是给人看的
      case 'br':
        _newline();
        return;
      case 'img':
        // 只留 alt：Chromium 会把图片变成超长 data URI，落库没有意义。
        _text(node.attributes['alt'] ?? '', styles, href);
        return;
      case 'td':
      case 'th':
        _cell(node, inherited, styles, href);
        return;
      case 'ul':
      case 'ol':
      case 'table':
      case 'thead':
      case 'tbody':
      case 'tfoot':
        // 纯容器：本身不成段，交给里面的 li/tr。
        for (final dom.Node c in node.nodes) {
          walk(c, inherited, styles, href);
        }
        return;
      default:
        if (_isBlock(tag)) {
          _block(node, tag, inherited, styles, href);
          return;
        }
        // 行内元素（b/strong/i/em/a/span/font/u/small/...）与非 HTML 标签：
        // 一律只贡献样式与链接，不切段。认不出的标签也走这里，宁可多留字不要丢字。
        final Set<InlineStyle> s2 = _stylesOf(node, styles);
        final String? h2 = _hrefOf(node) ?? href;
        for (final dom.Node c in node.nodes) {
          walk(c, inherited, s2, h2);
        }
    }
  }

  /// 块级：自己开一段。段落类型取「自己的标签」，取不到才继承（例如 div 包在 li 里）。
  void _block(dom.Element e, String tag, MarkupBlockKind inherited, Set<InlineStyle> styles, String? href) {
    flush();
    _kind = _kindOfTag(tag);
    if (_kind == MarkupBlockKind.text) {
      _kind = inherited;
    }
    _open = true;
    // 块元素自己的 inline style 也要认：Chrome 常把整段的 font-weight:700 写在 <p> 上。
    final Set<InlineStyle> s2 = _stylesOf(e, styles);
    final String? h2 = _hrefOf(e) ?? href;
    for (final dom.Node c in e.nodes) {
      walk(c, _kind, s2, h2);
    }
    flush();
  }

  /// 表格格：**不切段**，只在格与格之间补一个 TAB，整行最后成为一段。
  /// （把 td 当块级会切出一堆「表格单元格 A」这种碎段 —— 见 DECISIONS-clipboard-v1.md。）
  void _cell(dom.Element e, MarkupBlockKind inherited, Set<InlineStyle> styles, String? href) {
    if (_open && _buf.isNotEmpty && _tail != _tab && _tail != _lf) {
      _buf.write(_tab);
      _tail = _tab;
    }
    final Set<InlineStyle> s2 = _stylesOf(e, styles);
    final String? h2 = _hrefOf(e) ?? href;
    for (final dom.Node c in e.nodes) {
      walk(c, inherited, s2, h2);
    }
  }

  /// 行内样式：标签（b/strong/i/em）+ inline style 两路都认。
  /// 只认 font-weight 与 font-style；颜色字号有意忽略。
  Set<InlineStyle> _stylesOf(dom.Element e, Set<InlineStyle> base) {
    final String tag = e.localName ?? '';
    final bool bold = tag == 'b' ||
        tag == 'strong' ||
        _styleSays(e, 'font-weight', (String v) {
          if (v == 'bold' || v == 'bolder') {
            return true;
          }
          final int? n = int.tryParse(v);
          return n != null && n >= 600;
        });
    final bool italic = tag == 'i' ||
        tag == 'em' ||
        _styleSays(e, 'font-style', (String v) => v == 'italic' || v == 'oblique');
    if (!bold && !italic) {
      return base;
    }
    return <InlineStyle>{
      ...base,
      if (bold) InlineStyle.bold,
      if (italic) InlineStyle.italic,
    };
  }

  bool _styleSays(dom.Element e, String prop, bool Function(String value) ok) {
    final String? style = e.attributes['style'];
    if (style == null || style.isEmpty) {
      return false;
    }
    for (final String decl in style.split(';')) {
      final int c = decl.indexOf(':');
      if (c <= 0) {
        continue;
      }
      if (decl.substring(0, c).trim().toLowerCase() != prop) {
        continue;
      }
      if (ok(decl.substring(c + 1).trim().toLowerCase())) {
        return true;
      }
    }
    return false;
  }

  /// 只认 <a href>；空地址、页内锚点、javascript: 一律当没有链接（真点开时也没用）。
  String? _hrefOf(dom.Element e) {
    if ((e.localName ?? '') != 'a') {
      return null;
    }
    final String h = (e.attributes['href'] ?? '').trim();
    if (h.isEmpty || h.startsWith('#') || h.toLowerCase().startsWith('javascript:')) {
      return null;
    }
    return h;
  }

  void _text(String raw, Set<InlineStyle> styles, String? href) {
    if (!_open) {
      // 没有块级父级的裸文本（例如 parse 出来直接是 "hi"）：自己当一段正文。
      _kind = MarkupBlockKind.text;
      _open = true;
    }
    final String s = _flatten(raw);
    if (s.isEmpty) {
      return;
    }
    _append(s, styles, href);
  }

  /// 实体解码（由 package:html 在取 node.text 时完成）之后把 &nbsp; 与各种空白压成空格。
  /// 压掉首尾与「上一个字符已经是空白」的情况，这样 runs 偏移不必回头再改。
  String _flatten(String raw) {
    if (raw.isEmpty) {
      return '';
    }
    String flat = raw.replaceAll('\u00a0', ' ').replaceAll(RegExp(r'\s+'), ' ');
    if (flat.isEmpty) {
      return '';
    }
    if (_tail.isEmpty || _tail == ' ' || _tail == _lf || _tail == _tab) {
      if (flat.startsWith(' ')) {
        flat = flat.substring(1);
      }
    }
    return flat;
  }

  void _newline() {
    if (!_open) {
      _kind = MarkupBlockKind.text;
      _open = true;
    }
    _buf.write(_lf);
    _tail = _lf;
  }

  /// 追加一段带样式的文本，并顺手把「与上一条相邻且样式/链接相同」的区间合并。
  void _append(String s, Set<InlineStyle> styles, String? href) {
    if (s.isEmpty) {
      return;
    }
    final int start = _buf.length;
    _buf.write(s);
    _tail = s[s.length - 1];
    if (styles.isEmpty && href == null) {
      return;
    }
    if (_runs.isNotEmpty) {
      final InlineRun last = _runs.last;
      if (last.end == start && last.href == href && _sameStyles(last.styles, styles)) {
        _runs[_runs.length - 1] = InlineRun(
          start: last.start,
          length: last.length + s.length,
          styles: <InlineStyle>{...last.styles},
          href: href,
        );
        return;
      }
    }
    _runs.add(InlineRun(
      start: start,
      length: s.length,
      styles: <InlineStyle>{...styles},
      href: href,
    ));
  }

  /// 收段：整段裁掉首尾空白，runs 按裁剪量平移，被裁光的条目丢掉；空白段整段不要。
  void flush() {
    if (!_open && _buf.isEmpty) {
      return;
    }
    final String raw = _buf.toString();
    final List<InlineRun> runs = <InlineRun>[..._runs];
    _buf.clear();
    _runs.clear();
    _open = false;
    _tail = '';
    if (raw.isEmpty) {
      return;
    }
    final int lead = raw.length - raw.trimLeft().length;
    final String text = raw.trim();
    if (text.isEmpty) {
      return;
    }
    final List<InlineRun> keep = <InlineRun>[];
    for (final InlineRun r in runs) {
      final int a = r.start - lead;
      final int b = r.end - lead;
      final int s = a < 0 ? 0 : a;
      final int e = b > text.length ? text.length : b;
      if (e <= s) {
        continue;
      }
      keep.add(InlineRun(
        start: s,
        length: e - s,
        styles: <InlineStyle>{...r.styles},
        href: r.href,
      ));
    }
    out.add(HtmlPara(text: text, kind: _kind, runs: keep));
  }
}

bool _sameStyles(Set<InlineStyle> a, Set<InlineStyle> b) {
  if (a.length != b.length) {
    return false;
  }
  for (final InlineStyle s in a) {
    if (!b.contains(s)) {
      return false;
    }
  }
  return true;
}
