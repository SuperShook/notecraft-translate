import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/ai_presets.dart';
import 'package:notecraft/translate_view/live_translate.dart';
import 'package:notecraft/reader/lookup/providers/ai_translate.dart';

void main() {
  test(
    '重试分级：408/429/5xx/超时/断连=transient；400/401/402/403/404=fatal；审核拒答=other',
    () {
      for (final String e in <String>[
        'HTTP 408 Request Timeout',
        'HTTP 429 Too Many Requests',
        'HTTP 500 Internal Server Error',
        'HTTP 502 Bad Gateway',
        'HTTP 503 Service Unavailable',
        'TimeoutException after 0:02:00.000000',
        'Connection closed before full header was received',
        'SocketException: Connection reset by peer',
        '翻译接口没有返回（网络错误 / 密钥无效 / 额度用完）',
      ]) {
        expect(classifyApiFailure(e), ApiFailureKind.transient, reason: e);
      }
      for (final String e in <String>[
        'HTTP 400 Bad Request',
        'HTTP 401 Unauthorized',
        'HTTP 402 Payment Required',
        'HTTP 403 Forbidden',
        'HTTP 404 Not Found',
      ]) {
        expect(classifyApiFailure(e), ApiFailureKind.fatal, reason: e);
      }
      expect(
        classifyApiFailure(
          'The request was rejected because it was considered high risk',
        ),
        ApiFailureKind.other,
      );
      expect(classifyApiFailure(''), ApiFailureKind.other);
    },
  );

  test('TranslateSettings：三个策略开关默认关，encode/decode 往返保留', () {
    const TranslateSettings d = TranslateSettings();
    expect(d.transPreScan, isFalse);
    expect(d.transReview, isFalse);
    expect(d.transPageReview, isFalse);
    final TranslateSettings on = d.copyWith(
      transPreScan: true,
      transReview: true,
      transPageReview: true,
    );
    final TranslateSettings back = TranslateSettings.decode(on.encode());
    expect(back.transPreScan, isTrue);
    expect(back.transReview, isTrue);
    expect(back.transPageReview, isTrue);
  });

  test(
    '接口协议默认 openai，往返保留 anthropic/responses；AiTranslateConfig.endpoint 按协议切换',
    () {
      const TranslateSettings d = TranslateSettings();
      expect(d.transWireProtocol, 'openai');
      final TranslateSettings a = TranslateSettings.decode(
        d.copyWith(transWireProtocol: 'anthropic').encode(),
      );
      expect(a.transWireProtocol, 'anthropic');
      final TranslateSettings r = TranslateSettings.decode(
        d.copyWith(transWireProtocol: 'responses').encode(),
      );
      expect(r.transWireProtocol, 'responses');
      final AiTranslateConfig cfg = d.toAiConfig().copyWith(
        wireProtocol: 'anthropic',
      );
      expect(cfg.endpoint.toString().endsWith('/messages'), isTrue);
      expect(
        d.toAiConfig().endpoint.toString().endsWith('/chat/completions'),
        isTrue,
      );
    },
  );

  test('扫描页 OCR 回退判定：文字层去空白 <8 字符 → OCR；正常文字层不触发', () {
    expect(textLayerTooEmptyForOcr(const <Map<String, dynamic>>[]), isTrue);
    expect(
      textLayerTooEmptyForOcr(<Map<String, dynamic>>[
        <String, dynamic>{'text': ' 1 2 3 '},
      ]),
      isTrue,
    );
    expect(
      textLayerTooEmptyForOcr(<Map<String, dynamic>>[
        <String, dynamic>{'text': 'The quick brown fox jumps over'},
      ]),
      isFalse,
    );
  });
}
