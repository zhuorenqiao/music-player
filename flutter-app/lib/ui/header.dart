// lib/ui/header.dart
//
// 顶栏：只有右侧那一排入口（全屏 / 助眠 / 电台 / 更多）。
//
//   - 宽 ≥900：一排 36px 高的文字胶囊（图标 + 文字），浮在播放卡右上角 ——
//     `HomeLayout` 把整条顶栏 `Positioned(top: 12, right: 10)` 叠在卡上
//     （对译 app.css「11.5 桌面铺满」）。左侧品牌（logo + 「流光音乐」）2026-11-30
//     起两种尺寸都不再出现：桌面卡片铺满窗口后，左上角就是播放列表本身，
//     没有一行「品牌栏」了。
//   - 宽 <900（`!isDesktop`，与 `@media (max-width: 899px)` 同档）：
//     按钮只留图标、并且**不再有按钮的「地」**（无底色 / 无描边 / 无圆角），
//     看上去就是一枚浮在卡片右上角的 ⋯；「全屏」整个不渲染。顶栏只剩
//     「助眠」/「电台」/「更多」。这一组按钮同样由 [HomeLayout] 浮到
//     播放卡右上角，简约 / 沉浸两种模式同一个位置。
//
// 2026-12-09：原来最左边那颗「模式切换（沉浸模式 / 简约模式）」整颗拿掉 ——
// 桌面点曲目区就能进歌词页、点正文留白 / Esc 就能退回来，那颗按钮是重复的。
// 位置换成「全屏 / 退出全屏」：只在大屏（≥1280）出现，点了把左侧播放列表
// 从右往左整块滑出去（React `body.is-fullscreen` + `App.tsx` 的
// `app__fullscreen`；动画在 `shell.dart` 的 `HomeLayout` 里）。小横屏只有一个
// 视图、没有左列可让位，这颗也不渲染。
//
// 按钮的视觉文案与读屏名都是「更多」（React `LibraryMenu.tsx` 的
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
    this.onToggleFullscreen,
    this.isFullscreen = false,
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

  /// 「全屏 / 退出全屏」入口（React `App.tsx` 的 `.app__fullscreen`）：
  /// 把左侧播放列表整块滑出去 / 滑回来。null 时不渲染 —— **只有大屏（≥1280）
  /// 且不是小横屏时才该传**（见下面 `showFullscreen` 的判定）。
  final VoidCallback? onToggleFullscreen;

  /// 当前是否处于全屏（左侧播放列表已滑出），决定按钮图标与读屏名。
  final bool isFullscreen;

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
    // 全屏入口只在大屏（≥1280）出现：900~1279 那档虽然也有左列，但按用户要求
    // 这颗按钮只留大屏；小横屏只有一个视图、没有左列可让位，整个不渲染。
    // （React 侧同一条：`showFullscreen = wide && !handsetLandscape`。）
    final showFullscreen =
        onToggleFullscreen != null &&
        isWide(size.width) &&
        !isHandsetLandscape(size.width, size.height);
    // 电台入口：桌面与「更多」并排；窄屏仍是图标一枚（见 [_RadioChip]）。
    final openRadio = onOpenRadio;
    // 休眠入口：排在电台**左侧**（用户明确的位置），见 [_SleepChip]。
    final openSleep = onOpenSleep;

    // 左侧品牌（logo + 「流光音乐」）两种尺寸都不再渲染：桌面卡片铺满窗口后
    // 左上角就是播放列表，窄屏原本就让位给卡片（app.css 小屏档 `.brand` 隐藏、
    // 桌面铺满档「11.5」把同一条规则搬到桌面）。这一排无论宽窄都只剩按钮，
    // 而且整条顶栏是 `HomeLayout` 里浮在卡片右上角的那一条。
    final children = <Widget>[];
    if (showFullscreen) {
      final toggle = onToggleFullscreen!;
      children
        ..add(
          Semantics(
            key: const Key('fullscreen-button'),
            button: true,
            label: isFullscreen ? '退出全屏（显示播放列表）' : '全屏（隐藏播放列表）',
            excludeSemantics: true,
            onTap: toggle,
            child: InkWell(
              onTap: toggle,
              borderRadius: BorderRadius.circular(999),
              overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
              child: _FullscreenChip(iconOnly: narrow, fullscreen: isFullscreen),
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

/// 全屏 / 退出全屏按钮：桌面与菜单同档（36px 高、12.5px 字、16px 图标、
/// 999 圆角）；窄屏 `.btn__text` 隐藏、按钮收成 32×32、图标 15px
/// （app.css 的 `@media (max-width: 899px)` 那一套，与其它顶栏按钮共用）。
///
/// 实际只在大屏（≥1280）渲染，所以通常走「图标 + 文字」这一档；`iconOnly`
/// 仍保留，跟 [AppHeader] 的通用规则一致，将来真下放到窄屏时不用再改壳。
///
/// 图标是**描边**风格的自定义图形（React `FullscreenIcon` / `ExitFullscreenIcon`），
/// 不是 Material 的 `Icons.fullscreen` / `Icons.fullscreen_exit` —— 后者角托
/// 更粗、贴边更近，与顶栏其它 1.6~1.8 描边的图标不是同一套观感。
class _FullscreenChip extends StatelessWidget {
  const _FullscreenChip({required this.iconOnly, required this.fullscreen});

  /// 窄屏档：只留图标、32px 方块；桌面档：图标 + 文字胶囊。
  final bool iconOnly;

  /// 当前已全屏：画「收拢」的四角、写「退出全屏」；否则画「展开」的四角。
  final bool fullscreen;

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
      // 「全屏」71 /「退出全屏」98 两态差 25（恰好一个「退出」）：自由宽度会让
      // 整排按钮在进出全屏时左右跳一下，这里把桌面档钉死成四字宽（100，给文字
      // 字体度量留 2px 余量；与 React `.app__fullscreen { width: 100px }` 同值），
      // 两种状态占同一格。
      width: iconOnly ? 32 : 100,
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
          ? _FullscreenIcon(
              fullscreen: fullscreen,
              size: iconSize,
              color: ink,
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _FullscreenIcon(
                  fullscreen: fullscreen,
                  size: iconSize,
                  color: ink,
                ),
                const SizedBox(width: 6),
                Text(
                  fullscreen ? '退出全屏' : '全屏',
                  style: TextStyle(fontSize: 12.5, color: ink),
                ),
              ],
            ),
    );
  }
}

/// 全屏图标：四只 24×24 网格里的角托，1.8 描边、圆端。
///
/// 与 React 的 `FullscreenIcon` / `ExitFullscreenIcon` 共用同一份几何：
///   * 展开（未全屏）：角托在 4.5 的外角上，两条臂分别向内伸到 9.5；
///   * 收拢（已全屏）：角托翻到 9.5 的内角上，两条臂分别向外伸到 4.5。
class _FullscreenIcon extends StatelessWidget {
  const _FullscreenIcon({
    required this.fullscreen,
    required this.size,
    required this.color,
  });

  final bool fullscreen;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _FullscreenIconPainter(
          fullscreen: fullscreen,
          color: color,
        ),
        size: Size.square(size),
      ),
    );
  }
}

class _FullscreenIconPainter extends CustomPainter {
  const _FullscreenIconPainter({required this.fullscreen, required this.color});

  final bool fullscreen;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.8 * s;

    final path = Path();
    if (!fullscreen) {
      // 展开：四只角托都贴外角（4.5），臂向内伸到 9.5。
      path
        ..moveTo(4.5 * s, 9.5 * s)
        ..lineTo(4.5 * s, 4.5 * s)
        ..lineTo(9.5 * s, 4.5 * s)
        ..moveTo(14.5 * s, 4.5 * s)
        ..lineTo(19.5 * s, 4.5 * s)
        ..lineTo(19.5 * s, 9.5 * s)
        ..moveTo(19.5 * s, 14.5 * s)
        ..lineTo(19.5 * s, 19.5 * s)
        ..lineTo(14.5 * s, 19.5 * s)
        ..moveTo(9.5 * s, 19.5 * s)
        ..lineTo(4.5 * s, 19.5 * s)
        ..lineTo(4.5 * s, 14.5 * s);
    } else {
      // 收拢：角托翻到内角（9.5 / 14.5），臂向外伸到 4.5。
      path
        ..moveTo(9.5 * s, 4.5 * s)
        ..lineTo(9.5 * s, 9.5 * s)
        ..lineTo(4.5 * s, 9.5 * s)
        ..moveTo(14.5 * s, 4.5 * s)
        ..lineTo(14.5 * s, 9.5 * s)
        ..lineTo(19.5 * s, 9.5 * s)
        ..moveTo(19.5 * s, 14.5 * s)
        ..lineTo(14.5 * s, 14.5 * s)
        ..lineTo(14.5 * s, 19.5 * s)
        ..moveTo(4.5 * s, 14.5 * s)
        ..lineTo(9.5 * s, 14.5 * s)
        ..lineTo(9.5 * s, 19.5 * s);
    }
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(_FullscreenIconPainter oldDelegate) =>
      oldDelegate.fullscreen != fullscreen || oldDelegate.color != color;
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
/// 与「全屏 / 助眠 / 更多」共用同一套素壳（surface 底 + border 描边）：顶栏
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
