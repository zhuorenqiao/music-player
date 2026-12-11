// lib/ui/sangmo_backdrop.dart
//
// 中国风皮肤的画框（对译 `src/styles/skin-sangmo.css` 的第 17 / 20 节）：
//
//   纸底 → 山水（浅色铺「无树底图」）→ 静止的树 → 纸雾（`.sangmo-veil`）
//   → 会动的落花
//
// 三层顺序不能乱：React 侧为了这层顺序专门把纸雾从 body::before 里拆出来过 ——
// 树压在画上，纸雾再压在树上，静止时才是「一张被纸压过的画」，不会浮出亮斑。
//
// 动效只在播放时走（`body.is-sangmo-alive`）：时钟停 / 起，落花那一层用 900ms
// 淡入淡出（CSS 的 `transition: opacity 900ms`）。窄屏（<900）按 React 的同一条
// 媒体查询收口：落花只留前 7 片。
//
// 树 / 无树底图由 `tools/sangmo-scene/build-assets.mjs` 生成，与 React 版
// src/assets/sangmo 是同一份文件；坐标逐项对齐。
// **树那一层不能删**：底图里树的位置是补平的，删了这一块就是个空洞。
//
// 时间轴是墙钟（Stopwatch）：暂停即定格（CSS `animation-play-state: paused`
// 的同款），继续播放时接着上一格走，不会回卷。
//
// 2026-12-03：湖面那道「水光」整段删掉了（React 的 `.sangmo-scene__water` /
// `.sangmo-scene__glint` 同步删除）。
// 2026-12-07 上午：重做「活的山水」—— 树单独摇、山腰几缕薄雾、湖面细碎波光。
// 2026-12-07 晚：用户「其他的动画效果都不要了，还原到只有叶子飘落的动画」——
// 雾与水整层删除（`_AirPainter` / `_mists` / `_glints` / 两张雾纹理），树也不再摇。
// 现在只有落花在动，其余是静止的画与树。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../radio/radio_state.dart';
import '../sleep/sleep_state.dart';
import '../state/player_state.dart';
import '../theme/theme_state.dart';

/// 一幅落花的静态参数：与 CSS `nth-child(1)~(14)` 的 left / top / width /
/// duration / delay 逐项对应，`dx`/`dy` 是 `--dx` / `--dy`（vw / vh 数值），
/// `rot` 是 `--rot`（度）。
class _Petal {
  const _Petal(
    this.left,
    this.top,
    this.width,
    this.height,
    this.duration,
    this.offset,
    this.dx,
    this.dy,
    this.rot,
  );

  final double left; // %
  final double top; // %
  final double width; // px
  final double height; // px
  final double duration; // s
  final double offset; // s（CSS 的负 delay 折成正的相位偏移）
  final double dx; // vw
  final double dy; // vh
  final double rot; // deg
}

const List<_Petal> _petals = <_Petal>[
  _Petal(10, 3, 8.5, 5.2, 24, 2, 12, 28, 240),
  _Petal(18, 14, 7, 4.2, 19, 9, 9, 32, -200),
  _Petal(28, 6, 9, 5.4, 27, 14, 14, 26, 280),
  _Petal(35, 22, 6.5, 4, 22, 5, 8, 34, -240),
  _Petal(43, 11, 10, 6, 17, 12, 16, 30, 300),
  _Petal(50, 30, 7.5, 4.6, 21, 7, 10, 26, -260),
  _Petal(57, 18, 8, 5, 25, 18, 13, 32, 250),
  _Petal(64, 8, 7, 4.4, 20, 3, 11, 30, -230),
  _Petal(70, 27, 9.5, 5.8, 23, 15, 15, 28, 270),
  _Petal(77, 16, 6.5, 4, 18, 11, 9, 34, -250),
  _Petal(83, 34, 8, 5, 26, 6, 12, 26, 290),
  _Petal(88, 21, 7, 4.2, 16, 19, 10, 30, -270),
  _Petal(60, 38, 6, 3.8, 28, 13, 14, 32, 260),
  _Petal(26, 36, 7.5, 4.6, 22, 8, 11, 28, -220),
];

/// 画稿尺寸（`mountain-day.jpg` 是 1920×1080）。所有位置都用画稿坐标写，
/// 再按画框里的实际取景换算 —— 换任何屏宽，树都还落在画上那个位置。
const double _artWidth = 1920;
const double _artHeight = 1080;

/// 两处树。`rect` 是这张抠图在画稿里的位置（画稿 1920×1080）。
///
/// **静止**：2026-12-07 用户「其他的动画效果都不要了」，树不再摇 —— 支点、摆幅、
/// 周期、内外两层斜切一并删掉。图层本身必须留着：底图（`mountain-day-plate`）
/// 里树的位置已经补平，删了这一层就是个空洞。
class _Tree {
  const _Tree({required this.asset, required this.rect, required this.label});

  final String asset;
  final Rect rect;

  /// 测试用：这棵树在树里的名字（截图测试要按名字找它）。
  final String label;
}

const List<_Tree> _trees = <_Tree>[
  _Tree(
    asset: 'assets/sangmo/tree-hill.webp',
    rect: Rect.fromLTWH(694, 630, 106, 114),
    label: 'hill',
  ),
  _Tree(
    asset: 'assets/sangmo/tree-grove.webp',
    rect: Rect.fromLTWH(490, 914, 364, 166),
    label: 'grove',
  ),
];

/// 画框里那幅画的实际取景：`BoxFit.cover` + `Alignment.bottomCenter`。
///
/// CSS 那边是 `background-size: cover; background-position: 50% 100%`，这里的
/// 算式与之一致：宽高各取「铺满」与「按 16:9 等比」里较大的那个，水平居中、
/// 底边贴齐。React 侧那两块（`body::before` 的画、树那一层）用的就是同一
/// 套换算，所以两端的位置逐像素对得上。
class _ArtFrame {
  const _ArtFrame(this.rect);

  final Rect rect;

  factory _ArtFrame.of(Size box) {
    final scale = math.max(box.width / _artWidth, box.height / _artHeight);
    final w = _artWidth * scale;
    final h = _artHeight * scale;
    return _ArtFrame(Rect.fromLTWH((box.width - w) / 2, box.height - h, w, h));
  }

  /// 画稿坐标 → 画框坐标
  Offset point(double x, double y) => Offset(
        rect.left + x / _artWidth * rect.width,
        rect.top + y / _artHeight * rect.height,
      );

  Rect place(Rect art) => Rect.fromLTWH(
        point(art.left, art.top).dx,
        point(art.left, art.top).dy,
        art.width / _artWidth * rect.width,
        art.height / _artHeight * rect.height,
      );
}

/// 中国风背景。放在 `MaterialApp.builder` 里、路由之下：所有页面（首页 / 电台 /
/// 休眠 / 歌词页）共用同一张画，切页时画不动。
class SangmoBackdrop extends StatefulWidget {
  const SangmoBackdrop({super.key, this.clock});

  /// 测试专用：注入一条固定的时间轴（单位：秒）。不注入就用墙钟。
  /// 墙钟没法复现，golden 截图就只能是「随机某一格」——注入了才能逐帧比对。
  final ValueListenable<double>? clock;

  @override
  State<SangmoBackdrop> createState() => _SangmoBackdropState();
}

class _SangmoBackdropState extends State<SangmoBackdrop>
    with SingleTickerProviderStateMixin {
  /// 时间轴是**墙钟**（Stopwatch）：暂停就停在那儿 —— 与 CSS 的
  /// `animation-play-state: paused` 同款（定格而不是回卷）。
  ///
  /// 之前用一条 240 秒的 AnimationController 当时钟：它每 4 分钟绕回一次，而
  /// 花瓣的周期是 16~28 秒、并不整除 240，绕回那一刻所有花瓣会同时跳一下。
  /// 换成墙钟后这条跳变没有了，各层也就不再需要凑 240 的约数。
  final Stopwatch _clock = Stopwatch();

  /// 只负责「每帧叫我一下」的节拍器；时间的真值在 _clock 里。
  late final AnimationController _ticker = AnimationController(
    vsync: this,
    duration: const Duration(days: 1),
  );

  /// 每帧更新一次的时间值（秒）。只剩落花听它。
  final ValueNotifier<double> _time = ValueNotifier<double>(0);

  /// 真正在用的时间轴：测试注入的优先，否则用墙钟那一份。
  ValueListenable<double> get _timeline => widget.clock ?? _time;

  bool _running = false;

  @override
  void initState() {
    super.initState();
    _ticker.addListener(_tick);
  }

  void _tick() {
    final t = _clock.elapsedMicroseconds / 1e6;
    if (_time.value != t) _time.value = t;
  }

  @override
  void dispose() {
    _ticker.removeListener(_tick);
    _ticker.dispose();
    _clock.stop();
    _time.dispose();
    super.dispose();
  }

  /// 时钟跟着播放态走：出声才走、暂停就停在那一格（CSS 的 `--scene-play`
  /// 就是「暂停是定格而不是回卷」）。落花的显隐另由 AnimatedOpacity
  /// 负责，900ms 慢慢淡出 —— 与 React `.sangmo-glow` 的 transition 同款。
  void _sync(bool alive) {
    if (alive == _running) return;
    _running = alive;
    // 注入了时间轴就不接管：那条轴由测试自己推，墙钟也不必走。
    if (widget.clock != null) return;
    if (alive) {
      _clock.start();
      _ticker.repeat();
    } else {
      _clock.stop();
      _ticker.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeState>();
    if (!theme.isSangmo) {
      return const SizedBox.shrink();
    }
    final playing =
        context.watch<PlayerState>().playing ||
        context.watch<RadioState>().playing ||
        context.watch<SleepState>().playing;
    _sync(playing);

    final dark = theme.resolvedMode == 'dark';
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    // 设置里的「磨砂」（0~1）：CSS 里落在 `body::before` 的 `filter` 上
    final frost = theme.frostLevel.clamp(0.0, 1.0);

    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 纸底：画的四周（cover 裁掉的部分）露出来的就是这一层
          ColoredBox(
            color: dark ? _paperDark : _paperLight,
          ),
          // `body::before`：inset 比视口外扩 48px（CSS 同款），`filter:
          // blur(frost*10px) brightness(1+frost*0.06)`。桑墨的磨砂**不糊卡片**
          // （`.glass-frost` 在桑墨里是 display:none），糊的是这张画本身 ——
          // 这是「磨砂滑杆在中国风下没反应」的真因。
          //
          // 外扩 48px 直接影响 `background-size: cover` 的取景：CSS 的画框比
          // 视口大一圈，同一张画会等比放大约 11% 并多裁掉两边；不做这一圈，
          // 手机竖屏下山的比例就与 React 对不上。
          //
          // 浅色铺的是**无树底图**（mountain-day-plate.jpg）：树被抠成独立图层
          // 单独摇，底图上树的位置已经补平；夜间是另一幅构图，没有树可抠，
          // 仍铺原画。
          Positioned(
            top: -_artOutset,
            left: -_artOutset,
            right: -_artOutset,
            bottom: -_artOutset,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final box = Size(constraints.maxWidth, constraints.maxHeight);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(
                        sigmaX: frost * 5,
                        sigmaY: frost * 5,
                        tileMode: TileMode.decal,
                      ),
                      // 模糊会把边缘吃进去，按 sigma 轻微外扩，露不出纸底的白边
                      child: Transform.scale(
                        scale: 1 + frost * 0.02,
                        child: Opacity(
                          // 浅色：CSS 的 `--sangmo-art-opacity` 只在变量表里定义、没有任何
                          // 规则引用它，画就是**满不透明**铺在纸底上；之前按 0.94 画，
                          // 等于给整幅画掺了 6% 纸色，山被冲淡成一层灰雾。
                          // 深色仍保留 0.75（夜景调参后的结果，没有跟着 CSS 那个死变量走）。
                          opacity: dark ? 0.75 : 1.0,
                          child: ColorFiltered(
                            colorFilter: _brightnessFilter(1 + frost * 0.06),
                            child: Image.asset(
                              dark
                                  ? 'assets/sangmo/mountain-night.jpg'
                                  : 'assets/sangmo/mountain-day-plate.jpg',
                              fit: BoxFit.cover,
                              alignment: Alignment.bottomCenter,
                              filterQuality: FilterQuality.medium,
                              gaplessPlayback: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // 树：盖在画上、纸雾之下。**一直都在、静止**（底图里树的位置
                    // 是补平的，藏了这一层就成了一块空白）。夜间那幅画没有这两棵树，
                    // 整层不画。
                    if (!dark) _TreeLayer(box: box, frost: frost),
                  ],
                );
              },
            ),
          ),
          CustomPaint(
            painter: _VeilPainter(dark: dark, glassLevel: theme.glassLevel),
          ),
          // 落花：只在出声时「显影」（CSS `.sangmo-glow` 的 opacity
          // 0 → 1，transition 900ms）。暂停时整层淡出，落花也一起收干净 ——
          // 与 React 一致：安静的时候皮肤就是那张原画，不多一颗花瓣。
          // RepaintBoundary 必须包在这一层里：它每帧都在重画，不隔离的话
          // 整块 Stack（含那张 1920×1080 的画和模糊）会跟着一起重绘。
          if (!reduceMotion)
            AnimatedOpacity(
              opacity: playing ? 1 : 0,
              duration: const Duration(milliseconds: 900),
              curve: Curves.ease,
              child: RepaintBoundary(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(painter: _PetalPainter(clock: _timeline)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// CSS 的 `inset: -48px`：山水与纸雾都比视口外扩一圈。`background-size:
/// cover` 的取景、以及左栏那条 690px 的雾，都按这个更大的画框算。
const double _artOutset = 48;
const double _veilOutset = 48;

// —— 纸色（skin-sangmo.css: --sangmo-paper / --sangmo-veil 一族） ——
const Color _paperLight = Color(0xFFF5F2EC);const Color _paperDark = Color(0xFF141312);
const Color _veilLight84 = Color(0xF2F5F2EC); // 0.95
const Color _veilLight90 = Color(0xE6F5F2EC); // 0.90
const Color _veilLight55 = Color(0x8CF5F2EC); // 0.55

// 中间那团椭圆：CSS 字面值（浅色 .95/.90、深色 .96/.90）。
// 曾经降到 .45/.36，理由是「按 0.95 会出大片白斑」——那其实是渐变末端用
// 透明黑导致纸色被拉灰的连带现象；末端改成同色 alpha=0 之后按字面值才对得上
// React：中段整片纸色，山只在椭圆 82% 之外透出来。
const Color _veilCoreLight = Color(0xF2F5F2EC); // 0.95
const Color _veilCoreLight90 = Color(0xE6F5F2EC); // 0.90
const Color _veilCoreDark = Color(0xF51E1C1B); // 0.96
const Color _veilCoreDark90 = Color(0xE61E1C1B); // 0.90

// 深色纸雾按 CSS 字面 alpha：--sangmo-veil .96 / -90 .90 / -55 .50
// （旧值 0xE0/0xCC/0x66 = .88/.80/.40，是早期「夜景调暗」留下的偏差）。
const Color _veilDark96 = Color(0xF51E1C1B); // 0.96
const Color _veilDark90 = Color(0xE61E1C1B); // 0.90
const Color _veilDark50 = Color(0x801E1C1B); // 0.50

const Color _glowLight = Color(0x0FB0563A); // rgba(176, 86, 58, 0.06)
const Color _glowDark = Color(0x14D07C58); // rgba(208, 124, 88, 0.08)


/// 花瓣的墨色。CSS 里是 `rgba(156, 105, 98, 0.72)`，那 0.72 是**底色的 alpha**，
/// 再乘关键帧的 opacity（0 → .9 → .72 → 0）。这里存不透明色，落笔时乘一次
/// `0.72 * 关键帧`；若常量自带 0.72 再乘一次，等于 0.52 封顶，花瓣只有七成浓，
/// 浅色纸上几乎看不见 —— 这正是「Flutter 端像没有落花」的一半原因。
const Color _petalInk = Color(0xFF9C6962);

/// 纸雾（第 17 节 `.sangmo-veil`）：左栏压纸、中间一团椭圆纸、顶上一道压边，
/// 再叠一层跟「透明度」滑杆联动的整幅纸色。
class _VeilPainter extends CustomPainter {
  const _VeilPainter({required this.dark, required this.glassLevel});

  final bool dark;
  final double glassLevel;

  @override
  void paint(Canvas canvas, Size size) {
    // CSS `.sangmo-veil { inset: -48px }`：整层比视口大一圈，左栏那条
    // 690px 的雾从 **-48px** 起算。之前按视口宽归一化（span 取 690 却画到
    // w 为止），手机竖屏下等于把 690px 的坡压进 492px，左侧雾明显浓一档、
    // 右侧又过早起雾 —— 这就是「Flutter 左边雾比 React 浓」的原因。
    canvas.save();
    canvas.translate(-_veilOutset, -_veilOutset);
    final w = size.width + _veilOutset * 2;
    final h = size.height + _veilOutset * 2;
    final rect = Offset.zero & Size(w, h);

    // 手机档（CSS `@media (max-width: 899px)`，skin-sangmo.css:1418-1438）：
    // React 在窄屏**换了一套雾**——顶部一道压边（0 → 28%）+ 整屏一层 0.55 薄纸
    // + 纸量，合成约 0.68。之前 Flutter 不分屏宽一律用桌面那套五层（左栏 .95、
    // 中心椭圆 .95），手机上等于把画压成一张白纸，只有椭圆边缘漏出一点山影，
    // 看上去就是「左边雾蒙蒙」。这里按断点分档，与 CSS 同口径。
    if (size.width < 900) {
      // 3) 纸量（最底）
      _drawTint(canvas, rect);
      // 2) 整屏薄纸：linear-gradient(veil55, veil55)
      canvas.drawRect(
        rect,
        Paint()..color = dark ? _veilDark50 : _veilLight55,
      );
      // 1) 顶部压边：veil → 0 @28%
      _rect(
        canvas,
        rect,
        ui.Gradient.linear(
          Offset.zero,
          Offset(0, h * 0.28),
          <Color>[
            dark ? _veilDark96 : _veilLight84,
            dark ? const Color(0x001E1C1B) : const Color(0x00F5F2EC),
          ],
          const <double>[0, 1],
        ),
      );
      canvas.restore();
      return;
    }

    // 1) 90deg 左→右：0px .95 / 268px .90 / 420px .55 / 690px 0（px 绝对长度）
    const span = 690.0;
    final leftColors = <Color>[
      dark ? _veilDark96 : _veilLight84,
      dark ? _veilDark90 : _veilLight90,
      dark ? _veilDark50 : _veilLight55,
      // 收尾必须是「同色、alpha=0」：Flutter 的渐变色插值按 unpremultiplied
      // RGB 走，直接淡到 Color(0x00000000) 会把纸色一路拉向黑，左栏就成了一层
      // 脏灰的雾（CSS 是 premultiplied 插值，不会）。
      dark ? const Color(0x001E1C1B) : const Color(0x00F5F2EC),
    ];
    _rect(
      canvas,
      rect,
      ui.Gradient.linear(
        Offset.zero,
        const Offset(span, 0),
        leftColors,
        const <double>[0, 268 / span, 420 / span, 1],
      ),
    );

    // 2) radial 76% 56% at 57% 60%：.95 → .90@32% → 0@82%
    _ellipse(
      canvas,
      rect,
      center: Offset(w * 0.57, h * 0.60),
      rx: w * 0.76,
      ry: h * 0.56,
      colors: <Color>[
        dark ? _veilCoreDark : _veilCoreLight,
        dark ? _veilCoreDark90 : _veilCoreLight90,
        dark ? const Color(0x001E1C1B) : const Color(0x00F5F2EC),
      ],
      stops: const <double>[0, 0.32, 0.82],
    );

    // 3) 顶上一道压边：.95 → 0@20%
    _rect(
      canvas,
      rect,
      ui.Gradient.linear(
        Offset.zero,
        Offset(0, h * 0.20),
        <Color>[
          dark ? _veilDark96 : _veilLight84,
          dark ? const Color(0x001E1C1B) : const Color(0x00F5F2EC),
        ],
        const <double>[0, 1],
      ),
    );

    // 4) 顶部那团暖光：120% 70% at 50% -14%
    _ellipse(
      canvas,
      rect,
      center: Offset(w * 0.5, h * -0.14),
      rx: w * 0.60,
      ry: h * 0.70,
      colors: <Color>[
        dark ? _glowDark : _glowLight,
        dark ? const Color(0x00D07C58) : const Color(0x00B0563A),
      ],
      stops: const <double>[0, 0.62],
    );

    // 5) 整幅纸色：color-mix(paper (glass-level × tint-pct), transparent)
    _drawTint(canvas, rect);
    canvas.restore();
  }

  /// 最底那层「纸量」：`color-mix(paper glass-level*tint-pct, transparent)`。
  void _drawTint(Canvas canvas, Rect rect) {
    final tint = (glassLevel * (dark ? 0.47 : 0.30)).clamp(0.0, 1.0);
    if (tint <= 0) return;
    canvas.drawRect(
      rect,
      Paint()..color = (dark ? _paperDark : _paperLight).withValues(alpha: tint),
    );
  }

  void _rect(Canvas canvas, Rect rect, ui.Shader shader) {
    canvas.drawRect(rect, Paint()..shader = shader);
  }

  void _ellipse(
    Canvas canvas,
    Rect rect, {
    required Offset center,
    required double rx,
    required double ry,
    required List<Color> colors,
    required List<double> stops,
  }) {
    final matrix = Matrix4.identity()
      ..translateByDouble(center.dx, center.dy, 0, 1)
      ..scaleByDouble(rx, ry, 1, 1);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          1,
          colors,
          stops,
          TileMode.clamp,
          matrix.storage,
        ),
    );
  }

  @override
  bool shouldRepaint(_VeilPainter old) =>
      old.dark != dark || old.glassLevel != glassLevel;
}


/// 树：两张从画里抠出来的图层，位置定死、**不动**。
///
/// 这一层**一直都在**（树是画的一部分，底图里树的位置已被补平，藏了就成空白），
/// 但不再摇 —— 2026-12-07 用户「其他的动画效果都不要了」，摆幅 / 周期 / 支点
/// 与内外两层斜切一并删除。
class _TreeLayer extends StatelessWidget {
  const _TreeLayer({required this.box, required this.frost});

  final Size box;
  final double frost;

  @override
  Widget build(BuildContext context) {
    final frame = _ArtFrame.of(box);
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final tree in _trees)
          Positioned.fromRect(
            rect: frame.place(tree.rect),
            child: _TreeImage(tree: tree, frost: frost),
          ),
      ],
    );
  }
}

/// 一棵树：只吃磨砂 —— 磨砂一开，树得跟画一样糊，否则会比画清楚。
class _TreeImage extends StatelessWidget {
  const _TreeImage({required this.tree, required this.frost});

  final _Tree tree;
  final double frost;

  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      tree.asset,
      key: ValueKey('sangmo-tree-${tree.label}'),
      fit: BoxFit.fill,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
    );
    if (frost <= 0) return image;
    return ImageFiltered(
      imageFilter: ui.ImageFilter.blur(
        sigmaX: frost * 5,
        sigmaY: frost * 5,
        tileMode: TileMode.decal,
      ),
      child: image,
    );
  }
}

/// 落花：十四片（小屏七片）各自一条 `left/top → left+dx/top+dy` 的直线，
/// 从 `rgba(156,105,98,.72)` 的椭圆慢慢翻着下沉，中间亮、两头淡。
/// 这是全皮肤**唯一**的动效；CSS 里它跟别层共用 `--scene-play` 的总闸，
/// 暂停即定格（Flutter 这边就是时钟停住）。
class _PetalPainter extends CustomPainter {
  _PetalPainter({required this.clock}) : super(repaint: clock);

  final ValueListenable<double> clock;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final t = clock.value;
    final visible = w < 900 ? 7 : _petals.length;
    final paint = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.5);

    for (var i = 0; i < visible; i++) {
      final petal = _petals[i];
      final p = ((t + petal.offset) / petal.duration) % 1;
      final alpha = _petalOpacity(p);
      if (alpha <= 0.01) continue;

      final x = petal.left / 100 * w + petal.dx / 100 * w * p;
      final y = petal.top / 100 * h + petal.dy / 100 * h * p;
      // CSS：0%→1、58%→1.03、100%→0.96（先涨后收，像花瓣翻面）
      final scale = p <= 0.58
          ? 1 + 0.03 * (p / 0.58)
          : 1.03 - 0.07 * ((p - 0.58) / 0.42);

      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(petal.rot * p * math.pi / 180);
      canvas.scale(scale);
      paint.color = _petalInk.withValues(alpha: 0.72 * alpha);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: petal.width,
          height: petal.height,
        ),
        paint,
      );
      canvas.restore();
    }
  }

  /// 0% 0 → 9% .9 → 58% .72 → 100% 0
  static double _petalOpacity(double p) {
    if (p <= 0.09) return 0.9 * (p / 0.09);
    if (p <= 0.58) {
      return 0.9 + (0.72 - 0.9) * ((p - 0.09) / 0.49);
    }
    return 0.72 * (1 - (p - 0.58) / 0.42);
  }

  @override
  bool shouldRepaint(_PetalPainter old) => true;
}

/// CSS `filter: brightness(k)` 的对译：RGB 三通道同乘，alpha 不动。
/// k = 1 时矩阵退化成单位阵（磨砂为 0 的常态），不用特判。
ColorFilter _brightnessFilter(double k) {
  return ColorFilter.matrix(<double>[
    k, 0, 0, 0, 0, //
    0, k, 0, 0, 0, //
    0, 0, k, 0, 0, //
    0, 0, 0, 1, 0, //
  ]);
}





