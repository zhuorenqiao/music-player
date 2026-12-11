// lib/theme/theme_lookup.dart
//
// 读取「可能没有」的 ThemeState。
//
// 页面级组件（StagePreview / RadioPage / SleepPage）经常被单测单独 pump，
// 测试 harness 只挂它需要的几个 provider，不一定有 ThemeState。`context.watch
// <ThemeState?>` 找的是 `Provider<ThemeState?>`，不是「可选的 ThemeState」，
// 缺 provider 时仍然抛 ProviderNotFoundException（tests/ui/player_card_test.dart
// 就是这么挂的）。这里显式 try/catch：有 provider 就 watch（换肤会重建），
// 没有就退回 null，让组件按经典皮肤的默认值画。
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'theme_state.dart';

ThemeState? watchThemeState(BuildContext context) {
  try {
    return context.watch<ThemeState>();
  } on ProviderNotFoundException {
    return null;
  }
}
