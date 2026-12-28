import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/serial_queue.dart';

void main() {
  group('T07 Q22 · 读改写必须串行（SerialQueue）', () {
    test('并发进入时实际按顺序执行（不会交错）', () async {
      final SerialQueue q = SerialQueue();
      final List<String> log = <String>[];
      Future<void> job(int i) => q.run<void>(() async {
            log.add('start$i');
            await Future<void>.delayed(const Duration(milliseconds: 10));
            log.add('end$i');
          });
      await Future.wait(<Future<void>>[job(1), job(2), job(3)]);
      expect(log, <String>[
        'start1', 'end1',
        'start2', 'end2',
        'start3', 'end3',
      ]);
    });

    test('模拟索引丢失：串行后三条都在；不串行会丢', () async {
      final SerialQueue q = SerialQueue();
      final List<String> index = <String>[];
      Future<void> add(String k) => q.run<void>(() async {
            final List<String> snapshot = List<String>.of(index);
            await Future<void>.delayed(const Duration(milliseconds: 5));
            snapshot.add(k);
            index
              ..clear()
              ..addAll(snapshot);
          });
      await Future.wait(<Future<void>>[add('a'), add('b'), add('c')]);
      expect(index, <String>['a', 'b', 'c']);
    });

    test('一个操作抛异常，不影响后续排队者', () async {
      final SerialQueue q = SerialQueue();
      final Future<void> bad = q.run<void>(() async => throw StateError('boom'));
      final Future<int> good = q.run<int>(() async => 42);
      await expectLater(bad, throwsStateError);
      expect(await good, 42);
    });

    test('pending 计数看得见排队情况', () async {
      final SerialQueue q = SerialQueue();
      final Future<void> a =
          q.run<void>(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      final Future<void> b = q.run<void>(() => Future<void>.value());
      expect(q.pending, greaterThanOrEqualTo(1));
      await Future.wait(<Future<void>>[a, b]);
      expect(q.pending, 0);
    });
  });
}
