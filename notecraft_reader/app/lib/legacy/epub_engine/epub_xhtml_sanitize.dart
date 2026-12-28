// Notecraft · XHTML 预处理：把「非空元素写成自闭合」补成成对标签
//
// 为什么要有这一步（不是洁癖，是整章结构会塌）：
//   XHTML 是 XML，`<span epub:type="pagebreak" id="page_42" />` 完全合法；
//   但 package:html 0.15.6 是 **HTML5** 解析器，HTML5 里 span 不是 void 元素，
//   结尾的 `/>` 只被当成一个多余的斜杠 —— span 一直开着，后面所有
//   `<p>` / `<figure>` / `<table>` / `<h2>` 全被吞进这个 span，成了它的
//   **行内内容**，于是图片不再是块级图片、标题不再是标题。
//
//   实测（Carl E. Walter 那本书的 OPS/c03.xhtml，83 个 p、12 个 figure、
//   2 个 table、10 个 img、42 个自闭合 span）：
//     · 直接喂 parseChapterHtml：8 个块、0 个图片块、10 张图退化成正文里的
//       行内图 run、只有 1 个标题；
//     · 把 48 处自闭合改写成成对标签后：145 个块、10 个图片块、0 个行内图、
//       11 个标题。
//   用户在屏幕上看到的就是「图变成一行高的小图挤在图注文字里」。
//
// 三个「不这么做」的理由：
//   · 不丢弃 span：分页标记的锚点 id 还要用来定位，扔掉等于把分页信息删了；
//   · 不整体换 xml 包解析：真实的 EPUB 里有不闭合的 <br>、裸 & 之类，XML
//     解析器一遇就整章失败，容错必须留着 —— 所以只在**文本层**补这一处；
//   · 不在调用方各自预处理：入口 parseChapterHtml 里做一次，所有调用方
//     （含目录跳转、摘录、搜索）自动一致。

/// HTML5 的 void 元素：它们本来就没有结束标签，`<br/>` / `<img/>` 必须原样
/// 保留。少了它们的截图会变成 `<img></img>`，HTML5 解析器会把后面那个
/// `</img>` 当垃圾丢掉 —— 一样会改变 DOM 形状。
const Set<String> _voidElements = {
  'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta',
  'param', 'source', 'track', 'wbr',
};

/// 把 `<span a="b" />` 这种「非空元素自闭合」改写成 `<span a="b"></span>`。
///
/// 纯函数、可重复调用：改写后的文本里已经没有「非空元素 + `/>`」，
/// 第二次处理与原样相同（幂等），所以放在解析入口重复执行也安全。
///
/// 只在**标签边界上**动手：
///   · 引号里的属性值整体跳过 —— `<a title="a > b" />`、`<a href="x/">` 都不会被
///     误判成标签结束或自闭合；
///   · 注释 `<!-- -->`、CDATA `<![CDATA[ ]]>`、处理指令 `<?xml … ?>`、
///     `<!DOCTYPE …>` 整段原样复制 —— 它们里面的 `/>` 不是标签语法；
///   · 文本里的裸 `<`（`a < b`）不当作标签，原样留给解析器。
String sanitizeXhtmlSelfClosing(String html) {
  final out = StringBuffer();
  final n = html.length;
  var i = 0;
  while (i < n) {
    final lt = html.indexOf('<', i);
    if (lt < 0) {
      out.write(html.substring(i));
      break;
    }
    out.write(html.substring(i, lt));

    // 注释 / CDATA / 处理指令 / 声明：整段复制，里面一个字都不改。
    if (html.startsWith('<!--', lt)) {
      final e = html.indexOf('-->', lt + 4);
      final stop = e < 0 ? n : e + 3;
      out.write(html.substring(lt, stop));
      i = stop;
      continue;
    }
    if (html.startsWith('<![CDATA[', lt)) {
      final e = html.indexOf(']]>', lt + 9);
      final stop = e < 0 ? n : e + 3;
      out.write(html.substring(lt, stop));
      i = stop;
      continue;
    }
    if (html.startsWith('<?', lt)) {
      final e = html.indexOf('?>', lt + 2);
      final stop = e < 0 ? n : e + 2;
      out.write(html.substring(lt, stop));
      i = stop;
      continue;
    }
    if (html.startsWith('<!', lt)) {
      final e = html.indexOf('>', lt + 2);
      final stop = e < 0 ? n : e + 1;
      out.write(html.substring(lt, stop));
      i = stop;
      continue;
    }

    // 结束标签：原样复制（不可能是自闭合）。
    if (html.startsWith('</', lt)) {
      final end = _scanTagEnd(html, lt + 2).end;
      if (end < 0) {
        out.write(html.substring(lt));
        break;
      }
      out.write(html.substring(lt, end + 1));
      i = end + 1;
      continue;
    }

    // 开始标签：只有「名字 + 属性… + />」才需要改写。
    if (lt + 1 < n && _isNameStart(html[lt + 1])) {
      var j = lt + 1;
      while (j < n && _isNameChar(html[j])) {
        j++;
      }
      final scan = _scanTagEnd(html, j);
      if (scan.end < 0) {
        // 截断的标签（文件被切了）：剩下的原样交给解析器去容错。
        out.write(html.substring(lt));
        break;
      }
      final name = html.substring(lt + 1, j);
      if (!scan.selfClosing || _voidElements.contains(name.toLowerCase())) {
        out.write(html.substring(lt, scan.end + 1));
      } else {
        // scan.end 指向 '>'，它前面那个 '/' 就是自闭合标记；属性文本原样保留，
        // 只去掉 '/' 之前可能存在的空格。
        final attrs = html.substring(j, scan.end - 1).trimRight();
        out.write('<$name$attrs></$name>');
      }
      i = scan.end + 1;
      continue;
    }

    // 不是标签的裸 '<'：原样输出，继续往后找。
    out.write('<');
    i = lt + 1;
  }
  return out.toString();
}

/// 从 [from] 往后找当前标签的 `>`，同时判断它前面那个 `/` 是不是自闭合标记。
///
/// 引号里的内容整体跳过 —— 属性值里的 `>` 和 `/>` 都不算标签边界。
({int end, bool selfClosing}) _scanTagEnd(String s, int from) {
  var k = from;
  final n = s.length;
  while (k < n) {
    final c = s[k];
    if (c == '>') return (end: k, selfClosing: false);
    if (c == '/') {
      if (k + 1 < n && s[k + 1] == '>') return (end: k + 1, selfClosing: true);
      k++;
      continue;
    }
    if (c == '"' || c == "'") {
      final close = s.indexOf(c, k + 1);
      if (close < 0) return (end: -1, selfClosing: false);
      k = close + 1;
      continue;
    }
    k++;
  }
  return (end: -1, selfClosing: false);
}

bool _isNameStart(String c) {
  final u = c.codeUnitAt(0);
  return (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u == 0x5F || u == 0x3A;
}

bool _isNameChar(String c) {
  final u = c.codeUnitAt(0);
  return _isNameStart(c) || (u >= 0x30 && u <= 0x39) || u == 0x2D || u == 0x2E;
}
