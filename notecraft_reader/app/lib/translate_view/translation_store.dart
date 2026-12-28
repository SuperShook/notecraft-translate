// TRANSVIEW 译文记录（落盘）。
//
// 每本书 × 目标语言一份 JSON（放在 exe 同级的 translations/ 下，和 logs/、pdfcache/
// 同一套位置约定——实测 release 进程里 %APPDATA% 环境变量拿不到，exe 同级可写）。
// 存的是「块框 + 译文」（与 PaperDuet 的 units/translations 同一个意思），不存
// 字号/换行位置：那些按当前字体在渲染时现算。导出 PDF 也吃这同一份记录。
//
// 只存「可翻译且已译出」的块：没译出的块保留原页文字，不需要记录。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/ocr/translate_block.dart';

class TranslationStore {
  static const String schema = 'translate.store.v2';

  /// 抽取版本（分块规则版本）。分块规则一改就 +1：旧译文仍可用，但「跳过 LOAD」
  /// 只认这个版本写出的 store（否则会拿旧分块的块去渲染 → 碎块/旧切分复活）。
  /// v3 = 原生几何段流（PB merge loop + 清泉 _can_merge_body + 栏缝拆段）。
  /// v7 = text_spans zmt 规则（gap>max(24pt,2.5×height) + center-gap 中缝切栏 + new_seg 传递到块层）。
  /// v8 = 行首悬挂编号（7.1/7.2…，Helvetica 标签 + Palatino 正文）不再按字体族拆 span；
  ///      块级编号识别支持分级编号 → 学习目标 5 条不再并成 3 行。
  /// v9 = 字符级样式段（颜色/粗体/斜体逐字符保留）；栏缝改 x 投影覆盖率；run-in 标题
  ///      只在真正段首生效；chart 框按表格单元格拆译。
  /// 抽取版本只决定是否走 LOAD-SKIP 与是否重建块；译文复用由 live_translate._loadBlocks
  /// 的 cacheTrusted 逐块校验（非目录页旧版译文仍可用匹配上的部分）。
  /// v10 = ToC 页码并入 span 拆分时保留字符级 runs（p15_b4 等彩色 ■ 不再被并成灰粗体）；
  ///       footnote 可译可渲染（与 planBlocks 一致）；footer 不再并入 footnote。
  /// v11 = 粗体判定补 -BdCn/-BdIt 等字重后缀（ToC "DEMOCRACY:" 在源 PDF 是粗体、
  ///       旧判据只认 -Bd 结尾 → 整段标签漏判粗体）；数字与 '.'/')' 间不再补空格
  ///       （"1 .1" → "1.1"，学习目标 1.1–1.7 才逐条成块）。
  /// v12 = 行片段合并加中位基线校验（p53 边注紧行距 7.5pt/9pt 两行不再被 bbox 重叠误并成
  ///       一行交错乱码 — 真因不是 cmap 损坏）；
  /// v13 = footer 标签按内容区分页面家具与边注（p50 "Celts" 不再当页眉不译）；
  ///       Key Terms 词汇表每行条目单独成块（换行不再被吞）。
  /// v14 = 竖排/旋转文字：FPDFText_GetCharAngle 识别 90°/-90°（p129 图表 y 轴 Percent）
  ///       成旋转 span/块（Block.rotation），排版按旋转 placement、导出按矩阵旋转；
  ///       image（插图）框里可选文字层（p132 示意图标签）按可译单元格块输出，
  ///       不再回落 kind=other 不译。
  /// v15 = 文字层控制字符/软连字符清理（0x02 → '-' 并让跨行断词合并为完整单词，
  ///       如 "compara\x02 tive" → "comparative"；去掉 \x02 污染翻译/选区匹配）。
  /// v16 = 同基线升部字归行修正（p56 小标题 "Prime Ministers and Democracy" 不再被
  ///       拆成 "P i"/"Mi i"/"r me n sters and Democracy"）；绕排/侧栏旁续行连字符
  ///       词与流拼接（p56 "the pres-"+"ent royal family" 不再拆成两块翻成 "ent（系）"）。
  /// v17 = span/块携带原 PDF 字符流顺序 streamOrder（选文顺序复刻原 PDF）。
  static const int extractVersion = 17;

  /// 目标语言归一成 store key（zh-CN/zh-Hans/zh → zh）。
  static String langKeyOf(String targetLang) {
    final l = targetLang.trim().toLowerCase().replaceAll('_', '-');
    if (l.startsWith('zh')) {
      // 繁體中文独立一份（不能和简体共用同一个文件：旧版把 zh-TW 折成 zh，
      // 结果设了繁体目标仍读回简体译文）。
      if (l.contains('tw') || l.contains('hant') || l.contains('hk')) {
        return 'zh-tw';
      }
      return 'zh';
    }
    if (l.startsWith('en')) return 'en';
    if (l.startsWith('ja')) return 'ja';
    return l.isEmpty ? 'zh' : l;
  }

  /// 测试用：把落盘目录指到临时目录（避免写进 flutter_tester 安装目录）。
  static Directory? debugDirOverride;

  static Directory dirOf() {
    final Directory? ov = debugDirOverride;
    if (ov != null) return ov;
    final String exe = Platform.resolvedExecutable;
    final int sep = exe.lastIndexOf(Platform.pathSeparator);
    final String base = sep > 0
        ? exe.substring(0, sep)
        : Directory.current.path;
    return Directory(base + Platform.pathSeparator + 'translations');
  }

  static String fileStem(String key) {
    var h = 0x811c9dc5;
    for (final int c in key.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    final String s = key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final String tail = s.length > 60 ? s.substring(s.length - 60) : s;
    return tail + '_' + h.toRadixString(16).padLeft(8, '0');
  }

  static File fileFor(String bookKey, String lang) => File(
    dirOf().path +
        Platform.pathSeparator +
        fileStem(bookKey) +
        '.' +
        langKeyOf(lang) +
        '.json',
  );

  /// 当前页内更新块。authoritative=true（live 翻译通道）时 scope 内的页以 incoming
  /// 为准：本轮 live 明确判定为「未译/被拒/校验不过」的块必须落盘为空。旧行为在这里
  /// 按 id+原文把磁盘旧译文复活 —— 而 live LOAD 侧已把同一块当坏缓存拒掉（样式签名
  /// 变化 / 卫生规则），于是「store 有译文、页面却是英文」死循环（p17_b2/p285_b5）。
  /// translated_view_page 整本离线翻译不传 authoritative，保留旧行为。
  static List<TranslateBlock> mergePageScope(
    List<TranslateBlock> old,
    List<TranslateBlock> incoming, {
    bool authoritative = false,
  }) {
    final Set<int> scope = <int>{for (final b in incoming) b.page};
    final Map<String, TranslateBlock> oldById = <String, TranslateBlock>{
      for (final b in old)
        if (scope.contains(b.page)) b.id: b,
    };
    final List<TranslateBlock> merged = <TranslateBlock>[
      for (final b in old)
        if (!scope.contains(b.page)) b,
      if (authoritative)
        for (final b in incoming) b
      else
        for (final b in incoming) _keepOldTranslation(b, oldById[b.id]),
    ];
    return merged;
  }

  static TranslateBlock _keepOldTranslation(
    TranslateBlock incoming,
    TranslateBlock? old,
  ) {
    final String? existing = old?.translatedText;
    if (old == null ||
        old.sourceText != incoming.sourceText ||
        (incoming.translatedText?.trim().isNotEmpty ?? false) ||
        !(existing?.trim().isNotEmpty ?? false)) {
      return incoming;
    }
    return incoming.withTranslation(existing);
  }

  // P4 修复：跨页并发后多个页会同时调 save()；旧实现「读-改-写」无锁且直接覆盖写
  // 目标文件 —— 并发时读到半截/空文件 → load 返回 null → old=[] → 只写出当前一页，
  // 整本缓存被清空（实测 18:51 的 P4 实跑把 114 页 store 写剩 28 页）；读方也可能
  // 读到写了一半的 JSON。现在：① static 串行链让 save 一个接一个；② 写 .tmp 再
  // rename 原子替换，读者永远看到完整旧文件或完整新文件。
  static Future<void> _saveChain = Future<void>.value();

  /// 只替换本轮覆盖到的页，保留其它页；每页存全部 source blocks，未译块靠 bbox 画占位。
  static Future<void> save(
    String bookKey,
    String lang,
    List<TranslateBlock> blocks, {
    bool authoritative = false,
  }) {
    final Future<void> next = _saveChain.then(
      (_) => _saveImpl(bookKey, lang, blocks, authoritative: authoritative),
    );
    _saveChain = next.then((_) {}, onError: (_) {});
    return next;
  }

  static Future<void> _saveImpl(
    String bookKey,
    String lang,
    List<TranslateBlock> blocks, {
    bool authoritative = false,
  }) async {
    final List<TranslateBlock> old =
        await load(bookKey, lang) ?? const <TranslateBlock>[];
    final merged = mergePageScope(old, blocks, authoritative: authoritative);
    final kept = <Map<String, dynamic>>[for (final b in merged) b.toJson()];
    // 页级抽取版本：本轮写到的页记当前 extractVersion；其它页保留旧值。
    final Map<int, int> oldPages = await loadExtractPages(bookKey, lang);
    for (final TranslateBlock b in blocks) {
      oldPages[b.page] = extractVersion;
    }
    final payload = <String, dynamic>{
      'schema': schema,
      'extract': extractVersion,
      'extract_pages': <String, dynamic>{
        for (final MapEntry<int, int> e in oldPages.entries)
          e.key.toString(): e.value,
      },
      'book_key': bookKey,
      'lang': langKeyOf(lang),
      'saved_at': DateTime.now().toUtc().toIso8601String(),
      'blocks': kept,
    };
    final f = fileFor(bookKey, lang);
    if (!f.parent.existsSync()) f.parent.createSync(recursive: true);
    final File tmp = File(f.path + '.tmp');
    await tmp.writeAsString(jsonEncode(payload), flush: true);
    try {
      await tmp.rename(f.path);
    } catch (_) {
      try {
        if (f.existsSync()) await f.delete();
      } catch (_) {}
      await tmp.rename(f.path);
    }
  }

  /// 每页的抽取版本（页号 → 写入时的 extractVersion）。老文件没有 → 空表。
  /// 必须按页记：save() 只覆盖本轮处理的页，其它页还是旧分块（不能因为整份文件
  /// 写了新版本号就以为旧页也是新版本 —— 那会让旧碎块在「跳过 LOAD」后复活）。
  static Future<Map<int, int>> loadExtractPages(
    String bookKey,
    String lang,
  ) async {
    final f = fileFor(bookKey, lang);
    if (!f.existsSync()) return <int, int>{};
    try {
      final Object? raw = jsonDecode(await f.readAsString());
      if (raw is! Map) return <int, int>{};
      final Object? ep = raw['extract_pages'];
      final Map<int, int> out = <int, int>{};
      if (ep is Map) {
        ep.forEach((Object? k, Object? v) {
          final int? pg = int.tryParse(k.toString());
          if (pg != null && v is num) out[pg] = v.toInt();
        });
      }
      return out;
    } catch (_) {
      return <int, int>{};
    }
  }

  static Future<List<TranslateBlock>?> load(String bookKey, String lang) async {
    final f = fileFor(bookKey, lang);
    if (!f.existsSync()) return null;
    try {
      final Object? raw = jsonDecode(await f.readAsString());
      if (raw is! Map) return null;
      if (raw['schema'] != schema) return null;
      final list = raw['blocks'];
      if (list is! List) return null;
      final out = <TranslateBlock>[];
      for (final e in list) {
        final b = _blockFromJson(e);
        if (b != null) out.add(b);
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  static TranslateBlock? _blockFromJson(Object? e) {
    if (e is! Map) return null;
    final String? id = e['id'] as String?;
    final Object? page = e['page'];
    final String? kindName = e['kind'] as String?;
    final Object? bb = e['bbox_px'];
    final String? source = e['source_text'] as String?;
    if (id == null ||
        page is! num ||
        kindName == null ||
        bb is! List ||
        source == null) {
      return null;
    }
    BlockKind kind = BlockKind.text;
    for (final k in BlockKind.values) {
      if (k.name == kindName) {
        kind = k;
        break;
      }
    }
    List<double> nums(Object? v) => <double>[
      if (v is List)
        for (final x in v)
          if (x is num) x.toDouble(),
    ];
    final bboxPt = e['bbox_pt'];
    final Object? rawLines = e['lines_pt'];
    List<List<double>>? linesPt;
    if (rawLines is List) {
      final out = <List<double>>[];
      for (final row in rawLines) {
        if (row is List && row.length == 4) {
          final r = <double>[];
          for (final v in row) {
            if (v is! num) break;
            r.add(v.toDouble());
          }
          if (r.length == 4) out.add(r);
        }
      }
      if (out.isNotEmpty) linesPt = out;
    }
    return TranslateBlock(
      id: id,
      page: page.toInt(),
      kind: kind,
      bboxPx: nums(bb),
      bboxPt: bboxPt is List && bboxPt.length == 4 ? nums(bboxPt) : null,
      linesPt: linesPt,
      sourceText: source,
      spanIds: <String>[
        if (e['span_ids'] is List)
          for (final s in e['span_ids'] as List)
            if (s is String) s,
      ],
      fontSizePt: (e['font_size_pt'] as num?)?.toDouble(),
      lineHeightRatio: (e['line_height_ratio'] as num?)?.toDouble(),
      fontFamily: e['font_family'] as String?,
      translatedText: e['target_text'] as String?,
      defaultTranslatedText: e['default_text'] as String?,
      defaultStyleInfo: _ints(e['default_style_info']),
      styleRuns: _intRuns(e['style_runs']),
      styleInfo: _ints(e['style_info']),
      textColor: (e['text_color'] as num?)?.toInt(),
      rotation: (e['rotation'] as num?)?.toInt() ?? 0,
      streamOrder: (e['stream_order'] as num?)?.toInt() ?? 0,
    );
  }

  static List<List<int>>? _intRuns(Object? v) {
    if (v is! List) return null;
    final out = <List<int>>[];
    for (final r in v) {
      if (r is! List || r.length < 3) continue;
      final a = r[0], b = r[1], c = r[2];
      if (a is num && b is num && c is num) {
        out.add(<int>[a.toInt(), b.toInt(), c.toInt()]);
      }
    }
    return out.isEmpty ? null : out;
  }

  static List<int>? _ints(Object? v) {
    if (v is! List) return null;
    final out = <int>[];
    for (final x in v) {
      if (x is num) out.add(x.toInt());
    }
    return out.isEmpty ? null : out;
  }
}
