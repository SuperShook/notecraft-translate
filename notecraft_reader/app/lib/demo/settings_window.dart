import 'package:flutter/material.dart';
import 'package:notecraft_core/notecraft_core.dart';

import '../data/library_file.dart';
import '../platform/library_export.dart';
import 'library_data.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 设置窗的开关。跟 [TagWindowController] 同一套路：一个全局单例 + 一层
/// [SettingsLayer] 挂在 app_shell 的 Stack 最上面。
class SettingsWindowController extends ChangeNotifier {
  bool _open = false;
  bool get isOpen => _open;

  void show() {
    if (_open) return;
    _open = true;
    notifyListeners();
  }

  void hide() {
    if (_open) {
      _open = false;
      notifyListeners();
    }
  }

  void toggle() => _open ? hide() : show();
}

/// 全局唯一的设置窗。
final SettingsWindowController settingsWindow = SettingsWindowController();

/// 设置层。关着的时候是零尺寸的 SizedBox，不吃事件。
///
/// 开窗时机（含网页版调试入参 `?setwin=1`）在 app_shell 的 initState 里，
/// 和 tagWindow / searchWindow 一样 —— 网址入参只在那一个地方解析。
class SettingsLayer extends StatelessWidget {
  const SettingsLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settingsWindow,
      builder: (BuildContext c, Widget? _) => settingsWindow.isOpen
          ? const _SettingsWindow()
          : const SizedBox.shrink(),
    );
  }
}

/// 设置窗。
///
/// 只做一件事：把**落盘**这件事从看不见变成看得见 —— 库文件在哪、接上没有、
/// 上次写成功是什么时候、有没有报错，另外给两个手动按钮。
///
/// 所有值都是现读 [LibraryFile] 的静态状态（不是进来时拍一张快照），所以每次
/// 打开 / 每次点完按钮都会显示最新的。
class _SettingsWindow extends StatefulWidget {
  const _SettingsWindow();

  @override
  State<_SettingsWindow> createState() => _SettingsWindowState();
}

class _SettingsWindowState extends State<_SettingsWindow> {
  Offset? _pos;

  /// 手动操作正在进行：这时候两个按钮都不接点击，免得连点。
  bool _busy = false;

  /// 上一次手动操作的结果，显示在按钮下面。
  String? _feedback;

  /// 反馈行的语气：true = 成功，false = 失败，null = 中性（「已取消」那种）。
  bool? _toneOk = true;

  String _two(int v) => v < 10 ? '0$v' : '$v';

  String _stamp(DateTime d) =>
      '${d.year}-${_two(d.month)}-${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';

  Future<void> _flush() async {
    final int before = LibraryFile.writeCount;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    // flush() 自己会先做脏检测：没有待写的改动就直接返回，不算失败。
    await LibraryFile.flush();
    if (!mounted) return;
    final String? err = LibraryFile.lastError;
    final int after = LibraryFile.writeCount;
    setState(() {
      _busy = false;
      if (err != null) {
        _toneOk = false;
        _feedback = '写盘失败：$err';
      } else if (after > before) {
        _toneOk = true;
        _feedback = '已写入库文件（本次运行第 $after 次）';
      } else {
        _toneOk = true;
        _feedback = '没有待写的改动，磁盘上已经是最新';
      }
    });
  }

  Future<void> _reload() async {
    setState(() {
      _busy = true;
      _feedback = null;
    });
    final Library? disk = await LibraryFile.load();
    if (!mounted) return;
    if (disk == null) {
      setState(() {
        _busy = false;
        _toneOk = false;
        _feedback = LibraryFile.attached
            ? '磁盘上没有可用的库文件，当前库没动'
            : '这个平台没接持久化，没法重新载入';
      });
      return;
    }
    hub.adopt(disk);
    setState(() {
      _busy = false;
      _toneOk = true;
      _feedback = '已从磁盘重新载入（内存里还没写盘的改动被丢掉了）';
    });
  }

  /// 反馈行统一出口：顺带把 _busy 收掉。tone 为 null 表示中性（灰）。
  void _say(String text, {bool? tone = true}) {
    setState(() {
      _busy = false;
      _feedback = text;
      _toneOk = tone;
    });
  }

  /// 导出整库：选路径 → core 编码 → 写盘。
  ///
  /// 编码用 core 的 exportToJson：产出一份**自包含** JSON（format/version/
  /// exportedAt + library + meta），换台机器也能读回来。
  Future<void> _export() async {
    setState(() {
      _busy = true;
      _feedback = null;
    });
    final ({String? path, String? error}) pick =
        await pickExportPath('notecraft-library.json');
    if (!mounted) return;
    if (pick.error != null) {
      _say(pick.error!, tone: false);
      return;
    }
    final String? path = pick.path;
    if (path == null) {
      _say('已取消导出', tone: null);
      return;
    }
    final String text = exportToJson(hub.lib);
    final String? err = await writeTextFile(path, text);
    if (!mounted) return;
    if (err != null) {
      _say('导出失败：$err', tone: false);
      return;
    }
    _say('已导出到 $path');
  }

  /// 从文件导入：选文件 → 读 → **先解析** → 二次确认 → 覆盖内存 → 立刻写盘。
  ///
  /// 解析放在确认之前：格式不对就当场报错（不必让用户先点确认再失败），顺带
  /// 拿到文件里真实的笔记本 / 摘录条数写进确认框。
  Future<void> _import() async {
    setState(() {
      _busy = true;
      _feedback = null;
    });
    final ({String? path, String? error}) pick = await pickImportPath();
    if (!mounted) return;
    if (pick.error != null) {
      _say(pick.error!, tone: false);
      return;
    }
    final String? path = pick.path;
    if (path == null) {
      _say('已取消导入', tone: null);
      return;
    }
    final ({String? text, String? error}) read = await readTextFile(path);
    if (!mounted) return;
    final String? raw = read.text;
    if (read.error != null || raw == null) {
      _say('读不了这个文件：${read.error ?? '内容是空的'}', tone: false);
      return;
    }
    final Library lib;
    try {
      lib = importFromJson(raw);
    } on LibraryFormatException catch (e) {
      // core 的报错是给人看的（含期望值与实际值），原样显示。
      _say(e.message, tone: false);
      return;
    } catch (e) {
      _say('这个文件读不了：$e', tone: false);
      return;
    }
    if (!mounted) return;
    // 摘录的家是全库一张表，不在笔记本身上；统计直接读全库。
    final int markups = lib.markups.length;
    int missing = 0;
    for (final Notebook n in lib.notebooks) {
      if (n.bookIds.isNotEmpty && lib.booksOf(n).isEmpty) missing++;
    }
    final bool go = await _confirmImport(
      path: path,
      notebooks: lib.notebooks.length,
      markups: markups,
      missing: missing,
    );
    if (!mounted) return;
    if (!go) {
      _say('已取消导入，当前库没动', tone: null);
      return;
    }
    hub.adopt(lib);
    await LibraryFile.flush();
    if (!mounted) return;
    final String? err = LibraryFile.lastError;
    final String tail = err == null ? '，已写盘' : '，但写盘失败：$err';
    final String lack = missing == 0 ? '' : '，其中 $missing 本笔记本缺书';
    _say('已从文件导入 ${lib.notebooks.length} 本笔记本 · $markups 条摘录$lack$tail');
  }

  /// 导入前的二次确认：把「会覆盖什么」和「覆盖后撤不回来」写清楚。
  Future<bool> _confirmImport({
    required String path,
    required int notebooks,
    required int markups,
    required int missing,
  }) async {
    final t = context.tok;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        backgroundColor: t.panel,
        title: Text(
          '用这个文件覆盖当前库？',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: t.text,
          ),
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                path,
                style: TextStyle(fontSize: 10.5, height: 1.4, color: t.faint),
              ),
              const SizedBox(height: 10),
              Text(
                '文件里：$notebooks 本笔记本 · $markups 条摘录'
                '${missing == 0 ? '' : '（其中 $missing 本缺书）'}',
                style: TextStyle(fontSize: 12, color: t.text),
              ),
              const SizedBox(height: 10),
              Text(
                '继续会整库覆盖现在的所有笔记本、摘录、记录（包括还没写盘的改动），'
                '覆盖后立刻写盘，撤不回来。',
                style: TextStyle(fontSize: 11.5, height: 1.5, color: t.muted),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(c).pop(false),
            child: Text('取消', style: TextStyle(fontSize: 12.5, color: t.muted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(c).pop(true),
            child: Text(
              '覆盖导入',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: t.rose,
              ),
            ),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return LayoutBuilder(
      builder: (BuildContext c, BoxConstraints cons) {
        final double w = (cons.maxWidth - 80).clamp(360.0, 540.0);
        final double h = (cons.maxHeight - 80).clamp(320.0, 520.0);
        final Offset def = Offset(
          (cons.maxWidth - w) / 2,
          ((cons.maxHeight - h) / 2 - 16).clamp(8.0, double.infinity),
        );
        final Offset p = _pos ?? def;
        final Offset at = Offset(
          p.dx.clamp(8.0, (cons.maxWidth - w - 8).clamp(8.0, double.infinity)),
          p.dy.clamp(8.0, (cons.maxHeight - h - 8).clamp(8.0, double.infinity)),
        );
        return Stack(
          children: <Widget>[
            Positioned(
              left: at.dx,
              top: at.dy,
              child: Material(
                color: Colors.transparent,
                child: SizedBox(
                  width: w,
                  height: h,
                  child: Container(
                    decoration: BoxDecoration(
                      color: t.panel,
                      borderRadius: NRadius.r12,
                      border: Border.all(color: t.line2),
                      boxShadow: NShadow.sh3,
                    ),
                    child: ClipRRect(
                      borderRadius: NRadius.r12,
                      child: Column(
                        children: <Widget>[
                          _titleBar(t),
                          Expanded(child: _body(t)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _titleBar(NoteTokens t) {
    final String? p = LibraryFile.path;
    final String sub = p == null ? '未启用' : '库文件已启用';
    return MouseRegion(
      cursor: SystemMouseCursors.move,
      child: GestureDetector(
        onPanUpdate: (DragUpdateDetails d) =>
            _pos = (_pos ?? Offset.zero) + d.delta,
        child: Container(
          height: 44,
          padding: const EdgeInsets.only(left: 13, right: 6),
          decoration: BoxDecoration(
            color: t.panel2,
            border: Border(bottom: BorderSide(color: t.line)),
          ),
          child: Row(
            children: <Widget>[
              NIcon(NIc.set, size: 15, color: t.accent2),
              const SizedBox(width: 9),
              Expanded(
                child: Row(
                  children: <Widget>[
                    Text(
                      '设置',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: t.text,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        sub,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: t.faint),
                      ),
                    ),
                  ],
                ),
              ),
              NIconButton(
                ic: NIc.close,
                tooltip: '关闭',
                size: 26,
                onTap: settingsWindow.hide,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(NoteTokens t) {
    final String? path = LibraryFile.path;
    final DateTime? savedAt = LibraryFile.lastSavedAt;
    final String? err = LibraryFile.lastError;
    final int writes = LibraryFile.writeCount;
    final bool attached = LibraryFile.attached;

    final String savedText = savedAt != null
        ? _stamp(savedAt)
        : (writes == 0 ? '本次运行还没写过盘' : '未知');

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _row(
            t,
            '库文件',
            path ?? '未启用（这个平台没有落盘，或还没探测到可写目录）',
            color: path == null ? t.faint : t.text,
          ),
          _row(t, '自动落盘', attached ? '已接上，改动会自动写盘' : '未启用',
              color: attached ? t.ok : t.faint),
          _row(t, '上次写盘', savedText),
          _row(t, '本次写盘', '$writes 次'),
          _row(t, '上次错误', err ?? '无', color: err == null ? t.faint : t.rose),
          const SizedBox(height: 4),
          const NSep(height: 1, vertical: false),
          const SizedBox(height: 10),
          // 四个按钮排成两行两列。为什么不直接用裸 Wrap：NPillButton 内部是
          // Container → Center，而 Wrap 给孩子的是**有界**宽度，Center 会撑满
          // 整格 —— 每个按钮都会变成一整行。给个半步宽的盒子才是「两个一行」。
          LayoutBuilder(
            builder: (BuildContext c, BoxConstraints bc) {
              final double half = (bc.maxWidth - 8) / 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  SizedBox(
                    width: half,
                    child: NPillButton(
                      label: '立即保存',
                      ic: NIc.check,
                      primary: true,
                      tooltip: '把内存里没写盘的改动手动写一次',
                      onTap: _busy ? null : () => _flush(),
                    ),
                  ),
                  SizedBox(
                    width: half,
                    child: NPillButton(
                      label: '重新载入',
                      ic: NIc.refresh,
                      tooltip: '丢掉内存里的改动，把磁盘上的库读回来',
                      onTap: _busy ? null : () => _reload(),
                    ),
                  ),
                  SizedBox(
                    width: half,
                    child: NPillButton(
                      label: '导出到文件…',
                      ic: NIc.export,
                      tooltip: '把整库写成一个自包含 JSON（含书、笔记本、摘录、复习记录）',
                      onTap: _busy ? null : () => _export(),
                    ),
                  ),
                  SizedBox(
                    width: half,
                    child: NPillButton(
                      label: '从文件导入…',
                      ic: NIc.folderOpen,
                      tooltip: '从 JSON 文件整库覆盖 —— 会先弹一次确认',
                      onTap: _busy ? null : () => _import(),
                    ),
                  ),
                ],
              );
            },
          ),
          if (_feedback != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _feedback!,
              style: TextStyle(
                fontSize: 11.5,
                color: _toneOk == null ? t.faint : (_toneOk! ? t.ok : t.rose),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            '「重新载入」会把磁盘上的那份库换进内存，还没写盘的改动会丢掉；'
            '「立即保存」只写盘，不动内存。'
            '「导出到文件…」写出的是一份自包含 JSON；「从文件导入…」会整库覆盖，'
            '覆盖前有一次确认，覆盖后立刻写盘。',
            style: TextStyle(fontSize: 10.5, height: 1.5, color: t.faint),
          ),
        ],
      ),
    );
  }

  Widget _row(NoteTokens t, String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: TextStyle(fontSize: 11.5, color: t.faint),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: color ?? t.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
