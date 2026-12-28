// EPUB 默认走分页：判据回归测试。
//
// 这条判据决定「打开一本书会看到哪一个阅读器」，写反了不是掉一个功能，是整条
// 渲染栈换掉。而它读的是进程环境变量 —— 测试里改真实环境会互相污染（同一个
// 进程里并行跑的其它用例也会看见），所以判据提成纯函数 pagedEpubEnabled，
// 这里直接喂字符串。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/hybrid_main.dart';

void main() {
  group('pagedEpubEnabled：默认分页，WebView2 是逃生门', () {
    test('1. 什么都不设 → 分页（这就是换边的全部意义）', () {
      expect(pagedEpubEnabled(null, null), isTrue);
    });

    test('2. NC_EPUB_WEBVIEW=1 → 连续流（逃生门生效）', () {
      expect(pagedEpubEnabled(null, '1'), isFalse);
      // 就算同时写了旧的开启开关，逃生门也优先：用户说「我要看老的」。
      expect(pagedEpubEnabled('1', '1'), isFalse);
    });

    test('3. NC_EPUB_PAGED=0 → 关（保留旧开关的语义，不让老脚本变行为）', () {
      expect(pagedEpubEnabled('0', null), isFalse);
      // 两个都说关，结论还是关。
      expect(pagedEpubEnabled('0', '0'), isFalse);
    });

    test('4. NC_EPUB_PAGED=1 → 开（与默认一致，不产生副作用）', () {
      expect(pagedEpubEnabled('1', null), isTrue);
    });

    test('5. 空字符串 / 其它值都按默认走分页', () {
      for (final String v in <String>['', 'true', 'yes', 'paged']) {
        expect(pagedEpubEnabled(v, null), isTrue, reason: 'NC_EPUB_PAGED=$v 不该关掉分页');
        expect(pagedEpubEnabled(null, v), isTrue, reason: 'NC_EPUB_WEBVIEW=$v 不是逃生门');
      }
    });

    test('6. 只有 \'1\' 才算逃生门，别的写法不算', () {
      // 逃生门是个「显式打开」的开关：写 0 / 空 / 其它都等于没开。
      expect(pagedEpubEnabled(null, '0'), isTrue, reason: 'WEBVIEW=0 不是拒绝，只是没开');
      expect(pagedEpubEnabled(null, ''), isTrue);
      expect(pagedEpubEnabled(null, 'yes'), isTrue);
    });
  });
}
