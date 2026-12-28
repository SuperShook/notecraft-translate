// 由 tools/gen_library_seed.mjs 从 design/screens11.html 生成 —— **别手改**。
//
// 设计稿是当前唯一权威的数据来源。要改数据先改稿子，再重跑生成脚本，
// 否则代码里的种子和给用户看的效果图会悄悄分成两套。
//
// 36 本书的书名取自真实书库 E:\书；11 个笔记本、7 个文件夹、标签配色
// 全部来自设计稿。

import 'package:notecraft_core/notecraft_core.dart';

/// 种子书。`color` 是封面主色，副色由 [BookSeed.shade] 现算。
class BookSeed {
  const BookSeed(this.title, this.author, this.format, this.color, this.pages);

  final String title;
  final String author;
  final BookFormat format;
  final int color;

  /// 总页数。书本身该有，但设计稿只在笔记本上记了它。
  final int pages;
}

/// 种子笔记本。字段与设计稿的 NOTEBOOKS 一一对应。
class NotebookSeed {
  const NotebookSeed({
    required this.name,
    required this.bookIndexes,
    required this.page,
    required this.rating,
    required this.tags,
    required this.remark,
    required this.created,
    required this.lastOpened,
    required this.pinned,
    required this.folderIds,
  });

  final String name;
  /// 内含书在 [kSeedBooks] 里的下标。第一个是主力书。
  final List<int> bookIndexes;
  /// 主力书读到第几页（0 基）。
  final int page;
  final int rating;
  final List<String> tags;
  final String remark;
  final String created;
  final String lastOpened;
  final bool pinned;
  final List<String> folderIds;
}

/// 种子文件夹。第一个是系统文件夹（id = `recent`）。
class FolderSeed {
  const FolderSeed(this.id, this.name, this.icon, this.color,
      {this.system = false, this.pinned = false});

  final String id;
  final String name;
  final String icon;
  final int color;
  final bool system;
  final bool pinned;
}

const List<BookSeed> kSeedBooks = <BookSeed>[
  BookSeed('政治学通识', '包刚升', BookFormat.epub, 0xFF1E3A8A, 300),
  BookSeed('政府论（上篇）', '[英] 洛克', BookFormat.epub, 0xFFB91C1C, 280),
  BookSeed('政府论（下篇）', '[英] 洛克', BookFormat.epub, 0xFF9F1239, 300),
  BookSeed('制度基因：中国制度与极权主义制度的起源', '许成钢', BookFormat.epub, 0xFF7F1D1D, 412),
  BookSeed('置身事内：中国政府与经济发展', '兰小欢', BookFormat.epub, 0xFF065F46, 300),
  BookSeed('中国各阶层的分析', '杨继绳', BookFormat.pdf, 0xFF1F2937, 300),
  BookSeed('证券分析：原书第 6 版', '本杰明·格雷厄姆', BookFormat.pdf, 0xFF78350F, 620),
  BookSeed('周期', '霍华德·马克斯', BookFormat.epub, 0xFF7C2D12, 300),
  BookSeed('21世纪货币政策', '本·伯南克', BookFormat.pdf, 0xFF155E75, 300),
  BookSeed('分析与思考：黄奇帆的复旦经济课', '黄奇帆', BookFormat.pdf, 0xFF4C1D95, 390),
  BookSeed('中国是部金融史', '陈雨露 / 杨忠恕', BookFormat.epub, 0xFFA16207, 300),
  BookSeed('《量子力学教程 第2版》全程导学及习题全解', '段辰 等', BookFormat.pdf, 0xFF1E40AF, 360),
  BookSeed('实用量子力学教程', '曾春华 / 周凌云', BookFormat.pdf, 0xFF312E81, 300),
  BookSeed('工程热力学（第三版）', '面向21世纪课程教材', BookFormat.pdf, 0xFF0F766E, 300),
  BookSeed('重温微积分', '齐民友', BookFormat.pdf, 0xFF5B21B6, 365),
  BookSeed('度量：一首献给数学的情歌', '保罗·洛克哈特', BookFormat.epub, 0xFF7C3AED, 300),
  BookSeed('数学物理方法学习指导', '杨孔庆 / 黄亮', BookFormat.pdf, 0xFF0E7490, 300),
  BookSeed('代码大全（第2版）', '迈克康奈尔', BookFormat.pdf, 0xFF1F2937, 960),
  BookSeed('编程珠玑（第2版·修订版）', '乔恩·本特利', BookFormat.pdf, 0xFF134E4A, 300),
  BookSeed('重构：改善既有代码的设计（第2版）', '马丁·福勒', BookFormat.epub, 0xFF0369A1, 300),
  BookSeed('正则表达式必知必会（修订版）', 'Ben Forta', BookFormat.pdf, 0xFF4338CA, 300),
  BookSeed('Python编程：从入门到实践', '人民邮电出版社', BookFormat.pdf, 0xFF1E3A8A, 300),
  BookSeed('尼采（上）', '[德] 马丁·海德格尔', BookFormat.pdf, 0xFF3F3F46, 340),
  BookSeed('尼采（下）', '[德] 马丁·海德格尔', BookFormat.pdf, 0xFF27272A, 300),
  BookSeed('尼采-牛津通识读本', '迈克尔·坦纳', BookFormat.epub, 0xFF581C87, 300),
  BookSeed('尼采诗集', '尼采', BookFormat.pdf, 0xFF701A75, 300),
  BookSeed('没有内容的人', '[意] 吉奥乔·阿甘本', BookFormat.epub, 0xFF7F1D1D, 350),
  BookSeed('至高的清贫', '[意] 乔吉奥·阿甘本', BookFormat.pdf, 0xFF831843, 300),
  BookSeed('曹操集（中华国学文库）', '（三国）曹操', BookFormat.pdf, 0xFF78350F, 300),
  BookSeed('知识分子论', '爱德华·W·萨义德', BookFormat.pdf, 0xFF1F2937, 300),
  BookSeed('注意力：专注的科学与训练', '[法] 让-菲利普·拉夏', BookFormat.epub, 0xFF0D9488, 300),
  BookSeed('终身学习与认知升级畅销经典套装', '乔希·维茨金 等', BookFormat.epub, 0xFF6D28D9, 300),
  BookSeed('深度学习的数学', '图灵程序设计丛书', BookFormat.pdf, 0xFF155E75, 300),
  BookSeed('人类理解论（上、下册）', '[英] 洛克', BookFormat.epub, 0xFF7F1D1D, 300),
  BookSeed('宏观经济经济学二十五讲：中国视角', '徐高', BookFormat.pdf, 0xFF4C1D95, 300),
  BookSeed('制造消费者：消费主义全球史', '安东尼·加卢佐', BookFormat.pdf, 0xFF9A3412, 300),
];

const List<NotebookSeed> kSeedNotebooks = <NotebookSeed>[
  NotebookSeed(
    name: '政治学导论',
    bookIndexes: <int>[0, 1, 2],
    page: 186,
    rating: 5,
    tags: <String>['重点', '需复习', '方法论', '政治'],
    remark: '三本对照读：先用《通识》搭框架，再拿《政府论》看原则怎么落地',
    created: '2026-09-12',
    lastOpened: '2026-10-16',
    pinned: true,
    folderIds: <String>['key', 'pol'],
  ),
  NotebookSeed(
    name: '制度与治理',
    bookIndexes: <int>[3, 4, 5],
    page: 98,
    rating: 4,
    tags: <String>['重点', '引用过', '政治', '历史'],
    remark: '制度基因读得慢，配徐高的宏观课一起看',
    created: '2026-09-18',
    lastOpened: '2026-10-14',
    pinned: true,
    folderIds: <String>['key', 'pol'],
  ),
  NotebookSeed(
    name: '量子力学',
    bookIndexes: <int>[11, 12, 13],
    page: 277,
    rating: 4,
    tags: <String>['物理', '习题'],
    remark: '习题卡在第三章的算符',
    created: '2026-08-30',
    lastOpened: '2026-10-15',
    pinned: true,
    folderIds: <String>['phys'],
  ),
  NotebookSeed(
    name: '编程基本功',
    bookIndexes: <int>[17, 18, 19, 20],
    page: 432,
    rating: 5,
    tags: <String>['重点', '工具书'],
    remark: '工具书，随手翻',
    created: '2026-07-14',
    lastOpened: '2026-10-16',
    pinned: false,
    folderIds: <String>['key', 'cs'],
  ),
  NotebookSeed(
    name: '尼采研究',
    bookIndexes: <int>[22, 23, 24, 25],
    page: 61,
    rating: 3,
    tags: <String>['待读', '哲学', '传记'],
    remark: '海德格尔那本要反复读',
    created: '2026-06-22',
    lastOpened: '2026-10-08',
    pinned: false,
    folderIds: <String>['phil'],
  ),
  NotebookSeed(
    name: '投资与周期',
    bookIndexes: <int>[6, 7, 8, 10],
    page: 74,
    rating: 5,
    tags: <String>['重点', '经济'],
    remark: '先读《周期》，把钟摆那章做摘录',
    created: '2026-05-09',
    lastOpened: '2026-10-11',
    pinned: false,
    folderIds: <String>['key', 'econ'],
  ),
  NotebookSeed(
    name: '经济学入门',
    bookIndexes: <int>[9, 34, 35],
    page: 214,
    rating: 4,
    tags: <String>['需复习', '经济'],
    remark: '每天二十页',
    created: '2026-04-27',
    lastOpened: '2026-10-13',
    pinned: false,
    folderIds: <String>['econ'],
  ),
  NotebookSeed(
    name: '注意力与学习',
    bookIndexes: <int>[30, 31, 32],
    page: 264,
    rating: 4,
    tags: <String>['已读完', '引用过'],
    remark: '已读完，摘录还没整理',
    created: '2026-06-03',
    lastOpened: '2026-10-16',
    pinned: false,
    folderIds: <String>[],
  ),
  NotebookSeed(
    name: '阿甘本',
    bookIndexes: <int>[26, 27],
    page: 21,
    rating: 2,
    tags: <String>['待读', '哲学'],
    remark: '太难，先放一放',
    created: '2026-03-19',
    lastOpened: '2026-09-28',
    pinned: false,
    folderIds: <String>['phil'],
  ),
  NotebookSeed(
    name: '数学物理方法',
    bookIndexes: <int>[14, 15, 16],
    page: 146,
    rating: 3,
    tags: <String>['物理'],
    remark: '和量子力学一起看',
    created: '2026-08-11',
    lastOpened: '2026-10-05',
    pinned: false,
    folderIds: <String>['phys'],
  ),
  NotebookSeed(
    name: '洛克：政府与理解论',
    bookIndexes: <int>[1, 2, 33],
    page: 52,
    rating: 3,
    tags: <String>['待读', '政治', '哲学'],
    remark: '上下两篇连着读',
    created: '2026-02-08',
    lastOpened: '2026-10-02',
    pinned: false,
    folderIds: <String>['pol'],
  ),
];

const List<FolderSeed> kSeedFolders = <FolderSeed>[
  FolderSeed('recent', '最近使用的笔记本', 'clock', 0xFF78716C, system: true),
  FolderSeed('key', '重点书目', 'star', 0xFFD97706, pinned: true),
  FolderSeed('pol', '政治 / 历史', 'flag', 0xFFE11D48),
  FolderSeed('phys', '物理教材', 'fire', 0xFF0D9488),
  FolderSeed('cs', '计算机', 'brain', 0xFF7C3AED),
  FolderSeed('econ', '经济 · 金融', 'chart', 0xFF2563EB),
  FolderSeed('phil', '哲学 · 思想', 'layer', 0xFFB45309),
];

/// 标签配色。颜色属于标签本身 —— 换一次色，全库同名标签一起改。
const Map<String, int> kSeedTagColors = <String, int>{
  '重点': 0xFFD97706,
  '需复习': 0xFFE11D48,
  '引用过': 0xFF2563EB,
  '待读': 0xFF78716C,
  '已读完': 0xFF15803D,
  '工具书': 0xFF0D9488,
  '习题': 0xFF7C3AED,
  '物理': 0xFF0369A1,
  '政治': 0xFFB91C1C,
  '经济': 0xFF1D4ED8,
  '哲学': 0xFFB45309,
  '历史': 0xFF92400E,
  '方法论': 0xFF0F766E,
  '传记': 0xFF7C2D12,
};
