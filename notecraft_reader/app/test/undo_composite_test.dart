import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/history/undoable_step.dart';

class _Move implements UndoableStep {
  _Move(this.name, this.log, {this.page = 0, this.board});
  final String name;
  final List<String> log;
  final int page;
  final String? board;
  @override
  String get what => '移动';
  @override
  Set<int> get pages => <int>{page};
  @override
  Set<String> get books => const <String>{'bk'};
  @override
  String? get boardLabel => board;
  @override
  void revert() => log.add('revert-' + name);
  @override
  void apply() => log.add('apply-' + name);
}

void main() {
  test('组合动作：一次操作只一步，撤销按逆序回滚', () {
    final List<String> log = <String>[];
    final CompositeStep step = CompositeStep(what: '移动', children: <UndoableStep>[
      _Move('a', log),
      _Move('b', log, page: 3),
      _Move('c', log),
    ]);
    step.revert();
    step.apply();
    // ignore: avoid_print
    print('COMPOSITE pages=' + step.pages.toString() +
        ' labels=' + step.boardLabel.toString() +
        ' log=' + log.join(','));
    expect(step.pages, <int>{0, 3}, reason: '页号取并集');
    expect(step.boardLabel, isNull, reason: '混合容器不写画布名');
    expect(log, <String>[
      'revert-c', 'revert-b', 'revert-a', // 逆序回滚
      'apply-a', 'apply-b', 'apply-c', // 正序应用
    ]);
  });
}
