// lib/ui/local_track_cover.dart
//
// 默认封面（空态占位图）：逐字复刻 React `public/assets/covers/cover-default.svg`
// （`DEFAULT_COVER`）。
//
// 为什么 Flutter 端要自己画、而不是加载一份 SVG：
//   * 包里没有 SVG 渲染依赖（不为此加 flutter_svg / 一份 woff 转码的中间产物）；
//   * 图是 400×400 的固定几何（渐变 + 三道环 + 一个音符 + 一行字），矢量现画
//     在任意尺寸下都清晰，Web 首屏也不用多付一次资源请求。
//
// 三处出现（与 React 的三个 `<img src={DEFAULT_COVER}>` 一一对应）：
//   1. 简约模式空态：黑胶中央标签位（62% 圆裁 —— 与 React 一样，`LOCAL TRACK`
//      那行字会被圆裁掉左半，只剩 `TRACK`，这是原版的既有效果）；
//   2. 歌词页右栏空态：方图（圆角由外层容器裁）；
//   3. 有曲目但封面/在线匹配都还没到时的兜底？**不是** —— 那种情况 React 画
//      生成卡（`generatedCoverUrl`），Flutter 走 [GeneratedCoverView]；
//      这里只负责「连曲目都没有」的空态。
//
// 颜色一律走 [DefaultCoverPalette]（与主题无关的实体图），本文件不出现字面量。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/default_cover_palette.dart';

/// 设计坐标：SVG 的 `viewBox="0 0 400 400"`。
const double _kDesign = 400;

/// 默认封面：无曲目 / 空态时的那张「LOCAL TRACK」图。
///
/// 父级给方框时按短边等比铺满（多余的一侧居中）—— 圆裁由调用方用
/// [ClipOval] / [ClipRRect] 决定，本件自己不裁。
class LocalTrackCover extends StatelessWidget {
  const LocalTrackCover({this.size, super.key});

  /// 边长；null = 铺满父级给的方框（歌词页右栏那种 1:1 容器）。
  final double? size;

  @override
  Widget build(BuildContext context) {
    final painter = const LocalTrackCoverPainter();
    final fixed = size;
    if (fixed != null) {
      return SizedBox(
        width: fixed,
        height: fixed,
        child: CustomPaint(painter: painter, size: Size.square(fixed)),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // 方框由调用方保证（`.lyrics-page__cover` 是 aspect-ratio: 1/1）；
        // 真拿到无界约束时给一个保守的边长，绝不画 0 尺寸。
        final side = constraints.biggest.shortestSide.isFinite
            ? constraints.biggest.shortestSide
            : 200.0;
        return Center(
          child: SizedBox(
            width: side,
            height: side,
            child: CustomPaint(painter: painter, size: Size.square(side)),
          ),
        );
      },
    );
  }
}

/// 画 400×400 设计坐标的那张图（几何逐条对译 SVG）。
class LocalTrackCoverPainter extends CustomPainter {
  const LocalTrackCoverPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (side <= 0) {
      return;
    }
    canvas.save();
    // 等比铺满短边，多出来的一侧居中（等价 CSS 的 object-fit: cover 在方图上的效果）。
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / _kDesign);

    _paintBackdrop(canvas);
    _paintRings(canvas);
    _paintNote(canvas);
    _paintAccentBar(canvas);
    _paintCaption(canvas);

    canvas.restore();
  }

  /// `<rect fill="url(#bg4)">`：135° 线性渐变（0% / 55% / 100% 三档）。
  void _paintBackdrop(Canvas canvas) {
    const box = Rect.fromLTWH(0, 0, _kDesign, _kDesign);
    canvas.drawRect(
      box,
      Paint()
        ..shader = ui.Gradient.linear(
          box.topLeft,
          box.bottomRight,
          const [
            DefaultCoverPalette.backdropStart,
            DefaultCoverPalette.backdropMid,
            DefaultCoverPalette.backdropEnd,
          ],
          const [0, 0.55, 1],
        ),
    );
  }

  /// 三道同心环（r = 118 / 150 / 86，`stroke-width: 1.4`，`opacity: .8`）。
  void _paintRings(Canvas canvas) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = DefaultCoverPalette.ring;
    for (final radius in const [118.0, 150.0, 86.0]) {
      canvas.drawCircle(const Offset(200, 200), radius, paint);
    }
  }

  /// 音符：头部椭圆（-18°）+ 笔杆 + 旗，三块都按**各自包围盒**做 `note4`
  /// 斜向渐变（SVG 的 `objectBoundingBox` 默认就是逐形状计算）。
  void _paintNote(Canvas canvas) {
    Paint gradient(Rect rect) => Paint()
      ..shader = ui.Gradient.linear(
        rect.topLeft,
        rect.bottomRight,
        const [
          DefaultCoverPalette.noteTop,
          DefaultCoverPalette.noteBottom,
        ],
      );

    // 头部：`ellipse cx=172 cy=238 rx=26 ry=19 transform=rotate(-18)`
    final head = Rect.fromCenter(
      center: Offset.zero,
      width: 52,
      height: 38,
    );
    canvas.save();
    canvas.translate(172, 238);
    canvas.rotate(-18 * math.pi / 180);
    canvas.drawOval(head, gradient(head));
    canvas.restore();

    // 笔杆：`rect x=192 y=140 width=9 height=98 rx=4`
    final stem = Rect.fromLTWH(192, 140, 9, 98);
    canvas.drawRRect(
      RRect.fromRectAndRadius(stem, const Radius.circular(4)),
      gradient(stem),
    );

    // 旗：`M201 140 q 34 8 30 42 q -6 -22 -30 -26 z`
    final flag = Path()
      ..moveTo(201, 140)
      ..quadraticBezierTo(235, 148, 231, 182)
      ..quadraticBezierTo(225, 160, 201, 156)
      ..close();
    canvas.drawPath(flag, gradient(flag.getBounds()));
  }

  /// 左上那道 42×4 的短杠：`rect x=28 y=28 width=42 height=4 rx=2`。
  void _paintAccentBar(Canvas canvas) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(28, 28, 42, 4),
        const Radius.circular(2),
      ),
      Paint()..color = DefaultCoverPalette.ink,
    );
  }

  /// 底部「LOCAL TRACK」：`x=28 y=372`（基线）、`font-size: 13`、
  /// `letter-spacing: 4`、Helvetica / Arial 那一路无衬线。
  void _paintCaption(Canvas canvas) {
    final painter = TextPainter(
      text: const TextSpan(
        text: 'LOCAL TRACK',
        style: TextStyle(
          fontSize: 13,
          letterSpacing: 4,
          color: DefaultCoverPalette.ink,
          // SVG 写的是 'Helvetica, Arial, sans-serif'：两端都落到系统无衬线，
          // Flutter 侧不指定 family，走平台默认无衬线（Android 是 Roboto）。
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // SVG 的 y 是**基线**：按实际基线对齐，字号换档时不会整体上下漂。
    final baseline = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    painter.paint(canvas, Offset(28, 372 - baseline));
    painter.dispose();
  }

  @override
  bool shouldRepaint(covariant LocalTrackCoverPainter oldDelegate) => false;
}
