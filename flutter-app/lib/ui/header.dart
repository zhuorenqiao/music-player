// lib/ui/header.dart
//
// 顶栏：左侧品牌区，右侧「模式切换」+「电台」+「更多」。
//
//   - 宽 <900（`!isDesktop`，与 `@media (max-width: 899px)` 同档）：
//     品牌整块不渲染（页面已铺满，品牌让位给卡片），按钮只留图标、
//     并且**不再有按钮的「地」**（无底色 / 无描边 / 无圆角），看上去就是一枚
//     浮在卡片右上角的 ⋯；「模式切换」整个不渲染 —— 点封面板 / 曲目区就能进歌词页，
//     歌词页点空白处就能退回来，这颗按钮在小屏是重复的。顶栏只剩「电台」与「更多」。
//     这一组按钮由 [HomeLayout] 浮到播放卡右上角，简约 / 沉浸两种模式同一个位置。
//   - 宽 ≥900：品牌 40×40 logo + 中文标题 + 英文副标题；按钮是
//     三点图标 + 文字胶囊（36px 高、999 圆角）。
//
// 按钮的视觉文案与读屏名都是「更多」（React `LibraryMenu.tsx:65` 的
// `btn__text` 与 `aria-label="更多"` 同名）—— 从前 Flutter 侧写的是「菜单」
// 而读屏叫「更多」，与原版差一截，一并对齐。语义里只留这一套名字，
// 否则读屏会念两遍。
//
// 「更多」按钮与抽屉住在 `more_menu.dart`（电台页页头也用它，两处同一颗）。
// 三个动作回调由调用方注入，`HomePage` 接 `core/file_picking.dart`。
//
// T31 起「更多」左侧多一颗「电台」：进电台页的入口。它**不带色**——与左边的
// 「助眠」、右边的「更多」共用同一套素壳（surface + border），icons 也用同一枚
// 中性 token，顶栏是一排并列的入口，谁都不单独亮一块（从前这颗是 accent 描边 +
// 淡渐变底，暗色顶栏里看着像被选中，用户反馈「样式不统一」）。窄屏收成 32×32 图标。
// 这颗不落外发光、也不挂「在播」点 —— 顶栏是平的一排。
//
// T32 起「电台」左侧再多一颗「休眠」：进休眠页的入口。壳同样是素色
// （surface + border），月亮在所有尺寸下与「更多」同用中性 token；窄屏同样收成 32×32。
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../core/breakpoints.dart';
import '../theme/app_tokens.dart';
import 'glass_frost.dart' show cssLinearGradientPoints;
import 'more_menu.dart';
import 'sleep_moon.dart';

class AppHeader extends StatelessWidget {
  const AppHeader({
    required this.onAddFiles,
    required this.onAddFolder,
    required this.onClearPlaylist,
    this.onOpenRadio,
    this.onOpenSleep,
    this.onSwitchView,
    this.immersive = false,
    this.showFolderImport = !kIsWeb,
    super.key,
  });

  final Future<void> Function() onAddFiles;
  final Future<void> Function() onAddFolder;
  final Future<void> Function() onClearPlaylist;

  /// 是否提供「选择整个文件夹」入口。Web 恒为 false：浏览器没有目录选择，
  /// 菜单里不留一颗点了没反应的死钮（见 `drawer_menu.dart` 文件头）。
  final bool showFolderImport;

  /// 「电台」入口：切到电台页。null 时不渲染（纯展示 / 旧调用点保持原样）。
  final VoidCallback? onOpenRadio;

  /// 「休眠」入口：切到休眠页。null 时不渲染（纯展示 / 旧调用点保持原样）。
  final VoidCallback? onOpenSleep;

  /// 顶部「模式切换」按钮（React `App.tsx:220-229` 的 `.app__mode`）：
  /// 在封面页 / 完整歌词页之间切。null 时不渲染（纯展示 / 旧调用点保持原样）。
  final VoidCallback? onSwitchView;

  /// 当前是否处于沉浸（歌词页）模式，决定按钮图标与读屏名。
  final bool immersive;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final width = MediaQuery.sizeOf(context).width;
    // 窄屏：没有品牌、按钮只留图标并收到 32px（app.css 的 `@media (max-width: 899px)`
    // 里那三条 `.brand { display: none }` / `.btn__text { display: none }` /
    // `.app__actions .btn { width: 32px; min-height: 32px }`）。
    final narrow = !isDesktop(width);
    // 极窄（<480）才隐藏副标题 —— 品牌现在只在桌面出现，这条留给未来复用。
    final compact = isUltraCompact(width);
    // 模式切换：窄屏整个不渲染（简约模式点曲目区进歌词页、歌词页点空白处退出，
    // 这颗按钮在小屏是重复的；app.css 的 `@media (max-width: 899px)` 里
    // `.app__mode { display: none }`）。
    final showMode = onSwitchView != null && !narrow;
    // 电台入口：桌面与「更多」并排；窄屏仍是图标一枚（见 [_RadioChip]）。
    final openRadio = onOpenRadio;
    // 休眠入口：排在电台**左侧**（用户明确的位置），见 [_SleepChip]。
    final openSleep = onOpenSleep;

    final children = <Widget>[];
    if (!narrow) {
      children
        ..add(Expanded(child: _Brand(compact: compact)))
        ..add(const SizedBox(width: 8));
    }
    if (showMode) {
      final switchView = onSwitchView!;
      children
        ..add(
          Semantics(
            key: const Key('view-mode-button'),
            button: true,
            label: immersive ? '切换到简约模式（封面页）' : '切换到沉浸模式（歌词页）',
            excludeSemantics: true,
            onTap: switchView,
            child: InkWell(
              onTap: switchView,
              borderRadius: BorderRadius.circular(999),
              overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
              child: _ViewModeChip(iconOnly: narrow, immersive: immersive),
            ),
          ),
        )
        ..add(const SizedBox(width: 8));
    }
    if (openSleep != null) {
      children
        ..add(
          Semantics(
            button: true,
            label: '助眠',
            excludeSemantics: true,
            onTap: openSleep,
            child: InkWell(
              key: const Key('sleep-button'),
              onTap: openSleep,
              borderRadius: BorderRadius.circular(999),
              overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
              child: _SleepChip(iconOnly: narrow),
            ),
          ),
        )
        ..add(const SizedBox(width: 8));
    }
    if (openRadio != null) {
      children
        ..add(
          Semantics(
            button: true,
            label: '电台',
            excludeSemantics: true,
            onTap: openRadio,
            child: InkWell(
              key: const Key('radio-button'),
              onTap: openRadio,
              borderRadius: BorderRadius.circular(999),
              overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
              child: _RadioChip(iconOnly: narrow),
            ),
          ),
        )
        ..add(const SizedBox(width: 8));
    }
    children.add(
      MoreMenu(
        onAddFiles: onAddFiles,
        onAddFolder: onAddFolder,
        onClearPlaylist: onClearPlaylist,
        // 音乐页的定时器入口只在「更多」里（控制条那排 2026-11-29 起只剩两颗）。
        showSleepTimer: true,
        showFolderImport: showFolderImport,
        iconOnly: narrow,
      ),
    );

    return Row(
      mainAxisAlignment: narrow
          ? MainAxisAlignment.end
          : MainAxisAlignment.start,
      children: children,
    );
  }
}

/// 品牌区：40×40 圆角 logo + 中文标题（窄屏时不带英文副标题）。
class _Brand extends StatelessWidget {
  const _Brand({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      children: [
        _BrandLogo(tokens: tokens),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '流光音乐',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                  color: tokens.text,
                ),
              ),
              if (!compact)
                Text(
                  'LIGHT MUSIC PLAYER',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.7,
                    color: tokens.textFaint,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// `.brand__logo`（app.css:608-619）：40×40、13 圆角、`accent-line` 描边、
/// `linear-gradient(150deg, accent/.24, accent/.04)` + `0 0 26px -10px accent/.75`
/// 的外发光。
///
/// 里面的波形是 React `App.tsx` 品牌区那颗 `<svg viewBox="0 0 24 24">` 的
/// 五根竖线（`M4 10v4M8 6v12M12 3v18M16 7v10M20 10v4`，描边 1.8、圆端）。
/// 从前这里用的是 18px 的 `Icons.graphic_eq`：墨迹只有 14×16，而 React 那颗
/// 按 40 的盒子铺满是 28×34 —— 用户 2026-11-28 截图里「logo 里面的内容比 React
/// 小」就是这颗图标的缩放差，盒子本身两边都是 40×40。
class _BrandLogo extends StatelessWidget {
  const _BrandLogo({required this.tokens});

  final AppTokens tokens;

  /// `.brand__logo { width: 40px; height: 40px }`。
  static const double size = 40;

  @override
  Widget build(BuildContext context) {
    // CSS 的渐变线端点按「盒子在该方向上的投影」算，落在盒外；Flutter 的
    // Alignment 允许超出 ±1 并线性外推，换算过去就是逐像素同一个渐变。
    final axis = cssLinearGradientPoints(const Size(size, size), 150);
    Alignment align(Offset p) =>
        Alignment(p.dx / (size / 2) - 1, p.dy / (size / 2) - 1);
    return SizedBox(
      key: const Key('brand-logo'),
      width: size,
      height: size,
      child: Stack(
        // 发光要溢出这 40 的盒子，Stack 默认会裁掉。
        clipBehavior: Clip.none,
        children: [
          // 外发光单独一层：CSS 的 box-shadow 只画在 border-box **之外**，
          // 而 Flutter 的 BoxShadow 是压在背景下面的 —— 这块的渐变是
          // `accent/.24` 半透明的，阴影会从里面透出来把块内也染绿。这里按
          // CSS 的口径手动裁到圆角外再模糊。
          Positioned.fill(
            child: CustomPaint(
              painter: _BrandGlowPainter(color: tokens.accent),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                gradient: LinearGradient(
                  begin: align(axis.start),
                  end: align(axis.end),
                  colors: [
                    tokens.accent.withValues(alpha: 0.24),
                    tokens.accent.withValues(alpha: 0.04),
                  ],
                ),
              ),
              // svg 铺满整颗 40（不是 38）。
              child: Center(
                child: CustomPaint(
                  size: const Size(size, size),
                  painter: _BrandWavePainter(color: tokens.accent),
                ),
              ),
            ),
          ),
          // 描边压在渐变与波形之上，画在盒子内侧 1px（与 CSS 的 border 同口径）。
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: tokens.accentLine),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// `.brand__logo` 的外发光：`box-shadow: 0 0 26px -10px rgb(accent / 0.75)`。
///
/// CSS 的模糊半径 26 → 高斯 σ = 13；`-10px` 的 spread 把形状四周各收 10
/// （圆角 13 同步收到 3）。外阴影只落在 border-box 之外，所以先用
/// evenOdd 裁掉圆角内的部分再画。
class _BrandGlowPainter extends CustomPainter {
  const _BrandGlowPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(13));
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(48))
      ..addRRect(rrect);
    canvas.save();
    canvas.clipPath(outside);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(10), const Radius.circular(3)),
      Paint()
        ..color = color.withValues(alpha: 0.75)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 13),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BrandGlowPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 品牌波形：viewBox 24×24 的五根竖线，按盒子尺寸等比放大。
class _BrandWavePainter extends CustomPainter {
  const _BrandWavePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * s
      ..strokeCap = StrokeCap.round;
    for (final (x, y0, y1) in const [
      (4.0, 10.0, 14.0),
      (8.0, 6.0, 18.0),
      (12.0, 3.0, 21.0),
      (16.0, 7.0, 17.0),
      (20.0, 10.0, 14.0),
    ]) {
      canvas.drawLine(Offset(x * s, y0 * s), Offset(x * s, y1 * s), stroke);
    }
  }

  @override
  bool shouldRepaint(_BrandWavePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 模式切换按钮：桌面与菜单同档（36px 高、12.5px 字、16px 图标、999 圆角）；
/// 窄屏 `.btn__text` 隐藏、按钮收成 32×32、图标 15px
/// （app.css 的 `@media (max-width: 899px)`：`.app__actions .btn { width:32px;
/// min-height:32px }` + `.app__actions .btn .icon { width:15px }`）。
///
/// 图标是**描边**风格的两颗自定义图标（React `DiscIcon` / `LyricsIcon`），
/// 不是 Material 的 `Icons.album` / `Icons.queue_music` —— 后者是实心的，
/// 与原版的 1.7~1.8 描边观感差得很远。
class _ViewModeChip extends StatelessWidget {
  const _ViewModeChip({required this.iconOnly, required this.immersive});

  /// 窄屏档：只留图标、32px 方块；桌面档：图标 + 文字胶囊。
  final bool iconOnly;
  final bool immersive;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // 暗色主题右上角图标与文字统一纯白；浅色仍用主文本色。
    final ink = tokens.brightness == Brightness.dark
        ? Colors.white
        : tokens.text;
    final iconSize = iconOnly ? 15.0 : 16.0;
    return Container(
      height: iconOnly ? 32 : 36,
      width: iconOnly ? 32 : null,
      padding: iconOnly
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tokens.border),
        color: tokens.surface,
      ),
      alignment: Alignment.center,
      child: iconOnly
          ? _ModeIcon(immersive: immersive, size: iconSize, color: ink)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ModeIcon(immersive: immersive, size: iconSize, color: ink),
                const SizedBox(width: 6),
                Text(
                  immersive ? '简约模式' : '沉浸模式',
                  style: TextStyle(fontSize: 12.5, color: ink),
                ),
              ],
            ),
    );
  }
}

/// 模式切换图标：沉浸态是歌词行+音符（`LyricsIcon`），简约态是唱片（`DiscIcon`）。
///
/// 两颗都按 React 的 SVG 规格用 CustomPaint 画：
///   * DiscIcon：circle(12,12,r=8.5) 描边 1.7 + 中心实心点 r=2.4；
///   * LyricsIcon：三条歌词横线 + 一个双音符（stem + 两个 r=2 的圆），
///     描边 1.8、圆端。
class _ModeIcon extends StatelessWidget {
  const _ModeIcon({
    required this.immersive,
    required this.size,
    required this.color,
  });

  final bool immersive;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ModeIconPainter(immersive: immersive, color: color),
        size: Size.square(size),
      ),
    );
  }
}

class _ModeIconPainter extends CustomPainter {
  const _ModeIconPainter({required this.immersive, required this.color});

  final bool immersive;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = (immersive ? 1.8 : 1.7) * s;
    final fill = Paint()..color = color;

    if (!immersive) {
      // DiscIcon：外圈 r=8.5 + 中心实心点 r=2.4。
      canvas.drawCircle(Offset(12 * s, 12 * s), 8.5 * s, stroke);
      canvas.drawCircle(Offset(12 * s, 12 * s), 2.4 * s, fill);
      return;
    }

    // LyricsIcon：左侧三条歌词横线。
    for (final (dy, len) in const [(7.0, 7.0), (11.5, 7.0), (16.0, 4.5)]) {
      canvas.drawLine(
        Offset(3.5 * s, dy * s),
        Offset((3.5 + len) * s, dy * s),
        stroke,
      );
    }
    // 右侧双音符：两根竖杆 + 两个圆。
    final path = Path()
      ..moveTo(15 * s, 16.5 * s)
      ..lineTo(15 * s, 6.2 * s)
      ..lineTo(19.5 * s, 5.1 * s)
      ..lineTo(19.5 * s, 14.7 * s);
    canvas.drawPath(path, stroke);
    canvas.drawCircle(Offset(13 * s, 16.8 * s), 2 * s, stroke);
    canvas.drawCircle(Offset(17.5 * s, 15.6 * s), 2 * s, stroke);
  }

  @override
  bool shouldRepaint(_ModeIconPainter oldDelegate) =>
      oldDelegate.immersive != immersive || oldDelegate.color != color;
}

/// 「休眠」入口胶囊。
///
/// 排在「电台」左侧：壳是素色（border + surface 的淡渐变），月亮与「更多」同用
/// 中性 token。窄屏与其它顶栏按钮同一套规则：只剩 32×32 图标、去掉「地」。
class _SleepChip extends StatelessWidget {
  const _SleepChip({required this.iconOnly});

  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // 暗色主题顶栏图标与文字统一纯白（窄屏只剩图标时也一样）。
    final ink = tokens.brightness == Brightness.dark
        ? Colors.white
        : tokens.text;
    final iconColor = ink;
    if (iconOnly) {
      return SizedBox(
        width: 32,
        height: 32,
        child: Center(child: SleepMoonIcon(size: 16, color: iconColor)),
      );
    }
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tokens.border),
        color: tokens.surface,
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SleepMoonIcon(size: 16, color: iconColor),
          const SizedBox(width: 6),
          Text(
            '助眠',
            style: TextStyle(fontSize: 12.5, letterSpacing: 0.6, color: ink),
          ),
        ],
      ),
    );
  }
}

/// 「电台」入口胶囊。
///
/// 与「模式切换 / 助眠 / 更多」共用同一套素壳（surface 底 + border 描边）：顶栏
/// 是一排并列的入口，身份只靠图标与文案，不靠底色 —— 从前这颗是 accent 描边 +
/// 淡渐变底，暗色顶栏里亮出一块、看着像被选中，用户反馈「与其它按钮不统一」。
/// 字与图标在所有尺寸下都不跟随主题色。窄屏（<900）与其它顶栏按钮同一套规则：
/// 只剩 32×32 图标、去掉「地」。不落外发光、不挂「在播」点，顶栏保持平的一排。
class _RadioChip extends StatelessWidget {
  const _RadioChip({required this.iconOnly});

  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // 暗色主题顶栏图标与文字统一纯白（窄屏只剩图标时也一样）。
    final ink = tokens.brightness == Brightness.dark
        ? Colors.white
        : tokens.text;
    final iconColor = ink;
    if (iconOnly) {
      return SizedBox(
        width: 32,
        height: 32,
        child: Center(child: _RadioIcon(size: 18, color: iconColor)),
      );
    }
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tokens.border),
        color: tokens.surface,
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RadioIcon(size: 16, color: iconColor),
          const SizedBox(width: 6),
          Text(
            '电台',
            style: TextStyle(
              fontSize: 12.5,
              letterSpacing: 0.6,
              // 暗色主题与顶栏图标一起纯白；浅色仍是中性主文本色。
              color: ink,
            ),
          ),
        ],
      ),
    );
  }
}

/// 电台图标：下方一颗实心点 + 上方三道同心弧（广播波）。
///
/// 规格：viewBox 24×24，圆心 (12, 17.2)，点 r=1.9，弧半径 4.6 / 7.2 / 9.8，
/// 每道都从 180° 扫到 360°（正上方那半圈），描边 1.6、圆端。
class _RadioIcon extends StatelessWidget {
  const _RadioIcon({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RadioIconPainter(color: color),
        size: Size.square(size),
      ),
    );
  }
}

class _RadioIconPainter extends CustomPainter {
  const _RadioIconPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final center = Offset(12 * s, 17.2 * s);
    canvas.drawCircle(center, 1.9 * s, Paint()..color = color);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6 * s;
    for (final radius in const [4.6, 7.2, 9.8]) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius * s),
        math.pi,
        math.pi,
        false,
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_RadioIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
