import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter_ocr/system/cpu_topology_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

/// 造一条 SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX：
/// 头 8 字节 = {Relationship, Size}，处理器核记录里 +8=Flags、+9=EfficiencyClass。
Uint8List _record(int relationship, int size, int efficiencyClass) {
  final Uint8List b = Uint8List(size);
  final ByteData bd = ByteData.sublistView(b);
  bd.setUint32(0, relationship, Endian.little);
  bd.setUint32(4, size, Endian.little);
  if (size > 9) {
    b[9] = efficiencyClass;
  }
  return b;
}

Uint8List _join(List<Uint8List> parts) {
  final BytesBuilder bb = BytesBuilder(copy: false);
  for (final Uint8List p in parts) {
    bb.add(p);
  }
  return bb.toBytes();
}

void main() {
  group('parseProcessorCoreRecords', () {
    test('纯同构：每核一条记录，非核记录跳过', () {
      final Uint8List bytes = _join(<Uint8List>[
        for (int i = 0; i < 6; i++) _record(0, 48, 0),
        _record(1, 24, 0), // RelationNumaNode：不是核，不能计入
        _record(2, 40, 0), // RelationCache
      ]);
      final ProcessorCoreRecords r = parseProcessorCoreRecords(bytes);
      expect(r.cores, 6);
      expect(r.hybrid, isFalse);
      expect(r.performanceCores, 6);
      expect(r.efficiencyCores, 0);
    });

    test('大小核：两档 EfficiencyClass 分别计数，数值大的是性能核', () {
      final Uint8List bytes = _join(<Uint8List>[
        for (int i = 0; i < 8; i++) _record(0, 48, 1), // 8 性能核
        for (int i = 0; i < 4; i++) _record(0, 48, 0), // 4 能效核
      ]);
      final ProcessorCoreRecords r = parseProcessorCoreRecords(bytes);
      expect(r.cores, 12);
      expect(r.hybrid, isTrue);
      expect(r.performanceCores, 8);
      expect(r.efficiencyCores, 4);
    });

    test('记录被截断：只返回能完整解析的部分，不猜', () {
      final Uint8List good = _record(0, 48, 0);
      final Uint8List truncated = _record(0, 48, 0).sublist(0, 20);
      final ProcessorCoreRecords r = parseProcessorCoreRecords(
        _join(<Uint8List>[good, good, truncated]),
      );
      expect(r.cores, 2);
    });

    test('空缓冲：0 核，不抛异常', () {
      final ProcessorCoreRecords r = parseProcessorCoreRecords(Uint8List(0));
      expect(r.cores, 0);
    });
  });

  group('CpuTopology.summary', () {
    test('同构：逻辑 / 物理', () {
      const CpuTopology t = CpuTopology(logicalCores: 12, physicalCores: 6);
      expect(t.summary, '本机 12 逻辑核 · 6 物理核');
    });

    test('大小核：多一档括号说明', () {
      const CpuTopology t = CpuTopology(
        logicalCores: 20,
        physicalCores: 12,
        performanceCores: 8,
        efficiencyCores: 4,
        hybrid: true,
      );
      expect(t.summary, '本机 20 逻辑核 · 12 物理核（8 性能 + 4 能效）');
    });

    test('探测失败：标注估算', () {
      final CpuTopology t = CpuTopology.estimate(16);
      expect(t.estimated, isTrue);
      expect(t.physicalCores, 8);
      expect(t.summary, contains('估算'));
    });
  });

  test('真机：逻辑核数与 Platform 一致，物理核介于 1 与逻辑之间', () {
    final CpuTopology t = detectCpuTopology();
    expect(t.logicalCores, Platform.numberOfProcessors);
    expect(t.physicalCores, greaterThan(0));
    expect(t.physicalCores, lessThanOrEqualTo(t.logicalCores));
    // ignore: avoid_print
    print('真机拓扑: ' + t.summary + ' hybrid=' + t.hybrid.toString());
  });
}
