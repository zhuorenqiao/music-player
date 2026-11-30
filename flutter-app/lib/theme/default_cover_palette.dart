// lib/theme/default_cover_palette.dart
//
// 默认封面（空态占位图）用到的**字面量**颜色 —— 逐字取自 React
// `public/assets/covers/cover-default.svg`。
//
// 为什么不进 AppTokens：这张图是「实体的空唱片」，和黑胶一样与主题无关 ——
// 六套主题下 React 都显示同一张图（`DEFAULT_COVER` 是一份静态 SVG，不跟
// 主题变量走）。所以这里只放一份，不在六套主题表里重复抄。
//
// 规矩同 [VinylPalette]：「ui/ 内不许出现颜色字面量」指的是 ui/ 目录，配色归
// theme/ 管。
import 'package:flutter/material.dart';

/// 默认封面的配色（cover-default.svg 的 `<defs>` / `fill` / `stroke`）。
class DefaultCoverPalette {
  const DefaultCoverPalette._();

  /// 背景线性渐变起点：`#16202b`（斜向 135°，0%）。
  static const Color backdropStart = Color(0xFF16202B);

  /// 背景渐变中段：`#1f2c3a`（55%）。
  static const Color backdropMid = Color(0xFF1F2C3A);

  /// 背景渐变终点：`#0c1219`（100%）。
  static const Color backdropEnd = Color(0xFF0C1219);

  /// 三道同心环：`#3f5265` @ `opacity: 0.8`，线宽 1.4。
  static const Color ring = Color(0xCC3F5265);

  /// 音符渐变起点：`#9fb4c7`（`note4` 的 0%）。
  static const Color noteTop = Color(0xFF9FB4C7);

  /// 音符渐变终点：`#5d7183`（`note4` 的 100%）。
  static const Color noteBottom = Color(0xFF5D7183);

  /// 左上短杠与底部「LOCAL TRACK」：`#7f95a8`。
  static const Color ink = Color(0xFF7F95A8);
}
