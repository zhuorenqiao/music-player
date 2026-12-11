// lib/theme/kids_clear_scope.dart
//
// 插画皮肤浅色的「画上文字」共享开关（对译 React skin-kids.css 第 6 节）：
//
//   判定只看 `isKids && mode == light`，**不再看卡面透明度**。原来是
//   transparency >= 80 才把歌名 / 歌词 / 歌手转白，滑到 79 就退回深墨，
//   同一屏忽白忽黑；现在任何透明度都是同一套墨白。
//   （React 侧 `glass.tsx` 的 `is-card-clear` 状态位已撤掉。）
//
// 用 InheritedWidget 而不是给十几个组件加参数：Stage、歌词页、横屏播放器
// 在不同路由里，全部挂在 `MaterialApp.builder` 的这一层下面，一处判定即可。
// 只负责颜色，不参与布局，所以不触发重建以外的副作用。
import 'package:flutter/material.dart';

class KidsClearScope extends InheritedWidget {
  const KidsClearScope({
    required this.enabled,
    required super.child,
    super.key,
  });

  final bool enabled;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<KidsClearScope>()?.enabled ??
      false;

  @override
  bool updateShouldNotify(KidsClearScope oldWidget) =>
      enabled != oldWidget.enabled;
}
