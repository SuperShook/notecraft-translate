// Notecraft · 演示数据：工作区与复习区
//
// 这里放的是**与笔记本模型无关**的两块演示数据 —— 工作区画布上的框、复习卡的
// 排期与掌握度。它们将来会接真实存储（工作区来自 freespace 提纯，复习卡来自
// 摘录的间隔重复排期）。
//
// 现状：复习区的卡片 / 排期 / 掌握度**已经接了真实数据**（见 review_area.dart
// 与 notecraft_core 的 srs.dart），所以下面这四组复习常量已被 review_area.dart
// 停用 —— kReviewCard / kReviewDueNow / kForecast / kMastery 现在只剩
// start_page.dart 与 shell.dart 在读。等那两处也接上真实数据就可以删掉它们，
// 现在保留是为了不动那两处的构建。
//
// 为什么单独一个文件：书的模型从「书即笔记本」改成「书是纯资源、笔记本才是
// 操作单元」之后，原来的 `mock_data.dart` 被拆开了 —— 与笔记本有关的一切搬进
// `library_data.dart`（现在走 `notecraft_core` 的真实模型），只剩下这两块还
// 是纯演示常量。混在一起会让人以为它们也归数据层管。

import 'package:flutter/material.dart';

// ── 工作区 ─────────────────────────────────────────────────────

@immutable
class WorkSpace {
  const WorkSpace({
    required this.name,
    required this.desc,
    required this.nodes,
    required this.sources,
    this.color = const Color(0xFF0D9488),
  });

  final String name;
  final String desc;
  final int nodes;
  final int sources;
  final Color color;
}

const List<WorkSpace> kWorkSpaces = <WorkSpace>[
  WorkSpace(
    name: '建国史',
    desc: '从《毛泽东选集》第五卷提纯，5 个分支 · 12 个元素',
    nodes: 5,
    sources: 12,
  ),
  WorkSpace(
    name: '控制论笔记',
    desc: '从《控制论与科学方法论》提纯，3 个分支 · 8 个元素',
    nodes: 3,
    sources: 8,
    color: Color(0xFF2563EB),
  ),
  WorkSpace(
    name: '统计方法',
    desc: '从《统计学大师之路》提纯，4 个分支 · 9 个元素',
    nodes: 4,
    sources: 9,
    color: Color(0xFF7C3AED),
  ),
];

/// 工作区画布上的一个「框」（人为父节点区域）。
@immutable
class WorkNode {
  const WorkNode({
    required this.title,
    required this.count,
    required this.items,
    required this.x,
    required this.y,
    required this.w,
    this.color = const Color(0xFF0D9488),
    this.style = WorkNodeStyle.solid,
    this.kind = WorkItemKind.text,
  });

  final String title;
  final int count;
  final List<String> items;
  final double x, y, w;
  final Color color;
  final WorkNodeStyle style;
  final WorkItemKind kind;
}

enum WorkNodeStyle { solid, dashed }

enum WorkItemKind { text, timeline, quote, image, ink, audio, group }

const List<WorkNode> kWorkNodes = <WorkNode>[
  WorkNode(
    title: '建党需求',
    count: 1,
    items: <String>['政治协商会议'],
    x: 34,
    y: 22,
    w: 200,
    style: WorkNodeStyle.dashed,
    color: Color(0xFF0D9488),
  ),
  WorkNode(
    title: '三年内战时间线',
    count: 1,
    items: <String>['1946 → 1949 三个关键节点'],
    x: 34,
    y: 126,
    w: 210,
    kind: WorkItemKind.timeline,
    color: Color(0xFF0D9488),
  ),
  WorkNode(
    title: '我的观点',
    count: 1,
    items: <String>['这一层是「合法性从哪来」的答案'],
    x: 34,
    y: 226,
    w: 210,
    kind: WorkItemKind.quote,
    color: Color(0xFF0D9488),
  ),
  WorkNode(
    title: '待查证',
    count: 2,
    items: <String>['史料出处', '需要核对原始会议记录'],
    x: 24,
    y: 330,
    w: 214,
    color: Color(0xFF7C3AED),
  ),
  WorkNode(
    title: '关键论断',
    count: 5,
    items: <String>['我们的会议之所以称为政治协商会议'],
    x: 300,
    y: 174,
    w: 396,
    style: WorkNodeStyle.dashed,
    color: Color(0xFFD97706),
  ),
  WorkNode(
    title: '论点 A 组',
    count: 3,
    items: <String>[],
    x: 316,
    y: 274,
    w: 360,
    color: Color(0xFF0D9488),
    kind: WorkItemKind.group,
  ),
];

// ── 复习卡 ─────────────────────────────────────────────────────

@immutable
class ReviewCard {
  const ReviewCard({
    required this.book,
    required this.chapter,
    required this.page,
    required this.front,
    required this.back,
    this.note,
  });

  final String book;
  final String chapter;
  final int page;
  final String front;
  final String back;
  final String? note;
}

/// 【已被 review_area.dart 停用】见文件头注释：只剩 start_page.dart / shell.dart 在读。
const ReviewCard kReviewCard = ReviewCard(
  book: '统计学大师之路',
  chapter: '第一章 早年生活',
  page: 26,
  front:
      '每当有船要沿河而上时，便会有三艘拖船匆忙靠上。从第一艘拖船上，'
      '你可以看到 ____；从第二艘上可以看到 ____。',
  back: '领航员；卫生检疫人员',
  note: '我的批注：注意三艘拖船的顺序 —— 领航员最先登船，和港口管理制度有关。',
);

/// 今日到期卡片数（开始页、状态栏、复习区都引用同一个数）
const int kReviewDueNow = 30;

const List<int> kForecast = <int>[18, 7, 12, 9, 4, 6, 5];
const List<String> kForecastDays = <String>['今', '一', '二', '三', '四', '五', '六'];

const List<({String label, int pct, Color color})> kMastery =
    <({String label, int pct, Color color})>[
      (label: '已掌握', pct: 62, color: Color(0xFF15803D)),
      (label: '学习中', pct: 26, color: Color(0xFFD97706)),
      (label: '未开始', pct: 12, color: Color(0xFF94A3B8)),
    ];
