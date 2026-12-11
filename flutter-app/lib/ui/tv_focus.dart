// lib/ui/tv_focus.dart
//
// 电视焦点壳：给「用鼠标 / 手指点」的控件补一个遥控器能到的焦点节点。
//
// 为什么不是简单套一层 InkWell：
//   1. 现有控件的点击行为在 InkWell 里（`_TransportButton` / `TrackRow`），
//      自己再套一层 Focus 会把焦点节点和 InkWell 的节点分成两颗 —— 确认键
//      落到外层时，InkWell 收不到 ActivateIntent。这里把**同一颗** FocusNode
//      交给调用方，由调用方塞进 InkWell.focusNode，确认键才真的等于点击。
//   2. 电视上必须看得见「现在选中了谁」。InkWell 默认的 focusColor 只是一层
//      很淡的填充，3 米外几乎看不见；调用方拿到 focused 布尔后自己画描边 /
//      外发光（控制条是圆钮描边，曲目行是圆角描边）。
//
// 只在电视模式用：桌面有鼠标，焦点描边反而多余（`DeviceProfile.isTv` 为假
// 时调用方传 autofocus=false、不画 ring 即可，见各调用点）。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/device_profile.dart';

/// 把一颗 [FocusNode] 暴露给 builder 的焦点壳。
///
/// builder 每帧都会拿到 `focused`：调用方据此换描边 / 外发光。焦点变化只
/// setState 这一层，不重建整页。
///
/// **确认键自己接**：[onActivate] 非空时，遥控器 OK（`select`）/ 回车 / 小键盘
/// 回车会直接调它。不能让 InkWell 去接 —— InkWell 的 ActivateIntent 依赖它
/// 自己的 Focus 节点，而这里已经有一颗更外层的节点；同一个节点给两层 Focus
/// 用会触发 Flutter 的 "child into a parent of itself"。所以电视上 InkWell
/// 必须 `canRequestFocus: false`（见两个调用点），只由这一层收 OK 键。
class TvFocus extends StatefulWidget {
  const TvFocus({
    required this.builder,
    this.autofocus = false,
    this.debugLabel,
    this.onActivate,
    super.key,
  });

  /// 拿到焦点节点与「是否聚焦」，由调用方构造真正的控件。
  final Widget Function(BuildContext context, FocusNode node, bool focused)
  builder;

  /// 首帧是否自动抢焦点（电视上给播放键用）。
  final bool autofocus;

  /// 遥控器确认键触发的动作（一般就是那颗按钮的 onTap）。
  final VoidCallback? onActivate;

  final String? debugLabel;

  @override
  State<TvFocus> createState() => _TvFocusState();
}

class _TvFocusState extends State<TvFocus> {
  late final FocusNode _node = FocusNode(debugLabel: widget.debugLabel);
  bool _focused = false;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final onActivate = widget.onActivate;
    if (!DeviceProfile.isTv || onActivate == null) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.select &&
        key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    onActivate();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _node,
      // 桌面不抢焦点节点：留着 InkWell 自己那套 Tab / Enter 行为，
      // 这里只当一层「不参与遍历」的观察层（focused 永远为 false，不画描边）。
      canRequestFocus: DeviceProfile.isTv,
      skipTraversal: !DeviceProfile.isTv,
      autofocus: widget.autofocus,
      onKeyEvent: _onKeyEvent,
      onFocusChange: (value) {
        if (!mounted || value == _focused) return;
        setState(() => _focused = value);
        // 焦点走到列表下方看不见的行时，把它滚进来。电视上没有「手指滑动」，
        // 看不见就是按不到。没有 Scrollable 祖先时 ensureVisible 不做事。
        if (value) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !context.mounted) return;
            if (Scrollable.maybeOf(context) == null) return;
            Scrollable.ensureVisible(
              context,
              duration: const Duration(milliseconds: 220),
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            );
          });
        }
      },
      child: Builder(
        builder: (context) => widget.builder(context, _node, _focused),
      ),
    );
  }
}
