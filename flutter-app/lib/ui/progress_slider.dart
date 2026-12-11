// lib/ui/progress_slider.dart
//
// 进度条：对译 `src/App.tsx:978-1005` 与 `src/styles/app.css` 的 `.progress*`
// 一族（:1116-1226）。
//
//   00:12 ├───────────────●────────────────┤ 03:46
//         rail（整条）→ buffer（已缓冲）→ fill（已播放）+ 圆点
//
// 三层一律 5px 高、3 圆角，从左端同一点起画：`rail` 铺满（`progressTrack`）、
// `buffer` 按已缓冲比例（`borderStrong`）、`fill` 按播放比例（`accent`）；圆点
// 14×14 白底 2px 强调色描边。缓冲层必须在填充层之下、轨道之上，否则缓冲条会
// 盖住进度（原版 `.progress__buffer` 就在 `.progress__fill` 前面一个兄弟）。
//
// 拖拽语义照抄原版的 `scrub`：
//   - 手指按下就进入拖拽态（`onSeekStart`），**期间不跟随播放器进度** ——
//     少了这一步，进度 tick 每秒会把滑块拽回播放位置，跟手指打架；
//   - 拖动按「相对位移」换算：`input[type=range]` 是捏住圆点挪，挪半条就是
//     +50%（原版如此，绝不是「点哪儿就跳哪儿」）；
//   - 松手（`onSeekEnd`）才真正 seek；点击轨道（`onTapUp`）才是按绝对位置跳。
//
// 时长未知（null / NaN / 0）：比例按 0、时间显示 `--:--`、拖与点一律不响应
// （原版给 range 的 `max` 兜了个 0.1，但 `disabled={!current}` 让它点不动）。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/device_profile.dart';
import '../core/format_time.dart';
import '../theme/app_tokens.dart';
import '../theme/kids_clear_scope.dart';
import '../theme/kids_ink.dart';
import '../theme/theme_state.dart';

/// 三层轨道的高度：`.progress__rail/buffer/fill { height: 5px }`。
const double _trackHeight = 5;

/// 三层圆角：`border-radius: 3px`。
const double _trackRadius = 3;

/// 拖拽热区高度：`.progress__slider { height: 24px }`（比 5px 的轨道好点中）。
const double _sliderHeight = 24;

/// 圆点直径：`::-webkit-slider-thumb { width/height: 14px }`。
const double _thumbSize = 14;

/// 圆点描边宽度：`border: 2px solid var(--accent)`。
const double _thumbBorder = 2;

/// 中国风船形滑块：`width: 32px; height: 20px`（skin-sangmo.css:751-753）。
const double _boatWidth = 32;
const double _boatHeight = 20;

/// 两端时间标签宽度：`.progress__time { min-width: 36px }`。
const double _timeLabelWidth = 36;

/// 电视上按一次 ←/→ 跳的秒数。桌面键盘是 5 秒（`core/shortcuts.dart` 的
/// [kSeekStep]）；遥控器按键行程长、焦点也更难回位，10 秒一次更实用。
const double kTvSeekStep = 10;

/// `.progress { gap: 8px }`。
const double _timeGap = 8;

/// 播放进度条：三层轨道 + 圆点 + 两端时间。
class ProgressSlider extends StatefulWidget {
  const ProgressSlider({
    required this.position,
    required this.buffered,
    required this.duration,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
    this.enabled = true,
    super.key,
  });

  /// 当前播放位置（秒）。拖拽期间不使用（见 [_ProgressSliderState._shown]）。
  final double position;

  /// 已缓冲到的秒数；内核没报过时为 null（缓冲层按 0 画）。
  final double? buffered;

  /// 总时长（秒）；未知时为 null 或 0。
  final double? duration;

  /// 是否挂着一首歌。`false` = React 里 `<input disabled>` 的那一档：圆点
  /// 照画（在 0 位），但整颗 0.5 透明、不可拖（`app.css:1388-1391`）。
  final bool enabled;

  /// 手指按下 / 拖拽开始：界面据此挂起「跟随播放器进度」。
  final VoidCallback onSeekStart;

  /// 拖拽过程中的目标秒数（只用于画填充，不 seek）。
  final ValueChanged<double> onSeekUpdate;

  /// 松手（或点轨道）时的最终秒数：真正 seek 的时机。
  final ValueChanged<double> onSeekEnd;

  @override
  State<ProgressSlider> createState() => _ProgressSliderState();
}

class _ProgressSliderState extends State<ProgressSlider> {
  /// 是否处于拖拽态（原版 `scrub !== null`）。
  bool _dragging = false;

  /// 拖拽起点：按下那一刻的播放位置（秒），整个拖拽期间不变。
  double _dragBase = 0;

  /// 手指累计横向位移（逻辑像素）：拖拽值 = 起点 + 位移换算的秒数。
  double _dragDelta = 0;

  /// 拖拽期间的绘制值。
  double _dragValue = 0;

  /// 电视焦点节点。桌面上 `skipTraversal` 关掉它（不进 Tab 序列），
  /// 电视上它必须可聚焦 —— 遥控器要能把焦点走到进度条上再用 ←/→ 改秒数。
  final FocusNode _tvNode = FocusNode(debugLabel: 'tv-progress');
  bool _tvFocused = false;

  @override
  void dispose() {
    _tvNode.dispose();
    super.dispose();
  }

  /// 总时长；未知 / 非正数一律按 0（不可拖）。
  double get _total {
    final duration = widget.duration;
    if (duration == null || !duration.isFinite || duration <= 0) return 0;
    return duration;
  }

  /// 画出来的位置：拖拽期间用拖拽值，绝不跟播放器抢。
  double get _shown => _dragging ? _dragValue : widget.position;

  double get _ratio => _total <= 0 ? 0 : (_shown / _total).clamp(0.0, 1.0);

  double get _bufferedRatio {
    final buffered = widget.buffered;
    if (_total <= 0 || buffered == null || !buffered.isFinite) return 0;
    return (buffered / _total).clamp(0.0, 1.0);
  }

  /// 拖一点位移对应的秒数增量：按滑轨宽度线性换算。
  double _secondsPerPixel(double trackWidth) =>
      trackWidth <= 0 ? 0 : _total / trackWidth;

  void _beginDrag() {
    if (_total <= 0 || _dragging) return;
    setState(() {
      _dragging = true;
      _dragBase = widget.position;
      _dragDelta = 0;
      _dragValue = widget.position;
    });
    widget.onSeekStart();
  }

  void _updateDrag(double dx, double trackWidth) {
    if (!_dragging || _total <= 0) return;
    _dragDelta += dx;
    final next = (_dragBase + _dragDelta * _secondsPerPixel(trackWidth)).clamp(
      0.0,
      _total,
    );
    if (next == _dragValue) return;
    setState(() => _dragValue = next);
    widget.onSeekUpdate(next);
  }

  void _endDrag() {
    if (!_dragging) return;
    final target = _dragValue;
    setState(() => _dragging = false);
    widget.onSeekEnd(target);
  }

  /// 拖拽被别的手势抢走（列表滚动、系统手势）：复位但不 seek，
  /// 与原版 `onBlur={() => setScrub(null)}` 的兜底同一意思。
  void _cancelDrag() {
    if (!_dragging) return;
    setState(() => _dragging = false);
  }

  void _seekToTapPosition(double localX, double trackWidth) {
    if (_total <= 0 || trackWidth <= 0) return;
    _cancelDrag();
    widget.onSeekEnd((localX / trackWidth).clamp(0.0, 1.0) * _total);
  }

  /// 电视：焦点在进度条上时 ←/→ = 快退 / 快进 [kTvSeekStep] 秒。
  ///
  /// 只处理左右，上下照旧冒泡给 Focus 遍历（否则焦点会被进度条困住，
  /// 回不到控制条）。桌面模式整段直接放行：桌面方向键归全局快捷键管。
  KeyEventResult _onTvKey(FocusNode node, KeyEvent event) {
    if (!DeviceProfile.isTv || _total <= 0) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowLeft &&
        key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final delta = key == LogicalKeyboardKey.arrowLeft
        ? -kTvSeekStep
        : kTvSeekStep;
    final target = (widget.position + delta).clamp(0.0, _total);
    widget.onSeekEnd(target);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final shown = formatTime(_shown);
    // React 的右端时间直接 `formatTime(total)`，没有曲目时 total 是 0 ——
    // 因此画的是 `0:00` 而不是 `--:--`（左端同理）。
    final total = formatTime(_total);
    final interactive = widget.enabled && _total > 0;
    // 中国风：滑杆圆点换成一叶乌篷舟（`skin-sangmo.css:748-767`），
    // 32×20，船底压在进度线上沿，拖动时 scale(1.1)。
    // provider 可空：纯展示 / 测试没注册 ThemeState 时退回经典圆点（与本文件族
    // 里 `watch<LyricsPageController?>` 同一容错模式）。
    final sangmo = context.watch<ThemeState?>()?.isSangmo ?? false;
    final thumbW = sangmo ? _boatWidth : _thumbSize;
    final thumbH = sangmo ? _boatHeight : _thumbSize;
    // 船体底边在 viewBox 里是 17.9/22 → 20 * 17.9/22 ≈ 16.27；
    // 轨道顶在 24 高的滑杆里是 (24-5)/2 = 9.5，CSS 里船底比轨道顶低 1.7。
    final thumbTop = sangmo
        ? 9.5 + 1.7 - 16.27
        : (_sliderHeight - _thumbSize) / 2;
    return Semantics(
      label: '播放进度',
      value: '$shown / $total',
      child: Focus(
        // 电视：焦点到进度条上之后 ←/→ 改秒数；桌面上这颗节点不参与遍历
        //（Tab 序列与改动前一致），左右键仍归全局快捷键。
        focusNode: _tvNode,
        canRequestFocus: DeviceProfile.isTv && interactive,
        skipTraversal: !DeviceProfile.isTv,
        onFocusChange: (value) {
          if (!mounted || value == _tvFocused) return;
          setState(() => _tvFocused = value);
        },
        onKeyEvent: _onTvKey,
        child: Row(
          children: [
            _TimeLabel(text: shown, tokens: tokens),
            const SizedBox(width: _timeGap),
            Expanded(
              // LayoutBuilder 拿到滑轨宽度：拖拽位移与点击位置都按它换算，
              // 不依赖 context.findRenderObject()（那是整行，不是滑轨）。
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final trackWidth = constraints.maxWidth;
                  return GestureDetector(
                    key: const Key('progress-slider'),
                    behavior: HitTestBehavior.opaque,
                    // .down：跨过 touch slop 的那一段位移也要交出来，
                    // 否则「一出手就拖半条」会丢掉这半条的进度。
                    dragStartBehavior: DragStartBehavior.down,
                    onTapUp: interactive
                        ? (detail) => _seekToTapPosition(
                            detail.localPosition.dx,
                            trackWidth,
                          )
                        : null,
                    onHorizontalDragDown: interactive
                        ? (_) => _beginDrag()
                        : null,
                    onHorizontalDragStart: interactive
                        ? (_) => _beginDrag()
                        : null,
                    onHorizontalDragUpdate: interactive
                        ? (detail) => _updateDrag(detail.delta.dx, trackWidth)
                        : null,
                    onHorizontalDragEnd: interactive ? (_) => _endDrag() : null,
                    onHorizontalDragCancel: interactive ? _cancelDrag : null,
                    child: SizedBox(
                      height: _sliderHeight,
                      child: Stack(
                        // 船比滑杆高，船头要露到轨道上方。
                        clipBehavior: Clip.none,
                        alignment: Alignment.centerLeft,
                        children: [
                          // rail → buffer → fill：后画的在上面
                          _Layer(
                            color: tokens.progressTrack,
                            width: trackWidth,
                          ),
                          _Layer(
                            color: tokens.borderStrong,
                            width: trackWidth * _bufferedRatio,
                            keyName: 'progress-buffer',
                          ),
                          _Layer(
                            color: tokens.accent,
                            width: trackWidth * _ratio,
                            keyName: 'progress-fill',
                            // 原版 `.progress__fill` 是 accent→略浅白的横向渐变
                            // + 一圈 accent 光晕（app.css:1194-1197）：
                            // `linear-gradient(90deg, color-mix(accent 78%, #fff), accent)`
                            // + `box-shadow: 0 0 12px -2px rgb(accent / .85)`。
                            gradient: LinearGradient(
                              colors: [
                                Color.lerp(
                                  tokens.accent,
                                  tokens.sliderThumb,
                                  0.22,
                                )!,
                                tokens.accent,
                              ],
                            ),
                            glow: tokens.accent,
                          ),
                          // 圆点常驻（没有曲目时停在 0 位、整颗 0.5 透明）：
                          // React 的 `<input type="range">` 即使 `disabled` 也
                          // 照样画 thumb（`.progress__input:disabled { opacity: .5 }`）。
                          // 之前只在 `_total > 0` 时才画，空列表时就整颗消失，
                          // 与 Web 差一截。
                          Positioned(
                            left: (trackWidth * _ratio - thumbW / 2).clamp(
                              0.0,
                              (trackWidth - thumbW).clamp(0.0, double.infinity),
                            ),
                            top: thumbTop,
                            child: Opacity(
                              opacity: widget.enabled ? 1 : 0.5,
                              child: Transform.scale(
                                // `.progress__input:active::-webkit-slider-thumb
                                // { transform: scale(1.25) }`；中国风是 scale(1.1)。
                                scale: _dragging ? (sangmo ? 1.1 : 1.25) : 1,
                                alignment: Alignment.bottomCenter,
                                child: sangmo
                                    ? _BoatThumb(
                                        width: thumbW,
                                        height: thumbH,
                                        color: tokens.accent,
                                      )
                                    : _Thumb(tokens: tokens),
                              ),
                            ),
                          ),
                          // 电视焦点环：轨道自己只有 5px 高，描边画在 24px 的
                          // 滑杆盒上才看得见（2px 实线 + 一圈外发光）。
                          if (_tvFocused && DeviceProfile.isTv)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: tokens.accent,
                                      width: 2,
                                    ),
                                    boxShadow: <BoxShadow>[
                                      BoxShadow(
                                        color: tokens.accent.withValues(
                                          alpha: 0.35,
                                        ),
                                        blurRadius: 12,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: _timeGap),
            _TimeLabel(text: total, tokens: tokens),
          ],
        ),
      ),
    );
  }
}

/// 一层轨道：左端对齐，宽度由调用方按秒数比例算好。
///
/// [gradient] 给了就走渐变填充（原版 `.progress__fill` 的
/// `linear-gradient(90deg, color-mix(accent 78%, #fff), accent)` + 一圈光晕，
/// app.css:1194-1197）；没给就是纯色（rail / buffer 两层）。
class _Layer extends StatelessWidget {
  const _Layer({
    required this.color,
    required this.width,
    this.keyName,
    this.gradient,
    this.glow,
  });

  final Color color;
  final double width;
  final String? keyName;

  /// 填充段的横向渐变（null = 纯色）。
  final Gradient? gradient;

  /// 填充段的光晕颜色（null = 不发光）。
  final Color? glow;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        key: keyName == null ? null : Key(keyName!),
        height: _trackHeight,
        width: width,
        decoration: BoxDecoration(
          color: gradient == null ? color : null,
          gradient: gradient,
          borderRadius: BorderRadius.circular(_trackRadius),
          boxShadow: glow == null
              ? null
              : [
                  // `box-shadow: 0 0 12px -2px rgb(accent / 0.85)`
                  BoxShadow(
                    color: glow!.withValues(alpha: 0.85),
                    blurRadius: 12,
                    spreadRadius: -2,
                  ),
                ],
        ),
      ),
    );
  }
}

/// 拖拽圆点：14×14 白底、2px 强调色描边（`::-webkit-slider-thumb`）。
class _Thumb extends StatelessWidget {
  const _Thumb({required this.tokens});

  final AppTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('progress-thumb'),
      width: _thumbSize,
      height: _thumbSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        // 圆点底是 token（app.css 的 `background: #ffffff`），ui/ 内不写颜色字面量
        color: tokens.sliderThumb,
        border: Border.all(color: tokens.accent, width: _thumbBorder),
        boxShadow: [
          // `box-shadow: 0 2px 8px rgba(0, 0, 0, 0.65)`（app.css:1366）
          BoxShadow(
            color: const Color(0xFF000000).withValues(alpha: 0.65),
            offset: const Offset(0, 2),
            blurRadius: 8,
          ),
        ],
      ),
    );
  }
}

/// 端点时间：11.5 号等宽数字、`textDim`，固定 36 宽（跳动时行宽不抖）。
///
/// 两端都是**居中**（`.progress__time { text-align: center }`，app.css:1333），
/// 不是「左端靠左、右端靠右」：0:00 只有 19px 宽，对齐方式差 3.5px，
/// 双端并排就能看出来。
class _TimeLabel extends StatelessWidget {
  const _TimeLabel({required this.text, required this.tokens});

  final String text;
  final AppTokens tokens;

  @override
  Widget build(BuildContext context) {
    // 插画浅色「卡面够透」时进度条也坐在草地上：时间码跟画上文字同一套墨白
    // （对译 skin-kids.css 第 6 节 `.progress__time`）。实卡仍是原来的深墨。
    final kidsClear = KidsClearScope.of(context);
    return SizedBox(
      width: _timeLabelWidth,
      child: Text(
        text,
        maxLines: 1,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 11.5,
          color: kidsClear ? KidsInk.soft : tokens.textDim,
          shadows: kidsClear ? KidsInk.shadowSoft : null,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 中国风滑块：一叶乌篷舟。
///
/// 对译 `skin-sangmo.css:751-767` 那张 36×22 的内联 SVG（船身 + 篷 + 篷梁 +
/// 舱体 + 一支斜出的桨），颜色跟着 `--accent` 走（浅色 #b0563a / 深色 #d07c58），
/// 所以这里只用 `tokens.accent`，不写死色值。
class _BoatThumb extends StatelessWidget {
  const _BoatThumb({
    required this.width,
    required this.height,
    required this.color,
  });

  final double width;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        key: const Key('progress-thumb-boat'),
        painter: _BoatPainter(color: color),
      ),
    );
  }
}

class _BoatPainter extends CustomPainter {
  const _BoatPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    // SVG 的 viewBox 是 36×22，按盒子拉伸到 32×20。
    canvas.scale(size.width / 36, size.height / 22);
    final fill = Paint()
      ..color = color
      ..isAntiAlias = true;

    // 船身
    final hull = Path()
      ..moveTo(2.4, 13)
      ..cubicTo(6.8, 16.7, 11.8, 17.9, 18, 17.9)
      ..cubicTo(24.2, 17.9, 29.2, 16.7, 33.6, 13)
      ..cubicTo(29.7, 14.5, 24.4, 15.2, 18, 15.2)
      ..cubicTo(11.6, 15.2, 6.3, 14.5, 2.4, 13)
      ..close();
    canvas.drawPath(hull, fill);

    // 篷顶
    final canopy = Path()
      ..moveTo(18.7, 10.7)
      ..quadraticBezierTo(21.8, 9.5, 24.9, 10.7)
      ..quadraticBezierTo(23.4, 8.0, 21.8, 8.0)
      ..quadraticBezierTo(20.2, 8.0, 18.7, 10.7)
      ..close();
    canvas.drawPath(canopy, fill);

    // 篷梁
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(18.2, 10.6, 7.2, 0.8),
        const Radius.circular(0.4),
      ),
      fill,
    );

    // 舱体
    final cabin = Path()
      ..moveTo(20.6, 10.8)
      ..lineTo(23.0, 10.8)
      ..lineTo(23.6, 15.6)
      ..lineTo(20.1, 15.6)
      ..close();
    canvas.drawPath(cabin, fill);

    // 桨
    final oar = Paint()
      ..color = color
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawLine(const Offset(23.6, 12.6), const Offset(27.4, 16.4), oar);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_BoatPainter oldDelegate) => oldDelegate.color != color;
}
