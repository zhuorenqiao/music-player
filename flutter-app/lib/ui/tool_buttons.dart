// lib/ui/tool_buttons.dart
//
// 两颗工具按钮成组：对译 React `src/App.tsx` 的 `ToolButtons`。
//
//   ┌──────────────────────────────┐
//   │ T │ 💧                      │  ← 26px 小按钮，间隔 8px
//   └──────────────────────────────┘
//
// 简约与沉浸模式都排在控制条里、音谱条上方，弹层统一**向上**弹。
// [ToolPanelSide] 仍供电台 / 休眠页复用，页面可以按需指定方向。
//
// 闹钟（睡眠定时器）原先也在这排第三颗；2026-11-29 起收进顶栏「更多」菜单
// （`DrawerMenu` 的 `showSleepTimer` → 二级抽屉），这一排只留与「当前视图」
// 直接相关的两颗。
import 'package:flutter/material.dart';

import 'glass_control.dart';
import 'lyric_color_button.dart';
import 'tool_panel.dart';

/// 两颗工具按钮成组。
class ToolButtons extends StatelessWidget {
  const ToolButtons({super.key, this.side = ToolPanelSide.above});

  /// 弹层展开方向。
  final ToolPanelSide side;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        LyricColorButton(side: side),
        const SizedBox(width: 8),
        GlassControl(side: side),
      ],
    );
  }
}
