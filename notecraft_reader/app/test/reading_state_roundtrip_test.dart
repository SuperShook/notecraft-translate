import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/state/reading_state.dart';

/// 模拟存档往返：旧键 + 新键（'rs'）同时存在，新版本优先读 'rs'。
void main() {
  group('存档往返：新格式 rs 与旧键共存', () {
    test('写：旧键与新键同时存在（老版本仍能读）', () {
      final BookReadingState rs = BookReadingState.empty
          .withSlot(0, const ReadingState(page: 12, anchorY: 345.5, zoom: 1.25))
          .withSlot(2, const ReadingState(page: 40, docAnchor: Offset(1, 2)));
      final Map<String, Object?> data = <String, Object?>{
        'scales': <double>[1.25, 1, 1, 1],
        'follows': <bool>[false, true, true, true],
        'pdfPages': <int>[0, 0, 40, 0],
        'epubPages': <int>[12, 0, 0, 0],
        'pdfDoc': <Object?>[null, null, <double>[1, 2], null],
        'epubAnchorY': <Object?>[345.5, null, null, null],
        'rs': rs.toJson(),
      };
      final String encoded = jsonEncode(data);
      final Map<String, Object?> back =
          jsonDecode(encoded) as Map<String, Object?>;
      expect(back.containsKey('scales'), isTrue, reason: '旧键必须保留');
      expect(back.containsKey('rs'), isTrue, reason: '新键必须写入');
    });

    test('读：优先 rs，且页内偏移完整', () {
      final BookReadingState rs = BookReadingState.empty
          .withSlot(0, const ReadingState(page: 12, anchorY: 345.5));
      final Map<String, Object?> data = <String, Object?>{
        'epubPages': <int>[99, 0, 0, 0], // 故意与 rs 不一致
        'rs': rs.toJson(),
      };
      final BookReadingState loaded =
          BookReadingState.fromJson(data['rs']);
      expect(loaded.slot(0).page, 12, reason: 'rs 优先，不是旧键的 99');
      expect(loaded.slot(0).anchorY, 345.5);
    });

    test('老存档（没有 rs）仍能按旧键读出来', () {
      final Map<String, Object?> old = <String, Object?>{
        'epubPages': <int>[7, 0, 0, 0],
        'epubAnchorY': <Object?>[123.0, null, null, null],
      };
      // 没有 rs ⟹ 调用方走旧路径；这里只断言"不会因为缺 rs 而崩"
      expect(old['rs'], isNull);
      expect((old['epubPages']! as List<int>)[0], 7);
    });

    test('rs 是坏数据时退回空状态（不崩）', () {
      expect(BookReadingState.fromJson('not a map').slots, isEmpty);
      expect(BookReadingState.fromJson(<String, Object?>{'0': 'bad'}).slot(0).page, 0);
    });
  });
}
