// lib/ui/header.dart
//
// 顶栏：只有右侧那一排入口（模式切换 / 助眠 / 电台 / 更多）。
//
//   - 宽 ≥900：一排 36px 高的文字胶囊（图标 + 文字），浮在播放卡右上角 ——
//     `HomeLayout` 把整条顶栏 `Positioned(top: 12, right: 10)` 叠在卡上
//     （对译 app.css「11.5 桌面铺满」）。左侧品牌（logo + 「流光音乐」）2026-11-30
//     起两种尺寸都不再出现：桌面卡片铺满窗口后，左上角就是播放列表本身，
//     没有一行「品牌栏」了。
//   - 宽 <900（`!isDesktop`，与 `@media (max-width: 899px)` 同档）：
//     按钮只留图标、并且**不再有按钮的「地」**（无底色 / 无描边 / 无圆角），
//     看上去就是一枚浮在卡片右上角的 ⋯；「模式切换」整个不渲染 —— 点封面板 /
//     曲目区就能进歌词页，歌词页点空白处就能退回来，这颗按钮在小屏是重复的。
//     顶栏只剩「助眠」/「电台」/「更多」。这一组按钮同样由 [HomeLayout] 浮到
//     播放卡右上角，简约 / 沉浸两种模式同一个位置。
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
    final size = MediaQuery.sizeOf(context);
    // 窄屏：按钮只留图标并收到 32px（app.css 的 `@media (max-width: 899px)`
    // 里那两条 `.btn__text { display: none }` / `.app__actions .btn { width: 32px;
    // min-height: 32px }`）。
    // 小横屏即使宽 ≥900 也只留图标：封面右上角那一条要轻（React
    // `.app--landscape .app__actions .btn` 同一套规格）。
    final narrow = !isDesktop(size.width) || isHandsetLandscape(
      size.width,
      size.height,
    );
    // 模式切换：窄屏整个不渲染（简约模式点曲目区进歌词页、歌词页点空白处退出，
    // 这颗按钮在小屏是重复的；app.css 的 `@media (max-width: 899px)` 里
    // `.app__mode { display: none }`）。
    final showMode = onSwitchView != null && !narrow;
    // 电台入口：桌面与「更多」并排；窄屏仍是图标一枚（见 [_RadioChip]）。
    final openRadio = onOpenRadio;
    // 休眠入口：排在电台**左侧**（用户明确的位置），见 [_SleepChip]。
    final openSleep = onOpenSleep;

    // 左侧品牌（logo + 「流光音乐」）两种尺寸都不再渲染：桌面卡片铺满窗口后
    // 左上角就是播放列表，窄屏原本就让位给卡片（app.css 小屏档 `.brand` 隐藏、
    // 桌面铺满档「11.5」把同一条规则搬到桌面）。这一排无论宽窄都只剩按钮，
    // 而且整条顶栏是 `HomeLayout` 里浮在卡片右上角的那一条。
    final children = <Widget>[];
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

    // 整条顶栏只装按钮：宽度收成按钮自身的大小（`MainAxisSize.min`），
    // 由外层 `Positioned(top: 12, right: 10)` 贴到卡片右上角 —— 不能再撑满
    // 整行，否则它会横着压住曲目区。
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end,
      children: children,
    );
  }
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
