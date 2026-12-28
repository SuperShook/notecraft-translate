// 自写 PDF 增量更新写入器：只做一件事——往 /Outlines 里追加一棵书签树。
//
// 为什么自己写：写书签原本依赖一个商用 PDF 库（4.66 MB 源码 + 商用
// Community License 门槛），这是发布阻断项。pdfium 帮不上忙：绑定里的
// FPDFBookmark_* 全是只读，FPDFAnnot_SetURI 只能设外部 URI，没有对象级字典
// 编辑 API。但 /Outlines 本来就是普通 PDF 字典，增量更新又是从 PDF 1.1 起
// 每个阅读器都必须支持的特性，所以自己 append 一段是可行的。
//
// 增量 append 的天然好处：原文件的每一个字节都原样留在输出前部，内容流、
// 字体、已有的隐形文字层不可能被改动（这是本模块的硬要求，不是附带效果）。
//
// 形态边界（第一步，故意窄）：
//   支持：经典 xref 表 + trailer 的 PDF；有多段增量（/Prev 链）时一路读回，
//         旧段只用于"旧对象号 -> 偏移"和对象号上界。
//   拒绝：加密（trailer 有 /Encrypt）、交叉引用流（/Type /XRef）、混合 xref
//         （trailer 有 /XRefStm）、线性化（有 /Linearized）、已有 /Outlines、
//         找不到 startxref、对象不在经典 xref 记录的偏移上。
//         一律抛 PdfIncrementalUnsupported（带稳定 kind 标签），调用方可以
//         据此回退到产品写入路径（pdf_outline_writer / pdf_document）。
//   校验全部在返回字节之前完成：任何拒绝都发生在写出半成品之前。
//
// 关于 /ObjStm（对象流）：对象流里的对象只能通过 xref 流的 type-2 条目找到，
// 经典 xref 表没有 type-2 条目，所以"拒绝 xref 流"就等于"拒绝对象流"。
// 万一遇到 xref 表与对象流混着写的异常文件，对象偏移校验会兜底失败（kind
// 'object-stream-or-broken-xref'）。
//
// 中文标题：/Title 写成带 BOM 的 UTF-16BE 十六进制串 <FEFF....>（PDF 1.5 起
// 的标准文本串写法）。代理对按 UTF-16 码元逐个编码，因此生僻字（BMP 外）也
// 是逐字节正确的。
import 'dart:convert';
import 'dart:typed_data';

/// 一条待写入的书签。
///
/// [pageIndex] 是 0-based 物理页序（与 pdfium 的页索引、与本项目
/// TocBookmarkSpec.pageIndex 同一口径）。
class OutlineItem {
  const OutlineItem({
    required this.title,
    required this.pageIndex,
    this.children = const <OutlineItem>[],
  });

  /// 显示标题；写盘时编码成 UTF-16BE + BOM 的十六进制串。
  final String title;

  /// 目标页：0-based 物理页序。
  final int pageIndex;

  /// 子条目；空表示叶子。
  final List<OutlineItem> children;

  int get descendantCount {
    var n = 0;
    for (final c in children) {
      n += 1 + c.descendantCount;
    }
    return n;
  }

  @override
  String toString() =>
      'OutlineItem("' +
      title +
      '", page=' +
      pageIndex.toString() +
      ', ' +
      children.length.toString() +
      ' children)';
}

/// 这个输入形态本模块不支持（且没有写出任何字节）。
///
/// [kind] 是稳定短标签，调用方可以按它分支；[detail] 是给人看的中文说明。
class PdfIncrementalUnsupported implements Exception {
  const PdfIncrementalUnsupported(this.kind, this.detail);

  /// 稳定标签：'not-pdf' / 'no-startxref' / 'not-classic-xref' / 'xref-stream'
  /// / 'object-stream-or-broken-xref' / 'encrypted' / 'hybrid-xref'
  /// / 'linearized' / 'existing-outlines' / 'broken-xref' / 'no-pages'
  /// / 'page-tree-cycle' / 'page-tree-too-deep' / 'page-tree-bad-kids'。
  final String kind;

  /// 中文原因说明（含定位信息，便于回退决策）。
  final String detail;

  @override
  String toString() => 'PdfIncrementalUnsupported(' + kind + '): ' + detail;
}

/// 在 [inputBytes] 上追加书签树，返回新的整份 PDF 字节。
///
/// 语义是追加：原文件字节全部保留在输出前部，只在尾部多出一段增量（新对象 +
/// catalog 的新版本 + 新 xref 段）。因此内容流、字体、已有隐形文字层一个字节
/// 都不会变。
///
/// 原 catalog 若已经有 /Outlines，抛 [PdfIncrementalUnsupported]
/// （'existing-outlines'）：PDF 规范只允许一个 /Outlines，合并两棵树要改旧
/// 条目的 /Parent /Prev /Next，那是另一种产品行为，不在第一步范围内。
///
/// [inputBytes] 不会被修改（输出是新的 [Uint8List]）。
/// [roots] 为空、页码越界等调用方错误抛 [ArgumentError]；数据形态问题抛
/// [PdfIncrementalUnsupported]——前者是程序 bug，后者是文件形态。
Uint8List addOutline(Uint8List inputBytes, List<OutlineItem> roots) {
  if (roots.isEmpty) {
    throw ArgumentError.value(roots, 'roots', '书签树为空：没有可写的内容');
  }
  try {
    return _addOutline(inputBytes, roots);
  } on _Syntax catch (e) {
    // 解析期的语法/越界错误统一折成"这份文件我读不懂"，绝不带半成品返回。
    throw PdfIncrementalUnsupported(
      'broken-xref',
      'PDF 结构解析失败（字节偏移 ' + e.at.toString() + '）：' + e.message,
    );
  }
}

// ---------------------------------------------------------------- 写入实现

Uint8List _addOutline(Uint8List inputBytes, List<OutlineItem> roots) {
  final source = _Source.open(inputBytes);
  final pageRefs = source.pageRefs();

  // 对象号从旧的最大号 +1 开始；catalog 用原号（写它的新版本）。
  var nextObjectNumber = source.maxObjectNumber + 1;
  final planned = <_Planned>[];
  final tops = <_Planned>[];

  _Planned build(OutlineItem item, _Planned? parent) {
    if (item.pageIndex < 0 || item.pageIndex >= pageRefs.length) {
      throw ArgumentError.value(
        item.pageIndex,
        'pageIndex',
        '书签 "' +
            item.title +
            '" 的目标页越界（文档共 ' +
            pageRefs.length.toString() +
            ' 页）',
      );
    }
    final node = _Planned(
      item,
      nextObjectNumber++,
      parent,
      pageRefs[item.pageIndex],
    );
    planned.add(node);
    _Planned? prev;
    for (final child in item.children) {
      final childNode = build(child, node);
      childNode.prev = prev;
      prev?.next = childNode;
      node.first ??= childNode;
      node.last = childNode;
      prev = childNode;
    }
    return node;
  }

  _Planned? prevTop;
  for (final item in roots) {
    final node = build(item, null);
    node.prev = prevTop;
    prevTop?.next = node;
    prevTop = node;
    tops.add(node);
  }
  for (final node in planned) {
    node.countDescendants();
  }

  final outlinesObjectNumber = nextObjectNumber++;
  final catalogRef = source.rootRef;
  final catalog = source.catalog;

  final out = BytesBuilder(copy: false);
  final base = inputBytes.length;
  // 原文件末尾若没有换行，先补一个，避免 endobj / %%EOF 与新对象粘在一起。
  if (inputBytes.isNotEmpty) {
    final last = inputBytes[inputBytes.length - 1];
    if (last != 0x0A && last != 0x0D) out.add(const <int>[0x0A]);
  }

  final offsets = <int, int>{};

  void beginObject(int number, int generation) {
    offsets[number] = base + out.length;
    out.add(
      ascii.encode(number.toString() + ' ' + generation.toString() + ' obj\n'),
    );
  }

  void endObject() => out.add(ascii.encode('\nendobj\n'));

  for (final node in planned) {
    beginObject(node.objectNumber, 0);
    out.add(ascii.encode(node.body(outlinesObjectNumber)));
    endObject();
  }

  beginObject(outlinesObjectNumber, 0);
  final outlinesBody = StringBuffer('<< /Type /Outlines');
  outlinesBody.write(' /First ' + tops.first.objectNumber.toString() + ' 0 R');
  outlinesBody.write(' /Last ' + tops.last.objectNumber.toString() + ' 0 R');
  outlinesBody.write(' /Count ' + planned.length.toString());
  outlinesBody.write(' >>');
  out.add(ascii.encode(outlinesBody.toString()));
  endObject();

  // catalog 的新版本：原字典字节原样照抄，只在收尾的 >> 前插一个 /Outlines。
  beginObject(catalogRef.number, catalogRef.generation);
  out.add(inputBytes.sublist(catalog.openAt, catalog.closeAt));
  out.add(
    ascii.encode(' /Outlines ' + outlinesObjectNumber.toString() + ' 0 R>>'),
  );
  endObject();

  // ---- 新 xref 段 ----
  final xrefStart = base + out.length;
  out.add(ascii.encode('xref\n'));
  out.add(ascii.encode('0 1\n0000000000 65535 f \n'));
  final numbers = offsets.keys.toList()..sort();
  var i = 0;
  while (i < numbers.length) {
    var j = i;
    while (j + 1 < numbers.length && numbers[j + 1] == numbers[j] + 1) {
      j++;
    }
    out.add(
      ascii.encode(numbers[i].toString() + ' ' + (j - i + 1).toString() + '\n'),
    );
    for (var k = i; k <= j; k++) {
      final offset = offsets[numbers[k]]!;
      out.add(ascii.encode(offset.toString().padLeft(10, '0') + ' 00000 n \n'));
    }
    i = j + 1;
  }

  final size = nextObjectNumber > source.maxObjectNumber + 1
      ? nextObjectNumber
      : source.maxObjectNumber + 1;
  final trailer = StringBuffer('trailer\n<< /Size ' + size.toString());
  trailer.write(
    ' /Root ' +
        catalogRef.number.toString() +
        ' ' +
        catalogRef.generation.toString() +
        ' R',
  );
  out.add(ascii.encode(trailer.toString()));
  // 其余 trailer 键（/Info、/ID 之类）原样照抄字节。
  for (final entry in source.trailer.map.entries) {
    final key = entry.key;
    if (key == 'Size' || key == 'Prev' || key == 'Root' || key == 'XRefStm') {
      continue;
    }
    final span = source.trailer.spans[key]!;
    out.add(ascii.encode(' /' + key + ' '));
    out.add(inputBytes.sublist(span.start, span.end));
  }
  out.add(ascii.encode(' /Prev ' + source.startxref.toString() + ' >>\n'));
  out.add(ascii.encode('startxref\n' + xrefStart.toString() + '\n%%EOF\n'));

  final tail = out.takeBytes();
  final result = Uint8List(base + tail.length);
  result.setRange(0, base, inputBytes);
  result.setRange(base, result.length, tail);
  return result;
}

class _Planned {
  _Planned(this.item, this.objectNumber, this.parent, this.page);

  final OutlineItem item;
  final int objectNumber;
  final _Planned? parent;
  final _PdfRef page;
  _Planned? prev;
  _Planned? next;
  _Planned? first;
  _Planned? last;
  int descendants = 0;

  int countDescendants() {
    var n = 0;
    var child = first;
    while (child != null) {
      n += 1 + child.countDescendants();
      child = child.next;
    }
    descendants = n;
    return n;
  }

  String body(int outlinesObjectNumber) {
    final b = StringBuffer('<< /Title ');
    b.write(_utf16BeHex(item.title));
    b.write(
      ' /Parent ' +
          (parent?.objectNumber ?? outlinesObjectNumber).toString() +
          ' 0 R',
    );
    if (prev != null) {
      b.write(' /Prev ' + prev!.objectNumber.toString() + ' 0 R');
    }
    if (next != null) {
      b.write(' /Next ' + next!.objectNumber.toString() + ' 0 R');
    }
    if (first != null) {
      b.write(' /First ' + first!.objectNumber.toString() + ' 0 R');
      b.write(' /Last ' + last!.objectNumber.toString() + ' 0 R');
      b.write(' /Count ' + descendants.toString());
    }
    // /Dest 用显式数组：第一项是页面对象引用，第二项 /Fit 表示整页适配。
    b.write(
      ' /Dest [' +
          page.number.toString() +
          ' ' +
          page.generation.toString() +
          ' R /Fit]',
    );
    b.write(' >>');
    return b.toString();
  }
}

/// 文本串 -> <FEFF....>（UTF-16BE，含 BOM）。
///
/// [String.codeUnits] 本身就是 UTF-16 码元序列，代理对天然是两个码元，所以
/// 生僻字（BMP 外）不需要特殊处理。
String _utf16BeHex(String text) {
  final b = StringBuffer('<FEFF');
  for (final unit in text.codeUnits) {
    b.write(unit.toRadixString(16).toUpperCase().padLeft(4, '0'));
  }
  b.write('>');
  return b.toString();
}

// ---------------------------------------------------------------- 读取实现

/// 间接引用。
class _PdfRef {
  const _PdfRef(this.number, this.generation);
  final int number;
  final int generation;

  @override
  String toString() => number.toString() + ' ' + generation.toString() + ' R';
}

class _PdfName {
  const _PdfName(this.value);
  final String value;

  @override
  String toString() => '/' + value;
}

class _PdfArray {
  const _PdfArray(this.items);
  final List<Object?> items;

  @override
  String toString() => '[' + items.join(' ') + ']';
}

/// 字符串值的原始字节区间（本模块不解释字符串内容，只原样照抄）。
class _RawString {
  const _RawString(this.start, this.end);
  final int start;
  final int end;
}

class _PdfDict {
  _PdfDict(this.map, this.spans, this.openAt, this.closeAt);

  /// 键是不带前导 '/' 的名字文本。
  final Map<String, Object?> map;

  /// 每个键对应值在源字节里的区间（用于原样照抄）。
  final Map<String, _Span> spans;

  /// 字典起始 << 的偏移。
  final int openAt;

  /// 结束 >> 里第一个 > 的偏移；插入新键就是往这里塞。
  final int closeAt;

  @override
  String toString() => '<<' + map.keys.map((k) => '/' + k).join(' ') + '>>';
}

class _Span {
  const _Span(this.start, this.end);
  final int start;
  final int end;
}

/// 解析期错误：一律是"这份文件我读不懂"，由 [addOutline] 折成
/// [PdfIncrementalUnsupported]。
class _Syntax implements Exception {
  _Syntax(this.message, this.at);
  final String message;
  final int at;

  @override
  String toString() => '_Syntax(' + message + ' @' + at.toString() + ')';
}

/// 一个已解析的 PDF 源文件：xref 表 + trailer + 对象读取。
final class _Source {
  _Source._(this.bytes) : reader = _Reader(bytes);

  final Uint8List bytes;
  final _Reader reader;

  /// 对象号 -> 文件偏移（新段覆盖旧段）。
  final Map<int, int> offsets = <int, int>{};

  /// 最新 trailer（已解析）。
  late _PdfDict trailer;

  /// 最新 xref 段的开始偏移（新 trailer 的 /Prev 用它）。
  int startxref = 0;

  /// 旧文件里出现过的最大对象号（新对象号 = 它 +1）。
  int maxObjectNumber = 0;

  late _PdfRef rootRef;
  late _PdfDict catalog;

  final Map<int, _PdfDict> _dictCache = <int, _PdfDict>{};
  final Set<int> _seenObjectNumbers = <int>{};
  List<_PdfRef>? _pages;

  // ---- 打开与形态校验 ----

  static _Source open(Uint8List input) {
    if (input.length < 16) {
      throw PdfIncrementalUnsupported(
        'not-pdf',
        '输入只有 ' + input.length.toString() + ' 字节，不可能是 PDF',
      );
    }
    if (!_matchesAscii(input, 0, '%PDF-')) {
      throw const PdfIncrementalUnsupported(
        'not-pdf',
        '文件头不是 %PDF-，不是 PDF 文件',
      );
    }
    // 线性化文件的第一屏线性化字典必然出现在文件头部几个对象里。
    final headLength = input.length < 4096 ? input.length : 4096;
    if (_indexOf(input, '/Linearized', 0, headLength) >= 0) {
      throw const PdfIncrementalUnsupported(
        'linearized',
        '这是线性化（Fast Web View）PDF：线性化文件不允许追加增量更新，否则'
        '首屏线性化数据失效。请先去线性化。',
      );
    }

    final source = _Source._(input);
    source._readXrefChain();
    source._resolveRoot();
    return source;
  }

  /// 从文件尾部找 startxref，再沿 /Prev 链把每个经典 xref 段读进来。
  void _readXrefChain() {
    final tailStart = bytes.length > 8192 ? bytes.length - 8192 : 0;
    var at = _lastIndexOf(bytes, 'startxref', tailStart);
    if (at < 0) at = _lastIndexOf(bytes, 'startxref', 0);
    if (at < 0) {
      throw const PdfIncrementalUnsupported(
        'no-startxref',
        '找不到 startxref 关键字：文件尾部不完整，不是可追加的 PDF',
      );
    }
    reader.pos = at + 'startxref'.length;
    startxref = reader.integer();
    if (startxref <= 0 || startxref >= bytes.length) {
      throw PdfIncrementalUnsupported(
        'broken-xref',
        'startxref 指向文件外的偏移 ' + startxref.toString(),
      );
    }

    var xrefAt = startxref;
    final visited = <int>{};
    var latest = true;
    while (true) {
      if (!visited.add(xrefAt)) {
        throw PdfIncrementalUnsupported(
          'broken-xref',
          'xref 的 /Prev 链出现环（重复偏移 ' + xrefAt.toString() + '）',
        );
      }
      final dict = _readXrefSection(xrefAt, merge: !latest);
      if (latest) {
        trailer = dict;
        latest = false;
        final size = dict.map['Size'];
        if (size is int && size - 1 > maxObjectNumber) {
          maxObjectNumber = size - 1;
        }
        // 加密：任何一段 trailer 有 /Encrypt 都拒绝（加密文件的增量更新要用
        // 同一把密钥重算加密字典，超出第一步范围）。
        if (dict.map.containsKey('Encrypt')) {
          throw const PdfIncrementalUnsupported(
            'encrypted',
            'trailer 有 /Encrypt：加密 PDF 的增量更新要用同一把密钥重算加密'
            '字典，本模块不做。请先解密或用产品写入路径（pdf_document）。',
          );
        }
        if (dict.map.containsKey('XRefStm')) {
          throw const PdfIncrementalUnsupported(
            'hybrid-xref',
            'trailer 有 /XRefStm：这是混合式（hybrid）PDF，对象表一部分在交叉'
            '引用流里，经典 xref 表读不全，本模块拒绝写入。',
          );
        }
      } else if (dict.map.containsKey('Encrypt')) {
        throw const PdfIncrementalUnsupported(
          'encrypted',
          '旧增量段的 trailer 有 /Encrypt：加密 PDF 不支持增量写入',
        );
      }
      final prev = dict.map['Prev'];
      if (prev is! int) break;
      if (prev <= 0 || prev >= bytes.length) {
        throw PdfIncrementalUnsupported(
          'broken-xref',
          '/Prev 指向文件外的偏移 ' + prev.toString(),
        );
      }
      xrefAt = prev;
    }
  }

  /// 读一个经典 xref 段（xref 表 + trailer）。
  _PdfDict _readXrefSection(int at, {required bool merge}) {
    reader.pos = at;
    reader.skipSpace();
    if (!reader.consumeKeyword('xref')) {
      final kind = _probeNonClassic(at);
      throw PdfIncrementalUnsupported(
        kind,
        kind == 'xref-stream'
            ? '这是交叉引用流（xref stream，startxref 指向 /Type /XRef 对象）：'
                  '对象表在压缩流里，还可能带 /ObjStm 对象流。本模块第一步只支持'
                  '经典 xref 表，拒绝写入。'
            : 'startxref 指向的偏移 ' +
                  at.toString() +
                  ' 既不是 xref 表也不是 /Type /XRef 对象，文件已损坏',
      );
    }
    // 子段：<起始对象号> <条数> + 每条 20 字节的 oooooooooo ggggg n/f。
    while (true) {
      reader.skipSpace();
      if (reader.startsWithKeyword('trailer')) {
        reader.pos += 'trailer'.length;
        break;
      }
      final first = reader.integer();
      final count = reader.integer();
      if (first < 0 || count < 0 || count > 10 * 1024 * 1024) {
        throw _Syntax(
          'xref 子段头非法：' + first.toString() + ' ' + count.toString(),
          reader.pos,
        );
      }
      for (var i = 0; i < count; i++) {
        final offset = reader.integer();
        reader.integer(); // 代次：本模块不依赖它，但必须读掉
        reader.skipSpace();
        if (reader.eof) throw _Syntax('xref 条目在文件末尾处截断', reader.pos);
        final type = reader.bytes[reader.pos];
        reader.pos++;
        if (type != 0x6E && type != 0x66) {
          throw _Syntax(
            'xref 条目类型既不是 n 也不是 f（0x' + type.toRadixString(16) + '）',
            reader.pos,
          );
        }
        final number = first + i;
        if (number > maxObjectNumber) maxObjectNumber = number;
        if (merge && _seenObjectNumbers.contains(number)) continue;
        _seenObjectNumbers.add(number);
        // 空闲条目不记偏移：它的"偏移"指向下一个空闲对象，不是对象本体。
        if (type == 0x6E) offsets[number] = offset;
      }
    }
    final dict = reader.value();
    if (dict is! _PdfDict) {
      throw _Syntax('trailer 后面不是字典', reader.pos);
    }
    return dict;
  }

  /// startxref 不是经典表时，判断是 xref 流还是彻底损坏。
  String _probeNonClassic(int at) {
    reader.pos = at;
    final save = reader.pos;
    try {
      reader.integer();
      reader.integer();
      reader.skipSpace();
      if (!reader.consumeKeyword('obj')) return 'not-classic-xref';
      final value = reader.value();
      if (value is _PdfDict) {
        final type = value.map['Type'];
        if (type is _PdfName && type.value == 'XRef') return 'xref-stream';
      }
      return 'not-classic-xref';
    } on _Syntax {
      reader.pos = save;
      return 'not-classic-xref';
    }
  }

  void _resolveRoot() {
    final root = trailer.map['Root'];
    if (root is! _PdfRef) {
      throw const PdfIncrementalUnsupported(
        'broken-xref',
        'trailer 里没有 /Root 引用：无法定位文档目录（catalog）',
      );
    }
    rootRef = root;
    catalog = dictOf(root, '文档目录 /Root');
    if (catalog.map.containsKey('Outlines')) {
      throw const PdfIncrementalUnsupported(
        'existing-outlines',
        'catalog 已有 /Outlines：PDF 规范只允许一棵书签树，合并旧树要改旧条目'
        '的 /Parent /Prev /Next，不在第一步范围内（请先用去书签工具，或回退'
        '到能追加的写入器）。',
      );
    }
  }

  // ---- 对象读取 ----

  _PdfDict dictOf(_PdfRef ref, String what) {
    final cached = _dictCache[ref.number];
    if (cached != null) return cached;
    final offset = offsets[ref.number];
    if (offset == null) {
      throw PdfIncrementalUnsupported(
        'object-stream-or-broken-xref',
        what + ' 的对象 ' + ref.number.toString() + ' 不在 xref 表里（可能是'
            '对象流 /ObjStm 里的对象，或已损坏的 xref）',
      );
    }
    if (offset <= 0 || offset >= bytes.length) {
      throw PdfIncrementalUnsupported(
        'object-stream-or-broken-xref',
        what +
            ' 的对象 ' +
            ref.number.toString() +
            ' 偏移 ' +
            offset.toString() +
            ' 越界',
      );
    }
    reader.pos = offset;
    reader.skipSpace();
    var number = -1;
    Object? value;
    try {
      number = reader.integer();
      reader.integer(); // 代次：不依赖它，但必须读掉
      reader.skipSpace();
      if (!reader.consumeKeyword('obj')) {
        throw _Syntax('该偏移处的对象头里没有 obj 关键字', offset);
      }
      value = reader.value();
    } on _Syntax catch (e) {
      throw PdfIncrementalUnsupported(
        'object-stream-or-broken-xref',
        what +
            ' 的对象 ' +
            ref.number.toString() +
            ' 在 xref 记录的偏移 ' +
            offset.toString() +
            ' 处解析不出 "N G obj"（' +
            e.message +
            '）：对象可能存在对象流 /ObjStm 里，或 xref 已损坏',
      );
    }
    if (number != ref.number) {
      throw PdfIncrementalUnsupported(
        'object-stream-or-broken-xref',
        what +
            ' 的对象 ' +
            ref.number.toString() +
            ' 在 xref 记录的偏移 ' +
            offset.toString() +
            ' 上读到的是对象 ' +
            number.toString() +
            '：xref 已损坏，或对象在对象流 /ObjStm 里',
      );
    }
    if (value is! _PdfDict) {
      throw PdfIncrementalUnsupported(
        'broken-xref',
        what + ' 的对象 ' + ref.number.toString() + ' 不是字典',
      );
    }
    _dictCache[ref.number] = value;
    return value;
  }

  /// 按文档顺序展开页面树，返回每个页面的对象引用。
  List<_PdfRef> pageRefs() {
    final cached = _pages;
    if (cached != null) return cached;
    final pagesValue = catalog.map['Pages'];
    if (pagesValue is! _PdfRef) {
      throw const PdfIncrementalUnsupported(
        'no-pages',
        'catalog 里没有 /Pages 引用：无法展开页面树，页码无从校验',
      );
    }
    final pages = <_PdfRef>[];
    final visiting = <int>{};

    void walk(_PdfRef ref, int depth) {
      if (depth > 64) {
        throw const PdfIncrementalUnsupported(
          'page-tree-too-deep',
          '页面树深度超过 64 层：结构与规范不符，拒绝写入',
        );
      }
      if (!visiting.add(ref.number)) {
        throw PdfIncrementalUnsupported(
          'page-tree-cycle',
          '页面树出现环（对象 ' + ref.number.toString() + ' 重复进入）',
        );
      }
      try {
        final dict = dictOf(ref, '页面树');
        final typeValue = dict.map['Type'];
        final typeName = typeValue is _PdfName ? typeValue.value : null;
        final kids = dict.map['Kids'];
        if (kids is _PdfArray) {
          for (final kid in kids.items) {
            if (kid is! _PdfRef) {
              throw const PdfIncrementalUnsupported(
                'page-tree-bad-kids',
                '/Kids 数组里出现了非引用项（规范要求子节点是间接引用）',
              );
            }
            walk(kid, depth + 1);
          }
          return;
        }
        if (typeName == 'Pages') {
          throw const PdfIncrementalUnsupported(
            'page-tree-bad-kids',
            '/Type /Pages 的中间节点没有 /Kids：页面树不完整',
          );
        }
        pages.add(ref);
      } finally {
        visiting.remove(ref.number);
      }
    }

    walk(pagesValue, 0);
    if (pages.isEmpty) {
      throw const PdfIncrementalUnsupported('no-pages', '页面树展开后一页都没有');
    }
    _pages = pages;
    return pages;
  }
}

// ---------------------------------------------------------------- 词法/语法

bool _isWhitespace(int c) =>
    c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x0C || c == 0x00;

bool _isDelimiter(int c) =>
    c == 0x28 || // (
    c == 0x29 || // )
    c == 0x3C || // <
    c == 0x3E || // >
    c == 0x5B || // [
    c == 0x5D || // ]
    c == 0x7B || // {
    c == 0x7D || // }
    c == 0x2F || // /
    c == 0x25; // %

int _hexValue(int c) {
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
  if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
  return -1;
}

bool _matchesAscii(Uint8List bytes, int at, String text) {
  if (at < 0 || at + text.length > bytes.length) return false;
  for (var i = 0; i < text.length; i++) {
    if (bytes[at + i] != text.codeUnitAt(i)) return false;
  }
  return true;
}

int _indexOf(Uint8List bytes, String needle, int from, [int? to]) {
  final end = (to ?? bytes.length) - needle.length;
  for (var i = from; i <= end; i++) {
    if (_matchesAscii(bytes, i, needle)) return i;
  }
  return -1;
}

int _lastIndexOf(Uint8List bytes, String needle, int from) {
  for (var i = bytes.length - needle.length; i >= from; i--) {
    if (_matchesAscii(bytes, i, needle)) return i;
  }
  return -1;
}

/// 最小 PDF 对象语法解析器：只解析到"值"这一层，流内容一律跳过。
///
/// 不解析流内容是有意的：本模块只改 catalog（字典）和 xref/trailer，从不碰
/// 内容流，所以字典后面紧跟的 stream 数据既不必读也不必理解。
final class _Reader {
  _Reader(this.bytes);

  Uint8List bytes;
  int pos = 0;

  bool get eof => pos >= bytes.length;

  Never fail(String message) => throw _Syntax(message, pos);

  void skipSpace() {
    while (pos < bytes.length) {
      final c = bytes[pos];
      if (_isWhitespace(c)) {
        pos++;
        continue;
      }
      if (c == 0x25) {
        // '%' 注释：到行尾。
        while (pos < bytes.length && bytes[pos] != 0x0A && bytes[pos] != 0x0D) {
          pos++;
        }
        continue;
      }
      break;
    }
  }

  bool startsWithKeyword(String keyword) {
    if (!_matchesAscii(bytes, pos, keyword)) return false;
    final after = pos + keyword.length;
    if (after >= bytes.length) return true;
    final c = bytes[after];
    return _isWhitespace(c) || _isDelimiter(c);
  }

  bool consumeKeyword(String keyword) {
    if (!startsWithKeyword(keyword)) return false;
    pos += keyword.length;
    return true;
  }

  int integer() {
    skipSpace();
    var negative = false;
    if (!eof && (bytes[pos] == 0x2B || bytes[pos] == 0x2D)) {
      negative = bytes[pos] == 0x2D;
      pos++;
    }
    var any = false;
    var value = 0;
    while (!eof && bytes[pos] >= 0x30 && bytes[pos] <= 0x39) {
      value = value * 10 + (bytes[pos] - 0x30);
      pos++;
      any = true;
    }
    if (!any) fail('期望一个整数');
    return negative ? -value : value;
  }

  num number() {
    skipSpace();
    var negative = false;
    if (!eof && (bytes[pos] == 0x2B || bytes[pos] == 0x2D)) {
      negative = bytes[pos] == 0x2D;
      pos++;
    }
    var intPart = 0;
    var any = false;
    while (!eof && bytes[pos] >= 0x30 && bytes[pos] <= 0x39) {
      intPart = intPart * 10 + (bytes[pos] - 0x30);
      pos++;
      any = true;
    }
    var isReal = false;
    var fraction = 0.0;
    var scale = 1.0;
    if (!eof && bytes[pos] == 0x2E) {
      isReal = true;
      pos++;
      while (!eof && bytes[pos] >= 0x30 && bytes[pos] <= 0x39) {
        fraction = fraction * 10 + (bytes[pos] - 0x30);
        scale *= 10;
        pos++;
        any = true;
      }
    }
    if (!any) fail('期望一个数字');
    if (!isReal) return negative ? -intPart : intPart;
    final value = intPart + fraction / scale;
    return negative ? -value : value;
  }

  Object? value() {
    skipSpace();
    if (eof) fail('对象在文件末尾处被截断');
    final c = bytes[pos];
    if (c == 0x2F) return name();
    if (c == 0x28) return literalString();
    if (c == 0x3C) {
      if (pos + 1 < bytes.length && bytes[pos + 1] == 0x3C) return dictionary();
      return hexString();
    }
    if (c == 0x5B) return array();
    if (c == 0x74) {
      if (consumeKeyword('true')) return true;
      fail('无法识别的对象起始关键字');
    }
    if (c == 0x66) {
      if (consumeKeyword('false')) return false;
      fail('无法识别的对象起始关键字');
    }
    if (c == 0x6E) {
      if (consumeKeyword('null')) return null;
      fail('无法识别的对象起始关键字');
    }
    if (c == 0x2B || c == 0x2D || c == 0x2E || (c >= 0x30 && c <= 0x39)) {
      return numberOrRef();
    }
    fail('无法识别的对象起始字节 0x' + c.toRadixString(16));
  }

  Object numberOrRef() {
    final first = number();
    if (first is! int) return first;
    final afterFirst = pos;
    skipSpace();
    if (!eof && bytes[pos] >= 0x30 && bytes[pos] <= 0x39) {
      final second = number();
      if (second is int) {
        skipSpace();
        if (!eof && bytes[pos] == 0x52) {
          final after = pos + 1;
          if (after >= bytes.length ||
              _isWhitespace(bytes[after]) ||
              _isDelimiter(bytes[after])) {
            pos = after;
            return _PdfRef(first, second);
          }
        }
      }
    }
    // 不是引用：回到第一个数字之后。
    pos = afterFirst;
    return first;
  }

  _PdfName name() {
    pos++; // 前导 '/'
    final out = <int>[];
    while (!eof) {
      final c = bytes[pos];
      if (_isWhitespace(c) || _isDelimiter(c)) break;
      if (c == 0x23 && pos + 2 < bytes.length) {
        final high = _hexValue(bytes[pos + 1]);
        final low = _hexValue(bytes[pos + 2]);
        if (high >= 0 && low >= 0) {
          out.add(high * 16 + low);
          pos += 3;
          continue;
        }
      }
      out.add(c);
      pos++;
    }
    return _PdfName(latin1.decode(Uint8List.fromList(out), allowInvalid: true));
  }

  _PdfArray array() {
    pos++; // '['
    final items = <Object?>[];
    while (true) {
      skipSpace();
      if (eof) fail('数组在文件末尾处截断');
      if (bytes[pos] == 0x5D) {
        pos++;
        return _PdfArray(items);
      }
      items.add(value());
    }
  }

  _PdfDict dictionary() {
    final openAt = pos;
    pos += 2; // '<<'
    final map = <String, Object?>{};
    final spans = <String, _Span>{};
    while (true) {
      skipSpace();
      if (eof) fail('字典在文件末尾处截断');
      if (bytes[pos] == 0x3E) {
        final closeAt = pos;
        pos += 2;
        return _PdfDict(map, spans, openAt, closeAt);
      }
      if (bytes[pos] != 0x2F) fail('字典的键必须是名字（/Key）');
      final key = name();
      skipSpace();
      final start = pos;
      final item = value();
      map[key.value] = item;
      spans[key.value] = _Span(start, pos);
    }
  }

  /// 十六进制串 <...>：只记录原始字节区间，不解释编码。
  Object hexString() {
    final openAt = pos;
    pos++; // '<'
    while (!eof && bytes[pos] != 0x3E) {
      pos++;
    }
    if (eof) fail('十六进制串没有结束的 >');
    pos++; // '>'
    return _RawString(openAt, pos);
  }

  /// 字面串 (...)：处理转义与嵌套括号，只记录区间。
  Object literalString() {
    final openAt = pos;
    pos++; // '('
    var depth = 1;
    while (!eof) {
      final c = bytes[pos];
      if (c == 0x5C) {
        pos += 2;
        continue;
      }
      if (c == 0x28) depth++;
      if (c == 0x29) {
        depth--;
        if (depth == 0) {
          pos++;
          return _RawString(openAt, pos);
        }
      }
      pos++;
    }
    fail('字面串没有结束的 )');
  }
}
