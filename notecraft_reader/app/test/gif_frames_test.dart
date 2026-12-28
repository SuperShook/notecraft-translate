// GIF 动画的两条判据（不依赖真解图，纯算术 + 魔数）：
// ①是不是 GIF；②这一毫秒该显示第几帧。图层只负责挂着解码器按节拍问。
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/gif_frames.dart';

void main() {
  test('isGifBytes：GIF87a/GIF89a 认，其它一律不认', () {
    Uint8List b(String s) => Uint8List.fromList(<int>[...s.codeUnits, 0, 0]);
    expect(isGifBytes(b('GIF89a')), isTrue);
    expect(isGifBytes(b('GIF87a')), isTrue);
    expect(isGifBytes(Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 0, 0, 0])),
        isFalse);
    expect(isGifBytes(b('GIF9a')), isFalse, reason: '长度不足 6 不算');
    expect(isGifBytes(Uint8List(0)), isFalse);
  });

  test('gifFrameIndexIn：按累计时长定位，超出循环回来', () {
    final List<int> d = <int>[100, 50, 150]; // 总 300ms
    expect(gifFrameIndexIn(d, 0), 0);
    expect(gifFrameIndexIn(d, 99), 0);
    expect(gifFrameIndexIn(d, 100), 1, reason: '第二帧起点');
    expect(gifFrameIndexIn(d, 149), 1);
    expect(gifFrameIndexIn(d, 150), 2);
    expect(gifFrameIndexIn(d, 299), 2);
    expect(gifFrameIndexIn(d, 300), 0, reason: '走完一圈回到第一帧');
    expect(gifFrameIndexIn(d, 460), 2, reason: '460 % 300 = 160 ⟹ 第三帧');
  });

  test('gifFrameIndexIn：退化输入不抛（空表/单帧/零时长/负数）', () {
    expect(gifFrameIndexIn(<int>[], 12), 0);
    expect(gifFrameIndexIn(<int>[80], 9999), 0);
    expect(gifFrameIndexIn(<int>[0, 0], 7), 1, reason: '0 时长按 1ms 算');
    // Dart 的 % 对正除数恒返回非负：-50 % 200 = 150 ⟹ 第二帧（永不越界）。
    expect(gifFrameIndexIn(<int>[100, 100], -50), 1);
  });
}
