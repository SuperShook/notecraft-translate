import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/ocr_api.dart';

void main() {
  group('GLM-OCR API', () {
    test('请求形状：Bearer、model=glm-ocr、file 带 data:application/pdf;base64, 前缀', () async {
      Uri? gotUri;
      Map<String, String>? gotHeaders;
      Object? gotBody;
      final r = await parsePdfWithGlmOcr(
        pdfBytes: Uint8List.fromList(<int>[37, 80, 68, 70]),
        apiKey: 'k1',
        post: (uri, headers, body) async {
          gotUri = uri;
          gotHeaders = headers;
          gotBody = body;
          return OcrHttpResponse(200, jsonEncode(<String, Object?>{
            'layout_details': <Object?>[
              <Object?>[
                <String, Object?>{'native_label': 'text', 'content': 'Hello', 'bbox_2d': <Object?>[1, 2, 30, 40]},
                <String, Object?>{'label': 'doc_title', 'content': 'Title', 'bbox_2d': <Object?>[0, 0, 50, 10]},
              ],
            ],
            'data_info': <String, Object?>{
              'pages': <Object?>[
                <String, Object?>{'width': 595, 'height': 842},
              ],
            },
          }));
        },
      );
      expect(gotHeaders!['Authorization'], 'Bearer k1');
      final b = gotBody as Map;
      expect(b['model'], 'glm-ocr');
      expect((b['file'] as String).startsWith('data:application/pdf;base64,'), isTrue);
      expect(r.pages.length, 1);
      expect(r.pages.single.blocks.length, 2);
      expect(r.pages.single.blocks.first.content, 'Hello');
      expect(r.pages.single.blocks.first.bbox, <double>[1, 2, 30, 40]);
      expect(r.pages.single.width, 595);
      expect(gotUri!.host, 'open.bigmodel.cn');
    });

    test('429 + 业务码 1113 -> 不可重试（额度不足）', () async {
      await expectLater(
        parsePdfWithGlmOcr(
          pdfBytes: Uint8List(4),
          apiKey: 'k',
          post: (u, h, b) async => OcrHttpResponse(
              429, jsonEncode(<String, Object?>{'error': <String, Object?>{'code': '1113', 'message': 'no quota'}})),
        ),
        throwsA(isA<OcrApiException>()
            .having((e) => e.retryable, 'retryable', false)
            .having((e) => e.message, 'message', contains('额度不足'))),
      );
    });

    test('500 -> 可重试；缺 key -> 报错；无 layout_details -> 报错', () async {
      await expectLater(
        parsePdfWithGlmOcr(
          pdfBytes: Uint8List(4),
          apiKey: 'k',
          post: (u, h, b) async => const OcrHttpResponse(500, 'oops'),
        ),
        throwsA(isA<OcrApiException>().having((e) => e.retryable, 'retryable', true)),
      );
      await expectLater(
        parsePdfWithGlmOcr(pdfBytes: Uint8List(4), apiKey: '  ', post: (u, h, b) async => const OcrHttpResponse(200, '{}')),
        throwsA(isA<OcrApiException>()),
      );
      await expectLater(
        parsePdfWithGlmOcr(
          pdfBytes: Uint8List(4),
          apiKey: 'k',
          post: (u, h, b) async => const OcrHttpResponse(200, '{"md_results":"x"}'),
        ),
        throwsA(isA<OcrApiException>()),
      );
    });
  });

  group('PaddleOCR API', () {
    test('提交 -> 轮询 -> 下载 JSONL -> 解析', () async {
      final getResponses = <OcrHttpResponse>[
        const OcrHttpResponse(200, '{"code":0,"data":{"state":"running"}}'),
        const OcrHttpResponse(
            200, '{"code":0,"data":{"state":"done","resultUrl":{"jsonUrl":"https://example.test/r.jsonl"}}}'),
        OcrHttpResponse(
            200,
            '{"result":{"layoutParsingResults":[{"prunedResult":{"parsing_res_list":['
                '{"block_label":"text","block_content":"Hello","block_bbox":[1,2,3,4]}]}}]}}\n'
                '{"result":{"layoutParsingResults":[{"prunedResult":{"parsing_res_list":['
                '{"block_label":"doc_title","block_content":"Title","block_bbox":[5,6,7,8]}]}}]}}'),
      ];
      Uri? submitUri;
      Map<String, String>? submitHeaders;
      Map<String, String>? submitFields;
      final states = <String>[];
      final r = await parsePdfWithPaddleOcr(
        pdfBytes: Uint8List.fromList(<int>[1, 2, 3]),
        fileName: 'a.pdf',
        apiKey: 'tok',
        pollInterval: Duration.zero,
        onState: states.add,
        postMultipart: (uri, headers, fields, fileField, fileName, bytes) async {
          submitUri = uri;
          submitHeaders = headers;
          submitFields = fields;
          expect(fileField, 'file');
          expect(fileName, 'a.pdf');
          return const OcrHttpResponse(200, '{"code":0,"data":{"jobId":"j1"}}');
        },
        get: (uri, headers) async {
          return getResponses.removeAt(0);
        },
      );
      expect(submitUri!.path, '/api/v2/ocr/jobs');
      expect(submitHeaders!['Authorization'], 'bearer tok');
      expect(submitFields!['model'], 'PaddleOCR-VL-1.6');
      expect(states, <String>['running', 'done']);
      expect(r.pages.length, 2);
      expect(r.pages[0].blocks.single.content, 'Hello');
      expect(r.pages[1].blocks.single.label, 'doc_title');
    });

    test('提交 code=10010 -> 可重试；code=12001 -> 不可重试', () async {
      await expectLater(
        parsePdfWithPaddleOcr(
          pdfBytes: Uint8List(2),
          fileName: 'a.pdf',
          apiKey: 't',
          postMultipart: (u, h, f, ff, fn, b) async => const OcrHttpResponse(200, '{"code":10010}'),
          get: (u, h) async => const OcrHttpResponse(200, '{}'),
        ),
        throwsA(isA<OcrApiException>().having((e) => e.retryable, 'retryable', true)),
      );
      await expectLater(
        parsePdfWithPaddleOcr(
          pdfBytes: Uint8List(2),
          fileName: 'a.pdf',
          apiKey: 't',
          postMultipart: (u, h, f, ff, fn, b) async => const OcrHttpResponse(200, '{"code":12001}'),
          get: (u, h) async => const OcrHttpResponse(200, '{}'),
        ),
        throwsA(isA<OcrApiException>()
            .having((e) => e.retryable, 'retryable', false)
            .having((e) => e.message, 'message', contains('额度'))),
      );
    });
  });
}
