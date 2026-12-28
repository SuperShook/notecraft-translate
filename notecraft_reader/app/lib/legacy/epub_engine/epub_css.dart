// Notecraft · EPUB 侧的一小片 CSS
//
// 为什么只做「一小片」：
//   EPUB 里绝大多数样式声明是**版式**（字号、行高、宽度、颜色、浮动、边距），
//   而版式应该由阅读器决定 —— 这才是 EPUB 的设计意图，它给的是「语义」而不是
//   「版式」。所以我们不实现 CSS 引擎，只认那几个会改变「这段字是什么」的声明：
//
//     display: none       隐藏内容不该显示出来（这一条是正确性问题，不是观感）
//     font-weight         class 驱动的粗体（最大的那一处丢失）
//     font-style          class 驱动的斜体
//     text-decoration     下划线 / 删除线
//     font-family         等宽
//     page-break-before   作者说「这页从新的一页开始」
//     text-align          center / right 是**语义**（诗行、铭文、落款、题记）
//     text-indent         作者明确说了首行缩进多少
//     color               文字颜色（用户 2026-11-27：「书里很多样式它都没有显示出来」）
//     background-color    块底色（高亮框 / 灰底提示块 / 表题底纹）
//
// 其余一律忽略，包括 font-size / margin / line-height / float ——
// 它们由排版层统一给出，否则每本书的观感都不一样。
//
// **为什么 color 能进白名单，而 font-size 不能**：
//   颜色是作者用来**分类**的（红色=重点、灰底=旁注框），去掉它整块信息就没了；
//   字号是读者**偏好**（读者把正文字号调到 22pt，书里写死的 `font-size: 9pt`
//   不该赢）。两者性质不同，取舍也不同。
//   深色纸下书的固定颜色可能与纸色冲突 —— 那是**绘制层**按亮度过滤的事，
//   解析层只负责如实报告作者写了什么。
//
// 为什么 text-align / text-indent 可以进白名单，而 font-size / margin 不行：
//   一首诗的居中和「所有段落都居中」是两件事，前者是作者的意思，后者是版式；
//   而字号与页边距属于「读者自己定」的那一类 —— 读者把字号调到 22pt，书里
//   写死的 `font-size: 9pt` 不该赢。缩进同理：一本书里**只有某一类段落**缩进，
//   那个缩进本身承载了区分信息（题记 vs 正文），所以认。
//
// 选择器支持到哪为止：
//   「标签 / .类 / #id」的复合，以及用空格写的**后代组合**（`.calibre1 p`）。
//   `:hover`、`::first-line`、`>`、`+`、`~`、`[attr]` 一律整条丢掉 ——
//   **猜错比不认更糟**：把一条 `p:first-child {...}` 当成 `p {...}` 去套，
//   会把首行缩进贴到每一个段落上。
//
// 外链样式表：`<link rel="stylesheet" href="…">` 只有调用方给了 [readText]
// 才会去读；给不了就只认 `<style>`。

import 'dart:math' as math;

import 'package:html/dom.dart' as dom;

import 'epub_fonts.dart';

/// 从 CSS 里挑出来的、真正会被用到的那几条声明。
///
/// 每个字段是 `bool?` / `String?` 而不是 `bool` / `String` —— `null` 表示
/// 「这条规则没说什么」，层叠时才不会用「没说什么」去覆盖别人说过的。
/// 盒模型：margin / padding / border / 尺寸。
/// One side of an author border: width / style / colour cascade separately.
class CssBorderSide {
  const CssBorderSide({this.width, this.style, this.colorArgb});
  final String? width;
  final String? style;
  final int? colorArgb;

  bool get isEmpty => width == null && style == null && colorArgb == null;
  bool get isNotEmpty => !isEmpty;

  CssBorderSide overriddenBy(CssBorderSide? other) {
    if (other == null) return this;
    return CssBorderSide(
      width: other.width ?? width,
      style: other.style ?? style,
      colorArgb: other.colorArgb ?? colorArgb,
    );
  }
}

/// Box-model declarations. Borders keep four independent sides so `border-left`
/// and `border-top-width` do not leak onto the other edges.
class CssBox {
  const CssBox({
    this.marginTop,
    this.marginRight,
    this.marginBottom,
    this.marginLeft,
    this.paddingTop,
    this.paddingRight,
    this.paddingBottom,
    this.paddingLeft,
    this.borderTop,
    this.borderRight,
    this.borderBottom,
    this.borderLeft,
    this.borderRadius,
    this.width,
    this.height,
    this.maxWidth,
    this.boxShadow,
    this.borderImageSource,
    this.borderImageSlice,
    this.borderImageWidth,
    this.borderImageRepeat,
    this.outline,
    this.outlineOffset,
    this.borderTopLeftRadius,
    this.borderTopRightRadius,
    this.borderBottomRightRadius,
    this.borderBottomLeftRadius,
  });
  final String? marginTop;
  final String? marginRight;
  final String? marginBottom;
  final String? marginLeft;
  final String? paddingTop;
  final String? paddingRight;
  final String? paddingBottom;

  /// Left padding is kept for boxes such as table cells. Paragraph text keeps
  /// its historical marginLeftSpec path so existing layout is unchanged.
  final String? paddingLeft;
  final CssBorderSide? borderTop;
  final CssBorderSide? borderRight;
  final CssBorderSide? borderBottom;
  final CssBorderSide? borderLeft;
  final String? borderRadius;

  /// Canonical per-corner radius strings: one token or `h v` (elliptical).
  final String? borderTopLeftRadius;
  final String? borderTopRightRadius;
  final String? borderBottomRightRadius;
  final String? borderBottomLeftRadius;
  final String? width;
  final String? height;
  final String? maxWidth;

  /// Canonical outer `box-shadow`: `none`, or comma-separated layers each stored as
  /// `<offset-x> <offset-y> <blur> <spread> <color>` (px/pt/zero lengths, color as
  /// `#rrggbb[aa]` or `currentColor`). Rendered natively for block images only; other
  /// boxes retain the parsed value without a painting claim. Inset is rejected whole.
  final String? boxShadow;

  /// Bounded block border-image slice: package-local resolved source (or `none`), canonical
  /// four numeric pixel slices `"t r b l"`, numeric border-width multiplier (default 1), and
  /// only `stretch` repeat. Unsupported modes leave null; renderer only paints complete groups.
  final String? borderImageSource;
  final String? borderImageSlice;
  final String? borderImageWidth;
  final String? borderImageRepeat;

  /// CSS outline is painted outside the border box and never changes geometry.
  final CssBorderSide? outline;
  final String? outlineOffset;

  /// Compatibility accessors for consumers that only draw/measure a uniform
  /// border (notably the table grid). New layout code reads each side directly.
  String? get borderWidth =>
      borderTop?.width ??
      borderRight?.width ??
      borderBottom?.width ??
      borderLeft?.width;
  String? get borderStyle =>
      borderTop?.style ??
      borderRight?.style ??
      borderBottom?.style ??
      borderLeft?.style;
  int? get borderColorArgb =>
      borderTop?.colorArgb ??
      borderRight?.colorArgb ??
      borderBottom?.colorArgb ??
      borderLeft?.colorArgb;

  bool get isEmpty =>
      marginTop == null &&
      marginRight == null &&
      marginBottom == null &&
      marginLeft == null &&
      paddingTop == null &&
      paddingRight == null &&
      paddingBottom == null &&
      paddingLeft == null &&
      (borderTop?.isEmpty ?? true) &&
      (borderRight?.isEmpty ?? true) &&
      (borderBottom?.isEmpty ?? true) &&
      (borderLeft?.isEmpty ?? true) &&
      borderRadius == null &&
      width == null &&
      height == null &&
      maxWidth == null &&
      boxShadow == null &&
      borderImageSource == null &&
      borderImageSlice == null &&
      borderImageWidth == null &&
      borderImageRepeat == null &&
      (outline?.isEmpty ?? true) &&
      outlineOffset == null &&
      borderTopLeftRadius == null &&
      borderTopRightRadius == null &&
      borderBottomRightRadius == null &&
      borderBottomLeftRadius == null;
  bool get isNotEmpty => !isEmpty;
  bool get hasBorder =>
      (borderTop?.isNotEmpty ?? false) ||
      (borderRight?.isNotEmpty ?? false) ||
      (borderBottom?.isNotEmpty ?? false) ||
      (borderLeft?.isNotEmpty ?? false);
  bool get hasOutline => outline != null && outline!.isNotEmpty;

  CssBox overriddenBy(CssBox? o) {
    if (o == null) return this;
    return CssBox(
      marginTop: o.marginTop ?? marginTop,
      marginRight: o.marginRight ?? marginRight,
      marginBottom: o.marginBottom ?? marginBottom,
      marginLeft: o.marginLeft ?? marginLeft,
      paddingTop: o.paddingTop ?? paddingTop,
      paddingRight: o.paddingRight ?? paddingRight,
      paddingBottom: o.paddingBottom ?? paddingBottom,
      paddingLeft: o.paddingLeft ?? paddingLeft,
      borderTop: borderTop == null
          ? o.borderTop
          : borderTop!.overriddenBy(o.borderTop),
      borderRight: borderRight == null
          ? o.borderRight
          : borderRight!.overriddenBy(o.borderRight),
      borderBottom: borderBottom == null
          ? o.borderBottom
          : borderBottom!.overriddenBy(o.borderBottom),
      borderLeft: borderLeft == null
          ? o.borderLeft
          : borderLeft!.overriddenBy(o.borderLeft),
      borderRadius: o.borderRadius ?? borderRadius,
      width: o.width ?? width,
      height: o.height ?? height,
      maxWidth: o.maxWidth ?? maxWidth,
      boxShadow: o.boxShadow ?? boxShadow,
      borderImageSource: o.borderImageSource ?? borderImageSource,
      borderImageSlice: o.borderImageSlice ?? borderImageSlice,
      borderImageWidth: o.borderImageWidth ?? borderImageWidth,
      borderImageRepeat: o.borderImageRepeat ?? borderImageRepeat,
      outline: o.outline ?? outline,
      outlineOffset: o.outlineOffset ?? outlineOffset,
      borderTopLeftRadius: o.borderTopLeftRadius ?? borderTopLeftRadius,
      borderTopRightRadius: o.borderTopRightRadius ?? borderTopRightRadius,
      borderBottomRightRadius:
          o.borderBottomRightRadius ?? borderBottomRightRadius,
      borderBottomLeftRadius:
          o.borderBottomLeftRadius ?? borderBottomLeftRadius,
    );
  }
}

bool _isBackgroundLength(String t) =>
    t == '0' ||
    RegExp(r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:px|pt|%|em|rem)$').hasMatch(t);

bool _isBackgroundSizeToken(String t) =>
    t == 'auto' ||
    RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)(?:px|pt|%|em|rem)$').hasMatch(t);

/// Normalize canonical background-position keywords/percentages/lengths.
/// Keeps the legacy `bottom center` spelling for the page-canvas path.
String? _normalizeBackgroundPosition(String raw) {
  final List<String> t = raw.trim().toLowerCase().split(RegExp(r'\s+'));
  if (t.length == 1) {
    final String a = t.single;
    if (const <String>{'left', 'right', 'center'}.contains(a)) {
      return '$a center';
    }
    if (a == 'top') return 'center top';
    if (a == 'bottom') return 'bottom center';
    if (_isBackgroundLength(a) && !a.endsWith('%')) return '$a center';
    if (_isBackgroundLength(a) && a.endsWith('%')) return '$a center';
    return null;
  }
  if (t.length == 3 || t.length == 4) {
    final List<String> out = <String>[];
    bool xSet = false, ySet = false, hasOffset = false;
    int i = 0;
    while (i < t.length) {
      final String k = t[i];
      if (k == 'left' || k == 'right') {
        if (xSet) return null;
        xSet = true;
        out.add(k);
        if (i + 1 < t.length && _isBackgroundLength(t[i + 1])) {
          out.add(t[++i]);
          hasOffset = true;
        }
      } else if (k == 'top' || k == 'bottom') {
        if (ySet) return null;
        ySet = true;
        out.add(k);
        if (i + 1 < t.length && _isBackgroundLength(t[i + 1])) {
          out.add(t[++i]);
          hasOffset = true;
        }
      } else if (k == 'center') {
        if (!xSet) {
          xSet = true;
        } else if (!ySet) {
          ySet = true;
        } else {
          return null;
        }
        out.add(k);
      } else {
        return null;
      }
      i++;
    }
    if (!xSet || !ySet || !hasOffset) return null;
    return out.join(' ');
  }
  if (t.length != 2) return null;
  String a = t[0], b = t[1];
  if (const <String>{'top', 'bottom'}.contains(a)) {
    final String tmp = a;
    a = b;
    b = tmp;
  }
  final bool xOk =
      a == 'left' || a == 'center' || a == 'right' || _isBackgroundLength(a);
  final bool yOk =
      b == 'top' || b == 'center' || b == 'bottom' || _isBackgroundLength(b);
  if (!xOk || !yOk) return null;
  if (a == 'center' && b == 'bottom') return 'bottom center';
  return '$a $b';
}

/// Normalize explicit background-size values implemented by native painting.
String? _normalizeBackgroundSize(String raw) {
  final String v = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (v == 'cover' || v == 'contain') return v;
  final List<String> t = v.split(' ');
  if (t.isEmpty || t.length > 2) return null;
  if (!t.every(_isBackgroundSizeToken)) return null;
  return t.length == 1 ? '${t[0]} auto' : '${t[0]} ${t[1]}';
}

String? _normalizeTextEmphasisStyle(String raw) {
  final String v = raw.trim();
  if ((v.startsWith('"') && v.endsWith('"') && v.length == 3) ||
      (v.startsWith("'") && v.endsWith("'") && v.length == 3)) {
    return 'string:${v.substring(1, 2)}';
  }
  final String low = v.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  const Set<String> shapes = <String>{
    'filled dot',
    'open dot',
    'filled circle',
    'open circle',
    'filled double-circle',
    'open double-circle',
    'filled triangle',
    'open triangle',
  };
  if (shapes.contains(low)) return low;
  if (low == 'none') return 'none';
  if (low == 'dot' || low == 'filled') return 'filled dot';
  if (low == 'circle') return 'filled circle';
  if (low == 'open') return 'open dot';
  return null;
}

bool _isRadiusToken(String t) =>
    t == '0' ||
    RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)(?:px|pt|em|rem|%)$').hasMatch(t);

List<String>? _expandRadiusFour(List<String> t) {
  if (t.isEmpty || t.length > 4 || !t.every(_isRadiusToken)) return null;
  return t.length == 1
      ? <String>[t[0], t[0], t[0], t[0]]
      : t.length == 2
      ? <String>[t[0], t[1], t[0], t[1]]
      : t.length == 3
      ? <String>[t[0], t[1], t[2], t[1]]
      : t;
}

/// `1-4 values [/ 1-4 vertical values]` -> four canonical corner strings.
List<String>? _normalizeBorderRadiusShorthand(String raw) {
  final String v = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final List<String> halves = v.split('/');
  if (halves.length > 2) return null;
  final List<String>? h = _expandRadiusFour(halves[0].trim().split(' '));
  if (h == null) return null;
  final List<String>? vv = halves.length == 1
      ? h
      : _expandRadiusFour(halves[1].trim().split(' '));
  if (vv == null) return null;
  return <String>[
    for (int i = 0; i < 4; i++) h[i] == vv[i] ? h[i] : '${h[i]} ${vv[i]}',
  ];
}

String? _normalizeCornerRadius(String raw) {
  final List<String> t = raw.trim().toLowerCase().split(RegExp(r'\s+'));
  if (t.isEmpty || t.length > 2 || !t.every(_isRadiusToken)) return null;
  return t.length == 1 || t[0] == t[1] ? t[0] : '${t[0]} ${t[1]}';
}

String? _normalizeBackgroundRepeat(String raw) {
  final List<String> t = raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .split(' ');
  if (t.length == 1) {
    if (const <String>{
      'repeat',
      'no-repeat',
      'repeat-x',
      'repeat-y',
      'round',
      'space',
    }.contains(t[0]))
      return t[0];
    return null;
  }
  if (t.length != 2) return null;
  const Set<String> axes = <String>{'repeat', 'no-repeat', 'round', 'space'};
  if (!axes.contains(t[0]) || !axes.contains(t[1])) return null;
  return t[0] == t[1] ? t[0] : '${t[0]} ${t[1]}';
}

/// Bounded native linear-gradient parser. Supports optional angle in deg or
/// `to <side/corner>` direction and 2..8 color stops with optional percentage
/// positions. Returns the internal canonical form consumed by native painting;
/// radial/conic/repeating gradients, multi-background lists, lengths stops and
/// unresolved color syntax are rejected rather than approximated.
String? _normalizeLinearGradient(String raw) {
  final String v = raw.trim();
  final RegExpMatch? gm = RegExp(
    r'^linear-gradient\((.*)\)$',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(v);
  if (gm == null) return null;
  final String body = gm.group(1)!;
  final List<String> args = <String>[];
  int depth = 0, start = 0;
  for (int i = 0; i < body.length; i++) {
    final String c = body[i];
    if (c == '(') depth++;
    if (c == ')') {
      depth--;
      if (depth < 0) return null;
    }
    if (c == ',' && depth == 0) {
      args.add(body.substring(start, i).trim());
      start = i + 1;
    }
  }
  if (depth != 0) return null;
  args.add(body.substring(start).trim());
  if (args.length < 2 || args.length > 9) return null;
  double angle = 180;
  int stopStart = 0;
  final String first = args.first.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (first.startsWith('to ')) {
    final List<String> d = first.substring(3).split(' ');
    if (d.length == 1) {
      angle = switch (d.single) {
        'top' => 0,
        'right' => 90,
        'bottom' => 180,
        'left' => 270,
        _ => -1,
      };
    } else if (d.length == 2) {
      final Set<String> s = d.toSet();
      final String key = (d.toList()..sort()).join(' ');
      angle = s.length != 2
          ? -1
          : switch (key) {
              'right top' => 45,
              'bottom right' => 135,
              'bottom left' => 225,
              'left top' => 315,
              _ => -1,
            };
    } else {
      angle = -1;
    }
    if (angle < 0) return null;
    stopStart = 1;
  } else {
    final RegExpMatch? am = RegExp(r'^([+-]?(?:\d+(?:\.\d*)?|\.\d+))deg$')
        .firstMatch(first);
    if (am != null) {
      angle = double.tryParse(am.group(1)!) ?? double.nan;
      if (!angle.isFinite) return null;
      stopStart = 1;
    }
  }
  angle = ((angle % 360) + 360) % 360;
  final List<int> colors = <int>[];
  final List<double?> positions = <double?>[];
  final RegExp stopRe = RegExp(r'^(.+?)\s+([+-]?(?:\d+(?:\.\d*)?|\.\d+)%)$');
  for (int i = stopStart; i < args.length; i++) {
    final RegExpMatch? sm = stopRe.firstMatch(args[i]);
    final String colorPart = (sm?.group(1) ?? args[i]).trim();
    final int? argb = CssSheet._parseColor(colorPart);
    if (argb == null) return null;
    colors.add(argb);
    final String? pct = sm?.group(2);
    final double? pctValue = pct == null
        ? null
        : double.tryParse(pct.substring(0, pct.length - 1));
    positions.add(pctValue == null ? null : (pctValue / 100).clamp(0.0, 1.0));
  }
  if (colors.length < 2 || colors.length > 8) return null;
  if (positions.every((double? p) => p == null)) {
    for (int i = 0; i < positions.length; i++) {
      positions[i] = i / (positions.length - 1);
    }
  } else {
    positions[0] ??= 0;
    positions[positions.length - 1] ??= 1;
    int i = 0;
    while (i < positions.length) {
      if (positions[i] != null) {
        i++;
        continue;
      }
      final int left = i - 1;
      while (i < positions.length && positions[i] == null) {
        i++;
      }
      final int right = i;
      final double a = positions[left]!, b = positions[right]!;
      for (int j = left + 1; j < right; j++) {
        positions[j] = a + (b - a) * (j - left) / (right - left);
      }
    }
    double prev = 0;
    for (int j = 0; j < positions.length; j++) {
      final double p = math.max(prev, positions[j]!);
      positions[j] = p;
      prev = p;
    }
  }
  final String stops = <String>[
    for (int i = 0; i < colors.length; i++)
      '${colors[i]}:${positions[i]!.toStringAsFixed(6)}',
  ].join('|');
  return 'linear-gradient(${angle.toStringAsFixed(4)}|$stops)';
}

/// Bounded native radial-gradient: optional circle/ellipse, sizing keyword or
/// explicit px/pt radii, optional `at` position, and the same validated color
/// stops as linear gradients. Percent radii and unresolved color syntax fail.
String? _normalizeRadialGradient(String raw) {
  final RegExpMatch? gm = RegExp(
    r'^radial-gradient\((.*)\)$',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(raw.trim());
  if (gm == null) return null;
  final List<String> args = <String>[];
  int depth = 0, start = 0;
  final String body = gm.group(1)!;
  for (int i = 0; i < body.length; i++) {
    final String c = body[i];
    if (c == '(') depth++;
    if (c == ')') {
      depth--;
      if (depth < 0) return null;
    }
    if (c == ',' && depth == 0) {
      args.add(body.substring(start, i).trim());
      start = i + 1;
    }
  }
  if (depth != 0) return null;
  args.add(body.substring(start).trim());
  if (args.length < 2 || args.length > 9) return null;
  final String first = args.first.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final List<String> ft = first.split(' ');
  bool lenToken(String s) =>
      RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)(?:px|pt|%)$').hasMatch(s) &&
      (double.tryParse(s.replaceAll(RegExp(r'px|pt|%$'), '')) ?? 0) > 0;
  const Set<String> shapeWords = <String>{'circle', 'ellipse'};
  const Set<String> sizeWords = <String>{
    'closest-side',
    'closest-corner',
    'farthest-side',
    'farthest-corner',
  };
  final bool descriptor =
      shapeWords.contains(ft.first) ||
      sizeWords.contains(ft.first) ||
      ft.first == 'at' ||
      lenToken(ft.first);
  int stopStart = 0;
  String shape = 'ellipse';
  String sizeSpec = 'farthest-corner';
  String pos = 'center center';
  if (descriptor) {
    stopStart = 1;
    bool shapeSet = false;
    final List<String> sizes = <String>[];
    int i = 0;
    if (shapeWords.contains(ft[i])) {
      shape = ft[i++];
      shapeSet = true;
    }
    while (i < ft.length && ft[i] != 'at') {
      if (sizeWords.contains(ft[i])) {
        if (sizes.isNotEmpty) return null;
        sizes.add(ft[i++]);
        break;
      }
      if (!lenToken(ft[i])) return null;
      sizes.add(ft[i++]);
    }
    if (sizes.isNotEmpty) {
      if (sizeWords.contains(sizes.first)) {
        if (sizes.length != 1) return null;
        sizeSpec = sizes.first;
      } else if (sizes.length == 1) {
        if ((shapeSet && shape == 'ellipse') || sizes.single.endsWith('%')) {
          return null;
        }
        shape = 'circle';
        sizeSpec = sizes.single;
      } else if (sizes.length == 2) {
        if (shapeSet && shape == 'circle') return null;
        shape = 'ellipse';
        sizeSpec = '${sizes[0]} ${sizes[1]}';
      } else {
        return null;
      }
    }
    if (i < ft.length) {
      if (ft[i] != 'at' || i + 1 >= ft.length) return null;
      final String? p = _normalizeBackgroundPosition(
        ft.sublist(i + 1).join(' '),
      );
      if (p == null) return null;
      pos = p;
      i = ft.length;
    }
    if (i != ft.length) return null;
  }
  final String rest = args.sublist(stopStart).join(',');
  final String? linear = _normalizeLinearGradient(
    'linear-gradient(180deg,$rest)',
  );
  if (linear == null) return null;
  final String stops = linear.substring(
    linear.indexOf('|') + 1,
    linear.length - 1,
  );
  return 'radial-gradient($shape;$sizeSpec;$pos|$stops)';
}

String? _normalizeBackgroundUrl(String raw, String basePath) {
  if (basePath.isEmpty) return null;
  final RegExpMatch? um = RegExp(
    r'''^url\(\s*(?:"([^"]+)"|'([^']+)'|([^'"()\s]+))\s*\)$''',
    caseSensitive: false,
  ).firstMatch(raw.trim());
  if (um == null) return null;
  final String url = (um.group(1) ?? um.group(2) ?? um.group(3)!).trim();
  final String low = url.toLowerCase();
  if (low.startsWith('/') ||
      low.startsWith('\\\\') ||
      RegExp(r'^[a-z][a-z0-9+.-]*:').hasMatch(low)) {
    return null;
  }
  return epubRelativeResourcePath(basePath, url);
}

String? _normalizeBackgroundImageList(String raw, String basePath) {
  final List<String> parts = <String>[];
  int depth = 0, start = 0;
  for (int i = 0; i < raw.length; i++) {
    final String c = raw[i];
    if (c == '(') depth++;
    if (c == ')') {
      depth--;
      if (depth < 0) return null;
    }
    if (c == ',' && depth == 0) {
      parts.add(raw.substring(start, i).trim());
      start = i + 1;
    }
  }
  if (depth != 0) return null;
  parts.add(raw.substring(start).trim());
  if (parts.length < 2 || parts.length > 8) return null;
  final List<String> out = <String>[];
  for (final String p in parts) {
    final String? g =
        _normalizeLinearGradient(p) ?? _normalizeRadialGradient(p);
    if (g != null) {
      out.add(g);
    } else {
      final String? u = _normalizeBackgroundUrl(p, basePath);
      if (u == null) return null;
      out.add(u);
    }
  }
  return '\u001fmulti\u001f${out.join('\u001e')}';
}

/// Bounded single-layer `background` shorthand decomposition. Recognizes one
/// color, one package-local URL or supported gradient, repeat, attachment
/// (ignored like the longhand), origin/clip boxes, position and `/ size`.
/// Omitted components reset to CSS initial values. Comma-separated shorthand
/// layers and unknown tokens return null, keeping the legacy color-only path.
({
  int? argb,
  String image,
  String repeat,
  String position,
  String size,
  String origin,
  String clip,
})?
_normalizeBackgroundShorthandLayer(String raw, String basePath) {
  final String v = raw.trim();
  if (v.isEmpty) return null;
  if (v.toLowerCase() == 'none') {
    return (
      argb: null,
      image: 'none',
      repeat: 'repeat',
      position: 'left top',
      size: 'auto auto',
      origin: 'padding-box',
      clip: 'border-box',
    );
  }
  final List<String> tokens = <String>[];
  final StringBuffer cur = StringBuffer();
  int depth = 0;
  void flush() {
    if (cur.isNotEmpty) {
      tokens.add(cur.toString());
      cur.clear();
    }
  }

  for (int i = 0; i < v.length; i++) {
    final String c = v[i];
    if (c == '(') {
      depth++;
      cur.write(c);
    } else if (c == ')') {
      depth--;
      if (depth < 0) return null;
      cur.write(c);
    } else if (depth == 0 && c == ',') {
      return null;
    } else if (depth == 0 && c == '/') {
      flush();
      tokens.add('/');
    } else if (depth == 0 && RegExp(r'\s').hasMatch(c)) {
      flush();
    } else {
      cur.write(c);
    }
  }
  if (depth != 0) return null;
  flush();
  if (tokens.isEmpty) return null;
  int? color;
  String? image;
  final List<String> repeatTokens = <String>[];
  final List<String> boxes = <String>[];
  final List<String> posTokens = <String>[];
  final List<String> sizeTokens = <String>[];
  bool slash = false;
  const Set<String> repeatWords = <String>{
    'repeat',
    'no-repeat',
    'repeat-x',
    'repeat-y',
    'round',
    'space',
  };
  const Set<String> boxesWords = <String>{
    'border-box',
    'padding-box',
    'content-box',
  };
  for (final String tok in tokens) {
    if (tok == '/') {
      if (slash) return null;
      slash = true;
      continue;
    }
    final String low = tok.toLowerCase();
    if (low == 'scroll' || low == 'fixed' || low == 'local') continue;
    if (low.startsWith('url(') ||
        low.startsWith('linear-gradient(') ||
        low.startsWith('radial-gradient(')) {
      if (image != null) return null;
      final String? g = low.startsWith('linear-gradient(')
          ? _normalizeLinearGradient(tok)
          : low.startsWith('radial-gradient(')
          ? _normalizeRadialGradient(tok)
          : null;
      if (g != null) {
        image = g;
      } else if (low.startsWith('url(')) {
        final String? u = _normalizeBackgroundUrl(tok, basePath);
        if (u == null) return null;
        image = u;
      } else {
        return null;
      }
      continue;
    }
    if (repeatWords.contains(low)) {
      repeatTokens.add(low);
      continue;
    }
    if (boxesWords.contains(low)) {
      boxes.add(low);
      continue;
    }
    final int? parsedColor = color == null ? CssSheet._parseColor(low) : null;
    if (parsedColor != null) {
      color = parsedColor;
      continue;
    }
    if (color != null && CssSheet._parseColor(low) != null) return null;
    if (slash) {
      sizeTokens.add(low);
    } else {
      posTokens.add(low);
    }
  }
  if (repeatTokens.length > 2 || boxes.length > 2) return null;
  final String repeat = repeatTokens.isEmpty
      ? 'repeat'
      : (_normalizeBackgroundRepeat(repeatTokens.join(' ')) ?? '');
  if (repeat.isEmpty) return null;
  final String position = posTokens.isEmpty
      ? 'left top'
      : (_normalizeBackgroundPosition(posTokens.join(' ')) ?? '');
  if (position.isEmpty) return null;
  if (slash && sizeTokens.isEmpty) return null;
  final String size = sizeTokens.isEmpty
      ? 'auto auto'
      : (_normalizeBackgroundSize(sizeTokens.join(' ')) ?? '');
  if (size.isEmpty) return null;
  final String origin = boxes.isNotEmpty ? boxes.first : 'padding-box';
  final String clip = boxes.length > 1
      ? boxes[1]
      : boxes.length == 1
      ? boxes.first
      : 'border-box';
  return (
    argb: color,
    image: image ?? 'none',
    repeat: repeat,
    position: position,
    size: size,
    origin: origin,
    clip: clip,
  );
}

({
  int? argb,
  String image,
  String repeat,
  String position,
  String size,
  String origin,
  String clip,
})?
_normalizeBackgroundShorthand(String raw, String basePath) {
  final List<String> parts = <String>[];
  int depth = 0, start = 0;
  for (int i = 0; i < raw.length; i++) {
    final String c = raw[i];
    if (c == '(') depth++;
    if (c == ')') {
      depth--;
      if (depth < 0) return null;
    }
    if (c == ',' && depth == 0) {
      parts.add(raw.substring(start, i));
      start = i + 1;
    }
  }
  if (depth != 0) return null;
  parts.add(raw.substring(start));
  if (parts.isEmpty || parts.length > 8) return null;
  if (parts.length == 1) {
    return _normalizeBackgroundShorthandLayer(parts.single, basePath);
  }
  final List<
    ({
      int? argb,
      String image,
      String repeat,
      String position,
      String size,
      String origin,
      String clip,
    })
  >
  layers =
      <
        ({
          int? argb,
          String image,
          String repeat,
          String position,
          String size,
          String origin,
          String clip,
        })
      >[];
  int? finalColor;
  for (int i = 0; i < parts.length; i++) {
    final ({
      int? argb,
      String image,
      String repeat,
      String position,
      String size,
      String origin,
      String clip,
    })?
    r = _normalizeBackgroundShorthandLayer(parts[i], basePath);
    if (r == null) return null;
    final bool last = i == parts.length - 1;
    if (!last && r.argb != null) return null;
    if (r.image == 'none') {
      if (last && r.argb != null) {
        finalColor = r.argb;
        continue;
      }
      return null;
    }
    if (last) finalColor = r.argb;
    layers.add(r);
  }
  if (layers.isEmpty) return null;
  final String images = layers.length == 1
      ? layers.single.image
      : '\u001fmulti\u001f${layers.map((r) => r.image).join('\u001e')}';
  String join(
    String Function(
      ({
        int? argb,
        String image,
        String repeat,
        String position,
        String size,
        String origin,
        String clip,
      }),
    )
    f,
  ) => layers.map(f).join(', ');
  return (
    argb: finalColor,
    image: images,
    repeat: join((r) => r.repeat),
    position: join((r) => r.position),
    size: join((r) => r.size),
    origin: join((r) => r.origin),
    clip: join((r) => r.clip),
  );
}

String? _normalizeBackgroundPropertyList(
  String raw,
  String? Function(String) normalize,
) {
  final List<String> parts = raw.split(',');
  if (parts.isEmpty || parts.length > 8) return null;
  final List<String> out = <String>[];
  for (final String p in parts) {
    final String? v = normalize(p.trim());
    if (v == null) return null;
    out.add(v);
  }
  return out.join(', ');
}

/// Bounded native rotation animation: only explicit from/to (or 0%/100%)
/// keyframes with one rotateZ/rotate value in degrees. Complex timelines,
/// multiple transforms, calc() and other animated properties are ignored.
class CssRotationTimeline {
  const CssRotationTimeline({
    required this.fromDegrees,
    required this.toDegrees,
  });
  final double fromDegrees;
  final double toDegrees;
}

Map<String, CssRotationTimeline> parseCssRotationKeyframes(String css) {
  final Map<String, CssRotationTimeline> out = <String, CssRotationTimeline>{};
  final String clean = css.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
  // Walk braces explicitly (keyframe blocks contain nested declaration blocks).
  for (int i = 0; i < clean.length; i++) {
    if (!clean.startsWith('@keyframes', i)) continue;
    final Match? head = RegExp(r'@keyframes\s+([a-zA-Z_-][a-zA-Z0-9_-]*)\s*\{')
        .matchAsPrefix(clean, i);
    if (head == null) continue;
    int depth = 1, j = head.end;
    while (j < clean.length && depth > 0) {
      if (clean[j] == '{') depth++;
      if (clean[j] == '}') depth--;
      j++;
    }
    if (depth != 0) continue;
    final String body = clean.substring(head.end, j - 1);
    double? from, to;
    bool valid = true;
    for (final RegExpMatch extra in RegExp(
      r'(?:^|\})\s*(\d+(?:\.\d+)?)%\s*\{',
    ).allMatches(body)) {
      final double p = double.parse(extra.group(1)!);
      if (p != 0 && p != 100) valid = false;
    }
    for (final RegExpMatch step in RegExp(
      r'(from|to|0(?:\.0+)?%|100(?:\.0+)?%)\s*\{([^{}]*)\}',
      caseSensitive: false,
    ).allMatches(body)) {
      final String key = step.group(1)!.toLowerCase();
      final String decl = step.group(2)!;
      final RegExpMatch? rot = RegExp(
        r'(?:^|;)\s*transform\s*:\s*(rotateZ?|rotate3d)\s*\(([^)]*)\)\s*(?:;|$)',
        caseSensitive: false,
      ).firstMatch(decl.trim().replaceAll(RegExp(r'\s+'), ' '));
      double? degrees;
      if (rot != null && rot.group(1)!.toLowerCase() != 'rotate3d') {
        final RegExpMatch? angle = RegExp(
          r'^\s*([+-]?(?:\d+(?:\.\d*)?|\.\d+))deg\s*$',
          caseSensitive: false,
        ).firstMatch(rot.group(2)!);
        if (angle != null) degrees = double.tryParse(angle.group(1)!);
      }
      if (degrees == null || !degrees.isFinite) {
        valid = false;
        break;
      }
      if (key == 'from' || key.startsWith('0'))
        from = degrees;
      else
        to = degrees;
    }
    if (valid && from != null && to != null && out.length < 32) {
      out[head.group(1)!] = CssRotationTimeline(
        fromDegrees: from,
        toDegrees: to,
      );
    }
    i = j - 1;
  }
  return out;
}

class CssDecl {
  const CssDecl({
    this.bold,
    this.fontWeight,
    this.fontWeightStep,
    this.italic,
    this.underline,
    this.strike,
    this.overline,
    this.decorationColorArgb,
    this.textShadow,
    this.textEmphasisStyle,
    this.textEmphasisColorArgb,
    this.textEmphasisPosition,
    this.code,
    this.fontFamilyStack,
    this.hidden,
    this.pageBreakBefore,
    this.pageBreakAfter,
    this.orphans,
    this.widows,
    this.breakInsideAvoid,
    this.align,
    this.indentSpec,
    this.colorArgb,
    this.bgArgb,
    this.marginLeftSpec,
    this.box,
    this.opacity,
    this.backgroundImagePath,
    this.backgroundRepeat,
    this.backgroundPosition,
    this.backgroundSize,
    this.backgroundClip,
    this.backgroundOrigin,
    this.lineHeightSpec,
    this.letterSpacingSpec,
    this.fontSizeSpec,
    this.wordSpacingSpec,
    this.textDecorationStyle,
    this.verticalAlign,
    this.listStyleType,
    this.textTransform,
    this.fontKerning,
    this.fontVariantLigatures,
    this.fontVariantCaps,
    this.fontVariantNumeric,
    this.fontFeatureSettings,
    this.borderCollapse,
    this.borderSpacing,
    this.position,
    this.insetTop,
    this.insetRight,
    this.insetBottom,
    this.insetLeft,
    this.animationName,
    this.animationDurationSeconds,
  });

  final bool? bold;

  /// Numeric CSS font-weight (1..1000), kept separately from the legacy
  /// bold threshold so 300/500/600/900 render at their real weights.
  final int? fontWeight;

  /// +1 for bolder, -1 for lighter, null for absolute/normal/bold.
  final int? fontWeightStep;
  final bool? italic;
  final bool? underline;
  final bool? strike;
  final bool? overline;
  final int? decorationColorArgb;

  /// Canonical CSS `text-shadow`, or explicit reset sentinel `none`.
  /// Each comma-separated layer is stored as
  /// `<offset-x> <offset-y> <blur> <color>` where the first two/third lengths
  /// keep their CSS unit (`px/pt/em/rem`, zero canonicalized to `0`), blur
  /// defaults to `0` and is non-negative, and color is either `#rrggbb`,
  /// `#rrggbbaa` (CSS RGBA order) or explicit `currentColor` when omitted
  /// (or authored as currentColor). At most 8 layers accepted; malformed
  /// declaration is rejected as a whole. `none` is a real inherited reset
  /// sentinel, not "unspecified". Actual conversion to pt / Gaussian blur /
  /// theme ink happens per run in the painter.
  final String? textShadow;

  /// Canonical text-emphasis decoration painted natively in addition to glyphs.
  final String? textEmphasisStyle;
  final int? textEmphasisColorArgb;
  final String? textEmphasisPosition;
  final bool? code;

  /// 作者 `font-family` 栈（按逗号切开、去引号）。null = 没声明。
  /// 运行时只把已嵌入注册的族名字面派上用场；其余跳过、回退读者字体。
  final List<String>? fontFamilyStack;
  final bool? hidden;

  /// 作者说「从新的一页开始」。`avoid` 记成 false —— 我们本来就不在块中间断页。
  final bool? pageBreakBefore;

  /// 作者说「这一块结束后另起一页」。与 pageBreakBefore 分开存：落点在本块
  /// 之后（下一个块之前），章首块也必须生效；不能写成当前块自己的 before。
  final bool? pageBreakAfter;

  /// CSS 2.2 §13.3.3: minimum lines left at the bottom of a page (orphans)
  /// and at the top of the following page (widows). Initial values are both 2.
  final int? orphans;
  final int? widows;

  /// `break-inside: avoid` / `page-break-inside: avoid`. Only forbids breaking
  /// INSIDE this block; it never forces a break by itself.
  final bool? breakInsideAvoid;

  /// `left` / `center` / `right` / `justify`，或 null（没说）。
  final String? align;

  /// `text-indent` 的原样文本（`2em` / `24px` / `10%` / `0`），或 null。
  /// 这里**不换算**成点：换算需要正文字号，那是排版层才知道的事。
  final String? indentSpec;

  /// 文字颜色，`0xAARRGGBB`。null = 作者没说。
  ///
  /// 用 `int` 不用 `Color`：这一层刻意不 import `dart:ui`（纯解析，可单测）。
  final int? colorArgb;

  /// 块底色，`0xAARRGGBB`。null = 作者没说。
  ///
  /// **刻意让它继承**：CSS 规范里 `background` 不继承，但实现「非继承」要在
  /// `epub_document.dart` 另开一条通道，而书里的灰底几乎都写在**包裹 div** 上
  ///（`<div class="box">` 包住整段）—— 继承路径能拿到同样的观感。
  /// 将来若出现「子元素必须清掉父底色」的书，再把这条搬到独立通道。
  final int? bgArgb;

  /// 整段左缩进（`margin-left` / `padding-left` / 简写里的左值），原样文本。
  ///
  /// 与 [indentSpec] 的区别：`text-indent` 只缩**首行**，这个是**整段**都缩。
  /// 书里用 `margin-left` 做「引文/旁注/代码块」的整体缩进，不认就全贴左边。
  final String? marginLeftSpec;

  /// 盒模型（margin/padding/border/尺寸）。
  final CssBox? box;

  /// `line-height` 原样文本（`1.8` / `2.4` / `150%` / `24px`）。
  final String? lineHeightSpec;

  /// `letter-spacing` 原样文本（`0.3em` / `2px`）。
  final String? letterSpacingSpec;

  /// `font-size` 原样文本（`2.4em` / `150%` / `24px`）。
  final String? fontSizeSpec;

  /// `word-spacing` 原样文本（`0.2em` / `4px` / `-2pt` / `50%`）。null = 没说。
  ///
  /// `normal` 与零长度都记成 null：它们就是默认字距，记下来只会盖掉
  /// 上层真正写过的值。
  final String? wordSpacingSpec;

  /// `text-decoration-style`：`solid` / `double` / `dotted` / `dashed` / `wavy`。
  ///
  /// 也从 `text-decoration` 简写里取（`underline dotted red`）。
  final String? textDecorationStyle;

  /// `vertical-align`：`super` / `sub` / `baseline` / `middle` / `text-top` /
  /// `text-bottom`，或带单位的长度 / 百分比，原样文本（`2px` / `-0.3em` / `30%`）。
  ///
  /// 这里不换算成「上移多少点」：那要看字号与行高，是排版层的事。
  final String? verticalAlign;

  /// Canonical `list-style-type` keyword, or null when the author said nothing.
  /// `none` is a meaningful value: it suppresses the marker without removing
  /// the list item's text or its indentation.
  final String? listStyleType;

  /// `uppercase` / `lowercase` / `capitalize` / `none`. Inherited; explicit
  /// `none` is retained so a child can cancel an ancestor's transform.
  final String? textTransform;
  final String? fontKerning;
  final String? fontVariantLigatures;

  /// Canonical high-level CSS `font-variant-caps` keyword:
  /// `normal` (explicit reset sentinel; also accepts `none` as reset alias) or
  /// one of `small-caps|all-small-caps|petite-caps|all-petite-caps|unicase|
  /// titling-caps`. Null means the author said nothing (inherit / default).
  /// Mapped per-run to OpenType smcp/c2sc/pcap/c2pc/unic/titl; low-level
  /// `font-feature-settings` can override matching tags on the same run.
  final String? fontVariantCaps;

  /// Canonical space-separated CSS `font-variant-numeric` keywords:
  /// `normal` (explicit reset sentinel; `none` also canonicalizes to normal)
  /// or a combination of `lining-nums|oldstyle-nums|proportional-nums|
  /// tabular-nums|diagonal-fractions|stacked-fractions|ordinal|slashed-zero`.
  /// Mutually-exclusive pairs (lining/oldstyle, proportional/tabular,
  /// diagonal/stacked fractions) use last-wins normalization; duplicates drop.
  final String? fontVariantNumeric;

  /// Canonical low-level OpenType features, e.g. `smcp 1, liga 0`.
  final String? fontFeatureSettings;

  /// `border-collapse: collapse | separate` (tables only).
  final String? borderCollapse;

  /// Raw `border-spacing` declaration. Preserved for layout, which applies
  /// non-zero lengths only under the separated-borders model (ignored for
  /// `border-collapse: collapse` and fallback zero when invalid/zero).
  final String? borderSpacing;
  final String? position;
  final String? insetTop, insetRight, insetBottom, insetLeft;
  final String? animationName;
  final double? animationDurationSeconds;

  /// CSS opacity: numeric [0,1] clamped at parse time; null = undeclared. Not inherited:
  /// an authored container opacity applies to the whole subtree as a group (bounded to
  /// single-item decorated/text boxes by the document/layout slice), children never
  /// receive a multiplied/own value from the parent.
  final double? opacity;

  /// Bounded page-background slice (body/chapter-cover style): package-local resolved path,
  /// `none` reset sentinel, and only canonical supported repeat/position/size values.
  /// Unsupported background syntax leaves these null (no painting, never guessed as default).
  final String? backgroundImagePath;
  final String? backgroundRepeat;
  final String? backgroundPosition;
  final String? backgroundSize;

  /// Author background painting box: border-box (default), padding-box or content-box.
  final String? backgroundClip;
  final String? backgroundOrigin;

  static const CssDecl empty = CssDecl();

  bool get isEmpty =>
      position == null &&
      insetTop == null &&
      insetRight == null &&
      insetBottom == null &&
      insetLeft == null &&
      animationName == null &&
      animationDurationSeconds == null &&
      bold == null &&
      fontWeight == null &&
      fontWeightStep == null &&
      italic == null &&
      underline == null &&
      strike == null &&
      overline == null &&
      decorationColorArgb == null &&
      textShadow == null &&
      code == null &&
      fontFamilyStack == null &&
      hidden == null &&
      pageBreakBefore == null &&
      pageBreakAfter == null &&
      orphans == null &&
      widows == null &&
      breakInsideAvoid == null &&
      align == null &&
      indentSpec == null &&
      // **必须进 `isEmpty`**：`parse` 里「声明为空就整条规则丢掉」，漏了这两项
      // 会让「只写 color 的规则」被静默吞掉（子智能体核实过的坑）。
      colorArgb == null &&
      bgArgb == null &&
      marginLeftSpec == null &&
      box == null &&
      opacity == null &&
      backgroundImagePath == null &&
      backgroundRepeat == null &&
      backgroundPosition == null &&
      backgroundSize == null &&
      backgroundClip == null &&
      backgroundOrigin == null &&
      textEmphasisStyle == null &&
      textEmphasisColorArgb == null &&
      textEmphasisPosition == null &&
      lineHeightSpec == null &&
      letterSpacingSpec == null &&
      fontSizeSpec == null &&
      wordSpacingSpec == null &&
      textDecorationStyle == null &&
      verticalAlign == null &&
      listStyleType == null &&
      textTransform == null &&
      fontKerning == null &&
      fontVariantLigatures == null &&
      fontVariantCaps == null &&
      fontVariantNumeric == null &&
      fontFeatureSettings == null &&
      borderCollapse == null &&
      borderSpacing == null;

  bool get isNotEmpty => !isEmpty;

  /// 有没有「不只是文字装饰」的那几条 —— 决定要不要给整段打标记。
  bool get affectsBlock =>
      pageBreakBefore != null ||
      pageBreakAfter != null ||
      orphans != null ||
      widows != null ||
      breakInsideAvoid != null ||
      align != null ||
      indentSpec != null ||
      // **`margin-left` 必须在这里**（用户 2026-11-27 的 CSS 实验室截图：
      // `.k-ml { margin-left: 3em }` 那一段完全没缩进）。
      //
      // `_applyBlockCss` 第一行是 `if (!decl.affectsBlock) return;` ⟹ 一条规则
      // 只写 `margin-left` 时这里为 false ⟹ 整条被跳过 ⟹ 缩进丢失。
      bgArgb != null ||
      marginLeftSpec != null ||
      // 这三条本身是「行内」性质，但**照样必须进这里**：
      // `_applyBlockCss` 第一行是 `if (!decl.affectsBlock) return;`，不进就等于
      // 「只写 word-spacing / text-decoration-style / vertical-align 的规则」
      // 整条被丢掉（子代理实测：CssDecl 解析到了，Block 仍是 null）。
      wordSpacingSpec != null ||
      textDecorationStyle != null ||
      verticalAlign != null ||
      listStyleType != null ||
      textShadow != null ||
      textTransform != null ||
      fontKerning != null ||
      fontVariantLigatures != null ||
      fontVariantCaps != null ||
      fontVariantNumeric != null ||
      fontFeatureSettings != null ||
      borderCollapse != null ||
      box != null ||
      opacity != null ||
      backgroundImagePath != null ||
      lineHeightSpec != null ||
      letterSpacingSpec != null ||
      fontSizeSpec != null;
  // 刻意**不含** wordSpacingSpec / textDecorationStyle / verticalAlign：
  // 这三条说的是「字怎么画」，不是「块怎么摆」，不该让一条只写它们的规则
  // 把整段当成块级样式重建一遍。它们跟着同一元素上那条块级声明一起落到块上。

  /// [other] 里非 null 的字段覆盖自己 —— 也就是「后者胜」。
  CssDecl overriddenBy(CssDecl other) => CssDecl(
    bold: other.bold ?? bold,
    fontWeight: other.fontWeight ?? fontWeight,
    fontWeightStep: other.fontWeightStep ?? fontWeightStep,
    italic: other.italic ?? italic,
    underline: other.underline ?? underline,
    strike: other.strike ?? strike,
    overline: other.overline ?? overline,
    decorationColorArgb: other.decorationColorArgb ?? decorationColorArgb,
    textShadow: other.textShadow ?? textShadow,
    textEmphasisStyle: other.textEmphasisStyle ?? textEmphasisStyle,
    textEmphasisColorArgb: other.textEmphasisColorArgb ?? textEmphasisColorArgb,
    textEmphasisPosition: other.textEmphasisPosition ?? textEmphasisPosition,
    code: other.code ?? code,
    fontFamilyStack: other.fontFamilyStack ?? fontFamilyStack,
    hidden: other.hidden ?? hidden,
    pageBreakBefore: other.pageBreakBefore ?? pageBreakBefore,
    pageBreakAfter: other.pageBreakAfter ?? pageBreakAfter,
    orphans: other.orphans ?? orphans,
    widows: other.widows ?? widows,
    breakInsideAvoid: other.breakInsideAvoid ?? breakInsideAvoid,
    align: other.align ?? align,
    indentSpec: other.indentSpec ?? indentSpec,
    colorArgb: other.colorArgb ?? colorArgb,
    bgArgb: other.bgArgb ?? bgArgb,
    marginLeftSpec: other.marginLeftSpec ?? marginLeftSpec,
    box: box?.overriddenBy(other.box) ?? other.box,
    opacity: other.opacity ?? opacity,
    backgroundImagePath: other.backgroundImagePath ?? backgroundImagePath,
    backgroundRepeat: other.backgroundRepeat ?? backgroundRepeat,
    backgroundPosition: other.backgroundPosition ?? backgroundPosition,
    backgroundSize: other.backgroundSize ?? backgroundSize,
    backgroundClip: other.backgroundClip ?? backgroundClip,
    backgroundOrigin: other.backgroundOrigin ?? backgroundOrigin,
    lineHeightSpec: other.lineHeightSpec ?? lineHeightSpec,
    letterSpacingSpec: other.letterSpacingSpec ?? letterSpacingSpec,
    fontSizeSpec: other.fontSizeSpec ?? fontSizeSpec,
    wordSpacingSpec: other.wordSpacingSpec ?? wordSpacingSpec,
    textDecorationStyle: other.textDecorationStyle ?? textDecorationStyle,
    verticalAlign: other.verticalAlign ?? verticalAlign,
    listStyleType: other.listStyleType ?? listStyleType,
    textTransform: other.textTransform ?? textTransform,
    position: other.position ?? position,
    insetTop: other.insetTop ?? insetTop,
    insetRight: other.insetRight ?? insetRight,
    insetBottom: other.insetBottom ?? insetBottom,
    insetLeft: other.insetLeft ?? insetLeft,
    animationName: other.animationName ?? animationName,
    animationDurationSeconds:
        other.animationDurationSeconds ?? animationDurationSeconds,
    fontKerning: other.fontKerning ?? fontKerning,
    fontVariantLigatures: other.fontVariantLigatures ?? fontVariantLigatures,
    fontVariantCaps: other.fontVariantCaps ?? fontVariantCaps,
    fontVariantNumeric: other.fontVariantNumeric ?? fontVariantNumeric,
    fontFeatureSettings: other.fontFeatureSettings ?? fontFeatureSettings,
    borderCollapse: other.borderCollapse ?? borderCollapse,
    borderSpacing: other.borderSpacing ?? borderSpacing,
  );

  @override
  String toString() =>
      'CssDecl(bold: $bold, italic: $italic, '
      'underline: $underline, strike: $strike, overline: $overline, '
      'decoColor: $decorationColorArgb, code: $code, hidden: $hidden, '
      'pageBreakBefore: $pageBreakBefore, pageBreakAfter: $pageBreakAfter, '
      'orphans: $orphans, widows: $widows, breakInsideAvoid: $breakInsideAvoid, '
      'align: $align, indentSpec: $indentSpec, '
      'color: $colorArgb, bg: $bgArgb, ws: $wordSpacingSpec, '
      'decoStyle: $textDecorationStyle, valign: $verticalAlign, '
      'listStyle: $listStyleType, textTransform: $textTransform, '
      'borderCollapse: $borderCollapse, borderSpacing: $borderSpacing, '
      'textShadow: $textShadow, '
      'fontKerning: $fontKerning, ligatures: $fontVariantLigatures, '
      'caps: $fontVariantCaps, numeric: $fontVariantNumeric, '
      'fontFeatures: $fontFeatureSettings)';
}

/// 常见 CSS 命名色（小写）。
///
/// 只收书里真会用的那一批；其余返回 null（当作作者没说）。
/// 不收全 140 个：**用不到的映射就是负债**，将来真需要再补。
const Map<String, int> _namedColors = <String, int>{
  'black': 0xFF000000,
  'white': 0xFFFFFFFF,
  'red': 0xFFFF0000,
  'green': 0xFF008000,
  'blue': 0xFF0000FF,
  'gray': 0xFF808080,
  'grey': 0xFF808080,
  'silver': 0xFFC0C0C0,
  'maroon': 0xFF800000,
  'olive': 0xFF808000,
  'lime': 0xFF00FF00,
  'aqua': 0xFF00FFFF,
  'teal': 0xFF008080,
  'navy': 0xFF000080,
  'fuchsia': 0xFFFF00FF,
  'purple': 0xFF800080,
  'orange': 0xFFFFA500,
  'yellow': 0xFFFFFF00,
  'darkgray': 0xFFA9A9A9,
  'darkgrey': 0xFFA9A9A9,
  'lightgray': 0xFFD3D3D3,
  'lightgrey': 0xFFD3D3D3,
};

/// CSS font-feature-settings: quoted four-character OpenType tags with an
/// optional on/off/integer value. Stored canonically, or null when invalid.
String? _normalizeFontFeatureSettings(String value) {
  if (value == 'normal') return 'normal';
  final List<String> canonical = <String>[];
  final RegExp item = RegExp(
    r'''^["']([!-~]{4})["'](?:\s+(on|off|[+-]?\d+))?$''',
  );
  for (final String raw in value.split(',')) {
    final RegExpMatch? m = item.firstMatch(raw.trim());
    if (m == null) return null;
    final String rawValue = m.group(2) ?? '1';
    final int? numeric = rawValue == 'on'
        ? 1
        : rawValue == 'off'
        ? 0
        : int.tryParse(rawValue);
    if (numeric == null || numeric < -32768 || numeric > 65535) return null;
    canonical.add('${m.group(1)} $numeric');
  }
  return canonical.isEmpty ? null : canonical.join(', ');
}

/// Standard `font-variant-caps` keywords (besides reset `normal`; `none` is
/// accepted as a compatibility reset alias and canonicalized to `normal`).
const Set<String> _fontVariantCapsKeywords = <String>{
  'small-caps',
  'all-small-caps',
  'petite-caps',
  'all-petite-caps',
  'unicase',
  'titling-caps',
};

String? _normalizeFontVariantCaps(String value) {
  final List<String> toks = value.trim().split(RegExp(r'\s+'));
  if (toks.length != 1) return null;
  final String t = toks.single;
  if (t == 'normal' || t == 'none') return 'normal';
  return _fontVariantCapsKeywords.contains(t) ? t : null;
}

/// Standard `font-variant-numeric` value tokens. `normal`/`none` are resets
/// only when alone. Mutually exclusive axes (figure style, spacing, fraction)
/// use CSS last-value-wins normalization; independent booleans combine.
const Set<String> _fontVariantNumericKeywords = <String>{
  'lining-nums',
  'oldstyle-nums',
  'proportional-nums',
  'tabular-nums',
  'diagonal-fractions',
  'stacked-fractions',
  'ordinal',
  'slashed-zero',
};

const Map<String, String> _fontVariantNumericExclusiveGroup = <String, String>{
  'lining-nums': 'figure',
  'oldstyle-nums': 'figure',
  'proportional-nums': 'spacing',
  'tabular-nums': 'spacing',
  'diagonal-fractions': 'fraction',
  'stacked-fractions': 'fraction',
};

String? _normalizeFontVariantNumeric(String value) {
  final List<String> toks = value.trim().split(RegExp(r'\s+'));
  if (toks.isEmpty || toks.first.isEmpty) return null;
  if (toks.length == 1 && (toks.first == 'normal' || toks.first == 'none')) {
    return 'normal';
  }
  if (toks.any((String t) => t == 'normal' || t == 'none')) return null;
  for (final String t in toks) {
    if (!_fontVariantNumericKeywords.contains(t)) return null;
  }
  final Map<String, int> lastGroupIndex = <String, int>{};
  for (int i = 0; i < toks.length; i++) {
    final String? group = _fontVariantNumericExclusiveGroup[toks[i]];
    if (group != null) lastGroupIndex[group] = i;
  }
  final List<String> canonical = <String>[];
  final Set<String> seen = <String>{};
  for (int i = 0; i < toks.length; i++) {
    final String t = toks[i];
    final String? group = _fontVariantNumericExclusiveGroup[t];
    if (group != null && lastGroupIndex[group] != i) continue;
    if (!seen.add(t)) continue;
    canonical.add(t);
  }
  return canonical.isEmpty ? null : canonical.join(' ');
}

/// Standard `font-variant-ligatures` longhand keywords. `normal`/`none` are
/// resets only when sole; other tokens may combine across axes. The longhand
/// canonical string preserves authored token order (existing behavior).
const Set<String> _fontVariantLigatureKeywords = <String>{
  'normal',
  'none',
  'common-ligatures',
  'no-common-ligatures',
  'discretionary-ligatures',
  'no-discretionary-ligatures',
  'historical-ligatures',
  'no-historical-ligatures',
  'contextual',
  'no-contextual',
};

String? _normalizeFontVariantLigatures(String value) {
  final List<String> toks = value.split(RegExp(r'\s+'));
  if (toks.isEmpty ||
      !toks.every(_fontVariantLigatureKeywords.contains) ||
      (toks.length > 1 && toks.contains('normal')) ||
      (toks.length > 1 && toks.contains('none'))) {
    return null;
  }
  return toks.join(' ');
}

/// Ligature enable/disable pairs share one exclusive axis in the shorthand.
/// Unlike the legacy longhand (which preserves all authored tokens), the
/// shorthand rejects duplicate/conflicting values on the same axis as an
/// invalid declaration; different axes may combine in any order.
const Map<String, String> _fontVariantLigatureShorthandAxis = <String, String>{
  'common-ligatures': 'common',
  'no-common-ligatures': 'common',
  'discretionary-ligatures': 'discretionary',
  'no-discretionary-ligatures': 'discretionary',
  'historical-ligatures': 'historical',
  'no-historical-ligatures': 'historical',
  'contextual': 'contextual',
  'no-contextual': 'contextual',
};

/// Full CSS `font-variant` shorthand for the axes this engine actually
/// supports: caps (at most one keyword), numeric (existing last-wins exclusive
/// normalization), ligatures (multiple different axes allowed, duplicate or
/// opposing keywords on one axis rejected). Any unsupported axis token
/// (`historical-forms`, swash, ornaments, annotation, styleset(), east-asian-*,
/// position, etc.) rejects the whole declaration, returning null so the
/// parser leaves all fields untouched (never partially applies).
///
/// A valid shorthand resets every supported subproperty: omitted axes become
/// their initial `normal` sentinel. `normal` alone resets all three to normal;
/// `none` alone is CSS-wide shorthand for ligatures `none` plus caps/numeric
/// `normal`. `normal`/`none` mixed with any other token are invalid.
({String caps, String numeric, String ligatures})?
_normalizeFontVariantShorthand(String value) {
  final List<String> toks = value.trim().split(RegExp(r'\s+'));
  if (toks.isEmpty || toks.first.isEmpty) return null;
  if (toks.length == 1 && toks.first == 'normal') {
    return (caps: 'normal', numeric: 'normal', ligatures: 'normal');
  }
  if (toks.length == 1 && toks.first == 'none') {
    return (caps: 'normal', numeric: 'normal', ligatures: 'none');
  }
  String? caps;
  final List<String> numericTokens = <String>[];
  final List<String> ligatureTokens = <String>[];
  final Set<String> ligatureAxes = <String>{};
  for (final String t in toks) {
    if (t == 'normal' || t == 'none') return null;
    if (_fontVariantCapsKeywords.contains(t)) {
      if (caps != null) return null; // caps takes at most one keyword
      caps = t;
    } else if (_fontVariantLigatureShorthandAxis.containsKey(t)) {
      if (!ligatureAxes.add(_fontVariantLigatureShorthandAxis[t]!)) {
        return null; // duplicate or conflicting enable/disable on same axis
      }
      ligatureTokens.add(t);
    } else if (_fontVariantNumericKeywords.contains(t)) {
      numericTokens.add(t);
    } else {
      return null; // unsupported/invalid axis token -> reject whole shorthand
    }
  }
  final String? numeric = numericTokens.isEmpty
      ? 'normal'
      : _normalizeFontVariantNumeric(numericTokens.join(' '));
  if (numeric == null) return null;
  return (
    caps: caps ?? 'normal',
    numeric: numeric,
    ligatures: ligatureTokens.isEmpty ? 'normal' : ligatureTokens.join(' '),
  );
}

/// Engineering limit for one `text-shadow` declaration (CSS itself has no
/// fixed count). Keeps pathological shadow lists bounded; normal multi-layer
/// effects (2..8) are accepted.
const int kMaxCssTextShadowLayers = 8;

final RegExp _shadowLengthShape = RegExp(
  r'^([+-]?(?:(?:\d+(?:\.\d*)?)|(?:\.\d+)))(px|pt|em|rem)?$',
);

String _cssShadowHex(int argb) {
  final String rgb = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
  final int a = (argb >> 24) & 0xFF;
  return a == 0xFF ? '#$rgb' : '#$rgb${a.toRadixString(16).padLeft(2, '0')}';
}

/// CSS `text-shadow`: `none` sentinel or comma-separated layers. Each layer
/// has 2 or 3 lengths (x, y, optional non-negative blur default 0) + optional
/// one color before/after/among the lengths. Missing/currentColor becomes an
/// explicit `currentColor` token (resolved against the run's real ink in the
/// painter). Length units kept canonical: px/pt/em/rem, zero normalized to
/// `0`. Invalid declaration (negative blur, nonzero unitless length, bad color,
/// missing lengths, empty layer, >8 layers) returns null so it is ignored as a
/// whole rather than partially misparsed.
String? _normalizeTextShadow(String value) {
  final String v = value.trim().toLowerCase();
  if (v.isEmpty) return null;
  if (v == 'none') return 'none';
  // Split layers on top-level commas only: rgb()/rgba() colors contain commas.
  final List<String> rawLayers = <String>[];
  int depth = 0;
  int start = 0;
  for (int i = 0; i < v.length; i++) {
    final String ch = v[i];
    if (ch == '(') {
      depth++;
    } else if (ch == ')') {
      depth--;
      if (depth < 0) return null;
    } else if (ch == ',' && depth == 0) {
      rawLayers.add(v.substring(start, i));
      start = i + 1;
    }
  }
  if (depth != 0) return null;
  rawLayers.add(v.substring(start));
  if (rawLayers.length > kMaxCssTextShadowLayers) return null;
  final List<String> outLayers = <String>[];
  final RegExp tokenRe = RegExp(r'[a-z-]+\([^)]*\)|[^\s]+');
  for (final String rawLayer in rawLayers) {
    final String layer = rawLayer.trim();
    if (layer.isEmpty) return null;
    final List<String> tokens = tokenRe
        .allMatches(layer)
        .map((RegExpMatch m) => m.group(0)!)
        .toList();
    if (tokens.isEmpty) return null;
    final List<String> lengths = <String>[];
    int? colorArgb;
    bool currentColor = false;
    for (final String tok in tokens) {
      // Anything starting like a number/sign is a length candidate; malformed
      // units/signs reject the layer rather than falling through as a color.
      final bool lengthLike = RegExp(r'^[+\-.0-9]').hasMatch(tok);
      if (lengthLike) {
        final RegExpMatch? m = _shadowLengthShape.firstMatch(tok);
        if (m == null) return null;
        final double? num = double.tryParse(m.group(1)!);
        if (num == null || !num.isFinite) return null;
        final String? unit = m.group(2);
        if (unit == null && num != 0) return null;
        if (lengths.length == 2 && num < 0)
          return null; // blur cannot be negative
        if (lengths.length >= 3) return null; // more than x,y,blur
        lengths.add(
          num == 0
              ? '0'
              : tok.startsWith('+')
              ? tok.substring(1)
              : tok,
        );
      } else {
        if (colorArgb != null || currentColor) return null; // >1 color in layer
        if (tok == 'currentcolor') {
          currentColor = true;
        } else {
          final int? c = CssSheet._parseColor(tok);
          if (c == null) return null;
          colorArgb = c;
        }
      }
    }
    if (lengths.length < 2 || lengths.length > 3) return null;
    final String blur = lengths.length == 3 ? lengths[2] : '0';
    final String color = currentColor || colorArgb == null
        ? 'currentColor'
        : _cssShadowHex(colorArgb);
    outLayers.add('${lengths[0]} ${lengths[1]} $blur $color');
  }
  return outLayers.isEmpty ? null : outLayers.join(', ');
}

String? _safeBorderImageSource(String rawUrl, String basePath) {
  final String low = rawUrl.trim().toLowerCase();
  if (low == 'none') return 'none';
  if (basePath.isEmpty) return null;
  if (low.startsWith('/') ||
      low.startsWith('\\') ||
      RegExp(r'^[a-z][a-z0-9+.-]*:').hasMatch(low))
    return null;
  return epubRelativeResourcePath(basePath, rawUrl.trim());
}

String? _canonicalBorderSlices(List<String> raw) {
  if (raw.isEmpty || raw.length > 4) return null;
  final List<String> vals = <String>[];
  for (final String t in raw) {
    if (!RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)$').hasMatch(t)) return null;
    vals.add(t.startsWith('.') ? '0$t' : t);
  }
  final String a = vals[0];
  final String b = vals.length > 1 ? vals[1] : a;
  final String c = vals.length > 2 ? vals[2] : a;
  final String d = vals.length > 3 ? vals[3] : b;
  return '$a $b $c $d';
}

({String source, String slice, String width, String repeat})?
_normalizeBorderImageShorthand(String raw, String basePath) {
  // CSS allows the slice token directly after the url() close, e.g. guide's `url("flower.png")180 180 stretch`.
  final RegExpMatch? m = RegExp(
    r'''^url\(\s*(?:"([^"]+)"|'([^']+)'|([^'"()\s]+))\s*\)\s*(.+)$''',
    caseSensitive: false,
  ).firstMatch(raw.trim());
  if (m == null) return null;
  final String? source = _safeBorderImageSource(
    m.group(1) ?? m.group(2) ?? m.group(3)!,
    basePath,
  );
  if (source == null || source == 'none') return null;
  final List<String> toks = m
      .group(4)!
      .toLowerCase()
      .replaceAll(RegExp(r'\s*/\s*'), ' / ')
      .trim()
      .split(RegExp(r'\s+'));
  final int slash = toks.indexOf('/');
  List<String> sliceToks;
  String width = '1';
  String? repeat;
  if (slash >= 0) {
    if (slash == 0 ||
        slash >= toks.length - 1 ||
        toks.where((String t) => t == '/').length != 1)
      return null;
    sliceToks = toks.sublist(0, slash);
    width = toks[slash + 1];
    if (!RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)$').hasMatch(width) ||
        double.tryParse(width)! <= 0)
      return null;
    if (slash + 2 < toks.length) {
      if (slash + 2 != toks.length - 1 || toks.last != 'stretch') return null;
      repeat = 'stretch';
    }
  } else {
    sliceToks = List<String>.of(toks);
    if (sliceToks.isNotEmpty && sliceToks.last == 'stretch') {
      repeat = 'stretch';
      sliceToks.removeLast();
    } else if (sliceToks.isNotEmpty &&
        (sliceToks.last == 'round' || sliceToks.last == 'repeat')) {
      return null; // unsupported repeat modes rejected whole, never treated as stretch
    }
  }
  final String? slice = _canonicalBorderSlices(sliceToks);
  if (slice == null) return null;
  return (
    source: source,
    slice: slice,
    width: width,
    repeat: repeat ?? 'stretch',
  );
}

/// Engineering bound for outer box-shadow layers.
const int kMaxCssBoxShadowLayers = 4;

/// CSS outer `box-shadow` (image slice): `none`, or 1..4 comma-separated layers
/// `<x> <y> [blur [spread]] [color]` in either color position. Only px/pt and bare
/// zero lengths are accepted (em/rem would need an element font-size basis this
/// slice does not carry to ImageItem); negative blur, nonzero unitless lengths,
/// multiple colors, `inset`, malformed layers or >4 layers reject the whole value.
/// Canonical layer is `<x> <y> <blur> <spread> <#rrggbb[aa]|currentColor>`.
String? _normalizeBoxShadow(String value) {
  final String v = value.trim().toLowerCase();
  if (v.isEmpty) return null;
  if (v == 'none') return 'none';
  final List<String> rawLayers = <String>[];
  int depth = 0;
  int start = 0;
  for (int i = 0; i < v.length; i++) {
    final String ch = v[i];
    if (ch == '(') {
      depth++;
    } else if (ch == ')') {
      if (--depth < 0) return null;
    } else if (ch == ',' && depth == 0) {
      rawLayers.add(v.substring(start, i));
      start = i + 1;
    }
  }
  if (depth != 0) return null;
  rawLayers.add(v.substring(start));
  if (rawLayers.length > kMaxCssBoxShadowLayers) return null;
  final RegExp lengthShape = RegExp(
    r'^([+-]?(?:(?:\d+(?:\.\d*)?)|(?:\.\d+)))(px|pt)?$',
  );
  final RegExp tokenRe = RegExp(r'[a-z-]+\([^)]*\)|[^\s]+');
  final List<String> outLayers = <String>[];
  for (final String rawLayer in rawLayers) {
    final String layer = rawLayer.trim();
    if (layer.isEmpty) return null;
    final List<String> lengths = <String>[];
    int? colorArgb;
    bool currentColor = false;
    for (final RegExpMatch m0 in tokenRe.allMatches(layer)) {
      final String tok = m0.group(0)!;
      if (tok == 'inset') return null; // inner shadows not in this slice; reject whole declaration.
      if (RegExp(r'^[+\-.0-9]').hasMatch(tok)) {
        final RegExpMatch? m = lengthShape.firstMatch(tok);
        if (m == null) return null;
        final double? n = double.tryParse(m.group(1)!);
        if (n == null || !n.isFinite) return null;
        final String? unit = m.group(2);
        if (unit == null && n != 0) return null;
        if (lengths.length >= 4) return null;
        if (lengths.length == 2 && n < 0)
          return null; // blur is third length; spread may be negative.
        lengths.add(
          n == 0
              ? '0'
              : tok.startsWith('+')
              ? tok.substring(1)
              : tok,
        );
      } else {
        if (colorArgb != null || currentColor) return null;
        if (tok == 'currentcolor') {
          currentColor = true;
        } else {
          final int? c = CssSheet._parseColor(tok);
          if (c == null) return null;
          colorArgb = c;
        }
      }
    }
    if (lengths.length < 2 || lengths.length > 4) return null;
    if (lengths.length >= 3) {
      final RegExpMatch? bm = lengthShape.firstMatch(lengths[2]);
      final double? b = double.tryParse(bm!.group(1)!);
      if (b == null || b < 0) return null;
    }
    final String blur = lengths.length >= 3 ? lengths[2] : '0';
    final String spread = lengths.length == 4 ? lengths[3] : '0';
    final String color = currentColor || colorArgb == null
        ? 'currentColor'
        : _cssShadowHex(colorArgb);
    outLayers.add('${lengths[0]} ${lengths[1]} $blur $spread $color');
  }
  return outLayers.isEmpty ? null : outLayers.join(', ');
}

/// `vertical-align` 认的关键字。长度 / 百分比走正则，不在这里。
const Set<String> _verticalAlignKeywords = <String>{
  'super',
  'sub',
  'baseline',
  'middle',
  'text-top',
  'text-bottom',
};

/// `list-style-type` keywords we can render, mapped to one canonical spelling.
/// `lower-latin` / `upper-latin` are CSS aliases of the alpha counters.
const Map<String, String> _listStyleTypes = <String, String>{
  'disc': 'disc',
  'circle': 'circle',
  'square': 'square',
  'none': 'none',
  'decimal': 'decimal',
  'decimal-leading-zero': 'decimal-leading-zero',
  'lower-roman': 'lower-roman',
  'upper-roman': 'upper-roman',
  'lower-alpha': 'lower-alpha',
  'upper-alpha': 'upper-alpha',
  'lower-latin': 'lower-alpha',
  'upper-latin': 'upper-alpha',
  'lower-greek': 'lower-greek',
};

/// 文字装饰的样式词（`text-decoration-style` 与 `text-decoration` 简写共用）。
const Set<String> _decorationStyles = <String>{
  'solid',
  'double',
  'dotted',
  'dashed',
  'wavy',
};

/// 解析好的样式表。对着元素问「这条元素身上攒出来什么」。
class CssSheet {
  const CssSheet._(
    this._rules,
    this._byTag, [
    this.faces = const <EpubFontFace>[],
    this.rotationKeyframes = const <String, CssRotationTimeline>{},
  ]);

  final Map<String, CssRotationTimeline> rotationKeyframes;

  final List<_CssRule> _rules;

  /// 本组样式里的 `@font-face`（按出现顺序；来源路径已相对声明它的 CSS 归一化）。
  final List<EpubFontFace> faces;

  /// 右端复合选择器的标签 → 规则。查一条元素时只需要看「它自己的标签」
  /// 和「没写标签的那堆」，不必逐条扫全表。
  ///
  /// 没有这个索引的话，一本 200 条规则 × 一章 5000 个元素的书会跑出
  /// 上百万次选择器匹配，光是打开一章就要几十毫秒。
  final Map<String, List<_CssRule>> _byTag;

  static const CssSheet empty = CssSheet._(
    <_CssRule>[],
    <String, List<_CssRule>>{},
  );

  /// 从整篇文档里收集样式：`<style>` 的内容，加上（如果给了 [readText]）
  /// `<link rel="stylesheet">` 指向的那些文件。
  ///
  /// [resolvePath] 把 href 解成 zip 内路径；[readText] 按路径读文本。
  static CssSheet fromDocument(
    dom.Document doc, {
    required String Function(String href) resolvePath,
    String? Function(String path)? readText,
    String basePath = '',
  }) {
    // 每段样式自带来源路径：外链样式表的 url() 相对 .css 自己，<style> 相对章节。
    final chunks = <({String css, String base})>[];
    for (final style in doc.querySelectorAll('style')) {
      final css = style.text;
      if (css.trim().isNotEmpty) chunks.add((css: css, base: basePath));
    }
    if (readText != null) {
      for (final link in doc.querySelectorAll('link')) {
        final rel = (link.attributes['rel'] ?? '').toLowerCase();
        if (!rel.split(RegExp(r'\s+')).contains('stylesheet')) continue;
        final href = link.attributes['href'];
        if (href == null || href.trim().isEmpty) continue;
        final String path = resolvePath(href.trim());
        final text = readText(path);
        if (text != null && text.trim().isNotEmpty) {
          chunks.add((css: text, base: path));
        }
      }
    }
    if (chunks.isEmpty) return empty;
    final rules = <_CssRule>[];
    final faces = <EpubFontFace>[];
    final rotations = <String, CssRotationTimeline>{};
    for (final chunk in chunks) {
      final parsed = _parseInto(rules, chunk.css, chunk.base);
      faces.addAll(parsed);
      rotations.addAll(parseCssRotationKeyframes(chunk.css));
    }
    if (rules.isEmpty && faces.isEmpty && rotations.isEmpty) return empty;
    final byTag = <String, List<_CssRule>>{};
    for (final r in rules) {
      byTag.putIfAbsent(r.selector.rightmostTag, () => <_CssRule>[]).add(r);
    }
    return CssSheet._(rules, byTag, faces, rotations);
  }

  /// 解析一段 CSS 文本。[basePath] 是这段 CSS 自己的包内路径（决定 @font-face url 相对谁）。
  static CssSheet parse(String css, {String basePath = ''}) {
    final rules = <_CssRule>[];
    final faces = _parseInto(rules, css, basePath);
    final byTag = <String, List<_CssRule>>{};
    for (final r in rules) {
      byTag.putIfAbsent(r.selector.rightmostTag, () => <_CssRule>[]).add(r);
    }
    final rotations = parseCssRotationKeyframes(css);
    return CssSheet._(rules, byTag, faces, rotations);
  }

  static List<EpubFontFace> _parseInto(
    List<_CssRule> rules,
    String css,
    String basePath,
  ) {
    // 注释先摘掉 —— 不摘的话 `/* p { } */` 这种会把规则切坏。
    final src = css.replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '');
    final faces = parseEpubFontFaces(css, basePath: basePath);

    var i = 0;
    while (i < src.length) {
      final open = src.indexOf('{', i);
      if (open < 0) break;
      final head = src.substring(i, open).trim();

      if (head.startsWith('@')) {
        // at-rule：`@import …;` 没有块，`@media`/`@font-face`/`@page` 有块。
        final semi = src.indexOf(';', i);
        if (semi >= 0 && semi < open) {
          i = semi + 1;
          continue;
        }
        // Skip the whole balanced at-rule block. @keyframes contains one brace
        // pair per step; stopping at the first `}` used to leave its closing
        // brace glued to the following rule selector and drop that rule.
        int depth = 1, k = open + 1;
        while (k < src.length && depth > 0) {
          if (src.codeUnitAt(k) == 0x7b) depth++;
          if (src.codeUnitAt(k) == 0x7d) depth--;
          k++;
        }
        i = depth == 0 ? k : src.length;
        continue;
      }

      final close = src.indexOf('}', open);
      if (close < 0) break;
      final decl = parseInline(
        src.substring(open + 1, close),
        basePath: basePath,
      );
      if (decl.isNotEmpty) {
        for (final raw in head.split(',')) {
          final selector = _Selector.parse(raw.trim());
          if (selector != null) rules.add(_CssRule(selector, decl));
        }
      }
      i = close + 1;
    }
    return faces;
  }

  /// 解析一条 `style="…"` 属性（或一段声明列表）。语义与块里的声明完全一样。
  static CssDecl parseInline(String declarations, {String basePath = ''}) {
    bool? bold, italic, underline, strike, code, hidden, pageBreakBefore;
    List<String>? fontFamilyStack;
    int? fontWeight;
    int? fontWeightStep;
    bool? pageBreakAfter;
    int? orphans;
    int? widows;
    bool? breakInsideAvoid;
    String? align;
    String? indentSpec;
    int? colorArgb;
    int? bgArgb;
    String? marginLeftSpec;
    CssBox? box;
    String? lineHeightSpec;
    String? letterSpacingSpec;
    String? fontSizeSpec;
    String? wordSpacingSpec;
    String? textDecorationStyle;
    int? decorationColorArgb;
    bool? overline;
    String? verticalAlign;
    String? listStyleType;
    String? textTransform;
    String? textShadow;
    String? textEmphasisStyle;
    int? textEmphasisColorArgb;
    String? textEmphasisPosition;
    double? opacity;
    String? backgroundImagePath;
    String? backgroundRepeat;
    String? backgroundPosition;
    String? backgroundSize;
    String? backgroundClip;
    String? backgroundOrigin;
    String? fontKerning;
    String? fontVariantLigatures;
    String? fontVariantCaps;
    String? fontVariantNumeric;
    String? fontFeatureSettings;
    String? borderCollapse;
    String? borderSpacing;
    String? position;
    String? insetTop, insetRight, insetBottom, insetLeft;
    String? animationName;
    double? animationDurationSeconds;

    for (final part in declarations.split(';')) {
      final colon = part.indexOf(':');
      if (colon < 0) continue;
      final prop = part.substring(0, colon).trim().toLowerCase();
      var rawValue = part.substring(colon + 1).trim();
      if (rawValue.isEmpty) continue;
      if (rawValue.toLowerCase().endsWith('!important')) {
        rawValue = rawValue
            .substring(0, rawValue.length - '!important'.length)
            .trim();
      }
      var value = rawValue.toLowerCase();

      final RegExpMatch? sideProp = RegExp(
        r'^border-(top|right|bottom|left)-(width|style|color)$',
      ).firstMatch(prop);
      if (sideProp != null) {
        CssBorderSide? part;
        if (sideProp.group(2) == 'width' && _isBorderWidth(value)) {
          part = CssBorderSide(width: value);
        } else if (sideProp.group(2) == 'style' && _isBorderStyle(value)) {
          part = CssBorderSide(style: value);
        } else if (sideProp.group(2) == 'color') {
          final int? c = _parseColor(value);
          if (c != null) part = CssBorderSide(colorArgb: c);
        }
        if (part != null) {
          box = _withBorderSide(
            box ?? const CssBox(),
            sideProp.group(1)!,
            part,
          );
        }
        continue;
      }

      switch (prop) {
        case 'color':
          // 认不出就保持 null（不覆盖上层）—— 书里的 CSS 很脏，绝不抛。
          colorArgb = _parseColor(value) ?? colorArgb;

        case 'background-color':
          bgArgb = _parseColor(value) ?? bgArgb;

        case 'background':
          final ({
            int? argb,
            String image,
            String repeat,
            String position,
            String size,
            String origin,
            String clip,
          })?
          sc = _normalizeBackgroundShorthand(rawValue, basePath);
          if (sc != null) {
            bgArgb = sc.argb ?? bgArgb;
            backgroundImagePath = sc.image;
            backgroundRepeat = sc.repeat;
            backgroundPosition = sc.position;
            backgroundSize = sc.size;
            backgroundOrigin = sc.origin;
            backgroundClip = sc.clip;
          } else {
            // Malformed/unsupported shorthand: retain the legacy safe color
            // extraction; never partially apply an image/position list.
            int? bg = _parseColor(value);
            if (bg == null) {
              for (final String tok in value.split(RegExp(r'\s+'))) {
                if (tok.startsWith('url(')) continue;
                bg = _parseColor(tok);
                if (bg != null) break;
              }
            }
            bgArgb = bg ?? bgArgb;
          }

        case 'line-height':
          // Unitless number/em/%/px/pt; keep explicit `normal` as a reset
          // sentinel so a child can cancel an inherited authored line-height.
          // Invalid/non-positive declarations are ignored (do not override).
          if (value == 'normal') {
            lineHeightSpec = 'normal';
          } else if (RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)(?:em|px|pt|%)?$')
              .hasMatch(value)) {
            final double? n = double.tryParse(
              value.replaceAll(RegExp(r'[a-z%]+$'), ''),
            );
            if (n != null && n.isFinite && n > 0) lineHeightSpec = value;
          }

        case 'letter-spacing':
          // Keep explicit `normal`/zero as a reset. Omitting them let an
          // inherited or outer rule keep adding spacing to this child.
          if (value == 'normal' ||
              _isZeroLength(value) ||
              RegExp(r'^-?[\d.]+(em|px|pt|%)$').hasMatch(value)) {
            letterSpacingSpec = value;
          }

        case 'font-size':
          // 收 `em` / `%` / `px` / `pt`。不收关键字（smaller/larger 要父级链，
          // 我们没有；宁可不动也不猜）。
          if (!value.contains('smaller') &&
              !value.contains('larger') &&
              (value.endsWith('em') ||
                  value.endsWith('%') ||
                  value.endsWith('px') ||
                  value.endsWith('pt'))) {
            fontSizeSpec = value;
          }

        case 'margin-top':
        case 'margin-right':
        case 'margin-bottom':
        case 'padding-top':
        case 'padding-right':
        case 'padding-bottom':
          // 零值也必须保留：作者写 `margin: 0` / `margin-top: 0` 是明确覆盖
          // UA/阅读器的默认段距，不能和「没声明」混成一个 null。
          box = (box ?? const CssBox()).overriddenBy(
            CssBox(
              marginTop: prop == 'margin-top' ? value : null,
              marginRight: prop == 'margin-right' ? value : null,
              marginBottom: prop == 'margin-bottom' ? value : null,
              paddingTop: prop == 'padding-top' ? value : null,
              paddingRight: prop == 'padding-right' ? value : null,
              paddingBottom: prop == 'padding-bottom' ? value : null,
            ),
          );

        case 'border':
          box = (box ?? const CssBox()).overriddenBy(
            _borderBoxFromShorthand(value, _parseColor),
          );

        case 'outline':
          box = (box ?? const CssBox()).overriddenBy(
            CssBox(outline: _borderSideFromShorthand(value, _parseColor)),
          );

        case 'outline-width':
          if (_isBorderWidth(value)) {
            final CssBorderSide side = (box?.outline ?? const CssBorderSide())
                .overriddenBy(CssBorderSide(width: value));
            box = (box ?? const CssBox()).overriddenBy(CssBox(outline: side));
          }

        case 'outline-style':
          if (_isBorderStyle(value)) {
            final CssBorderSide side = (box?.outline ?? const CssBorderSide())
                .overriddenBy(CssBorderSide(style: value));
            box = (box ?? const CssBox()).overriddenBy(CssBox(outline: side));
          }

        case 'outline-color':
          final int? oc = _parseColor(value);
          if (oc != null) {
            final CssBorderSide side = (box?.outline ?? const CssBorderSide())
                .overriddenBy(CssBorderSide(colorArgb: oc));
            box = (box ?? const CssBox()).overriddenBy(CssBox(outline: side));
          }

        case 'outline-offset':
          if (RegExp(r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:px|pt|em|rem)$')
              .hasMatch(value)) {
            box = (box ?? const CssBox()).overriddenBy(
              CssBox(outlineOffset: value),
            );
          }

        case 'border-top':
        case 'border-right':
        case 'border-bottom':
        case 'border-left':
          final CssBorderSide side = _borderSideFromShorthand(
            value,
            _parseColor,
          );
          box = _withBorderSide(
            box ?? const CssBox(),
            prop.substring('border-'.length),
            side,
          );

        case 'border-width':
        case 'border-style':
        case 'border-color':
          final List<String> raw = value
              .split(RegExp(r'\s+'))
              .where((String s) => s.isNotEmpty)
              .toList();
          if (raw.isEmpty || raw.length > 4) break;
          final List<String> sides = raw.length == 1
              ? <String>[raw[0], raw[0], raw[0], raw[0]]
              : raw.length == 2
              ? <String>[raw[0], raw[1], raw[0], raw[1]]
              : raw.length == 3
              ? <String>[raw[0], raw[1], raw[2], raw[1]]
              : raw;
          const List<String> names = <String>['top', 'right', 'bottom', 'left'];
          for (int i = 0; i < 4; i++) {
            CssBorderSide? part;
            if (prop == 'border-width' && _isBorderWidth(sides[i])) {
              part = CssBorderSide(width: sides[i]);
            } else if (prop == 'border-style' && _isBorderStyle(sides[i])) {
              part = CssBorderSide(style: sides[i]);
            } else if (prop == 'border-color') {
              final int? c = _parseColor(sides[i]);
              if (c != null) part = CssBorderSide(colorArgb: c);
            }
            if (part != null)
              box = _withBorderSide(box ?? const CssBox(), names[i], part);
          }

        case 'border-radius':
          final List<String>? rs = _normalizeBorderRadiusShorthand(rawValue);
          if (rs != null) {
            box = (box ?? const CssBox()).overriddenBy(
              CssBox(
                borderRadius: _isZeroLength(value) ? null : value,
                borderTopLeftRadius: rs[0],
                borderTopRightRadius: rs[1],
                borderBottomRightRadius: rs[2],
                borderBottomLeftRadius: rs[3],
              ),
            );
          }

        case 'border-top-left-radius':
        case 'border-top-right-radius':
        case 'border-bottom-right-radius':
        case 'border-bottom-left-radius':
          final String? r = _normalizeCornerRadius(rawValue);
          if (r != null) {
            box = (box ?? const CssBox()).overriddenBy(
              CssBox(
                borderTopLeftRadius: prop == 'border-top-left-radius'
                    ? r
                    : null,
                borderTopRightRadius: prop == 'border-top-right-radius'
                    ? r
                    : null,
                borderBottomRightRadius: prop == 'border-bottom-right-radius'
                    ? r
                    : null,
                borderBottomLeftRadius: prop == 'border-bottom-left-radius'
                    ? r
                    : null,
              ),
            );
          }

        case 'width':
        case 'height':
        case 'max-width':
          // Lengths incl. percentages (resolved by layout against container).
          if (RegExp(r'^[\d.]+(px|pt|em|rem|%)$').hasMatch(value)) {
            box = (box ?? const CssBox()).overriddenBy(
              CssBox(
                width: prop == 'width' ? value : null,
                height: prop == 'height' ? value : null,
                maxWidth: prop == 'max-width' ? value : null,
              ),
            );
          }

        case 'margin-left':
          // 整段左缩进。零值等于没说（书里 `margin-left: 0` 很常见，要能清掉
          // 上层继承的缩进）。
          marginLeftSpec = _isZeroLength(value) ? null : value;
          box = (box ?? const CssBox()).overriddenBy(CssBox(marginLeft: value));

        case 'padding-left':
          // 段落继续复用历史左缩进路径；同时保留原始四边 padding 供表格盒用。
          marginLeftSpec = _isZeroLength(value) ? null : value;
          box = (box ?? const CssBox()).overriddenBy(
            CssBox(paddingLeft: value),
          );

        case 'margin':
        case 'padding':
          // 简写取**左**值：`10px`（全部）/ `10px 20px`（上下 左右）/
          // `10px 20px 10px`（上 左右 下）/ `10px 20px 10px 30px`（上 右 下 左）。
          final String? leftVal = _leftOfShorthand(value);
          if (leftVal != null) {
            marginLeftSpec = _isZeroLength(leftVal) ? null : leftVal;
          }
          // 其余三边进 CssBox（上/右/下）；左边仍走 marginLeftSpec（历史路径）。
          final List<String>? sides = _sidesOfShorthand(
            value,
            allowAuto: prop == 'margin',
          );
          if (sides != null) {
            final bool isPad = prop == 'padding';
            box = (box ?? const CssBox()).overriddenBy(
              CssBox(
                marginTop: isPad ? null : sides[0],
                marginRight: isPad ? null : sides[1],
                marginBottom: isPad ? null : sides[2],
                marginLeft: isPad ? null : sides[3],
                paddingTop: isPad ? sides[0] : null,
                paddingRight: isPad ? sides[1] : null,
                paddingBottom: isPad ? sides[2] : null,
                paddingLeft: isPad ? sides[3] : null,
              ),
            );
          }

        case 'font-weight':
          final n = int.tryParse(value);
          if (n != null) {
            final int w = n.clamp(1, 1000);
            fontWeight = w;
            fontWeightStep = null;
            bold = w >= 600;
          } else if (value == 'bold') {
            bold = true;
            fontWeight = 700;
            fontWeightStep = null;
          } else if (value == 'bolder') {
            bold = true;
            fontWeight = null;
            fontWeightStep = 1;
          } else if (value == 'normal') {
            bold = false;
            fontWeight = 400;
            fontWeightStep = null;
          } else if (value == 'lighter') {
            bold = false;
            fontWeight = null;
            fontWeightStep = -1;
          }

        case 'font-style':
          if (value.startsWith('italic') || value.startsWith('oblique')) {
            italic = true;
          } else if (value == 'normal') {
            italic = false;
          }

        case 'text-decoration':
        case 'text-decoration-line':
          // 简写里可能夹着样式词：`underline dotted red` / `line-through wavy`。
          textDecorationStyle =
              _decorationStyleOf(value) ?? textDecorationStyle;
          if (prop == 'text-decoration') {
            for (final String tok in value.split(RegExp(r'\s+'))) {
              final int? dc = _parseColor(tok);
              if (dc != null) decorationColorArgb = dc;
            }
          }
          if (value.contains('none')) {
            underline = false;
            strike = false;
            overline = false;
          } else {
            if (value.contains('underline')) underline = true;
            if (value.contains('line-through')) strike = true;
            if (value.contains('overline')) overline = true;
          }

        case 'text-decoration-style':
          textDecorationStyle =
              _decorationStyleOf(value) ?? textDecorationStyle;

        case 'text-decoration-color':
          decorationColorArgb = _parseColor(value) ?? decorationColorArgb;

        case 'word-spacing':
          // `normal` and zero are explicit resets, not "unspecified": a child
          // with more specific spelling rules can turn off inherited spacing.
          if (value == 'normal' ||
              _isZeroLength(value) ||
              RegExp(r'^-?[\d.]+(em|px|pt|rem|%)$').hasMatch(value)) {
            wordSpacingSpec = value;
          }

        case 'vertical-align':
          if (_verticalAlignKeywords.contains(value)) {
            verticalAlign = value;
          } else if (RegExp(r'^-?[\d.]+(em|px|pt|rem|%)$').hasMatch(value)) {
            // 长度 / 百分比原样存着：换算成上移多少点要看字号与行高。
            verticalAlign = value;
          }

        case 'list-style-type':
          listStyleType = _listStyleTypes[value] ?? listStyleType;

        case 'list-style':
          for (final String tok in value.split(RegExp(r'\s+'))) {
            final String? type = _listStyleTypes[tok];
            if (type != null) {
              listStyleType = type;
              break;
            }
          }

        case 'text-transform':
          if (value == 'uppercase' ||
              value == 'lowercase' ||
              value == 'capitalize' ||
              value == 'full-width' ||
              value == 'none') {
            textTransform = value;
          }

        case 'text-shadow':
          final String? canonical = _normalizeTextShadow(value);
          if (canonical != null) textShadow = canonical;

        case 'text-emphasis-style':
        case '-webkit-text-emphasis-style':
          final String? es = _normalizeTextEmphasisStyle(rawValue);
          if (es != null) textEmphasisStyle = es;

        case '-webkit-text-emphasis':
          final String low = rawValue
              .toLowerCase()
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
          final String? es = _normalizeTextEmphasisStyle(
            low.contains(' ')
                ? low
                : '${low.startsWith('open') ? 'open' : 'filled'} $low',
          );
          if (es != null) textEmphasisStyle = es;

        case 'text-emphasis-color':
        case '-webkit-text-emphasis-color':
          final int? ec = _parseColor(value);
          if (ec != null) textEmphasisColorArgb = ec;

        case 'text-emphasis-position':
        case '-webkit-text-emphasis-position':
          if (value == 'under' || value == 'over') textEmphasisPosition = value;

        case 'box-shadow':
          final String? canonical = _normalizeBoxShadow(value);
          if (canonical != null) {
            box = (box ?? const CssBox()).overriddenBy(
              CssBox(boxShadow: canonical),
            );
          }

        case 'border-image':
          final ({String source, String slice, String width, String repeat})?
          bi = value == 'none'
              ? null
              : _normalizeBorderImageShorthand(rawValue, basePath);
          if (value == 'none') {
            box = (box ?? const CssBox()).overriddenBy(
              const CssBox(borderImageSource: 'none'),
            );
          } else if (bi != null) {
            box = (box ?? const CssBox()).overriddenBy(
              CssBox(
                borderImageSource: bi.source,
                borderImageSlice: bi.slice,
                borderImageWidth: bi.width,
                borderImageRepeat: bi.repeat,
              ),
            );
          }

        case 'border-image-source':
          if (value == 'none') {
            box = (box ?? const CssBox()).overriddenBy(
              const CssBox(borderImageSource: 'none'),
            );
          } else {
            final RegExpMatch? um = RegExp(
              r'''^url\(\s*(?:"([^"]+)"|'([^']+)'|([^'"()\s]+))\s*\)$''',
              caseSensitive: false,
            ).firstMatch(rawValue);
            final String? src = um == null
                ? null
                : _safeBorderImageSource(
                    um.group(1) ?? um.group(2) ?? um.group(3)!,
                    basePath,
                  );
            if (src != null && src != 'none')
              box = (box ?? const CssBox()).overriddenBy(
                CssBox(borderImageSource: src),
              );
          }

        case 'border-image-slice':
          final String? sl = _canonicalBorderSlices(
            value.split(RegExp(r'\s+')),
          );
          if (sl != null)
            box = (box ?? const CssBox()).overriddenBy(
              CssBox(borderImageSlice: sl),
            );

        case 'border-image-width':
          if (RegExp(r'^(?:\d+(?:\.\d+)?|\.\d+)$').hasMatch(value) &&
              double.tryParse(value)! > 0) {
            box = (box ?? const CssBox()).overriddenBy(
              CssBox(borderImageWidth: value),
            );
          }

        case 'border-image-repeat':
          if (value == 'stretch')
            box = (box ?? const CssBox()).overriddenBy(
              const CssBox(borderImageRepeat: 'stretch'),
            );

        case 'background-image':
          if (value == 'none') {
            backgroundImagePath = 'none';
          } else {
            final String? multi = _normalizeBackgroundImageList(
              rawValue,
              basePath,
            );
            if (multi != null) {
              backgroundImagePath = multi;
            } else {
              final String? gradient =
                  _normalizeLinearGradient(rawValue) ??
                  _normalizeRadialGradient(rawValue);
              if (gradient != null) {
                backgroundImagePath = gradient;
              } else {
                final String? resolved = _normalizeBackgroundUrl(
                  rawValue,
                  basePath,
                );
                if (resolved != null) backgroundImagePath = resolved;
              }
            }
          }

        case 'background-repeat':
          final String? rep = _normalizeBackgroundPropertyList(
            rawValue,
            _normalizeBackgroundRepeat,
          );
          if (rep != null) backgroundRepeat = rep;

        case 'background-clip':
          final String? clips = _normalizeBackgroundPropertyList(
            rawValue,
            (String s) =>
                const <String>{
                  'border-box',
                  'padding-box',
                  'content-box',
                }.contains(s.toLowerCase())
                ? s.toLowerCase()
                : null,
          );
          if (clips != null) backgroundClip = clips;

        case 'background-origin':
          final String? origins = _normalizeBackgroundPropertyList(
            rawValue,
            (String s) =>
                const <String>{
                  'border-box',
                  'padding-box',
                  'content-box',
                }.contains(s.toLowerCase())
                ? s.toLowerCase()
                : null,
          );
          if (origins != null) backgroundOrigin = origins;

        case 'background-position':
          final String? pos = _normalizeBackgroundPropertyList(
            rawValue,
            _normalizeBackgroundPosition,
          );
          if (pos != null) backgroundPosition = pos;

        case 'background-size':
          final String? sz = _normalizeBackgroundPropertyList(
            rawValue,
            _normalizeBackgroundSize,
          );
          if (sz != null) backgroundSize = sz;

        case 'position':
          if (const <String>{'relative', 'absolute'}.contains(value)) {
            position = value;
          }

        case 'top':
        case 'right':
        case 'bottom':
        case 'left':
          if (RegExp(r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:px|pt|em|rem|%)$')
              .hasMatch(value)) {
            if (prop == 'top') insetTop = value;
            if (prop == 'right') insetRight = value;
            if (prop == 'bottom') insetBottom = value;
            if (prop == 'left') insetLeft = value;
          } else if (value == 'auto') {
            if (prop == 'top') insetTop = value;
            if (prop == 'right') insetRight = value;
            if (prop == 'bottom') insetBottom = value;
            if (prop == 'left') insetLeft = value;
          }

        case 'animation-name':
          if (RegExp(r'^[a-z_-][a-z0-9_-]*$').hasMatch(value)) {
            animationName = value == 'none' ? null : value;
          }

        case 'animation-duration':
          final RegExpMatch? dm = RegExp(r'^(\d+(?:\.\d+)?)(s|ms)$')
              .firstMatch(value);
          if (dm != null) {
            final double n = double.parse(dm.group(1)!);
            animationDurationSeconds = dm.group(2) == 'ms' ? n / 1000 : n;
          }

        case 'opacity':
          // CSS number (`.5`, `0.5`, `1`, `1.2`); out-of-range valid numbers clamp to [0,1].
          // Percentages and malformed/non-finite tokens are ignored, preserving any earlier value.
          if (RegExp(r'^[+-]?(?:(?:\d+(?:\.\d*)?)|(?:\.\d+))$')
              .hasMatch(value)) {
            final double? n = double.tryParse(value);
            if (n != null && n.isFinite) opacity = n.clamp(0.0, 1.0).toDouble();
          }

        case 'font-kerning':
          if (value == 'auto' || value == 'normal' || value == 'none') {
            fontKerning = value;
          }

        case 'font-variant-ligatures':
          final String? ligatures = _normalizeFontVariantLigatures(value);
          if (ligatures != null) fontVariantLigatures = ligatures;

        case 'font-variant-caps':
          final String? caps = _normalizeFontVariantCaps(value);
          if (caps != null) fontVariantCaps = caps;

        case 'font-variant-numeric':
          final String? numeric = _normalizeFontVariantNumeric(value);
          if (numeric != null) fontVariantNumeric = numeric;

        case 'font-variant':
          // Standards-shaped shorthand over supported axes only. A valid
          // shorthand sets all three supported subproperties (omitted axes to
          // their normal reset sentinels); unsupported/mixed normal/none/
          // conflicts reject the entire declaration leaving every field as-is.
          final ({String caps, String numeric, String ligatures})? shorthand =
              _normalizeFontVariantShorthand(value);
          if (shorthand != null) {
            fontVariantCaps = shorthand.caps;
            fontVariantNumeric = shorthand.numeric;
            fontVariantLigatures = shorthand.ligatures;
          }

        case 'font-feature-settings':
          final String? canonical = _normalizeFontFeatureSettings(value);
          if (canonical != null) fontFeatureSettings = canonical;

        case 'border-collapse':
          if (value == 'collapse' || value == 'separate') {
            borderCollapse = value;
          }

        case 'border-spacing':
          if (RegExp(r'^[0-9.]+(?:px|pt|em|rem)?\s+[0-9.]+(?:px|pt|em|rem)?$')
                  .hasMatch(value) ||
              RegExp(r'^[0-9.]+(?:px|pt|em|rem)?$').hasMatch(value)) {
            borderSpacing = value;
          }

        case 'font-family':
          // 旧语义保留：monospace/courier/consolas 仍标 code（走原等宽/代码路径）。
          if (value.contains('monospace') ||
              value.contains('courier') ||
              value.contains('consol')) {
            code = true;
          }
          // 作者字体栈原样记下（继承），运行时只认已嵌入注册的字面。
          final List<String>? stack = parseFontFamilyStack(value);
          if (stack != null) fontFamilyStack = stack;

        case 'display':
          if (value == 'none') hidden = true;

        // `break-*` 是新语法，`page-break-*` 是兼容旧名。before 与 after 的
        // 落点相反，必须分别存到各自的块；尤其 after 写在章首块时也必须生效。
        case 'break-before':
        case 'page-break-before':
        case 'break-after':
        case 'page-break-after':
          final bool isAfter =
              prop == 'break-after' || prop == 'page-break-after';
          if (value == 'always' ||
              value == 'page' ||
              value == 'left' ||
              value == 'right' ||
              value == 'recto' ||
              value == 'verso') {
            if (isAfter) {
              pageBreakAfter = true;
            } else {
              pageBreakBefore = true;
            }
          } else if (value == 'auto' ||
              value == 'avoid' ||
              value == 'avoid-page' ||
              value == 'avoid-column') {
            if (isAfter) {
              pageBreakAfter = false;
            } else {
              pageBreakBefore = false;
            }
          }

        case 'orphans':
        case 'widows':
          final int? n = int.tryParse(value);
          if (n != null && n >= 1) {
            if (prop == 'orphans') {
              orphans = n;
            } else {
              widows = n;
            }
          }

        case 'break-inside':
        case 'page-break-inside':
          if (value == 'avoid' ||
              value == 'avoid-page' ||
              value == 'avoid-column' ||
              value == 'avoid-region') {
            breakInsideAvoid = true;
          } else if (value == 'auto') {
            breakInsideAvoid = false;
          }

        case 'text-align':
          // `start` / `end` are direction-relative; horizontal LTR maps them.
          // `text-align-last` is a distinct property: without last-line
          // layout support it must not overwrite ordinary text-align.
          switch (value) {
            case 'center':
              align = 'center';
            case 'right':
            case 'end':
              align = 'right';
            case 'left':
            case 'start':
              align = 'left';
            case 'justify':
              align = 'justify';
          }

        case 'text-indent':
          // `text-indent: 0` 是「明确不要缩进」—— 它要能压掉中文默认的首行缩进，
          // 所以不能当「没说」丢掉。
          indentSpec = _isZeroLength(value) ? '0' : value;
      }
    }

    return CssDecl(
      bold: bold,
      fontWeight: fontWeight,
      fontWeightStep: fontWeightStep,
      italic: italic,
      underline: underline,
      strike: strike,
      overline: overline,
      decorationColorArgb: decorationColorArgb,
      textShadow: textShadow,
      textEmphasisStyle: textEmphasisStyle,
      textEmphasisColorArgb: textEmphasisColorArgb,
      textEmphasisPosition: textEmphasisPosition,
      code: code,
      fontFamilyStack: fontFamilyStack,
      hidden: hidden,
      pageBreakBefore: pageBreakBefore,
      pageBreakAfter: pageBreakAfter,
      orphans: orphans,
      widows: widows,
      breakInsideAvoid: breakInsideAvoid,
      align: align,
      indentSpec: indentSpec,
      colorArgb: colorArgb,
      bgArgb: bgArgb,
      marginLeftSpec: marginLeftSpec,
      box: box,
      opacity: opacity,
      backgroundImagePath: backgroundImagePath,
      backgroundRepeat: backgroundRepeat,
      backgroundPosition: backgroundPosition,
      backgroundSize: backgroundSize,
      backgroundClip: backgroundClip,
      backgroundOrigin: backgroundOrigin,
      lineHeightSpec: lineHeightSpec,
      letterSpacingSpec: letterSpacingSpec,
      fontSizeSpec: fontSizeSpec,
      wordSpacingSpec: wordSpacingSpec,
      textDecorationStyle: textDecorationStyle,
      verticalAlign: verticalAlign,
      listStyleType: listStyleType,
      textTransform: textTransform,
      fontKerning: fontKerning,
      fontVariantLigatures: fontVariantLigatures,
      fontVariantCaps: fontVariantCaps,
      fontVariantNumeric: fontVariantNumeric,
      fontFeatureSettings: fontFeatureSettings,
      borderCollapse: borderCollapse,
      borderSpacing: borderSpacing,
      position: position,
      insetTop: insetTop,
      insetRight: insetRight,
      insetBottom: insetBottom,
      insetLeft: insetLeft,
      animationName: animationName,
      animationDurationSeconds: animationDurationSeconds,
    );
  }

  /// 从 `margin` / `padding` 简写里取**左**边那一个。取不出返回 null。
  ///
  /// CSS 简写的值个数决定含义（1/2/3/4 个），左边永远是：
  /// 1 个 ⟹ 它自己；2 或 3 个 ⟹ 第 2 个；4 个 ⟹ 第 4 个。
  static String? _leftOfShorthand(String v) {
    final List<String> parts = v
        .split(RegExp(r'\s+'))
        .where((String s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;
    if (parts.length == 1) return parts[0];
    if (parts.length == 2 || parts.length == 3) return parts[1];
    return parts[3];
  }

  /// CSS 颜色 → `0xAARRGGBB`。认不出返回 null。
  ///
  /// **绝不抛**：书里的 CSS 很脏（`color: NotAColor`、`rgb(300,-5,0)` 都见过），
  /// 最外层也不包 try/catch —— 全程 `int.tryParse` / `double.tryParse` + 前置
  /// 长度/格式判定，异常根本不会产生。
  static int? _parseColor(String raw) {
    final String v = raw.trim().toLowerCase();
    if (v.isEmpty) return null;
    if (v == 'transparent') return 0x00000000;
    // 这几个关键字的意思是「按上层的来」⟹ 当作没说过，不覆盖。
    if (v == 'inherit' ||
        v == 'initial' ||
        v == 'unset' ||
        v == 'currentcolor') {
      return null;
    }
    final int? named = _namedColors[v];
    if (named != null) return named;

    if (v.startsWith('#')) {
      final String h = v.substring(1);
      int? byte(String c) => int.tryParse(c + c, radix: 16);
      if (h.length == 3) {
        final int? r = byte(h[0]);
        final int? g = byte(h[1]);
        final int? bl = byte(h[2]);
        if (r == null || g == null || bl == null) return null;
        return 0xFF000000 | (r << 16) | (g << 8) | bl;
      }
      if (h.length == 4) {
        final int? a = byte(h[0]);
        final int? r = byte(h[1]);
        final int? g = byte(h[2]);
        final int? bl = byte(h[3]);
        if (a == null || r == null || g == null || bl == null) return null;
        return (a << 24) | (r << 16) | (g << 8) | bl;
      }
      if (h.length == 6) {
        final int? n = int.tryParse(h, radix: 16);
        return n == null ? null : (0xFF000000 | n);
      }
      if (h.length == 8) {
        // `#rrggbbaa` —— alpha 在**最后**（与 CSS 一致，不是 Android 的 AARRGGBB）。
        final int? n = int.tryParse(h, radix: 16);
        if (n == null) return null;
        final int rrggbb = (n >> 8) & 0xFFFFFF;
        final int aa = n & 0xFF;
        return (aa << 24) | rrggbb;
      }
      return null;
    }

    final int lp = v.indexOf('(');
    if (lp > 0 && v.endsWith(')')) {
      final String fn = v.substring(0, lp).trim();
      if (fn != 'rgb' && fn != 'rgba') return null;
      final List<String> parts = v.substring(lp + 1, v.length - 1).split(',');
      if (parts.length < 3) return null;
      int? chan(String s) {
        final String t = s.trim();
        if (t.endsWith('%')) {
          final double? p = double.tryParse(t.substring(0, t.length - 1));
          if (p == null) return null;
          return (p * 255 / 100).round().clamp(0, 255);
        }
        final int? n = int.tryParse(t);
        return n?.clamp(0, 255);
      }

      final int? r = chan(parts[0]);
      final int? g = chan(parts[1]);
      final int? bl = chan(parts[2]);
      if (r == null || g == null || bl == null) return null;
      int a = 255;
      if (parts.length >= 4) {
        final double? av = double.tryParse(parts[3].trim());
        if (av != null) a = (av.clamp(0.0, 1.0) * 255).round();
      }
      return (a << 24) | (r << 16) | (g << 8) | bl;
    }
    return null;
  }

  /// `0` / `0px` / `0.0em` / `0%` 都算零长度。
  static bool _isZeroLength(String v) {
    final m = RegExp(r'^([0-9.]+)\s*[a-z%]*$').firstMatch(v);
    if (m == null) return false;
    final n = double.tryParse(m.group(1)!);
    return n != null && n == 0;
  }

  /// 从一串声明值里挑出装饰样式词（`underline dotted red` → `dotted`）。
  ///
  /// 认不出返回 null（`text-decoration-line` 永远没有样式词，也走这里）。
  static String? _decorationStyleOf(String value) {
    for (final String tok in value.split(RegExp(r'\s+'))) {
      if (_decorationStyles.contains(tok)) return tok;
    }
    return null;
  }

  /// 这条元素最终攒出来的声明（已经做完层叠）。
  ///
  /// [inline] 是 `style="…"` 上解析出来的，永远优先于表里的规则。
  CssDecl declFor(dom.Element el, {CssDecl inline = CssDecl.empty}) {
    if (_rules.isEmpty) return inline;

    final tag = el.localName?.toLowerCase() ?? '';
    final candidates = <_CssRule>[
      ...?_byTag['*'],
      if (tag.isNotEmpty) ...?_byTag[tag],
    ];

    var best = CssDecl.empty;
    var bestSpecificity = 0;
    for (final r in candidates) {
      if (r.selector.pseudo != null) continue;
      final s = r.selector.specificity;
      // 同特异性时后面的规则胜 —— 所以是 `<` 而不是 `<=`。
      if (s < bestSpecificity) continue;
      if (!r.selector.matches(el)) continue;
      bestSpecificity = s;
      best = best.overriddenBy(r.decl);
    }
    return best.overriddenBy(inline);
  }

  /// Declarations from matching `::first-letter` rules only. Kept separate from
  /// normal cascade; inline style on the block is not a first-letter style.
  CssDecl? firstLetterDeclFor(dom.Element el) {
    if (_rules.isEmpty) return null;
    final tag = el.localName?.toLowerCase() ?? '';
    final candidates = <_CssRule>[
      ...?_byTag['*'],
      if (tag.isNotEmpty) ...?_byTag[tag],
    ];
    CssDecl? best;
    var bestSpecificity = -1;
    for (final r in candidates) {
      if (r.selector.pseudo != 'first-letter') continue;
      final s = r.selector.specificity;
      if (s < bestSpecificity) continue;
      if (!r.selector.matches(el)) continue;
      bestSpecificity = s;
      best = best == null ? r.decl : best.overriddenBy(r.decl);
    }
    return best;
  }

  int get ruleCount => _rules.length;
}

class _CssRule {
  _CssRule(this.selector, this.decl);
  final _Selector selector;
  final CssDecl decl;
}

/// 一条选择器：`parts` 从左到右是「祖先 → 后代」。
class _Selector {
  _Selector(this.parts, {this.pseudo});

  final List<_Compound> parts;

  /// Only `first-letter` is supported; other pseudo selectors are still
  /// rejected whole by [_Compound.parse].
  final String? pseudo;

  int get specificity =>
      parts.fold(0, (acc, p) => acc + p.specificity) + (pseudo != null ? 1 : 0);

  /// 右端那段决定「查表时归到哪个标签」。
  String get rightmostTag => parts.last.tag ?? '*';

  static _Selector? parse(String text) {
    if (text.isEmpty) return null;
    final parts = <_Compound>[];
    String? pseudo;
    final chunks = text.split(RegExp(r'\s+'));
    for (int i = 0; i < chunks.length; i++) {
      String chunk = chunks[i];
      if (chunk.isEmpty) continue;
      if (i == chunks.length - 1 &&
          (chunk.endsWith('::first-letter') || chunk.endsWith(':first-letter'))) {
        const String modern = '::first-letter';
        const String legacy = ':first-letter';
        final String suffix = chunk.endsWith(modern) ? modern : legacy;
        final String base =
            chunk.substring(0, chunk.length - suffix.length);
        // A bare pseudo-element (`::first-letter`) applies to any block-like
        // element; the legacy tag is the universal bucket.
        chunk = base.isEmpty ? '*' : base;
        pseudo = 'first-letter';
      }
      final c = _Compound.parse(chunk);
      if (c == null) return null;
      parts.add(c);
    }
    return parts.isEmpty ? null : _Selector(parts, pseudo: pseudo);
  }

  bool matches(dom.Element el) => _matchesFrom(el, parts.length - 1);

  bool _matchesFrom(dom.Element el, int index) {
    if (!parts[index].matches(el)) return false;
    if (index == 0) return true;
    for (dom.Node? p = el.parent; p != null; p = p.parent) {
      if (p is dom.Element && _matchesFrom(p, index - 1)) return true;
    }
    return false;
  }
}

/// 复合选择器的一段：可选的标签 + 可选的一个 id + 若干 class。
class _Compound {
  _Compound({this.tag, this.id, required this.classes});

  final String? tag;
  final String? id;
  final List<String> classes;

  int get specificity =>
      (id != null ? 100 : 0) + classes.length * 10 + (tag != null ? 1 : 0);

  static _Compound? parse(String raw) {
    if (raw.isEmpty) return null;
    // 认不出来的语法一律拒绝整条选择器（猜错比不认更糟）。
    if (RegExp(r'[>:+~\[\]()%]').hasMatch(raw)) return null;
    if (raw.contains(':')) return null; // 伪类 / 伪元素

    var s = raw;
    String? tag;
    String? id;
    final classes = <String>[];

    final tagMatch = RegExp(r'^(\*|[A-Za-z][-\w]*)').firstMatch(s);
    if (tagMatch != null) {
      final t = tagMatch.group(1)!.toLowerCase();
      tag = t == '*' ? null : t;
      s = s.substring(tagMatch.end);
    }

    while (s.isNotEmpty) {
      final marker = s[0];
      if (marker != '.' && marker != '#') return null;
      final rest = s.substring(1);
      final nameMatch = RegExp(r'^[-\w\\]+').firstMatch(rest);
      if (nameMatch == null) return null;
      final name = nameMatch.group(0)!.replaceAll('\\', '');
      if (name.isEmpty) return null;
      if (marker == '.') {
        classes.add(name);
      } else {
        if (id != null) return null;
        id = name;
      }
      s = rest.substring(nameMatch.end);
    }

    if (tag == null && id == null && classes.isEmpty) return null;
    return _Compound(tag: tag, id: id, classes: classes);
  }

  bool matches(dom.Element el) {
    if (id != null && el.id != id) return false;
    if (tag != null && (el.localName?.toLowerCase() ?? '') != tag) return false;
    for (final c in classes) {
      if (!el.classes.contains(c)) return false;
    }
    return true;
  }
}

CssBox _withBorderSide(CssBox box, String side, CssBorderSide value) {
  return box.overriddenBy(switch (side) {
    'top' => CssBox(borderTop: value),
    'right' => CssBox(borderRight: value),
    'bottom' => CssBox(borderBottom: value),
    _ => CssBox(borderLeft: value),
  });
}

bool _isBorderWidth(String v) =>
    v == 'thin' ||
    v == 'medium' ||
    v == 'thick' ||
    RegExp(r'^(?:0|[\d.]+(?:px|pt|em|rem))$').hasMatch(v);

CssBorderSide _borderSideFromShorthand(
  String value,
  int? Function(String) parseColor,
) {
  String width = 'medium';
  String style = 'none';
  int? color;
  for (final String tok in value.split(RegExp(r"\s+"))) {
    if (tok.isEmpty) continue;
    if (_isBorderStyle(tok)) {
      style = tok;
    } else if (_isBorderWidth(tok)) {
      width = tok;
    } else if (parseColor(tok) != null) {
      color = parseColor(tok);
    }
  }
  return CssBorderSide(width: width, style: style, colorArgb: color);
}

/// `border: 1px solid #ccc` → all four sides carry the shorthand's values.
CssBox _borderBoxFromShorthand(String value, int? Function(String) parseColor) {
  final CssBorderSide side = _borderSideFromShorthand(value, parseColor);
  return CssBox(
    borderTop: side,
    borderRight: side,
    borderBottom: side,
    borderLeft: side,
  );
}

bool _isBorderStyle(String v) =>
    v == "solid" ||
    v == "dashed" ||
    v == "dotted" ||
    v == "double" ||
    v == "groove" ||
    v == "ridge" ||
    v == "inset" ||
    v == "outset" ||
    v == "none" ||
    v == "hidden";

/// `10px 20px 10px 30px` → [上, 右, 下, 左]；不合法返回 null。
List<String>? _sidesOfShorthand(String value, {bool allowAuto = false}) {
  final List<String> parts = value
      .split(RegExp(r"\s+"))
      .where((String s) => s.isNotEmpty)
      .toList();
  if (parts.isEmpty || parts.length > 4) return null;
  for (final String p in parts) {
    final bool length =
        RegExp(r"^[\d.]+(px|pt|em|rem|%)$").hasMatch(p) || p == "0";
    if (!length && !(allowAuto && p.toLowerCase() == 'auto')) return null;
  }
  if (parts.length == 1)
    return <String>[parts[0], parts[0], parts[0], parts[0]];
  if (parts.length == 2)
    return <String>[parts[0], parts[1], parts[0], parts[1]];
  if (parts.length == 3)
    return <String>[parts[0], parts[1], parts[2], parts[1]];
  return parts;
}
