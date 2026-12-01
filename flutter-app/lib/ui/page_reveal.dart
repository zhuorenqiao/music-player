// lib/ui/page_reveal.dart
//
// 整页切换（音乐 ⇄ 电台 / 休眠）的圆形扩散过渡。
//
// 观感对齐 React 端 `src/state/page-swap.tsx`：新页以**手指按下那一点**为圆心
// 铺开，返回时沿同一圆心缩回去；节奏 820ms / 620ms，缓动同为
// `cubic-bezier(0.45, 0, 0.55, 1)`（[Cubic] 逐参数对应）。实现方式不同：React
// 那边是两层槽位 + `clip-path` 关键帧，这里直接用路由过渡 —— 三个页面本来就是
// 独立路由（见 `home_page.dart` 的注释），给 `buildTransitions` 的新页套一层
// 圆形裁剪就够了，页面树本身不动。
//
// 六个关键取舍：
//
//   1. **不手动标 opaque: false**。过渡中圆外要看得见旧页，但这件事框架自己
//      就做了：`TransitionRoute._handleStatusChanged` 在 forward/reverse 期间把
//      这一层 OverlayEntry 的 opaque 置为 false，圆外照样画旧页；一旦动画走到
//      completed 又置回路由声明的 true，旧页立刻从绘制列表里摘掉。所以停在电台
//      页时不会一直白画一个音乐页（`opaque: false` 才会，那是持续的双页绘制）。
//   2. **按屏档各记一份开关，缺省都播**。断点与 `src/styles/app.css` 的紧凑布局
//      同一条（<900，见 [isDesktop]）：两档缺省值都是「播」（2026-12-01 起大屏不再
//      默认原地换页 —— 页面切换的观感不按设备尺寸打折）。参数只留给「有人嫌 0.8 秒
//      拖沓时自己关掉」，关掉之后走第 5 条那套时长 0。
//   3. **拒绝被裁剪的子页重排**。[AnimatedBuilder] 把 [child] 单独传进去，每帧
//      只换裁剪路径，页面树一帧都不重建；`shouldReclip` 也只在圆心/进度变了才
//      认账。
//   4. **尊重「减少动态效果」**。[MediaQuery.disableAnimationsOf] 命中时原样返回
//      子页，不做裁剪（时长仍按路由走，只是画面不再有圆形边界）。
//   5. **用户能关掉它，按屏档各记一份**。「更多」抽屉里的「页面切换动画」写
//      [PageAnimPref]：关掉之后走「时长 0 + 不裁剪」，与「不播」那一档逐帧一致，
//      不是另做一套。两档各存一个键，所以手机开着、电脑关着是合法组合。
//   6. **开关要现读，不能在建路由时定死**。路由是点入口那一刻造的，但用户可能在
//      电台页里把开关拨来拨去再返回：如果时长 / 裁剪在建路由时就烤进
//      `PageRouteBuilder` 的字段里，那条已经在栈上的路由就永远停在旧档 —— 在关着
//      的状态进电台、再打开开关、点「音乐」，返回会**没有动画**（要到下一次
//      新造路由才生效）。所以这里自己写 [PageRevealRoute]：时长与裁剪都读**实时**
//      的开关，`didPop` 里再按当时的开关重设一次 controller 时长（controller 是
//      push 那一刻按 `transitionDuration` 造的，不重设就还是旧时长）。
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/breakpoints.dart';
import '../state/page_anim_pref.dart';
import 'pointer_origin.dart';

/// 铺开的时长：0.82 秒。React 端同样是 820ms。
const Duration kRevealDuration = Duration(milliseconds: 820);

/// 收回的时长：0.62 秒，比铺开略短。
const Duration kRetractDuration = Duration(milliseconds: 620);

/// 缓动曲线，与 React 端 `cubic-bezier(0.45, 0, 0.55, 1)` 逐参数一致。
///
/// 半径不能前段猛冲：圆心贴着右上角，半径还没走到一半，屏幕就被盖掉大半了。
/// 这条对称曲线在前 37% 里只走 40%，中段那圈边扫过屏幕时看得清。
const Cubic kRevealCurve = Cubic(0.45, 0.0, 0.55, 1.0);

/// 整页切换路由：音乐 ⇄ 电台 / 休眠。
///
/// [builder] 就是目标页本体（[RadioPage] / [SleepPage]），与原来 `pageBuilder`
/// 的签名一致，只是这里替调用方把「从哪儿长出来」算好了。
///
/// [animate] 不传（默认）就**每次 push / pop 时现读** [PageAnimPref]（「更多」
/// 抽屉里的开关）—— 只有测试 / 预置场景才传固定值。
Route<void> pageRevealRoute({
  required BuildContext context,
  required WidgetBuilder builder,
  bool? animate,
}) {
  final size = MediaQuery.sizeOf(context);
  return PageRevealRoute<void>(
    builder: builder,
    size: size,
    // 圆心在建路由时定下，返回时仍从这里缩回去（中途点过抽屉也不会改圆心）
    origin: PointerOrigin.last ?? PointerOrigin.fallback(size),
    animate: animate,
  );
}

/// 圆形扩散的整页路由。
///
/// 不用 `PageRouteBuilder` 的原因：它的时长 / 过渡是**建路由那一刻**写死在
/// 字段上的，而这条路由的寿命比「用户当下是不是开着开关」长得多。这里把两者
/// 都改成读实时状态（见文件头的取舍 6）。
class PageRevealRoute<T> extends PageRoute<T> {
  PageRevealRoute({
    required this.builder,
    required this.size,
    required this.origin,
    this.animate,
  });

  final WidgetBuilder builder;

  /// 建路由那一刻量到的视口 —— 判大屏 / 窄屏用，这条路由的寿命里不会变。
  final Size size;

  /// 裁剪圆的圆心：铺设时从它长出来，返回时缩回它。
  final Offset origin;

  /// 固定这一趟要不要播；`null`（默认）= 跟着开关走。
  final bool? animate;

  // 整页路由不带遮罩：与原来的 `PageRouteBuilder` 默认值一致。
  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  /// 当下这一帧该不该播：**当前屏档**那一份开关（两档缺省都开，关掉才不播）。
  bool get _playing =>
      animate ?? PageAnimPref.valueFor(isWide: isDesktop(size.width));

  @override
  Duration get transitionDuration => _playing ? kRevealDuration : Duration.zero;

  @override
  Duration get reverseTransitionDuration =>
      _playing ? kRetractDuration : Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 关掉时与宽屏那一档完全一样：不裁剪、直接把子页交出去
    if (!_playing || MediaQuery.disableAnimationsOf(context)) return child;
    return _CircleReveal(animation: animation, origin: origin, child: child);
  }

  /// 返回这一刻把 controller 的时长重设一次。
  ///
  /// `TransitionRoute.install` 造 controller 时读的是当时的 [transitionDuration]：
  /// 开关关着进电台页，controller 就是「时长 0」，之后无论开关拨到哪儿，`reverse()`
  /// 都只会瞬间落位。所以 pop 前按当前开关重新写一遍时长 —— 从关到开时这里补上
  /// 620ms 的收缩，从开到关时这里把残留的动画抹成即时。
  @override
  bool didPop(T? result) {
    final animation = controller;
    if (animation != null) {
      animation
        ..duration = transitionDuration
        ..reverseDuration = reverseTransitionDuration;
    }
    return super.didPop(result);
  }
}

/// 把每一帧的进度换成「圆心 + 半径」的裁剪。
class _CircleReveal extends StatelessWidget {
  const _CircleReveal({
    required this.animation,
    required this.origin,
    required this.child,
  });

  final Animation<double> animation;
  final Offset origin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      // child 单独传：每帧只重算裁剪，不重建页面树
      child: child,
      builder: (context, child) => ClipPath(
        clipper: CircleRevealClipper(
          center: origin,
          // 正向与反向都用同一条对称曲线：收回就是把铺开放映一遍
          progress: kRevealCurve.transform(animation.value),
        ),
        child: child,
      ),
    );
  }
}

/// 圆形扩散的裁剪器：圆心为按压点，半径 = 到最远那个视口角度的距离 × 进度。
class CircleRevealClipper extends CustomClipper<Path> {
  const CircleRevealClipper({required this.center, required this.progress});

  /// 按压点（路由坐标系，即应用窗口坐标）。
  final Offset center;

  /// 0 = 无，1 = 铺满整屏。
  final double progress;

  @override
  Path getClip(Size size) {
    // 多给 2px：铺满时把四角与抗锯齿的边缘也压住，避免最后一帧露一条缝
    final radius = maxRadiusFrom(center, size) * progress.clamp(0.0, 1.0) + 2;
    return Path()..addOval(Rect.fromCircle(center: center, radius: radius));
  }

  @override
  bool shouldReclip(CircleRevealClipper oldClipper) =>
      oldClipper.progress != progress || oldClipper.center != center;
}

/// 从 [origin] 到四个视口角度的最远距离 —— 铺满整屏需要的半径。
double maxRadiusFrom(Offset origin, Size size) {
  final far = math.max(
    math.max(
      (origin - Offset.zero).distance,
      (origin - Offset(size.width, 0)).distance,
    ),
    math.max(
      (origin - Offset(0, size.height)).distance,
      (origin - Offset(size.width, size.height)).distance,
    ),
  );
  return far;
}
