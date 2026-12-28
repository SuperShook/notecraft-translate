// splitRatio 持久化（照 BookxNote 的 QSplitter::saveState）。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/settings/global_settings.dart';

void main() {
  test('默认 0.5（等分）', () {
    expect(const GlobalSettings().splitRatio, 0.5);
  });

  test('往返一致', () {
    const GlobalSettings a = GlobalSettings(splitRatio: 0.32);
    expect(GlobalSettings.fromJson(a.toJson()).splitRatio, 0.32);
  });

  test('越界被夹进 0.15-0.85（再窄那一格放不下一页）', () {
    expect(
        GlobalSettings.fromJson(<String, Object?>{'splitRatio': 0.01})
            .splitRatio,
        0.15);
    expect(
        GlobalSettings.fromJson(<String, Object?>{'splitRatio': 0.99})
            .splitRatio,
        0.85);
  });

  test('坏值退回默认，不抛', () {
    expect(
        GlobalSettings.fromJson(<String, Object?>{'splitRatio': 'x'})
            .splitRatio,
        0.5);
    expect(
        GlobalSettings.fromJson(<String, Object?>{'splitRatio': double.nan})
            .splitRatio,
        0.5);
  });

  test('缺键退回默认（旧存档没有这个键）', () {
    expect(GlobalSettings.fromJson(<String, Object?>{}).splitRatio, 0.5);
  });
}