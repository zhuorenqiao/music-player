// lib/ui/page_wash.dart
//
// 整页底色（对译 `app.css` 里 `.app` 的 `background: linear-gradient(135deg, …)`）。
//
// 中国风皮肤下 body / .app 都是 transparent —— 画在路由下面的那张山水要透上来，
// 页面自己就不能再铺一层不透明的纸。所以四个整页（音乐 / 电台 / 休眠 / 桌面
// 标题栏底色）统一走这里：`enabled: false` 时原样放行，一层都不画。
import 'package:flutter/material.dart';

class PageWash extends StatelessWidget {
  const PageWash({
    required this.enabled,
    required this.gradient,
    required this.child,
    super.key,
  });

  /// false = 不铺底色（中国风）。
  final bool enabled;

  final Gradient gradient;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return DecoratedBox(
      decoration: BoxDecoration(gradient: gradient),
      child: child,
    );
  }
}
