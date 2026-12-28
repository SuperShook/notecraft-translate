// CPU 拓扑：逻辑核数、物理核数、以及混合架构（大小核）下的两档划分。
//
// 为什么要 FFI：Dart 只有 Platform.numberOfProcessors（= 逻辑处理器数），
// 拿不到物理核数；而「自动」线程数取决于物理核，界面必须如实显示两者。
// 英特尔 12 代以后的大小核在 GetLogicalProcessorInformationEx 里体现为
// PROCESSOR_RELATIONSHIP.EfficiencyClass 两档（数值越大越强）。
import 'dart:ffi';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// LOGICAL_PROCESSOR_RELATIONSHIP.RelationProcessorCore。
const int relationProcessorCore = 0;

/// 一条 PROCESSOR_RELATIONSHIP 记录里 EfficiencyClass 的字节偏移：
/// 头部 {DWORD Relationship; DWORD Size;} = 8，再 Flags(1) = 8、EfficiencyClass(1) = 9。
const int _efficiencyClassOffset = 9;

/// 解析 GetLogicalProcessorInformationEx 返回的记录数组。
///
/// 只关心处理器核记录（relationship == 0）：每条 = 一个物理核，
/// EfficiencyClass 相同的一档在混合架构下就是「能效核」或「性能核」。
ProcessorCoreRecords parseProcessorCoreRecords(Uint8List bytes) {
  final Map<int, int> hist = <int, int>{};
  int cores = 0;
  int offset = 0;
  while (offset + 8 <= bytes.length) {
    final ByteData bd = ByteData.sublistView(bytes, offset, offset + 8);
    final int relationship = bd.getUint32(0, Endian.little);
    final int size = bd.getUint32(4, Endian.little);
    if (size < 8 || offset + size > bytes.length) {
      break; // 结构不完整：只返回已解析的部分，绝不猜。
    }
    if (relationship == relationProcessorCore) {
      cores++;
      final int eff = size > _efficiencyClassOffset
          ? bytes[offset + _efficiencyClassOffset]
          : 0;
      hist[eff] = (hist[eff] ?? 0) + 1;
    }
    offset += size;
  }
  return ProcessorCoreRecords(cores, hist);
}

/// 处理器核记录的解析结果。
class ProcessorCoreRecords {
  const ProcessorCoreRecords(this.cores, this.perEfficiencyClass);

  /// 物理核数。
  final int cores;

  /// EfficiencyClass → 该档的核数。
  final Map<int, int> perEfficiencyClass;

  /// 混合架构：存在两档以上且核数都 > 0。
  bool get hybrid => perEfficiencyClass.length > 1;

  /// EfficiencyClass 最大的一档 = 性能核。
  int get performanceCores => hybrid
      ? perEfficiencyClass.entries
          .reduce((a, b) => a.key >= b.key ? a : b)
          .value
      : cores;

  /// 其余档 = 能效核。
  int get efficiencyCores => hybrid ? cores - performanceCores : 0;
}

/// 本机 CPU 拓扑。
class CpuTopology {
  const CpuTopology({
    required this.logicalCores,
    required this.physicalCores,
    this.performanceCores = 0,
    this.efficiencyCores = 0,
    this.hybrid = false,
    this.estimated = false,
  });

  /// 逻辑处理器数（含超线程），用于线程下拉的上限。
  final int logicalCores;

  /// 物理核数；[estimated] 为 true 时是按「逻辑数一半」估的。
  final int physicalCores;

  final int performanceCores;
  final int efficiencyCores;

  /// 大小核混合架构。
  final bool hybrid;

  /// FFI 拿不到，退回估算值。
  final bool estimated;

  /// 一行给人看的说明。
  String get summary {
    final String base =
        '本机 ' + logicalCores.toString() + ' 逻辑核 · ' + physicalCores.toString() + ' 物理核';
    if (!hybrid) {
      return estimated ? base + '（估算）' : base;
    }
    return base +
        '（' +
        performanceCores.toString() +
        ' 性能 + ' +
        efficiencyCores.toString() +
        ' 能效）';
  }

  /// 探测失败时的估算：物理核 ≈ 逻辑核一半（超线程的典型比例）。
  static CpuTopology estimate(int logicalCores) {
    final int logical = logicalCores > 0 ? logicalCores : 1;
    final int physical = logical > 1 ? logical ~/ 2 : logical;
    return CpuTopology(
      logicalCores: logical,
      physicalCores: physical,
      estimated: true,
    );
  }
}

typedef _GetLpiExNative = Int32 Function(Uint32, Pointer<Void>, Pointer<Uint32>);
typedef _GetLpiExDart = int Function(int, Pointer<Void>, Pointer<Uint32>);

/// 读本机拓扑；Windows 走 kernel32，其它平台或失败时退回估算。
CpuTopology detectCpuTopology() {
  final int logical = _logicalCount();
  if (!Platform.isWindows) {
    return CpuTopology.estimate(logical);
  }
  final ProcessorCoreRecords? records = _readCoreRecords();
  if (records == null || records.cores <= 0) {
    return CpuTopology.estimate(logical);
  }
  return CpuTopology(
    logicalCores: logical > 0 ? logical : records.cores,
    physicalCores: records.cores,
    performanceCores: records.performanceCores,
    efficiencyCores: records.efficiencyCores,
    hybrid: records.hybrid,
  );
}

int _logicalCount() {
  final int n = Platform.numberOfProcessors;
  if (n > 0) {
    return n;
  }
  return int.tryParse(Platform.environment['NUMBER_OF_PROCESSORS'] ?? '') ?? 1;
}

ProcessorCoreRecords? _readCoreRecords() {
  try {
    final DynamicLibrary lib = DynamicLibrary.open('kernel32.dll');
    final _GetLpiExDart fn = lib.lookupFunction<_GetLpiExNative, _GetLpiExDart>(
      'GetLogicalProcessorInformationEx',
    );
    final Pointer<Uint32> need = calloc<Uint32>();
    Pointer<Uint8>? buf;
    try {
      fn(relationProcessorCore, nullptr, need);
      final int len = need.value;
      if (len == 0) {
        return null;
      }
      buf = calloc<Uint8>(len);
      if (fn(relationProcessorCore, buf.cast<Void>(), need) == 0) {
        return null;
      }
      final int got = need.value <= len ? need.value : len;
      final Pointer<Uint8> filled = buf;
      return parseProcessorCoreRecords(filled.asTypedList(got).sublist(0));
    } finally {
      if (buf != null) {
        calloc.free(buf);
      }
      calloc.free(need);
    }
  } on Object {
    return null; // 离线可用优先：探测失败也不能挡住用户。
  }
}
