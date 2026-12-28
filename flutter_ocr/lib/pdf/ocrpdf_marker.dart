// OCRPDF 文件级标记：给阅读器一个「这份文件被我们处理过」的一次调用判据。
//
// 阅读器项目 2026-11-07 回信第 7 条（用户裁定）：插图弹图的新行为**只能**作用于
// OCRPDF 处理过的扫描件，没处理过的文件必须保持现状。所以他们要两条渠道：
//
//   渠道 1（他们推荐）：文档信息字典的 /Producer 含 "OCRPDF"，用 pdfium 的
//     FPDF_GetMetaText(document, "Producer") 开档读一次即可，零新增依赖。
//   渠道 2（权威）：Catalog 下挂 /OCRPDF 清单字典，含每条底图 / 插图的页号与
//     BBox。有清单 = 处理过且可用新规则；两者组合的真值表由他们实现。
//
// 为什么单独一个函数、而且要**再开一个增量段**：pdf_document 12.0.0 的
// PdfEditor 把它的 CosIncrementalUpdater 藏成私有字段（lib/src/editor.dart:241），
// 公开 API 里没有任何一个会 markChanged(document.catalog)——只有包内部的
// form/page/outline 编辑器会。要往 Catalog 写自定义键，只能自己拿
// CosDocument + CosIncrementalUpdater（两者都在 pdf_cos 的公开导出里），
// 在已写好的字节后面追加第二段。
//
// 语义边界：本函数**只写标记**，不碰任何页面内容流、字体、文字层与书签；
// 输出 = 输入字节 + 追加段，输入前缀逐字节不变（与写层同一条不变式）。
// 加密文档直接拒绝：pdf_cos 的加密对象图由 editor 内部处理，我们这层拿不到
// 密钥上下文，宁可不做也不能写出坏文件。
import 'dart:typed_data';

import 'package:pdf_cos/pdf_cos.dart' as cos;

/// 写进 /Producer 的标记。阅读器判据是「含 OCRPDF」，带版本号方便日后改约定
/// 时按版本分叉，而不是靠猜。
const String kOcrpdfProducer = 'OCRPDF 1.0';

/// Catalog 清单的键名与约定（阅读器第 4 条：直接采用、不改名、区分大小写）。
const String kOcrpdfCatalogKey = 'OCRPDF';

/// /Page 的口径：本清单里所有页号都是 **1 基**（用户眼里的第几页），
/// 并把这一点写进文件本身（/PageBase 1），阅读器不必再猜。
const int kOcrpdfPageBase = 1;

/// /BBox 的口径：PDF 原生用户空间，**左下角原点**（与 MediaBox 同系），
/// [x0, y0, x1, y1]。阅读器侧的 paperPoint 是左上原点，命中前要按该页
/// MediaBox 翻一次 y——这一步与内链矩形用的是同一个转换。
const String kOcrpdfCoordSystem = '/BottomLeft';

/// 一张整页扫描底图：页号（1 基）+ 它的 Image XObject 对象号。
class OcrpdfBackdrop {
  const OcrpdfBackdrop({required this.page, required this.xref, this.generation = 0});

  final int page;
  final int xref;
  final int generation;
}

/// 一块从整页位图里抠出来的插图：页号 + 新 XObject 的对象号 + 它在页面上的矩形。
class OcrpdfIllustration {
  const OcrpdfIllustration({
    required this.page,
    required this.xref,
    required this.bbox,
    this.generation = 0,
  });

  final int page;
  final int xref;
  /// [x0, y0, x1, y1]，PDF 用户空间、左下角原点。
  final List<double> bbox;
  final int generation;
}

/// 现有 /Producer 文本与标记合并：已经含 OCRPDF 就原样保留（幂等，重复调用
/// 不会把字符串越拼越长），否则把标记追加在后面、用分号隔开，保留原生产器
/// 出处。返回 null = 这份文件没有可读的 Producer。
String? mergeOcrpdfProducer(String? existing) {
  final String s = (existing ?? '').trim();
  if (s.contains('OCRPDF')) return s;
  return s.isEmpty ? kOcrpdfProducer : '$s; $kOcrpdfProducer';
}

cos.CosObject _intBox(List<double> bbox) => cos.CosArray([
  for (final double v in bbox) cos.CosReal(v),
]);

/// 把标记追加成**第二个增量段**。[bytes] 是已经写完书签 / 内链的输出字节
/// （或任何一份 PDF 字节）；返回 [bytes] + 追加段。
///
/// 清单为空也照样写：「处理过」这个事实本身就是阅读器要的判据，只是没有
/// 插图可弹，此时他们按回信的真值表退回覆盖率判据。
Uint8List appendOcrpdfMarker(
  Uint8List bytes, {
  List<OcrpdfBackdrop> backdrops = const <OcrpdfBackdrop>[],
  List<OcrpdfIllustration> illustrations = const <OcrpdfIllustration>[],
  String producer = kOcrpdfProducer,
}) {
  final cos.CosDocument doc = cos.CosDocument.open(bytes);
  if (doc.isEncrypted) {
    throw ArgumentError('加密 PDF 不能写 OCRPDF 标记：拿不到密钥上下文。');
  }
  final cos.CosIncrementalUpdater updater = cos.CosIncrementalUpdater(doc);

  // ---- 渠道 1：/Producer。有 /Info 就整本换掉同号对象（保留其它键），
  // 没有 /Info 才新建一个并把 trailer 的 /Info 指过去。
  final cos.CosObject? infoRefObj = doc.trailer['Info'];
  final cos.CosObject? infoResolved = infoRefObj == null
      ? null
      : doc.resolve(infoRefObj);
  final cos.CosDictionary? infoDict =
      infoResolved is cos.CosDictionary ? infoResolved : null;
  String? existingProducer;
  if (infoDict != null) {
    final cos.CosObject? p = infoDict['Producer'];
    if (p is cos.CosString) existingProducer = p.text;
  }
  final String wantProducer = mergeOcrpdfProducer(existingProducer) ?? producer;
  final cos.CosDictionary newInfo = infoDict != null
      ? cos.CosDictionary({...infoDict.entries})
      : cos.CosDictionary();
  newInfo['Producer'] = cos.CosString.fromText(wantProducer);
  if (infoDict != null && infoRefObj is cos.CosReference) {
    updater.replaceObject(infoRefObj.objectNumber, newInfo);
  } else {
    updater.setTrailerEntry('Info', updater.addObject(newInfo));
  }

  // ---- 渠道 2：Catalog /OCRPDF 清单。
  final List<cos.CosObject> backdropEntries = <cos.CosObject>[
    for (final OcrpdfBackdrop b in backdrops)
      updater.addObject(cos.CosDictionary({
        'Page': cos.CosInteger(b.page),
        'XObject': cos.CosReference(b.xref, b.generation),
      })),
  ];
  final List<cos.CosObject> illustrationEntries = <cos.CosObject>[
    for (final OcrpdfIllustration i in illustrations)
      updater.addObject(cos.CosDictionary({
        'Page': cos.CosInteger(i.page),
        'XObject': cos.CosReference(i.xref, i.generation),
        'BBox': _intBox(i.bbox),
      })),
  ];
  final cos.CosDictionary marker = cos.CosDictionary({
    'Version': cos.CosInteger(1),
    'Processed': const cos.CosBoolean(true),
    'PageBase': cos.CosInteger(kOcrpdfPageBase),
    'CoordSystem': const cos.CosName('BottomLeft'),
    'Backdrops': cos.CosArray(backdropEntries),
    'Illustrations': cos.CosArray(illustrationEntries),
  });
  final cos.CosReference markerRef = updater.addObject(marker);
  doc.catalog[kOcrpdfCatalogKey] = markerRef;
  updater.markChanged(doc.catalog);

  final Uint8List tail = updater.saveTail();
  return (BytesBuilder(copy: false)..add(bytes)..add(tail)).takeBytes();
}