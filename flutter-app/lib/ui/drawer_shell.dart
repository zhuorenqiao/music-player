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
// ---- 2026-12-10 插画浅色（kids-light）----
//   · 外壳改成和暗色同一副贴边整高抽屉：去掉 20/12px 海、圆角和浮卡投影；
//   · 内部仍是插画浅色的一套：深墨字、白胶囊、玫粉开关、薄白菜单组；
//   · 玻璃罩 .56→.44 + 18px 磨砂，和暗色同一档透明度逻辑，只是换成白纸色；
//   · 抬头 16/14（手机 14）、菜单组与行 58 保持原有浅色排版。
//
// ---- 2026-12-10 插画深色（kids-dark）----
//   · 外壳保持原来的贴边整高抽屉：不浮起、不留海、不改抬头与菜单布局；
//   · 只换玻璃罩：36%→24% 夜空蓝 + 18px 磨砂 + 104% 饱和 + 106% 亮度，
//     对齐夜色播放列表的薄蓝磨砂；颗粒压到 18%。
//
// ---- 2026-12-10 全皮肤「插画玻璃」----
//   · 用户「不要有磨砂效果了，参考插画皮肤」：所有皮肤的抽屉统一成那层
//     干净玻璃的厚度 —— 亮色 56/44、深色 36/24，18px 模糊 + 104% 饱和
//     （深色 +106% 亮度）；
//   · 随后用户指出「每个皮肤要用自己匹配的色调」：厚度统一，罩色拆回皮肤
//     各自的玻璃 tint（见 theme/skin_glass.dart）；
//   · 不铺斜向磨砂膜、不铺颗粒；菜单卡 / 文字 / 描边仍各走自己的 token。
//
// ---- 对译的 CSS 事实（app.css:3526 起）----
//   · `.drawer__panel`：`width: min(<档位>px, <档位>vw)`、`height: 100%`、`margin: 0`、
//     `border-left: 1px solid var(--border-strong)`、`border-radius: 0`、
//     `box-shadow: -32px 0 64px -40px rgba(0,0,0,.72)`（只有向左的投影；
//     2026-12-10 用户「上面和左边有一条线看着别扭」后，左缘边线和两条内高光都撤了）；
//     背景（2026-12-10 起厚度统一、罩色按皮肤取）：
//       `linear-gradient(180deg, --drawer-glass-tint-a 56% / -b 44%
//        （深色 36% / 24%）)`；
//     `backdrop-filter: blur(18px) saturate(104%)`（深色再加 brightness(106%)）
//     把背后的页面糊成一片薄雾，而不是一块实色板。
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
import '../theme/skin_glass.dart';
import 'glass_frost.dart';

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

/// 右侧抽屉的统一路由：遮罩**铺满整个视口**（含抽屉底下），与 Web
/// `.drawer__scrim`（`inset: 0`）同一条几何。
///
/// ---- 2026-12-11 修（用户「其它皮肤下面的更多这 2 个区块没有透明，是纯色的」）----
/// 上一版把遮罩收在抽屉左缘之外，理由是「Chrome 的 backdrop-filter 采样不到
/// 遮罩」。这一轮用 1200×900、四套皮肤逐点实测推翻了这个结论：
///   · 页面像素两端一致（sangmo-light 都在 (242,239,233)，Δ≤1）；
///   · 但抽屉面板差 6~37 级：Web 面板比页面**暗**（242 → 205），Flutter 面板
///     几乎等于页面（242 → 242）。
/// 页面 → 遮罩 → 玻璃这条链路算一遍：`rgba(28,26,23,.34)` 把 242 压到 169，
/// 再叠 56% 宣纸 → 215，正是 Web 实测的 205~215。也就是说 Chrome 的
/// `backdrop-filter` **是**把 `.drawer__scrim` 一起采进去的，遮罩本该在玻璃
/// 底下；Flutter 少了这一层，玻璃就只剩一层发白的薄纱 —— 浅色皮肤下整块面板
/// 变成一块近白的实色板，菜卡也就跟着「纯色」了。
///
/// 所以遮罩回到铺满视口（不再让右缘跟着抽屉走）。滑入 / 收起的 240ms 与
/// `easeOutCubic` 不变，淡入淡出跟着同一条曲线。
Future<T?> showDrawerRoute<T>(
  BuildContext context, {
  required Widget drawer,
  required double baseWidth,
  required double viewportFraction,
  required String barrierLabel,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    // 遮罩自己画（见上），路由这一层留透明；可点关闭仍由 ModalBarrier 负责。
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (context, animation, secondaryAnimation) => _DrawerRouteBody(
      animation: animation,
      scrim: scrimColor(context.tokens),
      baseWidth: baseWidth,
      viewportFraction: viewportFraction,
      child: drawer,
    ),
  );
}

/// 抽屉 + 遮罩的排版：遮罩只占 `[0, 屏宽 - 抽屉当前宽度]`，抽屉整体从右缘滑入。
///
/// 用 [FractionalTranslation] 而不是按面板宽度算位移：面板宽度是
/// `min(baseWidth, vw * viewportFraction)`，由 [DrawerPanel] 自己算；这里按同一
/// 公式先得到宽度，只用于遮罩的右缘，位移仍取「自身宽度的 (1-t)」，两者天然对齐。
class _DrawerRouteBody extends StatefulWidget {
  const _DrawerRouteBody({
    required this.animation,
    required this.scrim,
    required this.baseWidth,
    required this.viewportFraction,
    required this.child,
  });

  final Animation<double> animation;
  final Color scrim;
  final double baseWidth;
  final double viewportFraction;
  final Widget child;

  @override
  State<_DrawerRouteBody> createState() => _DrawerRouteBodyState();
}

class _DrawerRouteBodyState extends State<_DrawerRouteBody> {
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: widget.animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curved,
      builder: (context, child) {
        final t = _curved.value.clamp(0.0, 1.0);
        return Stack(
          children: [
            // 遮罩铺满视口（`.drawer__scrim { inset: 0 }`）：它必须在玻璃
            // **底下**，玻璃才有「页面被压暗一层再透过薄纱」的那份厚度。
            Positioned.fill(
              child: IgnorePointer(
                child: Opacity(
                  opacity: t,
                  child: ColoredBox(
                    key: const Key('drawer-scrim'),
                    color: widget.scrim,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerRight,
                child: FractionalTranslation(
                  translation: Offset(1 - t, 0),
                  child: child,
                ),
              ),
            ),
          ],
        );
      },
      child: widget.child,
    );
  }
}

/// 插画夜色抽屉上那层斜向薄光（`skin-kids.css` 3.1g 的 155° 反光）。
///
/// 只有夜色插画铺：日间纸卡与经典 / 中国风在 Web 上都没有这层
/// （日间纸卡是另一套 0.56→0.44 的白玻璃，靠亮色本身就够）。
bool _kidsDarkGlassSheen(AppTokens tokens) => tokens.name == 'kids-dark';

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

/// 菜单卡面（`.menu-group { background: … }`）。
///
/// 2026-12-11：用户「中国风、经典皮肤的两个区块仍然不是和插画皮肤那样透明的」。
/// 插画浅色早就是 40% 白纸片；经典 / 中国风还读 `--surface-2`（浅色纯白、
/// 中国风夜色 #232120），落在玻璃上是不透光的板。现在拉齐到同一档：
/// 浅色一律 40% 白（和插画浅色同值），中国风夜色 45% 墨（仍是深色卡，
/// 但让玻璃里的暖褐透上来）。对应 CSS 里 `[data-mode="light"] .menu-group`
/// 与 `[data-skin="sangmo"][data-mode="dark"] .menu-group` 两条。
///
/// 独插画夜色不走这条：它是 11% 提亮面，经典夜色是 7.5~8.5% 提亮面，
/// 本来就是半透明，继续读 `--surface-2`。
Color menuCardColor(AppTokens tokens) {
  if (tokens.brightness == Brightness.light) {
    // 插画浅色与经典 / 中国风浅色同一档：40% 白（`rgba(255,255,255,.4)`）。
    return const Color(0x66FFFFFF);
  }
  if (tokens.name == 'sangmo-dark') {
    return const Color(0x73232120);
  }
  return tokens.surface2;
}

/// 只保留面板**左缘以外**的那半圈投影：CSS `box-shadow` 不画在元素自身的
/// 边框盒内，抽屉的玻璃是半透明的，必须把盒内那部分裁掉，否则阴影会从玻璃
/// 底下透出来、把面板中段压灰。
class _LeftOfPanelClipper extends CustomClipper<Path> {
  const _LeftOfPanelClipper();

  @override
  Path getClip(Size size) => Path()
    // 往左上 / 左下各放大一大截：投影的模糊圈本来就会溢出盒外，
    // 这里只按 x < 0 切一刀，上下都不设限。
    ..addRect(Rect.fromLTRB(-size.width * 4, -size.height, 0, size.height * 2));

  @override
  bool shouldReclip(_LeftOfPanelClipper oldClipper) => false;
}

/// 抽屉外壳：底色 + 主题色晕 + 左侧 1px 描边 + 向左投影，内含抬头与内容。
///
/// 尺寸规则与 CSS 同一套：宽度 `min([baseWidth], [viewportFraction] * 视口宽)`，
/// 高度铺满；内容超出时正文自己滚，面板不撑破屏幕。
///
/// 宿主必须把它放在屏幕右缘（`Align(alignment: Alignment.centerRight)`）。
/// 普通皮肤面板自身不留外边距（上/下/右贴屏幕边）；插画浅色皮肤由本 widget
/// 内部留 20px（桌面）/ 12px（手机）海，滑出动画按外层宽度整体带走。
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
    final shouldClose =
        _dx >= kDrawerCloseDistance || velocity >= kDrawerCloseVelocity;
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
    // 插画浅色（2026-12-10）：外壳和暗色一样回到贴边整高抽屉；内部仍保留
    // 深墨字、白胶囊、玫粉开关与薄白菜单组，不再浮起 / 留海 / 圆角。
    final paper = tokens.name == 'kids-light';
    // 2026-12-10：厚度沿用插画那层干净玻璃（亮 56/44、暗 36/24，18px
    // 模糊 + 104% 饱和，深色再 106% 亮度），不铺磨砂膜、不铺颗粒；
    // 但玻璃罩色按皮肤各取 —— 经典读自身 accent 的青瓷、插画走暖白 /
    // 夜空蓝、中国风走宣纸 / 暖墨（theme/skin_glass.dart）。
    // 菜单卡、文字与描边仍各走自己的 token，皮肤身份留在内容里。
    final isDark = tokens.brightness == Brightness.dark;
    final glass = drawerGlassTintFor(tokens);
    final cardHeight = double.infinity;
    const blurSigma = 18.0;

    // `box-shadow: -32px 0 64px -40px rgba(12,44,66,.44)`
    // 亮色三套皮肤都走这条更轻的冷调投影；深色仍是原来的纯黑。
    //
    // 2026-12-10 修「抽屉中间发暗」的第二处：CSS 的 box-shadow 只画在
    // **边框盒之外**，Flutter 的 `BoxDecoration.boxShadow` 却是整圈画在背景
    // 底下 —— 抽屉是半透明玻璃，那圈阴影就从玻璃里透出来：实测同一张插画、
    // 同一个 1912 视口，玻璃采样到的「底色」在 x=1750 只有 (112,132,148)，
    // 而背面的页面是 (191,200,210)，面板中段因此整块发灰。
    // 现在阴影单独画一层，用 [_LeftOfPanelClipper] 裁到面板左缘之外，
    // 与 CSS 同一条规则。
    final shadows = !isDark
        ? const [
            BoxShadow(
              color: Color(0x700C2C42),
              offset: Offset(-32, 0),
              blurRadius: 64,
              spreadRadius: -40,
            ),
          ]
        : const [
            BoxShadow(
              color: Color(0xB8000000),
              offset: Offset(-32, 0),
              blurRadius: 64,
              spreadRadius: -40,
            ),
          ];

    final panel = AnimatedContainer(
      key: isDark
          ? const Key('dark-glass-drawer')
          : const Key('light-glass-drawer'),
      duration: _dragging ? Duration.zero : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      transform: Matrix4.translationValues(_dx, 0, 0),
      width: width,
      height: cardHeight,
      // 2026-12-10 用户「上面和左边有一条线看着别扭」：不再画左缘 1px
      // 边线与顶缘 / 左缘两条内高光；抽屉只靠玻璃色差和向左的投影分开。
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 投影层：与面板同框，但只留下左缘以外的那半圈。
          Positioned.fill(
            child: IgnorePointer(
              child: ClipPath(
                clipper: const _LeftOfPanelClipper(),
                child: DecoratedBox(
                  decoration: BoxDecoration(boxShadow: shadows),
                ),
              ),
            ),
          ),
          ClipRRect(
            borderRadius: BorderRadius.zero,
            // 2026-12-10 全皮肤薄玻璃（对齐 Web `.drawer__panel`）：背后 18px
            // 2026-12-10 用户「不要有磨砂效果了，参考插画皮肤」：全皮肤共用
            // 插画那一层干净玻璃 —— 亮色 #fff 56%→#fcfcfc 44%，深色
            // #265cb4 36%→#143778 24%；18px 模糊、104% 饱和，深色 +106% 亮度。
            // 不铺磨砂膜；颗粒只在夜色插画铺 18%（见 `_DrawerGrain`），
            // 其余皮肤不铺，只留这条薄玻璃与左缘 / 顶缘两道反光。
            child: BackdropFilter(
              filter: ui.ImageFilter.compose(
                outer: isDark
                    ? ui.ColorFilter.matrix(
                        saturateBrightnessMatrix(1.04, 1.06),
                      )
                    : ui.ColorFilter.saturation(1.04),
                inner: ui.ImageFilter.blur(
                  sigmaX: blurSigma,
                  sigmaY: blurSigma,
                ),
              ),
              child: DecoratedBox(
                // `linear-gradient(180deg,
                //   color-mix(in srgb, --drawer-glass-tint-a 56/36%, transparent),
                //   color-mix(in srgb, --drawer-glass-tint-b 44/24%, transparent))`
                //
                // 插画夜色（2026-12-11）：Web 的 `[data-mode="dark"] .drawer__panel`
                // 在这条玻璃之上还压了一层 155°，rgba(255,255,255,.05) →
                // .012（58%）→ 透明（78%）的斜向薄光（见 skin-kids.css 3.1g）。
                // Flutter 之前整层没铺，夜色抽屉上下都暗 7~9 级（实测剖面
                // y=6 Δ-9、y=486 Δ-4、y=786 Δ-1，正是这条渐变逐段衰减的形状）。
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[glass.top, glass.bottom],
                  ),
                ),
                child: DecoratedBox(
                  // 2026-12-11：这层薄光必须盖在罩色**之上**。CSS 的
                  // `background: A, B` 是「A 在最上层」，而 Flutter 嵌套
                  // `DecoratedBox` 是先画外层再画内层 —— 上一版把薄光放在外层，
                  // 等于被 36%→24% 的罩色盖住打了折（实测只兑现了约六成），
                  // 夜色插画因此还差 3 级。现在换成罩色在外、薄光在内。
                  decoration: BoxDecoration(
                    gradient: _kidsDarkGlassSheen(tokens)
                        ? const LinearGradient(
                            // CSS 155deg：方向向量 (sin155°, -cos155°) ≈ (.42, .91)
                            begin: Alignment(-0.4226, -0.9063),
                            end: Alignment(0.4226, 0.9063),
                            colors: <Color>[
                              Color(0x0DFFFFFF),
                              Color(0x03FFFFFF),
                              Color(0x00FFFFFF),
                            ],
                            stops: <double>[0, 0.58, 0.78],
                          )
                        : null,
                  ),
                  child: Stack(
                    children: [
                      // 2026-12-11：夜色插画把 Web 那层磨砂颗粒补回来
                      // （`.drawer__panel::before`，`--drawer-grain-alpha: .18`）。
                      // 2026-12-10 用户「不要有磨砂效果了」时整层撤掉，全皮肤
                      // 归零；但 skin-kids.css 给夜色插画单独留了 0.18，漏掉这层
                      // 就是面板整块比 Web 暗 3 级。其余皮肤仍为 0，不铺。
                      Positioned.fill(child: _DrawerGrain(tokens: tokens)),
                      // 2026-12-10：磨砂膜 / 左缘与顶缘两条内高光全部撤掉，
                      // 只留玻璃罩本身；边界交给玻璃色差与向左的投影。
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
                                  // `.drawer__body { padding: 0 16px 16px }`；小屏 14。
                                  padding: paper
                                      ? EdgeInsets.fromLTRB(
                                          screen.width >= 900 ? 16 : 14,
                                          0,
                                          screen.width >= 900 ? 16 : 14,
                                          screen.width >= 900 ? 16 : 14,
                                        )
                                      : const EdgeInsets.fromLTRB(
                                          14,
                                          8,
                                          14,
                                          26,
                                        ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (
                                        var i = 0;
                                        i < widget.children.length;
                                        i++
                                      ) ...[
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
        ],
      ),
    );

    // 浮动纸卡：右/上/下留海，`SlideTransition` 按外层宽度滑出，
    // 卡片右缘与屏幕之间那段 20px 也会一起走干净。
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
        child: Padding(padding: EdgeInsets.zero, child: panel),
      ),
    );
  }
}

/// 磨砂颗粒层（Web `.drawer__panel::before`）。
///
/// 同一份 `assets/frost-grain-384.png`（与 React `src/assets/frost-grain-384.png`
/// 是同一个文件），CSS 是 `background-size: 128px` 平铺 + `opacity: var(--drawer-grain-alpha)`。
/// 该变量全皮肤都是 0（2026-12-10 用户「不要有磨砂效果了」），只有
/// `:root[data-skin="kids"][data-mode="dark"]` 单独给了 0.18 —— 所以这层只给
/// `kids-dark` 画，其余皮肤返回空盒子。
///
/// 平铺尺寸：图片本身 384px，`DecorationImage.scale` 是「原图像素 ÷ scale = 逻辑
/// 像素」，384 / 3 = 128，正好对上 CSS 的 128px；DPR≠1 时和 CSS 一样按逻辑像素
/// 放大，物理像素上更细。
class _DrawerGrain extends StatelessWidget {
  const _DrawerGrain({required this.tokens});

  final AppTokens tokens;

  @override
  Widget build(BuildContext context) {
    if (tokens.name != 'kids-dark') return const SizedBox.shrink();
    return IgnorePointer(
      child: Opacity(
        // `--drawer-grain-alpha: 0.18`
        opacity: 0.18,
        child: const DecoratedBox(
          decoration: BoxDecoration(
            image: DecorationImage(
              image: AssetImage('assets/frost/frost-grain-384.png'),
              scale: 3,
              repeat: ImageRepeat.repeat,
              alignment: Alignment.topLeft,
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
    final paper = tokens.name == 'kids-light';
    final wide = MediaQuery.sizeOf(context).width >= 900;
    // 浅色抽屉已改回贴边整高：内边距与 Web `16/14` 同档，不再补浮卡边框。
    final inset = paper ? (wide ? 16.0 : 14.0) : 18.0;
    return Padding(
      padding: paper
          ? EdgeInsets.fromLTRB(inset, wide ? 16 : 14, inset, wide ? 10 : 9)
          : const EdgeInsets.fromLTRB(18, 26, 18, 12),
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
                          fontSize: paper ? 17 : 19,
                          fontWeight: FontWeight.w600,
                          letterSpacing: paper ? 0.17 : 0.19,
                          color: tokens.text,
                        ),
                      ),
                    ),
                  ],
                ),
                if (hint != null)
                  Padding(
                    // `margin: 6px 0 0`（纸卡 5px）
                    padding: EdgeInsets.only(top: paper ? 5 : 6),
                    child: Text(
                      hint!,
                      style: TextStyle(
                        fontSize: paper ? 11.5 : 12.5,
                        color: tokens.textFaint,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(width: paper ? 10 : 12),
          Semantics(
            button: true,
            label: closeLabel,
            excludeSemantics: true,
            onTap: onClose,
            child: InkWell(
              onTap: onClose,
              customBorder: const CircleBorder(),
              overlayColor: WidgetStatePropertyAll<Color>(
                paper ? const Color(0x24EF5A7C) : tokens.accentSoft,
              ),
              child: Container(
                width: paper ? 30 : 32,
                height: paper ? 30 : 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: paper ? const Color(0xE0FFFFFF) : tokens.tint1,
                  border: Border.all(
                    color: paper ? const Color(0x2216324F) : tokens.border,
                  ),
                ),
                child: Icon(
                  Icons.close,
                  size: paper ? 15 : 16,
                  color: paper ? const Color(0xB816324F) : tokens.textDim,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
