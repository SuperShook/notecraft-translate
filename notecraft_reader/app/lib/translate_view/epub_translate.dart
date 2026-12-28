// EPUB 译文视图（先做文字重排版）：从 EpubBookSource 的已排版页 TextItem 生成块，
// 用现有批量翻译 prompt 翻译（liveChat + batch_translate），右栏白纸重排译文。
//
// 与 PDF 译文的关系：复用同一套 _transMode 开关/工具栏/翻译设置/术语/多语言/协议；
// 不生成 PDF 虚拟书、不修改源 EPUB；非文字项（图片/表格/公式）本版不绘制（留空）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_ocr/ocr/translate/batch_translate.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

import '../legacy/epub_engine/epub_css.dart' show CssBox, CssBorderSide;

import '../app/log.dart';
import '../legacy/epub_engine/epub_document.dart' show TextRun;
import '../legacy/epub_engine/epub_layout.dart';
import '../legacy/epub_engine/epub_source.dart';
import '../reader/lookup/providers/ai_translate.dart';
import '../reader/lookup/provider_factory.dart' show PostJson;
import 'live_translate.dart' show liveChat, targetLangPromptName;

/// 译文缓存文件路径：exe 同级 transview/epub_trans_<book>_<lang>.json。
/// 键按原文文本（不按页号）：EPUB 重排/换字号/翻页后同段文字仍命中缓存。
String epubTranslationCachePath({
  required String exeBaseDir,
  required String bookKey,
  required String lang,
}) {
  String safe(String raw) {
    final String t = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return (t.isEmpty ? 'x' : (t.length > 40 ? t.substring(0, 40) : t));
  }

  return exeBaseDir +
      Platform.pathSeparator +
      'transview' +
      Platform.pathSeparator +
      'epub_trans_' +
      safe(bookKey) +
      '_' +
      safe(lang) +
      '.json';
}

/// EPUB 译文持久化缓存：{version:1, entries:{原文: 译文}}。
class EpubTranslationCache {
  EpubTranslationCache(this.path, {this.signature = ''});
  final String path;

  /// 翻译参数指纹（模型/baseUrl/目标语言/提示词/术语）；文件签名不一致整份作废。
  final String signature;
  final Map<String, String> entries = <String, String>{};
  bool _loaded = false;
  bool _dirty = false;

  void load() {
    if (_loaded) return;
    _loaded = true;
    try {
      final File f = File(path);
      if (!f.existsSync()) return;
      final Object? jd = jsonDecode(f.readAsStringSync());
      if (jd is! Map) return;
      final Object? sig = jd['signature'];
      if (signature.isNotEmpty && sig != signature) {
        _dirty = true;
        return;
      }
      final Object? es = jd['entries'];
      if (es is! Map) return;
      for (final MapEntry<Object?, Object?> e in es.entries) {
        if (e.key is String && e.value is String) {
          entries[e.key! as String] = e.value! as String;
        }
      }
    } catch (_) {}
  }

  String? lookup(String source) => entries[source];

  void put(String source, String translated) {
    if (source.trim().isEmpty || translated.trim().isEmpty) return;
    if (entries[source] == translated) return;
    entries[source] = translated;
    _dirty = true;
  }

  void save() {
    if (!_dirty) return;
    try {
      final File f = File(path);
      if (!f.parent.existsSync()) f.parent.createSync(recursive: true);
      f.writeAsStringSync(
        jsonEncode(<String, Object?>{
          'version': 1,
          'signature': signature,
          'entries': entries,
        }),
        flush: true,
      );
      _dirty = false;
    } catch (_) {}
  }
}

class EpubBlock {
  EpubBlock({
    required this.id,
    required this.page,
    required this.rect,
    required this.text,
    required this.fontSize,
    required this.itemIndex,
    this.translated,
    this.baseStyle,
    this.bgArgb,
    this.cssBox,
    this.align,
  });
  final String id;
  final int page;
  final Rect rect;
  final String text;
  final double fontSize;
  final int itemIndex;
  String? translated;

  /// 原文 CSS 基础样式（来自新引擎 paintFragments 首个样式段：字体/粗斜体/
  /// 颜色/下划线/删除线/字距/行高）。译文按同一样式渲染；块内混合多段样式用
  /// 主样式近似（不逐 run 映射）。
  final TextStyle? baseStyle;

  /// 盒背景色（0xAARRGGBB，来自 TextItem.bgArgb）。
  final int? bgArgb;

  /// 盒模型（四边边框/圆角等；来自 TextItem.cssBox）。
  final CssBox? cssBox;
  final TextAlign? align;
}

/// 从一页 EPUB 排版结果抽文字块（内容区坐标 + contentOrigin 偏移 = 纸面坐标）。
List<EpubBlock> epubBlocksForPage(EpubBookSource book, int page) {
  LaidOutPage? laid;
  try {
    laid = book.laidOutAt(page);
  } catch (_) {
    laid = null;
  }
  if (laid == null) return <EpubBlock>[];
  final Offset origin = laid.contentOrigin;
  final List<EpubBlock> out = <EpubBlock>[];
  int i = 0;
  for (int itemIdx = 0; itemIdx < laid.items.length; itemIdx++) {
    final PageItem item = laid.items[itemIdx];
    if (item is! TextItem) continue;
    final String t = item.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.isEmpty) continue;
    double fs = item.specSize;
    TextStyle? baseStyle;
    try {
      final List<TextPaintFragment> frs = item.paintFragments;
      if (frs.isNotEmpty) {
        final TextStyle? st = frs.first.painter.text?.style;
        if (st != null) {
          baseStyle = st;
          final double? s = st.fontSize;
          if (s != null && s > 0) fs = s;
        }
      }
    } catch (_) {}
    out.add(
      EpubBlock(
        id: 'p' + page.toString() + '_b' + i.toString(),
        page: page,
        rect: Rect.fromLTWH(
          origin.dx + item.x,
          origin.dy + item.y,
          math.max(8, item.availW),
          math.max(6, item.height),
        ),
        text: t,
        fontSize: fs,
        itemIndex: itemIdx,
        baseStyle: baseStyle,
        bgArgb: item.bgArgb,
        cssBox: item.cssBox,
        align: item.align,
      ),
    );
    i++;
  }
  Log.instance.info(
    'epubtrans',
    'BLOCKS page=' + page.toString() + ' items=' + out.length.toString(),
  );
  return out;
}

/// EPUB 翻译会话：按页懒翻译并缓存（同一本书+语言+目标语言设置内有效）。
class EpubTranslationSession {
  EpubTranslationSession({
    required this.onChanged,
    this.chat,
    this.cachePath = '',
  });
  final void Function() onChanged;

  /// 译文持久化缓存路径（空 = 不落盘，测试/无盘场景）。
  final String cachePath;
  EpubTranslationCache? _cache;
  String _cacheSig = '';

  /// 测试可注入（默认用 liveChat）；参数与 liveChat 相同。
  final Future<String> Function(
    AiTranslateConfig cfg,
    PostJson postJson,
    String system,
    String user,
  )?
  chat;
  final Map<int, List<EpubBlock>> pages = <int, List<EpubBlock>>{};
  final Set<int> busy = <int>{};
  final Set<int> done = <int>{};
  final Map<int, String> errors = <int, String>{};

  /// 每页上次开始翻译时的参数签名：续译只在签名未变时继承已完成块，
  /// 换模型/提示词/术语后仍按旧规则整页重译。
  final Map<int, String> _pageSig = <int, String>{};
  String key = '';
  bool disposed = false;
  bool _paused = false;

  /// 宿主暂停/继续：paused 时不再发起新请求（在飞请求允许收尾并写回），
  /// 未译完的页不记入 done；继续后由现有 ensurePage 从剩余块接着译。
  bool get paused => _paused;

  /// 后台检测浮窗只读状态：最近一页的批次进度与当前在飞 API 请求数。
  int _batchDone = 0;
  int _batchTotal = 0;
  int _inflight = 0;
  int get batchDone => _batchDone;
  int get batchTotal => _batchTotal;
  int get inflight => _inflight;

  /// 最近事件环（旧→新，最多 12 条）：时间戳 + 单行、去敏、限长摘要。
  static const int _maxEvents = 12;
  final List<String> _events = <String>[];
  List<String> get events => List<String>.unmodifiable(_events);

  void _addEvent(String message) {
    final DateTime now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    _events.add(
      two(now.hour) +
          ':' +
          two(now.minute) +
          ':' +
          two(now.second) +
          ' ' +
          message,
    );
    if (_events.length > _maxEvents) _events.removeAt(0);
  }

  // Heartbeat entries use local messages only: exception payloads can contain URLs or tokens.
  void setPaused(bool value) {
    if (_paused == value) return;
    _paused = value;
    _addEvent(value ? '已暂停' : '继续翻译');
    onChanged();
  }

  /// 全部可用译文（缓存里历史已译 + 当前会话已译块；键 = 归一化原文文本）：
  /// 供“回写译文 EPUB”按原文块匹配替换。返回副本，调用方随便改。
  Map<String, String> collectTranslations() {
    final Map<String, String> out = <String, String>{};
    final EpubTranslationCache? c = _cache;
    if (c != null) out.addAll(c.entries);
    for (final List<EpubBlock> bs in pages.values) {
      for (final EpubBlock b in bs) {
        final String? t = b.translated?.trim();
        if (t != null && t.isNotEmpty) out[b.text] = t;
      }
    }
    return out;
  }

  bool get hasAny => pages.values.any(
    (List<EpubBlock> bs) => bs.any((EpubBlock b) => b.translated != null),
  );

  /// 翻译参数指纹：模型/baseUrl/目标语言/提示词/术语（缓存签名与续译判据共用）。
  String _translationSig(
    AiTranslateConfig cfg,
    String targetLang,
    Map<String, String> glossary,
    String customPrompt,
  ) {
    final List<String> glSig = glossary.entries
        .map((MapEntry<String, String> e) => e.key + '=>' + e.value)
        .toList()
      ..sort();
    return <String>[
      cfg.baseUrl.trim(),
      cfg.model.trim(),
      targetLang,
      targetLangPromptName(targetLang),
      customPrompt.trim(),
      glSig.join(';'),
    ].join('|');
  }

  /// 续译保留：暂停/中断后再次 ensurePage 时，把 pages[page] 里已完成块的
  /// 译文按原文文本带到本次重新抽取的块上（几何/序号以新排版为准）。
  /// 调用方保证只在本页参数签名未变且非 force 时传入 old。
  List<EpubBlock> _carryTranslatedBlocks(
    List<EpubBlock> fresh,
    List<EpubBlock>? old,
  ) {
    if (old == null || old.isEmpty) return fresh;
    final Map<String, String> kept = <String, String>{};
    for (final EpubBlock b in old) {
      final String? t = b.translated;
      if (t != null && t.trim().isNotEmpty) kept[b.text] = t;
    }
    if (kept.isEmpty) return fresh;
    for (final EpubBlock b in fresh) {
      final String? t = kept[b.text];
      if (t != null) b.translated = t;
    }
    return fresh;
  }

  /// 翻译一页（已译/在翻/无文字则跳过）。失败只记错误，不抛。
  Future<void> ensurePage(
    EpubBookSource book,
    int page, {
    required AiTranslateConfig cfg,
    required PostJson postJson,
    required String targetLang,
    required Map<String, String> glossary,
    String customPrompt = '',
    bool force = false,
  }) async {
    if (disposed || paused || busy.contains(page) || done.contains(page)) {
      return;
    }
    busy.add(page);
    _batchDone = 0;
    _batchTotal = 0;
    final String sig = _translationSig(cfg, targetLang, glossary, customPrompt);
    final List<EpubBlock> blocks = _carryTranslatedBlocks(
      epubBlocksForPage(book, page),
      (!force && _pageSig[page] == sig) ? pages[page] : null,
    );
    _pageSig[page] = sig;
    if (blocks.isEmpty) {
      pages[page] = blocks;
      done.add(page);
      busy.remove(page);
      onChanged();
      return;
    }
    // 译文缓存：按原文文本匹配（跨重排/重启保留），全命中则不再请求。
    if (cachePath.trim().isNotEmpty && !force) {
      if (_cache == null || _cacheSig != sig) {
        final EpubTranslationCache c = EpubTranslationCache(
          cachePath,
          signature: sig,
        );
        c.load();
        _cache = c;
        _cacheSig = sig;
      }
      int hits = 0;
      for (final EpubBlock b in blocks) {
        final String? hit = _cache!.lookup(b.text);
        if (hit != null) {
          b.translated = hit;
          hits++;
        }
      }
      if (hits > 0) {
        _addEvent(
          '第 ' +
              (page + 1).toString() +
              ' 页 · 缓存命中 ' +
              hits.toString() +
              '/' +
              blocks.length.toString() +
              ' 块',
        );
        Log.instance.info(
          'epubtrans',
          'CACHE-HIT page=' +
              page.toString() +
              ' hits=' +
              hits.toString() +
              '/' +
              blocks.length.toString(),
        );
      }
      if (hits == blocks.length) {
        pages[page] = blocks;
        done.add(page);
        busy.remove(page);
        onChanged();
        return;
      }
    }
    pages[page] = blocks;
    onChanged();
    try {
      final List<EpubBlock> pending = blocks
          .where((EpubBlock b) => b.translated == null)
          .toList();
      final String langName = targetLangPromptName(targetLang);
      const int maxItems = 8;
      const int maxChars = 2400;
      // 先按同样的批预算切好批：batches.length 就是 batchTotal；
      // 缺块/暂停后重试只按剩余待译块重新计数，切批规则本身不变。
      final List<List<EpubBlock>> batches = <List<EpubBlock>>[];
      int i = 0;
      while (i < pending.length) {
        final List<EpubBlock> batch = <EpubBlock>[];
        int chars = 0;
        while (i < pending.length && batch.length < maxItems) {
          final int len = pending[i].text.length;
          if (batch.isNotEmpty && chars + len > maxChars) break;
          batch.add(pending[i]);
          chars += len;
          i++;
        }
        batches.add(batch);
      }
      _batchDone = 0;
      _batchTotal = batches.length;
      for (final List<EpubBlock> chunk in batches) {
        // 已释放的旧会话（换书/换语言后宿主置 disposed）不再发起新批次，
        // 只把已完成块落盘，避免旧会话误记 done。
        if (disposed) {
          _cache?.save();
          return;
        }
        // 暂停只在批边界生效：在飞响应照常解析写回，然后停在下一批之前；
        // 已完成的块保留并落盘，未译完的页不进 done，继续后由 ensurePage 续译。
        if (paused) {
          _addEvent(
            '第 ' +
                (page + 1).toString() +
                ' 页 · 暂停（已完成 ' +
                _batchDone.toString() +
                '/' +
                _batchTotal.toString() +
                ' 批）',
          );
          _cache?.save();
          return;
        }
        final Map<String, String> gl = <String, String>{
          for (final MapEntry<String, String> e in glossary.entries)
            if (chunk.any(
              (EpubBlock b) =>
                  b.text.toLowerCase().contains(e.key.toLowerCase()),
            ))
              e.key: e.value,
        };
        final BatchTranslateRequest req = BatchTranslateRequest(
          items: <BatchTranslateItem>[
            for (final EpubBlock b in chunk)
              BatchTranslateItem(id: b.id, text: b.text),
          ],
          sourceLang: 'auto',
          targetLang: targetLang,
          targetLangName: langName,
          glossary: gl,
          customPrompt: customPrompt,
        );
        final int batchNo = _batchDone + 1;
        final Stopwatch sw = Stopwatch()..start();
        _inflight++;
        _addEvent(
          '第 ' +
              (page + 1).toString() +
              ' 页 · API 批 ' +
              batchNo.toString() +
              '/' +
              _batchTotal.toString() +
              ' 发出（' +
              chunk.length.toString() +
              ' 块）',
        );
        String rawResp = '';
        try {
          rawResp = await (chat ?? liveChat)(
            cfg,
            postJson,
            buildBatchSystemPrompt(req),
            buildBatchUserPrompt(req),
          ).timeout(const Duration(seconds: 120));
        } catch (e) {
          _addEvent(
            '第 ' +
                (page + 1).toString() +
                ' 页 · API 批 ' +
                batchNo.toString() +
                '/' +
                _batchTotal.toString() +
                (e is TimeoutException ? ' 超时' : ' 请求失败'),
          );
          rethrow;
        } finally {
          if (_inflight > 0) _inflight--;
          _batchDone++;
        }
        final BatchParseResult parsed = parseBatchResponse(rawResp, <String>[
          for (final EpubBlock b in chunk) b.id,
        ]);
        if (parsed.error != null) {
          throw StateError(parsed.error ?? '批量响应解析失败');
        }
        int got = 0;
        for (final EpubBlock b in chunk) {
          final String? t = parsed.translations[b.id];
          if (t != null && t.trim().isNotEmpty) {
            b.translated = t.trim();
            _cache?.put(b.text, t.trim());
            got++;
          }
        }
        _addEvent(
          '第 ' +
              (page + 1).toString() +
              ' 页 · API 批 ' +
              batchNo.toString() +
              '/' +
              _batchTotal.toString() +
              ' 返回 ' +
              got.toString() +
              '/' +
              chunk.length.toString() +
              ' 块（' +
              (sw.elapsedMilliseconds / 1000).toStringAsFixed(1) +
              's）',
        );
        onChanged();
        // 在飞响应写回后才发现已释放：不记 done / 不续批，只保已完成块。
        if (disposed) {
          _cache?.save();
          return;
        }
      }
      _cache?.save();
      // 所有批次跑完仍有非空原文块没有译文（响应缺 id / 空译文）：不能记
      // done，否则宿主不会重试、导出也会漏块；记页错误走既有重试流程，
      // 已译块与缓存保留，下次 ensurePage 只补缺的块。
      final int missing = blocks
          .where(
            (EpubBlock b) =>
                b.text.trim().isNotEmpty &&
                (b.translated == null || b.translated!.trim().isEmpty),
          )
          .length;
      if (missing > 0) {
        throw StateError(
          '译文不完整：' +
              missing.toString() +
              '/' +
              blocks.length.toString() +
              ' 块未返回译文',
        );
      }
      done.add(page);
      _addEvent(
        '第 ' +
            (page + 1).toString() +
            ' 页完成 ' +
            blocks.length.toString() +
            ' 块',
      );
      Log.instance.info(
        'epubtrans',
        'PAGE-DONE page=' +
            page.toString() +
            ' blocks=' +
            blocks.length.toString() +
            ' translated=' +
            blocks
                .where((EpubBlock b) => b.translated != null)
                .length
                .toString(),
      );
    } catch (e) {
      errors[page] = e.toString();
      _addEvent(
        '第 ' + (page + 1).toString() + ' 页失败，可重试',
      );
      Log.instance.warn(
        'epubtrans',
        'PAGE-FAIL page=' + page.toString() + ' ' + e.toString(),
      );
    } finally {
      busy.remove(page);
      onChanged();
    }
  }

  /// 工具栏状态文案：当前页翻译进度。
  String statusText(int page) {
    final List<EpubBlock>? bs = pages[page];
    if (errors[page] != null) return '翻译失败';
    if (bs == null) return '准备中…';
    final int tr = bs.where((EpubBlock b) => b.translated != null).length;
    if (busy.contains(page)) {
      return '翻译中 ' + tr.toString() + '/' + bs.length.toString() + ' 块';
    }
    if (done.contains(page)) {
      return '第 ' +
          (page + 1).toString() +
          ' 页 · 已译 ' +
          tr.toString() +
          '/' +
          bs.length.toString() +
          ' 块';
    }
    return '未翻译';
  }

  /// 手动编辑本页译文（宿主编辑器保存）：byId 键 = EpubBlock.id。
  /// 只接受 trim 后非空的文本，只作用于 pages[page] 里已存在的块；
  /// 有改动时同步到已初始化的磁盘缓存并只通知一次。busy/disposed 时忽略。
  void applyPageEdits(int page, Map<String, String> byId) {
    if (disposed || busy.contains(page)) return;
    final List<EpubBlock>? blocks = pages[page];
    if (blocks == null || blocks.isEmpty || byId.isEmpty) return;
    bool changed = false;
    for (final EpubBlock b in blocks) {
      final String? raw = byId[b.id];
      if (raw == null) continue;
      final String edited = raw.trim();
      if (edited.isEmpty || b.translated == edited) continue;
      b.translated = edited;
      _cache?.put(b.text, edited);
      changed = true;
    }
    if (!changed) return;
    _cache?.save();
    onChanged();
  }
}

/// 单页 EPUB 译文画布：白纸 + 逐块白涂 + 译文自动缩放折行；未译块显示原文。
class EpubTranslatedPageView extends StatefulWidget {
  const EpubTranslatedPageView({
    super.key,
    required this.book,
    required this.page,
    required this.blocks,
    required this.busy,
    required this.fontScale,
    required this.paper,
    required this.ink,
    required this.accent,
    required this.muted,
    this.onPaperTap,
  });

  /// 纸面点击（每次点击都回调；localPosition 已是纸面逻辑坐标）：由宿主做
  /// 表格/图片命中与双击节律（原页同一套 _epubTableTap/_imgSecondTap）。
  final void Function(Offset paperPoint, Offset global)? onPaperTap;

  final EpubBookSource book;
  final int page;
  final List<EpubBlock> blocks;
  final bool busy;
  final double fontScale;
  final Color paper;
  final Color ink;
  final Color accent;
  final Color muted;

  @override
  State<EpubTranslatedPageView> createState() => _EpubTranslatedPageViewState();
}

class _EpubTranslatedPageViewState extends State<EpubTranslatedPageView> {
  int _imageEpoch = 0;
  bool _preloading = false;

  /// 不可变渲染快照：会话把译文原地写进同一个 EpubBlock/List，CustomPainter
  /// 只比较 List identity 看不出变化（状态完成但右栏仍画原文）。每次 build
  /// 逐字段对比当前块与快照：一致就复用同一 List 实例（不触发重画），
  /// 不一致才换新快照（painter.shouldRepaint 才会为真）。
  List<EpubBlock> _renderBlocks = const <EpubBlock>[];

  @override
  void initState() {
    super.initState();
    _preloadImages();
  }

  @override
  void didUpdateWidget(covariant EpubTranslatedPageView old) {
    super.didUpdateWidget(old);
    if (old.page != widget.page || old.book != widget.book) {
      // 换书/翻页：作废旧快照，不把旧书（可能已释放）或旧页的块几何带过来。
      _renderBlocks = const <EpubBlock>[];
      _preloadImages();
    }
  }

  /// 快照是否仍与当前块一致：直接逐字段比较，不用分隔符拼签名串——译文与
  /// 原文是任意用户文本（手动编辑可含任意字符），拼接签名有结构性碰撞风险。
  bool _sameRenderContent(List<EpubBlock> blocks) {
    if (blocks.length != _renderBlocks.length) return false;
    for (int i = 0; i < blocks.length; i++) {
      final EpubBlock a = blocks[i];
      final EpubBlock b = _renderBlocks[i];
      if (a.id != b.id ||
          a.itemIndex != b.itemIndex ||
          a.text != b.text ||
          a.translated != b.translated) {
        return false;
      }
    }
    return true;
  }

  /// 抽取不可变快照：只复制 EpubBlock，不持有会话或可变列表；内容未变返回
  /// 同一 List 实例（避免无条件重画）。
  List<EpubBlock> _snapshotBlocks(List<EpubBlock> blocks) {
    if (_sameRenderContent(blocks)) return _renderBlocks;
    _renderBlocks = List<EpubBlock>.unmodifiable(<EpubBlock>[
      for (final EpubBlock b in blocks)
        EpubBlock(
          id: b.id,
          page: b.page,
          rect: b.rect,
          text: b.text,
          fontSize: b.fontSize,
          itemIndex: b.itemIndex,
          translated: b.translated,
          baseStyle: b.baseStyle,
          bgArgb: b.bgArgb,
          cssBox: b.cssBox,
          align: b.align,
        ),
    ]);
    return _renderBlocks;
  }

  /// 1:1 整页复用 paintLaidOutPage 时需要图片已在书源缓存里（blockImageOf 同步取）。
  Future<void> _preloadImages() async {
    if (_preloading) return;
    _preloading = true;
    try {
      LaidOutPage? laid;
      try {
        laid = widget.book.laidOutAt(widget.page);
      } catch (_) {}
      if (laid == null) return;
      bool any = false;
      for (final PageItem it in laid.items) {
        if (it is! ImageItem) continue;
        final ui.Image? img = await widget.book.ensureBlockImage(it.path);
        if (img != null) any = true;
      }
      if (!mounted) return;
      if (any) setState(() => _imageEpoch++);
    } catch (_) {
    } finally {
      _preloading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext _, BoxConstraints cons) {
        LaidOutPage? laid;
        try {
          laid = widget.book.laidOutAt(widget.page);
        } catch (_) {}
        if (laid == null) {
          return Center(
            child: Text(
              'EPUB 页面未就绪',
              style: TextStyle(fontSize: 12, color: widget.muted),
            ),
          );
        }
        final Size ps = Size(laid.size.width, laid.size.height);
        final double k = math.min(
          cons.maxWidth / math.max(1, ps.width),
          cons.maxHeight / math.max(1, ps.height),
        );
        final double scale = k <= 0 || !k.isFinite ? 1.0 : k;
        final List<EpubBlock> blocks = _snapshotBlocks(widget.blocks);
        return Center(
          child: SizedBox(
            width: ps.width * scale,
            height: ps.height * scale,
            child: FittedBox(
              fit: BoxFit.contain,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (TapUpDetails d) {
                  widget.onPaperTap?.call(d.localPosition, d.globalPosition);
                },
                child: SizedBox(
                  width: ps.width,
                  height: ps.height,
                  child: CustomPaint(
                    key: ValueKey<String>(
                      'epubtr-' +
                          widget.page.toString() +
                          '-' +
                          _imageEpoch.toString(),
                    ),
                    painter: _EpubPagePainter(
                      book: widget.book,
                      laid: laid,
                      blocks: blocks,
                      fontScale: widget.fontScale,
                      paper: widget.paper,
                      ink: widget.ink,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 整页 1:1 译文画布：复制原 LaidOutPage，把每个 TextItem 用译文派生项替换
/// （保留原 spec/框/背景/边框/表格单元字段；样式取原文 run），其余 item（图片、
/// 表格结构、规则线、矢量、缺失图占位、装饰背景、CSS 盒 backdrop）原样保留，
/// 最后交给引擎自己的 paintLaidOutPage 画 —— 和阅读页同一套绘制规则。
///
/// blocks 必须是视图每帧抽取的不可变渲染快照（不是会话里会被原地改写的
/// List）：旧书/已释放书源只要 book 或 laid 换了就靠 shouldRepaint 重画，
/// painter 本身不持有会话，也不跨书/跨页复用块。
class _EpubPagePainter extends CustomPainter {
  _EpubPagePainter({
    required this.book,
    required this.laid,
    required this.blocks,
    required this.fontScale,
    required this.paper,
    required this.ink,
  });

  final EpubBookSource book;
  final LaidOutPage laid;
  final List<EpubBlock> blocks;
  final double fontScale;
  final Color paper;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = paper);
    final LaidOutPage translated = buildTranslatedPage(
      laid,
      blocks,
      fontScale: fontScale,
      ink: ink,
    );
    paintLaidOutPage(
      canvas,
      translated,
      colors: book.colors,
      resolveImage: (String path) => book.blockImageOf(path),
    );
  }

  @override
  bool shouldRepaint(covariant _EpubPagePainter old) =>
      old.book != book ||
      old.laid != laid ||
      old.blocks != blocks ||
      old.fontScale != fontScale ||
      old.paper != paper ||
      old.ink != ink;
}

/// 构建译文 LaidOutPage（纯函数，可单测）：逐 item 复制；TextItem 有译文时
/// 用译文 TextRun 替换、按可用宽高缩字适配；没有译文的项保留原文。
LaidOutPage buildTranslatedPage(
  LaidOutPage laid,
  List<EpubBlock> blocks, {
  required double fontScale,
  required Color ink,
  Object? poolOwner,
}) {
  final Map<int, EpubBlock> byIndex = <int, EpubBlock>{
    for (final EpubBlock b in blocks) b.itemIndex: b,
  };
  final List<PageItem> items = <PageItem>[];
  for (int i = 0; i < laid.items.length; i++) {
    final PageItem it = laid.items[i];
    if (it is! TextItem) {
      items.add(it);
      continue;
    }
    final EpubBlock? blk = byIndex[i];
    final String? tr = blk?.translated;
    if (tr == null || tr.trim().isEmpty) {
      items.add(it);
      continue;
    }
    TextStyle? baseStyle;
    try {
      final List<TextPaintFragment> frs = it.paintFragments;
      if (frs.isNotEmpty) baseStyle = frs.first.painter.text?.style;
    } catch (_) {}
    final double baseFs = ((baseStyle?.fontSize ?? it.specSize) * fontScale)
        .clamp(4.2, 90.0);
    final double fs = _fitFontSize(
      tr,
      baseStyle,
      baseFs,
      it.availW,
      it.height,
      ink,
    );
    final List<TextRun> runs = mapTranslatedRuns(it.runs, tr, fontSize: fs);
    items.add(
      it.copyWith(
        runs: runs,
        text: tr.trim(),
        imageSlots: const <(int, ui.Image?)>[],
        rebuildFragments: true,
      )..poolOwner = poolOwner ?? it.poolOwner,
    );
  }
  return LaidOutPage(
    size: laid.size,
    items: items,
    contentOrigin: laid.contentOrigin,
    links: laid.links,
    backdrops: laid.backdrops,
    pageBackground: laid.pageBackground,
  );
}

/// 行内多段样式映射：译文按原文各 run 的字符长度比例切片，每片沿用对应
/// 原 run 的粗体/斜体/下划线/删除线/颜色/字体栈/字距字号（step 近似：不改
/// 译文本身，只分布样式；原文 ≤1 个非空 run 或译文比 run 数短 → 用首个 run）。
List<TextRun> mapTranslatedRuns(
  List<TextRun> orig,
  String translated, {
  required double fontSize,
}) {
  final String text = translated.trim();
  if (text.isEmpty) return <TextRun>[];
  final List<TextRun> src = orig
      .where((TextRun r) => r.text.trim().isNotEmpty)
      .toList();
  if (src.length <= 1 || text.length < src.length) {
    final TextRun base = src.isNotEmpty
        ? src.first
        : (orig.isNotEmpty ? orig.first : const TextRun(''));
    return <TextRun>[_styledRun(base, text, fontSize)];
  }
  int total = 0;
  for (final TextRun r in src) {
    total += r.text.length;
  }
  if (total <= 0) {
    return <TextRun>[_styledRun(src.first, text, fontSize)];
  }
  final List<TextRun> out = <TextRun>[];
  int pos = 0;
  int acc = 0;
  for (int k = 0; k < src.length; k++) {
    acc += src[k].text.length;
    final int end = k == src.length - 1
        ? text.length
        : ((acc / total) * text.length).round().clamp(pos, text.length);
    if (end > pos) {
      out.add(_styledRun(src[k], text.substring(pos, end), fontSize));
      pos = end;
    }
  }
  if (pos < text.length) {
    out.add(_styledRun(src.last, text.substring(pos), fontSize));
  }
  return out.isEmpty ? <TextRun>[_styledRun(src.first, text, fontSize)] : out;
}

TextRun _styledRun(TextRun base, String text, double fontSize) => TextRun(
  text,
  bold: base.bold,
  fontWeight: base.fontWeight,
  italic: base.italic,
  underline: base.underline,
  strike: base.strike,
  overline: base.overline,
  decorationColorArgb: base.decorationColorArgb,
  decorationStyle: base.decorationStyle,
  letterSpacingSpec: base.letterSpacingSpec,
  wordSpacingSpec: base.wordSpacingSpec,
  colorArgb: base.colorArgb,
  fontFamilyStack: base.fontFamilyStack,
  fontSizeAbsolutePt: fontSize,
  link: base.link,
  href: base.href,
  code: base.code,
  small: base.small,
  sup: base.sup,
  sub: base.sub,
);

double _fitFontSize(
  String text,
  TextStyle? baseStyle,
  double start,
  double maxWidth,
  double maxHeight,
  Color fallbackColor,
) {
  final TextStyle base =
      (baseStyle ??
              TextStyle(color: fallbackColor, fontSize: start, height: 1.25))
          .copyWith(color: baseStyle?.color ?? fallbackColor);
  double fs = start;
  while (fs > 4.2) {
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: text.trim(),
        style: base.copyWith(fontSize: fs),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 200,
    );
    tp.layout(maxWidth: math.max(8, maxWidth));
    final bool fits = tp.height <= maxHeight + 0.5;
    tp.dispose();
    if (fits) break;
    fs = math.max(4.2, fs - 0.4);
  }
  return fs;
}

/// 本页译文纯文本（已译块用译文，未译块退回原文；按块顺序换行）——复制本页用。
String epubTranslatedPageText(List<EpubBlock> blocks) {
  final List<String> parts = <String>[];
  for (final EpubBlock b in blocks) {
    final String t = (b.translated ?? b.text).trim();
    if (t.isNotEmpty) parts.add(t);
  }
  return parts.join('\n');
}

/// 已译内容导出 Markdown：只含已译块（未译块不混进来），按页升序、每页一节。
String epubTranslatedMarkdown({
  required String bookTitle,
  required Map<int, List<EpubBlock>> pages,
}) {
  final List<int> order = pages.keys.toList()..sort();
  final StringBuffer sb = StringBuffer();
  final String title = bookTitle.trim();
  sb.write('# ' + (title.isEmpty ? 'EPUB 译文' : title) + '\n\n');
  bool any = false;
  for (final int p in order) {
    final List<EpubBlock> bs = pages[p] ?? const <EpubBlock>[];
    final List<String> lines = <String>[];
    for (final EpubBlock b in bs) {
      final String? t = b.translated?.trim();
      if (t != null && t.isNotEmpty) lines.add(t);
    }
    if (lines.isEmpty) continue;
    any = true;
    sb.write('## 第 ' + (p + 1).toString() + ' 页\n\n');
    for (final String line in lines) {
      sb.write(line);
      sb.write('\n\n');
    }
  }
  return any ? sb.toString() : '';
}

/// 导出路径：与译文缓存同目录同前缀，后缀改 _trans.md。
String epubTranslatedExportPath({
  required String exeBaseDir,
  required String bookKey,
  required String lang,
}) {
  final String cp = epubTranslationCachePath(
    exeBaseDir: exeBaseDir,
    bookKey: bookKey,
    lang: lang,
  );
  final String stem = cp.endsWith('.json')
      ? cp.substring(0, cp.length - 5)
      : cp;
  return stem + '_trans.md';
}
