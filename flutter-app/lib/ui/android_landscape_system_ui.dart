// lib/ui/android_landscape_system_ui.dart
//
// 安卓横屏全屏：把系统状态栏 / 导航栏收起来，退出横屏自动还原。
//
// 为什么放在界面层而不是 `MainActivity`：
//  * 横屏判定与全局布局用的是同一个 `isHandsetLandscape` / `MediaQuery`
//    口径，旋转、分屏、窗口尺寸变化都由 Flutter 自己重算，不会出现
//    「Activity 认为横屏、Flutter 还在竖屏」两套状态；
//  * Web / Windows / iOS 没有这套原生栏，统一在这里用平台判断挡掉。
//
// 用 `immersiveSticky` 而不是 `immersive`：用户在横屏里从边缘划出系统栏后，
// 几秒无操作会重新收起，不会留下一条永久占高度的栏。退出横屏恢复
// `edgeToEdge`，与 `main()` 的初始模式、`systemOverlayStyleFor` 的透明底配套。

import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChrome, SystemUiMode;

/// 包住应用首页：Android 横屏时隐藏系统栏，其余平台 / 竖屏原样透传。
class AndroidLandscapeSystemUi extends StatefulWidget {
  const AndroidLandscapeSystemUi({required this.child, super.key});

  final Widget child;

  @override
  State<AndroidLandscapeSystemUi> createState() =>
      _AndroidLandscapeSystemUiState();
}

class _AndroidLandscapeSystemUiState extends State<AndroidLandscapeSystemUi>
    with WidgetsBindingObserver {
  /// null = 还没算过；true = 当前应隐藏。
  bool? _hidden;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 旋转、分屏拖动、系统栏显隐都会让 MediaQuery 变化，这里统一重算。
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    _update(_isAndroid && landscape);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从后台回来时系统可能把栏重新显示出来；按当前方向再申明一次。
    if (state == AppLifecycleState.resumed) {
      final hidden = _hidden;
      if (hidden != null) unawaited(_apply(hidden));
    }
  }

  void _update(bool hidden) {
    if (_hidden == hidden) return;
    _hidden = hidden;
    unawaited(_apply(hidden));
  }

  Future<void> _apply(bool hidden) async {
    if (!_isAndroid) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(
        hidden ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    } catch (_) {
      // 个别定制 ROM 不实现这个通道：保持原状，不让布局因系统栏失败而炸。
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // 页面销毁（热重启 / 测试拆树）时把栏还回去，避免下一次启动继承隐藏态。
    if (_hidden == true) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
