// lib/theme/vinyl_palette.dart
//
// 黑胶碟面用到的**字面量**颜色（app.css 里不是变量的那几条）。
//
// 为什么单独一张表、不进 AppTokens：
//   * AppTokens 里那套 `--vinyl-*`（vinylLow / vinylMid / vinylHi / vinylLine）
//     是 CSS 变量，六套主题各写一遍、同值 —— 黑胶是「实体唱片」，两套主题下都
//     保持深色反光（app.css:84-88 的注释）。
//   * 而下面这几条在 app.css 里是**字面量**（没有变量名），只在盘面这一处用：
//     纹路三色、弧形高光、反光、标签落影。它们同样与主题无关，所以这里只放一份，
//     不必在六套主题表里重复抄六遍。
//
// 规矩上「ui/ 内不许出现颜色字面量」指的是 ui/ 目录；配色归 theme/ 管
// （app_tokens.dart 本身就是这么干的）。
import 'package:flutter/material.dart';

/// 黑胶盘面的字面量配色（app.css:789-999）。
class VinylPalette {
  const VinylPalette._();

  /// 粗纹第一段：`#0b0c0e`（app.css:803）—— 纹路的最深一档。
  static const Color grooveA = Color(0xFF0B0C0E);

  /// 粗纹第二段：`#14161a`（app.css:805）—— 纹路里的亮一档。
  static const Color grooveB = Color(0xFF14161A);

  /// 粗纹第三段：`#0a0b0d`（app.css:806）—— 纹路的最深一档，
  /// 同时也是标签位外圈暗环的色（app.css:976 的 `0 0 0 4px #0a0b0d`）。
  static const Color grooveC = Color(0xFF0A0B0D);

  /// 弧形高光：`rgba(255, 255, 255, 0.07)`（app.css:812）——
  /// 唱片轻微翘起时扫过的那道光，很淡，转起来才看得出盘面在动。
  static const Color arc = Color(0x12FFFFFF);

  /// 斜向反光的亮段：`rgba(255, 255, 255, 0.085)`（app.css:824）。
  static const Color reflection = Color(0x16FFFFFF);

  /// 标签位的落影：`rgba(0, 0, 0, 0.95)`（app.css:978）。
  static const Color labelShadow = Color(0xF2000000);

  // —— 插画皮肤 · 水彩纸胶片（skin-kids.css 第 5 节） ——
  //
  // 外缘墨线、封面纸白边、盘体落影与毛笔唱臂都不是通用 token：
  // 它们只在这张胶片上出现，和黑胶一样归「实体唱片」的字面量。

  /// 日间封面纸白边：`0 0 0 1px rgba(255,255,255,.92)`。
  static const Color kidsCoverRimLight = Color(0xEBFFFFFF);

  /// 日间封面外那道极淡墨边：`0 0 0 2px rgba(43,58,47,.18)`。
  static const Color kidsCoverLineLight = Color(0x2E2B3A2F);

  /// 夜间封面月白边：`0 0 0 1px rgba(226,238,255,.6)`。
  static const Color kidsCoverRimDark = Color(0x99E2EEFF);

  /// 夜间封面外那道蓝灰边：`0 0 0 2px rgba(170,200,235,.16)`。
  static const Color kidsCoverLineDark = Color(0x29AAC8EB);

  /// 日间盘体落影：`0 24px 42px -32px rgba(20,60,100,.35)`。
  static const Color kidsDiscShadowLight = Color(0x59143C64);

  /// 夜间盘体落影：`0 26px 50px -30px rgba(0,0,0,.55)`。
  static const Color kidsDiscShadowDark = Color(0x8C000000);

  /// 毛笔杆 / 笔锋的墨色：`#26342c`（React `.stage__tonearm-brush`）。
  static const Color kidsBrushInk = Color(0xF026342C);

  /// 笔锋上的纸白高光：`rgba(255,255,255,.16)`。
  static const Color kidsBrushHighlight = Color(0x29FFFFFF);

  /// 笔杆根部那一点纸白反光：`#f6f0e2`。
  static const Color kidsBrushGlint = Color(0xCCF6F0E2);

  /// 夜间笔杆原本那道月光轮廓已按用户口径撤掉（2026-12-11「唱臂不需要外发光」）。

  /// 笔杆的扁平落影：`rgba(20,60,100,.2)`（明暗两档同一道）。
  static const Color kidsBrushShadow = Color(0x33143C64);
}
