// PDF 目录/书签提取与页码校准 —— 对外入口（桶文件）。
//
// 本库是 Python 侧 src/ocrpdf/toc.py 的 Dart 移植，按职责拆成四个模块：
//   toc_types.dart      TocNode / TocEntry / CalibrationResult / DriftPoint /
//                       TocExtraction / SpanPart / MergedLine + Python strip()
//   outline_reader.dart read_outline       -> readOutline     （pikepdf -> pdfium）
//   toc_parser.dart     _norm_num / merge_line_spans / parse_toc_page /
//                       find_toc_pages / is_junk_title / clean_outline / dedupe_pages
//   toc_calibrate.dart  calibrate_offset / build_tree / nodes_from_outline /
//                       detect_drift / recalibrate
//   （本文件）          extract_toc -> extractToc，verify_targets -> verifyTargets
//
// 移植目标是与 Python 版逐条一致的输出（同一本书同样的节点数/level/title/page、
// 同样的目录页解析结果、同样的树），因此 Python 里那些"看起来像 bug"的行为
// （例如 _norm_num 用子串判定中文数字、most_common 并列取插入序第一个）
// 都按原样保留，并在注释里标明来源。只读不写，不写回 PDF（Python 版也没有）。
import 'dart:ffi';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;

import '../pdf/pdfium_ffi.dart';
import 'outline_reader.dart';
import 'toc_calibrate.dart';
import 'toc_page_map.dart';
import 'toc_parse_v2.dart';
import 'toc_parser.dart';
import 'toc_sequence.dart';
import 'toc_types.dart';

export 'outline_reader.dart';
export 'toc_calibrate.dart';
export 'toc_page_map.dart';
export 'toc_parse_v2.dart';
export 'toc_parser.dart';
export 'toc_types.dart';

/// 外部标定出来的页码映射（当前唯一来源：跨页页脚窄带采样，见
/// [calibrateFromFolioSamples]）。
///
/// 为什么需要它：目录页附近的证据本身就在**前置页编号区**里，按那里反推偏移
/// 只会得到前置页那套编号的偏移（实测 scan_bm_09 得 -3，而正文真值 +11）；
/// 页脚采样则是跨全书取点。有了它，[extractToc] 不再需要拿「印证票数」去猜
/// 目录页附近那几个样本可不可信 —— 采样自己已经做过门槛判定。
class TocPageMapOverride {
  const TocPageMapOverride({
    required this.segments,
    required this.support,
    this.source = 'folio-strips',
  });

  /// 段表；空表 = 采样判为矛盾，明确要求不出页码。
  final List<PageSegment> segments;

  /// 互相印证的采样票数（写进 info 的 folioCorroborated，便于日志核对）。
  final int support;

  /// 校准来源标签（写进 info 的 calibrationSource）。
  final String source;
}

/// 一站式：返回树 + info。
///
/// 三级降级与 Python 的 extract_toc 完全一致：outline -> toc_page -> none。
/// [spansByPage] 每页一条，键名契约同 spans.json（page dict 里带 spans，
/// 每个 span 带 text / bbox_px）。
/// [useV2] 为 true（默认）时「无 outline 的目录页提取」走 toc_parse_v2.dart
/// 的几何驱动算法（不依赖编号前缀）；传 false 回到只认编号前缀的旧解析器
/// （toc_parser.dart parseTocPage，与 Python toc.py 逐条对齐，被 golden 钉住）。
/// 注意：有 outline 时的 offset 校准仍固定用旧解析器——calibrateOffset 按旧的
/// num 口径匹配，且端到端 golden 测试锁住了那条链的 offset/confidence。
TocExtraction extractToc(
  String pdfPath, {
  List<Object?>? spansByPage,
  bool useV2 = true,
  TocPageMapOverride? pageMapOverride,
  bool orderByPage = true,
}) {
  var outline = readOutline(pdfPath);
  if (outline.isNotEmpty) {
    // 清洗垃圾书签（.pdg 文件名、纯页码）并重编层级
    outline = cleanOutline(outline);
  }

  if (outline.isNotEmpty) {
    int? offset;
    var conf = 0.0;
    var matched = 0;
    if (spansByPage != null && spansByPage.isNotEmpty) {
      final tocPages = findTocPages(spansByPage);
      // 这条分支只用目录页条目去校准 offset（树来自 outline 本身），
      // calibrateOffset 按 V1 的 num 口径匹配，且端到端 golden 测试钉住了
      // 这条链的 offset/confidence。所以这里固定走 V1，V2 只影响下面的
      // 「无 outline」提取分支。
      final entries = collectTocEntries(
        spansByPage,
        tocPages,
        useV2: false,
      );
      if (entries.isNotEmpty) {
        final c = calibrateOffset(outline, entries);
        offset = c.offset;
        conf = c.confidence;
        matched = c.matched;
      }
    }
    final nodes = nodesFromOutline(outline, offset: offset);
    return TocExtraction(buildTree(nodes), <String, Object?>{
      'source': 'outline',
      'offset': offset,
      'confidence': double.parse(conf.toStringAsFixed(3)),
      'matched': matched,
      'total': outline.length,
    });
  }

  // 无 Outline -> 试目录页解析
  if (spansByPage != null && spansByPage.isNotEmpty) {
    final tocPages = findTocPages(spansByPage);
    final entries = collectTocEntries(spansByPage, tocPages, useV2: useV2);
    if (entries.isNotEmpty) {
      final List<TocNode> roots;
      if (useV2) {
        // V2 已经建好树，按树深度定 level
        roots = nodesFromEntries(tocPageRoots(spansByPage, tocPages), 1);
      } else {
        final nodes = <TocNode>[];
        for (final e in entries) {
          final pp = e.printPage;
          nodes.add(TocNode(e.title, e.levelHint, page: pp, printPage: pp));
        }
        roots = buildTree(nodes);
      }
      // 关键：目录页给的是「书上印的页码」，书签要跳的是「PDF 物理页」。
      // 用 spans 里的页脚页码建映射表（toc_page_map.dart），把 printPage 换算成物理页。
      // 否则整本书签会统一偏移（实测某书恒定偏 +12 页）。
      //
      // 校准来源两级：优先 [buildPageMapFromSpans] 的段表（多段 = 逐章偏移，
      // 跟得住漂移）；段表为空时才退到逐页页码多数表决（[folioMajorityOffset]）
      // 的单点偏移。
      //
      // 旧代码还有第三条规则：「段表里覆盖最广那段的偏移与多数表决不符，就整表
      // 换成单点偏移」。它已删除。理由是实测漂移客观存在（《C陷阱与缺陷》印刷 63
      // 落在 pdf 74、印刷 111 落在 pdf 121，47 页里偏移从 +11 漂到 +10），而多数
      // 表决本质上只能给一个常数，那条规则等于用常数覆盖已量到的漂移；而段表被
      // 噪声切碎时，多数表决同样只是噪声的众数，换了也没救（真频段在旧切法下被
      // 切成单页段丢掉了 —— 现在段表按支持度聚簇，噪声根本凑不成段）。
      final pageCount = spansByPage.length;
      final override = pageMapOverride;
      final List<PageSegment> segments;
      final String calibrationSource;
      if (override != null) {
        // 跨页采样标定优先。它读的是全书散点的页脚，而下面这条链读的是目录页
        // 附近那几页 —— 那里恰好是前置页编号区，反推出来的偏移属于前置页，
        // 不属于正文（实测 scan_bm_09：目录页邻域 -3，正文真值 +11）。
        segments = override.segments;
        calibrationSource = override.source;
      } else {
        var built = buildPageMapFromSpans(spansByPage);
        var source = 'segments';
        final folio = folioMajorityOffset(spansByPage, excludePages: tocPages);
        if (built.isEmpty && folio != null) {
          built = <PageSegment>[
            PageSegment(
              printedStart: 1,
              pdfStart: 1 + folio.offset,
              printedEnd: pageCount,
            ),
          ];
          source = 'folio';
        }
        segments = built;
        calibrationSource = source;
      }

      // 印证票数：把逐页读到的页码按**整张表**映射回去，落回它自己那一页才算
      // 印证。单段表时它就退化成多数表决的票数（folio.count），多段表时它检验
      // 的是「每段在自己的区间里都自洽」，这才是「全书页码已校验」的实物证据。
      final readings = folioReadings(spansByPage, excludePages: tocPages);
      var corroborated = 0;
      for (final r in readings) {
        if (mapPrintedToPdf(segments, r.printed) == r.pdfPage) {
          corroborated++;
        }
      }
      // 外部标定时票数来自采样（[TocPageMapOverride.support]），不能用目录页
      // 邻域的票数去否决它：那份证据本来就是在错的区域采的。
      final evidence = override?.support ?? corroborated;

      // 合理性兜底：偏移必须让印刷页落在文档范围内（印刷页码 300 但全书只有
      // 200 页这种，宁可不出书签也不要把错页码写进去）。
      //
      // 页码多数表决的票数太少时还要再查一层：**目录页自身按这个偏移反推出来的
      // 印刷页码必须落在 1..pageCount 里**。A11（偏移 42，目录在 p12-14 -> 反推
      // -30）与 C02（偏移 526，目录在 p1-16 -> 反推 -525）就是这么被识破的：
      // 它们的页码读数全是垃圾、票数极少，写进去就是「书签建出来了但跳转全错」。
      // 而 A08 的目录页属于前言（本就没有印刷页码，反推为负），但它有 150+ 票
      // 印证，所以仍然采信。
      final offset = segments.isEmpty
          ? null
          : (segments.first.pdfStart - segments.first.printedStart);
      final impliedOk = tocPages.every((p) {
        final printed = (p + 1) - (offset ?? 0);
        return printed >= 1 && printed <= pageCount;
      });
      // 印证票数太少（< 5）且目录页反推不出合法印刷页时不采信：证据只有一两页
      // 就写书签，等于把「书签建出来了但跳转全错」重新引入。
      //
      // 有 [pageMapOverride] 时这一条不适用：外部标定（跨页页脚采样，见
      // toc_page_map.dart 的 calibrateFromFolioSamples）自己已经按「≥3 条互相
      // 印证的读数」把过关，票数在 override.support 里；至于「目录页反推不出
      // 合法印刷页」，那正是旧标定错的地方（目录页在前置罗马页码区），拿它去
      // 否决新证据等于让错的一方当裁判。冲突由 override 传空段表表达。
      final refuse = segments.isEmpty ||
          (offset != null && offset.abs() > pageCount) ||
          (override == null && evidence < 5 && !impliedOk);

      var unmapped = 0;
      var dropped = 0;

      // TocNode 全是 final 字段，所以这里做不可变变换而不是就地改写。
      // 映射不到 / 越界 / 拒绝校准时 page 置 null（丢弃并计数），不再拿印刷页
      // 冒充物理页（那是「书签建出来了但跳转全错」的根因）。
      List<TocNode> mapTree(List<TocNode> nodes) {
        return <TocNode>[
          for (final n in nodes)
            TocNode(
              n.title,
              n.level,
              page: () {
                if (refuse) {
                  if (n.printPage != null) dropped++;
                  return null;
                }
                final pp = n.printPage;
                if (pp != null) {
                  final mapped = mapPrintedToPdf(segments, pp);
                  if (mapped != null && mapped >= 1 && mapped <= pageCount) {
                    return mapped;
                  }
                  unmapped++;
                  dropped++;
                }
                return n.page;
              }(),
              printPage: n.printPage,
              children: mapTree(n.children),
            ),
        ];
      }

      var mappedRoots = mapTree(roots);

      // 按页码把同层兄弟排好。目录的印刷顺序本来就是页码顺序，而两栏目录按行
      // 主序合并后条目会左右交错（实测 big_03 67 条里 30 条、big_05 268 条里
      // 123 条页码「倒退」，排序后掉到 0 与 1 —— 它们的页码没错，错的只是顺序）。
      // 只动同层兄弟，父子结构原样保留。
      if (orderByPage) mappedRoots = orderTreeByPage(mappedRoots);

      return TocExtraction(mappedRoots, <String, Object?>{
        'source': 'toc_page',
        'offset': offset,
        'confidence': 0.0,
        'matched': entries.where((e) => e.printPage != null).length,
        'total': entries.length,
        'pageMapSegments': segments.length,
        'unmappedPrintedPages': unmapped,
        'entriesDropped': dropped,
        'calibrationSource': calibrationSource,
        'refusedCalibration': refuse,
        'orderedByPage': orderByPage,
        'folioCorroborated': evidence,
        if (override != null) 'pageMapOverrideSupport': override.support,
        'folioReadings': readings.length,
      });
    }
  }

  return const TocExtraction(<TocNode>[], <String, Object?>{
    'source': 'none',
    'offset': null,
    'confidence': 0.0,
    'matched': 0,
    'total': 0,
  });
}


/// 同层兄弟按页码递归排好（父子的相对结构不变）。
///
/// 排序键优先用印刷页码：它是目录页上真印着的那个数；没有时才用映射后的物理页。
/// 没有页码的条目由 [sortSiblingsByPage] 按前一条的页码定位，绝不丢。
List<TocNode> orderTreeByPage(List<TocNode> nodes) {
  if (nodes.length < 2) {
    return <TocNode>[
      for (final n in nodes)
        TocNode(
          n.title,
          n.level,
          page: n.page,
          printPage: n.printPage,
          children: orderTreeByPage(n.children),
          titleSource: n.titleSource,
          srcPageIndex: n.srcPageIndex,
          originalTitle: n.originalTitle,
        ),
    ];
  }
  final sorted = sortSiblingsByPage<TocNode>(
    nodes,
    (TocNode n) => n.printPage ?? n.page,
  );
  return <TocNode>[
    for (final n in sorted)
      TocNode(
        n.title,
        n.level,
        page: n.page,
        printPage: n.printPage,
        children: orderTreeByPage(n.children),
        titleSource: n.titleSource,
        srcPageIndex: n.srcPageIndex,
        originalTitle: n.originalTitle,
      ),
  ];
}

/// 按 [useV2] 收集目录页条目。
///
/// V1（useV2=false）：逐页 parseTocPage，编号前缀驱动的旧路径。
/// V2（默认）：整本目录页交给 parseTocPagesV2（几何驱动 + 建树 + 语义修补），
/// 再把条目树扁平化成带 level 的列表。
List<TocEntry> collectTocEntries(
  List<Object?> spansByPage,
  List<int> tocPages, {
  bool useV2 = true,
}) {
  if (!useV2) {
    final entries = <TocEntry>[];
    for (final pi in tocPages) {
      if (pi < 0 || pi >= spansByPage.length) continue;
      final sl = spansByPage[pi];
      if (sl is Map<String, Object?>) entries.addAll(parseTocPage(sl));
    }
    return entries;
  }
  return flattenTocEntries(tocPageRoots(spansByPage, tocPages));
}

/// V2：多页合并后的条目树根列表。
List<TocEntry> tocPageRoots(List<Object?> spansByPage, List<int> tocPages) {
  final pages = <Map<String, dynamic>>[];
  // 目录页通常不连续（本书 p11 + p12），条目上的 pageIndex 必须能回到绝对页下标
  // ——内链的「从哪一页点」靠它，写错就落到无关页上。
  final origins = <int>[];
  for (final pi in tocPages) {
    if (pi < 0 || pi >= spansByPage.length) continue;
    final sl = spansByPage[pi];
    if (sl is Map) {
      pages.add(Map<String, dynamic>.from(sl));
      origins.add(pi);
    }
  }
  if (pages.isEmpty) return const <TocEntry>[];
  return parseTocPagesV2(pages, pageIndices: origins);
}

/// 把 V2 条目树按深度转成 TocNode 树（level 从 1 起，最深 6 级）。
List<TocNode> nodesFromEntries(List<TocEntry> entries, int level) {
  final out = <TocNode>[];
  for (final e in entries) {
    final pp = e.printPage;
    out.add(
      TocNode(
        e.title,
        math.min(level, 6),
        page: pp,
        printPage: pp,
        children: nodesFromEntries(e.children, level + 1),
      ),
    );
  }
  return out;
}

/// 抽验书签跳转页是否真的是目标章节（靠文字层验证）。
///
/// Python 用 PyMuPDF 取文字；这里换成 pdfium 文字层，二者换行/切词口径不同，
/// 但比对只用「标题前 6 字是否出现」，属语义等价而非逐字节等价。
List<Map<String, Object?>> verifyTargets(
  String pdfPath,
  List<TocNode> nodes, {
  int sample = 8,
}) {
  final results = <Map<String, Object?>>[];
  final PdfiumFfi engine;
  try {
    engine = PdfiumFfi.instance;
  } on Object {
    return results;
  }
  final api = engine.api;
  try {
    engine.initLibrary();
  } on Object {
    return results;
  }
  final nativePath = pdfPath.toNativeUtf8();
  final document = api.FPDF_LoadDocument(nativePath.cast(), nullptr);
  if (document == nullptr) {
    calloc.free(nativePath);
    return results;
  }
  try {
    final pageCount = api.FPDF_GetPageCount(document);
    var chapters = nodes
        .where((n) => n.level == 1 && n.page != null && n.page != 0)
        .toList();
    if (chapters.isEmpty) {
      chapters = nodes
          .where((n) => n.page != null && n.page != 0)
          .take(sample)
          .toList();
    }
    if (chapters.isEmpty) return results;

    final step = math.max(1, chapters.length ~/ sample);
    final sampled = <TocNode>[];
    for (var i = 0; i < chapters.length && sampled.length < sample; i += step) {
      sampled.add(chapters[i]);
    }
    for (final n in sampled) {
      final page = n.page!;
      final pi = page - 1;
      if (pi < 0 || pi >= pageCount) {
        results.add(<String, Object?>{
          'title': n.title,
          'expected_page': page,
          'actual_page': null,
          'ok': false,
          'evidence': 'out of range',
        });
        continue;
      }
      final key = String.fromCharCodes(pyStrip(n.title).runes.take(6));
      int? foundPage;
      for (final delta in const <int>[0, 1, -1, 2, -2, 3, -3]) {
        final pj = pi + delta;
        if (pj < 0 || pj >= pageCount) continue;
        final text = _pageText(api, document, pj).replaceAll(' ', '');
        if (key.isNotEmpty && text.contains(key.replaceAll(' ', ''))) {
          foundPage = pj + 1;
          break;
        }
      }
      final ok = foundPage == page;
      results.add(<String, Object?>{
        'title': n.title,
        'expected_page': page,
        'actual_page': foundPage,
        'ok': ok,
        'evidence': ok
            ? 'matched'
            : foundPage == null
            ? 'not found'
            : 'drift ' +
                  (foundPage - page >= 0 ? '+' : '') +
                  (foundPage - page).toString(),
      });
    }
  } on Object {
    return results;
  } finally {
    api.FPDF_CloseDocument(document);
    calloc.free(nativePath);
  }
  return results;
}

String _pageText(
  pdfium.PDFium api,
  pdfium.FPDF_DOCUMENT document,
  int pageIndex,
) {
  final page = api.FPDF_LoadPage(document, pageIndex);
  if (page == nullptr) return '';
  final textPage = api.FPDFText_LoadPage(page);
  try {
    if (textPage == nullptr) return '';
    return PdfiumFfi.instance.textPageToString(textPage);
  } finally {
    if (textPage != nullptr) PdfiumFfi.instance.closeTextPage(textPage);
    api.FPDF_ClosePage(page);
  }
}
