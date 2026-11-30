// lib/ui/sleep_timer_drawer.dart
//
// 「更多」菜单里的睡眠定时器：二级抽屉（与「换肤」同层、同宽、同一套 240ms
// 右侧滑入）。2026-11-29 起音乐页控制条那排不再挂闹钟，这里是全页唯一的定时器
// 入口 —— 一级菜单那一行（`drawer_menu.dart` 的 `showSleepTimer`）点开后先收
// 一级、等它收完再弹这一层。
//
// 内容只有一张表单卡（对译 React `.sleep-timer__card`）：卡面与 `.menu-row`
// 一族同源（`--tint-1` 底 / 1px 描边 / 14 圆角 / 13-14 内边距），里面复用
// `sleep_timer_button.dart` 的 [SleepTimerForm]（roomy 档：开始按钮撑满整行、
// 40 高）—— 浮层与抽屉两处控件同构，改一处两边一起变。
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/sleep_timer_state.dart';
import '../theme/app_tokens.dart';
import 'drawer_shell.dart';
import 'sleep_timer_button.dart' show SleepTimerForm, minutesForPosition;

/// 抽屉宽度：与一级菜单同档（Web `.drawer__panel--narrow` 是 `min(288px, 82vw)`）。
const double kSleepTimerDrawerWidth = 288;

/// 睡眠定时器二级抽屉。
class SleepTimerDrawer extends StatefulWidget {
  const SleepTimerDrawer({super.key});

  @override
  State<SleepTimerDrawer> createState() => _SleepTimerDrawerState();
}

class _SleepTimerDrawerState extends State<SleepTimerDrawer> {
  /// 即将设定的分钟数（滑杆与自定义输入共用这一个值）。
  int _minutes = kSleepTimerDefaultMinutes;

  /// 自定义输入框里的原始文本（可能为空或越界，所以和 [_minutes] 分开存）。
  String _custom = '$kSleepTimerDefaultMinutes';

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return DrawerPanel(
      baseWidth: kSleepTimerDrawerWidth,
      viewportFraction: 0.82,
      title: '睡眠定时器',
      hint: '到点自动暂停音乐、电台与睡眠声景',
      closeLabel: '关闭睡眠定时器',
      gap: 0,
      onClose: () => Navigator.of(context).maybePop(),
      children: [
        Container(
          key: const Key('sleep-timer-card'),
          padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
          decoration: BoxDecoration(
            color: tokens.tint1,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: menuCardBorder(tokens)),
          ),
          child: SleepTimerForm(
            roomy: true,
            minutes: _minutes,
            custom: _custom,
            onSlide: (position) {
              final next = minutesForPosition(position);
              setState(() {
                _minutes = next;
                _custom = '$next';
              });
            },
            onCustomChanged: (text) {
              setState(() {
                _custom = text;
                final parsed = int.tryParse(text.trim());
                if (parsed != null &&
                    parsed >= kSleepTimerMinMinutes &&
                    parsed <= kSleepTimerMaxMinutes) {
                  _minutes = parsed;
                }
              });
            },
            onStart: () {
              context.read<SleepTimerState>().start(_minutes);
              Navigator.of(context).maybePop();
            },
            onCancel: () {
              context.read<SleepTimerState>().cancel();
              Navigator.of(context).maybePop();
            },
          ),
        ),
      ],
    );
  }
}

/// 打开睡眠定时器抽屉。宿主与一级抽屉同一套：右缘滑入 240ms、遮罩可点、Esc 可关。
void showSleepTimerDrawer(BuildContext context) {
  final tokens = context.tokens;
  showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭睡眠定时器',
    barrierColor: scrimColor(tokens),
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (context, animation, secondaryAnimation) => const SafeArea(
      minimum: EdgeInsets.all(kDrawerMargin),
      child: Align(
        alignment: Alignment.topRight,
        child: SleepTimerDrawer(),
      ),
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}
