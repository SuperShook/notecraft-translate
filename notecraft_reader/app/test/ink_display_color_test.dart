// 深色（反色）主题的墨色显示映射：只反转中性色的明度（HSL invert-lightness）。
// 用户两次纠正：①黑白不是纯色，不能判等于 #000/#FFF；②别自己发明算法，用现成的。
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_display_color.dart';

double _light(Color c) => HSLColor.fromColor(c).lightness;
double _sat(Color c) => HSLColor.fromColor(c).saturation;

void main() {
  test('纯黑↔纯白互换', () {
    final Color w = invertBlackWhiteColor(const Color(0xFF000000));
    expect(w.toARGB32(), 0xFFFFFFFF);
    expect(invertBlackWhiteColor(const Color(0xFFFFFFFF)).toARGB32(),
        0xFF000000);
  });

  test('不纯的黑白也反转（用户纠正：不能只认纯黑纯白）', () {
    for (final int v in <int>[0xFF1F1F1F, 0xFF1C1917, 0xFF2B2B2B, 0xFFEEEEEE]) {
      final Color c = Color(v);
      final Color o = invertBlackWhiteColor(c);
      expect((_light(o) - (1.0 - _light(c))).abs() < 0.02, isTrue,
          reason: '明度要取反：' + v.toRadixString(16));
      expect((_sat(o) - _sat(c)).abs() < 0.02, isTrue,
          reason: '中性色反明度时饱和度不变');
    }
  });

  test('有饱和度的颜色一个像素都不动', () {
    for (final int v in <int>[
      0xFFE53935, // 红
      0xFF2F6FEB, // 截图框蓝 / 预设蓝
      0xFF43A047, // 绿
      0xFF8E24AA, // 紫
      0xFFFB8C00, // 橙
      0xFFFFEB3B, // 荧光黄（饱和度极高）
    ]) {
      expect(invertBlackWhiteColor(Color(v)).toARGB32(), v);
    }
  });

  test('中间灰取反等于原样（L=0.5 是不动点）', () {
    final Color g = invertBlackWhiteColor(const Color(0xFF808080));
    expect((_light(g) - 0.5).abs() < 0.02, isTrue);
  });

  test('alpha 跟着走：半透明墨不会因为反色变实', () {
    final Color o = invertBlackWhiteColor(const Color(0x80202020));
    expect(o.a, closeTo(Color(0x80202020).a, 0.01));
  });
}