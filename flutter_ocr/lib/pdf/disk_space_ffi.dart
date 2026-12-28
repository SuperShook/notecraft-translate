// 磁盘剩余空间：dart:ffi 直接问 Windows（kernel32!GetDiskFreeSpaceExW）。
//
// 为什么不用外部进程量空间：
//   * 外挂的命令行卷工具（第一版用的就是它）在普通用户下直接「错误 5: 拒绝访问」
//     （本机实测），只有管理员能用；
//   * 退到「起一个外壳进程去问 .NET 的 DriveInfo」那版普通用户确实能用，但代价是
//     GUI 里闪一个控制台窗口（0.3–0.5s），而且「桌面应用去起外壳进程」是杀毒软件
//     最典型的可疑行为之一（本机用户已经因此收到过告警）。
// GetDiskFreeSpaceExW 就在 kernel32 里，普通用户权限就够：不建进程、不建窗口、
// 不碰注册表，一次调用微秒级。
//
// 拿不到就返回 null —— 上层按「不知道」跳过空间检查，绝不用假数据挡用户；
// 真写满时 errno=28/112 仍由 translateIoError 翻成人话。
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// BOOL GetDiskFreeSpaceExW(LPCWSTR, PULONG64, PULONG64, PULONG64)
/// BOOL 是 4 字节 int（不是 C 的 _Bool），所以 native 侧是 Int32。
typedef _GetDiskFreeSpaceExWNative = Int32 Function(
  Pointer<Utf16> lpDirectoryName,
  Pointer<Uint64> lpFreeBytesAvailableToCaller,
  Pointer<Uint64> lpTotalNumberOfBytes,
  Pointer<Uint64> lpTotalNumberOfFreeBytes,
);
typedef _GetDiskFreeSpaceExWDart = int Function(
  Pointer<Utf16> lpDirectoryName,
  Pointer<Uint64> lpFreeBytesAvailableToCaller,
  Pointer<Uint64> lpTotalNumberOfBytes,
  Pointer<Uint64> lpTotalNumberOfFreeBytes,
);

/// DWORD GetLastError()——只用来解释「为什么拿不到」，不参与取值。
typedef _GetLastErrorNative = Uint32 Function();
typedef _GetLastErrorDart = int Function();

/// 一个卷的空间账目。[freeBytesAvailable] 是**当前用户**可用字节（配额已算进去），
/// 和「外壳进程问 .NET」那版取的是同一个量（DriveInfo.AvailableFreeSpace）。
class DiskSpace {
  const DiskSpace({
    required this.freeBytesAvailable,
    required this.totalBytes,
    required this.totalFreeBytes,
  });

  /// 当前用户还能用的字节数。
  final int freeBytesAvailable;

  /// 卷总量。
  final int totalBytes;

  /// 卷上空闲的总字节数（含别的用户/系统预留）。
  final int totalFreeBytes;

  @override
  String toString() => 'free=$freeBytesAvailable total=$totalBytes '
      'totalFree=$totalFreeBytes';
}

/// 真正发起过多少次 GetDiskFreeSpaceExW（缓存命中不涨）。测试用它证明「每卷只查
/// 一次」，产品代码不读它。
int diskSpaceQueryCount = 0;

/// 上一次调用失败时的 GetLastError（0 = 没失败过，或不是 Windows）。
/// 只用于日志/排查：降级路径的行为永远是「返回 null」。
int lastDiskSpaceError = 0;

/// kernel32 绑定只在第一次用到时加载；加载失败就永久降级（不反复抛）。
class _Kernel32 {
  _Kernel32(this.getDiskFreeSpaceExW, this.getLastError);

  final _GetDiskFreeSpaceExWDart getDiskFreeSpaceExW;
  final _GetLastErrorDart getLastError;
}

_Kernel32? _kernel32;
bool _kernel32Loaded = false;

_Kernel32? _loadKernel32() {
  if (_kernel32Loaded) {
    return _kernel32;
  }
  _kernel32Loaded = true;
  if (!Platform.isWindows) {
    return null;
  }
  try {
    final DynamicLibrary lib = DynamicLibrary.open('kernel32.dll');
    _kernel32 = _Kernel32(
      lib.lookupFunction<_GetDiskFreeSpaceExWNative, _GetDiskFreeSpaceExWDart>(
        'GetDiskFreeSpaceExW',
      ),
      lib.lookupFunction<_GetLastErrorNative, _GetLastErrorDart>('GetLastError'),
    );
  } on Object {
    _kernel32 = null;
  }
  return _kernel32;
}

/// 反斜杠。Dart 的 raw 字符串不能以反斜杠结尾（`r'\'` 直接 unterminated），
/// 所以反斜杠一律走这个常量，不在字面量里拼。
const String _bs = '\u005C';

final RegExp _driveLetter = RegExp(r'^[A-Za-z]:');

/// 把任意文件/目录路径规范成 GetDiskFreeSpaceExW 要的形式：**同卷的目录、以反斜杠
/// 结尾**（`E:\书\x.pdf` -> `E:\书\`；`E:\书` -> `E:\书\`；
/// `E:\` -> `E:\`）。
///
/// 返回 null 的三种情况（都意味着「这个路径不拿来做空间探测」）：
///   * 空串；
///   * 相对路径 / 无盘符路径——调用方应先 absolute；
///   * UNC 路径（双反斜杠开头，如 \\server\share\…）。**故意不支持**：
///     离线或挂死的 SMB 共享会让这个同步调用卡十几秒（TCP 超时），预检里卡住比
///     跳过空间检查更糟。
///
/// 纯字符串运算，不碰磁盘：末段带不带 `.` 只影响「这一层当文件还是当目录」——
/// 空间是**卷**的属性，两种取舍问出来的数字一样。
String? volumeDirectoryOfPath(String path) {
  if (path.isEmpty) {
    return null;
  }
  String p = path.replaceAll('/', _bs);
  if (p.startsWith(_bs)) {
    // 单反斜杠开头 = 当前盘根；双反斜杠 = UNC。两种都不在这里处理。
    return null;
  }
  if (!_driveLetter.hasMatch(p)) {
    return null;
  }
  int end = p.length;
  while (end > 2 && p.codeUnitAt(end - 1) == 0x5C) {
    end--;
  }
  p = p.substring(0, end);
  if (p.length <= 2) {
    return p + _bs;
  }
  final int slash = p.lastIndexOf(_bs);
  final String tail = p.substring(slash + 1);
  final String dir = tail.contains('.') && slash > 2 ? p.substring(0, slash) : p;
  return dir + _bs;
}

/// 盘符根（`E:\`）；认不出来返回 null。
String? _driveRootOfPath(String path) {
  if (path.isEmpty) {
    return null;
  }
  final String p = path.replaceAll('/', _bs);
  if (p.startsWith(_bs) || !_driveLetter.hasMatch(p)) {
    return null;
  }
  return p.substring(0, 2) + _bs;
}

/// 按卷缓存：`E:` 只问一次，之后零 syscall。探测失败也缓存（null），免得每次
/// 预检都去撞同一个失败。
final Map<String, DiskSpace?> _cache = <String, DiskSpace?>{};

/// 目标路径所在卷的空间账目。非 Windows / UNC / 调用失败一律 null。
DiskSpace? diskSpaceOfPath(String path) {
  final String? dir = volumeDirectoryOfPath(path);
  final String? root = _driveRootOfPath(path);
  if (dir == null || root == null) {
    return null;
  }
  final String key = root.toUpperCase();
  if (_cache.containsKey(key)) {
    return _cache[key];
  }
  // 先问「目标目录本身」（目录还不存在时 GetDiskFreeSpaceExW 会失败），再退到
  // 盘符根——空间是卷的属性，盘符根的答案一样对。
  DiskSpace? space = _query(dir);
  if (space == null && dir != root) {
    space = _query(root);
  }
  _cache[key] = space;
  return space;
}

/// 只要剩余字节（预检用的就是这个）。拿不到 -> null -> 跳过空间检查。
int? freeBytesAvailableOfPath(String path) =>
    diskSpaceOfPath(path)?.freeBytesAvailable;

/// 单次 GetDiskFreeSpaceExW。宽字符 + 以反斜杠结尾的目录由调用方保证。
DiskSpace? _query(String directory) {
  final _Kernel32? k = _loadKernel32();
  if (k == null) {
    return null;
  }
  final Pointer<Uint64> freeToCaller = calloc<Uint64>();
  final Pointer<Uint64> total = calloc<Uint64>();
  final Pointer<Uint64> totalFree = calloc<Uint64>();
  Pointer<Utf16>? name;
  try {
    name = directory.toNativeUtf16(allocator: calloc);
    diskSpaceQueryCount++;
    final int ok = k.getDiskFreeSpaceExW(name, freeToCaller, total, totalFree);
    if (ok == 0) {
      lastDiskSpaceError = k.getLastError();
      return null;
    }
    lastDiskSpaceError = 0;
    final int totalBytes = total.value;
    final int totalFreeBytes = totalFree.value;
    int freeAvailable = freeToCaller.value;
    // Uint64 超过 2^63 会在 VM 里读成负数——现实中没有这么大的卷，出现就是脏数据。
    if (totalBytes <= 0 || totalFreeBytes < 0 || freeAvailable < 0) {
      return null;
    }
    if (freeAvailable > totalBytes) {
      freeAvailable = totalBytes;
    }
    return DiskSpace(
      freeBytesAvailable: freeAvailable,
      totalBytes: totalBytes,
      totalFreeBytes: totalFreeBytes,
    );
  } on Object {
    return null;
  } finally {
    calloc.free(freeToCaller);
    calloc.free(total);
    calloc.free(totalFree);
    if (name != null) {
      calloc.free(name);
    }
  }
}
