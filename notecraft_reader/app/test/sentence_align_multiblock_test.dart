import 'package:flutter_ocr/ocr/translate/text_match.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/translate_view/sentence_align.dart';

void main() {
  const String b4Src =
      r"""Brazil’s generals, for example, gradually “decompressed” their authoritarian system into stable democracy, demonstrating that such transi tions are possible. Louis XVI, on the other hand, waited until too late to allow a National Assembly. The result was the French Revolution and instabil ity ever since. Beijing has already assimilated the lesson of the Soviet collapse, namely, the Soviet tendency to petrify until the system cracked. China’s leadership has been far more flexible, practicing an “adaptive authoritarianism” that gives way in the face of mass unrest.""";
  const String b4Tr =
      r"""例如，巴西的将军们逐步对其威权体制进行“解压”，使之转向稳定的民主，这表明此类转型是可能的。另一方面，路易十六等到时机已晚才允许召开国民议会，结果引发了法国大革命，此后法国就一直动荡不安。北京已经汲取了苏联解体的教训：苏联的倾向是僵化停滞，直到体制崩溃。中国领导层则远为灵活，实行一种“适应性威权主义”，在面临大规模动荡时作出让步。""";
  const String b3Src =
      r"""Accordingly, Countries and Concepts includes a good deal of fundamental vocabulary and concepts, buttressed by many examples. It is dedicated to Kant’s injunction that concepts must never be separated from percepts. It is readable. Many students neglect assigned readings; with Countries and Concepts, they cannot make the excuse that the reading is long or boring.""";
  const String b3Tr =
      r"""因此，《国家与概念》包含大量基本词汇和概念，并以许多例子加以支撑。它致力于康德的一条训诫：概念绝不能与知觉分离。它可读性强。许多学生忽视指定阅读；有了《国家与概念》，他们就不能以阅读材料冗长或枯燥为借口。""";
  const String b1Src =
      r"""Some students see little point in compara tive politics. It may be interesting, they say, but it has no applied use. Not true; it can be quite practical. One of the great questions of the early twenty-first century is whether China can turn democratic. Comparative politics can con tribute strongly to this question and provide both practical and theoretical knowledge. Without any pat answers, we can show how other countries founded and maintain democracies. Comparativ ists cannot predict what will happen in China, but they can warn with both positive and negative examples.""";
  const String b1Tr =
      r"""有些学生认为比较政治学意义不大。他们说，这门学科也许有趣，却没有实际用途。事实并非如此；它可以相当实用。二十一世纪初的重大问题之一是：中国能否实现民主化？比较政治学能够有力地回应这一问题，提供既有实用价值又有理论价值的知识。我们无意提供任何现成答案，但能够展示其他国家如何建立并维系民主制度。比较政治学者无法预测中国将会发生什么，但他们可以借助正面和负面事例发出预警。""";
  const String selB4TailToB3 = r"""另一方面，路易十六等到时机已晚才允许召开国民议会，结果引发了法国大革命，此后法国就一直动荡不安。北京已经汲取了苏联解体的教训：苏联的倾向是僵化停滞，直到体制崩溃。中国领导层则远为灵活，实行一种“适应性威权主义”，在面临大规模动荡时作出让步。
因此，《国家与概念》包含大量基本词汇和概念，并以许多例子加以支撑。它致力于康德的一条训诫：概念绝不能与知觉分离。它可读性强。许多学生忽视指定阅读；有了《国家与概念》，他们就不能以阅读材料冗长或枯燥为借口。""";
  test('跨块跨栏选区同时命中 b4 尾段 + b3 全段，不误中 b1', () {
    final hits = locateSelectionInBlocks(
      selText: selB4TailToB3,
      blocks: const <SelectionBlockText>[
        SelectionBlockText(b1Src, b1Tr),
        SelectionBlockText(b4Src, b4Tr),
        SelectionBlockText(b3Src, b3Tr),
      ],
    );
    final ids = hits.map((h) => h.blockIndex).toList();
    expect(ids.contains(1), isTrue, reason: 'b4 命中（选区从 b4 句中间开始）');
    expect(ids.contains(2), isTrue, reason: 'b3 全段命中（跨栏第二块）');
    expect(ids.contains(0), isFalse, reason: 'b1 不应被误命中');
    final hitB4 = hits.firstWhere((h) => h.blockIndex == 1);
    // 译文 b4 句子：0 例如…可能的。 1 另一方面…动荡不安。 2 北京已经…体制崩溃。 3 中国领导层…让步。
    expect(hitB4.trStart, greaterThanOrEqualTo(1));
    expect(hitB4.trEnd, greaterThanOrEqualTo(2));
    // 源句 1-2（Louis XVI… / The result…）是译文句 1 的 2:1 对齐组
    expect(hitB4.srcStart, greaterThanOrEqualTo(1));
    expect(hitB4.srcEnd, greaterThanOrEqualTo(2));
  });
  test('只选 b3 全段时不命中 b4/b1', () {
    final hits = locateSelectionInBlocks(
      selText: b3Tr,
      blocks: const <SelectionBlockText>[
        SelectionBlockText(b1Src, b1Tr),
        SelectionBlockText(b4Src, b4Tr),
        SelectionBlockText(b3Src, b3Tr),
      ],
    );
    expect(hits.length, 1);
    expect(hits.single.blockIndex, 2);
  });
  test('无换行拼接的跨块选区仍能命中两块', () {
    final flat = selB4TailToB3.replaceAll('\n', '');
    final hits = locateSelectionInBlocks(
      selText: flat,
      blocks: const <SelectionBlockText>[
        SelectionBlockText(b1Src, b1Tr),
        SelectionBlockText(b4Src, b4Tr),
        SelectionBlockText(b3Src, b3Tr),
      ],
    );
    expect(
      hits.map((h) => h.blockIndex).toSet().containsAll(<int>[1, 2]),
      isTrue,
    );
  });

  test('真实 p17_b4：5 句译成 4 句，DP 把原文 1-2 句配给译文第 2 句', () {
    final pairs = alignSentences(sourceText: b4Src, trText: b4Tr);
    expect(pairs.length, 4);
    expect(pairs[0].srcStart, 0);
    expect(pairs[0].srcEnd, 0);
    expect(pairs[1].srcStart, 1);
    expect(pairs[1].srcEnd, 2);
    expect(pairs[1].trStart, 1);
    expect(pairs[1].trEnd, 1);
    expect(pairs[2].srcStart, 3);
    expect(pairs[2].trStart, 2);
    expect(pairs[3].srcStart, 4);
    expect(pairs[3].trStart, 3);
  });
}
