// 原生图片笔记：把**书里的原图**（EPUB 的 ImageItem / PDF 的页内图片对象）
// 登成一条笔记，不复制字节、不写回几何。
//
// 用户裁定 2026-11-07 逐字：「原生的图片元素能否作为笔记？它是不会被变形的图片笔记，
// 只是加入了笔记里能够实现跳转。它的选中模式沿用我们现成的就好，但请记住它不会被
// 拖拽或者缩放。」四条硬语义落到这份文件里：
//   1. 原图**不落盘** —— body 里只有「图在书里的定位」，字节永远现从书取。
//      这一条就是「不会被变形」的机械保证：没有副本，就没有副本被改坏的可能。
//   2. 定位两种格式（PDF 没有可引用的对象路径，矩形本身就是定位；EPUB 的 zip 内
//      路径在书里唯一，页号只进 target.page 供跳转）：
//        imgref:epub,<zip 内路径>
//        imgref:pdf,<页号>,<l>,<t>,<r>,<b>      （页内 pt，左上原点，四条边）
//      后跟一行 rect:<l>,<t>,<w>,<h>（纸张点，与截图笔记同一个格式）—— 那行只作
//      跳转落点提示与选中几何，**不参与渲染**，也不许被拖拽/缩放改写。
//   3. 选中模式沿用现成的：本文件不新增任何命中/浮卡/蓝框判据。
//   4. 不可拖拽、不可缩放：几何写回唯一闸门是 [nativeImageGeometryWriteAllowed]，
//      宿主那三条写 rect: 的入口（蓝框拖动、插图 move/resize 的笔记同步）都先过它。
//
// 为什么单独成文件：与 capture_hit.dart 同一个理由 —— 「一行 body 讲的是哪张原图」
// 与「这条笔记能不能被写几何」都是能脱离窗口单测的纯判据，塞进 6000 行宿主就测不住。
// 本文件不许 import 任何 widget / pdfium / 引擎层。
import 'dart:ui' show Rect;

import 'notes/notes_model.dart';

/// 原生图片在书里的定位种类。
enum NativeImageKind {
  /// EPUB：zip 内路径（书内唯一）。
  epub,

  /// PDF：页号 + 页内矩形（pt）。
  pdf,
}

/// body 首行的前缀（判据只写这一处）。
const String kNativeImageBodyPrefix = 'imgref:';

/// 这张 EPUB 图能不能登成笔记：内联 data: 图**不许**。
///
/// 为什么：data: 那一串就是整张图的 base64（几十 KB 到几 MB），写进 body 等于
/// 把图片字节抄进存档 JSON —— 正是「原图不落盘」要防的那件事（存档撑爆，而且
/// 抄出来的那份从此可以被改，就不是「不会被变形」了）。这类图仍然能双击看、
/// 能复制，只是不进笔记栏。
bool nativeImagePathRefable(String path) =>
    path.isNotEmpty && !path.startsWith('data:');

/// 一条原生图片笔记的定位。
class NativeImageRef {
  /// EPUB 那张原图（[path] = zip 内路径）。
  const NativeImageRef.epub({required this.path})
      : kind = NativeImageKind.epub,
        page = -1,
        paperRect = Rect.zero;

  /// PDF 页内那张图（[page] 0 基，[paperRect] 页内 pt）。
  const NativeImageRef.pdf({
    required this.page,
    required this.paperRect,
  })  : kind = NativeImageKind.pdf,
        path = '';

  final NativeImageKind kind;

  /// zip 内路径（EPUB）；PDF 为空串。
  final String path;

  /// 0 基页号（PDF）；EPUB 为 -1（EPUB 的页号只在 target.page 里）。
  final int page;

  /// 页内矩形（PDF，pt）；EPUB 为 Rect.zero（EPUB 的几何在 rect: 行里）。
  final Rect paperRect;

  /// 稳定身份串：同一张图重复登记必须得到同一个笔记 id，否则「双击两次开窗、
  /// 按两次加入笔记」就会攒出第二条一模一样的笔记。
  String get locationKey => kind == NativeImageKind.epub
      ? 'epub:' + path
      : 'pdf:' +
          page.toString() +
          ',' +
          _f(paperRect.left) +
          ',' +
          _f(paperRect.top) +
          ',' +
          _f(paperRect.right) +
          ',' +
          _f(paperRect.bottom);

  /// body 首行。
  ///
  /// 分隔符是**逗号**（`imgref:epub,<路径>` / `imgref:pdf,<页>,<四边>`），与
  /// [parseNativeImageRef] 的切法严格对称 —— 不能直接拿 [locationKey] 拼：
  /// 那个串用冒号分隔种类（`epub:` / `pdf:`），而 EPUB 的路径里**允许出现
  /// 逗号**（真书里就有 `图 1,2.png`），解析侧只切第一个逗号，冒号版会把
  /// 路径前半截当成种类名，整条定位读不出来。
  String encode() => kNativeImageBodyPrefix +
      (kind == NativeImageKind.epub
          ? 'epub,' + path
          : 'pdf,' +
              page.toString() +
              ',' +
              _f(paperRect.left) +
              ',' +
              _f(paperRect.top) +
              ',' +
              _f(paperRect.right) +
              ',' +
              _f(paperRect.bottom));

  /// 与 [other] 讲的是不是同一张图：EPUB 比路径，PDF 比页号 + 矩形逐边。
  ///
  /// 矩形为什么按四边比而不是恒等：pdfium 每次枚举报的 bbox 有 0.01pt 量级的
  /// 浮点尾数（见 pdf_image_objects.dart 的 kPdfImageRectMergeTolerance），写死
  /// == 会让「同一张图第二次加」被判成新图而攒出第二条。
  bool sameLocationAs(NativeImageRef other) {
    if (other.kind != kind) return false;
    if (kind == NativeImageKind.epub) return other.path == path;
    return other.page == page &&
        nativeImageRectMatches(other.paperRect, paperRect);
  }

  @override
  String toString() => 'NativeImageRef(' + locationKey + ')';
}

/// 纸面几何（rect: 行）的容差（pt）：与宿主的 captureRectMatches 同一档 ——
/// 两条链路认「同一个框」的松紧必须一致，否则一边认一边不认。
const double kNativeImageRectTolerance = 2.0;

/// 两个矩形逐边是否算同一个（左/上/宽/高四边各比一次，容差 [tol]）。
bool nativeImageRectMatches(Rect a, Rect b,
    {double tol = kNativeImageRectTolerance}) {
  bool close(double x, double y) => (x - y).abs() <= tol;
  return close(a.left, b.left) &&
      close(a.top, b.top) &&
      close(a.width, b.width) &&
      close(a.height, b.height);
}

/// 这条 body 是原生图片笔记吗（首行 imgref:）。
bool isNativeImageBody(String body) => body.startsWith(kNativeImageBodyPrefix);

/// 只有**截图**笔记进纸面蓝框链：captures/ 前缀。
///
/// 这一句是宿主 _isShotRel 的本体（同一语义只写一处判据，AGENTS §3）：
/// 插图落 images/、原生图片根本没有 img: 行，两条都不进蓝框链 ——
/// 「不会被拖拽或者缩放」在选中这一侧的落点。
bool nativeImageIsCaptureRel(String? rel) =>
    rel != null && rel.startsWith('captures/');

/// 拖拽/缩放写回几何之前唯一的闸门：原生图片笔记不许被写 rect:。
///
/// 宿主三条入口都问它（[_pushBoxRectStep] 的蓝框拖动、updateBoxRect 的直接
/// 写回、_syncImageNoteRect 的插图几何同步）。返回 false = 这一步一个字节都不
/// 许改：imgref 笔记的 rect: 只是跳转落点提示，改了它既不影响书上的图（图是
/// 书排的），也会把「原图在纸上的位置」记错 —— 两头都是损失。
bool nativeImageGeometryWriteAllowed(String body) => !isNativeImageBody(body);

/// rect: 行（纸张点，l,t,w,h，两位小数）—— 与宿主 bodyWithRectLine 同一个格式。
String nativeImageRectLine(Rect paper) =>
    'rect:' + _f(paper.left) + ',' + _f(paper.top) + ',' + _f(paper.width) + ',' + _f(paper.height);

/// 完整 body：imgref: 行 + rect: 行（+ 可选的人类文本）。
String nativeImageBody({
  required NativeImageRef ref,
  required Rect paperRect,
  String text = '',
}) {
  final String head = ref.encode() + '\n' + nativeImageRectLine(paperRect);
  return text.isEmpty ? head + '\n' : head + '\n' + text;
}

/// body 首行 → 定位；不是 imgref 或数据不合法返回 null（宁可当没这条笔记，
/// 也不让一行坏文本把详情区带崩）。
NativeImageRef? parseNativeImageRef(String body) {
  if (!isNativeImageBody(body)) return null;
  final int nl = body.indexOf('\n');
  final String line = (nl < 0 ? body : body.substring(0, nl)).trim();
  final String rest = line.substring(kNativeImageBodyPrefix.length);
  final int comma = rest.indexOf(',');
  if (comma < 0) return null;
  final String kind = rest.substring(0, comma);
  final String tail = rest.substring(comma + 1);
  if (kind == 'epub') {
    final String path = tail.trim();
    // data: 那类内联图在写入侧就被 nativeImagePathRefable 拦了；这里再挡一次，
    // 免得一行坏 body（手改/旧版本写出来的）把整棵详情区拖去解 base64。
    if (!nativeImagePathRefable(path)) return null;
    return NativeImageRef.epub(path: path);
  }
  if (kind == 'pdf') {
    final List<String> v = tail.split(',');
    if (v.length != 5) return null;
    final int? page = int.tryParse(v[0].trim());
    final List<double?> n =
        v.sublist(1).map((String s) => double.tryParse(s.trim())).toList();
    if (page == null || page < 0 || n.any((double? d) => d == null)) return null;
    final Rect r = Rect.fromLTRB(n[0]!, n[1]!, n[2]!, n[3]!);
    if (r.width <= 0 || r.height <= 0) return null;
    return NativeImageRef.pdf(page: page, paperRect: r);
  }
  return null;
}

/// 定位 → 纸面几何：EPUB 从 rect: 行拿（首行只有路径），PDF 的 imgref 行本身就
/// 带矩形（rect: 行与它同源，优先信 imgref，缺了才回退 rect:）。
Rect? nativeImagePaperRectOf(String body) {
  final NativeImageRef? ref = parseNativeImageRef(body);
  if (ref == null) return null;
  if (ref.kind == NativeImageKind.pdf) return ref.paperRect;
  return parseRectLine(body);
}

/// body 里第一处 rect: 行 → 纸张矩形（格式不对返回 null）。
Rect? parseRectLine(String body) {
  for (final String raw in body.split('\n')) {
    final String line = raw.trim();
    if (!line.startsWith('rect:')) continue;
    final List<String> v = line.substring(5).split(',');
    if (v.length != 4) return null;
    final List<double?> n =
        v.map((String s) => double.tryParse(s.trim())).toList();
    if (n.any((double? d) => d == null)) return null;
    return Rect.fromLTWH(n[0]!, n[1]!, n[2]!, n[3]!);
  }
  return null;
}

/// imgref 笔记的机器头部行（imgref: 行 + 紧随的 rect: 行）。
///
/// 机器行**不进编辑框**（与截图笔记同一条规矩：那是恢复落点的几何，只归机器读）。
/// 非 imgref body 返回空列表。
List<String> nativeImageTechHead(String body) {
  if (!isNativeImageBody(body)) return const <String>[];
  final List<String> head = <String>[];
  for (final String raw in body.split('\n')) {
    final String line = raw.trim();
    if (head.isEmpty) {
      if (!isNativeImageBody(line)) break;
      head.add(line);
      continue;
    }
    if (!line.startsWith('rect:')) break;
    head.add(line);
  }
  return head;
}

/// 剥掉机器头部 → 用户写的正文（编辑区显示的那一份）。
String stripNativeImageTech(String body) {
  final List<String> lines = body.split('\n');
  int cut = 0;
  for (final String line in lines) {
    final String t = line.trim();
    final bool machine =
        cut == 0 ? isNativeImageBody(t) : (cut == 1 && t.startsWith('rect:'));
    if (!machine) break;
    cut++;
  }
  if (cut == 0) return body;
  return lines.sublist(cut).join('\n');
}

/// 写回用户正文：机器头部原样排在最前（顺序与 [nativeImageBody] 一致）。
String nativeImageBodyWithText(String body, String text) {
  final List<String> head = nativeImageTechHead(body);
  if (head.isEmpty) return text;
  return head.join('\n') + '\n' + text;
}

/// 建一条原生图片笔记（纯函数：只吃定位与落点，不碰窗口、不碰书）。
///
/// id 走 [userIdFor]（内容摘要）：同一张图重复登记得到**同一个 id**，
/// tree.put 覆盖而不是攒新行 —— 「开窗两次、加两次笔记」不该长出两条笔记。
NotesNote buildNativeImageNote({
  required NativeImageRef ref,
  required String rootId,
  required String parentId,
  required int order,
  required int page,
  required String bookKey,
  required Rect paperRect,
  required String label,
  String text = '',
}) =>
    NotesNote(
      id: userIdFor(rootId, 0, 'imgref-' + ref.locationKey),
      kind: NotesNoteKind.user,
      label: label,
      parentId: parentId,
      order: order,
      // 点这条笔记跳到它所在那一页：与 img: 截图笔记同一套 target 语义。
      target: NoteTarget(page: page, href: '', bookKey: bookKey),
      body: nativeImageBody(ref: ref, paperRect: paperRect, text: text),
    );

/// 笔记栏一行的摘要（label）：两种定位各写一句人话，不含任何几何数字。
///
/// 为什么 label 里不写 rect：那四个数在 body 的 imgref/rect 行里已经有一份，
/// 抄进标题就变成两处真相（AGENTS §3），而且用户看到的是一串没用的浮点。
String nativeImageNoteLabel(NativeImageRef ref) =>
    ref.kind == NativeImageKind.epub
        ? '书中原图 ' + fileNameOf(ref.path)
        : '书中图片 · 第 ' + (ref.page + 1).toString() + ' 页';

/// 路径最后一节（与 img_viewer 的 imgViewerFileName 同一口径，本文件不 import
/// widget 层所以自己实现一次；只用于标题文案，不参与任何判据）。
String fileNameOf(String path) {
  final int slash = path.lastIndexOf('/');
  return slash >= 0 ? path.substring(slash + 1) : path;
}

/// 这张原图已经在笔记栏里了吗（同书 + 同定位）。
///
/// 判据与 [nativeImageGeometryWriteAllowed] 分家：这条管「要不要新建」，
/// 那条管「要不要改几何」，两件事在界面上是两颗不同的按钮。
NotesNote? findNativeImageNote(
  Iterable<NotesNote> notes, {
  required NativeImageRef ref,
  required String bookKey,
}) {
  for (final NotesNote n in notes) {
    final NativeImageRef? r = parseNativeImageRef(n.body);
    if (r == null) continue;
    if (bookKey.isNotEmpty &&
        n.target.bookKey.isNotEmpty &&
        n.target.bookKey != bookKey) {
      continue;
    }
    if (r.sameLocationAs(ref)) return n;
  }
  return null;
}

String _f(double v) => v.toStringAsFixed(2);
