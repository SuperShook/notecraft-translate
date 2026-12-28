// pdf/ttf_subset.dart
// 按「实际用到的码位」裁剪 TrueType 字体。
//
// 为什么需要：完整嵌入 simhei.ttf 实测 9.29 MB/本。
// fontTools 交叉验证：121 唯一字 26.4 KB / 800 字 187 KB / 2000 字 487 KB。
// 一本 15 页论文约 1500 唯一字 -> 约 350 KB。
//
// 与文字层的既有规矩一致：文字层的合成字体「每个码位一个字形、整份文档只嵌一次」，
// 这里对真字体做同样的事 —— 只留用到的字形。区别是文字层**造**矩形字形，
// 这里**搬**母字体的真轮廓（可见译文必须真字形，矩形会画成黑块）。
//
// 只处理 TrueType 轮廓（glyf/loca）。CFF/OTF 返回失败，调用方退回完整字体。
library;

import 'dart:typed_data';

class _Ref {
  const _Ref(this.offset, this.length);
  final int offset;
  final int length;
}

/// 子集化结果。
class TtfSubsetResult {
  const TtfSubsetResult({
    required this.bytes,
    required this.glyphCount,
    required this.missingCodePoints,
  });

  /// 失败时为 null —— 调用方必须退回「不裁剪」，宁可用完整字体也不要用坏字体。
  final Uint8List? bytes;
  final int glyphCount;
  final List<int> missingCodePoints;

  bool get ok => bytes != null;

  @override
  String toString() => ok
      ? '子集 ' +
          glyphCount.toString() +
          ' 字形 / ' +
          (bytes!.length / 1024).toStringAsFixed(1) +
          ' KB'
      : '子集失败（退回完整字体）';
}

const TtfSubsetResult _failed = TtfSubsetResult(
  bytes: null,
  glyphCount: 0,
  missingCodePoints: <int>[],
);

/// 按 [codePoints] 裁剪 [src]。任何解析异常都返回「失败」，不抛。
TtfSubsetResult subsetTrueType(Uint8List src, Set<int> codePoints) {
  try {
    return _subset(src, codePoints);
  } catch (_) {
    return _failed;
  }
}

TtfSubsetResult _subset(Uint8List src, Set<int> wanted) {
  final bd = ByteData.sublistView(src);
  final dir = _readDirectory(bd);
  final head = dir['head'],
      maxp = dir['maxp'],
      locaT = dir['loca'],
      glyfT = dir['glyf'],
      hheaT = dir['hhea'],
      hmtxT = dir['hmtx'],
      cmapT = dir['cmap'];
  if (head == null ||
      maxp == null ||
      locaT == null ||
      glyfT == null ||
      hheaT == null ||
      hmtxT == null ||
      cmapT == null) {
    return _failed;
  }

  final numGlyphs = bd.getUint16(maxp.offset + 4);
  final longLoca = bd.getInt16(head.offset + 50) != 0;
  final srcNumHMetrics = bd.getUint16(hheaT.offset + 34);
  final cpToGid = _parseCmap(bd, cmapT);
  final loca = _readLoca(bd, locaT, numGlyphs, longLoca);

  // 1) 要保留的字形：0 + 码位对应 + 复合组件（递归）
  final keep = <int>{0};
  final missing = <int>[];
  for (final cp in wanted) {
    final g = cpToGid[cp];
    if (g == null || g >= numGlyphs) {
      missing.add(cp);
    } else {
      keep.add(g);
    }
  }
  final stack = <int>[...keep];
  while (stack.isNotEmpty) {
    final g = stack.removeLast();
    for (final comp in _componentsOf(bd, glyfT, loca, g)) {
      if (comp < numGlyphs && keep.add(comp)) stack.add(comp);
    }
  }

  // 2) 旧 id -> 新 id（升序，保证 0 是 .notdef）
  final oldIds = keep.toList()..sort();
  final oldToNew = <int, int>{};
  for (var i = 0; i < oldIds.length; i++) {
    oldToNew[oldIds[i]] = i;
  }
  final newCount = oldIds.length;

  // 3) 码位 -> 新 gid（cmap 用；放在 oldToNew 之后）
  final cpToNewGid = <int, int>{};
  for (final cp in wanted) {
    final g = cpToGid[cp];
    if (g == null) continue;
    final ng = oldToNew[g];
    if (ng != null) cpToNewGid[cp] = ng;
  }

  // 4) glyf 重排 + loca
  final glyphData = <Uint8List>[
    for (final oldId in oldIds) _remapGlyph(bd, glyfT, loca, oldId, oldToNew),
  ];
  var glyfLen = 0;
  for (final g in glyphData) {
    glyfLen += (g.length + 3) & ~3;
  }
  final glyf = Uint8List(glyfLen);
  final newLoca = List<int>.filled(newCount + 1, 0);
  var pos = 0;
  for (var i = 0; i < newCount; i++) {
    newLoca[i] = pos;
    glyf.setRange(pos, pos + glyphData[i].length, glyphData[i]);
    pos += (glyphData[i].length + 3) & ~3;
  }
  newLoca[newCount] = pos;

  // 5) loca 统一用 long 格式（短格式上限 0x1FFFE，装不下 300KB 字体）
  final locaOut = Uint8List((newCount + 1) * 4);
  final locaBd = ByteData.sublistView(locaOut);
  for (var i = 0; i <= newCount; i++) {
    locaBd.setUint32(i * 4, newLoca[i]);
  }

  // 6) hmtx：每字形一条 advance（不压缩 numberOfHMetrics，逻辑更稳）
  final hmtxOut = Uint8List(newCount * 4);
  final hmtxBd = ByteData.sublistView(hmtxOut);
  for (var i = 0; i < newCount; i++) {
    hmtxBd.setUint16(i * 4, _advanceOf(bd, hmtxT, oldIds[i], srcNumHMetrics));
    hmtxBd.setInt16(i * 4 + 2, 0);
  }

  final tables = <String, Uint8List>{
    'glyf': glyf,
    'loca': locaOut,
    'hmtx': hmtxOut,
    'cmap': _cmapTable(cpToNewGid),
    'maxp': _patch16(src, maxp, 4, newCount),
    'hhea': _patch16(src, hheaT, 34, newCount),
    'head': _patchSigned16(src, head, 50, 1),
  };
  for (final tag in <String>[
    'OS/2',
    'name',
    'post',
    'cvt ',
    'fpgm',
    'prep',
    'gasp',
  ]) {
    final r = dir[tag];
    if (r == null) continue;
    tables[tag] = Uint8List.sublistView(src, r.offset, r.offset + r.length);
  }
  final post = tables['post'];
  if (post != null && post.length >= 32) {
    ByteData.sublistView(post).setUint32(0, 0x00030000);
  }

  return TtfSubsetResult(
    bytes: _assemble(tables),
    glyphCount: newCount,
    missingCodePoints: missing,
  );
}
/// 生成 format 4 的 cmap。
///
/// 做法：码位按升序，把「码位连续且 gid 也连续」的合并成一段，
/// 每段 `idRangeOffset = 0`（不用 glyphIdArray），`idDelta = newGid - cp`。
/// 最后追加 0xFFFF 哨兵段。
///
/// 这样不需要 glyphIdArray，少了最容易写错的部分。
Uint8List _cmapFromCpMap(Map<int, int> cpToNewGid) {
  final cps = cpToNewGid.keys.toList()..sort();
  // 分段
  final segStarts = <int>[];
  final segEnds = <int>[];
  final segDeltas = <int>[];
  var i = 0;
  while (i < cps.length) {
    final start = cps[i];
    final gidAt = cpToNewGid[start]!;
    final delta = (gidAt - start) & 0xFFFF;
    var end = start;
    var k = i + 1;
    while (k < cps.length &&
        cps[k] == end + 1 &&
        (((cpToNewGid[cps[k]]! - cps[k]) & 0xFFFF) == delta)) {
      end = cps[k];
      k++;
    }
    segStarts.add(start);
    segEnds.add(end);
    segDeltas.add(delta);
    i = k;
  }
  // 哨兵
  segStarts.add(0xFFFF);
  segEnds.add(0xFFFF);
  segDeltas.add(1);

  final segCount = segStarts.length;
  final segX2 = segCount * 2;
  var pow2 = 1;
  var entrySelector = 0;
  while (pow2 * 2 <= segCount) {
    pow2 *= 2;
    entrySelector++;
  }
  final searchRange = pow2 * 2;
  final rangeShift = segX2 - searchRange;
  final len = 16 + segX2 * 4;
  final out = Uint8List(len);
  final bd = ByteData.sublistView(out);
  bd.setUint16(0, 4);
  bd.setUint16(2, len);
  bd.setUint16(4, 0);
  bd.setUint16(6, segX2);
  bd.setUint16(8, searchRange);
  bd.setUint16(10, entrySelector);
  bd.setUint16(12, rangeShift);
  final endBase = 14;
  final startBase = endBase + segX2 + 2;
  final deltaBase = startBase + segX2;
  final rangeBase = deltaBase + segX2;
  for (var s = 0; s < segCount; s++) {
    bd.setUint16(endBase + s * 2, segEnds[s]);
    bd.setUint16(startBase + s * 2, segStarts[s]);
    bd.setUint16(deltaBase + s * 2, segDeltas[s]);
    bd.setUint16(rangeBase + s * 2, 0);
  }
  return out;
}

/// 把 cmap 封成一张完整 cmap 表（一个 encoding 记录，指向 format 4 子表）。
Uint8List _cmapTable(Map<int, int> cpToNewGid) {
  final sub = _cmapFromCpMap(cpToNewGid);
  final out = Uint8List(12 + sub.length);
  final bd = ByteData.sublistView(out);
  bd.setUint16(0, 0); // version
  bd.setUint16(2, 1); // numTables
  bd.setUint16(4, 3); // platformID = Windows
  bd.setUint16(6, 1); // encodingID = UCS-2 (BMP)
  bd.setUint32(8, 12); // offset
  out.setRange(12, out.length, sub);
  return out;
}
Map<String, _Ref> _readDirectory(ByteData bd) {
  final n = bd.getUint16(4);
  final out = <String, _Ref>{};
  for (var i = 0; i < n; i++) {
    final rec = 12 + i * 16;
    final tag = String.fromCharCodes(<int>[
      bd.getUint8(rec),
      bd.getUint8(rec + 1),
      bd.getUint8(rec + 2),
      bd.getUint8(rec + 3),
    ]);
    out[tag] = _Ref(bd.getUint32(rec + 8), bd.getUint32(rec + 12));
  }
  return out;
}

/// 码位 -> 旧字形 id。优先 format 12（全 Unicode），否则 format 4（BMP）。
Map<int, int> _parseCmap(ByteData bd, _Ref cmap) {
  final base = cmap.offset;
  final n = bd.getUint16(base + 2);
  int? off12;
  int? off4;
  for (var i = 0; i < n; i++) {
    final rec = base + 4 + i * 8;
    final platform = bd.getUint16(rec);
    final encoding = bd.getUint16(rec + 2);
    final off = base + bd.getUint32(rec + 4);
    final fmt = bd.getUint16(off);
    final isUnicode = platform == 0 || platform == 3;
    if (!isUnicode) continue;
    if (fmt == 12 && (platform == 0 || encoding == 10)) {
      off12 ??= off;
    } else if (fmt == 4 && (platform == 0 || encoding == 1)) {
      off4 ??= off;
    }
  }
  final out = <int, int>{};
  if (off12 != null) {
    final groups = bd.getUint32(off12 + 12);
    for (var g = 0; g < groups; g++) {
      final p = off12 + 16 + g * 12;
      final start = bd.getUint32(p);
      final end = bd.getUint32(p + 4);
      final gid = bd.getUint32(p + 8);
      for (var cp = start; cp <= end && cp - start < 0x11000; cp++) {
        out[cp] = gid + (cp - start);
      }
    }
    return out;
  }
  if (off4 == null) return out;
  final segX2 = bd.getUint16(off4 + 6);
  final seg = segX2 ~/ 2;
  final endBase = off4 + 14;
  final startBase = endBase + segX2 + 2;
  final deltaBase = startBase + segX2;
  final rangeBase = deltaBase + segX2;
  for (var i = 0; i < seg; i++) {
    final end = bd.getUint16(endBase + i * 2);
    final start = bd.getUint16(startBase + i * 2);
    final delta = bd.getInt16(deltaBase + i * 2);
    final rangeOff = bd.getUint16(rangeBase + i * 2);
    if (start == 0xFFFF) continue;
    for (var cp = start; cp <= end; cp++) {
      int gid;
      if (rangeOff == 0) {
        gid = (cp + delta) & 0xFFFF;
      } else {
        final gi = rangeBase + i * 2 + rangeOff + (cp - start) * 2;
        if (gi + 1 >= bd.lengthInBytes) continue;
        gid = bd.getUint16(gi);
        if (gid != 0) gid = (gid + delta) & 0xFFFF;
      }
      if (gid != 0) out[cp] = gid;
    }
  }
  return out;
}

List<int> _readLoca(ByteData bd, _Ref loca, int numGlyphs, bool longLoca) {
  final out = List<int>.filled(numGlyphs + 1, 0);
  for (var i = 0; i <= numGlyphs; i++) {
    out[i] = longLoca
        ? bd.getUint32(loca.offset + i * 4)
        : bd.getUint16(loca.offset + i * 2) * 2;
  }
  return out;
}

List<int> _componentsOf(ByteData bd, _Ref glyf, List<int> loca, int gid) {
  if (gid < 0 || gid + 1 >= loca.length) return const <int>[];
  final start = loca[gid];
  final end = loca[gid + 1];
  if (end <= start) return const <int>[];
  final base = glyf.offset + start;
  if (bd.getInt16(base) >= 0) return const <int>[];
  final limit = glyf.offset + end;
  final out = <int>[];
  var p = base + 10;
  while (p + 4 <= limit) {
    final flags = bd.getUint16(p);
    out.add(bd.getUint16(p + 2));
    p += 4;
    p += (flags & 0x0001) != 0 ? 4 : 2;
    if ((flags & 0x0008) != 0) {
      p += 2;
    } else if ((flags & 0x0040) != 0) {
      p += 4;
    } else if ((flags & 0x0080) != 0) {
      p += 8;
    }
    if ((flags & 0x0020) == 0) break;
  }
  return out;
}

Uint8List _remapGlyph(
  ByteData bd,
  _Ref glyf,
  List<int> loca,
  int gid,
  Map<int, int> oldToNew,
) {
  if (gid < 0 || gid + 1 >= loca.length) return Uint8List(0);
  final start = loca[gid] + glyf.offset;
  final end = loca[gid + 1] + glyf.offset;
  if (end <= start) return Uint8List(0);
  final out = Uint8List.fromList(bd.buffer.asUint8List().sublist(start, end));
  if (out.length < 12) return out;
  final ob = ByteData.sublistView(out);
  if (ob.getInt16(0) >= 0) return out; // 简单字形，不用改
  var p = 10;
  while (p + 4 <= out.length) {
    final flags = ob.getUint16(p);
    final mapped = oldToNew[ob.getUint16(p + 2)];
    if (mapped == null) return Uint8List(0); // 不该发生；宁可空字形
    ob.setUint16(p + 2, mapped);
    p += 4;
    p += (flags & 0x0001) != 0 ? 4 : 2;
    if ((flags & 0x0008) != 0) {
      p += 2;
    } else if ((flags & 0x0040) != 0) {
      p += 4;
    } else if ((flags & 0x0080) != 0) {
      p += 8;
    }
    if ((flags & 0x0020) == 0) break;
  }
  return out;
}

/// 取 [gid] 的 advance（原字体单位）。
///
/// hmtx 的规则（漏了它字距会全错）：只有前 numberOfHMetrics 个字形有完整的
/// (advance, lsb) 记录，**其余字形复用最后一档 advance**。
/// 直接按 gid*4 读会读进 lsb 数组，得到 8 / 12 这种垃圾值。
int _advanceOf(ByteData bd, _Ref hmtx, int gid, int numberOfHMetrics) {
  if (numberOfHMetrics <= 0) return 256;
  final g = gid < numberOfHMetrics ? gid : numberOfHMetrics - 1;
  final off = hmtx.offset + g * 4;
  if (off + 2 > hmtx.offset + hmtx.length) return 256;
  return bd.getUint16(off);
}

Uint8List _patch16(Uint8List src, _Ref ref, int at, int value) {
  final out = Uint8List.fromList(
    Uint8List.sublistView(src, ref.offset, ref.offset + ref.length),
  );
  ByteData.sublistView(out).setUint16(at, value);
  return out;
}

Uint8List _patchSigned16(Uint8List src, _Ref ref, int at, int value) {
  final out = Uint8List.fromList(
    Uint8List.sublistView(src, ref.offset, ref.offset + ref.length),
  );
  ByteData.sublistView(out).setInt16(at, value);
  return out;
}

/// 表目录 + 4 字节对齐 + checksum + head.checkSumAdjustment。
Uint8List _assemble(Map<String, Uint8List> tables) {
  final tags = tables.keys.toList(growable: false)..sort();
  final numTables = tags.length;
  var total = 12 + 16 * numTables;
  final offsets = <String, int>{};
  for (final tag in tags) {
    offsets[tag] = total;
    total += (tables[tag]!.length + 3) & ~3;
  }
  final out = Uint8List(total);
  final bd = ByteData.sublistView(out);
  bd.setUint32(0, 0x00010000);
  bd.setUint16(4, numTables);
  var pow2 = 1;
  var entrySelector = 0;
  while (pow2 * 2 <= numTables) {
    pow2 *= 2;
    entrySelector++;
  }
  bd.setUint16(6, pow2 * 16);
  bd.setUint16(8, entrySelector);
  bd.setUint16(10, numTables * 16 - pow2 * 16);
  for (var i = 0; i < numTables; i++) {
    final tag = tags[i];
    final data = tables[tag]!;
    final rec = 12 + i * 16;
    for (var k = 0; k < 4; k++) {
      out[rec + k] = tag.codeUnitAt(k);
    }
    bd.setUint32(rec + 4, _checksum(data));
    bd.setUint32(rec + 8, offsets[tag]!);
    bd.setUint32(rec + 12, data.length);
    out.setRange(offsets[tag]!, offsets[tag]! + data.length, data);
  }
  final headOffset = offsets['head'];
  if (headOffset == null) throw StateError('head 必须存在');
  var sum = 0;
  for (var i = 0; i < total; i += 4) {
    sum = (sum + bd.getUint32(i)) & 0xFFFFFFFF;
  }
  bd.setUint32(headOffset + 8, (0xB1B0AFBA - sum) & 0xFFFFFFFF);
  return out;
}

int _checksum(Uint8List data) {
  final padded = Uint8List((data.length + 3) & ~3);
  padded.setRange(0, data.length, data);
  final bd = ByteData.sublistView(padded);
  var sum = 0;
  for (var i = 0; i < padded.length; i += 4) {
    sum = (sum + bd.getUint32(i)) & 0xFFFFFFFF;
  }
  return sum;
}
