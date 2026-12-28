// retain_smoothing.dart —— 移植上游 passes/retain-smoothing.js（1-307）：
// inheritShort / pageAnchor / harmonizeLong / smoothAdjacent（含 smoothPair 与末尾 leading normalize）。
library;

import 'dart:math' as math;

import 'retain_body.dart';
import 'retain_geometry.dart';
import 'retain_typography.dart';

class RetainSmoothingPass {
  RetainSmoothingPass(this.pass);
  final RetainBodyPass pass;

  double _density(RetainBodyNode n) =>
      pass.density(n, n.layoutControlFontSize, pass.leadingOf(n));

  double _width(RetainBodyNode n) => pass.factsOf(n).width;
  double _height(RetainBodyNode n) => pass.factsOf(n).height;

  void _setLeading(RetainBodyNode n, double leadingEm) {
    final double font = n.layoutControlFontSize;
    final double current = pass.leadingOf(n);
    if ((leadingEm - current).abs() < 0.005) return;
    if (leadingEm < current ||
        pass.host.passesAt(n, font, pass.ratioFor(leadingEm))) {
      pass.setStyleRaw(n, font, pass.ratioFor(leadingEm));
    }
  }

  // ── 1. inheritShort ──────────────────────────────────────────────────────
  void inheritShort(
    List<({int page, List<RetainBodyNode> nodes, double widthMed})> groups,
  ) {
    for (final g in groups) {
      final List<RetainBodyNode> anchors = pass.contextAnchors(
        g.nodes,
        g.widthMed,
      );
      if (anchors.length < RetainC.shortBodyInheritMinAnchors) continue;
      final double pageAnchorFont = retainMedian(<double>[
        for (final a in anchors) a.layoutControlFontSize,
      ]);
      for (final RetainBodyNode node in pass.groupNodes(g)) {
        if (!pass.isContextText(node)) continue;
        if (pass.lineCount(node) > RetainC.shortBodyInheritMaxLines) continue;
        final double h = _height(node);
        if (h <= 0 || h > RetainC.shortBodyInheritMaxHeightPt) continue;
        final double w = _width(node);
        if (g.widthMed <= 0 ||
            w >= g.widthMed * RetainC.shortBodyInheritMaxWidthRatio)
          continue;
        final List<double> local = <double>[
          for (final RetainBodyNode a in anchors)
            if (a.id != node.id &&
                sameColumn(
                  pass.host.geometryOf(node).box,
                  pass.host.geometryOf(a).box,
                  g.widthMed,
                ))
              a.layoutControlFontSize,
        ];
        if (local.length < 2) continue;
        final double target = math.min(
          (retainMedian(local) * 100).roundToDouble() / 100,
          pageAnchorFont + RetainC.shortBodyInheritPageAnchorBonusPt,
        );
        final double inherited = shortBodyTargetFont(
          node.layoutControlFontSize,
          target,
        );
        if (inherited <= 0) continue;
        pass.applyFont(node, inherited, 'inherit-short');
        node.retainShortInherited = true;
      }
    }
  }

  // ── 2. pageAnchor ────────────────────────────────────────────────────────
  double _anchorScore(RetainBodyNode n) {
    // 近似原库 paragraph.text：text run 取 text，math run 取 tex（公式场景已知近似）。
    final String text = n.paragraphs
        .expand((RetainParagraphContent p) => p.runs)
        .map((RetainTextRun r) => r.type == 'text' ? r.text : r.tex)
        .join()
        .trim();
    return _height(n) * 2 + _width(n) * 0.25 + math.min(160, text.length);
  }

  List<RetainBodyNode> _pageAnchors(
    ({int page, List<RetainBodyNode> nodes, double widthMed}) g,
  ) {
    final List<RetainBodyNode> cand = <RetainBodyNode>[
      for (final RetainBodyNode n in g.nodes)
        if (!n.retainDenseSmall &&
            !n.retainDenseHeavy &&
            n.layoutControlFontSize > 0 &&
            _width(n) >=
                math.max(
                  1,
                  g.widthMed * RetainC.pageBodyFontAnchorMinWidthRatio,
                ) &&
            _height(n) >= RetainC.pageBodyFontAnchorMinHeightPt &&
            pass.factsOf(n).sourceLines >= RetainC.pageBodyFontAnchorMinLines)
          n,
    ];
    cand.sort((a, b) => _anchorScore(b).compareTo(_anchorScore(a)));
    return cand.take(RetainC.pageBodyFontAnchorCount).toList();
  }

  void pageAnchor(
    List<({int page, List<RetainBodyNode> nodes, double widthMed})> groups,
  ) {
    for (final g in groups) {
      final List<RetainBodyNode> anchors = _pageAnchors(g);
      if (anchors.length < RetainC.pageBodyFontAnchorCount) continue;
      final double target =
          (anchors.map((a) => a.layoutControlFontSize).reduce(math.min) * 100)
              .roundToDouble() /
          100;
      for (final RetainBodyNode node in pass.groupNodes(g)) {
        if (!pass.isContextText(node) ||
            node.retainDenseSmall ||
            node.retainDenseHeavy)
          continue;
        if (_width(node) <
            math.max(
              1,
              g.widthMed * RetainC.pageBodyFontAnchorCandidateMinWidthRatio,
            ))
          continue;
        if (!anchors.any(
          (a) => sameColumn(
            pass.host.geometryOf(node).box,
            pass.host.geometryOf(a).box,
            g.widthMed,
          ),
        ))
          continue;
        if (node.layoutControlFontSize <=
            target + RetainC.pageBodyFontAnchorApplyTolerancePt)
          continue;
        pass.applyFont(node, target, 'page-anchor');
      }
    }
  }

  // ── 3. harmonizeLong ─────────────────────────────────────────────────────
  void harmonizeLong(
    List<({int page, List<RetainBodyNode> nodes, double widthMed})> groups,
  ) {
    for (final g in groups) {
      final List<RetainBodyNode> long = <RetainBodyNode>[
        for (final RetainBodyNode n in g.nodes)
          if (_height(n) >= RetainC.longBodyMinHeightPt &&
              _width(n) >= g.widthMed * RetainC.longBodyMinWidthRatio &&
              _density(n) <= RetainC.longBodyMaxDensity)
            n,
      ];
      if (long.length < 2) continue;
      final double fontMedian = retainMedian(<double>[
        for (final n in long) n.layoutControlFontSize,
      ]);
      final double leadingMedian = retainMedian(<double>[
        for (final n in long) pass.leadingOf(n),
      ]);
      for (final RetainBodyNode node in long) {
        pass.applyFont(
          node,
          harmonizeBand(
            node.layoutControlFontSize,
            fontMedian,
            RetainC.longBodyFontBandPt,
          ),
          'harmonize-long',
        );
        _setLeading(
          node,
          harmonizeBand(
            pass.leadingOf(node),
            leadingMedian,
            RetainC.longBodyLeadingBandEm,
          ),
        );
      }
    }
  }

  // ── 4. smoothAdjacent ────────────────────────────────────────────────────
  int _sourceWords(RetainBodyNode n) {
    // 原库：source.items.map(text).join(' ') || source.text（仅空串才回退，纯空白不回退）。
    final String joined = n.sourceItems
        .map((RetainSourceItem i) => i.text)
        .join(' ');
    final String s = joined.isEmpty ? n.sourceText : joined;
    return RegExp(r"[A-Za-z0-9]+(?:[-'][A-Za-z0-9]+)*").allMatches(s).length;
  }

  int _translatedZhChars(RetainBodyNode n) {
    final String text = n.paragraphs
        .expand((RetainParagraphContent p) => p.runs)
        .map((RetainTextRun r) => r.type == 'text' ? r.text : r.tex)
        .join();
    return RegExp(r'[\u4e00-\u9fff]').allMatches(text).length;
  }

  bool _smoothingCandidate(RetainBodyNode n, double widthMed) {
    if (!retainIsBodyNode(n) || n.retainDenseHeavy) return false;
    if (_height(n) < RetainC.adjacentBodySmoothMinBoxHeightPt) return false;
    final double minWidth = widthMed > 0
        ? math.max(
            RetainC.adjacentBodySmoothMinWidthPt,
            widthMed * RetainC.adjacentBodySmoothMinPageWidthRatio,
          )
        : RetainC.adjacentBodySmoothMinWidthPt;
    if (_width(n) < minWidth) return false;
    return _sourceWords(n) >= RetainC.adjacentBodySmoothMinSourceWords ||
        _translatedZhChars(n) >= RetainC.adjacentBodySmoothMinTranslatedZhChars;
  }

  bool _adjacentPair(RetainBodyNode a, RetainBodyNode b, double widthMed) {
    if (!_smoothingCandidate(a, widthMed) || !_smoothingCandidate(b, widthMed))
      return false;
    final RetainRect ba = pass.host.geometryOf(a).box;
    final RetainRect bb = pass.host.geometryOf(b).box;
    if (!(bb.top >= ba.top)) return false;
    final double wa = _width(a), wb = _width(b);
    if (!(math.min(wa, wb) / math.max(wa, wb) >=
        RetainC.adjacentBodySmoothMinWidthRatio))
      return false;
    final double gap = bb.top - ba.bottom;
    final double maxGap = math.max(
      RetainC.adjacentBodySmoothMaxGapPt,
      math.min(_height(a), _height(b)) * 0.45,
    );
    if (!(gap >= -4 && gap <= maxGap)) return false;
    return sameColumn(ba, bb, widthMed);
  }

  double _sourcePressure(RetainBodyNode n) {
    final RetainBodyFacts f = pass.factsOf(n);
    final double currentFont = n.layoutControlFontSize;
    final double pitchPressure = f.sourceLines >= 2 && f.sourcePitch > 0
        ? math.max(0, f.sourcePitch / math.max(0.1, currentFont) - 1)
        : 0;
    final double countPressure = f.sourceLines > 0
        ? math.min(4, f.sourceLines / 4)
        : 0;
    return math.max(pitchPressure, countPressure);
  }

  double _densityCappedFont(RetainBodyNode n, double wanted, double limit) {
    final double current = n.layoutControlFontSize;
    if (wanted <= current) return wanted;
    var low = current, high = wanted, best = current;
    for (var i = 0; i < 8; i++) {
      final double mid = (low + high) / 2;
      if (pass.density(n, mid, pass.leadingOf(n)) <= limit) {
        best = mid;
        low = mid;
      } else {
        high = mid;
      }
    }
    return (best * 100).roundToDouble() / 100;
  }

  double _densityCappedLeading(RetainBodyNode n, double wanted, double limit) {
    final double leading = pass.leadingOf(n);
    if (wanted <= leading) return wanted;
    var low = leading, high = wanted, best = leading;
    for (var i = 0; i < 8; i++) {
      final double mid = (low + high) / 2;
      if (pass.density(n, n.layoutControlFontSize, mid) <= limit) {
        best = mid;
        low = mid;
      } else {
        high = mid;
      }
    }
    return (best * 100).roundToDouble() / 100;
  }

  void _smoothPair(RetainBodyNode current, RetainBodyNode next) {
    final double dCur = _density(current), dNext = _density(next);
    final bool relaxed =
        math.max(dCur, dNext) >
            RetainC.adjacentBodySmoothRelaxedDensityTrigger ||
        current.retainDenseSmall ||
        next.retainDenseSmall;
    final double densityLimit = relaxed
        ? RetainC.adjacentBodySmoothRelaxedGrowDensityMax
        : RetainC.adjacentBodySmoothGrowDensityMax;
    // font
    final bool curSmaller =
        current.layoutControlFontSize <= next.layoutControlFontSize;
    final RetainBodyNode smaller = curSmaller ? current : next;
    final RetainBodyNode larger = curSmaller ? next : current;
    final double smallerFont = smaller.layoutControlFontSize;
    final double largerFont = larger.layoutControlFontSize;
    final double maxDelta = relaxed
        ? RetainC.adjacentBodySmoothRelaxedFontDeltaPt
        : RetainC.adjacentBodySmoothMaxFontDeltaPt;
    if (largerFont - smallerFont > maxDelta) {
      final bool growAllowed =
          !smaller.retainDenseSmall &&
          !smaller.retainDenseHeavy &&
          _density(smaller) <= densityLimit;
      double grownTo = smallerFont;
      if (growAllowed) {
        final double excess = largerFont - smallerFont - maxDelta;
        final double capped = _densityCappedFont(
          smaller,
          smallerFont + excess * RetainC.adjacentBodySmoothFontGrowShare,
          densityLimit,
        );
        grownTo = pass.applyFont(smaller, capped, 'smooth-grow');
      }
      final SmoothFontPair decided = smoothFontPair(
        smallerFont: smallerFont,
        largerFont: largerFont,
        relaxed: relaxed,
        growCap: grownTo,
      );
      pass.applyFont(larger, decided.larger, 'smooth-shrink');
    }
    // leading
    final bool curTighter = pass.leadingOf(current) <= pass.leadingOf(next);
    final RetainBodyNode tighter = curTighter ? current : next;
    final RetainBodyNode looser = curTighter ? next : current;
    final double leading = pass.leadingOf(tighter);
    final double looserLeading = pass.leadingOf(looser);
    final double leadingDelta = looserLeading - leading;
    final double maxLeadingDelta = relaxed
        ? RetainC.adjacentBodySmoothRelaxedLeadingDeltaEm
        : RetainC.adjacentBodySmoothMaxLeadingDeltaEm;
    if (leadingDelta > maxLeadingDelta &&
        (_sourcePressure(current) - _sourcePressure(next)).abs() <=
            RetainC.adjacentBodySmoothMaxPressureDelta) {
      final double excess = leadingDelta - maxLeadingDelta;
      final double leadingLimit = math.max(
        RetainC.bodyDensityTargetMax,
        densityLimit - 0.02,
      );
      var grown = 0.0;
      if (!tighter.retainDenseSmall &&
          !tighter.retainDenseHeavy &&
          _density(tighter) <= leadingLimit) {
        final double before = pass.leadingOf(tighter);
        _setLeading(
          tighter,
          _densityCappedLeading(
            tighter,
            before + excess * RetainC.adjacentBodySmoothLeadingGrowShare,
            leadingLimit,
          ),
        );
        grown = math.max(0, pass.leadingOf(tighter) - before);
      }
      _setLeading(
        looser,
        (math.max(
                      RetainC.adjacentBodySmoothMinLeadingEm,
                      pass.leadingOf(looser) - math.max(0, excess - grown),
                    ) *
                    100)
                .roundToDouble() /
            100,
      );
    }
    // normalize
    for (final RetainBodyNode node in <RetainBodyNode>[current, next]) {
      final double clamped = normalizeLeadingEm(
        pass.leadingOf(node),
        RetainC.bodyLeadingMin,
        RetainC.bodyLeadingMax,
        RetainC.bodyLeadingFloorMin,
      );
      _setLeading(node, clamped);
    }
  }

  void smoothAdjacent(
    List<({int page, List<RetainBodyNode> nodes, double widthMed})> groups,
  ) {
    for (final g in groups) {
      final List<RetainBodyNode> ordered = pass.readingOrder(g.nodes);
      final Set<String> smoothedPairs = <String>{};
      for (var i = 0; i < ordered.length; i++) {
        final RetainBodyNode current = ordered[i];
        RetainBodyNode? best;
        double? bestGap;
        double? bestCenter;
        for (var j = i + 1; j < ordered.length; j++) {
          final RetainBodyNode next = ordered[j];
          if (!_adjacentPair(current, next, g.widthMed)) continue;
          final RetainRect bc = pass.host.geometryOf(current).box;
          final RetainRect bn = pass.host.geometryOf(next).box;
          final double gap = math.max(-4.0, bn.top - bc.bottom);
          final double center =
              ((bn.left + bn.right) / 2 - (bc.left + bc.right) / 2).abs();
          if (best == null ||
              gap < bestGap! ||
              (gap == bestGap && center < bestCenter!)) {
            best = next;
            bestGap = gap;
            bestCenter = center;
          }
        }
        if (best == null) continue;
        final String key = current.id + '|' + best.id;
        if (smoothedPairs.contains(key)) continue;
        _smoothPair(current, best);
        smoothedPairs.add(key);
      }
    }
  }
}
