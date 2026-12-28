// 侧键状态机的纯逻辑测试：不碰 UI、不碰渲染。
//
// 位值来自本次日志实测：0x1 笔尖、0x5 内侧键（0x1|0x4）、0x7 外侧键（0x1|0x2|0x4）。
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/input/stylus_input_machine.dart';

void main() {
  StylusInputMachine hold() => StylusInputMachine(
        bindings: const <StylusBinding>[
          StylusBinding(0x4, StylusAction.eraserHold),
          StylusBinding(0x2, StylusAction.eraserHold),
        ],
      );

  test('笔尖接触（0x1）不触发橡皮', () {
    final m = hold();
    final o = m.handle(pointer: 1, buttons: 0x1, isDown: true);
    expect(o.eraser, isFalse);
  });

  test('内侧键 0x5：按住生效 → 立刻为真', () {
    final m = hold();
    expect(m.handle(pointer: 1, buttons: 0x5, isDown: true).eraser, isTrue);
  });

  test('松开（buttons 回到 0x1）→ 立刻回笔', () {
    final m = hold();
    m.handle(pointer: 1, buttons: 0x5, isDown: true);
    final o = m.handle(pointer: 1, buttons: 0x1, isUp: true);
    expect(o.eraser, isFalse);
  });

  test('外侧键 0x7 也按绑定生效', () {
    final m = hold();
    expect(m.handle(pointer: 1, buttons: 0x7, isDown: true).eraser, isTrue);
  });

  test('接触锁存：之后 move 只报 0x1 仍然擦（驱动只报按下沿的情况）', () {
    final m = hold();
    m.handle(pointer: 1, buttons: 0x5, isDown: true);
    expect(m.handle(pointer: 1, buttons: 0x1).eraser, isFalse);
  });

  test('up 清锁存 → 不能出现“只能进不能出”', () {
    final m = hold();
    m.handle(pointer: 1, buttons: 0x5, isDown: true);
    m.handle(pointer: 1, buttons: 0x1);
    expect(m.handle(pointer: 1, buttons: 0x0, isUp: true).eraser, isFalse);
  });

  test('cancel 同样清干净', () {
    final m = hold();
    m.handle(pointer: 1, buttons: 0x5, isDown: true);
    expect(m.handle(pointer: 1, buttons: 0x0, isCancel: true).eraser, isFalse);
  });

  test('绑定 none = 这个键不接管（遵循驱动，不重复处理）', () {
    final m = StylusInputMachine(
      bindings: const <StylusBinding>[
        StylusBinding(0x2, StylusAction.none),
        StylusBinding(0x4, StylusAction.eraserHold),
      ],
    );
    // 0x7 含 0x2：按表顺序先命中 0x2 → none ⟹ 不接管
    expect(m.handle(pointer: 1, buttons: 0x7, isDown: true).eraser, isFalse);
  });

  test('切换模式：按下沿翻一次，接触内的重复事件不再翻', () {
    final m = StylusInputMachine(
      bindings: const <StylusBinding>[
        StylusBinding(0x4, StylusAction.eraserToggle),
      ],
      fallbackBarrel: StylusAction.none,
    );
    expect(m.handle(pointer: 1, buttons: 0x5, isDown: true).eraser, isTrue);
    expect(m.handle(pointer: 1, buttons: 0x5).eraser, isTrue); // 不翻
    m.handle(pointer: 1, buttons: 0x1, isUp: true);             // 抬手不清切换态
    expect(m.eraser, isTrue);
    expect(m.handle(pointer: 1, buttons: 0x5, isDown: true).eraser, isFalse);
  });

  test('切换态可被 resetToggle 清掉（用户手动改工具时）', () {
    final m = StylusInputMachine(
      bindings: const <StylusBinding>[
        StylusBinding(0x4, StylusAction.eraserToggle),
      ],
      fallbackBarrel: StylusAction.none,
    );
    m.handle(pointer: 1, buttons: 0x5, isDown: true);
    expect(m.eraser, isTrue);
    m.resetToggle();
    expect(m.eraser, isFalse);
  });

  test('多指针互不影响', () {
    final m = hold();
    m.handle(pointer: 1, buttons: 0x5, isDown: true);
    expect(m.eraser, isTrue);
    m.handle(pointer: 2, buttons: 0x1, isDown: true);
    expect(m.eraser, isTrue);
    expect(m.handle(pointer: 1, buttons: 0x0, isUp: true).eraser, isFalse);
  });

  test('笔尾（inverted）同样触发，抬起即停', () {
    final m = hold();
    expect(m.handle(pointer: 3, buttons: 0x1, inverted: true, isDown: true).eraser,
        isTrue);
    expect(m.handle(pointer: 3, buttons: 0x0, isUp: true).eraser, isFalse);
  });

  test('悬停无键：不触发、状态不变', () {
    final m = hold();
    final o = m.handle(pointer: 1, buttons: 0x0, isHover: true);
    expect(o.eraser, isFalse);
    expect(o.changed, isFalse);
  });

  test('penInContact：接触时要求宿主吃掉合成鼠标', () {
    final m = hold();
    final down = m.handle(pointer: 1, buttons: 0x1, isDown: true);
    expect(down.eatSyntheticMouse, isTrue);
    final up = m.handle(pointer: 1, buttons: 0x0, isUp: true);
    expect(up.eatSyntheticMouse, isFalse);
  });

  test('changed 只在状态翻转时为真（供日志/重画节流）', () {
    final m = hold();
    expect(m.handle(pointer: 1, buttons: 0x5, isDown: true).changed, isTrue);
    expect(m.handle(pointer: 1, buttons: 0x5).changed, isFalse);
  });
}
