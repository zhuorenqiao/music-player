// lib/ui/tonearm.dart
//
// 唱臂（M3 T13）：经典皮肤画金属臂；桑墨皮肤改用方案 A 原图抠出的
// 透明墨迹贴片（`assets/sangmo/tonearm-ink-*.png`），只旋转、不重绘。
//
// 桑墨贴片几何（相对盘面 0–1）：
//   * 裁切自设计稿 (1180,30)-(1370,310)，盘心 (1152,176)、盘径 292；
//   * left 174/292、width 190/292、height 280/292；
//   * 支点仍在外层 Transform.rotate 的 alignment（99.3%,17%）上，
//     换算成 Alignment(0.986,-0.66)；
//   * 暂停 -35°、播放 -12.5°；贴片以支点缩到 0.70，保持原平移不动笔帽，
//     播放时臂身仍指向外圈纹路带；
//     Stack 必须 `Clip.none`，否则支点/笔帽会被盘缘裁掉。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import '../theme/vinyl_palette.dart';

/// 唱臂角度（度）：暂停摆出 / 播放落在纹路中间带。
const double kTonearmRestDeg = -45;
const double kTonearmPlayDeg = -17;

/// 桑墨唱臂的暂停角：-35°，笔帽保持原位，臂头停在盘沿外侧。
/// React 端同角度（`.stage__cover-wrap:not(.is-playing) .stage__tonearm`）：
/// 桑墨贴片比经典短臂长，角度再大臂头就会甩出盘外，和参考图 3 的经典
/// 暂停姿态对不上。
const double kSangmoTonearmRestDeg = -35;

/// 桑墨唱臂的播放角：-12.5°，臂身指向外圈纹路带；缩到 0.70 后
/// 臂头靠近画心一侧，但落针方向保持不变。
const double kSangmoTonearmPlayDeg = -12.5;

/// 桑墨贴片缩放：0.70（原 0.76，再短一截），与 React 端 `.stage__tonearm` 的 scale 一致。
const double kSangmoTonearmScale = 0.70;

/// 桑墨贴片保持原有水平平移，笔帽在盘缘右上原位；竖向不再上提，
/// 与 React 端 `translate(-2.3%, 0)` 对齐。
const double kSangmoTonearmShiftX = -0.023;
const double kSangmoTonearmShiftY = 0.0;

/// 桑墨唱臂贴片的裁切口径：设计稿 (1180,30)-(1370,310)，盘心 (1152,176)、
/// 盘径 292。贴片相对盘面的 left/top/width/height（0–1），与 React 的
/// `.stage__tonearm-ink` 百分比逐位一致。
const double kSangmoInkLeft = 174.0 / 292.0;
const double kSangmoInkTop = 0.0;
const double kSangmoInkWidth = 190.0 / 292.0;
const double kSangmoInkHeight = 280.0 / 292.0;

/// 唱臂 widget：[spinning] 为真时落在播放角，为假摆到暂停角。
/// [ink] 为真时换成桑墨的墨迹唱臂（React 的 `.stage__tonearm-ink`）；
/// [brush] 为真时换成插画的扁平毛笔（React 的 `.stage__tonearm-brush`）。
class Tonearm extends StatefulWidget {
  const Tonearm({
    required this.spinning,
    required this.size,
    this.ink = false,
    this.brush = false,
    super.key,
  });

  final bool spinning;
  final double size;
  final bool ink;
  final bool brush;

  @override
  State<Tonearm> createState() => _TonearmState();
}

class _TonearmState extends State<Tonearm> with SingleTickerProviderStateMixin {
  double get _restDeg => widget.ink ? kSangmoTonearmRestDeg : kTonearmRestDeg;
  double get _playDeg => widget.ink ? kSangmoTonearmPlayDeg : kTonearmPlayDeg;
  late final AnimationController _arm = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 750),
    // 过冲曲线（cubic-bezier(0.34, 1.56, 0.64, 1) 的 out-back 族近似）。
    value: 0,
  );

  late final Animation<double> _armCurved = CurvedAnimation(
    parent: _arm,
    curve: const Cubic(0.34, 1.56, 0.64, 1),
    reverseCurve: Curves.easeInCubic,
  );

  bool _armPlaced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 初始角度依赖 `MediaQuery.disableAnimationsOf`，而 InheritedWidget 依赖
    // 不能在 initState() 里取（框架会抛 dependOnInheritedWidgetOfExactType
    // 红屏，与 _CoverDiscState 同一次回归）。只在首次挂载时定一次初值，
    // 后续 spinning / reduced 变化仍由 didUpdateWidget 按原口径处理。
    if (_armPlaced) return;
    _armPlaced = true;
    // 保持原 initState 语义：不播入场动画，直接落到播放角度；
    // 「减少动态效果」开着时维持摆出角度（value 0）。
    if (widget.spinning && !MediaQuery.disableAnimationsOf(context)) {
      _arm.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant Tonearm old) {
    super.didUpdateWidget(old);
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (widget.spinning == old.spinning) return;
    if (reduced) {
      _arm.value = widget.spinning ? 1 : 0;
      return;
    }
    // 过冲曲线（cubic-bezier(0.34, 1.56, 0.64, 1) 的 out-back 族近似）。
    if (widget.spinning) {
      _arm.forward(from: _arm.value);
    } else {
      _arm.reverse(from: _arm.value);
    }
  }

  @override
  void dispose() {
    _arm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final dark = tokens.brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: _arm,
      builder: (context, _) {
        final deg = _restDeg + (_playDeg - _restDeg) * _armCurved.value;
        return Transform.translate(
          offset: widget.ink
              ? Offset(
                  widget.size * kSangmoTonearmShiftX,
                  widget.size * kSangmoTonearmShiftY,
                )
              : Offset.zero,
          child: Transform.rotate(
            angle: deg * math.pi / 180,
            // 经典 97% 3%；桑墨原支点 99.3% 17%，再由上面的 translate 对齐经典。
            alignment: widget.ink
                ? const Alignment(0.986, -0.66)
                : const Alignment(0.94, -0.94),
            child: widget.ink
                ? Transform.scale(
                    scale: kSangmoTonearmScale,
                    alignment: const Alignment(0.986, -0.66),
                    child: SizedBox.square(
                      dimension: widget.size,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: widget.size * kSangmoInkLeft,
                            top: widget.size * kSangmoInkTop,
                            width: widget.size * kSangmoInkWidth,
                            height: widget.size * kSangmoInkHeight,
                            child: Image.asset(
                              dark
                                  ? 'assets/sangmo/tonearm-ink-night.png'
                                  : 'assets/sangmo/tonearm-ink-day.png',
                              fit: BoxFit.fill,
                              filterQuality: FilterQuality.high,
                              excludeFromSemantics: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : widget.brush
                ? CustomPaint(
                    key: const Key('kids-tonearm-brush'),
                    size: Size.square(widget.size),
                    painter: const _BrushTonearmPainter(),
                  )
                : CustomPaint(
                    size: Size.square(widget.size),
                    painter: _TonearmPainter(accent: tokens.accent),
                  ),
          ),
        );
      },
    );
  }
}

/// 插画皮肤的扁平毛笔唱臂（viewBox 0 0 100 100）。
///
/// 与 React `VinylPlatter` 的 `.stage__tonearm-brush` 同一组坐标：
/// 支点 (97,3)、笔锋从支点收尖到 (79.2,29.1)。笔杆外面**不垫任何外发光**：
/// 夜色下的月光轮廓已经按用户口径撤掉（2026-12-11），只剩纸白那一道极淡投影。
class _BrushTonearmPainter extends CustomPainter {
  const _BrushTonearmPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    canvas.scale(s, s);

    final brush = Path()
      ..moveTo(96.8, 3.2)
      ..cubicTo(92.6, 11.4, 86, 22, 79.2, 29.1)
      ..cubicTo(82.9, 26.2, 87.6, 20.4, 94.7, 3)
      ..close();

    // 一笔平贴的纸：笔杆只在右下方压一道很淡的蓝灰影（明暗两档同一道，
    // 与 React 撤掉夜色光环后的 `.stage__tonearm{filter:drop-shadow(0 2px 2px …)}` 对齐）。
    canvas.drawPath(
      brush.shift(const Offset(0.4, 0.9)),
      Paint()
        ..color = VinylPalette.kidsBrushShadow
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4),
    );

    // 笔杆根部：实心墨点（92% 不透明）+ 一点纸白反光。
    canvas.drawCircle(
      const Offset(97, 3),
      2.3,
      Paint()..color = VinylPalette.kidsBrushInk.withValues(alpha: 0.92),
    );
    canvas.drawCircle(
      const Offset(96.55, 2.5),
      0.2,
      Paint()..color = VinylPalette.kidsBrushGlint,
    );

    // 笔锋：一整笔从支点按下去，收尖到落针点。
    canvas.drawPath(brush, Paint()..color = VinylPalette.kidsBrushInk);
    // 笔锋左缘一道很淡的纸白高光。
    canvas.drawPath(
      Path()
        ..moveTo(96.6, 3.6)
        ..cubicTo(92.3, 11.6, 86.2, 21.8, 79.9, 28.7),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.35
        ..color = VinylPalette.kidsBrushHighlight,
    );
  }

  @override
  bool shouldRepaint(_BrushTonearmPainter oldDelegate) => false;
}

/// 经典皮肤的金属唱臂（viewBox 0 0 100 100）；桑墨只旋转贴片，不走这里。
class _TonearmPainter extends CustomPainter {
  const _TonearmPainter({required this.accent});

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    canvas.scale(s, s);

    // 支点底座：深色同心盘（radialGradient #39424a→#171c20→#0a0e11 的近似）。
    final basePaint = Paint()
      ..shader = ui.Gradient.radial(
        const Offset(97 * 0.42, 3 * 0.38),
        3.6,
        const [Color(0xFF39424A), Color(0xFF171C20), Color(0xFF0A0E11)],
        const [0, 0.62, 1],
      );
    canvas.drawCircle(const Offset(97, 3), 3.6, basePaint);
    canvas.drawCircle(
      const Offset(97, 3),
      3.6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..color = const Color(0x4DFFFFFF),
    );
    // 轴心：accent 圆点。
    canvas.drawCircle(const Offset(97, 3), 0.75, Paint()..color = accent);

    // 臂杆四层描边（外投影 → 深色轮廓 → 金属内芯 → 顶部高光）。
    final armPath = Path()
      ..moveTo(95.6, 4.6)
      ..cubicTo(91, 12, 85, 21, 78.5, 29.5);
    canvas.drawPath(
      armPath,
      Paint()
        ..color = const Color(0x8C000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1),
    );
    canvas.drawPath(
      armPath,
      Paint()
        ..color = const Color(0xFF0A0E11)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      armPath,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(97, 3),
          const Offset(78.5, 29.5),
          const [Color(0xFFE4E9ED), Color(0xFF97A2AA), Color(0xFF525B62)],
          const [0, 0.5, 1],
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      armPath,
      Paint()
        ..color = const Color(0x80FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..strokeCap = StrokeCap.round,
    );

    // 唱头：深色壳体 + accent 识别线（rotate(-45 78.5 29.5)）。
    canvas.save();
    canvas.translate(78.5, 29.5);
    canvas.rotate(-math.pi / 4);
    canvas.translate(-78.5, -29.5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(75, 27.5, 7, 4),
        const Radius.circular(2),
      ),
      Paint()..color = const Color(0xFF12181C),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(75, 27.5, 7, 4),
        const Radius.circular(2),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.4
        ..color = const Color(0x42FFFFFF),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(76.4, 28.9, 4.2, 1.1),
        const Radius.circular(0.55),
      ),
      Paint()..color = accent.withValues(alpha: 0.9),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TonearmPainter oldDelegate) =>
      oldDelegate.accent != accent;
}
