import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/word_cells.dart';

void main() {
  test('中点法：首尾固定 0/1000，中间取相邻中心的中点', () {
    // 3 个字，帧号 0/40/80，总帧 100 → 中心 0/400/800
    final cells = midpointCellsFromFrames(frames: [0, 40, 80], lineTxtLen: 100);
    expect(cells.length, 3);
    expect(cells.first.first, 0);
    expect(cells.last.last, 1000);
    // bounds[1] = (0+400)/2 = 200，bounds[2] = (400+800)/2 = 600
    expect(cells[0], [0, 200]);
    expect(cells[1], [200, 600]);
    expect(cells[2], [600, 1000]);
  });

  test('中点法：帧号密集处格子窄、稀疏处格子宽', () {
    // 4 个字：帧 0/10/20/80，总帧 100 → 中心 0/100/200/800
    // bounds = [0, 50, 150, 500, 1000]，宽度 = 50/100/350/500
    final cells = midpointCellsFromFrames(frames: [0, 10, 20, 80], lineTxtLen: 100);
    final w0 = cells[0][1] - cells[0][0];
    final w1 = cells[1][1] - cells[1][0];
    final w2 = cells[2][1] - cells[2][0];
    expect(w0, 50);
    expect(w1, 100);
    expect(w2, 350);
    expect(w2, greaterThan(w1));
    expect(w1, greaterThan(w0));
  });

  test('中点法：空输入返回空', () {
    expect(midpointCellsFromFrames(frames: const [], lineTxtLen: 0), isEmpty);
  });

  test('切词：中英文切换断开', () {
    final cps = 'AB中文'.runes.toList();
    final runs = wordRunsFromFrames(frames: [0, 2, 4, 6], cps: cps);
    expect(runs.length, 2);
    expect(runs[0], [0, 2]);
    expect(runs[1], [2, 4]);
  });

  test('切词：帧差 > 5 断开（NA 帧差 4 不断）', () {
    final cps = 'NA'.runes.toList();
    // 帧差 4 → 官方阈值 > 5 不满足 → 同一个词
    final runs = wordRunsFromFrames(frames: [0, 4], cps: cps);
    expect(runs.length, 1);
    // 帧差 6 → 断开
    final runs2 = wordRunsFromFrames(frames: [0, 6], cps: cps);
    expect(runs2.length, 2);
  });

  test('切词：汉字连续不断开', () {
    final cps = '中文测试'.runes.toList();
    final runs = wordRunsFromFrames(frames: [0, 2, 4, 6], cps: cps);
    expect(runs.length, 1);
    expect(runs[0], [0, 4]);
  });
}
