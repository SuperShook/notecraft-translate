// Notecraft · 阅读器要涂黄的那几段字
//
// 阅读器只认识「一段要涂黄的原文」，不认识 [Markup] —— 那是 demo / core 层
// 的类型，阅读器一旦 import 它，reader 就被绑在演示数据上了。
// 所以中间放这个纯数据载体：由外壳把 Markup 翻译成它，再交给 ReaderPage。

/// 一页上要涂黄的一段文字。
///
/// [markupId] 现在只用来标识「这是哪条摘录」（将来要点它、改它、删它都得靠它），
/// 绘制本身只用 [text]：矩形由书自己按原文算出来。
class ReaderHighlight {
  const ReaderHighlight({required this.markupId, required this.text});

  final String markupId;

  /// 摘录原文。**必须是页面上真实存在的字**，否则算不出矩形、也就涂不上。
  final String text;
}
