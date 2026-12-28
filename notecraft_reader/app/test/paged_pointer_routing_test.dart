// 分页舞台上「这一支工具由哪一层接指针」：回归测试。
//
// 这条测试来自一次真实的翻车：宿主里写成了 `active: !_selectable`，默认工具是
// 「指针」，于是分页舞台的文字选择一次都没进过场 —— 而所有单测都是绿的，
// 因为那些测试直接构造 PagedPaperSelectionLayer（active 默认 true），
// 从来没有经过宿主这个判据。
//
// 所以这里不测组件，只测**判据本身**：遍历 InkTool 每一个值，断言
//   选择层接 XOR 墨层接   （恰好一层接，不会两层都接、也不会两层都不接）
// 一条断言锁死这个缝。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  group('pagedPointerRouting：两层互斥且不漏', () {
    test('1. 每个工具下，选择层与墨层恰好一层接指针', () {
      for (final InkTool t in InkTool.values) {
        final PagedPointerRouting r = pagedPointerRouting(t);
        expect(r.selection != r.ink, isTrue,
            reason: '工具 ${t.name} 下两层同时接或同时不接：'
                'selection=${r.selection} ink=${r.ink}');
      }
    });

    test('2. 指针工具归选择层（这正是被写反的那一条）', () {
      final PagedPointerRouting r = pagedPointerRouting(InkTool.select);
      expect(r.selection, isTrue,
          reason: '默认工具是 select，它必须让选择层进场，否则分页舞台一次都选不中字');
      expect(r.ink, isFalse);
    });

    test('3. 六支产墨工具都归墨层', () {
      for (final InkTool t in <InkTool>[
        InkTool.pen,
        InkTool.highlighter,
        InkTool.line,
        InkTool.rect,
        InkTool.oval,
        InkTool.lasso,
      ]) {
        final PagedPointerRouting r = pagedPointerRouting(t);
        expect(r.ink, isTrue, reason: '${t.name} 应该由墨层接指针');
        expect(r.selection, isFalse, reason: '${t.name} 不能让选择层抢走指针');
      }
    });

    test('4. 橡皮擦归墨层（它不产墨但确实要吃指针）', () {
      final PagedPointerRouting r = pagedPointerRouting(InkTool.eraser);
      expect(r.ink, isTrue);
      expect(r.selection, isFalse);
    });

    test('5. 文本类工具归选择层（它们不落笔）', () {
      for (final InkTool t in <InkTool>[
        InkTool.textHighlight,
        InkTool.underline,
        InkTool.textBox,
        InkTool.imageBox,
        InkTool.link,
      ]) {
        final PagedPointerRouting r = pagedPointerRouting(t);
        expect(r.selection, isTrue, reason: '${t.name} 应该让选择层接指针');
        expect(r.ink, isFalse);
      }
    });
  });
}
