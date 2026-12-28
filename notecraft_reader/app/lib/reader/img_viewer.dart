// EPUB 插图查看器：命中判据 + 全屏看图弹窗。
//
// 几件容易写错的事，写在这里免得下次再踩：
//   1. ImageItem 的 x/y 是**正文区坐标**（epub_layout.dart 绘制时统一
//      canvas.translate(contentOrigin)），而纸面点击拿到的是**纸张坐标**
//      ⟹ 判据必须先 shift(contentOrigin)，否则整页的图都差一个页边距，
//      看上去「点中了却没反应」。
//   2. 插图数据源不走 EpubImageProvider：它的 ImageCache 键是
//      (epoch, path)，与 1600px 那份撞键，maxDecodeWidth 传多少都只会
//      拿回缓存里的降采样图。查看器要原分辨率，于是走字节入口 MemoryImage
//      （宿主把 EpubBookSource 的 read 结果交进来）。
//   3. 舞台必须是「整窗 + 原始像素尺寸」的 InteractiveViewer。给图套一个按
//      contain 算出来的小盒子（0.94 / Padding / Center），放大后就只能在那一
//      小块里挪、顶边 —— 用户说的「两边被固定住了」就是这个。fit 只体现在
//      **初始矩阵**上：图本身永远按原始像素摆，缩放到 20 倍也不会被框住。
//   4. 弹窗必须全透明。ShowDialog 的 barrierColor、Material 底色、舞台黑底
//      任何一层不透明，读者的页面就被一块黑板盖住；信息条只能是悬浮胶囊。
//   5. 笔迹只存**图片归一化坐标**（相对未旋转未镜像的像素盒子 0..1）。屏幕与
//      归一化之间的换算只发生在落笔与绘制那一刻：旋转、镜像、缩放、改窗口
//      尺寸都不碰笔迹数据。把屏幕坐标存进笔迹，上面四件事里任何一件都会让
//      笔迹和图片错位，而且错位之后没法还原。
//   6. 涂鸦模式下 InteractiveViewer 只留 scaleEnabled（桌面滚轮缩放归它管，
//      interactive_viewer.dart:944），panEnabled 关掉；指针由外层 Listener
//      自己收 —— 落笔不跟 IV 抢手势，也不用 GestureDetector。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton;

import 'paged/pointer_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/log.dart';
import '../legacy/epub_engine/epub_layout.dart';
import 'ink/ink_layer.dart';
import 'paged/paged_ink_layer.dart';
import 'shell/shell_chrome.dart';
import 'tools/ink_model.dart';

/// 命中容差（纸面像素）。1pt 之内算命中：手指/触控板落点比图边略外
/// 一点点时也算，不让人「明明点在图上却翻页了」。
const double kEpubImageHitTolerance = 1.0;

/// 插图在纸面上的矩形（纸张坐标）。
Rect epubImageRect(ImageItem item, {Offset contentOrigin = Offset.zero}) =>
    Rect.fromLTWH(item.x, item.y, item.width, item.height).shift(contentOrigin);

/// 纸面点 [paperPoint] 命中了哪张插图（纸张坐标，不是正文区坐标）。
///
/// 多图重叠时取**面积小的那张**——同一块纸上后画的那张通常就是放在上面的
/// 小图（装饰图、印章、公式图），点它比点底下的大背景图更符合意图；
/// 面积相同时取后画的（items 顺序即绘制顺序）。
ImageItem? epubImageHitAt(
  LaidOutPage page,
  Offset paperPoint, {
  double tolerance = kEpubImageHitTolerance,
}) {
  ImageItem? best;
  double bestArea = double.infinity;
  final Offset origin = page.contentOrigin;
  for (final PageItem item in page.items) {
    if (item is! ImageItem) continue;
    if (!epubImageRect(
      item,
      contentOrigin: origin,
    ).inflate(tolerance).contains(paperPoint)) {
      continue;
    }
    final double area = item.width * item.height;
    if (area <= bestArea) {
      best = item;
      bestArea = area;
    }
  }
  return best;
}

/// 查看器里图片自身的显示矩阵：先转 [quarterTurns] 个 90°，再（可选）水平
/// 镜像。取 S·R 而不是 R·S，是为了让「镜像」在**屏幕**坐标里翻——无论转到
/// 第几个 90°，眼睛看到的都是左右对调。
Matrix4 imgViewerMatrix(int quarterTurns, bool mirrored) {
  final Matrix4 m = Matrix4.rotationZ(quarterTurns * math.pi / 2);
  if (!mirrored) return m;
  return Matrix4.diagonal3Values(-1, 1, 1)..multiply(m);
}

// ── 笔迹（图片归一化空间） ─────────────────────────────────────────────────

/// 一笔涂鸦。坐标全在**图片归一化空间**：相对 `pixelWidth × pixelHeight`
/// 的像素盒子（未旋转、未镜像）的 (0..1, 0..1)。屏幕坐标一律不进这个类型 ——
/// 理由见文件头第 5 条。
class ImgViewerStroke {
  const ImgViewerStroke({
    required this.points,
    required this.widthNorm,
    required this.color,
    this.pressures,
    this.erased,
    this.eraserApplied = false,
  });

  /// 采样点，每个都在 0..1（落笔时越界的部分夹到边上）。单点 = 一个圆点。
  final List<Offset> points;

  /// 线宽相对**图片宽**：3px 的笔落在 300px 宽的图上 ⟹ 0.01。
  /// 用图片宽做分母，缩放时线宽才会跟着图一起变粗变细。
  final double widthNorm;

  final Color color;

  /// 逐点压感（0..1，与 [points] **等长**）。null = 这一笔没有压感信息。
  ///
  /// 为什么必须原样带走：压感是原生笔刷的形状（粗细沿笔画变化），丢在
  /// 交换格式里，纸面上缩回去的墨就和用户在看图窗里看到的不是同一笔。
  final List<double>? pressures;

  /// 这一笔被橡皮挖掉的范围（遮挡圆，归一化）。null/空 = 没被擦过。
  ///
  /// 看图窗里的橡皮是原生语义（按半径挖掉一段、其余保留），所以回传时
  /// **点列一个都不改**，只把这些圆交给宿主 —— 点列保真、切口等于笔刷圆弧。
  final List<ImgViewerEraseCircle>? erased;

  /// true = 这一笔是**橡皮轨迹**（画擦除预览 + 命中测试用），永远不会进
  /// [ImgViewer.onInk] 的回传列表；回传列表里这个字段恒为 false。
  final bool eraserApplied;
}

/// 一个擦除遮挡（归一化口径）：圆心相对图片像素盒，半宽相对**图宽**，
/// 半高相对**图高**，圆角半径相对图宽。
///
/// 为什么半宽与半高分开存：归一化空间是**各向异性**的（x 除以图宽、y 除以
/// 图高），正方形橡皮在这里是矩形 —— 两个分母混用，擦痕就会是椭圆。
class ImgViewerEraseCircle {
  const ImgViewerEraseCircle({
    required this.center,
    required this.radiusNorm,
    required this.halfHNorm,
    required this.cornerNorm,
  });

  final Offset center;
  final double radiusNorm;
  final double halfHNorm;
  final double cornerNorm;
}

/// 看图窗的墨挂在哪一页/哪一格/哪本书上（虚拟纸面的身份）。
///
/// 为什么要它：原生笔迹的存储键是 (bookKey, page, pane)，看图窗里的墨必须
/// 自成一路，绝不能和阅读器真正的第 0 页、第 1 格撞上（撞上就是「看图时涂的
/// 字跑到书页上」）。这三个值只在 [PagedInkLayer] 挂载与回传过滤时使用。
/// 弹窗开窗次数（探针：看「两层弹窗」是不是真的开了两次）。
int _dlgOpenCount = 0;

/// 看图窗当前开着（探针 + 本地保护）。
///
/// 用户 2026-11-10：「双击插入图片的底下有字的话还会选中底下的文字」。
/// 弹窗显示期间纸面不应该收到任何指针，这个标记是那件事的单一判据。
bool imgViewerOpen = false;

const int kImgViewerInkPage = 0;
const int kImgViewerInkPane = 1;
const String kImgViewerInkBookKey = '@img-viewer';

/// 为什么笔迹走原生栈而不是自绘（方案写在代码旁边，改之前先读这段）：
///
/// 1. **虚拟纸面 = 图片像素盒**。看图窗给 [PagedInkLayer] 传 scale = 1、
///    paperSize = 像素，于是层里那套「局部像素 ÷ scale = 纸张坐标」原样成立：
///    纸张坐标就是图片像素坐标，纸原点在盒子左上角。图本身的缩放、旋转、
///    镜像全都挂在墨层**外面**的 Transform / InteractiveViewer 上，墨跟着图
///    一起变 —— 不需要为「图被放大 3 倍」再写一套换算。
/// 2. **压感/笔刷/橡皮一条不落**：落墨是 [PagedInkLayer] 自己的原始指针链，
///    读的是 PointerEvent.pressure，画的是 paintPagedPressureStroke 的那条
///    曲线。自绘那条路只有「每段同宽」，那是假笔。
/// 3. **交换格式仍是归一化坐标**：墨在层里以图片像素存着，关窗时才除一次
///    图片宽高变成 0..1（[ImgViewerStroke]），宿主再按图片框乘回纸张坐标。
///    屏幕坐标从不进笔迹 —— 图一放大/旋转/镜像，存屏幕坐标的墨就全错了。
/// 4. **一条栈**：工具、颜色、笔模式、橡皮档位、撤销都在同一个
///    [InkController] 上。看图窗默认自建一个（宿主没注入时），注入接口见
///    [showImgViewerIfHit] 的 controller 参数 —— 宿主那一条才是「全局唯一」。


/// 图片盒子坐标 → 舞台坐标。变换链必须与 `_stage()` 的层级**逐层对上**：
/// 先过里层 Transform（绕盒子中心旋转/镜像，镜像取 S·R，见 [imgViewerMatrix]），
/// 再过 InteractiveViewer 的矩阵。少算任何一层，笔迹都会和图片错位。
Offset imgViewerBoxToStage(
  Offset boxPoint, {
  required Matrix4 view,
  required int quarterTurns,
  required bool mirrored,
  required double pixelW,
  required double pixelH,
}) {
  final Offset center = Offset(pixelW / 2, pixelH / 2);
  final Offset turned =
      MatrixUtils.transformPoint(
        imgViewerMatrix(quarterTurns, mirrored),
        boxPoint - center,
      ) +
      center;
  return MatrixUtils.transformPoint(view, turned);
}

/// 舞台坐标 → 图片盒子坐标（[imgViewerBoxToStage] 的逆）。
Offset imgViewerStageToBox(
  Offset stagePoint, {
  required Matrix4 view,
  required int quarterTurns,
  required bool mirrored,
  required double pixelW,
  required double pixelH,
}) {
  final Offset inView = MatrixUtils.transformPoint(
    Matrix4.inverted(view),
    stagePoint,
  );
  final Offset center = Offset(pixelW / 2, pixelH / 2);
  return MatrixUtils.transformPoint(
        Matrix4.inverted(imgViewerMatrix(quarterTurns, mirrored)),
        inView - center,
      ) +
      center;
}

/// 归一化坐标 → 舞台坐标。
Offset imgViewerNormToStage(
  Offset norm, {
  required Matrix4 view,
  required int quarterTurns,
  required bool mirrored,
  required double pixelW,
  required double pixelH,
}) => imgViewerBoxToStage(
  Offset(norm.dx * pixelW, norm.dy * pixelH),
  view: view,
  quarterTurns: quarterTurns,
  mirrored: mirrored,
  pixelW: pixelW,
  pixelH: pixelH,
);

/// 舞台坐标 → 归一化坐标。**夹到 0..1**：笔可以拖出图片，落进笔迹的点不能
/// 越界（越界的点交给宿主也没法换算成页内坐标）。
Offset imgViewerStageToNorm(
  Offset stagePoint, {
  required Matrix4 view,
  required int quarterTurns,
  required bool mirrored,
  required double pixelW,
  required double pixelH,
}) {
  final Offset box = imgViewerStageToBox(
    stagePoint,
    view: view,
    quarterTurns: quarterTurns,
    mirrored: mirrored,
    pixelW: pixelW,
    pixelH: pixelH,
  );
  return Offset(
    pixelW <= 0 ? 0 : (box.dx / pixelW).clamp(0.0, 1.0).toDouble(),
    pixelH <= 0 ? 0 : (box.dy / pixelH).clamp(0.0, 1.0).toDouble(),
  );
}

/// 插图文件名（信息条与 OPEN 探针共用）：路径的最后一节。
String imgViewerFileName(String path) {
  final int slash = path.lastIndexOf('/');
  return slash >= 0 ? path.substring(slash + 1) : path;
}

/// 宿主接线：纸面点命中插图就打开查看器并**吞掉**这次点击，返回 true。
///
/// [imageOf] 由调用方给出（宿主才知道怎么读到原图字节），本文件不碰
/// EpubBookSource，所以能被纯 widget 测试驱动。
///
/// [onInk] 在关窗时回传**归一化笔迹 + 这张图在纸上的矩形**（均是纸张点
/// 口径的 Rect，由 [epubImageRect] 用本页 contentOrigin 算出）。把矩形和
/// 笔迹一起交出去，宿主才能只做一次乘法就把墨缩回页面上；让宿主自己再算
/// 一遍命中项，等于把「点中的是哪张图」这件事算两遍，早晚不一致。
///
/// null = 纯看图，行为与加涂鸦之前完全一致。
bool showImgViewerIfHit(
  BuildContext context,
  LaidOutPage page,
  Offset paperPoint, {
  required ImageProvider? Function(ImageItem item) imageOf,
  Rect? confine,
  double dim = 0.18,
  InkController? controller,
  void Function(List<ImgViewerStroke> strokes, Rect paperRect)? onInk,
  // 复制通道与 [showImgViewerBytes] 的 copyBytes 同一语义，但这条路只有
  // ImageProvider（EPUB 引擎的解码件），拿不到原字节 ⟹ 宿主再给一只
  // rawBytesOf 现取（通常就是 zip 里那份原图）。两者齐了按钮才出现。
  Uint8List? Function(ImageItem item)? rawBytesOf,
  void Function(Uint8List bytes)? copyBytes,
  // 压暗遮罩是否也盖住**图本身**（用户 2026-11-08 第 3 点）。默认 false =
  // 只压暗背景（旧行为：图保持原亮度，方便看清内容）。
  bool dimImage = false,
  // 「加入笔记」通道（原生图片笔记，用户裁定 2026-11-07）：宿主知道这张图的
  // 书内定位，按钮按下时由它建笔记 —— 查看器一个字节都不落盘（落盘的副本就
  // 会「被变形」）。null = 按钮不出现（截图窗、插图窗那些旧入口行为不变）。
  void Function()? addNote,
  // 这张图已经在笔记栏里了：按钮变灰、tooltip 说明，点了不重复建（幂等的
  // UI 那一半；判据本身在宿主，与 native_image_note 的 findNativeImageNote）。
  bool noteAdded = false,
}) {
  final ImageItem? hit = epubImageHitAt(page, paperPoint);
  if (hit == null) return false;
  // 拿不到原图字节（data-uri 坏了 / 文件读不出）就别吞点击：让这一下照常
  // 走选择与截图，用户至少不会遇到「点了没反应」。
  final ImageProvider? image = imageOf(hit);
  if (image == null) return false;
  // 纸张坐标：ImageItem 的 x/y 是正文区坐标，必须 shift 一次 contentOrigin
  // （与 epubImageHitAt 的判据同一个矩形）。
  final Rect paperRect = epubImageRect(hit, contentOrigin: page.contentOrigin);
  // 探针：这个入口被调了几次、从哪里调的
  // （用户 2026-11-10：「epub 双击插入图片会同时出现两层弹窗」）。
  {
    final List<String> st = StackTrace.current.toString().split('\n');
    Log.instance.info('img',
        'IMGDlg-OPEN site=ifHit n=' + (++_dlgOpenCount).toString() + ' '
            'stack=' + st.skip(1).take(3).map((String e) => e.trim()).join(' | '));
  }
  imgViewerOpen = true;
  unawaited(showDialog<void>(
    context: context,
    // 全透明遮罩：读者页原样透出来，弹窗只多了一张图和一颗胶囊。
    barrierColor: const Color(0x00000000),
    // 点遮罩即关（用户 2026-11-08：以前只有点阅读区能退，点目录/笔记栏退不出）。
    // 光开这个还不够 —— 见 ImgViewer 里那层全窗 Listener 的注释。
    barrierDismissible: false, // 实验：排除「遮罩点击关窗」
    builder: (BuildContext _) => ImgViewer(
      image: image,
      name: imgViewerFileName(hit.path),
      pixelWidth: hit.naturalWidth.round(),
      pixelHeight: hit.naturalHeight.round(),
      confine: confine,
      dim: dim,
      dimImage: dimImage,
      controller: controller,
      // 查看器自己不认识纸张：它只回传归一化笔迹，矩形在这里补上。
      onInk: onInk == null
          ? null
          : (List<ImgViewerStroke> strokes) => onInk(strokes, paperRect),
      onCopy: (rawBytesOf == null || copyBytes == null)
          ? null
          : () {
              final Uint8List? b = rawBytesOf(hit);
              if (b == null || b.isEmpty) return;
              copyBytes(b);
            },
      onAddNote: addNote,
      noteAdded: noteAdded,
    ),
  ).whenComplete(() => imgViewerOpen = false));
  return true;
}

/// 看图窗的**字节入口**：宿主已经拿到原图字节时走这条（插图那套
/// [showImgViewerIfHit] 要 LaidOutPage 的排版结果，截图笔记没有）。
///
/// 尺寸必须由调用方给（[pixelWidth] / [pixelHeight]），查看器自己不解码：
/// 舞台 child 尺寸、fit 基准、笔迹归一化的分母三处共用这一个数，而它首帧
/// 就得有 —— `decodeImageFromList` 是异步的，先摆一个猜的盒子会让紧凑的图
/// 跳一下、涂鸦落点跟着错。截图产物恒为 PNG，宿主用 `pngPixelSize` 读 IHDR
/// 拿到的就是精确值。
///
/// [paperRect] 是这张图在纸面上的矩形（截图笔记的 `rect:` 行）：查看器不认识
/// 纸张，只回传归一化笔迹，矩形在这一层补进 [onInk]。没有矩形（或没有
/// [onInk]）就当纯看图 —— 墨写不回页面，不如不给画。
///
/// [copyBytes] 是「复制图片」的宿主通道：胶囊上多一颗复制按钮，按下去把
/// **开窗时那份原图字节**交给宿主（与 paged_capture_layer 的 copyImage 参数
/// 同一形状）。Flutter 的 Clipboard 只搬得动文本，图像复制必须由宿主做
/// （PNG 落盘 + PowerShell SetImage，见 hybrid_main 的 _copyCaptureImage），
/// 本文件不 import 任何平台代码，才能被纯 widget 测试驱动。null = 按钮不出现。
///
/// 复制的是**原图字节**：不含窗口里临时做的旋转/镜像/缩放，也不含涂鸦墨 ——
/// 旋转镜像只改显示矩阵、一律不落盘（见 [ImgViewer] 类注释），涂鸦回写走
/// [onInk] 那条通道。显示、墨、复制三件事语义分开，复制恒等于原图。
bool showImgViewerBytes(
  BuildContext context,
  Uint8List bytes, {
  required int pixelWidth,
  required int pixelHeight,
  Rect? confine,
  double dim = 0.18,
  // 压暗遮罩是否也盖住图本身（用户 2026-11-08 第 3 点）。
  bool dimImage = false,
  Rect? paperRect,
  InkController? controller,
  void Function(List<ImgViewerStroke> strokes, Rect paperRect)? onInk,
  void Function(Uint8List bytes)? copyBytes,
  // 「加入笔记」：与 [showImgViewerIfHit] 同一条通道 —— 只有宿主知道该把这张图
  // 的哪个定位写进笔记（PDF 是页 + rect，EPUB 是 zip 路径），所以参数是闭包。
  void Function()? addNote,
  bool noteAdded = false,
}) {
  if (bytes.isEmpty) return false;
  final Rect? rect = paperRect;
  final void Function(List<ImgViewerStroke> strokes)? ink =
      onInk == null || rect == null
      ? null
      : (List<ImgViewerStroke> strokes) => onInk(strokes, rect);
  // 探针：这个入口被调了几次、从哪里调的
  // （用户 2026-11-10：「epub 双击插入图片会同时出现两层弹窗」）。
  {
    final List<String> st = StackTrace.current.toString().split('\n');
    Log.instance.info('img',
        'IMGDlg-OPEN site=bytes n=' + (++_dlgOpenCount).toString() + ' '
            'stack=' + st.skip(1).take(3).map((String e) => e.trim()).join(' | '));
  }
  imgViewerOpen = true;
  unawaited(showDialog<void>(
    context: context,
    // 与插图入口同一个透明遮罩：查看器不能盖住读者页背景。
    barrierColor: const Color(0x00000000),
    barrierDismissible: false, // 实验：排除「遮罩点击关窗」
    builder: (BuildContext _) => ImgViewer(
      // MemoryImage：字节已经在手，不再问任何 provider。
      image: MemoryImage(bytes),
      name: '截图',
      pixelWidth: pixelWidth,
      pixelHeight: pixelHeight,
      confine: confine,
      dim: dim,
      dimImage: dimImage,
      controller: controller,
      onInk: ink,
      // 闭包在这里把开窗那份 bytes 绑死：按钮按下时复制的就是它。
      onCopy: copyBytes == null ? null : () => copyBytes(bytes),
      onAddNote: addNote,
      noteAdded: noteAdded,
    ),
  ).whenComplete(() => imgViewerOpen = false));
  return true;
}

/// 全屏看图：缩放 / 平移 / 旋转 90° / 水平镜像 / ESC 关闭。
/// 旋转与镜像只改显示矩阵，一律不落盘。
///
/// 舞台占满整个窗口，图按**原始像素尺寸**摆在里面（1px = 1px），
/// 缩放/平移交给 InteractiveViewer；打开时把矩阵落到「等比装进窗口并居中」。
class ImgViewer extends StatefulWidget {
  const ImgViewer({
    super.key,
    required this.image,
    required this.name,
    required this.pixelWidth,
    required this.pixelHeight,
    this.confine,
    this.dim = 0.18,
    this.dimImage = false,
    this.controller,
    this.onInk,
    this.onCopy,
    this.onAddNote,
    this.noteAdded = false,
  });

  /// 原分辨率像素源（查看器自己不解码、不缓存）。
  final ImageProvider image;
  final String name;

  /// 原始像素尺寸：既是舞台里 child 的尺寸，也是 fit 的基准。
  final int pixelWidth;
  final int pixelHeight;

  /// 看图窗允许占用的窗口矩形（阅读区）。null / 太小 = 整窗。
  /// 用户裁定 2026-11-05：图片不能高过阅读区，压住顶栏很难受。
  final Rect? confine;

  /// 弹窗背景压暗强度（0..0.9，0 = 全透）。用户要「稍微变暗」，不是全黑。
  final double dim;

  /// 压暗遮罩是否也盖住图本身（用户 2026-11-08 第 3 点）。
  ///
  /// false（默认）= 遮罩垫在舞台**下面**，只压暗读者页，图保持原亮度。
  /// true = 遮罩盖在舞台**上面**，图跟着一起变暗。
  final bool dimImage;

  /// 宿主手里那条原生笔迹控制器。null = 查看器自建一个（同一个类、同一套
  /// 压感/笔刷/橡皮/撤销实现），关窗时一起 dispose。
  ///
  /// 为什么留这个参数：真正「全局唯一」的那条栈在宿主 (_ink) 里，注进来
  /// 才能做到「看图窗里画的墨和书页上的墨是同一条撤销栈」。本次接线不改
  /// 宿主，默认走自建那条。
  final InkController? controller;

  /// 关闭（ESC / X / 点图外空白，三条路径都是 [_close]）时把**归一化笔迹**
  /// 交给宿主；空笔迹不回调。
  ///
  /// null = 纯看图：这条路径上行为与加涂鸦之前完全一致，一笔也不用回传。
  final void Function(List<ImgViewerStroke> strokes)? onInk;

  /// 「复制图片」按钮的通道（字节入口 [showImgViewerBytes] 已把原图字节绑进
  /// 闭包）。null = 胶囊上不出现这颗按钮。复制的是原图，不含显示端的
  /// 旋转/镜像，也不含涂鸦墨——涂鸦回写走 [onInk]，两条语义分开。
  final VoidCallback? onCopy;

  /// 「加入笔记」按钮的通道：按下把这张图的**书内定位**交给宿主登记成一条
  /// 原生图片笔记（imgref: body，见 reader/native_image_note.dart）。
  ///
  /// 为什么不传字节：传字节就会诱导出第二份图片文件，而「不会被变形」这条
  /// 硬语义的机械保证正是**没有副本** —— 笔记里显示的原图永远现从书里取。
  /// null = 胶囊上不出现这颗按钮（截图框窗、插图窗那些入口一个像素都不变）。
  final VoidCallback? onAddNote;

  /// true = 这张图已经在笔记栏里了：那颗按钮变灰（不可点），tooltip 说清楚。
  final bool noteAdded;

  @override
  State<ImgViewer> createState() => _ImgViewerState();
}

class _ImgViewerState extends State<ImgViewer> {
  final TransformationController _view = TransformationController();
  int _quarterTurns = 0;
  bool _mirrored = false;

  /// 当前矩阵的缩放（屏上比例，1 = 原始像素 1:1）。百分比显示的是它相对
  /// fit 的倍数，不是它自己。
  double _scale = 1;

  /// 舞台（= 整个窗口）尺寸，由 LayoutBuilder 填；fit 与百分比都按它算。
  Size _viewport = Size.zero;
  bool _fitPending = false;
  bool _fitScheduled = false;

  /// 首帧在布局阶段直接写 controller 时置位：那时还没有任何监听者需要
  /// setState（InteractiveViewer 还没建出来），写进来的值由当前这一帧的
  /// build 自己用，不需要重建。
  bool _silent = false;

  double get _pixelW => math.max(1, widget.pixelWidth).toDouble();
  double get _pixelH => math.max(1, widget.pixelHeight).toDouble();

  bool get _turned => (_quarterTurns & 1) == 1;

  // ── 涂鸦：界面状态（墨本身在原生 InkController 里，这里不存笔迹） ──────

  /// 原生笔迹控制器：工具、颜色、笔模式、压感曲线、笔刷、橡皮、撤销全在它
  /// 里面。宿主没注入就自己开一个（同一个类、同一套实现），关窗时一起 dispose。
  late final InkController _ink;

  /// 这个控制器是不是我们自己开的（自建才由我们 dispose）。
  late final bool _ownsInk;

  /// true = 涂鸦：落笔成墨。false = 查看：拖 = 平移、滚轮 = 缩放。
  bool _inkMode = false;
  bool _eraser = false;
  Color _penColor = inkColorPresets.first;

  /// 笔宽，单位是**图片像素**（1:1 时就是屏幕像素，与舞台「1px = 1px」同口径）。
  ///
  /// 只喂本层（[PagedInkLayer.penWidth]），**不动**全局的 PagedPenSettings：
  /// 否则在图上把笔调粗，回书里写字也一起变粗。
  double _penWidth = 3;

  ReaderPalette get _palette =>
      ReaderPalette(Theme.of(context).brightness == Brightness.dark);

  /// 橡皮半径（图片像素 = 虚拟纸面的纸张点）。比笔宽大一截，不然细笔擦不到。
  double get _eraserRadiusPx => math.max(8, _penWidth * 4);

  @override
  void initState() {
    super.initState();
    _view.addListener(_onViewChanged);
    final InkController? injected = widget.controller;
    _ownsInk = injected == null;
    _ink = injected ?? InkController();
    if (_ownsInk) {
      // 图上的墨要「按半径挖掉一段」（原生块擦）而不是整笔消失：一笔常常
      // 横跨半张图，整笔删等于让用户白白丢掉整条线。
      // 注入进来的控制器不替它改全局设置 —— 那是宿主的事。
      _ink.eraserMode = EraserMode.block;
    }
    _syncInk();
  }

  @override
  void dispose() {
    // 探针：谁在关窗（用户 2026-11-10：「会短暂进入弹窗再退出来」）。
    // 打调用栈前 6 帧，能看出是 Navigator.pop / 遮罩点击 / 宿主裁掉
    // 中的哪一条。探针只在 dispose 时打一次，不在绘制热路径上。
    {
      // 只留能看出「谁关的」那几帧：本仓库代码 + Navigator/Overlay/Routes。
      // 框架内部那一层的 _InactiveElements._unmount 不告诉我们任何事情。
      final List<String> st = StackTrace.current
          .toString()
          .split('\n')
          .skip(1)
          .take(25)
          .map((String e) => e.trim())
          .toList();
      Log.instance.info('img', 'IMGDlg-CLOSE full=' + st.join(' | '));
    }
    // _view 与自建的控制器是我们自己的，必须自己收；ImageProvider 由
    // MaterialApp 的 ImageCache 管，不在这里 clean。
    _view.removeListener(_onViewChanged);
    _view.dispose();
    if (_ownsInk) _ink.dispose();
    super.dispose();
  }

  /// 等比装进窗口的比例。旋转 90° 时**宽高互换**再算 —— 不换的话转完只剩
  /// 中间一条，用户还是看不到整张图。
  double _fitScale(Size viewport) {
    if (viewport.width <= 0 || viewport.height <= 0) return 1;
    final double w = _turned ? _pixelH : _pixelW;
    final double h = _turned ? _pixelW : _pixelH;
    return math.min(viewport.width / w, viewport.height / h);
  }

  /// 装进窗口并居中。平移按**盒子**（未旋转的 w×h）算：旋转是里层
  /// Transform(alignment: center) 做的，转完图仍以盒子中心为中心。
  Matrix4 _fitMatrix(Size viewport) {
    final double s = _fitScale(viewport);
    return Matrix4.identity()
      ..setEntry(0, 0, s)
      ..setEntry(1, 1, s)
      // z 也必须跟着缩：InteractiveViewer 全程拿 getMaxScaleOnAxis() 当
      // 「当前缩放」（interactive_viewer.dart:651 / 721 / 729 / 995），
      // m22 留在 1 会让它把 0.25 倍当成 1 倍 —— 捏合增量按 1 算、min/max
      // 也按 1 夹，手感就是「一捏就跳」。
      ..setEntry(2, 2, s)
      ..setEntry(0, 3, (viewport.width - _pixelW * s) / 2)
      ..setEntry(1, 3, (viewport.height - _pixelH * s) / 2);
  }

  /// 还没放大过（<= 1 倍 fit）⟹ 旋转/换窗口时该重新 fit。
  bool get _atOrBelowFit => _scale <= _fitScale(_viewport) * (1 + 1e-3);

  void _applyFit() {
    if (_viewport.isEmpty) return;
    _fitPending = false;
    _fitScheduled = false;
    // 监听器（含 InteractiveViewer 自己的）会把 _scale 跟上来。
    _view.value = _fitMatrix(_viewport);
  }

  void _scheduleFit() {
    _fitPending = true;
    if (_fitScheduled) return;
    _fitScheduled = true;
    // 布局阶段不能动 controller（InteractiveViewer 也是它的监听者），
    // 所以初始 fit 落到首帧之后；用户看不到 1:1 顶在左上角的那一帧。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fitScheduled = false;
      if (!mounted || !_fitPending) return;
      _applyFit();
    });
  }

  /// 舞台尺寸变了（首帧 / 窗口缩放）：没放大过就重新 fit。
  void _onStageLayout(Size viewport) {
    if (viewport == _viewport) return;
    final bool first = _viewport.isEmpty;
    final bool refit = first || _atOrBelowFit;
    _viewport = viewport;
    if (!refit) {
      _fitPending = false;
      return;
    }
    if (first) {
      // 首帧当场落 fit：此刻 InteractiveViewer 还没建出来、也就还没挂监听，
      // 在布局阶段写 controller 是安全的（换到第二帧写就会 setState during
      // build）。这样第一帧画出来就是「装进窗口并居中」，不是 1:1 顶在左上角。
      _writeFit();
      return;
    }
    _scheduleFit();
  }

  /// 布局阶段直接落 fit（只用于首帧）。
  void _writeFit() {
    _silent = true;
    _view.value = _fitMatrix(_viewport);
    _scale = _fitScale(_viewport);
    _silent = false;
  }

  /// 矩阵的**平面**缩放。不能用 Matrix4.getMaxScaleOnAxis()：它把没被
  /// 缩放过的 z 轴（m22 恒为 1）也算进 max，装进窗口的比例一小于 1 就被
  /// 顶成 1.0 —— 百分比与「还没放大过」的判据全跟着错。
  static double _planarScale(Matrix4 m) {
    final List<double> s = m.storage;
    return math.sqrt(s[0] * s[0] + s[1] * s[1]);
  }

  /// 把平移夹回「图至少有一部分留在视口内」（用户 2026-11-10：
  /// 「双击图片进行缩放根本没有锁定范围，图片稍不留意就会远离中心」）。
  ///
  /// InteractiveViewer 的 boundaryMargin 是 infinity（为了看图器四角不必先缩小再挪回来），
  /// 代价是图可以被拖到完全看不见。这里按标准看图器的口径锁：
  ///   · 图比视口小 ⇩ 居中；
  ///   · 图比视口大 ⇩ 图的中心点不允许跑出视口。
  ///
  /// 只在**手势结束**时做，不干涉拖拽过程。
  void _clampView() {
    if (_viewport.isEmpty) return;
    final Matrix4 m = _view.value;
    final double z = _planarScale(m);
    if (!z.isFinite || z <= 0) return;
    final double w = (_turned ? _pixelH : _pixelW) * z;
    final double h = (_turned ? _pixelW : _pixelH) * z;
    final double vw = _viewport.width;
    final double vh = _viewport.height;
    if (vw <= 0 || vh <= 0) return;
    final double tx = m[12];
    final double ty = m[13];
    final double cx = tx + w / 2;
    final double cy = ty + h / 2;
    final double nx =
        w <= vw ? (vw - w) / 2 : cx.clamp(0.0, vw) - w / 2;
    final double ny =
        h <= vh ? (vh - h) / 2 : cy.clamp(0.0, vh) - h / 2;
    if ((nx - tx).abs() < 0.5 && (ny - ty).abs() < 0.5) return;
    final Matrix4 fixed = m.clone()..setTranslationRaw(nx, ny, 0);
    _silent = true;
    _view.value = fixed;
    _silent = false;
  }

  void _onViewChanged() {
    if (_silent) return;
    final double z = _planarScale(_view.value);
    if (!z.isFinite || (z - _scale).abs() < 0.001) return;
    if (!mounted) return;
    setState(() => _scale = z);
  }

  void _rotate() {
    // 按**转动前**的基准判断；已经放大的就不打断用户的缩放视角。
    final bool refit = _atOrBelowFit;
    setState(() => _quarterTurns = (_quarterTurns + 1) & 3);
    if (refit) _applyFit();
  }

  /// 镜像不动外接矩形（左右翻转不改变宽高）⟹ fit 基准不变，矩阵无需重算。
  void _flip() => setState(() => _mirrored = !_mirrored);

  /// 关窗：ESC / 关闭按钮 / 点图外空白三条路径都走这里，所以笔迹回传只需要
  /// 挂在这一处（先交笔迹，再弹栈）。
  void _close() {
    _emitInk();
    Navigator.of(context).maybePop();
  }

  /// [_emitInk] 只会生效一次。
  ///
  /// ESC 按住不放会走 [KeyRepeatEvent]、X 与 ESC 也可能先后到达，而
  /// maybePop 的退场动画期间 State 仍然活着 —— 没有这个闸门，同一组笔迹会
  /// 被提交两次，纸上出现两套重叠的墨（撤销还要撤两次）。
  bool _inkEmitted = false;

  /// 相对 fit 的倍数：fit = 100%。
  String get _zoomLabel {
    final double fit = _fitScale(_viewport);
    final double ratio = fit > 0 ? _scale / fit : 1;
    return '${(ratio * 100).round()}%';
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey k = event.logicalKey;
    if (k == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyR) {
      _rotate();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyM) {
      _flip();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── 涂鸦：界面 → 原生控制器 ─────────────────────────────────────────

  /// 把界面状态压进原生控制器（笔模式 / 工具 / 颜色）。
  ///
  /// 墨存在哪、怎么擦、撤销什么，全都读这一个控制器 —— 「同一条栈」就是这么
  /// 来的：viewer 这边一个笔迹都不存。查看模式也把工具留成 pen：笔一落，
  /// 原生层立刻按 pen 建草稿，模式翻转发生在同一个指针的 down 之后，
  /// 翻转不该把已经在画的那一笔变成别的工具。
  void _syncInk() {
    _ink.enabled = _inkMode;
    _ink.tool =
        _inkMode ? (_eraser ? InkTool.eraser : InkTool.pen) : InkTool.pen;
    _ink.inkColor = _penColor;
  }

  /// 只有这三种指针落墨：鼠标（桌面）、笔、笔尾橡皮。**触摸不画** ——
  /// 触摸要留给捏合缩放，两根手指一落下就成两道笔迹就没人能缩放看图了。
  static bool _draws(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.mouse ||
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;

  void _enterInk({required bool eraser}) {
    if (_inkMode && _eraser == eraser) return;
    setState(() {
      _inkMode = true;
      _eraser = eraser;
      _syncInk();
    });
  }

  /// 工具条上的笔/橡皮：点一下进入对应工具，再点同一个退回查看模式。
  void _toggleTool({required bool eraser}) {
    if (_inkMode && _eraser == eraser) {
      setState(() {
        _inkMode = false;
        _syncInk();
      });
      return;
    }
    _enterInk(eraser: eraser);
  }

  void _onPointerDown(PointerDownEvent e) {
    if (!_draws(e.kind)) return;
    // 鼠标只认主键：右/中键不落墨（留给将来的上下文菜单）。
    if (e.kind == PointerDeviceKind.mouse &&
        (e.buttons & kPrimaryButton) == 0) {
      return;
    }
    final bool stylus = e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus;
    if (stylus) {
      // 笔一落自动进涂鸦：笔尖 = 画笔，笔尾（invertedStylus）= 直接橡皮。
      // 鼠标没这个待遇 —— 必须先在工具条上点笔/橡皮，否则「看图时随手一拖
      // 就画了一道」会毁掉平移。
      _enterInk(eraser: e.kind == PointerDeviceKind.invertedStylus);
    } else if (!_inkMode) {
      return; // 查看模式：这一下交给 InteractiveViewer 平移。
    }
    // 之后的攒点、压感、起笔截断全在前面的 [PagedInkLayer] 里做：那一层
    // 自己收同一个 Listener 链上的原始指针，所以这里一个点都不许再收
    // （收两遍就是两套笔迹，橡皮也只擦得掉其中一套）。
  }

  /// 关窗回传**归一化**笔迹。空笔迹不回传：用户只是看了看，或者已经擦干净了
  /// （整笔被擦光的笔迹在原生栈里就没了，见 endEraseBatch 的 drop）。
  /// 同一个查看器实例只回传一次（见 [_inkEmitted]）。
  void _emitInk() {
    if (_inkEmitted) return;
    final void Function(List<ImgViewerStroke> strokes)? cb = widget.onInk;
    if (cb == null) return;
    final List<ImgViewerStroke> out = _inkStrokesToNorm();
    if (out.isEmpty) return;
    _inkEmitted = true;
    cb(List<ImgViewerStroke>.unmodifiable(out));
  }

  /// 控制器里的墨 → 归一化交换格式（这是唯一的换算点）。
  ///
  /// 为什么是「读控制器」而不是「维护一份自己的列表」：撤销、橡皮、手势合成的
  /// 结果只有控制器知道；自己再记一份，用户撤一次这里就要跟着猜一次。
  List<ImgViewerStroke> _inkStrokesToNorm() {
    final List<ImgViewerStroke> out = <ImgViewerStroke>[];
    for (final Stroke s in _ink.strokes) {
      if (s is! FreehandStroke) continue;
      // 只回传画笔；橡皮轨迹本来就不进历史，这里再挡一刀免得将来变样。
      if (s.tool != InkTool.pen) continue;
      // 只认本查看器的身份：万一注进来的是宿主那条栈，书页上的墨绝不能
      // 被当成这张图的涂鸦回传。
      if (s.page != kImgViewerInkPage || s.pane != kImgViewerInkPane) continue;
      if (s.bookKey.isNotEmpty && s.bookKey != kImgViewerInkBookKey) continue;
      final List<Offset> pts = s.points.map(_normPoint).toList(growable: false);
      if (pts.isEmpty) continue;
      // 压感只在**与点等长**时可交给宿主：不等长说明这一笔不是原生路径画的，
      // 硬塞会让纸面上的笔按错误的点位变粗。
      final List<double>? pr =
          (s.pressures != null && s.pressures!.length == pts.length)
              ? List<double>.unmodifiable(s.pressures!)
              : null;
      out.add(
        ImgViewerStroke(
          points: List<Offset>.unmodifiable(pts),
          widthNorm: (s.width ?? kInkFreehandWidth) / _pixelW,
          color: s.color ?? _penColor,
          pressures: pr,
          erased: _normErased(s),
        ),
      );
    }
    return out;
  }

  /// 纸张（= 图片像素）点 → 归一化。夹进闭区间：可视化上墨被 _clampToPaper
  /// 挡在纸内，但浮点乘法回不到正中，夹一下交换格式才恒在 0..1。
  Offset _normPoint(Offset p) => Offset(
        (p.dx / _pixelW).clamp(0.0, 1.0),
        (p.dy / _pixelH).clamp(0.0, 1.0),
      );

  /// 擦除遮挡 → 归一化。半宽除以图宽、半高除以图高：两个轴分开除，画回去
  /// 才是同一个圆（归一化空间是各向异性的）。
  List<ImgViewerEraseCircle>? _normErased(FreehandStroke s) {
    final List<EraseCircle> cuts = eraseCirclesOf(s);
    if (cuts.isEmpty) return null;
    final double halfW = (s.width ?? kInkFreehandWidth) / 2;
    if (halfW <= 0) return null;
    final List<ImgViewerEraseCircle> out = <ImgViewerEraseCircle>[];
    for (final EraseCircle c in cuts) {
      if (c.radius <= 0 || c.halfH <= 0) continue;
      out.add(
        ImgViewerEraseCircle(
          center: _normPoint(c.center),
          radiusNorm: c.radius / _pixelW,
          halfHNorm: c.halfH / _pixelH,
          cornerNorm: c.corner / _pixelW,
        ),
      );
    }
    return out.isEmpty ? null : List<ImgViewerEraseCircle>.unmodifiable(out);
  }

  /// 舞台可用区域（窗口坐标）：[ImgViewer.confine] 与整窗求交，太小就退回整窗
  /// （阅读区量不到时宁可照旧，也不让图缩成一条缝）。
  Rect _area(Size window) {
    final Rect all = Offset.zero & window;
    final Rect? want = widget.confine;
    if (want == null) return all;
    final Rect hit = want.intersect(all);
    if (hit.width < 120 || hit.height < 120) return all;
    return hit;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Material(
        key: const Key('img-viewer'),
        // 透明：读者页就画在它后面，弹窗只多出图和胶囊。
        color: const Color(0x00000000),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints c) {
            final Rect area = _area(c.biggest);
            return Stack(
              children: <Widget>[
                // **全窗关闭层**（用户 2026-11-08：「图片弹窗只有点击阅读区位置
                // 才能退出，点击那些目录、笔记栏位置不能退出」）。
                //
                // 为什么光开 barrierDismissible 不够：遮罩只铺在 Dialog 的
                // Material 范围内，而本查看器的 Material 是透明的、内容又只
                // 摆在 area（阅读区）里 —— 目录栏/笔记栏那块区域没有任何东西
                // 接事件，点击直接穿透到下面的面板，弹窗自然不关。
                // 这一层铺满**整窗**、垫在最底下，点它 = 点遮罩 = 关。
                Positioned.fill(
                  child: GestureDetector(
                    key: const Key('img-viewer-dismiss'),
                    behavior: HitTestBehavior.opaque,
                    // 用 onTapUp 才能拿到指针类型：笔不关（同 _backdrop 的规矩）。
                    onTapUp: (TapUpDetails d) {
                      if (!pagedPointerClosesPopup(d.kind)) return;
                      // 探针：这一层铺满整窗、点它就 pop。
                      // 双击的第二次抬起落在弹窗 push 之后的同一帧 ⇩
                      // 它被当成一次 tap ⇩ 弹窗刚开就被 pop。
                      Log.instance.info('img', 'IMGDlg-dismiss-layer TAPPED');
                      Navigator.of(context).maybePop();
                    },
                  ),
                ),
                // 压暗背景：默认垫在舞台**下面**（只有读者页变暗，图本身不变）。
                // [ImgViewer.dimImage] 为真时改到舞台**上面**（图跟着一起暗）。
                if (widget.dim > 0 && !widget.dimImage)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        key: const Key('img-viewer-dim'),
                        color: Color.fromRGBO(0, 0, 0, widget.dim.clamp(0.0, 0.9)),
                      ),
                    ),
                  ),
                // 舞台就是阅读区：图再怎么放大也出不去这个盒子（ClipRect），
                // fit 也按它算 ⟹ 打开时正好装进阅读区，不会顶到顶栏上面。
                Positioned.fromRect(
                  rect: area,
                  child: ClipRect(
                    child: LayoutBuilder(
                      builder: (BuildContext _, BoxConstraints cc) {
                        _onStageLayout(cc.biggest);
                        return Stack(
                          children: <Widget>[
                            Positioned.fill(child: _stage()),
                            // dimImage：遮罩盖在舞台**上面**，图跟着一起变暗
                            // （用户 2026-11-08 第 3 点）。垫在胶囊/工具条下面，
                            // 免得连按钮一起压暗。
                            if (widget.dim > 0 && widget.dimImage)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: ColoredBox(
                                    key: const Key('img-viewer-dim-over'),
                                    color: Color.fromRGBO(
                                        0, 0, 0, widget.dim.clamp(0.0, 0.9)),
                                  ),
                                ),
                              ),
                            Positioned.fill(child: _backdrop()),
                            _inkBar(),
                            _infoCapsule(),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 占满整窗的看图舞台：child 原像素尺寸，缩放/平移全交给 InteractiveViewer。
  ///
  /// 外面套一层 Listener 收**原始指针**：笔迹不靠 GestureDetector 判，也就不和
  /// InteractiveViewer 的手势竞技场抢；涂鸦模式下把它的 pan 关掉就互斥了。
  Widget _stage() {
    return Listener(
      key: const Key('img-viewer-ink-listener'),
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onPointerDown,
      child: InteractiveViewer(
        transformationController: _view,
        // 不把图塞进窗口约束里，否则 InteractiveViewer 只会在那一小块里缩放。
        constrained: false,
        // 自由平移：看图器的四角不必先缩小再挪回来。
        boundaryMargin: const EdgeInsets.all(double.infinity),
        // 涂鸦模式只关**平移**，缩放一直留着：桌面滚轮缩放由 scaleEnabled 把关
        // （interactive_viewer.dart:944），关掉它桌面上就再也缩不了图了。
        panEnabled: !_inkMode,
        scaleEnabled: true,
        // 缩放下限不能让「整张可见」都做不到：超大扫描件（如 8000×12000）装进
        // 800×600 的 fit 只有 0.05，硬写 0.1 会让用户一放大就再也缩不回全图。
        minScale: math.min(0.1, _fitScale(_viewport)),
        maxScale: 20,
        scaleFactor: 200,
        // 手势结束时把平移夹回看得见的范围（见 _clampView）。
        onInteractionEnd: (ScaleEndDetails _) => _clampView(),
        child: SizedBox(
          width: _pixelW,
          height: _pixelH,
          child: Transform(
            key: const Key('img-viewer-transform'),
            alignment: Alignment.center,
            transform: imgViewerMatrix(_quarterTurns, _mirrored),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Image(
                  image: widget.image,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.medium,
                  errorBuilder:
                      (BuildContext context, Object e, StackTrace? s) =>
                          const ColoredBox(
                            color: Color(0x99101010),
                            child: Center(
                              child: Text(
                                '无法解码这张插图',
                                style: TextStyle(
                                  color: Color(0xFF9A9A9A),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                ),
                // 墨层与图在**同一个 Transform 之内**：缩放/旋转/镜像由外面那层
                // 矩阵一起做，墨层只管「纸张坐标 = 图片像素」这一件事。
                //
                // scale: 1 + paperSize: 像素 ⟹ 层里的纸张坐标就是图片像素坐标，
                // 纸原点在盒子左上角；clipRect 也正好是盒子本身（图没有纸的
                // 6px 圆角，用圆角裁会啃掉图角上的墨）。
                //
                // pointerDevices 是「鼠标必须先点工具条」这条交互的落点：查看
                // 模式只放笔进来（笔一落自动进墨），涂鸦模式才连鼠标一起放。
                Positioned.fill(
                  child: PagedInkLayer(
                    key: const Key('img-viewer-ink'),
                    controller: _ink,
                    pageIndex: kImgViewerInkPage,
                    pane: kImgViewerInkPane,
                    bookKey: kImgViewerInkBookKey,
                    scale: 1,
                    inkColor: _penColor,
                    invertBW: Theme.of(context).brightness == Brightness.dark,
                    accent: _palette.accent,
                    paperSize: Size(_pixelW, _pixelH),
                    eraserRadius: _eraserRadiusPx,
                    penWidth: _penWidth,
                    clipRect: Offset.zero & Size(_pixelW, _pixelH),
                    pointerDevices: _inkMode
                        ? const <PointerDeviceKind>{
                            PointerDeviceKind.mouse,
                            PointerDeviceKind.stylus,
                            PointerDeviceKind.invertedStylus,
                          }
                        : const <PointerDeviceKind>{
                            PointerDeviceKind.stylus,
                            PointerDeviceKind.invertedStylus,
                          },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 点图之外的空白处关闭。必须压在 InteractiveViewer **上面**：它内部那个
  /// GestureDetector 是 HitTestBehavior.opaque（interactive_viewer.dart:1091），
  /// 垫在下面的透明层永远收不到点击。所以这层用 translucent（不加色块，
  /// 也不挡住缩放/平移：拖拽超出 slop 时 tap 自己 rejected），并靠判据区分
  /// 「点在图上」与「点在空白」。
  Widget _backdrop() {
    return GestureDetector(
      key: const Key('img-viewer-backdrop'),
      behavior: HitTestBehavior.translucent,
      // **点图外空白关闭**（鼠标 / 手指）；**笔不关**（用户 2026-12-02：
      // 笔尖点空白是起笔/收笔/换行，不是关闭意图）。判据在 pointer_policy。
      onTapUp: (TapUpDetails d) {
        if (pagedPointerClosesPopup(d.kind) && !_hitsImage(d.localPosition)) {
          _close();
        }
      },
      child: const SizedBox.expand(),
    );
  }

  /// [viewportPoint] 落在当前矩阵下的图上吗（按图片**显示**的外接矩形算，
  /// 旋转 90° 时宽高互换）。
  bool _hitsImage(Offset viewportPoint) {
    final Offset p = _view.toScene(viewportPoint); // 窗口坐标 → 盒子坐标
    final double w = _pixelW;
    final double h = _pixelH;
    final Rect box = _turned
        ? Rect.fromCenter(center: Offset(w / 2, h / 2), width: h, height: w)
        : Rect.fromLTWH(0, 0, w, h);
    return box.contains(p);
  }

  /// 悬浮的半透明深色胶囊：不铺满、不画分隔线，图和读者页都透得过来。
  Widget _infoCapsule() {
    const TextStyle dim = TextStyle(color: Color(0xFF9A9A9A), fontSize: 11);
    return Positioned(
      left: 16,
      right: 16,
      bottom: 16,
      child: Align(
        alignment: Alignment.bottomRight,
        child: GestureDetector(
          // 胶囊自己不是「空白」，点它不关（免得点到信息区就没了）。
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                padding: const EdgeInsets.only(
                  left: 14,
                  right: 4,
                  top: 4,
                  bottom: 4,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xCC1C1917),
                  borderRadius: BorderRadius.all(Radius.circular(10)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        widget.name,
                        key: const Key('img-viewer-name'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFE6E6E6),
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${widget.pixelWidth} × ${widget.pixelHeight} px',
                      key: const Key('img-viewer-pixels'),
                      style: dim,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      _zoomLabel,
                      key: const Key('img-viewer-zoom-pct'),
                      style: const TextStyle(
                        color: Color(0xFFCCCCCC),
                        fontSize: 12,
                      ),
                    ),
                    IconButton(
                      key: const Key('img-viewer-rotate'),
                      tooltip: '旋转 90°（R）',
                      iconSize: 18,
                      color: const Color(0xFFCCCCCC),
                      onPressed: _rotate,
                      icon: const Icon(Icons.rotate_right),
                    ),
                    IconButton(
                      key: const Key('img-viewer-mirror'),
                      tooltip: '水平镜像（M）',
                      iconSize: 18,
                      color: _mirrored
                          ? const Color(0xFF7FB2FF)
                          : const Color(0xFFCCCCCC),
                      onPressed: _flip,
                      icon: const Icon(Icons.flip),
                    ),
                    if (widget.onCopy != null)
                      IconButton(
                        key: const Key('img-viewer-copy'),
                        tooltip: '复制图片',
                        iconSize: 18,
                        color: const Color(0xFFCCCCCC),
                        onPressed: widget.onCopy,
                        icon: const Icon(Icons.copy_all),
                      ),
                    if (widget.onAddNote != null || widget.noteAdded)
                      IconButton(
                        key: const Key('img-viewer-add-note'),
                        tooltip: widget.noteAdded
                            ? '已在笔记栏（原图不会被变形）'
                            : '加入笔记（原图不会被变形）',
                        iconSize: 18,
                        color: widget.noteAdded
                            ? const Color(0xFF7FB2FF)
                            : const Color(0xFFCCCCCC),
                        onPressed: widget.noteAdded ? null : widget.onAddNote,
                        icon: Icon(widget.noteAdded
                            ? Icons.note_add_outlined
                            : Icons.note_add),
                      ),
                    IconButton(
                      key: const Key('img-viewer-close'),
                      tooltip: '关闭（ESC）',
                      iconSize: 18,
                      color: const Color(0xFFCCCCCC),
                      onPressed: _close,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── 迷你工具条：笔 / 橡皮 / 6 色 / 粗细 ──────────────────────────────

  /// 左上角的小胶囊。只用 [ReaderPalette] 的四个 token（panel 底 + line 边 +
  /// ink/muted 字 + accent 表示当前工具），圆角 10 与信息胶囊一致。
  Widget _inkBar() {
    final ReaderPalette p = _palette;
    return Positioned(
      left: 16,
      top: 16,
      child: GestureDetector(
        // 工具条自己不是「空白」，点它不关窗。
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: p.panel,
              border: Border.all(color: p.line),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _inkToolButton(
                  key: const Key('img-viewer-ink-pen'),
                  palette: p,
                  icon: Icons.edit,
                  label: '涂鸦：笔',
                  active: _inkMode && !_eraser,
                  onPressed: () => _toggleTool(eraser: false),
                ),
                _inkToolButton(
                  key: const Key('img-viewer-ink-eraser'),
                  palette: p,
                  icon: Icons.cleaning_services,
                  label: '橡皮：按半径擦',
                  active: _inkMode && _eraser,
                  onPressed: () => _toggleTool(eraser: true),
                ),
                Container(
                  width: 1,
                  height: 16,
                  color: p.line,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                ),
                for (int i = 0; i < inkColorPresets.length; i++) _inkColorDot(i, p),
                SizedBox(
                  width: 92,
                  height: 24,
                  child: SliderTheme(
                    data: SliderThemeData(
                      trackHeight: 2,
                      activeTrackColor: p.accent,
                      inactiveTrackColor: p.line,
                      thumbColor: p.accent,
                      overlayColor: p.accentSoft,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 6,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 10,
                      ),
                    ),
                    child: Slider(
                      key: const Key('img-viewer-ink-width'),
                      value: _penWidth,
                      min: 0.5,
                      max: 8,
                      onChanged: (double v) => setState(() => _penWidth = v),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _inkToolButton({
    required Key key,
    required ReaderPalette palette,
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      key: key,
      tooltip: label,
      iconSize: 16,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      style: IconButton.styleFrom(
        backgroundColor: active ? palette.accentSoft : null,
      ),
      color: active ? palette.accent : palette.muted,
      onPressed: onPressed,
      icon: Icon(icon),
    );
  }

  /// 一个墨色圆点。点它顺手进涂鸦（选色就是要画），不必再点一次笔。
  Widget _inkColorDot(int i, ReaderPalette p) {
    final Color c = inkColorPresets[i];
    final bool on = _inkMode && !_eraser && _penColor == c;
    return GestureDetector(
      key: Key('img-viewer-ink-color-$i'),
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() {
        _penColor = c;
        _eraser = false;
        _inkMode = true;
        _syncInk();
      }),
      child: Container(
        width: 18,
        height: 18,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: c,
          shape: BoxShape.circle,
          border: Border.all(color: on ? p.accent : p.line, width: on ? 2 : 1),
        ),
      ),
    );
  }
}

// 自绘的 _ImgInkPainter 已删除：它只有一段固定线宽的折线（没有压感、笔刷、
// 局部擦），留着就是第二套笔迹实现 —— 屏幕上画一套、撤销栈里记另一套。现在
// 唯一的绘制路径是 PagedInkLayer 里的 PagedInkPainter。
