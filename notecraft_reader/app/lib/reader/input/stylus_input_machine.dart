/// 数位笔按钮 → 功能的映射与状态机（纯逻辑，无 Flutter 依赖，可单测）。
///
/// 事件模型照 Krita（KisShortcutMatcher::buttonPressed / buttonReleased）：
/// 侧键与笔尾都是"每一次接触事件"带的信息，按下是边沿、抬起也是边沿。
///
/// 与驱动的关系（用户裁定选 B：遵循驱动）：
///   驱动把侧键映射成什么，我们就当成什么。应用不重新解释物理按键，
///   只认 PointerEvent.buttons 里实际出现的位，查绑定表得到功能。
///   这样不会出现"一个操作两条指令"：驱动已经把它转成某个位，我们只执行一次。
library;

/// 一个按钮位可以绑定的功能。
enum StylusAction {
  /// 不接管（交给系统/驱动）。
  none,

  /// 橡皮：按住生效（按下擦、松开立刻回笔）。
  eraserHold,

  /// 橡皮：按一下切换（按一次进、再按一次出）。
  eraserToggle,
}

/// 位 → 功能。
class StylusBinding {
  const StylusBinding(this.bit, this.action);

  /// PointerEvent.buttons 里的那一位（例如 0x2、0x4）。
  final int bit;

  final StylusAction action;
}

/// 一次事件的处理结果。
class StylusOutcome {
  const StylusOutcome({
    required this.eraser,
    required this.changed,
    required this.reason,
    this.eatSyntheticMouse = false,
  });

  /// 现在是否按橡皮处理（喂给 InkController.deviceEraser）。
  final bool eraser;

  /// 与上一状态相比是否变化（只在变化时打日志 / 重画）。
  final bool changed;

  /// 变化原因，诊断用。
  final String reason;

  /// Windows 会替笔合成鼠标事件（Krita 用 eatOneMousePress 吃掉）。
  /// 为 true 时宿主应忽略这批合成鼠标，避免一次操作两条指令。
  final bool eatSyntheticMouse;
}

/// 侧键状态机。
///
/// 约定：
/// 1. 按 pointer 记账，多支笔互不影响；
/// 2. 接触锁存：某些驱动只在按下那一刻报位，之后 move 不再带 —— 这一次接触里
///    见过触发位就锁到 up/cancel 为止（是"这一次接触"的属性，抬手即清）；
/// 3. 切换模式只在按下沿翻转，绝不逐事件翻；
/// 4. up/cancel 一定清锁存，否则就是"只能进不能出"。
class StylusInputMachine {
  StylusInputMachine({
    List<StylusBinding> bindings = const <StylusBinding>[],
    StylusAction fallbackBarrel = StylusAction.eraserHold,
  })  : _bindings = List<StylusBinding>.unmodifiable(bindings),
        _fallbackBarrel = fallbackBarrel;

  final List<StylusBinding> _bindings;
  final StylusAction _fallbackBarrel;

  final Map<int, bool> _latched = <int, bool>{};
  final Map<int, bool> _wasDown = <int, bool>{};
  final Map<int, bool> _inContact = <int, bool>{};

  bool _toggleOn = false;

  /// 当前事件上触发位是否按着（按住模式的唯一来源）。
  /// 每根指针：这一次事件上触发位是否按着（按住模式的唯一来源，按指针独立）。
  final Map<int, bool> _held = <int, bool>{};

  /// 当前是否按橡皮处理。
  /// 当前是否按橡皮处理。
  ///
  /// 派生，不锁存：按住模式直接等于「这一次事件的 buttons 里有触发位或笔尾」，
  /// 抬起（buttons 归零）自然就是 false。之前用锁存表，靠「同一 pointer id 的 up」
  /// 来清 —— 真实驱动常常给不到那一步（笔离开感应区、合成指针换 id），于是橡皮态
  /// 永久粘住，工具栏也夺不回来（effectiveTool 优先看它）。
  bool get eraser => _toggleOn || _held.values.any((bool v) => v);


  /// 当前是否有笔在接触（决定是否吃掉合成鼠标）。
  bool get penInContact => _inContact.values.any((bool v) => v);

  /// 切换模式当前的开关态（面板可显示）。
  bool get toggleOn => _toggleOn;

  /// 处理一次笔事件。
  ///
  /// [inverted] 虽名为"笔尾"，但按 B 方案：驱动把某个侧键映射成橡皮尾时同样
  /// 以 invertedStylus 出现 —— 我们照样遵循。
  StylusOutcome handle({
    required int pointer,
    required int buttons,
    bool inverted = false,
    bool isDown = false,
    bool isUp = false,
    bool isCancel = false,
    bool isHover = false,
  }) {
    final bool before = eraser;

    const int tipBit = 0x1;
    final bool tipDown = (buttons & tipBit) != 0;
    final int barrelBits = buttons & ~tipBit;

    // 绑定表命中就用表里的（哪怕是 none = 明确不接管）；没命中才落到默认。
    final StylusAction? boundOrNull = _actionFor(barrelBits);
    final StylusAction resolved = boundOrNull ?? _fallbackBarrel;
    final bool triggerNow =
        inverted || (barrelBits != 0 && resolved != StylusAction.none);

    if (isDown || tipDown) {
      _inContact[pointer] = true;
    }
    if (isUp || isCancel) {
      _inContact.remove(pointer);
    }
    if (isHover && !tipDown && barrelBits == 0) {
      // 悬停且没按键：不改变接触，也不触发。
      final bool afterHover = eraser;
      return StylusOutcome(
        eraser: afterHover,
        changed: before != afterHover,
        reason: 'hover',
        eatSyntheticMouse: penInContact,
      );
    }

    final bool wasDown = _wasDown[pointer] ?? false;
    final bool rising = triggerNow && !wasDown;
    _wasDown[pointer] = triggerNow;

    final StylusAction action = inverted ? StylusAction.eraserHold : resolved;

    // 这一次事件上没有触发位 ⟹ 这根指针的按住态立刻结束（「松开即回笔」）。
    if (action == StylusAction.eraserHold) {
      _held[pointer] = triggerNow;
    } else {
      _held.remove(pointer);
    }
    if (triggerNow) {
      switch (action) {
        case StylusAction.eraserHold:
          _held[pointer] = true;
          break;
        case StylusAction.eraserToggle:
          if (rising) _toggleOn = !_toggleOn;
          break;
        case StylusAction.none:
          break;
      }
    }

    if (isUp || isCancel) {
      _held.remove(pointer);
      _wasDown.remove(pointer);
    }

    final bool after = eraser;
    return StylusOutcome(
      eraser: after,
      changed: before != after,
      reason: _reason(action, barrelBits, after, rising: rising),
      eatSyntheticMouse: penInContact,
    );
  }

  /// 用户手动改工具时调用：退出切换态，避免"选了笔却还在擦"。
  void resetToggle() {
    _toggleOn = false;
  }

  StylusAction? _actionFor(int barrelBits) {
    if (barrelBits == 0) return null;
    for (final StylusBinding b in _bindings) {
      if ((barrelBits & b.bit) != 0) return b.action;
    }
    return null;
  }

  String _reason(StylusAction action, int barrelBits, bool on,
      {required bool rising}) {
    final String bits = '0x' + barrelBits.toRadixString(16);
    switch (action) {
      case StylusAction.eraserHold:
        return (on ? 'hold:on bit=' : 'hold:off bit=') + bits;
      case StylusAction.eraserToggle:
        return rising ? (on ? 'toggle:on' : 'toggle:off') : 'toggle:keep';
      case StylusAction.none:
        return on ? 'latched:on' : 'latched:off';
    }
  }
}
