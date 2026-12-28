import 'dart:typed_data';

import 'translate_plan.dart';

/// 页级门槛与状态：照 PaperBridge src/services/fulltext.ts (maybeRenderPage/showParagraphs) 与
/// reader.ts PageState/ParaState 移植的纯逻辑部分（不依赖 Flutter/渲染器，可离屏单测）。
///
/// 规则：整页所有 item 都有译文后才允许排版出页产物；未齐时只报进度（done/total），不往页面上贴碎片。

const Object _unset = Object();

enum PageStatus { queued, running, done, skipped, error }

class PageState {
  PageState({
    required this.status,
    this.done = 0,
    this.total = 0,
    this.msg,
    this.bytes,
  });

  final PageStatus status;
  final int done;
  final int total;
  final String? msg;

  /// 单页译文 PDF 字节（status == done 时有值）。
  final Uint8List? bytes;

  /// 可显式清空 msg / bytes：传 null 就是清空，不传 = 保留（sentinel 区分）。
  PageState copyWith({
    PageStatus? status,
    int? done,
    int? total,
    Object? msg = _unset,
    Object? bytes = _unset,
  }) => PageState(
    status: status ?? this.status,
    done: done ?? this.done,
    total: total ?? this.total,
    msg: identical(msg, _unset) ? this.msg : msg as String?,
    bytes: identical(bytes, _unset) ? this.bytes : bytes as Uint8List?,
  );
}

/// 段落级状态（侧栏逐段流式用）：displayParts 切出的每一半各一条。
class ParaState {
  ParaState({
    required this.status,
    this.translation = '',
    this.manual = false,
    this.staleReason,
    this.error,
  });

  /// queued | running | done | error
  final String status;
  final String translation;
  final bool manual;
  final String? staleReason;

  /// PB reader.ts ParaState.error —— 该段翻译/校验失败时的原因。
  final String? error;
}

/// 侧栏逐段显示：把整页 item 的译文按 displayParts 切成段落级状态（照 PB showParagraphs）。
Map<String, ParaState> showParagraphs(
  PagePlan plan,
  List<String> raw, {
  String? targetLang,
}) {
  final out = <String, ParaState>{};
  for (var k = 0; k < plan.items.length && k < raw.length; k++) {
    final item = plan.items[k];
    final t = raw[k];
    if (t.trim().isEmpty) continue;
    for (final part in displayParts(item, t, targetLang: targetLang)) {
      out[part.$1] = ParaState(status: 'done', translation: part.$2);
    }
  }
  return out;
}

/// 进度：已译 item 数 / 总 item 数。
(int, int) pageProgress(PagePlan plan, List<String> raw) {
  var done = 0;
  for (var k = 0; k < plan.items.length; k++) {
    final t = k < raw.length ? raw[k].trim() : '';
    if (t.isNotEmpty) done++;
  }
  return (done, plan.items.length);
}

/// maybeRenderPage 的决策结果。
class PageDecision {
  PageDecision({this.publish, required this.render});

  /// 需要发布的状态（null = 状态不变，例如还在等段落译文）。
  final PageState? publish;

  /// 是否现在就该排版整页并产出单页 PDF 字节。
  final bool render;
}

/// 照 PB maybeRenderPage 的门槛逻辑（纯决策；真正的排版由调用方在 render == true 时执行）。
PageDecision maybeRenderPage(
  PagePlan plan,
  List<String> raw, {
  PageState? current,
  bool rendering = false,
  bool force = false,

  /// 仅 incoming 页（本页 items 为空、只有上一页续下来的半句）用：上一页已校验译文里
  /// incomingTranslation 是否已就绪（PB fulltext.ts:400-406）。
  bool incomingReady = false,
}) {
  if (plan.items.isEmpty && plan.incoming == null) {
    return PageDecision(
      publish: PageState(status: PageStatus.skipped),
      render: false,
    );
  }
  if (plan.skipped != null) {
    if (current?.status == PageStatus.skipped) {
      return PageDecision(render: false);
    }
    return PageDecision(
      publish: PageState(status: PageStatus.skipped, msg: plan.skipped),
      render: false,
    );
  }
  // incoming-only 页（PB :400-406）：本页没有自己的 item、只有上一页续下来的半句。
  // incoming 未就绪 → 发布 queued{0,1}，不渲染（否则会排出没有 incoming 文字的空页）；
  // 就绪 → 渲染（进度按 1 段计）。
  if (plan.items.isEmpty && plan.incoming != null) {
    if (!incomingReady) {
      return PageDecision(
        publish: PageState(status: PageStatus.queued, done: 0, total: 1),
        render: false,
      );
    }
    if (!force && (rendering || current?.status == PageStatus.done)) {
      return PageDecision(render: false);
    }
    return PageDecision(
      publish: PageState(
        status: PageStatus.running,
        done: 1,
        total: 1,
        msg: '排版中…',
      ),
      render: true,
    );
  }
  // 整页所有 item 都有译文才允许排版；未齐 → 不发布状态变化（进度另由 pageProgress 报）。
  for (var k = 0; k < plan.items.length; k++) {
    final t = k < raw.length ? raw[k].trim() : '';
    if (t.isEmpty) return PageDecision(render: false);
  }
  if (!force && (rendering || current?.status == PageStatus.done)) {
    return PageDecision(render: false);
  }
  final (done, total) = pageProgress(plan, raw);
  return PageDecision(
    publish: PageState(
      status: PageStatus.running,
      done: done,
      total: total,
      msg: '排版中…',
    ),
    render: true,
  );
}

/// 把整页 item 的译文写回块（displayParts 切回两半；校验宽松：不合格就用原文/比例切）。
/// 只有整页所有 item 都有译文时才应调用（maybeRenderPage(render: true) 之后）。
void applyPlanTranslations(
  PagePlan plan,
  List<String> raw, {
  String? targetLang,
}) {
  for (var k = 0; k < plan.items.length && k < raw.length; k++) {
    final item = plan.items[k];
    final t = raw[k];
    if (t.trim().isEmpty) continue;
    final parts = displayParts(item, t, targetLang: targetLang);
    item.block.translatedText = parts.first.$2;
    // <sN> 标签的样式表随块保存（渲染时按标签下标取颜色/粗体/斜体）。
    if (item.cont == null && item.job.styles.isNotEmpty) {
      item.block.styleInfo = item.job.styles;
    }
    if (item.cont != null && parts.length > 1) {
      item.cont!.block.translatedText = parts[1].$2;
    }
  }
}
