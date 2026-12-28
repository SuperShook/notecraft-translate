// 静态守卫：build 路径禁止裸调 pdfrx 的 calcRectForRectInsidePage。
//
// 背景（2026-10-26 灰屏）：pdfrx 在「该页布局未完成」时此调用内部抛 null；
// _selRectOnStage 在 build 里每帧跑，一次未捕获 ⟹ 整帧灰屏。
// 已修的三处都在 try/catch 里。这个测试防止后人新增第四处裸调用
//（或把 try 删掉）—— 出现即红，不用等实机灰屏才发现。
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('calcRectForRectInsidePage 的调用必须包在 try 里（灰屏守卫）', () {
    final File f = File('lib/hybrid_main.dart');
    expect(f.existsSync(), isTrue, reason: '在 app/ 目录下跑');
    final List<String> lines = f.readAsLinesSync();
    final List<int> bare = <int>[];
    for (int i = 0; i < lines.length; i++) {
      if (!lines[i].contains('calcRectForRectInsidePage')) continue;
      // 注释里的引用（文档说明）不算调用。
      if (lines[i].trimLeft().startsWith('//') ||
          lines[i].trimLeft().startsWith('///')) {
        continue;
      }
      // 判据：调用行向上 12 行内出现 'try {' 即视为已防护
      //（三处现有调用的 try 都紧邻上方，这个窗口足够）。
      bool guarded = false;
      for (int j = i; j >= (i - 12 < 0 ? 0 : i - 12); j--) {
        if (lines[j].contains('try {')) {
          guarded = true;
          break;
        }
      }
      if (!guarded) bare.add(i + 1);
    }
    expect(bare, isEmpty,
        reason: '这些行的 calcRectForRectInsidePage 没有 try 防护：$bare');
  });
}
