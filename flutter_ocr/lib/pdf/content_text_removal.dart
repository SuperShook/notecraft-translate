// pdf/content_text_removal.dart
// 删掉页面上**原有**的文字内容（保留图片、线条、矢量装饰）。
//
// 用 pdf_document 的 Tier 2 `deleteElements`：它按元素 id 从内容流里删，
// 元素类型天然分开（text / path / image / form / inlineImage / shading），
// 所以「只删文字、不动图片」不需要自己解析操作符。
//
// 早先这里是手写实现（pdf_cos 解内容流 -> 丢掉 BT..ET -> 写回新流），能删干净，
// 但会把 `gs`（图形状态引用）一起丢掉 —— 那条 `gs` 指向的 /ExtGState 在页面资源里
// 仍然存在，去掉后 MuPDF 报 `cannot find ExtGState resource`。为了消警告又得专门
// 加一条「丢 gs」的规则，而丢 gs 在原则上会改变透明度/线宽。
//
// 实测两版等价（同一份 50 页原生书、一页带矢量的合成页、51 页扫描件：
// 文字都删到 0、图片矢量数量不变、扫描页渲染**像素完全一致**、无任何渲染警告），
// 所以换成这一版：逻辑更短，也不用碰图形状态。
library;

import 'dart:typed_data';

import 'package:pdf_document/pdf_document.dart';

/// 结果：动了几页、删了几个文字元素。
class TextRemovalResult {
  TextRemovalResult(this.pagesTouched, this.opsRemoved);
  final int pagesTouched;
  final int opsRemoved;

  @override
  String toString() => '删原文: ' +
      pagesTouched.toString() +
      ' 页，去掉 ' +
      opsRemoved.toString() +
      ' 个文字元素';
}

/// 最近一次 [removeOriginalText] 的统计（省得改函数签名传出去）。
TextRemovalResult? lastResult;

/// 把 [bytes] 里指定页的原有文字删掉，返回新文件字节。
///
/// 两种口径（抄 retain-pdf 的 source_cleanup）：
///   * [stripBoxes] 非空（**主线**）：逐页只删「落在涂白框里」的文字元素
///     （框是**未旋转页用户空间** [left, bottom, right, top]，y 向上，pt）。
///     [keepBoxes] 是「要保留的块」的框（没译出来的块、不可翻译的块）：元素只要
///     和它有一成以上相交就不删 —— 一行文字元素常横跨「译了的一半 + 没译的一半」，
///     整元素删掉会把没译的那半也抹掉。
///   * [stripBoxes] 为空（旧口径）：[onlyPages] 整页文字全删。
/// 元素没有 bounds（不知道它在哪）时不删 —— 宁可留着（白框会盖住视觉），
/// 也不误删邻居。加密 PDF 直接抛错（拿不到密钥上下文，改内容流会写坏文件）。
Uint8List removeOriginalText(
  Uint8List bytes, {
  Set<int>? onlyPages,
  Map<int, List<List<double>>>? stripBoxes,
  Map<int, List<List<double>>>? keepBoxes,
}) {
  final doc = PdfDocument.open(bytes);
  // deleteElements / save 自己**不**查加密（只有 compress() 查），不拦会写出坏文件。
  if (doc.cos.isEncrypted) {
    throw ArgumentError('加密 PDF 不能改内容流：拿不到密钥上下文。');
  }
  final editor = PdfEditor(doc);
  final total = doc.pageCount;
  var pages = 0;
  var removed = 0;
  if (stripBoxes != null) {
    final sorted = stripBoxes.keys.toList()..sort();
    for (final i in sorted) {
      if (i < 0 || i >= total) continue;
      final boxes = stripBoxes[i];
      if (boxes == null || boxes.isEmpty) continue;
      final elements = PdfPageElements.of(doc, i);
      final keeps = keepBoxes?[i] ?? const <List<double>>[];
      final textIds = <int>[];
      for (final e in elements.elements) {
        if (e.kind != PdfElementKind.text) continue;
        final b = e.bounds;
        if (b == null) continue;
        // 和「保留块」大面积相交 → 不删（这行还有没译/不翻译的部分要用）。
        // 保留优先：和保留块哪怕只重叠一小部分（元素框是近似框、而且一行文字
        // 可能横跨「译了 + 没译」两半）就不删 —— 宁可留下一份原文（白框盖住
        // 视觉），也不能把没译的那半抹掉。
        var keep = false;
        for (final k in keeps) {
          if (_overlapsFrac(b.left, b.bottom, b.right, b.top, k, 0.10)) {
            keep = true;
            break;
          }
        }
        if (keep) continue;
        var hit = false;
        for (final box in boxes) {
          if (_overlapsHalf(b.left, b.bottom, b.right, b.top, box)) {
            hit = true;
            break;
          }
        }
        if (hit) textIds.add(e.id);
      }
      if (textIds.isEmpty) continue;
      editor.deleteElements(elements, textIds);
      pages += 1;
      removed += textIds.length;
    }
  } else {
    final targets = onlyPages ?? <int>{for (var i = 0; i < total; i++) i};
    final sorted = targets.toList()..sort();
    for (final i in sorted) {
      if (i < 0 || i >= total) continue;
      final elements = PdfPageElements.of(doc, i);
      final textIds = <int>[
        for (final e in elements.elements)
          if (e.kind == PdfElementKind.text) e.id,
      ];
      if (textIds.isEmpty) continue;
      editor.deleteElements(elements, textIds);
      pages += 1;
      removed += textIds.length;
    }
  }
  final out = editor.save();
  lastResult = TextRemovalResult(pages, removed);
  return out;
}

/// 文字元素框 [l,b,r,t] 与块框 [x1,y1,x2,y2] 的相交面积是否 >= 元素面积 × [frac]。
///
/// 删字用 0.25（盖住元素 1/4 就删 —— 一行元素可能横跨同排多个单元格/多块，
/// 覆盖两格时合计也就 ~1/3）；保留判定用 0.10（沾到保留块就不删）。
bool _overlapsHalf(double l, double b, double r, double t, List<double> box) =>
    _overlapsFrac(l, b, r, t, box, 0.25);

bool _overlapsFrac(
    double l, double b, double r, double t, List<double> box, double frac) {
  if (box.length != 4) return false;
  final ol = box[0] < box[2] ? box[0] : box[2];
  final or = box[0] < box[2] ? box[2] : box[0];
  final ob = box[1] < box[3] ? box[1] : box[3];
  final ot = box[1] < box[3] ? box[3] : box[1];
  final w = (r < or ? r : or) - (l > ol ? l : ol);
  if (w <= 0) return false;
  final h = (t < ot ? t : ot) - (b > ob ? b : ob);
  if (h <= 0) return false;
  final ew = (r - l).abs();
  final eh = (t - b).abs();
  if (ew <= 0 || eh <= 0) return true;
  return w * h >= frac * ew * eh;
}
