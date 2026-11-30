// lib/ui/panel.dart
//
// 播放列表 / 最近播放面板（T28）：对译 `src/App.tsx:678-830` 与
// `src/styles/app.css` 的 `.panel*` 一族（:1350-1730）。
//
//   ┌───────────────────────────────────────────────┐
//   │ (播放列表)  (最近)                        [×] │  ← 固定行
//   │ (🔍 搜索歌名                            ×)    │  ← 固定行，36 高
//   │ 2 首 · 总时长 07:32                           │  ← 固定行
//   │ [常驻提示条：被拦 / 熔断 + 继续播放]           │  ← 固定行，位置在列表之上
//   │ ┌───────────────────────────────────────────┐ │
//   │ │ 列表（播放列表 tab / 最近 tab 共用这块）   │ │  ← 唯一可伸缩的区域
//   │ └───────────────────────────────────────────┘ │
//   └───────────────────────────────────────────────┘
//
// 四条硬约束：
//   1. **一个搜索框管两个 tab，只搜歌名**。输入即时回显，过滤值走
//      [LibraryState.effectiveKeyword]（200ms 防抖后的生效值）：播放列表按
//      [LibraryState.filteredTracks]，最近按条目标题，折叠规则同一份；清空立刻
//      生效，所以「删到空」不会先闪一帧空态。
//   2. **统计行跟着生效值走**：过滤时 `找到 N 首 · 共 M 首`，否则
//      `M 首 · 总时长 mm:ss`。用原始输入判断会让统计行比列表早一拍跳变。
//   3. **错误常驻在列表上方**：自动播放被拦 / 全列表失败这类事不该用会消失的
//      toast；熔断时只留文案（自动跳已停手，没有可重试的目标）。
//   4. **空态只是说明**：两行文字居中，无虚线框、无图标（见 [EmptyState]）。
//
// 只做布局与接线：没有 Scaffold、没有路由，T29 的弹层直接复用同一个 [Panel]。
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/breakpoints.dart';
import '../core/format_time.dart';
import '../library/recent_store.dart' show formatRelativeTime, kRecentLimit;
import '../playback/track.dart';
import '../state/cover_state.dart';
import '../state/library_state.dart';
import '../state/media_refresh_state.dart';
import '../state/panel_controller.dart';
import '../state/player_state.dart';
import '../state/recent_state.dart';
import '../theme/app_tokens.dart';
import '../theme/theme_state.dart';
import 'autoplay_gate.dart';
import 'empty_state.dart';
import 'fused_card.dart';
import 'glass_frost.dart';
import 'recent_row.dart';
import 'auto_hide_scrollbar.dart';
import 'track_row.dart';

/// 播放列表 / 最近播放面板。
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    this.onClose,
    this.tickerEnabled = true,
    this.flush = false,
    this.coverPath = '',
    this.frostLevel = 0,
  });

  /// 收起按钮；弹层里才有（侧栏里面板是常驻的，不需要收起）。
  final VoidCallback? onClose;

  /// 音柱 ticker 开关。弹层在后台保留面板（offstage）时由 T29 传 false：
  /// 看不见的面板不该继续按 60fps 走动画。侧栏里恒为 true。
  final bool tickerEnabled;

  /// 弹层里的那一版（`.panel--sheet`，app.css:1673-1685）：卡片外观全剥掉
  /// —— 弹层自己已经画了 `sheet-a→sheet-b` 的卡面、顶部圆角与描边，
  /// 面板再画一层就会叠出「卡里套卡」的两道边。
  final bool flush;

  /// 玻璃后垫的封面路径（React `Panel` 用 `useCover(current)` 拿 `panelCover`，
  /// App.tsx:594/:692-694）。由 [HomePage] 注入；纯展示 / 测试不传即空串。
  final String coverPath;

  /// 磨砂强度（ThemeState.frostLevel）。0 = 不挂磨砂层（零开销）。
  ///
  /// 由调用方注入而不是本件 `watch<ThemeState>()`：面板自己已经 watch 了
  /// glassLevel，再挂一层会把每帧的重建面扩大；保持「无 provider 也能画」的
  /// 既有契约（与 `GlassFrostLayer` 一致）。
  final double frostLevel;

  /// 「舒适高度」下限。低于它就切到 [Panel] 的兜底布局（整块可滚）。
  ///
  /// 固定行本身就要 130 上下：表头 38 + 10 + 搜索 36 + 8 + 统计 ~20，
  /// 还要放得下一行列表。比这更矮的窗口里硬摆 Column 只会把内容裁掉
  /// （800×600 的窗口就是这么挤出来的），所以改由外层滚动兜住。
  static const double minComfortableHeight = 240;

  /// 兜底布局里给列表的固定高度：列表在这块里自己滚，外层滚冒出来的其余行。
  static const double compactBodyHeight = 240;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final library = context.watch<LibraryState>();
    final player = context.watch<PlayerState>();
    final recent = context.watch<RecentState>();
    final tab = context.select<PanelController, PanelTab>((c) => c.tab);
    final controller = context.read<PanelController>();
    // `busy` 走 select：整批刷新期间进度通知很密，但按钮只需要在这一个布尔
    // 翻面时重建；其余通知交给 CoverState 自己按 5 首合并。
    final refreshing = context.select<MediaRefreshState, bool>(
      (state) => state.busy,
    );
    final mediaRefresh = context.read<MediaRefreshState>();
    final notice = player.circuitOpen || player.blockedMessage != null
        ? PanelNotice(
            message: player.circuitOpen
                ? '连续多首无法播放，已停止自动切歌'
                : player.blockedMessage!,
            actionLabel: player.circuitOpen ? null : '继续播放',
            onAction: player.circuitOpen
                ? null
                : () => unawaited(player.userGesture()),
          )
        : null;
    final body = TickerMode(
      enabled: tickerEnabled,
      child: switch (tab) {
        PanelTab.playlist => _PlaylistBody(
          library: library,
          player: player,
          cover: context.watch<CoverState>(),
        ),
        PanelTab.recent => _RecentBody(
          recent: recent,
          library: library,
          player: player,
          cover: context.watch<CoverState>(),
        ),
      },
    );
    // 固定行：表头 / 搜索 / 统计 / 常驻提示。高度不吃伸缩，收缩的只有列表。
    final fixed = <Widget>[
      _Header(
        tab: tab,
        onTab: (next) => controller.tab = next,
        playlistCount: library.tracks.length,
        recentCount: recent.entries.length,
        onClose: onClose,
        refreshing: refreshing,
        canRefresh: library.tracks.isNotEmpty,
        onRefresh: () => unawaited(mediaRefresh.refreshAll()),
      ),
      const SizedBox(height: 10),
      const _SearchBox(),
      // 搜索框 → 统计行：CSS 是 `.panel { gap: 10px }` + `.panel__count
      // { margin-top: -4px }` → 净 6px；这里给 5 是因为 Flutter 的 Text 行盒
      // 比浏览器多 1px 的上留白，落到的**字形顶边**才是 React 那条线（200px）。
      const SizedBox(height: 5),
      const _StatsRow(),
      ?notice,
    ];
    // M3 T7：面板卡面 alpha 按 glassLevel 缩放（.panel 与 .player 同一套）。
    // React 的 `.panel` 直接用 `--card-a/--card-b`（app.css:1434-1439），不是
    // panel-a/panel-b；这两个 token 是**不透明**的，透明度滑杆在面板上会失效。
    final glass = context.watch<ThemeState>().glassLevel;
    final content = LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < minComfortableHeight) {
          // 兜底：固定行摆不下时整块可滚，任何一项都不被裁掉
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...fixed,
                SizedBox(height: compactBodyHeight, child: body),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...fixed,
            Expanded(child: body),
          ],
        );
      },
    );
    // 弹层版（`.panel--sheet`）：不画卡面，只留内容（padding 也换成弹层那套）。
    if (flush) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
        child: content,
      );
    }
    // 融合卡里：卡面 chrome 与磨砂层都归外层那张整卡（[FusedCard]），本面板
    // 只留内容与内边距 —— 留住 18/16 是因为竖线要跟内容区留同样的上下余量。
    //
    // 桌面档 CSS 是 `.panel { padding: 18px 16px }`，但那 18 是在 1px 边框
    // **之内**（`box-sizing: border-box`）；[FusedCard] 的边框用 DecoratedBox
    // 画在盒内、不吃布局，所以这里上下补 1px（19）才能让表头/搜索/统计三行
    // 与 React 落在同一条像素线上（2026-11-28 用户报的「三处没对齐」）。
    if (FusedCardScope.isFused(context)) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 19, 16, 19),
        child: content,
      );
    }
    final card = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kRadiusXl),
        border: Border.all(color: tokens.border),
        // 卡面渐变由 GlassFrostLayer 画（要压在磨砂膜/色雾之下，见 glass_frost.dart）
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
      child: content,
    );
    // M3 D.6：CSS 里 `.player::before` 与 `.panel::before` 是**同一套**磨砂膜
    // （app.css:461-477），播放卡已经包了 GlassFrostLayer，面板此前漏了这一层。
    // 用同一个组件包住整卡，视觉与强度公式逐字一致；frost==0 时它原样返回
    // child，零开销。
    return GlassFrostLayer(
      coverPath: coverPath,
      frostLevel: frostLevel,
      glassLevel: glass,
      colorA: tokens.cardA,
      colorB: tokens.cardB,
      // `.panel { background: linear-gradient(170deg, …) }`（app.css:1434-1439）
      gradientDegrees: 170,
      child: card,
    );
  }
}

/// 表头：两颗 tab 共用一颗药丸容器（`.panel__tabs`）+ 重新获取 + 可选的收起按钮。
///
/// 高度 38（30 的 tab + 上下 3 内边距 + 1 描边）：过滤 / 切 tab 都不许改变
/// 这一行的高度（列表才是收缩的那一块）。
class _Header extends StatelessWidget {
  const _Header({
    required this.tab,
    required this.onTab,
    required this.playlistCount,
    required this.recentCount,
    this.onClose,
    required this.onRefresh,
    required this.refreshing,
    required this.canRefresh,
  });

  final PanelTab tab;
  final ValueChanged<PanelTab> onTab;

  /// 两颗 tab 上的计数（`.panel__tab-count`）：播放列表首数 / 最近记录条数。
  final int playlistCount;
  final int recentCount;
  final VoidCallback? onClose;

  /// 「重新获取封面与歌词」：恒在（桌面侧栏也有），列表为空时禁用。
  final VoidCallback onRefresh;
  final bool refreshing;
  final bool canRefresh;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      key: const Key('panel-header'),
      children: [
        // `.panel__tabs`（app.css:1483-1491）：inline-flex + 3 padding + 1 描边，
        // 底色 `--tint-1`，里面的两颗 tab 只隔 2px。
        Container(
          key: const Key('panel-tabs'),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: tokens.border),
            color: tokens.tint1,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in PanelTab.values) ...[
                if (item != PanelTab.values.first) const SizedBox(width: 2),
                _TabButton(
                  key: Key('panel-tab-${item.name}'),
                  label: item == PanelTab.playlist ? '播放列表' : '最近',
                  count: item == PanelTab.playlist
                      ? playlistCount
                      : recentCount,
                  selected: item == tab,
                  onTap: () => onTab(item),
                  tokens: tokens,
                ),
              ],
            ],
          ),
        ),
        const Spacer(),
        _RefreshButton(
          onRefresh: onRefresh,
          busy: refreshing,
          enabled: canRefresh,
          tokens: tokens,
        ),
        if (onClose != null) ...[
          const SizedBox(width: 8),
          _CloseButton(onClose: onClose!, tokens: tokens),
        ],
      ],
    );
  }
}

/// 「重新获取封面与歌词」：40 的圆形描边热区（`.panel__refresh`，
/// `app.css:1916-1933`），busy 时图标自转，禁用时整颗 0.5 透明。
///
/// 尺寸必须是 40：它的高度决定 `.panel__head` 那一行的高度（tabs 只有 38），
/// 表头行高差 2 会把下面两行（搜索 / 统计）的纵向位置一起带偏 —— 2026-11-28
/// 用户截图里「表头那行比 React 高 2px」正是这里少画的这一圈。
class _RefreshButton extends StatefulWidget {
  const _RefreshButton({
    required this.onRefresh,
    required this.busy,
    required this.enabled,
    required this.tokens,
  });

  final VoidCallback onRefresh;
  final bool busy;
  final bool enabled;
  final AppTokens tokens;

  /// `.panel__refresh { width: 40px; height: 40px }`。
  static const double size = 40;

  @override
  State<_RefreshButton> createState() => _RefreshButtonState();
}

class _RefreshButtonState extends State<_RefreshButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (widget.busy) _spin.repeat();
  }

  @override
  void didUpdateWidget(_RefreshButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.busy == oldWidget.busy) return;
    if (widget.busy) {
      _spin.repeat();
    } else {
      _spin.stop();
      _spin.value = 0;
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && !widget.busy;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '重新获取全部歌曲的封面与歌词',
      excludeSemantics: true,
      onTap: enabled ? widget.onRefresh : null,
      child: Tooltip(
        message: '重新获取封面与歌词',
        child: Opacity(
          // `.panel__refresh:disabled { opacity: 0.5 }`（app.css:1950-1953）
          opacity: enabled || widget.busy ? 1 : 0.5,
          child: InkWell(
            key: const Key('panel-refresh'),
            onTap: enabled ? widget.onRefresh : null,
            customBorder: const CircleBorder(),
            child: Container(
              width: _RefreshButton.size,
              height: _RefreshButton.size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: widget.tokens.border),
              ),
              child: Center(
                child: RotationTransition(
                  turns: _spin,
                  child: CustomPaint(
                    // `.panel__refresh .icon { width: 16px; height: 16px }`
                    size: const Size(16, 16),
                    painter: _RefreshGlyphPainter(
                      color: widget.tokens.textDim,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「重新获取」的图标：React `App.tsx` 的 `RefreshIcon` —— viewBox 24×24、
/// 描边 1.8、圆端，两段路径：
///   * `M20 11a8 8 0 1 1-2.6-5.9`：圆心 (12,11)、r=8 的圆弧，从 0° 顺时针
///     转过 312.5° 收在 (17.4,5.1)（缺口留在右上那一小段）；
///   * `M20 4v7h-7`：缺口处那个「⌐」直角（竖 20,4→20,11、横 20,11→13,11）。
/// 从前这里用的是 `Icons.refresh`：字形是另一种箭头画法（圆头三角接在弧端），
/// 16px 下与 React 那颗「G 形缺口 + 直角」差得很明显（用户 2026-11-28 截图）。
class _RefreshGlyphPainter extends CustomPainter {
  const _RefreshGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final arc = Path()
      ..moveTo(20 * s, 11 * s)
      ..arcToPoint(
        Offset(17.4 * s, 5.1 * s),
        radius: Radius.circular(8 * s),
        largeArc: true,
        clockwise: true,
      );
    canvas.drawPath(arc, stroke);
    canvas.drawPath(
      Path()
        ..moveTo(20 * s, 4 * s)
        ..lineTo(20 * s, 11 * s)
        ..lineTo(13 * s, 11 * s),
      stroke,
    );
  }

  @override
  bool shouldRepaint(_RefreshGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 一颗 tab：选中项铺强调色渐变、字 `--accent-ink`；未选中只有悬停才浮一层
/// `--tint-2` 并把字抬到 `--text`（`.panel__tab` 一族，app.css:1493-1533）。
class _TabButton extends StatefulWidget {
  const _TabButton({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    required this.tokens,
    super.key,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final AppTokens tokens;

  @override
  State<_TabButton> createState() => _TabButtonState();
}

class _TabButtonState extends State<_TabButton> {
  bool _hovering = false;

  /// `.panel__tab[aria-selected="true"]` 的三段色（app.css:1595-1599）：
  /// `accent 40% 混白 → accent（60%）→ accent 76% 混黑`。
  List<Color> _selectedColors(AppTokens tokens) => [
    Color.lerp(Colors.white, tokens.accent, 0.4)!,
    tokens.accent,
    Color.lerp(Colors.black, tokens.accent, 0.76)!,
  ];

  /// 选中项的「底」：深色只留 160° 渐变（由 [_TabPillPainter] 按真实盒宽
  /// 画，见那边的注释），浅色覆写成 `--surface-2` 平涂；两种模式共用同一圈
  /// accent 投影（app.css:3840-3845，与 `.theme-seg__item[aria-pressed]`
  /// 是同一条规则）。
  BoxDecoration _selectedDecoration(AppTokens tokens, bool light) {
    return BoxDecoration(
      borderRadius: BorderRadius.circular(999),
      color: light ? tokens.surface2 : null,
      boxShadow: [
        light
            // 0 8px 18px -14px rgba(24, 42, 60, 0.45)
            ? BoxShadow(
                color: tokens.shadowPop.first.color.withValues(alpha: 0.45),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final light = tokens.brightness == Brightness.light;
    // 选中：`--accent-ink` 字（浅色换 `--accent-light`）；未选中：`--text-dim`。
    final ink = widget.selected
        ? (light ? tokens.accentLight : tokens.accentInk)
        : (_hovering ? tokens.text : tokens.textDim);
    final decoration = widget.selected
        ? _selectedDecoration(tokens, light)
        : BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: _hovering ? tokens.border : null,
          );

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      // 计数只报数、不并进 label：label 是无障碍口径里的稳定文案
      //（README 与 m1_smoke_test 逐字对齐）。React 那颗 button 的可访问名
      // 是「播放列表18」，这里拆成 label + value 对读屏是同一句话。
      value: '${widget.count}',
      excludeSemantics: true,
      onTap: widget.onTap,
      // MouseRegion 必须在 Semantics **内层**：`_TabButton` 自己的 renderObject
      // 得是这颗语义节点 —— 冒烟用例从 Key 往上取节点，中间隔一层代理就会
      // 落到整张面板的合并节点上。
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(999),
          // 悬停底色自己画在 decoration 上（选中项也要能改字色），
          // 所以不让 InkWell 再叠一层 overlay。
          hoverColor: Colors.transparent,
          child: Container(
            height: 30,
            decoration: decoration,
            // 渐变必须铺满整颗胶囊（含左右 13 的内边距），所以画在
            // CustomPaint 上、内容再叠在它里面。
            child: CustomPaint(
              painter: widget.selected && !light
                  ? _TabPillPainter(colors: _selectedColors(tokens))
                  : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 13),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                    // `.panel__tab-count`：10.5 / 等宽数字 / 0.72 透明
                    const SizedBox(width: 6),
                    Text(
                      '${widget.count}',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: ink.withValues(alpha: 0.72),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 选中 tab 的 160° 渐变底。
///
/// 为什么不能直接给 Container 一个 `LinearGradient`：CSS 的渐变线过盒心、
/// 长度是盒子在该方向上的投影（88×30 的胶囊约 58px），端点常落在盒外；
/// Flutter 的 `Alignment` 端点则被**解到盒内**（±1 = 盒子边），等于把渐变
/// 线压短成「左上→右下」的对角线，左端出现一大片惨白、右端提前压黑 ——
/// 正是用户截图里「选中的胶囊一半发白、跟 Web 的实心绿不一样」的来路。
/// [cssLinearGradientPoints] 按真实尺寸算端点，这里只负责照着画。
class _TabPillPainter extends CustomPainter {
  const _TabPillPainter({required this.colors});

  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final points = cssLinearGradientPoints(size, 160);
    final paint = Paint()
      ..shader = ui.Gradient.linear(points.start, points.end, colors, const [
        0,
        0.6,
        1,
      ]);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(size.height / 2),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(_TabPillPainter oldDelegate) =>
      !listEquals(oldDelegate.colors, colors);
}

/// 收起按钮（弹层里才有）：视觉 28，语义文案固定「收起播放列表」。
class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onClose, required this.tokens});

  final VoidCallback onClose;
  final AppTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '收起播放列表',
      excludeSemantics: true,
      onTap: onClose,
      child: Tooltip(
        message: '收起',
        child: InkWell(
          key: const Key('panel-close'),
          onTap: onClose,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 28,
            height: 28,
            child: Icon(Icons.close, size: 16, color: tokens.textDim),
          ),
        ),
      ),
    );
  }
}

/// 搜索框的放大镜：React `App.tsx` 的 `SearchIcon` —— viewBox 24×24、
/// 描边 1.9、圆端，圆 `cx=10.8 cy=10.8 r=6.3` + 手柄 (15.5,15.5)→(20,20)。
/// `.panel__search-icon .icon` 是 15×15，与 Flutter 这颗同尺寸。
class _SearchGlyphPainter extends CustomPainter {
  const _SearchGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(Offset(10.8 * s, 10.8 * s), 6.3 * s, stroke);
    canvas.drawLine(Offset(15.5 * s, 15.5 * s), Offset(20 * s, 20 * s), stroke);
  }

  @override
  bool shouldRepaint(_SearchGlyphPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 搜索框：36 高胶囊，聚焦时描边转 `accentLine`；清空按钮只在有输入时出现。
class _SearchBox extends StatefulWidget {
  const _SearchBox();

  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
  }

  void _onFocusChanged() => setState(() {});

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final library = context.watch<LibraryState>();
    return Container(
      height: 36,
      padding: const EdgeInsets.fromLTRB(12, 0, 8, 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: _focus.hasFocus ? tokens.accentLine : tokens.border,
        ),
        // `.panel__search { background: var(--tint-1) }`，
        // `:focus-within { background: var(--tint-2) }`（app.css:1633-1651）。
        // 这里之前压根没铺底色，搜索框跟面板同色，双端并排一眼就能看出来。
        // `--tint-2` 在 token 表里叫 [AppTokens.border]。
        color: _focus.hasFocus ? tokens.border : tokens.tint1,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 15,
            height: 15,
            child: CustomPaint(
              painter: _SearchGlyphPainter(color: tokens.textFaint),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            // 读屏名固定「搜索歌名」：占位文字用自绘的 hint（`ExcludeSemantics`
            // 掉它自己的文字语义），否则 InputDecorator 会把 hintText 也并进
            // label，读屏会念两遍同一句。
            child: Semantics(
              label: '搜索歌名',
              child: TextField(
                key: const Key('panel-search'),
                controller: library.searchController,
                focusNode: _focus,
                cursorColor: tokens.accent,
                textAlignVertical: TextAlignVertical.center,
                // 主题的 `bodyLarge` 带 `height`（≈1.5）：Flutter 默认把多出来的
                // 行距全加在基线上方，字就被压到盒子中线下面约 4px，放大镜反而
                // 显得高半头（2026-11-28 用户截图）。`height: 1` + 强制 strut
                // 把这一行收成字号本身，居中之后与 React 的 input 对齐。
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1,
                  leadingDistribution: TextLeadingDistribution.even,
                  color: tokens.text,
                ),
                strutStyle: const StrutStyle(
                  fontSize: 12.5,
                  height: 1,
                  leadingDistribution: TextLeadingDistribution.even,
                  forceStrutHeight: true,
                ),
                // 输入即时回显；生效值（过滤）由 LibraryState 防抖 200ms
                onChanged: (value) => library.keyword = value,
                decoration: InputDecoration(
                  hint: ExcludeSemantics(
                    child: Text(
                      '搜索歌名',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1,
                        leadingDistribution: TextLeadingDistribution.even,
                        color: tokens.textFaint,
                      ),
                    ),
                  ),
                  isCollapsed: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ),
          if (library.keyword.isNotEmpty)
            Semantics(
              button: true,
              label: '清空搜索',
              excludeSemantics: true,
              onTap: () => library.keyword = '',
              child: InkWell(
                key: const Key('panel-search-clear'),
                onTap: () => library.keyword = '',
                customBorder: const CircleBorder(),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.close, size: 14, color: tokens.textFaint),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 统计行：未过滤 `M 首 · 总时长 mm:ss`，过滤中 `找到 N 首 · 共 M 首`。
class _StatsRow extends StatelessWidget {
  const _StatsRow();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final library = context.watch<LibraryState>();
    final total = library.tracks.length;
    final text = library.effectiveKeyword.isEmpty
        ? '$total 首 · 总时长 ${formatTotal(library.totalSeconds.toDouble())}'
        : '找到 ${library.filteredTracks.length} 首 · 共 $total 首';
    // 固定行高：列表再长也只让列表滚，别把统计行按比例挤扁裁字。
    // 下边距是面板 gap 10（`.panel { gap: 10px }`）：统计行与列表之间也是 10。
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11.5,
          color: tokens.textFaint,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 播放列表 tab。
class _PlaylistBody extends StatefulWidget {
  const _PlaylistBody({
    required this.library,
    required this.player,
    required this.cover,
  });

  final LibraryState library;
  final PlayerState player;
  final CoverState cover;

  @override
  State<_PlaylistBody> createState() => _PlaylistBodyState();
}

class _PlaylistBodyState extends State<_PlaylistBody> {
  /// ListView 与 RawScrollbar 共用的 controller（两者必须是同一个，
  /// 否则鼠标悬停滚动条时会抛「no ScrollPosition attached」）。
  final ScrollController _controller = ScrollController();

  @override
  void initState() {
    super.initState();
    // 打开播放列表就把正在播放的那首滚到可视区中间（原版 `src/App.tsx:671-689`）。
    // 只在挂载时执行：弹层每次打开都是新挂载、切回「播放列表」标签也是新挂载，
    // 正好对上原版那两条触发路径（弹层打开 / 页面载入、tab 切回 playlist）。
    // 刻意**不跟**当前曲目变化联动 —— 播放中自动切歌时，用户正在往下翻的
    // 列表不该被拽走。
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerOnCurrent());
  }

  /// 把当前行滚到列表垂直中间。
  ///
  /// 偏移按「行高恒定」算（[kTrackRowExtent]）：列表是懒建的，滚出屏幕的行
  /// 根本没有 Element，`ensureVisible` 对它们无从下手；而每行高度固定，
  /// `index * kTrackRowExtent` 就是行顶，不需要等它被建出来。
  void _centerOnCurrent() {
    if (!mounted || !_controller.hasClients) {
      return;
    }
    final currentId = widget.library.currentId;
    if (currentId == null) {
      return;
    }
    final tracks = widget.library.filteredTracks;
    final index = tracks.indexWhere((track) => track.id == currentId);
    // 被搜索关键词滤掉 / 列表里没有这一首：没有目标行，保持在原位
    if (index < 0) {
      return;
    }
    final position = _controller.position;
    final centered =
        index * kTrackRowExtent -
        (position.viewportDimension - kTrackRowExtent) / 2;
    _controller.jumpTo(
      math.max(0.0, math.min(centered, position.maxScrollExtent)),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    final cover = widget.cover;
    final tracks = library.filteredTracks;
    if (tracks.isEmpty) {
      // 两种空态：列表本来就没有歌 vs 搜索没命中（原版分开写文案）
      return library.tracks.isEmpty
          ? const EmptyState(title: '播放列表是空的', hint: '点击「添加音乐」，或把音频文件拖到页面上')
          : EmptyState(
              title: '没有找到《${library.keyword.trim()}》',
              hint: '换个关键词试试',
            );
    }
    return GestureOwnedRegion(
      // 原版 `closest('.btn--play, .panel__list')` 里的那半句（`src/App.tsx:1562`）：
      // 这一块的每一行自己就会播放（`playAt`），pointer-down 不再被网关
      // 当成「任意手势」重复花额度（终审 R7）。
      // M3 T14：auto-hide 滚动条（900ms 收起、只认用户滚动）。
      child: AutoHideScrollbar(
        controller: _controller,
        child: ListView.builder(
          key: const Key('playlist-list'),
          controller: _controller,
          padding: EdgeInsets.zero,
          // 行高恒定（[kTrackRowExtent]）：懒建的列表只有在 itemExtent 给定
          // 时**首帧**就知道真实的总高度，`maxScrollExtent` 才不是「只算出
          // 已建那几行」的估值 —— 否则打开面板时的居中会被裁到第一屏内。
          itemExtent: kTrackRowExtent,
          itemCount: tracks.length,
          itemBuilder: (context, index) {
            final track = tracks[index];
            return TrackRow(
              key: ValueKey<String>(track.id),
              title: track.title,
              artistLine: _artistLine(track),
              duration: formatTime(track.duration),
              // M2b T10：在线匹配的封面进 resolver（matchedCovers 优先于
              // 内嵌 cover 是错的 —— 内嵌优先，见 CoverState 的一级判据；
              // 传内嵌路径进去由 resolver 统一裁）。
              coverPath: cover.coverForDisplay(
                cover: track.cover,
                artist: track.artist,
                title: track.title,
                trackId: track.id,
              ),
              coverArtist: track.artist,
              coverTitle: track.title,
              active: library.currentId == track.id,
              playing: widget.player.playing,
              broken: track.broken,
              onPlay: () => unawaited(widget.player.playTrack(track.id)),
              onRemove: () => unawaited(library.removeTrack(track.id)),
            );
          },
        ),
      ),
    );
  }

  /// 副行：`歌手 · 专辑`，缺哪段就少哪段（与原版 join(' · ') 一致）。
  static String _artistLine(Track track) =>
      [track.artist, track.album].where((part) => part.isNotEmpty).join(' · ');
}

/// 最近播放 tab：26 高的说明行 + 列表 / 空态。
///
/// 搜索框同样管这个 tab（原版 `visibleRecent`，App.tsx:601-603）：按条目标题
/// 过滤，关键词折叠规则与播放列表一致；空态因此有四种 —— 没有记录 / 关键词
/// 没命中。顶部说明行与「清空历史」的禁用态读**未过滤**的条目：历史还在，
/// 只是当前关键词看不到，清空按钮不该跟着变灰。
class _RecentBody extends StatefulWidget {
  const _RecentBody({
    required this.recent,
    required this.library,
    required this.player,
    required this.cover,
  });

  final RecentState recent;
  final LibraryState library;
  final PlayerState player;
  final CoverState cover;

  @override
  State<_RecentBody> createState() => _RecentBodyState();
}

class _RecentBodyState extends State<_RecentBody> {
  /// ListView 与 RawScrollbar 共用的 controller（同 _PlaylistBodyState）。
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final recent = widget.recent;
    final library = widget.library;
    final entries = recent.entries;
    final keyword = library.effectiveKeyword;
    final visible = keyword.isEmpty
        ? entries
        : entries
              .where((entry) => entry.title.toLowerCase().contains(keyword))
              .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 26,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '按播放时间排序，最多保留 $kRecentLimit 首',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: tokens.textFaint),
                ),
              ),
              TextButton(
                key: const Key('recent-clear'),
                onPressed: entries.isEmpty
                    ? null
                    : () => unawaited(recent.clear()),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: tokens.textDim,
                  disabledForegroundColor: tokens.textFaint,
                ),
                child: const Text('清空历史', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
        ),
        Expanded(
          // 四种空态：没有记录 vs 关键词没命中（后者只在「有记录但都被滤掉」
          // 时出现，文案与播放列表的搜索空态逐字相同）
          child: entries.isEmpty
              ? const EmptyState(title: '还没有播放记录', hint: '播放过的歌会自动出现在这里')
              : visible.isEmpty
              ? EmptyState(
                  title: '没有找到《${library.keyword.trim()}》',
                  hint: '换个关键词试试',
                )
              : AutoHideScrollbar(
                  controller: _controller,
                  child: ListView.builder(
                    key: const Key('recent-list'),
                    controller: _controller,
                    padding: EdgeInsets.zero,
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final entry = visible[index];
                      return RecentRow(
                        key: ValueKey<String>(entry.id),
                        title: entry.title,
                        artist: entry.artist,
                        relativeTime: formatRelativeTime(entry.at),
                        duration: formatTime(entry.duration),
                        // M2b T10：最近条目同走 resolver（最近播放与封面
                        // 显示层的联动 —— spec §17「最近播放打磨」）。
                        coverPath: widget.cover.coverForDisplay(
                          cover: entry.cover,
                          artist: entry.artist,
                          title: entry.title,
                          trackId: entry.id,
                        ),
                        coverTitle: entry.title,
                        inPlaylist: entry.inPlaylist,
                        active: library.currentId == entry.id,
                        // 已失效的记录不静默失败：给一条提示，绝不假装播放
                        onTap: () => entry.inPlaylist
                            ? unawaited(widget.player.playTrack(entry.id))
                            : library.toastMissingInPlaylist(),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

/// 常驻提示条：被拦 / 熔断。位置在列表之上，内容 12.5 的 `dangerInk`。
///
/// [actionLabel] 为 null 时只显示文案（熔断：自动跳已停手，没有可重试目标）。
class PanelNotice extends StatelessWidget {
  const PanelNotice({
    required this.message,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: tokens.dangerSoft,
        border: Border.all(color: tokens.dangerLine),
        borderRadius: BorderRadius.circular(kRadiusMd),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: tokens.dangerInk,
              ),
            ),
          ),
          if (actionLabel != null) ...[
            const SizedBox(width: 10),
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                foregroundColor: tokens.dangerInk,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(color: tokens.dangerLine),
                ),
              ),
              child: Text(actionLabel!, style: const TextStyle(fontSize: 12)),
            ),
          ],
        ],
      ),
    );
  }
}
