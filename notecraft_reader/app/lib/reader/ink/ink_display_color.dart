// 深色（反色）主题下的墨色**显示**映射：只反转中性色的明度。
//
// 用的就是深色模式通行的 invert-lightness 做法（HSL 明度取反），Flutter 自带
// [HSLColor] 这件标准工具 —— 不自己发明彩度/亮度阈值表：
//   · 饱和度 < [kInkNeutralSaturationMax] 视为黑/白/灰（含 0xFF1C1917 这种石灰
//     黑、纸色米白这类「不纯的黑白」），明度换成 1 - L；
//   · 有饱和度的（红蓝绿紫橙预设、荧光黄、固定蓝框色）原样返回，一个像素不动。
// alpha 由 [HSLColor.fromColor] 带过来，压感笔迹的半透明边缘不会变实。
//
// 只用于**画**：存档里存的仍是落笔那一刻的颜色，换回浅色主题即原样。
import 'package:flutter/painting.dart';

/// 饱和度门槛：低于它就算「中性色」（黑/白/灰）。
/// HSL 的 S 对纯黑纯白都是 0，对 0xFF1C1917 约 0.07，对大红/荧光黄接近 1。
const double kInkNeutralSaturationMax = 0.15;

Color invertBlackWhiteColor(Color c) {
  final HSLColor hsl = HSLColor.fromColor(c);
  if (hsl.saturation >= kInkNeutralSaturationMax) return c;
  return hsl.withLightness(1.0 - hsl.lightness).toColor();
}