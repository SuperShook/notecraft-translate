/// 术语表：让专有名词有固定译法（AI 翻译最需要）。
///
/// 用法：用户在设置里填几行 `term = 译法`（`=`、`→`、`:` 都认），
/// 翻译时：
///   · AI 翻译 → 追加到 system prompt（"术语表：… 必须使用以下译法"），
///     由模型自己遵守 —— 这是**唯一不会破坏原文**的方式；
///   · 传统机翻 → 不做后处理替换（会破坏语法），只有用户显式开启才做。
///
/// 体积控制：纯解析 + 拼提示词，无依赖、无网络。
library;

/// 一条术语。
class GlossaryTerm {
  const GlossaryTerm(this.term, this.translation);

  final String term;
  final String translation;

  @override
  String toString() => '$term → $translation';
}

/// 解析用户填写的术语表文本。
///
/// 规则：
/// - 一行一条；空行与 `#` 开头的行忽略；
/// - 分隔符支持 `=`、`→`、`->`、`:`（全角 `＝`、`：` 也认）；
/// - 任何一边为空就丢掉这一行（不报错，用户写错不该让翻译整体失败）。
List<GlossaryTerm> parseGlossary(String? text) {
  if (text == null || text.trim().isEmpty) return const <GlossaryTerm>[];
  final List<GlossaryTerm> out = <GlossaryTerm>[];
  for (final String raw in text.split('\n')) {
    final String line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    String? sep;
    for (final String s in <String>['->', '→', '＝', '=', '：', ':']) {
      if (line.contains(s)) {
        sep = s;
        break;
      }
    }
    if (sep == null) continue;
    final int i = line.indexOf(sep);
    final String a = line.substring(0, i).trim();
    final String b = line.substring(i + sep.length).trim();
    if (a.isEmpty || b.isEmpty) continue;
    out.add(GlossaryTerm(a, b));
    if (out.length >= 200) break; // 上限：别让提示词无限膨胀
  }
  return out;
}

/// 把术语表拼成给 AI 的提示词片段；没有术语时返回空串。
String glossaryPrompt(List<GlossaryTerm> terms) {
  if (terms.isEmpty) return '';
  final StringBuffer b = StringBuffer()
    ..writeln('Glossary (use these translations exactly, case-sensitive):');
  for (final GlossaryTerm t in terms) {
    b.writeln('- ${t.term} => ${t.translation}');
  }
  return b.toString().trimRight();
}

/// 把术语表拼进 system prompt（放在末尾，模型更容易遵守）。
String withGlossary(String systemPrompt, List<GlossaryTerm> terms) {
  final String g = glossaryPrompt(terms);
  if (g.isEmpty) return systemPrompt;
  return '$systemPrompt\n\n$g';
}

/// 传统机翻的可选后处理：把译文里出现的术语统一成用户指定译法。
///
/// **默认不要用**：机翻的语序/词形与术语表不总对得上，盲替换会改坏句子。
/// 只有用户显式勾选"后处理术语表"时才调用。
String applyGlossaryToTranslation(String translated, List<GlossaryTerm> terms) {
  if (terms.isEmpty) return translated;
  String out = translated;
  for (final GlossaryTerm t in terms) {
    if (t.term.isEmpty) continue;
    out = out.replaceAll(t.term, t.translation);
  }
  return out;
}
