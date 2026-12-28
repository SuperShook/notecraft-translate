/// 失败自动降级：主 provider 失败 → 依次换下一个，并把**原因**带回来。
///
/// 做法参考 zotero-pdf-translate：它的每个服务失败时**抛出带信息的原因**
/// （`Request error: 401` / `Service error: 54003: invalid sign`），
/// 由上层统一展示；用户可以看到"为什么没翻出来"，而不是永远一句"失败"。
///
/// 我们不抛异常（查不到是常态），改成把原因放进 `LookupResult.error`。
library;

import 'lookup_models.dart';

class FallbackProvider implements LookupProvider {
  FallbackProvider(this.chain, {this.timeout = const Duration(seconds: 12)});

  /// 按顺序尝试；第一个有结果的赢。
  final List<LookupProvider> chain;
  final Duration timeout;

  @override
  String get id => 'fallback(${chain.map((LookupProvider p) => p.id).join(',')})';

  @override
  String get name => chain.isEmpty ? '未配置' : chain.first.name;

  @override
  LookupKind get kind => chain.isEmpty ? LookupKind.translation : chain.first.kind;

  @override
  Future<LookupResult> lookup(String text, {String? from, String? to}) async {
    // **清洗放在这里**：这是所有 provider 的唯一入口，脏文本（孤立代理项）
    // 在这里被清掉，任何调用方都不会漏（自检日志证明过：绕过这里就会失败）。
    final String q = sanitizeForRequest(text).trim();
    if (q.isEmpty) return LookupResult.empty(text);
    final List<String> reasons = <String>[];
    for (final LookupProvider p in chain) {
      try {
        final LookupResult r =
            await p.lookup(q, from: from, to: to).timeout(timeout);
        if (!r.isEmpty) {
          // **"译文 == 原文" 视为失败**：多数引擎在语言对不支持/文本不可译时
          // 会把原文原样返回，看起来"成功"其实什么都没翻。
          final String out = r.entries.first.translation.trim();
          if (out.isNotEmpty && out == q) {
            reasons.add('${p.name}：返回原文（可能不支持该语言对）');
            continue;
          }
          return r;
        }
        reasons.add('${p.name}：${r.error.isEmpty ? '没有返回内容' : r.error}');
      } catch (e) {
        reasons.add('${p.name}：$e');
      }
    }
    return LookupResult.empty(q, error: reasons.join('；'));
  }
}
