// Notecraft · 书籍库悬浮钮
//
// 一个能拖着走的圆钮，点一下开书籍库窗。它挂在 app_shell 的 Stack 最上层，
// 所以阅读页、工作区、复习区、书架上面都浮得起来 —— 这就是它不做进
// 书架那一屏、而是做成一层的理由。
//
// 位置只记在内存里：它是「先挪开一下」的东西，重开应用回到右下角。
// 拖到哪就停在哪，窗口尺寸变了会被夹回可视区（见 [_LibraryFabLayerState.build]）。

import 'package:flutter/material.dart';

import 'library_window.dart';
import 'tokens.dart';
import 'widgets.dart';

/// 悬浮钮的显隐开关。
///
/// 接口是钉死的（别的会话按它调用）：show / hide / toggle / visible。
///
/// 它是 [ChangeNotifier] 而不是普通类：界面那一层靠 ListenableBuilder
/// 挂它身上，show/hide 必须能通知到界面（tag_window 的控制器同一套路）。
/// 默认**不显示** —— 由调用方喊 `libraryFab.show()` 才出现。
class LibraryFabController extends ChangeNotifier {
  bool _visible = false;

  bool get visible => _visible;

  void show() {
    if (_visible) return;
    _visible = true;
    notifyListeners();
  }

  void hide() {
    if (!_visible) return;
    _visible = false;
    notifyListeners();
  }

  void toggle() {
    _visible = !_visible;
    notifyListeners();
  }
}

/// 全局一份：谁都能让这个钮出现或消失。
final LibraryFabController libraryFab = LibraryFabController();

/// 书籍库悬浮钮的浮层。
///
/// StatefulWidget：位置是这一层自己的状态（[LibraryFabController] 只管显隐，
/// 拖动不改动它 —— 否则每次拖动都会让所有监听者重建）。
class LibraryFabLayer extends StatefulWidget {
  const LibraryFabLayer({super.key});

  @override
  State<LibraryFabLayer> createState() => _LibraryFabLayerState();
}

class _LibraryFabLayerState extends State<LibraryFabLayer> {
  /// 右下角的默认位置：按钮边长 + 离边距离。
  static const double _size = 44;
  static const double _gap = 16;

  /// 拖过之后的位置。null = 还没拖过，每帧按右下角现算（窗口尺寸变了也贴得住）。
  Offset? _pos;

  /// 本次 build 算出来的落点。拖动开始时用它当起点 —— 不用 Offset.zero，
  /// 那样第一下拖动会先跳到左上角。
  Offset _shownAt = Offset.zero;

  void _onPanStart(DragStartDetails _) {
    setState(() => _pos = _shownAt);
  }

  void _onPanUpdate(DragUpdateDetails d) {
    setState(() => _pos = (_pos ?? _shownAt) + d.delta);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: libraryFab,
      builder: (BuildContext context, Widget? _) {
        if (!libraryFab.visible) return const SizedBox.shrink();
        return LayoutBuilder(
          builder: (BuildContext context, BoxConstraints c) {
            final double w = c.maxWidth.isFinite ? c.maxWidth : 1280;
            final double h = c.maxHeight.isFinite ? c.maxHeight : 800;
            final Offset at =
                _pos ?? Offset(w - _size - _gap, h - _size - _gap);
            // 夹在可视区内：拖到屏幕外就再也点不着了。
            final Offset clamped = Offset(
              at.dx.clamp(0.0, (w - _size).clamp(0.0, double.infinity)),
              at.dy.clamp(0.0, (h - _size).clamp(0.0, double.infinity)),
            );
            _shownAt = clamped;
            return Stack(
              children: <Widget>[
                Positioned(
                  left: clamped.dx,
                  top: clamped.dy,
                  child: _button(context),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _button(BuildContext context) {
    final NoteTokens t = context.tok;
    return Tooltip(
      message: '书籍库',
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: GestureDetector(
          // 用 restore 而不是 show：窗口可能正停在「选书选到一半」的状态，
          // show 会把模式与「确定」回调一起重置掉，那笔没做完的选择就丢了。
          onTap: libraryWindow.restore,
          onPanStart: _onPanStart,
          onPanUpdate: _onPanUpdate,
          child: Semantics(
            button: true,
            label: '书籍库',
            child: Container(
              width: _size,
              height: _size,
              decoration: BoxDecoration(
                color: t.panel,
                shape: BoxShape.circle,
                border: Border.all(color: t.line2),
                boxShadow: NShadow.sh3,
              ),
              child: Center(
                child: NIcon(NIc.library, size: 20, color: t.accent2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
