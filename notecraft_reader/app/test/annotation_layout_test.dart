import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/annotation_layout.dart';

void main() {
  group('批注框高度分配（用户规格：不选中平均分，选中变大、其它留下限）', () {
    test('没选中：平均分', () {
      final AnnotationAllocation a = allocateAnnotationHeights(
          count: 3, available: 308, minHeight: 60, gap: 8);
      expect(a.heights.length, 3);
      expect(a.heights.first, closeTo((308 - 16) / 3, 0.01));
      expect(a.total(), closeTo(308 - 16, 0.01));
      expect(a.needsScroll, isFalse);
    });

    test('选中第 2 个：它吃掉剩余，其它保持下限', () {
      final AnnotationAllocation a = allocateAnnotationHeights(
          count: 3, available: 308, minHeight: 60, gap: 8, selected: 1);
      expect(a.heights[1], closeTo(308 - 16 - 120, 0.01));
      expect(a.heights[0], 60);
      expect(a.heights[2], 60);
    });

    test('连下限都放不下：全给下限 + 整列滚动（不压成 0）', () {
      final AnnotationAllocation a = allocateAnnotationHeights(
          count: 6, available: 200, minHeight: 60, gap: 8);
      expect(a.heights.every((double h) => h == 60), isTrue);
      expect(a.needsScroll, isTrue);
    });

    test('只有一个框：拿满', () {
      final AnnotationAllocation a = allocateAnnotationHeights(
          count: 1, available: 300, minHeight: 60);
      expect(a.heights.single, 300);
    });

    test('0 个框：空', () {
      final AnnotationAllocation a = allocateAnnotationHeights(
          count: 0, available: 300, minHeight: 60);
      expect(a.heights, isEmpty);
    });

    test('selected 越界时按"没选中"处理（不崩）', () {
      final AnnotationAllocation a = allocateAnnotationHeights(
          count: 2, available: 200, minHeight: 60, selected: 9);
      expect(a.heights.length, 2);
      expect(a.needsScroll, isFalse);
    });
  });

  group('批注框显示哪一侧（哪边近靠哪边）', () {
    test('高亮在中线左边 → 左边', () {
      expect(
          sideFor(highlightCenterX: 100, pageCenterX: 400),
          AnnotationSide.left);
    });
    test('高亮在中线右边 → 右边', () {
      expect(
          sideFor(highlightCenterX: 700, pageCenterX: 400),
          AnnotationSide.right);
    });
    test('强制左/右模式', () {
      expect(
          sideFor(
              highlightCenterX: 900,
              pageCenterX: 400,
              mode: AnnotationSideMode.left),
          AnnotationSide.left);
      expect(
          sideFor(
              highlightCenterX: 10,
              pageCenterX: 400,
              mode: AnnotationSideMode.right),
          AnnotationSide.right);
    });
    test('只有三种侧位（交替模式已被用户砍掉）', () {
      // 用户 2026-11-17：「不应该只有三种情况吗？左、右、两边」。
      // 「两边」的语义是**逐条**按自己的高亮位置靠边，不是整页判一次。
      expect(AnnotationSideMode.values.length, 3);
      expect(AnnotationSideMode.values.map((AnnotationSideMode m) => m.name),
          <String>['left', 'right', 'nearest']);
    });
  });

  group('缩放时批注栏变宽（有上下限）', () {
    test('放大 → 变宽', () {
      expect(annotationRailWidth(baseWidth: 160, zoom: 1.5), closeTo(240, 0.01));
    });
    test('缩小 → 变窄但不小于下限', () {
      expect(annotationRailWidth(baseWidth: 160, zoom: 0.3), 120);
    });
    test('放很大 → 不超过上限', () {
      expect(annotationRailWidth(baseWidth: 160, zoom: 5), 460);
    });
    test('zoom 非法时退回基准宽', () {
      expect(annotationRailWidth(baseWidth: 160, zoom: 0), 160);
    });
  });
}
