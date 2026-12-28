// EPUB CSS 三属性解析测试：word-spacing / text-decoration-style / vertical-align。
//
// 只测「解析 + 存储」，不测排版 —— 这一层出错从来不报警，只是某本书的字距、
// 上下标、装饰线静悄悄不对。所以每条都要钉住四件事：
//   1. 认得出来（含 `text-decoration` 简写里的样式词）；
//   2. `normal` / `0` 等于「没说」，不产生字段 —— 否则会盖掉上层真正写过的值；
//   3. `<style>` 与行内 `style="…"` 两条路径给出同一个结果；
//   4. 父子都写了时子元素赢（`Block.withCss` 的 `??` 继承语义）。
//
// 这三条**不进 `affectsBlock`**（它们说的是「字怎么画」，不是「块怎么摆」），
// 所以落到块上时同一个元素上还得有一条块级声明 —— 下面用 `text-align: left`
// 带着它们走，这也正是真实书里的写法。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_css.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

ChapterContent _parse(String body, {String style = ''}) => parseChapterHtml(
  '<html><head><style>$style</style></head><body>$body</body></html>',
  basePath: 'OEBPS/text/ch1.xhtml',
  resolveHref: resolveHref,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CssDecl 解析：word-spacing', () {
    test('em / px / pt / % 都认，原样存字符串', () {
      for (final v in <String>['0.2em', '4px', '2pt', '50%', '-0.1em']) {
        expect(
          CssSheet.parseInline('word-spacing: $v').wordSpacingSpec,
          v,
          reason: 'word-spacing: $v 该原样记下来',
        );
      }
    });

    test('normal 与 0 保留为显式重置值，换算后是默认间距', () {
      for (final v in <String>['normal', '0', '0em', '0px', '0%']) {
        expect(
          CssSheet.parseInline('word-spacing: $v').wordSpacingSpec,
          v,
          reason: 'word-spacing: $v 是显式声明，必须能覆盖继承的上层字距',
        );
      }
    });
  });

  group('CssDecl 解析：text-decoration-style', () {
    test('五个样式词直接认', () {
      for (final v in <String>['solid', 'double', 'dotted', 'dashed', 'wavy']) {
        expect(
          CssSheet.parseInline('text-decoration-style: $v').textDecorationStyle,
          v,
        );
      }
    });

    test('从 text-decoration 简写里取样式词，且不影响下划线/删除线', () {
      final d = CssSheet.parseInline('text-decoration: underline dotted red');
      expect(d.textDecorationStyle, 'dotted');
      expect(d.underline, isTrue);
      expect(d.strike, isNull);

      final e = CssSheet.parseInline('text-decoration: line-through wavy #c00');
      expect(e.textDecorationStyle, 'wavy');
      expect(e.strike, isTrue);
    });

    test('简写里没有样式词时保持 null', () {
      expect(
        CssSheet.parseInline('text-decoration: underline').textDecorationStyle,
        isNull,
      );
    });
  });

  group('CssDecl 解析：vertical-align', () {
    test('六个关键字都认', () {
      for (final v in <String>[
        'super',
        'sub',
        'baseline',
        'middle',
        'text-top',
        'text-bottom',
      ]) {
        expect(CssSheet.parseInline('vertical-align: $v').verticalAlign, v);
      }
    });

    test('带单位的长度与百分比原样存', () {
      for (final v in <String>['2px', '-0.3em', '3pt', '30%']) {
        expect(CssSheet.parseInline('vertical-align: $v').verticalAlign, v);
      }
    });

    test('认不出的值不产生字段', () {
      for (final v in <String>['auto', '0', 'top', 'middle-ish']) {
        expect(
          CssSheet.parseInline('vertical-align: $v').verticalAlign,
          isNull,
        );
      }
    });
  });

  group('CssDecl 结构', () {
    test('三属性都在 isEmpty 里，且都在 affectsBlock 里', () {
      final samples = <CssDecl>[
        const CssDecl(wordSpacingSpec: '0.2em'),
        const CssDecl(textDecorationStyle: 'wavy'),
        const CssDecl(verticalAlign: 'super'),
      ];
      for (final d in samples) {
        expect(d.isEmpty, isFalse, reason: 'isEmpty 漏了它 ⟹ 整条规则会被当成空声明吞掉');
        // lead 接线修正：`_applyBlockCss` 第一行是 if (!decl.affectsBlock) return;
        // 不进这里就等于「只写 word-spacing 的规则被整条丢掉」（实测 Block 为 null）。
        expect(
          d.affectsBlock,
          isTrue,
          reason: '必须能穿过 _applyBlockCss 到块上，否则解析等于白解析',
        );
      }
    });

    test('overriddenBy：后者有值覆盖、没值保留', () {
      const base = CssDecl(
        wordSpacingSpec: '1em',
        textDecorationStyle: 'solid',
        verticalAlign: 'super',
      );
      final over = base.overriddenBy(
        const CssDecl(wordSpacingSpec: '2em', verticalAlign: 'sub'),
      );
      expect(over.wordSpacingSpec, '2em');
      expect(over.verticalAlign, 'sub');
      expect(over.textDecorationStyle, 'solid', reason: '后者没说这一条，不能把它清成 null');
    });
  });

  group('两条路径一致（<style> 与行内 style）', () {
    const props =
        'word-spacing: 0.2em; text-decoration-style: dotted; '
        'vertical-align: super';

    test('class 规则与行内 style 得到同一组值', () {
      final content = _parse(
        '<p class="a">甲</p><p style="text-align: left; $props">乙</p>',
        style: '.a { text-align: left; $props }',
      );
      final fromSheet = content.blocks[0];
      final fromInline = content.blocks[1];
      expect(fromSheet.wordSpacingSpec, '0.2em');
      expect(fromSheet.textDecorationStyle, 'dotted');
      expect(fromSheet.verticalAlign, 'super');
      expect(fromInline.wordSpacingSpec, fromSheet.wordSpacingSpec);
      expect(fromInline.textDecorationStyle, fromSheet.textDecorationStyle);
      expect(fromInline.verticalAlign, fromSheet.verticalAlign);
    });
  });

  group('块上的继承', () {
    test('父写、子也写 ⟹ 子优先', () {
      // 这三条现在也进 affectsBlock，只写它们也能到块上；这里仍配一条
      // text-align，顺便验「块级声明与行内声明共存」。
      final content = _parse(
        '<div class="outer"><p class="inner">丙</p></div>',
        style:
            '.outer { text-align: left; word-spacing: 1em; '
            'text-decoration-style: wavy; vertical-align: super }'
            '.inner { text-align: right; word-spacing: 0.1em; '
            'vertical-align: sub }',
      );
      final b = content.blocks.single;
      expect(b.wordSpacingSpec, '0.1em', reason: '子元素写过的值要留住');
      expect(b.verticalAlign, 'sub', reason: '子元素写过的值要留住');
      expect(b.textDecorationStyle, 'wavy', reason: '父元素只填空');
    });

    test('子没写 ⟹ 父的值填进来', () {
      final content = _parse(
        '<div class="outer"><p>丁</p></div>',
        style:
            '.outer { text-align: left; word-spacing: 1em; '
            'vertical-align: middle }',
      );
      final b = content.blocks.single;
      expect(b.wordSpacingSpec, '1em');
      expect(b.verticalAlign, 'middle');
    });
  });

  group('没说就是 null', () {
    test('无 CSS 时三字段都是 null', () {
      final b = _parse('<p>没有任何样式</p>').blocks.single;
      expect(b.wordSpacingSpec, isNull);
      expect(b.textDecorationStyle, isNull);
      expect(b.verticalAlign, isNull);
    });

    test('显式 normal / 0 保留为可重置声明，其它字段仍不误填', () {
      final b = _parse(
        '<p class="z">戊</p>',
        style: '.z { text-align: center; word-spacing: normal; vertical-align: 0 }',
      ).blocks.single;
      expect(b.wordSpacingSpec, 'normal');
      expect(b.verticalAlign, isNull);
      expect(b.align, 'center', reason: '块级声明本身照旧生效');
    });
  });
}
