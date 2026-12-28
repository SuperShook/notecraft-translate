import 'package:flutter_ocr/ocr/translate/text_match.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/translate_view/sentence_align.dart';

void main() {
  test('normWithMap 与 normalizeMatchText 同口径', () {
    const samples = <String>[
      'Inter-\nnational cooperation, e.g. “done”!',
      '  Leading and   multiple   spaces  ',
      'The UMP is not supported by the EU; its allies disagree.',
      '左翼喜欢国家控制。右翼偏好市场；选民意见分裂！',
    ];
    for (final String s in samples) {
      expect(normWithMap(s).norm, normalizeMatchText(s), reason: s);
      expect(normWithMap(s).map.length, normWithMap(s).norm.length);
    }
  });

  test('多句选区整段映射到对应多句（译文侧）', () {
    const String src =
        'The left likes state control. The right prefers markets. Voters are divided.';
    const String tr = '左翼喜欢国家控制。右翼偏好市场。选民意见分裂。';
    final res = locateSelection(
      selNorm: normalizeMatchText('右翼偏好市场。选民意见分裂。'),
      sourceText: src,
      plainTr: tr,
    );
    expect(res, isNotNull);
    expect(res!.tr, <int>[1, 2]);
    expect(res.src, <int>[1, 2]);
  });

  test('译文侧部分选区仍扩展到整句 + 对应原句', () {
    const String src =
        'The left likes state control. The right prefers markets. Voters are divided.';
    const String tr = '左翼喜欢国家控制。右翼偏好市场。选民意见分裂。';
    final res = locateSelection(
      selNorm: normalizeMatchText('右翼偏好'),
      sourceText: src,
      plainTr: tr,
    );
    expect(res, isNotNull);
    expect(res!.tr, <int>[1, 1]);
    expect(res.src, <int>[1, 1]);
  });

  test('原文侧选区映射回译文句（英文缩写/分号）', () {
    const String src =
        'The left likes state control. The right prefers markets; voters are divided.';
    const String tr = '左翼喜欢国家控制。右翼偏好市场；选民意见分裂。';
    final res = locateSelection(
      selNorm: normalizeMatchText('prefers markets'),
      sourceText: src,
      plainTr: tr,
    );
    expect(res, isNotNull);
    expect(res!.src, <int>[1, 1]);
    expect(res.tr, <int>[1, 1]);
  });

  test('合并句：原文两句译成一句，选中译文映射到两句原文', () {
    const String src =
        'Alpha beta gamma delta epsilon. Zeta eta theta iota kappa.';
    const String tr = '阿尔法贝塔伽马德尔塔艾普西隆 泽塔伊塔西塔约塔卡帕。';
    final pairs = alignSentences(sourceText: src, trText: tr);
    expect(pairs.length, 1);
    expect(pairs.single.srcStart, 0);
    expect(pairs.single.srcEnd, 1);
    expect(pairs.single.trStart, 0);
    expect(pairs.single.trEnd, 0);
    final res = locateSelection(
      selNorm: normalizeMatchText(tr),
      sourceText: src,
      plainTr: tr,
    );
    expect(res, isNotNull);
    expect(res!.src, <int>[0, 1]);
    expect(res.tr, <int>[0, 0]);
  });

  test('拆分句：原文一句译成两句，悬停任一句高亮整组', () {
    const String src =
        'The committee proposed a new framework for regional cooperation.';
    const String tr = '委员会提出了新框架。用于区域合作。';
    final pairs = alignSentences(sourceText: src, trText: tr);
    expect(pairs.length, 1);
    expect(pairs.single.trStart, 0);
    expect(pairs.single.trEnd, 1);
    final g = alignedGroupForSentence(
      pairs: pairs,
      srcSide: false,
      idx: 1,
      srcCount: 1,
      trCount: 2,
    );
    expect(g.src, <int>[0, 0]);
    expect(g.tr, <int>[0, 1]);
  });

  test('真实 p17_b1：分号不作句界 → 7:7 直接 1:1；Not true 句对应第 3 句', () {
    const String src =
        'Some students see little point in comparative politics. It may be interesting, they say, but it has no applied use. Not true; it can be quite practical. One of the great questions of the early twenty-first century is whether China can turn democratic. Comparative politics can contribute strongly to this question and provide both practical and theoretical knowledge. Without any pat answers, we can show how other countries founded and maintain democracies. Comparativists cannot predict what will happen in China, but they can warn with both positive and negative examples.';
    const String tr =
        '有些学生认为比较政治学意义不大。他们说，这门学科也许有趣，却没有实际用途。事实并非如此；它可以相当实用。二十一世纪初的重大问题之一是：中国能否实现民主化？比较政治学能够有力地回应这一问题，提供既有实用价值又有理论价值的知识。我们无意提供任何现成答案，但能够展示其他国家如何建立并维系民主制度。比较政治学者无法预测中国将会发生什么，但他们可以借助正面和负面事例发出预警。';
    final List<List<int>> ss = splitSentences(src);
    final List<List<int>> ts = splitSentences(tr);
    expect(ss.length, 7);
    expect(ts.length, 7);
    final pairs = alignSentences(sourceText: src, trText: tr);
    expect(pairs.length, 7);
    for (var i = 0; i < 7; i++) {
      expect(pairs[i].srcStart, i);
      expect(pairs[i].trStart, i);
      expect(pairs[i].srcEnd, i);
      expect(pairs[i].trEnd, i);
    }
    final res = locateSelection(
      selNorm: normalizeMatchText('Not true; it can be quite practical.'),
      sourceText: src,
      plainTr: tr,
    );
    expect(res, isNotNull);
    expect(res!.src, <int>[2, 2]);
    expect(res.tr, <int>[2, 2]);
  });
}
