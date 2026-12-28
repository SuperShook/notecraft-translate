/// 从模型/接口返回的自由文本里抠出 JSON 对象。
///
/// 为什么单独一个文件：**同一套语义只能有一个实现**。`reading/reading_extension.dart`
/// 和逐段翻译都要用，各写一份迟早不一致（一边容忍围栏、一边不容忍，
/// 表现就是"同一个模型有时能用有时不能用"）。
library;

import 'dart:convert';

/// 先找第一个 `{` 与最后一个 `}`，再尝试解析。
///
/// 能容忍：```json 围栏、前面的"好的，结果如下："、后面的解释文字。
/// 解析失败返回 null —— **调用方必须降级**（把整段当译文），不许显示空白。
Map<String, Object?>? parseJsonObject(String raw) {
  final String t = raw.trim();
  if (t.isEmpty) return null;
  int start = t.indexOf('{');
  final int end = t.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  final int fence = t.indexOf('```');
  if (fence >= 0 && fence < start) {
    start = t.indexOf('{', fence);
    if (start < 0) return null;
  }
  final String body = t.substring(start, end + 1);
  try {
    final Object? dec = jsonDecode(body);
    if (dec is Map) {
      return <String, Object?>{
        for (final MapEntry<Object?, Object?> e in dec.entries)
          if (e.key is String) e.key! as String: e.value,
      };
    }
  } catch (_) {}
  return null;
}
