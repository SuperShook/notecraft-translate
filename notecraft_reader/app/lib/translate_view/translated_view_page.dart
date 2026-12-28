// TRANSVIEW 模块：译文页（翻译执行页）。
//
// 只做一件事：用阅读器的翻译基座（TranslateSettings + 宿主 postJson）跑
// flutter_ocr.translatePdf 的完整编排（术语→领域/风格→批量翻译→审校→QA→导出），
// 成功后把译文 PDF 的路径 pop 回给阅读器 —— 阅读器把它当第二本书，和原文
// 左右双书（split）摆在一起（_openTranslatedView 里处理）。
//
// 这里以前还带一个「原文/译文/对照」的模态预览页，用户否了（不像阅读器窗口）；
// 译文视图现在就是阅读器自己的双书视图之一格。
// v1 只走文字层（原生 PDF）：扫描页暂时跳过（ocrPage 直接给空）。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_ocr/ocr/onnx_ocr.dart' show OcrBox;
import 'package:flutter_ocr/ocr/translate/http_translation_provider.dart';
import 'package:flutter_ocr/ocr/translate/translate_pipeline.dart';
import 'package:flutter_ocr/ocr/translate_block.dart';

import '../app/log.dart';
import 'translation_store.dart';
import '../demo/tokens.dart' show NFonts;
import '../reader/lookup/ai_presets.dart';
import '../reader/lookup/provider_factory.dart' show PostJson;
import '../reader/lookup/providers/ai_translate.dart';
import '../reader/shell/shell_chrome.dart' show ReaderPalette;

/// 用阅读器翻译基座的配置 + 宿主 postJson 发一轮 chat/completions。
class _BaseChat {
  _BaseChat(this.cfg, this.postJson);

  final AiTranslateConfig cfg;
  final PostJson postJson;

  Future<String> chat(String system, String user) async {
    final body = <String, Object?>{
      'model': cfg.model,
      'temperature': cfg.temperature,
      'stream': false,
      'messages': <Object?>[
        <String, Object?>{'role': 'system', 'content': system},
        <String, Object?>{'role': 'user', 'content': user},
      ],
    };
    final raw = await postJson(cfg.endpoint, <String, String>{
      'Content-Type': 'application/json',
      if (cfg.apiKey.isNotEmpty) 'Authorization': 'Bearer ' + cfg.apiKey,
    }, body);
    if (raw is! Map) {
      throw StateError('翻译接口没有返回（网络错误 / 密钥无效 / 额度用完）');
    }
    final choices = raw['choices'];
    if (choices is! List || choices.isEmpty) throw StateError('响应里没有 choices');
    final msg = (choices.first as Map)['message'];
    final content = msg is Map ? msg['content'] : null;
    if (content is! String || content.trim().isEmpty) {
      throw StateError('响应里没有 content');
    }
    return content;
  }
}

class TranslatedViewPage extends StatefulWidget {
  const TranslatedViewPage({
    super.key,
    required this.pdfBytes,
    required this.title,
    required this.bookKey,
    this.initialPages,
    required this.palette,
    required this.settingsOf,
    required this.postJson,
    this.onOpenSettings,
  });

  final Uint8List pdfBytes;
  final String title;

  /// 这本书的 key（宿主 book.key）：译文记录按 书×语言 存进 TranslationStore。
  final String bookKey;

  /// 自动验收/页内入口可指定要翻的 0 基页；null 保持手动输入。
  final Set<int>? initialPages;

  /// 阅读器外壳配色（宿主 _palette），跟阅读器同一套设计。
  final ReaderPalette palette;

  /// 取当前翻译基座设置（宿主 _translate）。
  final TranslateSettings Function() settingsOf;

  /// 宿主 _httpPostJson（带代理/超时）。
  final PostJson postJson;

  /// 打开翻译设置对话框（与阅读器右侧翻译栏同一套）。
  final VoidCallback? onOpenSettings;

  @override
  State<TranslatedViewPage> createState() => _TranslatedViewPageState();
}

class _TranslatedViewPageState extends State<TranslatedViewPage> {
  late final TextEditingController _pages;
  final TextEditingController _sourceLang = TextEditingController(text: 'en');

  static String _langOf(String raw) {
    final l = normalizeLangCode(raw).toLowerCase();
    if (l.startsWith('zh')) return 'zh';
    if (l.startsWith('en')) return 'en';
    return l;
  }

  late final TextEditingController _targetLang = TextEditingController(
    text: _langOf(widget.settingsOf().targetLang),
  );

  bool _running = false;
  String _status = '';
  String? _error;
  static const double _dpi = 200.0;

  @override
  void initState() {
    super.initState();
    _pages = TextEditingController(
      text: widget.initialPages
          ?.map((int page) => (page + 1).toString())
          .join(','),
    );
    if (widget.initialPages != null && widget.initialPages!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_run());
      });
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    _sourceLang.dispose();
    _targetLang.dispose();
    super.dispose();
  }

  /// '1-3,5'（1 基）→ 0 基页码集合；空 = 全部（null）。
  static Set<int>? _parsePages(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    final out = <int>{};
    for (final part in s.split(',')) {
      final p = part.trim();
      if (p.isEmpty) continue;
      final m = RegExp(r'^(\d+)\s*-\s*(\d+)$').firstMatch(p);
      if (m != null) {
        final a = int.parse(m.group(1)!);
        final b = int.parse(m.group(2)!);
        if (a < 1 || b < a) throw FormatException('页码范围不对：' + p);
        for (var i = a; i <= b; i++) {
          out.add(i - 1);
        }
      } else if (RegExp(r'^\d+$').hasMatch(p)) {
        final v = int.parse(p);
        if (v < 1) throw FormatException('页码从 1 开始：' + p);
        out.add(v - 1);
      } else {
        throw FormatException('页码格式不对：' + p);
      }
    }
    return out;
  }

  static Uint8List? _loadFont() {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    for (final name in const <String>['simhei.ttf', 'msyh.ttc']) {
      final f = File(root + r'\Fonts' + Platform.pathSeparator + name);
      if (f.existsSync()) return f.readAsBytesSync();
    }
    return null;
  }

  /// 工作目录：exe 同级 transview/<毫秒时间戳>/（这台机器上 Temp 写被拒）。
  static Directory _workDir() {
    final String exe = Platform.resolvedExecutable;
    final int sep = exe.lastIndexOf(Platform.pathSeparator);
    final String base = sep > 0 ? exe.substring(0, sep) : Directory.current.path;
    final Directory dir = Directory(
      base +
          Platform.pathSeparator +
          'transview' +
          Platform.pathSeparator +
          DateTime.now().millisecondsSinceEpoch.toString(),
    );
    dir.createSync(recursive: true);
    return dir;
  }

  Future<void> _run() async {
    try {
      await _runInner();
    } catch (e) {
      Log.instance.warn('transview', 'RUN-FAIL ' + e.toString());
      if (mounted) {
        setState(() {
          _running = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _runInner() async {
    if (_running) return;
    final s = widget.settingsOf();
    if (s.providerId != 'ai') {
      setState(() => _error = '译文视图只支持 AI 翻译（当前翻译服务：' +
          s.providerId + '）。点「翻译设置…」把「翻译服务」换成 AI 翻译。');
      return;
    }
    final cfg = s.toAiConfig();
    final local = cfg.baseUrl.contains('127.0.0.1') || cfg.baseUrl.contains('localhost');
    if (cfg.apiKey.trim().isEmpty && !local) {
      setState(() => _error = '还没填 AI 翻译的 API Key。点「翻译设置…」里填（与阅读器右侧翻译栏共用同一套基座）。');
      return;
    }
    final font = _loadFont();
    if (font == null) {
      setState(() => _error = '找不到中文字体（simhei.ttf / msyh.ttc）。');
      return;
    }
    Set<int>? pages;
    try {
      pages = _parsePages(_pages.text);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    final srcLang = _sourceLang.text.trim();
    final dstLang = _targetLang.text.trim();

    final tmp = _workDir();
    final src = File(tmp.path + Platform.pathSeparator + 'book.pdf')
      ..writeAsBytesSync(widget.pdfBytes);
    final out = tmp.path + Platform.pathSeparator + 'book.' + dstLang + '.pdf';

    setState(() {
      _running = true;
      _error = null;
      _status = '准备中…';
    });

    try {
      final chat = _BaseChat(cfg, widget.postJson);
      final provider = OpenAiCompatProvider(
        endpoint: cfg.endpoint.toString(),
        apiKey: cfg.apiKey,
        model: cfg.model,
        chatOverride: chat.chat,
      );
      Log.instance.info(
        'transview',
        'RUN dir=' + tmp.path + ' bytes=' + widget.pdfBytes.length.toString() +
            ' model=' + cfg.model + ' endpoint=' + cfg.endpoint.toString() +
            ' key=' + (cfg.apiKey.isEmpty ? '-' : 'set') +
            ' src=' + srcLang + ' dst=' + dstLang,
      );
      final res = await translatePdf(
        srcPath: src.path,
        outPath: out,
        provider: provider,
        fontBytes: font,
        sourceLang: srcLang,
        targetLang: dstLang,
        dpi: _dpi,
        onlyPages: pages,
        // TRANSVIEW: 翻译阶段不写 PDF —— 译文是画布视图实时画的；导出 PDF 另走按钮。
        writePdf: false,
        // TRANSVIEW: 预览/首轮不走「术语→领域/风格→收尾→审校→QA」全套编排
        // （那要 8+ 轮串行 chat：7 块实测 3m53s）；只跑 TranslateRunner
        // （批量 8 块 + 校验重试）→ 一页通常 1 个请求。
        orchestrate: false,
        chat: chat.chat,
        // v1 只做原生 PDF 文字层：没文字层的页（扫描页）直接跳过，不碰 OCR 模型。
        ocrPage: (page, image) async => const <OcrBox>[],
        onProgress: (item, done, total) {
          if (!mounted) return;
          setState(() => _status = '翻译 ' + (done + 1).toString() + '/' + total.toString());
        },
        onPage: (page, total, usedOcr) {
          if (!mounted) return;
          setState(() => _status = '收集第 ' + (page + 1).toString() + ' 页（文字层）…');
        },
        onStage: (stage) {
          if (!mounted) return;
          const names = <String, String>{
            'terms': '术语预扫/审定',
            'domain': '领域/风格指南',
            'translate': '批量翻译',
            'finalize': '收尾补译',
            'review': '审校/定点修订',
            'qa': 'QA 检查',
            'export': '导出 PDF',
          };
          final n = names[stage];
          if (n != null) setState(() => _status = n + '…');
        },
      );
      final blocks = res.blocks;
      if (blocks.isEmpty) throw StateError('没有文字层可翻译（扫描件暂不支持）。');

      // 一块都没译出 = 失败：不能当成功，也不能把「原样另存的空译文」甩给阅读器。
      if (res.translated == 0) {
        String? reason;
        for (final it in res.queue.items) {
          final e = it.error;
          if (e != null && e.trim().isNotEmpty) {
            reason = e;
            break;
          }
        }
        throw StateError('翻译失败：' + blocks.length.toString() +
            ' 块一块都没译出。' +
            (reason == null ? '（检查翻译设置里的模型 / 端点 / 密钥）' : '第一处错误：' + reason));
      }
      // TRANSVIEW: 译文落盘（每本书 × 目标语言一份 JSON；不写 PDF）。
      await TranslationStore.save(widget.bookKey, dstLang, blocks);
      Log.instance.info(
        'transview',
        'DONE translated=' + res.translated.toString() +
            ' failed=' + res.failed.toString() +
            ' store=' + TranslationStore.fileFor(widget.bookKey, dstLang).path,
      );
      if (!mounted) return;
      // 回阅读器 → 宿主读 store 进「对照」，并跳到本次译出的第一页。
      int firstPage = -1;
      for (final TranslateBlock b in blocks) {
        if (b.kind.translatable && (b.translatedText?.trim().isNotEmpty ?? false)) {
          if (firstPage < 0 || b.page < firstPage) firstPage = b.page;
        }
      }
      Navigator.of(context).pop(firstPage >= 0 ? 'saved:'.toString() + firstPage.toString() : 'saved');
    } catch (e) {
      if (mounted) {
        setState(() {
          _running = false;
          _error = e.toString();
        });
      }
    }
  }

  // ── 样式（跟阅读器外壳同一套：ReaderPalette + NFonts.ui） ──────────────

  TextStyle _t(ReaderPalette p, double size, FontWeight w, Color c, {double? spacing}) =>
      TextStyle(
        fontSize: size,
        fontWeight: w,
        color: c,
        height: 1.3,
        letterSpacing: spacing,
        fontFamily: NFonts.ui,
        fontFamilyFallback: NFonts.uiFallback,
      );

  Color _danger(ReaderPalette p) =>
      p.dark ? const Color(0xFFFCA5A5) : const Color(0xFFDC2626);

  InputDecoration _dec(ReaderPalette p, String label) => InputDecoration(
        isDense: true,
        labelText: label,
        labelStyle: _t(p, 11, FontWeight.w400, p.muted),
        floatingLabelStyle: _t(p, 11, FontWeight.w400, p.muted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        filled: true,
        fillColor: p.panel2,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: p.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: p.accent),
        ),
      );

  Widget _field(ReaderPalette p, TextEditingController c, String label) => TextField(
        controller: c,
        style: _t(p, 12.5, FontWeight.w400, p.ink),
        cursorColor: p.accent,
        decoration: _dec(p, label),
      );

  Widget _btn(
    ReaderPalette p,
    String text,
    VoidCallback? onTap, {
    bool primary = false,
    IconData? icon,
  }) {
    final bool enabled = onTap != null;
    final Color bg = primary ? p.accent : p.panel2;
    final Color fg = primary ? const Color(0xFF1C1917) : p.ink;
    final BorderRadius br = BorderRadius.circular(6);
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Material(
        color: bg,
        borderRadius: br,
        child: InkWell(
          borderRadius: br,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: br,
              border: Border.all(color: primary ? bg : p.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (icon != null) Icon(icon, size: 15, color: fg),
                if (icon != null) const SizedBox(width: 5),
                Text(text, style: _t(p, 12.5, FontWeight.w600, fg)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconBtn(ReaderPalette p, IconData ic, String tip, VoidCallback onTap) =>
      Tooltip(
        message: tip,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(ic, size: 18, color: p.ink),
          ),
        ),
      );

  Widget _kv(ReaderPalette p, String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 56,
              child: Text(k, style: _t(p, 11, FontWeight.w400, p.muted)),
            ),
            Expanded(
              child: Text(v, style: _t(p, 12.5, FontWeight.w400, p.ink)),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ReaderPalette p = widget.palette;
    final s = widget.settingsOf();
    final cfg = s.toAiConfig();
    final String svcName = s.providerId == 'ai' ? 'AI 翻译' : s.providerId;
    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              height: 42,
              decoration: BoxDecoration(
                color: p.panel,
                border: Border(bottom: BorderSide(color: p.line)),
              ),
              child: Row(
                children: <Widget>[
                  const SizedBox(width: 6),
                  _iconBtn(p, Icons.arrow_back, '返回', () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Text(
                      '翻译 · ' + widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _t(p, 13, FontWeight.w600, p.ink),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                children: <Widget>[
                  Container(
                    decoration: BoxDecoration(
                      color: p.panel,
                      border: Border.all(color: p.line),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text('翻译服务',
                            style: _t(p, 11, FontWeight.w600, p.muted, spacing: 0.3)),
                        const SizedBox(height: 6),
                        _kv(p, '服务', svcName),
                        _kv(p, '模型', cfg.model),
                        _kv(p, '端点', cfg.endpoint.toString()),
                        if (s.providerId != 'ai')
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '译文视图只支持「AI 翻译」：点「翻译设置…」把翻译服务换成 AI 翻译。',
                              style: _t(p, 11, FontWeight.w400, _danger(p)),
                            ),
                          ),
                        const SizedBox(height: 10),
                        Row(
                          children: <Widget>[
                            if (widget.onOpenSettings != null)
                              _btn(p, '翻译设置…', widget.onOpenSettings, icon: Icons.settings),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '引擎 / Key / 预设 / Base URL / 代理都在阅读器的翻译设置里（与右侧翻译栏共用）。',
                                style: _t(p, 11, FontWeight.w400, p.muted),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: <Widget>[
                            Expanded(child: _field(p, _sourceLang, '源语言')),
                            const SizedBox(width: 8),
                            Expanded(child: _field(p, _targetLang, '目标语言')),
                            const SizedBox(width: 8),
                            Expanded(flex: 2, child: _field(p, _pages, '页码（1-3,5；留空=全部）')),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: <Widget>[
                            _btn(
                              p,
                              _running ? '翻译中…' : '开始翻译',
                              _running ? null : _run,
                              primary: true,
                              icon: Icons.translate,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(_status, style: _t(p, 11, FontWeight.w400, p.muted)),
                            ),
                          ],
                        ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(_error!, style: _t(p, 12, FontWeight.w400, _danger(p))),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
