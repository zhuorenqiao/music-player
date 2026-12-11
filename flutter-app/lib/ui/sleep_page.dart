// lib/ui/sleep_page.dart
//
// 休眠页（2026-11-23 新增）：页头 + 问候语 + 夜色播放卡 + 播放状线 +
// 分类页签（声景 / 摇篮 / 白噪）+ 单列声景表 + 页脚一句话。
//
// 版式沿用电台页那套，但夜色卡是模块自己的固定深蓝 + 月亮，**不随主题翻**：
// 浅色 / 换肤时页面其余部分照常跟 token 走，卡面仍是那块「另一个时空」。
// 卡面的流星（5 秒一轮、右上→左下）与 React `sleep-meteor-arc` 同一套参数。
// 与 React `src/components/SleepPage.tsx` 逐项对齐（尺寸 / 字号 / 圆角 / 间距），
// 改一处必须改另一处。
//
// 页签与声景表和电台页同一个组件（`tab_slide.dart` / React `TabSlide`）：
// 左右滑时整条行表跟着手指平移换一屏，点页签走同一段滑动 —— 两页的手势与
// 观感必须一致，别再各写一套。
//
// 页头右侧三颗：睡眠定时器（在「更多」抽屉里，2026-11-29 起从页头撤下）
// → 「电台」互跳 → 「音乐」回退 → 「更多」。
// 「电台」是这一页的邻居入口（另一枚在电台页，是「休眠」），两颗带壳的胶囊
// 共用 `page_link_chip.dart` 的 [PageLinkChip]。
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/breakpoints.dart';
import '../sleep/sleep_palette.dart';
import '../sleep/sleep_state.dart';
import '../sleep/sleep_track.dart';
import '../theme/app_tokens.dart';
import '../theme/theme_lookup.dart';
import 'kids_page_top_glass.dart';
import 'more_menu.dart';
import 'page_link_chip.dart';
import 'page_wash.dart';
import 'scroll_physics.dart';
import 'sleep_moon.dart';
import 'tab_slide.dart';

/// 播放卡圆角：与音乐页 / 电台页同一档（`--radius-xl`）。
const double _radius = 24;

/// 桌面版式：与电台页同一条 —— 2026-11-30 第三轮起通栏铺满窗口（只留页边），
/// 台表在桌面档拆成两列。

/// 桌面铺满时的左右页边（React `.sleep-page` 的 28px，满宽档 32）。
const double _desktopInset = 28;

/// 卡面上的星点：固定坐标（比例 + 直径 + 透明度），两端共用同一张表。
const List<({double x, double y, double size, double alpha})> _kStars = [
  (x: 0.07, y: 0.13, size: 1.6, alpha: 0.55),
  (x: 0.18, y: 0.08, size: 1.2, alpha: 0.40),
  (x: 0.31, y: 0.18, size: 1.9, alpha: 0.70),
  (x: 0.44, y: 0.07, size: 1.2, alpha: 0.45),
  (x: 0.58, y: 0.15, size: 1.5, alpha: 0.60),
  (x: 0.69, y: 0.06, size: 1.0, alpha: 0.35),
  (x: 0.12, y: 0.34, size: 1.2, alpha: 0.45),
  (x: 0.25, y: 0.30, size: 0.9, alpha: 0.30),
  (x: 0.38, y: 0.27, size: 1.4, alpha: 0.50),
  (x: 0.52, y: 0.33, size: 1.1, alpha: 0.40),
  (x: 0.66, y: 0.29, size: 1.7, alpha: 0.65),
  (x: 0.78, y: 0.38, size: 1.0, alpha: 0.35),
  (x: 0.09, y: 0.57, size: 0.9, alpha: 0.30),
  (x: 0.21, y: 0.51, size: 1.3, alpha: 0.50),
  (x: 0.35, y: 0.61, size: 1.0, alpha: 0.35),
  (x: 0.48, y: 0.48, size: 1.2, alpha: 0.45),
  (x: 0.62, y: 0.56, size: 0.8, alpha: 0.28),
  (x: 0.74, y: 0.63, size: 1.4, alpha: 0.45),
  (x: 0.88, y: 0.44, size: 1.1, alpha: 0.35),
];

class SleepPage extends StatefulWidget {
  const SleepPage({required this.onBack, this.onOpenRadio, super.key});

  /// 回音乐播放器（通常是 `Navigator.pop`；声景不停）。
  final VoidCallback onBack;

  /// 「电台」入口：整页切到电台页（由 home_page 接线）。为空时不显示这一颗
  /// —— 与 [AppHeader] 对可选入口的处理同一套，独立预览 / 测试不必摆一颗死按钮。
  final VoidCallback? onOpenRadio;

  @override
  State<SleepPage> createState() => _SleepPageState();
}

class _SleepPageState extends State<SleepPage> {
  /// 当前页签：进页面时跟着「正在播的声景」走，没播过就落在声景。
  late SleepCategory _active;

  @override
  void initState() {
    super.initState();
    _active =
        context.read<SleepState>().current?.category ?? SleepCategory.scape;
  }

  /// 换页签：页号交给 [TabSlide] 起一段滑动，这里只管当前是哪一类。
  void _selectTab(SleepCategory next) {
    if (next == _active) return;
    setState(() => _active = next);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final sleep = context.watch<SleepState>();
    final theme = watchThemeState(context);
    final hasBackdrop = theme?.isSangmo == true || theme?.isKids == true;
    final kids = theme?.isKids == true;
    return Scaffold(
      backgroundColor: hasBackdrop ? Colors.transparent : tokens.bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (kids)
            Positioned.fill(
              child: KidsPageTopGlass(dark: theme?.resolvedMode == 'dark'),
            ),
          PageWash(
            enabled: !hasBackdrop,
            // `body::before`：与音乐页同一张对角渐变，只是两端的色落在 token 上。
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [tokens.bgGradA, tokens.bgGradB],
            ),
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final desktop = isDesktop(width);
                  final wide = isWide(width);
                  // 满宽档（≥1680）页头这一排要和音乐页顶栏同一条线：那一档的外边距
                  // 是 32/28/32/32（`kUltraPadding`），不是 28/24（2026-11-30 报的
                  // 「大屏切页右上角按钮抖」就是这 4px）。
                  final ultra = isUltraWide(width);
                  final inset = ultra ? 32.0 : _desktopInset;
                  final insetTop = ultra ? 28.0 : 24.0;
                  // 2026-11-30 第三轮「铺满」：内容不再走 760 / 1304 / 1616 的版心，
                  // 通栏铺到窗口、只留页边（900~1679 = 28、满宽档 = 32），与 React
                  // `.sleep-page` 的 `padding: 24px 28px 28px`（满宽档 `28px 32px 32px`）
                  // 同档；页头品牌因此落在窗口左缘 28。
                  final padBottom = ultra ? 32.0 : 28.0;
                  // 右上角那一排贴**窗口**右上角（上缘 12、右侧 10）：与音乐页整卡
                  // 铺满后的顶栏同一口径。桌面用一层全窗宽的 Stack 把它绝对摆在窗口角
                  // —— 单纯平移进版心外会被 SingleChildScrollView 裁剪、也点不到。
                  final actions = _HeadActions(
                    onBack: widget.onBack,
                    onOpenRadio: widget.onOpenRadio,
                    narrow: false,
                  );
                  final body = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Header(
                        onBack: widget.onBack,
                        onOpenRadio: widget.onOpenRadio,
                        showActions: !desktop,
                      ),
                      _Greeting(desktop: desktop, wide: wide),
                      SizedBox(height: wide ? 26 : (desktop ? 24 : 20)),
                      _HeroCard(sleep: sleep, desktop: desktop, wide: wide),
                      const SizedBox(height: 14),
                      _StatusLine(sleep: sleep),
                      SizedBox(height: desktop ? 22 : 18),
                      TabSlide(
                        index: kSleepTabs.indexWhere(
                          (tab) => tab.id == _active,
                        ),
                        count: kSleepTabs.length,
                        onChanged: (next) => _selectTab(kSleepTabs[next].id),
                        tabs: _TabBar(active: _active, onChange: _selectTab),
                        builder: (next) => _SleepList(
                          tracks: sleepTracksOf(kSleepTabs[next].id),
                          sleep: sleep,
                          desktop: desktop,
                          wide: wide,
                          gap: isUltraWide(width) ? 72 : 56,
                        ),
                      ),
                      const SizedBox(height: 26),
                      const _FootLine(text: '晚安，好梦。'),
                    ],
                  );
                  // 内容短于视口时也必须贴顶：滚动视口本身撑满整屏，
                  // 页面不会「浮在半空」（与 React 的 top 对齐一致）。
                  return SingleChildScrollView(
                    key: const Key('sleep-scroll'),
                    physics: const SoftBouncingScrollPhysics(),
                    // 桌面把页边挪进里面的 Padding（Stack 要占满整窗，才放得下窗口角那一排）。
                    padding: desktop
                        ? EdgeInsets.zero
                        : EdgeInsets.fromLTRB(
                            16,
                            // 页头内容顶部内缩 18（与 Web 侧 `.app--sleep` 的
                            // `padding-top: calc(18px + env(safe-area-inset-top))` 同档）；
                            // 刘海 / 状态栏那截由外层 SafeArea 让出。
                            18,
                            16,
                            24 + MediaQuery.paddingOf(context).bottom,
                          ),
                    child: desktop
                        ? Stack(
                            children: [
                              Padding(
                                padding: EdgeInsets.fromLTRB(
                                  inset,
                                  insetTop,
                                  inset,
                                  padBottom,
                                ),
                                child: body,
                              ),
                              Positioned(top: 12, right: 10, child: actions),
                            ],
                          )
                        : body,
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 页头：左侧夜色 logo + 休眠 / SLEEP MODE；
/// 右侧睡眠定时器 + 「电台」互跳 + 音乐回退 + 更多。
class _Header extends StatelessWidget {
  const _Header({
    required this.onBack,
    required this.onOpenRadio,
    this.showActions = true,
  });

  final VoidCallback onBack;
  final VoidCallback? onOpenRadio;

  /// 桌面档这一排由外层 Stack 摆到窗口角，页头里不再放（见 `SleepPage.build`）。
  final bool showActions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final narrow = !isDesktop(MediaQuery.sizeOf(context).width);
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: SleepPalette.logoLine),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [SleepPalette.logoTop, SleepPalette.logoBottom],
            ),
            boxShadow: [
              BoxShadow(
                color: SleepPalette.moonHalo.withValues(alpha: 0.6),
                blurRadius: 26,
                spreadRadius: -10,
              ),
            ],
          ),
          alignment: Alignment.center,
          child: const SleepMoonIcon(size: 18, color: SleepPalette.moonHalo),
        ),
        const SizedBox(width: 10),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '助眠',
              style: TextStyle(
                fontSize: 15,
                height: 1.1,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.0,
                color: tokens.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'SLEEP MODE',
              style: TextStyle(
                fontSize: 10,
                height: 1.1,
                letterSpacing: 1.7,
                color: tokens.textFaint,
              ),
            ),
          ],
        ),
        const Spacer(),
        if (showActions)
          _HeadActions(
            onBack: onBack,
            onOpenRadio: onOpenRadio,
            narrow: narrow,
          ),
      ],
    );
  }
}

class _HeadActions extends StatelessWidget {
  const _HeadActions({
    required this.onBack,
    required this.onOpenRadio,
    required this.narrow,
  });

  final VoidCallback onBack;
  final VoidCallback? onOpenRadio;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    // 间距 8 与音乐页顶栏同一档（`AppHeader` 里那几个 `SizedBox(width: 8)`）——
    // 三页的右上角是同一排按钮，切页时不该看到间距变化。
    const gap = 8.0;
    final openRadio = onOpenRadio;
    final row = Row(
      key: const Key('sleep-head-actions'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (openRadio != null) ...[
          PageLinkChip(
            chipKey: const Key('sleep-radio-button'),
            semanticLabel: '打开电台页',
            label: '电台',
            onTap: openRadio,
            iconBuilder: (size, color) => CustomPaint(
              size: Size.square(size),
              painter: BroadcastPainter(color: color),
            ),
          ),
          SizedBox(width: gap),
        ],
        PageLinkChip(
          chipKey: const Key('sleep-back-button'),
          semanticLabel: '返回音乐播放器',
          label: '音乐',
          // 壳与「电台」同一套素壳：这一排入口不靠底色区分身份（见
          // page_link_chip.dart 顶部那条），颜色只在图标与文案上。
          narrowIconSize: 16,
          onTap: onBack,
          iconBuilder: (size, color) => CustomPaint(
            size: Size.square(size),
            painter: MusicNotePainter(color: color),
          ),
        ),
        SizedBox(width: gap),
        // 睡眠定时器 2026-11-29 起收进这里：一级菜单多一行「睡眠定时器」
        // （跑着时行尾写剩余 mm:ss），点开是与音乐页 / 电台页同一个二级抽屉。
        MoreMenu(
          showLibraryActions: false,
          showSleepTimer: true,
          iconOnly: narrow,
        ),
      ],
    );
    if (!narrow) return row;
    // 窄屏：页头左右各内缩 16，而 Web 这三颗贴视口右侧 10 —— 差的 6px 只挪绘制、
    // 不占排版，与音乐页顶栏同一落位（三颗图标 32×32、彼此 8px）。
    // 纵向同理只挪绘制：整组原本跟着 40px 品牌块居中（内容上内缩 18 → 中心 38），
    //  统一口径是**按钮上缘 12、图标中心 28**，所以整组上提 10px（38 - 28），
    //  三页切来切去不上下跳。
    return Transform.translate(offset: const Offset(6, -10), child: row);
  }
}

/// 问候语 + 大标题（与 React 的 `.sleep-greet` 同尺寸）。
class _Greeting extends StatelessWidget {
  const _Greeting({required this.desktop, required this.wide});

  final bool desktop;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: EdgeInsets.only(top: wide ? 34 : (desktop ? 30 : 26)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            sleepGreeting(DateTime.now().hour),
            style: TextStyle(
              fontSize: 13,
              height: 1.1,
              fontWeight: FontWeight.w500,
              letterSpacing: 1.4,
              color: tokens.accent,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '把今天，轻轻放下',
            style: TextStyle(
              fontSize: wide ? 38 : (desktop ? 34 : 30),
              height: 1.24,
              fontWeight: FontWeight.w500,
              letterSpacing: wide ? 1.6 : 1.2,
              color: tokens.text,
            ),
          ),
        ],
      ),
    );
  }
}

/// 大播放卡：没选过曲目时先拿目录第一首当门面，点一下就从它开始。
class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.sleep,
    required this.desktop,
    required this.wide,
  });

  final SleepState sleep;
  final bool desktop;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final track = sleep.current ?? kSleepFirstTrack;
    final tab = sleepTabOf(track.category);
    final playing = sleep.playing;
    final loading = sleep.loading;
    // 大屏卡面高度随视口抬一档（与 CSS `clamp(280px, 22vw, 420px)` 同值）
    final height = wide
        ? (MediaQuery.sizeOf(context).width * 0.22).clamp(280.0, 420.0)
        : (desktop ? 248.0 : 226.0);
    final inset = wide ? 30.0 : (desktop ? 22.0 : 18.0);
    final playSize = wide ? 66.0 : (desktop ? 58.0 : 52.0);
    final stemTop = wide ? 66.0 : (desktop ? 52.0 : 46.0);

    return Semantics(
      container: true,
      label: '当前声景：${track.name}',
      child: Container(
        key: const Key('sleep-art-card'),
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_radius),
          border: Border.all(color: SleepPalette.cardLine),
          color: SleepPalette.nightBottom,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final h = constraints.maxHeight;
            return Stack(
              children: [
                Positioned.fill(
                  child: _SleepArt(
                    playing: playing,
                    desktop: desktop,
                    wide: wide,
                  ),
                ),
                // 流星：只在正在播放时每 5 秒划一道，独立一层重绘
                Positioned.fill(
                  child: _Meteor(
                    playing: playing,
                    desktop: desktop,
                    wide: wide,
                  ),
                ),
                // 压一层底：文字落在这一层上，浅色模式也不会糊在月亮的亮部上。
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          SleepPalette.nightBottom.withValues(alpha: 0.0),
                          SleepPalette.nightBottom.withValues(alpha: 0.14),
                          SleepPalette.nightBottom.withValues(alpha: 0.48),
                          SleepPalette.nightBottom.withValues(alpha: 0.90),
                        ],
                        stops: const [0.10, 0.40, 0.68, 1.0],
                      ),
                    ),
                  ),
                ),
                // 顶部两行小字：左「此刻声景」，右英文角标
                Positioned(
                  top: wide ? 24 : (desktop ? 20 : 16),
                  left: inset,
                  right: inset,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '此刻声景',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: wide ? 11 : 10,
                            height: 1.1,
                            letterSpacing: wide ? 2.8 : 2.4,
                            color: SleepPalette.cardLabel,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        tab.en,
                        style: TextStyle(
                          fontSize: wide ? 11 : 10,
                          height: 1.1,
                          letterSpacing: wide ? 2.8 : 2.4,
                          color: SleepPalette.cardLabelDim,
                        ),
                      ),
                    ],
                  ),
                ),
                // 「播放头」：一根竖线 + 末端小点，在播时点亮成月金
                Positioned(
                  top: stemTop,
                  left: inset,
                  width: 1,
                  height: h * 0.44,
                  child: _PlayheadStem(
                    color: SleepPalette.moonHalo,
                    lit: playing,
                  ),
                ),
                // 底部：大字曲名 + 副标题（右侧留给圆形播放键）
                Positioned(
                  left: inset,
                  right: inset + playSize + 8,
                  bottom: wide ? 26 : inset,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        track.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: wide ? 36 : (desktop ? 30 : 26),
                          height: 1.16,
                          fontWeight: FontWeight.w500,
                          letterSpacing: wide ? 2.8 : (desktop ? 2.4 : 2.0),
                          color: SleepPalette.cardText,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        track.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          letterSpacing: 0.4,
                          color: SleepPalette.cardDetail,
                        ),
                      ),
                      if (sleep.error != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          sleep.error!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10.5,
                            height: 1.2,
                            color: SleepPalette.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Positioned(
                  right: inset,
                  bottom: wide ? 26 : inset,
                  child: _SleepPlayButton(
                    playing: playing,
                    loading: loading,
                    size: playSize,
                    onTap: () {
                      if (sleep.current == null) {
                        unawaited(sleep.tune(track));
                      } else {
                        unawaited(sleep.toggle());
                      }
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 播放头：竖线末端一枚小圆点（在播时更亮、带一圈微光）。
class _PlayheadStem extends StatelessWidget {
  const _PlayheadStem({required this.color, required this.lit});

  final Color color;
  final bool lit;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: Container(width: 1, color: color.withValues(alpha: 0.34)),
        ),
        Positioned(
          left: -2.5,
          bottom: -2.5,
          child: Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: lit ? 1.0 : 0.62),
              boxShadow: lit
                  ? [
                      BoxShadow(
                        color: color.withValues(alpha: 0.85),
                        blurRadius: 12,
                      ),
                    ]
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}

/// 播放状线：左侧状态（点 + 文案），右侧 REST / IDLE，底线一根发丝线。
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.sleep});

  final SleepState sleep;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final playing = sleep.playing;
    final status = sleep.loading
        ? '准备中'
        : (playing ? '正在播放' : (sleep.current != null ? '已暂停' : '还没开始'));
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      child: Row(
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: playing ? tokens.accent : tokens.textFaint,
            ),
          ),
          const SizedBox(width: 7),
          Text(
            status,
            style: TextStyle(
              fontSize: 11,
              height: 1.1,
              letterSpacing: 0.6,
              color: tokens.text.withValues(alpha: 0.62),
            ),
          ),
          const Spacer(),
          Text(
            playing ? 'REST' : 'IDLE',
            style: TextStyle(
              fontSize: 9,
              height: 1.1,
              letterSpacing: 1.8,
              color: playing ? tokens.accent : tokens.textFaint,
            ),
          ),
        ],
      ),
    );
  }
}

/// 分类页签：短名 + 曲目数，选中走 accent 与一根短下划线。
class _TabBar extends StatelessWidget {
  const _TabBar({required this.active, required this.onChange});

  final SleepCategory active;
  final ValueChanged<SleepCategory> onChange;

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktop(MediaQuery.sizeOf(context).width);
    return Padding(
      padding: EdgeInsets.only(top: desktop ? 22 : 18),
      child: Row(
        children: [
          for (final tab in kSleepTabs)
            Padding(
              padding: EdgeInsets.only(right: tab == kSleepTabs.last ? 0 : 24),
              child: _SleepTabButton(
                key: Key('sleep-tab-${tab.id.name}'),
                tab: tab,
                selected: tab.id == active,
                onTap: () => onChange(tab.id),
              ),
            ),
        ],
      ),
    );
  }
}

class _SleepTabButton extends StatelessWidget {
  const _SleepTabButton({
    required this.tab,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final SleepTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final count = sleepTracksOf(tab.id).length;
    return Semantics(
      button: true,
      selected: selected,
      label: '${tab.label} $count 段',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
        child: Container(
          padding: const EdgeInsets.only(bottom: 9),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 2,
                color: selected ? tokens.accent : Colors.transparent,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                tab.label,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.1,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.6,
                  color: selected ? tokens.text : tokens.textDim,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 9,
                  height: 1.1,
                  letterSpacing: 1.0,
                  color: selected
                      ? tokens.accent.withValues(alpha: 0.8)
                      : tokens.textFaint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 声景表：一列（窄屏 / 900~1279）或两列（≥1280，逐行先左后右）。
class _SleepList extends StatelessWidget {
  const _SleepList({
    required this.tracks,
    required this.sleep,
    required this.desktop,
    required this.wide,
    this.gap = 56,
  });

  final List<SleepTrack> tracks;
  final SleepState sleep;
  final bool desktop;
  final bool wide;

  /// 两列时的列距：1280 档 56、1680 档 72（与 CSS 同值）。
  final double gap;

  Widget _row(int index, {required bool firstRow}) {
    final track = tracks[index];
    return _SleepRow(
      key: Key('sleep-row-${track.id}'),
      track: track,
      selected: sleep.current?.id == track.id,
      live: sleep.current?.id == track.id && sleep.playing,
      desktop: desktop,
      wide: wide,
      topLine: !firstRow,
      onTap: () {
        if (sleep.current?.id == track.id) {
          unawaited(sleep.toggle());
        } else {
          unawaited(sleep.tune(track));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!wide) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < tracks.length; i++) ...[
            if (i > 0)
              Divider(height: 1, thickness: 1, color: context.tokens.border),
            _row(i, firstRow: i == 0),
          ],
        ],
      );
    }
    // 两列：按行成对排。IntrinsicHeight 让同行的两格等高，上沿线才对得齐。
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < tracks.length; i += 2)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _row(i, firstRow: i == 0)),
                SizedBox(width: gap),
                Expanded(
                  child: i + 1 < tracks.length
                      ? _row(i + 1, firstRow: i == 0)
                      : const SizedBox(),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 一行声景：52（大屏）/ 48（桌面）/ 44（窄屏）缩略方块 + 曲名 / 质地 + 右侧角标。
class _SleepRow extends StatelessWidget {
  const _SleepRow({
    required this.track,
    required this.selected,
    required this.live,
    required this.desktop,
    required this.onTap,
    this.wide = false,
    this.topLine = false,
    super.key,
  });

  final SleepTrack track;
  final bool selected;
  final bool live;
  final bool desktop;
  final bool wide;
  final bool topLine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final thumb = wide ? 52.0 : (desktop ? 48.0 : 44.0);
    final content = Semantics(
      button: true,
      selected: selected,
      label: '${track.name} ${track.detail}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: desktop ? 14 : 12),
          child: Row(
            children: [
              Container(
                width: thumb,
                height: thumb,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(
                    wide ? 14 : (desktop ? 13 : 12),
                  ),
                  border: Border.all(color: tokens.borderStrong),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [SleepPalette.cardArtFrom, SleepPalette.cardArtTo],
                  ),
                ),
                child: Stack(
                  children: [
                    const Center(
                      child: SleepMoonIcon(
                        size: 17,
                        color: SleepPalette.thumbMoon,
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 9,
                      child: Container(
                        width: 3,
                        height: 3,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: SleepPalette.star.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      track.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: wide ? 16 : 15,
                        height: 1.15,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.6,
                        color: selected ? tokens.accent : tokens.text,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      track.detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: wide ? 11.5 : 11,
                        height: 1.15,
                        letterSpacing: 0.2,
                        color: tokens.textDim,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (live)
                _EqualizerBars(color: tokens.accent)
              else
                Text(
                  '循环',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.1,
                    letterSpacing: 0.8,
                    color: tokens.textFaint,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (!topLine) return content;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: content,
    );
  }
}

/// 在播的三根均衡柱：只在「正在响」的那一行挂，减少动效时停在一帧。
class _EqualizerBars extends StatefulWidget {
  const _EqualizerBars({required this.color});

  final Color color;

  @override
  State<_EqualizerBars> createState() => _EqualizerBarsState();
}

class _EqualizerBarsState extends State<_EqualizerBars>
    with SingleTickerProviderStateMixin {
  static const List<double> _base = <double>[12, 7, 15];
  static const double _boxHeight = 15;

  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _beat.value = 0.28;
      _beat.stop();
    } else if (!_beat.isAnimating) {
      _beat.repeat();
    }
  }

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }

  double _factor(int index) {
    final phase = (_beat.value + index / 3.0) % 1.0;
    return 0.42 + 0.58 * (0.5 - 0.5 * math.cos(2 * math.pi * phase));
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _boxHeight,
      child: AnimatedBuilder(
        animation: _beat,
        builder: (context, _) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < _base.length; i++) ...[
                if (i > 0) const SizedBox(width: 3),
                Container(
                  width: 2,
                  height: _base[i] * _factor(i),
                  decoration: BoxDecoration(
                    color: widget.color.withValues(alpha: i == 1 ? 0.55 : 0.9),
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// 页脚：一句轻话，前面一根短横。
class _FootLine extends StatelessWidget {
  const _FootLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      children: [
        Container(
          width: 26,
          height: 1,
          color: tokens.accent.withValues(alpha: 0.34),
        ),
        const SizedBox(width: 10),
        Text(
          text,
          style: TextStyle(
            fontSize: 10.5,
            height: 1.2,
            letterSpacing: 1.6,
            color: tokens.textFaint,
          ),
        ),
      ],
    );
  }
}

/// 夜空卡：固定的深蓝渐变 + 右上光晕 + 月亮 + 三圈呼吸环 + 星点 + 流星。
class _SleepArt extends StatefulWidget {
  const _SleepArt({
    required this.playing,
    required this.desktop,
    required this.wide,
  });

  final bool playing;
  final bool desktop;
  final bool wide;

  @override
  State<_SleepArt> createState() => _SleepArtState();
}

class _SleepArtState extends State<_SleepArt>
    with SingleTickerProviderStateMixin {
  /// 与 React `sleep-breathe` 同一个时长：11 秒一圈，三道相位各差 1/3。
  late final AnimationController _breathe = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 11),
  );

  bool get _reduceMotion => MediaQuery.of(context).disableAnimations;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _SleepArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (_reduceMotion) {
      _breathe.stop();
      _breathe.value = 0;
      return;
    }
    if (widget.playing) {
      if (!_breathe.isAnimating) _breathe.repeat();
      return;
    }
    // 暂停 / 没播过：停在当前相位，三圈环仍留在画面里（与 React 的
    // `animation-play-state: paused` 同一套语义）。
    _breathe.stop();
  }

  @override
  void dispose() {
    _breathe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SleepArtPainter(
        desktop: widget.desktop,
        wide: widget.wide,
        breathe: _breathe,
      ),
    );
  }
}

class _SleepArtPainter extends CustomPainter {
  _SleepArtPainter({
    required this.desktop,
    required this.wide,
    required this.breathe,
  }) : super(repaint: breathe);

  final bool desktop;
  final bool wide;
  final Animation<double> breathe;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // 夜空底：固定三段深蓝，不随主题翻。
    final base = const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        SleepPalette.nightTop,
        SleepPalette.nightMid,
        SleepPalette.nightBottom,
      ],
      stops: [0.0, 0.55, 1.0],
    );
    canvas.drawRect(rect, Paint()..shader = base.createShader(rect));

    // 右上那团微光：全目录固定同一档蓝（与 React `SLEEP_CARD_ART.glowRgb` 同值），
    // 不随曲目换色 —— 播篝火时月亮旁不会再透出一团暖棕灰。
    final glowCenter = Offset(size.width * 0.80, size.height * 0.18);
    final glowRadius = size.shortestSide * 0.62;
    canvas.drawCircle(
      glowCenter,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            SleepPalette.cardGlow.withValues(alpha: 0.20),
            SleepPalette.cardGlow.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: glowCenter, radius: glowRadius)),
    );

    // 星点：固定坐标，不闪（动效留给月亮）。
    for (final star in _kStars) {
      canvas.drawCircle(
        Offset(size.width * star.x, size.height * star.y),
        star.size / 2,
        Paint()..color = SleepPalette.star.withValues(alpha: star.alpha),
      );
    }

    final moonSize = wide ? 132.0 : (desktop ? 96.0 : 88.0);
    final moonRight = wide ? 56.0 : (desktop ? 40.0 : 34.0);
    final moonTop = wide ? 68.0 : (desktop ? 62.0 : 56.0);
    final moonCenter = Offset(
      size.width - moonRight - moonSize / 2,
      moonTop + moonSize / 2,
    );

    // 呼吸环：从月亮边缘向外推，11 秒一轮；暂停时停在各自相位上。
    final phase = breathe.value;
    for (var i = 0; i < 3; i++) {
      final t = (phase + i / 3.0) % 1.0;
      final scale = 1 + 1.06 * t;
      final alpha = t < 0.66
          ? 0.4 - (0.4 - 0.14) * (t / 0.66)
          : 0.14 * (1 - (t - 0.66) / 0.34);
      if (alpha <= 0.004) continue;
      canvas.drawCircle(
        moonCenter,
        (moonSize / 2) * scale,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = SleepPalette.moonHalo.withValues(alpha: alpha),
      );
    }

    // 月亮的外光：CSS 的 box-shadow 用一层大范围的月金雾近似。
    canvas.drawCircle(
      moonCenter,
      moonSize * 0.78,
      Paint()
        ..shader =
            RadialGradient(
              colors: [
                SleepPalette.moonHalo.withValues(alpha: 0.30),
                SleepPalette.moonHalo.withValues(alpha: 0.12),
                SleepPalette.moonHalo.withValues(alpha: 0.0),
              ],
              stops: const [0.0, 0.55, 1.0],
            ).createShader(
              Rect.fromCircle(center: moonCenter, radius: moonSize * 0.78),
            ),
    );

    // 月亮本体：径向暖白，边缘落到淡金。
    final moonRect = Rect.fromCircle(center: moonCenter, radius: moonSize / 2);
    canvas.drawCircle(
      moonCenter,
      moonSize / 2,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.24, -0.36),
          colors: [
            SleepPalette.moonCore,
            SleepPalette.moonMid,
            SleepPalette.moonEdge,
          ],
          stops: [0.0, 0.52, 1.0],
        ).createShader(moonRect),
    );

    // 三枚环形山：只给月亮一点「表面」，太干净会像个灯泡。
    final moonLeft = moonCenter.dx - moonSize / 2;
    final moonTopEdge = moonCenter.dy - moonSize / 2;
    void crater(double left, double top, double diameter, Color color) {
      canvas.drawCircle(
        Offset(
          moonLeft + moonSize * left + moonSize * diameter / 2,
          moonTopEdge + moonSize * top + moonSize * diameter / 2,
        ),
        moonSize * diameter / 2,
        Paint()..color = color,
      );
    }

    crater(0.24, 0.30, 0.18, SleepPalette.craterStrong);
    crater(0.54, 0.54, 0.26, SleepPalette.craterSoft);
    crater(0.34, 0.68, 0.11, SleepPalette.craterStrong);

    // 底部压暗：卡面大字落在这一层上。
    final horizonRect = Rect.fromLTWH(
      0,
      size.height * 0.56,
      size.width,
      size.height * 0.44,
    );
    canvas.drawRect(
      horizonRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            SleepPalette.horizon.withValues(alpha: 0.0),
            SleepPalette.horizon,
          ],
        ).createShader(horizonRect),
    );
  }

  @override
  bool shouldRepaint(covariant _SleepArtPainter oldDelegate) =>
      oldDelegate.desktop != desktop ||
      oldDelegate.wide != wide ||
      oldDelegate.breathe != breathe;
}

/// 流星：每 5 秒从卡面右上（68% / 16%）沿一条极轻微的弧线掠向左下（16% / 58%），
/// 1.25 秒飞完、随后静默 3.75 秒。只在「正在播放」时点火 —— 暂停即收掉，
/// 重新起播从右上重新亮起。
/// 走位与收尾节奏取自 React `.sleep-art__meteor` / `sleep-meteor-arc`
/// （同一组关键帧，改一处必须改另一处）。
class _Meteor extends StatefulWidget {
  const _Meteor({
    required this.playing,
    required this.desktop,
    required this.wide,
  });

  final bool playing;
  final bool desktop;
  final bool wide;

  @override
  State<_Meteor> createState() => _MeteorState();
}

class _MeteorState extends State<_Meteor> with SingleTickerProviderStateMixin {
  /// 一轮 5 秒（与 CSS `animation: sleep-meteor-arc 5s linear infinite` 同周期）。
  late final AnimationController _arc = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _Meteor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    // 没在播 / 减少动效：停在「已经飞过去」的一帧，画面里什么都不留
    if (!widget.playing || MediaQuery.of(context).disableAnimations) {
      _arc.stop();
      _arc.value = 1;
      return;
    }
    if (!_arc.isAnimating) {
      // 重新起播：从右上重新点火，而不是接着半空里的旧相位
      _arc.value = 0;
      _arc.repeat();
    }
  }

  @override
  void dispose() {
    _arc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 单独一层：飞的那 1.25 秒每帧只重画这道光，不带着整张夜空一起刷。
    return RepaintBoundary(
      child: CustomPaint(
        painter: _MeteorPainter(
          arc: _arc,
          desktop: widget.desktop,
          wide: widget.wide,
        ),
      ),
    );
  }
}

class _MeteorPainter extends CustomPainter {
  _MeteorPainter({required this.arc, required this.desktop, required this.wide})
    : super(repaint: arc);

  final Animation<double> arc;
  final bool desktop;
  final bool wide;

  /// 起点 / 终点（卡面比例）：右上 68% / 16% → 左下 16% / 58%。
  static const Offset _from = Offset(0.68, 0.16);
  static const Offset _to = Offset(0.16, 0.58);

  /// 弧线控制点：比弦中再压低一点，走一条极轻微的抛物线
  /// （入口 19°、出口 9°，尾巴始终贴着当帧的切线）。与 CSS
  /// `.sleep-art__meteor i` 的七个 `--meteor-rot-*` 采样同一组角度。
  static const Offset _bow = Offset(0.40, 0.46);

  /// 5 秒一轮的节奏表：每行是（时刻, 走位进度, 尾长占比, 亮度），
  /// 与 CSS `sleep-meteor-arc` / `sleep-meteor-burn` 的关键帧逐项相同：
  /// 点火 → 11.5% 峰值（尾抽满） → 16% 开始收 → 25%（1.25 秒）燃尽归零。
  static const List<(double, double, double, double)> _keys = [
    (0.000, 0.00, 0.30, 0.00),
    (0.035, 0.12, 0.58, 0.50),
    (0.070, 0.30, 0.84, 0.86),
    (0.115, 0.55, 1.00, 1.00),
    (0.160, 0.78, 0.96, 0.90),
    (0.205, 0.93, 0.66, 0.50),
    (0.250, 1.00, 0.24, 0.00),
    (1.000, 1.00, 0.24, 0.00),
  ];

  /// 在节奏表里线性插值，取这一刻的（进度, 尾长, 亮度）。
  (double, double, double) _frameAt(double t) {
    final keys = _keys;
    for (var i = 1; i < keys.length; i++) {
      final next = keys[i];
      if (t <= next.$1) {
        final prev = keys[i - 1];
        final span = next.$1 - prev.$1;
        final f = span <= 0 ? 1.0 : (t - prev.$1) / span;
        return (
          prev.$2 + (next.$2 - prev.$2) * f,
          prev.$3 + (next.$3 - prev.$3) * f,
          prev.$4 + (next.$4 - prev.$4) * f,
        );
      }
    }
    final last = keys.last;
    return (last.$2, last.$3, last.$4);
  }

  /// 弧线上的点（二次贝塞尔，t 就是走位进度）。
  Offset _pointAt(double p, Size size) {
    final u = 1 - p;
    return Offset(
      size.width * (u * u * _from.dx + 2 * u * p * _bow.dx + p * p * _to.dx),
      size.height * (u * u * _from.dy + 2 * u * p * _bow.dy + p * p * _to.dy),
    );
  }

  /// 该点的切线方向（未归一化）。
  Offset _tangentAt(double p, Size size) {
    final u = 1 - p;
    return Offset(
      size.width * (2 * u * (_bow.dx - _from.dx) + 2 * p * (_to.dx - _bow.dx)),
      size.height * (2 * u * (_bow.dy - _from.dy) + 2 * p * (_to.dy - _bow.dy)),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final frame = _frameAt(arc.value);
    final progress = frame.$1;
    final tailPart = frame.$2;
    final alpha = frame.$3;
    if (alpha <= 0.004 || tailPart <= 0.01) return;

    final head = _pointAt(progress, size);

    // 拖尾顺着来路往回长：长度按节奏表伸缩（桌面 176 / 窄屏 146），
    // 粗细跟着卡面收（桌面 2 / 窄屏 1.6）。
    final maxTrail = wide ? 210.0 : (desktop ? 176.0 : 146.0);
    final thick = desktop ? 2.0 : 1.6;
    final tangent = _tangentAt(progress, size);
    final len = tangent.distance;
    if (len <= 0) return;
    final unit = tangent / len;
    final tail = head - unit * (maxTrail * tailPart);

    // 外圈柔光：同一条线加粗再糊开，别让整道线亮成一根灯管。
    canvas.drawLine(
      tail,
      head,
      Paint()
        ..strokeWidth = thick * 3.4
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4)
        ..shader = ui.Gradient.linear(tail, head, [
          const Color(0x00FFF5DA),
          const Color(0xFFFFF5DA).withValues(alpha: 0.20 * alpha),
        ]),
    );

    // 本体：星头亮、拖尾一路淡出（与 CSS 那条 90° 线性渐变同一组色标）。
    canvas.drawLine(
      tail,
      head,
      Paint()
        ..strokeWidth = thick
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true
        ..shader = ui.Gradient.linear(
          tail,
          head,
          [
            const Color(0x00FFF4D6),
            const Color(0xFFFFF4D6).withValues(alpha: 0.03 * alpha),
            const Color(0xFFFFF4D6).withValues(alpha: 0.14 * alpha),
            const Color(0xFFFFF4D6).withValues(alpha: 0.55 * alpha),
            const Color(0xFFFFFDF4).withValues(alpha: 0.98 * alpha),
          ],
          const [0.0, 0.28, 0.50, 0.78, 1.0],
        ),
    );

    // 星头：一枚亮核 + 一圈柔光（柔光用径向渐变，边缘别落成一颗灰珠子）。
    canvas.drawCircle(
      head,
      6,
      Paint()
        ..shader = ui.Gradient.radial(head, 6, [
          const Color(0xFFFFF6DE).withValues(alpha: 0.30 * alpha),
          const Color(0xFFFFF6DE).withValues(alpha: 0.0),
        ]),
    );
    canvas.drawCircle(
      head,
      1.5,
      Paint()..color = const Color(0xFFFFFDF6).withValues(alpha: alpha),
    );

    // 尾巴上的一点碎屑：骑在尾巴 62% 处，跟着尾长一起烧短
    canvas.drawCircle(
      head - unit * (maxTrail * tailPart * 0.62),
      0.6,
      Paint()..color = const Color(0xFFFFF8E6).withValues(alpha: 0.3 * alpha),
    );
  }

  @override
  bool shouldRepaint(covariant _MeteorPainter oldDelegate) =>
      oldDelegate.desktop != desktop ||
      oldDelegate.wide != wide ||
      oldDelegate.arc != arc;
}

/// 主角播放圆钮：月金实底 + 墨色图标。加载时只转一圈细环。
class _SleepPlayButton extends StatelessWidget {
  const _SleepPlayButton({
    required this.playing,
    required this.loading,
    required this.size,
    required this.onTap,
  });

  final bool playing;
  final bool loading;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: playing ? '暂停助眠声景' : '播放助眠声景',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: SleepPalette.playBg,
        shape: const CircleBorder(),
        elevation: 0,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: loading
                  ? SizedBox(
                      width: size * 0.35,
                      height: size * 0.35,
                      child: const CircularProgressIndicator(
                        strokeWidth: 1.6,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          SleepPalette.playInk,
                        ),
                      ),
                    )
                  : CustomPaint(
                      size: Size.square(size * 0.38),
                      painter: _PlayGlyphPainter(
                        playing: playing,
                        color: SleepPalette.playInk,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayGlyphPainter extends CustomPainter {
  const _PlayGlyphPainter({required this.playing, required this.color});

  final bool playing;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    if (playing) {
      final barWidth = size.width * 0.16;
      final barHeight = size.height * 0.62;
      final top = (size.height - barHeight) / 2;
      for (final left in [size.width * 0.30, size.width * 0.54]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, top, barWidth, barHeight),
            Radius.circular(barWidth / 2),
          ),
          paint,
        );
      }
      return;
    }
    final path = Path()
      ..moveTo(size.width * 0.36, size.height * 0.20)
      ..lineTo(size.width * 0.36, size.height * 0.80)
      ..lineTo(size.width * 0.78, size.height * 0.50)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _PlayGlyphPainter oldDelegate) =>
      oldDelegate.playing != playing || oldDelegate.color != color;
}
