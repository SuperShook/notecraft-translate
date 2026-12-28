import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/translate/wire_protocol.dart';

void main() {
  test('wire 端点/协议名：openai/anthropic/responses；非法回落 openai', () {
    expect(
      wireEndpoint('https://api.x.com/v1/', WireProtocol.openai),
      'https://api.x.com/v1/chat/completions',
    );
    expect(
      wireEndpoint('https://api.anthropic.com/v1', WireProtocol.anthropic),
      'https://api.anthropic.com/v1/messages',
    );
    expect(
      wireEndpoint('https://api.openai.com/v1', WireProtocol.responses),
      'https://api.openai.com/v1/responses',
    );
    expect(wireProtocolFromString('Anthropic'), WireProtocol.anthropic);
    expect(wireProtocolFromString('claude'), WireProtocol.anthropic);
    expect(wireProtocolFromString('responses'), WireProtocol.responses);
    expect(wireProtocolFromString('whatever'), WireProtocol.openai);
  });

  test(
    '请求构造：Anthropic 用 system + messages + x-api-key；Responses 用 input；OpenAI 保持原样',
    () {
      final Map<String, String> ha = wireHeaders(
        WireProtocol.anthropic,
        ' sk-1 ',
      );
      expect(ha['x-api-key'], 'sk-1');
      expect(ha['anthropic-version'], '2023-06-01');
      expect(ha.containsKey('Authorization'), isFalse);
      final Map<String, Object?> ba = wireBody(
        WireProtocol.anthropic,
        model: 'claude',
        system: 'S',
        user: 'U',
        temperature: 0.1,
        maxTokens: 2048,
      );
      expect(ba['system'], 'S');
      expect((ba['messages']! as List).length, 1);
      expect(ba['max_tokens'], 2048);
      final Map<String, Object?> bo = wireBody(
        WireProtocol.openai,
        model: 'm',
        system: 'S',
        user: 'U',
        stream: true,
      );
      expect((bo['messages']! as List).length, 2);
      expect(bo['stream'], isTrue);
      expect(
        wireHeaders(WireProtocol.openai, 'k', stream: true)['Accept'],
        'text/event-stream',
      );
      final Map<String, Object?> br = wireBody(
        WireProtocol.responses,
        model: 'm',
        system: 'S',
        user: 'U',
      );
      expect((br['input']! as List).length, 2);
    },
  );

  test(
    '响应解析：OpenAI choices / Anthropic content[].text / Responses output_text|output[].content[].text；坏结构返回 null',
    () {
      expect(
        parseWireContent(WireProtocol.openai, {
          'choices': [
            {
              'message': {'content': '你好'},
            },
          ],
        }),
        '你好',
      );
      expect(
        parseWireContent(WireProtocol.anthropic, {
          'content': [
            {'type': 'text', 'text': '你好'},
          ],
        }),
        '你好',
      );
      expect(
        parseWireContent(WireProtocol.anthropic, {
          'content': [
            {'type': 'thinking', 'text': 'x'},
          ],
        }),
        isNull,
      );
      expect(
        parseWireContent(WireProtocol.responses, {'output_text': '你好'}),
        '你好',
      );
      expect(
        parseWireContent(WireProtocol.responses, {
          'output': [
            {
              'content': [
                {'type': 'output_text', 'text': '你'},
                {'type': 'output_text', 'text': '好'},
              ],
            },
          ],
        }),
        '你好',
      );
      expect(parseWireContent(WireProtocol.openai, {'choices': []}), isNull);
      expect(parseWireContent(WireProtocol.responses, 'bad'), isNull);
    },
  );
}
