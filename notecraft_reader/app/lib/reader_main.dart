// Notecraft · 阅读器独立入口
//
// 这是「把业务逻辑跑通」阶段的落点：不经过书架，直接把一本 PDF 或一本
// EPUB 丢进统一阅读器。两个格式走的是**同一条**链路：
//
//   openSample() → BookSource → ReaderController → ReaderPage
//
// 唯一分岔的地方就是下面这个 [_open]：PDF 交给 PdfBookSource，EPUB 交给
// EpubBookSource。分岔到此为止 —— 再往下（翻页、缩放、目录、进度、主题、
// 排版）两边走的是同一份代码，所以体验不可能不一致。
//
// 网址参数（自动截图与手工验证都靠它，Flutter web 画在 canvas 上没有可点的 DOM）：
//   ?book=epub3|epub2|mixed|pdf|broken|missing|realpdf|realepub  默认 epub3
//   ?theme=dark
//   ?layout=single|spread|scroll                默认 single
//   ?fit=page|width                             默认 page
//   ?size=18                                    正文字号（只有 EPUB 有效）
//   ?page=5                                     起始页
//   ?toc=1                                      一进来就展开目录

import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

import 'demo/tokens.dart';
import 'demo/widgets.dart';
import 'engines/book_model.dart';
import 'legacy/epub_engine/epub_layout.dart';
import 'legacy/epub_engine/epub_source.dart';
import 'engines/pdf_source.dart';
import 'reader/book_input.dart';
import 'reader/reader_screen.dart' show readerColors;
import 'reader/reader_controller.dart';
import 'reader/reader_page.dart';
import 'reader/reader_prefs.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // pdfrx 的底层文档 API（PdfDocument.openData）要求在使用前初始化一次。
  // 用 pdfrx 的 widget 时它会自己初始化，这里只借它的引擎，得手动调。
  // 同样不 await：内部幂等，且 openData 自己会再 await 一次（见 main.dart 同处注释）。
  unawaited(pdfrxFlutterInitialize());
  // 阅读器偏好要在构造控制器**之前**读进来（排版规格是同步建的，
  // 晚一步就意味着开书时先按默认值排一遍、读到偏好再重排一遍）。
  await ReaderPrefs.hydrate();
  runApp(const ReaderDemoApp());
}

/// 可选的书。放在这里而不是从磁盘扫，是为了让「换一本书看」变成改一个参数。
enum SampleBook {
  epub3('sample-epub3.epub', '灯塔纪事（EPUB3 · nav 目录）'),
  epub2('sample-epub2.epub', '茶山四季（EPUB2 · 只有 NCX）'),
  mixed('sample-epub-mixed.epub', '排版压力测试样张（EPUB）'),
  pdf('sample-long.pdf', '示例长文档（PDF · 16 页 · 三级大纲）'),
  broken('sample-epub-broken.epub', '损坏样本：没有 OPF'),
  missing('sample-epub-missing-spine.epub', '损坏样本：书脊引用缺失'),

  // 真实书（用户提供，只为验收用，不是产品内置素材）。
  // 自造的样张什么都刚刚好：字数少、没插字体、CSS 干净、页数少 ——
  // 真实书才会暴露「几百页的 PDF」「带内嵌字体的中文书」这类问题。
  realPdf('real-countries.pdf', 'Countries and Concepts (PDF · 真实教材)'),
  realEpub('real-fogg.epub', '福格行为模型（EPUB · 真实中文书）');

  const SampleBook(this.file, this.label);

  final String file;
  final String label;

  /// 按扩展名判断，别再写 `this == SampleBook.pdf` —— 那样每加一本 PDF
  /// 就要记得回来改一次，忘一次就是「PDF 走 EPUB 解析器」。
  bool get isPdf => file.toLowerCase().endsWith('.pdf');
}

class _Boot {
  static final Map<String, String> q = Uri.base.queryParameters;

  static SampleBook get book => switch (q['book']) {
        'epub2' => SampleBook.epub2,
        'mixed' => SampleBook.mixed,
        'pdf' => SampleBook.pdf,
        'broken' => SampleBook.broken,
        'missing' => SampleBook.missing,
        'realpdf' => SampleBook.realPdf,
        'realepub' => SampleBook.realEpub,
        _ => SampleBook.epub3,
      };

  static bool get dark => q['theme'] == 'dark';
  static ReaderLayout get layout => switch (q['layout']) {
        'spread' => ReaderLayout.spread,
        'scroll' => ReaderLayout.scroll,
        _ => ReaderLayout.single,
      };
  static ReaderFit get fit => q['fit'] == 'width' ? ReaderFit.width : ReaderFit.page;
  static double? get size => double.tryParse(q['size'] ?? '');
  static int get page => int.tryParse(q['page'] ?? '') ?? 0;

  /// 一进来就展开目录。目录面板没有可点的 DOM 节点，自动截图只能靠这个。
  static bool get toc => q['toc'] == '1';
}

class ReaderDemoApp extends StatefulWidget {
  const ReaderDemoApp({super.key});

  @override
  State<ReaderDemoApp> createState() => _ReaderDemoAppState();
}

class _ReaderDemoAppState extends State<ReaderDemoApp> {
  bool _dark = _Boot.dark;

  /// 用户自己拖进来 / 选进来的书。非空时压过网址参数里那本。
  BookInput? _picked;

  /// 正在往窗口里拖文件（用来画那层提示）。
  bool _dragging = false;

  /// 拖进来的东西不是书 —— 这句话要摆给用户看，不能只在控制台里。
  String? _notice;

  /// 打开本地文件的对话框。扩展名过滤在**门口**做（`file_selector` 的
  /// 类型组），拖进来的那种则由 [BookInput.fromFile] 再挡一道。
  Future<void> _pickFile() async {
    const XTypeGroup group = XTypeGroup(
      label: '电子书',
      extensions: <String>['epub', 'pdf'],
    );
    try {
      final XFile? f = await openFile(acceptedTypeGroups: const <XTypeGroup>[group]);
      if (f == null) return;
      final BookInput input = await BookInput.fromFile(f);
      if (!mounted) return;
      setState(() {
        _notice = null;
        _picked = input;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _notice = '$e');
    }
  }

  /// 拖进来的文件。`desktop_drop` 在桌面给真路径、在浏览器给 blob，
  /// 所以一律走 `readAsBytes()` 而不是读路径。
  Future<void> _dropFile(DropDoneDetails detail) async {
    if (detail.files.isEmpty) return;
    final XFile f = detail.files.first;
    try {
      final BookInput input = await BookInput.fromFile(f);
      if (!mounted) return;
      setState(() {
        _notice = null;
        _picked = input;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _notice = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final BookInput input =
        _picked ?? BookInput.asset('assets/books/${_Boot.book.file}', _Boot.book.label);
    return MaterialApp(
      title: 'Notecraft 阅读器',
      debugShowCheckedModeBanner: false,
      theme: noteTheme(NoteTokens.light, Brightness.light),
      darkTheme: noteTheme(NoteTokens.dark, Brightness.dark),
      themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
      home: Material(
        // 顶栏有四个 PopupMenuButton，它们的菜单挂在根 Overlay 上，
        // 而 Overlay 之上没有 Material 祖先 —— 不补这一层就报
        // 「No Material widget found.」。transparency 类型不画底色、不吃命中。
        type: MaterialType.transparency,
        child: DropTarget(
          onDragEntered: (_) => setState(() => _dragging = true),
          onDragExited: (_) => setState(() => _dragging = false),
          onDragDone: (DropDoneDetails d) {
            setState(() => _dragging = false);
            unawaited(_dropFile(d));
          },
          child: Stack(
            children: <Widget>[
              // key 跟着来源走：换一本书要重新载入，不能沿用上一本的状态。
              _Loader(
                key: ValueKey<String>(input.key),
                book: input,
                dark: _dark,
                onToggleTheme: () => setState(() => _dark = !_dark),
                onPickFile: _pickFile,
              ),
              if (_dragging) const _DropHint(),
              if (_notice != null)
                _Notice(message: _notice!, onDismiss: () => setState(() => _notice = null)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 拖文件进来时铺满窗口的一层提示。
class _DropHint extends StatelessWidget {
  const _DropHint();

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    return Positioned.fill(
      child: IgnorePointer(
        child: ColoredBox(
          color: t.bg.withValues(alpha: 0.82),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                NIcon(NIc.bookOpen, color: t.accent, size: 40),
                const SizedBox(height: 14),
                Text(
                  '松手就打开这本书',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.text),
                ),
                const SizedBox(height: 6),
                Text(
                  '支持 EPUB 与 PDF',
                  style: TextStyle(fontSize: 12.5, color: t.faint),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 门口挡下来的话（不是 EPUB/PDF、读文件失败），摆一条能关掉的横幅。
class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final NoteTokens t = context.tok;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          color: t.panel2,
          child: Row(
            children: <Widget>[
              NIcon(NIc.info, color: t.accent, size: 16),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(fontSize: 12.5, height: 1.5, color: t.text),
                ),
              ),
              NIconButton(ic: NIc.close, tooltip: '知道了', onTap: onDismiss, size: 26),
            ],
          ),
        ),
      ),
    );
  }
}

/// 载入一本书，载入过程中显示状态；载入完把 [BookSource] 交给 [ReaderPage]。
///
/// 载入失败（损坏样本、格式不对）不能白屏 —— 把异常原文摆出来，比一个
/// 转不完的圈有用得多。
class _Loader extends StatefulWidget {
  const _Loader({
    super.key,
    required this.book,
    required this.dark,
    required this.onToggleTheme,
    required this.onPickFile,
  });

  final BookInput book;
  final bool dark;
  final VoidCallback onToggleTheme;

  /// 「换一本书看」—— 载入中与载入失败两屏都要能换，尤其失败那屏：
  /// 拖错一个文件就把人锁在错误页上，是很蠢的设计。
  final VoidCallback onPickFile;

  @override
  State<_Loader> createState() => _LoaderState();
}

class _LoaderState extends State<_Loader> {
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
    final t = _tokens!;
    try {
      setState(() => _stage = '读取文件…');
      final Uint8List data = await widget.book.read();

      if (widget.book.isPdf) {
        setState(() => _stage = '打开 PDF…');
        _source = await PdfBookSource.openData(
          data,
          sourceName: widget.book.fileName ?? widget.book.asset!,
          titleHint: widget.book.title,
        );
      } else {
        setState(() => _stage = '解析 EPUB…');
        final src = await EpubBookSource.openData(
          data,
          colors: readerColors(t, widget.dark),
          typo: _typo(t, widget.dark),
          fontFamily: kReadingFontFamily,
          fontFamilyFallback: kFontFallback,
        );
        setState(() => _stage = '排版中…');
        await src.layoutAll(onProgress: (done, total) {
          if (!mounted) return;
          setState(() => _progress = total == 0 ? 1 : done / total);
        });
        _source = src;
      }
      if (!mounted) return;
      setState(() => _progress = 1);
    } catch (e, s) {
      if (!mounted) return;
      // 栈留一份在控制台：界面只给用户看人话，排查还得看栈。
      debugPrint('打开 ${widget.book.key} 失败: $e\n$s');
      setState(() => _error = e);
    }
  }

  /// 阅读页的配色。**夜里给深色纸** —— 设计稿里「纸永远是白纸」那条规则
  /// 是为复习卡片定的（卡片是界面的一部分），整屏阅读再铺一张白纸会刺眼。
  ///
  /// 纸与墨取自 paper_tone.dart 的同一对常量，与状态机里的那份同源：这里定的是
  /// 「打开时的第一版排版」，reflow 之后由 `_styleFrom` 接手，两处必须一样。
  /// 排版色：**直接复用 reader_screen 的那一份**。
  ///
  /// 这里原本有一份与 [readerColors] 逐字段相同的实现 —— 两处各写一遍，
  /// 改一处漏一处就会让「演示页」和「阅读器」的纸色/墨色分叉。合并成一份。

  EbookTypo _typo(NoteTokens t, bool dark) {
    // 带上应用自带的 CJK 字体族名 + 系统多语言回落链：排版层自建 TextPainter，
    // 拿不到主题的字体回落链。少了前者中文变豆腐块，少了后者韩文/阿拉伯文变豆腐块。
    final base = EbookTypo.forLanguage('zh').copyWith(
      fontFamily: kReadingFontFamily,
      fontFamilyFallback: kFontFallback,
    );
    return _Boot.size == null ? base : base.copyWith(bodySize: _Boot.size);
  }

  @override
  void dispose() {
    _source?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final src = _source;

    if (_error != null) {
      return Scaffold(
        backgroundColor: t.bg,
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('打不开这本书', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: t.text)),
                  const SizedBox(height: 10),
                  Text(widget.book.title, style: TextStyle(fontSize: 13, color: t.muted)),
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
                      style: TextStyle(fontSize: 12.5, height: 1.6, color: t.text, fontFamily: 'monospace'),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    widget.book.isLocal
                        ? '本地文件 —— 它不会进书架，换一本书看随时可以。'
                        : '内置样张打不开是设计好的失败路径：它证明解析器真的在校验，'
                            '而不是把坏文件当空书打开。',
                    style: TextStyle(fontSize: 12.5, height: 1.7, color: t.faint),
                  ),
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: widget.onPickFile,
                    style: TextButton.styleFrom(
                      foregroundColor: t.accent2,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    child: const Text('打开其他文件…'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (src == null) {
      return Scaffold(
        backgroundColor: t.bg,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(widget.book.title, style: TextStyle(fontSize: 14, color: t.text)),
              const SizedBox(height: 14),
              SizedBox(
                width: 220,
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
              const SizedBox(height: 16),
              TextButton(
                onPressed: widget.onPickFile,
                style: TextButton.styleFrom(foregroundColor: t.accent2),
                child: const Text('打开其他文件…'),
              ),
            ],
          ),
        ),
      );
    }

    return ReaderPage(
      book: src,
      dark: widget.dark,
      title: widget.book.title,
      initialLayout: _Boot.layout,
      initialFit: _Boot.fit,
      initialPage: _Boot.page,
      initialToc: _Boot.toc,
      onClose: () => SystemNavigator.pop(),
      onToggleTheme: widget.onToggleTheme,
      onPickFile: widget.onPickFile,
    );
  }
}
