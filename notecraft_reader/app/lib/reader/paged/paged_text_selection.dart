// Notecraft · 分页纸上的文字选择手势 + 「标记跟着纸走」的绘制层
//
// 分页舞台和别的舞台都不一样：纸躺在一条可平移、可缩放的 InteractiveViewer 里，
// 每张纸还有一个自己的显示倍率。于是「点中了哪个字」「浮窗贴在哪」「标记画在
// 哪」其实是同一个问题的三种问法：**这一点在纸上是哪儿**。这个文件把那一段
// 换算收敛成两条，别的地方不再各算一遍：
//
//   * 手势 → 纸张坐标：选择层放进纸自己那块 SizedBox 里，于是 localPosition
//     已经是「纸的显示像素」，除以显示倍率就是 point。不碰矩阵、不碰平移。
//   * 纸张坐标 → 舞台坐标：纸在舞台上的矩形由外壳实测（纸的 RenderBox 与舞台
//     RenderBox 的 localToGlobal 之差，里面已含 InteractiveViewer 的变换），
//     这里只做「乘倍率 + 平移」。
//
// 标记反过来：**不换算**。每条标记记着自己在第几页、纸上的哪几个矩形，画的时候
// 挂在那一页自己的纸坐标系里（原点 = 纸左上角，rect × 倍率）。换页、平移、缩放
// 都不必补偏移，也不会出现「只画当前页」那种漏一条的分支。

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/log.dart';
import '../../legacy/epub_engine/epub_layout.dart';
import '../../legacy/epub_engine/epub_source.dart';
import 'paged_selection.dart';
import 'paged_press_logic.dart';
import 'paged_capture_layer.dart';
import 'paged_stage_pointer_owner.dart';
import 'middle_pan.dart';

/// 一条标记画成什么。
///
/// 三种都在「行矩形」上作画：高亮铺整条行分带，下划线 / 波浪线贴着行底走线。
/// 不另做一套按字切分的几何 —— 选区给的已经是一行一条，再切一次只会切出缝。
enum PagedMarkStyle { highlighter, underline, wavy }

/// 一条笔记落在**某一张纸**上的那一段。
///
/// 一条笔记可以横跨好几页（Ctrl 多片段摘录），所以几何按页拆成若干段：
/// 每段只认自己那一页的矩形，画的时候各回各的纸。
/// 一次选区的两个端点（首字 / 末字落点）。
///
/// 与 [PagedMarkSegment.from]/[to] 同义，只是用在「还没落成笔记」的惰性态 ——
/// 拖蓝点改边界时「不动的那一端」要从这里取，不能从矩形反推（反推会差一个字）。
class PagedEnds {
  const PagedEnds({required this.from, required this.to});

  final PagedTextHit? from;
  final PagedTextHit? to;
}

class PagedMarkSegment {
  const PagedMarkSegment({
    required this.page,
    required this.rects,
    this.text,
    this.from,
    this.to,
  });

  final int page;

  /// 纸张坐标，每行一条。
  final List<ui.Rect> rects;

  /// 这一页这一段的原文。null = 没有记录（这一页一个字都没取到）。
  ///
  /// 记它是因为「拖蓝点改边界」只许改**这一页这一段**：只有把每段的文字分开
  /// 记着，改完一段才不必去猜整条笔记那一整串里哪一截属于这一页。
  final String? text;

  /// 这一段首字 / 末字的落点（[pagedSelect] 给出的那一对；[to] 是不含的下界）。
  ///
  /// 拖蓝点时**固定不动的那一端**就从这里取。不从矩形反推是因为反推会差一个字：
  /// getPositionForOffset 在字的右半边答的是「这个字之后」，改一次边界就把笔记
  /// 悄悄撑长一个字。null = 端点没记录 → 这条标记的这一段不可拖（见
  /// [pagedMarkEdgeSelection]），宁可不动也不猜。
  final PagedTextHit? from;
  final PagedTextHit? to;
}

/// 一条落在纸上的笔记。**只在内存里活到换书**（这一轮不落盘）。
///
/// 记的是「第几页 + 纸上的哪几个矩形」，而不是屏幕矩形：屏幕矩形随缩放与换页
/// 立刻作废，纸上的矩形不会。
///
/// 「一条笔记」与「一页」不是一回事：Ctrl 挑了好几处再按一次高亮，落的是**一条**
/// 笔记（[segments] 里一页一段、按页升序），不是几页各落一条。
class PagedMark {
  const PagedMark({
    required this.segments,
    required this.text,
    required this.style,
    required this.color,
    this.uid = '',
    this.bookKey = '',
  });

  /// 这条标记属于哪本书（notesBookKeyOf 的结果）。空 = 主书/未标。
  /// 笔记栏的落点由它决定：没 pin 时各回各书的树根（多根树）。
  final String bookKey;

  /// **稳定身份**：创建时生成一次，之后永不改变。
  ///
  /// 为什么必须要有：笔记栏的条目是从标记投影出来的，投影需要一个**不随
  /// 数组下标、也不随文字内容变化**的键。早先用「下标」时删一条会让后面
  /// 所有笔记换 id；改用「页号 + 文字」后，同页同文的几条又会互相顶。
  /// uid 是唯一不会被这两件事影响的东西。
  final String uid;

  final List<PagedMarkSegment> segments;

  /// 这一条笔记的正文：各段原文按页序用换行接起来。
  final String text;

  final PagedMarkStyle style;

  /// 落这一下用的颜色。
  final ui.Color color;
}

// ── 落盘编解码（用户 2026-11-10：把笔记/笔迹/图片的持久化都打开）──────────
//
// 以前 [PagedMark]「只在内存里活到换书，这一轮不落盘」；换书/重启后纸上的
// 高亮就没了（boot-sync marks=0 实证）。这里补上 JSON 编解码，存进 prefs，
// 键见宿主的 _marksStorageKey。
//
// 只存**能重建几何**的最小集合：页号 + 纸上矩形 + 每段原文 + 两端落点。
// 屏幕矩形一律不存（缩放/换页就作废）。
Map<String, Object?> _hitToJson(PagedTextHit h) => <String, Object?>{
  'p': h.page,
  'i': h.itemIndex,
  'o': h.charOffset,
  // 'b' = 章内块下标（能跨重排存活的锚点，见 PagedTextHit.blockIndex）。
  // 与 'i' 并存：旧存档没有这个键，读回时 blockIndex 为 null ⟹ 退回旧路。
  if (h.blockIndex != null) 'b': h.blockIndex,
  // 'c' = 章下标（spine 序号）。与 'b' 合起来才是完整坐标 ——
  // 块下标是「章内第几块」，没有章就不唯一。
  // 旧存档没有这个键 ⟹ chapterIndex 为 null ⟹ 退回按页号画。
  if (h.chapterIndex != null) 'c': h.chapterIndex,
  // 'bo' = **块内字符偏移**（重排后唯一稳定的坐标）。
  // 旧存档没有这个键 ⟹ 读回时 null ⟹ 退回按 itemIndex 反推。
  if (h.blockCharOffset != null) 'bo': h.blockCharOffset,
};

PagedTextHit? _hitFromJson(Object? raw) {
  if (raw is! Map) return null;
  final Object? p = raw['p'];
  final Object? i = raw['i'];
  final Object? o = raw['o'];
  if (p is! int || i is! int || o is! int) return null;
  final Object? b = raw['b'];
  final Object? c = raw['c'];
  final Object? bo = raw['bo'];
  return PagedTextHit(
    page: p,
    itemIndex: i,
    charOffset: o,
    blockIndex: b is int ? b : null,
    chapterIndex: c is int ? c : null,
    blockCharOffset: bo is int ? bo : null,
  );
}

Map<String, Object?> pagedMarkToJson(PagedMark m) => <String, Object?>{
  'bk': m.bookKey,
  'uid': m.uid,
  'text': m.text,
  'style': m.style.name,
  'color': m.color.toARGB32(),
  'segs': <Object?>[
    for (final PagedMarkSegment s in m.segments)
      <String, Object?>{
        'page': s.page,
        'text': s.text,
        'from': s.from == null ? null : _hitToJson(s.from!),
        'to': s.to == null ? null : _hitToJson(s.to!),
        'rects': <Object?>[
          for (final ui.Rect r in s.rects)
            <String, Object?>{
              'l': r.left,
              't': r.top,
              'w': r.width,
              'h': r.height,
            },
        ],
      },
  ],
};

/// 解析失败返回 null（坏一条不许拖垮整张表）。
PagedMark? pagedMarkFromJson(Map<String, Object?> j) {
  try {
    final Object? styleRaw = j['style'];
    final Object? colorRaw = j['color'];
    final Object? segsRaw = j['segs'];
    if (styleRaw is! String || colorRaw is! int || segsRaw is! List)
      return null;
    final PagedMarkStyle style = PagedMarkStyle.values.firstWhere(
      (PagedMarkStyle s) => s.name == styleRaw,
      orElse: () => PagedMarkStyle.highlighter,
    );
    final List<PagedMarkSegment> segs = <PagedMarkSegment>[];
    for (final Object? s in segsRaw) {
      if (s is! Map) continue;
      final Object? page = s['page'];
      final Object? rects = s['rects'];
      if (page is! int || rects is! List) continue;
      final List<ui.Rect> rs = <ui.Rect>[];
      for (final Object? r in rects) {
        if (r is! Map) continue;
        final Object? l = r['l'];
        final Object? t = r['t'];
        final Object? w = r['w'];
        final Object? h = r['h'];
        if (l is! num || t is! num || w is! num || h is! num) continue;
        rs.add(
          ui.Rect.fromLTWH(
            l.toDouble(),
            t.toDouble(),
            w.toDouble(),
            h.toDouble(),
          ),
        );
      }
      final Object? txt = s['text'];
      final PagedTextHit? hFrom = _hitFromJson(s['from']);
      final PagedTextHit? hTo = _hitFromJson(s['to']);
      // **读盘时把 `page` 与 `from.page` 对齐**（用户 2026-11-20：「有一块是
      // 不能拖动的，它还是第二段（内容：而且）呢。第三段第四段还能拖」）。
      //
      // 存档实证：`seg0 page=16 但 from.p=28`、`seg2 page=17 但 from.p=29`。
      // 旧版写回时 `page` 用旧值、`from`/`to` 用新值，于是两者不一致。
      // 全项目有 8 处按 `seg.page` 比较（命中、手柄、绘制、剪枝），
      // 逐处改容易漏；在**唯一的读入口**对齐一次，下游全部一致。
      //
      // 端点页号是排版时写下的真值，段页号只是它的缓存 —— 以端点为准。
      segs.add(
        PagedMarkSegment(
          page: hFrom?.page ?? page,
          rects: rs,
          text: txt is String ? txt : null,
          from: hFrom,
          to: hTo,
        ),
      );
    }
    if (segs.isEmpty) return null;
    final Object? bk = j['bk'];
    final Object? uid = j['uid'];
    final Object? text = j['text'];
    return PagedMark(
      segments: segs,
      text: text is String ? text : '',
      style: style,
      color: ui.Color(colorRaw),
      uid: uid is String ? uid : '',
      bookKey: bk is String ? bk : '',
    );
  } catch (_) {
    return null;
  }
}

/// 摘录攒下的一个片段：某一页上的几行字。
///
/// 一次摘录可以由好几个片段组成（按住 Ctrl 连拖几下），它们最终合成**一条**
/// 笔记 —— 片段是「用户拖了几次」，[PagedMark] 的 segments 是「落到纸上的几页」；
/// 同一页拖两次会并成一页一段，所以两者条数不一定相等。
class PagedFragment {
  const PagedFragment({
    required this.page,
    required this.rects,
    required this.text,
    this.from,
    this.to,
  });

  final int page;

  /// 纸张坐标，每行一条。
  final List<ui.Rect> rects;

  final String text;

  /// 这一次拖选的落点（[PagedSelection.hits] 那一对，[to] 是不含的下界）。
  /// 原样带到 [PagedMarkSegment] 上，供「拖蓝点改边界」取不动的那一端。
  final PagedTextHit? from;
  final PagedTextHit? to;
}

/// 把攒下的片段合成**一条**笔记：按页归组、页号升序、同页按加入次序接矩形。
///
/// 一条笔记只允许一条 [PagedMark]：多页各自落一条，笔记栏里就会变成好几条互不
/// 相干的摘录，用户点一次「高亮」却得到 N 条 —— 这正是「多片段入同一条」要避免的。
/// 片段全空（没有矩形）时返回 null，让外壳照旧说「没能定位」。
PagedMark? pagedMarkFromFragments(
  List<PagedFragment> fragments,
  PagedMarkStyle style,
  ui.Color color,
) {
  if (fragments.isEmpty) return null;
  // **段 = 一次连续选中（一个 fragment），不再按页合并。**
  //
  // 早先按页归组：同一页 Ctrl 多选切出的几段会被并成一个 segment，于是
  // 「点笔记」只能拿到这一页所有段的合并范围 ⟹ 手柄永远只有一对、而且
  // 一拖就是首尾整体（用户报的「多段笔记不像跨页笔记那样各管一段」）。
  //
  // 归组口径改成「片段即段」之后：跨页笔记天然是「两页各一段」（行为不变），
  // 同页多段则各成一段 ⟹ 每段可以各自被点中、各自喂给 pdfrx 拿手柄。
  final List<PagedFragment> usable =
      <PagedFragment>[
        for (final PagedFragment f in fragments)
          if (f.rects.isNotEmpty) f,
      ]..sort((PagedFragment a, PagedFragment b) {
        final int byPage = a.page.compareTo(b.page);
        if (byPage != 0) return byPage;
        final double ay = a.rects.first.top;
        final double by = b.rects.first.top;
        if (ay != by) return ay.compareTo(by);
        return a.rects.first.left.compareTo(b.rects.first.left);
      });
  if (usable.isEmpty) return null;
  final List<PagedMarkSegment> segments = <PagedMarkSegment>[];
  for (final PagedFragment group in usable) {
    final int page = group.page;
    final List<String> texts = <String>[if (group.text.isNotEmpty) group.text];
    segments.add(
      PagedMarkSegment(
        page: page,
        rects: List<ui.Rect>.unmodifiable(group.rects),
        text: texts.isEmpty ? null : texts.join('\n'),
        // 一段就是一个片段，所以端点就是它自己的起止 —— 不再有「合并后中间
        // 那段空隙」的问题（各段独立，拖哪段只改哪段）。
        from: group.from,
        to: group.to,
      ),
    );
  }
  return PagedMark(
    // 新建标记时生成 uid；此后任何派生（改样式/改色/改边界）都原样带过去。
    uid: pagedNewMarkUid(),
    segments: segments,
    text: <String>[
      for (final PagedMarkSegment s in segments)
        if (s.text != null && s.text!.isNotEmpty) s.text!,
    ].join('\n'),
    style: style,
    color: color,
  );
}

// ── 选中态：「点已有标记 → 编辑浮窗 + 两个蓝点」的几何 ──────────────────────
//
// 这一段全是纯函数：喂纸张坐标、吐纸张坐标。手势（点、拖蓝点）在下面那一层，
// 外壳只负责把这里算出来的东西递给浮窗与画笔。分三段：
//
//   1. 点在哪条标记上           → pagedMarkAt
//   2. 两个蓝点在哪             → pagedMarkEdgeHandles
//   3. 拖动之后长什么样         → pagedMarkEdgeSelection / pagedMarkWithSegment

/// 两个蓝点挤得比这个（屏幕像素）还近时只画一个：两点叠着既按不准，
/// 看起来也像画错了。
///
/// 注意这个阈值量的是**两个圆心**的屏幕距离，而圆心各往外让了
/// [kPagedMarkHandleGapPx]：短选区（一两个字）因此比上一版更容易留住两个点。
const double kPagedMarkHandleMergePx = 12;

/// 蓝点画出来的半径（屏幕像素）＝直径 11。
///
/// 用户的原话是「左右文本框两边显示小蓝点就可以」——要的是**把手**，不是装饰。
/// 11 是「一眼看得见、又不抢字」的那一档（12 会开始像按钮，10 在缩略尺度上偏点）。
const double kPagedMarkHandleRadiusPx = 5.5;

/// 蓝点的**命中**半径（屏幕像素）＝ 画出来的半径 + 3。
///
/// 用户要求：「抓取的判定可以做大一点的，就比那个抓手圆大 3 个 px 试试」。
/// 画 5.5 是为了不遮字，抓 8.5 是为了好按 —— 两者本来就不必相等：
/// 看得见的是 5.5，按得着的是 8.5。
///
/// ⚠ **待定 / 移动端要重新定标**（记在这里，别忘了）：
///   · 当前值是**逻辑像素**，没做过 DPI / 分辨率自适应；
///   · 移动端是手指，触点是**接触面**不是点：Material 的推荐最小可点尺寸是
///     44–48 逻辑像素。到移动端开发时这一条要按平台与 devicePixelRatio 重算，
///     很可能不是「+3」而是「+12 以上」，而且要考虑「两个蓝点靠得很近时
///     互相抢命中」的问题（已有 [kPagedMarkHandleMergePx] 负责合并显示，
///     但命中优先级还需要单独定）。
const double kPagedMarkHandleHitPx = kPagedMarkHandleRadiusPx + 3;

/// 触屏（Android / iOS）上的手柄**命中半径**（逻辑 px）。只扩大命中区，
/// 不改外观：手指接触面远大于鼠标，8.5 的半径基本点不中；22 ≈ 44px 直径目标。
const double kPagedMarkHandleTouchHitPx = 22;

/// 按指针类型选择手柄命中半径：只有手指用大命中区，鼠标/触控笔保持 8.5。
double pagedHandleHitRadiusPx(ui.PointerDeviceKind? kind) =>
    kind == ui.PointerDeviceKind.touch
        ? kPagedMarkHandleTouchHitPx
        : kPagedMarkHandleHitPx;

/// 手柄圆点的**唯一外观实现**（EPUB 真手柄 / 假手柄 / PDF 原生手柄共用）。
///
/// 静息：底圆半径 r+1（外径 13，r = [kPagedMarkHandleRadiusPx]），强调色圆环
/// 半径 r-1、线宽 2（外径 11，留 1px 底色边）。
/// 按住（[active] = true，正在拖）：整体 ×1.2（外径 15.6）+ 中心实心点。
/// **只有按住才变大、松手恢复；hover 不改大小。**
///
/// 以前三处各画各的：EPUB 真手柄是「6.5 底 + 4.5 环」，PDF 原生是「容器 11px
/// + 内边框 2px」（环贴外缘），假手柄是「5.5 底 + 5.5 环」（环贴外缘）——
/// 外径看着差 2px，用户截图里「真假手柄一边大一边小 / 多段手柄有大有小」。
void paintPagedHandleDot(
  Canvas canvas,
  ui.Offset at, {
  required ui.Color accent,
  ui.Color? paper,
  bool active = false,
}) {
  final double s = active ? 1.2 : 1.0;
  final double r = kPagedMarkHandleRadiusPx * s;
  // ① 底色（含外圈 1px 同色边）。
  canvas.drawCircle(
    at,
    r + 1.0 * s,
    Paint()..color = paper ?? const ui.Color(0xFFFFFFFF),
  );
  // ② 强调色圆环：往里收 1px 画，底色那圈才露得出来。
  canvas.drawCircle(
    at,
    r - 1.0 * s,
    Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * s,
  );
  // ③ 按住时中心点实心（松手恢复空心）。
  if (active) {
    canvas.drawCircle(
      at,
      r * 0.42,
      Paint()..color = accent.withValues(alpha: 0.85),
    );
  }
}

/// 蓝点圆心离**文字边缘**的距离（屏幕像素）。
///
/// 这是「不遮字」的全部代价：点压在正文区留白里（行首左边、行尾右边那一小段
/// 空白），半径 5.5 加上这 8，最近的一像素离字也有 2.5px。
/// 以前的圆心正好钉在行首左沿 / 行尾右沿上，于是点有一半盖在字身上 ——
/// 用户报的「你这个会影响阅读」就包括这一条。
const double kPagedMarkHandleGapPx = 8;

// ── 下划线 / 波浪线的线色与粗细 ──────────────────────────────────────────────

// 用户原话：「波浪线和下划线默认实心红色，并不和其他颜色相同。但是这个红色不能
// 太扎眼懂吗也不能太粗懂吗？」
//
// 两件事分开解决：
//   · 「不和别的颜色相同」 → 以前直接拿**高亮底色**（淡黄）当线色画，那是给整片
//     底色用的浅色，画成一条 1.6px 的线只会是脏灰黄。线色必须从底色**派生**。
//   · 「不能太扎眼 / 太粗」 → 派生时压暗 + 提饱和，但饱和度封顶、明度有下限；
//     纯红 (255,0,0) 一类是明令禁止的。

/// 下划线的描边宽度（屏幕像素）。
const double kPagedUnderlineWidthPx = 1.3;

/// 波浪线的描边宽度（屏幕像素）。
const double kPagedWavyWidthPx = 1.1;

/// 波浪线的振幅（屏幕像素）。≤ 1.4 是底线：再大会顶到字的下缘。
const double kPagedWavyAmplitudePx = 1.3;

/// 波浪线的波长（屏幕像素）。6–7 之间最像「一条手画的线」，而不是装饰花边。
const double kPagedWavyWavelengthPx = 6.5;

/// 线条离行底往里的距离（屏幕像素）。行分带含上下留白，线贴 bottom 会有半像素
/// 落在下一行的留白里，看起来像两条行之间的第三条线。
/// 线相对**行高**往下让出的比例（正值 = 往下，负值 = 往上）。
///
/// 用户的原话：「不应该以像素进行移动，而是以相对行高进行移动」——对。
/// 固定像素在缩放/换字号后就不对了：行高变了而 3px 还是 3px，放大时线会贴上
/// 字底、缩小时会跑到下一行。按行高比例算，任何倍率下线的相对位置都一样。
///
/// 0.08 ≈ 一行的百分之八，视觉上就是「贴着字底下面一点，不压字」。
const double kPagedLineOffsetFactor = 0.08;

/// **旧几何**（EPUB 一直用的）：线从行底往**里**收固定像素。
///
/// 为什么要保留两套：PDF 那边用户要求「往下挪、按行高比例」；EPUB 的排版
/// 行高与字号是我们自己算的，换成比例之后观感反而变怪（用户实测
/// 「epub 上显示会很怪」）。所以这一项由**调用方**决定，绘制器不写死。
const double kPagedLineInsetLegacyPx = 1.2;

/// 这一行的**墨线基线**。
///
///   · [insetPx] 非空 → 旧几何：行底往里收该像素（EPUB）；
///   · 否则 → 行底往下让出 [factor] 个行高（PDF，缩放/换字号都稳定）。
///
/// 下划线与波浪线共用它 —— 两条线必须落在同一位置，否则同一段笔记换个样式
/// 就会上下跳。
double pagedInkBaseline(
  ui.Rect box, {
  double? insetPx,
  double factor = kPagedLineOffsetFactor,
}) => insetPx != null ? box.bottom - insetPx : box.bottom + box.height * factor;

/// 文本选中预览的底色：系统级的透明蓝，与被选中的高亮色**无关**。
///
/// 用户原话：「文本选中区域不要做成和高亮颜色一样的，会有误导，推荐系统那种透明蓝」。
const ui.Color kPagedSelectionPreviewColor = ui.Color(0x332F6FEB);

/// 把「高亮底色」派生成「线条色」。
///
/// 派生公式（写在这里，别处不许再推一遍）：
///   1. 转 HSL；
///   2. **明度压到 0.42**（0.42 是「深一档」：比底色深得多，又没到墨色那么重）；
///   3. **饱和度乘 0.85 后封顶 0.60**：封顶是为了「不扎眼」——淡黄的饱和度本来
///      只有 0.9 左右，不封顶会派生出一根荧光黄线；
///   4. 明度再夹进 [0.30, 0.50]：极浅的底色（白、近白）压到 0.42 会变成灰线，
///      下限 0.30 保证它仍然有颜色。
///
/// **禁止纯红**：结果里红通道不许是唯一拉满的那一个 —— 见 [pagedInkLineColorIsTooRed]。
/// 淡珊瑚（0xFFFCD5C5）这类底层派生出来的是砖红偏橙（约 #9C4A34 一档），而不是
/// 用户抱怨的那种扎眼正红。
/// 下划线 / 波浪线的颜色：**固定一种柔和的红**，不跟高亮底色走。
///
/// 用户三轮反馈收敛到这一条：
///   ① 「波浪线和下划线默认实心红色，并不和其他颜色相同」→ 要它们不跟着色块变
///   ② 「这个红色不能太扎眼，也不能太粗」→ 压暗、压细
///   ③ 「你还是把下划线波浪线改成默认红色得了。太丑了」→ 指定默认红
///
/// 所以这里的红是「Word 修订线那种砖红」（#C0504D 一档）：红得明确、不刺眼。
/// 饱和度压在 0.45 以下，比纯红（#FF0000，饱和度 1.0）暗两档。
///
/// 参数保留 [base] 是为了不让调用点改签名 —— **它已经不再参与计算**，
/// 颜色一律是这个常数。以后若要「按色块变」，改这一处即可。
const ui.Color kPagedUnderlineRed = ui.Color(0xFFC0504D);

/// 工字形光标的命中容差（屏幕像素）。
///
/// 与 pdfrx 的 `_hitTestMargin = 3.0`（pdf_viewer.dart:285）取同一个数 ——
/// 两种格式的光标手感必须一致，差一个像素用户就会觉得「这本书的不听话」。
/// 它只解决「字与字之间、行间小缝」，不能放大到整行高度。
const double kTextCursorSlop = 3.0;

/// **光标判据 = 截图判据**（用户裁定 2026-11-04，全项目唯一一条）：
/// 悬停点上光标变工字形 ⟺ 这一点算「文本」；箭头 ⟺ 「非文本」= 蓝框区。
/// EPUB 侧选择层的工字形（_overTextAt）与宿主的 _epubBlankAt 都调这里，
/// 不许再各写一套（上一版 _epubBlankAt 用了落点判据 pagedHitTest —— 行分带
/// 首尾相接、正文区几乎永不落空 —— 于是蓝框整个消失，用户实测）。
/// PDF 侧对应 pdfrx 的 fragment 包络 + _hitTestMargin（vendor pdf_viewer.dart:2159）。
/// **唯一判据**（用户裁定 2026-11-04「光标工形=文字，箭头=蓝框」）：
/// 纵向**严格**在行盒内（行距 / 段间距 / 页边距一律不算文字）、
/// 横向留 12/4 的手（行首左侧、行尾右侧那一小段仍算文字 —— 从那里按下
/// 要能起选，这是早前就定下的行为，有测试钉着）。
///
/// 三处必须共用这一条，互为补集 ⟹ 纸内每一点都必有一层认领 ⟹ 拖拽不可能
/// 落到 Scrollable：
///   · 光标（[_overTextAt] → 工字形/箭头）
///   · 选择层进场（[PagedPaperSelectionLayer._claims]）
///   · 截图空白（宿主 _epubBlankAt = 它的反面）
bool pagedTextZone(List<PagedLineBox> lines, ui.Offset p) {
  for (final PagedLineBox line in lines) {
    if (p.dy < line.box.top || p.dy > line.box.bottom) continue; // 纵向严格
    if (p.dx >= line.box.left - 12 && p.dx <= line.box.right + 4) return true;
  }
  return false;
}

bool pagedCursorOverText(List<PagedLineBox> lines, ui.Offset paperPoint) {
  for (final PagedLineBox line in lines) {
    if (line.box.inflate(kTextCursorSlop).contains(paperPoint)) return true;
  }
  return false;
}

/// **线条色由标记色派生**（用户裁定：改色要生效）。
///
/// 以前这里返回一个常数砖红 ⟹ 无论标记存的是什么都画成同一红，
/// 所以"改色不生效"根本不在数据侧，而在这里。
/// 现在：同色系压暗 + 略降饱和（红得明确、不刺眼），改色立刻看得见；
/// 默认色仍是砖红（标记默认就是那个红）。
ui.Color pagedInkLineColor(ui.Color base) {
  final HSLColor hsl = HSLColor.fromColor(base);
  return hsl
      .withLightness((hsl.lightness * 0.72).clamp(0.0, 1.0))
      .withSaturation((hsl.saturation * 0.85).clamp(0.0, 1.0))
      .toColor();
}

/// 派生出来的线色是不是「扎眼的红」。
///
/// 判据故意写得严一点：红通道明显压过绿 / 蓝（各差 ≥ 90 / 255）**且**饱和度
/// ≥ 0.62 **且**明度 ≥ 0.45，三条同时满足才算。纯红与它的近亲全部落在里面；
/// 砖红、赭石这类「有颜色但不刺眼」的则不会。
bool pagedInkLineColorIsTooRed(ui.Color c) {
  int r = (c.r * 255).round();
  int g = (c.g * 255).round();
  int b = (c.b * 255).round();
  final HSLColor hsl = HSLColor.fromColor(c);
  return r - g >= 90 &&
      r - b >= 90 &&
      hsl.saturation >= 0.62 &&
      hsl.lightness >= 0.45;
}

/// 点在哪条标记上。
///
/// 判据与 [PagedMarkPainter] 一致：只看**这一段自己的矩形**（纸张坐标的行分带），
/// 与画的时候同一份数据 —— 于是「看到的那条高亮」与「点得中的那条」永远是
/// 同一个东西，不会出现「画在这里、点在别处」。
///
/// 用相交而不按包含：行矩形只有十几像素高，按包含判，点在字与字之间的缝隙、
/// 或行分带的上沿就点不中。
///
/// 多条重叠时取**最后画的那条**（[PagedMarkPainter] 从前往后画，后面的压在上面）
/// —— 「点中的是你看见的那条」。
///
/// [slop] 是纸张单位的外扩，外壳按需要传（默认 0 = 严格贴矩形）。
/// 一段笔记在**当前排版**下的落点。
///
/// 定义放在这里（而不是 `paged_mark_projection.dart`）是为了避开循环依赖：
/// 投影模块要 import 本文件（用 `pagedSelect` / `pagedCrossPageFragments`），
/// 而本文件的命中判定又要用这个类型。
class ProjectedSegment {
  const ProjectedSegment({
    required this.page,
    required this.rects,
    required this.segment,
    required this.sourceIndex,
    this.from,
    this.to,
  });

  /// 解析后的两端（**当前排版的 item 内偏移**）。null = 沿用 segment.from/to。
  /// 拖手柄的固定端、写回的 endpoints 都该用这一对 —— 旧 from/to 的 charOffset
  /// 属于上一次排版，拿它去 pagedSelect 会从错字开始（蓝框歪）。
  final PagedTextHit? from;
  final PagedTextHit? to;

  /// 这一投影来自**原始 `mark.segments` 的第几段**。
  ///
  /// 为什么必须有它：跨页的段投影后会被**拆成多段**（一段文字分到两页），
  /// 于是投影下标 ≠ 原始下标。而拖手柄写回时用的是原始下标
  /// （`pagedMarkWithSegmentAt(mark, _pagedSelectedSeg, ...)`）——
  /// 拿投影下标去写回，改的就是别的段，或者越界后什么都不改
  /// （用户 2026-11-20：「分段选择的任意一段都没法拖动了」）。
  final int sourceIndex;

  /// 当前排版下的页号（全书页号）。
  final int page;

  /// 当前排版下的纸张坐标矩形（每行一条）。
  final List<ui.Rect> rects;

  /// 原始段（`from` / `to` / `text` 从这里取）。
  final PagedMarkSegment segment;
}

/// 与 [pagedMarkAt] 同义，但吃**已投影**的段（重排后自愈用）。
///
/// 为什么另起一个而不是改 [pagedMarkAt]：那个是纯几何函数，
/// 拿不到 `EpubBookSource`，也就没法自己重算。宿主先投影好再传进来。
PagedMark? pagedMarkAtProjected(
  List<PagedMark> marks,
  Map<String, List<ProjectedSegment>> projected,
  int page,
  ui.Offset paperPoint, {
  double slop = 0,
}) {
  // **重叠处优先选「面积最小」的那条**（用户 2026-11-20：「选中笔记会优先
  // 选中鼠标下重叠最小的。现在那个选中是失灵的」）。
  //
  // 早先是「倒序遍历，第一个命中就返回」—— 谁后画谁赢。两条高亮叠在一起时，
  // 大片的总是盖住小片的，于是小片永远点不中（用户截图里那个小的绿色高亮）。
  //
  // 现在：收集**所有**命中的候选，取命中矩形面积最小的那条。面积相同再按
  // 「后画的优先」（保持原来的层序语义）。
  PagedMark? best;
  double bestArea = double.infinity;
  for (int i = marks.length - 1; i >= 0; i--) {
    final PagedMark mark = marks[i];
    final List<ProjectedSegment>? segs = projected[mark.uid];
    if (segs == null) continue;
    for (final ProjectedSegment ps in segs) {
      if (ps.page != page) continue;
      for (final ui.Rect r in ps.rects) {
        if (!r.inflate(slop).contains(paperPoint)) continue;
        final double area = r.width * r.height;
        if (area < bestArea) {
          bestArea = area;
          best = mark;
        }
      }
      if (ps.rects.length >= 2 && _inInnerGap(ps.rects, paperPoint, slop)) {
        double area = 0;
        for (final ui.Rect r in ps.rects) {
          area += r.width * r.height;
        }
        if (area < bestArea) {
          bestArea = area;
          best = mark;
        }
      }
    }
  }
  return best;
}

PagedMark? pagedMarkAt(
  List<PagedMark> marks,
  int page,
  ui.Offset paperPoint, {
  double slop = 0,
}) {
  // **重叠处优先选「面积最小」的那条**（与 [pagedMarkAtProjected] 同一条规则）。
  PagedMark? best;
  double bestArea = double.infinity;
  for (int i = marks.length - 1; i >= 0; i--) {
    final PagedMark mark = marks[i];
    for (final PagedMarkSegment seg in mark.segments) {
      if (seg.page != page) continue;
      // ① 直接落在某一行上。
      for (final ui.Rect r in seg.rects) {
        if (!r.inflate(slop).contains(paperPoint)) continue;
        final double area = r.width * r.height;
        if (area < bestArea) {
          bestArea = area;
          best = mark;
        }
      }
      // ② 落在**相邻两行之间的内部缝隙**里也算点中。
      //
      // 为什么要有这一条：用户点高亮时常常点在两行之间的空行上，那里视觉上
      // 也是「这条高亮的一部分」。但**不能**用整段外接框判 —— 行距很大的
      // 页面会让整片区域都变成可点。
      //
      // 所以只连通「相邻两行之间的缝」，且横向必须在**这两行的 x 交集**内：
      //   · 单行标记没有任何缝隙 ⟹ 完全不受影响；
      //   · 首行以上、末行以下**不算**（不是内部）；
      //   · 两条笔记之间的大段空白也不算（它不属于任何一条的内部）。
      if (seg.rects.length >= 2 && _inInnerGap(seg.rects, paperPoint, slop)) {
        double area = 0;
        for (final ui.Rect r in seg.rects) {
          area += r.width * r.height;
        }
        if (area < bestArea) {
          bestArea = area;
          best = mark;
        }
      }
    }
  }
  return best;
}

/// 点是否落在 [rects]（同一页、按纵向排序的行矩形）的**内部缝隙**里。
///
/// 只判相邻两行之间：纵向在上一行底与下一行顶之间，横向在两者的 x 交集内。
bool _inInnerGap(List<ui.Rect> rects, ui.Offset p, double slop) {
  final List<ui.Rect> rows = List<ui.Rect>.of(rects)
    ..sort((ui.Rect a, ui.Rect b) => a.top.compareTo(b.top));
  for (int i = 0; i + 1 < rows.length; i++) {
    final ui.Rect a = rows[i];
    final ui.Rect b = rows[i + 1];
    final double gapTop = a.bottom;
    final double gapBottom = b.top;
    if (gapBottom <= gapTop) continue; // 两行紧贴或重叠 → 没有缝
    if (p.dy < gapTop - slop || p.dy > gapBottom + slop) continue;
    final double left = math.max(a.left, b.left);
    final double right = math.min(a.right, b.right);
    if (right <= left) continue; // 两行横向不重叠 → 缝不连续
    if (p.dx >= left - slop && p.dx <= right + slop) return true;
  }
  return false;
}

/// 点在 [page] 的哪一个段上 —— 返回段下标，没命中给 -1。
///
/// 为什么需要它：「段 = 一次连续选中」之后，同一页可能有好几段，点哪一段就该
/// 只编辑那一段（与「跨页笔记点哪一页只改哪一页」是同一条规则）。
int pagedSegmentIndexAt(
  PagedMark mark,
  int page,
  ui.Offset paperPoint, {
  double slop = 0,
}) {
  int best = -1;
  double bestD = double.infinity;
  for (int i = 0; i < mark.segments.length; i++) {
    final PagedMarkSegment seg = mark.segments[i];
    if (seg.page != page) continue;
    for (final ui.Rect r in seg.rects) {
      if (r.inflate(slop).contains(paperPoint)) return i;
      final double d = (r.center - paperPoint).distance;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
  }
  return best;
}

/// 只替换**下标 [index] 那一段**，其余段一字不动。
///
/// 与 [pagedMarkWithSegment]（按页替换）的区别：同页多段时按页替换会把整页
/// 的段合成一段，正是「拖一段、别的段跟着变」的来源。
PagedMark pagedMarkWithSegmentAt(
  PagedMark mark,
  int index,
  List<ui.Rect> rects,
  String text, {
  PagedTextHit? from,
  PagedTextHit? to,
}) {
  if (index < 0 || index >= mark.segments.length) return mark;
  // **统一走 [pagedMarkWithSegments]，不要在这里自己 new PagedMark。**
  //
  // 那个函数里带着「被包含的子段一并剔除」的剪枝。早先这里自己构造，
  // 于是「拖手柄把某段拉长、把别的段整个盖住」这条路上剪枝根本不生效 ——
  // 被盖住的那几段仍然各自绘制、正文也仍然拼进去，重复高亮 + 重复文字。
  //
  // 用户的原话：三根水管接成一根，就只该叫一根水管。
  return pagedMarkWithSegments(mark, <PagedMarkSegment>[
    for (int i = 0; i < mark.segments.length; i++)
      if (i == index)
        PagedMarkSegment(
          // **`page` 必须与 `from.page` 一致**（用户 2026-11-20：「有一块是不能
          // 拖动的，它还是第二段（内容：而且）呢。第三段第四段还能拖」）。
          //
          // 存档实证：`seg0 page=16 但 from.p=28`、`seg2 page=17 但 from.p=29`。
          // `pagedMarkSegmentOn` 按 `seg.page` 找段，而 `_edgeAt` 拿 `seg.from.page`
          // 当固定端 —— 两者不一致时指向不同的页，`pagedSelect` 直接返回 null。
          //
          // 早先这里用 `mark.segments[i].page`（旧值），而 `from`/`to` 是新值，
          // 于是拖完一段就把这个不一致写进了存档。
          page: from?.page ?? mark.segments[i].page,
          rects: List<ui.Rect>.unmodifiable(rects),
          text: text,
          from: from,
          to: to,
        )
      else
        mark.segments[i],
  ]);
}

/// 用给定的一段替掉整条笔记的段（[pagedTrimOverlapsWithOthers] 的输出专用）。
///
/// 与 [pagedMarkWithSegmentAt] 的区别：那个换一段，这个换全部（截断会改变
/// 段的数量与形状）。uid / 样式 / 颜色原样继承。
PagedMark pagedMarkWithSegments(
  PagedMark mark,
  List<PagedMarkSegment> segments,
) {
  // **同一笔记内部先做「包含剪枝」再构造。**
  //
  // 放在这里而不是各个合并调用点：多段笔记的段只有这一条构造路径，
  // 一处判据就管住全部（拖动、追加、落账都会经过它）。
  final List<PagedMarkSegment> pruned = pagedPruneContainedSegments(segments);
  return PagedMark(
    uid: mark.uid,
    segments: pruned,
    text: <String>[
      for (final PagedMarkSegment s in pruned)
        if (s.text != null && s.text!.isNotEmpty) s.text!,
    ].join('\n'),
    style: mark.style,
    color: mark.color,
    bookKey: mark.bookKey,
  );
}

/// 同一条笔记内部：**删掉被别的段完全包含的子段**。
///
/// 用户场景（原话）：原文 abcdefghijk，子段 bcd、fgh；把 fgh 往前拉到 a 之后
/// 变成 abcdefgh，它已经完全包含 bcd ⟹ bcd 不该再单独记着，否则同一批字进两遍
/// （高亮叠两层、笔记正文重复）。
///
/// 判据用字符区间（同页 + from/to），不用几何矩形：
///   · 区间更长的一方包含较短的一方 ⟹ 短的删掉；
///   · 区间完全相同 ⟹ 保留先出现的那个（去重）；
///   · 没有端点信息的段原样保留（老数据，不猜）。
///
/// **只在本条笔记的段之间比**，不看别的笔记 —— 别的笔记允许叠在同一片字上。
List<PagedMarkSegment> pagedPruneContainedSegments(
  List<PagedMarkSegment> segments,
) {
  if (segments.length < 2) return segments;
  final List<PagedMarkSegment> out = <PagedMarkSegment>[];
  for (int i = 0; i < segments.length; i++) {
    final PagedMarkSegment a = segments[i];
    final int? alo = a.from?.charOffset;
    final int? ahi = a.to?.charOffset;
    if (alo == null || ahi == null) {
      out.add(a);
      continue;
    }
    bool dominated = false;
    for (int j = 0; j < segments.length; j++) {
      if (i == j) continue;
      final PagedMarkSegment b = segments[j];
      if (b.page != a.page) continue;
      // EPUB 的 charOffset 是 item 内偏移；不同 item 的同页段不能按偏移互删。
      final int? aFromItem = a.from?.itemIndex;
      final int? bFromItem = b.from?.itemIndex;
      if (aFromItem != null && bFromItem != null && aFromItem != bFromItem) {
        continue;
      }
      final int? aToItem = a.to?.itemIndex;
      final int? bToItem = b.to?.itemIndex;
      if (aToItem != null && bToItem != null && aToItem != bToItem) continue;
      final int? blo = b.from?.charOffset;
      final int? bhi = b.to?.charOffset;
      if (blo == null || bhi == null) continue;
      if (blo > alo || bhi < ahi) continue; // b 没有包含 a
      final int la = ahi - alo;
      final int lb = bhi - blo;
      // 严格更长 ⟹ 覆盖；完全等长时保留先出现的，避免两条互相删。
      if (lb > la || (lb == la && j < i)) {
        dominated = true;
        break;
      }
    }
    if (!dominated) out.add(a);
  }
  return out;
}

/// 把 [mark] 的段按「字符区间」裁掉与**别的笔记**重叠的部分。
///
/// 为什么需要：两段多段笔记「会师」时（先后两次拖到同一片文字），同一片正文
/// 会被两条笔记各记一次 —— 高亮叠两层、笔记正文重复。
///
/// **只和别的笔记比，不和自己比**：同一条笔记的相邻段本来就允许首尾相接甚至
/// 小重叠（用户拉手柄时很自然会重一点），自己吃自己会把内容越删越少。
///
/// 判据用字符区间（每段都记了 from/to），不用几何矩形 —— 矩形重叠不代表同一批字。
/// 没有端点信息的段（老数据）原样保留。
List<PagedMarkSegment> pagedTrimOverlapsWithOthers(
  PagedMark mark,
  List<PagedMark> all,
) {
  // ── 已停用：**一律允许叠加** ─────────────────────────────────────
  //
  // 用户要求：「一段文字可以有多条笔记叠加。高亮的半透明就让它叠色，
  // 高亮和下划线、波浪线在一起就同时显示。」
  //
  // 而原实现按**字符比例近似截矩形**（见下 r.left + r.width * t0），
  // 截出来的边界并不精确 —— 实际表现就是「一块黄一块绿」「下划线只显示
  // 一部分」「拖一下笔记内容才恢复正常」。三者都是这一个函数造成的。
  //
  // 保留签名与全部调用点，只把行为改成原样返回；改回来只改这一处。
  return List<PagedMarkSegment>.of(mark.segments);
}

/// 原实现（已停用，保留备查）。
// ignore: unused_element
List<PagedMarkSegment> _pagedTrimOverlapsWithOthersLegacy(
  PagedMark mark,
  List<PagedMark> all,
) {
  final List<PagedMarkSegment> out = <PagedMarkSegment>[];
  for (final PagedMarkSegment seg in mark.segments) {
    final int? lo = seg.from?.charOffset;
    final int? hi = seg.to?.charOffset;
    if (lo == null || hi == null || hi <= lo) {
      out.add(seg);
      continue;
    }
    // 收集「别的笔记」在本页占用的字符区间。
    final List<({int lo, int hi})> taken = <({int lo, int hi})>[];
    for (final PagedMark other in all) {
      if (identical(other.uid, mark.uid)) continue;
      for (final PagedMarkSegment o in other.segments) {
        if (o.page != seg.page) continue;
        final int? olo = o.from?.charOffset;
        final int? ohi = o.to?.charOffset;
        if (olo == null || ohi == null || ohi <= olo) continue;
        taken.add((lo: olo, hi: ohi));
      }
    }
    if (taken.isEmpty) {
      out.add(seg);
      continue;
    }
    // 逐字扫一遍，把落在别人区间里的字剔掉（区间一般只有几十个字，够快）。
    final List<int> keep = <int>[];
    for (int c = lo; c < hi; c++) {
      bool overlapped = false;
      for (final ({int lo, int hi}) t in taken) {
        if (c >= t.lo && c < t.hi) {
          overlapped = true;
          break;
        }
      }
      if (!overlapped) keep.add(c);
    }
    if (keep.length == hi - lo) {
      out.add(seg);
      continue;
    }
    if (keep.isEmpty) continue; // 整段都被别的笔记占了 → 这一段不要了
    // 保留时按连续块切开，避免把「被挖空」的段画成一条长条。
    int startC = keep.first;
    int prevC = keep.first;
    final List<ui.Rect> keptRects = <ui.Rect>[];
    void flush() {
      // 矩形按字符比例截：段内 rects 是按行的，这里按「保留字符占比」近似，
      // 不追求像素级精确（会师的边界本来就落在字之间）。
      final double t0 = (startC - lo) / (hi - lo);
      final double t1 = (prevC + 1 - lo) / (hi - lo);
      for (final ui.Rect r in seg.rects) {
        keptRects.add(
          ui.Rect.fromLTRB(
            r.left + r.width * t0,
            r.top,
            r.left + r.width * t1,
            r.bottom,
          ),
        );
      }
    }

    for (final int c in keep.skip(1)) {
      if (c == prevC + 1) {
        prevC = c;
        continue;
      }
      flush();
      startC = c;
      prevC = c;
    }
    flush();
    out.add(
      PagedMarkSegment(
        page: seg.page,
        rects: List<ui.Rect>.unmodifiable(keptRects),
        text: seg.text,
        from: seg.from,
        to: seg.to,
      ),
    );
  }
  return out;
}

/// 这条标记落在 [page] 上的那一段；没有 → null（多页标记的其它页）。
/// 把 [seg] 中**已被 [mark] 自己覆盖**的字符剔掉。
///
/// 与 PDF 的 `_isOldFragmentOf` 同一语义：给同一条笔记追加新段时，
/// 「已经属于这条笔记的字」不能再记一遍，否则正文重复、高亮叠两层。
/// EPUB 之前没有这一步，所以它能重复选已选中的字（用户要求以 PDF 为准）。
///
/// 返回 null = 整段都被覆盖（这次追加什么都不做）。
PagedMarkSegment? pagedTrimSegmentAgainstOwn(
  PagedMark mark,
  PagedMarkSegment seg,
) {
  final PagedTextHit? from = seg.from;
  final PagedTextHit? to = seg.to;
  final int? lo = from?.charOffset;
  final int? hi = to?.charOffset;
  if (from == null || to == null || lo == null || hi == null || hi <= lo) {
    return seg;
  }
  // **字符偏移只在一个 item 内有意义。** 跨 item 的段不拿同一套偏移去猜；
  // 同页不同 item 的段也绝不相剪（早先只比 page + charOffset，会误删）。
  if (from.itemIndex != to.itemIndex) return seg;
  final int item = from.itemIndex;
  final List<({int lo, int hi})> taken = <({int lo, int hi})>[];
  for (final PagedMarkSegment o in mark.segments) {
    if (o.page != seg.page) continue;
    final PagedTextHit? of = o.from;
    final PagedTextHit? ot = o.to;
    if (of == null || ot == null) continue;
    if (of.itemIndex != item || ot.itemIndex != item) continue;
    final int olo = of.charOffset;
    final int ohi = ot.charOffset;
    if (ohi <= olo) continue;
    taken.add((lo: olo, hi: ohi));
  }
  if (taken.isEmpty) return seg;
  final List<int> keep = <int>[];
  for (int c = lo; c < hi; c++) {
    bool hit = false;
    for (final ({int lo, int hi}) t in taken) {
      if (c >= t.lo && c < t.hi) {
        hit = true;
        break;
      }
    }
    if (!hit) keep.add(c);
  }
  if (keep.length == hi - lo) return seg;
  if (keep.isEmpty) return null;
  final List<({int lo, int hi})> blocks = <({int lo, int hi})>[];
  int blockStart = keep.first;
  int prev = keep.first;
  void flushBlock() => blocks.add((lo: blockStart, hi: prev + 1));
  for (final int c in keep.skip(1)) {
    if (c == prev + 1) {
      prev = c;
      continue;
    }
    flushBlock();
    blockStart = c;
    prev = c;
  }
  flushBlock();
  final List<ui.Rect> keptRects = <ui.Rect>[];
  for (final ({int lo, int hi}) b in blocks) {
    final double t0 = (b.lo - lo) / (hi - lo);
    final double t1 = (b.hi - lo) / (hi - lo);
    for (final ui.Rect r in seg.rects) {
      keptRects.add(
        ui.Rect.fromLTRB(
          r.left + r.width * t0,
          r.top,
          r.left + r.width * t1,
          r.bottom,
        ),
      );
    }
  }
  // 同 item 的正文应当是 item plainText 的原样切片（长度 == hi-lo）；
  // 按保留块重建正文，端点也跟到保留区间（不再留原段的 text/from/to）。
  String? keptText = seg.text;
  final String? rawText = seg.text;
  if (rawText != null && rawText.length == hi - lo) {
    final StringBuffer tb = StringBuffer();
    for (final ({int lo, int hi}) b in blocks) {
      tb.write(rawText.substring(b.lo - lo, b.hi - lo));
    }
    keptText = tb.toString();
  }
  PagedTextHit shifted(PagedTextHit h, int off) => PagedTextHit(
    page: h.page,
    itemIndex: h.itemIndex,
    charOffset: off,
    blockIndex: h.blockIndex,
    chapterIndex: h.chapterIndex,
    blockCharOffset: h.blockCharOffset == null
        ? null
        : h.blockCharOffset! + (off - h.charOffset),
  );
  return PagedMarkSegment(
    page: seg.page,
    rects: List<ui.Rect>.unmodifiable(keptRects),
    text: keptText,
    from: shifted(from, keep.first),
    to: shifted(to, keep.last + 1),
  );
}

PagedMarkSegment? pagedMarkSegmentOn(PagedMark mark, int page) {
  // **只按 `seg.page` 找**（用户 2026-11-20：「没有手柄显示了，其他段手柄都有
  // 显示」，截图是「而且」那一段）。
  //
  // 早先我改成「优先按 `from.page` 找」，那是错的 —— 日志实证：
  //   GHOST-PAINT page=29 activeSeg=1 segPages=[28,29,29,29] handles=[1,2,3]
  // 投影版的 `page` 是**投影后**的页号，而 `from` 是**原始存档**的端点，
  // 它的 `page` 还是旧值。第 29 页上三段（1/2/3）里，seg1 的 `from.page` 是 16，
  // seg2 的 `from.page` 是 29 ⟹ 按 `from.page` 找会返回 seg2，而 `activeSeg=1`
  // 又跳过了 seg1 的假手柄 ⟹ seg1 两边都没画 ⟹ 那一段没有手柄。
  //
  // 段页号才是「这一段现在在哪一页」的真值；端点页号由 `_edgeAt` 的 `onPage()`
  // 在用到时归一到当前页。
  for (final PagedMarkSegment seg in mark.segments) {
    if (seg.page == page) return seg;
  }
  return null;
}

/// 一条标记在某一页上的首 / 末两个蓝点（纸张坐标）与该段的外接框。
///
/// **口径**（写给以后改这里的人）：一条笔记可以横跨好几页，但两个蓝点只画
/// **当前这一页这一段**的首与末 —— 跨页那部分在这一页上没有可拖的落点，画出来
/// 只会诱人往纸外拖。也正因如此，拖完只改这一页这一段，别的页原样不动
/// （见 [pagedMarkWithSegment]）。
///
/// 这条笔记在这一页上没有那一段时返回 null。
/// 本页那一对**真手柄**实际画的是哪一段（投影下标）：优先 [activeSeg]（它必须
/// 就在本页），否则退回本页第一段 —— 与 `PagedMarkHandlesPainter` 取段完全同一条。
///
/// 为什么单独抽出来：`pagedMarkEdgeHandles` 只给「本页第一段」，而多段笔记的
/// 选中段常常不是第一段（real-fogg 页 8 三段都在同页）。真手柄按 `activeSeg`
/// 画在选中段上，命中却去问第一段 → 悬停选中段的真手柄命不中 → 落到
/// `_overText`（手柄圆心落在相邻行的分带里）→ 光标显示成工字形而不是移动
/// （用户 2026-12-18）。两边必须用这同一个取段判据。
int pagedActiveSegmentOnPage(PagedMark mark, int page, int activeSeg) {
  if (activeSeg >= 0 &&
      activeSeg < mark.segments.length &&
      mark.segments[activeSeg].page == page) {
    return activeSeg;
  }
  for (int i = 0; i < mark.segments.length; i++) {
    if (mark.segments[i].page == page) return i;
  }
  return -1;
}

PagedMarkEdgeHandles? pagedMarkEdgeHandles(
  PagedMark mark,
  int page,
  double scale, {
  double mergeBelowPx = kPagedMarkHandleMergePx,
}) {
  final PagedMarkSegment? seg = pagedMarkSegmentOn(mark, page);
  if (seg == null) return null;
  return pagedSelectionEdgeHandles(
    seg.rects,
    page: page,
    scale: scale,
    mergeBelowPx: mergeBelowPx,
  );
}

/// 一串**行矩形**（纸张坐标，本页的）的两个把手位置。
///
/// 标记与「刚拖出来、还没落成笔记的新选区」共用这一条 —— 用户报的「第一次选文本
/// 时没有蓝点」根因不是没画，而是蓝点只挂在 `selectedMark`（＝点了**已有**标记）
/// 那一条路上。位置口径只能有一份，否则两处迟早画到不同的地方。
///
/// **位置口径**（对齐 pdfrx 的手柄语义）：
///   · 首点在第一行**左上角之外** [kPagedMarkHandleGapPx] 屏幕像素；
///   · 末点在最后一行**右下角之外**同样 8 像素；
///   · 圆心各往外让，加上半径 5.5，点与字之间始终留着一条缝 —— 不遮字。
///
/// 早先首末点取的是**行中高度**（左右各一个点）。那是错的：垂直方向被钉死在
/// 行中间，往上/往下都拖不动，而且两点连线不是选区的对角线。
///
/// 两个圆心（**屏幕**距离）近到 [mergeBelowPx] 以内时只留首点：两点叠着既按不准，
/// 看起来也像画错了。
PagedMarkEdgeHandles? pagedSelectionEdgeHandles(
  List<ui.Rect> rects, {
  required int page,
  required double scale,
  double mergeBelowPx = kPagedMarkHandleMergePx,
}) {
  if (rects.isEmpty) return null;
  final double k = pagedSafeScale(scale);
  // **先按阅读顺序排序，再取首末。**
  //
  // 早先直接用 rects.first / rects.last —— 那假设了「传进来的行矩形已经是
  // 阅读顺序」。PDF 的 charRects 是按字形流给的，遇到跨栏、脚注、上下标时
  // 顺序会跳，于是某一段的手柄会画到别处（用户报的「B 段手柄位置偶尔错」）。
  // 排序只影响手柄取哪两行，不改变画出来的高亮矩形。
  final List<ui.Rect> ordered = List<ui.Rect>.of(rects)
    ..sort((ui.Rect a, ui.Rect b) {
      final double ay = a.top.roundToDouble();
      final double by = b.top.roundToDouble();
      // **容差必须用两边共用的值 —— 否则比较器不满足反对称性。**
      //
      // 早先写的是 `a.height * 0.5`：compare(a,b) 用 a 的行高，compare(b,a)
      // 用 b 的行高。同一对矩形一次可能被判「按 y 排」、另一次被判「按 x 排」，
      // Dart 的 sort 遇到不自洽的比较器时**顺序不确定** ⟹ 每次重排首末行都可能
      // 不同 ⟹ **手柄位置漂移**（用户报的「连续选同一处，手柄会漂」）。
      //
      // 取两者的较小值为容差：对 a,b 与 b,a 是同一个数，排序结果因此稳定。
      final double tol = math.min(a.height, b.height) * 0.5;
      if ((ay - by).abs() > tol) return ay.compareTo(by);
      return a.left.compareTo(b.left);
    });
  final ui.Rect first = ordered.first;
  final ui.Rect last = ordered.last;
  final ui.Rect lastForEnd = ordered.last;
  // 圆心**往外**让 gap：屏幕像素 ÷ 倍率 = 纸张单位。除以纸上的行高没有意义
  // （行高是排版给的，越小字号时让得越多会飘走），所以只按倍率换算。
  final double gap = kPagedMarkHandleGapPx / k;
  // **贴首字的左上角、末字的右下角**，不再取行中高度。
  //
  // 用户原话：「这个拖拽手柄才是对的，我们自己做的那个小圆点是居中于行的，
  // 其实应该位于起始字的左上角和最后字的右下角」。
  //
  // 居中于行的两个问题：
  //   · 垂直方向永远停在行中间，用户想「从这一行的开头往上拉一点」做不到，
  //     点跟手指之间差半行；
  //   · 多行选区时首点在中间高度，视觉上不在「选区开始的角上」，判断起点别扭。
  // 贴角之后，两点的连线正好是选区的对角，往哪边拖都符合直觉。
  final ui.Offset start = ui.Offset(first.left - gap, first.top - gap);
  final ui.Offset end = ui.Offset(
    lastForEnd.right + gap,
    lastForEnd.bottom + gap,
  );
  final bool merged = (start - end).distance * k < mergeBelowPx;
  return PagedMarkEdgeHandles(
    page: page,
    start: start,
    end: end,
    bounds: pagedRectsBounds(rects),
    startVisible: true,
    endVisible: !merged,
  );
}

/// 两个蓝点、它们所在那一段的外接框。
/// 一条笔记**所有段**的手柄（每段一对），供「假手柄」层绘制。
///
/// 为什么要假手柄：pdfrx 的选区是单一 (A,B) 点对，原生手柄一次只能落在**一段**
/// 上。而用户要的是「多段/跨页笔记每段都看得见手柄」。
///
/// 做法：每段都画一对**一模一样外观的假手柄**；点哪一对，就把真手柄（pdfrx
/// 的原生选区）喂到那一段去。视觉上就是「多个手柄、各自独立」；
/// 交互上始终只有一对是真的 —— 不需要自绘拖动，也就不碰坐标系与手势。
class PagedMarkGhostHandle {
  const PagedMarkGhostHandle({
    required this.segmentIndex,
    required this.page,
    required this.start,
    required this.end,
    required this.startVisible,
    required this.endVisible,
  });

  /// 这一段在 `mark.segments` 里的下标 —— 点中它就把真手柄喂给这一段。
  final int segmentIndex;
  final int page;
  final ui.Offset start;
  final ui.Offset end;
  final bool startVisible;
  final bool endVisible;

  /// 命中判定（纸张坐标）：落在任一端点的 [radius] 内就算点中。
  bool hit(ui.Offset paperPoint, double radius) =>
      (startVisible && (paperPoint - start).distance <= radius) ||
      (endVisible && (paperPoint - end).distance <= radius);
}

/// 这条笔记落在 [page] 上的**所有段**各自的手柄（纸张坐标）。
///
/// 与 [pagedMarkEdgeHandles] 的区别：那个只给「本页第一段」（单选区时代的产物），
/// 这个给本页每一段 —— 多段笔记因此能同时看见多对手柄。
List<PagedMarkGhostHandle> pagedMarkGhostHandles(
  PagedMark mark,
  int page,
  double scale, {
  double mergeBelowPx = kPagedMarkHandleMergePx,
}) {
  final List<PagedMarkGhostHandle> out = <PagedMarkGhostHandle>[];
  for (int i = 0; i < mark.segments.length; i++) {
    final PagedMarkSegment seg = mark.segments[i];
    if (seg.page != page || seg.rects.isEmpty) continue;
    final PagedMarkEdgeHandles? h = pagedSelectionEdgeHandles(
      seg.rects,
      page: page,
      scale: scale,
      mergeBelowPx: mergeBelowPx,
    );
    if (h == null) continue;
    out.add(
      PagedMarkGhostHandle(
        segmentIndex: i,
        page: page,
        start: h.start,
        end: h.end,
        startVisible: h.startVisible,
        endVisible: h.endVisible,
      ),
    );
  }
  return out;
}

/// 假手柄命中结果：哪一段、哪一端（start / end）。
class PagedMarkGhostHit {
  const PagedMarkGhostHit(this.segmentIndex, this.handle);
  final int segmentIndex;
  final PagedMarkHandle handle;
}

/// 命中的假手柄（纸张坐标）：返回段下标 + 哪一端；没命中返回 null。
///
/// [activeSeg] 那一段不参与（它由真手柄负责，界面上的光标/高亮不归假手柄）。
/// [radiusPx] 是**屏幕逻辑像素**的命中半径（触屏传 [_kPagedMarkHandleTouchHitPx]）。
PagedMarkGhostHit? pagedGhostHandleAt(
  PagedMark mark,
  int page,
  ui.Offset paperPoint,
  double scale, {
  int activeSeg = -1,
  double radiusPx = kPagedMarkHandleHitPx,
}) {
  final double r = radiusPx / pagedSafeScale(scale);
  for (final PagedMarkGhostHandle h in pagedMarkGhostHandles(
    mark,
    page,
    scale,
  )) {
    if (h.segmentIndex == activeSeg) continue;
    if (h.startVisible && (paperPoint - h.start).distance <= r) {
      return PagedMarkGhostHit(h.segmentIndex, PagedMarkHandle.start);
    }
    if (h.endVisible && (paperPoint - h.end).distance <= r) {
      return PagedMarkGhostHit(h.segmentIndex, PagedMarkHandle.end);
    }
  }
  return null;
}

/// 点中哪一段的假手柄（纸张坐标）→ 段下标；没命中给 -1。
int pagedGhostHandleHit(
  PagedMark mark,
  int page,
  ui.Offset paperPoint,
  double scale, {
  double radiusPx = kPagedMarkHandleHitPx,
  int activeSeg = -1,
}) =>
    pagedGhostHandleAt(
      mark,
      page,
      paperPoint,
      scale,
      activeSeg: activeSeg,
      radiusPx: radiusPx,
    )?.segmentIndex ??
    -1;

class PagedMarkEdgeHandles {
  const PagedMarkEdgeHandles({
    required this.page,
    required this.start,
    required this.end,
    required this.bounds,
    required this.startVisible,
    required this.endVisible,
  });

  final int page;

  /// 选区首端 / 末端（纸张坐标的点位）。
  final ui.Offset start;
  final ui.Offset end;

  /// 这一段的矩形外接框（纸张坐标）。浮窗锚点与拖动预览都用它。
  final ui.Rect bounds;

  /// 两点挤在一起时末端那个不画（见 [pagedSelectionEdgeHandles]）。
  final bool startVisible;
  final bool endVisible;
}

/// 哪个蓝点被按下了。
///
/// [hitRadius] 是**纸张单位**的半径：外壳按「屏幕像素 ÷ 倍率」算好再传进来，
/// 于是缩小时仍然按得着（半径跟着缩放走，不是固定的纸面尺寸）。
PagedMarkHandle pagedMarkHandleAt(
  PagedMarkEdgeHandles handles,
  ui.Offset paperPoint,
  double hitRadius,
) {
  final double r = hitRadius.isFinite && hitRadius > 0
      ? hitRadius
      : kPagedMarkHandleHitPx;
  final double dStart = (paperPoint - handles.start).distance;
  final double dEnd = handles.endVisible
      ? (paperPoint - handles.end).distance
      : double.infinity;
  if (dStart > r && dEnd > r) return PagedMarkHandle.none;
  // 两个都在半径里（两点挨得近）：取更近的那个，别凭枚举顺序。
  if (dStart <= r && dEnd <= r) {
    return dStart <= dEnd ? PagedMarkHandle.start : PagedMarkHandle.end;
  }
  return dStart <= r ? PagedMarkHandle.start : PagedMarkHandle.end;
}

enum PagedMarkHandle { none, start, end }

/// 拖蓝点的结果。null = 这一下不算数，调用方据此**回弹到拖动前**。
///
/// 「不算数」有两种，都按「拒绝并回弹」处理：
///   * 落点取不出字（纯图页、空段）；
///   * 拖成了**空段**（两端落在同一个字上）。删成空壳比拒绝更糟：用户拖一下
///     本想微调边界，得到的是一页上什么都没有、还点不回来的笔记。
class PagedMarkEdgeEdit {
  const PagedMarkEdgeEdit({
    required this.rects,
    required this.text,
    required this.from,
    required this.to,
  });

  final List<ui.Rect> rects;
  final String text;
  final PagedTextHit from;
  final PagedTextHit to;
}

/// 拖 [handle] 到 [paperPoint] 之后，这条标记**在这一页这一段**应当变成什么。
///
/// 动的那一端换成落点，不动的那一端取段上记着的端点（[PagedMarkSegment.from] /
/// [PagedMarkSegment.to]）—— 从矩形反推端点会差一个字。段上没有端点记录时返回
/// null：宁可拖不动，也不把笔记悄悄改歪。
///
/// 新几何直接问 [pagedSelect]（与拖选同一条路），于是「拖到跨行」自动正确。
PagedMarkEdgeEdit? pagedMarkEdgeSelection(
  LaidOutPage page,
  PagedMark mark,
  int pageIndex,
  PagedMarkHandle handle,
  ui.Offset paperPoint, {
  List<PagedLineBox>? lines,
}) {
  if (handle == PagedMarkHandle.none) return null;
  // **优先用调用方指定的那一段**（用户 2026-11-20：「老笔迹第一段、第二段都能拖，
  // 但是之后的几段没法拖」）。
  //
  // `pagedMarkSegmentOn` 只返回**第一个** `seg.page == page` 的段。同一页有多段
  // 时（分段笔记常见），它永远返回第一段 ⟹ 拖第 2、3 段时固定端取的是第一段的
  // 端点 ⟹ 与落点不匹配 ⟹ `pagedSelect` 返回 null ⟹ 拖不动。
  //
  // `mark` 在 `_dragSeg >= 0` 时已经被裁成**只有那一段**（见 `_edgeAt` 的调用方），
  // 所以这里直接取 `mark.segments.first` 就是对的；没有裁时退回按页找。
  final PagedMarkSegment? seg = mark.segments.length == 1
      ? mark.segments.first
      : pagedMarkSegmentOn(mark, pageIndex);
  if (seg == null) {
    Log.instance.info(
      'sel',
      'EDGE-AT-NOSEG page=' +
          pageIndex.toString() +
          ' segs=' +
          mark.segments.length.toString() +
          ' segPages=' +
          mark.segments.map((PagedMarkSegment s) => s.page).toList().toString(),
    );
    return null;
  }
  final PagedTextHit? fixedFrom = seg.from;
  final PagedTextHit? fixedTo = seg.to;
  if (fixedFrom == null || fixedTo == null) {
    Log.instance.info(
      'sel',
      'EDGE-AT-NOENDS page=' +
          pageIndex.toString() +
          ' from=' +
          (fixedFrom == null ? 'null' : 'ok') +
          ' to=' +
          (fixedTo == null ? 'null' : 'ok') +
          ' rects=' +
          seg.rects.length.toString(),
    );
    return null;
  }

  final PagedTextHit? hit = pagedHitAtNearest(
    page,
    paperPoint,
    pageIndex,
    lines: lines,
  );
  if (hit == null) return null;

  // **固定端必须换成「当前页」的坐标**（用户 2026-11-20：「分段笔记任何一段
  // 都不能拖拽手柄，包括第一段」）。
  //
  // 日志实证：`EDGE-AT-NOSEL page=29` 刷屏 —— `pagedSelect` 第一行就是
  // `if (a.page != b.page) return null;`。`b` 是落点（当前页 29），而 `a` 是
  // 存档里的固定端，它的 `page` 是**重排前**的页号，两者不等，永远返回 null，
  // 手柄拖不动。
  //
  // 固定端本来就落在**这一页**（`pagedMarkSegmentOn(mark, pageIndex)` 已经
  // 保证了这一点），所以把它的 `page` 改成 `pageIndex` 是恒等变换，
  // 只修掉那个过期的页号字段。
  // **固定端要按「块内偏移」重新定位到当前排版的 item**（用户 2026-11-20：
  // 「有手柄了，但是没法拖」）。
  //
  // 日志实证：`EDGE-AT-NOSEL page=29 aPage=29 aItem=1 aOff=77 bPage=29
  // bItem=2 bOff=94 items=2` —— `bItem=2` 越界（当前页只有 2 个 item，下标 0/1）。
  //
  // `itemIndex` 是**存档时**的下标，重排后同一段可能落在不同的 item 上。
  // 只改 `page` 不改 `itemIndex` 就等于「页对了、item 错了」⟹ `pagedSelect`
  // 的越界检查直接返回 null ⟹ 拖不动。
  //
  // 重新定位用 `blockCharOffset`（块内偏移，重排不变）：在行表里找
  // `blockIndex` 相同、且 `blockCharOffset - 片段起点` 落在 `[start, end)` 的行，
  // 那一行的 `itemIndex` 就是当前排版下的正确下标。
  PagedTextHit relocate(PagedTextHit h) {
    if (h.page == pageIndex &&
        h.itemIndex >= 0 &&
        h.itemIndex < page.items.length &&
        page.items[h.itemIndex] is TextItem) {
      return h;
    }
    final int? blk = h.blockIndex;
    final int? bo = h.blockCharOffset;
    // **块内偏移必须跟块内偏移比。** 早先拿 `bo`（块内）去比 `b.start`（item 内）
    // 再 `bo - b.start`，单位不同 ⟹ 解到错字（real-fogg p8 实证：bo=107 撞上
    // item 内 [93,124) 那行 → 算出 14，看着「对」其实纯属巧合）。
    // 只有行表带了 blockStart/blockEnd 才走这条；没有就退回下面原样兜底。
    if (blk != null && bo != null) {
      for (final PagedLineBox b in pagedLines(page)) {
        if (b.blockIndex != blk) continue;
        final int? bs = b.blockStart;
        final int? be = b.blockEnd;
        if (bs == null || be == null) continue;
        if (bo < bs || bo > be) continue;
        return PagedTextHit(
          page: pageIndex,
          itemIndex: b.itemIndex,
          charOffset: b.start + (bo - bs),
          blockIndex: h.blockIndex,
          chapterIndex: h.chapterIndex,
          blockCharOffset: h.blockCharOffset,
        );
      }
    }
    // 定位不出来：至少把页号改对，`itemIndex` 夹进范围（不猜具体位置）。
    return PagedTextHit(
      page: pageIndex,
      itemIndex: h.itemIndex.clamp(0, page.items.length - 1),
      charOffset: h.charOffset,
      blockIndex: h.blockIndex,
      chapterIndex: h.chapterIndex,
      blockCharOffset: h.blockCharOffset,
    );
  }

  final PagedTextHit fixedA = relocate(fixedFrom);
  final PagedTextHit fixedB = relocate(fixedTo);

  // 拖首点：新起点 = 落点、终点不动；拖末点反过来。pagedSelect 自己会把
  // 上下颠倒的一对正序化，所以「把起点拖到终点右边」不会得到负长度。
  final PagedTextHit a = handle == PagedMarkHandle.start ? hit : fixedA;
  final PagedTextHit b = handle == PagedMarkHandle.start ? fixedB : hit;

  final PagedSelection? sel = pagedSelect(page, pageIndex, a, b);
  if (sel == null) {
    Log.instance.info(
      'sel',
      'EDGE-AT-NOSEL page=' +
          pageIndex.toString() +
          ' aPage=' +
          a.page.toString() +
          ' aItem=' +
          a.itemIndex.toString() +
          ' aOff=' +
          a.charOffset.toString() +
          ' bPage=' +
          b.page.toString() +
          ' bItem=' +
          b.itemIndex.toString() +
          ' bOff=' +
          b.charOffset.toString() +
          ' items=' +
          page.items.length.toString(),
    );
    return null;
  }
  // 空段（两端同一个字）→ 拒绝，让调用方回弹。
  if (sel.rects.isEmpty || sel.text.isEmpty) {
    Log.instance.info(
      'sel',
      'EDGE-AT-EMPTY page=' +
          pageIndex.toString() +
          ' rects=' +
          sel.rects.length.toString() +
          ' textLen=' +
          sel.text.length.toString(),
    );
    return null;
  }
  return PagedMarkEdgeEdit(
    rects: sel.rects,
    text: sel.text,
    from: sel.hits.first,
    to: sel.hits.last,
  );
}

/// 把一条标记的**某一段**换成新的（其余段原样保留、顺序不变）。
///
/// 这是「拖蓝点只改这一页这一段」唯一的落地点：段表按页号替换，整条笔记的
/// text 由各段 text 重新拼起来 —— 别的页一个字都不会动。
/// 找不到 [page] 那一段时原样返回：拖一半换了页之类的竞态不该删掉笔记。
PagedMark pagedMarkWithSegment(
  PagedMark mark,
  int page,
  List<ui.Rect> rects,
  String text, {
  PagedTextHit? from,
  PagedTextHit? to,
}) {
  if (pagedMarkSegmentOn(mark, page) == null) return mark;
  // 同上：统一走 [pagedMarkWithSegments]，剪枝只在那里面写一次。
  return pagedMarkWithSegments(mark, <PagedMarkSegment>[
    for (final PagedMarkSegment seg in mark.segments)
      if (seg.page == page)
        PagedMarkSegment(
          page: seg.page,
          rects: List<ui.Rect>.unmodifiable(rects),
          text: text,
          from: from,
          to: to,
        )
      else
        seg,
  ]);
}

/// 把标记表里的 [old] 换成 [next]：**同一条**，不是新增一条。
///
/// 「编辑已有笔记」与「新建一条」在数据上的唯一差别就是这个函数 —— 长度不变、
/// 位置不变，只是那一个元素换了。所以外壳的样式 / 颜色 / 边界三个动作都走它。
///
/// [old] 不在表里时原样返回（竞态下宁可什么都不改，也不要凭空多一条）。
List<PagedMark> pagedMarksReplace(
  List<PagedMark> marks,
  PagedMark old,
  PagedMark next,
) {
  // **按 uid 找，不按引用**（用户 2026-11-20：「其他段的没法进行手柄拖拽」）。
  //
  // 画布收到的是**投影版**（`_marksOf` 把 page/rects 换成当前排版的值），
  // 而表里存的是原始版 —— 两个不同对象，`indexOf` 按引用比必然找不到 ⟹
  // 写回静默失败 ⟹ 拖手柄没反应。
  //
  // uid 是「创建时生成一次、之后永不改变」的稳定身份（见 PagedMark.uid），
  // 正是为这种「同一个逻辑对象、不同实例」的场景准备的。
  final int at = marks.indexWhere((PagedMark m) => m.uid == old.uid);
  if (at < 0) return marks;
  final List<PagedMark> out = List<PagedMark>.of(marks);
  out[at] = next;
  return out;
}

/// 只改样式

/// 生成一个新的标记身份。
///
/// 单调计数器 + 时间戳：同一进程内不会重复，跨进程也不会撞（持久化时它会被
/// 原样存下来）。用计数器而不是随机数是为了可读、可复现地排查。
int _pagedUidSeq = 0;
String pagedNewMarkUid() =>
    '${DateTime.now().microsecondsSinceEpoch}-${_pagedUidSeq++}';

/// 只改样式（工具条上的高亮 / 下划线 / 波浪）。返回新对象，不就地改 ——
/// 标记表是外壳那一份、原地追加，就地改会让「谁改的」在重画时看不出来。
PagedMark pagedMarkWithStyle(PagedMark mark, PagedMarkStyle style) => PagedMark(
  uid: mark.uid,
  segments: mark.segments,
  text: mark.text,
  style: style,
  color: mark.color,
);

/// 只改颜色（工具条下排的色块）。
PagedMark pagedMarkWithColor(PagedMark mark, ui.Color color) => PagedMark(
  uid: mark.uid,
  segments: mark.segments,
  text: mark.text,
  style: mark.style,
  color: color,
);

// ── 宽松落点 ────────────────────────────────────────────────────────────────

/// [paperPoint] 在纸张上最近的那个字 —— 与 [pagedHitTest] 的差别只有「不苛刻」。
///
/// [pagedHitTest] 要的是「你确实指在这一行字上」：纵向必须落在行分带内，横向不许
/// 越过行首左沿。那条判据属于「选中了哪几个字」，不能松；但读者点行首左面一点点
/// 空白、点行与行之间、点页边距，本意都是「从我指的这一行起」，浏览器与 PDF 都
/// 这样。于是放宽放在这一层（新函数），[pagedHitTest] 的既有语义一个字都不动。
///
/// 兜底顺序：
///   1. 先按老判据试一次 —— 命中就原样返回，宽松版不改变已经准的那些落点；
///   2. 没命中就在整页的行里挑**纵向距离最小**的那一行（行内距离记 0）；
///   3. 距离并列时取**靠前**的那一行：行距里的那一点更接近上一行的行尾，
///      与「点在行末尾空白 → 光标落在句尾」是同一种直觉。
/// 横向交给 TextPainter 并夹进这一行的字符区间：行首之前的空白因此落到该行第 0 字，
/// 行尾之后落到该行末字，一行之内仍然是「离哪个字近」。
///
/// 整页没有文字（纯图页、还没排完）时返回 null —— 这是唯一返回 null 的情形。
/// 「这一点在不在文字附近」的**唯一判据**（纵向贴行，容差 max(1, 行高)；
/// 横向在行的文字范围 [-12, +4]，纸张单位）。选择层进场（_onText）与截图层的
/// 空白判据（宿主 _epubBlankAt）共用这一条：同一语义只写一处（AGENTS §3）。
/// 返回命中的行；null = 离所有行都远 = 空白。
PagedLineBox? pagedNearTextLine(
  List<PagedLineBox> lines,
  ui.Offset paperPoint,
) {
  // **两维选最近行**（用户 2026-11-08：「列表的文本选中依旧只能选中第一列」）。
  //
  // 以前只按纵向距离挑最近行，挑完再判横向 —— 表格里同一 y 上并排着 8 个
  // 格子，纵向距离全是 0，第一个（最左列）永远胜出；而它的横向范围又不含
  // 右边那些点，于是直接 return null ⟹ 起点建不起来 ⟹ 只有第一列能选。
  //
  // 现在：纵向距离在容差内的行里，按**横向距离**挑最近的那一个。
  double bestDy = double.infinity;
  double bestDx = double.infinity;
  double lineHeight = 0;
  PagedLineBox? nearest;
  for (final PagedLineBox l in lines) {
    final double dy = paperPoint.dy < l.box.top
        ? l.box.top - paperPoint.dy
        : (paperPoint.dy > l.box.bottom ? paperPoint.dy - l.box.bottom : 0.0);
    final double dx = paperPoint.dx < l.box.left
        ? l.box.left - paperPoint.dx
        : (paperPoint.dx > l.box.right ? paperPoint.dx - l.box.right : 0.0);
    // 纵向优先（差 1pt 以上就换行），纵向并列时比横向。
    if (dy < bestDy - 1.0) {
      bestDy = dy;
      bestDx = dx;
      lineHeight = l.box.height;
      nearest = l;
    } else if (dy <= bestDy + 1.0 && dx < bestDx - 1e-9) {
      bestDx = dx;
      lineHeight = l.box.height;
      nearest = l;
    }
  }
  if (nearest == null || bestDy > math.max(1.0, lineHeight)) return null;
  // 横向容差：行首左 12 / 行尾右 4（与 pagedTextZone 同一口径）。
  final ui.Rect b = nearest.box;
  if (paperPoint.dx < b.left - 12 || paperPoint.dx > b.right + 4) return null;
  return nearest;
}

PagedTextHit? pagedHitAtNearest(
  LaidOutPage page,
  ui.Offset paperPoint,
  int pageIndex, {
  List<PagedLineBox>? lines,
}) {
  final PagedTextHit? strict = pagedHitTest(page, paperPoint, pageIndex);
  if (strict != null) return strict;

  final List<PagedLineBox> table = lines ?? pagedLines(page);
  if (table.isEmpty) return null;

  // 先按**纵向**找最近的行，再在「同一纵向距离」的行里按**横向**挑最近的那一列。
  //
  // 为什么必须两维：表格里同一 y 上并排着好几列，只按纵向算的话它们的距离
  // 完全相等，`d < bestDy` 严格小于 ⟹ 先遇到的（最左列）永远胜出 —— 用户报的
  // 「只能从第一列的元素选」（2026-11-08 第 3 点）正是这个。
  PagedLineBox best = table.first;
  double bestDy = double.infinity;
  double bestDx = double.infinity;
  for (final PagedLineBox line in table) {
    final double dy = paperPoint.dy < line.box.top
        ? line.box.top - paperPoint.dy
        : (paperPoint.dy > line.box.bottom
              ? paperPoint.dy - line.box.bottom
              : 0.0);
    // 横向距离：点在这一行左右范围之外才算，范围内算 0。
    final double dx = paperPoint.dx < line.box.left
        ? line.box.left - paperPoint.dx
        : (paperPoint.dx > line.box.right
              ? paperPoint.dx - line.box.right
              : 0.0);
    // 纵向优先（差 1pt 以上就换行），纵向并列时比横向。
    if (dy < bestDy - 1.0) {
      bestDy = dy;
      bestDx = dx;
      best = line;
    } else if (dy <= bestDy + 1.0 && dx < bestDx - 1e-9) {
      bestDy = dy < bestDy ? dy : bestDy;
      bestDx = dx;
      best = line;
    }
  }

  final PageItem item = page.items[best.itemIndex];
  if (item is! TextItem) return null;
  TextPaintFragment? piece;
  for (final TextPaintFragment f in item.paintFragments) {
    if (best.start >= f.start && best.start < f.end) {
      piece = f;
      break;
    }
  }
  piece ??= item.paintFragments.last;
  final ui.Offset shift = ui.Offset(
    item.x + piece.dx + page.contentOrigin.dx,
    item.y + piece.dy + page.contentOrigin.dy,
  );
  // 纵向夹进这一行的分带：点落在行外时，问 TextPainter 的那一点必须在行内，
  // 否则它会按自己那一行的规则答出邻近行的位置。
  final double midY = (best.box.top + best.box.bottom) / 2;
  final double bandY = best.box.bottom - best.box.top > 0.002
      ? paperPoint.dy.clamp(best.box.top + 0.001, best.box.bottom - 0.001)
      : midY;
  final ui.Offset local = ui.Offset(paperPoint.dx - shift.dx, bandY - shift.dy);
  final int asked =
      piece.painter.getPositionForOffset(local).offset + piece.start;
  final int offset = asked.clamp(best.start, best.end);
  return PagedTextHit(
    page: pageIndex,
    itemIndex: best.itemIndex,
    charOffset: offset,
    blockIndex: item.blockIndex,
    blockCharOffset: item.blockCharOffset == null
        ? null
        : item.blockCharOffset! + offset,
  );
}

// ── 坐标换算（纯函数，测试直接喂数）──────────────────────────────────────────

/// 纸张上的一个点 → 舞台坐标。
///
/// [paperOnStage] 是这张纸在舞台上占的矩形，[scale] 是它的显示倍率
/// （纸张坐标 × 倍率 = 纸的显示像素）。两者都由外壳实测后传进来 —— 这里不做
/// 任何「猜」，猜错就是整条选区偏一个页边距。
ui.Offset pagedPaperToStage(
  ui.Offset paperPoint,
  ui.Rect paperOnStage,
  double scale,
) {
  final double k = pagedSafeScale(scale);
  return ui.Offset(
    paperOnStage.left + paperPoint.dx * k,
    paperOnStage.top + paperPoint.dy * k,
  );
}

/// 纸张坐标的一串矩形 → 舞台坐标。逐条换算，不合并（合并会圈住无关的字）。
List<ui.Rect> pagedPaperRectsToStage(
  List<ui.Rect> paperRects,
  ui.Rect paperOnStage,
  double scale,
) {
  final double k = pagedSafeScale(scale);
  return <ui.Rect>[
    for (final ui.Rect r in paperRects)
      ui.Rect.fromLTWH(
        paperOnStage.left + r.left * k,
        paperOnStage.top + r.top * k,
        r.width * k,
        r.height * k,
      ),
  ];
}

/// 倍率的兜底：0 / 负 / 非有限值一律当 1。
///
/// 舞台还没量出尺寸时 [scale] 可以是 0，拿它去除坐标会得到 Infinity，
/// 整个手势层就再也算不出落点。
double pagedSafeScale(double scale) =>
    (scale.isFinite && scale > 0) ? scale : 1.0;

/// 一串矩形的外接框。空表返回 [ui.Rect.zero]。
///
/// 浮窗只要右下角，但「空选区」必须能表达出来 —— 返回 null 会让调用方再写一次
/// 判空，返回 zero 至少不会有空指针。
ui.Rect pagedRectsBounds(List<ui.Rect> rects) {
  if (rects.isEmpty) return ui.Rect.zero;
  ui.Rect box = rects.first;
  for (final ui.Rect r in rects) {
    box = box.expandToInclude(r);
  }
  return box;
}

// ── 跨页拖选：把「起点页 → 终点页」拼成几段 ─────────────────────────────────

/// 一次跨页拖选要落成的那几段（纸张坐标，**按页升序**）。
///
/// 用户原话：「当我拖动鼠标进入下一个页面时候，文本选择应该跟随到下一个页面，
/// 而不是只能选择一个页面」。
///
/// [pagedSelect] 的既有语义一个字不动（它仍然只回答「同一页上两点之间」）；
/// 跨页在这里**拼**出来：
///   * 起点页：从 [from] 到该页末字；
///   * 中间页（相邻档下通常没有，连续档可能有）：整页（该页首字 → 末字）；
///   * 终点页：从该页首字到 [to]；
///   * 只画**起止之间**那几页 —— 用户从第 3 页拖到第 5 页时，第 4 页也该被选上。
///
/// [from] 与 [to] 谁在前由页号决定，不看手势方向：从右页往左拖同样成立，
/// 于是返回的段永远是页号升序（[PagedMark] 的 segments 就是这个约定）。
///
/// 起点页那一段为空（比如落点就在页末、没选出一个字）时**跳过该页**，而不是
/// 让整个跨页选区作废：用户明确地把手拖到了下一页。
List<PagedFragment> pagedCrossPageFragments(
  EpubBookSource book,
  PagedTextHit from,
  PagedTextHit to, {
  int? pageCount,
}) {
  if (from.page == to.page) {
    // 同一页不是「跨页」：交给既有的 pagedSelect 去算，这里不重复实现。
    final LaidOutPage? page = book.laidOutAt(from.page);
    if (page == null) return const <PagedFragment>[];
    final PagedSelection? sel = pagedSelect(page, from.page, from, to);
    if (sel == null || sel.rects.isEmpty) return const <PagedFragment>[];
    return <PagedFragment>[
      PagedFragment(
        page: from.page,
        rects: sel.rects,
        text: sel.text,
        from: sel.hits.first,
        to: sel.hits.last,
      ),
    ];
  }

  final PagedTextHit first = from.page < to.page ? from : to;
  final PagedTextHit last = from.page < to.page ? to : from;
  final int total = pageCount ?? book.pageCount;
  final List<PagedFragment> out = <PagedFragment>[];
  for (int p = first.page; p <= last.page; p++) {
    if (p < 0 || p >= total) continue;
    final LaidOutPage? page = book.laidOutAt(p);
    if (page == null) continue;
    final List<PagedLineBox> lines = pagedLines(page);
    if (lines.isEmpty) continue;
    final PagedLineBox head = lines.first;
    final PagedLineBox tail = lines.last;
    final PagedTextHit startHit;
    final PagedTextHit endHit;
    if (p == first.page) {
      // 起点页：从落点到页末。起点页的第一个字取落点自己（不是页首）。
      startHit = first;
      // **手工构造的端点必须带上 `blockIndex`**（用户 2026-11-20：「跨页分段
      // 选中也失败了」）。
      //
      // 日志实证：`PROJ-MISS ch=2 blk=null off=0` —— 跨页切出来的页首/页尾
      // 端点没有块下标，于是重排后 `resolveHit` 返回 null，那一段救不回来。
      //
      // `PagedLineBox` 自己就带 `blockIndex`（字段注释：「能跨重排存活」），
      // 直接抄过来即可。
      endHit = PagedTextHit(
        page: p,
        itemIndex: tail.itemIndex,
        charOffset: tail.end,
        blockIndex: tail.blockIndex,
        chapterIndex: first.chapterIndex,
      );
    } else if (p == last.page) {
      // 终点页：从页首到落点。
      startHit = PagedTextHit(
        page: p,
        itemIndex: head.itemIndex,
        charOffset: head.start,
        blockIndex: head.blockIndex,
        chapterIndex: last.chapterIndex,
      );
      endHit = last;
    } else {
      // 中间页：整页。
      startHit = PagedTextHit(
        page: p,
        itemIndex: head.itemIndex,
        charOffset: head.start,
        blockIndex: head.blockIndex,
        chapterIndex: first.chapterIndex,
      );
      endHit = PagedTextHit(
        page: p,
        itemIndex: tail.itemIndex,
        charOffset: tail.end,
        blockIndex: tail.blockIndex,
        chapterIndex: first.chapterIndex,
      );
    }
    final PagedSelection? sel = pagedSelect(page, p, startHit, endHit);
    if (sel == null || sel.rects.isEmpty || sel.text.isEmpty) continue;
    out.add(
      PagedFragment(
        page: p,
        rects: sel.rects,
        text: sel.text,
        from: sel.hits.first,
        to: sel.hits.last,
      ),
    );
  }
  return out;
}

/// 这一点落在纸上哪儿。判据的顺序是**语义**顺序，不是随手排的：
///
///   1. 蓝点 —— 它钉在选区首末、正好压在字上，先问它，否则拖蓝点会被当成选中文字；
///   2. 当前选区 —— 必须压过下一条：选区常常正盖在一条旧标记上，「按在选区里」
///      的本意是「按住我刚选的那段」，不是「切换去编辑底下那条笔记」；
///   3. 已有标记 —— 抬起之后进编辑态；
///   4. 其余 → 空白。
///
/// [scale] 是纸的显示倍率，蓝点命中半径按**屏幕像素**定（见 [kPagedMarkHandleHitPx]）。
PagedPressTarget pagedPressTarget(
  ui.Offset paperPoint, {
  required int page,
  required double scale,
  List<PagedMark> marks = const <PagedMark>[],
  List<ui.Rect> selectionRects = const <ui.Rect>[],
  PagedMark? selectedMark,
  bool checkHandles = true,
}) {
  // **蓝点判定不能只在「选中已有标记」时才做。**
  //
  // 早先这一整段被 `if (selectedMark != null)` 包着，于是刚拖出来的**惰性选区**
  // （selectedMark 为 null）上手柄形同虚设：按在蓝点上会被判成 selection（按在
  // 选区里）→ 什么都不做。用户报的「第一次选中状态处于惰性态时没法操作」
  // 就是这个。
  //
  // 两处都判，顺序仍是「蓝点优先于选区」（蓝点压在字上，先问它）：
  //   · selectedMark 非空 → 用那条标记的几何；
  //   · 否则用**当前惰性选区**（由句柄函数从 selectionRects 推出）。
  final ui.Rect? looseBounds = selectionRects.isEmpty
      ? null
      : pagedRectsBounds(selectionRects);
  final PagedMarkEdgeHandles? handles = !checkHandles
      ? null
      : (selectedMark != null
            ? pagedMarkEdgeHandles(selectedMark, page, scale)
            : pagedSelectionEdgeHandles(selectionRects, page: page, scale: scale));
  if (handles != null &&
      pagedMarkHandleAt(
            handles,
            paperPoint,
            kPagedMarkHandleHitPx / pagedSafeScale(scale),
          ) !=
          PagedMarkHandle.none) {
    return PagedPressTarget.handle;
  }
  // 蓝点之外，按在选区里也算 selection —— 但**不能只用外接框**：多行选区的
  // 外接框会把「短行右侧/左侧的空白」和「整块四周的边距」一起圈进来，于是
  // 用户点空白被判成『按在选区里』→ ignore → 惰性选区永远退不出去
  // （2026-11-06 报，日志实证连续多次 `PRESS target=selection act=ignore sel=true`）。
  //
  // 折中判据：纵向落在某一行（上下各放宽 2pt，行间缝不误伤 —— 这是当年选外接框
  // 的理由，保留），横向不出该行两端 8pt。这样『点行间/点行内』仍算选区，
  // 『点短行右边的空白/点页面边距』就真的算空白，能退出。

  // **用户裁定（2026-11-06）：判据要简单 —— 按下位置不在选区里就直接退出。**
  // 外接框那套（连短行右侧的空白、整块四周的边距都算「在选区里」）是过度设计：
  // 它把「点空白」判成 ignore，于是惰性选区永远退不出去。
  //
  // 现在只有两条，顺序即语义：
  //   1. 按在蓝点上 → handle（拖边界，见上面）；
  //   2. 按在某一行选区的矩形里 → selection（什么都不做）。
  // 行间那几像素的缝不再用外接框兜底：缝里点一下退出，正是用户要的语义。
  for (final ui.Rect r in selectionRects) {
    if (r.contains(paperPoint)) return PagedPressTarget.selection;
  }
  if (pagedMarkAt(marks, page, paperPoint) != null) {
    return PagedPressTarget.mark;
  }
  return PagedPressTarget.blank;
}

/// 一次拖选之后，攒下的片段表变成什么。
///
/// 两条语义都收在这里，因为它们是同一条判据的两面，分开写必然走样：
///   * [additive]（按下那一刻按着 Ctrl）→ **追加**，前面的片段一个不动；
///   * 否则 → **替换**：旧片段全清，只剩这一段的。
///
/// 返回新表而不就地改：外壳拿得到「变没变」这件事，测试也不必窥探私有字段。
List<PagedFragment> pagedFragmentsAfterSelection(
  List<PagedFragment> fragments,
  PagedFragment next, {
  required bool additive,
}) {
  return <PagedFragment>[if (additive) ...fragments, next];
}

/// 攒下的片段拼成的正文：按加入次序，片段之间换行。
///
/// 与「片段怎么攒」放在一起：浮窗的正文、状态行的「已选 N 处」、落成笔记时的
/// 原文都读同一个拼接规则，各写一份迟早一处多一个换行。
String pagedFragmentsText(List<PagedFragment> fragments) =>
    fragments.map((PagedFragment f) => f.text).join('\n');

// ── 选择手势层 ──────────────────────────────────────────────────────────────

/// 一张纸上的文字选择层。外壳把它作为铺满纸面的子节点塞进**纸自己的** Stack
/// （见 hybrid_main 的 pageAt），所以它的局部坐标就是纸的显示像素。
///
/// 为什么用 [RawGestureDetector] 而不是 GestureDetector：空白处的按下必须**不**
/// 进场（否则在连续流里拖着纸上下滑就会被当成选择，舞台再也拖不动）。自带的
/// 识别器一律登记进手势竞技场，拒绝不了；这里换个「按下先问一句」的识别器
/// （见 [_PaperSelectRecognizer]），落在文字上才登记，落在空白处整个手势留给
/// 祖先的 InteractiveViewer 去平移。
class PagedPaperSelectionLayer extends StatefulWidget {
  const PagedPaperSelectionLayer({
    super.key,
    required this.book,
    required this.pageIndex,
    required this.scale,
    required this.measurePaper,
    required this.selectedColor,
    this.active = true,
    this.onSelected,
    this.onTap,
    this.onPress,
    this.marks = const <PagedMark>[],
    this.pendingRects = const <ui.Rect>[],
    this.pendingEnds,
    this.pendingSegments = const <PagedMarkSegment>[],
    this.selectedMark,
    this.onMarkTap,
    this.onMarkTapAt,
    this.onMarkTapOutside,
    this.onMarkEdgeChanged,
    this.onEdgeDragStart,
    this.onEdgeDragEnd,
    this.onLazyEdgeChanged,
    this.onLazySegmentEdgeChanged,
    this.wordLongPress = false,
    this.handleColor = const ui.Color(0xFF2563EB),
    this.handlePaper,
    this.hitOnOtherPaper,
    this.onCrossPreview,
    this.onCrossSelection,
    this.pane = 0,
    this.activeSeg = -1,
    this.onGhostHandleTap,
    this.holdGate,
    this.stagePointerOwner,
    this.stagePaperId,
    this.stageColumn = 0,
    this.onEdgeAutoScroll,
    this.onDragSelectionActive,
    this.measurePaperGlobal,
  });

  /// 当前激活（真抓手所在）的段下标；其余段各画一对**假抓手**。
  ///
  /// 为什么需要：EPUB 的抓手是自绘的，[PagedMarkHandlesPainter] 只按
  /// [pagedMarkEdgeHandles] 取「本页第一段」那一对 ⟹ 多段笔记只有一段能改
  /// 边界。PDF 那边早就为每段各画了一对（并支持点中切换），这里补齐同样的能力。
  final int activeSeg;

  /// 点中假抓手（本页纸张坐标）→ 返回被点中的段下标；-1 = 没点中。
  /// [radiusPx] = 本格的命中半径（触屏 22 / 鼠标 8.5；与 [_k] 换算成纸张单位）。
  final int Function(ui.Offset paperPoint, double radiusPx)? onGhostHandleTap;

  /// 按住门槛（用户裁定 2026-11-05 二次修正）：与截图层共享同一个对象。
  ///
  /// 未上膛时空白处**也**由本层认领 —— 直接在空白拖 = 从最近一行起手选字；
  /// 按住不动走满（armed）则那一整串事件归截图层起框，本层不认领。
  final PagedHoldGate? holdGate;

  /// 所属独立 PagedScrollStage 的唯一 pointer owner。
  /// null 时保持旧行为，便于 PDF/测试以及尚未接入的路径逐步迁移。
  final PagedStagePointerOwner? stagePointerOwner;

  /// 当前纸在 owner 中的稳定身份（同一 stage 内唯一）。
  final String? stagePaperId;

  final int stageColumn;

  /// 当前指针靠近 stage 边缘时推进舞台矩阵。
  final void Function(Offset global, Duration elapsed)? onEdgeAutoScroll;
  final ValueChanged<bool>? onDragSelectionActive;

  /// 当前纸在全局屏幕坐标的矩形。未提供时从本层 RenderBox 实测。
  ///
  /// 这个矩形与 [measurePaper] 有意分开：[measurePaper] 是舞台坐标，
  /// 本回调是 global 坐标；global 指针只能减 global 矩形。
  final ui.Rect Function()? measurePaperGlobal;

  final EpubBookSource book;
  final int pageIndex;

  /// 纸的显示倍率（纸张坐标 × 它 = 局部像素）。
  final double scale;

  /// 实测「这张纸此刻在舞台上占的矩形」。做成回调而不是值：它要的是**按下那
  /// 一刻**的几何，而 build 时量到的是上一帧的（换页第一帧还没有 RenderBox）。
  final ui.Rect Function() measurePaper;

  /// 当前高亮色，用来画拖选过程中的预览。
  final ui.Color selectedColor;

  /// false = 这个工具不吃选择（拿着笔试的时候）。
  final bool active;

  /// 松手且选到了字时回调：选区（纸张坐标）、换算好的舞台矩形，以及浮窗锚点。
  ///
  /// [additive] 是「这一次拖选是追加还是替换」，由本层按下那一刻读键盘决定
  /// （见 [_PagedPaperSelectionLayerState._start]）。外壳据此决定是清掉已有片段
  /// 还是接在后面 —— 判定点放在按下那一刻，拖动途中松不松 Ctrl 都不影响这一次
  /// 手势的语义。
  final void Function(
    PagedSelection selection,
    List<ui.Rect> stageRects,
    ui.Offset anchor, {
    bool additive,
  })?
  onSelected;

  /// 在纸上**点了一下**（按下又抬起，没拖出选区）。
  ///
  /// 外壳用它做「放弃这一轮摘录」：Ctrl 攒了几段之后，点一下纸就等于把那几段
  /// 丢掉。带 Ctrl 时不回调 —— 那种点击是「准备再攒一段」，不是放弃。
  ///
  /// 点在**已有标记**上时不走这一条，改走 [onMarkTap]（这一下是「编辑它」，
  /// 不是「放弃摘录」）。
  ///
  /// **只在「按在纸面空白处」时才报**（见 [pagedPressTarget]）。松手之后选区
  /// 是惰性的、浮窗还挂在屏幕上，所以「在选区里点一下」绝不能算放弃 —— 那正是
  /// 用户报的「松手一移动浮窗就没了」。
  final void Function()? onTap;

  /// 左键在纸上**按下**的那一下（抬起之前就报）。
  ///
  /// 惰性选区的全部退出逻辑挂在这里：外壳要在这**一下**里判「谁该接管这次点击」
  /// （见 [pagedPressTarget]），而且必须让它照常落到那块区域上。放在按下而不是
  /// 抬起，是因为浮窗的 TapRegion 也是按下就回调 —— 两处的时机会对齐，不会出现
  /// 「浮窗先收、选择层随后又当它是一次点空白」这种自相矛盾。
  /// [primary] 是「这一下算不算『左键点击』」：鼠标左键、触摸、触控笔算；右键与
  /// 中键不算。外壳据此决定要不要真的改状态 —— 右键在纸上不该把惰性选区收掉。
  final void Function(
    PagedPressTarget target,
    int page, {
    required bool primary,
  })?
  onPress;

  /// 这一页上全部的标记。只用来「点在哪条上」，不在这里画它们 ——
  /// 画仍然由外壳挂的 [PagedMarkPainter] 负责，两处读的必须是同一份表。
  final List<PagedMark> marks;

  /// 当前这一轮摘录**已经攒下的**片段矩形（纸张坐标，只取这一页的）。
  ///
  /// 惰性选区的可见性靠它：松手之后外壳把片段记在自己那儿，本层的 [_preview]
  /// 画完就清掉了；没有这份数据，「松手之后选区还在」就只是浮窗还在、纸上的蓝底
  /// 却消失了。也用来判「这一下按在不在我的选区里」（见 [pagedPressTarget]）。
  final List<ui.Rect> pendingRects;

  /// 惰性选区的两个端点（首 / 末字落点）。
  ///
  /// 拖蓝点改边界时「不动的那一端」从这儿取 —— 与真正落成一条笔记之后的
  /// [PagedMarkSegment.from]/[to] 完全同义。没有它就只能从矩形反推，而反推
  /// 会差一个字（getPositionForOffset 在字的右半边答的是「这个字之后」）。
  final PagedEnds? pendingEnds;

  /// 惰性选区按片段拆开的段（顺序与宿主 `_pagedFragments` 一致）。
  ///
  /// 多段惰性选区时每段各有自己的一对抓手；拖哪段只改哪段。
  /// 空表 = 退回旧的单段 `pendingRects` 路径（PDF/旧测试）。
  final List<PagedMarkSegment> pendingSegments;

  /// 当前处于「选中态」的那条标记（外壳持有）。
  ///
  /// 本层拿它做两件事：判「按下的是不是一个蓝点」（是就整段手势归拖蓝点），
  /// 以及判「这一次点是不是还点在这条笔记上」（是就不算点了空白）。
  final PagedMark? selectedMark;

  /// 点中某条已有标记 → 外壳进入「该笔记被选中」态。
  ///
  /// 第二个参数是**点在哪一页上**。跨页标记的「当前页这一段」全靠它 ——
  /// 拆分视图里用户点的可能是非活动格那一页，拿「活动格的页号」去猜就猜错了。
  final void Function(PagedMark mark, int page)? onMarkTap;

  /// 带实际落纸坐标的标记点击（EPUB 多段：点哪一段就激活哪一段）。
  /// 优先于 [onMarkTap] 调用；未提供时退回旧的两参数回调。
  final void Function(PagedMark mark, int page, ui.Offset paperPoint)? onMarkTapAt;

  /// 点在空白纸上 → 外壳退出选中态（没有选中态时什么都不做）。
  final void Function()? onMarkTapOutside;

  /// 拖蓝点松手：这一页这一段的新矩形与新原文，以及正序化之后的两个端点。
  ///
  /// 只在真的拖出了非空的一段时回调 —— 空段由本层丢掉（回弹，不改笔记）。
  final void Function(
    PagedMark mark,
    PagedMarkHandle handle,
    List<ui.Rect> paperRects,
    String text,
    PagedTextHit from,
    PagedTextHit to,
  )?
  onMarkEdgeChanged;

  /// 两个蓝点的颜色。默认用项目里那条链接蓝；外壳可以换成主题强调色。
  final ui.Color handleColor;

  /// 手柄填充底色（暗色主题传深纸色；null = 纯白）。
  final ui.Color? handlePaper;

  /// 开始拖蓝点 / 结束拖蓝点。
  ///
  /// 外壳用它们**暂时收起浮窗**：手柄就在选区角上，浮窗怎么避让都会打架，
  /// 拖动那几秒干脆让它消失，松手再出来（用户原话：「当我继续按住小圆点的
  /// 时候，浮窗栏暂时消失，等松开小圆点就会恢复显示」）。
  final ValueChanged<PagedMarkHandle>? onEdgeDragStart;
  final VoidCallback? onEdgeDragEnd;

  /// **惰性态**拖完手柄：新边界要交给外壳去更新「还没落成笔记的那份选区」。
  ///
  /// 与 [onMarkEdgeChanged] 分开的原因：那个回调改的是**一条已有笔记**
  /// （要 PagedMark 才能定位），而惰性态根本没有笔记 —— 早先 `_finishEdge`
  /// 里 `if (mark == null) return` 把这条路直接掐断了，所以惰性态拖手柄
  /// **100% 回弹**（用户实测「稳定出现，百分百」）。
  final void Function(
    PagedMarkHandle handle,
    List<ui.Rect> paperRects,
    String text,
    PagedTextHit from,
    PagedTextHit to,
  )?
  onLazyEdgeChanged;

  /// 多段惰性选区：拖的是 [segmentIndex] 那一段（0 基，对应 pendingSegments）。
  final void Function(
    PagedMarkHandle handle,
    List<ui.Rect> paperRects,
    String text,
    PagedTextHit from,
    PagedTextHit to,
    int segmentIndex,
  )? onLazySegmentEdgeChanged;

  /// 长按正文选词（照 pdfrx 默认 longPress 分支）。宿主只在按住门槛关闭
  /// (`!_captureHoldOn`) 时打开 —— 门槛开着时长按归截图层画计时圈，不许抢。
  final bool wordLongPress;

  /// 拖到**相邻那张纸**上时，问宿主「这个舞台坐标落在哪一页、那一页的哪个字」。
  ///
  /// 用户原话：「当我拖动鼠标进入下一个页面时候，文本选择应该跟随到下一个页面，
  /// 而不是只能选择一个页面」。跨页这件事**不做在选择层里**：这一层只知道自己的
  /// 那张纸（localPosition 就是它自己的显示像素），别的纸在哪、是第几页，只有
  /// 外壳量得出来。于是契约是一条问题：给我一个舞台点，还我一个落点。
  ///
  /// 返回 null = 那个点不在任何别的纸上（页缝、舞台留白），调用方保留上一个落点。
  /// 参数 = (舞台点, **本层的格号**)。格号由这一层自己给，不靠宿主猜活动格。
  final PagedTextHit? Function(ui.Offset stagePoint, int pane, int column)?
  hitOnOtherPaper;

  /// 跨页拖动过程中的预览段（纸张坐标，每页一段，按页升序）。
  ///
  /// 用户必须**看得见**已经跨过去的那几段，否则不知道自己选到哪儿了。那些页各自
  /// 挂着一层选择层，它们不认识「别人正在拖」这件事 —— 所以由外壳记下来，再当作
  /// `pendingRects` 发给对应的那一页去画（同一个数据源，不另开一套预览）。
  final void Function(List<PagedFragment> segments)? onCrossPreview;

  /// 松手：跨页那几段（纸张坐标，按页升序）。外壳把它们并进同一批 fragments。
  ///
  /// 单独一个回调而不是塞进 [onSelected]：那一位的参数是**舞台**矩形，而这几段
  /// 属于别的纸 —— 换算要用那张纸自己的矩形与倍率，只有外壳知道。纸张坐标原样
  /// 交出去，换算在唯一知道几何的地方做一次。
  final void Function(List<PagedFragment> segments, {required bool additive})?
  onCrossSelection;

  /// 这一层属于**哪一格**（拆分视图时 0/1，非拆分恒为 0）。
  ///
  /// 跨页只允许发生在**同一格内**：拆分是「两本独立的书」，左格的字与右格的字
  /// 在书里可能离得很远，把它们并成一条摘录是错的。
  ///
  /// **必须是这一层自己的格号，不能问宿主「当前活动格」** —— 活动格跟着指针走，
  /// 指针一跨到右格，判据就变成「右格内部跨页」，等于没限制。
  final int pane;

  @override
  State<PagedPaperSelectionLayer> createState() =>
      _PagedPaperSelectionLayerState();
}

class _PagedPaperSelectionLayerState extends State<PagedPaperSelectionLayer> {
  /// 按下的那个落点。非 null = 正在拖选。
  PagedTextHit? _from;

  /// 拖选过程中的选区（纸张坐标）。松手就交给外壳，这里立刻清掉 ——
  /// 预览态只活在一次手势里，不留到下一帧。
  PagedSelection? _preview;

  /// 这一次拖选是「追加片段」还是「替换」。只有按下那一刻读一次键盘：
  /// 拖动途中松手放开 Ctrl 不该把已经开始的这一次变成替换。
  bool _additive = false;

  Timer? _edgeScrollTimer;
  ui.Offset? _lastGlobalPointer;
  DateTime? _lastEdgeTick;

  /// 按下时落在哪个蓝点上。非 none = 这一次手势是「拖蓝点改边界」，不是拖选。
  PagedMarkHandle _dragging = PagedMarkHandle.none;

  /// 这一次拖动改的是**哪一段**（−1 = 用 [_activeHandles] 的默认第一段）。
  ///
  /// 为什么要它：EPUB 的 [_activeHandles] 只按 [pagedMarkEdgeHandles] 取本页
  /// 第一段的那一对 ⟹ 多段笔记只有第一段能拖。用户要求与 PDF 一致：每一段
  /// 都有自己的抓手、都能拖。按下时若命中其它段的假抓手，就把下标记在这里，
  /// 后续 [_edgeAt] / 预览 / 落账全部按这一段算。
  int _dragSeg = -1;

  /// 拖蓝点过程中的预览矩形（纸张坐标）。画在本层的蓝点图层里。
  List<ui.Rect>? _edgePreview;

  double get _k => pagedSafeScale(widget.scale);

  LaidOutPage? get _page => widget.book.laidOutAt(widget.pageIndex);

  ui.Offset _toPaper(ui.Offset local) =>
      ui.Offset(local.dx / _k, local.dy / _k);

  /// 宽松落点：行首左侧、行间空白、页边距都算「离我最近的那一行」。
  ///
  /// 拖动过程中的落点也走这一条 —— 只放宽进场、拖回页边距又变回 null，那半段
  /// 选区就会被静默吞掉，和「太苛刻」是同一个毛病换了个地方。
  PagedTextHit? _hitAt(ui.Offset local) {
    final LaidOutPage? page = _page;
    if (page == null) return null;
    final ui.Offset paperPoint = _toPaper(local);
    // 纸面之外不算落点：调用方据此保留上一个有效落点，而不是把选区吸到纸边。
    //
    // **但要留 pdfrx 那 8 个单位的容差**（`pdf_viewer.dart:3248`/`3272` 用的是
    // `pageRect.inflate(8)`）。用户 2026-11-27：「拖到页边就没反应了」—— 早先这里
    // 是严格 `contains`，于是拖到页边距、拖过页缝、纸被拉出可视区再拖回来，
    // 选区都会瞬间断掉。pdfrx 的体感是「差一点点仍然算这一行」。
    if (!ui.Rect.fromLTWH(
      0,
      0,
      page.size.width,
      page.size.height,
    ).inflate(8).contains(paperPoint)) {
      return null;
    }
    // 分行表按页缓存（见 [_lines]）：拖动时每个 PointerMove 都要问一次落点。
    return pagedHitAtNearest(
      page,
      paperPoint,
      widget.pageIndex,
      lines: _lines(),
    );
  }

  /// 这一点算不算「在文字上」——进场与建起点共用的唯一判据。
  ///
  /// 纵向：离最近一行不超过一行高（行间空白、页边距里纵向仍贴着行的都算）。
  /// 横向：落在最近那一行的 [left - 12, right + 4] 之间。行末右侧那一小段
  /// 空白仍是「本行行尾」的直觉范围；再往右（页边距深处）就不算了 —— 点在那
  /// 里本意是平移/翻页，不是选字。
  ///
  /// 返回 null = 不在文字上；否则返回**纵向最近的那一行**（调用方拿它建起点）。
  PagedLineBox? _onText(ui.Offset local) {
    final LaidOutPage? page = _page;
    if (page == null) return null;
    final List<PagedLineBox> lines = _lines();
    if (lines.isEmpty) return null; // 整页没有文字：这一下不属于选择层。
    final ui.Offset paperPoint = _toPaper(local);
    // 纸面之外不属于这一层（那里是页缝，留给舞台）。
    if (!ui.Rect.fromLTWH(
      0,
      0,
      page.size.width,
      page.size.height,
    ).contains(paperPoint)) {
      return null;
    }
    return pagedNearTextLine(lines, paperPoint);
  }

  /// 识别器用它决定进不进场。
  ///
  /// [pagedHitAtNearest] 本身在整张纸上是永不落空的（最远也返回最近的一行），
  /// 但「进场」还多管一件事：进场的手势会赢过祖先的 InteractiveViewer，所以
  /// 到处都进场就等于把「在纸面上拖着走」整个抢掉（连续视图里就再也拖不动）。
  /// 于是判据是 [_onText]：纵向贴行**且**横向在行的文字范围附近才算进场——
  ///   * 行首左面的空白、行与行之间 → 算；
  ///   * 左右页边距深处、纸的上下留白 → 不算，留给平移。
  /// 「点页边距误进文本选中」正是因为以前这里**只判纵向**：边距里纵向仍贴着
  /// 行，于是进场了；而 [_start] 又用永不落空的 [_hitAt] 建起点，选区就这么
  /// 冒了出来。现在进场与建起点用同一条判据，这是同一个语义。
  /// 当前帧的 global -> 本纸 local 换算。
  ///
  /// pdfrx 每次 move 都用 `_globalToDocument(globalPosition)`。EPUB 也必须每次
  /// 重新取 `measurePaper()`，不能把按下时的 local 坐标缓存到拖动结束。
  ui.Rect _paperOnGlobal() {
    final ui.Rect Function()? measure = widget.measurePaperGlobal;
    if (measure != null) return measure();
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return ui.Rect.zero;
    return box.localToGlobal(ui.Offset.zero) & box.size;
  }

  ui.Offset _localFromGlobal(ui.Offset global) {
    return global - _paperOnGlobal().topLeft;
  }

  bool _claims(
    ui.Offset local,
    ui.PointerDeviceKind kind, {
    bool gesture = false,
  }) {
    if (!widget.active) return false;
    // **stage owner 先裁决**：同一独立滚动 stage 里可能有多张纸（spread /
    // continuous）。不要让每张纸各自决定自己是不是 owner；用当前帧屏幕矩形
    // 选出唯一目标。split / splitHorizontal 会各自传入独立 owner，所以两窗格
    // 仍然互不影响。
    final PagedStagePointerOwner? owner = widget.stagePointerOwner;
    final String? paperId = widget.stagePaperId;
    if (owner != null && paperId != null) {
      final RenderBox? render = context.findRenderObject() as RenderBox?;
      if (render == null || !render.hasSize) return false;
      final Offset global = render.localToGlobal(local);
      owner.updateTarget(
        PagedStagePaperHitTarget(
          id: paperId,
          page: widget.pageIndex,
          column: widget.stageColumn,
          rect: render.localToGlobal(Offset.zero) & render.size,
          measureRect: () => render.attached && render.hasSize
              ? render.localToGlobal(Offset.zero) & render.size
              : null,
        ),
      );
      final PagedStagePaperHitTarget? hit = owner.hitTest(global);
      if (hit == null || hit.id != paperId) return false;
    }
    // **截图层的抓手区优先**（把手 / 已选中框的边框 / 选中图内部）：那里拖是
    // 移动或缩放，不是选字。必须问在「在不在文字行上」之前 —— 把手常压着正文
    // 行，按文字判就会在拖柄的同时起一段选中。纯几何、同步，不依赖 holdGate
    // 的置位时序（那是按下之后才置的）。
    if (kind != ui.PointerDeviceKind.touch) {
      final RenderBox? box = context.findRenderObject() as RenderBox?;
      if (box != null &&
          box.hasSize &&
          PagedCaptureLayer.anyGripAt(box.localToGlobal(local))) {
        _blankStart = false;
        return false;
      }
    }
    // 按在蓝点上必须进场：蓝点钉在选区首末，可能正好落在行的外沿（行首左沿、
    // 行尾右侧那一小段空白），只按「离文字近不近」判会拒掉那一小块，于是
    // 按住蓝点往外拖的前几下根本没有识别器在听。
    if (_handleAt(local, radiusPx: pagedHandleHitRadiusPx(kind)) !=
        PagedMarkHandle.none) {
      return true;
    }
    // 多段惰性选区的其余抓手（假抓手）也在空白外沿：同样必须进场。
    if (widget.selectedMark == null &&
        widget.pendingSegments.isNotEmpty &&
        _pendingHandleAt(_toPaper(local), pagedHandleHitRadiusPx(kind)) !=
            null) {
      return true;
    }
    // **与光标判据同一个函数**（用户裁定：光标工形=文字、箭头=空白）：
    // 截图层的空白判据是它的反面（!pagedCursorOverText）。两者互为补集 ⟹
    // 纸内**每一点**都必有一层认领，滚动不可能在纸内发生。
    //
    // 早先用的是更宽松的 [pagedNearTextLine]（纵向容差一整行高、横向 -12/+4），
    // 与截图判据不是补集 —— 中间有缝，缝里两层都不认领，于是拖拽落到
    // Scrollable 上：用户实测的「EPUB 偶尔也能拖页滚动」。
    final bool onText = pagedTextZone(_lines(), _toPaper(local));
    if (gesture) {
      // 照抄 pdfrx 补丁后的实际输入规则：
      // · 触摸拖字 -> 让给 InteractiveViewer 平移（手柄命中已在上面放行）；
      // · 鼠标/笔只在文字带内归选字；空白归截图层或视口，不再“空白直接拖选字”。
      if (kind == ui.PointerDeviceKind.touch) return false;
      if (!onText) return false;
      _blankStart = false;
      return true;
    }
    // 点按旁听（gesture=false）：文字命中仍归本层（onTap/多击选词依赖它）。
    if (onText) {
      _blankStart = false;
      return true;
    }
    _blankStart = false;
    if (!_claimLogged) {
      _claimLogged = true;
      Log.instance.info(
        'sel',
        'CLAIM-MISS local=${local.dx.toStringAsFixed(0)},${local.dy.toStringAsFixed(0)} kind=${kind.name} armed=${widget.holdGate?.armed}',
      );
    }
    return false;
  }

  /// 这一页的分行几何。按页缓存：排版结果在换书/换字号之前是只读的，而 [_claims]
  /// 每一次按下都要问一遍（整页几十行，重建一遍要遍历所有 item 的行度量）。
  List<PagedLineBox> _lines() {
    final LaidOutPage? page = _page;
    if (page == null) return const <PagedLineBox>[];
    // 认排版结果本身而不是页号：同一页换了字号是**另一个** LaidOutPage 对象。
    if (identical(_linesFor, page) && _linesCache != null) return _linesCache!;
    final List<PagedLineBox> lines = pagedLines(page);
    _linesFor = page;
    _linesCache = lines;
    return lines;
  }

  LaidOutPage? _linesFor;
  List<PagedLineBox>? _linesCache;

  /// 按下点是不是落在「选中态那条标记」的某个蓝点上。
  ///
  /// 命中半径按**屏幕像素**定、按倍率换成纸张单位：缩小时蓝点画得也小，
  /// 但手指还是一样粗，所以半径取的是屏幕上的 10 px，不是纸上的 10 pt。
  PagedMarkHandle _handleAt(
    ui.Offset local, {
    double radiusPx = kPagedMarkHandleHitPx,
  }) {
    final PagedMarkEdgeHandles? handles = _activeHandles();
    if (handles == null) return PagedMarkHandle.none;
    final PagedMarkHandle h = pagedMarkHandleAt(
      handles,
      _toPaper(local),
      radiusPx / _k,
    );
    // **命中真手柄时把 `_dragSeg` 定到那一段的真实下标**（用户 2026-11-20：
    // 「老笔迹第一段、第二段都能拖，但是之后的几段没法拖」）。
    //
    // `_activeHandles()` 在 `_dragSeg < 0` 时用的是「本页第一段」的几何。
    // 如果不定 `_dragSeg`，`_edgeAt` 会拿整条 `src` 去 `pagedMarkSegmentOn`，
    // 而它只返回**第一个**匹配页的段 ⟹ 拖第 2、3 段时固定端取的是第一段的
    // 端点 ⟹ `pagedSelect` 返回 null ⟹ 拖不动。
    if (h != PagedMarkHandle.none && _dragSeg < 0) {
      final PagedMark? m = widget.selectedMark;
      if (m != null) {
        // 用**同一取段判据**（`_activeHandles` 也是它）：命中哪一对，_dragSeg
        // 就是哪一段；写回走 `_pagedSelectedSeg` 才不会再改错段。
        final int segIdx = pagedActiveSegmentOnPage(
          m,
          widget.pageIndex,
          widget.activeSeg,
        );
        for (int i = 0; i < m.segments.length; i++) {
          if (i == segIdx) {
            _dragSeg = i;
            // **必须同时通知外壳把「当前段」切到这一段**（用户 2026-11-20：
            // 「我一拖把整个笔记都给弄坏了，变成一条了」）。
            //
            // `_dragSeg` 只影响**几何计算**（`_edgeAt` 用它裁出单段）。
            // 写回走的是外壳的 `_pagedSelectedSeg` —— 那个不跟着变的话，
            // 拖第 3 段却按第 1 段写回 ⟹ 改错段 ⟹ 高亮和文字对不上、
            // 多段被并成一条。
            //
            // 用 `onGhostHandleTap` 通知外壳切段 —— 它把 `segIndex` 存进
            // `_pagedSelectedSeg`（内部已换算成源下标）。
            //
            // 注意：它内部会 `setState`（重算浮窗锚点）。在 `_onDown` 里
            // 触发一次重建是安全的 —— 手势识别器已经接受了这次按下，
            // 重建不会打断它（与 `_selectPagedMark` 同一条路）。
            widget.onGhostHandleTap?.call(
              _toPaper(local),
              pagedHandleHitRadiusPx(_downKind),
            );
            break;
          }
        }
      }
    }
    return h;
  }

  /// 当下该用哪一对蓝点。
  ///
  /// **两种状态都要给**（早先只认 selectedMark，于是惰性选区上手柄完全没用：
  /// 用户报的「第一次选中状态处于惰性态时没法操作」）：
  ///   · 选中一条已有笔记（[PagedPaperSelectionLayer.selectedMark] 非空）→
  ///     用那条标记的几何；
  ///   · 刚拖出来、还没落成笔记的**惰性选区**（pendingRects 非空）→
  ///     用当前选区的几何。
  ///
  /// 两者互斥：外壳在两者之间切换时会把另一个清空（见 _onPagedSelection /
  /// _selectPagedMark），所以这里不会同时命中。
  /// 任意一段的抓手命中（**只给光标用**）。
  ///
  /// [_handleAt] 只问 `_activeHandles()`（本页第一段），因为拖动要知道是哪一段；
  /// 而 hover 只需要「这里能不能拖」这个是非题 —— 其它段的假抓手也该变成抓取
  /// 光标，否则用户看不出那里可拖（用户报的「手柄没有光标变化」）。
  PagedMarkHandle _anyHandleAt(ui.Offset local) {
    final PagedMarkHandle first = _handleAt(local);
    if (first != PagedMarkHandle.none) {
      _hoverSeg = -1;
      _hoverOnReal = true;
      return first;
    }
    _hoverOnReal = false;
    final PagedMark? mark = widget.selectedMark;
    if (mark == null) {
      if (widget.pendingSegments.isEmpty) return PagedMarkHandle.none;
      final hit = _pendingHandleAt(_toPaper(local), kPagedMarkHandleHitPx);
      _hoverSeg = hit?.seg ?? -1;
      _hoverOnReal = hit != null && hit.seg == _pendingActiveSeg();
      return hit?.handle ?? PagedMarkHandle.none;
    }
    final ui.Offset paper = _toPaper(local);
    final double r = kPagedMarkHandleHitPx / _k;
    for (int i = 0; i < mark.segments.length; i++) {
      // **`widget.activeSeg` 已经是投影下标**（外壳传之前换算过），
      // 这里的 `i` 也是投影下标 —— 两者同口径，可以直接比。
      if (i == widget.activeSeg) continue;
      final PagedMarkSegment seg = mark.segments[i];
      if (seg.page != widget.pageIndex || seg.rects.isEmpty) continue;
      final PagedMarkEdgeHandles? hs = pagedSelectionEdgeHandles(
        seg.rects,
        page: widget.pageIndex,
        scale: _k,
      );
      if (hs == null) continue;
      final PagedMarkHandle hh = pagedMarkHandleAt(hs, paper, r);
      if (hh != PagedMarkHandle.none) {
        _hoverSeg = i;
        return hh;
      }
    }
    _hoverSeg = -1;
    return PagedMarkHandle.none;
  }

  PagedMarkEdgeHandles? _activeHandles() {
    final PagedMark? mark = widget.selectedMark;
    if (mark != null) {
      // **正在拖哪一段就用哪一段的几何。**
      //
      // 默认（_dragSeg < 0）仍是「本页第一段」，与原行为一致；
      // 从假抓手起手时才切到那一段。
      if (_dragSeg >= 0 && _dragSeg < mark.segments.length) {
        final PagedMarkSegment seg = mark.segments[_dragSeg];
        if (seg.page == widget.pageIndex) {
          return pagedSelectionEdgeHandles(
            seg.rects,
            page: widget.pageIndex,
            scale: _k,
          );
        }
      }
      // **真手柄画的是 `activeSeg`（若在本页），命中问的必须是同一段。**
      // 早先这里只问「本页第一段」：多段同页、选中的不是第一段时，选中段的
      // 真手柄悬停命不中 → 光标掉回工字形（用户 2026-12-18）。
      final int segIdx = pagedActiveSegmentOnPage(
        mark,
        widget.pageIndex,
        widget.activeSeg,
      );
      if (segIdx < 0) return null;
      return pagedSelectionEdgeHandles(
        mark.segments[segIdx].rects,
        page: widget.pageIndex,
        scale: _k,
      );
    }
    if (widget.pendingSegments.isNotEmpty) {
      final int li = _pendingActiveSeg();
      if (li < 0) return null;
      final PagedMarkSegment seg = widget.pendingSegments[li];
      if (seg.page != widget.pageIndex || seg.rects.isEmpty) return null;
      return pagedSelectionEdgeHandles(
        seg.rects,
        page: widget.pageIndex,
        scale: _k,
      );
    }
    if (_selectionRects.isEmpty) return null;
    return pagedSelectionEdgeHandles(
      _selectionRects,
      page: widget.pageIndex,
      scale: _k,
    );
  }

  /// 跨页拖动攒下的那几段（**别的纸**上的，纸张坐标，按页升序）。
  ///
  /// 只活一次手势：松手交给外壳、取消就丢。它们不属于本层这张纸，所以既不能用
  /// [_preview] 表示，也不能画在本层 —— 预览靠 [_emitCrossPreview] 发给外壳，
  /// 由各自那张纸去画。
  List<PagedFragment> _cross = const <PagedFragment>[];

  /// 把当前跨页那几段报给外壳去画 / 去存。空表也要报一次（清掉上一帧的预览）。
  void _emitCrossPreview() => widget.onCrossPreview?.call(_cross);

  void _start(ui.Offset local) {
    _cancelWordLongPress();
    // 拖蓝点优先于拖选：蓝点就在字上面，先问它。
    //
    // 先拿**按下那一刻**的位置问（Listener 记的 _downAt）：识别器接受拖动时
    // 指针已经离按下点一个 kTouchSlop（约 18 px）了，用那个位置去问蓝点会落空
    // ——「按住蓝点往外拖，头 18 px 白丢」就是这么来的。
    final ui.Offset origin = _downAt ?? local;
    _edgeAnchor = ui.Offset.zero;
    final double hitPx = pagedHandleHitRadiusPx(_downKind);
    PagedMarkHandle handle = _handleAt(origin, radiusPx: hitPx);
    if (handle == PagedMarkHandle.none) {
      handle = _handleAt(local, radiusPx: hitPx);
    }
    // **其它段的假抓手：同样能起手拖。**
    //
    // [_handleAt] 只问 `_activeHandles()`（本页第一段）。多段笔记的其余段
    // 各有一对假抓手，这里逐段问一遍；命中就把 [_dragSeg] 定到那一段，
    // 并通知外壳把它切成激活段（真抓手随之换过去）。
    if (handle == PagedMarkHandle.none) {
      final PagedMark? sel = widget.selectedMark;
      if (sel == null && widget.pendingSegments.isNotEmpty) {
        final hit = _pendingHandleAt(_toPaper(origin), hitPx) ??
            _pendingHandleAt(_toPaper(local), hitPx);
        if (hit != null) {
          _dragSeg = hit.seg;
          handle = hit.handle;
        }
      }
      final PagedMark? m = sel;
      if (handle == PagedMarkHandle.none && m != null) {
        for (int i = 0; i < m.segments.length; i++) {
          // **只跳过正在拖的那一段**（用户 2026-11-20：「分段笔记的后面几段
          // 不能拖拽」）。
          //
          // 早先还跳过 `widget.activeSeg` —— 但那是**源下标**（外壳的
          // `_pagedSelectedSeg`），而这里的 `i` 是**投影下标**。跨页拆段后两者
          // 不相等，于是跳错了段：本该能拖的那一段被跳过，拖不动。
          //
          // 真手柄那一段已经由上面的 `_handleAt` 先问过了，这里不必再跳。
          if (i == _dragSeg) continue;
          final PagedMarkSegment seg = m.segments[i];
          if (seg.page != widget.pageIndex || seg.rects.isEmpty) continue;
          final PagedMarkEdgeHandles? hs = pagedSelectionEdgeHandles(
            seg.rects,
            page: widget.pageIndex,
            scale: _k,
          );
          if (hs == null) continue;
          final PagedMarkHandle h = pagedMarkHandleAt(
            hs,
            _toPaper(origin),
            hitPx / _k,
          );
          if (h == PagedMarkHandle.none) continue;
          _dragSeg = i;
          handle = h;
          widget.onGhostHandleTap?.call(_toPaper(origin), hitPx);
          break;
        }
      }
    }
    if (handle != PagedMarkHandle.none) {
      _dragging = handle;
      // **拖动起点补偿**（与 PDF 假手柄的 `_pdfGhostDragAnchor` 对齐）：
      // 手柄圆心在选区端点外 8px（gap），直接拿指针纸坐标 `pagedHitAtNearest`
      // 会落进「下一行/上一行」的带内 ⟹ 一按手柄（还没动）就把选区扩到相邻行
      //（用户报的「EPUB 手柄选中后会直接选中下一行」）。按下时记下从手柄圆心
      // 回到端点矩形角的偏移，拖动期间统一加到落点：不动 = 选区不变，动了
      // 才按指针位移改边界。
      // **落点要往选区里收 0.5~1px，不能正好落在矩形角上**：
      // `pagedHitTest` 选行用 `dy < line.bottom`（严格小于）—— 落点正好等于
      // 行底会被判到**下一行**（一按手柄就选到下一行，用户 2026-12-18 实测）；
      // 落在行尾右沿的等号也容易让 TextPainter 给出越界 offset。
      // 所以横/纵都从手柄圆心先回到端点矩形角，再往里收一点。
      final double gap = kPagedMarkHandleGapPx / _k;
      final double inX = 0.5 / _k;
      final double inY = 1.0 / _k;
      // 起点：往选区里收 (right+0.5px 也安全)；终点：纵向往里收 1px（避开
      // `dy < line.bottom` 的等号），横向反而停在右沿外 0.5px —— `pagedHitTest`
      // 对「行尾之后」有专门的换行符回退（tailEnd），正好给出不含 \n 的终点；
      // 停在右沿上或里侧则依赖 TextPainter 在边界点的取整，行尾会飘。
      _edgeAnchor = handle == PagedMarkHandle.start
          ? ui.Offset(gap + inX, gap + inY)
          : ui.Offset(-(gap - inX), -(gap + inY));
      _lastEdgeEdit = null;
      setState(() => _edgePreview = null);
      Log.instance.info(
        'sel',
        'EDGE-START handle=$handle lazy=${widget.selectedMark == null} '
            'lines=${_lines().length} rects=${_selectionRects.length}',
      );
      // 让 MouseRegion 立刻按 [_dragging] 换光标（抓取态）。不 setState 的话
      // 光标要等下一次悬停事件才变，拖动头几帧还是手掌。
      setState(() {});
      // 通知外壳：拖动期间把浮窗收起来（见 [onEdgeDragStart]）。
      widget.onEdgeDragStart?.call(handle);
      return;
    }
    // **落点必须按「按下那一刻」算，不能按「识别器接受拖动时」算。**
    //
    // 两者差了手势的滑动阈值（约 18px）。从**右页往左拖**时，那 18px 已经足够
    // 把起点推出纸的左边缘（中缝就在旁边），于是 _hitAt 返回 null、_from 建不
    // 起来，整个手势被判成无效 —— 用户报的「从右页往左拖，被看成无效操作」。
    //
    // 这不分左右：按着（比如向下跨页、从左页往右拖）只是碰巧离纸边还远、没被
    // 那 18px 推出去而已。统一改用 [origin]（按下点），两个方向就只剩一条判据，
    // 也不用再为左右各写一支。
    //
    // 先试 origin 再退回 local：按住页边距、拖进正文起步的用法仍然成立。
    //
    // 但「页边距深处」不算：那里不在文字上（[_onText] 为 null），起点不该
    // 建立 —— 用户报的「点行末右侧版心空白 / 左右页边距，从最近一行起手拖出
    // 怪选区」。判据与 [_claims] 是同一条：进场了才轮得到这里，这里再用同一条
    // 判据筛起点，两边不可能一个放行一个拦截。
    final bool onText = _onText(origin) != null || _onText(local) != null;
    // 空白起手（[_blankStart]，见 [_claims]）：照样从最近一行建起点 —— 这正是
    // 「空白直接拖 = 选字」的实现；点一下不会走到这里（手势被截图层赢走）。
    final bool textish = onText || _blankStart;
    // 空白起手就是「拖 = 选字」赢了：截图层那一侧的按住表立刻收摊，圈不许再长
    // （用户裁定 2026-11-05 三次修正）。
    if (_blankStart) widget.holdGate?.takenByOther();
    final PagedTextHit? hit = textish
        ? (_hitAt(origin) ?? _hitAt(local))
        : null;
    // 探针：落点换算的中间值（排查「hit 恒为 0:0」这类偏移问题）。
    if (hit != null) {
      final ui.Offset pp = _toPaper(origin);
      Log.instance.info(
        'sel',
        'HITPROBE paper=${pp.dx.toStringAsFixed(1)},'
            '${pp.dy.toStringAsFixed(1)} k=$_k '
            'pageSize=${_page?.size.width.toStringAsFixed(0)}x'
            '${_page?.size.height.toStringAsFixed(0)} '
            'lines=${_lines().length} '
            'firstLine=${_lines().isEmpty ? "-" : _lines().first.box.top.toStringAsFixed(1)}..${_lines().isEmpty ? "-" : _lines().first.box.bottom.toStringAsFixed(1)} '
            'lastLine=${_lines().isEmpty ? "-" : _lines().last.box.top.toStringAsFixed(1)}..${_lines().isEmpty ? "-" : _lines().last.box.bottom.toStringAsFixed(1)}',
      );
    }
    Log.instance.info(
      'sel',
      'START page=${widget.pageIndex} '
          'origin=${origin.dx.toStringAsFixed(1)},${origin.dy.toStringAsFixed(1)} '
          'local=${local.dx.toStringAsFixed(1)},${local.dy.toStringAsFixed(1)} '
          'onText=$onText blank=$_blankStart '
          'hit=${hit == null ? "null" : "${hit.page}:${hit.charOffset}"} '
          'active=${widget.active}',
    );
    if (hit == null) return;
    _additive = HardwareKeyboard.instance.isControlPressed;
    setState(() {
      _from = hit;
      widget.onDragSelectionActive?.call(true);
      _preview = null;
    });
  }

  void _update(ui.Offset local) {
    final ui.Offset global = local + _paperOnGlobal().topLeft;
    if (_dragging != PagedMarkHandle.none) {
      _updateEdge(local);
      return;
    }
    final PagedTextHit? from = _from;
    final LaidOutPage? page = _page;
    if (from == null || page == null) return;
    // **先问「这一点落在哪张纸上」，再问「本页第几个字」。**
    //
    // 顺序反了就会出这个毛病（用户报的「跨页选中左右都失效」）：
    //   _hitAt(local) 只判「落点是否在本纸矩形内」，不判「是否真的压在字上」；
    //   于是从右页往左拖时，只要指针还压在本纸矩形里就开始「同页选区」，
    //   而那个选区边界一旦抛出纸边，用户看到的就是「选中不跟随 / 整段没反应」。
    //   把跨页判据提到前面之后，左右两个方向走的是同一条路。
    //
    // 归属判据在宿主那一侧（_pagedHitOnOtherPaper）：它只在**同一格内**按纸
    // 反查，落点不在别的纸上就返回 null，所以不会误伤同页选字。
    final PagedTextHit? onOther = widget.hitOnOtherPaper?.call(
      global,
      widget.pane,
      widget.stageColumn,
    );
    Log.instance.info(
      'sel',
      'MOVE page=${widget.pageIndex} from=${from.page} '
          'local=${local.dx.toStringAsFixed(1)},${local.dy.toStringAsFixed(1)} '
          'other=${onOther == null ? "null" : onOther.page} '
          'sameHit=${_hitAt(local) == null ? "null" : widget.pageIndex} '
          'paper=${widget.measurePaper().width.toStringAsFixed(0)}x${widget.measurePaper().height.toStringAsFixed(0)}',
    );
    if (onOther != null && onOther.page != from.page) {
      if (_updateCross(global)) {
        if (_preview != null) setState(() => _preview = null);
        return;
      }
    }
    final PagedTextHit? to = _hitAt(local);
    if (to != null) {
      // 回到本页：跨页那几段作废（手势回到了起点那张纸上）。
      if (_cross.isNotEmpty) {
        _cross = const <PagedFragment>[];
        _emitCrossPreview();
      }
      final PagedSelection? sel = pagedSelect(page, widget.pageIndex, from, to);
      setState(() => _preview = sel);

      return;
    }
    // 拖到纸外（两页之间那条缝、页边距之外）—— 可能已经进了**相邻那张纸**。
    //
    // 用户给的判据原话：「如果鼠标还在页面里，那就是文本选中在倒着选文本，就正常
    // 选中；如果鼠标跨过了页面，只按照起始位置和跨过页面鼠标判定到的文本显示
    // 高亮」。所以这一支只做后一件事，并且**必须清掉本页那份旧预览** ——
    // 不清的话，起点页上还留着跨页之前那一刻算出来的选区，它叠在跨页段上面，
    // 表现就是用户报的「高亮会短暂选中上面的区域」。
    final bool crossed = _updateCross(global);
    if (crossed && _preview != null) {
      setState(() => _preview = null);
    }
  }

  /// 拖出本页之后：问宿主落在哪张纸、算出跨页那几段。
  ///
  /// 每一页那一段都直接问 [PagedTextHit] 与 [pagedSelect]（**既有语义不动**）：
  /// 起点那一页从 [_from] 到「那一页的出入口字」，中间页整页，终点页从该页首字到
  /// 落点 —— 全是「同一页上两点之间的选区」，跨页只是把它们拼起来。
  bool _updateCross(ui.Offset global) {
    final PagedTextHit? from = _from;
    final PagedTextHit? Function(ui.Offset, int, int)? ask =
        widget.hitOnOtherPaper;
    if (from == null || ask == null) return false;
    // 当前 global 指针直接交给宿主的全局纸张几何命中；不要把舞台坐标
    // 与 global 坐标混加。_updateCross 的调用方已经保留了最后一个 global 点。
    final PagedTextHit? to = ask(global, widget.pane, widget.stageColumn);
    // 回到本页 = 不是跨页，交给正常那一支（它已经处理了倒着选）。
    if (to == null || to.page == from.page) return false;
    final List<PagedFragment> segs = pagedCrossPageFragments(
      widget.book,
      from,
      to,
      pageCount: widget.book.pageCount,
    );
    if (segs.isEmpty) return false;
    _cross = segs;
    _emitCrossPreview();
    return true;
  }

  void _finish(ui.Offset local) {
    _stopEdgeAutoScroll();
    if (_dragging != PagedMarkHandle.none) {
      _finishEdge(local);
      return;
    }
    final PagedTextHit? from = _from;
    if (from == null) return;
    _update(local);
    // 跨页：松手时把手势最后那几段交给外壳.本页那一段（[_preview]）仍然走
    // [onSelected] —— 它带着**舞台**矩形与锚点，而别的纸上的段只能给纸张坐标。
    // 两条路合并成「一批片段」由外壳去做（见 _onCrossSelection）。
    final List<PagedFragment> cross = _cross;
    if (cross.isNotEmpty) {
      _cross = const <PagedFragment>[];
      _emitCrossPreview();
      setState(() {
        _from = null;
        _preview = null;
      });
      _produced = true;
      widget.onCrossSelection?.call(cross, additive: _additive);
      return;
    }
    final PagedSelection? sel = _preview;
    // 先清预览态再回调：外壳的 setState 会把浮窗挂出来，两套矩形同时在屏幕上
    // 会叠成双份的色（一份 0.35 + 一份 0.35）。
    setState(() {
      _from = null;
      _preview = null;
    });
    if (sel == null || sel.text.isEmpty || sel.rects.isEmpty) return;
    _produced = true;
    final ui.Rect paper = widget.measurePaper();
    final List<ui.Rect> stage = pagedPaperRectsToStage(sel.rects, paper, _k);
    widget.onSelected?.call(
      sel,
      stage,
      pagedRectsBounds(stage).bottomRight,
      additive: _additive,
    );
  }

  void _updateEdgeAutoScroll(ui.Offset global) {
    _lastGlobalPointer = global;
    _lastEdgeTick ??= DateTime.now();
    final void Function(Offset global, Duration elapsed)? scroll =
        widget.onEdgeAutoScroll;
    if (scroll == null) return;
    _edgeScrollTimer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      final ui.Offset? p = _lastGlobalPointer;
      if (!mounted || p == null || _from == null) {
        _stopEdgeAutoScroll();
        return;
      }
      final DateTime now = DateTime.now();
      final Duration elapsed = now.difference(_lastEdgeTick ?? now);
      _lastEdgeTick = now;
      if (elapsed <= Duration.zero) return;
      scroll(p, elapsed);
      // Transform 在本帧更新之后，再按当前纸张几何走同一个选区更新入口。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _from == null || _lastGlobalPointer != p) return;
        _update(_localFromGlobal(p));
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  void _stopEdgeAutoScroll() {
    if (_from != null) widget.onDragSelectionActive?.call(false);
    _edgeScrollTimer?.cancel();
    _edgeScrollTimer = null;
    _lastGlobalPointer = null;
    _lastEdgeTick = null;
  }

  @override
  void didUpdateWidget(covariant PagedPaperSelectionLayer oldWidget) {
    final bool ownerChanged =
        oldWidget.stagePointerOwner != widget.stagePointerOwner;
    final bool paperChanged = oldWidget.stagePaperId != widget.stagePaperId;
    if (ownerChanged || paperChanged) {
      final PagedStagePointerOwner? oldOwner = oldWidget.stagePointerOwner;
      final String? oldPaperId = oldWidget.stagePaperId;
      if (oldOwner != null && oldPaperId != null) {
        oldOwner.removeTarget(oldPaperId);
      }
    }
    super.didUpdateWidget(oldWidget);
  }

  @override
  void dispose() {
    final PagedStagePointerOwner? owner = widget.stagePointerOwner;
    final String? paperId = widget.stagePaperId;
    if (owner != null && paperId != null) owner.removeTarget(paperId);
    _stopEdgeAutoScroll();
    _cancelWordLongPress();
    super.dispose();
  }

  void _cancel() {
    _cancelWordLongPress();
    _stopEdgeAutoScroll();
    if (_dragging != PagedMarkHandle.none) {
      _cancelEdge();
      return;
    }
    if (_from == null && _preview == null && _cross.isEmpty) return;
    if (_cross.isNotEmpty) {
      _cross = const <PagedFragment>[];
      _emitCrossPreview();
    }
    setState(() {
      _from = null;
      _preview = null;
    });
  }

  // ── 拖蓝点 ───────────────────────────────────────────────────────────────

  /// 拖蓝点过程中的落点 → 新的这一段是什么。
  ///
  /// 落点落在纸外时返回 null，调用方保留上一个预览（与拖选同一条兜底）。
  /// 这个落点还在纸面上吗。拖出纸外与「拖成空段」是两种不同的「算不出来」，
  /// 松手时的处理也不同（见 [_finishEdge]）。
  bool _onPaper(ui.Offset local) {
    final LaidOutPage? page = _page;
    if (page == null) return false;
    return ui.Rect.fromLTWH(
      0,
      0,
      page.size.width,
      page.size.height,
    ).contains(_toPaper(local));
  }

  PagedMarkEdgeEdit? _edgeAt(ui.Offset local) {
    final LaidOutPage? page = _page;
    if (page == null) return null;
    // **惰性选区也要能拖。**
    //
    // 早先这里是 `if (mark == null) return null`，于是刚拖出来、还没落成笔记
    // 的选区上手柄有光标、却拖不动 —— 用户报的「惰性态那个点有交互图标切换
    // 但是拖不了」。和 [_handleAt] 是同一个毛病，上次只改了一半。
    //
    // 惰性态没有 PagedMark，就用「当前选区 + 端点」临时拼一个：几何与端点都
    // 从 _selectionRects / _pendingEnds 取，语义与编辑一条已有笔记完全一致。
    // **拖哪一段，就只把那一段交给边界计算。**
    //
    // [pagedMarkEdgeSelection] 是按 mark 的段取 from/to 的；把整条笔记给它，
    // 拖第二段时它会拿**第一段的起点**当 _from ⟹ 松手后两段被连成一条
    // （起点是第一段的开头、终点是你拖到的地方 —— 用户报的就是这个）。
    //
    // 因此 _dragSeg >= 0 时只传那一段；否则维持原行为（整条 / 惰性选区）。
    PagedMark? mark;
    final PagedMark? src = widget.selectedMark ?? _pendingMark;
    if (src != null) {
      if (_dragSeg >= 0 && _dragSeg < src.segments.length) {
        final PagedMarkSegment seg = src.segments[_dragSeg];
        mark = PagedMark(
          uid: src.uid,
          segments: <PagedMarkSegment>[seg],
          text: seg.text ?? '',
          style: src.style,
          color: src.color,
        );
      } else {
        mark = src;
      }
    } else {
      mark = _lazyMark();
    }
    if (mark == null) return null;
    final ui.Offset paperPoint = _toPaper(local) + _edgeAnchor;
    if (!ui.Rect.fromLTWH(
      0,
      0,
      page.size.width,
      page.size.height,
    ).contains(paperPoint)) {
      return null;
    }
    return pagedMarkEdgeSelection(
      page,
      mark,
      widget.pageIndex,
      _dragging,
      paperPoint,
      lines: _lines(),
    );
  }

  /// 惰性态下由当前选区临时拼出来的一条「假笔记」（只用于算拖动落点）。
  ///
  /// 端点取 [_pendingEnds]：选区建立时 pagedSelect 给出的那一对，语义与
  /// 真正落成的笔记完全相同 —— 拖蓝点改的就是这两个端点之一。
  PagedMark? _lazyMark() {
    if (_selectionRects.isEmpty) return null;
    final PagedEnds? ends = _pendingEnds;
    return PagedMark(
      segments: <PagedMarkSegment>[
        PagedMarkSegment(
          page: widget.pageIndex,
          rects: _selectionRects,
          from: ends?.from,
          to: ends?.to,
        ),
      ],
      text: '',
      style: PagedMarkStyle.highlighter,
      color: widget.selectedColor,
    );
  }

  void _updateEdge(ui.Offset local) {
    final PagedMarkEdgeEdit? edit = _edgeAt(local);
    Log.instance.info(
      'sel',
      'EDGE-MOVE handle=$_dragging '
          'local=${local.dx.toStringAsFixed(1)},${local.dy.toStringAsFixed(1)} '
          'edit=${edit == null ? "null" : edit.rects.length}',
    );
    // 空段（两端同一个字）在这里就被挡掉：预览不闪一个空的，松手也不会改坏。
    if (edit == null) return;
    _lastEdgeEdit = edit;
    setState(() => _edgePreview = edit.rects);
  }

  void _finishEdge(ui.Offset local) {
    Log.instance.info(
      'sel',
      'EDGE-END lastEdit=${_lastEdgeEdit == null ? "null" : "ok"}',
    );
    final PagedMarkHandle handle = _dragging;
    final PagedMark? mark = widget.selectedMark;
    // 惰性多段：记下正在改的是 pendingSegments 的哪一段（_dragSeg 会被下面清空）。
    final int lazySegIndex = mark == null && widget.pendingSegments.isNotEmpty
        ? (_dragSeg >= 0 && _dragSeg < widget.pendingSegments.length
              ? _dragSeg
              : _pendingActiveSeg())
        : -1;
    // 先按松手那一下算一次：拖动途中最后一个 PointerMove 与抬起点之间可能还差
    // 几像素（用户「拖到位就松手」），不算这一次就吞掉最后一小段。
    //
    // 松手落在纸外（两页之间那条缝、纸被拖出可视区）→ 退回**最后一个合法预览**：
    // 用户已经在纸上看见那一段了，松手时手滑出纸边不该把它作废。
    // 松手落在纸内却算不出来 = 拖成了空段（两端同一个字）→ 一律回弹到拖动前，
    // 不拿中间那个预览顶上：那样「拖到同一个字」会静默变成「改成一个短一点的段」，
    // 用户以为自己删掉了，实际留下了一段更短的笔记。
    final PagedMarkEdgeEdit? edit =
        _edgeAt(local) ?? (_onPaper(local) ? null : _lastEdgeEdit);
    setState(() {
      _dragging = PagedMarkHandle.none;
      _dragSeg = -1;
      _edgePreview = null;
      _lastEdgeEdit = null;
      _edgeAnchor = ui.Offset.zero;
    });
    // 先通知外壳：拖动结束，浮窗可以回来了。
    // 放在改数据之前 —— 外壳要按**新边界**算浮窗锚点，晚一步就会拿到旧矩形。
    widget.onEdgeDragEnd?.call();
    if (handle == PagedMarkHandle.none) return;
    if (edit == null) {
      // 一次都没拖出合法落点（或拖成了空段）：什么都不改 = 回弹到拖动前。
      return;
    }
    // **惰性态走另一条出口。**
    //
    // 它没有 PagedMark 可改，但新边界同样要生效 —— 否则松手就回弹，
    // 用户看到的就是「拖了没用」（这正是「惰性态 100% 失败」的原因）。
    if (mark == null) {
      _produced = true;
      if (lazySegIndex >= 0 && widget.onLazySegmentEdgeChanged != null) {
        widget.onLazySegmentEdgeChanged!(
          handle,
          edit.rects,
          edit.text,
          edit.from,
          edit.to,
          lazySegIndex,
        );
      } else {
        widget.onLazyEdgeChanged?.call(
          handle,
          edit.rects,
          edit.text,
          edit.from,
          edit.to,
        );
      }
      return;
    }
    _produced = true;
    widget.onMarkEdgeChanged?.call(
      mark,
      handle,
      edit.rects,
      edit.text,
      edit.from,
      edit.to,
    );
  }

  void _cancelEdge() {
    // 取消（Esc / 手势被打断）也要让浮窗回来，否则它会一直消失。
    widget.onEdgeDragEnd?.call();
    setState(() {
      _dragging = PagedMarkHandle.none;
      _dragSeg = -1;
      _edgePreview = null;
      _lastEdgeEdit = null;
      _edgeAnchor = ui.Offset.zero;
    });
  }

  /// 最近一次算出来的合法边界编辑。松手那一下的兜底（见 [_finishEdge]）。
  PagedMarkEdgeEdit? _lastEdgeEdit;

  /// 这一下按下的位置（局部坐标）。只有「按下与抬起几乎同一个点、且没选出
  /// 任何字」才算点击 —— 那是用户放弃这一轮摘录的意思。
  ui.Offset? _downAt;

  /// 最近一次按下的设备类型：手柄命中半径按它取（手指 22px、鼠标 8.5px）。
  ui.PointerDeviceKind _downKind = ui.PointerDeviceKind.mouse;

  /// 拖手柄时加到落点上的补偿（手柄圆心 → 选区端点矩形角）。
  /// 没有它时一按手柄（圆心在端点外 8px，正落在下一行的带内）就会跳到下一行。
  ui.Offset _edgeAnchor = ui.Offset.zero;

  /// 这一次手势有没有真的报出过选区（[_finish] 里置位）。
  bool _produced = false;

  /// 这一次按下落在谁身上（[pagedPressTarget] 在**按下那一刻**算一次）。
  ///
  /// 记在按下那一刻而不是抬起时再算：松手之后选区是惰性的，若抬起时才发现
  /// 「哦我按在选区里」，中间这段时间已经做了一次无意义的判定；而且按下那一刻
  /// 才是「浮窗该不该收」与「这一下算不算放弃」共享的同一个瞬间。
  PagedPressTarget? _pressTarget;

  /// 这一次按下是不是左键（触摸 / 触控笔也算「主键」，与鼠标左键同一格）。
  bool _primaryButton = true;

  /// 按下那一刻是不是正处在「编辑某条已有标记」的选中态。
  ///
  /// 必须记下按下那一瞬的值：外壳在**按下**时就会退出编辑态，抬起时再读
  /// [PagedPaperSelectionLayer.selectedMark] 已经是 null 了 —— 拿它当判据，
  /// 「退出编辑态」那一下会被当成「放弃这一轮摘录」，两种语义互相误伤。
  bool _editingAtDown = false;

  /// 这一页上属于当前选区的矩形（纸坐标）。外壳只递本页那几条，这里不再筛。
  List<ui.Rect> get _selectionRects {
    if (widget.pendingRects.isNotEmpty) return widget.pendingRects;
    if (widget.pendingSegments.isEmpty) return const <ui.Rect>[];
    return <ui.Rect>[
      for (final PagedMarkSegment s in widget.pendingSegments)
        if (s.page == widget.pageIndex) ...s.rects,
    ];
  }

  /// 惰性选区的两个端点（首字 / 末字落点）。
  ///
  /// 建立选区时记下来，拖蓝点改边界时「不动的那一端」就从这里取 —— 与真正
  /// 落成一条笔记之后的行为完全一致（见 [PagedMarkSegment.from]/[to]）。
  ///
  /// 没有它的话，惰性态拖动只能从矩形反推端点，而反推会差一个字。
  PagedEnds? get _pendingEnds => widget.pendingEnds;

  /// 惰性选区按片段合成的一条假笔记（每段各自的手柄/端点）。
  PagedMark? get _pendingMark {
    final List<PagedMarkSegment> segs = widget.pendingSegments;
    if (segs.isEmpty) return null;
    return PagedMark(
      segments: segs,
      text: '',
      style: PagedMarkStyle.highlighter,
      color: widget.selectedColor,
    );
  }

  int _pendingActiveSeg() {
    final List<PagedMarkSegment> segs = widget.pendingSegments;
    if (segs.isEmpty) return -1;
    if (_dragSeg >= 0 && _dragSeg < segs.length &&
        segs[_dragSeg].page == widget.pageIndex) {
      return _dragSeg;
    }
    for (int i = 0; i < segs.length; i++) {
      if (segs[i].page == widget.pageIndex) return i;
    }
    return -1;
  }

  /// 多段惰性选区：命中哪一段的抓手（active 段优先，其余按顺序）。
  ({int seg, PagedMarkHandle handle})? _pendingHandleAt(
    ui.Offset paperPoint,
    double radiusPx,
  ) {
    final List<PagedMarkSegment> segs = widget.pendingSegments;
    if (segs.isEmpty) return null;
    final int active = _pendingActiveSeg();
    final double r = radiusPx / _k;
    for (int k = -1; k < segs.length; k++) {
      final int i = k < 0 ? active : k;
      if (i < 0 || i >= segs.length) continue;
      final PagedMarkSegment seg = segs[i];
      if (seg.page != widget.pageIndex || seg.rects.isEmpty) continue;
      final PagedMarkEdgeHandles? hs = pagedSelectionEdgeHandles(
        seg.rects,
        page: widget.pageIndex,
        scale: _k,
      );
      if (hs == null) continue;
      final PagedMarkHandle h = pagedMarkHandleAt(hs, paperPoint, r);
      if (h != PagedMarkHandle.none) return (seg: i, handle: h);
    }
    return null;
  }

  Timer? _wordLongPressTimer;
  void _cancelWordLongPress() {
    _wordLongPressTimer?.cancel();
    _wordLongPressTimer = null;
  }

  /// 按下点落在未选中的正文带上且允许长按：500ms 不动就选词（与 PDF 的
  /// `onGeneralTap(longPress) → selectWord` 同效果；移动/抬起取消）。
  void _armWordLongPress(PointerDownEvent e) {
    _cancelWordLongPress();
    if (!_primaryButton) return; // 右键长按不是选词（pdfrx GestureDetector 只认主键）
    if (!widget.wordLongPress || !widget.active) return;
    if (_pressTarget != PagedPressTarget.blank) return;
    if (!pagedTextZone(_lines(), _toPaper(e.localPosition))) return;
    final ui.Offset at = e.localPosition;
    _wordLongPressTimer = Timer(const Duration(milliseconds: 500), () {
      _wordLongPressTimer = null;
      if (!mounted || !widget.active || _downAt == null) return;
      if ((_downAt! - at).distance > kTouchSlop) return;
      Log.instance.info(
        'sel',
        'LONG-PRESS-WORD local=${at.dx.toStringAsFixed(0)},${at.dy.toStringAsFixed(0)}',
      );
      // 消费这一轮：长按不进多击节律，也不在抬起时当点空白退出选区。
      _downAt = null;
      _pressTarget = null;
      _selectWordOrParagraph(at, whole: false);
    });
  }

  void _onPointerMove(PointerMoveEvent e) {
    final ui.Offset? down = _downAt;
    if (down != null &&
        _wordLongPressTimer != null &&
        (e.localPosition - down).distance > kTouchSlop) {
      _cancelWordLongPress();
    }
  }

  void _onDown(PointerDownEvent e) {
    // 中键 = 平移页面（用户裁定 2026-11-07），这一层从头到尾不认这一支。
    //
    // **为什么必须显式挡（实测有漏，AGENTS §6 的取证）**：下面第 2457 行那条
    // _primaryButton 只管「拖选与抓手归不归我」，而 _downAt 在它**之前**就被写进
    // 去了 —— 于是 _onUp 里 `down != null` 成立，这一下中键点击照样喂
    // _countMultiClick：① 两下就成「双击选词」；② 成击那一刻还会
    // PagedCaptureLayer.dropPendings() 把蓝框收起。两条都是「中键不许碰」的清单。
    if (middlePanEvent(e)) {
      _downAt = null;
      _pressTarget = null;
      return;
    }
    _downAt = e.localPosition;
    _downKind = e.kind;
    _produced = false;
    // 这一层不吃指针（拿着笔）时不该替外壳做任何决定：那一支的点击由墨层接，
    // 浮窗的 TapRegion 自己会收。在这里报一句反而会把它的那条路堵掉。
    if (!widget.active) {
      _pressTarget = null;
      return;
    }
    _primaryButton =
        e.buttons == kPrimaryButton ||
        e.buttons == 0 ||
        e.kind == PointerDeviceKind.touch ||
        e.kind == PointerDeviceKind.stylus;
    _editingAtDown = widget.selectedMark != null;
    final ui.Offset paperDown = _toPaper(e.localPosition);
    // 多段惰性选区：点中任意一段的抓手都算 handle，不能落到空白退出选区。
    if (widget.selectedMark == null && widget.pendingSegments.isNotEmpty) {
      final hit = _pendingHandleAt(paperDown, pagedHandleHitRadiusPx(e.kind));
      if (hit != null) {
        _pressTarget = PagedPressTarget.handle;
        widget.onPress?.call(
          PagedPressTarget.handle,
          widget.pageIndex,
          primary: _primaryButton,
        );
        return;
      }
    }
    // **假抓手优先：点中「除激活段之外的那一对」⟹ 激活那一段，整段手势归拖。**
    //
    // 与 PDF 完全一致：多段笔记每一段都有自己的抓手，点哪一对就改哪一段。
    // 这一支必须排在建编辑态之前 —— 否则会先被当成「点在选区内」而什么都不做。
    final int ghostSeg =
        widget.onGhostHandleTap?.call(
          paperDown,
          pagedHandleHitRadiusPx(e.kind),
        ) ??
        -1;
    if (ghostSeg >= 0) {
      _pressTarget = PagedPressTarget.handle;
      widget.onPress?.call(
        PagedPressTarget.handle,
        widget.pageIndex,
        primary: _primaryButton,
      );
      return;
    }
    final PagedPressTarget target = pagedPressTarget(
      paperDown,
      page: widget.pageIndex,
      scale: _k,
      marks: widget.marks,
      selectionRects: _selectionRects,
      selectedMark: widget.selectedMark,
      checkHandles: !(widget.selectedMark == null &&
          widget.pendingSegments.isNotEmpty),
    );
    _pressTarget = target;
    // 报给外壳：惰性选区的退出**只**在这一个点上做决定。非主键也照报（外壳要
    // 靠它知道「这一下落在纸上、已经有人管了」，从而不去做纸外那套处理），但
    // [primary] 为假时外壳不改任何状态 —— 右键不是「左键点了别处」。
    widget.onPress?.call(target, widget.pageIndex, primary: _primaryButton);
    _armWordLongPress(e);
  }

  /// 悬停高亮蓝点。走 [MouseRegion] 的 onHover（它不进竞技场，纯粹旁听），
  /// 与「点一下」用 Listener 是同一个理由。
  /// 指针此刻是不是压在正文上（决定光标是不是工字形）。
  ///
  /// 判据用**命中测试本身**：能点到字就是正文。不在行上、在页边距里都算纸面，
  /// 光标保持默认 —— 那正是 PDF 那边的观感。
  bool _overText = false;
  bool _claimLogged = false;

  /// 悬停命中的是不是**真手柄**（活动段由本层画的那一对）。
  /// false 且 `_hoveredHandle != none` 时，命中属于假手柄（`_hoverSeg` 那段）。
  bool _hoverOnReal = false;

  /// 这一串手势是从空白起手的（claims 记的记号）：[_start] 据此允许「最近一行
  /// 起手」，否则沿用原来的「不在文字上就不建起点」。
  bool _blankStart = false;
  bool _overRect = false;

  void _onHover(PointerHoverEvent e) {
    // **抓取手形与「本层是否活跃」无关**（用户裁定 2026-11-04）：
    // 蓝框在纸上的时候，选择层往往是不活跃的（互斥/工具路由），而抓取判定
    // 必须先于那句 early return —— 否则光标永远不变（探针已证明 grabAt 为真，
    // 是这里把它丢了）。
    final bool grab0 = PagedCaptureLayer.grabAt(e.position);
    // **手柄悬停也与活跃无关**（用户 2026-12-18）：同书两格时非活动格的
    // 假手柄同样要放大 + 手形光标 —— 只看「指到哪一对」。
    final int prevSeg = _hoverSeg;
    final bool prevReal = _hoverOnReal;
    final PagedMarkHandle now = _anyHandleAt(e.localPosition);
    final bool handlesChanged =
        now != _hoveredHandle ||
        _hoverSeg != prevSeg ||
        _hoverOnReal != prevReal ||
        grab0 != _hoverGrab;
    if (!widget.active) {
      if (handlesChanged) {
        setState(() {
          _hoverGrab = grab0;
          _hoveredHandle = now;
        });
      }
      return;
    }
    // 光标判据每帧都要重算：它在正文上/页边距之间来回移动时，工字形要跟着变。
    final bool overText = _overTextAt(e.localPosition);
    // 留痕矩形上的**箭头样式**（用户裁定 2026-11-04）：压在矩形上时字面也显
    // 箭头，但只换光标**不改路由** —— 拖字上照常拖选、拖空白照常截图。不能用
    // 独立覆盖控件做：Stack 命中排他会切断下层手势（盾层方案实测被否）；
    // 只有这个本来就拥有光标注解的 MouseRegion 能安全换样式。
    final bool overRect = PagedCaptureLayer.anyRectAt(e.position);
    // **两种状态都要重算。** 早先惰性态（selectedMark == null）直接沿用旧值
    // `_hoveredHandle`，于是惰性选区上悬停永远不会进 `handle` 态 ——
    // 光标不变、高亮不粗，用户看不出那里可以拖。
    // 任意一段的抓手都算「可拖」—— 光标与高亮加粗要跟着它变。
    if (overText == _overText &&
        overRect == _overRect &&
        !handlesChanged) {
      return;
    }
    // **悬停变化留痕（只记变化，不是每帧）**：光标不对时看这条 ——
    // handle=none 而 overText=true 就是「明明在把手上却显示工字形」的直接证据。
    Log.instance.info(
      'sel',
      'HOVER handle=$now seg=$_hoverSeg real=$_hoverOnReal '
          'overText=$overText overRect=$overRect active=${widget.active} '
          'page=${widget.pageIndex} segs=${widget.selectedMark?.segments.length ?? -1} '
          'activeSeg=${widget.activeSeg}',
    );
    // 只重画本层（蓝点在一个 IgnorePointer + CustomPaint 里），代价是几次
    // drawCircle，与纸面内容无关。
    setState(() {
      _overText = overText;
      _overRect = overRect;
      _hoveredHandle = now;
      _hoverGrab = grab0;
    });
  }

  /// 纸上一个点是不是压在正文字上（决定光标要不要用工字形）。
  ///
  /// 判据照 pdfrx（`pdf_viewer.dart:1988 _hitTestForTextSelection`）：行外接框
  /// **往外扩一点点**就算正文 —— 这样字与字之间、行内小缝都算正文，光标不会
  /// 在同一个词里来回闪；离开文字区才变回箭头。
  ///
  /// **坐标要对**：`PagedLineBox.box` 已经是**纸张坐标**（pagedLines 构造时把
  /// item.x/y 与 contentOrigin 都加进去了，见 paged_selection.dart:300-315），
  /// 所以这里直接用，**不许再 shift(contentOrigin)** —— 多加一次原点会让整份
  /// 判定按页边距偏移，光标在任何位置都对不上（用户报的「判定完全是歪的」）。
  bool _overTextAt(ui.Offset local) {
    if (_page == null) return false;
    return pagedTextZone(_lines(), _toPaper(local));
  }

  PagedMarkHandle _hoveredHandle = PagedMarkHandle.none;

  /// 悬停在蓝框角点/边框上（光标换抓取手形）。
  bool _hoverGrab = false;

  /// hover 命中的是**哪一段**的抓手（−1 = 第一段 / 默认）。
  ///
  /// 抓手画笔按 mark 的段取端点加粗；只告诉它「哪一端」不告诉「哪一段」，
  /// 加粗的永远是第一段那个点（用户报的现象：拖第 N 段，闪的却是第一段端点）。
  int _hoverSeg = -1;

  /// 上一次点击的时刻与落点（多击判定用）。
  DateTime? _lastClickAt;
  ui.Offset? _lastClickAt2;
  int _clickRun = 0;

  /// 处理连击。返回 true = 这一下已经被「选词/选段」消费掉。
  ///
  /// 判据照系统惯例：**同一位置**（[kTouchSlop] 以内）且间隔 < 500ms 才算连击；
  /// 位置一变就重新计数 —— 否则在纸上连点两处会莫名其妙选中一个词。
  bool _countMultiClick(ui.Offset local) {
    final DateTime now = DateTime.now();
    final ui.Offset? last = _lastClickAt2;
    final bool sameSpot = last != null && (local - last).distance <= kTouchSlop;
    final bool inTime =
        _lastClickAt != null &&
        now.difference(_lastClickAt!) < const Duration(milliseconds: 500);
    _clickRun = (sameSpot && inTime) ? _clickRun + 1 : 1;
    _lastClickAt = now;
    _lastClickAt2 = local;
    if (_clickRun < 2) return false;
    // **这一击已经归截图层就不许清框**（用户 2026-11-10：
    // 「先选中 ⇢ 双击插入图片 后这个选中状态没了，这可能是 bug 的根源」）。
    //
    // 日志实证（01:45:39）：层内 _onUp 开第一个看图窗后 2ms，
    // 这里 dropPendings 把 _pendingSrc 清成 null ⇩ 宿主 _captureTap 读不到选中态
    // ⇩ 走「未选中」分支又开一次窗 ⇩ 两层弹窗。
    //
    // 判据：图已经被截图层认领（_anyPendingImage）⇩ 选字层不插手。
    // **与 PDF 共用同一个判据**（用户 2026-11-10：「epub 怎么做的你就怎么做，
    // 代码复用」）。只保留 PagedCaptureLayer.anyImageAt 一处：
    //   · 插入图 images/  → pickImage
    //   · 框选图 captures/ → pickRect
    // 不看选中态 —— 双击第一击时什么都还没选中，正是要拦的那一刻。
    final RenderBox? rb = context.findRenderObject() as RenderBox?;
    if (rb != null && rb.hasSize) {
      if (PagedCaptureLayer.anyImageAt(rb.localToGlobal(local))) return false;
    }
    // 成击（双/三击）：退掉第一次点击误选的蓝框（选中框/选词共存，PDF 同构）。
    if (!widget.active) return false;
    PagedCaptureLayer.dropPendings();
    // 三击（及更多）→ 整段；双击 → 一个词。
    _selectWordOrParagraph(local, whole: _clickRun >= 3);
    return true;
  }

  /// 按落点选中一个词（[whole] 为假）或一整段（[whole] 为真）。
  void _selectWordOrParagraph(ui.Offset local, {required bool whole}) {
    final LaidOutPage? page = _page;
    final PagedTextHit? hit = _hitAt(local);
    if (page == null || hit == null) return;
    // 这一 item 的整段文字：双击取词边界，三击整段。
    final String text = _itemText(page, hit.itemIndex);
    if (text.isEmpty) return;
    final (int, int)? span = whole
        ? (0, text.length)
        : (() {
            final ({int start, int end})? w = pagedWordAt(text, hit.charOffset);
            return w == null ? null : (w.start, w.end);
          })();
    if (span == null) return;
    final PagedTextHit a = PagedTextHit(
      page: hit.page,
      itemIndex: hit.itemIndex,
      charOffset: span.$1,
    );
    final PagedTextHit b = PagedTextHit(
      page: hit.page,
      itemIndex: hit.itemIndex,
      charOffset: span.$2,
    );
    final PagedSelection? sel = pagedSelect(page, widget.pageIndex, a, b);
    if (sel == null || sel.rects.isEmpty) return;
    _produced = true;
    final ui.Rect paper = widget.measurePaper();
    setState(() {
      _from = null;
      _preview = null;
    });
    widget.onSelected?.call(
      sel,
      pagedPaperRectsToStage(sel.rects, paper, _k),
      widget.measurePaper().topLeft,
    );
  }

  /// 第 [itemIndex] 个 item 的纯文本（[pagedLines] 与选区用的是同一份）。
  String _itemText(LaidOutPage page, int itemIndex) {
    if (itemIndex < 0 || itemIndex >= page.items.length) return '';
    final PageItem item = page.items[itemIndex];
    return item is TextItem ? item.text : '';
  }

  void _onUp(PointerUpEvent e) {
    _cancelWordLongPress();
    // 中键抬手：不喂多击节律、不做「放弃这一轮摘录」的判定。抬手事件的
    // buttons 是「抬起后还剩哪些键」= 0，所以问 MiddlePan 的指针记号
    // （与截图层、宿主看门同一条判据，AGENTS §3）。
    if (MiddlePan.isMiddlePointer(e.pointer)) return;
    final ui.Offset? down = _downAt;
    final PagedPressTarget? pressed = _pressTarget;
    _downAt = null;
    _pressTarget = null;

    // **多击判定必须最先做。**
    //
    // 它下面有两道闸门会打断连击计数：
    //   · `if (_produced) return` —— 双击那一下已经把 _produced 置真，第三次
    //     根本进不来（用户报的「没有三击操作」）；
    //   · `pressed == selection` —— 双击之后选区已经存在，第三次被当成「按在
    //     选区里」直接吞掉。
    // 把判定提到这两条之前，二击/三击才能连续成立。
    //
    // 判据纯按时间 + 位移；不进手势竞技场（Listener 不参与竞技）。
    if (down != null &&
        _primaryButton &&
        widget.active &&
        !HardwareKeyboard.instance.isControlPressed &&
        (e.localPosition - down).distance <= kTouchSlop) {
      // 先记多击计数（第二次起选词/选段照旧，用户确认双击在矩形上仍选词）；
      // **未成击**的第一下若压在留痕矩形上 → 交截图层「点击选中矩形」。
      if (!_countMultiClick(e.localPosition)) {
        // 未成击的第一下：留痕矩形的「点击选中」由宿主 _captureGate 统一
        // 即时派发（本层不再双链）。这里只放行选择层自己的后续语义。
      }
    }

    if (down == null || _produced) return;

    // 拿着笔（active = false）时这一层不吃选择：连「点中标记」也不该由它发起。
    if (!widget.active) return;
    // 按着 Ctrl 的那一下是「准备再攒一段」，既不是放弃也不是「去编辑底下那条」。
    if (HardwareKeyboard.instance.isControlPressed) return;
    // 抬起点离按下点太远 = 这是一次拖（只是没选出字），不是点击。
    if ((e.localPosition - down).distance > kTouchSlop) return;

    // ① 按在**本次选区里**又在这里抬起：什么都不做。惰性选区正是靠这一条活着
    //    的 —— 松手之后在蓝底上点一下，选区不该消失。
    if (pressed == PagedPressTarget.selection) return;

    final ui.Offset paperPoint = _toPaper(e.localPosition);
    final LaidOutPage? page = _page;
    final ui.Rect paper = page == null
        ? ui.Rect.zero
        : ui.Rect.fromLTWH(0, 0, page.size.width, page.size.height);
    if (page == null || !paper.contains(paperPoint)) return;

    // ② 按下那一刻就在一条标记上 → 「编辑这条笔记」。
    //    这一步**不看** [_claims]：标记都画在字上面，而 [_claims] 只管「离文字
    //    近不近」，拿它当闸门会让「点在行间空白处的标记上」点不中。
    //    判据用按下那一刻的落点（[pressed]）而不是抬起点：拖到标记上方松手
    //    的那一下是拖选收尾，不是「去编辑底下那条」。
    if (pressed == PagedPressTarget.mark) {
      final PagedMark? hit = pagedMarkAt(
        widget.marks,
        widget.pageIndex,
        paperPoint,
      );
      if (hit != null) {
        if (widget.onMarkTapAt != null) {
          widget.onMarkTapAt!(hit, widget.pageIndex, paperPoint);
        } else {
          widget.onMarkTap?.call(hit, widget.pageIndex);
        }
        return;
      }
    }

    // ③ 按在空白纸上。两种语义**互斥**，判据是「按下那一刻在不在编辑态」
    //    （[_editingAtDown]），不是此刻的 selectedMark —— 外壳在按下时已经把它
    //    退掉了：
    //      · 按下时在编辑已有标记 → 这一下只是「退出编辑态」；
    //      · 否则                → 这一下是「放弃这一轮摘录」。
    //    两者同时为真是不会发生的；两者都不判则会出现「点了没反应」。
    if (_editingAtDown) {
      // 退出选中态在按下那一刻已经做过，这里只把这一句契约补完：本层照旧
      // 报告「这一下点在了空白处」。
      widget.onMarkTapOutside?.call();
      return;
    }
    if (!_claims(e.localPosition, e.kind)) return;
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    // 多段惰性选区：合成一条带各段的假标记，供两层手柄画笔各画一段。
    final PagedMark? pendingMark = _pendingMark;
    final int lazySeg = _pendingActiveSeg();
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory<GestureRecognizer>>{
        _PaperSelectRecognizer:
            GestureRecognizerFactoryWithHandlers<_PaperSelectRecognizer>(
              () => _PaperSelectRecognizer(),
              (_PaperSelectRecognizer r) {
                r
                  ..claims = ((ui.Offset local, ui.PointerDeviceKind kind) =>
                      _claims(local, kind, gesture: true))
                  ..onStartGlobal = (ui.Offset global) {
                    _start(_localFromGlobal(global));
                  }
                  ..onUpdateGlobal = (ui.Offset global) {
                    _updateEdgeAutoScroll(global);
                    _update(_localFromGlobal(global));
                  }
                  ..onEndGlobal = (ui.Offset global) {
                    _finish(_localFromGlobal(global));
                  }
                  ..onCancelLocal = _cancel;
              },
            ),
        // 纸内空白**不再吸收拖拽**（用户裁定 2026-11-04：与 PDF 护盾一起退回）。
        // 历史：这里曾注册 `_BlankAbsorbRecognizer`（吃掉纸内空白的 pan，给选区
        // 截图+OCR 腾地方）。退掉的原因：它没有限 `supportedDevices`，手指/触控
        // 也会被吃 ⟹ 安卓与平板上「页内拖动滚动」会一起废。重做时的正确形状
        // 记在 hybrid_main.dart 的护盾注释处（只吸收 mouse + 内部转发滚轮）。
      },
      // 「点一下」用 [Listener] 而不是 TapGestureRecognizer：多一个识别器就要和
      // 拖选抢一次竞技场（实测拖选直接不进场了）。Listener 不进竞技场，只旁听。
      child: MouseRegion(
        // 光标要像 PDF 那样在正文上变成工字形。
        //
        // PDF 那条是 pdfrx 自己给的光标，EPUB 分页这条路一直没有 —— 用户报的
        // 「碰到文本时光标会变成工字形，epub 却没变」就是这个。判据与命中测试
        // 同一个（点得中字才换），不另写一套「哪里算正文」的规则。
        // 光标三态（用户要求）：
        //   · 悬停蓝点 → 手掌（可抓）；
        //   · 按住蓝点拖动 → 抓取（正在抓）；
        //   · 悬停正文 → 工字形；
        //   · 其余 → 默认箭头。
        //
        // 拖动中的判据是 [_dragging] 而不是 [_hoveredHandle]：拖动时指针已经
        // 离开蓝点中心，靠悬停会闪回手掌。
        cursor: _hoverGrab
            ? SystemMouseCursors
                  .move // 悬停蓝框角点/边框：与高亮手柄同一光标
            // （grab 在 Windows 无映射、回退 basic —— 「光标不变」的真身）
            : (_dragging != PagedMarkHandle.none
                  ? SystemMouseCursors.move
                  : (_hoveredHandle != PagedMarkHandle.none
                        ? SystemMouseCursors.move
                        : (_overText
                              ? (_overRect
                                    ? SystemMouseCursors.basic
                                    : SystemMouseCursors.text)
                              : MouseCursor.defer))),
        // 悬停只用来给蓝点加粗：它同样不进竞技场（onHover 不参与手势竞争）。
        onHover: _onHover,
        onExit: (_) {
          if (_hoveredHandle == PagedMarkHandle.none) return;
          setState(() {
            _hoveredHandle = PagedMarkHandle.none;
            _hoverSeg = -1;
            _hoverOnReal = false;
          });
        },
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onUp,
          onPointerCancel: (PointerCancelEvent _) => _cancelWordLongPress(),
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _PagedSelPreviewPainter(
                      preview: _preview,
                      pending: _selectionRects,
                      edge: _edgePreview ?? const <ui.Rect>[],
                      scale: _k,
                      color: widget.selectedColor,
                    ),
                  ),
                ),
              ),
              // **假抓手：除激活段之外的每一段各画一对**（与 PDF 同一套组件）。
              //
              // 它只画不接指针（IgnorePointer）—— 命中由按下时问
              // [onGhostHandleTap] 决定，与 PDF 的做法一致。
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: PagedMarkGhostHandlesPainter(
                      mark: widget.active
                          ? (widget.selectedMark ?? pendingMark)
                          : null,
                      page: widget.pageIndex,
                      scale: _k,
                      accent: widget.handleColor,
                      paper: widget.handlePaper,
                      activeSeg: widget.active
                          ? (widget.selectedMark != null
                                ? widget.activeSeg
                                : lazySeg)
                          : -1,
                      // 与真手柄同一条：悬停命中的那一段/那一端放大。
                      hoveredSeg: _hoverOnReal ? -1 : _hoverSeg,
                      hovered: _hoverOnReal
                          ? PagedMarkHandle.none
                          : _hoveredHandle,
                    ),
                  ),
                ),
              ),
              // 蓝点画在选择层自己这一层里：它要跟着 hover 与拖动预览走，
              // 而这两件都是本层的状态。坐标仍是纸张坐标 × 倍率，与标记同一口径。
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: PagedMarkHandlesPainter(
                      paper: widget.handlePaper,
                      // 拿着笔（active=false）时不画蓝点：那一层不吃选择，画出来
                      // 是一个拖不动的把手。
                      // **只把 hover 命中的那一段交给画笔**：它按 mark 的段取端点
                      // 加粗，给整条笔记就永远加粗第一段（用户报的现象）。
                      // **选中即有手柄**（用户 2026-11-11：从笔记栏跳过来手柄消失）。
                      // 以前只认 hover：鼠标停在笔记栏上就永远没有 _hoverMark，
                      // 于是"选中态只有高亮、没有手柄"。现在 hover 优先（靠近哪个
                      // 加粗哪个），否则退回整条选中标记（画笔自己取本页那段）。
                      // **整条标记 + 明确的段下标**（用户 2026-11-20：「那个而且的
                      // 手柄明显是后喂上去的……拖其他的手柄这个而且的手柄会闪烁」）。
                      //
                      // 早先这里喂 `_hoverMark`（只含 hover 命中的那一段）—— 鼠标一动
                      // 就换段，而假抓手层的跳过是静态的 ⟹ 手柄闪烁、有的段两边都没画。
                      //
                      // 现在两层读同一个 `activeSeg`：假抓手跳过它，这一层画它。
                      mark: widget.active
                          ? (widget.selectedMark ?? pendingMark)
                          : null,
                      segIndex: widget.active
                          ? (widget.selectedMark != null
                                ? widget.activeSeg
                                : lazySeg)
                          : -1,
                      // 新建选区也画端点：用户报的「第一次选文本时候没显示」就是
                      // 这里以前只认 selectedMark（＝点了**已有**标记）。
                      // 多段惰性态改由 pendingMark + lazySeg 画当前段；其余段由
                      // 假抓手层画，不能再喂全体 pendingRects（那会画成一对手柄）。
                      selectionRects: widget.active &&
                              widget.selectedMark == null &&
                              widget.pendingSegments.isEmpty
                          ? _selectionRects
                          : const <ui.Rect>[],
                      page: widget.pageIndex,
                      scale: _k,
                      accent: widget.handleColor,
                      // 只把「悬停落在真手柄上」传给真手柄画笔：悬停假手柄时
                      // 不应把激活段的端点点亮（由上面假手柄层放大）。
                      hovered: _hoverOnReal
                          ? _hoveredHandle
                          : PagedMarkHandle.none,
                      previewRects: _edgePreview,
                      previewHandle: _dragging,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 只在按下点命中文字时才进场的选择识别器。
///
/// 进场的手势会赢过祖先的 InteractiveViewer（深度更深的识别器先接受），这正是
/// 「拖选时不跟着平移」要的；不进场的那些手势完全不会出现在竞技场里，舞台照常
/// 拖得动。

class _PaperSelectRecognizer extends PanGestureRecognizer {
  bool _pointerCancelled = false;

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerCancelEvent) _pointerCancelled = true;
    super.handleEvent(event);
  }

  _PaperSelectRecognizer() {
    // 父类把 onStart / onUpdate / onEnd / onCancel 定义成**字段**，所以只能赋值，
    // 不能覆写同名方法。在这里一次接好，外部只管换业务回调。
    onStart = (DragStartDetails d) {
      _lastGlobal = d.globalPosition;
      onStartGlobal?.call(d.globalPosition);
    };
    onUpdate = (DragUpdateDetails d) {
      _lastGlobal = d.globalPosition;
      onUpdateGlobal?.call(d.globalPosition);
    };
    onEnd = (DragEndDetails _) {
      if (_pointerCancelled) {
        onCancelLocal?.call();
      } else {
        onEndGlobal?.call(_lastGlobal);
      }
    };
    onCancel = () => onCancelLocal?.call();
  }

  /// 这一下按下算不算选择层的。
  /// 这一下按下算不算本层的（带上设备种类：空白只有非 touch 才认领）。
  bool Function(ui.Offset local, ui.PointerDeviceKind kind)? claims;

  void Function(ui.Offset global)? onStartGlobal;
  void Function(ui.Offset global)? onUpdateGlobal;
  void Function(ui.Offset global)? onEndGlobal;
  void Function()? onCancelLocal;

  /// 拖动的最后一个落点。[DragEndDetails] 里没有 localPosition，松手那一下只能
  /// 记在这里 —— 少了它，用户「拖到位就松手」的最后一段会被吞掉。
  ui.Offset _lastGlobal = ui.Offset.zero;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    final ask = claims;
    // 不调用 super 就等于「这一下与我无关」：不登记 = 不进场 = 祖先照常接手。
    if (ask == null || !ask(event.localPosition, event.kind)) return;
    _pointerCancelled = false;
    super.addAllowedPointer(event);
  }
}

/// 选区那一层蓝底：**拖动中的预览** + **已经攒下、还没落成笔记的片段**。
///
/// 两者共用一套几何（纸张坐标 × 倍率）与同一种画法，所以合成一个画家。分成两个
/// 画家的后果是「松手」那一瞬间颜色会闪一下：预览清了、片段还没到这个图层。
///
/// 为什么片段也要在这里画：惰性选区要求松手之后纸上的蓝底仍然在。以前松手就
/// 把预览丢掉，于是「选区还在」只有浮窗还在，蓝底自己先消失了。
class _PagedSelPreviewPainter extends CustomPainter {
  _PagedSelPreviewPainter({
    required this.preview,
    required this.pending,
    this.pendingEnds,
    required this.edge,
    required this.scale,
    required this.color,
  });

  /// 拖动中的选区；null = 没在拖。
  final PagedSelection? preview;

  /// 已经攒下的片段矩形（纸坐标，本页的那些）。
  final List<ui.Rect> pending;

  /// 惰性选区的两个端点（首 / 末字落点）。拖蓝点改边界时用。
  final PagedEnds? pendingEnds;

  /// **拖动蓝点时的实时预览**（纸坐标）。
  ///
  /// 不画它就会出现「高亮只在松手后才出来」：拖动途中 `_edgePreview` 一直有值，
  /// 但画家只读 preview / pending，屏幕上看不到任何变化，用户以为没生效。
  /// 用户原话：「高亮是停止操作后才渲染出来，应该是实时渲染，跟着拖动随时都要显示」。
  final List<ui.Rect> edge;

  final double scale;
  final ui.Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // **不用**标记色：选中预览若与被选中的高亮同色，用户分不清「这是我刚拖的」
    // 与「这是已经落下的高亮」。系统级文本选中的透明蓝是所有人都会读的那套语言，
    // 直接用。
    final Paint p = Paint()..color = kPagedSelectionPreviewColor;
    void draw(List<ui.Rect> rects) {
      for (final ui.Rect r in rects) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(
              r.left * scale,
              r.top * scale,
              r.width * scale,
              r.height * scale,
            ),
            const Radius.circular(2),
          ),
          p,
        );
      }
    }

    draw(pending);
    // 拖蓝点的实时预览画在**最后**：它盖住原有的那段，用户看到的就是
    // 「这段正在被我改」，而不是「又叠了一层」。
    //
    // **必须用系统级的透明蓝，不能用 hightlight 那个色。**
    // 用户原话：「高亮跟随跟随的是当前高亮颜色，不是那个文字的透明蓝高亮」。
    // 拖动过程中如果沿用已落下的高亮色，用户分不清「这是我正在改的新边界」
    // 和「这是原来的高亮」，看起来就像高亮没变。
    if (edge.isNotEmpty) {
      // 用**原来的**透明蓝，不加深（用户：「透明蓝就沿用原来的透明蓝就可以，
      // 不要加深」）。同色但画在最后，视觉上自然盖住旧高亮。
      final Paint drag = Paint()..color = kPagedSelectionPreviewColor;
      for (final ui.Rect r in edge) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(
              r.left * scale,
              r.top * scale,
              r.width * scale,
              r.height * scale,
            ),
            const Radius.circular(2),
          ),
          drag,
        );
      }
    }
    final PagedSelection? sel = preview;
    if (sel != null) draw(sel.rects);
  }

  @override
  bool shouldRepaint(_PagedSelPreviewPainter old) =>
      !identical(old.preview, preview) ||
      !identical(old.pending, pending) ||
      !identical(old.edge, edge) ||
      old.pending.length != pending.length ||
      old.edge.length != edge.length ||
      old.scale != scale ||
      old.color != color;
}

// ── 两端的蓝点 ──────────────────────────────────────────────────────────────

/// 选区**两端**的两个蓝点。两种时候画：
///   * 刚拖出来、还没落成笔记的新选区（`selectionRects`）—— 用户报的「第一次
///     选文本时候没显示」就是这里以前没画：蓝点只挂在 `selectedMark` 上；
///   * 点了已有标记、进入编辑态的那一条（`mark`）。
///
/// 画在选择层里而不是 [PagedMarkPainter] 里：标记画笔是 IgnorePointer 的静态层
/// （一条笔记画一辈子），而蓝点要跟着 hover、跟着拖动预览实时挪位置 —— 那是本层
/// 的状态。分成两个画家还有一个好处：选中态 / 选区的变化只重画这一层，不惊动
/// 整面纸的标记。
///
/// **只画点，不画线。** 上一版在两个点之间画了一条淡线「表示它们同属一条笔记」，
/// 那条线在高亮上方压出一整条橙色横杠 —— 用户的原话是「这不正常……你这个会影响
/// 阅读」。两端各一个把手本身就说明了两端在哪，不需要连线；线一旦跨行就会压在
/// 字身上，这正是不能要的那一类装饰。
class PagedMarkHandlesPainter extends CustomPainter {
  PagedMarkHandlesPainter({
    required this.mark,
    // 默认空表：只画「编辑态那条标记」的两端。新建选区的两端由外壳传进来，
    // 老调用点（及只测编辑态的测试）不传也能跑，语义是「这一页没有新选区」。
    this.selectionRects = const <ui.Rect>[],
    required this.page,
    required this.scale,
    required this.accent,
    required this.hovered,
    required this.previewRects,
    required this.previewHandle,
    this.paper,
    this.segIndex = -1,
  });

  /// 处于编辑态的已有标记；null = 没有。
  final PagedMark? mark;

  /// 手柄填充底色（暗色主题传深纸色；null = 纯白）。
  final ui.Color? paper;

  /// 这一页上属于「当前新选区」的矩形（纸张坐标）。非空就画两端的点 ——
  /// 松手之后浮窗还在，这两个点也必须还在（惰性选区的可见证据）。
  final List<ui.Rect> selectionRects;

  final int page;
  final double scale;
  final ui.Color accent;
  final PagedMarkHandle hovered;

  /// 拖动中的预览矩形（纸张坐标）。非 null 时两个点按预览的位置画 ——
  /// 「我拖到哪儿了」必须当场看得见，否则只能靠猜。
  final List<ui.Rect>? previewRects;
  final PagedMarkHandle previewHandle;

  /// **这一对真手柄画哪一段**（投影下标，-1 = 按页取第一段）。
  ///
  /// 为什么必须有它（用户 2026-11-20：「那个而且的手柄明显是后喂上去的……
  /// 拖其他的手柄这个而且的手柄会闪烁」）：
  ///
  /// 手柄是**两层**画的 —— 假抓手层画「除激活段之外的每一段」，真手柄层画
  /// 「激活段」。两层必须指向**同一个**激活段，否则：
  ///   · 假抓手跳过 A 段；
  ///   · 真手柄按 `pagedMarkSegmentOn` 取「本页第一段」= B 段；
  ///   · 于是 A 段两边都没画（没有手柄），B 段画了两对（重叠）。
  ///
  /// 早先真手柄层靠 `_hoverMark`（hover 命中的那一段）决定画哪段 —— 鼠标一动
  /// 就换段，而假抓手层的跳过是静态的 ⟹ 手柄闪烁。
  ///
  /// 现在两层都读 `activeSeg`：假抓手跳过它，真手柄画它，合起来正好覆盖每一段。
  final int segIndex;

  /// 上一次打印过的入参签名（每帧 paint，只打变化）。
  static String _lastSig = '';

  @override
  void paint(Canvas canvas, Size size) {
    // **探针**：这一层到底有没有被执行、拿到什么（用户 2026-12-02：单页模式
    // PDF 笔记跳转后只见高亮、不见抓手）。打印的是数值/键，不是对象。
    final String sig =
        'page=$page seg=$segIndex mark=${mark?.uid ?? '-'} '
        'selRects=${selectionRects.length} prev=${previewRects?.length ?? -1} '
        'scale=${scale.toStringAsFixed(3)}';
    if (sig != _lastSig) {
      _lastSig = sig;
      Log.instance.info('handle', 'HANDLE-PAINT $sig');
    }
    final double k = pagedSafeScale(scale);
    // 优先级：拖动预览 > 新选区 > 编辑态那条标记。前两者都是「正在处理的那一段」，
    // 用户的眼睛在那里；三者不会同时有意义。
    final List<ui.Rect>? preview = previewRects;
    final List<ui.Rect>? rects = (preview != null && preview.isNotEmpty)
        ? preview
        : (selectionRects.isNotEmpty ? selectionRects : null);
    final PagedMarkEdgeHandles? h;
    if (rects != null) {
      h = pagedSelectionEdgeHandles(rects, page: page, scale: k);
    } else {
      final PagedMark? m = mark;
      // **按 `segIndex` 取段**，不按「本页第一段」。
      // 假抓手层跳过 `segIndex`，这一层画 `segIndex` —— 两层互补，不重不漏。
      PagedMarkSegment? seg;
      if (m != null && segIndex >= 0 && segIndex < m.segments.length) {
        seg = m.segments[segIndex];
        if (seg.page != page) seg = null;
      }
      seg ??= (m == null ? null : pagedMarkSegmentOn(m, page));
      h = (seg == null || seg.rects.isEmpty)
          ? null
          : pagedSelectionEdgeHandles(seg.rects, page: page, scale: k);
    }
    if (h == null) return;

    // 悬停**或**按住/拖动时放大（用户 2026-12-18 二次确认：悬停也要变大，
    // 按住变大、松手恢复）。悬停是否落在**真手柄**上由调用方用 [hovered]
    // 表达（假手柄的悬停由 PagedMarkGhostHandlesPainter.hoveredSeg 表达）。
    _dot(
      canvas,
      h.start * k,
      hovered == PagedMarkHandle.start ||
          previewHandle == PagedMarkHandle.start,
    );
    // 拖的是首点时，末端那个点照样画：用户才知道另一端钉在哪儿
    // （这正是「拖一端、另一端不动」的可视证据）。
    if (h.endVisible) {
      _dot(
        canvas,
        h.end * k,
        hovered == PagedMarkHandle.end ||
            previewHandle == PagedMarkHandle.end,
      );
    }
  }

  /// 一个蓝点：统一走 [paintPagedHandleDot]（与假手柄、PDF 原生手柄同一尺寸）。
  void _dot(Canvas canvas, ui.Offset at, bool lit) {
    paintPagedHandleDot(canvas, at, accent: accent, paper: paper, active: lit);
  }

  @override
  bool shouldRepaint(PagedMarkHandlesPainter old) =>
      !identical(old.mark, mark) ||
      !identical(old.selectionRects, selectionRects) ||
      old.selectionRects.length != selectionRects.length ||
      old.page != page ||
      old.scale != scale ||
      old.accent != accent ||
      old.hovered != hovered ||
      old.previewHandle != previewHandle ||
      old.segIndex != segIndex ||
      !identical(old.previewRects, previewRects);
}

// ── 标记的绘制层 ────────────────────────────────────────────────────────────

/// 把落在这张纸上的标记画出来。外壳每张纸挂一份，原点是纸左上角。
///
/// 按 [page] 过滤是本类唯一的「逻辑」：一页只画自己的那些。过滤放在画之前而
/// 不是建表时，是因为标记表是外壳那一份（与笔记列表同一份），换页不该复制一遍。
/// 把一串纸张坐标的矩形画成「选中预览」色。EPUB 与 PDF 共用同一套画法。
///
/// 为什么两处各写一份不行：EPUB 的惰性选区与 PDF 攒下的多段是同一件事
/// （已选、未落账），颜色和圆角必须一致，否则同一份数据在两种格式里长得不一样。
void paintPagedPreviewRects(
  Canvas canvas,
  List<ui.Rect> rects,
  double scale, {
  ui.Color? color,
}) {
  if (rects.isEmpty) return;
  final double k = pagedSafeScale(scale);
  final Paint p = Paint()..color = color ?? kPagedSelectionPreviewColor;
  for (final ui.Rect r in rects) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        ui.Rect.fromLTWH(r.left * k, r.top * k, r.width * k, r.height * k),
        const Radius.circular(2),
      ),
      p,
    );
  }
}

/// 「已攒下、还没落成笔记」的多段选区绘制层（PDF 用）。
///
/// pdfrx 只渲染它自己那**一个**选区，松手就没了。多段选择时前几段必须我们画,
/// 否则用户看到的永远是「只选中了最后一段」。
///
/// 挂在 pageOverlaysBuilder 返回列表的**最前面**（在 [PagedMarkPainter] 之下）:
/// 已保存的高亮/下划线不能被待落账的预览盖住。
/// 「假手柄」绘制层：把一条笔记**每一段**的手柄都画出来。
///
/// 外观与原生手柄一致（白底 + 强调色描边），所以用户看到的是「多个手柄同时
/// 显示」。真正的拖动仍然由那一对原生手柄承担 —— 点中哪一对假手柄，宿主就把
/// 原生选区喂到那一段去（见 hybrid_main 的 _selectPagedMark）。
class PagedMarkGhostHandlesPainter extends CustomPainter {
  PagedMarkGhostHandlesPainter({
    required this.mark,
    required this.page,
    required this.scale,
    required this.accent,
    this.activeSeg = -1,
    this.hoveredSeg = -1,
    this.hovered = PagedMarkHandle.none,
    this.enabled = true,
    this.paper,
  });

  final PagedMark? mark;
  final int page;
  final double scale;
  final ui.Color accent;

  /// 手柄的填充底色（暗色主题传深纸色；不传 = 纯白，浅色默认）。
  final ui.Color? paper;

  /// 当前真正持有原生手柄的那一段下标（拖动中由真手柄接管，这里不画）。
  final int activeSeg;

  /// 悬停命中的假手柄（哪一段、哪一端）→ 该点放大（与真手柄悬停同一条）。
  final int hoveredSeg;
  final PagedMarkHandle hovered;

  /// false = 整层不画（拖动中：此刻屏幕上是 pdfrx 的真手柄）。
  final bool enabled;

  @override
  void paint(Canvas canvas, Size size) {
    if (!enabled) return;
    final PagedMark? m = mark;
    if (m == null) return;
    final double k = pagedSafeScale(scale);
    final List<PagedMarkGhostHandle> ghs = pagedMarkGhostHandles(
      m,
      page,
      scale,
    );
    // **paint 热路径**：只有开 NC_TRACE_LAYOUT 才写。每帧 4 条同步写盘会把
    // 界面拖出可感的延迟（用户 2026-12-01：「点击跳转依旧有延迟」）。
    Log.instance.layoutTrace(
      'ghost',
      'GHOST-PAINT page=' +
          page.toString() +
          ' activeSeg=' +
          activeSeg.toString() +
          ' segs=' +
          m.segments.length.toString() +
          ' segPages=' +
          m.segments.map((PagedMarkSegment s) => s.page).toList().toString() +
          ' handles=' +
          ghs
              .map((PagedMarkGhostHandle h) => h.segmentIndex)
              .toList()
              .toString(),
    );
    for (final PagedMarkGhostHandle h in ghs) {
      // **跳过敏捷段（那一段由 pdfrx 的真手柄承担）。**
      //
      // 两边都画就会叠成两对 —— 这正是「进入笔记态四个手柄」的来源。
      // 尺寸已经在两侧统一成固定直径（见 _dot 与 _PdfNativeHandleDot），
      // 所以激活段与非激活段看起来完全一致，切换时不会有大小跳变。
      if (h.segmentIndex == activeSeg) continue;
      if (h.startVisible) {
        _dot(
          canvas,
          ui.Offset(h.start.dx * k, h.start.dy * k),
          active:
              h.segmentIndex == hoveredSeg &&
              hovered == PagedMarkHandle.start,
        );
      }
      if (h.endVisible) {
        _dot(
          canvas,
          ui.Offset(h.end.dx * k, h.end.dy * k),
          active:
              h.segmentIndex == hoveredSeg &&
              hovered == PagedMarkHandle.end,
        );
      }
    }
  }

  void _dot(Canvas canvas, ui.Offset c, {bool active = false}) {
    // 与真手柄/PDF 原生手柄**同一外观实现**（[paintPagedHandleDot]）：
    // 静息同尺寸；悬停/按住（active）同样 ×1.2 + 中心点。旧版把环画在 5.5
    // 的外缘（外径 13），而真手柄/原生是 4.5 的内环 + 1px 底色边 ——
    // 用户看到的「真假手柄一边大一边小 / 多段有大有小」。
    paintPagedHandleDot(canvas, c, accent: accent, paper: paper, active: active);
  }

  @override
  bool shouldRepaint(PagedMarkGhostHandlesPainter old) =>
      !identical(old.mark, mark) ||
      old.page != page ||
      old.scale != scale ||
      old.activeSeg != activeSeg ||
      old.hoveredSeg != hoveredSeg ||
      old.hovered != hovered ||
      old.enabled != enabled ||
      old.accent != accent;
}

class PagedPendingRectsPainter extends CustomPainter {
  PagedPendingRectsPainter({
    required this.rects,
    required this.scale,
    this.color,
  });

  final List<ui.Rect> rects;
  final double scale;

  /// 不传就用 [kPagedSelectionPreviewColor]（与 EPUB 同源）。
  final ui.Color? color;

  @override
  void paint(Canvas canvas, Size size) =>
      paintPagedPreviewRects(canvas, rects, scale, color: color);

  @override
  bool shouldRepaint(PagedPendingRectsPainter old) =>
      !identical(old.rects, rects) ||
      old.rects.length != rects.length ||
      old.scale != scale ||
      old.color != color;
}

class PagedMarkPainter extends CustomPainter {
  PagedMarkPainter({
    required this.marks,
    required this.page,
    required this.scale,
    required this.fallbackColor,
    this.revision = 0,
    this.lineInsetPx,
    this.lineOffsetFactor = kPagedLineOffsetFactor,
    this.selectedUid,
    this.selectedColor,
    this.hiddenUid,
  });

  final List<PagedMark> marks;
  final int page;
  final double scale;

  /// 标记表的版本号，由外壳每次改动时 +1。
  ///
  /// 为什么需要它：编辑（改样式 / 改颜色 / 拖蓝点）是**原地换一个元素**，
  /// 长度不变 —— 只比长度的话画笔不会重画，用户按了「下划线」屏幕上什么都不动。
  /// 版本号是这里唯一能被看见的变化（过滤语义一个字没改）。
  final int revision;

  /// 标记自己没记颜色时用主题强调色（早先划的那几条没颜色）。
  final ui.Color fallbackColor;

  /// 墨线基线怎么算（见 [pagedInkBaseline]）。
  ///
  /// null = 用 [lineOffsetFactor]（行高比例，PDF）；非空 = 旧几何（往里收像素，EPUB）。
  final double? lineInsetPx;

  /// 行高比例（仅在 [lineInsetPx] 为 null 时生效）。
  final double lineOffsetFactor;

  /// 「正被选中」的那条笔记的 uid（null = 没有选中态）。
  ///
  /// 为什么要有它：一条笔记可能跨多页（多段），而 pdfrx 的原生选区手柄
  /// 一次只能落在**一段**上。没有这个字段时，点一页的高亮只有那一页看起来
  /// 是选中的，另一页那段没有任何反馈（用户报的现象）。
  /// 有了它，画笔给**每一段**都加一圈「选中描边」—— 选中态属于整条笔记。
  final String? selectedUid;

  /// 选中描边色（一般给主题强调色）。
  final ui.Color? selectedColor;

  /// 这一条**暂时不画**（拖手柄期间）。
  ///
  /// 拖动时屏幕上只该有 pdfrx 那条逐帧跟手的原生选区 —— 我们的标记是
  /// 防抖 60ms 才更新的，跟着画会一跳一跳。松手后这个值变回 null，
  /// 标记按新的几何画出来。
  final String? hiddenUid;

  @override
  void paint(Canvas canvas, Size size) {
    final double k = pagedSafeScale(scale);
    // **这里一条日志都不打。**
    //
    // 以前每帧无条件 info ⟹ 每帧写一次盘。PDF 连续渲染时一次 build 会画
    // 几十页（日志实证 page=124…159），每页一个 painter 实例、每帧一条日志
    // ⟹ IO 风暴 + 栈溢出，实测把进程打崩（BEX64 / c0000409，2026-11-08）。
    // 排查改色问题时用 debugPrint 临时开，不要留在 release 路径上。
    for (final PagedMark m in marks) {
      if (hiddenUid != null && m.uid == hiddenUid) continue;
      // 高亮铺的是**底色**；下划线 / 波浪线是**线条**。同一份 color 直接拿来画
      // 线条就是用户报的「并不和其他颜色相同」——淡黄底色的线压在纸上几乎是脏的
      // 灰黄。线条色由底色派生（见 [pagedInkLineColor]），两处口径只此一份。
      final ui.Color color = m.color;
      // 一条笔记可以横跨好几页（Ctrl 多片段），但这一张纸只画落在自己身上的那段。
      for (final PagedMarkSegment seg in m.segments) {
        if (seg.page != page) continue;
        for (final ui.Rect r in seg.rects) {
          final ui.Rect box = ui.Rect.fromLTWH(
            r.left * k,
            r.top * k,
            r.width * k,
            r.height * k,
          );
          switch (m.style) {
            case PagedMarkStyle.highlighter:
              // **正片叠底（multiply），不是普通覆盖（srcOver）。**
              //
              // 用户报的「重叠部分串色，笔记越多越趋近于最后一个颜色」是 srcOver
              // 的必然结果：后画的 35% 透明度层总是压在前一层上面，叠 N 层之后
              // 上层权重累积到接近 1，最终颜色就是「最后画的那个」。
              //
              // multiply 是可交换的（结果与绘制顺序无关），叠出来的效果就是
              // 真实的荧光笔：每次叠都按同一个比例压暗一档，**透明度恒定**，
              // 顺序怎么变结果都一样，不会向最后一次的颜色收敛。
              // **用普通叠色（srcOver），不要 multiply。**
              //
              // multiply 是跟「画布上已有的内容」相乘的：同一层里另一条笔记画没画、
              // 底层页面图这次重绘没重绘，都会改变结果 —— 表现就是「新增一条笔记
              // 时，旁边那些笔记的颜色/透明度突然变一下」。它不该依赖环境。
              //
              // 普通 srcOver + 固定 alpha 是确定性的：一条笔记画出来什么样，
              // 与旁边有没有别的笔记无关。用户要的也正是「普通叠色，透明度不变」。
              canvas.drawRRect(
                RRect.fromRectAndRadius(box, const Radius.circular(2)),
                Paint()..color = color.withValues(alpha: 0.35),
              );
            case PagedMarkStyle.underline:
              // 基线由 [pagedInkBaseline] 统一给出（按行高比例，不按像素），
              // 波浪线用的是同一个函数 —— 换样式不会上下跳。
              final double baseline = pagedInkBaseline(
                box,
                insetPx: lineInsetPx,
                factor: lineOffsetFactor,
              );
              final ui.Offset a = ui.Offset(box.left, baseline);
              final ui.Offset b = ui.Offset(box.right, baseline);
              canvas.drawLine(
                a,
                b,
                Paint()
                  ..color = pagedInkLineColor(color)
                  ..strokeWidth =
                      kPagedUnderlineWidthPx *
                      ((scale.isFinite && scale > 0) ? scale : 1.0)
                  ..strokeCap = StrokeCap.round,
              );
            case PagedMarkStyle.wavy:
              canvas.drawPath(
                _wave(box, scale, lineInsetPx, lineOffsetFactor),
                Paint()
                  ..color = pagedInkLineColor(color)
                  ..style = PaintingStyle.stroke
                  ..strokeWidth =
                      kPagedWavyWidthPx *
                      ((scale.isFinite && scale > 0) ? scale : 1.0)
                  ..strokeCap = StrokeCap.round,
              );
          }
          // **选中描边：每一段都画。**
          //
          // 这是「点任意一页的高亮，两段都进入选中态」的全部实现：
          // 手柄归 pdfrx（只能落在被点的那段上），但「被选中」的视觉是
          // 整条笔记的属性，所以由画笔按 uid 给所有段补这圈描边。
          if (selectedUid != null && m.uid == selectedUid) {
            canvas.drawRect(
              box.inflate(1),
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.5
                ..color = (selectedColor ?? fallbackColor).withValues(
                  alpha: 0.85,
                ),
            );
          }
        }
      }
    }
  }

  /// 一条沿行底走的波浪线。振幅 / 波长按屏幕像素定（不是纸张单位）：它是一条
  /// 装饰线，缩小时压成一条灰线看起来就是「一条线」，不必跟着字号放大。
  ///
  /// 振幅 1.3、波长 6.5：用户的原话是「不能太扎眼，也不能太粗」。上一版振幅 1.6
  /// 让波峰**顶到行底以上**，贴着字的下缘抖 —— 看起来像在字身上画东西。
  static ui.Path _wave(
    ui.Rect box,
    double scale,
    double? insetPx,
    double factor,
  ) {
    // 振幅 / 波长按**屏幕像素 × 倍率**：它不是装饰线，而是「这条线属于这行字」的
    // 标记。定死屏幕像素会导致放大后波峰相对字变平、缩小后又显得夸张 —— 用户
    // 报的「缩放后比例不跟着变，看起来和假的一样」就是这一条。
    final double k = (scale.isFinite && scale > 0) ? scale : 1.0;
    final double amp = kPagedWavyAmplitudePx * k;
    final double wavelength = kPagedWavyWavelengthPx * k;
    // 中轴落在**统一下划线基线**上，不是自己另算一个位置 ——
    // 同一个函数保证「下划线换成波浪线」时线不会上下跳。
    final double y = pagedInkBaseline(box, insetPx: insetPx, factor: factor);
    final ui.Path path = ui.Path()..moveTo(box.left, y);
    final double span = box.right - box.left;
    if (span <= 0) return path;
    for (double x = 0; x <= span; x += 1) {
      path.lineTo(
        box.left + x,
        y + amp * math.sin(x / wavelength * 2 * math.pi),
      );
    }
    return path;
  }

  @override
  bool shouldRepaint(PagedMarkPainter old) =>
      old.page != page ||
      old.scale != scale ||
      old.fallbackColor != fallbackColor ||
      old.revision != revision ||
      // 选中态是「整条笔记」的属性，换了选中目标必须重画。
      old.selectedUid != selectedUid ||
      old.hiddenUid != hiddenUid ||
      // 标记表是外壳那一份、原地追加的：长度变了就是有新标记。
      old.marks.length != marks.length;
}
