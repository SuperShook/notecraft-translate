// 阅读区右键菜单：文案常量 + 菜单项构造。
//
// 为什么单独成文件：菜单有 16 个条目，每一条都要读一个宿主状态（勾没勾、
// 能不能点）。这些状态**只读不写** —— 点下去做什么由宿主的分派决定。
// 把「长什么样」和「点了做什么」分开，菜单就能在 widget 测试里泵起来。
//
// 与 `kReaderMenuLabels` 是同一份文案：菜单构造与测试读同一处，
// 改文案不会出现「菜单改了、测试还在断言旧文案」。
library;

import 'package:flutter/material.dart';

import '../theme/reader_chrome.dart' show Chrome;

/// 菜单文案。与 [kReaderMenuLabels] 是同一份：菜单构造与测试读同一处。
const String kMenuBookmark = '添加书签';
const String kMenuToc = '目录';
const String kMenuView = '显示';
const String kMenuZoom = '缩放';
const String kMenuFont = '字号';
const String kMenuMargin = '页边距…';
const String kMenuDark = '深色模式';
const String kMenuClearInk = '清空本页笔迹';
const String kMenuSettings = '设置…';

/// 阅读区右键菜单的顶级条目，顺序即显示顺序。
const List<String> kReaderMenuLabels = <String>[
  kMenuBookmark,
  kMenuToc,
  kMenuView,
  kMenuZoom,
  kMenuFont,
  kMenuMargin,
  kMenuDark,
  kMenuClearInk,
  kMenuSettings,
];

/// 字号预设（**pt，与 Word 同一口径**）。
///
/// 用户 2026-11-20：「字号我不要百分比的，我要真实的像 word 那样的可以调节
/// 字号的」「字号赶紧给我改成 pt」。
///
/// 早先是相对基准的百分比（80/100/120/150），基准藏在 `EbookTypo.bodySize`
/// 里（17.5pt）—— 用户看到的「150%」不是他能理解的单位。
///
/// 现在直接是 pt：9 / 10.5 / 12 / 14 / 16 / 18 / 21 / 24 / 28 / 36，
/// 与 Word 的字号下拉同一串（9=小五、10.5=五号、12=小四、14=四号…）。
const List<double> kFontPresets = <double>[
  9,
  10.5,
  12,
  14,
  16,
  18,
  21,
  24,
  28,
  36,
];

/// 预设对应的中文号数（Word 的叫法）。
const List<String> kFontPresetLabels = <String>[
  '小五',
  '五号',
  '小四',
  '四号',
  '三号',
  '小二',
  '二号',
  '小一',
  '一号',
  '小初',
];

/// 默认字号（pt）。12pt = 小四，中文正文的常见档。
const double kReadingFontSizeDefault = 12;

/// 字号上下限（pt）。
const double kReadingFontSizeMin = 6;
const double kReadingFontSizeMax = 72;

/// 正文字体选项（用户 2026-11-20：「字号这里不应该设置成字体+字号吗？」）。
///
/// **用系统已装字体**，不打包字体文件：Windows 自带这几款，零体积。
/// 名字必须与系统注册名逐字一致，否则 Flutter 会静默回落到默认字体。
///
/// 为什么是全局而不是分书：EPUB 排版只看字体流，没有「这本书不许换字体」
/// 的限制，每本书没区别（用户 2026-11-20 裁定）。
class ReadingFont {
  const ReadingFont(this.family, this.label);

  /// 传给 `EbookTypo.fontFamily` 的系统字体名。
  final String family;

  /// 菜单上显示的名字。
  final String label;
}

/// **Windows 自带的中文字体**（用户 2026-11-20：「我的系统字体你咋就给这么点
/// 啊？不应该和 word 一样给我拉出来一大片字体吗？」）。
///
/// 只列 Windows 10/11 默认装的中文字体 —— 这些名字在系统里稳定存在，
/// 不依赖用户额外安装。名字必须与系统注册名逐字一致，否则 Flutter 会静默
/// 回落到默认字体（看起来就是「选了没反应」）。
const List<ReadingFont> kReadingFonts = <ReadingFont>[
  // ── 无衬线（屏幕阅读首选）──
  ReadingFont('Microsoft YaHei', '微软雅黑'),
  ReadingFont('Microsoft YaHei UI', '微软雅黑 UI'),
  ReadingFont('DengXian', '等线'),
  ReadingFont('SimHei', '黑体'),
  ReadingFont('Microsoft JhengHei', '微软正黑'),
  // ── 衬线（长文阅读）──
  ReadingFont('SimSun', '宋体'),
  ReadingFont('NSimSun', '新宋体'),
  ReadingFont('FangSong', '仿宋'),
  ReadingFont('KaiTi', '楷体'),
  // ── 其他常见 ──
  ReadingFont('STSong', '华文宋体'),
  ReadingFont('STKaiti', '华文楷体'),
  ReadingFont('STFangsong', '华文仿宋'),
  ReadingFont('STHeiti', '华文黑体'),
  ReadingFont('STXihei', '华文细黑'),
  ReadingFont('STZhongsong', '华文中宋'),
  ReadingFont('YouYuan', '幼圆'),
  ReadingFont('LiSu', '隶书'),
  ReadingFont('FZShuTi', '方正舒体'),
  ReadingFont('FZYaoti', '方正姚体'),
];

/// 默认字体（与 [kReadingFonts] 第一项一致）。
const String kDefaultReadingFont = 'Microsoft YaHei';

/// 菜单项正文样式。收在一处，九个入口才不会各差半个字号。
///
/// **不写 color**：颜色由弹出层的 Theme 决定，这样暗色主题下字是浅色的。
/// 写死颜色的话，暗色菜单上会出现「深底 + 深字」看不清。
const TextStyle kMenuItemStyle = TextStyle(
  fontSize: 13,
  // **必须显式给字重**。只给字号时，不同的菜单项会继承到不同字重
  // （标题类 CheckedPopupMenuItem 与普通项不是同一档），于是同一份菜单里
  // 有的字粗有的字细，甚至「目录」两个字本身都粗细不一（用户实测）。
  fontWeight: FontWeight.w600,
);

/// 菜单里勾位的边长。定宽是为了「勾与不勾的菜单项一样宽」——否则切换时菜单
/// 会横向抖一下。15px 与 13px 的正文字一起看最顺（勾是图标，本身带内边距）。
const double kTickSize = 15;

/// 拆分时两栏勾之间留的空。太小会让「两个勾」被看成一个图标。
const double kTickGap = 10;

/// 菜单项高度。34 是「13px 正文 + 上下各 10 余量」的实测值。
const double kMenuItemHeight = 34;

/// 右键菜单要读的全部状态。
///
/// 收成一个不可变对象而不是 12 个位置参数：加一个开关时只改这里和构造处，
/// 不会出现「第 7 个参数传错位置」这种只有实机才看得出的错。
class ReaderMenuState {
  const ReaderMenuState({
    required this.tocOpen,
    required this.dark,
    required this.noteJumpOpensBook,
    required this.crossPageHandles,
    required this.shotInk,
    required this.shotHighlighter,
    required this.shotUnderline,
    required this.shotWavy,
    required this.canUndo,
    required this.canRedo,
  });

  final bool tocOpen;
  final bool dark;
  final bool noteJumpOpensBook;
  final bool crossPageHandles;
  final bool shotInk;
  final bool shotHighlighter;
  final bool shotUnderline;
  final bool shotWavy;
  final bool canUndo;
  final bool canRedo;
}

/// 构造阅读区右键菜单的全部条目。
///
/// 返回的 `value` 就是宿主分派用的键（`'toc'` / `'dark'` / `'undo'` …），
/// 本函数不关心点下去做什么。
List<PopupMenuEntry<String>> buildReaderMenuItems(
  ReaderMenuState s,
  Chrome chrome,
) {
  PopupMenuItem<String> plain(String value, String label) => PopupMenuItem<String>(
        value: value,
        height: kMenuItemHeight,
        child: Text(label, style: kMenuItemStyle),
      );

  CheckedPopupMenuItem<String> check(
    String value,
    String label,
    bool checked,
  ) =>
      CheckedPopupMenuItem<String>(
        value: value,
        height: kMenuItemHeight,
        checked: checked,
        child: Text(label, style: kMenuItemStyle),
      );

  PopupMenuItem<String> submenu(String value, String label) =>
      PopupMenuItem<String>(
        value: value,
        height: kMenuItemHeight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(label, style: kMenuItemStyle),
            const SizedBox(width: 22),
            Icon(Icons.chevron_right, size: 15, color: chrome.muted),
          ],
        ),
      );

  return <PopupMenuEntry<String>>[
    plain('bookmark', kMenuBookmark),
    check('toc', kMenuToc, s.tocOpen),
    submenu('view', kMenuView),
    submenu('zoom', kMenuZoom),
    submenu('font', kMenuFont),
    plain('margin', kMenuMargin),
    check('dark', kMenuDark, s.dark),
    // 点「别的书」的笔记是否自动打开那本书（右窗进双书）再跳转。
    check('note-jump-opens-book', '跨书笔记（单书）：自动进双书右窗', s.noteJumpOpensBook),
    // **跨页手柄开关**：便于随时对照两种行为。
    //
    // 关掉时跨页笔记不出手柄（安全：不会被「只改第一页」改坏）；
    // 打开时允许过页继续选，下页内容接到前页尾部。
    check('cross-handles', '跨页拖手柄', s.crossPageHandles),
    const PopupMenuDivider(),
    // 软件级截图：进图内容开关（用户裁定：笔迹与三种标记各自可控）。
    check('shot-ink', '截图含笔迹', s.shotInk),
    check('shot-highlighter', '截图含高亮', s.shotHighlighter),
    check('shot-underline', '截图含下划线', s.shotUnderline),
    check('shot-wavy', '截图含波浪线', s.shotWavy),
    const PopupMenuDivider(),
    // 撤销 / 重做：与左竖工具条同一条栈，只是多一个入口。
    // 刻意不进 [kReaderMenuLabels]：那份清单是「原顶栏迁移表」，由测试逐条
    // 钉住；这两个是新增入口，不是从顶栏搬过来的旧入口。
    PopupMenuItem<String>(
      value: 'undo',
      height: kMenuItemHeight,
      enabled: s.canUndo,
      child: const Text('撤销', style: kMenuItemStyle),
    ),
    PopupMenuItem<String>(
      value: 'redo',
      height: kMenuItemHeight,
      enabled: s.canRedo,
      child: const Text('重做', style: kMenuItemStyle),
    ),
    const PopupMenuDivider(),
    plain('clear-ink', kMenuClearInk),
    plain('settings', kMenuSettings),
  ];
}