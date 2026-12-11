// lib/ui/radio_page.dart
//
// 电台页（2026-11-20 重构）：问候语 + 大标题 → 一张铺满整宽的播放卡 → 播放状线 →
// **分类页签**（音乐台 / 交通台 / 网络电台）→ 单列行表 → 页脚一句话。
//
// 「所属分类」写在播放卡顶部那行小字里（`传统 FM · 音乐台`），换台时跟着换；
// 下方页签只负责筛台表，两者共用 `radioTabOf()` 那一份分类元数据。
// 页签与台表这一块支持左右滑：整条行表跟着手指平移，像微信里换一屏那样
// 左边出画、右边进来，跟手推、松手补齐；点页签也走同一段滑动 —— 见
// `tab_slide.dart`（与 React `TabSlide.tsx` 同一套口径）。
//
// 在播时大卡上的同心环会一圈圈慢慢向外扩散（暂停就冻在原地，不跳回）；
// 列表缩略图不参与 —— 40px 里再扩散只会像噪点。
//
// 颜色一个都不写死：全部走 [AppTokens]，换肤 / 明暗切换时整页跟着翻。
// 与 React `src/components/RadioPage.tsx` 逐项对齐（文案、尺寸、圆角、字号、间距），
// 改一处必须改另一处。
//
// 页头右侧三颗：睡眠定时器（在「更多」抽屉里，2026-11-29 起从页头撤下）
// → 「休眠」互跳 → 「音乐」回退 → 「更多」。
// 「休眠」是这一页的邻居入口（另一枚在休眠页，是「电台」），两颗带壳的胶囊
// 共用 `page_link_chip.dart` 的 [PageLinkChip]。
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/breakpoints.dart';
import '../radio/radio_station.dart';
import '../radio/radio_state.dart';
import '../theme/app_tokens.dart';
import '../theme/theme_lookup.dart';
import 'kids_page_top_glass.dart';
import 'more_menu.dart';
import 'page_link_chip.dart';
import 'page_wash.dart';
import 'scroll_physics.dart';
import 'sleep_moon.dart';
import 'tab_slide.dart';

/// 播放卡圆角：与音乐页那张卡同档（`--radius-xl`）。
const double _radius = 24;

/// 桌面版式：2026-11-30 第三轮起整页**通栏铺满**窗口，只留页边（900~1679 = 28、
/// 满宽档 = 32），右上角那排按钮贴窗口角 12/10；台表在桌面档拆成两列。
/// （原 760 / 1304 / 1616 的版心已随「铺满」放开，对应 React 侧同一处 CSS。）
///
/// 滑动的阈值 / 时长都在 `tab_slide.dart` 里（电台与休眠共用一份）。

class RadioPage extends StatefulWidget {
  const RadioPage({required this.onBack, this.onOpenSleep, super.key});

  /// 回音乐播放器（通常是 `Navigator.pop`；电台不停流）。
  final VoidCallback onBack;

  /// 「休眠」入口：整页切到休眠页（由 home_page 接线）。为空时不显示这一颗
  /// —— 与 [AppHeader] 对可选入口的处理同一套，独立预览 / 测试不必摆一颗死按钮。
  final VoidCallback? onOpenSleep;

  @override
  State<RadioPage> createState() => _RadioPageState();
}

class _RadioPageState extends State<RadioPage> {
  /// 当前页签：进页面时跟着「正在收听的台」走，没台就落在音乐台。
  late RadioCategory _active;

  @override
  void initState() {
    super.initState();
    _active =
        context.read<RadioState>().current?.category ?? RadioCategory.music;
  }

  /// 换页签：页号交给 [TabSlide] 起一段滑动，这里只管当前是哪一类。
  void _selectTab(RadioCategory next) {
    if (next == _active) return;
    setState(() => _active = next);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final radio = context.watch<RadioState>();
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
                  // 满宽档（≥1680）页头这一排要和音乐页顶栏落在同一条线上：
                  // 那一档的外边距是 32/28/32/32（`kUltraPadding`），不是 28/24。
                  // 2026-11-30 用户报「大屏切页时右上角按钮抖」—— 差的就是这 4px
                  // （x 差 4、y 差 4：1772/26 对 1768/30）。
                  final ultra = isUltraWide(width);
                  final inset = ultra ? 32.0 : kLongPageInset;
                  final insetTop = ultra ? 28.0 : 24.0;
                  // 2026-11-30 第三轮「铺满」：内容不再走 760 / 1304 / 1616 的版心，
                  // 而是通栏铺到窗口、只留页边（900~1679 = 28、满宽档 = 32），
                  // 与 React `.radio-page` 的 `padding: 24px 28px 28px`（满宽档
                  // `28px 32px 32px`）同档。页头品牌因此落在窗口左缘 28。
                  final padBottom = ultra ? 32.0 : 28.0;
                  // 右上角那一排贴**窗口**右上角（上缘 12、右侧 10），与音乐页整卡
                  // 铺满后的顶栏、与小屏同一口径。它和页头品牌不在同一列里：桌面用
                  // 一层全窗宽的 Stack 把它绝对摆到窗口角 —— 平移进版心外的做法会被
                  // SingleChildScrollView 的裁剪和命中测试卡住（点不到）。
                  final actions = _HeadActions(
                    onBack: widget.onBack,
                    onOpenSleep: widget.onOpenSleep,
                    narrow: false,
                  );
                  final body = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Header(
                        onBack: widget.onBack,
                        onOpenSleep: widget.onOpenSleep,
                        showActions: !desktop,
                      ),
                      _Greeting(desktop: desktop, wide: wide),
                      SizedBox(height: wide ? 26 : (desktop ? 24 : 20)),
                      _HeroCard(radio: radio, desktop: desktop, wide: wide),
                      const SizedBox(height: 14),
                      _StatusLine(radio: radio),
                      SizedBox(height: desktop ? 22 : 18),
                      TabSlide(
                        index: radioTabs().indexWhere(
                          (tab) => tab.id == _active,
                        ),
                        count: radioTabs().length,
                        onChanged: (next) => _selectTab(radioTabs()[next].id),
                        tabs: _TabBar(active: _active, onChanged: _selectTab),
                        builder: (next) => _StationList(
                          stations: radioStationsOf(radioTabs()[next].id),
                          radio: radio,
                          desktop: desktop,
                          wide: wide,
                          gap: isUltraWide(width) ? 72 : 56,
                        ),
                      ),
                      const SizedBox(height: 26),
                      _FootLine(text: '让声音，慢一点。'),
                    ],
                  );
                  return SingleChildScrollView(
                    key: const Key('radio-scroll'),
                    // iOS 橡皮筋手感，但触边回弹压浅、放软：5000px/s 甩到底
                    // 从 122px 收到 46px，首帧位移不再跳一大截
                    //（细节见 scroll_physics.dart 的注释）。
                    physics: const SoftBouncingScrollPhysics(),
                    // 桌面把页边挪到里面的 Padding（Stack 要占满整窗，才放得下窗口角的那一排）；
                    // 窄屏仍是 16 的页边。
                    padding: desktop
                        ? EdgeInsets.zero
                        : EdgeInsets.fromLTRB(
                            16,
                            // 页头内容顶部内缩 18（与 Web 侧 `.app--radio` 的
                            // `padding-top: calc(18px + env(safe-area-inset-top))` 同档）；
                            // 刘海 / 状态栏那截由外层 SafeArea 让出。
                            18,
                            16,
                            24 + MediaQuery.paddingOf(context).bottom,
                          ),
                    child: desktop
                        // 通栏铺满（只留页边）+ 贴在窗口角的那一排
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

/// 右上角那一组：睡眠定时器 + 「休眠」互跳 + 「音乐」回退 + 「更多」。
///
/// 这一组就是页头行尾的普通内容：跟着页面一起滚，滚进视口就看得见、滚出去就看不
/// 见 —— 与 Web 端同一个意思（那边也只是页头里的 `.radio-head__actions`），不做
/// 常驻浮层、也不做「上滑隐藏 / 下滑显示」的淡出。
/// 间距按 [narrow] 分档（窄屏 8px、宽屏 10px），窄屏只留图标。
class _HeadActions extends StatelessWidget {
  const _HeadActions({
    required this.onBack,
    required this.onOpenSleep,
    required this.narrow,
  });

  final VoidCallback onBack;
  final VoidCallback? onOpenSleep;
  final bool narrow;

  @override
  Widget build(BuildContext context) {
    // 间距 8 与音乐页顶栏同一档（`AppHeader` 里那几个 `SizedBox(width: 8)`）——
    // 三页的右上角是同一排按钮，切页时不该看到间距变化。
    const gap = 8.0;
    final openSleep = onOpenSleep;
    final row = Row(
      key: const Key('radio-head-actions'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (openSleep != null) ...[
          PageLinkChip(
            chipKey: const Key('radio-sleep-button'),
            semanticLabel: '打开助眠页',
            label: '助眠',
            narrowIconSize: 16,
            onTap: openSleep,
            iconBuilder: (size, color) =>
                SleepMoonIcon(size: size, color: color),
          ),
          SizedBox(width: gap),
        ],
        PageLinkChip(
          chipKey: const Key('radio-back-button'),
          semanticLabel: '返回音乐播放器',
          label: '音乐',
          // 壳与「助眠」同一套素壳：这一排入口不靠底色区分身份（见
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
        // （跑着时行尾写剩余 mm:ss），点开是与音乐页同一个二级抽屉。
        MoreMenu(
          showLibraryActions: false,
          showSleepTimer: true,
          iconOnly: narrow,
        ),
      ],
    );
    if (!narrow) return row;
    // 窄屏：页头这一行左右各内缩 16，而 Web 这三颗贴视口右侧 10
    // （`.radio-head__sleep` / `.__back` / `.__menu` 的 `right` 按 `.app--radio`
    // 的 padding box 量）。差的 6px 只挪绘制、不占排版，与音乐页顶栏同一落位。
    //
    // 纵向同样只挪绘制：这一行原本跟着 40px 品牌块居中（内容上内缩 18 → 中心 38），
    // 而三页统一口径是**按钮上缘 12、图标中心 28**（音乐页顶栏那条
    // `Positioned(top: 安全区 + 12)`、Web 侧 `.app__header` / `.radio-head__*`
    // 的 top: 12px），所以整组上提 10px（38 - 28），切页时这一排不上下跳。
    return Transform.translate(offset: const Offset(6, -10), child: row);
  }
}

/// 页头：左侧「电台」标识；右侧排「休眠互跳 + 音乐回退 + 更多」。
///
/// 睡眠定时器 2026-11-29 起不在页头 —— 收进「更多」菜单（`showSleepTimer: true`，
/// 一级菜单一行，点开是二级抽屉，与音乐页同一个 `SleepTimerDrawer`）。到点时它
/// 会把电台也一并暂停（`SleepTimerState.onExpire`，见 app.dart 的接线）。
///
/// 「休眠」这一颗与休眠页右上角那颗「电台」互为邻居入口；两页各留一条回音乐
/// 页的路（「音乐」），停靠的仍是各自迷你条上的暂停 / 关闭。
///
/// 「更多」与音乐页顶栏那颗是同一个 [MoreMenu]，曲库操作不放
/// （`showLibraryActions: false`）：电台是另一条音频链路，页头不提供
/// 添加 / 清空播放列表，免得听着电台误操作了音乐曲库；定时器与换肤都在里面。
/// 右侧几颗都在这一行里（窄屏只剩 32×32 的图标），页头随页面滚动，滚出去就跟着看不见。
class _Header extends StatelessWidget {
  const _Header({
    required this.onBack,
    required this.onOpenSleep,
    this.showActions = true,
  });

  final VoidCallback onBack;
  final VoidCallback? onOpenSleep;

  /// 桌面档这一排由外层 Stack 摆到窗口角，页头里不再放（见 `RadioPage.build`）。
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
            border: Border.all(color: tokens.accentLine),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [tokens.accentSoft, tokens.cardB],
            ),
          ),
          alignment: Alignment.center,
          child: CustomPaint(
            size: const Size.square(20),
            painter: BroadcastPainter(color: tokens.accent),
          ),
        ),
        const SizedBox(width: 10),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '电台',
              style: TextStyle(
                fontSize: 15,
                height: 1.1,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.0,
                color: tokens.text,
              ),
            ),
            // 中文站名与英文之间留 4px：两行都压着 1.1 的行高，不加这一档
            // 英文几乎贴着「电台」的下缘（与 React `.radio-head__text` 的 gap 同值）。
            const SizedBox(height: 4),
            Text(
              'LIVE RADIO',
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
            onOpenSleep: onOpenSleep,
            narrow: narrow,
          ),
      ],
    );
  }
}

/// 问候语 + 大标题（与 React 的 `.radio-greet` 同尺寸）。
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
            radioGreeting(DateTime.now().hour),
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
            '想听点什么？',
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

/// 大播放卡：没选台时先拿目录第一台当门面，点一下就从它开始。
class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.radio,
    required this.desktop,
    required this.wide,
  });

  final RadioState radio;
  final bool desktop;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final station = radio.current ?? kRadioStations.first;
    final tab = radioTabOf(station.category);
    final playing = radio.playing;
    final loading = radio.loading;
    // 大屏卡面高度随视口抬一档（与 CSS `clamp(280px, 22vw, 420px)` 同值）
    final height = wide
        ? (MediaQuery.sizeOf(context).width * 0.22).clamp(280.0, 420.0)
        : (desktop ? 248.0 : 226.0);
    final inset = wide ? 30.0 : (desktop ? 22.0 : 18.0);
    final playSize = wide ? 66.0 : (desktop ? 58.0 : 52.0);
    final stemTop = wide ? 66.0 : (desktop ? 52.0 : 46.0);
    // 压底层的落点色 = 台面渐变自己的收尾色（与 radioArtMix 同源）。
    // 不能落回 tokens.bg：浅色主题里 bg 是冷调灰蓝，压到暖色卡面上，
    // 下半张会拐出一道灰带（粉 → 灰 → 冷白），渐变成了两截。
    final (_, mixEnd) = radioArtMix(station);
    final veilEnd = Color.lerp(tokens.panelB, tokens.accent, mixEnd)!;

    return Semantics(
      container: true,
      label: '当前电台：${station.name}',
      child: Container(
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_radius),
          border: Border.all(color: tokens.border),
          color: tokens.surface,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final h = constraints.maxHeight;
            return Stack(
              children: [
                Positioned.fill(
                  child: _StationArt(
                    station: station,
                    tokens: tokens,
                    playing: playing,
                  ),
                ),
                // 压一层底：文字落在这一层上，浅色模式也不会糊在亮绿上。
                // 落点色取自台面收尾色，两层同支色，只加深、不换调。
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          veilEnd.withValues(alpha: 0.0),
                          veilEnd.withValues(alpha: 0.14),
                          veilEnd.withValues(alpha: 0.44),
                          veilEnd.withValues(alpha: 0.76),
                          veilEnd,
                        ],
                        stops: const [0.14, 0.40, 0.64, 0.85, 1.0],
                      ),
                    ),
                  ),
                ),
                // 顶部两行小字：左「所属分类」，右英文角标
                Positioned(
                  top: wide ? 24 : (desktop ? 20 : 16),
                  left: inset,
                  right: inset,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tab.section,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: wide ? 11 : 10,
                            height: 1.1,
                            letterSpacing: wide ? 2.8 : 2.4,
                            color: tokens.text.withValues(alpha: 0.60),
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
                          color: tokens.text.withValues(alpha: 0.44),
                        ),
                      ),
                    ],
                  ),
                ),
                // 参考图里那枚「播放头」：一根竖线 + 末端小点，在播时点亮
                Positioned(
                  top: stemTop,
                  left: inset,
                  width: 1,
                  height: h * 0.44,
                  child: _PlayheadStem(color: tokens.accent, lit: playing),
                ),
                // 底部：大字台名 + 副标题（右侧留给圆形播放键）
                Positioned(
                  left: inset,
                  right: inset + playSize + 8,
                  bottom: wide ? 26 : inset,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        station.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: wide ? 36 : (desktop ? 30 : 26),
                          height: 1.16,
                          fontWeight: FontWeight.w500,
                          letterSpacing: wide ? 2.8 : (desktop ? 2.4 : 2.0),
                          color: tokens.text,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        station.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          letterSpacing: 0.4,
                          color: tokens.textDim,
                        ),
                      ),
                      // 一句话简介：台多了以后，光看台名分不出「这台该不该点」，
                      // 第三行补一句味道（两行封顶，与 React 的 -webkit-line-clamp: 2 对齐）
                      const SizedBox(height: 8),
                      Text(
                        station.intro,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.55,
                          letterSpacing: 0.2,
                          color: tokens.text.withValues(alpha: 0.58),
                        ),
                      ),
                      if (radio.error != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          radio.errorMessage(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1.2,
                            color: tokens.dangerInk,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Positioned(
                  right: inset,
                  bottom: wide ? 26 : inset,
                  child: _PlayCircle(
                    playing: playing,
                    loading: loading,
                    size: playSize,
                    onTap: () {
                      if (radio.current == null) {
                        radio.tune(station);
                      } else {
                        radio.toggle();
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

/// 播放状线：左侧状态（点 + 文案），右侧 LIVE / IDLE，底线一根发丝线。
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.radio});

  final RadioState radio;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final playing = radio.playing;
    // 断流自动重连（radio_state.dart 的 `_scheduleReconnect`）：这里要说「重连中」
    // 而不是干巴巴的「连接中」—— 用户刚才明明在听，突然静音再自己接上，
    // 界面得让他知道是流断了、不是自己点错了。
    final status = radio.reconnecting
        ? '重连中'
        : (radio.loading
              ? '连接中'
              : (playing ? '正在收听' : (radio.current != null ? '已暂停' : '还没在听')));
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
            playing ? 'LIVE' : 'IDLE',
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

/// 分类页签：短名 + 台数，选中走 accent 与一根短下划线。
class _TabBar extends StatefulWidget {
  const _TabBar({required this.active, required this.onChanged});

  final RadioCategory active;
  final ValueChanged<RadioCategory> onChanged;

  @override
  State<_TabBar> createState() => _TabBarState();
}

class _TabBarState extends State<_TabBar> {
  /// 每颗页签一个锚点：五档在窄屏放不下，换页后要把当前档滚回可见区。
  final Map<RadioCategory, GlobalKey> _anchors = {
    for (final tab in radioTabs()) tab.id: GlobalKey(),
  };

  @override
  void didUpdateWidget(covariant _TabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    // 等这一帧排完版再滚：页签条宽度 / 滚动区间在换档后才定下来。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anchor = _anchors[widget.active]?.currentContext;
      if (anchor == null) return;
      Scrollable.ensureVisible(
        anchor,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktop(MediaQuery.sizeOf(context).width);
    final tabs = radioTabs();
    final gap = desktop ? 24.0 : 18.0;
    return Padding(
      padding: EdgeInsets.only(top: desktop ? 22 : 18),
      // 扩到五类之后，375 宽的屏放不下五个页签：整条横向滚动，滚动条不显示。
      // 横向手势先被这一条吃掉（与 React 里 `.radio-tabs { overflow-x: auto }` 同口径）。
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const ClampingScrollPhysics(),
        child: Row(
          children: [
            for (final tab in tabs)
              Padding(
                key: _anchors[tab.id],
                padding: EdgeInsets.only(right: tab == tabs.last ? 0 : gap),
                child: _TabButton(
                  key: Key('radio-tab-${tab.id.name}'),
                  tab: tab,
                  selected: tab.id == widget.active,
                  onTap: () => widget.onChanged(tab.id),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.tab,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final RadioTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Semantics(
      button: true,
      selected: selected,
      label: '${tab.label} ${radioStationsOf(tab.id).length} 台',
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
                '${radioStationsOf(tab.id).length}',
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

/// 台表：一列（窄屏 / 900~1279）或两列（≥1280，逐行先左后右）。
class _StationList extends StatelessWidget {
  const _StationList({
    required this.stations,
    required this.radio,
    required this.desktop,
    required this.wide,
    this.gap = 56,
  });

  final List<RadioStation> stations;
  final RadioState radio;
  final bool desktop;
  final bool wide;

  /// 两列时的列距：1280 档 56、1680 档 72（与 CSS 同值）。
  final double gap;

  Widget _row(int index, {required bool firstRow}) {
    final station = stations[index];
    return _StationRow(
      key: Key('radio-row-${station.id}'),
      station: station,
      live: radio.isLive(station),
      selected: radio.current?.id == station.id,
      desktop: desktop,
      wide: wide,
      onTap: () => radio.tune(station),
      // 首行两格不画上沿；其余每一格各挂一条发丝线（两列之间留出列距）
      topLine: !firstRow,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!wide) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < stations.length; i++) ...[
            if (i > 0) _hairline(context),
            _row(i, firstRow: i == 0),
          ],
        ],
      );
    }
    // 两列：按行成对排。IntrinsicHeight 让同行的两格等高，
    // 两条上沿线才对得齐（每行内容结构相同，开销可以忽略）。
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < stations.length; i += 2)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _row(i, firstRow: i == 0)),
                SizedBox(width: gap),
                Expanded(
                  child: i + 1 < stations.length
                      ? _row(i + 1, firstRow: i == 0)
                      : const SizedBox(),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _hairline(BuildContext context) =>
      Divider(height: 1, thickness: 1, color: context.tokens.border);
}

/// 一行台：52（大屏）/ 48（桌面）/ 44（窄屏）缩略方块 + 台名 / 频率城市 + 右侧角标。
class _StationRow extends StatelessWidget {
  const _StationRow({
    required this.station,
    required this.live,
    required this.selected,
    required this.desktop,
    required this.onTap,
    this.wide = false,
    this.topLine = false,
    super.key,
  });

  final RadioStation station;
  final bool live;
  final bool selected;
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
      label: '${station.name} ${station.detail}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
        child: Padding(
          padding: EdgeInsets.symmetric(
            vertical: wide ? 14 : (desktop ? 14 : 12),
          ),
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
                ),
                child: CustomPaint(
                  painter: _StationArtPainter(station: station, tokens: tokens),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      station.name,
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
                      station.detail,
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
                  station.kind,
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

/// 大卡台面：静止台面 + 在播时不断外扩的水波。
///
/// 没播过时是三道静止环；播过一次就把静止环淡出，只剩四道等相位的水波：
/// 每道 16s 从最内圈推到 2.6 倍再淡掉、彼此错开 4s —— 任何时刻都有三、四圈
/// 在向外走，像水面一圈圈荡开。暂停用 `stop()` 把相位留在原地（和 React 端
/// `.radio-art__waves` 的 `animation-play-state: paused` 同一套语义）。
class _StationArt extends StatefulWidget {
  const _StationArt({
    required this.station,
    required this.tokens,
    required this.playing,
  });

  final RadioStation station;
  final AppTokens tokens;
  final bool playing;

  @override
  State<_StationArt> createState() => _StationArtState();
}

class _StationArtState extends State<_StationArt>
    with TickerProviderStateMixin {
  /// 与 React `radio-wave-*` 同一个时长：16 秒一圈，四道相位各差 1/4。
  late final AnimationController _ripple = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 16),
  );

  /// 静止环→水波的交替：0 是三道静止环，1 是只剩水波。
  /// 与 React 的 `opacity 0.36s` 过渡同档；暂停后停在 1，不再退回静止环。
  late final AnimationController _ringsFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );

  late final Listenable _ticks = Listenable.merge([_ripple, _ringsFade]);

  /// 播过至少一次才让水波接管；暂停后它留在冻结的那一帧上。
  bool _armed = false;

  bool get _reduceMotion => MediaQuery.of(context).disableAnimations;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _StationArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (_reduceMotion) {
      _ripple.stop();
      _armed = false;
      _ringsFade.value = 0;
      return;
    }
    if (widget.playing) {
      if (!_armed) {
        _armed = true;
        _ringsFade.forward();
      }
      if (!_ripple.isAnimating) {
        _ripple.repeat();
      }
      return;
    }
    _ripple.stop();
  }

  @override
  void dispose() {
    _ripple.dispose();
    _ringsFade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _StationArtPainter(
        station: widget.station,
        tokens: widget.tokens,
        wave: _armed ? _ripple : null,
        ringsFade: _ringsFade,
        ticks: _ticks,
      ),
    );
  }
}

/// 站台卡面：主题色渐变 + 右上光晕 + 同心底纹（静止环 / 水波）+ 底部一根波段。
///
/// 完全由 token 派生（accent / panelB / text），没有一张外部图片：换肤、
/// 切明暗之后整页的卡面会跟着一起换调子，不用准备 6 套图。
class _StationArtPainter extends CustomPainter {
  _StationArtPainter({
    required this.station,
    required this.tokens,
    this.wave,
    this.ringsFade,
    this.ticks,
  }) : super(repaint: ticks);

  final RadioStation station;
  final AppTokens tokens;

  /// 在播时由 [_StationArt] 传入的循环相位（0→1）；null 就只画静止台面。
  final Animation<double>? wave;

  /// 静止环让位给水波的进度（0→1）；列表缩略图不传，永远显示静止环。
  final Animation<double>? ringsFade;

  /// 两个控制器合在一起的重绘信号。
  final Listenable? ticks;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // 分类 / seed 只调「混色比例」，不引入色相：三种电台看起来是同族的三档。
    final (mixStart, mixEnd) = radioArtMix(station);
    final base = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color.lerp(tokens.panelB, tokens.accent, mixStart)!,
        Color.lerp(tokens.panelB, tokens.accent, mixEnd)!,
      ],
    );
    canvas.drawRect(rect, Paint()..shader = base.createShader(rect));

    // 右上光晕
    final glowCenter = Offset(size.width * 0.82, size.height * 0.16);
    final glowRadius = size.shortestSide * 0.62;
    canvas.drawCircle(
      glowCenter,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            tokens.accent.withValues(alpha: 0.30),
            tokens.accent.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: glowCenter, radius: glowRadius)),
    );

    // 三道静止环（圆心随 seed 微微走位）。播过一次后整体淡出，
    // 把画面让给水波；列表缩略图没有 ringsFade，永远保持这三道。
    final ringCenter = Offset(
      size.width * (0.74 + station.seed * 0.08),
      size.height * (0.26 + station.seed * 0.05),
    );
    final ringsAlpha = 1 - (ringsFade?.value ?? 0.0);
    if (ringsAlpha > 0) {
      for (var i = 0; i < 3; i++) {
        canvas.drawCircle(
          ringCenter,
          size.shortestSide * (0.18 + i * 0.13),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0
            ..color = tokens.accent.withValues(
              alpha: (0.32 - i * 0.09) * ringsAlpha,
            ),
        );
      }
    }

    // 在播的水波：四道同尺寸，从最内圈（0.18 * 最短边）匀速推到 2.6 倍再淡出，
    // 相位各差 1/4 —— 半径随时间线性长，四道的间距就始终相等；参数与 React 的
    // `radio-wave-scale` / `radio-wave-fade` 对齐（16s、linear、12% 到顶、
    // 峰值 0.28）。`ringsFade` 同时充当水波的出现进度：静止环退、水波进。
    final wavePhase = wave?.value;
    if (wavePhase != null) {
      final baseRadius = size.shortestSide * 0.18;
      final peak = 0.28 * (ringsFade?.value ?? 1.0);
      for (var i = 0; i < 4; i++) {
        final t = (wavePhase + i / 4.0) % 1.0;
        final scale = 1 + 1.6 * t;
        final alpha = t < 0.12
            ? peak * (t / 0.12)
            : peak * (1 - (t - 0.12) / 0.88);
        if (alpha <= 0.004) continue;
        canvas.drawCircle(
          ringCenter,
          baseRadius * scale,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = tokens.accent.withValues(alpha: alpha),
        );
      }
    }

    // 底部一根静息波段（五根细柱，高度按 seed 错开 —— 静态，不做循环动画）
    // 宽度跟 React `.radio-art__bars i` 一样封顶 3px：按卡宽 3.5% 走的话，
    // 760 的卡上是 27px、1600 的卡上是 57px，五根「细柱」会变成五个大圆块。
    final barWidth = math.min(3.0, size.width * 0.035);
    final baseY = size.height * 0.86;
    for (var i = 0; i < 5; i++) {
      final phase = station.seed * math.pi + i * 0.9;
      final barHeight =
          size.height * (0.10 + 0.10 * (0.5 + 0.5 * math.sin(phase)));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            size.width * (0.12 + i * 0.075),
            baseY - barHeight,
            barWidth,
            barHeight,
          ),
          Radius.circular(barWidth / 2),
        ),
        Paint()..color = tokens.accent.withValues(alpha: 0.44),
      );
    }
  }

  /// 画笔自己拿不到 `BuildContext`，token 表由调用方在构造时传进来。
  @override
  bool shouldRepaint(covariant _StationArtPainter oldDelegate) =>
      oldDelegate.station.id != station.id ||
      oldDelegate.station.seed != station.seed ||
      oldDelegate.tokens != tokens ||
      oldDelegate.wave != wave ||
      oldDelegate.ringsFade != ringsFade;
}

/// 在播的三根柱子：从底部各自起伏，相位错开 1/3 圈 —— 看着像真在跳的电平表。
///
/// 只在「正在响」的那一行才挂这个组件（[RadioState.isLive] 已经带 playing 判定），
/// 所以动画只在真的在播时跑。系统开了「减少动效」就停在固定一帧上，不空转。
class _EqualizerBars extends StatefulWidget {
  const _EqualizerBars({required this.color});

  final Color color;

  @override
  State<_EqualizerBars> createState() => _EqualizerBarsState();
}

class _EqualizerBarsState extends State<_EqualizerBars>
    with SingleTickerProviderStateMixin {
  /// 三根柱子的基准高度（等比缩放后就是跳动幅度）。
  static const List<double> _base = <double>[12, 7, 15];

  /// 图标外框的固定高度（与 React `.radio-eq` 的 15px 同档）。
  /// 列表行是居中对齐；外框若跟着最高那根柱子一起长高，整颗图标会被上下
  /// 带着漂。这里把外框钉死，只让柱子从底边往上长 —— 律动留在原地。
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

  /// 余弦起伏压到 0.42~1：柱子不会缩成一条线，也不会顶到框外。
  double _factor(int index) {
    final phase = (_beat.value + index / 3.0) % 1.0;
    return 0.42 + 0.58 * (0.5 - 0.5 * math.cos(2 * math.pi * phase));
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const Key('radio-eq'),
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

/// 主角播放圆钮：accent 实底 + 深色墨色图标，与音乐页的播放键同款。
class _PlayCircle extends StatelessWidget {
  const _PlayCircle({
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
    final tokens = context.tokens;
    return Semantics(
      button: true,
      label: playing ? '暂停' : '播放',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: tokens.accent,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: loading
                  ? SizedBox(
                      width: size * 0.42,
                      height: size * 0.42,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          tokens.accentInk,
                        ),
                      ),
                    )
                  : CustomPaint(
                      size: Size.square(size * 0.46),
                      painter: _PlayGlyphPainter(
                        playing: playing,
                        color: tokens.accentInk,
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
