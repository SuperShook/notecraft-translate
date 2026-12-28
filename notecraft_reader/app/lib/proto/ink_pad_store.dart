/// lab 书写台专用笔迹存档：与正式链的 page_file 完全隔离。
///
/// 只存「几何 + 压力 + 擦除遮罩 + 落笔那一刻的笔刷参数快照」。
/// 快照让老笔迹不受之后调参 / 删改笔筒定义的影响；颜色也进快照，
/// 并留 [PadBrushSnapshot.copyWith] 给套索选中后改色用。
/// 没有版本号，也没有墓碑：存档读不出来就当没有，不迁移、不升级。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color, Offset;

/// 落笔那一刻复印下来的全部渲染参数。
class PadBrushSnapshot {
  const PadBrushSnapshot({
    required this.tuneLo,
    required this.tuneHi,
    required this.tuneGamma,
    required this.alpha,
    required this.taperPx,
    required this.tiltGain,
    required this.inkArgb,
    this.bandSmoothPx = 0.0,
    this.pencilGrade = 6, // 6 = HB，与 kPencilGrades 的中间项一致
    this.pencilTexture = 0,
  });

  factory PadBrushSnapshot.now({
    required double lo,
    required double hi,
    required double gamma,
    required double alpha,
    required double taperPx,
    required double tiltGain,
    Color ink = const Color(0xFF202020),
    double bandSmoothPx = 0.0,
    int pencilGrade = 6,
    int pencilTexture = 0,
  }) {
    return PadBrushSnapshot(
      tuneLo: lo,
      tuneHi: hi,
      tuneGamma: gamma,
      alpha: alpha,
      taperPx: taperPx,
      tiltGain: tiltGain,
      inkArgb: ink.toARGB32(),
      bandSmoothPx: bandSmoothPx,
      pencilGrade: pencilGrade,
      pencilTexture: pencilTexture,
    );
  }

  static const PadBrushSnapshot defaults = PadBrushSnapshot(
    tuneLo: 0.0,
    tuneHi: 1.0,
    tuneGamma: 1.0,
    alpha: 1.0,
    taperPx: 0.0,
    tiltGain: 0.0,
    inkArgb: 0xFF202020,
    bandSmoothPx: 0.0,
    pencilGrade: 6,
    pencilTexture: 0,
  );

  final double tuneLo;
  final double tuneHi;
  final double tuneGamma;
  final double alpha;
  final double taperPx;
  final double tiltGain;
  final int inkArgb;

  /// B 区（band）法线平滑半径，单位像素；0 = 不平滑（A 区永远 0）。
  final double bandSmoothPx;

  /// 铅笔硬度档位：0 = 6H … 6 = HB … 12 = 6B。
  final int pencilGrade;

  /// 铅笔颗粒纹理序号，见 kPencilTextureNames。
  final int pencilTexture;

  /// 落笔那一刻的「最小出墨」：最低压感下能画出的最细线（相对笔宽）。
  /// 必须冻结进快照，否则调滑块会让**所有旧笔迹**一起变粗变细。
  // inkFloor 已从快照删除（减法）：它给每条笔迹徒增一个存储条目，
  // 而「大笔刷画不出细丝」是百分比公式的固有缺陷，不是这个参数能救的。
  // 老存档里的 'floor' 键读到时忽略即可。

  Color get color => Color(inkArgb);

  /// 改色接口：套索选中一批笔迹后逐笔 copyWith(color:) 即可，
  /// 其它参数原样冻结。
  PadBrushSnapshot copyWith({
    double? tuneLo,
    double? tuneHi,
    double? tuneGamma,
    double? alpha,
    double? taperPx,
    double? tiltGain,
    Color? color,
    double? bandSmoothPx,
    int? pencilGrade,
    int? pencilTexture,
  }) {
    return PadBrushSnapshot(
      tuneLo: tuneLo ?? this.tuneLo,
      tuneHi: tuneHi ?? this.tuneHi,
      tuneGamma: tuneGamma ?? this.tuneGamma,
      alpha: alpha ?? this.alpha,
      taperPx: taperPx ?? this.taperPx,
      tiltGain: tiltGain ?? this.tiltGain,
      inkArgb: color?.toARGB32() ?? inkArgb,
      bandSmoothPx: bandSmoothPx ?? this.bandSmoothPx,
      pencilGrade: pencilGrade ?? this.pencilGrade,
      pencilTexture: pencilTexture ?? this.pencilTexture,
          );
  }

  /// 缓存签名：任何一项变了，老笔迹的像素就得重算。
  String get signature => <String>[
        tuneLo.toStringAsFixed(4),
        tuneHi.toStringAsFixed(4),
        tuneGamma.toStringAsFixed(4),
        alpha.toStringAsFixed(4),
        taperPx.toStringAsFixed(3),
        tiltGain.toStringAsFixed(3),
        inkArgb.toRadixString(16),
        bandSmoothPx.toStringAsFixed(3),
        pencilGrade.toString(),
        pencilTexture.toString(),
                ].join(',');

  Map<String, Object?> toJson() => <String, Object?>{
        'lo': tuneLo,
        'hi': tuneHi,
        'gamma': tuneGamma,
        'alpha': alpha,
        'taper': taperPx,
        'tilt': tiltGain,
        'ink': inkArgb,
        'smooth': bandSmoothPx,
        'grade': pencilGrade,
        'tex': pencilTexture,
                };

  static PadBrushSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final double lo = _d(raw['lo'], 0.0);
    final double hi = _d(raw['hi'], 1.0);
    final double gamma = _d(raw['gamma'], 1.0);
    final double alpha = _d(raw['alpha'], 1.0);
    final double taper = _d(raw['taper'], 0.0);
    final double tilt = _d(raw['tilt'], 0.0);
    final int ink = _i(raw['ink'], 0xFF202020);
    final double smooth = _d(raw['smooth'], 0.0);
    final int grade = _i(raw['grade'], 6);
    final int tex = _i(raw['tex'], 0);
    // 老存档的 floor 键读到时忽略（inkFloor 已从快照删除）。

    if (!<double>[lo, hi, gamma, alpha, taper, tilt, smooth ]
        .every(_finite)) {
      return null;
    }
    return PadBrushSnapshot(
      tuneLo: lo,
      tuneHi: hi,
      tuneGamma: gamma,
      alpha: alpha.clamp(0.0, 1.0).toDouble(),
      taperPx: taper.clamp(0.0, 1000.0).toDouble(),
      tiltGain: tilt.clamp(0.0, 100.0).toDouble(),
      inkArgb: ink,
      bandSmoothPx: smooth.clamp(0.0, 200.0).toDouble(),
      pencilGrade: grade.clamp(0, 12),
      pencilTexture: tex.clamp(0, 3),
    );
  }
}

/// 一条笔迹的可序列化形态。
class PadStrokeDto {
  const PadStrokeDto({
    required this.pts,
    required this.pres,
    required this.tilts,
    required this.erased,
    required this.width,
    required this.brush,
    required this.snapshot,
    this.azims,
    this.spd,
  });

  final List<Offset> pts;
  final List<double> pres;
  final List<double> tilts;

  /// 每点的倾斜方位（弧度）。老存档没有这一项 —— null 表示「没有方位」，
  /// 渲染时退回按笔画方向摆长轴。丢了方位会让重开的笔迹在收笔转向处
  /// 甩出一个疙瘩（长轴跟着笔画方向突变），所以必须存。
  final List<double>? azims;

  /// 每点速度（0.01 px/ms 整数，v2 新增）。重开的笔迹靠它复现
  /// 「快提细丝」；老存档没有 → null → 渲染退回时间戳/全 0。
  final List<int>? spd;
  final List<PadEraseBlotDto> erased;
  final double width;
  final int brush;
  final PadBrushSnapshot snapshot;

  // v2 量化存储（实测 93.7 → 约 22 B/点）：
  //   pts   0.01px 整数（画布 <4000px，肉眼与逻辑都无感）
  //   pres  0..8191 整数（WinTab 满量程；Ink 的 1024 级也精确落位）
  //   tilts 0.1° 整数（弧度 × 1800/π）
  //   azims 0.1° 整数，-1 = 该点无方位；**整条全空则整个键不写**
  //         （Ink 写的笔迹以前逐点存 null，18.3B/点纯浪费 —— 实测
  //          1000 笔要浪费 1.1MB，是最大的单项膨胀）
  // 读侧兼容 v1（浮点数组），由 PadDoc 的 'v' 标记区分。
  static const int _kPosScale = 100;
  static const double _kDeg01 = 1800 / 3.141592653589793; // 弧度 → 0.1°

  Map<String, Object?> toJson() {
    final List<double>? az = azims;
    final bool hasAz = az != null && az.any((double a) => a.isFinite);
    return <String, Object?>{
      'pts': <Object?>[
        for (final Offset p in pts) ...<Object?>[
          (p.dx * _kPosScale).round(),
          (p.dy * _kPosScale).round(),
        ],
      ],
      'pres': <Object?>[
        for (final double v in pres) (v.clamp(0.0, 1.0) * 8191).round(),
      ],
      'tilts': <Object?>[
        for (final double v in tilts) (v * _kDeg01).round(),
      ],
      if (hasAz)
        'azims': <Object?>[
          for (final double a in az) a.isFinite ? (a * _kDeg01).round() : -1,
        ],
      if (spd case final List<int> v)
        if (v.any((int x) => x != 0)) 'spd': v,
      'erased': <Object?>[for (final PadEraseBlotDto b in erased) b.toJson()],
      'width': width,
      'brush': brush,
      'snap': snapshot.toJson(),
    };
  }

  static PadStrokeDto? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? ptsRaw = raw['pts'];
    if (ptsRaw is! List) return null;
    final List<Offset> pts = <Offset>[];
    // v2：平铺整数 [x100, y100, ...]；v1：成对浮点 [[x,y], ...]。
    // 判别：第一个元素是 num → v2；是 List → v1。
    final bool v2 = ptsRaw.isNotEmpty && ptsRaw.first is num;
    if (v2) {
      if (ptsRaw.length.isOdd) return null;
      for (int i = 0; i < ptsRaw.length; i += 2) {
        final double x = _d(ptsRaw[i], double.nan) / _kPosScale;
        final double y = _d(ptsRaw[i + 1], double.nan) / _kPosScale;
        if (!_finite(x) || !_finite(y)) return null;
        pts.add(Offset(x, y));
      }
    } else {
      for (final Object? p in ptsRaw) {
        if (p is! List || p.length < 2) return null;
        final double x = _d(p[0], double.nan);
        final double y = _d(p[1], double.nan);
        if (!_finite(x) || !_finite(y)) return null;
        pts.add(Offset(x, y));
      }
    }
    if (pts.isEmpty) return null;
    final List<double>? presRawList =
        _doubles(raw['pres'], pts.length, min: 0.0, max: 8191.0);
    // tilt 是弧度（stylet 的 sqrt(tiltX²+tiltY²) 可达 ~1.5，Flutter 指针 0..π/2），
    // 不能像 pressure 那样 clamp 0..1，否则重开会截断倾斜角、笔迹变样。
    final List<double>? tiltsRawList =
        _doubles(raw['tilts'], pts.length, min: -4000, max: 4000);
    if (presRawList == null || tiltsRawList == null) return null;
    // v2 的 pres 是 0..8191 整数、tilts 是 0.1° 整数；v1 是原始浮点。
    // 判别：pres 全部是整数且有一个 >1.5 → v2（v1 压力恒 ≤1）。
    bool intLike = true, overOne = false;
    for (final double v in presRawList) {
      if (v != v.roundToDouble()) intLike = false;
      if (v > 1.5) overOne = true;
    }
    final bool presV2 = intLike && overOne;
    final List<double> pres = <double>[
      for (final double v in presRawList) presV2 ? v / 8191 : v,
    ];
    final List<double> tilts = <double>[
      for (final double v in tiltsRawList) presV2 ? v / _kDeg01 : v,
    ];
    // 方位可以缺（老存档 / v2 全空省略）；-1 或 null 表示该点没有方位。
    List<double>? azims;
    final Object? azRaw = raw['azims'];
    if (azRaw is List && azRaw.length == pts.length) {
      final List<double> out = <double>[];
      for (final Object? v in azRaw) {
        if (v is! num) {
          out.add(double.nan);
        } else if (presV2) {
          out.add(v <= -1 ? double.nan : v.toDouble() / _kDeg01);
        } else {
          out.add(v.toDouble());
        }
      }
      azims = out;
    }
    final List<PadEraseBlotDto> blots = <PadEraseBlotDto>[];
    final Object? erasedRaw = raw['erased'];
    if (erasedRaw is List) {
      for (final Object? b in erasedRaw) {
        final PadEraseBlotDto? dto = PadEraseBlotDto.fromJson(b);
        if (dto != null) blots.add(dto);
      }
    }
    List<int>? spd;
    final Object? spdRaw = raw['spd'];
    if (spdRaw is List && spdRaw.length == pts.length) {
      spd = <int>[for (final Object? v in spdRaw) v is num ? v.toInt() : 0];
    }
    final double width = _d(raw['width'], 0.0);
    if (!_finite(width) || width <= 0) return null;
    // 0 圆珠笔 / 1 软头笔 / 2 铅笔 / 3 钢笔 / 4 毛笔 / 5 荧光笔。
    // 0 圆珠笔 / 1 软头笔 / 2 铅笔 / 3 钢笔 / 4 毛笔 / 5 荧光笔 / 6 新毛笔。
    final int brush = _i(raw['brush'], 0).clamp(0, 6).toInt();
    final PadBrushSnapshot? snap = PadBrushSnapshot.fromJson(raw['snap']);
    return PadStrokeDto(
      pts: pts,
      pres: pres,
      tilts: tilts,
      azims: azims,
      erased: blots,
      width: width,
      brush: brush,
      snapshot: snap ?? PadBrushSnapshot.defaults,
      spd: spd,
    );
  }
}

class PadEraseBlotDto {
  const PadEraseBlotDto(this.center, this.radius);

  final Offset center;
  final double radius;

  Map<String, Object?> toJson() => <String, Object?>{
        'x': center.dx,
        'y': center.dy,
        'r': radius,
      };

  static PadEraseBlotDto? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final double x = _d(raw['x'], double.nan);
    final double y = _d(raw['y'], double.nan);
    final double r = _d(raw['r'], double.nan);
    if (!_finite(x) || !_finite(y) || !_finite(r) || r <= 0) return null;
    return PadEraseBlotDto(Offset(x, y), r);
  }
}

class PadDoc {
  const PadDoc({required this.multi, required this.band, required this.persist});

  final List<PadStrokeDto> multi;
  final List<PadStrokeDto> band;
  final bool persist;

  Map<String, Object?> toJson() => <String, Object?>{
        'kind': 'inkpad-lab',
        'persist': persist,
        'multi': <Object?>[for (final PadStrokeDto s in multi) s.toJson()],
        'band': <Object?>[for (final PadStrokeDto s in band) s.toJson()],
      };

  static PadDoc? fromJson(Object? raw) {
    if (raw is! Map || raw['kind'] != 'inkpad-lab') return null;
    return PadDoc(
      multi: _strokes(raw['multi']),
      band: _strokes(raw['band']),
      persist: raw['persist'] == true,
    );
  }

  static List<PadStrokeDto> _strokes(Object? raw) {
    final List<PadStrokeDto> out = <PadStrokeDto>[];
    if (raw is List) {
      for (final Object? s in raw) {
        final PadStrokeDto? dto = PadStrokeDto.fromJson(s);
        if (dto != null) out.add(dto);
      }
    }
    return out;
  }
}

/// 存档位置：默认跟 exe 同目录（demo/ink-pad 与 demo/brush-lab 各自一份，
/// 与正式版 demo/notecraft-demo 完全隔开）；NC_LAB_STORE 可指定绝对路径。
class PadStore {
  PadStore({String? path}) : _path = path ?? defaultPath();

  final String _path;

  String get path => _path;
  String get name => _path.split(Platform.pathSeparator).last;

  static String defaultPath() {
    final String? env = Platform.environment['NC_LAB_STORE'];
    if (env != null && env.trim().isNotEmpty) return env.trim();
    return File(Platform.resolvedExecutable).parent.path +
        Platform.pathSeparator +
        'inkpad_strokes.json';
  }

  /// 同步读：存档只有几 KB，initState 里没有异步窗口，直接用最可靠。
  PadDoc? loadSync() {
    try {
      final File f = File(_path);
      if (!f.existsSync()) return null;
      return PadDoc.fromJson(jsonDecode(f.readAsStringSync()));
    } catch (_) {
      return null;
    }
  }

  Future<PadDoc?> load() async => loadSync();

  /// 同步写：lab 存档只有几 KB，同步 IO 保证「抬笔即落盘 / 关窗不丢」，
  /// 且同一 isolate 内每次写之间没有 await，多次 _save 天然不会互相踩。
  /// 先写 .tmp 再替换，避免中途退出留下半截 JSON。
  void save(PadDoc doc) {
    final File f = File(_path);
    final File tmp = File(_path + '.tmp');
    tmp.writeAsStringSync(jsonEncode(doc.toJson()), flush: true);
    if (f.existsSync()) f.deleteSync();
    tmp.renameSync(f.path);
  }
}

bool _finite(double v) => v.isFinite;

double _d(Object? v, double fallback) {
  if (v is num) return v.toDouble();
  return fallback;
}

int _i(Object? v, int fallback) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return fallback;
}

List<double>? _doubles(Object? raw, int n,
    {double min = 0.0, double max = 1.0}) {
  if (raw is! List || raw.length != n) return null;
  final List<double> out = <double>[];
  for (final Object? v in raw) {
    final double d = _d(v, double.nan);
    if (!_finite(d)) return null;
    out.add(d.clamp(min, max).toDouble());
  }
  return out;
}
