// 拖动中的插图几何是「同一个 Map 就地改」的：identical 判不出变化，
// shouldRepaint 必须靠计数（liveTick）。少了这一条，用户看到的就是
// 「拖圆点/拖把手时只有蓝框动，图不跟手」——2026-11-06 报了两次。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('绘图层：liveTick 进 shouldRepaint（同 Map 就地改，身份判不出）', () {
    final String src =
        File('lib/reader/paged/paged_ink_layer.dart').readAsStringSync();
    expect(src.contains('old.liveTick != liveTick'), isTrue,
        reason: 'shouldRepaint 少了这一条，图就不跟手');
    expect(src.contains('final int liveTick;'), isTrue);
    expect(src.contains('liveTick: widget.liveTick'), isTrue,
        reason: 'widget → painter 必须透传，否则计数只到 widget 就断了');
  });

  test('宿主：每一次改实时几何都要 +1（含清空）', () {
    final String src = File('lib/hybrid_main.dart').readAsStringSync();
    final int i = src.indexOf('void _setLiveImageRect(');
    expect(i, greaterThan(-1));
    final String body = src.substring(i, i + 900);
    expect(body.contains('_liveTick++'), isTrue);
    final int j = src.indexOf('void _clearLiveImageRect(');
    expect(j, greaterThan(-1));
    final String clear = src.substring(j, j + 500);
    expect(clear.contains('_liveTick++'), isTrue,
        reason: '清空也要重画：否则松手后图还停在最后那个临时位置');
    expect(RegExp(r'liveTick: _liveTick,').allMatches(src).length, 2,
        reason: 'EPUB 与 PDF 两处挂载都要传');
  });
}
