// lib/ui/kids_panel_frame.dart
//
// 插画皮肤桌面左栏的浮动卡外壳（对译 `skin-kids.css` 3.1d / 3.1h）。
//
// 两个 tone 共用同一副几何：400 列宽里距左 / 上 / 下 20、右 18，卡面 362 宽，
// 圆角 24（`.panel { width: calc(var(--panel-width) - 38px);
// margin: 20px 18px 20px 20px }`）。列宽本身仍是 400 —— 右边那 18 留在列内，
// 播放卡从 400 起，两端才是同一条分界线。
//   · paper     —— 浅色纸感：62% → 54% 中性白 + 22px 模糊；
//   · darkGlass —— 夜色玻璃：58% → 46% 深蓝 + 20px 模糊、
//                  112% 饱和 / 104% 亮度，顶缘一层薄白反光。
// 面板内容本身仍由 [Panel] 摆，外壳只负责材质、裁切和边界。
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'glass_frost.dart';

/// 左栏浮动卡的两种材质。
enum KidsPanelTone { paper, darkGlass }

/// 只在卡**外侧**画投影：把卡片自身那块圆角矩形从投影里挖空。
///
/// 与 `library_sheet.dart` 的 `_CardShadowRing` 同一套做法（那边是弹层卡，
/// 这边是桌面左栏卡），两处都是「玻璃卡 + 大投影」的组合，投影只要压在卡内，
/// 就会被 `BackdropFilter` 采成卡背的一层黑。
class _PanelShadowRing extends StatelessWidget {
  const _PanelShadowRing({required this.radius, required this.shadow});

  final BorderRadius radius;
  final List<BoxShadow> shadow;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ClipPath(
        clipper: _OutsideRoundedRectClipper(radius),
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: radius, boxShadow: shadow),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _OutsideRoundedRectClipper extends CustomClipper<Path> {
  const _OutsideRoundedRectClipper(this.radius);

  final BorderRadius radius;

  @override
  Path getClip(Size size) {
    final Rect box = Offset.zero & size;
    // 外扩一圈，64 的模糊半径不会被裁掉；evenOdd 自己挖洞（`Path.combine`
    // 在 CanvasKit 上会退回 winding，洞被填上）。
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(box.inflate(220))
      ..addRRect(radius.toRRect(box));
  }

  @override
  bool shouldReclip(_OutsideRoundedRectClipper oldDelegate) =>
      oldDelegate.radius != radius;
}

class KidsPanelFrame extends StatelessWidget {
  const KidsPanelFrame({required this.child, required this.tone, super.key});

  final Widget child;
  final KidsPanelTone tone;

  static const double radius = 24;
  /// 与 `skin-kids.css` 的 `.panel` 同值：上 / 左 / 下 20，右 18（列宽 400、
  /// 卡宽 362）。右边必须留这 18 —— 它是卡片与播放卡之间的缝，不是卡的宽度。
  static const EdgeInsets margin = EdgeInsets.fromLTRB(20, 20, 18, 20);

  @override
  Widget build(BuildContext context) {
    final isDark = tone == KidsPanelTone.darkGlass;
    const borderRadius = BorderRadius.all(Radius.circular(radius));
    // `border: 1px solid …`（skin-kids.css:1538 浅 / :2296 深）。两者都被
    // CanvasKit 的 1px 抗锯齿摊薄，alpha 按实测缺口上调（见下）。
    final borderColor = isDark
        // CSS 是 rgba(196,220,255,.17)，但 CanvasKit 画 1px 描边时按 DPR 落成
        // 1.25 个设备像素、两侧各带抗锯齿，实际覆盖被摊薄，渲染出来比 Chrome 淡
        // 一档（右缘 37,59,97 vs 45,69,105）。alpha 提到 .24 补齐这层稀释。
        ? const Color(0x3DC4DCFF) // rgba(196,220,255,.24)
        // 浅色纸卡 CSS 是 48% 白；同样按 +18% 补抗锯齿摊薄（229→220 的缺口）。
        : const Color(0x92FFFFFF); // rgba(255,255,255,.57)
    return Padding(
      padding: margin,
      child: Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          // 卡外投影必须先「挖掉卡自己那块圆角」再画：`BackdropFilter` 采的是
          // 此刻帧缓冲里已有的内容，挂在本卡上的投影在玻璃之前就画好了，会被
          // 一起采进卡背 —— 这张卡配的是 `0 28px 64px -38px rgba(0,0,0,.72)`，
          // 一团 72% 的纯黑恰好压在卡内，整块面板就「黑漆漆」了。Web 的 CSS
          // `backdrop-filter` 不含元素自身投影，所以 React 那张卡只有玻璃没有影。
          // 用 ClipPath 把圆角矩形从投影里挖掉（evenOdd，不用 Path.combine：
          // 后者在 CanvasKit 上取回来是 winding，洞会被填上）。
          Positioned.fill(
            child: _PanelShadowRing(
              radius: borderRadius,
              // 逐字对译两套 `.panel { box-shadow: … }`：
              //   深色 skin-kids.css:2310-2313
              //     0 28px 64px -38px rgba(0,0,0,.72), 0 2px 10px rgba(0,0,0,.22)
              //   浅色 skin-kids.css:1545-1548
              //     0 28px 64px -38px rgba(12,44,66,.44), 0 2px 10px rgba(12,44,66,.08)
              // 浅色此前是「0 10px 24px -16px rgba(28,61,52,.14)」一条自造值：
              // 又短又淡，卡贴不住背景，和 React 摆在一起像两张纸。
              //
              // **模糊半径按 σ 换算过（×0.866），不是照抄 CSS 的 64 / 10。**
              // CSS 的 `blur(N)` 是 N 作**标准差**（σ = N/2 才是 Skia 的口径 ——
              // 规范写的是「高斯模糊，长度即 σ 的两倍」之外的实现口径，Chrome 实测
              // σ = N/2）；Flutter 的 `BoxShadow.blurRadius` 走的是
              // `sigma = blurRadius * 0.57735`。照抄 64 → σ 37，比 Web 的 32 宽
              // 15%：卡外那圈暗晕因此**更宽更深**，就是「生硬」。按 σ 对齐：
              //   64 × 0.866 ≈ 55，10 × 0.866 ≈ 8.7。
              shadow: isDark
                  ? const <BoxShadow>[
                      BoxShadow(
                        color: Color(0xB8000000), // rgba(0,0,0,.72)
                        offset: Offset(0, 28),
                        blurRadius: 55, // σ 32 ≈ CSS blur(64)
                        spreadRadius: -38,
                      ),
                      BoxShadow(
                        color: Color(0x38000000), // rgba(0,0,0,.22)
                        offset: Offset(0, 2),
                        blurRadius: 8.7, // σ 5 ≈ CSS blur(10)
                      ),
                    ]
                  : const <BoxShadow>[
                      BoxShadow(
                        color: Color(0x700C2C42), // rgba(12,44,66,.44)
                        offset: Offset(0, 28),
                        blurRadius: 55, // σ 32 ≈ CSS blur(64)
                        spreadRadius: -38,
                      ),
                      BoxShadow(
                        color: Color(0x140C2C42), // rgba(12,44,66,.08)
                        offset: Offset(0, 2),
                        blurRadius: 8.7, // σ 5 ≈ CSS blur(10)
                      ),
                    ],
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(borderRadius: borderRadius),
            child: ClipRRect(
              borderRadius: borderRadius,
              child: BackdropFilter(
                filter: isDark
                    ? ui.ImageFilter.compose(
                        outer: ui.ColorFilter.matrix(
                          saturateBrightnessMatrix(1.12, 1.04),
                        ),
                        inner: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      )
                    : ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: isDark ? _darkGlass(context) : _paper(context),
              ),
            ),
          ),
          // 边框必须画在玻璃**上面**（CSS 的 `border` 也是压在 background /
          // backdrop-filter 之上的那一层）。此前它和 `borderRadius` 一起挂在
          // 玻璃外框的 `DecoratedBox` 上 —— 那层在 `ClipRRect` 之下，先被磨砂
          // 采样糊一遍、再被渐变盖住，等于没画：卡缘只剩一条从玻璃切到投影的
          // 硬边，React 那圈 1px 冷光边完全看不到（2026-12-11 用户报的「投影
          // 生硬」）。
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                key: const Key('panel-frame-border'),
                decoration: BoxDecoration(
                  borderRadius: borderRadius,
                  border: Border.all(color: borderColor),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _paper(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          key: const Key('paper-panel-card'),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Color(0x9EFAFAFA), // rgba(250,250,250,.62)
                Color(0x8AFCFCFC), // rgba(252,252,252,.54)
              ],
            ),
          ),
        ),
        // `inset 0 1px 0 rgba(255,255,255,.62)`（skin-kids.css:1548）：纸卡上沿
        // 那道断面高光。深色玻璃一直有（0x29FFFFFF），浅色此前漏了。
        // top 必须是 1：CSS 的 inset 阴影画在**边框之内**（padding box 的上沿），
        // 落在 0 就和那 1px 边框叠在同一行上，高光被叠亮一倍，卡的上缘变成一条
        // 又亮又硬的线（2026-12-11 第二次「生硬」的主因）。
        const Positioned(
          top: 1,
          left: 1,
          right: 1,
          height: 1,
          child: IgnorePointer(child: ColoredBox(color: Color(0x9EFFFFFF))),
        ),
        Material(type: MaterialType.transparency, child: child),
      ],
    );
  }

  Widget _darkGlass(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // 主罩：夜空蓝 58% → 46%。Web 側由 `--panel-a/b` 的 alpha 混出。
        const DecoratedBox(
          key: Key('dark-panel-card'),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Color(0x94142E5C), // rgba(20,46,92,.58)
                Color(0x75091630), // rgba(9,22,48,.46)
              ],
            ),
          ),
        ),
        // 155° 磨砂反光：左上薄白，58% 后收干。
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: const Alignment(-0.42, -0.91),
                  end: const Alignment(0.42, 0.91),
                  stops: const [0, 0.58, 0.78],
                  colors: const [
                    Color(0x0EFFFFFF), // rgba(255,255,255,.055)
                    Color(0x03FFFFFF), // rgba(255,255,255,.012)
                    Color(0x00FFFFFF),
                  ],
                ),
              ),
            ),
          ),
        ),
        // `inset 0 1px 0 rgba(255,255,255,.16)`：玻璃上沿的断面高光。
        // top: 1 —— 同纸卡：CSS 的 inset 阴影在边框内侧，压在边框那一行会叠亮。
        const Positioned(
          top: 1,
          left: 1,
          right: 1,
          height: 1,
          child: IgnorePointer(child: ColoredBox(color: Color(0x29FFFFFF))),
        ),
        Material(type: MaterialType.transparency, child: child),
      ],
    );
  }
}
