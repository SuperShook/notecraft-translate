// 剪贴板 HTML → 段落表（app\lib\platform\html_to_blocks.dart）的长期回归测试。
//
// 这一层只认三样东西：粗体 / 斜体 / 链接 —— 颜色、字号、字体、缩进、表格结构一律丢掉。
// 口径（都写在产品代码的注释里，这里逐条钉住）：
//   · 认样式只有两条路：标签（b/strong/i/em）与 inline style 的 font-weight / font-style；
//   · 链接是 InlineRun.href，空地址 / # 锚点 / javascript: 一律当没有链接；
//   · runs 的 start/length 是相对该段 text 的 UTF-16 码元偏移，段首尾裁掉空白后必须跟着平移；
//   · 认不出的标签按行内处理：宁可多留字，不丢字。
// 纯 Dart：不 import Flutter、不碰剪贴板，跑起来比 widget 测试快得多。
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft_core/notecraft_core.dart';
import 'package:notecraft/platform/html_to_blocks.dart';

/// 一条 run 的紧凑签名：`0+2:bold|https://x`（无样式无链接 = `2+1:|`）。
String runSig(InlineRun r) {
  final List<String> s = r.styles.map((InlineStyle x) => x.name).toList()..sort();
  return '${r.start}+${r.length}:${s.join(",")}|${r.href ?? ""}';
}

/// 一整个段落：`kind|text|[run ...]`。
String paraSig(HtmlPara p) =>
    '${p.kind.name}|${p.text}|[${p.runs.map(runSig).join(" ")}]';

List<String> parasOf(String html) =>
    htmlToParas(html).map(paraSig).toList(growable: false);

/// 每个段落里的 run 都不许重叠（重叠会切出负数长度的 span）。
void expectNoOverlap(List<HtmlPara> paras) {
  for (final HtmlPara p in paras) {
    for (var k = 1; k < p.runs.length; k++) {
      expect(
        p.runs[k].start,
        greaterThanOrEqualTo(p.runs[k - 1].end),
        reason: '段落 "${p.text}" 的区间重叠了：${p.runs.map(runSig).toList()}',
      );
    }
  }
}

/// 一段话里每个码元是不是粗体，例如 `BBB--`（按 run 拼出来的，用于粗看整段）。
String boldMaskOf(HtmlPara p) {
  final StringBuffer out = StringBuffer();
  for (var i = 0; i < p.text.length; i++) {
    var on = false;
    for (final InlineRun r in p.runs) {
      if (i >= r.start && i < r.end && r.styles.contains(InlineStyle.bold)) {
        on = true;
        break;
      }
    }
    out.write(on ? 'B' : '-');
  }
  return out.toString();
}

void main() {
  test('Chromium 那种 inline style：只认 font-weight / font-style，别的等于没样式', () {
    // 浏览器复制过来的粗体就是这种写法，没有 <b>。
    expect(parasOf('<span style="font-weight:700">加粗的正文</span>'), <String>[
      'text|加粗的正文|[0+5:bold|]',
    ]);
    expect(parasOf('<span style="font-style:italic">斜的</span>'), <String>[
      'text|斜的|[0+2:italic|]',
    ]);
    // 400 / normal 不是粗体；颜色字号一律丢掉 —— 它们不进 runs。
    expect(parasOf('<span style="font-weight:400">正常</span>'), <String>[
      'text|正常|[]',
    ]);
    expect(
      parasOf('<span style="color:#ff0000;font-size:14px;text-decoration:underline">花哨</span>'),
      <String>['text|花哨|[]'],
    );
    // 500 也不算（阈值是 >= 600）；这是产品里写死的口径。
    expect(parasOf('<span style="font-weight:500">五百</span>'), <String>[
      'text|五百|[]',
    ]);
    // 属性名大小写、值前后的空白、分号后带空格都要认。
    expect(parasOf('<span style="COLOR: red; FONT-WEIGHT: 700 ;">大写</span>'), <String>[
      'text|大写|[0+2:bold|]',
    ]);
    expect(parasOf('<span style="font-style: oblique">斜体另一路</span>'), <String>[
      'text|斜体另一路|[0+5:italic|]',
    ]);
    // 标签那两路：b/strong → 粗，i/em → 斜。
    expect(parasOf('<p><b>粗</b><strong>壮</strong><i>斜</i><em>秀</em></p>'), <String>[
      'text|粗壮斜秀|[0+2:bold| 2+2:italic|]',
    ]);
  });

  test('块级映射：p/div → 正文，h1~h6 → 小标题，blockquote → 引用，li → 列表项，一块一段', () {
    const String html =
        '<p>段落</p><div>块</div><h1>标题一</h1><h2>标题二</h2><h3>标题三</h3>'
        '<h6>标题六</h6><blockquote>引用</blockquote><ul><li>甲</li><li>乙</li></ul>';
    expect(parasOf(html), <String>[
      'text|段落|[]',
      'text|块|[]',
      'heading|标题一|[]',
      'heading|标题二|[]',
      'heading|标题三|[]',
      'heading|标题六|[]',
      'quote|引用|[]',
      'listItem|甲|[]',
      'listItem|乙|[]',
    ]);
    // 块里套块：段落类型跟着外面的块走（blockquote 里的 p 还是引用）。
    expect(parasOf('<blockquote><p>嵌套引用</p></blockquote>'), <String>[
      'quote|嵌套引用|[]',
    ]);
    // 块之间的换行/空白不会凭空多出一段。
    expect(parasOf('<p>甲</p>\n\n  <p>乙</p>\n'), <String>['text|甲|[]', 'text|乙|[]']);
  });

  test('行内混排：链接与粗体各占一条 run、互不重叠；相邻同链接合并', () {
    // 链接在前、粗体在后。
    expect(parasOf('<p><a href="https://x">链接</a><b>粗</b></p>'), <String>[
      'text|链接粗|[0+2:|https://x 2+1:bold|]',
    ]);
    // 粗体在链接里：同一条 run 上既有 bold 又有 href。
    expect(parasOf('<p><a href="https://x"><b>粗链</b></a></p>'), <String>[
      'text|粗链|[0+2:bold|https://x]',
    ]);
    // 相邻、同样式、同地址 → 合成一条（不然一个字一条 run 也能「画对」，但库会脏）。
    expect(parasOf('<p><a href="https://x">链</a><a href="https://x">接</a></p>'), <String>[
      'text|链接|[0+2:|https://x]',
    ]);
    // 相邻但地址不同 → 必须是两条。
    expect(
      parasOf('<p><a href="https://a">甲</a><a href="https://b">乙</a></p>'),
      <String>['text|甲乙|[0+1:|https://a 1+1:|https://b]'],
    );
    expectNoOverlap(htmlToParas('<p><a href="https://x">链接</a><b>粗</b><i>斜</i></p>'));
  });
  test('实体与空白：&nbsp;/&amp; 解码；段首尾裁掉空白后 runs 偏移跟着平移', () {
    expect(parasOf('<p>&nbsp;甲&amp;乙&nbsp;</p>'), <String>['text|甲&乙|[]']);
    expect(parasOf('<p>甲&nbsp;&nbsp;&nbsp;乙</p>'), <String>['text|甲 乙|[]']);
    // 段首的换行（来自 br）会被裁掉，runs 必须跟着往前挪：
    // 朴素的实现会把这条 run 停在 start=1，指向被裁掉的那个字符。
    final List<HtmlPara> shifted = htmlToParas('<p><br><b>粗</b></p>');
    expect(shifted.map(paraSig).toList(), <String>['text|粗|[0+1:bold|]']);
    expect(shifted.single.runs.single.start, 0);
    expect(shifted.single.runs.single.end, lessThanOrEqualTo(shifted.single.text.length));
    // 段尾的空白同理：整段裁完之后 run 不能指向不存在的字符。
    expect(parasOf('<p><b>粗</b>&nbsp;</p>'), <String>['text|粗|[0+1:bold|]']);
  });

  test('<br> 是同段内换行，不切段', () {
    expect(parasOf('<p>甲<br>乙</p>'), <String>['text|甲\n乙|[]']);
    expect(parasOf('<p>甲<br><br>乙</p>'), <String>['text|甲\n\n乙|[]']);
    // 换行之后的样式区间从新行的位置算起。
    expect(parasOf('<p>甲<br><b>乙</b></p>'), <String>['text|甲\n乙|[2+1:bold|]']);
  });

  test('表格：tr 一段，格之间是一个真 TAB，kind 全是正文', () {
    expect(
      parasOf('<table><tbody><tr><td>甲</td><td>乙</td></tr></tbody></table>'),
      <String>['text|甲\u0009乙|[]'],
    );
    // 一行一段。
    expect(
      parasOf('<table><tr><th>头</th><th>二</th></tr><tr><td>丙</td><td>丁</td></tr></table>'),
      <String>['text|头\u0009二|[]', 'text|丙\u0009丁|[]'],
    );
    // 格里的粗体照样带出来。
    expect(
      parasOf('<table><tr><td><b>甲</b></td><td>乙</td></tr></table>'),
      <String>['text|甲\u0009乙|[0+1:bold|]'],
    );
  });

  test('空输入与纯文本：空串 / 空白 / br / 空 p / script / style → 0 段；裸文本 → 1 段', () {
    for (final String empty in <String>[
      '',
      '   ',
      '\n\t ',
      '<br>',
      '<p></p>',
      '<p>   </p>',
      '<div></div>',
      '<script>x</script>',
      '<style>p{color:red}</style>',
      '<meta charset="utf-8">',
    ]) {
      expect(htmlToParas(empty), isEmpty, reason: '这个输入不该产出段落：$empty');
    }
    expect(parasOf('裸纯文本'), <String>['text|裸纯文本|[]']);
    // 认得出来的字可以挨着 script：脚本自己不成段，正文照旧。
    expect(parasOf('<p>甲</p><script>x</script><p>乙</p>'), <String>[
      'text|甲|[]',
      'text|乙|[]',
    ]);
  });
  test('认不出的标签按行内处理：宁可多留字，不丢字', () {
    expect(parasOf('<p><small>小</small><u>下</u><sup>上</sup><xyziz>怪</xyziz></p>'), <String>[
      'text|小下上怪|[]',
    ]);
    expect(parasOf('<foo-bar><span>包</span></foo-bar>'), <String>['text|包|[]']);
    // 图片只留 alt（Chromium 会把图变成超长 data URI，落库没意义）。
    expect(parasOf('<p><img alt="图说" src="data:image/png;base64,AAAA">尾巴</p>'), <String>[
      'text|图说尾巴|[]',
    ]);
  });

  test('链接过滤：空地址 / # 锚点 / javascript: 一律当没有链接', () {
    expect(
      parasOf('<p><a href="">空</a><a href="#锚">锚</a>'
          '<a href="javascript:alert(1)">js</a><a href="https://ok">好</a></p>'),
      <String>['text|空锚js好|[4+1:|https://ok]'],
    );
    // 大小写不敏感。
    expect(parasOf('<p><a href="JavaScript:alert(1)">js</a></p>'), <String>[
      'text|js|[]',
    ]);
    // 地址前后有空白：裁掉之后仍是有效链接。
    expect(parasOf('<p><a href="  https://ok  ">好</a></p>'), <String>[
      'text|好|[0+1:|https://ok]',
    ]);
    // 没有 href 的 a 也一样（不是链接）。
    expect(parasOf('<p><a>光杆</a></p>'), <String>['text|光杆|[]']);
  });

  test('粗体掩码与不重叠：整段的位置都能对上', () {
    final List<HtmlPara> ps = htmlToParas(
      '<p><b>甲甲</b>乙<i>丙</i><span style="font-weight:700">丁</span></p>',
    );
    expect(boldMaskOf(ps.single), 'BB--B');
    expect(ps.single.text, '甲甲乙丙丁');
    expectNoOverlap(ps);
  });
}
