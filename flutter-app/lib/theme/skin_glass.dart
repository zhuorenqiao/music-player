import 'package:flutter/material.dart';

import 'app_tokens.dart';

/// 「更多」抽屉与小屏播放列表卡共用的玻璃罩色。
///
/// 厚度（56/44 或 36/24）全皮肤一致，只有罩色跟着皮肤走：
/// - 经典：从当前 accent 调出淡青瓷 / 深青瓷，薄荷、粉、蓝三种经典主题
///   都会得到自己的色调；
/// - 插画：日间暖白纸、夜间夜空蓝；
/// - 中国风：日间宣纸、夜间暖墨。
///
/// 与 Web 端 `--drawer-glass-tint-a/-b` 的取值逐项对齐。
class SkinGlassTint {
  const SkinGlassTint({required this.top, required this.bottom});

  final Color top;
  final Color bottom;
}

SkinGlassTint drawerGlassTintFor(AppTokens tokens) {
  final isDark = tokens.brightness == Brightness.dark;

  if (tokens.name.startsWith('sangmo')) {
    return isDark
        ? const SkinGlassTint(top: Color(0x5C3A3124), bottom: Color(0x3D1D1812))
        : const SkinGlassTint(
            top: Color(0x8FFBF8F3),
            bottom: Color(0x70ECE5D8),
          );
  }

  if (tokens.name.startsWith('kids')) {
    return isDark
        ? const SkinGlassTint(top: Color(0x5C265CB4), bottom: Color(0x3D143778))
        : const SkinGlassTint(
            top: Color(0x8FFFFFFF),
            bottom: Color(0x70FCFCFC),
          );
  }

  // 经典皮肤：base 是当前强调色，混进各自明暗的青瓷底。
  if (isDark) {
    return SkinGlassTint(
      top: _glass(tokens.accent, 0.16, const Color(0xFF071A18), 0.36),
      bottom: _glass(tokens.accent, 0.08, const Color(0xFF05110F), 0.24),
    );
  }
  return SkinGlassTint(
    top: _glass(tokens.accent, 0.07, const Color(0xFFFFFFFF), 0.56),
    bottom: _glass(tokens.accent, 0.11, const Color(0xFFEEF7F4), 0.44),
  );
}

Color _glass(Color accent, double amount, Color base, double alpha) {
  final tint = Color.alphaBlend(accent.withValues(alpha: amount), base);
  // 量化到 8 位，和 CSS `color-mix` 落到屏幕上的通道值一致，测试里也能直接
  // 用十六进制断言。
  return Color.fromARGB(
    (alpha * 255).round(),
    (tint.r * 255).round(),
    (tint.g * 255).round(),
    (tint.b * 255).round(),
  );
}
