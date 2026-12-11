// lib/ui/theme_drawer.dart
//
// 换肤二级抽屉（M3 T6）：逐条对译 Web 端 `src/components/ThemeDrawer.tsx`
// + `app.css:3533-3790`（`.theme-group` / `.skin-option` / `.theme-seg` /
// `.theme-swatch`）。
//
//   ┌──────────────────────────┐
//   │ ● 换肤             (×)   │  ← `.drawer__head`
//   │   皮肤、明暗和主题色分开… │  ← `.drawer__hint`
//   │ 皮肤                     │  ← `.theme-group__title`（11.5 / 600 / 0.08em）
//   │ ┌────────┐ ┌────────┐   │  ← `.skin-options`：2 列、gap 8
//   │ │ 小样图 │ │ 小样图 │   │  ← `.skin-option__plate`：40px，皮肤预览
//   │ │经典    │ │中国风  │   │  ← `.skin-option__name`：13 / 600
//   │ │深色霓虹…│ │宣纸墨色…│   │  ← `.skin-option__hint`：11px，最多两行
//   │ └────────┘ └────────┘   │
//   │ 明暗模式                 │
//   │ (系统)(浅色)(深色)       │  ← `.theme-seg`：一整颗药丸，选中项铺强调色渐变
//   │ 当前跟随系统：深色        │  ← 仅 mode==system
//   │ 主题色                   │  ← 中国风时整组换成一行说明（自带朱砂）
//   │ ●薄荷   ●粉色   ●蓝色     │  ← `.theme-swatch`：竖排色卡，22px 双圈色点
//   └──────────────────────────┘
//
// 2026-12-04 同步 Web 的「皮肤小样卡」改版（旧版 Flutter 是两颗药丸分段）：
//   · 皮肤从分段控件改成两张预览卡：左「经典」是 135° 两色斜切（#0a0e14 55%
//     + #2ee6a8），右「中国风」是一页纸墨山水（浅色宣纸 / 深色夜纸，右上朱印）；
//   · 中国风选中时不再展示主题色那一组，改为一行说明（自带纸墨与朱砂）。
//
// 宿主复用 header.dart 的 showGeneralDialog（右缘滑入 + 遮罩 + Esc），由
// DrawerMenu 的一级入口「换肤」打开（音乐 / 电台 / 休眠三页的「更多」都有）。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/app_tokens.dart';
import '../theme/theme_state.dart';
import 'drawer_shell.dart';
import 'glass_frost.dart' show cssGradientAxis;

/// 三颗色点的**固定原色**（app.css:3464-3474）：
///
///   ```css
///   .theme-swatch--mint .theme-swatch__dot { background: #2ee6a8; }
///   .theme-swatch--pink .theme-swatch__dot { background: #ff6aa8; }
///   .theme-swatch--blue .theme-swatch__dot { background: #4d8dff; }
///   ```
///
/// CSS 注释写得很直白：**色点固定是该颜色的原色，不跟随当前主题变**。
/// 之前「薄荷」那一颗误用了 `tokens.accent`（= 当前主题的强调色），于是
/// 一切到粉色 / 蓝色，薄荷的圆点也跟着变粉 / 变蓝 —— 用户看到的就是
/// 「薄荷前面的圆点颜色一直在变、颜色不对」。
const Color kSwatchDotMint = Color(0xFF2EE6A8);
const Color kSwatchDotPink = Color(0xFFFF6AA8);
const Color kSwatchDotBlue = Color(0xFF4D8DFF);

/// 换肤抽屉本体。宽度取 `min(392, 92vw)`（Web `.drawer__panel` 内容型那一档）。
class ThemeDrawer extends StatelessWidget {
  const ThemeDrawer({super.key});

  static const double width = 392;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ThemeState>();
    return DrawerPanel(
      baseWidth: width,
      title: '换肤',
      hint: '皮肤、明暗和主题色分开设置，选择会记住',
      closeLabel: '关闭换肤',
      onClose: () => Navigator.of(context).maybePop(),
      children: [
        // 皮肤（Web 的 `SKIN_OPTIONS` 两张小样卡）：经典 / 中国风。
        // 中国风是整套画框（山水 + 纸雾 + 播放时落花），与下面的明暗 / 主题色
        // 叠加：中国风只认日 / 夜，主题色那一组会暂时隐藏。
        const _GroupTitle('皮肤'),
        const SizedBox(height: 8),
        const _SkinOptions(),
        const SizedBox(height: 14),
        const _GroupTitle('明暗模式'),
        const SizedBox(height: 8),
        _ModeSegment(state: state),
        if (state.mode == ThemeModeSetting.system) ...[
          // `.theme-group__hint { margin-top: -2px }` 抵消组内那 8px 的一半
          const SizedBox(height: 6),
          // role=status 的提示行（ThemeDrawer.tsx:35 逐字）。
          _Hint('当前跟随系统：${state.resolvedMode == 'dark' ? '深色' : '浅色'}'),
        ],
        if (state.isClassic) ...[
          // `.theme-group + .theme-group { margin-top: 6px }` + body 的 8px
          const SizedBox(height: 14),
          const _GroupTitle('主题色'),
          const SizedBox(height: 8),
          const _ColorSwatches(),
        ] else ...[
          // Web：非经典皮肤自带配色，主题色那一组整组不渲染，只留一行说明。
          // 中国风 / 插画都是这样（ThemeDrawer.tsx:66-87）。
          const SizedBox(height: 10),
          const _Hint('这套皮肤自带配色，主题色只在「经典」皮肤下生效。'),
        ],
      ],
    );
  }
}

/// `.theme-group__title`：11.5px / 600 / `letter-spacing: 0.08em` / `--text-faint`。
class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Text(
      text,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.92, // 0.08em × 11.5px
        color: tokens.textFaint,
      ),
    );
  }
}

/// `.theme-group__hint`：11.5px `--text-faint`。
class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Text(
      text,
      style: TextStyle(fontSize: 11.5, color: tokens.textFaint),
    );
  }
}

/// 皮肤三枚小样卡（`.skin-options`）：React 2026-12 改版后是**单列**三张，
/// 不是旧版的两列。序号顺序与 `SKIN_OPTIONS` 一致：经典 → 中国风 → 插画。
class _SkinOptions extends StatelessWidget {
  const _SkinOptions();

  @override
  Widget build(BuildContext context) {
    final skin = context.watch<ThemeState>().skin;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SkinCard(
          skin: AppSkin.classic,
          name: '经典',
          hint: '深色霓虹 + 薄荷高光',
          selected: skin == AppSkin.classic,
        ),
        const SizedBox(height: 8),
        _SkinCard(
          skin: AppSkin.sangmo,
          name: '中国风',
          hint: '宣纸墨色，朱砂点睛',
          selected: skin == AppSkin.sangmo,
        ),
        const SizedBox(height: 8),
        _SkinCard(
          skin: AppSkin.kids,
          name: '插画',
          hint: '绘本画风，蓝天白云，夜里换月亮星星',
          selected: skin == AppSkin.kids,
        ),
      ],
    );
  }
}

/// `.skin-option`：10px 内边距、12 圆角、1px `--border`；选中换 `--accent-soft`
/// 底 + `--accent-line` 边。小样在上，名称 / 说明在下。
class _SkinCard extends StatelessWidget {
  const _SkinCard({
    required this.skin,
    required this.name,
    required this.hint,
    required this.selected,
  });

  final AppSkin skin;
  final String name;
  final String hint;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Semantics(
      button: true,
      selected: selected,
      label: '$name（$hint）',
      child: GestureDetector(
        onTap: () => context.read<ThemeState>().setSkin(skin),
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          key: Key('skin-option-${skin.name}'),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: selected ? tokens.accentSoft : tokens.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? tokens.accentLine : menuCardBorder(tokens),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SkinPlate(skin: skin),
              const SizedBox(height: 8),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: tokens.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                hint,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.45,
                  color: tokens.textFaint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `.skin-option__plate`：40px 高的皮肤小样，圆角 8、1px 描边。
class _SkinPlate extends StatelessWidget {
  const _SkinPlate({required this.skin});

  final AppSkin skin;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final dark = tokens.brightness == Brightness.dark;
    final sangmo = skin == AppSkin.sangmo;
    final borderColor = sangmo
        // CSS：中国风小样的框线是固定的墨色 16%（夜纸上换纸白，才看得出边界）
        ? (dark ? const Color(0x29F3EFE8) : const Color(0x291C1A17))
        : tokens.border;
    return Container(
      key: Key('skin-plate-${skin.name}'),
      height: 40,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderColor),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: CustomPaint(
          painter: _SkinPlatePainter(
            skin: skin,
            dark: dark,
            accent: tokens.accent,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

/// 小样画法（`app.css:3714-3766`）：
///
/// · 经典：`linear-gradient(135deg, #0a0e14 0 55%, #2ee6a8 55% 100%)`，
///   再压一圈 inset 8 / 1px 白 22% 的细线（像书页压痕）。
/// · 中国风：一页纸（浅色宣纸 #fbf8f3 → #f0eade；深色跟皮肤走夜纸）、
///   左上角一团朱砂天光、两层山影（SVG 240×60 的两条 path）、右上角一枚朱印，
///   最后是 inset 6 的墨色内框。
class _SkinPlatePainter extends CustomPainter {
  const _SkinPlatePainter({
    required this.skin,
    required this.dark,
    required this.accent,
  });

  final AppSkin skin;
  final bool dark;
  final Color accent;

  /// SVG 第一条山脊（`fill-opacity: .08`）。
  static final Path _ridgeBack = Path()
    ..moveTo(0, 60)
    ..lineTo(0, 44)
    ..cubicTo(18, 44, 26, 32, 40, 30)
    ..cubicTo(54, 28, 60, 36, 72, 40)
    ..cubicTo(81, 20, 97, 14, 113, 26)
    ..cubicTo(127, 36, 139, 40, 153, 42)
    ..cubicTo(171, 22, 187, 18, 203, 30)
    ..cubicTo(215, 38, 223, 42, 229, 44)
    ..lineTo(229, 60)
    ..close();

  /// SVG 第二条山脊（`fill-opacity: .13`）。
  static final Path _ridgeFront = Path()
    ..moveTo(0, 60)
    ..lineTo(0, 50)
    ..cubicTo(24, 50, 36, 44, 58, 44)
    ..cubicTo(80, 44, 96, 52, 122, 54)
    ..cubicTo(148, 56, 170, 48, 196, 50)
    ..cubicTo(218, 50, 230, 54, 240, 56)
    ..lineTo(240, 60)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (skin == AppSkin.classic) {
      _paintClassic(canvas, size);
    } else if (skin == AppSkin.kids) {
      _paintKids(canvas, size);
    } else {
      _paintSangmo(canvas, size);
    }
  }

  /// 插画小样：`linear-gradient(135deg, #9ed8ff 0 74%, #0f2148 74% 100%)`。
  /// 和经典小样同一套「斜切 + inset 8 白线」画法，只是两端色换成天空蓝 / 夜蓝。
  void _paintKids(Canvas canvas, Size size) {
    final dx = math.cos(math.pi / 4);
    final dy = math.sin(math.pi / 4);
    final center = Offset(size.width / 2, size.height / 2);
    final half = (size.width * dx + size.height * dy) / 2;
    final begin = center - Offset(dx * half, dy * half);
    final end = center + Offset(dx * half, dy * half);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          begin,
          end,
          const [
            Color(0xFF9ED8FF),
            Color(0xFF9ED8FF),
            Color(0xFF0F2148),
            Color(0xFF0F2148),
          ],
          const [0, 0.74, 0.74, 1],
        ),
    );
    _innerBorder(
      canvas,
      size,
      inset: 8,
      radius: 4,
      color: const Color(0x38FFFFFF),
    );
  }

  void _paintClassic(Canvas canvas, Size size) {
    // CSS 的 135deg 是「右下 45°」，与盒子宽高无关；Flutter 的 LinearGradient
    // 是角到角（宽盒子上会退化成一条竖线），所以按 CSS 的渐变线自己算端点。
    final dx = math.cos(math.pi / 4);
    final dy = math.sin(math.pi / 4);
    final center = Offset(size.width / 2, size.height / 2);
    final half = (size.width * dx + size.height * dy) / 2;
    final begin = center - Offset(dx * half, dy * half);
    final end = center + Offset(dx * half, dy * half);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          begin,
          end,
          const [
            Color(0xFF0A0E14),
            Color(0xFF0A0E14),
            Color(0xFF2EE6A8),
            Color(0xFF2EE6A8),
          ],
          const [0, 0.55, 0.55, 1],
        ),
    );
    _innerBorder(
      canvas,
      size,
      inset: 8,
      radius: 4,
      color: const Color(0x38FFFFFF),
    );
  }

  void _paintSangmo(Canvas canvas, Size size) {
    // 纸底：浅色逐字取 CSS 的两端色；深色是夜纸（与面板同一套墨色）。
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, size.height),
          dark
              ? const [Color(0xFF2A231D), Color(0xFF161210)]
              : const [Color(0xFFFBF8F3), Color(0xFFF0EADE)],
        ),
    );

    // `radial-gradient(90% 130% at 12% 0%, rgba(176,86,58,.12), transparent 58%)`
    final rx = size.width * 0.9;
    final ry = size.height * 1.3;
    if (rx > 0 && ry > 0) {
      final matrix = Matrix4.identity()
        ..translateByDouble(size.width * 0.12, 0, 0, 1)
        ..scaleByDouble(rx, ry, 1, 1);
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.radial(
            Offset.zero,
            1,
            [accent.withValues(alpha: 0.12), accent.withValues(alpha: 0)],
            const [0, 0.58],
            TileMode.clamp,
            matrix.storage,
          ),
      );
    }

    // 两层山影：SVG 的 viewBox 是 240×60，按比例压进 40px 的卡片。
    canvas.save();
    canvas.scale(size.width / 240, size.height / 60);
    final ink = dark ? const Color(0xFFF3EFE8) : const Color(0xFF1C1A17);
    canvas.drawPath(
      _ridgeBack,
      Paint()..color = ink.withValues(alpha: dark ? 0.12 : 0.08),
    );
    canvas.drawPath(
      _ridgeFront,
      Paint()..color = ink.withValues(alpha: dark ? 0.18 : 0.13),
    );
    canvas.restore();

    // 朱印：9×9、圆角 2，内压 1.5px 纸色内框（CSS `:before`）。
    final seal = Rect.fromLTWH(size.width - 7 - 9, 6, 9, 9);
    canvas.drawRRect(
      RRect.fromRectAndRadius(seal, const Radius.circular(2)),
      Paint()..color = accent,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(seal.deflate(0.75), const Radius.circular(1.5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0xD1FFF8F4),
    );

    // `:after`：inset 6、圆角 3、1px 墨色内框。
    _innerBorder(
      canvas,
      size,
      inset: 6,
      radius: 3,
      color: dark ? const Color(0x29F3EFE8) : const Color(0x291C1A17),
    );
  }

  void _innerBorder(
    Canvas canvas,
    Size size, {
    required double inset,
    required double radius,
    required Color color,
  }) {
    final rect = Rect.fromLTWH(
      inset,
      inset,
      size.width - inset * 2,
      size.height - inset * 2,
    );
    if (rect.width <= 0 || rect.height <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_SkinPlatePainter oldDelegate) =>
      oldDelegate.skin != skin ||
      oldDelegate.dark != dark ||
      oldDelegate.accent != accent;
}

/// 明暗三段选择（`.theme-seg`）：一整颗药丸容器，里面浮着一颗选中块。
class _ModeSegment extends StatelessWidget {
  const _ModeSegment({required this.state});

  final ThemeState state;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final light = tokens.brightness == Brightness.light;

    Widget item(ThemeModeSetting mode, String label, String hint) {
      final selected = state.mode == mode;
      // `.theme-seg__item[aria-pressed="true"]`：强调色渐变 + `--accent-ink` 字。
      // 浅色模式覆写成 `--surface-2` 底 + `--accent-light` 字（app.css:3830-3837）。
      final decoration = selected
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              gradient: light
                  ? null
                  : LinearGradient(
                      begin: cssGradientAxis(160).begin,
                      end: cssGradientAxis(160).end,
                      colors: [
                        Color.lerp(Colors.white, tokens.accent, 0.4)!,
                        tokens.accent,
                        Color.lerp(Colors.black, tokens.accent, 0.76)!,
                      ],
                      stops: const [0, 0.6, 1],
                    ),
              color: light ? tokens.surface2 : null,
              boxShadow: [
                light
                    // 0 8px 18px -14px rgba(24, 42, 60, 0.45)
                    ? BoxShadow(
                        color: tokens.shadowPop.first.color.withValues(
                          alpha: 0.45,
                        ),
                        offset: const Offset(0, 8),
                        blurRadius: 18,
                        spreadRadius: -14,
                      )
                    // 0 8px 18px -12px rgb(var(--accent-rgb) / 0.9)
                    : BoxShadow(
                        color: tokens.accent.withValues(alpha: 0.9),
                        offset: const Offset(0, 8),
                        blurRadius: 18,
                        spreadRadius: -12,
                      ),
              ],
            )
          : const BoxDecoration(
              borderRadius: BorderRadius.all(Radius.circular(999)),
            );
      final color = selected
          ? (light ? tokens.accentLight : tokens.accentInk)
          : tokens.textDim;

      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          label: '$label（$hint）',
          child: GestureDetector(
            onTap: () => state.setMode(mode),
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              // `min-height: 32px; padding: 0 10px`
              constraints: const BoxConstraints(minHeight: 32),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: decoration,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      // `.theme-seg { gap: 2px; padding: 3px; border: 1px solid --border;
      //             border-radius: --radius-pill; background: --tint-1 }`
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: tokens.tint1,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: menuCardBorder(tokens)),
      ),
      child: Row(
        children: [
          item(ThemeModeSetting.system, '系统', '跟随系统的浅色 / 深色'),
          const SizedBox(width: 2),
          item(ThemeModeSetting.light, '浅色', '浅色纸面 + 柔和阴影分层'),
          const SizedBox(width: 2),
          item(ThemeModeSetting.dark, '深色', '深色底 + 高光'),
        ],
      ),
    );
  }
}

/// 主题色三 swatch（`.theme-swatch`）：竖排色卡，点一下即时生效，抽屉不关可来回比对。
class _ColorSwatches extends StatelessWidget {
  const _ColorSwatches();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final state = context.watch<ThemeState>();
    final light = tokens.brightness == Brightness.light;

    Widget swatch(ThemeColorSetting color, String label, Color dot) {
      final selected = state.color == color;
      // `.theme-swatch[aria-pressed="true"] { color: --text; border-color:
      // --accent-line; background: --accent-soft }`；浅色覆写成
      // `--surface-2` 底 + `--accent-light` 字（app.css:3836-3842）。
      final background = selected
          ? (light ? tokens.surface2 : tokens.accentSoft)
          : tokens.surface;
      final textColor = selected
          ? (light ? tokens.accentLight : tokens.text)
          : tokens.textDim;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          label: label,
          child: GestureDetector(
            onTap: () => state.setColor(color),
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              // `.theme-swatch { gap: 9px; padding: 12px 8px 10px; border-radius: 12px }`
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: selected ? tokens.accentLine : menuCardBorder(tokens),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    key: Key('swatch-dot-${color.name}'),
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: dot,
                      // `box-shadow: 0 0 0 3px var(--surface), 0 0 0 4px var(--border)`：
                      // 双圈描边，深浅底上都不糊；选中换 accent-soft / accent-line。
                      boxShadow: [
                        BoxShadow(
                          color: selected ? tokens.accentSoft : tokens.surface,
                          spreadRadius: 3,
                        ),
                        BoxShadow(
                          color: selected
                              ? tokens.accentLine
                              : menuCardBorder(tokens),
                          spreadRadius: 4,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        // 三颗点都是写死原色，不取 `tokens.accent`（那是「当前」主题色）。
        swatch(ThemeColorSetting.mint, '薄荷', kSwatchDotMint),
        const SizedBox(width: 8),
        swatch(ThemeColorSetting.pink, '粉色', kSwatchDotPink),
        const SizedBox(width: 8),
        swatch(ThemeColorSetting.blue, '蓝色', kSwatchDotBlue),
      ],
    );
  }
}

/// 打开换肤抽屉（DrawerMenu 的「换肤」入口调）。宿主与一级抽屉同一套：
/// 右缘滑入 240ms、遮罩可点、Esc 可关。
void showThemeDrawer(BuildContext context) {
  showDrawerRoute<void>(
    context,
    barrierLabel: '关闭换肤',
    baseWidth: ThemeDrawer.width,
    viewportFraction: 0.92,
    drawer: const ThemeDrawer(),
  );
}
