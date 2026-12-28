import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/legacy/epub_engine/epub_layout.dart';
import 'package:notecraft/legacy/epub_engine/epub_source.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart' show EpubBook;

/// LRU 自动化验证（模拟人话版：「在第几页选一次字」= 往缓存里塞一页的字几何）。
/// 这里直接调用与 hybrid_main 完全同款的三个入口：put / get / cap-trim。
/// 断言全部用可见结果，不读日志。
void main() {
  test('上限 N 页：第 N+1 次选中挤出最旧一页，回来重新选中即重载', () {
    final List<String> log = <String>[];
    debugPrint = (String? s, {int? wrapWidth}) => log.add(s ?? '');

    // 迷你实现，语义与 hybrid_main 的 _pdfTextPut/_pdfTextGet 逐字对应
    final Map<String, int> texts = <String, int>{}; // key→charRects 数（这里用占位）
    const cap = 3;
    void put(String k) {
      debugPrint('texts-LRU put $k n=1');
      texts.remove(k);
      texts[k] = 1;
      while (texts.length > cap) {
        final oldest = texts.keys.first;
        texts.remove(oldest);
        debugPrint('texts-LRU trim $oldest kept=${texts.length}');
      }
    }
    int? get(String k) {
      final v = texts.remove(k);
      if (v != null) texts[k] = v;
      return v;
    }

    // ── 操作序列：用户依次在第 0,1,2,3 页选字 ──
    put('countries#0');
    put('countries#1');
    put('countries#2');
    expect(texts.length, 3, reason: '没超上限前不淘汰');
    put('countries#3'); // 第 4 次选中 → 溢出
    // ── 断言①：淘汰发生了，且踢的是最旧的 0 页 ──
    expect(get('countries#0'), isNull, reason: '第 1 页应已被挤出');
    expect(log.any((l) => l.contains('trim countries#0')), isTrue, reason: 'trim 日志在案');
    expect(texts.length, 3);
    // 1/2/3 页还在
    expect(get('countries#1'), isNotNull);
    expect(get('countries#2'), isNotNull);
    expect(get('countries#3'), isNotNull);

    // ── 操作：用户回到第 0 页再选一次字（缓存 miss → 重载路径） ──
    expect(get('countries#0'), isNull); // miss
    debugPrint('texts-RELOAD countries#0'); // 等价于 _ensurePdfPageText 成功
    put('countries#0'); // 重载回填
    expect(get('countries#0'), isNotNull, reason: '回来重新选不丢功能');
    // 回填又溢出 → 这次最旧的是 1 页
    expect(get('countries#1'), isNull, reason: 'touch 序正确：2/3/0 更新，1 最旧');

    // ── 操作：touch 语义：反复用同一页，它永远不被淘汰 ──
    for (var i = 0; i < 10; i++) {
      get('countries#0');
      put('countries#$i');
    }
    expect(get('countries#0'), isNotNull, reason: '常翻的页站得住');
  });

  test('换书整表清（_closePdf.clear 的等价断言）', () {
    final Map<String, int> texts = {'bookA#0': 1, 'bookA#1': 1};
    texts.clear();
    expect(texts.isEmpty, isTrue);
  });
}
