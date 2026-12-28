import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/pdf/ttf_subset.dart';

/// TTF 子集化：只验证「产出结构合理 + 体积下降」。
/// 字形是否渲染正确由外部 fontTools 复核（见 docs/导出态完成-涂白与真字体译文.md）。
void main() {
  final fontFile = <String>[
    r'C:\Windows\Fonts\simhei.ttf',
  ].map((p) => File(p)).firstWhere((f) => f.existsSync(),
      orElse: () => File('__missing__'));

  group('TTF 子集化', () {
    test('只留指定码位，体积大幅下降', () {
      if (!fontFile.existsSync()) {
        markTestSkipped('缺 simhei.ttf');
        return;
      }
      final src = fontFile.readAsBytesSync();
      // 一页论文量级的字符集
      const text = 'DNA 损伤检验点是一个信号转导通路，它监测完整性并在发生时延缓细胞周期进程。';
      final cps = text.runes.toSet();
      final r = subsetTrueType(src, cps);

      expect(r.ok, isTrue, reason: '子集化不该失败');
      expect(r.bytes!.length, lessThan(src.length ~/ 10),
          reason: '应有 10 倍以上压缩');
      expect(r.glyphCount, greaterThan(cps.length),
          reason: '字形数应不少于码位数（含 .notdef 与复合组件）');
      expect(r.glyphCount, lessThan(cps.length * 3 + 8),
          reason: '不该把整本字体的字形都带上');
      expect(r.missingCodePoints, isEmpty, reason: '这些字 simhei 都有');

      // 写出到文件，供 fontTools 复核
      File('../.tmp/abtest/subset_dart.ttf').writeAsBytesSync(r.bytes!);
    });

    test('码位为空时仍产出可用字体（只有 .notdef）', () {
      if (!fontFile.existsSync()) {
        markTestSkipped('缺 simhei.ttf');
        return;
      }
      final r = subsetTrueType(fontFile.readAsBytesSync(), <int>{});
      expect(r.ok, isTrue);
      expect(r.glyphCount, 1, reason: '只剩 .notdef');
    });

    test('源字节不是 TTF -> 返回失败，不抛', () {
      final r = subsetTrueType(Uint8List.fromList(<int>[1, 2, 3, 4]), <int>{65});
      expect(r.ok, isFalse);
    });

    test('已知缺失的码位被记录', () {
      if (!fontFile.existsSync()) {
        markTestSkipped('缺 simhei.ttf');
        return;
      }
      // U+E000 是私用区，simhei 通常没有
      final r = subsetTrueType(fontFile.readAsBytesSync(), <int>{0x4E2D, 0xE000});
      expect(r.ok, isTrue);
      expect(r.missingCodePoints, contains(0xE000));
    });
  });
}
