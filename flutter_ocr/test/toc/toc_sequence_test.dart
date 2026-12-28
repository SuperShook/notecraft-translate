// 页码序列分析 + 粘连行切分的单元测试（纯函数，不碰 PDF / OCR）。
import 'package:flutter_ocr/toc/toc_sequence.dart';
import 'package:flutter_test/flutter_test.dart';

List<TocSeqEntry> _e(List<Object?> pairs) {
  final out = <TocSeqEntry>[];
  for (var i = 0; i < pairs.length; i += 2) {
    out.add(TocSeqEntry(pairs[i] as String, pairs[i + 1] as int?));
  }
  return out;
}

void main() {
  group('序列分析：正常递增', () {
    test('严格递增 -> 全部 keep、可信、无重启段', () {
      final r = analyzeTocSequence(_e(<Object>['a', 1, 'b', 5, 'c', 9, 'd', 20]));
      expect(r.verdicts.every((v) => v.action == TocSeqAction.keep), isTrue);
      expect(r.trustworthy, isTrue);
      expect(r.restarts, isEmpty);
      expect(r.suspiciousCount, 0);
      expect(r.numberedCount, 4);
    });

    test('小噪声（回退 <= noiseTolerance 页）不算可疑', () {
      final r = analyzeTocSequence(_e(<Object>['a', 10, 'b', 12, 'c', 11, 'd', 30]));
      expect(r.suspiciousCount, 0);
      expect(r.trustworthy, isTrue);
    });

    test('没有页码的条目（罗马数字/字母）不参与分析、也不造成断点', () {
      final r = analyzeTocSequence(_e(<Object?>['前言', null, 'a', 1, 'b', 2]));
      expect(r.numberedCount, 2);
      expect(r.suspiciousCount, 0);
      expect(r.trustworthy, isTrue);
      expect(r.verdicts[0].action, TocSeqAction.keep);
    });
  });

  group('序列分析：单个回退点', () {
    test('插在递增序列里的一次回退 -> suspicious(belowRunningMax)，不给重启豁免', () {
      final r = analyzeTocSequence(_e(<Object>['a', 10, 'b', 20, 'c', 5, 'd', 30, 'e', 40]));
      expect(r.verdicts[2].action, TocSeqAction.suspicious);
      expect(r.verdicts[2].reason, TocSeqReason.belowRunningMax);
      expect(r.verdicts[2].expectedAtLeast, 20);
      expect(r.suspiciousCount, 1);
      expect(r.trustworthy, isFalse);
      // 这里不是重启：新段开头马上爬回旧段最大值。
      expect(r.restarts.single.tolerated, isFalse);
      expect(r.restarts.single.fromPage, 5);
      expect(r.restarts.single.entryCount, 3);
    });

    test('回退后原地回到原区间 -> 只罚那一条，后面的都 keep', () {
      final r = analyzeTocSequence(_e(<Object>['a', 100, 'b', 120, 'c', 7, 'd', 130]));
      expect(r.suspiciousIndexes, <int>[2]);
      expect(r.verdicts[3].action, TocSeqAction.keep);
    });
  });

  group('序列分析：合法重启（必须容忍）', () {
    test('书末附录从 1 重新起编 -> 容错，不算可疑', () {
      final r = analyzeTocSequence(
        _e(<Object>['a', 480, 'b', 500, '附录甲', 1, '附录乙', 2, '附录丙', 3]),
      );
      expect(r.suspiciousCount, 0);
      expect(r.trustworthy, isTrue);
      final rs = r.restarts.single;
      expect(rs.tolerated, isTrue);
      expect(rs.startEntry, 2);
      expect(rs.fromPage, 1);
      expect(rs.toPage, 3);
    });

    test('合订本一卷一套编号（新段很长，后段很久以后才超过旧最大值）-> 容错', () {
      final vals = <Object?>[];
      for (var i = 1; i <= 8; i++) {
        vals..add('v1_' + i.toString())..add(i * 30);
      }
      for (var i = 1; i <= 8; i++) {
        vals..add('v2_' + i.toString())..add(i * 30);
      }
      final r = analyzeTocSequence(_e(vals));
      expect(r.suspiciousCount, 0);
      expect(r.restarts.single.tolerated, isTrue);
    });

    test('重启段太短（< minRestartRun）-> 不豁免，按回退处理', () {
      final r = analyzeTocSequence(_e(<Object>['a', 300, 'b', 400, 'x', 2]));
      expect(r.restarts.single.tolerated, isFalse);
    });
  });

  group('序列分析：确定性重复', () {
    test('相邻同标题同页码 -> drop(duplicateOfPrevious)', () {
      final r = analyzeTocSequence(_e(<Object>['第一章', 1, '第一章', 1, '第二章', 9]));
      expect(r.verdicts[1].action, TocSeqAction.drop);
      expect(r.verdicts[1].reason, TocSeqReason.duplicateOfPrevious);
      expect(r.droppedCount, 1);
    });

    test('同标题不同页码（真书里很正常）不丢', () {
      final r = analyzeTocSequence(_e(<Object>['索引', 1, '索引', 9]));
      expect(r.droppedCount, 0);
    });

    test('applyDrops=false 时一个都不丢', () {
      final r = analyzeTocSequence(
        _e(<Object>['第一章', 1, '第一章', 1]),
        config: const TocSequenceConfig(applyDrops: false),
      );
      expect(r.droppedCount, 0);
    });
  });

  group('粘连行切分（不靠版面几何）', () {
    test('[左标题][左页码][右标题][右页码] -> 在左页码之后切开', () {
      final s = splitStickyLine(<String>['序', '1', '日常养护', '68'], prevMax: 0);
      expect(s, isNotNull);
      expect(s!.splitAt, 2);
      expect(s.leftPage, 1);
      expect(s.rightPage, 68);
    });

    test('单调性否决：左页码小于上一条的页码 -> 不切', () {
      final stats = TocParseStats();
      final s = splitStickyLine(<String>['序', '1', '日常养护', '68'], prevMax: 40, stats: stats);
      expect(s, isNull);
      expect(stats.stickyVetoes, 1);
      expect(stats.stickySplits, 0);
    });

    test('单调性否决：右页码小于左页码 -> 不切', () {
      expect(splitStickyLine(<String>['甲', '80', '乙', '20'], prevMax: 0), isNull);
    });

    test('点号线页码长在块尾也能切', () {
      final s = splitStickyLine(<String>[
        '适当的张紧力．．．．．．439',
        '控制张力的传动装置．．．．．52',
      ], prevMax: 0);
      expect(s, isNull, reason: '右页码 52 < 左页码 439，单调性否决');
      final ok = splitStickyLine(<String>[
        '适当的张紧力．．．．．．439',
        '控制张力的传动装置．．．．．512',
      ], prevMax: 0);
      expect(ok, isNotNull);
      expect(ok!.splitAt, 1);
      expect(ok.leftPage, 439);
      expect(ok.rightPage, 512);
    });

    test('只有一个页码的行不切（正常行）', () {
      expect(splitStickyLine(<String>['第一章 绪论', '15']), isNull);
    });

    test('两个页码但行尾不是页码 -> 不切', () {
      expect(splitStickyLine(<String>['12', '标题', '34', '尾巴']), isNull);
    });

    test('两个页码之间没有标题 -> 不切', () {
      expect(splitStickyLine(<String>['标题', '1', '68']), isNull);
    });
  });
}
