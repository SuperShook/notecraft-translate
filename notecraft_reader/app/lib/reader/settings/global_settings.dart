// 全局设置（不随书）的编解码与夹值。
//
// 为什么单独成文件：这是**纯序列化 + 夹值**，不碰 UI。留在 25k 行宿主里时，
// 「坏值不采信」「旧版把关闭存成 0 要迁到开关上」这类判据只能靠实机试；
// 提出来之后可以直接喂坏 JSON 断言。
//
// 键名与顺序**必须与旧存档兼容**：这些键已经写进用户磁盘，改名等于丢设置。
library;

import 'dart:ui' as ui;

import '../notes/annotation_layout.dart' show AnnotationSideMode;
import '../menu/reader_menu.dart'
    show kReadingFontSizeDefault, kReadingFontSizeMax, kReadingFontSizeMin;
import '../shell/shell_chrome.dart' show RailLabelMode;

/// 全局设置的一份快照。
///
/// 全部字段都有默认值 —— 读不到、坏值、缺键都退回默认，绝不抛。
class GlobalSettings {
  const GlobalSettings({
    this.lowRender = false,
    this.railLabelMode = RailLabelMode.onHover,
    this.annoSide = AnnotationSideMode.nearest,
    this.nestDwellMs = 600,
    this.captureDwellMs = 500,
    this.imgPopHoldMs = 600,
    this.captureHoldOn = true,
    this.imgViewerConfine = true,
    this.imgViewerDim = 0.18,
    this.imgViewerDimImage = false,
    this.linkFlashOn = true,
    this.notePopupOn = false,
    this.notePopupFontSize = 13.5,
    this.tableDialogDim = true,
    this.imgDblOpen = true,
    this.gifAnim = true,
    this.firstLineIndent = true,
    this.pdfKeepImages = true,
    this.pdfDim = false,
    this.pdfDimK = 0.18,
    this.pdfPaperDark = const ui.Color(0xFF241F17),
    this.pdfInkDark = const ui.Color(0xFFE8E2D6),
    this.splitRatio = 0.5,
    this.fontSize = kReadingFontSizeDefault,
    this.readingFont = 'Microsoft YaHei',
    this.ocrBackend = 'cpu',
    this.latinFont = '',
    this.digitFont = '',
    this.imageShrinkToFit = false,
    this.imageShrinkMaxPercent = 30,
    this.footnoteShrink = true,
    this.sameBookSeparatePositions = false,
    this.managedBlockImages = false,
    this.noteJumpOpensBook = true,
  });

  final bool lowRender;
  final RailLabelMode railLabelMode;
  final AnnotationSideMode annoSide;
  final int nestDwellMs;
  final int captureDwellMs;
  final int imgPopHoldMs;
  final bool captureHoldOn;
  final bool imgViewerConfine;
  final double imgViewerDim;
  final bool imgViewerDimImage;
  final bool linkFlashOn;

  /// **正文注释点击弹窗**（用户 2026-11-21：「开启后就和那些电纸书一样点击正文
  /// 注释是弹出一个详情而不是跳转，从注释页点击还是跳转回来正文」）。
  ///
  /// 开：点正文里的注释标记 → 弹窗显示注释内容，**不跳页**；
  ///     点注释页里的回链 → 照常跳回正文（这条不受开关影响）。
  /// 关（默认）：现在的行为 —— 点注释标记直接跳到注释页。
  final bool notePopupOn;
  final double notePopupFontSize;
  final bool tableDialogDim;
  final bool imgDblOpen;
  final bool gifAnim;

  /// Reader-level automatic first-line indent for ordinary paragraphs.
  /// On: default two-character (2em) indent for all languages, including
  /// Western books, overriding author plain-body text-indent:0. Off: only
  /// authored nonzero indents apply. Persisted; older archives default on.
  final bool firstLineIndent;
  final bool pdfKeepImages;
  final bool pdfDim;
  final double pdfDimK;
  final ui.Color pdfPaperDark;
  final ui.Color pdfInkDark;

  /// 拆分/双书两格的分隔比例（0.15–0.85，0.5 = 等分）。
  ///
  /// 照 BookxNote 的 `QSplitter::saveState()`：分隔条位置要**跨会话记住**。
  /// 早先这个值只活在内存里（`_splitRatio = 0.5`），重启就回中间 ——
  /// 用户每次都要重新拖一遍。
  ///
  /// 夹在 0.15–0.85：再窄那一格就放不下一页了（与拖动时的夹取同一条判据）。
  final double splitRatio;

  /// **正文字号**（相对基准的百分比，50–400，100 = 基准）。
  ///
  /// 用户 2026-11-20：「现在的阅读器没有字号记忆功能。每次我重新进入，字号
  /// 都是 100 显示的」。早先它只活在内存里（`_fontSize = 100`），重启就回默认。
  ///
  /// 为什么是百分比而不是 point：`EbookTypo.bodySize` 的基准按语言不同
  /// （`forLanguage` 给的那一档），百分比才能跨语言保持「同样大一号」。
  final double fontSize;

  /// **正文字体**（系统字体名，见 `kReadingFonts`）。
  ///
  /// 全局一份，不分书：EPUB 排版只看字体流，每本书没区别
  /// （用户 2026-11-20 裁定）。
  final String readingFont;

  /// OCR 后端：'cpu'（默认，纯 CPU）| 'gpu'（Windows DirectML / Android NNAPI /
  /// iOS CoreML；无可用 provider 自动回退 CPU）。
  final String ocrBackend;

  /// **英文字体**（用户 2026-11-24：「你把这个中英两套字体也给接入进项目里我看看
  /// 效果吧」）。
  ///
  /// 空串 = 不启用中英双字体（整段用 [readingFont]）。
  final String latinFont;

  /// **数字字体**（用户 2026-11-24：「把数字跟着中英文哪个字体交给用户，或者是
  /// 数字可以用第三种字体」）。
  ///
  ///   · 空串 ⟹ 跟英文字体（默认）
  ///   · 与 [readingFont] 相同 ⟹ 跟中文字体
  ///   · 其它 ⟹ 第三种字体
  final String digitFont;

  /// **图片「缩小塞进当前页」**（用户 2026-11-27：「这个功能应该做个开关。关就是
  /// 默认排版。开就是我们的规则」）。
  ///
  /// 关（默认）⟹ 默认排版：装不下就整张翻页（页尾可能留大片空白）。
  /// 开 ⟹ 我们加的规则：最多缩 30% 塞进当前页；书里自己声明了宽度、或整页型
  /// 竖版图（扫描页）一律不动，仍走翻页。
  ///
  /// 默认关：排版规则一改，整本书的断页位置全变；老用户升级后书会「跳版」，
  /// 必须让他自己开。
  final bool imageShrinkToFit;

  /// **最多允许缩小多少百分比**（用户 2026-11-27：「这个比例我想让用户自己去
  /// 调整，你加个比例调节输入框让用户自己去填」）。默认 30。
  ///
  /// 语义：当前页剩余空间 ≥ 图高 × (1 - pct%) 时，才把图缩进去；否则翻页。
  /// 0 ⟹ 等于关闭缩小（一缩就超阈值）；越大越容易塞进当前页，图也越小。
  final int imageShrinkMaxPercent;

  /// 脚注/上标标记是否缩小显示（`true` = 0.72 倍；`false` = 与正文同大）。
  final bool footnoteShrink;

  /// **同一本书同时开在两格时，存档各自记位置**（用户 2026-12-18：做成开关，默认关）。
  ///
  /// 关（默认）：一本书的存档只记一份位置（按栏 0/1），两格开同一本书时共用；
  /// 开：按「格×栏」槽 0..3 分别记，重开时两格各回各的页。
  final bool sameBookSeparatePositions;

  /// **节省图片内存（实验）**：默认 false。仅对新建立/重新打开的书源生效；
  /// 开启后该 EPUB 的插图页由受管渲染器先低清预览再换高清、离屏释放高清；
  /// 不参与旧 50 页预取（旧池不钉 HD）；关闭即恢复原路径。旧存档缺该键回退 false。
  final bool managedBlockImages;

  /// 注释页回链跳回正文时是否同时打开该书（默认开）。
  final bool noteJumpOpensBook;

  /// 存盘用的键名。**与旧存档逐字一致**，改名等于丢用户设置。
  static const String storageKey = 'nc.global.settings';

  Map<String, Object?> toJson() => <String, Object?>{
    'lowRender': lowRender,
    'railLabelMode': railLabelMode.name,
    'annoSide': annoSide.name,
    'nestDwellMs': nestDwellMs,
    'captureDwellMs': captureDwellMs,
    'imgPopHoldMs': imgPopHoldMs,
    'captureHoldOn': captureHoldOn,
    'imgViewerConfine': imgViewerConfine,
    'imgViewerDim': imgViewerDim,
    'imgViewerDimImage': imgViewerDimImage,
    'linkFlashOn': linkFlashOn,
    'notePopupOn': notePopupOn,
    'notePopupFontSize': notePopupFontSize,
    'tableDialogDim': tableDialogDim,
    'imgDblOpen': imgDblOpen,
    'gifAnim': gifAnim,
    'firstLineIndent': firstLineIndent,
    'pdfKeepImages': pdfKeepImages,
    'pdfDim': pdfDim,
    'pdfDimK': pdfDimK,
    'pdfPaper': pdfPaperDark.toARGB32(),
    'pdfInk': pdfInkDark.toARGB32(),
    'splitRatio': splitRatio,
    'fontSize': fontSize,
    'readingFont': readingFont,
    'ocrBackend': ocrBackend,
    'latinFont': latinFont,
    'digitFont': digitFont,
    'imageShrinkToFit': imageShrinkToFit,
    'imageShrinkMaxPercent': imageShrinkMaxPercent,
    'footnoteShrink': footnoteShrink,
    'sameBookSeparatePositions': sameBookSeparatePositions,
    'managedBlockImages': managedBlockImages,
    'noteJumpOpensBook': noteJumpOpensBook,
  };

  /// 从存档 JSON 还原。**任何坏值都退回默认，绝不抛。**
  ///
  /// 两条历史迁移写在这里（都是用户实际踩过的）：
  ///   · `captureDwellMs == 0` 是旧版「关闭」的哨兵值 —— 迁到
  ///     [captureHoldOn] 开关上，数值回默认 500（0 不是合法的按住时长）；
  ///   · 停留两键各自夹进合法区间，越界不采信。
  factory GlobalSettings.fromJson(Map<String, Object?> j) {
    const GlobalSettings d = GlobalSettings();

    int nest = d.nestDwellMs;
    int cap = d.captureDwellMs;
    int popHold = d.imgPopHoldMs;
    bool holdOn = d.captureHoldOn;

    final Object? nd = j['nestDwellMs'];
    if (nd is num) nest = nd.toInt().clamp(300, 2000);

    final Object? cd = j['captureDwellMs'];
    if (cd is num) {
      final int v = cd.toInt();
      if (v == 0) {
        // 旧版把「关闭」存成 0：迁到开关上，数值回默认。
        holdOn = false;
        cap = 500;
      } else {
        cap = v.clamp(100, 3000);
      }
    }
    final Object? ch = j['captureHoldOn'];
    if (ch is bool) holdOn = ch;

    final Object? ph = j['imgPopHoldMs'];
    if (ph is num) popHold = ph.toInt().clamp(200, 3000);

    final Object? rlm = j['railLabelMode'];
    final RailLabelMode rail = rlm is String
        ? RailLabelMode.byName(rlm)
        : d.railLabelMode;

    final Object? asm = j['annoSide'];
    AnnotationSideMode side = d.annoSide;
    if (asm is String) {
      side = AnnotationSideMode.values.firstWhere(
        (AnnotationSideMode m) => m.name == asm,
        orElse: () => AnnotationSideMode.nearest,
      );
    }

    double ivDim = d.imgViewerDim;
    final Object? ivd = j['imgViewerDim'];
    if (ivd is num) ivDim = ivd.toDouble().clamp(0.0, 0.6);

    double dimK = d.pdfDimK;
    final Object? pdk = j['pdfDimK'];
    if (pdk is num) dimK = pdk.toDouble().clamp(0.0, 0.6);

    ui.Color paper = d.pdfPaperDark;
    final Object? ppp = j['pdfPaper'];
    if (ppp is num) paper = ui.Color(ppp.toInt());

    ui.Color ink = d.pdfInkDark;
    final Object? pii = j['pdfInk'];
    if (pii is num) ink = ui.Color(pii.toInt());

    double ratio = d.splitRatio;
    final Object? sr = j['splitRatio'];
    if (sr is num && sr.toDouble().isFinite) {
      ratio = sr.toDouble().clamp(0.15, 0.85);
    }

    String rf = d.readingFont;
    final Object? rfv = j['readingFont'];
    if (rfv is String && rfv.isNotEmpty) rf = rfv;

    // 英文字体：空串是合法值（= 不启用双字体），所以只判类型不判非空。
    String lf = d.latinFont;
    final Object? lfv = j['latinFont'];
    if (lfv is String) lf = lfv;

    String df = d.digitFont;
    final Object? dfv = j['digitFont'];
    if (dfv is String) df = dfv;

    double font = d.fontSize;
    final Object? fv = j['fontSize'];
    if (fv is num && fv.toDouble().isFinite) {
      // **范围是 pt，不是百分比**（用户 2026-11-20：「字号大小和字体依旧没法
      // 记忆」）。
      //
      // 早先这里 clamp(50, 400) —— 那是百分比的范围。改成 pt 之后 12pt 被
      // 夹成 50pt，于是「存进去 12、读出来 50」，看起来就是「记不住」。
      font = fv.toDouble().clamp(kReadingFontSizeMin, kReadingFontSizeMax);
    }

    bool b(String key, bool fallback) {
      final Object? v = j[key];
      return v is bool ? v : fallback;
    }

    return GlobalSettings(
      lowRender: b('lowRender', d.lowRender),
      railLabelMode: rail,
      annoSide: side,
      nestDwellMs: nest,
      captureDwellMs: cap,
      imgPopHoldMs: popHold,
      captureHoldOn: holdOn,
      imgViewerConfine: b('imgViewerConfine', d.imgViewerConfine),
      imgViewerDim: ivDim,
      imgViewerDimImage: b('imgViewerDimImage', d.imgViewerDimImage),
      linkFlashOn: b('linkFlashOn', d.linkFlashOn),
      notePopupOn: b('notePopupOn', d.notePopupOn),
      notePopupFontSize: () {
        final Object? v = j['notePopupFontSize'];
        return v is num && v.toDouble().isFinite
            ? v.toDouble().clamp(8.0, 48.0)
            : d.notePopupFontSize;
      }(),
      tableDialogDim: b('tableDialogDim', d.tableDialogDim),
      imgDblOpen: b('imgDblOpen', d.imgDblOpen),
      gifAnim: b('gifAnim', d.gifAnim),
      firstLineIndent: b('firstLineIndent', d.firstLineIndent),
      pdfKeepImages: b('pdfKeepImages', d.pdfKeepImages),
      pdfDim: b('pdfDim', d.pdfDim),
      pdfDimK: dimK,
      pdfPaperDark: paper,
      pdfInkDark: ink,
      splitRatio: ratio,
      fontSize: font,
      readingFont: rf,
      ocrBackend: (j['ocrBackend'] == 'gpu') ? 'gpu' : 'cpu',
      latinFont: lf,
      digitFont: df,
      imageShrinkToFit: b('imageShrinkToFit', d.imageShrinkToFit),
      // 越界一律夹回 0..60：存档被手改坏也不能让排版算出负数。
      footnoteShrink: b('footnoteShrink', d.footnoteShrink),
      sameBookSeparatePositions: b('sameBookSeparatePositions', d.sameBookSeparatePositions),
      managedBlockImages: b('managedBlockImages', d.managedBlockImages),
      noteJumpOpensBook: b('noteJumpOpensBook', d.noteJumpOpensBook),
      imageShrinkMaxPercent: () {
        final Object? v = j['imageShrinkMaxPercent'];
        final int raw = v is int ? v : d.imageShrinkMaxPercent;
        return raw.clamp(0, 60);
      }(),
    );
  }
}
