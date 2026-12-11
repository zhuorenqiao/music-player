// lib/ui/glass_control.dart
//
// 卡面透明度与毛玻璃（M3 T7）：对译 React `src/components/GlassControl.tsx`。
//
//   ┌────────────────────┐
//   │ 透明  ├────●───┤ 40% │  ← 写 ThemeState.cardTransparency
//   │ 磨砂  ├────●───┤ 70% │  ← 写 ThemeState.cardFrost
//   └────────────────────┘
//
// 水滴按钮（T 右侧 26×26，aria-label「卡面透明度与毛玻璃」）点开向上弹的
// 面板；点面板以外收起、Esc 收起（捕获语义在 Flutter 侧由「浮层路由 +
// barrierDismissible」天然等价——面板用 Overlay 挂，点外关闭由
// _ExternalTapClose 监听实现）。
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/breakpoints.dart';
import '../theme/app_tokens.dart';
import '../theme/theme_state.dart';
import 'tool_panel.dart';

/// 值域上限（glass.tsx:17 的 MAX_GLASS_TRANSPARENCY）。
const int kMaxGlassTransparency = 100;

/// 面板宽度（`_GlassPanel` 的 `width: 220`）。
const double kGlassPanelWidth = 220;

/// 卡面透明度与毛玻璃的控制入口（水滴按钮 + 弹出面板）。
class GlassControl extends StatefulWidget {
  const GlassControl({super.key, this.side = ToolPanelSide.above});

  /// 面板往哪边弹：控制条上那排向上，歌词页右上角向下。
  final ToolPanelSide side;

  @override
  State<GlassControl> createState() => _GlassControlState();
}

class _GlassControlState extends State<GlassControl> {
  final OverlayPortalController _portal = OverlayPortalController();
  final GlobalKey _anchorKey = GlobalKey();

  /// 已进 dispose：展开态要 setState，而 dispose 里也会走 `_removeOverlay`。
  bool _disposed = false;

  void _toggle() {
    if (_entry != null) {
      _removeOverlay();
    } else {
      _showOverlay();
    }
  }

  OverlayEntry? _entry;

  void _showOverlay() {
    final box = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final pos = box.localToGlobal(Offset.zero);
    // 落位交给 toolPanelPosition：控制条那排向上弹（偏左 40px，面板比按钮
    // 宽），歌词页右上角向下弹（以按钮中心对齐）。
    final place = toolPanelPosition(
      anchor: pos,
      anchorWidth: box.size.width,
      anchorHeight: box.size.height,
      panelWidth: kGlassPanelWidth,
      viewport: MediaQuery.sizeOf(context),
      side: widget.side,
      leftBias: -40,
    );
    _entry = OverlayEntry(
      builder: (context) => Stack(
        children: [
          // 点面板以外收起（GlassControl.tsx:44-48 的捕获监听对译——
          // 全屏阻挡层，面板自身的事件不会冒到这里）。
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _removeOverlay,
            ),
          ),
          Positioned(
            left: place.left,
            top: place.top,
            bottom: place.bottom,
            child: Material(
              color: Colors.transparent,
              child: _GlassPanel(onClose: _removeOverlay),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_entry!);
    // 展开态要换描边与底色（CSS 的 `[aria-expanded="true"]`）。
    setState(() {});
  }

  void _removeOverlay() {
    final had = _entry != null;
    _entry?.remove();
    _entry = null;
    if (had && !_disposed && mounted) setState(() {});
  }

  @override
  void dispose() {
    _disposed = true;
    _removeOverlay();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // 颜色不自己定：与顶栏右上角那三颗图标（月亮 / 电台 / 更多）同一条算式 ——
    // 暗色纯白、浅色 `tokens.text`（见 header.dart 的 `ink`）。从前它吃
    // accentLight，换皮肤 / 切主题会变橙变蓝，跟顶栏那排对不上。
    final ink = tokens.brightness == Brightness.dark
        ? Colors.white
        : tokens.text;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) => const SizedBox.shrink(),
      child: Semantics(
        button: true,
        label: '卡面透明度与毛玻璃',
        child: GestureDetector(
          key: _anchorKey,
          behavior: HitTestBehavior.opaque,
          onTap: _toggle,
          // 26×26 的命中区、**不带按钮壳**（无描边 / 无底色 / 无圆角），
          // 与「T」一致：只留图标。
          // 颜色跟顶栏右上角那三颗图标同一档（`ink`，见上）。
          child: ToolTriggerChrome(
            child: Icon(
              Icons.water_drop_outlined,
              size: 17,
              color: ink,
            ),
          ),
        ),
      ),
    );
  }
}

/// 两行滑杆面板（GlassControl.tsx:59-104 逐字：透明 / 磨砂，`%` 文案）。
class _GlassPanel extends StatelessWidget {
  const _GlassPanel({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final state = context.watch<ThemeState>();
    final radius = BorderRadius.circular(kRadiusLg);
    return GestureDetector(
      // 拖滑杆别让手势冒泡到页面（React 版 onPointerDown stopPropagation 对译）。
      onTap: () {},
      child: Container(
        width: kGlassPanelWidth,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: tokens.borderStrong),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [tokens.sheetA, tokens.sheetB],
          ),
          boxShadow: tokens.shadowCard,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _GlassRow(
              label: '透明',
              value: state.transparency,
              onChanged: state.setTransparency,
            ),
            const SizedBox(height: 10),
            _GlassRow(
              label: '磨砂',
              value: state.frost,
              onChanged: state.setFrost,
            ),
          ],
        ),
      ),
    );
  }
}

/// 一行滑杆：标签 + 滑轨 + 百分比（aria-valuetext = `${v}%`）。
class _GlassRow extends StatelessWidget {
  const _GlassRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      children: [
        SizedBox(
          width: 34,
          child: Text(
            label,
            style: TextStyle(fontSize: 12.5, color: tokens.textDim),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              activeTrackColor: tokens.accent,
              inactiveTrackColor: tokens.progressTrack,
              thumbColor: tokens.sliderThumb,
              overlayColor: tokens.accentSoft,
              // 拖滑杆时**不弹百分比气泡**：面板右侧那格 `40%` 一直在显示当前值，
              // 气泡再弹一次既盖住面板上沿、又挡手指。与睡眠定时器、歌词字号
              // 两根滑杆同一处置（都写 ShowValueIndicator.never）。
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Slider(
              value: value.toDouble(),
              min: 0,
              max: kMaxGlassTransparency.toDouble(),
              divisions: kMaxGlassTransparency,
              // label 仍保留：它同时是 Slider 的语义值（读屏念 `40%`，
              // spec §14 滑块语义），只是不再画成气泡。
              label: '$value%',
              onChanged: (v) => onChanged(v.round()),
            ),
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            '$value%',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 11.5,
              color: tokens.textFaint,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
