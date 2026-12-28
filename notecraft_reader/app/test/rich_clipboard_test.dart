// CF_HTML 头部：偏移量必须是 **UTF-8 字节偏移**，不是字符下标。
//
// 用户 2026-11-27：「复制粘贴这里直接用 win32 或者系统剪贴板不就好了？」
// —— 写剪贴板那部分只能在 Windows 上跑，没法单测；但**头部拼装**是纯函数，
// 而且它正是最容易错的地方（中文一个字符 3 字节，用 length 算必错位）。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/clipboard/rich_clipboard.dart';

/// 从 CF_HTML 文本里读出四个偏移。
Map<String, int> _offsetsOf(String cf) {
  final out = <String, int>{};
  for (final line in cf.split('\r\n')) {
    final i = line.indexOf(':');
    if (i <= 0) continue;
    final key = line.substring(0, i);
    final v = int.tryParse(line.substring(i + 1).trim());
    if (v != null) out[key] = v;
  }
  return out;
}

void main() {
  test('英文片段的四段偏移指向正确位置', () {
    const String frag = '<b>hello</b>';
    final String cf = buildCfHtml(frag);
    final offs = _offsetsOf(cf);
    final bytes = utf8.encode(cf);
    expect(offs['StartHTML'], isNotNull);
    expect(offs['EndHTML'], bytes.length,
        reason: 'EndHTML 应等于整个文档的 UTF-8 字节数');
    expect(utf8.decode(bytes.sublist(offs['StartFragment']!, offs['EndFragment']!)),
        frag,
        reason: 'StartFragment..EndFragment 之间必须正好是片段本身');
  });

  test('中文片段：偏移按字节算，不能按字符下标', () {
    const String frag = '<b>角标 ² 与 ₂</b>';
    final String cf = buildCfHtml(frag);
    final offs = _offsetsOf(cf);
    final bytes = utf8.encode(cf);
    final String got = utf8.decode(
        bytes.sublist(offs['StartFragment']!, offs['EndFragment']!));
    expect(got, frag,
        reason: '中文若按 String.length 算偏移，这里会截断或错位');
    expect(frag.length, lessThan(offs['EndFragment']! - offs['StartFragment']!),
        reason: 'UTF-8 字节数必然大于 UTF-16 length（中文占 3 字节）');
  });

  test('纯文本转 HTML：换行变 br，尖括号转义', () {
    expect(plainToFragmentHtml('a\nb'), 'a<br>b');
    expect(plainToFragmentHtml('<x>'), '&lt;x&gt;');
    expect(plainToFragmentHtml('a&b'), 'a&amp;b');
  });
}