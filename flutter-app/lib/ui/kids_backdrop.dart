// lib/ui/kids_backdrop.dart
//
// 插画皮肤的整页画（对译 `src/styles/skin-kids.css` 第 3 节）：
//
//   天空底色 → 手绘场景（cover 取景）→ 底部 wash 渐变
//
// 和桑墨一样，这层画挂在 `MaterialApp.builder` 里、路由之下：音乐 / 电台 /
// 休眠 / 歌词页共用同一张画，切页时画不动。卡片是半透明玻璃，画从卡后透上来。
//
// 磨砂滑杆只糊这张画，参数与中国风 `SangmoBackdrop` 同口径：
// `sigma = frost * 5`（对译 CSS `blur(frost * 10px)`）+ `brightness(1+frost*0.06)`；
// 卡片本身不再挂 GlassFrostLayer 的 blur。外扩 48px 与 CSS
// `body::before { inset: -48px }` 同口径，模糊时边缘不会采样到透明。
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/app_tokens.dart';
import '../theme/theme_state.dart';

/// CSS `inset: -48px`：画与磨砂比视口外扩一圈。
const double _kArtOutset = 48;

/// 日间 / 夜间的 wash 端点（`--kids-wash`，skin-kids.css:36-41 / 147-152）。
const Color _kWashLight0 = Color(0x00FFFFFF);
const Color _kWashLight58 = Color(0x0DFFFFFF); // 0.05
const Color _kWashLight100 = Color(0x38FFFFFF); // 0.22
const Color _kWashDark0 = Color(0x00040914);
const Color _kWashDark58 = Color(0x38040914); // 0.22
const Color _kWashDark100 = Color(0x80040914); // 0.50

// 透明度只走卡面 alpha（--glass-level），整页画不再压纸色：
// 那层白纸会让滑杆越小、画面越亮，像蒙了一层白纱。

class KidsBackdrop extends StatelessWidget {
  const KidsBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeState>();
    if (!theme.isKids) return const SizedBox.shrink();

    final tokens = context.tokens;
    final dark = theme.resolvedMode == 'dark';
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 900;
    final alignment = dark
        ? (narrow ? const Alignment(-0.48, -0.2) : const Alignment(0, -0.2))
        : (narrow ? const Alignment(-0.52, 1) : const Alignment(0, 1));
    final frost = theme.frostLevel.clamp(0.0, 1.0);

    return IgnorePointer(
      child: Stack(
        key: const Key('kids-backdrop'),
        fit: StackFit.expand,
        children: [
          // 画没铺到的地方（极端宽高比时）露出的天空底色
          ColoredBox(color: tokens.bg),
          // 画与 wash 都画在 **外扩 48 的那个盒子** 里：CSS 里两者是同一张
          // `body::before` 的两层 `background-image`（`var(--kids-wash), var(--kids-art)`），
          // 盒子 `inset: -48px`、wash `background-size: 100% 100%` —— 也就是
          // 渐变从视口上方 48px 一路走到下方 48px，而不是从视口 0 走到 900。
          // 顺带：CSS 的 `filter: blur() brightness()` 是作用在这两层合成之后的，
          // 所以 wash 也要待在 `ImageFiltered`/`ColorFiltered` 里面。
          Positioned(
            top: -_kArtOutset,
            left: -_kArtOutset,
            right: -_kArtOutset,
            bottom: -_kArtOutset,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                // CSS blur(10px) 在 Flutter 用 sigma 5 对译（与 SangmoBackdrop 同口径）
                sigmaX: frost * 5,
                sigmaY: frost * 5,
                tileMode: TileMode.decal,
              ),
              child: Transform.scale(
                scale: 1 + frost * 0.02,
                child: ColorFiltered(
                  colorFilter: _brightnessFilter(1 + frost * 0.06),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.asset(
                        dark
                            ? 'assets/kids/sky-night.jpg'
                            : 'assets/kids/scene-day.jpg',
                        fit: BoxFit.cover,
                        alignment: alignment,
                        filterQuality: FilterQuality.medium,
                        gaplessPlayback: true,
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: dark
                                ? const [
                                    _kWashDark0,
                                    _kWashDark58,
                                    _kWashDark100,
                                  ]
                                : const [
                                    _kWashLight0,
                                    _kWashLight58,
                                    _kWashLight100,
                                  ],
                            stops: const [0, 0.58, 1],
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
  }
}

/// CSS `filter: brightness(k)` 的对译：RGB 三通道同乘，alpha 不动。
ColorFilter _brightnessFilter(double k) => ColorFilter.matrix(<double>[
  k, 0, 0, 0, 0, //
  0, k, 0, 0, 0, //
  0, 0, k, 0, 0, //
  0, 0, 0, 1, 0, //
]);
