// ocr/ocr_api.dart
// 外部 OCR API 提供方（抄 retain-pdf 的 ocr_provider/paddle_api.py 与 glm_ocr_api.py）。
//
// 和 retain-pdf 一样，provider 只是「采集层」：
//   - 把 PDF 发出去、拿回结果、解析成统一的块（label + content + bbox）
//   - 不做翻译/排版；下游把块转成 spans/TranslateBlock
//
// 已实现：GLM-OCR（同步 layout_parsing）、PaddleOCR 官方异步 API（提交 -> 轮询 -> JSONL）。
// MinerU 只登记了元数据，客户端待做（文档里写清楚）。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 一个 OCR 块（统一形状）。
class OcrApiBlock {
  const OcrApiBlock({required this.label, required this.content, this.bbox});
  final String label;
  final String content;

  /// 4 个数：x1, y1, x2, y2（provider 自己的坐标口径；通常是页图像素）。
  final List<double>? bbox;
}

/// 一页。
class OcrApiPage {
  const OcrApiPage({required this.blocks, this.width, this.height});
  final List<OcrApiBlock> blocks;
  final double? width;
  final double? height;
}

/// 整份结果。
class OcrApiResult {
  const OcrApiResult(this.pages);
  final List<OcrApiPage> pages;
}

/// OCR API 失败。retryable 决定调用方要不要退避重试。
class OcrApiException implements Exception {
  OcrApiException(this.message, {this.code = '', this.statusCode = 0, this.retryable = false});
  final String message;
  final String code;
  final int statusCode;
  final bool retryable;
  @override
  String toString() => 'OcrApiException(' + statusCode.toString() + (code.isEmpty ? '' : ' ' + code) + '): ' + message;
}

/// OCR 提供方元数据（照 backend/config/ocr_providers.json）。
class OcrProviderInfo {
  const OcrProviderInfo({
    required this.id,
    required this.displayName,
    required this.docsUrl,
    required this.maxPages,
    required this.maxFileBytes,
  });
  final String id;
  final String displayName;
  final String docsUrl;
  final int maxPages;
  final int maxFileBytes;
}

const Map<String, OcrProviderInfo> kOcrApiProviders = <String, OcrProviderInfo>{
  'mineru': OcrProviderInfo(
    id: 'mineru', displayName: 'MinerU',
    docsUrl: 'https://mineru.net/apiManage/docs',
    maxPages: 600, maxFileBytes: 209715200,
  ),
  'paddle': OcrProviderInfo(
    id: 'paddle', displayName: 'PaddleOCR',
    docsUrl: 'https://aistudio.baidu.com/account/accessToken',
    maxPages: 999, maxFileBytes: 104857600,
  ),
  'glm_ocr': OcrProviderInfo(
    id: 'glm_ocr', displayName: 'GLM-OCR',
    docsUrl: 'https://open.bigmodel.cn/usercenter/apikeys',
    maxPages: 0, maxFileBytes: 52428800,
  ),
};

/// HTTP 注入接口（测试用假实现；真实实现见下面的 default 系列）。
class OcrHttpResponse {
  const OcrHttpResponse(this.statusCode, this.body);
  final int statusCode;
  final String body;
}

typedef OcrHttpPostJson = Future<OcrHttpResponse> Function(
    Uri uri, Map<String, String> headers, Object body);
typedef OcrHttpPostMultipart = Future<OcrHttpResponse> Function(
    Uri uri, Map<String, String> headers, Map<String, String> fields,
    String fileField, String fileName, Uint8List fileBytes);
typedef OcrHttpGet = Future<OcrHttpResponse> Function(Uri uri, Map<String, String> headers);

// ---------------------------------------------------------------------------
// 真实 HTTP 实现（dart:io）
// ---------------------------------------------------------------------------

Future<OcrHttpResponse> _ioPostJson(Uri uri, Map<String, String> headers, Object body) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(uri);
    headers.forEach(req.headers.set);
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
    final res = await req.close();
    return OcrHttpResponse(res.statusCode, await res.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}

Future<OcrHttpResponse> _ioGet(Uri uri, Map<String, String> headers) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(uri);
    headers.forEach(req.headers.set);
    final res = await req.close();
    return OcrHttpResponse(res.statusCode, await res.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}

Future<OcrHttpResponse> _ioPostMultipart(
  Uri uri,
  Map<String, String> headers,
  Map<String, String> fields,
  String fileField,
  String fileName,
  Uint8List fileBytes,
) async {
  final client = HttpClient();
  try {
    final boundary = '----ocrpdf' + DateTime.now().microsecondsSinceEpoch.toString();
    final body = BytesBuilder(copy: false);
    for (final e in fields.entries) {
      body.add(utf8.encode('--' + boundary + '\r\n'));
      body.add(utf8.encode('Content-Disposition: form-data; name="' + e.key + '"\r\n\r\n'));
      body.add(utf8.encode(e.value));
      body.add(utf8.encode('\r\n'));
    }
    body.add(utf8.encode('--' + boundary + '\r\n'));
    body.add(utf8.encode('Content-Disposition: form-data; name="' + fileField + '"; filename="' + fileName + '"\r\n'));
    body.add(utf8.encode('Content-Type: application/pdf\r\n\r\n'));
    body.add(fileBytes);
    body.add(utf8.encode('\r\n--' + boundary + '--\r\n'));
    final bytes = body.takeBytes();
    final req = await client.postUrl(uri);
    headers.forEach(req.headers.set);
    req.headers.set('Content-Type', 'multipart/form-data; boundary=' + boundary);
    req.contentLength = bytes.length;
    req.add(bytes);
    final res = await req.close();
    return OcrHttpResponse(res.statusCode, await res.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}

// ---------------------------------------------------------------------------
// GLM-OCR（同步，layout_parsing）
// ---------------------------------------------------------------------------

const String kGlmOcrApiUrl = 'https://open.bigmodel.cn/api/paas/v4/layout_parsing';
const String kGlmOcrModel = 'glm-ocr';

/// 智谱 429 里「重试也没用」的业务码（retain-pdf glm_ocr_api.FAIL_FAST_CODES）。
const Map<String, String> kGlmFailFastCodes = <String, String>{
  '1113': 'GLM-OCR 调用额度不足，请检查当前智谱 API Key 对应账号的余额或资源包',
  '1308': 'GLM-OCR 调用已达到当前时段的用量上限',
  '1309': 'GLM-OCR 所用的智谱套餐已过期，请续费或换用有余额的智谱 API Key',
  '1310': 'GLM-OCR 调用已达到当前时段的用量上限',
  '1311': '当前智谱 API Key 的套餐不包含 GLM-OCR，请换用能调用 GLM-OCR 的智谱 API Key',
  '1313': '当前智谱账号因违反合理使用规则被限制调用，需联系智谱恢复后再试',
  '1314': 'GLM-OCR 所用的智谱企业套餐已过期，请联系企业管理员',
  '1315': '当前智谱 API Key 只能用于企业编程套餐，请换用能调用 GLM-OCR 的智谱 API Key',
};

String? _glmErrorCode(String body) {
  try {
    final j = jsonDecode(body);
    if (j is Map) {
      final e = j['error'];
      if (e is Map && e['code'] != null) return e['code'].toString();
      if (j['code'] != null) return j['code'].toString();
    }
  } catch (_) {}
  return null;
}

/// 调 GLM-OCR：POST JSON，file = data:application/pdf;base64,...（必须带前缀，否则 400）。
Future<OcrApiResult> parsePdfWithGlmOcr({
  required Uint8List pdfBytes,
  required String apiKey,
  String url = kGlmOcrApiUrl,
  OcrHttpPostJson? post,
}) async {
  if (apiKey.trim().isEmpty) {
    throw OcrApiException('GLM-OCR 缺少 API key（智谱 bigmodel 的 key）');
  }
  final doPost = post ?? _ioPostJson;
  final body = <String, Object?>{
    'model': kGlmOcrModel,
    'file': 'data:application/pdf;base64,' + base64Encode(pdfBytes),
  };
  final res = await doPost(
    Uri.parse(url),
    <String, String>{'Authorization': 'Bearer ' + apiKey.trim(), 'Content-Type': 'application/json'},
    body,
  );
  if (res.statusCode != 200) {
    final code = _glmErrorCode(res.body) ?? '';
    final failFast = kGlmFailFastCodes[code];
    if (failFast != null) {
      throw OcrApiException(failFast, code: code, statusCode: res.statusCode, retryable: false);
    }
    final retryable = res.statusCode == 429 || res.statusCode >= 500;
    throw OcrApiException(
      'GLM-OCR 请求失败 status=' + res.statusCode.toString() + (code.isEmpty ? '' : ' code=' + code),
      code: code,
      statusCode: res.statusCode,
      retryable: retryable,
    );
  }
  final decoded = jsonDecode(res.body);
  if (decoded is! Map || decoded['layout_details'] is! List) {
    throw OcrApiException('GLM-OCR 返回里没有 layout_details', statusCode: res.statusCode);
  }
  final layout = decoded['layout_details'] as List;
  final pages = <OcrApiPage>[];
  double? pageW, pageH;
  final info = decoded['data_info'];
  final meta = (info is Map && info['pages'] is List) ? info['pages'] as List : const <dynamic>[];
  for (var i = 0; i < layout.length; i++) {
    final rawBlocks = layout[i] is List ? layout[i] as List : const <dynamic>[];
    final blocks = <OcrApiBlock>[];
    for (final b in rawBlocks) {
      if (b is! Map) continue;
      final label = (b['native_label'] ?? b['label'] ?? b['block_label'] ?? 'text').toString();
      final content = (b['content'] ?? b['block_content'] ?? '').toString();
      final rawBox = b['bbox_2d'] ?? b['block_bbox'] ?? b['bbox'];
      List<double>? box;
      if (rawBox is List && rawBox.length == 4) {
        box = <double>[];
        for (final v in rawBox) {
          if (v is num) box.add(v.toDouble());
        }
        if (box.length != 4) box = null;
      }
      blocks.add(OcrApiBlock(label: label, content: content, bbox: box));
    }
    if (i < meta.length && meta[i] is Map) {
      final m = meta[i] as Map;
      pageW = (m['width'] is num) ? (m['width'] as num).toDouble() : null;
      pageH = (m['height'] is num) ? (m['height'] as num).toDouble() : null;
    }
    pages.add(OcrApiPage(blocks: blocks, width: pageW, height: pageH));
  }
  return OcrApiResult(pages);
}

// ---------------------------------------------------------------------------
// PaddleOCR 官方异步 API
// ---------------------------------------------------------------------------

const String kPaddleOcrBaseUrl = 'https://paddleocr.aistudio-app.com';
const String kPaddleOcrDefaultModel = 'PaddleOCR-VL-1.6';
const int kPaddleQueueFullCode = 10010;
const int kPaddleDailyQuotaCode = 12001;
const int kPaddleTaskFailedCode = 11003;

Map<String, String> _paddleHeaders(String token) => <String, String>{
      'Authorization': 'bearer ' + token.trim(),
      'Accept': 'application/json',
    };

/// 解析 Paddle 结果 JSONL（每行一个 chunk，result.layoutParsingResults 追加）。
List<OcrApiPage> parsePaddleJsonl(String text) {
  final pages = <OcrApiPage>[];
  for (final line in const LineSplitter().convert(text)) {
    final t = line.trim();
    if (t.isEmpty) continue;
    Object? payload;
    try {
      payload = jsonDecode(t);
    } catch (_) {
      continue;
    }
    if (payload is! Map) continue;
    final result = payload['result'];
    if (result is! Map) continue;
    final items = result['layoutParsingResults'];
    if (items is! List) continue;
    for (final item in items) {
      if (item is! Map) continue;
      final pruned = item['prunedResult'];
      List rawBlocks = const <dynamic>[];
      if (pruned is Map && pruned['parsing_res_list'] is List) {
        rawBlocks = pruned['parsing_res_list'] as List;
      } else if (item['parsing_res_list'] is List) {
        rawBlocks = item['parsing_res_list'] as List;
      }
      final blocks = <OcrApiBlock>[];
      for (final b in rawBlocks) {
        if (b is! Map) continue;
        final label = (b['block_label'] ?? b['label'] ?? 'text').toString();
        final content = (b['block_content'] ?? b['content'] ?? '').toString();
        final rawBox = b['block_bbox'] ?? b['bbox'];
        List<double>? box;
        if (rawBox is List && rawBox.length == 4) {
          box = <double>[];
          for (final v in rawBox) {
            if (v is num) box.add(v.toDouble());
          }
          if (box.length != 4) box = null;
        }
        blocks.add(OcrApiBlock(label: label, content: content, bbox: box));
      }
      pages.add(OcrApiPage(blocks: blocks));
    }
  }
  return pages;
}

/// 调 PaddleOCR：提交任务（multipart）-> 轮询 -> 下载 JSONL -> 解析。
Future<OcrApiResult> parsePdfWithPaddleOcr({
  required Uint8List pdfBytes,
  required String fileName,
  required String apiKey,
  String baseUrl = kPaddleOcrBaseUrl,
  String model = kPaddleOcrDefaultModel,
  String pageRanges = '',
  OcrHttpPostMultipart? postMultipart,
  OcrHttpGet? get,
  Duration pollInterval = const Duration(seconds: 5),
  Duration pollTimeout = const Duration(minutes: 30),
  void Function(String state)? onState,
}) async {
  if (apiKey.trim().isEmpty) {
    throw OcrApiException('PaddleOCR 缺少 API token（aistudio 的 access token）');
  }
  final doPost = postMultipart ?? _ioPostMultipart;
  final doGet = get ?? _ioGet;
  final root = baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
  final headers = _paddleHeaders(apiKey);

  final submit = await doPost(
    Uri.parse(root + '/api/v2/ocr/jobs'),
    headers,
    <String, String>{
      'model': model,
      'optionalPayload': jsonEncode(<String, Object?>{}),
      if (pageRanges.trim().isNotEmpty) 'pageRanges': pageRanges.trim(),
    },
    'file',
    fileName,
    pdfBytes,
  );
  if (submit.statusCode != 200) {
    throw OcrApiException(
      'PaddleOCR 提交失败 status=' + submit.statusCode.toString(),
      statusCode: submit.statusCode,
      retryable: submit.statusCode == 429 || submit.statusCode >= 500,
    );
  }
  final subJson = jsonDecode(submit.body);
  final subCode = (subJson is Map && subJson['code'] != null) ? subJson['code'].toString() : '0';
  if (subCode != '0') {
    throw OcrApiException(
      subCode == kPaddleQueueFullCode.toString()
          ? 'PaddleOCR 排队已满或请求太快（10010）'
          : subCode == kPaddleDailyQuotaCode.toString()
              ? 'PaddleOCR 当日解析页数额度已用完（12001）'
              : 'PaddleOCR 提交被拒 code=' + subCode,
      code: subCode,
      statusCode: submit.statusCode,
      retryable: subCode == kPaddleQueueFullCode.toString(),
    );
  }
  final data = (subJson is Map) ? subJson['data'] : null;
  final jobId = (data is Map) ? (data['jobId'] ?? '').toString() : '';
  if (jobId.isEmpty) {
    throw OcrApiException('PaddleOCR 提交返回里没有 jobId');
  }

  final sw = Stopwatch()..start();
  String jsonlUrl = '';
  while (true) {
    final poll = await doGet(Uri.parse(root + '/api/v2/ocr/jobs/' + jobId), headers);
    if (poll.statusCode != 200) {
      throw OcrApiException(
        'PaddleOCR 查询失败 status=' + poll.statusCode.toString(),
        statusCode: poll.statusCode,
        retryable: poll.statusCode == 429 || poll.statusCode >= 500,
      );
    }
    final pj = jsonDecode(poll.body);
    final pCode = (pj is Map && pj['code'] != null) ? pj['code'].toString() : '0';
    if (pCode == kPaddleTaskFailedCode.toString()) {
      final msg = (pj is Map && pj['data'] is Map) ? ((pj['data'] as Map)['errorMsg'] ?? '').toString() : '';
      throw OcrApiException('PaddleOCR 任务失败: ' + (msg.isEmpty ? '未知原因' : msg), code: pCode);
    }
    if (pCode != '0') {
      throw OcrApiException('PaddleOCR 查询被拒 code=' + pCode, code: pCode);
    }
    final d = (pj is Map && pj['data'] is Map) ? pj['data'] as Map : const <String, Object?>{};
    final state = (d['state'] ?? '').toString();
    onState?.call(state);
    if (state == 'done') {
      final ru = d['resultUrl'];
      if (ru is Map) jsonlUrl = (ru['jsonUrl'] ?? '').toString();
      break;
    }
    if (state == 'failed') {
      final msg = (d['errorMsg'] ?? '').toString();
      throw OcrApiException('PaddleOCR 任务失败: ' + (msg.isEmpty ? '未知原因' : msg));
    }
    if (sw.elapsed > pollTimeout) {
      throw OcrApiException('等待 PaddleOCR 任务超时: ' + jobId, retryable: true);
    }
    await Future<void>.delayed(pollInterval);
  }
  if (jsonlUrl.isEmpty) {
    throw OcrApiException('PaddleOCR 任务完成但缺少 resultUrl.jsonUrl');
  }
  final dl = await doGet(Uri.parse(jsonlUrl), const <String, String>{});
  if (dl.statusCode != 200) {
    throw OcrApiException('PaddleOCR 下载结果失败 status=' + dl.statusCode.toString(),
        statusCode: dl.statusCode, retryable: dl.statusCode >= 500 || dl.statusCode == 429);
  }
  return OcrApiResult(parsePaddleJsonl(dl.body));
}
