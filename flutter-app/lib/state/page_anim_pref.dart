// lib/state/page_anim_pref.dart
//
// 「页面切换动画」开关（三页之间的圆形扩散）的唯一存放点。
//
// 为什么不用 ChangeNotifier + Provider：
//   · 读它的两个地方都不在 Provider 树的正中间 —— 一个是**建路由的那一刻**
//     （`ui/page_reveal.dart`，context 只用来量宽度），一个是「更多」抽屉里的
//     那一行；而 `test/ui/header_test.dart` 之类是裸 `MaterialApp` 挂的组件，
//     抽屉一开就会去取状态，有 Provider 依赖就直接崩。
//   · 照 `ui/pointer_origin.dart` 的做法：静态持有 + [ValueNotifier] 给 UI 订阅，
//     跨进程的持久化交给装配层（`main.dart`）读 prefs、挂写回。
//
// **按屏档分别记值**（与 React 端 `state/page-anim.tsx` 同语义、同键名）：
//   · 小屏档（<900，[Breaks.desktop] 之下）缺省**开** —— 加开关之前的行为，
//     手机上整页长在指尖底下这件事说得通；
//   · 大屏档（>=900）也缺省**开**（2026-12-01 起）—— 页面切换的观感不按设备尺寸
//     打折，觉得 0.8 秒拖沓的人自己在抽屉里关掉；两档各存一个键
//     （`pageAnim` / `pageAnimWide`），「手机开着、电脑关着」这种组合仍然成立。
// 抽屉里那一行永远显示**当前屏档**的值，点了只改当前那档。
import 'package:flutter/foundation.dart';

abstract final class PageAnimPref {
  /// 小屏档（<900）。true = 切页时播圆形扩散。缺省开。
  static final ValueNotifier<bool> compact = ValueNotifier<bool>(true);

  /// 大屏档（>=900）。true = 切页时播圆形扩散。缺省开。
  static final ValueNotifier<bool> wide = ValueNotifier<bool>(true);

  /// 当前屏档那一份可监听值 —— 「更多」抽屉里那一行订阅它。
  static ValueNotifier<bool> listenable({required bool isWide}) =>
      isWide ? wide : compact;

  /// 当前屏档此刻的值 —— 建路由、判「要不要播」都读它。
  static bool valueFor({required bool isWide}) =>
      listenable(isWide: isWide).value;

  /// 装配层读完 prefs 调一次。
  ///
  /// 两档同一条规矩：只认 `'0'` 为关（键不存在 / 其它值都当开）。
  /// 大屏档原来只认 `'1'` 为开（缺省关），2026-12-01 起改成与小屏一致。
  static void load({String? compactStored, String? wideStored}) {
    compact.value = compactStored != '0';
    wide.value = wideStored != '0';
  }

  static void Function(bool isWide, bool value)? _persist;

  /// 装配层注入写回（`prefs.writeString`）：参数是「哪一档」和「新值」。
  static void attachPersist(void Function(bool isWide, bool value) persist) =>
      _persist = persist;

  /// 「更多」抽屉里那一行点一下：只翻当前档。
  static void toggle({required bool isWide}) => set(
    isWide: isWide,
    value: !valueFor(isWide: isWide),
  );

  static void set({required bool isWide, required bool value}) {
    final notifier = listenable(isWide: isWide);
    if (notifier.value == value) return;
    notifier.value = value;
    _persist?.call(isWide, value);
  }
}
