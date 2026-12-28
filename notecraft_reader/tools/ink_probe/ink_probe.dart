// 手写/墨迹可行性探针：纯 dart:ffi，不建 Flutter 窗口，不碰 app\build 与 .dart_tool。
//
// 用法（cwd = H:\DSH workspace\notecraft）：
//   dart run tools\ink_probe\ink_probe.dart caps      只读系统能力（数字化仪 / 指针 API / 计时精度）
//   dart run tools\ink_probe\ink_probe.dart pointer   真开一个 Win32 窗口收 WM_POINTER（合成鼠标触发，2.5s 后自毁）
//
// 目的：回答「这台机器有没有笔数字化仪、Windows 指针 API 在不在、计时精度够不够测 8 ms、
// 以及纯 Dart 能不能自己收 WM_POINTER」。
import 'dart:ffi';
import 'dart:io';

final DynamicLibrary _user32 = DynamicLibrary.open('user32.dll');
final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');
final DynamicLibrary _ntdll = DynamicLibrary.open('ntdll.dll');
final DynamicLibrary _winmm = DynamicLibrary.open('winmm.dll');
final DynamicLibrary _ucrt = DynamicLibrary.open('ucrtbase.dll');

typedef _CallocNative = Pointer<Void> Function(IntPtr, IntPtr);
typedef _CallocDart = Pointer<Void> Function(int, int);
typedef _FreeNative = Void Function(Pointer<Void>);
typedef _FreeDart = void Function(Pointer<Void>);
typedef _GetSystemMetricsNative = Int32 Function(Int32);
typedef _GetSystemMetricsDart = int Function(int);
typedef _LoadLibraryNative = Pointer<Void> Function(Pointer<Uint16>);
typedef _LoadLibraryDart = Pointer<Void> Function(Pointer<Uint16>);
typedef _GetProcAddressNative = Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>);
typedef _GetProcAddressDart = Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>);
typedef _GetPointerDevicesNative = Int32 Function(Pointer<Uint32>, Pointer<Void>);
typedef _GetPointerDevicesDart = int Function(Pointer<Uint32>, Pointer<Void>);
typedef _GetPointerInfoNative = Int32 Function(Uint32, Pointer<Void>);
typedef _GetPointerInfoDart = int Function(int, Pointer<Void>);
typedef _QueryPerfNative = Int32 Function(Pointer<Int64>);
typedef _QueryPerfDart = int Function(Pointer<Int64>);
typedef _NtQueryTimerResNative = Int32 Function(Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>);
typedef _NtQueryTimerResDart = int Function(Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>);
typedef _RtlGetVersionNative = Int32 Function(Pointer<Void>);
typedef _RtlGetVersionDart = int Function(Pointer<Void>);
typedef _TimeGetDevCapsNative = Int32 Function(Pointer<Void>, Int32);
typedef _TimeGetDevCapsDart = int Function(Pointer<Void>, int);
typedef _GetModuleHandleNative = Pointer<Void> Function(Pointer<Uint16>);
typedef _GetModuleHandleDart = Pointer<Void> Function(Pointer<Uint16>);
typedef _RegisterClassNative = Uint16 Function(Pointer<Void>);
typedef _RegisterClassDart = int Function(Pointer<Void>);
typedef _CreateWindowExNative = Pointer<Void> Function(Uint32, Pointer<Uint16>, Pointer<Uint16>, Uint32, Int32, Int32, Int32, Int32, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _CreateWindowExDart = Pointer<Void> Function(int, Pointer<Uint16>, Pointer<Uint16>, int, int, int, int, int, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _GetLastErrorNative = Uint32 Function();
typedef _GetLastErrorDart = int Function();
typedef _SimpleHwndNative = Int32 Function(Pointer<Void>);
typedef _SimpleHwndDart = int Function(Pointer<Void>);
typedef _PeekMessageNative = Int32 Function(Pointer<Void>, Pointer<Void>, Uint32, Uint32, Uint32);
typedef _PeekMessageDart = int Function(Pointer<Void>, Pointer<Void>, int, int, int);
typedef _TranslateNative = Int32 Function(Pointer<Void>);
typedef _TranslateDart = int Function(Pointer<Void>);
typedef _SetCursorPosNative = Int32 Function(Int32, Int32);
typedef _SetCursorPosDart = int Function(int, int);
typedef _GetCursorPosNative = Int32 Function(Pointer<Void>);
typedef _GetCursorPosDart = int Function(Pointer<Void>);
typedef _MouseEventNative = Void Function(Uint32, Uint32, Uint32, Uint32, UintPtr);
typedef _MouseEventDart = void Function(int, int, int, int, int);

final _CallocDart _calloc = _ucrt.lookupFunction<_CallocNative, _CallocDart>('calloc');
final _FreeDart _free = _ucrt.lookupFunction<_FreeNative, _FreeDart>('free');
final _GetSystemMetricsDart _getSystemMetrics =
    _user32.lookupFunction<_GetSystemMetricsNative, _GetSystemMetricsDart>('GetSystemMetrics');
final _GetPointerDevicesDart _getPointerDevices =
    _user32.lookupFunction<_GetPointerDevicesNative, _GetPointerDevicesDart>('GetPointerDevices');
final _GetPointerInfoDart _getPointerInfo =
    _user32.lookupFunction<_GetPointerInfoNative, _GetPointerInfoDart>('GetPointerInfo');
final _LoadLibraryDart _loadLibrary =
    _kernel32.lookupFunction<_LoadLibraryNative, _LoadLibraryDart>('LoadLibraryW');
final _GetProcAddressDart _getProcAddress =
    _kernel32.lookupFunction<_GetProcAddressNative, _GetProcAddressDart>('GetProcAddress');
final _QueryPerfDart _queryPerfFreq =
    _kernel32.lookupFunction<_QueryPerfNative, _QueryPerfDart>('QueryPerformanceFrequency');
final _QueryPerfDart _queryPerfCounter =
    _kernel32.lookupFunction<_QueryPerfNative, _QueryPerfDart>('QueryPerformanceCounter');
final _GetModuleHandleDart _getModuleHandle =
    _kernel32.lookupFunction<_GetModuleHandleNative, _GetModuleHandleDart>('GetModuleHandleW');
final _NtQueryTimerResDart _ntQueryTimerRes =
    _ntdll.lookupFunction<_NtQueryTimerResNative, _NtQueryTimerResDart>('NtQueryTimerResolution');
final _RtlGetVersionDart _rtlGetVersion =
    _ntdll.lookupFunction<_RtlGetVersionNative, _RtlGetVersionDart>('RtlGetVersion');

Pointer<T> _alloc<T extends NativeType>(int bytes) => _calloc(bytes, 1).cast<T>();
void _release(Pointer<NativeType> p) => _free(p.cast<Void>());

Pointer<Uint16> _wstr(String s) {
  final p = _alloc<Uint16>((s.length + 1) * 2);
  for (int i = 0; i < s.length; i++) {
    p[i] = s.codeUnitAt(i);
  }
  p[s.length] = 0;
  return p;
}

Pointer<Uint8> _astr(String s) {
  final p = _alloc<Uint8>(s.length + 1);
  for (int i = 0; i < s.length; i++) {
    p[i] = s.codeUnitAt(i);
  }
  p[s.length] = 0;
  return p;
}

String _fromW(Array<Uint16> a, int maxUnits) {
  final buf = <int>[];
  for (int i = 0; i < maxUnits; i++) {
    final u = a[i];
    if (u == 0) break;
    buf.add(u);
  }
  return String.fromCharCodes(buf);
}

String _hex(int v) {
  final s = v.toRadixString(16).toUpperCase();
  return '0x' + (s.length.isOdd ? '0' + s : s);
}

final class POINTER_DEVICE_INFO extends Struct {
  @Uint32()
  external int displayOrientation;
  external Pointer<Void> device;
  @Uint32()
  external int pointerDeviceType;
  external Pointer<Void> monitor;
  @Uint32()
  external int startingCursorId;
  @Uint16()
  external int maxActiveContacts;
  @Array(520)
  external Array<Uint16> productString;
}

final class RTL_OSVERSIONINFOW extends Struct {
  @Uint32()
  external int dwOSVersionInfoSize;
  @Uint32()
  external int dwMajorVersion;
  @Uint32()
  external int dwMinorVersion;
  @Uint32()
  external int dwBuildNumber;
  @Uint32()
  external int dwPlatformId;
  @Array(128)
  external Array<Uint16> szCSDVersion;
}

final class TIMECAPS extends Struct {
  @Uint32()
  external int wPeriodMin;
  @Uint32()
  external int wPeriodMax;
}

final class WNDCLASSW extends Struct {
  @Uint32()
  external int style;
  external Pointer<Void> lpfnWndProc;
  @Int32()
  external int cbClsExtra;
  @Int32()
  external int cbWndExtra;
  external Pointer<Void> hInstance;
  external Pointer<Void> hIcon;
  external Pointer<Void> hCursor;
  external Pointer<Void> hbrBackground;
  external Pointer<Uint16> lpszMenuName;
  external Pointer<Uint16> lpszClassName;
}

final class WNDCLASSEXW extends Struct {
  @Uint32()
  external int cbSize;
  @Uint32()
  external int style;
  external Pointer<Void> lpfnWndProc;
  @Int32()
  external int cbClsExtra;
  @Int32()
  external int cbWndExtra;
  external Pointer<Void> hInstance;
  external Pointer<Void> hIcon;
  external Pointer<Void> hCursor;
  external Pointer<Void> hbrBackground;
  external Pointer<Uint16> lpszMenuName;
  external Pointer<Uint16> lpszClassName;
  external Pointer<Void> hIconSm;
}

final class POINT extends Struct {
  @Int32()
  external int x;
  @Int32()
  external int y;
}

final class MSG extends Struct {
  external Pointer<Void> hwnd;
  @Uint32()
  external int message;
  @UintPtr()
  external int wParam;
  @IntPtr()
  external int lParam;
  @Uint32()
  external int time;
  @Int32()
  external int ptX;
  @Int32()
  external int ptY;
  @Uint32()
  external int lPrivate;
}

// POINTER_INFO（winuser.h）字段顺序不能改；sizeof 实测 96。
final class POINTER_INFO extends Struct {
  @Uint32()
  external int pointerType;
  @Uint32()
  external int pointerId;
  @Uint32()
  external int frameId;
  @Uint32()
  external int pointerFlags;
  external Pointer<Void> sourceDevice;
  external Pointer<Void> hwndTarget;
  @Int32()
  external int ptPixelX;
  @Int32()
  external int ptPixelY;
  @Int32()
  external int ptHimetricX;
  @Int32()
  external int ptHimetricY;
  @Int32()
  external int ptPixelRawX;
  @Int32()
  external int ptPixelRawY;
  @Int32()
  external int ptHimetricRawX;
  @Int32()
  external int ptHimetricRawY;
  @Uint32()
  external int dwTime;
  @Uint32()
  external int historyCount;
  @Int32()
  external int inputData;
  @Uint32()
  external int dwKeyStates;
  @Uint64()
  external int performanceCount;
  @Int32()
  external int buttonChangeType;
}

// POINTER_PEN_INFO = POINTER_INFO + penFlags/penMask/pressure/rotation/tiltX/tiltY（实测 120）。
final class POINTER_PEN_INFO extends Struct {
  @Uint32()
  external int pointerType;
  @Uint32()
  external int pointerId;
  @Uint32()
  external int frameId;
  @Uint32()
  external int pointerFlags;
  external Pointer<Void> sourceDevice;
  external Pointer<Void> hwndTarget;
  @Int32()
  external int ptPixelX;
  @Int32()
  external int ptPixelY;
  @Int32()
  external int ptHimetricX;
  @Int32()
  external int ptHimetricY;
  @Int32()
  external int ptPixelRawX;
  @Int32()
  external int ptPixelRawY;
  @Int32()
  external int ptHimetricRawX;
  @Int32()
  external int ptHimetricRawY;
  @Uint32()
  external int dwTime;
  @Uint32()
  external int historyCount;
  @Int32()
  external int inputData;
  @Uint32()
  external int dwKeyStates;
  @Uint64()
  external int performanceCount;
  @Int32()
  external int buttonChangeType;
  @Uint32()
  external int penFlags;
  @Uint32()
  external int penMask;
  @Uint32()
  external int pressure;
  @Uint32()
  external int rotation;
  @Int32()
  external int tiltX;
  @Int32()
  external int tiltY;
}

void cmdCaps() {
  print('■ Windows 版本（RtlGetVersion）');
  final osv = _alloc<RTL_OSVERSIONINFOW>(sizeOf<RTL_OSVERSIONINFOW>());
  osv.ref.dwOSVersionInfoSize = sizeOf<RTL_OSVERSIONINFOW>();
  final r = _rtlGetVersion(osv.cast<Void>());
  print('  status=' + r.toString() + '  ' + osv.ref.dwMajorVersion.toString() + '.' +
      osv.ref.dwMinorVersion.toString() + ' build ' + osv.ref.dwBuildNumber.toString());
  _release(osv);

  print('');
  print('■ GetSystemMetrics：数字化仪与触摸');
  final int digitizer = _getSystemMetrics(94);
  final int touches = _getSystemMetrics(95);
  final int tablet = _getSystemMetrics(86);
  final int slate = _getSystemMetrics(0x2003);
  print('  SM_DIGITIZER(94)        = ' + digitizer.toString() + '  (' + _hex(digitizer) + ')');
  print('  SM_MAXIMUMTOUCHES(95)   = ' + touches.toString());
  print('  SM_TABLETPC(86)         = ' + tablet.toString());
  print('  SM_CONVERTIBLESLATEMODE = ' + slate.toString());
  print('  解码：integratedTouch=' + ((digitizer & 0x01) != 0).toString() +
      ' integratedPen=' + ((digitizer & 0x02) != 0).toString() +
      ' externalTouch=' + ((digitizer & 0x04) != 0).toString() +
      ' externalPen=' + ((digitizer & 0x08) != 0).toString() +
      ' ready(0x40)=' + ((digitizer & 0x40) != 0).toString() +
      ' multiInput(0x80)=' + ((digitizer & 0x80) != 0).toString());

  print('');
  print('■ GetPointerDevices：指针设备清单');
  final count = _alloc<Uint32>(4);
  final ok1 = _getPointerDevices(count, nullptr);
  print('  首次调用 ok=' + ok1.toString() + ' count=' + count.value.toString());
  final n = count.value;
  if (n > 0) {
    final infoSize = sizeOf<POINTER_DEVICE_INFO>();
    final arr = _alloc<Uint8>(infoSize * n);
    count.value = n;
    final ok2 = _getPointerDevices(count, arr.cast<Void>());
    print('  第二次调用 ok=' + ok2.toString() + ' sizeof(POINTER_DEVICE_INFO)=' + infoSize.toString());
    for (int i = 0; i < n; i++) {
      final info = Pointer<POINTER_DEVICE_INFO>.fromAddress(arr.address + i * infoSize).ref;
      final t = info.pointerDeviceType;
      const names = <int, String>{1: 'INTEGRATED_PEN', 2: 'EXTERNAL_PEN', 3: 'TOUCH', 4: 'TOUCH_PAD'};
      print('  [' + i.toString() + '] type=' + t.toString() + ' (' + (names[t] ?? '未知') + ')' +
          ' product="' + _fromW(info.productString, 520) + '"' +
          ' maxContacts=' + info.maxActiveContacts.toString() +
          ' orientation=' + info.displayOrientation.toString() +
          ' cursorId=' + info.startingCursorId.toString());
    }
    _release(arr);
  }
  _release(count);

  print('');
  print('■ user32.dll 里的指针 API 是否存在（GetProcAddress，注意用 ANSI 名字）');
  final user32 = _loadLibrary(_wstr('user32.dll'));
  const apis = <String>[
    'GetPointerInfo', 'GetPointerPenInfo', 'GetPointerFrameInfo', 'GetPointerFramePenInfo',
    'GetPointerTouchInfo', 'GetPointerFrameTouchInfo', 'GetPointerInfoHistory', 'GetPointerPenInfoHistory',
    'GetPointerType', 'GetPointerId', 'GetPointerDevices', 'GetPointerDeviceProperties',
    'GetPointerDeviceRects', 'GetPointerDeviceCursors', 'GetPointerCursorId', 'GetPointerFrameMessages',
    'SkipPointerFrameMessages', 'EnableMouseInPointer', 'IsMouseInPointerEnabled',
    'CreateSyntheticPointerDevice', 'InjectSyntheticPointerInput', 'GetPointerInputTransform',
    'GetPointerPrimaryContact', 'GetPointerFramePenInfoHistory', 'GetPointerDevice',
  ];
  int missing = 0;
  for (final name in apis) {
    final p = _getProcAddress(user32, _astr(name));
    if (p == nullptr) missing++;
    print('  ' + name.padRight(32) + (p == nullptr ? '缺失' : '存在'));
  }
  print('  合计 ' + apis.length.toString() + ' 个 API，缺失 ' + missing.toString() + ' 个');

  print('');
  print('■ 计时精度（量化 8 ms 目标的地板）');
  final freq = _alloc<Int64>(8);
  final c0 = _alloc<Int64>(8);
  final okF = _queryPerfFreq(freq);
  _queryPerfCounter(c0);
  print('  QueryPerformanceFrequency ok=' + okF.toString() + ' freq=' + freq.value.toString() + ' Hz' +
      '  (1 tick = ' + (1000000.0 / freq.value).toStringAsFixed(4) + ' us)');
  final sw = Stopwatch()..start();
  int spins = 0;
  while (sw.elapsedMicroseconds < 1000) {
    spins++;
  }
  sw.stop();
  print('  Stopwatch 实测：空转 ' + spins.toString() + ' 次到 1000us，实得 ' +
      sw.elapsedMicroseconds.toString() + 'us');
  final rmin = _alloc<Uint32>(4);
  final rmax = _alloc<Uint32>(4);
  final rcur = _alloc<Uint32>(4);
  final nt = _ntQueryTimerRes(rmin, rmax, rcur);
  print('  NtQueryTimerResolution status=' + nt.toString() + ' MinimumResolution=' + rmin.value.toString() +
      ' MaximumResolution=' + rmax.value.toString() + ' CurrentResolution=' + rcur.value.toString() +
      ' (100ns)  => 最细 ' + (rmax.value / 10000.0).toStringAsFixed(3) + ' ms，当前 ' +
      (rcur.value / 10000.0).toStringAsFixed(3) + ' ms，最粗 ' + (rmin.value / 10000.0).toStringAsFixed(3) + ' ms');
  final tc = _alloc<Uint8>(8);
  try {
    final f = _winmm.lookupFunction<_TimeGetDevCapsNative, _TimeGetDevCapsDart>('timeGetDevCaps');
    final okTc = f(tc.cast<Void>(), 8);
    final caps = tc.cast<TIMECAPS>().ref;
    print('  timeGetDevCaps status=' + okTc.toString() + ' wPeriodMin=' + caps.wPeriodMin.toString() +
        ' ms wPeriodMax=' + caps.wPeriodMax.toString() + ' ms');
  } catch (e) {
    print('  timeGetDevCaps 调用失败: ' + e.toString());
  }
  _release(tc);
  _release(freq);
  _release(c0);
  _release(rmin);
  _release(rmax);
  _release(rcur);
}

// ── pointer：真开窗口收 WM_POINTER（wndproc 用原生 DefWindowProcW，消息在 PeekMessage 循环里看）──

const int _wmPointerUpdate = 0x0245;
const int _wmPointerDown = 0x0246;
const int _wmPointerUp = 0x0247;
const int _wmPointerEnter = 0x0249;
const int _wmPointerLeave = 0x024A;

final Map<int, int> _msgCounts = <int, int>{};
int _ptrInfoOk = 0;
int _ptrInfoFail = 0;
int _penInfoOk = 0;
int _penInfoFail = 0;
int _minPressure = -1;
int _maxPressure = -1;
int _maxTilt = 0;
final List<String> _log = <String>[];
int _syntheticStampQpc = 0;
int _firstPointerAfterSyntheticUs = -1;

String _msgName(int m) {
  switch (m) {
    case _wmPointerUpdate:
      return 'WM_POINTERUPDATE';
    case _wmPointerDown:
      return 'WM_POINTERDOWN';
    case _wmPointerUp:
      return 'WM_POINTERUP';
    case _wmPointerEnter:
      return 'WM_POINTERENTER';
    case _wmPointerLeave:
      return 'WM_POINTERLEAVE';
    case 0x0200:
      return 'WM_MOUSEMOVE';
    case 0x0201:
      return 'WM_LBUTTONDOWN';
    case 0x0202:
      return 'WM_LBUTTONUP';
    case 0x0113:
      return 'WM_TIMER';
  }
  return '0x' + m.toRadixString(16).toUpperCase();
}

void cmdPointer(bool synth) {
  print('■ WM_POINTER 接收探针（窗口 260x180 @(60,60)，约 3 秒后自毁；wndproc = 原生 DefWindowProcW）');
  final user32 = _loadLibrary(_wstr('user32.dll'));
  final getLastError = _kernel32.lookupFunction<_GetLastErrorNative, _GetLastErrorDart>('GetLastError');
  final qpc = _kernel32.lookupFunction<_QueryPerfNative, _QueryPerfDart>('QueryPerformanceCounter');
  final getPointerPenInfo = _user32.lookupFunction<_GetPointerInfoNative, _GetPointerInfoDart>('GetPointerPenInfo');
  final defProc = _getProcAddress(user32, _astr('DefWindowProcW'));
  final hInstance = _getModuleHandle(nullptr);
  print('  hInstance=' + hInstance.toString() + ' DefWindowProcW=' + defProc.toString());
  final cls = _alloc<WNDCLASSW>(sizeOf<WNDCLASSW>());
  cls.ref.style = 0x0003;
  cls.ref.lpfnWndProc = defProc;
  cls.ref.hInstance = hInstance;
  cls.ref.hbrBackground = Pointer<Void>.fromAddress(6);
  cls.ref.lpszClassName = _wstr('DshInkProbeWnd');
  final registerClass = _user32.lookupFunction<_RegisterClassNative, _RegisterClassDart>('RegisterClassW');
  final atom = registerClass(cls.cast<Void>());
  print('  RegisterClassW atom=' + atom.toString() + ' GetLastError=' + getLastError().toString());
  if (atom == 0) {
    stderr.writeln('  RegisterClassW 失败，放弃 pointer 子命令');
    return;
  }
  final createWindow = _user32.lookupFunction<_CreateWindowExNative, _CreateWindowExDart>('CreateWindowExW');
  const wsOverlappedWindow = 0x00CF0000;
  const wsVisible = 0x10000000;
  const wsExToolWindow = 0x00000080;
  const wsExNoActivate = 0x08000000;
  final hwnd = createWindow(wsExToolWindow | wsExNoActivate, _wstr('DshInkProbeWnd'), _wstr('dsh ink probe'),
      wsOverlappedWindow | wsVisible, 60, 60, 260, 180, nullptr, nullptr, hInstance, nullptr);
  print('  CreateWindowExW hwnd=' + hwnd.toString() + ' GetLastError=' + getLastError().toString());
  if (hwnd == nullptr) {
    stderr.writeln('  建窗失败，放弃 pointer 子命令');
    return;
  }

  final oldPos = _alloc<POINT>(sizeOf<POINT>());
  final getCursorPos = _user32.lookupFunction<_GetCursorPosNative, _GetCursorPosDart>('GetCursorPos');
  getCursorPos(oldPos.cast<Void>());
  final setCursorPos = _user32.lookupFunction<_SetCursorPosNative, _SetCursorPosDart>('SetCursorPos');
  final mouseEvent = _user32.lookupFunction<_MouseEventNative, _MouseEventDart>('mouse_event');
  if (synth) {
  Future<void>.delayed(const Duration(milliseconds: 500), () {
    print('  合成鼠标：移入窗口并左键按下/抬起（QPC 记时刻，看 WM_POINTER* 何时到）');
    final stamp = _alloc<Int64>(8);
    qpc(stamp);
    _syntheticStampQpc = stamp.value;
    _release(stamp);
    setCursorPos(120, 110);
    mouseEvent(0x0001, 0, 0, 0, 0);
    setCursorPos(160, 130);
    mouseEvent(0x0001, 0, 0, 0, 0);
    mouseEvent(0x0002, 0, 0, 0, 0);
    mouseEvent(0x0004, 0, 0, 0, 0);
  });
  } else {
    print('  （未合成输入：把笔/手指放到这个窗口上画，就能看到 WM_POINTER*；加 --synth 会用合成鼠标，光标会动并且真的点一下）');
  }

  final msg = _alloc<MSG>(sizeOf<MSG>());
  final peekMessage = _user32.lookupFunction<_PeekMessageNative, _PeekMessageDart>('PeekMessageW');
  final translate = _user32.lookupFunction<_TranslateNative, _TranslateDart>('TranslateMessage');
  final dispatch = _user32.lookupFunction<_TranslateNative, _TranslateDart>('DispatchMessageW');
  final destroyWindow = _user32.lookupFunction<_SimpleHwndNative, _SimpleHwndDart>('DestroyWindow');
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (DateTime.now().isBefore(deadline)) {
    if (peekMessage(msg.cast<Void>(), nullptr, 0, 0, 1) == 0) {
      sleep(const Duration(milliseconds: 2));
      continue;
    }
    final m = msg.ref.message;
    _msgCounts[m] = (_msgCounts[m] ?? 0) + 1;
    if (m == _wmPointerUpdate || m == _wmPointerDown || m == _wmPointerUp) {
      final pointerId = msg.ref.wParam & 0xFFFF;
      final info = _alloc<POINTER_INFO>(sizeOf<POINTER_INFO>());
      final pen = _alloc<POINTER_PEN_INFO>(sizeOf<POINTER_PEN_INFO>());
      final okInfo = _getPointerInfo(pointerId, info.cast<Void>());
      final okPen = getPointerPenInfo(pointerId, pen.cast<Void>());
      if (okInfo != 0) {
        _ptrInfoOk++;
      } else {
        _ptrInfoFail++;
      }
      if (okPen != 0) {
        _penInfoOk++;
      } else {
        _penInfoFail++;
      }
      final now = _alloc<Int64>(8);
      qpc(now);
      if (_syntheticStampQpc != 0 && _firstPointerAfterSyntheticUs < 0) {
        _firstPointerAfterSyntheticUs = ((now.value - _syntheticStampQpc) * 1000000) ~/ 10000000;
      }
      _release(now);
      final infoRef = info.cast<POINTER_INFO>().ref;
      final penRef = pen.cast<POINTER_PEN_INFO>().ref;
      if (okPen != 0) {
        final p = penRef.pressure;
        if (_minPressure < 0 || p < _minPressure) _minPressure = p;
        if (p > _maxPressure) _maxPressure = p;
        final tx = penRef.tiltX.abs();
        final ty = penRef.tiltY.abs();
        final t = tx > ty ? tx : ty;
        if (t > _maxTilt) _maxTilt = t;
      }
      if (_log.length < 30) {
        _log.add('    ' + _msgName(m) + ' id=' + pointerId.toString() +
            ' pointerType=' + infoRef.pointerType.toString() +
            ' flags=' + _hex(infoRef.pointerFlags) +
            ' pt=(' + infoRef.ptPixelX.toString() + ',' + infoRef.ptPixelY.toString() + ')' +
            ' historyCount=' + infoRef.historyCount.toString() +
            ' 压力=' + (okPen != 0 ? penRef.pressure.toString() : 'n/a'));
      }
      _release(info);
      _release(pen);
    }
    translate(msg.cast<Void>());
    dispatch(msg.cast<Void>());
  }
  destroyWindow(hwnd);
  setCursorPos(oldPos.ref.x, oldPos.ref.y);
  print('  消息统计（含鼠标消息一起列出）：');
  _msgCounts.forEach((k, v) {
    print('    ' + _msgName(k).padRight(16) + ' x' + v.toString());
  });
  print('  GetPointerInfo 成功 ' + _ptrInfoOk.toString() + ' / 失败 ' + _ptrInfoFail.toString() +
      '；GetPointerPenInfo 成功 ' + _penInfoOk.toString() + ' / 失败 ' + _penInfoFail.toString());
  print('  压力范围: ' + (_minPressure < 0 ? '未取到' : _minPressure.toString() + '..' + _maxPressure.toString()) +
      '，最大倾角绝对值 ' + _maxTilt.toString());
  print('  合成输入 → 首个 WM_POINTER* 的间隔: ' +
      (_firstPointerAfterSyntheticUs < 0 ? '未测到' : (_firstPointerAfterSyntheticUs / 1000.0).toStringAsFixed(3) + ' ms'));
  print('  事件明细（前若干条）：');
  for (final l in _log) {
    print(l);
  }
  _release(cls);
  _release(msg);
  _release(oldPos);
}

void main(List<String> args) {
  final cmd = args.isEmpty ? 'caps' : args.first;
  switch (cmd) {
    case 'caps':
      cmdCaps();
      break;
    case 'pointer':
      cmdPointer(args.length > 1 && args[1] == '--synth');
      break;
    default:
      stderr.writeln('未知子命令: ' + cmd + '（支持 caps / pointer）');
      exitCode = 2;
  }
}