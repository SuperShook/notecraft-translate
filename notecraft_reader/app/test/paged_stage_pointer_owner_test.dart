import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_stage_pointer_owner.dart';

void main() {
  test('fresh claim wins over a stale overlapping target', () {
    final owner = PagedStagePointerOwner();
    Rect oldPaper = const Rect.fromLTWH(0, 0, 100, 100);
    owner.updateTarget(PagedStagePaperHitTarget(
      id: 'stale', page: 0, rect: oldPaper, measureRect: () => oldPaper,
    ));
    owner.updateTarget(PagedStagePaperHitTarget(
      id: 'current', page: 1, rect: const Rect.fromLTWH(0, 0, 100, 100),
      measureRect: () => const Rect.fromLTWH(0, 0, 100, 100),
    ));
    oldPaper = const Rect.fromLTWH(0, -120, 100, 100);
    expect(owner.hitTest(const Offset(50, 50))?.id, 'current');
    expect(owner.targets.map((target) => target.id), containsAll(<String>['stale', 'current']));
    expect(owner.targets, hasLength(2));
    expect(owner.hitTest(const Offset(50, -70))?.id, 'stale');
  });

  test('detached geometry getter stops matching without deleting live paper', () {
    final owner = PagedStagePointerOwner();
    Rect? detachedPaper = const Rect.fromLTWH(0, 0, 100, 100);
    owner.updateTarget(PagedStagePaperHitTarget(
      id: 'detached', page: 0, rect: detachedPaper,
      measureRect: () => detachedPaper,
    ));
    owner.updateTarget(const PagedStagePaperHitTarget(
      id: 'live', page: 1, rect: Rect.fromLTWH(120, 0, 100, 100),
    ));
    detachedPaper = null;
    expect(owner.hitTest(const Offset(50, 50)), isNull);
    expect(owner.hitTest(const Offset(170, 50))?.id, 'live');
    expect(owner.targets.map((target) => target.id), contains('live'));
  });
  test('single stage 只命中自己的纸', () {
    final owner = PagedStagePointerOwner();
    owner.updateTargets(const <PagedStagePaperHitTarget>[
      PagedStagePaperHitTarget(id: 'a', page: 4, rect: Rect.fromLTWH(10, 20, 100, 200)),
    ]);
    expect(owner.hitTest(const Offset(20, 30))?.page, 4);
    expect(owner.hitTest(const Offset(0, 0)), isNull);
  });

  test('spread stage 左右纸各自唯一命中', () {
    final owner = PagedStagePointerOwner();
    owner.updateTargets(const <PagedStagePaperHitTarget>[
      PagedStagePaperHitTarget(id: 'a', page: 4, column: 0, rect: Rect.fromLTWH(0, 0, 100, 200)),
      PagedStagePaperHitTarget(id: 'a', page: 5, column: 1, rect: Rect.fromLTWH(103, 0, 100, 200)),
    ]);
    expect(owner.hitTest(const Offset(50, 50))?.page, 4);
    expect(owner.hitTest(const Offset(150, 50))?.page, 5);
    expect(owner.hitTest(const Offset(101, 50)), isNull,
        reason: '纸缝不能随机归属');
  });

  test('纸边容差只在严格命中失败后生效', () {
    final owner = PagedStagePointerOwner(edgeTolerance: 8);
    owner.updateTargets(const <PagedStagePaperHitTarget>[
      PagedStagePaperHitTarget(id: 'a', page: 4, rect: Rect.fromLTWH(0, 0, 100, 100)),
    ]);
    expect(owner.hitTest(const Offset(-4, 50))?.page, 4);
    expect(owner.hitTest(const Offset(-20, 50)), isNull);
  });

  test('两个相邻纸的容差重叠返回 null，不随机抢 owner', () {
    final owner = PagedStagePointerOwner(edgeTolerance: 8);
    owner.updateTargets(const <PagedStagePaperHitTarget>[
      PagedStagePaperHitTarget(id: 'a', page: 4, rect: Rect.fromLTWH(0, 0, 100, 100)),
      PagedStagePaperHitTarget(id: 'a', page: 5, rect: Rect.fromLTWH(110, 0, 100, 100)),
    ]);
    expect(owner.hitTest(const Offset(105, 50)), isNull);
  });

  test('已卸载纸张不会继续作为陈旧 owner 命中', () {
    final owner = PagedStagePointerOwner();
    owner.updateTargets(const <PagedStagePaperHitTarget>[
      PagedStagePaperHitTarget(
          id: 'old', page: 4, rect: Rect.fromLTWH(0, 0, 100, 100)),
      PagedStagePaperHitTarget(
          id: 'live', page: 5, rect: Rect.fromLTWH(120, 0, 100, 100)),
    ]);
    owner.removeTarget('old');
    expect(owner.hitTest(const Offset(50, 50)), isNull);
    expect(owner.hitTest(const Offset(150, 50))?.page, 5);
  });
}
