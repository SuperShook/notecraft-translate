import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/bridge/external_bridge.dart';

void main() {
  group('ExternalBridge：URL Scheme / 命令行 / 剪贴板', () {
    late List<(String, List<String>)> calls;
    late List<String> clipboard;
    late ExternalBridge bridge;

    setUp(() {
      calls = <(String, List<String>)>[];
      clipboard = <String>[];
      bridge = ExternalBridge(
        runProcess: (String exe, List<String> args) async {
          calls.add((exe, args));
          return true;
        },
        setClipboard: (String t) async => clipboard.add(t),
      );
    });

    test('URL Scheme：欧路走 cmd start，文本做 URI 编码', () async {
      const BridgeTarget t = BridgeTarget(
        id: 'eudic',
        name: '欧路词典',
        mode: BridgeMode.urlScheme,
        template: 'eudic://dict/%s',
      );
      final BridgeResult r = await bridge.invoke(t, 'hello world');
      expect(r.ok, isTrue);
      expect(calls, hasLength(1));
      expect(calls.first.$1, 'cmd');
      expect(calls.first.$2, <String>['/c', 'start', '', 'eudic://dict/hello world']);
    });

    test('命令行：模板带引号时参数整体保留', () async {
      const BridgeTarget t = BridgeTarget(
        id: 'goldendict',
        name: 'GoldenDict',
        mode: BridgeMode.command,
        template: 'goldendict.exe "%s"',
      );
      final BridgeResult r = await bridge.invoke(t, 'photosynthesis');
      expect(r.ok, isTrue);
      expect(calls.first.$1, 'goldendict.exe');
      expect(calls.first.$2, <String>['photosynthesis']);
    });

    test('剪贴板：写进剪贴板并要求宿主粘贴', () async {
      const BridgeTarget t = BridgeTarget(
        id: 'doubao',
        name: '豆包',
        mode: BridgeMode.clipboard,
        windowHint: '豆包',
        supportsReadBack: true,
      );
      final BridgeResult r = await bridge.invoke(t, '解释一下这段话');
      expect(r.ok, isTrue);
      expect(r.needsPaste, isTrue);
      expect(clipboard, <String>['解释一下这段话']);
    });

    test('空文本不调用任何外部应用', () async {
      const BridgeTarget t = BridgeTarget(
        id: 'eudic',
        name: '欧路词典',
        mode: BridgeMode.urlScheme,
        template: 'eudic://dict/%s',
      );
      final BridgeResult r = await bridge.invoke(t, '   ');
      expect(r.ok, isFalse);
      expect(calls, isEmpty);
    });

    test('模板缺 %s 时返回失败，而不是拼一个错命令', () async {
      const BridgeTarget t = BridgeTarget(
        id: 'broken',
        name: '坏配置',
        mode: BridgeMode.command,
        template: 'goldendict.exe',
      );
      final BridgeResult r = await bridge.invoke(t, 'word');
      expect(r.ok, isFalse);
      expect(calls, isEmpty);
    });

    test('进程失败不抛异常，只返回失败', () async {
      final ExternalBridge failing = ExternalBridge(
        runProcess: (String e, List<String> a) async => false,
        setClipboard: (String t) async {},
      );
      const BridgeTarget t = BridgeTarget(
        id: 'eudic',
        name: '欧路词典',
        mode: BridgeMode.urlScheme,
        template: 'eudic://dict/%s',
      );
      final BridgeResult r = await failing.invoke(t, 'word');
      expect(r.ok, isFalse);
      expect(r.message, isNotEmpty);
    });

    test('预置目标齐全，且词典类不需要回读、AI 类需要回读', () {
      expect(bridgePresetById('eudic')!.supportsReadBack, isFalse);
      expect(bridgePresetById('doubao')!.supportsReadBack, isTrue);
      expect(bridgePresetById('yuanbao')!.windowHint, '元宝');
      expect(bridgePresetById('nope'), isNull);
      for (final BridgeTarget t in kBridgePresets) {
        expect(t.isUsable, isTrue, reason: '${t.id} 的模板必须能代入文本');
      }
    });
  });
}
