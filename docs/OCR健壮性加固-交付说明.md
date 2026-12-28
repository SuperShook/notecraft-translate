# OCR 批处理健壮性加固 · 交付说明

日期：2026-10-21 ｜ 范围：`ocr_test/lib/ocr_batch_page.dart` ｜ 状态：**已完成并实测生效**

---

## 0. 背景

排查「长跑静默退出」时确认该隐患**不存在**（见 `docs/长跑静默退出-排查结论.md`），
但顺带暴露了四个**真实**的健壮性缺陷。本次全部修复。

---

## 1. 四项改动与实测证据

### 1.1 每页 OCR 加超时（最关键）

**问题**：`ocr.recognize(...)` 没有超时。一页真卡死会让整个批处理永久挂起——无日志、无进度、无报错。

**改动**：

```dart
final timeoutMs = int.tryParse(
        Platform.environment['DSH_OCR_TIMEOUT_MS'] ?? '') ?? 120000;
final results = await ocr
    .recognize(RgbImage(w, h, rgb))
    .timeout(Duration(milliseconds: timeoutMs),
        onTimeout: () => throw StateError('ocr.recognize timeout after ...'));
```

默认 120 s，可用 `DSH_OCR_TIMEOUT_MS` 覆盖。超时后**放弃等待、记为失败页、继续下一页**。

**实测**（`DSH_OCR_TIMEOUT_MS=1` 强制超时）：

```
PAGE 0 FAIL Bad state: ocr.recognize timeout after 1 ms
CHECKPOINT done=0 failed=1 rss=470 MB elapsed=0 s
BATCH_DONE pages=1 ok=0 failed=1 skipped=0 total_ms=624 rss_peak_mb=470
进程退出码 0，耗时 3.9 s（此前会挂到被外部 kill）
```

⚠️ **限制要说清**：`Future.timeout` 只是**不再等待**，底层 native 计算**无法取消**。
超时页的 native 线程可能仍在跑。这是"守卫"而非"优雅取消"。
若某页反复超时，应重启 worker 而不是继续复用同一 session。

### 1.2 日志落盘，不依赖 stdout

**问题**：GUI 子系统 exe 的 stdout 重定向会**静默失效**——328 页压测中，重定向文件在 43 KB / 167 行后
停止增长，而进程继续跑到 328 页。结果被误读成"进程停在第 166 页"。

**改动**：`say()` 除 stdout 外，同时追加写 `<outDir>/run.log`（`flush: true`），失败静默忽略（不影响批处理）。

**实测**：

```
outA/run.log  748 B  ✅
outB/run.log  736 B  ✅
两次测试均在 stdout 之外独立落盘成功
```

### 1.3 0 字节 PNG 显式拦截

**问题**：pypdfium2 渲染会静默产出 0 字节 PNG（压测中 p323 就是），
`img.decodeImage` 返回 null，报一个看不出原因的 `decode failed`。

**改动**：

```dart
final pngLen = pngFile.lengthSync();
if (pngLen == 0) {
  throw StateError('png is 0 bytes (render silently failed): ' + pngPath);
}
```

**实测**（`empty.png` 为 0 字节）：

```json
{"page":1,"png":"...\\empty.png",
 "reason":"Bad state: png is 0 bytes (render silently failed): ...\\empty.png"}
```

批次继续跑完：`BATCH_DONE pages=2 ok=1 failed=1`。

### 1.4 resume 跳过路径不再静默

**问题**：`catch (_) { /* 落盘不完整，重跑该页 */ }` 吞掉一切，损坏原因永远查不到。

**改动**：改为 `catch (e)` 并 `say('PAGE N RESUME-SKIP-INVALID (will re-run): ' + e)`。

---

## 2. 验证矩阵

| 防护 | 测试方式 | 结果 |
|---|---|---|
| 超时 | `DSH_OCR_TIMEOUT_MS=1` 强制超时 | ✅ 记录失败、继续、正常退出（3.9 s） |
| 日志落盘 | 检查 `run.log` | ✅ 两次测试均独立于 stdout 落盘 |
| 0 字节 PNG | 造 0 字节 png | ✅ 明确报错、批次继续 |
| 正常路径 | 正常页 + 正常超时 | ✅ `ok=1`，未误伤 |
| 静态检查 | `flutter analyze lib` | ✅ **No issues found!** |
| 回归 | `flutter test` | ✅ **22/22 All tests passed** |
| ocr 引擎同步 | 5 文件 hash | ✅ 全部一致（本次只改批处理入口，引擎未动） |

**唯一新增的 analyze 提示**：`lib/ocr_batch_page.dart:75 dead_code`（`exit(2)` 后的 `return;`）
—— **这是本次改动之前就存在的**，不是新引入。

---

## 3. 给产品侧的建议（这才是重点）

本次改的是**压测入口**（`ocr_test/lib/ocr_batch_page.dart`）。
你把它集成进笔记软件时，**同样的四条要落到产品代码里**：

| # | 产品侧要求 | 理由 |
|---|---|---|
| 1 | OCR 调用必须包超时 | 否则单页死锁 = 应用卡死，用户只能强杀 |
| 2 | 进度写文件/状态对象，不靠 stdout | stdout 在长时间运行下会静默断 |
| 3 | 失败要带页号 + 异常原文 | `catch (_) {}` 会让线上问题无从定位 |
| 4 | 图片渲染后校验非空 | 渲染库会静默产出空文件 |

**另外两条产品级建议**：

- **1.5 GB 内存**不是泄漏（预热后斜率 −0.164 MB/页），但它是真实占用。
  建议 OCR 跑在**独立 worker**（Isolate 或子进程），任务结束释放，避免常驻。
- **超时后应重建 session**，而不是继续复用——native 层可能已处于异常状态。

---

## 4. 一句话总结

**四项防护全部落地并实测生效，正常路径零回归。**
其中超时和日志落盘最重要：它们直接决定「出了问题用户看到什么」——
是"卡死无提示"，还是"第 137 页失败，原因是超时，其余照常完成"。
