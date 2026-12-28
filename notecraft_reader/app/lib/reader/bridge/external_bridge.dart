/// 外部应用桥接：把选中的词/句交给用户本机的外部应用处理。
///
/// 设计见 `docs/BRIDGE-DESIGN.md`。这里只做**纯逻辑**：
///   · 拼参数（URL Scheme / 命令行 / 剪贴板）
///   · 通过注入的 [ProcessRunner] / [ClipboardWriter] 执行
/// 真正的进程启动与剪贴板读写由宿主注入（单测里用假实现，**不启动任何进程、不碰系统剪贴板**）。
library;

/// 桥接方式。
enum BridgeMode {
  /// 用 URL Scheme 拉起应用，例如 `eudic://dict/hello`。
  urlScheme,

  /// 用命令行启动，例如 `goldendict.exe "hello"`。
  command,

  /// 把文本写进系统剪贴板，然后由宿主激活目标窗口（AI 对话类用这个）。
  clipboard,
}

/// 一个可用的桥接目标。
class BridgeTarget {
  const BridgeTarget({
    required this.id,
    required this.name,
    required this.mode,
    this.template = '',
    this.windowHint,
    this.supportsReadBack = false,
  });

  /// 稳定标识（设置里存这个）。
  final String id;

  /// 展示名。
  final String name;

  final BridgeMode mode;

  /// 模板，`%s` 会被替换成文本。
  ///
  /// · urlScheme：`eudic://dict/%s`
  /// · command：`goldendict.exe "%s"`（引号由调用方写好，见 [buildCommandArgs]）
  /// · clipboard：忽略
  final String template;

  /// 需要激活的窗口标题/进程名（剪贴板模式用）。
  final String? windowHint;

  /// 是否支持"取回结果"（AI 对话类为 true；词典类为 false）。
  final bool supportsReadBack;

  /// 是否能把文本塞进模板。
  bool get isUsable => mode == BridgeMode.clipboard || template.contains('%s');

  /// 把 [text] 代入模板。
  ///
  /// 模板里没有 `%s` 时抛 [ArgumentError] —— 这是配置错误，应该在设置界面就挡住，
  /// 不要静默拼一个奇怪的结果。
  String renderTemplate(String text) {
    if (!template.contains('%s')) {
      throw ArgumentError('bridge target "$id" 的模板缺少 %s 占位符');
    }
    return template.replaceAll('%s', text);
  }

  /// 命令行模式下的可执行文件与参数。
  ///
  /// 模板按第一个空格切成「程序 + 参数」；参数两侧的引号会去掉，
  /// 因为 `Process.run` 传的是参数数组，不该带 shell 引号。
  /// 例：`goldendict.exe "%s"` + `photosynthesis` → (`goldendict.exe`, [`photosynthesis`])
  (String, List<String>) buildCommandArgs(String text) {
    final String rendered = renderTemplate(text).trim();
    final int sp = rendered.indexOf(' ');
    if (sp <= 0) return (rendered, const <String>[]);
    final String exe = rendered.substring(0, sp);
    String arg = rendered.substring(sp + 1).trim();
    if (arg.length >= 2 && arg.startsWith('"') && arg.endsWith('"')) {
      arg = arg.substring(1, arg.length - 1);
    }
    return (exe, arg.isEmpty ? const <String>[] : <String>[arg]);
  }
}

/// 桥接执行结果。
class BridgeResult {
  const BridgeResult._(this.ok, this.message, {this.needsPaste = false});

  const BridgeResult.ok([String message = '已交给外部应用'])
      : this._(true, message);

  /// 剪贴板模式：宿主还需要激活窗口并提示用户粘贴。
  const BridgeResult.clipboard([String message = '已复制到剪贴板'])
      : this._(true, message, needsPaste: true);

  const BridgeResult.failure(String message) : this._(false, message);

  final bool ok;
  final String message;

  /// true = 内容在剪贴板里，宿主负责激活 [BridgeTarget.windowHint] 指定的窗口。
  final bool needsPaste;
}

/// 启动进程的抽象（宿主注入真实实现，测试注入假实现）。
typedef ProcessRunner = Future<bool> Function(String executable, List<String> args);

/// 写剪贴板的抽象。
typedef ClipboardWriter = Future<void> Function(String text);

/// 桥接执行器。
class ExternalBridge {
  ExternalBridge({required this.runProcess, required this.setClipboard});

  final ProcessRunner runProcess;
  final ClipboardWriter setClipboard;

  /// 把 [text] 交给 [target]。
  ///
  /// 任何失败都返回 [BridgeResult.failure]，**不抛异常**：
  /// 查词/问 AI 失败是常见情况（应用没装、模板写错），不应该炸到 UI。
  Future<BridgeResult> invoke(BridgeTarget target, String text) async {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return const BridgeResult.failure('没有选中内容');
    if (!target.isUsable) {
      return const BridgeResult.failure('这个外部应用的配置不完整（缺少 %s）');
    }

    try {
      switch (target.mode) {
        case BridgeMode.urlScheme:
          final String uri = target.renderTemplate(
              Uri.encodeComponent(trimmed).replaceAll('%20', ' '));
          // Windows 上由 cmd 的 start 交给 shell 处理自定义协议。
          final bool ok =
              await runProcess('cmd', <String>['/c', 'start', '', uri]);
          return ok
              ? const BridgeResult.ok()
              : const BridgeResult.failure('没能启动外部应用');

        case BridgeMode.command:
          final (String exe, List<String> args) =
              target.buildCommandArgs(trimmed);
          final bool ok = await runProcess(exe, args);
          return ok
              ? const BridgeResult.ok()
              : const BridgeResult.failure('命令执行失败');

        case BridgeMode.clipboard:
          await setClipboard(trimmed);
          return const BridgeResult.clipboard();
      }
    } catch (e) {
      return BridgeResult.failure('调用外部应用失败：$e');
    }
  }
}

/// 开箱可用的预置目标。
///
/// 词典类不需要回读（用户在那边窗口看）；AI 对话类需要回读（把答案拿回来显示）。
const List<BridgeTarget> kBridgePresets = <BridgeTarget>[
  BridgeTarget(
    id: 'eudic',
    name: '欧路词典',
    mode: BridgeMode.urlScheme,
    template: 'eudic://dict/%s',
  ),
  BridgeTarget(
    id: 'goldendict',
    name: 'GoldenDict',
    mode: BridgeMode.command,
    template: 'goldendict.exe "%s"',
  ),
  BridgeTarget(
    id: 'doubao',
    name: '豆包',
    mode: BridgeMode.clipboard,
    windowHint: '豆包',
    supportsReadBack: true,
  ),
  BridgeTarget(
    id: 'yuanbao',
    name: '元宝',
    mode: BridgeMode.clipboard,
    windowHint: '元宝',
    supportsReadBack: true,
  ),
  BridgeTarget(
    id: 'chatgpt',
    name: 'ChatGPT 桌面版',
    mode: BridgeMode.clipboard,
    windowHint: 'ChatGPT',
    supportsReadBack: true,
  ),
];

/// 按 id 找预置目标（设置里保存的 old id 找不到时返回 null，交给调用方降级）。
BridgeTarget? bridgePresetById(String id) {
  for (final BridgeTarget t in kBridgePresets) {
    if (t.id == id) return t;
  }
  return null;
}
