#include "wintab_bridge.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <tlhelp32.h>

#include <cstdio>
#include <string>
#include <vector>

namespace {

// ---- WinTab 常量（规范 1.0；本机实测 SPECVERSION=1.0）----
constexpr UINT kWTInterface = 1;
constexpr UINT kWTDefSysCtx = 4;
constexpr UINT kIFCWintabId = 1;

constexpr UINT kCXOSystem = 0x0001;
constexpr UINT kCXOMessages = 0x0004;
constexpr UINT kCXOCSRMessages = 0x0008;

// LOGCONTEXT 前置偏移（只碰这些，后面的坐标字段在 1.0 里布局不同）。
constexpr size_t kOffOptions = 40;
constexpr size_t kOffMsgBase = 52;
constexpr size_t kOffPktRate = 60;
constexpr size_t kOffPktData = 64;
constexpr size_t kOffPktMode = 68;
constexpr size_t kOffMoveMask = 72;
constexpr size_t kOffDevice = 56;
constexpr UINT kWTDevices = 100;

constexpr int kMaxFields = 16;

typedef struct { LONG axMin, axMax; UINT axUnits; LONG axResolution; } AXIS;

using WTInfoA_t = UINT(WINAPI*)(UINT, UINT, void*);
using WTOpenW_t = void*(WINAPI*)(HWND, void*, BOOL);
using WTClose_t = BOOL(WINAPI*)(void*);
using WTEnable_t = BOOL(WINAPI*)(void*, BOOL);
using WTPacket_t = int(WINAPI*)(void*, UINT, void*);
using WTPacketsGet_t = int(WINAPI*)(void*, int, void*);

constexpr wchar_t kClassName[] = L"NotecraftWinTabSink";
constexpr wchar_t kKeepClassName[] = L"NotecraftWinTabKeep";



// 找最接近 2^n-1 且 >= observed 的满量程。
// 下限 8191：这台 XP-Pen 物理压感是 8192 级（探针实测包字段到过 8191），
// 低估满量程会把压力放大（2032/4095=0.50 vs 2032/8191=0.25），
// 高估只会让同样压力画出的线略细 —— 后者手感可接受，前者直接失真。
unsigned int snapToPowerOfTwoMinusOne(unsigned int observed) {
  for (int bits = 13; bits <= 15; bits++) {
    const unsigned int cap = (1u << bits) - 1u;
    if (observed <= cap) return cap;
  }
  return 32767u;
}

}  // namespace

namespace {
// 把状态写到 exe 旁边，方便排查（控制台 stderr 会被 GUI 子系统吞掉）。
void DumpStatus(const std::string& text) {
  wchar_t exe[MAX_PATH] = {0};
  if (GetModuleFileNameW(nullptr, exe, MAX_PATH) == 0) return;
  std::wstring path(exe);
  const size_t slash = path.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return;
  path = path.substr(0, slash + 1) + L"wintab_status.txt";
  FILE* f = nullptr;
  if (_wfopen_s(&f, path.c_str(), L"w") != 0 || f == nullptr) return;
  fwrite(text.data(), 1, text.size(), f);
  fclose(f);
}
}  // namespace

class WinTabBridge::Impl {
 public:
  bool LoadLibraryAndResolve();
  bool OpenContext(HWND host);
  void Emit(const unsigned int* pkt);
  void FeedProbe(const unsigned int* pkt);
  void handlePacket(const unsigned int* p);
  void maybeDump();
  bool TryLockFields();
  std::string DumpFieldStats() const;
  static LRESULT CALLBACK SinkProc(HWND, UINT, WPARAM, LPARAM);
  // 自愈窗口过程：自己的 100ms 定时器检查 FLUTTERVIEW 的子类化链，
  // 被别的模块（Flutter engine 重建 view 等）摘掉就重新挂上。
  // 上一版把自愈挂在 Dart 的 status 查询里，而 Dart 轮询只在 WinTab
  // 通道开启时才跑 —— 通道没开就永远不自愈（状态文件 12 秒不更新）。
  static LRESULT CALLBACK KeepProc(HWND, UINT, WPARAM, LPARAM);

  HMODULE lib = nullptr;
  WTInfoA_t wt_info = nullptr;
  WTOpenW_t wt_open = nullptr;
  WTClose_t wt_close = nullptr;
  WTEnable_t wt_enable = nullptr;
  WTPacket_t wt_packet = nullptr;
  WTPacketsGet_t wt_packets_get = nullptr;

  HWND hwnd = nullptr;
  HWND host_window = nullptr;
  HWND keep_window = nullptr;
  WNDPROC prev_proc = nullptr;
  void* ctx = nullptr;
  UINT msg_base = 0;
  UINT lc_size = 0;
  unsigned char lc[1024] = {0};

  UINT lc_device = 0;
  bool lc_device_valid = false;
  bool enabled = false;
  bool healthy = false;
  bool locked = false;

  // ---- 运行时探测：不硬编码 PACKET 索引 ----
  // 不同厂商/驱动版本的 PACKET 布局并不一致（标准把 pkNormalPressure 放在
  // [5]，但本机这个驱动实测在 [11]）。所以这里靠统计特征自动定位：
  //   压力：悬停时恒为 0、接触时非 0、变化次数多、值域接近 2^n-1。
  //   时间：单调递增、几乎不为 0、变化次数最多。
  //   倾斜：值域落在 0..900（altitude）或 0..3600（azimuth）且变化平缓。
  struct FieldStat {
    unsigned int mn = 0xFFFFFFFFu;
    unsigned int mx = 0;
    unsigned int last = 0;
    int zeros = 0;
    int changes = 0;
    int backwards = 0;
  };
  FieldStat stat[kMaxFields];
  int samples = 0;
  // 原始包历史（锁定判据用「接触相关性」，光靠边际统计会选错字段：
  // 方位角悬停时也是 900，统计上和压力分不开）。上限 4096 包。
  std::vector<unsigned int> hist;
  // 上次运行探测到的真实满量程（持久化到注册表，跨重启累积）。
  unsigned int probed_max = 0;

  int idx_pressure = -1;
  int idx_contact = -1;
  int contact_hits = 0;
  int pressure_hits = 0;
  int idx_time = -1;
  int idx_altitude = -1;
  int idx_azimuth = -1;
  unsigned int pressure_max = 0;

  void DumpDiag();
  // 子类化的是 Flutter 的 FLUTTERVIEW 窗口，GWLP_USERDATA 不能占
  // （pen_pointer_bridge 也在子类化同一个窗口）。桥是单例，用静态成员。
  static Impl* s_self;
  int emitted = 0;
  DWORD last_diag = 0;
  int timer_ticks = 0;
  int msgbase_hits = 0;
  int packets_total = 0;
  unsigned int last_pkt[kMaxFields] = {0};
  DWORD last_dump = 0;
  unsigned int max_seen = 0;
  std::string status = "not started";
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;
};

WinTabBridge::Impl* WinTabBridge::Impl::s_self = nullptr;

bool WinTabBridge::Impl::LoadLibraryAndResolve() {
  std::vector<std::wstring> cands;
  wchar_t env[1024] = {0};
  DWORD n = GetEnvironmentVariableW(L"NOTECRAFT_WINTAB_DLL", env, 1024);
  if (n > 0 && n < 1024) cands.emplace_back(env);
  cands.emplace_back(L"wintab32.dll");
  wchar_t pf[MAX_PATH] = {0};
  if (GetEnvironmentVariableW(L"ProgramFiles", pf, MAX_PATH) > 0) {
    const std::wstring base(pf);
    cands.emplace_back(base + L"\\Pentablet\\64\\WinTab32.dll");
    cands.emplace_back(base + L"\\Pentablet\\Pentablet\\64\\WinTab32.dll");
    cands.emplace_back(base + L"\\XP-Pen\\WinTab32.dll");
    cands.emplace_back(base + L"\\Tablet\\64\\WinTab32.dll");
    cands.emplace_back(base + L"\\Wacom\\Tablet\\WinTab32.dll");
  }
  cands.emplace_back(L"H:\\Pentablet\\64\\WinTab32.dll");

  for (const std::wstring& path : cands) {
    HMODULE mod = LoadLibraryW(path.c_str());
    if (mod == nullptr) continue;
    auto info = reinterpret_cast<WTInfoA_t>(GetProcAddress(mod, "WTInfoA"));
    if (info == nullptr) { FreeLibrary(mod); continue; }
    // System32 里那份是 Windows 的空壳（和驱动真实现 MD5 相同），
    // 只能靠「能不能报出 Wintab 标识」来区分。
    char idbuf[256] = {0};
    UINT idLen = info(kWTInterface, kIFCWintabId, idbuf);
    if (idLen == 0) { FreeLibrary(mod); continue; }

    lib = mod;
    wt_info = info;
    wt_open = reinterpret_cast<WTOpenW_t>(GetProcAddress(mod, "WTOpenW"));
    wt_close = reinterpret_cast<WTClose_t>(GetProcAddress(mod, "WTClose"));
    wt_enable = reinterpret_cast<WTEnable_t>(GetProcAddress(mod, "WTEnable"));
    wt_packet = reinterpret_cast<WTPacket_t>(GetProcAddress(mod, "WTPacket"));
    wt_packets_get =
        reinterpret_cast<WTPacketsGet_t>(GetProcAddress(mod, "WTPacketsGet"));
    if (wt_open == nullptr || wt_packets_get == nullptr) {
      FreeLibrary(mod);
      lib = nullptr;
      continue;
    }
    status = "dll=";
    for (UINT i = 0; i < idLen && i < 32 && idbuf[i]; i++) status.push_back(idbuf[i]);
    return true;
  }
  status = "no working wintab32.dll";
  return false;
}

LRESULT CALLBACK WinTabBridge::Impl::SinkProc(HWND hwnd, UINT msg,
                                              WPARAM wparam, LPARAM lparam) {
  Impl* self = s_self;
  if (self != nullptr && self->ctx != nullptr) {
    // 路径 1：驱动投递的包消息（CXO_MESSAGES）。包句柄在 wparam，
    // 必须用 WTPacket 解析 —— 探针程序就是这样收到 190+ 包的。
    if (self->msg_base != 0 && msg == self->msg_base) {
      self->msgbase_hits++;
      unsigned int one[kMaxFields] = {0};
      if (self->wt_packet != nullptr &&
          self->wt_packet(self->ctx, static_cast<UINT>(wparam), one) > 0) {
        self->handlePacket(one);
      }
      self->maybeDump();
      return 0;
    }
    // 路径 2：我们自己的定时器兜底轮询。
    if (msg == WM_TIMER && wparam == 1) {
      self->timer_ticks++;
      unsigned int one[kMaxFields] = {0};
      if (self->wt_packets_get(self->ctx, 1, one) > 0) {
        self->handlePacket(one);
      }
      self->maybeDump();
      return 0;
    }
  }
  // 其余消息链回原来的窗口过程（pen 桥的子类化 / Flutter 都在这后面）。
  if (self != nullptr && self->prev_proc != nullptr) {
    return CallWindowProcW(self->prev_proc, hwnd, msg, wparam, lparam);
  }
  return DefWindowProcW(hwnd, msg, wparam, lparam);
}

LRESULT CALLBACK WinTabBridge::Impl::KeepProc(HWND h, UINT m, WPARAM w,
                                              LPARAM l) {
  if (m == WM_TIMER && w == 2) {
    Impl* self = s_self;
    if (self != nullptr && self->ctx != nullptr &&
        self->host_window != nullptr && IsWindow(self->host_window)) {
      const LONG_PTR now =
          GetWindowLongPtrW(self->host_window, GWLP_WNDPROC);
      if (now != reinterpret_cast<LONG_PTR>(&Impl::SinkProc)) {
        self->prev_proc = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(
            self->host_window, GWLP_WNDPROC,
            reinterpret_cast<LONG_PTR>(&Impl::SinkProc)));
        self->status += " | re-subclassed";
      }
      // 无条件每 2 秒写一次状态：上一版只在「链被摘」时才写，链正常
      // 时状态文件 10 秒不更新，看起来像整个桥死了。
      self->DumpDiag();
    }
    return 0;
  }
  return DefWindowProcW(h, m, w, l);
}


void WinTabBridge::Impl::FeedProbe(const unsigned int* pkt) {
  bool allZero = true;
  for (int i = 0; i < kMaxFields; i++) {
    if (pkt[i] != 0) { allZero = false; break; }
  }
  if (allZero) return;

  if (static_cast<int>(hist.size()) < 4096 * kMaxFields) {
    for (int i = 0; i < kMaxFields; i++) hist.push_back(pkt[i]);
  }
  for (int i = 0; i < kMaxFields; i++) {
    const unsigned int v = pkt[i];
    FieldStat& s = stat[i];
    if (v < s.mn) s.mn = v;
    if (v > s.mx) s.mx = v;
    if (v == 0) s.zeros++;
    if (samples > 0) {
      if (v != s.last) s.changes++;
      if (v < s.last) s.backwards++;
    }
    s.last = v;
  }
  samples++;
}

bool WinTabBridge::Impl::TryLockFields() {
  if (samples < 40) return false;
  const int npkt = static_cast<int>(hist.size() / kMaxFields);
  if (npkt < 40) return false;

  // ---- 1) 接触位：笔尖碰到板子才为 1 的 0/1 字段 ----
  // 官方 PACKET 里这是 pkButtons；这个驱动把它放在某个字上，
  // 特征是取值只有 {0,1} 且两种都出现过。
  int contact = -1;
  for (int i = 1; i < kMaxFields; i++) {
    if (stat[i].mx == 1 && stat[i].changes >= 2 && stat[i].mn == 0) {
      contact = i;
      break;
    }
  }
  // **没有按下数据就绝不锁定**：上一版在纯悬停数据上把方位角 [13]
  // 锁成了压力（悬停=900 恰好满足 zeros>一半），而且 contact=-1 让
  // 误锁自检也失效 —— 用户看到的还是那个假的 900~1400。
  // 要求至少 8 个包 contact==1（真的按下过）才继续。
  if (contact < 0) return false;
  {
    int downPackets = 0;
    const int npkt0 = static_cast<int>(hist.size() / kMaxFields);
    for (int k = 0; k < npkt0; k++) {
      if (hist[k * kMaxFields + contact] != 0) downPackets++;
    }
    if (downPackets < 8) return false;
  }

  // ---- 2) 压力：接触相关判据（官方定义级特征）----
  //
  // 压力字段必须满足：contact==0 的每一个包里它都是 0，
  // 且 contact==1 的包里经常非 0。
  // 之前用「zeros>一半 + max 最大」的边际统计，被方位角 [13] 骗了：
  // 悬停时方位角=900（笔竖直对着自己）、按下后 1300 —— 统计特征
  // 和压力几乎一样，max 还更大，结果锁定 p=13，用户看到
  // 「悬停压感 900、用力也只有 1400」——那其实是方位角（0.1°单位）。
  int best = -1;
  unsigned int bestMax = 0;
  for (int f = 1; f < kMaxFields; f++) {
    if (f == contact) continue;
    if (stat[f].mx < 256) continue;      // 压力量程至少 256 级
    if (stat[f].mx > 16383) continue;    // 超过 14bit 的不是压力（距离/串号）
    bool strict = true;
    int onHits = 0;
    for (int k = 0; k < npkt; k++) {
      const unsigned int* p = &hist[k * kMaxFields];
      const bool touching = (contact >= 0) ? (p[contact] != 0) : true;
      if (p[f] != 0) {
        if (!touching) { strict = false; break; }
        onHits++;
      }
    }
    if (!strict) continue;
    // 按下包里至少一半该字段非零（压力在接触时几乎总有值）
    if (onHits < 4) continue;
    int downCnt = 0;
    const int npkt1 = static_cast<int>(hist.size() / kMaxFields);
    for (int k = 0; k < npkt1; k++) {
      if (hist[k * kMaxFields + contact] != 0) downCnt++;
    }
    if (downCnt > 0 && onHits * 2 < downCnt) continue;
    if (stat[f].mx > bestMax) { bestMax = stat[f].mx; best = f; }
  }
  if (best < 0) return false;
  idx_pressure = best;
  idx_contact = contact;
  contact_hits = 0;
  pressure_hits = 0;

  // 满量程：先问驱动（Qt/Krita 的做法：WTInfo(WTI_DEVICES+lcDevice,
  // DVC_NPRESSURE) 拿 AXIS.axMax），拿不到再用 snap 的探测值。
  pressure_max = snapToPowerOfTwoMinusOne(bestMax);
  if (wt_info != nullptr && lc_device_valid) {
    AXIS ax;
    memset(&ax, 0, sizeof(ax));
    // DVC_NPRESSURE = 4（wintab.h 标准值）
    if (wt_info(kWTDevices + lc_device, 4, &ax) >= 16 &&
        ax.axMax > 0 && ax.axMax <= 65535) {
      pressure_max = static_cast<unsigned int>(ax.axMax);
      status += " [axMax]";
    }
  }

  // ---- 3) 时间：单调递增、数值大 ----
  int bt = -1;
  for (int i = 1; i < kMaxFields; i++) {
    if (i == idx_pressure || i == contact) continue;
    const FieldStat& s = stat[i];
    if (s.mx < 1000000) continue;        // 毫秒计时器量级
    if (s.backwards > 2) continue;
    if (bt < 0 || s.changes > stat[bt].changes) bt = i;
  }
  idx_time = bt;

  // ---- 4) 仰角：0..910（0.1° 单位，悬停竖直=900），几乎总非零 ----
  idx_altitude = -1;
  for (int i = 1; i < kMaxFields; i++) {
    if (i == idx_pressure || i == idx_time || i == contact) continue;
    const FieldStat& s = stat[i];
    if (s.zeros > samples / 3) continue;
    if (s.mx >= 700 && s.mx <= 910 && s.mn >= 300) { idx_altitude = i; break; }
  }
  // ---- 5) 方位：0..3600（0.1°），悬停也有值（笔竖直=900）----
  idx_azimuth = -1;
  for (int i = 1; i < kMaxFields; i++) {
    if (i == idx_pressure || i == idx_time || i == contact ||
        i == idx_altitude) continue;
    const FieldStat& s = stat[i];
    if (s.zeros > samples / 2) continue;
    if (s.mx >= 900 && s.mx <= 3600) { idx_azimuth = i; break; }
  }

  locked = true;
  healthy = true;
  enabled = true;
  status += " | locked p=" + std::to_string(idx_pressure) +
            " t=" + std::to_string(idx_time) +
            " alt=" + std::to_string(idx_altitude) +
            " azi=" + std::to_string(idx_azimuth) +
            " contact=" + std::to_string(contact) +
            " pmax=" + std::to_string(pressure_max) +
            " pmaxSeen=" + std::to_string(bestMax) +
            " after " + std::to_string(samples) + " samples";
  DumpStatus("healthy=1\nlocked=1\nstatus=" + status + "\nfields:\n" +
             DumpFieldStats());
  return true;
}

void WinTabBridge::Impl::handlePacket(const unsigned int* p) {
  bool any = false;
  for (int i = 0; i < kMaxFields; i++) {
    last_pkt[i] = p[i];
    if (p[i] != 0) any = true;
  }
  if (!any) return;
  packets_total++;
  if (!locked) {
    FeedProbe(p);
    if (TryLockFields()) Emit(p);
    return;
  }
  // 锁错自检（Qt 没有这一步是因为它用标准结构体偏移；这个驱动布局
  // 非标准，必须运行时兜底）：接触位多次为 1、压力字段却一直是 0，
  // 说明锁到了别的字段（实测锁到方位角 [13] 就是这个表现）——
  // 解锁重新探测。
  if (idx_contact >= 0 && p[idx_contact] != 0) {
    contact_hits++;
    if (p[idx_pressure] > 0) pressure_hits++;
    if (contact_hits >= 30 && pressure_hits == 0) {
      status += " | mislock detected (contact but pressure all zero)";
      locked = false;
      idx_pressure = -1;
      idx_contact = -1;
      contact_hits = 0;
      pressure_hits = 0;
      // **不清空历史**：上一轮误锁把 p=13 写进 status 后清掉了样本，
      // 要再攒 40 包才重探 —— 用户看到的就是「参数又没了」。
      // 保留 hist 立刻重跑判据，下一个包就能锁对。
      TryLockFields();
      return;
    }
  }
  if (enabled) Emit(p);
}

void WinTabBridge::Impl::maybeDump() {
  const DWORD now = GetTickCount();
  if (now - last_diag < 500) return;
  last_diag = now;
  DumpDiag();
}

void WinTabBridge::Impl::Emit(const unsigned int* pkt) {
  if (!enabled || !channel || idx_pressure < 0) return;

  const unsigned int pressure = pkt[idx_pressure];
  if (pressure > pressure_max) {
    // 索引假设不成立：降级，不再上报。
    healthy = false;
    enabled = false;
    status += " | self-check failed: pressure over range";
    return;
  }
  if (pressure > max_seen) max_seen = pressure;
  emitted++;

  flutter::EncodableMap m;
  m[flutter::EncodableValue("pressure")] = flutter::EncodableValue(
      static_cast<double>(pressure) / static_cast<double>(pressure_max));
  m[flutter::EncodableValue("pressureRaw")] =
      flutter::EncodableValue(static_cast<int32_t>(pressure));
  m[flutter::EncodableValue("pressureMax")] =
      flutter::EncodableValue(static_cast<int32_t>(pressure_max));
  m[flutter::EncodableValue("pressureIndex")] =
      flutter::EncodableValue(static_cast<int32_t>(idx_pressure));
  if (idx_time >= 0) {
    m[flutter::EncodableValue("timeMs")] =
        flutter::EncodableValue(static_cast<int64_t>(pkt[idx_time]));
  }
  if (idx_altitude >= 0) {
    // 编码是 0.1°，且 altitude 是「笔与水平面夹角」；
    // Flutter 的 tilt 是「与竖直方向的夹角」⟹ tilt = 90 - altitude。
    const double alt = static_cast<double>(pkt[idx_altitude]) / 10.0;
    m[flutter::EncodableValue("altitudeDeg")] = flutter::EncodableValue(alt);
    m[flutter::EncodableValue("tiltDeg")] =
        flutter::EncodableValue((90.0 - alt) < 0 ? 0.0 : (90.0 - alt));
  }
  if (idx_azimuth >= 0) {
    m[flutter::EncodableValue("azimuthDeg")] =
        flutter::EncodableValue(static_cast<double>(pkt[idx_azimuth]) / 10.0);
  }
  m[flutter::EncodableValue("samples")] =
      flutter::EncodableValue(static_cast<int32_t>(emitted));

  channel->InvokeMethod(
      "sample",
      std::make_unique<flutter::EncodableValue>(flutter::EncodableValue(m)));
}

std::string WinTabBridge::Impl::DumpFieldStats() const {
  std::string out;
  char line[160];
  for (int i = 0; i < kMaxFields; i++) {
    const FieldStat& s = stat[i];
    if (s.mx == 0) continue;
    snprintf(line, sizeof(line), "  [%2d] min=%-8u max=%-8u zeros=%-4d chg=%d\n",
             i, s.mn == 0xFFFFFFFFu ? 0 : s.mn, s.mx, s.zeros, s.changes);
    out += line;
  }
  return out;
}


bool WinTabBridge::Impl::OpenContext(HWND host) {
  // host = Flutter 的 FLUTTERVIEW 子窗口（真正接收输入的那个窗口）。
  // 之前用根窗口 WTOpen：上下文能开，但队列里取不到包（驱动按窗口路由）。
  if (host == nullptr) {
    status += " | no host window";
    DumpStatus("FAIL: " + status + "\n");
    return false;
  }
  // **必须子类化 FLUTTERVIEW**：驱动只把包投递给 WTOpen 传入的那个窗口。
  // 自建 1x1 隐藏窗口时 WTOpen 成功但 msgBaseHits 恒 0（用户实测画了
  // 22 笔 packets 还是 0）；而 pen_pointer_bridge 在同一个 FLUTTERVIEW
  // 上收 WM_POINTER 是验证过可行的。子类化放在 pen 桥之后（OnCreate
  // 顺序保证），我们处理完 msg_base 再链回它的窗口过程。
  host_window = host;

  memset(lc, 0, sizeof(lc));
  lc_size = wt_info(kWTDefSysCtx, 0, lc);
  if (lc_size == 0) {
    status += " | WTInfo(DEFSYSCTX)=0";
    DumpStatus("FAIL: " + status + "\n");
    return false;
  }
  // CXO 标志位（Wintab 规范）：
  //   CXO_SYSTEM       笔事件同时当系统鼠标事件 —— **不是**「全局收包」，
  //                    只开它的话 WTPacketsGet 拿不到东西（实测 990 次轮询 1 包）；
  //   CXO_MESSAGES     把包投递到 lcMsgBase 消息（收包的**前提**）；
  //   CXO_CSRMESSAGES  光标消息。
  // 探针程序用 0x000C（MESSAGES|CSRMESSAGES）能稳定收 190+ 包，这里照搬。
  // **CXO_SYSTEM 必须开**：不开的话只有笔落在本窗口客户区内才收包
  // （实测：窗口 780x260 在 (100,100)，用户画在别的区域 → 只收到 1 个
  // 初始包）。开了 SYSTEM 才是「全屏任意位置都上报」。
  // CXO_MESSAGES **必须开**：实测（用户在 lab 里画了很多笔）纯队列
  // 轮询模式下 packets 恒为 1 —— 这个驱动不把包放进可轮询的队列，
  // 只随 lcMsgBase 消息投递。CXO_SYSTEM 同时开：笔在屏幕任何位置
  // 都上报，不限于本窗口。
  *reinterpret_cast<DWORD*>(lc + kOffOptions) |=
      (kCXOSystem | kCXOMessages | kCXOCSRMessages);
  *reinterpret_cast<DWORD*>(lc + kOffPktRate) = 200;
  *reinterpret_cast<DWORD*>(lc + kOffPktData) =
      0x1 | 0x2 | 0x4 | 0x20 | 0x40 | 0x400 | 0x800 | 0x1000 | 0x4000;
  *reinterpret_cast<DWORD*>(lc + kOffPktMode) = 0;
  *reinterpret_cast<DWORD*>(lc + kOffMoveMask) = 0x1 | 0x2 | 0x4;

  ctx = wt_open(host_window, lc, TRUE);
  if (ctx == nullptr) {
    // 失败原因要能区分，否则只能瞎猜。WTI_STATUS(2) 的第一个字段
    // sta_numContexts = 驱动当前打开的上下文数。
    // 之前我把「池子被泄漏耗尽」误判成「驱动排除某个目录」，
    // 就是因为没读这个值 —— 泄漏是我强杀实验进程造成的。
    unsigned int st[8] = {0};
    UINT sr = wt_info(2, 0, st);
    status += " | WTOpen failed";
    if (sr >= 4) {
      status += " (openContexts=" + std::to_string(st[0]) + ")";
      if (st[0] >= 32) {
        // **绝不自动重启驱动进程**（lab 2026-11-11 实测，见
        // _lab/LETTER-to-main-project.md）：TerminateProcess(PenTablet.exe)
        // 会让托盘握着 HID 设备句柄不还 —— 数位板整套失效，只能拔插 USB；
        // 而且这里的 Sleep 跑在 UI 线程上，窗口会假死（用户看着像闪退）。
        // 上下文池被耗尽通常是开发期强杀进程没走 WTClose 造成的外部状态，
        // 该由人决定怎么恢复，程序不替用户做主。这里只留状态。
        status += " -> pool exhausted (NOT killing the driver; replug the"
                  " tablet or end the leaked process manually)";
      }
    }
    DumpStatus("FAIL: " + status + " host=" +
               std::to_string((uintptr_t)host_window) + "\n");
    return false;
  }
  msg_base = *reinterpret_cast<DWORD*>(lc + kOffMsgBase);
  lc_device = *reinterpret_cast<DWORD*>(lc + kOffDevice);
  lc_device_valid = true;
  if (wt_enable != nullptr) wt_enable(ctx, TRUE);
  prev_proc = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(
      host_window, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(SinkProc)));
  s_self = this;
  // 自愈窗口：100ms 检查一次子类化链
  {
    WNDCLASSEXW kc = {0};
    kc.cbSize = sizeof(kc);
    kc.lpfnWndProc = KeepProc;
    kc.hInstance = GetModuleHandleW(nullptr);
    kc.lpszClassName = kKeepClassName;
    RegisterClassExW(&kc);
    keep_window = CreateWindowExW(WS_EX_TOOLWINDOW, kKeepClassName, L"",
                                  WS_POPUP, 0, 0, 1, 1, nullptr, nullptr,
                                  kc.hInstance, nullptr);
    if (keep_window != nullptr) SetTimer(keep_window, 2, 100, nullptr);
  }
  // 4ms 轮询 ≈ 250Hz，覆盖驱动 200Hz 的包率（兜底路径）。
  SetTimer(host_window, 1, 4, nullptr);
  DumpStatus("STEP: WTOpen ok ctx=" + std::to_string((uintptr_t)ctx) +
             " subclassed FLUTTERVIEW\n");
  status += " | ctx open, msgBase=0x" + std::to_string(msg_base) +
            " lcSize=" + std::to_string(lc_size) +
            " (probing: draw with the pen to lock fields)";
  return true;
}

WinTabBridge::WinTabBridge() : impl_(std::make_unique<Impl>()) {}
WinTabBridge::~WinTabBridge() { Stop(); }


bool WinTabBridge::Start(flutter::BinaryMessenger* messenger, HWND host) {
  if (messenger == nullptr) return false;

  // **无论桥能不能工作，channel 都必须注册**：Dart 侧要能问到
  // 「为什么不可用」。之前 Start 在 DLL 加载失败时直接 return，
  // channel 不存在，Dart 拿到的是 MissingPluginException ——
  // 用户看到的是一句没头没尾的异常，而不是真正的原因
  // （比如「Windows Ink 开着，驱动拒绝 WTOpen」）。
  impl_->channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "notecraft/wintab",
          &flutter::StandardMethodCodec::GetInstance());
  impl_->channel->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<
                 flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "status") {
          // 自愈：窗口过程被别的模块替换掉时（实测 Flutter engine 在
          // view 重建后会重新 SetWindowLongPtr），重新挂上我们的 SinkProc。
          // 轮询间隔 2 秒，最坏 2 秒后恢复。
          if (impl_->ctx != nullptr && impl_->host_window != nullptr) {
            const LONG_PTR now = GetWindowLongPtrW(impl_->host_window,
                                                   GWLP_WNDPROC);
            if (now != reinterpret_cast<LONG_PTR>(&Impl::SinkProc)) {
              impl_->prev_proc = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(
                  impl_->host_window, GWLP_WNDPROC,
                  reinterpret_cast<LONG_PTR>(&Impl::SinkProc)));
              impl_->status += " | re-subclassed";
            }
          }
          flutter::EncodableMap m;
          m[flutter::EncodableValue("ok")] =
              flutter::EncodableValue(impl_->healthy && impl_->locked);
          m[flutter::EncodableValue("locked")] =
              flutter::EncodableValue(impl_->locked);
          // open 与 locked 分开：上下文开成功但还没探测到足够包时，
          // 之前 HUD 显示「[不可用]」，用户完全看不出卡在哪一步。
          m[flutter::EncodableValue("open")] =
              flutter::EncodableValue(impl_->ctx != nullptr);
          m[flutter::EncodableValue("status")] =
              flutter::EncodableValue(impl_->status);
          m[flutter::EncodableValue("samples")] = flutter::EncodableValue(
              static_cast<int32_t>(impl_->samples));
          m[flutter::EncodableValue("emitted")] = flutter::EncodableValue(
              static_cast<int32_t>(impl_->emitted));
          m[flutter::EncodableValue("pressureIndex")] = flutter::EncodableValue(
              static_cast<int32_t>(impl_->idx_pressure));
          m[flutter::EncodableValue("pressureMax")] = flutter::EncodableValue(
              static_cast<int32_t>(impl_->pressure_max));
          m[flutter::EncodableValue("maxSeen")] = flutter::EncodableValue(
              static_cast<int32_t>(impl_->max_seen));
          m[flutter::EncodableValue("fieldStats")] =
              flutter::EncodableValue(impl_->DumpFieldStats());
          // 子类化链检查：上一版 10 秒没写状态 = SinkProc 一次没进。
          // 说明 Flutter engine / 别的桥在我们之后又替换了窗口过程，
          // 我们的子类被摘掉了。status 走 Dart 通道不依赖窗口过程，
          // 所以这里能如实报告链还在不在。
          {
            const LONG_PTR now = impl_->host_window != nullptr
                ? GetWindowLongPtrW(impl_->host_window, GWLP_WNDPROC)
                : 0;
            m[flutter::EncodableValue("chainOk")] = flutter::EncodableValue(
                now == reinterpret_cast<LONG_PTR>(&Impl::SinkProc));
            m[flutter::EncodableValue("timerTicks")] = flutter::EncodableValue(
                static_cast<int32_t>(impl_->timer_ticks));
            m[flutter::EncodableValue("msgBaseHits")] = flutter::EncodableValue(
                static_cast<int32_t>(impl_->msgbase_hits));
          }
          result->Success(flutter::EncodableValue(m));
          return;
        }
        if (call.method_name() == "enable") {
          bool on = true;
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args != nullptr) {
            auto it = args->find(flutter::EncodableValue("on"));
            if (it != args->end()) {
              if (const bool* b = std::get_if<bool>(&it->second)) on = *b;
            }
          }
          impl_->enabled = on && impl_->healthy && impl_->locked;
          result->Success(flutter::EncodableValue(impl_->enabled));
          return;
        }
        if (call.method_name() == "reset") {
          impl_->locked = false;
          impl_->idx_pressure = -1;
          impl_->idx_time = -1;
          impl_->idx_altitude = -1;
          impl_->idx_azimuth = -1;
          impl_->samples = 0;
          impl_->emitted = 0;
          for (int i = 0; i < kMaxFields; i++) impl_->stat[i] = Impl::FieldStat();
          impl_->status = "probing (draw with the pen)";
          result->Success(flutter::EncodableValue(true));
          return;
        }
        result->NotImplemented();
      });

  if (!impl_->LoadLibraryAndResolve()) {
    impl_->status += " | 驱动 DLL 不可用（或 System32 空壳）";
    return false;
  }
  if (!impl_->OpenContext(host)) {
    impl_->status += " | WTOpen 失败：驱动可能开着 Windows Ink（互斥），"
                     "或本 exe 路径被驱动排除";
    return false;
  }
  return true;
}

void WinTabBridge::Stop() {
  if (impl_ == nullptr) return;
  impl_->enabled = false;
  if (impl_->ctx != nullptr && impl_->wt_close != nullptr) {
    impl_->wt_close(impl_->ctx);
    impl_->ctx = nullptr;
  }
  if (impl_->keep_window != nullptr) {
    KillTimer(impl_->keep_window, 2);
    DestroyWindow(impl_->keep_window);
    impl_->keep_window = nullptr;
  }
  if (impl_->host_window != nullptr) {
    KillTimer(impl_->host_window, 1);
    if (impl_->prev_proc != nullptr) {
      SetWindowLongPtrW(impl_->host_window, GWLP_WNDPROC,
                        reinterpret_cast<LONG_PTR>(impl_->prev_proc));
      impl_->prev_proc = nullptr;
    }
  }
  if (impl_->s_self == impl_.get()) impl_->s_self = nullptr;
  impl_->host_window = nullptr;
  impl_->hwnd = nullptr;
  impl_->channel.reset();
  if (impl_->lib != nullptr) {
    FreeLibrary(impl_->lib);
    impl_->lib = nullptr;
  }
}

void WinTabBridge::Impl::DumpDiag() {
  const DWORD now = GetTickCount();
  if (now - last_diag < 500) return;
  last_diag = now;
  char d[512];
  snprintf(d, sizeof(d),
           "healthy=%d locked=%d enabled=%d\n"
           "msgBaseHits=%d packets=%d samples=%d emitted=%d\n"
           "msgBase=0x%X status=%s\nlastPkt:",
           healthy ? 1 : 0, locked ? 1 : 0, enabled ? 1 : 0,
           msgbase_hits, packets_total, samples, emitted,
           (unsigned)msg_base, status.c_str());
  std::string s(d);
  for (int i = 0; i < kMaxFields; i++) s += " " + std::to_string(last_pkt[i]);
  s += "\nfields:\n" + DumpFieldStats();
  DumpStatus(s);
}

bool WinTabBridge::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam) {
  if (impl_ == nullptr || impl_->ctx == nullptr) return false;
  if (impl_->msg_base == 0 || message != impl_->msg_base) return false;
  impl_->msgbase_hits++;
  // **必须用 WTPacket(ctx, wparam)**：开了 CXO_MESSAGES 后，驱动把包
  // 句柄放在消息的 wparam 里直接投递，队列（WTPacketsGet）里根本没有东西
  // —— 之前桥一直轮询队列，所以永远只有 WTOpen 时那 1 个初始包。
  // 探针程序（能稳定收 190+ 包）用的正是 WTPacket。
  if (impl_->wt_packet != nullptr) {
    unsigned int buf[kMaxFields] = {0};
    const int ok = impl_->wt_packet(impl_->ctx, static_cast<UINT>(wparam), buf);
    if (ok > 0) {
      impl_->packets_total++;
      for (int i = 0; i < kMaxFields; i++) impl_->last_pkt[i] = buf[i];
      if (!impl_->locked) {
        impl_->FeedProbe(buf);
        if (impl_->TryLockFields()) impl_->Emit(buf);
      } else if (impl_->enabled) {
        impl_->Emit(buf);
      }
    }
    impl_->DumpDiag();
    return true;
  }
  {
    // 诊断：消息到了就记一次，每次覆盖写。
    char d[256];
    snprintf(d, sizeof(d),
             "healthy=%d locked=%d enabled=%d\nmsgBaseHits=%d packets=%d "
             "samples=%d emitted=%d\nmsg=0x%X msgBase=0x%X\nstatus=%s\n",
             impl_->healthy ? 1 : 0, impl_->locked ? 1 : 0,
             impl_->enabled ? 1 : 0, impl_->msgbase_hits,
             impl_->packets_total, impl_->samples, impl_->emitted,
             (unsigned)message, (unsigned)impl_->msg_base,
             impl_->status.c_str());
    DumpStatus(std::string(d));
  }
  unsigned int buf[kMaxFields * 4] = {0};
  const int got = impl_->wt_packets_get(impl_->ctx, 1, buf);
  if (got > 0) {
    impl_->packets_total += got;
    for (int i = 0; i < kMaxFields; i++) {
      impl_->last_pkt[i] = buf[i];
    }
    if (!impl_->locked) {
      impl_->FeedProbe(buf);
      if (impl_->TryLockFields()) impl_->Emit(buf);
    } else if (impl_->enabled) {
      impl_->Emit(buf);
    }
  }
  return true;
}

void WinTabBridge::SetEnabled(bool enabled) {
  if (impl_ == nullptr) return;
  impl_->enabled = enabled && impl_->healthy && impl_->locked;
}
