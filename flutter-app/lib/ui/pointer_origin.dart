// lib/ui/pointer_origin.dart
//
// 「最后一次手指按下的位置」的唯一存放点。
//
// 整页切换的圆形扩散要以**手指按下的那个点**为圆心（React 端
// `src/state/page-swap.tsx` 里记在 document 的 pointerdown 上）。Flutter 没有
// document，但 `MaterialApp.builder` 里本来就挂着一层全局 [Listener]
//（`lib/ui/autoplay_gate.dart` 的网关，位置等价于原版的捕获阶段监听），
// 顺手在那儿记一笔即可 —— 入口按钮（顶栏、迷你条、两页右上角）都不用改签名。
//
// 坐标是**应用窗口坐标**（逻辑像素）：路由的过渡层铺满整屏，与这个坐标系原点
// 重合，所以拿去当裁剪圆的圆心可以直接用。
import 'dart:ui' show Offset, Size;

abstract final class PointerOrigin {
  static Offset? _last;

  /// 最后一次 pointer-down 的位置；还没按过任何地方时为 null。
  static Offset? get last => _last;

  static void record(Offset position) => _last = position;

  /// 没有指针位置的场景（键盘 / 读屏激活入口按钮）：落到右上角那排按钮附近。
  /// 三个页面的入口都在这一带，从那里长出来不会显得突兀。
  static Offset fallback(Size size) => Offset(size.width - 28, 28);
}
