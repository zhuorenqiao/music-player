// lib/ui/tab_slide.dart
//
// 分类页签的横向滑动切换：电台页、休眠页共用（对译 React `src/components/TabSlide.tsx`）。
//
// 页签钉在上面不动，底下的行表整条跟着手指左右平移：往左推，当前那页出画、
// 右边那页跟着进来；往右推，左边那页从左边回来。像微信里左右滑换一屏的手感
// —— 纯横向平移，没有 3D 侧转、没有纸的明暗。
//
// 与 React 端逐项同值、同向（改一处必须改另一处）：
//   * 位移阈值 [kTabSlideSwipePx] = 72px：一推就翻，不等半屏；
//   * 「甩」（flick）：松手时横向速度 ≥ [kTabSlideFlickVelPx]（500 px/s）也算
//     翻页，短距离快甩同样生效，方向以速度为准；
//   * 速度只看松手前 [kTabSlideFlickWindowMs] 毫秒（拇指最后那一下才代表意图）；
//   * 补齐时长 [kTabSlideMs] = 320ms，缓动 `Curves.easeOutCubic`；
//   * 横竖判定 [kTabSlideSlopPx] = 10px 死区、横向须是纵向的
//     [kTabSlideSwipeRatio] 倍。
//
// 版面高度：两页行数不一样时（休眠页 6 / 3 / 2 段），滑动期间容器取两页的较
// 高者（`Stack` 里两页都不定位，天然按高的那页撑开），落定后由 [AnimatedSize]
// 落到新页自己的高度 —— 收尾是滑过去，不硬跳。
//
// 手势只有横向：纵向在竞技场里归外层 `SingleChildScrollView`。与
// `swipe_to_switch.dart` 同一条注意 —— `DragEndDetails.globalPosition` 才是
// 真实指针位置（横向识别器把 `delta.dy` 清零了），横竖判定一律拿起止坐标算。
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 一段位移动画的时间（ms）——与 React `SLIDE_MS` 同值。
const double kTabSlideMs = 320;

/// 松手时横向位移至少这么多才切页（px）——与 React `SWIPE_PX` 同值。
const double kTabSlideSwipePx = 72;

/// 松手时的横向速度（px/s）：过了这条线就算「甩」，距离不够也切页。
/// 500 是 Android `ViewPager` 老口径的一半（那边 1000），手机上一次轻甩
/// 常在 700~1200，慢慢推只有 100~200 —— 卡在中间取 500，与 React `SWIPE_VEL` 同值。
const double kTabSlideFlickVelPx = 500;

/// 算速度只看松手前这一小段（ms）——与 React `VEL_WINDOW` 同值。
const double kTabSlideFlickWindowMs = 100;

/// 横向位移必须是纵向的这么多倍：竖着划列表不切页。
const double kTabSlideSwipeRatio = 1.25;

/// 起手死区：没过它之前还看不出方向，不抢手势。
const double kTabSlideSlopPx = 10;

/// 页签 + 行表，左右滑换一屏。
///
/// [tabs] 钉在上面不参与滑动；下面那块由 [builder] 按页号现画，滑动期间同时
/// 画两页（当前页 + 旁边那页），两页各占一屏宽、靠横向位移挪。
class TabSlide extends StatefulWidget {
  const TabSlide({
    required this.index,
    required this.count,
    required this.onChanged,
    required this.builder,
    required this.tabs,
    super.key,
  });

  /// 当前页序号（父组件持有：点页签、滑到旁边都落到它身上）。
  final int index;

  /// 一共几页。
  final int count;

  /// 切到第几页：滑动松手过阈时**松手当场**就调（页签下划线跟手），画面再滑完。
  final ValueChanged<int> onChanged;

  /// 画某一页（台表 / 声景表）。
  final Widget Function(int index) builder;

  /// 页签条。
  final Widget tabs;

  @override
  State<TabSlide> createState() => _TabSlideState();
}

class _TabSlideState extends State<TabSlide> with SingleTickerProviderStateMixin {
  late final AnimationController _motion;

  /// 正在滑的这一段：从 [_from] 到 [_to]，[_dir] +1 往左、-1 往右。
  int _from = 0;
  int _to = 0;
  int _dir = 1;

  /// 有没有一段在滑（拖到一半也算）。
  bool _sliding = false;

  /// 用来作废「补齐完成」的回调：手势重新接管、换了一页时，上一段动画的
  /// `.then` 不该再来收尾。
  int _gen = 0;

  /// 手势：起手点、判过的轴（true 横 / false 竖）、这一滑的目标页。
  Offset _start = Offset.zero;
  bool? _axis;
  int? _target;

  /// 按下那一刻的位置。横向识别器要等过了 touch slop 才认账，认账时给的
  /// `DragStartDetails` 是**认账点**：拿它当原点，80px 的推手会缩成 62px，
  /// 位移阈值就白定了。所以先在这里接住真正落指的那一点。
  Offset? _downPoint;

  /// 松手前这一小段的横向采样（timeStamp, dx），用来算「甩」的速度。
  final List<(Duration, double)> _samples = <(Duration, double)>[];

  /// 一屏的宽度（进度按它折算），由 [LayoutBuilder] 每帧给。
  double _width = 0;

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(vsync: this)
      ..addListener(() {
        if (_sliding && mounted) setState(() {});
      });
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TabSlide old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    // 手势已经滑向这一页了：别叠第二次
    if (_sliding && _to == widget.index) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _clearSlide();
      return;
    }
    // 方向就是页签的先后：点右边就往左滑（新页从右边进来），点左边就往右滑。
    // 不按「环上最短」算（与 React `TabSlide` 同一口径）—— 那套是给无限轮播
    // 用的，页签是一行有限的条目：从第一个点最后一个，用户点的是最右端，画面
    // 就该继续往左走；按环上算会判成「往回退」，最后那个从左边进来，方向反了。
    _startSlide(
      from: old.index,
      to: widget.index,
      dir: widget.index > old.index ? 1 : -1,
    );
    _settleTo(1);
  }

  void _startSlide({required int from, required int to, required int dir}) {
    _gen++;
    setState(() {
      _from = from;
      _to = to;
      _dir = dir;
      _sliding = true;
    });
    _motion.value = 0;
  }

  void _clearSlide() {
    if (!_sliding) return;
    _motion.stop();
    setState(() => _sliding = false);
    _motion.value = 0;
  }

  /// 把进度交给缓动补齐（[target] 0 或 1），走完收尾。
  ///
  /// 时长按「还剩多少」折算：跟手跟到 90% 时松手，尾巴就只有 32ms，
  /// 不会突然又慢下来。
  void _settleTo(double target) {
    if (!_sliding) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _clearSlide();
      return;
    }
    final distance = (target - _motion.value).abs();
    final ms = (kTabSlideMs * distance).round();
    final gen = ++_gen;
    if (ms <= 0) {
      _clearSlide();
      return;
    }
    _motion
        .animateTo(
          target,
          duration: Duration(milliseconds: ms),
          curve: Curves.easeOutCubic,
        )
        .then((_) {
      if (!mounted || gen != _gen) return;
      _clearSlide();
    });
  }

  void _onDragDown(DragDownDetails details) {
    _downPoint = details.globalPosition;
  }

  void _onDragStart(DragStartDetails details) {
    _start = _downPoint ?? details.globalPosition;
    _downPoint = null;
    _samples.clear();
    _axis = null;
    _target = null;
    // 上一段还没收尾就被重新抓住：直接落定，别让半张页粘着新的手指
    if (_sliding) _clearSlide();
  }

  /// 松手前最后 [kTabSlideFlickWindowMs] 毫秒的横向速度（px/s，向右为正）。
  /// 不足两帧采样时返回 0 —— 当作「慢慢推」，交给 72px 的位移阈值。
  double _velocity() {
    if (_samples.length < 2) return 0;
    final (firstT, firstX) = _samples.first;
    final (lastT, lastX) = _samples.last;
    final dt = (lastT - firstT).inMicroseconds;
    if (dt <= 0) return 0;
    return (lastX - firstX) / dt * 1000000;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final moved = details.globalPosition - _start;
    if (_axis == null) {
      if (moved.dx.abs() < kTabSlideSlopPx && moved.dy.abs() < kTabSlideSlopPx) {
        return;
      }
      if (moved.dx.abs() <= moved.dy.abs() * kTabSlideSwipeRatio) {
        // 竖着划：让给页面滚动（横向识别器只在 dx 过 touch slop 时才赢下竞技场）
        _axis = false;
        return;
      }
      _axis = true;
      final dir = moved.dx < 0 ? 1 : -1;
      final to = widget.index + dir;
      if (to < 0 || to >= widget.count) {
        // 到头了：画面不动，也不回弹
        _target = null;
        return;
      }
      _target = to;
      _startSlide(from: widget.index, to: to, dir: dir);
    }
    final target = _target;
    if (_axis != true || target == null) return;
    // 记一帧采样，顺带把窗口外的丢掉（只看松手前这一小段，见 [_velocity]）
    final t = details.sourceTimeStamp ?? Duration.zero;
    _samples.add((t, details.globalPosition.dx));
    while (_samples.length > 2 &&
        (t - _samples.first.$1).inMilliseconds > kTabSlideFlickWindowMs) {
      _samples.removeAt(0);
    }
    final width = _width > 0 ? _width : 320;
    final progress = math.min(1.0, moved.dx.abs() / width);
    if ((_motion.value - progress).abs() > 0.0001) _motion.value = progress;
  }

  void _finishDrag(
    Offset moved, {
    required double velocity,
    required bool cancelled,
  }) {
    final target = _target;
    _axis = null;
    _target = null;
    if (!_sliding || target == null) return;
    // 甩（flick）：短距离快甩也翻；速度不够时才回到 72px 的位移阈值上判
    final fling = !cancelled && velocity.abs() >= kTabSlideFlickVelPx;
    final pushed = !cancelled &&
        moved.dx.abs() >= kTabSlideSwipePx &&
        moved.dx.abs() > moved.dy.abs() * kTabSlideSwipeRatio;
    if (!fling && !pushed) {
      _settleTo(0);
      return;
    }
    // 方向以「甩」为准：拇指最后那一下的走向，才是他想去的那一页
    final dir = fling
        ? (velocity < 0 ? 1 : -1)
        : (moved.dx < 0 ? 1 : -1);
    final to = widget.index + dir;
    if (to < 0 || to >= widget.count) {
      _settleTo(0);
      return;
    }
    if (dir != _dir) {
      // 拖到一半又反手甩回去：这一段作废，交给父组件的页号变化重新起滑
      _clearSlide();
      widget.onChanged(to);
      return;
    }
    // 页号当场落定：页签下划线跟手，画面继续滑完最后一段
    widget.onChanged(to);
    _settleTo(1);
  }

  @override
  Widget build(BuildContext context) {
    final p = _sliding ? _motion.value : 0.0;
    // 正在被手指推走的那页永远是 `_from`：往左滑它出画到左边、旁边那页从右边进；
    // 往右滑它退到右边、旁边那页从左边回。把 `_from` / `_to` 分反了会当场换内容
    // —— 拖动刚开始，手指底下的行表就变成隔壁那一类了。
    final currentIndex = _sliding ? _from : widget.index;
    final neighborIndex = _sliding ? _to : null;
    // 当前页的出画量、旁边页的进画量：两页各占一屏宽，位移就是「几屏」
    final currentX = _sliding ? (_dir > 0 ? -p : p) * _width : 0.0;
    final neighborX = _sliding ? (_dir > 0 ? 1 - p : p - 1) * _width : 0.0;

    return GestureDetector(
      // opaque：页签之间的缝、行表两侧的留白也该吃手势，不能只在有像素的地方认
      behavior: HitTestBehavior.opaque,
      onHorizontalDragDown: _onDragDown,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: (details) => _finishDrag(
        details.globalPosition - _start,
        velocity: _velocity(),
        cancelled: false,
      ),
      onHorizontalDragCancel: () => _finishDrag(
        Offset.zero,
        velocity: 0,
        cancelled: true,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.tabs,
          const SizedBox(height: 4),
          LayoutBuilder(
            builder: (context, constraints) {
              _width = constraints.maxWidth;
              return ClipRect(
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: Stack(
                    alignment: Alignment.topLeft,
                    children: [
                      if (neighborIndex != null)
                        _page(
                          index: neighborIndex,
                          dx: neighborX,
                          width: _width,
                          neighbor: true,
                        ),
                      _page(
                        index: currentIndex,
                        dx: currentX,
                        width: _width,
                        neighbor: false,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  /// 一页：整屏宽，靠横向位移挪。[neighbor] 是旁边那页（不点、不念）。
  ///
  /// 这里跟 React 那版有一处**故意不同**：React 让两页共用一条轨道、只位移一次，
  /// 因为 CSS 会把 `translate3d` 的两个元素各提成一张合成层、各自把原点圆整到
  /// 设备像素，亚像素拖动时接缝会闪出一条缝。Flutter 的 `Transform` 在不需要
  /// 合成时只是一次 `canvas.translate`，两页画进同一张图再一起栅格化，没有那条
  /// 缝 —— 而「共用一条两屏宽的轨道」在 Flutter 里要自己造布局（`OverflowBox`
  /// 会把无限高变成自己的尺寸、`UnconstrainedBox` 会报溢出），不值得。
  Widget _page({
    required int index,
    required double dx,
    required double width,
    required bool neighbor,
  }) {
    final content = SizedBox(width: width, child: widget.builder(index));
    final shifted = dx == 0
        ? content
        : Transform.translate(offset: Offset(dx, 0), child: content);
    if (!neighbor) return shifted;
    return ExcludeSemantics(child: IgnorePointer(child: shifted));
  }
}
