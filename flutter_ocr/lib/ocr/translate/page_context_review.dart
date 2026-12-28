// PaperBridge 风格「页级上下文复核」：整页源文+译文一起给模型，只返回需要改的条目
// （纠错 JSON）；调用方逐条用 checkItem 校验，不回退才采纳，否则保留首轮译文。
library;

import 'dart:convert';

/// 一条页级复核给出的替换译文。
class PageReviewFix {
  const PageReviewFix({required this.itemId, required this.translatedText});
  final String itemId;
  final String translatedText;
}

String buildPageContextReviewSystemPrompt({required String targetLanguage}) {
  return '你是资深学术出版译审。用户会给出一页的原文条目与当前译文（JSON 数组，'
          '每项 item_id/source/translation）。请结合整页上下文复核每一条译文：'
          '检查误译、漏译、上下文指代错误、术语不一致、语气/体例问题。'
          '目标语言：' +
      targetLanguage +
      '。\n'
          '只对**确实需要修改**的条目给出整条替换译文，没问题的不要返回；'
          '不要改写原文没有的内容，不要合并或拆分条目。\n'
          '只返回 JSON：{"fixes":[{"item_id":"...","translated_text":"..."}]}；'
          '整页都没问题时返回 {"fixes":[]}。不要输出 Markdown 或解释。';
}

String buildPageContextReviewUserPrompt(
  List<({String itemId, String source, String translation})> items,
) {
  final List<Map<String, String>> arr = <Map<String, String>>[
    for (final it in items)
      <String, String>{
        'item_id': it.itemId,
        'source': it.source,
        'translation': it.translation,
      },
  ];
  return jsonEncode(arr);
}

/// 宽容解析页级复核响应（允许代码块包裹）；坏数据返回空表（= 不改，保留首轮）。
List<PageReviewFix> parsePageContextReviewResponse(String raw) {
  String s = raw.trim();
  if (s.contains('```')) {
    final int i = s.indexOf('```');
    final int j = s.indexOf('```', i + 3);
    if (j > i) {
      s = s.substring(i + 3, j).trim();
      if (s.startsWith('json')) s = s.substring(4).trim();
    }
  }
  final int a = s.indexOf('{');
  final int z = s.lastIndexOf('}');
  if (a < 0 || z <= a) return const <PageReviewFix>[];
  Object? jd;
  try {
    jd = jsonDecode(s.substring(a, z + 1));
  } catch (_) {
    return const <PageReviewFix>[];
  }
  if (jd is! Map) return const <PageReviewFix>[];
  final Object? fx = jd['fixes'];
  if (fx is! List) return const <PageReviewFix>[];
  final List<PageReviewFix> out = <PageReviewFix>[];
  for (final Object? e in fx) {
    if (e is! Map) continue;
    final Object? id = e['item_id'];
    final Object? t = e['translated_text'] ?? e['translation'];
    if (id is! String || id.trim().isEmpty || t is! String) continue;
    if (t.trim().isEmpty) continue;
    out.add(PageReviewFix(itemId: id.trim(), translatedText: t.trim()));
  }
  return out;
}
