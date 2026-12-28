// Notecraft · 「这块还没做」的统一标记：NDemoTag
//
// 用途（用户 m03779 明确要求「哪里没做就留在哪里，给我和其他 AI 看」）：
// 任何 AI / 人只要看到这一枚小胶囊，就知道它标着的那块界面是**样子**不是功能 ——
// 数据是静态演示常量、还没接真实存储 / 调度。它是给人和 AI 的**路标**，不是装饰。
//
// 规矩：
//   · 全应用只有这一枚。别处不要再自己画第二种「演示」标记，要标就 NDemoTag；
//   · 标在那一块自己的标题旁边 / 角上，**只加标记，不改那一块的布局结构**；
//   · tooltip 正文集中写在本文件下面那几个 kDemoTip* 常量里 —— 同一条口径只有一个
//     出处，几处标记的说法才不会各说各话。
//
// 形态照 widgets.dart 的 NTag（设计稿里的 .tagx 小标签）：灰字 + 极淡底色，高度 18。
import 'package:flutter/material.dart';

import 'tokens.dart';

/// 默认文案：一句话说清「演示数据 + 未接真实存储」。
const String kDemoTagLabel = '演示数据 · 未接真实存储';

/// 工作区（画布 / 框 / 关系网连线 / 大纲树）—— 静态常量。
const String kDemoTipWorkspace =
    r'工作区画布、框、关系网连线、大纲树现在都是 demo\area_data.dart 里的静态常量，将来由草稿纸提纯生成';

/// 复习区：卡片本体还是假的（种子摘录），调度已经是真的了。
///
/// 这一区是四个挂点里唯一「半真」的：调度与排期真的落库了，卡片还是种子摘录。
/// 所以胶囊文字与 tooltip 都要说清「调度是真的、卡片是假的」，单给一枚文案。
const String kDemoTagLabelReview = '卡片来自种子摘录';

const String kDemoTipReview =
    '卡片来自种子摘录（假数据），调度与排期已真实计算并落库；等真实笔记类目定稿后换数据源即可';

/// 详情窗分享菜单里的「导出为…」。
const String kDemoTipExport = '导出为… 还没接真实导出，现在只走演示分支';

/// 详情窗分享菜单里的「发送到工作区」。
const String kDemoTipSendToWorkspace =
    r'发送到工作区：工作区未接真实存储，发过去只落在 demo\area_data.dart 的静态常量上';

class NDemoTag extends StatelessWidget {
  const NDemoTag({super.key, this.label = kDemoTagLabel, this.tip});

  final String label;
  final String? tip;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final Widget pill = Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: t.panel2,
        border: Border.all(color: t.line),
        borderRadius: NRadius.r5,
      ),
      // 用 Center(widthFactor: 1) 而不是 Container 的 alignment ——
      // Container 带 alignment 时内部是 Align，而 Align 在松约束下会**撑满可用宽度**：
      // 放在 Column 里会变成横跨整行的一条，只有放在 Row（宽度无界）里才看着正常。
      // 这里宽度按内容收（widthFactor: 1），高度仍是 18，文字垂直居中。
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: t.faint, height: 1.1),
        ),
      ),
    );
    if (tip == null) return pill;
    return Tooltip(message: tip!, child: pill);
  }
}
