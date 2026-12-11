// lib/ui/transport.dart
//
// 控制条：对译 `src/App.tsx:969-1058` 与 `src/styles/app.css` 的 `.transport`
// /`.progress`/`.controls`/`.volume` 四族。
//
//   ┌───────────────────────────────────────────────┐
//   │ 00:12 ├──────●───────────────────┤ 03:46      │  ← 进度行（永远在上面）
//   │ 模式  上一首  播放  下一首      [音量 滑轨]    │  ≥900：四个 40 钮 + gap12 + 音量
//   │ 模式    上一首 播放 下一首     [音量 滑轨]     │  ≥1100：三键居中（与皮肤无关）
//   │ 模式  上一首  播放  下一首  列表               │  <900：五个 40 钮 space-between
//   └───────────────────────────────────────────────┘
//
// 三档断点（`.controls` 的 grid / flex、`.volume` 的 display:none、
// `.controls__queue` 的 display:inline-flex 全在 `@media (900px)` 两侧，
// 宽屏居中是 app.css 里单独一条 `@media (1100px)`）：
//   - **窄屏**：音量整块隐藏（手机交给实体键），列表入口挤到最右侧，点开的是
//     与侧栏同一个面板的底部弹层；
//   - **桌面**：右栏常驻列表，控制条不再重复给列表入口；音量块 `min(200px,100%)`
//     靠右、滑轨基准 130。M1 没有歌词页，所以桌面不出现列表按钮，但列位留着不塌陷。
//
// 订阅纪律（这是本文件唯一的硬约束）：整条只挂 `view` 与 `position` 两个
// ValueNotifier，**不 watch PlayerState**，也绝不订阅 buffered ——
// 缓冲事件每秒好几次，跟着重建就等于原版记录过的「一秒四次整树重绘」。
// 音量 / 模式 / 播放态这些语义变化都在 `view` 里，进度只在 `position` 里。
// 控制行也不再读 [ThemeState]：宽屏「三键居中」2026-12-08 起不再按皮肤分叉。
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/breakpoints.dart';
import '../core/device_profile.dart';
import '../playback/audio_player.dart' show kDefaultVolume;
import '../playback/play_mode.dart';
import '../playback/transport_controller.dart';
import '../state/lyrics_page_controller.dart';
import '../state/player_state.dart';
import '../state/spectrum_state.dart';
import 'wave_strip.dart';
import '../theme/app_tokens.dart';
import 'autoplay_gate.dart';
import 'library_sheet.dart';
import 'player_card.dart';
import 'progress_slider.dart';
import 'tool_buttons.dart';
import 'tool_panel.dart' show ToolPanelSide;
import 'tv_focus.dart';
import 'volume_slider.dart';
import 'wave_style_picker.dart';

/// 控制条按钮之间的间距：`.controls { gap: 12px }`（桌面 grid）。
const double _controlsGap = 12;

/// 进度行与控制行之间的间距：`.transport { gap: 12px }`。
const double _barVerticalGap = 12;

/// 播放键图标 / 转圈的直径：`.controls > .btn--play .icon { width: 18px }`。
const double _playIconSize = 18;

/// 减少动态效果时转圈停在的位置（0~1 的弧长比例）。
///
/// 取 1/4：与动画里任意一帧同一形状，只是不再转。
const double _staticSpinnerValue = 0.25;

class TransportBar extends StatelessWidget {
  /// 真入口：读 [PlayerState] 的 `view` 与 `position`。
  const TransportBar({this.landscape = false, super.key})
    : playing = false,
      loading = false,
      modeLabel = '',
      positionSeconds = 0,
      totalSeconds = null,
      bufferedSeconds = null,
      volume = kDefaultVolume,
      muted = false,
      _preview = false;

  /// 纯展示入口：测试与预览用，不碰状态层（回调全是空实现）。
  const TransportBar.preview({
    required this.playing,
    required this.modeLabel,
    required this.positionSeconds,
    this.totalSeconds,
    this.bufferedSeconds,
    this.loading = false,
    this.volume = kDefaultVolume,
    this.muted = false,
    super.key,
  }) : _preview = true,
       landscape = false;

  final bool playing;
  final bool loading;

  /// 模式文案（原版 `modeLabel`）：`列表循环` / `单曲循环` / `随机播放`。
  final String modeLabel;

  final double positionSeconds;
  final double? totalSeconds;
  final double? bufferedSeconds;
  final double volume;
  final bool muted;
  final bool _preview;

  /// 小尺寸横屏：控制条收进左侧歌词列（React `.landscape-player .transport`）。
  ///
  /// 这一档不显示频谱（唯一视图里没有「沉浸模式」），左右内边距让给外层，
  /// 控制钮收成移动端那一套（隐藏音量、保留播放列表入口）。
  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // 断点看的是视口宽度，不是控件自己拿到的宽度：桌面档里控制条只占左列，
    // 用 LayoutBuilder 会在 900~1400 之间被误判成窄屏。
    // 小横屏即使宽 ≥900 也走「窄屏」那套控件排布。
    final desktop = !landscape && isDesktop(MediaQuery.sizeOf(context).width);
    if (_preview) {
      return _chrome(
        context: context,
        tokens: tokens,
        desktop: desktop,
        landscape: landscape,
        showWaveStrip: false,
        // 预览入口不挂状态层：给一条纯展示的条子（showWaveStrip=false 时反正不画）。
        waveStrip: WaveStrip(
          frameTable: null,
          track: null,
          playing: playing,
          positionSeconds: positionSeconds,
        ),
        progress: ProgressSlider(
          position: positionSeconds,
          buffered: bufferedSeconds,
          duration: totalSeconds,
          onSeekStart: () {},
          onSeekUpdate: (_) {},
          onSeekEnd: (_) {},
        ),
        controls: _ControlsRow(
          desktop: desktop,
          playing: playing,
          loading: loading,
          modeLabel: modeLabel,
          volume: volume,
          muted: muted,
        ),
      );
    }
    final player = context.read<PlayerState>();
    // M3 T11：歌词页开着时 WaveStrip 显示在 transport 行（app.css:3926），
    // 首页隐藏（:1111）。
    final inLyricsPage =
        context.watch<LyricsPageController?>()?.isOpen ?? false;
    // D.3：帧表从组合根注入的 SpectrumState 取。provider 可空 watch ——
    // 与歌词/封面那几处同一容错模式（纯展示测试没注册时退回装饰回退）。
    //
    // **不要在 build 里现取 `player.view.value.playing` 往下传**：本控制条是
    // `const`（home_page.dart），整条不订阅 PlayerState，这一次 build 读到的
    // 只是当时那一瞬的快照。真机上换曲时控制条会被 SpectrumState 的通知重建
    // 一次 —— 那一刻内核还在 open、playing 还是 false；等内核真的出声，
    // 没有任何东西会再重建控制条，`playing` 就永远停在 false：
    // ticker 不跑、`read(playing:false)` 冻在最后一帧，就是用户说的
    // 「手动切歌后频谱不律动」「下一首要过一会儿才律动」。
    // 频谱条自己订阅 `player.view`（见 [_LiveWaveStrip]），播放态 / 曲目 /
    // 帧表都在它那一片叶子里现取。
    final spectrum = context.watch<SpectrumState?>();
    final waveStrip = _LiveWaveStrip(
      player: player,
      spectrum: spectrum,
      positionListenable: inLyricsPage ? player.position : null,
      height: isUltraWide(MediaQuery.sizeOf(context).width)
          ? kWaveStripHeightUltra
          : kWaveStripHeight,
    );
    return _chrome(
      context: context,
      tokens: tokens,
      desktop: desktop,
      landscape: landscape,
      // 唯一视图不显示频谱；歌词页在横屏也不显示（React 同一条）
      showWaveStrip: !landscape && inLyricsPage,
      waveStrip: waveStrip,
      // 进度行挂 position；`enabled`（有没有歌）只跟 view 走 —— view 是语义
      // 变化才动的那一路，套在外层不会跟着每帧 position 一起重建。
      progress: ListenableBuilder(
        listenable: player.view,
        builder: (context, _) {
          final hasCurrent = player.view.value.current != null;
          return ValueListenableBuilder<double>(
            valueListenable: player.position,
            builder: (context, position, _) => ProgressSlider(
              position: position,
              buffered: player.buffered.value,
              duration: _totalOf(player),
              enabled: hasCurrent,
              onSeekStart: () {},
              onSeekUpdate: (_) {},
              onSeekEnd: (seconds) => unawaited(player.seekTo(seconds)),
            ),
          );
        },
      ),
      // 控制行只挂 view：语义变化才重建，进度 tick 与缓冲 tick 都不动它。
      controls: ValueListenableBuilder<TransportView>(
        valueListenable: player.view,
        builder: (context, view, _) => _ControlsRow(
          desktop: desktop,
          playing: view.playing,
          loading: view.loading,
          modeLabel: playModeLabel(view.mode),
          volume: view.volume,
          muted: view.muted,
          onPlay: () => unawaited(player.togglePlay()),
          onNext: () => unawaited(player.next()),
          onPrev: () => unawaited(player.previous()),
          onCycleMode: player.cycleMode,
          onVolume: (value) => unawaited(player.setVolume(value)),
          onMute: () => unawaited(player.toggleMute()),
          onQueue: () => showLibrarySheet(context),
          // 桌面档这一颗「播放列表」入口的规则（与 React 同一套，2026-12-10 起
          // 全屏**不再**补回这里 —— 全屏就是要「只看播放页」；列表的回程交给
          // 卡左缘那枚竖排拉手，鼠标停在左侧时就近就能点，不必回顶栏找
          // 「退出全屏」）：
          //   · 900~1279：左列跟着歌词页让位，**歌词页**才补入口；
          //   · 大屏（≥1280）：左列常驻列表（简约 / 歌词两页都在），入口恒不显示。
          // 窄屏那一套不看这个字段（底部按钮行恒有「播放列表」）。
          showQueue: !isWide(MediaQuery.sizeOf(context).width) && inLyricsPage,
        ),
      ),
    );
  }

  /// 总时长：内核报的优先，其次曲目元数据；两处都未知时 null（`--:--`）。
  static double? _totalOf(PlayerState player) {
    final reported = player.duration.value;
    if (reported != null && reported.isFinite && reported > 0) return reported;
    final track = player.view.value.current;
    return track != null && track.hasDuration ? track.duration : null;
  }

  Widget _chrome({
    required BuildContext context,
    required AppTokens tokens,
    required bool desktop,
    required bool landscape,
    required bool showWaveStrip,
    required Widget waveStrip,
    required Widget progress,
    required Widget controls,
  }) {
    // 在 [PlayerCard] 里：`.player > .transport` 要把边框 / 圆角 / 玻璃底 /
    // 阴影全剥掉（app.css:510-518），只保留 padding 与内部两行，避免合成卡
    // 中间多出一道缝。纯展示 / 测试没有 scope 时仍是独立卡（既有断言不破）。
    if (PlayerCardScope.maybeOf(context) != null) {
      return _body(
        desktop: desktop,
        landscape: landscape,
        showWaveStrip: showWaveStrip,
        waveStrip: waveStrip,
        progress: progress,
        controls: controls,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: tokens.border),
          left: BorderSide(color: tokens.border),
          right: BorderSide(color: tokens.border),
        ),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(kRadiusXl),
        ),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [tokens.barA, tokens.barB],
        ),
        boxShadow: tokens.shadowBar,
      ),
      // 透明 Material 只为 InkWell 铺一块画布，底色已经在上面画好了
      child: _body(
        desktop: desktop,
        landscape: landscape,
        showWaveStrip: showWaveStrip,
        waveStrip: waveStrip,
        progress: progress,
        controls: controls,
      ),
    );
  }

  /// 卡内的两行内容（wave 行 + 进度 + 控制）。独立卡与 [PlayerCard] 共用。
  Widget _body({
    required bool desktop,
    required bool landscape,
    required bool showWaveStrip,
    required Widget waveStrip,
    required Widget progress,
    required Widget controls,
  }) {
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        // `.transport { padding: 14px 16px calc(12px + safe-area) }`（:1130）；
        // 窄屏左右 14（老实现沿用）。窄屏底边从 12 加到 30：页面已经铺满
        // （`.app { padding: 0 }`），原来那 12px 是贴着卡片内留白用的，
        // 现在控制行直接落到屏幕底边，补一层留白才不会压住手势条
        // （`@media (max-width: 899px) { .transport { padding-bottom:
        // calc(30px + env(safe-area-inset-bottom)) } }`）。安全区在本层之外
        // 由 [SafeArea] 让出，与 CSS 的 env() 同效。
        // 桌面档 2026-11-30 也跟着铺满（卡片贴窗口四边）：底边从 12 补到 20，
        // 与 React 桌面铺满档 `padding-bottom: calc(20px + env(...))` 同值 ——
        // 否则控制行离窗口底边比 Web 近 8px。
        // 小横屏：左右 / 底边都交给 [LandscapePlayer] 那一层，这里只留 0。
        padding: landscape
            ? EdgeInsets.zero
            : EdgeInsets.fromLTRB(
                desktop ? 16 : 14,
                14,
                desktop ? 16 : 14,
                desktop ? 20 : 30,
              ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          // 拉伸：控制行的 space-between 要的是整行宽度，不是按钮自身宽度
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 进度行上方：简约模式直接排三颗工具按钮；沉浸模式先排同样的
            // 工具行，再在它下方显示整行频谱。
            _WaveRow(
              showWaveStrip: showWaveStrip,
              landscape: landscape,
              strip: waveStrip,
            ),
            // 这一行到进度条的间距按 Web 的两条规则分开给：
            //  · 沉浸模式（歌词页，频谱条在场）：`.transport { row-gap: 0 }`
            //    + `.transport__wave { padding-bottom: 2px }` → 频谱底边到进度条
            //    顶边就 **2px**（app.css:1173-1188）。之前写死 6px，正是用户看到的
            //    「Flutter 的音谱条离进度条比 Web 远一截」。
            //  · 简约模式（这行只有 T / 水滴）：`.transport { gap: 12px }`
            //    被 `.transport__wave { margin-bottom: -4px }` 抵掉 4px → **8px**
            //    （app.css:1159-1163）。
            SizedBox(height: landscape ? 4 : (showWaveStrip ? 2 : 8)),
            progress,
            SizedBox(height: landscape ? 6 : _barVerticalGap),
            controls,
          ],
        ),
      ),
    );
  }
}

/// 进度行上方区域：沉浸模式先排与简约模式同款的三颗工具按钮，再排频谱。
class _WaveRow extends StatelessWidget {
  const _WaveRow({
    required this.showWaveStrip,
    required this.strip,
    this.landscape = false,
  });

  final bool showWaveStrip;

  /// 小尺寸横屏：只有一个视图，这一行空白不接管「进退沉浸」的手势。
  final bool landscape;

  /// 频谱条本体（真入口是 [_LiveWaveStrip]，预览入口是静态 WaveStrip）。
  final Widget strip;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final row = Row(
      children: [
        if (!showWaveStrip) ...[const ToolButtons(), const SizedBox(width: 10)],
        if (showWaveStrip) Expanded(child: strip),
      ],
    );
    // 沉浸模式：工具行统一排在频谱条上方，左端与简约模式完全对齐；
    // 波形下拉贴在这一行右端（两档宽度一致，页头不再放它）。
    // 窄屏这一行剩下的空白保留「点一下退回简约模式」的热区。
    if (showWaveStrip) {
      final toolsRow = Row(
        children: const [
          ToolButtons(),
          Spacer(),
          WaveStylePicker(side: ToolPanelSide.above),
        ],
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isDesktop(width))
            GestureDetector(
              key: const Key('transport-tap-to-simple'),
              behavior: HitTestBehavior.opaque,
              onTap: () => context.read<LyricsPageController?>()?.close(),
              child: toolsRow,
            )
          else
            toolsRow,
          const SizedBox(height: 6),
          row,
        ],
      );
    }
    // 窄屏简约模式：这一行里三颗按钮之外的空白（它们右边到行尾）也是
    // 「进沉浸模式」的热区 —— 与曲目区整块 `stage-tap-to-lyrics` 同一套语义，
    // 红框下沿那一条点了同样能切过去。按钮自己是内层识别器，照旧弹面板。
    if (!showWaveStrip && !isDesktop(width) && !landscape) {
      return GestureDetector(
        key: const Key('transport-wave-tap-to-lyrics'),
        behavior: HitTestBehavior.opaque,
        onTap: () => context.read<LyricsPageController?>()?.open(),
        child: row,
      );
    }
    return row;
  }
}

/// 真入口的频谱条：**自己订阅播放态 / 曲目 / 帧表**。
///
/// 为什么不能像以前那样在 [TransportBar.build] 里现取 `player.view.value.playing`
/// 往下传：控制条在首页是 `const`，它不订阅 `PlayerState`（订阅纪律见文件头），
/// 于是那个 `playing` 只是「恰好重建的那一刻」的快照。换曲时控制条会被
/// `SpectrumState` 的通知重建一次，而那一刻内核还在 open、`playing` 仍是 false；
/// 等内核真的出声，没有东西会再重建控制条 —— `WaveStrip` 就永远停在
/// `playing=false`：ticker 不跑、`read(playing:false)` 冻在最后一帧。
/// 真机上正是「手动切歌后频谱不律动」与「自动续播要等一阵才律动」。
///
/// 这里把 `player.view` 挂到频谱条这一片叶子上：播放态一变就重建
/// （语义变化只有每次切歌几个，不是进度那种 4Hz），而且：
///   * 曲目取 `view.current` —— 换曲时同一次通知里就是新的一首；
///   * 帧表用 `spectrum.frameTableFor(id)` **现取** —— 它读的是状态层的当前值，
///     所以即使这次重建比「表到货」的通知早，也不会把上一首的表画到新歌上。
class _LiveWaveStrip extends StatelessWidget {
  const _LiveWaveStrip({
    required this.player,
    required this.spectrum,
    required this.positionListenable,
    required this.height,
  });

  final PlayerState player;

  /// 组合根注入的频谱状态层；纯展示 / 未注册 provider 时为 null（装饰回退）。
  final SpectrumState? spectrum;

  /// 进度 notifier：给了就让 WaveStrip 自己订阅（只有这一片叶子跟着 4Hz 重建）。
  final ValueListenable<double>? positionListenable;

  /// 画布高度：48，满宽档（≥1680）56（app.css:2488-2494 / :5098-5100）。
  final double height;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TransportView>(
      valueListenable: player.view,
      builder: (context, view, _) {
        final track = view.current;
        return WaveStrip(
          frameTable: track == null ? null : spectrum?.frameTableFor(track.id),
          track: track,
          playing: view.playing,
          positionSeconds: player.position.value,
          positionListenable: positionListenable,
          height: height,
        );
      },
    );
  }
}

/// 控制行：桌面四钮 + 音量，窄屏五钮等距。
class _ControlsRow extends StatelessWidget {
  const _ControlsRow({
    required this.desktop,
    required this.playing,
    required this.loading,
    required this.modeLabel,
    required this.volume,
    required this.muted,
    this.onPlay,
    this.onNext,
    this.onPrev,
    this.onCycleMode,
    this.onVolume,
    this.onMute,
    this.onQueue,
    this.showQueue = false,
  });

  final bool desktop;
  final bool playing;
  final bool loading;
  final String modeLabel;
  final double volume;
  final bool muted;

  /// 预览入口不接状态层：回调为空时按钮仍画成可用态，只是点了没反应。
  final VoidCallback? onPlay;
  final VoidCallback? onNext;
  final VoidCallback? onPrev;
  final VoidCallback? onCycleMode;
  final ValueChanged<double>? onVolume;
  final VoidCallback? onMute;
  final VoidCallback? onQueue;

  /// 是否显示「播放列表」入口（桌面档）。
  ///
  /// React 规则（app.css:1379-1381 / 4377-4379）：`.controls__queue` 默认
  /// `display:none`，**只在歌词页让出右栏时**才出现（`body.is-lyrics-page
  /// .controls__queue { display: inline-flex }`）—— 桌面平时右栏常驻列表，
  /// 不需要重复一个入口；歌词页占掉右栏，列表面板没处摆，才补这颗按钮。
  /// 窄屏（≤899px）则常驻（原版窄屏没有右栏）。
  final bool showQueue;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final mode = _TransportButton(
      id: 'btn-mode',
      label: '播放模式：$modeLabel',
      icon: _modeIcon(),
      onTap: onCycleMode,
    );
    final previous = _TransportButton(
      id: 'btn-prev',
      label: '上一首',
      icon: Icons.skip_previous,
      onTap: onPrev,
    );
    final next = _TransportButton(
      id: 'btn-next',
      label: '下一首',
      icon: Icons.skip_next,
      onTap: onNext,
    );
    // 加载中只留转圈（原版 `.btn--play.is-loading` 把图标位空出来给 spinner）。
    // 减少动态效果时换成静止的 1/4 弧：`CircularProgressIndicator` 只在 value 为
    // null 时才起 AnimationController，给了值就是同一形状的一帧定格 —— 不留常驻
    // ticker，也不占帧预算（README 的 `prefers-reduced-motion` 那一节要求的就是这个）。
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    // 终审 R7：这颗按钮自己就会发起播放（`togglePlay`），所以它吃掉的
    // pointer-down 由 [GestureOwnedRegion] 认领，网关不再补一次重试 ——
    // 原版 `closest('.btn--play, …')`（`src/App.tsx:1562`）防的就是「一次意图
    // 花两格额度」。
    final play = GestureOwnedRegion(
      child: _TransportButton(
        id: 'btn-play',
        label: playing ? '暂停' : '播放',
        icon: playing ? Icons.pause : Icons.play_arrow,
        onTap: onPlay,
        child: loading
            ? SizedBox.square(
                dimension: _playIconSize,
                child: CircularProgressIndicator(
                  value: reduceMotion ? _staticSpinnerValue : null,
                  strokeWidth: 2,
                  color: tokens.accent,
                  backgroundColor: tokens.accentSoft,
                ),
              )
            : null,
      ),
    );

    if (desktop) {
      // 音量块：React 的 `.volume` 是 `flex: 1 1 auto`（grid-column 1/-1），
      // 滑杆 `flex: 1 1 auto` 吃掉剩余宽度、按钮 `flex: 0 0 auto` 钉死
      // 40px 不被压扁；`.volume__input` 上限 200px（app.css:1307-1331）。
      final volumeBlock = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kVolumeMaxWidth),
        child: VolumeSlider(
          value: volume,
          muted: muted,
          onChanged: onVolume ?? (_) {},
          onToggleMute: onMute ?? () {},
        ),
      );
      // 列表入口：桌面平时右栏常驻列表，不重复给；歌词页占掉右栏时才出现
      // （React `body.is-lyrics-page .controls__queue`，app.css:4377-4379）。
      final queueButton = _TransportButton(
        id: 'btn-queue',
        label: '播放列表',
        icon: Icons.queue_music,
        onTap: onQueue,
      );
      // 宽屏（≥1100，与皮肤无关）：控制行从「四个 auto 列挤在左侧」
      // 改成「左右等宽留白 + 中间三键」（app.css 的 `@media (min-width: 1100px)`）。
      // 两侧留白等宽 → 上一首 / 播放 / 下一首 这一组正好落在播放卡中线上
      // （上一首与下一首同宽，播放键圆心压在中线那一列），模式键贴左、音量贴右，
      // 按钮尺寸与 12px 间距都不动。
      // 2026-12-08 起不再按皮肤分叉：此前只有中国风居中，经典皮肤宽屏靠左排。
      if (isControlCenter(MediaQuery.sizeOf(context).width)) {
        return Row(
          children: [
            // 左留白里只放模式键，贴行左端（`justify-self: start`）
            Expanded(
              child: Align(alignment: Alignment.centerLeft, child: mode),
            ),
            const SizedBox(width: _controlsGap),
            previous,
            const SizedBox(width: _controlsGap),
            play,
            const SizedBox(width: _controlsGap),
            next,
            const SizedBox(width: _controlsGap),
            // 右留白与左留白等宽（两边都是 flex:1）。音量块与列表入口都排进
            // 这条留白、一起贴右端 —— 入口不另占宽度，三键才留在卡中线上
            // （React 那边靠「与音量同一格、各自贴右」，见 app.css 1100 档）。
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Flexible(child: volumeBlock),
                  if (showQueue) ...[
                    const SizedBox(width: _controlsGap),
                    queueButton,
                  ],
                ],
              ),
            ),
          ],
        );
      }
      return Row(
        children: [
          mode,
          const SizedBox(width: _controlsGap),
          previous,
          const SizedBox(width: _controlsGap),
          play,
          const SizedBox(width: _controlsGap),
          next,
          const SizedBox(width: _controlsGap),
          Expanded(
            child: Align(alignment: Alignment.centerRight, child: volumeBlock),
          ),
          if (showQueue) ...[const SizedBox(width: _controlsGap), queueButton],
        ],
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        mode,
        previous,
        play,
        next,
        // 列表入口：打开的是与侧栏同一个面板的底部弹层（原版两处共用一份 Panel）
        _TransportButton(
          id: 'btn-queue',
          label: '播放列表',
          icon: Icons.queue_music,
          onTap: onQueue,
        ),
      ],
    );
  }

  /// 模式图标：原版 `<ModeIcon name=...>`，三种模式三个形状。
  ///
  /// 控制条只拿到的是文案（预览入口也只给文案），所以按文案换图标；
  /// 真入口的文案由 `playModeLabel(mode)` 生成，两者一一对应。
  IconData _modeIcon() => switch (modeLabel) {
    '单曲循环' => Icons.repeat_one,
    '随机播放' => Icons.shuffle,
    _ => Icons.repeat,
  };
}

/// 控制条上的 40×40 圆钮：`.controls > .btn { width: 40px; height: 40px }`。
class _TransportButton extends StatelessWidget {
  const _TransportButton({
    required this.id,
    required this.label,
    this.icon,
    this.child,
    this.onTap,
  });

  final String id;

  /// 读屏名：`播放模式：…` / `上一首` / `播放` / `暂停` / `下一首` / `播放列表`。
  final String label;

  final IconData? icon;

  /// 自定义内容（播放键的转圈走这里）。
  final Widget? child;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // 电视：播放键是首帧的默认焦点 —— 遥控器第一下方向键之前，画面里就得
    // 有一样东西带着描边，否则用户不知道「确认」会作用在谁身上。
    final tvAutofocus = DeviceProfile.isTv && id == 'btn-play';
    return TvFocus(
      debugLabel: 'tv-$id',
      autofocus: tvAutofocus,
      onActivate: onTap,
      builder: (context, _, focused) {
        final on = focused && DeviceProfile.isTv;
        return Semantics(
          button: true,
          label: label,
          excludeSemantics: true,
          onTap: onTap,
          child: SizedBox(
            key: Key(id),
            width: kButtonSize,
            height: kButtonSize,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                // 描边宽度不跟着焦点变：40px 的圆钮里 1px 的差值也会让图标
                // 横移半像素。焦点改用「贴边实心环 + 外发光」两圈阴影表达。
                border: Border.all(color: tokens.border),
                // `.controls > .btn { background: var(--surface) }`（app.css:1523）。
                // 2026-12-10 修：原先读的是 `--card-b`（播放卡渐变的下端色），
                // 插画浅色下那是 30% 深蓝压白的 #A8B5C2，落在草绿上就是一块
                // 灰绿钮，与 Web 的近白圆钮差 80 级；`--surface` 才是白 86%，
                // 混出来的 (240,245,236) 与 Web 实测的 (240,246,236) 同值。
                color: tokens.surface,
                boxShadow: on
                    ? <BoxShadow>[
                        BoxShadow(
                          color: tokens.accent,
                          blurRadius: 0,
                          spreadRadius: 2,
                        ),
                        BoxShadow(
                          color: tokens.accent.withValues(alpha: 0.45),
                          blurRadius: 16,
                          spreadRadius: 2,
                        ),
                      ]
                    : null,
              ),
              child: InkWell(
                // 电视上 InkWell 不再自己当焦点停靠点：外层 TvFocus 已经有一颗
                // 节点，两层共用一颗会触发 Flutter 的「自己当自己的父节点」断言；
                // OK 键由 TvFocus.onActivate 直接调同一个 onTap。
                canRequestFocus: !DeviceProfile.isTv,
                focusColor: Colors.transparent,
                onTap: onTap,
                customBorder: const CircleBorder(),
                overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
                child: Center(
                  child:
                      child ??
                      Icon(
                        icon,
                        // 播放键 18、其余 20（`.btn--play .icon` / `.icon`）
                        size: id == 'btn-play' ? 18 : 20,
                        color: tokens.text,
                      ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
