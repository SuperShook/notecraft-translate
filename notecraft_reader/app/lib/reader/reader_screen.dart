// Notecraft · 「打开一本书」这一层
//
// 书架上点一本书 → 按格式选一份样本资产 → 交给统一的 [ReaderPage]。
//
// 这一层只干三件事：读字节、挑引擎、把排版进度说出来。翻页 / 缩放 / 目录 /
// 进度 / 主题全部在 ReaderPage 里，PDF 与 EPUB 走的是**同一份**代码 ——
// 所以两种格式的阅读体验不可能不一致。
//
// 载入失败（损坏样本、格式不对）不白屏：把异常原文摆出来，比一个转不完的
// 圈有用得多，也证明解析器真的在校验。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../demo/tokens.dart';
import '../engines/book_model.dart';
import '../legacy/epub_engine/epub_layout.dart';
import '../legacy/epub_engine/epub_source.dart';
import '../engines/pdf_source.dart';
import '../engines/paper_tone.dart';
import 'reader_highlights.dart';
import 'reader_page.dart';

/// 阅读页的配色。
///
/// **夜里给深色纸** —— 设计稿里「纸永远是白纸」那条规则是为复习卡片定的
/// （卡片是界面的一部分），整屏阅读再铺一张白纸会刺眼。
///
/// 纸与墨取自 paper_tone.dart 的同一对常量，和状态机 `_styleFrom` 里那份同源；
/// 否则「打开时的第一版排版」和「reflow 之后的排版」会是两种颜色。PDF 也用
/// 同一对色值 —— 它的位图虽然永远按浅色纸渲，但显示出来同样是深色纸（画布层
/// 套滤镜），两边因此不可能对不上。
LayoutColors readerColors(NoteTokens t, bool dark) => LayoutColors(
  text: dark ? kReadingInkDark : kReadingInkLight,
  muted: dark ? t.muted : t.paperMuted,
  link: dark ? t.blueSoft : t.blue,
  codeBackground: dark ? t.panel : t.paperPanel,
  rule: dark ? t.line2 : t.paperLine,
  quoteBar: t.accent,
  // 矢量插图里画成纯白的部分要换成纸张色 —— 否则深色主题下一张带白底的
  // 线稿会在深色纸上留一块刺眼的白。
  paper: dark ? kReadingPaperDark : kReadingPaperLight,
);

/// 正文排版参数。
///
/// 必须带上应用自带的 CJK 字体族名：排版层自建 TextPainter，拿不到主题的
/// 字体回落链，不显式指定就会在桌面 Web 上把中文全排成豆腐块。
///
/// 还必须带上系统字体回落链：自带的那一份只覆盖中日韩，韩文 / 阿拉伯 / 泰文 /
/// 天城文的覆盖率是 0%，没有回落链的话那几门语言整本书都是豆腐块。
EbookTypo readerTypo(String? language, {double? bodySize}) {
  final EbookTypo base = EbookTypo.forLanguage(language).copyWith(
    fontFamily: kReadingFontFamily,
    fontFamilyFallback: kFontFallback,
  );
  return bodySize == null ? base : base.copyWith(bodySize: bodySize);
}

/// 打开一本书：自带加载态与失败态的整屏阅读器。
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.asset,
    required this.title,
    required this.dark,
    required this.onClose,
    required this.onToggleTheme,
    this.language,
    this.bodySize,
    this.page = 0,
    this.highlights = const <int, List<ReaderHighlight>>{},
    this.focusPage,
    this.onTapHighlight,
  });

  /// assets 下的路径，例如 `assets/books/sample-long.pdf`。
  final String asset;

  /// 顶栏显示的书名。
  final String title;

  final bool dark;
  final VoidCallback onClose;
  final VoidCallback onToggleTheme;

  /// 语言，决定中文首行缩进那一套排版习惯。
  final String? language;

  /// 正文字号（只有 EPUB 有效，PDF 的字是烘在页面里的）。
  final double? bodySize;

  /// 起始页。书架上的书带着「读到第几页」，从那儿接着读。
  final int page;

  /// 页号 → 这一页要涂黄的几段原文。原样交给 [ReaderPage]。
  final Map<int, List<ReaderHighlight>> highlights;

  /// 「翻到这一页」。从搜索窗点一条摘录时用它 —— 与 [page] 同时给也没关系，
  /// 阅读页以它为准。
  final int? focusPage;

  /// 点在某条高亮的黄块上时回调它的 markupId。原样交给 [ReaderPage]；
  /// 为 null 时黄块不参与命中判断。
  final ValueChanged<String>? onTapHighlight;

  bool get isPdf => asset.toLowerCase().endsWith('.pdf');

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  BookSource? _source;
  Object? _error;
  double _progress = 0;
  String _stage = '准备中…';

  /// initState 里不能读 Theme.of —— 那时 inherited widget 还没就位，
  /// 会抛 dependOnInheritedWidgetOfExactType。所以 token 与启动都挪到
  /// didChangeDependencies（它在 initState 之后、依赖就位时被调用）。
  NoteTokens? _tokens;
  Future<void>? _opened;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tokens ??= context.tok;
    // 启动也放这里：initState 里 _open() 会在 didChangeDependencies 之前
    // 同步跑到第一个 await，那时 _tokens 还是 null。
    if (_opened == null) {
      _opened = _open();
      unawaited(_opened!);
    }
  }

  Future<void> _open() async {
    final NoteTokens t = _tokens!;
    try {
      setState(() => _stage = '读取文件…');
      final ByteData bytes = await rootBundle.load(widget.asset);
      final Uint8List data = bytes.buffer.asUint8List(
        bytes.offsetInBytes,
        bytes.lengthInBytes,
      );

      if (widget.isPdf) {
        setState(() => _stage = '打开 PDF…');
        _source = await PdfBookSource.openData(
          data,
          sourceName: widget.asset.split('/').last,
          titleHint: widget.title,
        );
      } else {
        setState(() => _stage = '解析 EPUB…');
        final EpubBookSource src = await EpubBookSource.openData(
          data,
          colors: readerColors(t, widget.dark),
          typo: readerTypo(widget.language, bodySize: widget.bodySize),
          fontFamily: kReadingFontFamily,
          fontFamilyFallback: kFontFallback,
        );
        setState(() => _stage = '排版中…');
        await src.layoutAll(
          onProgress: (int done, int total) {
            if (!mounted) return;
            setState(() => _progress = total == 0 ? 1 : done / total);
          },
        );
        _source = src;
      }
      if (!mounted) return;
      setState(() => _progress = 1);
    } catch (e, s) {
      if (!mounted) return;
      // 栈留一份在控制台：界面只给用户看人话，排查还得看栈。
      debugPrint('打开 ${widget.asset} 失败: $e\n$s');
      setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _source?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    final BookSource? src = _source;

    if (_error != null) {
      return Scaffold(
        backgroundColor: t.bg,
        body: _CenteredColumn(
          children: <Widget>[
            Text(
              '打不开这本书',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: t.text,
              ),
            ),
            const SizedBox(height: 8),
            Text(widget.title, style: TextStyle(fontSize: 13, color: t.muted)),
            const SizedBox(height: 18),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: t.panel2,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: t.line),
              ),
              child: SelectableText(
                '$_error',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.6,
                  color: t.text,
                  fontFamily: 'monospace',
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              '损坏样本本就应该打不开 —— 这一屏是设计好的失败路径，'
              '它证明解析器真的在校验，而不是把坏文件当空书打开。',
              style: TextStyle(fontSize: 12.5, height: 1.7, color: t.faint),
            ),
            const SizedBox(height: 20),
            _BackButton(onTap: widget.onClose),
          ],
        ),
      );
    }

    if (src == null) {
      return Scaffold(
        backgroundColor: t.bg,
        body: _CenteredColumn(
          children: <Widget>[
            Text(widget.title, style: TextStyle(fontSize: 14, color: t.text)),
            const SizedBox(height: 14),
            SizedBox(
              width: 260,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: _progress == 0 ? null : _progress,
                  minHeight: 4,
                  backgroundColor: t.panel2,
                  valueColor: AlwaysStoppedAnimation<Color>(t.accent),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(_stage, style: TextStyle(fontSize: 12, color: t.faint)),
            const SizedBox(height: 20),
            _BackButton(onTap: widget.onClose),
          ],
        ),
      );
    }

    return ReaderPage(
      book: src,
      dark: widget.dark,
      title: widget.title,
      initialPage: widget.page,
      onClose: widget.onClose,
      onToggleTheme: widget.onToggleTheme,
      highlights: widget.highlights,
      focusPage: widget.focusPage,
      onTapHighlight: widget.onTapHighlight,
    );
  }
}

/// 加载/失败两屏共用的居中列：宽度收在 560 以内，避免一行拉满整屏。
class _CenteredColumn extends StatelessWidget {
  const _CenteredColumn({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ),
    );
  }
}

class _BackButton extends StatelessWidget {
  const _BackButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: t.accent2,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      child: const Text('返回书架'),
    );
  }
}
