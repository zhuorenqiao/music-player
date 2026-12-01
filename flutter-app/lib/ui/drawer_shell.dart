// lib/ui/drawer_shell.dart
//
// 右侧抽屉的外壳（抬头 + 面板），与 Web 端 `src/components/Drawer.tsx` 逐条对齐。
// 一级「更多」菜单（drawer_menu.dart）与二级「换肤」（theme_drawer.dart）、
// 「睡眠定时器」（sleep_timer_drawer.dart）共用。
//
// ---- 2026-12-01 改版（对齐参考截图的右侧设置抽屉）----
//   · 面板不再是「浮在右边的一张小卡」：**贴右边缘、占满整高**，上 / 右 / 下都不留边，
//     只留一条 1px 的左边线和一层向左的投影（Web `.drawer__panel`）；
//   · 抬头改成 26/18/12 内边距、19px 标题、12.5px 说明行；
//   · 正文 8/14/26 内边距、组间 12px；
//   · 手指在面板上向右滑超过 88px（或甩得够快）就收起 —— Web 端
//     `Drawer.tsx` 的 `onPointerDown/Move/Up` 是同一套阈值，鼠标不参与。
//
// ---- 对译的 CSS 事实（app.css:3349-3495）----
//   · `.drawer__panel`：`width: min(<档位>px, <档位>vw)`、`height: 100%`、`margin: 0`、
//     `border-left: 1px solid var(--border-strong)`、`border-radius: 0`、
//     `box-shadow: -32px 0 72px -36px rgba(0,0,0,.95)`；
//     背景两层（后写的在下）：
//       `radial-gradient(120% 46% at 100% 0%, rgb(var(--accent-rgb) / .12), transparent 62%)`
//       叠在 `linear-gradient(180deg, var(--panel-a), var(--panel-b))` 之上。
//   · `.drawer__head`：`padding: 26px 18px 12px`、`gap: 12px`、顶对齐；
//     标题 19px / 650 / `--text`，说明 12.5px `--text-faint`，`margin: 6px 0 0`；
//     关闭钮 32×32 正圆：1px `--tint-2` + `--tint-1` 底，图标 16px `--text-dim`。
//   · `.drawer__body`：`padding: 8px 14px 26px`。
//
// 内容区仍走 SafeArea（左右不缩）：面板铺到屏幕边缘，正文别钻进刘海 / 状态栏。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// 面板外边距：旧版浮卡用的 12px。面板改成贴边整高后**不再使用**，常量留着是
/// 因为 `library_sheet.dart` 等旧调用点还按它算宽度。
const double kDrawerMargin = 12;

/// 触摸右滑多少像素算「要收起」；小于它就弹回去（与 React `DRAG_CLOSE_DISTANCE` 同值）。
const double kDrawerCloseDistance = 88;

/// 甩动速度（px/s）超过它，即使距离不够也收起。
const double kDrawerCloseVelocity = 500;

/// 遮罩色：直接取 `--scrim`（[AppTokens.scrim]）—— 与 React
/// `.drawer__scrim { background: var(--scrim) }` 同源。
///
/// 深色三套 `rgba(4, 8, 12, 0.66)`（粉/蓝是 0.68）、浅色三套
/// `rgba(28, 42, 56, 0.3)`，都是**压暗**背景。
Color scrimColor(AppTokens tokens) => tokens.scrim;

/// 菜单卡描边（`.menu-group { border: 1px solid var(--border) }`）。
///
/// 深色主题的 `--border` 是 7% 白，落在深底上 1px 线会被抗锯齿摊成一条
/// 半透明的软边 —— 截图上几乎看不出来，和 Web 端 1px 实线一眼就能看出
/// 「这是一张卡」的观感对不上。这里取 `--border` 与 `--border-strong`
/// 的中间档（深色薄荷 ≈ 11.5% 白），线条才立得住，又不到 hover 那么亮。
///
/// 浅色主题本来就是深色描边（12% 深蓝），压在近白底上很清楚，不加浓。
Color menuCardBorder(AppTokens tokens) => tokens.brightness == Brightness.light
    ? tokens.border
    : Color.lerp(tokens.border, tokens.borderStrong, 0.5)!;

/// 抽屉外壳：底色 + 主题色晕 + 左侧 1px 描边 + 向左投影，内含抬头与内容。
///
/// 尺寸规则与 CSS 同一套：宽度 `min([baseWidth], [viewportFraction] * 视口宽)`，
/// 高度铺满；内容超出时正文自己滚，面板不撑破屏幕。
///
/// 宿主必须把它放在屏幕右缘（`Align(alignment: Alignment.centerRight)`），
/// 面板自身不再留外边距 —— 上/下/右都贴着屏幕边。
class DrawerPanel extends StatefulWidget {
  const DrawerPanel({
    required this.baseWidth,
    required this.title,
    required this.closeLabel,
    required this.onClose,
    required this.children,
    this.hint,
    this.gap = 0,
    this.viewportFraction = 0.92,
    super.key,
  });

  /// 该档位的基准宽度：换肤 `min(392, 92vw)`，一级菜单 `min(360, 86vw)`。
  final double baseWidth;

  /// 面板宽度占视口的比例（`92vw` / `86vw`）。
  final double viewportFraction;

  /// 抬头标题（`更多` / `换肤`），前面自动加一颗点题圆点。
  final String title;

  /// 标题下的小字说明；null 时不占位。
  final String? hint;

  /// 关闭钮的读屏名（`关闭菜单` / `关闭换肤`）。
  final String closeLabel;

  final VoidCallback onClose;

  /// 正文（`.drawer__body` 那一块），调用方自己摆行间距。
  final List<Widget> children;

  /// 相邻正文块之间的固定间距（一级菜单传 12：组与组之间 12px）。
  final double gap;

  @override
  State<DrawerPanel> createState() => _DrawerPanelState();
}

class _DrawerPanelState extends State<DrawerPanel> {
  /// 触摸右滑的位移（px）。0 = 贴住右边缘。
  double _dx = 0;
  bool _dragging = false;

  /// 面板当前宽度：拖动时按它把位移夹在 [0, width]。
  double _width = 0;

  void _onDragStart(DragStartDetails details) {
    _width = context.size?.width ?? 360;
    setState(() => _dragging = true);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    setState(() {
      _dx = (_dx + details.delta.dx).clamp(0.0, _width);
    });
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.velocity.pixelsPerSecond.dx;
    final shouldClose = _dx >= kDrawerCloseDistance || velocity >= kDrawerCloseVelocity;
    setState(() {
      _dragging = false;
      _dx = 0;
    });
    if (shouldClose) {
      widget.onClose();
    }
  }

  void _onDragCancel() {
    setState(() {
      _dragging = false;
      _dx = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final screen = MediaQuery.sizeOf(context);
    final width = math.min(
      widget.baseWidth,
      screen.width * widget.viewportFraction,
    );

    return Semantics(
      // Web 是 `role="dialog" aria-modal="true" aria-label={title}`。
      container: true,
      scopesRoute: true,
      explicitChildNodes: true,
      label: widget.title,
      child: GestureDetector(
        // 只认横向：纵向留给正文自己滚（`HorizontalDragGestureRecognizer`
        // 在竞技场里会输给 `VerticalDragGestureRecognizer`）。
        // 不参与语义：拖动臂在语义树里多挂一个节点，会把抬头的「关闭」标签
        // 并进父节点，读屏就找不到那颗钮了。
        excludeFromSemantics: true,
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        onHorizontalDragCancel: _onDragCancel,
        child: AnimatedContainer(
          duration: _dragging ? Duration.zero : const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          transform: Matrix4.translationValues(_dx, 0, 0),
          width: width,
          height: double.infinity,
          // 外框必须画在内容**之上**：`DecoratedBox` 是「先画 decoration、再画
          // child」，而里面那层 `--panel-a → --panel-b` 渐变面是不透明的，写在
          // decoration 里的这 1px `--border-strong` 会被整块盖掉。
          foregroundDecoration: BoxDecoration(
            border: Border(left: BorderSide(color: tokens.borderStrong)),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              // `box-shadow: -32px 0 72px -36px rgba(0, 0, 0, 0.95)`
              boxShadow: const [
                BoxShadow(
                  color: Color(0xF2000000),
                  offset: Offset(-32, 0),
                  blurRadius: 72,
                  spreadRadius: -36,
                ),
              ],
            ),
            child: ClipRect(
              child: DecoratedBox(
                // `linear-gradient(180deg, --panel-a, --panel-b)`
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [tokens.panelA, tokens.panelB],
                  ),
                ),
                child: Stack(
                  children: [
                    // 右上角那圈主题色晕（CSS 写在同一份 background 里，压在线性渐变之上）
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _PanelGlowPainter(tokens: tokens),
                          ),
                        ),
                      ),
                    ),
                    SafeArea(
                      left: false,
                      right: false,
                      child: Material(
                        type: MaterialType.transparency,
                        child: Column(
                          mainAxisSize: MainAxisSize.max,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            DrawerHead(
                              title: widget.title,
                              hint: widget.hint,
                              closeLabel: widget.closeLabel,
                              onClose: widget.onClose,
                            ),
                            Flexible(
                              child: SingleChildScrollView(
                                // `.drawer__body { padding: 8px 14px 26px }`
                                padding: const EdgeInsets.fromLTRB(14, 8, 14, 26),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    for (var i = 0; i < widget.children.length; i++) ...[
                                      if (i > 0 && widget.gap > 0)
                                        SizedBox(height: widget.gap),
                                      widget.children[i],
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 抽屉抬头：标题 + 说明 + 正圆关闭钮（`.drawer__head`）。
class DrawerHead extends StatelessWidget {
  const DrawerHead({
    required this.title,
    required this.closeLabel,
    required this.onClose,
    this.hint,
    super.key,
  });

  final String title;
  final String? hint;
  final String closeLabel;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 26, 18, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.19, // 0.01em × 19px
                          color: tokens.text,
                        ),
                      ),
                    ),
                  ],
                ),
                if (hint != null)
                  Padding(
                    // `margin: 6px 0 0`
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      hint!,
                      style: TextStyle(fontSize: 12.5, color: tokens.textFaint),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            button: true,
            label: closeLabel,
            excludeSemantics: true,
            onTap: onClose,
            child: InkWell(
              onTap: onClose,
              customBorder: const CircleBorder(),
              overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: tokens.tint1,
                  border: Border.all(color: tokens.border),
                ),
                child: Icon(Icons.close, size: 16, color: tokens.textDim),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 面板右上角的主题色晕：
/// `radial-gradient(120% 46% at 100% 0%, rgb(var(--accent-rgb) / 0.12), transparent 62%)`。
///
/// CSS 的 `120% 46%` 是**椭圆**半径（rx = 1.2×宽、ry = 0.46×高），圆心贴右上角；
/// Flutter 的 radial 只有圆，所以先按 ry/rx 压扁画布再画圆。
class _PanelGlowPainter extends CustomPainter {
  const _PanelGlowPainter({required this.tokens});

  final AppTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rx = size.width * 1.2; // 120% 宽
    final ry = size.height * 0.46; // 46% 高
    if (rx <= 0 || ry <= 0) return;
    final color = tokens.accent.withValues(alpha: 0.12);
    canvas.save();
    canvas.translate(size.width, 0); // 圆心在 100% 0%
    canvas.scale(1, ry / rx);
    canvas.drawRect(
      Rect.fromCenter(center: Offset.zero, width: rx * 2, height: rx * 2),
      Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          rx,
          [color, color.withValues(alpha: 0)],
          [0, 0.62],
        ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PanelGlowPainter oldDelegate) =>
      oldDelegate.tokens != tokens;
}
