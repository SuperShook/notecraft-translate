import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:perfect_freehand/perfect_freehand.dart';

import '../reader/ink/brush_preset.dart';
import '../reader/ink/dab_brush.dart';

/// 阶段 0 实验台：把五支笔 + 参数矩阵铺在同一张纸上，肉眼对比。
///
/// 独立入口（brush_lab_main.dart），不进 hybrid_main.dart，整块可删。
///
/// ## 为什么要有「纸张 -> 屏幕」倍率
///
/// 第一版把所有尺寸当屏幕像素直接画：nominalWidth 2.4~5.0 在 1280px 宽的画布上
/// 就是 2~5px 的发丝，五支笔的粗细差只有 1~3px，肉眼当然看不出区别。
/// 正式链的纸是 420x630 pt 再放大到整屏，kPagedPenBaseScale 只是其中一段；
/// 这里取 3.2 约等于 420pt 纸铺满 1344px 屏，才是用户真实看到的粗细。

const double kPaperToScreen = 3.2;

/// 飞白贴图的变换矩阵：**锚在世界坐标**，不随段平移 / 旋转、也没有段内相位。
///
/// 旧实现逐段 translate+rotate，再把 phase 重置成 (d*37)%91：段边界必然相位跳变，
/// 飞白就断成一节一节的小块（「纹理断裂」的根因）。现在整块区域只 dstIn 一次。
///
/// 贴图**不再做各向异性拉伸**：早先把 96² 各向同性噪点横向压成 1/14，等价于把
/// 噪点拉成 14px 宽的竖条，于是整条笔迹被切成约 14px 一段一段的色带（用户说的
/// 「一段段」）。纤维感改由 [_bristleImage] 在贴图里长出来，这里保持 1:1。
Float64List continuousBristleMatrix(double segPx) {
  final Float64List m = Float64List(16);
  m[0] = 1.0;
  m[5] = 1.0;
  m[10] = 1.0;
  m[15] = 1.0;
  return m;
}

/// 离屏渲染整张实验台，供测试导出 PNG 自查（不依赖窗口/屏幕）。
Future<ui.Image> debugRenderLab(
  Size size, {
  bool showTexture = true,
  double widthScale = 1.0,
  double taperScale = 1.0,
  int engine = 0,
}) async {
  final List<_Row> rows = <_Row>[
    for (final BrushPreset p in BrushPreset.all)
      _Row.scaledFields(
        preset: p,
        widthScale: widthScale,
        taperScale: taperScale,
      ),
  ];
  ui.Image? grain;
  ui.Image? dry;
  if (showTexture) {
    grain = await _noiseImage(seed: 7, lo: 120, hi: 255);
    dry = await _noiseImage(seed: 21, lo: 40, hi: 255);
  }
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas canvas = Canvas(rec);
  if (engine == 1) {
    _TexPainter(
      rows: rows,
      selected: -1,
      grain: grain,
      dry: dry,
      bristle: await _bristleImage(),
    ).paint(canvas, size);
  } else {
    _LabPainter(
      rows: rows,
      showCenterline: false,
      showTexture: showTexture,
      selected: -1,
      grain: grain,
      dry: dry,
    ).paint(canvas, size);
  }
  final ui.Picture pic = rec.endRecording();
  return pic.toImage(size.width.toInt(), size.height.toInt());
}

/// 毛笔「飞白」贴图：在贴图里直接长出一根根**横向纤维**，不再靠 shader 拉伸。
///
/// 一层干笔底（alpha 40..110，纸从缝隙里透出来）+ 约 140 根断续纤维
/// （每根 1~2px 粗、60~220px 长、中间随机断开成 2~4 截，alpha 150..255）。
/// 1:1 平铺，所以笔迹上不会出现 14px 一格的色带。
Future<ui.Image> _bristleImage({int seed = 33, int n = 256}) async {
  final Uint8List px = Uint8List(n * n * 4);
  final math.Random rnd = math.Random(seed);
  // 底子很高（205..245）：飞白是**少数没吃上墨的缝隙**，不是半透明的纱。
  for (int i = 0; i < n * n; i++) {
    px[i * 4 + 3] = 225 + rnd.nextInt(31);
  }
  void put(int x, int y, int a) {
    if (x < 0 || y < 0 || x >= n || y >= n) return;
    final int i = (y * n + x) * 4 + 3;
    final int v = (a + rnd.nextInt(11) - 5).clamp(0, 255);
    if (v < px[i]) px[i] = v;
  }
  for (int f = 0; f < 70; f++) {
    final int y0 = rnd.nextInt(n);
    final int thick = rnd.nextInt(3) == 0 ? 2 : 1;
    final bool deep = rnd.nextInt(12) == 0;
    final int a = deep ? 150 + rnd.nextInt(40) : 195 + rnd.nextInt(40);
    int x = rnd.nextInt(n);
    int left = 70 + rnd.nextInt(150);
    while (left > 0) {
      final int run = math.min(left, 20 + rnd.nextInt(60));
      for (int d = 0; d < run; d++) {
        final int xx = (x + d) % n;
        final int wob = f % 3 == 0 ? (d ~/ 9) % 2 : 0;
        for (int t = 0; t < thick; t++) {
          put(xx, (y0 + t + wob) % n, a);
        }
      }
      x = (x + run) % n;
      left -= run;
      if (left > 0) {
        final int gap = 4 + rnd.nextInt(10);
        x = (x + gap) % n;
        left -= gap;
      }
    }
  }
  final Completer<ui.Image> c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    px,
    n,
    n,
    ui.PixelFormat.rgba8888,
    (ui.Image img) => c.complete(img),
  );
  return c.future;
}
Future<ui.Image> _noiseImage({
  required int seed,
  required int lo,
  required int hi,
}) {
  const int n = 96;
  final Uint8List px = Uint8List(n * n * 4);
  final math.Random rnd = math.Random(seed);
  for (int i = 0; i < n * n; i++) {
    px[i * 4 + 3] = lo + rnd.nextInt(hi - lo + 1);
  }
  final Completer<ui.Image> c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    px,
    n,
    n,
    ui.PixelFormat.rgba8888,
    (ui.Image img) => c.complete(img),
  );
  return c.future;
}

void main() => runApp(const _App());

class _App extends StatelessWidget {
  const _App();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Notecraft 笔刷实验台',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.light(useMaterial3: true),
    home: const BrushLabPage(),
  );
}

/// 一段固定的轨迹 + 固定的压力包络。
///
/// 两个正弦周期 + 长尾：曲率让 taper 有地方表现，长尾让压感曲线的「轻压段」
/// 占足够比例（第一版只有首尾 15% 是轻的，曲线差异全挤在那一点点里）。
List<PointVector> _sampleStroke({required double y, required double length}) {
  const int n = 110;
  final List<PointVector> out = <PointVector>[];
  for (int i = 0; i < n; i++) {
    final double t = i / (n - 1);
    final double x = 40 + t * length;
    final double dy = 34 * math.sin(t * math.pi * 2.0);
    final double envelope = math.sin(t * math.pi);
    final double p = 0.06 + 0.94 * math.pow(envelope, 0.55);
    out.add(PointVector(x, y + dy, p));
  }
  return out;
}

double _totalLength(List<PointVector> pts) {
  double d = 0;
  for (int i = 1; i < pts.length; i++) {
    d += (pts[i] - pts[i - 1]).distance;
  }
  return d;
}

/// 压力按预设曲线调制后再交给 perfect_freehand。
///
/// 这是正式链唯一正确的落点：库内 radius = size x easing(p)，而
/// pagedStrokeOptionsFor 写死 thinning = 1.0、easing = identity，
/// 所以喂进去的 pressure 本身就是宽度倍率。
List<PointVector> _tunedPoints(BrushPreset preset, List<PointVector> raw) =>
    <PointVector>[
      for (final PointVector p in raw)
        PointVector(p.x, p.y, preset.effectivePressure(p.pressure ?? 1.0)),
    ];

class BrushLabPage extends StatefulWidget {
  const BrushLabPage({super.key});

  @override
  State<BrushLabPage> createState() => _BrushLabPageState();
}

class _BrushLabPageState extends State<BrushLabPage> {
  double _widthScale = 1.0;
  double _taperScale = 1.0;
  bool _showCenterline = false;
  bool _showTexture = true;
  int _engine = 1;
  String _probe = '未接触';
  int _selected = BrushId.fountain;

  /// 印章笔尖贴图（异步生成一次）。
  Map<TipShape, List<ui.Image>>? _tips;

  /// 颗粒纹理（铅笔 / 毛笔用）。一次生成，整场复用。
  ui.Image? _grain;
  ui.Image? _dry;
  ui.Image? _bristle;

  @override
  void initState() {
    super.initState();
    _makeNoise(seed: 7, lo: 120, hi: 255).then((ui.Image i) {
      if (mounted) setState(() => _grain = i);
    });
    _makeNoise(seed: 21, lo: 40, hi: 255).then((ui.Image i) {
      if (mounted) setState(() => _dry = i);
    });
    _bristleImage().then((ui.Image i) {
      if (mounted) setState(() => _bristle = i);
    });
    DabTips.ensureAll().then((Map<TipShape, List<ui.Image>> t) {
      if (mounted) setState(() => _tips = t);
    });
  }

  Future<ui.Image> _makeNoise({
    required int seed,
    required int lo,
    required int hi,
  }) {
    const int n = 96;
    final Uint8List px = Uint8List(n * n * 4);
    final math.Random rnd = math.Random(seed);
    for (int i = 0; i < n * n; i++) {
      px[i * 4 + 3] = lo + rnd.nextInt(hi - lo + 1);
    }
    final Completer<ui.Image> c = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      px,
      n,
      n,
      ui.PixelFormat.rgba8888,
      (ui.Image img) => c.complete(img),
    );
    return c.future;
  }

  @override
  Widget build(BuildContext context) {
    final List<_Row> rows = <_Row>[
      for (final BrushPreset p in BrushPreset.all)
        _Row.scaledFields(
          preset: p,
          widthScale: _widthScale,
          taperScale: _taperScale,
        ),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('笔刷实验台 · 阶段 0')),
      body: Column(
        children: <Widget>[
          _controls(),
          _penProbe(),
          const Divider(height: 1),
          Expanded(
            child: LayoutBuilder(
              builder: (BuildContext ctx, BoxConstraints c) {
                final double h = 80 + rows.length * 132.0 + 40;
                return InteractiveViewer(
                  maxScale: 4,
                  constrained: false,
                  child: CustomPaint(
                    painter: switch (_engine) {
                      2 => _DabPainter(
                        selected: _selected,
                        tips: _tips,
                        widthScale: _widthScale,
                      ),
                      1 => _TexPainter(
                        rows: rows,
                        selected: _selected,
                        grain: _grain,
                        dry: _dry,
                        bristle: _bristle,
                      ),
                      _ => _LabPainter(
                        rows: rows,
                        showCenterline: _showCenterline,
                        showTexture: _showTexture,
                        selected: _selected,
                        grain: _grain,
                        dry: _dry,
                      ),
                    },
                    child: SizedBox(
                      width: c.maxWidth.isFinite ? c.maxWidth : 1200,
                      height: h,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  static String _fmtPointer(PointerEvent e) =>
      '${e.kind.name}  压感 ${e.pressure.toStringAsFixed(2)}'
      '  tilt ${e.tilt.toStringAsFixed(3)}'
      '  方位 ${e.orientation.toStringAsFixed(3)}'
      '  半径 ${e.radiusMajor.toStringAsFixed(1)}';

  Widget _penProbe() => Listener(
        onPointerDown: (PointerDownEvent e) => setState(() => _probe = _fmtPointer(e)),
        onPointerMove: (PointerMoveEvent e) => setState(() => _probe = _fmtPointer(e)),
        onPointerUp: (PointerUpEvent e) =>
            setState(() => _probe = '抬起（最后一次：$_probe）'),
        child: Container(
          height: 52,
          width: double.infinity,
          color: const Color(0xFF12161B),
          alignment: Alignment.center,
          child: Text(
            '笔探针 · 在这条上按住用笔尖划：$_probe',
            style: const TextStyle(color: Color(0xFFEDEDED), fontSize: 13),
          ),
        ),
      );

  Widget _controls() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Wrap(
      spacing: 22,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        SizedBox(
          width: 230,
          child: Row(
            children: <Widget>[
              const Text('线宽 ×'),
              Expanded(
                child: Slider(
                  value: _widthScale,
                  min: 0.4,
                  max: 2.5,
                  divisions: 21,
                  label: _widthScale.toStringAsFixed(2),
                  onChanged: (double v) => setState(() => _widthScale = v),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          width: 230,
          child: Row(
            children: <Widget>[
              const Text('尖度 ×'),
              Expanded(
                child: Slider(
                  value: _taperScale,
                  min: 0,
                  max: 4,
                  divisions: 40,
                  label: _taperScale.toStringAsFixed(2),
                  onChanged: (double v) => setState(() => _taperScale = v),
                ),
              ),
            ],
          ),
        ),
        DropdownButton<int>(
          value: _engine,
          items: const <DropdownMenuItem<int>>[
            DropdownMenuItem<int>(value: 0, child: Text('A 纯多边形')),
            DropdownMenuItem<int>(value: 1, child: Text('B 多边形+纹理')),
            DropdownMenuItem<int>(value: 2, child: Text('C 印章dab')),
          ],
          onChanged: (int? v) => setState(() => _engine = v ?? 1),
        ),
        Row(
          children: <Widget>[
            const Text('中心线'),
            Switch(
              value: _showCenterline,
              onChanged: (bool v) => setState(() => _showCenterline = v),
            ),
          ],
        ),
        Row(
          children: <Widget>[
            const Text('纹理/透明度'),
            Switch(
              value: _showTexture,
              onChanged: (bool v) => setState(() => _showTexture = v),
            ),
          ],
        ),
        DropdownButton<int>(
          value: _selected,
          items: <DropdownMenuItem<int>>[
            for (final BrushPreset p in BrushPreset.all)
              DropdownMenuItem<int>(value: p.id, child: Text(p.name)),
          ],
          onChanged: (int? v) => setState(() => _selected = v ?? 0),
        ),
        Text(
          BrushPreset.fromId(_selected).note,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}

class _Row {
  final BrushPreset preset;
  final BrushPreset scaled;
  final double widthScale;
  final double taperScale;

  _Row.scaledFields({
    required this.preset,
    required this.widthScale,
    required this.taperScale,
  }) : scaled = _scaled(preset, widthScale, taperScale);

  static BrushPreset _scaled(BrushPreset p, double w, double t) => BrushPreset(
    id: p.id,
    name: p.name,
    nominalWidth: p.nominalWidth * w,
    curve: p.curve,
    taper: p.taper * t,
    alphaAt: p.alphaAt,
    texture: p.texture,
    note: p.note,
  );
}

class _LabPainter extends CustomPainter {
  const _LabPainter({
    required this.rows,
    required this.showCenterline,
    required this.showTexture,
    required this.selected,
    required this.grain,
    required this.dry,
  });

  final List<_Row> rows;
  final bool showCenterline;
  final bool showTexture;
  final int selected;
  final ui.Image? grain;
  final ui.Image? dry;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xFFFAF8F3), BlendMode.src);
    const double rowH = 132;
    final double length = math.max(240, math.min(size.width - 300, 760));

    for (int i = 0; i < rows.length; i++) {
      final _Row row = rows[i];
      final double y = 96 + i * rowH;
      final BrushPreset p = row.scaled;
      final List<PointVector> raw = _sampleStroke(y: y, length: length);
      final List<PointVector> tuned = _tunedPoints(p, raw);
      final double taperLen = p.taperLenFor(_totalLength(raw));
      final List<Offset> outline = getStroke(
        tuned,
        options: p.strokeOptions(taperLen: taperLen * kPaperToScreen),
      );

      _label(canvas, p, y, taperLen);

      canvas.drawLine(
        Offset(40, y),
        Offset(40 + length, y),
        Paint()
          ..color = const Color(0x18000000)
          ..strokeWidth = 1,
      );

      if (showCenterline) {
        final Path c = Path()..moveTo(raw.first.x, raw.first.y);
        for (final PointVector v in raw.skip(1)) {
          c.lineTo(v.x, v.y);
        }
        canvas.drawPath(
          c,
          Paint()
            ..color = const Color(0x44FF0000)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }

      if (outline.length < 3) continue;
      final Path path = Path()..addPolygon(outline, true);
      _fill(canvas, path, p);
    }
  }

  void _label(Canvas canvas, BrushPreset p, double y, double taperLen) {
    final double hi = p.nominalWidth * kPaperToScreen * p.curve.at(1);
    final double lo = p.nominalWidth * kPaperToScreen * p.curve.at(0);
    final String alphaTxt = p.alphaAt == null
        ? '不透明'
        : '半透';
    final String texTxt = p.texture == null ? '无纹理' : p.texture!;
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text:
            '${p.name}  粗${hi.toStringAsFixed(1)}~细${lo.toStringAsFixed(1)}px  '
            'taper${(taperLen * kPaperToScreen).toStringAsFixed(0)}px  '
            '$alphaTxt  $texTxt',
        style: TextStyle(
          color: p.id == selected
              ? const Color(0xFF1565C0)
              : const Color(0xFF444444),
          fontSize: 12,
          fontWeight: p.id == selected ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(40, y - 60));
  }

  void _fill(Canvas canvas, Path path, BrushPreset p) {
    final Paint base = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true
      ..color = const Color(0xFF202020);

    final bool needsLayer =
        showTexture && (p.texture != null || p.alphaAt != null);
    if (!needsLayer) {
      canvas.drawPath(path, base);
      return;
    }

    final Rect b = path.getBounds().inflate(2);
    canvas.saveLayer(b, Paint());
    canvas.drawPath(path, base);

    final String? tex = p.texture;
    if (tex != null) {
      final ui.Image? img = tex == 'grain' ? grain : dry;
      if (img != null) {
        final double tile = tex == 'grain' ? 7.0 : 13.0;
        final Float64List m =
            (Matrix4.identity()..scaleByDouble(1 / tile, 1 / tile, 1, 1))
                .storage;
        canvas.drawRect(
          b,
          Paint()
            ..blendMode = BlendMode.dstIn
            ..shader = ui.ImageShader(
              img,
              TileMode.repeated,
              TileMode.repeated,
              m,
            ),
        );
      }
    }
    canvas.restore();

    if (p.alphaAt != null) {
      final double a = p.alphaAt!.at(0.6).clamp(0.0, 1.0);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.fill
          ..color = const Color(0xFF202020).withValues(alpha: a * 0.5),
      );
    }
  }

  @override
  bool shouldRepaint(_LabPainter old) {
    if (old.showCenterline != showCenterline ||
        old.showTexture != showTexture ||
        old.selected != selected ||
        old.grain != grain ||
        old.dry != dry ||
        old.rows.length != rows.length) {
      return true;
    }
    for (int i = 0; i < rows.length; i++) {
      if (old.rows[i].widthScale != rows[i].widthScale ||
          old.rows[i].taperScale != rows[i].taperScale) {
        return true;
      }
    }
    return false;
  }
}

/// 印章引擎版实验台：同样五支笔，换成 dab 渲染。
class _DabPainter extends CustomPainter {
  const _DabPainter({
    required this.selected,
    required this.tips,
    required this.widthScale,
  });

  final int selected;
  final Map<TipShape, List<ui.Image>>? tips;
  final double widthScale;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xFFFAF8F3), BlendMode.src);
    final Map<TipShape, List<ui.Image>>? t = tips;
    if (t == null) return;

    const double rowH = 132;
    final double length = math.max(240, math.min(size.width - 300, 760));

    for (int i = 0; i < DabBrushes.all.length; i++) {
      final DabSpec spec = DabBrushes.all[i];
      final double y = 96 + i * rowH;
      final List<PointVector> raw = _sampleStroke(y: y, length: length);
      paintDabStroke(
        canvas: canvas,
        pts: <Offset>[for (final PointVector p in raw) Offset(p.x, p.y)],
        pressures: <double>[for (final PointVector p in raw) p.pressure ?? 1.0],
        spec: spec,
        scale: kPaperToScreen * widthScale,
        tips: t,
      );
      _label(canvas, spec, y);
    }
  }

  void _label(Canvas canvas, DabSpec spec, double y) {
    final double dia = spec.widthPt * kPaperToScreen * widthScale;
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text:
            '${spec.name}  直径${dia.toStringAsFixed(1)}px  间距${(spec.spacing * 100).toStringAsFixed(0)}%'
            '  α${spec.alpha.toStringAsFixed(2)}  ${_tipName(spec.tip)}',
        style: TextStyle(
          color: spec.id == selected
              ? const Color(0xFF1565C0)
              : const Color(0xFF444444),
          fontSize: 12,
          fontWeight: spec.id == selected ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(40, y - 60));
  }

  static String _tipName(TipShape s) {
    switch (s) {
      case TipShape.hardRound:
        return '硬圆';
      case TipShape.softRound:
        return '软圆';
      case TipShape.pencil:
        return '颗粒';
      case TipShape.bristle:
        return '散锋';
      case TipShape.calligraphy:
        return '斜切';
    }
  }

  @override
  bool shouldRepaint(_DabPainter old) =>
      old.tips != tips ||
      old.selected != selected ||
      old.widthScale != widthScale;
}

/// 一支笔的「非几何」外观：羽化、整笔不透明度、颗粒。
class _TexLook {
  const _TexLook({
    required this.blurFrac,
    required this.alpha,
    this.tile = 0,
    this.dry = false,
    this.streak = false,
    this.segPx = 14,
    this.band = false,
    this.tiltGain = 0,
  });

  /// 羽化 sigma = blurFrac × 笔宽(屏幕 px)。0 = 硬边。
  final double blurFrac;

  /// 整笔乘性不透明度。
  final double alpha;

  /// 颗粒：0 = 无；>0 = 噪点图上 1 像素铺开多少屏幕像素。
  final double tile;

  /// 飞白用「对比更强」的那张噪点（保留字段供正式链接线时切换）。
  final bool dry;
  /// 方向性飞白：沿笔画方向抠掉细条（毛笔的笔毛分叉）。
  final bool streak;

  /// 飞白按段处理，这是段长（屏幕 px）。段数 ≈ 笔迹长度 / segPx。
  final double segPx;

  /// 走「按段变宽四边形带」而不是 freehand 多边形（毛笔用）。
  final bool band;

  /// 侧锋加宽系数：宽 × (1 + tiltGain × tilt)。
  final double tiltGain;
}

/// 引擎 B：**没有印章**，只有一个填充多边形 + 一层像素级纹理。
///
/// 和印章引擎的全部差别都发生在这一次 drawPath 的 Paint 上：
/// * 羽化 = MaskFilter.blur（Skia 自带的形状模糊，一个参数）
/// * 颗粒 = ImageShader 噪点 + ColorFilter srcIn（把噪点 alpha 乘到墨色上）
/// * 深浅 = Paint.color 的 alpha
///
/// 噪点矩阵**不带平移**，也就是纹理锚在画布（纸）的世界坐标上：
/// 同一页上挪动、重绘、重开文件，颗粒都长在同一处，不会跟着笔跑。
class _TexPainter extends CustomPainter {
  const _TexPainter({
    required this.rows,
    required this.selected,
    required this.grain,
    required this.dry,
    required this.bristle,
  });

  final List<_Row> rows;
  final int selected;
  final ui.Image? grain;
  final ui.Image? dry;

  /// 飞白专用噪点：alpha 集中在 0.78~1.0，dstIn 只会轻轻啃出细缝。
  final ui.Image? bristle;

  static const List<_TexLook> looks = <_TexLook>[
    _TexLook(blurFrac: 0.00, alpha: 1.00),
    _TexLook(blurFrac: 0.02, alpha: 1.00),
    _TexLook(blurFrac: 0.05, alpha: 1.00, tile: 1.5, dry: true),
    _TexLook(blurFrac: 0.01, alpha: 1.00),
    _TexLook(
      blurFrac: 0.00,
      alpha: 1.00,
      streak: true,
      segPx: 10,
      band: true,
      tiltGain: 0.9,
    ),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xFFFAF8F3), BlendMode.src);
    const double rowH = 132;
    final double length = math.max(240, math.min(size.width - 300, 760));

    for (int i = 0; i < rows.length; i++) {
      final _Row row = rows[i];
      final double y = 96 + i * rowH;
      final BrushPreset p = row.scaled;
      final List<PointVector> raw = _sampleStroke(y: y, length: length);
      final List<PointVector> tuned = _tunedPoints(p, raw);
      final double taperLen = p.taperLenFor(_totalLength(raw));
      final List<Offset> outline = getStroke(
        tuned,
        options: p.strokeOptions(taperLen: taperLen * kPaperToScreen),
      );
      final _TexLook look = looks[p.id % looks.length];
      _label(canvas, p, y, look);
      if (outline.length < 3) continue;
      if (look.band) {
        _inkBand(
          canvas,
          <Offset>[for (final PointVector v in raw) Offset(v.x, v.y)],
          <double>[for (final PointVector v in raw) v.pressure ?? 1.0],
          p,
          look,
        );
        continue;
      }
      _ink(
        canvas,
        Path()..addPolygon(outline, true),
        p,
        look,
        <Offset>[for (final PointVector v in raw) Offset(v.x, v.y)],
      );
    }
  }

  void _ink(
    Canvas canvas,
    Path path,
    BrushPreset p,
    _TexLook look,
    List<Offset> spine,
  ) {
    final double wPx = p.nominalWidth * kPaperToScreen;
    final Color ink = const Color(0xFF202020).withValues(alpha: look.alpha);
    final Paint paint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true
      ..color = ink;
    if (look.blurFrac > 0) {
      paint.maskFilter = MaskFilter.blur(BlurStyle.normal, look.blurFrac * wPx);
    }
    final ui.Image? img = look.tile <= 0 ? null : (look.dry ? dry : grain);
    if (img != null) {
      paint.shader = ui.ImageShader(
        img,
        TileMode.repeated,
        TileMode.repeated,
        (Matrix4.identity()
              ..scaleByDouble(1 / look.tile, 1 / look.tile, 1, 1))
            .storage,
      );
      paint.colorFilter = ColorFilter.mode(ink, BlendMode.srcIn);
    }
    if (!look.streak || bristle == null) {
      canvas.drawPath(path, paint);
      return;
    }

    // 方向性飞白：整笔进一个 layer，再**按段**（不是按点）沿笔画方向抠掉细条。
    // 段数 ≈ 笔迹长度 / segPx ≈ 20，比逐点盖章便宜两个数量级；
    // 而条子跟着段的方向转，所以笔毛始终「顺」着笔画，不会横向乱切。
    final Rect box = path.getBounds().inflate(4);
    canvas.saveLayer(box, Paint());
    canvas.drawPath(path, paint);
    // 整块一次 dstIn：贴图锚在世界坐标，没有逐段的相位跳变（spine 只作记录用）。
    canvas.drawRect(
      box,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.ImageShader(
          bristle!,
          TileMode.repeated,
          TileMode.repeated,
          continuousBristleMatrix(look.segPx),
        ),
    );
    canvas.restore();
  }

  /// 毛笔专用：不走 freehand 多边形，改成「按段变宽的四边形带」。
  ///
  /// 原因：perfect_freehand 只输出**一个**固宽多边形，宽度只能沿长度整体缩放，
  /// 没地方表达「第 30 个点侧锋变宽、第 60 个点提笔变窄」。毛笔的全部表现力
  /// 恰恰在这个逐点变宽上，所以这里按段自己拼一条带：段数 ≈ 长度 / 8px ≈ 90，
  /// 仍然是一次 drawPath，比印章（0.5px 间距盖几千次）便宜两个数量级。

  void _inkBand(
    Canvas canvas,
    List<Offset> spine,
    List<double> pressure,
    BrushPreset p,
    _TexLook look,
  ) {
    final int n = spine.length;
    if (n < 2) return;
    final double baseW = p.nominalWidth * kPaperToScreen;
    final Color ink = const Color(0xFF202020).withValues(alpha: look.alpha);

    // 累计弧长：用来算两端收锋的 tapering。
    final List<double> cum = <double>[0];
    for (int i = 1; i < n; i++) {
      cum.add(cum[i - 1] + (spine[i] - spine[i - 1]).distance);
    }
    final double total = cum[n - 1];
    final double taperLen = math.max(2.0, total * 0.12);

    double halfW(int i) {
      // tilt 用合成包络：起笔中锋 -> 行笔侧锋 -> 收笔回中锋。
      final double t = total <= 0 ? 0 : cum[i] / total;
      final double tilt = math.pow(math.sin(t * math.pi), 1.3).toDouble();
      final double press = pressure[i].clamp(0.0, 1.0);
      final double taper = math.min(
        1.0,
        math.min(cum[i], total - cum[i]) / taperLen,
      );
      return baseW *
          0.5 *
          (0.30 + 0.70 * press) *
          (1 + look.tiltGain * tilt) *
          (0.25 + 0.75 * taper);
    }

    // 顶点法线取相邻两段的平均方向（端点用单边）：段与段之间不再有硬角。
    // 以前每段各自一条四边形，相邻段在拐角互相穿插，看上去就是一条折线。
    final Path band = Path();
    final List<Offset> upper = <Offset>[];
    final List<Offset> lower = <Offset>[];
    for (int i = 0; i < n; i++) {
      final Offset dir;
      if (i == 0) {
        dir = spine[1] - spine[0];
      } else if (i == n - 1) {
        dir = spine[n - 1] - spine[n - 2];
      } else {
        dir = spine[i + 1] - spine[i - 1];
      }
      final double len = dir.distance;
      final Offset unit = len < 0.01 ? const Offset(1, 0) : dir / len;
      final Offset nrm = Offset(-unit.dy, unit.dx);
      final double w = halfW(i);
      upper.add(spine[i] + nrm * w);
      lower.add(spine[i] - nrm * w);
    }
    band.addPolygon(<Offset>[...upper, ...lower.reversed], true);

    final Rect box = band.getBounds().inflate(6);
    // 带身只铺 40%：真正的浓淡交给毫，否则毫盖在实心带上完全看不见。
    final Paint body = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true
      ..color = ink;
    canvas.saveLayer(box, Paint());
    canvas.drawPath(band, body);

    // 飞白不再用贴图 dstIn：那张 256² 掩膜按屏幕平铺，断口在同一个 y 上对齐，
    // 屏幕上就是一片方格（用户说的「纹理都断了」）。改成真的画毫。
    _hairs(canvas, spine, pressure, halfW, baseW, ink);
    canvas.restore();
  }
  /// 毛笔的毫：沿轨迹逐点横向偏移画细线，毫与毫之间自然漏白。
  ///
  /// 每根毫有自己的起止位置、摆动相位和浓淡，所以既不会齐头齐尾，
  /// 也不会像贴图那样断成一段一段。
  void _hairs(
    Canvas canvas,
    List<Offset> spine,
    List<double> pressure,
    double Function(int) halfW,
    double baseW,
    Color ink,
  ) {
    final int n = spine.length;
    if (n < 2) return;
    final int count = (baseW * 0.9).clamp(8.0, 26.0).toInt();
    final math.Random rnd = math.Random(20260506);
    final double hairW = math.max(0.6, baseW * 0.055);
    // 毫是「啃」出来的：带身先铺满，再把细沟按 dstOut 挖掉一点，
    // 纸色从沟里透出来。加法画的浅线盖在实心带上只会变成一张梳子。
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true
      ..blendMode = BlendMode.dstOut;
    for (int h = 0; h < count; h++) {
      if (rnd.nextDouble() < 0.10) continue;
      final double u = (h + 0.5) / count * 2 - 1;
      final double ju = u + (rnd.nextDouble() - 0.5) * 0.06;
      final int i0 = (rnd.nextDouble() * 0.12 * (n - 1)).floor();
      final int i1 =
          math.min(n - 1, n - 1 - (rnd.nextDouble() * 0.14 * (n - 1)).floor());
      final double wob = rnd.nextDouble() * math.pi * 2;
      final double freq = 0.05 + rnd.nextDouble() * 0.05;
      final double a =
          (0.12 + rnd.nextDouble() * 0.30) * (0.55 + 0.45 * (1 - u.abs()));
      final double w = math.max(0.5, hairW * (0.5 + rnd.nextDouble() * 0.5));
      // 一根毫分三段画：越到收笔越干（墨在毫上越来越少），沟由浅到深、由细到粗。
      // 整根用同一个 alpha 就会变成梳子；分三段又能保证连续、不断成一格一格。
      final List<double> f = <double>[0.0, 0.42, 0.76, 1.0];
      final List<double> af = <double>[0.45, 0.85, 1.20, 1.20];
      final List<double> wf = <double>[0.80, 1.00, 1.15, 1.15];
      for (int seg = 0; seg < 3; seg++) {
        final int sa = i0 + ((i1 - i0) * f[seg]).floor();
        final int sb = i0 + ((i1 - i0) * f[seg + 1]).ceil();
        if (sb <= sa) continue;
        paint
          ..strokeWidth = w * wf[seg]
          ..color = Color.fromRGBO(0, 0, 0, (a * af[seg]).clamp(0.0, 1.0));
        final Path hair = Path();
        for (int i = sa; i <= sb && i < n; i++) {
          final Offset dir = i == 0
              ? spine[1] - spine[0]
              : (i == n - 1
                  ? spine[n - 1] - spine[n - 2]
                  : spine[i + 1] - spine[i - 1]);
          final double len = dir.distance;
          final Offset unit = len < 0.01 ? const Offset(1, 0) : dir / len;
          final Offset nrm = Offset(-unit.dy, unit.dx);
          final Offset pt = spine[i] +
              nrm * (ju * halfW(i) * 0.95 + math.sin(i * freq + wob) * 0.6);
          if (i == sa) {
            hair.moveTo(pt.dx, pt.dy);
          } else {
            hair.lineTo(pt.dx, pt.dy);
          }
        }
        canvas.drawPath(hair, paint);
      }
    }
  }

  void _label(Canvas canvas, BrushPreset p, double y, _TexLook look) {
    final double hi = p.nominalWidth * kPaperToScreen * p.curve.at(1);
    final String tex = look.tile <= 0 ? '无颗粒' : '颗粒${look.tile}px';
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: '${p.name}'
            '  粗${hi.toStringAsFixed(1)}'
            'px  羽化${look.blurFrac}'
            '  α${look.alpha}'
            '  $tex',
        style: TextStyle(
          color: p.id == selected
              ? const Color(0xFF1565C0)
              : const Color(0xFF444444),
          fontSize: 12,
          fontWeight: p.id == selected ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(40, y - 60));
  }

  @override
  bool shouldRepaint(_TexPainter old) =>
      old.grain != grain ||
      old.dry != dry ||
      old.selected != selected ||
      old.rows.length != rows.length;
}
