// Notecraft · 演示摘录种子
//
// 搜索窗要有东西可搜，就得先有摘录。这里造一小批**手写**的摘录，覆盖三种
// 命中形态：
//   1. 命中父级原文（摘录本身那句话）；
//   2. 命中子块（用户自己写的批注）—— 展示时仍回到整张卡片；
//   3. 命中书名 / 标签 / 文件夹名（小域）。
//
// 为什么单独一个文件、不写进 library_seed.dart：那个文件是
// `tools/gen_library_seed.mjs` 从设计稿生成出来的，手改会在下次生成时丢掉。
// 摘录是「用户读过之后写下的东西」，与设计稿里的书目不是一类数据。
//
// ── 页码与正文必须是**真的** ─────────────────────────────────────
//
// 演示链路是「搜到摘录 → 进书 → 在那一页把命中句涂黄」。所以每一条的
// `page` 与 `text` 都必须真的出现在**它所属那本书**打开的那份样张里：
// 页号是该样张的 0 基页号，text 必须是该页 plainText 里连续存在、不含换行
// 的一段。样张只有两本中文的（茶事 32 页 / 灯塔史 49 页），所以文案是茶与
// 灯塔的内容 —— 这是预期内的，不要为了「像政治学」去编造不存在的句子。
//
// 书 → 样张的对应在 library_data.dart 的 kBookSampleAssets 里钉死，键是**书名**
// 而不是笔记本名：摘录跟着书走（下面每一条都挂本书），同一本书会出现在含它的每本
// 笔记本里，按笔记本钉死会让同一本书从两本笔记本打开变成两套正文。
// 改这里的 page / text 必须同步跑 test/seed_highlight_test.dart：它逐条断言
// `(await src.textAt(page)).contains(text)`，找不到就红。
//
// 时间戳统一从调用方给的「现在」往前推固定天数 —— 索引按 updatedAt 倒序排，
// 用 DateTime.now() 的话每次启动顺序都不一样，截图没法逐像素对照。

import 'package:notecraft_core/notecraft_core.dart';

/// 一条种子摘录。`blocks` 是挂在这张卡片下的子块（批注）。
class _SeedExcerpt {
  const _SeedExcerpt(
    this.notebook,
    this.page,
    this.text, {
    this.blocks = const <String>[],
    this.daysAgo = 0,
  });

  /// 笔记本名 —— 用它找 id，而不是写死 `nb_3` 这类序号。
  /// 序号会随种子顺序变，名字不会。
  final String notebook;
  final int page;
  final String text;
  final List<String> blocks;
  final int daysAgo;
}

const List<_SeedExcerpt> _kSeedExcerpts = <_SeedExcerpt>[
  // ── 政治学导论 → 茶事样张（sample-epub2）──────────────────────────
  _SeedExcerpt(
    '政治学导论',
    10,
    '每一道工序都可以凑合，但凑合的结果最终会在汤水里显形。',
    blocks: <String>[
      '「凑合」比「偷工」更狠：它承认每一步都还过得去，账却留到最后才结。',
      '和洛克的分权学说对照着看：他拆的不是权力，是「谁最终解释」。',
    ],
    daysAgo: 2,
  ),
  _SeedExcerpt(
    '政治学导论',
    21,
    '有经验的师傅用手背试探锅温，离锅底二十厘米便能判断大概。',
    blocks: <String>['手背测温是老师傅的仪表盘 —— 刻度是几十年攒下来的，写不进规程。'],
    daysAgo: 6,
  ),
  // ── 制度与治理 → 茶事样张 ────────────────────────────────────────
  _SeedExcerpt(
    '制度与治理',
    14,
    '茶叶的含水量在出厂前一般控制在百分之六以内，这是多年经验的结论。',
    blocks: <String>['把「含水量」换成「制度执行力」，这条结论照样成立。'],
    daysAgo: 1,
  ),
  _SeedExcerpt(
    '制度与治理',
    9,
    '风味是一种折中，效率与个性之间很少有完美的平衡点。',
    daysAgo: 9,
  ),
  // ── 量子力学 → 灯塔史样张（sample-epub3）──────────────────────────
  _SeedExcerpt(
    '量子力学',
    13,
    '射程既取决于灯的亮度，也取决于观测者所在的高度，天气是第三个变量。',
    blocks: <String>[
      '所以「测量改变结果」这句话要改成「观测位置改变结果」—— 变量是位置，不是意识。',
    ],
    daysAgo: 4,
  ),
  _SeedExcerpt(
    '量子力学',
    41,
    '菲涅尔透镜的出现改变了这一切，它把四散的光线收拢成一束足以穿透海雾的细带。',
    daysAgo: 12,
  ),
  // ── 编程基本功 → 茶事样张 ────────────────────────────────────────
  _SeedExcerpt(
    '编程基本功',
    26,
    '品牌的背后是稳定的工艺，而稳定的工艺靠的是长期的记录。',
    blocks: <String>['重构那本书里反复讲这一条，只是换了措辞。'],
    daysAgo: 3,
  ),
  _SeedExcerpt(
    '编程基本功',
    11,
    '修剪下来的枝叶可以还田，也可以堆制成有机肥再回到茶园。',
    daysAgo: 15,
  ),
  // ── 投资与周期 → 茶事样张 ────────────────────────────────────────
  _SeedExcerpt(
    '投资与周期',
    7,
    '明前与雨前之间隔着半个月，价格与风味却常常隔着整整一个档位。',
    blocks: <String>['所以「合理估值」是一个区间，不是一个数。'],
    daysAgo: 5,
  ),
  // ── 尼采研究 → 灯塔史样张 ────────────────────────────────────────
  _SeedExcerpt(
    '尼采研究',
    21,
    '制造透镜的玻璃要经过反复退火，任何一道细微的气泡都会在灯下暴露无遗。',
    daysAgo: 20,
  ),
  // ── 洛克：政府与理解论 → 灯塔史样张 ──────────────────────────────
  _SeedExcerpt(
    '洛克：政府与理解论',
    15,
    '通告用最简短的句子写成，因为每多一个字，就可能多一分误读。',
    blocks: <String>['注意这里的「字」是权力：谁能把话说短，谁就不必解释自己。'],
    daysAgo: 7,
  ),
  // ── 注意力与学习 → 茶事样张 ──────────────────────────────────────
  _SeedExcerpt(
    '注意力与学习',
    23,
    '摊青的厚度通常不超过三厘米，每隔一小时要轻轻翻动一次。',
    daysAgo: 11,
  ),
];

/// 把种子摘录装进库里。**在笔记本与标签都建好之后调用** ——
/// `addTextExcerpt` 会顺带建大纲节点，而大纲节点要挂在已存在的笔记本上。
void seedDemoMarkups(LibraryService svc, DateTime now) {
  final Map<String, Notebook> byName = <String, Notebook>{
    for (final Notebook nb in svc.library.notebooks) nb.name: nb,
  };

  for (final _SeedExcerpt e in _kSeedExcerpts) {
    final Notebook? nb = byName[e.notebook];
    if (nb == null || nb.bookIds.isEmpty) continue;

    final ({Markup markup, OutlineNode node}) r = svc.addTextExcerpt(
      notebookId: nb.id,
      bookId: nb.bookIds.first,
      page: e.page,
      text: e.text,
      rects: <Rect4>[const Rect4(72, 120, 420, 18)],
      blocks: e.blocks,
    );

    // 时间戳改成固定值。addTextExcerpt 内部用的是 DateTime.now()，
    // 不覆盖的话「按修改时间倒序」每次启动都不同。
    final DateTime at = now.subtract(Duration(days: e.daysAgo));
    r.markup.created = at;
    r.markup.updatedAt = at;
    for (final MarkupBlock b in r.markup.blocks) {
      b.created = at;
      b.updatedAt = at;
    }
  }
}
