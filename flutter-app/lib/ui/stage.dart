// lib/ui/stage.dart
//
// 播放卡：对译 `src/styles/app.css` 的 `.stage` 一族（`.stage__cover-wrap`、
// `.stage__title-row`、`.stage__title`、`.stage__artist`、`.stage__album`、
// `.stage__meta`、`.stage__lyrics`）与 React `src/App.tsx:380-533` 的 `Stage` 组件。
//
//   ┌──────────────────────────────┐
//   │           圆碟封面            │  ← 独立热区（M2b 打开灯箱）
//   │           曲名 ←→ 双语开关     │  ┐
//   │           歌手                │  ├ 一整块热区（进歌词页）
//   │           专辑（有才显示）      │  │
//   │           ── 歌词条 ──         │  ┘（在 PlayerCard 内会铺满剩余高度）
//   │          当前 / 总时长（仅独立预览）│
//   └──────────────────────────────┘
//
// 嵌在 [PlayerCard] 里时（React `.player > .stage`，app.css:510-518）本组件把
// 自己的卡片外观全部剥掉、并把「当前 / 总时长」藏起来 —— React 的 Stage 没有
// 这一行，时间只在 transport 进度条两端（App.tsx:979/:1004）。
//
// 四条硬约束：
//   1. 进度不进 `ChangeNotifier`。整卡只在语义变化时重建，`player.position`
//      只被时间行那一层 `ValueListenableBuilder` 订阅 —— 一秒四次的重绘必须
//      只落在那一行 `Text` 上。
//   2. [StagePreview] 保持**纯展示**：T18 新增的 `lyrics` / `titleTrailing` /
//      `onOpenLyrics` 三个参数默认 null，null 时一律退回 M1 的原样。状态层的
//      接线全在 [Stage] 里，widget 脱离状态层仍可独立测（既有 286 行用例）。
//   3. 颜色一律 `context.tokens`，本文件不出现颜色字面量。
//   4. 歌词区高度是 CSS 的 `clamp(112px, 15vh, 132px)`（app.css:1903-1906），
//      用 [compactLyricsHeight] 现算，不再是 M1 那个固定 66。
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/breakpoints.dart';
import '../core/format_time.dart';
import '../state/bilingual_state.dart';
import '../state/cover_state.dart';
import '../state/lightbox_controller.dart';
import '../state/lyrics_page_controller.dart';
import '../theme/theme_lookup.dart';
import '../theme/kids_clear_scope.dart';
// 插画浅色「卡面够透」时，画上文字共用的一套墨白（对译 skin-kids.css 第 6 节）。
// 仍是集中定义的常量，本文件不出现颜色字面量（约束 3）。
import '../theme/kids_ink.dart';
import 'glass_frost.dart';
import 'tonearm.dart';
import '../state/lyrics_state.dart';
import '../state/player_state.dart';
import '../theme/app_tokens.dart';
import 'bilingual_toggle.dart';
import 'lyrics_status.dart';
// T17 并行产出；本文件只用到 `LyricsView(variant: LyricsVariant.compact)`。
import 'lyrics_view.dart';
import 'player_card.dart';
import 'swipe_to_switch.dart';
import 'vinyl_deck.dart';

/// 空态标题（原版 `IDLE_TITLE`）。
const String kIdleStageTitle = '未选择曲目';

/// 空态副标题（原版 `IDLE_ARTIST`）。
const String kIdleStageArtist = '从播放列表选一首开始';

/// 曲目没有歌手名时的占位。
const String kUnknownStageArtist = '未知歌手';

/// 歌词条高度：CSS `height: clamp(112px, 15vh, 132px)`（app.css:1903-1906）。
///
/// 原版注释：「桌面留给歌词的高度由封面与信息区挤出来，随视口高度伸缩，且不顶破
/// stage」。三档钳位是字面的 `clamp`：低视口给足 112（约 4 行）、高视口封顶 132。
double compactLyricsHeight(double viewportHeight) =>
    (viewportHeight * 0.15).clamp(112.0, 132.0);

/// 窄屏断点：`@media (max-width: 899px)`（app.css:3940，CSS 的 max-width 含等号，
/// 所以是 `< 900`）。窄屏 ready 态隐藏状态行，见 [_StageLyrics]。
const double _kNarrowWidth = 900;

/// 旧占位块的高度（M1 的 66）。只在调用方**没给** `lyrics` 时用。
///
/// 保留它而不是直接删掉这个占位：`StagePreview` 是纯展示组件，既有调用点
/// （预览、老用例、T18 之前写下的 widget 测试）不传 `lyrics` 时必须还是原样。
const double _kLegacyLyricsSlotHeight = 66;

/// 真实入口：从状态层取当前曲目、歌词与双语开关状态。
class Stage extends StatelessWidget {
  const Stage({super.key});

  @override
  Widget build(BuildContext context) {
    // 只订阅语义变化（切歌 / 播放 / 损坏…）；position 单独走 ValueListenable
    final player = context.watch<PlayerState>();
    // 这三个 provider 由 `app.dart` 注册（`LyricsState` / `BilingualState` 归 T15，
    // `LyricsPageController` 归 T18）。写成可空泛型 `watch<T?>()`：provider 包的
    // `Provider.of<T?>` 在「没有注册这个类型」时返回 null 而不是抛
    // （provider.dart 的 `null is! T` 守卫），这样 T18 单独落地、T15 还没接上时
    // 播放卡照常能画（歌词区退回占位、开关不出现、点热区不打开页面）。
    final lyricsState = context.watch<LyricsState?>();
    final bilingual = context.watch<BilingualState?>();
    final page = context.read<LyricsPageController?>();
    final cover = context.watch<CoverState?>();
    final track = player.view.value.current;
    // M3 T13：播放态驱动黑胶旋转 / 唱臂落针 / 光晕呼吸（StagePreview 仍纯展示，
    // 播放态经参数注入）。
    final playing = player.view.value.playing;
    // 总时长的两级取值（终审 minor 3，与 `TransportBar._totalOf` 同一思路）：
    // 标签里有时长就以标签为准（那是权威元数据，内核报的往往晚到），
    // 标签没有（ID3v1-only / 无标签文件 / 探测失败）就回退内核那个
    // `transport.duration` 的 ValueNotifier —— 从前这里只读标签，于是这类
    // 曲目即使内核早就知道多长，卡片也一直挂着 `--:--`（ledger T26）。
    // 两处都不知道才是 `--:--`。
    final labeled = track != null && track.hasDuration ? track.duration : null;

    final preview = StagePreview(
      title: track?.title ?? kIdleStageTitle,
      artist: switch (track) {
        null => kIdleStageArtist,
        final t when t.artist.isEmpty => kUnknownStageArtist,
        final t => t.artist,
      },
      album: track?.album ?? '',
      total: formatTime(labeled),
      // 标签有时长时不订阅内核那一路：免得内核报的旧值盖掉权威元数据。
      totalFromKernel: labeled == null ? player.duration : null,
      position: player.position,
      // M2b T10：封面显示源走 resolver（四级兜底 —— 内嵌 → 在线匹配 →
      // 写真 → 生成卡）。CoverState 是可空 watch（同上三个 provider 的
      // 容错模式）：T10 之前的测试环境没有注册它时退回 M1 的内嵌路径。
      coverPath: cover == null || track == null
          ? (track?.cover ?? '')
          : cover.coverForDisplay(
              cover: track.cover,
              artist: track.artist,
              title: track.title,
              trackId: track.id,
            ),
      // 生成卡种子用曲目原文（空串 = 标签里没歌手，灯箱同款）；展示文案另走 artist。
      coverArtist: track?.artist,
      broken: track?.broken ?? false,
      // 点曲目区任意留白进歌词页（原版 `App.tsx:410-421` 的 onStageClick）。
      // 没有控制器时给 null，`StagePreview` 退回 M1 的空实现。
      onOpenLyrics: page?.open,
      // M3 T7：卡面透明度（ThemeState 可空 watch——同上四个 provider 的容错
      // 模式；没有注册时 null → preview 按主题原样画）。
      glassLevel: watchThemeState(context)?.glassLevel,
      // M3 T13：播放态（黑胶旋转 / 唱臂 / 光晕呼吸由 StagePreview 内消化）。
      playing: playing,
      // 换曲目时碟面旋转归零：曲目 id 就是「这是哪张唱片」的身份。
      spinResetKey: track?.id,
      // 标题行尾部：只有非中文歌词才出「双语」开关（原版组件里那句
      // `if (!translatable) return null`，由调用方判 —— 见 bilingual_toggle.dart）。
      titleTrailing: bilingual != null && bilingual.translatable
          ? BilingualToggle(
              enabled: bilingual.enabled,
              onChanged: bilingual.setEnabled,
              tooltip: _toggleTooltip(bilingual),
            )
          : null,
      lyrics: _StageLyrics(state: lyricsState, bilingual: bilingual),
    );

    // 左右滑切歌（原版 `App.tsx:332-378` 的 useTrackSwipe，挂在 `<section.stage>` 上）。
    // `next()` / `previous()` 返回 Future<void>，这里包一层 lambda 当 VoidCallback。
    return SwipeToSwitchTrack(
      onPrev: () => player.previous(),
      onNext: () => player.next(),
      child: preview,
    );
  }
}

/// 「双语」开关的读屏说明，逐字对译 `BilingualToggle.tsx:26-38` 的 `titleMap`。
///
/// 四档取 [BilingualState.state]（`TranslationState`），其余落回开关自身的开 / 关
/// 说明。`error` 档优先用 [BilingualState.note]（原版 `transNote || '中文译文获取失败'`）。
String _toggleTooltip(BilingualState b) => switch (b.state) {
  TranslationState.loading => '正在获取中文译文…',
  TranslationState.none => '译文库里没有这首歌的中文译文',
  TranslationState.unavailable => '中文译文依赖本地代理服务（npm run dev）',
  TranslationState.error => b.note.isNotEmpty ? b.note : '中文译文获取失败',
  _ => b.enabled ? '关闭中文译文对照' : '开启中文译文对照',
};

/// 播放卡内的歌词条整块：状态行 + 固定高度的紧凑歌词视图。
///
/// 对译 `App.tsx:498-530` 的 `<div className="stage__lyrics">`：
///   * 状态行只在「有话要说」时出现 —— 原版是
///     `{(transNote || status) && <p ...>}`，译文说明优先于歌词状态（`:499-502`）；
///   * 窄屏（`< 900`）的 ready 态隐藏状态行（app.css:3988-3990：
///     「小屏不显示『歌词自动匹配自…』这行来源说明；加载 / 失败状态仍保留」），
///     所以要判 `width < 900` 且只在非加载、非失败时藏。
///
/// 状态为空（ready 且无译文说明）时整块 `SizedBox.shrink()` —— 但**歌词本体仍要
/// 占位**，原版 `.lyrics--compact` 的高度是写死的 clamp，不随状态行有无伸缩。
class _StageLyrics extends StatelessWidget {
  const _StageLyrics({required this.state, required this.bilingual});

  final LyricsState? state;
  final BilingualState? bilingual;

  @override
  Widget build(BuildContext context) {
    final lyrics = state;
    // provider 还没接上（T15 之前的装配）：保留 M1 的占位块，不闪不塌。
    if (lyrics == null) return const _LyricsSlot();

    final note = bilingual?.note ?? '';
    final status = note.isNotEmpty ? note : lyrics.status;
    final loading = lyrics.state == LyricsLoad.loading;
    final failed =
        lyrics.state == LyricsLoad.missing || lyrics.state == LyricsLoad.error;
    final narrow = MediaQuery.sizeOf(context).width < _kNarrowWidth;
    // 窄屏 ready 态藏状态行（CSS 只在 `[data-state="ready"]` 上隐藏，加载 / 失败
    // 两档照旧显示）。译文说明非空时不算 ready —— 它有话要说，必须显示。
    final hiddenOnNarrow = narrow && !loading && !failed && note.isEmpty;
    final showStatus = status.isNotEmpty && !hiddenOnNarrow;

    // `.stage__lyrics`：桌面保持 clamp(112,15vh,132) 的预览条；窄屏按
    // app.css:3977-3987 改成 `flex: 1 1 0 / min-height: 0`，由外层 [PlayerCard]
    // 用 Expanded 把剩余高度全给歌词 —— 这是 React 窄屏「歌词一直铺到控制区
    // 上方」与旧 Flutter「只露 3 行」差别的根因。
    // 不自己包 Expanded：外层 [StagePreview.info] 已经用 Expanded 把整块
    // 歌词区撑满，这里只需在内部把「状态行以外的高度」交给歌词列表。
    final inPlayerCard = PlayerCardScope.maybeOf(context) != null;
    final desktop = isDesktop(MediaQuery.sizeOf(context).width);
    final statusLine = showStatus
        ? LyricsStatusLine(
            status: status,
            loading: loading,
            failed: failed,
            showRetry: lyrics.showRetry,
            onRetry: lyrics.retry,
          )
        : null;
    const lyricsBox = LyricsView(variant: LyricsVariant.compact);
    final Widget lyricsArea;
    if (inPlayerCard && !desktop) {
      lyricsArea = const Expanded(child: lyricsBox);
    } else {
      final viewport = MediaQuery.sizeOf(context).height;
      final wanted = math.min(compactLyricsHeight(viewport), viewport * 0.15);
      lyricsArea = SizedBox(height: wanted, child: lyricsBox);
    }
    return Column(
      mainAxisSize: inPlayerCard && !desktop
          ? MainAxisSize.max
          : MainAxisSize.min,
      children: [?statusLine, lyricsArea],
    );
  }
}

/// 纯展示的播放卡：测试与预览用它，不依赖任何状态层。
class StagePreview extends StatelessWidget {
  const StagePreview({
    required this.title,
    required this.artist,
    required this.album,
    required this.total,
    this.elapsed = kTimeUnknown,
    this.position,
    this.totalFromKernel,
    this.coverPath = '',
    this.coverArtist,
    this.broken = false,
    this.lyrics,
    this.titleTrailing,
    this.onOpenLyrics,
    this.glassLevel,
    this.playing = false,
    this.spinResetKey,
    super.key,
  });

  final String title;
  final String artist;
  final String album;

  /// 静态的当前时间；给了 [position] 就不用它（实时值以 [position] 为准）。
  final String elapsed;

  /// 总时长文案，已格式化（未知时 `--:--`）。
  ///
  /// 标签里有时长时走这里；没有时由 [totalFromKernel] 现场换算（终审 minor 3）。
  final String total;

  /// 内核报的总时长（秒）；标签没时长时用它，实时值以它为准。
  /// null = 标签已经有时长（元数据是权威，不被内核的旧读数盖掉）。
  final ValueListenable<double?>? totalFromKernel;

  /// 实时进度（秒）：只有时间行订阅它。
  final ValueListenable<double>? position;

  final String coverPath;

  /// 生成卡的派生歌手（原曲目的 `track.artist` 原文，**空串是有效值**）。
  ///
  /// 只影响碟面的生成卡种子，不影响展示 —— 展示走 [artist]（空歌手会被
  /// 替换成「未知歌手」）。灯箱（cover_lightbox.dart）与歌词页都用
  /// `track.artist` 现算生成卡；这里必须给同一个入参，否则同一首歌的碟面
  /// 与放大图会是两张不同的生成卡。
  ///
  /// null = 调用点没给（纯展示用例）→ 退回 [artist]；空态由
  /// [kIdleStageArtist] 判定，与本字段无关。
  final String? coverArtist;

  final bool broken;

  /// 歌词区整块（T18 由 [Stage] 传进来：状态行 + 紧凑歌词视图）。
  ///
  /// null 时退回 M1 的占位块（66px + 一个波形图标）—— 纯展示组件不许假设
  /// 状态层存在，否则既有的预览用例与 T18 之前的调用点会全部要改。
  final Widget? lyrics;

  /// 标题行尾部槽（T18：放「双语」开关）。
  ///
  /// null 时这一行只有歌名、居中位置不变（原版 css 注释：「没有译文开关时
  /// 这一行只有歌名，居中位置不变」）。
  final Widget? titleTrailing;

  /// 点曲目区进歌词页（原版 `App.tsx` 的 `onStageClick`）。整块曲目区都算热区 ——
  /// 封面四周的留白、歌名与歌词之间的空隙同样能点（见 [build] 的
  /// `stage-tap-to-lyrics`）；封面 / 双语开关 / 歌词行各有自己的识别器，先入先赢。
  /// null 时保持 M1 的空实现（点了不抛、也不做事）。
  final VoidCallback? onOpenLyrics;

  /// 卡面 alpha 缩放系数（M3 T7，--glass-level）。null = 主题原样（1）——
  /// 由 [Stage] 从 ThemeState 读出注入；纯展示测试不传即得 M1 观感。
  final double? glassLevel;

  /// 播放中（M3 T13）：黑胶旋转、唱臂落针、光晕呼吸的驱动信号。
  final bool playing;

  /// 曲目身份（M3 后续修）：换歌时碟面旋转相位置回 0° —— 新唱片从 12 点方向
  /// 重新转起，而不是接着上一张停下的角度。null = 纯展示调用点，不跟踪换歌。
  final Object? spinResetKey;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final skinState = watchThemeState(context);
    final sangmo = skinState?.isSangmo ?? false;
    final kids = skinState?.isKids ?? false;
    final kidsClear = KidsClearScope.of(context);
    final viewport = MediaQuery.sizeOf(context);
    // `.stage__cover-wrap` 的直径：桌面按 `--cover-size` 四档，手机按 `--disc-size`
    // （`clamp(176px, 28vh, 212px)`，见 [kStageDiscSize] 与 app.css 的手机档）。
    // 从前手机用「coverSize × 1.2」= 180，比 React 桑墨的 176 还大 4px；
    // 2026-12-03 起两端统一到 176→212 这一档随高度长的口径。
    final discSize = math.min(
      kStageDiscSize(viewport.width, viewport.height),
      math.max(0.0, viewport.width - 28 - 40),
    );
    // 在 [PlayerCard] 内部时：外层已经画好卡面、边框、圆角、玻璃底与阴影，
    // 这里必须把自己的 chrome 剥掉（app.css:510-518 的
    // `.player > .stage { border:none; border-radius:0; background:none;
    // box-shadow:none; backdrop-filter:none }`），否则中间会多出一道缝。
    // 另外 React 的 Stage 里没有「当前 / 总时长」这一行 —— 时间只在
    // transport 的进度条两端（App.tsx:979/:1004），所以一并隐藏。
    final inPlayerCard = PlayerCardScope.maybeOf(context) != null;
    final desktop = isDesktop(viewport.width);
    // 空态判定：歌手是占位文案 [kIdleStageArtist]（只有 Stage 在没有曲目时这么传）。
    // 空态没有可派生的歌手 → 音符占位碟；其余一律画生成卡。
    final idle = artist == kIdleStageArtist;
    // 生成卡种子用**原曲目的 raw artist**（[coverArtist]，空串是有效值），
    // 不能用展示文案：空歌手会被替换成「未知歌手」，灯箱 / 歌词页却拿空串
    // 现算（'unknown' 种子），两边会画出两张不同的卡。
    final generatedArtist = idle ? null : (coverArtist ?? artist);

    final cover = Semantics(
      key: const Key('cover-disc'),
      button: true,
      label: broken ? '$title（无法播放）封面' : '$title 封面',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // M2b T11：打开封面灯箱（原版 stage__cover-wrap 的点击，
        // App.tsx:430-433 —— stopPropagation 防止冒泡成「进歌词页」；
        // 这里封面热区与曲目区热区本来就是两个 GestureDetector，天然不冒泡）。
        // 控制器没注册（部分纯展示测试）时点了不做事 —— watch<T?>() 容错。
        onTap: context.read<LightboxController?>()?.open,
        child: Stack(
          alignment: Alignment.center,
          // 桑墨唱臂的支点/笔帽落在盘缘之外，默认 Clip.hardEdge 会切掉半圈。
          clipBehavior: Clip.none,
          children: [
            CoverDisc(
              coverPath: coverPath,
              size: discSize,
              sangmo: sangmo,
              sangmoDark: tokens.brightness == Brightness.dark,
              kids: kids,
              // M3 T13：播放中旋转（暂停冻角）；空态不转。
              spinning: playing && title != kIdleStageTitle,
              // 换曲目时旋转相位置回 0°（换一张唱片从头转）。
              spinResetKey: spinResetKey,
              // M2b T10：无封面文件时碟面画生成卡（resolver 第 4 级）。
              // 只有空态（没有曲目，歌手是占位文案）才没有派生源、保留音符占位碟；
              // 有曲目就一律画 —— 歌手为空的曲目同样画 'unknown' 种子那张，
              // 与灯箱 / 歌词页同图（见 [coverArtist] 的注释）。
              fallbackArtist: generatedArtist,
              fallbackTitle: title == kIdleStageTitle ? '' : title,
            ),
            // 唱臂（M3 T13）：覆盖在碟面之上（原版 .stage__tonearm
            // position:absolute inset:0，:836-843），pointer-events none。
            // 空态也画 —— React 的 VinylPlatter 无条件带唱臂（App.tsx:525-566），
            // 没在播时摆到暂停位（经典 -45° / 桑墨 -35°）；从前这里按空态整根藏掉，于是空态碟面
            // 比 React 少一截（见 docs 的对照图）。
            IgnorePointer(
              child: SizedBox(
                width: discSize,
                height: discSize,
                child: Tonearm(
                  spinning: playing,
                  size: discSize,
                  ink: sangmo,
                  brush: kids,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final info = Semantics(
      key: const Key('stage-hit-area'),
      button: true,
      label: '查看歌词：$title',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 进完整歌词页（原版 `onStageClick` 派发 app:open-lyrics-page）。
        // null 时不给回调：GestureDetector 在 onTap 为 null 时不参与竞技场，
        // 与 M1 那个空实现的可观察行为一致（点了不抛、也不做事）。
        onTap: onOpenLyrics,
        child: Column(
          mainAxisSize: inPlayerCard ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _titleRow(context, tokens),
            // `.stage__artist { margin-top: 6px }`、`.stage__album { margin-top: 4px }`
            // （app.css:1061-1077）。
            const SizedBox(height: 6),
            Text(
              artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              // 暗色主题 / 插画够透时的白字：浅色实卡仍保持原来的次级灰。
              // 歌手 / 专辑不再各降一档不透明度：画上这一档同色，只靠字号分主次。
              style: TextStyle(
                fontSize: 13.5,
                color: tokens.brightness == Brightness.dark || kidsClear
                    ? KidsInk.text
                    : tokens.textDim,
                shadows: kidsClear ? KidsInk.shadowSoft : null,
              ),
            ),
            if (album.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                album,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                // 暗色主题专辑名也跟歌手 / 歌名一起纯白；浅色保持原来的次级灰。
                style: TextStyle(
                  fontSize: 11.5,
                  color: tokens.brightness == Brightness.dark || kidsClear
                      ? KidsInk.text
                      : tokens.textFaint,
                  shadows: kidsClear ? KidsInk.shadowSoft : null,
                ),
              ),
            ],
            // `.stage__lyrics` 与信息区的间距：stage 的 `gap: 16px`（:757），
            // 窄屏 @media 收到 14（:3944）。
            SizedBox(height: inPlayerCard ? (desktop ? 16 : 14) : 10),
            // 状态层还没接上（或纯展示的调用点没给）时，退回 M1 的占位块。
            // 在 [PlayerCard] 里歌词区用 Expanded 吃掉剩余高度（React 窄屏
            // `.stage__lyrics { flex: 1 1 0 }`，app.css:3977-3980）。
            // 桌面档再套一道宽度上限（`.stage__lyrics { max-width }`，见
            // [stageLyricsMaxWidth]）：原版那一列居中、不随卡片一起摊宽。
            inPlayerCard && !desktop
                ? Expanded(
                    child: _capLyricsWidth(
                      context,
                      lyrics ?? const _LyricsSlot(),
                    ),
                  )
                : _capLyricsWidth(context, lyrics ?? const _LyricsSlot()),
          ],
        ),
      ),
    );

    // 简约模式（封面页）的点击热区在**整块曲目区**上（见下面的 [tapZone]）：
    // 封面四周的留白、封面与信息区之间的那道间距、信息区与歌词条之外的空白
    // 都算（红框那一圈）。里层各有自己的识别器，先入先赢：
    //   * 封面 → 封面灯箱（[cover] 那颗 GestureDetector）；
    //   * 「双语」开关 / 重试按钮 → 各自按钮；
    //   * 歌词行 → 定位到那一句（`LyricsView` 里每行的 GestureDetector）。
    // 从前只有 [info]（歌名 + 歌词）那一片能点，封面旁边那一圈点了没反应。
    // 与 Web 的 `.stage` 整块 `onStageClick`（App.tsx）同一套语义。
    final content = Column(
      mainAxisSize: inPlayerCard ? MainAxisSize.max : MainAxisSize.min,
      // 桌面 `.stage { justify-content: center }`（app.css:5306-5310）：唱机 +
      // 歌名 + 歌词整块在卡内垂直居中。窄屏则由歌词区 `flex:1` 吃掉剩余高度
      // （app.css:4935-4937），所以只有桌面才用 center。
      mainAxisAlignment: inPlayerCard && desktop
          ? MainAxisAlignment.center
          : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // `.stage__cover-wrap { margin-top }`（app.css:884-895）：桌面 CSS 写
        // 80px 是因为 stage 内容整体居中、上下留白均分；Flutter 的 stage 卡高度
        // 与歌词槽的实测高度不同，直接照抄 80 会把唱片压到 React 下方约 70px。
        // 以实机对照为准取 40，桌面 / 手机同档。
        if (inPlayerCard) const SizedBox(height: 40),
        Center(child: cover),
        // `.stage { gap: 16px }`（:757），窄屏 @media 收到 14（:3944）。
        // 插画桌面：React 盘面下沿 438 → 歌名 464，实测 27px；Flutter 盘面
        // 下沿到歌名当前是 34px，这里取 20 把多出的 7px 收掉（见外层 +18 补偿）。
        SizedBox(height: inPlayerCard ? (desktop ? (kids ? 20 : 16) : 14) : 16),
        // 窄屏里 info（含铺满的歌词）吃掉封面以外的全部高度；桌面歌词是定高，
        // 不能再用 Expanded，否则整列会被顶到卡片上沿、丢掉 React 的居中。
        inPlayerCard && !desktop ? Expanded(child: info) : info,
      ],
    );

    /// 把整块曲目区（含卡片内边距那一圈）包成「点空白进歌词页」的热区。
    /// `opaque`：没有子组件落点的留白像素同样要能点到。
    Widget tapZone(Widget child) => GestureDetector(
      key: const Key('stage-tap-to-lyrics'),
      behavior: HitTestBehavior.opaque,
      onTap: onOpenLyrics,
      child: child,
    );

    final timeLine = _TimeLine(
      elapsed: elapsed,
      total: total,
      position: position,
      totalFromKernel: totalFromKernel,
    );

    // 在 [PlayerCard] 里：chrome 由外层那张 `.player` 卡统一画，这里只留
    // padding（`.stage` 窄屏 `clamp(20,4vh,36) 14 16`，app.css:3945）。
    // 时间行也省掉 —— React 的 Stage 没有它，时间在 transport 进度条两端。
    if (inPlayerCard) {
      final padded = Padding(
        // 桌面：`.stage { padding: 26px 24px }`（≥900，app.css:4944-4949）；
        // 窄屏：`padding: clamp(20px, 4vh, 36px) 14px 16px`（app.css:4631-4634）。
        // 从前这里写死 14/20/14/0，桌面左右只剩 14、窄屏底边也少了 16 ——
        // 卡片一大，左右留白和「歌词到控制区」的那截距离都不对。
        padding: desktop
            ? const EdgeInsets.fromLTRB(24, 26, 24, 26)
            : EdgeInsets.fromLTRB(
                14,
                (viewport.height * 0.04).clamp(20.0, 36.0),
                14,
                16,
              ),
        child: content,
      );
      // 插画桌面：React 1440×900 盘面 top=169.125、歌名 top≈464。Flutter 当前
      // 居中后盘面 top=151、歌名 453；整块下移 18px，配合上面 20px 间距即对齐。
      // 窄屏由歌词 flex 吃高度，不做补偿。
      final aligned = kids && desktop
          ? Transform.translate(offset: const Offset(0, 18), child: padded)
          : padded;
      return tapZone(aligned);
    }

    // M3 T7：卡面 alpha 按 glassLevel 缩放（--glass-level；1 = 主题原样，
    // 0 = 全透）。frostLevel>0 时整卡包进磨砂玻璃层。
    // glassLevel 由**调用方**注入（[Stage] 从 ThemeState 读；纯展示的
    // StagePreview 缺省 1——保持「无 provider 也能画」的既有契约）。
    final glass = glassLevel ?? 1.0;

    final Widget card = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kRadiusXl),
        border: Border.all(color: tokens.border),
      ),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 窄屏档（<900）里卡片在 Column 里拿到的是无界高度，不能放 Expanded；
          // 桌面档卡片被拉满左列，内容居中、时间行贴底。
          if (!constraints.hasBoundedHeight) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [content, const SizedBox(height: 10), timeLine],
            );
          }
          return Column(
            children: [
              // T18 起歌词区是 clamp(112px, 15vh, 132px)，比 M1 那个固定 66 的
              // 占位高。矮视口（测试里常见 152px 卡片）下 content 的自然高度会
              // 超过 Expanded 给的空间，Center 只居中、不会压缩，整列就溢出。
              // 用 SizedBox 给足宽度（content 是 crossAxisAlignment.stretch，
              // 需要有限宽），再让 FittedBox 等比缩到可用高度里；桌面正常视口
              // 留白充足，scaleDown 不动任何尺寸。
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.center,
                  child: SizedBox(width: constraints.maxWidth, child: content),
                ),
              ),
              timeLine,
            ],
          );
        },
      ),
    );

    // M3 T7：磨砂层包住整卡（frost==0 时 GlassFrostLayer 原样返回）。
    // frostLevel 从 Stage 的 ThemeState 读取（可空容错），经参数注入。
    final themeState = watchThemeState(context);
    final frost = themeState == null || themeState.isSangmo || themeState.isKids
        ? 0.0
        : themeState.frostLevel;
    return tapZone(
      GlassFrostLayer(
        coverPath: coverPath,
        frostLevel: frost,
        glassLevel: glass,
        colorA: tokens.cardA,
        colorB: tokens.cardB,
        // `.player { background: linear-gradient(165deg, …) }`（app.css:444）
        gradientDegrees: 165,
        // 卡外投影也归玻璃层（画在卡面之下；留在装饰里会盖在卡面上）
        shadow: glass > 0 ? tokens.shadowCard : null,
        child: card,
      ),
    );
  }

  /// `clamp(19px, 4.8vw, 26px)`（app.css:1054）：视口宽的 4.8%，
  /// 下限 19、上限 26。
  static double _titleFontSize(BuildContext context) =>
      (MediaQuery.sizeOf(context).width * 0.048).clamp(19.0, 26.0);

  /// `.stage__lyrics` 的宽度上限（宽 <900 时没有上限，原样返回）。
  ///
  /// 原版是 `max-width` + `.stage { align-items: center }`：块本身居中、宽度
  /// 停在 460 / 520 / 620（见 [stageLyricsMaxWidth]），卡片再宽也不跟着摊开。
  /// 卡片里包的是 `Expanded`，所以只收宽度、高度照旧吃满剩余空间。
  Widget _capLyricsWidth(BuildContext context, Widget child) {
    final maxWidth = stageLyricsMaxWidth(MediaQuery.sizeOf(context).width);
    if (maxWidth == null) return child;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }

  /// 曲名行：歌名居中省略号截断，右侧依次挂「双语」开关与「损坏」角标。
  ///
  /// 对译 `.stage__title-row`（app.css:1039-1044）：`align-items: center` +
  /// `justify-content: center` + `gap: 10px`；没有尾部槽时这一行只有歌名、
  /// 居中位置不变。
  Widget _titleRow(BuildContext context, AppTokens tokens) {
    final trailing = titleTrailing;
    final hasSlot = trailing != null || broken;
    final clearCard = KidsClearScope.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              // `.stage__title { font-size: clamp(19px, 4.8vw, 26px);
              // font-weight: 700; letter-spacing: 0.2px }`（app.css:1052-1059）。
              // 窄屏 450px 时 4.8vw = 21.6，取视口算；纯展示无 MediaQuery 时
              // 用 19 下限（不影响既有几何断言）。
              fontSize: _titleFontSize(context),
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              // 暗色主题 / 插画够透时歌名纯白；浅色实卡沿用原来的深墨色。
              // 画上这一档走 [KidsInk]：一个白 + 一套「暗边 + 柔影」，
              // 与歌词 / 歌手 / 专辑 / 时间码同一套（见 skin-kids.css 第 6 节）。
              color: tokens.brightness == Brightness.dark || clearCard
                  ? KidsInk.text
                  : tokens.text,
              shadows: clearCard ? KidsInk.shadow : null,
            ),
          ),
        ),
        if (hasSlot) const SizedBox(width: 10),
        ?trailing,
        if (broken) ...[
          if (trailing != null) const SizedBox(width: 8),
          const _BrokenBadge(),
        ],
      ],
    );
  }
}

/// 「损坏」角标：`.stage__badge`（danger-soft 底色 + danger-line 描边）。
class _BrokenBadge extends StatelessWidget {
  const _BrokenBadge();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        color: tokens.dangerSoft,
        border: Border.all(color: tokens.dangerLine),
      ),
      child: Text(
        '损坏',
        style: TextStyle(fontSize: 10, color: tokens.dangerInk),
      ),
    );
  }
}

/// M1 的歌词占位块：66px + 一个波形图标。
///
/// 只在调用方**没给** `lyrics` 时用（纯展示的调用点、T18 之前的预览与用例，
/// 以及 T15 还没把 provider 接上时的降级态）。T18 之后的真实入口走
/// [_StageLyrics]。
class _LyricsSlot extends StatelessWidget {
  const _LyricsSlot();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return SizedBox(
      height: _kLegacyLyricsSlotHeight,
      child: Center(
        child: Icon(Icons.graphic_eq, size: 20, color: tokens.progressTrack),
      ),
    );
  }
}

/// `当前 / 总时长` 一行。
///
/// 有 [position] 时只有这一行的 [Text] 跟着 tick 重建 —— 卡片其余部分
/// （封面、曲名、歌词位）不参与重绘。
///
/// 总时长有两条来源（终审 minor 3）：标签里有时长时 [total] 就是定值、
/// [totalFromKernel] 为空；标签没有时 [totalFromKernel] 非空，这一行同时订阅
/// 内核那个 ValueNotifier —— 时长到货时只有这一行 Text 重建，卡片不动。
class _TimeLine extends StatelessWidget {
  const _TimeLine({
    required this.elapsed,
    required this.total,
    required this.position,
    this.totalFromKernel,
  });

  final String elapsed;
  final String total;
  final ValueListenable<double>? position;

  /// 内核报的总时长；null 表示标签已有时长，不必再订阅内核那一路。
  final ValueListenable<double?>? totalFromKernel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final style = TextStyle(
      fontSize: 11.5,
      color: tokens.textFaint,
      // 等宽数字：时间跳动时行宽不抖
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    /// 一行文字：总长文案由外层决定（标签定值或内核实时值）。
    Widget line(String totalText) {
      final source = position;
      if (source == null) {
        return Text(
          '$elapsed / $totalText',
          textAlign: TextAlign.center,
          style: style,
        );
      }
      return ValueListenableBuilder<double>(
        valueListenable: source,
        builder: (context, value, child) => Text(
          '${formatTime(value)} / $totalText',
          textAlign: TextAlign.center,
          style: style,
        ),
      );
    }

    final kernel = totalFromKernel;
    if (kernel == null) return line(total);
    return ValueListenableBuilder<double?>(
      valueListenable: kernel,
      // 内核报 0 / NaN 都算「还不知道」：不许把 --:-- 换成 00:00 那种假象
      builder: (context, value, child) =>
          line(formatTime(value != null && value > 0 ? value : null)),
    );
  }
}
