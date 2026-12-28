import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/bridge/clipboard_read_back.dart';

/// 假的系统层：不碰真实窗口/剪贴板。
class _FakeActuator {
  _FakeActuator({
    this.activateResult = true,
    required this.initialClipboard,
    this.answer = '这是 AI 的回答',
    this.seqChangesAfterPolls = 2,
    this.throwOnSend = false,
  });

  final bool activateResult;
  final String? initialClipboard;
  final String answer;
  final int seqChangesAfterPolls;
  final bool throwOnSend;

  int seq = 10;
  int polls = 0;
  String? clipboard;
  String? restoredTo;
  bool activated = false;
  List<String> sentKeys = <String>[];

  BridgeActuator get actuator => BridgeActuator(
        activateWindow: (String hint) async {
          activated = true;
          return activateResult;
        },
        sendKeys: (List<String> chords) async {
          if (throwOnSend) throw StateError('send failed');
          sentKeys = chords;
          clipboard = null; // 模拟"复制后剪贴板还没有内容"
        },
        readClipboard: () async => clipboard ?? initialClipboard,
        writeClipboard: (String text) async {
          // 第一次是恢复原剪贴板
          restoredTo = text;
          clipboard = text;
        },
        clipboardSequence: () async {
          // 模拟"目标应用完成复制"：第 N 次查询后剪贴板被写入，序列号 +1。
          polls++;
          if (polls >= seqChangesAfterPolls) {
            if (clipboard != answer) {
              clipboard = answer;
              seq++;
            }
          }
          return seq;
        },
      );
}

void main() {
  group('ClipboardReadBack：从外部窗口把答案收回来', () {
    test('成功：激活窗口、发 Ctrl+A/C、按序列号变化取到内容、恢复原剪贴板', () async {
      final _FakeActuator fake = _FakeActuator(
        initialClipboard: '用户原来的内容',
        answer: '这是 AI 的回答',
      );
      final ClipboardReadBack rb = ClipboardReadBack(
        actuator: fake.actuator,
        timeout: const Duration(milliseconds: 600),
        pollInterval: const Duration(milliseconds: 20),
      );

      final ReadBackResult r = await rb.fetch(windowHint: '豆包');
      expect(r.ok, isTrue);
      expect(r.text, '这是 AI 的回答');
      expect(fake.activated, isTrue);
      expect(fake.sentKeys, <String>['ctrl+a', 'ctrl+c']);
      expect(fake.restoredTo, '用户原来的内容', reason: '必须恢复用户剪贴板');
    });

    test('抢不到前台：直接失败，不动剪贴板', () async {
      final _FakeActuator fake = _FakeActuator(
        activateResult: false,
        initialClipboard: 'x',
      );
      final ClipboardReadBack rb = ClipboardReadBack(actuator: fake.actuator);
      final ReadBackResult r = await rb.fetch(windowHint: '元宝');
      expect(r.ok, isFalse);
      expect(r.message, contains('切'));
      expect(fake.sentKeys, isEmpty);
    });

    test('超时：序列号一直不变 → 失败而不是抛异常', () async {
      final _FakeActuator fake = _FakeActuator(
        initialClipboard: 'old',
        seqChangesAfterPolls: 999,
      );
      final ClipboardReadBack rb = ClipboardReadBack(
        actuator: fake.actuator,
        timeout: const Duration(milliseconds: 120),
        pollInterval: const Duration(milliseconds: 20),
      );
      final ReadBackResult r = await rb.fetch(windowHint: '豆包');
      expect(r.ok, isFalse);
      expect(r.message, contains('没有取到'));
      expect(fake.restoredTo, 'old');
    });

    test('发送按键抛异常：返回失败并仍然恢复剪贴板', () async {
      final _FakeActuator fake = _FakeActuator(
        initialClipboard: 'keep me',
        throwOnSend: true,
      );
      final ClipboardReadBack rb = ClipboardReadBack(actuator: fake.actuator);
      final ReadBackResult r = await rb.fetch(windowHint: '豆包');
      expect(r.ok, isFalse);
      expect(fake.restoredTo, 'keep me');
    });

    test('清洗：合并多余空行、去首尾空白，不改写内容', () {
      final ClipboardReadBack rb = ClipboardReadBack(
        actuator: _FakeActuator(initialClipboard: null).actuator,
      );
      expect(rb.cleanAnswer('\n\n第一段\n\n\n\n第二段\n\n'), '第一段\n\n第二段');
      expect(rb.cleanAnswer('   '), '');
    });

    test('清洗：超长内容截断并标注', () {
      final ClipboardReadBack rb = ClipboardReadBack(
        actuator: _FakeActuator(initialClipboard: null).actuator,
        maxChars: 10,
      );
      final String out = rb.cleanAnswer('a' * 50);
      expect(out.length, lessThan(40));
      expect(out, contains('已截断'));
    });
  });
}
