// lib/ui/library_sheet.dart
//
// 窄屏的播放列表弹层：对译 `src/App.tsx:843-933` 的 `PlaylistSheet`。
// 原版里它和桌面侧栏用的是**同一个** Panel（`className="panel panel--sheet"`、
// 同一份 tab / 搜索 / 列表状态），所以这里不复制任何列表代码，只把 [Panel]
// 摆进底部弹层，并递上 `onClose`（桌面侧栏里不需要收起按钮）。
//
// 2026-12-10 反馈：只换弹层里面的 UI；外框回到上一版的贴底抽屉尺寸。
//
// 三件事：
//   1. 卡片贴住视口下沿，宽度铺满（560 封顶）、高度 min(78dvh, 640px)；
//      上角 28、下角 0；
//   2. 两条出口：点遮罩关闭 + 面板抬头那颗 ✕（恢复上一版，不再用面板图标）；
//   3. **弹层看不见时停掉音柱 ticker**（T28 预留的 `Panel.tickerEnabled`）：
//      被更上层路由挡住、或退场动画收完之后，看不见的面板不该继续按 60fps
//      走动画 —— 这正是任务里「sheet 要包一层」的那条。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/device_profile.dart';
import '../theme/app_tokens.dart';
import '../theme/skin_glass.dart';
import 'glass_frost.dart' show saturateBrightnessMatrix;
import 'panel.dart';

/// 弹层高度：视口的 78%，最高 640（Web `max-height: min(78dvh, 640px)`）。
/// 2026-12-11 确认：小屏「从下往上」的抽屉交互与外壳尺寸不动。
const double kSheetHeightFactor = 0.78;
const double kSheetMaxHeight = 640;

/// 卡片宽度上限：`.sheet__card { max-width: 560px }`。
const double kSheetMaxWidth = 560;

/// 卡片圆角：Web `.sheet__card { border-radius: 28px 28px 0 0 }`。
const double kSheetRadius = 28;

/// 贴底抽屉：只磨圆上面两角，下面两角与视口下沿齐平。
const BorderRadius kSheetCardRadius = BorderRadius.vertical(
  top: Radius.circular(kSheetRadius),
);

/// 弹层遮罩：颜色 + 背后那层柔化（对译 CSS `.sheet__scrim`）。
///
/// 2026-12-11 反馈：Web 端弹层一开，后面那块可视区域是**糊的**，Flutter 端
/// 却是清清楚楚的插画；同时 Web 卡片透出来的画更活、看着更亮。
/// 根因有两条：
///   1. Web `.sheet__scrim` 挂了 `backdrop-filter: blur(2px)`（经典 / 暗色
///      3px），Flutter 这边 `barrierColor` 只铺了一层色，没有模糊；
///   2. 卡片那层 18px 的玻璃被写成了 `sigma = 18`，而 CSS 的模糊半径要按
///      `sigma = radius / 2` 对译（本仓库 `KidsBackdrop` 就是 10px → 5）。
///      糊过头之后后面那张画被抹成一片平均色，48% 的白纸压上去就成了「奶白
///      不透明」，透不出叶子、也亮不起来。
class _ScrimStyle {
  const _ScrimStyle({
    required this.decoration,
    required this.blurSigma,
    this.saturation = 1,
  });

  /// 遮罩本身（`background: var(--scrim)` 或 kids 浅色那条竖向渐变）。
  final Decoration decoration;

  /// 高斯模糊的 σ（逻辑像素）。实测 Chrome 的 `backdrop-filter: blur(Rpx)`
  /// 半径就是 σ：DPR2 下 `blur(18px)` 的边缘 10-90% 过渡宽 96 设备像素
  /// （= 2.56 × 2R），所以 σ 直接取 R，不折半。
  final double blurSigma;

  /// `saturate(102%)` 那一档；不用饱和时是 1。
  final double saturation;
}

/// 各皮肤的遮罩取值：`app.css:2307` 与三份皮肤覆写。
///
/// · 经典（日 / 夜）：`var(--scrim)` + `blur(3px)`；
/// · 插画浅色：`linear-gradient(180deg, rgba(10,35,55,.10), rgba(10,35,55,.22))`
///   + `blur(2px) saturate(102%)`（`skin-kids.css:818`）；
/// · 插画暗色：回到 `var(--scrim)` + 3px；
/// · 中国风：`blur(2px)`，色仍是 `var(--scrim)`（`skin-sangmo.css:421`）。
_ScrimStyle _scrimStyleFor(AppTokens tokens) {
  if (tokens.name == 'kids-light') {
    return const _ScrimStyle(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0x1A0A2337), // rgba(10,35,55,.10)
            Color(0x380A2337), // rgba(10,35,55,.22)
          ],
        ),
      ),
      blurSigma: 2,
      saturation: 1.02,
    );
  }
  if (tokens.name.startsWith('sangmo')) {
    return _ScrimStyle(
      decoration: BoxDecoration(color: tokens.scrim),
      blurSigma: 2,
    );
  }
  return _ScrimStyle(
    decoration: BoxDecoration(color: tokens.scrim),
    blurSigma: 3,
  );
}

/// 带「模糊遮罩」的底部弹层路由。
///
/// `showModalBottomSheet` 的遮罩只有一层颜色（`ModalBarrier` 不画模糊），
/// 所以这里继承 [ModalBottomSheetRoute] 只换掉 `buildModalBarrier()`：
/// 在可点击的 `ModalBarrier` **下面**垫一层 `BackdropFilter`，把弹层下面
/// 那块页面糊掉。入场时随路由动画一起淡入，退场跟着淡出。
///
/// 拖拽关闭、键盘 inset、`isScrollControlled` 这些全都还是原路由的行为 ——
/// 只补了那层模糊，没有另写一套手势。
class _ScrimBlurSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _ScrimBlurSheetRoute({
    required super.builder,
    required super.isScrollControlled,
    required this.scrim,
    super.capturedThemes,
    super.barrierLabel,
    super.barrierOnTapHint,
    super.backgroundColor,
    super.elevation,
    super.shape,
    super.clipBehavior,
    super.constraints,
    super.isDismissible,
    super.modalBarrierColor,
    super.enableDrag,
    super.useSafeArea,
    super.settings,
  });

  final _ScrimStyle scrim;

  @override
  Widget buildModalBarrier() {
    // 透明色的 barrier 只留「点一下关闭」的命中区，颜色 / 模糊都由下面这层画。
    final Widget barrier = super.buildModalBarrier();
    if (offstage) return barrier;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        IgnorePointer(
          child: AnimatedBuilder(
            animation: animation!,
            builder: (BuildContext context, Widget? child) => Opacity(
              // 与遮罩自身 0.24s 淡入同一手感（`sheet-scrim-in`）
              opacity: Curves.easeOut.transform(animation!.value),
              child: child,
            ),
            child: ClipRect(
              child: BackdropFilter(
                key: const Key('sheet-scrim-blur'),
                filter: ui.ImageFilter.compose(
                  outer: ui.ColorFilter.saturation(scrim.saturation),
                  inner: ui.ImageFilter.blur(
                    sigmaX: scrim.blurSigma,
                    sigmaY: scrim.blurSigma,
                  ),
                ),
                child: DecoratedBox(
                  decoration: scrim.decoration,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
        barrier,
      ],
    );
  }
}

/// 打开窄屏播放列表弹层（窄屏控制条最右侧那颗按钮的落点）。
Future<void> showLibrarySheet(BuildContext context) {
  final tokens = context.tokens;
  final viewport = MediaQuery.sizeOf(context);
  final sheetHeight = math.min(
    viewport.height * kSheetHeightFactor,
    kSheetMaxHeight,
  );
  final navigator = Navigator.of(context);
  final localizations = MaterialLocalizations.of(context);
  return navigator.push(
    _ScrimBlurSheetRoute<void>(
      // 内容自己撑高度：默认的 9/16 屏放不下面板的固定行 + 列表
      isScrollControlled: true,
      capturedThemes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierLabel: localizations.scrimLabel,
      barrierOnTapHint: localizations.scrimOnTapHint(
        localizations.bottomSheetLabel,
      ),
      // 卡片自己画玻璃与圆角，Material 那层留空；遮罩交给 [scrim]
      backgroundColor: Colors.transparent,
      modalBarrierColor: Colors.transparent,
      elevation: 0,
      // 圆角 / 裁切交给 _SheetCard，路由本身不要再套一层顶圆角
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      clipBehavior: Clip.none,
      // 点遮罩关闭 + 面板里的 ✕，两条出口（原版同一套）。
      isDismissible: true,
      enableDrag: true,
      scrim: _scrimStyleFor(tokens),
      builder: (sheetContext) {
        void close() => Navigator.of(sheetContext).maybePop();
        // 弹层自己会贴底并按内容高度入场：这里只给一个确定尺寸，
        // 再套 Align 会被算成「撑满整屏」，卡片反被顶出屏幕。
        return SizedBox(
          height: sheetHeight,
          // 平板 / 桌面窄档下不铺满整宽（560 封顶）
          width: math.min(kSheetMaxWidth, viewport.width),
          child: _SheetCard(child: _SheetPanel(onClose: close)),
        );
      },
    ),
  );
}

/// 卡片投影，只画在卡片的**外侧**。
///
/// 为什么不能把 `boxShadow` 直接挂在卡片外框上：`BackdropFilter` 采样的是
/// 「此刻已经画进帧缓冲的内容」，挂在卡片上的投影在玻璃之前就画好了，会被
/// 玻璃一起采进卡背 —— 等于给自己罩了一层 42% 的深蓝（`sheet__card` 的投影
/// 是 `0 26px 72px -34px rgba(12,40,64,.42)`，几乎铺满整张卡），卡面因此发灰、
/// 发闷，背后的插画也糊成一片。Web 的 CSS `backdrop-filter` 不含元素自身投影，
/// 所以 React 那张卡是「只有纸、没有影」。
///
/// 这里用 `ClipPath` 把卡片自身那块圆角矩形从投影里挖掉，外侧的光晕保持不变。
class _CardShadowRing extends StatelessWidget {
  const _CardShadowRing({required this.radius, required this.shadow});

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
    // 外扩一圈，投影的 72px 模糊不会被裁掉。
    // 用 evenOdd 自己挖洞，比 `Path.combine(difference, …)` 稳（后者在
    // CanvasKit 上取回来的是 winding 路径，洞会被填上 —— 投影就又压进卡背了）。
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(box.inflate(220))
      ..addRRect(radius.toRRect(box));
  }

  @override
  bool shouldReclip(_OutsideRoundedRectClipper oldDelegate) =>
      oldDelegate.radius != radius;
}

/// 弹层卡片：经典皮肤是 `.sheet__card` 的 24 顶部圆角 + sheet-a→sheet-b 渐变 +
/// 三边描边；中国风换成 `skin-sangmo.css:375-421` 的「一张纸压在山水上」；
/// 插画浅色换成 `skin-kids.css` 3.1c 的薄纸玻璃。
class _SheetCard extends StatelessWidget {
  const _SheetCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // 中国风的面不是简单渐变：纸、山水、下缘雾化三层叠出来。判断放在 token
    // 名上而不是 ThemeState，弹层拿到的 ThemeData 本来就跟着皮肤走。
    if (tokens.name.startsWith('sangmo')) {
      return _SangmoSheetCard(dark: tokens.name.endsWith('dark'), child: child);
    }
    // 插画浅色：对译 `skin-kids.css` 的 3.1c —— 一张薄纸压在整页插画上。
    // 不能再用 sheetA→sheetB 的实色渐变：那会把下面的树和天空盖死。
    if (tokens.name == 'kids-light') {
      return _KidsSheetCard(child: child);
    }
    // 经典 / 插画暗色：新稿和「更多」抽屉共用同一种薄玻璃厚度，
    // 但罩色各走各的皮肤 —— 经典读自身 accent 的青瓷色，插画暗色仍是
    // 夜空蓝（见 theme/skin_glass.dart）；18px 模糊 + 104% 饱和
    // （深色再 106% 亮度），上两角 28、下两角贴底。
    const radius = kSheetCardRadius;
    final isDark = tokens.brightness == Brightness.dark;
    final tint = drawerGlassTintFor(tokens);
    // CSS `blur(18px)`：Chrome 里这个半径就是高斯 σ（DPR2 实测 2px ⇒ 4 设备
    // 像素），所以 σ 直接取 18，不折半。
    const blurSigma = 18.0;
    final shadows = <BoxShadow>[
      BoxShadow(
        color: isDark ? const Color(0xB8000000) : const Color(0x700C2C42),
        offset: const Offset(0, 26),
        blurRadius: 72,
        spreadRadius: -34,
      ),
    ];
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // 投影画在卡片外侧（见 [_CardShadowRing]），别让它被玻璃采样进卡背
        _CardShadowRing(radius: radius, shadow: shadows),
        ClipRRect(
          key: const Key('sheet-glass'),
          borderRadius: radius,
          child: BackdropFilter(
            filter: ui.ImageFilter.compose(
              outer: isDark
                  ? ui.ColorFilter.matrix(saturateBrightnessMatrix(1.04, 1.06))
                  : ui.ColorFilter.saturation(1.04),
              inner: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[tint.top, tint.bottom],
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: SafeArea(top: false, child: child),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 插画浅色弹层卡：对译 `skin-kids.css` 的 `.sheet__card` 3.1c。
///
/// 不是「白板」而是一层薄纸：48% → 40% 的暖白纸，底部透出插画。
/// 2026-12-10 新稿与 Web 对齐：卡面也挂 18px / 104% 的玻璃模糊并铺到
/// 四角；磨砂滑杆糊的仍是后面那张整页画（[KidsBackdrop]），
/// BackdropFilter 只作用于卡背，不会把标题、搜索框一起糊掉。
class _KidsSheetCard extends StatelessWidget {
  const _KidsSheetCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    const radius = kSheetCardRadius;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // 投影只画在卡片外侧，否则会被玻璃采样进卡背（见 [_CardShadowRing]）
        _CardShadowRing(
          radius: radius,
          shadow: const <BoxShadow>[
            BoxShadow(
              color: Color(0x6B0C2840),
              offset: Offset(0, 26),
              blurRadius: 72,
              spreadRadius: -34,
            ),
          ],
        ),
        ClipRRect(
          key: const Key('sheet-kids-glass'),
          borderRadius: radius,
          child: BackdropFilter(
            filter: ui.ImageFilter.compose(
              outer: ui.ColorFilter.saturation(1.04),
              // CSS `blur(18px)` → σ 18（实测 Chrome 的 backdrop-filter
              // 半径就是高斯 σ：DPR2 下 18px 的边缘 10-90% 过渡宽 96 设备像素）
              inner: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            ),
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Color(0x7AFFFDF7), // rgba(255,253,247,.48)
                    Color(0x66FAF9F2), // rgba(250,249,242,.40)
                  ],
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: SafeArea(top: false, child: child),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 中国风弹层卡：对译 `skin-sangmo.css` 的 `.sheet__card`（375-421）。
///
/// 三层背景，自下而上：
///   1. 山水画 —— `background-size: 100% auto; position: 50% 100%`：
///      按卡片宽度等比、贴住底边，画只占卡片底部一截；
///   2. 竖向纸幕 —— 日间 `纸 0% → 纸 78% → 纸 55%`，夜间
///      `#1b1917 0% → 70% → 墨 22%`：上半截保证列表可读，下缘把画放出来；
///   3. 底部一层青光 radial（夜间隔顶还有一团月晕）。
/// 上缘一根墨线代替边框，投影只往上方走。
class _SangmoSheetCard extends StatelessWidget {
  const _SangmoSheetCard({required this.child, required this.dark});

  final Widget child;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    const radius = kSheetCardRadius;
    final paper = dark ? const Color(0xFF1B1917) : const Color(0xFFF5F2EC);
    return DecoratedBox(
      key: const Key('sheet-sangmo-card'),
      decoration: BoxDecoration(
        borderRadius: radius,
        color: paper,
        // 2026-12-10 新稿：跟其它皮肤一样四面同圆角、不再画上缘墨线，
        // 边界交给投影和纸色 / 山水的差值。
        boxShadow: dark
            ? const <BoxShadow>[
                BoxShadow(
                  color: Color(0xDB000000),
                  offset: Offset(0, 26),
                  blurRadius: 78,
                  spreadRadius: -32,
                ),
              ]
            : const <BoxShadow>[
                BoxShadow(
                  color: Color(0x801C1A17),
                  offset: Offset(0, 26),
                  blurRadius: 72,
                  spreadRadius: -34,
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1) 山水：宽度铺满、底边对齐（CSS `100% auto` / `50% 100%`）。
            //    FittedBox 先按宽度缩放，图片高度按原图比例自然落出来。
            FittedBox(
              fit: BoxFit.fitWidth,
              alignment: Alignment.bottomCenter,
              child: Image.asset(
                dark
                    ? 'assets/sangmo/mountain-night.jpg'
                    : 'assets/sangmo/mountain-day.jpg',
                key: const Key('sheet-sangmo-art'),
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
              ),
            ),
            // 2) 纸幕 + 3) 青光/月晕
            CustomPaint(painter: _SheetVeilPainter(dark: dark)),
            Material(
              type: MaterialType.transparency,
              child: SafeArea(top: false, child: child),
            ),
          ],
        ),
      ),
    );
  }
}

/// 中国风弹层的纸幕：`linear-gradient` 的 0/78/100 三段 + 两道 radial。
///
/// 为什么不用 [LinearGradient]：CSS 的渐变线过盒心，Flutter 的
/// `Alignment` 只认盒角方向，卡片一拉伸两端就对不上；这里直接按像素画。
class _SheetVeilPainter extends CustomPainter {
  const _SheetVeilPainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const paperLight = Color(0xFFF5F2EC);
    const paperDark = Color(0xFF1B1917);
    final paper = dark ? paperDark : paperLight;
    // 日间 `--sangmo-veil-55: rgba(245,242,236,.55)`；夜间墨 22%。
    final veil = dark ? const Color(0x38141211) : const Color(0x8CF5F2EC);
    final stops = dark
        ? const <double>[0, 0.70, 1]
        : const <double>[0, 0.78, 1];

    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(size.width / 2, 0),
          Offset(size.width / 2, size.height),
          <Color>[paper, paper, veil],
          stops,
        ),
    );

    // 夜间左上那团月晕先画（CSS 里它在最上面一层），再压底部青光。
    if (dark) {
      _ellipse(
        canvas,
        size,
        center: const Offset(0.84, -0.08),
        radii: const Size(0.96, 0.54),
        color: const Color(0x24E4D8C0), // rgba(228,216,192,.14)
        fadeTo: 0.62,
      );
    }
    _ellipse(
      canvas,
      size,
      center: const Offset(0.50, 1.14),
      radii: const Size(1.20, 0.64),
      color: dark ? const Color(0x2996A898) : const Color(0x33607668),
      fadeTo: 0.70,
    );
  }

  /// CSS `radial-gradient(<rx> <ry> at <x> <y>, c 0%, transparent <fade>)`：
  /// Flutter 的 radial 只画圆，先按 rx 建 shader，再把画布纵向压成椭圆。
  void _ellipse(
    Canvas canvas,
    Size size, {
    required Offset center,
    required Size radii,
    required Color color,
    required double fadeTo,
  }) {
    final c = Offset(size.width * center.dx, size.height * center.dy);
    final rx = size.width * radii.width;
    final ry = size.height * radii.height;
    if (rx <= 0 || ry <= 0) return;
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        c,
        rx,
        <Color>[color, color.withValues(alpha: 0)],
        <double>[0, fadeTo],
      );
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(1, ry / rx);
    canvas.translate(-c.dx, -c.dy);
    canvas.drawCircle(c, rx, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SheetVeilPainter oldDelegate) => dark != oldDelegate.dark;
}

/// 弹层里的面板：把「看不见」翻译成 `Panel.tickerEnabled = false`。
class _SheetPanel extends StatefulWidget {
  const _SheetPanel({required this.onClose});

  final VoidCallback onClose;

  @override
  State<_SheetPanel> createState() => _SheetPanelState();
}

class _SheetPanelState extends State<_SheetPanel> {
  Animation<double>? _routeAnimation;

  /// 新稿统计行右侧的「定位当前」也进弹层了（Web `.panel--sheet .panel__locate`）。
  /// 面板固定区与列表滚动区通过这颗轻量回调对接。
  final PanelLocateController _locateController = PanelLocateController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ModalRoute.of(context)?.animation;
    if (identical(next, _routeAnimation)) return;
    _routeAnimation?.removeStatusListener(_onStatusChanged);
    _routeAnimation = next;
    next?.addStatusListener(_onStatusChanged);
  }

  void _onStatusChanged(AnimationStatus _) {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onStatusChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 「被更上层路由挡住」Overlay 已经处理（entry 不可见时它自己关 TickerMode），
    // 这里补的是另一头：退场动画收完之后内容已经不在了，表就该停。
    final visible =
        _routeAnimation?.status != AnimationStatus.dismissed &&
        TickerMode.valuesOf(context).enabled;
    return Panel(
      // 新稿抬头右上角只有「重新获取」和「隐藏播放列表」，没有独立关闭叉：
      // 恢复上一版的 ✕ 收起（与 Web 的 `.panel__close` 同一条路径），
      // 点遮罩也能关。
      onClose: widget.onClose,
      locateController: _locateController,
      tickerEnabled: visible,
      // 电视：弹层开出来时第一行就带焦点描边，遥控器方向键才有起点；
      // 手机上保持 false（那里的初始焦点没人在意，第一行自动高亮反而突兀）。
      autofocusFirstRow: DeviceProfile.isTv,
      // 弹层自己画了 sheet 卡面（`_SheetCard`），面板只摆内容 —— 对应
      // `.panel--sheet { border:none; background:transparent; box-shadow:none }`
      // （app.css:1673-1685）。不剥的话会叠出「卡里套卡」两道边。
      flush: true,
    );
  }
}


