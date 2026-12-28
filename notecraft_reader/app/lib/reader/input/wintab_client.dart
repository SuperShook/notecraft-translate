/// WinTab 桥的**唯一** Dart 客户端（实验台与阅读区共用一份）。
///
/// 为什么必须有这一层：桥（windows/runner/wintab_bridge.cpp）只有一个，
/// 通道的 method handler 也只能挂一个；lab 里那份实现直接把状态存在
/// _InkPadState 的 16 个字段上，于是阅读区（正式链）根本读不到 —— 用户
/// 实测「接了个用不上的东西」。正式链的压力入口 pagedPressureOf 只看
/// Flutter 指针事件，而驱动勾掉 Windows Ink 后笔是以 **mouse** 身份上报的
/// （kind=mouse、pressure 无意义），于是阅读区永远返回 1.0，压感为 0。
///
/// 本类是单例：谁先 init 谁挂 handler，其他人订阅快照。切换通道时调
/// [setEnabled]，桥的开关与 UI 选择因此不会各说各话。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 桥的一包快照（值都是换算好的，消费者不再碰原始 PACKET）。
class WintabSample {
  const WintabSample({
    this.pressure,
    this.pressureRaw = 0,
    this.pressureMax = 8191,
    this.timeMs = 0,
    this.tiltDeg,
    this.azimuthDeg = 0,
    this.altitudeDeg = 0,
    this.locked = false,
    this.open = false,
    this.ok = false,
    this.packets = 0,
    this.maxSeen = 0,
    this.status = '',
  });

  /// 归一化压力 0..1（raw / 满量程）。null = 这一包没压力信息。
  final double? pressure;

  /// 原始压感值 0..8191（HUD 要看的就是它，不是百分比）。
  final int pressureRaw;
  final int pressureMax;

  /// 驱动时基的毫秒（速度计算用；与系统时钟不可比）。
  final int timeMs;

  /// 90 - altitude（度）。null = 桥没定位到倾斜字段。
  final double? tiltDeg;
  final double azimuthDeg;
  final double altitudeDeg;

  /// 字段探测已锁定（压力/时间/倾斜索引都定位了）。
  final bool locked;

  /// WTOpen 成功（和 locked 分开，才说清卡在哪一步）。
  final bool open;
  final bool ok;
  final int packets;

  /// 本次会话见过的最大原始压感值（证明 8192 级真的到了，而不是猜）。
  final int maxSeen;
  final String status;
}

/// 通道偏好（实验台的下拉写、正式链读）：落在 exe 同级 brush_params.json
/// 的 inkApi 键；文件不存在时默认 WinTab（桥不可用会自动退回 Ink）。
String readWintabPreference() {
  try {
    final File f = File(_paramsPath());
    if (!f.existsSync()) return 'winTab';
    final Object? j = jsonDecode(f.readAsStringSync());
    if (j is Map && j['inkApi'] is String) return j['inkApi'] as String;
  } catch (_) {}
  return 'winTab';
}

String _paramsPath() {
  final String? env = Platform.environment['NC_LAB_BRUSH_PARAMS'];
  if (env != null && env.trim().isNotEmpty) return env.trim();
  return File(Platform.resolvedExecutable).parent.path +
      Platform.pathSeparator +
      'brush_params.json';
}

class WintabClient {
  WintabClient._();

  static final WintabClient instance = WintabClient._();

  static const MethodChannel _channel = MethodChannel('notecraft/wintab');

  WintabSample sample = const WintabSample();

  /// 收到最后一包的本地时刻（判断「笔正在接触」用）。
  DateTime? lastSeenAt;

  /// 快照变化通知：实验台重绘 HUD、正式链重绘笔迹都用它。
  final ValueNotifier<int> tick = ValueNotifier<int>(0);

  bool _started = false;
  bool _enabled = false;
  bool get enabled => _enabled;

  // 引用计数曾计划用于「最后一个使用者才释放」，实测不可行：widget 测试里
  // 页面被反复重建、计数只增不减（pumpWidget 不 dispose 上一棵树），timer
  // 永远留在 pending —— flutter_test 直接判失败。现在 stop() 一律立即释放，
  // 下一次 start() 重新挂 handler / 重开轮询，代价只是一次 status IPC。

  /// 桥可用且已锁定 —— 只有这时才允许采信它的压力。
  bool get usable => sample.ok && sample.open && sample.locked;

  /// 启动：挂 handler + 问一次状态 + 开轮询。重复调用安全（单例只跑一次）。
  /// 启停代号：start() 里有 await，期间使用方可能已经 dispose（widget
  /// 测试必现 —— dispose 紧跟 pumpWidget，await 还没回来）。回来后再建
  /// Timer.periodic 就成了没人认领的 pending timer，flutter_test 直接判
  /// 失败，真机上则是页面关了还在发 IPC。所以恢复前必须核对代号。
  int _gen = 0;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    final int myGen = ++_gen;
    _channel.setMethodCallHandler(_onCall);
    // 按偏好开启：实验台的下拉是唯一写入口，正式链只读，两边不会各说各话。
    await setEnabled(readWintabPreference() != 'windowsInk');
    await _refresh();
    if (!_started || _gen != myGen) return;
    _startPolling();
  }

  /// 通道选择变了（WinTab / Windows Ink）：告诉桥要不要上报。
  Future<void> setEnabled(bool on) async {
    _enabled = on;
    try {
      await _channel.invokeMethod<Object>(
          'enable', <String, Object>{'on': on});
    } catch (_) {
      // 桥没有 enable 也不影响：默认就是开的。
    }
  }

  /// 落墨可用的压力：桥锁定、这一包有压力、且**刚刚还有包在来**时才给值。
  ///
  /// 新鲜度窗口 250ms：驱动 200Hz 出包，笔一停投递就停；超过窗口说明笔已
  /// 离开板面，此时必须回退到指针事件自己的压力，否则最后一包的余值会把
  /// 后续不该变粗的线一直按着画粗（鼠标透传的 hover 包同样不能污染）。
  double? pressureNow() {
    if (!usable || !_enabled) return null;
    final DateTime? at = lastSeenAt;
    if (at == null) return null;
    if (DateTime.now().difference(at).inMilliseconds > 250) return null;
    final double? p = sample.pressure;
    if (p == null || !p.isFinite || p <= 0.001) return null;
    return p.clamp(0.0, 1.0);
  }

  /// 当前倾斜（度，90-altitude 换算好的）；同样带新鲜度窗口。
  double? tiltDegNow() {
    if (!usable || !_enabled) return null;
    final DateTime? at = lastSeenAt;
    if (at == null) return null;
    if (DateTime.now().difference(at).inMilliseconds > 250) return null;
    return sample.tiltDeg;
  }

  Future<void> _onCall(MethodCall m) async {
    try {
      if (m.method == 'sample') {
        final Object? a = m.arguments;
        if (a is! Map) return;
        sample = WintabSample(
          pressure: (a['pressure'] as num?)?.toDouble(),
          pressureRaw: (a['pressureRaw'] as num?)?.toInt() ?? 0,
          pressureMax: (a['pressureMax'] as num?)?.toInt() ?? 8191,
          timeMs: (a['timeMs'] as num?)?.toInt() ?? 0,
          tiltDeg: (a['tiltDeg'] as num?)?.toDouble(),
          azimuthDeg: (a['azimuthDeg'] as num?)?.toDouble() ?? 0,
          altitudeDeg: (a['altitudeDeg'] as num?)?.toDouble() ?? 0,
          locked: sample.locked || (a['locked'] == true),
          open: true,
          ok: true,
          packets: sample.packets,
          maxSeen: sample.maxSeen,
          status: sample.status,
        );
        lastSeenAt = DateTime.now();
        tick.value++;
        return;
      }
      if (m.method == 'status') {
        final Object? a = m.arguments;
        if (a is! Map) return;
        sample = WintabSample(
          pressure: sample.pressure,
          pressureRaw: sample.pressureRaw,
          pressureMax: (a['pressureMax'] as num?)?.toInt() ?? 8191,
          timeMs: sample.timeMs,
          tiltDeg: sample.tiltDeg,
          azimuthDeg: sample.azimuthDeg,
          altitudeDeg: sample.altitudeDeg,
          locked: a['locked'] == true,
          open: a['open'] == true,
          ok: a['ok'] == true,
          packets: (a['samples'] as num?)?.toInt() ?? sample.packets,
          maxSeen: (a['maxSeen'] as num?)?.toInt() ?? sample.maxSeen,
          status: (a['status'] ?? '').toString(),
        );
        tick.value++;
      }
    } catch (err) {
      debugPrint('WintabClient _onCall: $err');
    }
  }

  Future<void> _refresh() async {
    try {
      final Object? r = await _channel.invokeMethod<Object>('status');
      if (r is Map) {
        await _onCall(const MethodCall('status'));
        sample = WintabSample(
          pressure: sample.pressure,
          pressureRaw: sample.pressureRaw,
          pressureMax: (r['pressureMax'] as num?)?.toInt() ?? 8191,
          timeMs: sample.timeMs,
          tiltDeg: sample.tiltDeg,
          azimuthDeg: sample.azimuthDeg,
          altitudeDeg: sample.altitudeDeg,
          locked: r['locked'] == true,
          open: r['open'] == true,
          ok: r['ok'] == true,
          packets: (r['samples'] as num?)?.toInt() ?? 0,
          maxSeen: (r['maxSeen'] as num?)?.toInt() ?? 0,
          status: (r['status'] ?? '').toString(),
        );
        tick.value++;
        return;
      }
      sample = WintabSample(ok: false, status: '桥未响应');
    } catch (err) {
      sample = WintabSample(ok: false, status: '不可用：$err');
    }
    tick.value++;
  }

  Timer? _poll;
  void _startPolling() {
    if (_poll != null) return;
    // 2 秒一次状态刷新：让「探测中 N 包」这种计数会自己动（之前只有启动时
    // 问过一次，用户看到的包数永远停在 0）。
    _poll = Timer.periodic(const Duration(seconds: 2), (Timer t) async {
      if (!_enabled) return;
      await _refresh();
    });
  }

  /// 使用方 dispose 时调用：**立即**停轮询 + 摘 handler（见上面注释）。
  void stop() {
    _gen++;
    _poll?.cancel();
    _poll = null;
    _channel.setMethodCallHandler(null);
    _started = false;
  }

  void dispose() => stop();
}
