// 真写一次剪贴板，看 Windows 到底有没有拿到 HTML Format。
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/clipboard/rich_clipboard.dart';

void main() {
  test('写富文本后剪贴板应有 HTML Format', () {
    final bool ok = writeRichClipboard(
      fragmentHtml: '<b style="color:#cc0000">红字</b>',
      plain: '红字',
    );
    // ignore: avoid_print
    print('WRITE-OK=' + ok.toString());
    expect(ok, isTrue, reason: 'writeRichClipboard 应该成功');
  });
}
