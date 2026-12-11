// lib/theme/kids_ink.dart
//
// 插画皮肤浅色时，画上所有文字共用的一套墨白（[KidsClearScope]）。
//
// 对译 React `src/styles/skin-kids.css` 第 6 节 —— 那边用 CSS 变量实现，
// 这边用常量 + 两个 shadows 列表实现，数值逐字对齐：
//     --kids-ink        #ffffff        → [text]
//     --kids-ink-soft   rgba(255,255,255,.88) → [soft]
//     --kids-ink-faint  rgba(255,255,255,.78) → [faint]
//     --kids-ink-shadow / -soft        → [shadow] / [shadowSoft]
//     --lyric-hl-edge   rgba(255,255,255,.96) → [activeEdge] 的八向边（彩色字）
//                       rgba(9,26,43,.58)      → [activeEdgeOnWhite]（白字）
//
// 这套**不再按透明度分档**：滑杆停在 0 还是 100，画上文字都是同一个白、
// 同一套影，不会滑过 80 就突然退回深墨（React 侧已撤掉 `is-card-clear`）。
// 卡面还厚的时候，白字靠的是那圈暗边和柔影，不靠卡面底色的深浅。
import 'package:flutter/material.dart';

class KidsInk {
  const KidsInk._();

  /// 一级：歌名、歌词（唱过 / 没唱过同一档）、当前行默认色。
  static const Color text = Color(0xFFFFFFFF);

  /// 二级：歌手、专辑、来源脚注、时间码。同一个色相，只压一档不透明度。
  static const Color soft = Color(0xE0FFFFFF);

  /// 三级：横屏空态提示这类更边角的说明字。
  static const Color faint = Color(0xC7FFFFFF);

  /// 1px 暗边 + 一层贴身柔影。暗边负责在亮天空 / 草坡上勾出边界，
  /// 柔影负责在深树冠 / 树干上把字托离底图。
  static const List<Shadow> shadow = <Shadow>[
    Shadow(color: Color(0x9E091A2B), offset: Offset(0, 1), blurRadius: 2),
    Shadow(color: Color(0x85091A2B), blurRadius: 1),
    Shadow(color: Color(0x57091A2B), offset: Offset(0, 3), blurRadius: 8),
  ];

  /// 小字用的一档：比 [shadow] 轻，仍带 1px 暗边。
  static const List<Shadow> shadowSoft = <Shadow>[
    Shadow(color: Color(0x94091A2B), offset: Offset(0, 1), blurRadius: 2),
    Shadow(color: Color(0x75091A2B), blurRadius: 1),
    Shadow(color: Color(0x42091A2B), offset: Offset(0, 2), blurRadius: 6),
  ];

  /// 当前行：八向 1px **白边** + 一层很薄的落影。
  ///
  /// 用户口径是「高亮文字要白边」：白边负责把**彩色字**（用户在「T」里选的
  /// 色）从树冠、天空里剥出来；落影只垫一点厚度，压亮天空时不至于飘。
  /// React 侧 `--lyric-hl-edge: rgba(255,255,255,.96)`（选过色时由
  /// `wave-style.tsx` 下发）+ `0 3px 8px rgba(9,26,43,.3)` 一一对应。
  ///
  /// 字本身是白的（没选过色）时不能用这套 —— 白边压白字等于没边，走
  /// [activeEdgeOnWhite]。
  static const List<Shadow> activeEdge = <Shadow>[
    Shadow(color: Color(0xF5FFFFFF), offset: Offset(-1, -1)),
    Shadow(color: Color(0xF5FFFFFF), offset: Offset(0, -1)),
    Shadow(color: Color(0xF5FFFFFF), offset: Offset(1, -1)),
    Shadow(color: Color(0xF5FFFFFF), offset: Offset(-1, 0)),
    Shadow(color: Color(0xF5FFFFFF), offset: Offset(1, 0)),
    Shadow(color: Color(0xF5FFFFFF), offset: Offset(-1, 1)),
    Shadow(color: Color(0xF5FFFFFF), offset: Offset(0, 1)),
    Shadow(color: Color(0xF5FFFFFF), offset: Offset(1, 1)),
    Shadow(color: Color(0x4D091A2B), offset: Offset(0, 3), blurRadius: 8),
  ];

  /// 当前行字是白的（默认高亮 #ffffff）时的一圈**黑边**：同 8 向 1px，
  /// 颜色取夜色墨蓝 `rgba(9,26,43,.58)`（0x94），底下同样一层薄落影。
  /// 与 React `skin-kids.css` 第 6 节 `--lyric-hl-edge: rgba(9,26,43,.58)`
  /// 的默认值逐字对齐。
  static const List<Shadow> activeEdgeOnWhite = <Shadow>[
    Shadow(color: Color(0x94091A2B), offset: Offset(-1, -1)),
    Shadow(color: Color(0x94091A2B), offset: Offset(0, -1)),
    Shadow(color: Color(0x94091A2B), offset: Offset(1, -1)),
    Shadow(color: Color(0x94091A2B), offset: Offset(-1, 0)),
    Shadow(color: Color(0x94091A2B), offset: Offset(1, 0)),
    Shadow(color: Color(0x94091A2B), offset: Offset(-1, 1)),
    Shadow(color: Color(0x94091A2B), offset: Offset(0, 1)),
    Shadow(color: Color(0x94091A2B), offset: Offset(1, 1)),
    Shadow(color: Color(0x4D091A2B), offset: Offset(0, 3), blurRadius: 8),
  ];

  /// 当前行描边：字是白的 → 黑边；彩色字 → 白边。
  /// 阈值取 0.72 亮度：浅色主题里选过的色都会被 [highlightOnLight] 压到与
  /// 白底 4.5:1 以上（亮度远低于 0.72），只有默认白会落在这条线之上。
  static List<Shadow> activeEdgeFor(Color highlight) =>
      highlight.computeLuminance() > 0.72 ? activeEdgeOnWhite : activeEdge;
}
