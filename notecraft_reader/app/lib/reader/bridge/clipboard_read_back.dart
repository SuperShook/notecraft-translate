/// 从外部应用**回读**结果（AI 对话 / 词典窗口）—— 剪贴板方案。
///
/// 背景：豆包、元宝这类桌面客户端**没有**"带参数提问"的公开协议，我们既不能替它按发送，
/// 也不知道回答何时生成完。所以流程是半自动的：
///
/// ```
/// ① 宿主：把问题写进剪贴板 + 激活目标窗口（已由 ExternalBridge.invoke 完成）
/// ② 用户：Ctrl+V、Enter，等回答出现
/// ③ 用户：按一下我们的全局热键 → 调用本类的 fetch()
/// ④ 本类：备份剪贴板 → 让目标窗口 Ctrl+A / Ctrl+C
///           → 轮询剪贴板序列号直到变化（或超时）
///           → 读文本 → 清洗 → 恢复用户原剪贴板
/// ```
///
/// 设计要点（都是踩过的坑）：
/// - **用剪贴板序列号判断变化**，不要反复比较文本内容（内容相同会误判，且读到半截）；
/// - **必须备份并恢复用户剪贴板**：不恢复等于偷偷改了用户的内容；
/// - 失败一律返回 [ReadBackResult.failure]，不抛异常；超时是常态（用户可能还没复制）。
/// - 所有系统能力都通过 [BridgeActuator] 注入，单测用假实现，**不碰真实窗口/剪贴板**。
library;

/// 系统能力的抽象：窗口激活、按键、剪贴板、剪贴板序列号。
///
/// 宿主侧（Windows）用 Win32 实现：`SetForegroundWindow` / `SendInput` /
/// `GetClipboardData` / `GetClipboardSequenceNumber`。
class BridgeActuator {
  const BridgeActuator({
    required this.activateWindow,
    required this.sendKeys,
    required this.readClipboard,
    required this.writeClipboard,
    required this.clipboardSequence,
  });

  /// 按窗口标题/进程名激活窗口；返回 false = 没能抢到前台（Windows 前台锁）。
  final Future<bool> Function(String windowHint) activateWindow;

  /// 发送组合键，例如 `['ctrl+a', 'ctrl+c']`。
  final Future<void> Function(List<String> chords) sendKeys;

  final Future<String?> Function() readClipboard;

  final Future<void> Function(String text) writeClipboard;

  /// 剪贴板序列号：每次有程序写入剪贴板都会变。比比较文本可靠。
  final Future<int> Function() clipboardSequence;
}

/// 回读结果。
class ReadBackResult {
  const ReadBackResult._(this.ok, this.text, this.message);

  const ReadBackResult.success(String text)
      : this._(true, text, '已取回内容');

  const ReadBackResult.failure(String message) : this._(false, '', message);

  final bool ok;
  final String text;
  final String message;
}

/// 剪贴板回读。
class ClipboardReadBack {
  ClipboardReadBack({
    required this.actuator,
    this.timeout = const Duration(seconds: 3),
    this.pollInterval = const Duration(milliseconds: 120),
    this.maxChars = 20000,
  });

  final BridgeActuator actuator;
  final Duration timeout;
  final Duration pollInterval;

  /// 抓回来的内容长度上限（防止整页、整本被塞进来）。
  final int maxChars;

  /// 收割一次结果。
  ///
  /// [previousClipboard]：调用方若知道"用户原来的剪贴板"，传进来会在结束时恢复；
  /// 不知道就传 null（那就不恢复，但至少在 UI 上提示过"已复制"）。
  Future<ReadBackResult> fetch({
    required String windowHint,
    String? previousClipboard,
  }) async {
    final bool activated = await actuator.activateWindow(windowHint);
    if (!activated) {
      return const ReadBackResult.failure('没能切到那个窗口，请先手动切过去再试');
    }

    String? backup = previousClipboard;
    try {
      backup ??= await actuator.readClipboard();
      final int before = await actuator.clipboardSequence();

      await actuator.sendKeys(<String>['ctrl+a', 'ctrl+c']);

      final int deadline = timeout.inMilliseconds;
      int waited = 0;
      while (waited < deadline) {
        await Future<void>.delayed(pollInterval);
        waited += pollInterval.inMilliseconds;
        final int now = await actuator.clipboardSequence();
        if (now == before) continue;

        final String? raw = await actuator.readClipboard();
        final String clean = cleanAnswer(raw ?? '');
        if (clean.isEmpty) continue; // 复制到了空白（例如只选中了空行），继续等
        return ReadBackResult.success(clean);
      }
      return const ReadBackResult.failure('没有取到内容（可能还没复制完，或那个窗口不支持 Ctrl+A/C）');
    } catch (e) {
      return ReadBackResult.failure('取回失败：$e');
    } finally {
      // 无论如何都恢复用户原来的剪贴板。
      if (backup != null) {
        try {
          await actuator.writeClipboard(backup);
        } catch (_) {
          // 恢复失败不升级成错误：用户至少已经看到了结果。
        }
      }
    }
  }

  /// 清洗 AI/词典窗口复制出来的文本。
  ///
  /// 只做**不会改变语义**的处理：去首尾空白、合并 3 行以上空行为 2 行、截断过长内容。
  /// 不做"智能排版"——那会给用户错觉（以为原文如此）。
  String cleanAnswer(String raw) {
    if (raw.isEmpty) return '';
    String s = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    // 合并连续空行：\n\n\n+ → \n\n
    s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    s = s.trim();
    if (s.length > maxChars) {
      s = '${s.substring(0, maxChars)}\n\n…（内容过长，已截断）';
    }
    return s;
  }
}
