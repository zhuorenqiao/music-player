// lib/ui/landscape_player.dart
//
// 小尺寸横屏（手机横过来 / 矮窗口）的**唯一视图**：
// 左边歌词、右边唱片（与皮肤同款的旋转盘面 + 唱臂），控制条收在歌词列底部。
//
// 为什么要单独一页（与 React `LandscapePlayer` 一一对应）：
//   * 宽度可能 ≥900（932×430、1386×640），桌面双栏会挂上 400px 列表；
//   * 高度只有 390–640，`Stage` 那套「封面 46vh + 信息 + 歌词 + 控制条」
//     纵向叠不下，标题与进度条会被顶出视口；
//   * `LyricsPage` 虽然也是「左歌词、右封面」，但它的控制条在整页最底下，
//     封面被挤成 360 的小方图，且顶栏还留着「简约 / 沉浸」切换。
//
// 所以这一档把两页拼成一张卡：左列「歌名 → 歌词 → 迷你条 → 控制条」一列
// 到底，右列唱片按视口高度收一档（0.66）并在列内上下居中，上下留白相等。
// 没有第二个视图可切，`TransportBar(landscape: true)` 不显示频谱、不接管进退沉浸的手势。
//
// 断点与 React `HANDSET_LANDSCAPE_QUERY` 同口径：[isHandsetLandscape]。
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../playback/track.dart';
import '../state/bilingual_state.dart';
import '../state/cover_state.dart';
import '../state/lightbox_controller.dart';
import '../state/lyrics_state.dart';
import '../state/player_state.dart';
import '../theme/app_tokens.dart';
import '../theme/kids_clear_scope.dart';
import '../theme/kids_ink.dart';
import '../theme/theme_state.dart';
import 'bilingual_toggle.dart';
import 'lyrics_view.dart';
import 'radio_bar.dart';
import 'sleep_bar.dart';
import 'tonearm.dart';
import 'transport.dart';
import 'vinyl_deck.dart';

class LandscapePlayer extends StatelessWidget {
  const LandscapePlayer({
    required this.onOpenSleep,
    required this.onOpenRadio,
    super.key,
  });

  final VoidCallback onOpenSleep;
  final VoidCallback onOpenRadio;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final size = MediaQuery.sizeOf(context);
    final insets = MediaQuery.paddingOf(context);
    final player = context.watch<PlayerState>();
    final view = player.view.value;
    final track = view.current;
    final playing = view.playing;
    final lyrics = context.watch<LyricsState>();
    final cover = context.watch<CoverState?>();
    final lightbox = context.read<LightboxController?>();
    final skin = context.watch<ThemeState?>();
    final sangmo = skin?.isSangmo ?? false;
    final kids = skin?.isKids ?? false;
    final kidsClear = KidsClearScope.of(context);

    final coverPath = track == null
        ? ''
        : (cover?.coverForDisplay(
                cover: track.cover,
                artist: track.artist,
                title: track.title,
                trackId: track.id,
              ) ??
              track.cover);

    // 两列宽度比与 React `.landscape-player` 的 56 / 44 一致；间距 clamp(14, 2.4vw, 36)。
    final gap = (size.width * 0.024).clamp(14.0, 36.0);
    final titleSize = (size.height * 0.042).clamp(20.0, 28.0);

    return Padding(
      // 上下的 10 与 React `.landscape-player` 的 padding 同档：右列封面居中后，
      // 页边到封面的上下留白就一样（原来上 10 / 下 8，差 2）。
      padding: EdgeInsets.fromLTRB(
        18 + insets.left,
        10 + insets.top,
        18 + insets.right,
        10 + insets.bottom,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 56,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Head(
                  track: track,
                  titleSize: titleSize,
                  tokens: tokens,
                  kidsClear: kidsClear,
                ),
                const SizedBox(height: 2),
                Expanded(
                  child: _LyricsArea(
                    lyrics: lyrics,
                    tokens: tokens,
                    kidsClear: kidsClear,
                  ),
                ),
                SleepBar(onOpen: onOpenSleep),
                RadioBar(onOpen: onOpenRadio),
                const TransportBar(landscape: true),
              ],
            ),
          ),
          SizedBox(width: gap),
          Expanded(
            flex: 44,
            child: Padding(
              // 只留左右 4（React `.landscape-player__art { padding: 0 4px }`）。
              // 上下不再写 padding：封面在列内居中，上下留白天然相等。
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // 盘径与 React `min(100%, calc((app-height - 20px) * 0.66), 520px)`
                  // 同口径：先按视口高（去掉上下各 10）的 0.66 算，宽了再让列宽收。
                  final side = math.min(
                    math.min(constraints.maxWidth, (size.height - 20) * 0.66),
                    520.0,
                  );
                  if (side <= 0) return const SizedBox.shrink();
                  // 不再是方图：和 Stage 同一套唱片（盘面 + 唱臂 + 标签）。
                  // 皮肤纹理由 [CoverDisc] 的 sangmo / kids 开关接管，尺寸仍沿用横屏盘径。
                  return Center(
                    child: Semantics(
                      key: const Key('landscape-cover'),
                      button: true,
                      label: '${track?.title ?? '—'} 封面',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: lightbox?.open,
                        child: SizedBox(
                          width: side,
                          height: side,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              CoverDisc(
                                coverPath: coverPath,
                                size: side,
                                spinning: playing && track != null,
                                sangmo: sangmo,
                                kids: kids,
                                sangmoDark:
                                    tokens.brightness == Brightness.dark,
                                spinResetKey: track?.id,
                                // 空态（没有曲目）不画生成卡，退占位碟；
                                // 有曲目但没封面、歌手为空时仍画 'unknown' 那张。
                                fallbackArtist: track?.artist,
                                fallbackTitle: track?.title ?? '',
                              ),
                              IgnorePointer(
                                child: SizedBox(
                                  width: side,
                                  height: side,
                                  child: Tonearm(
                                    spinning: playing,
                                    size: side,
                                    ink: sangmo,
                                    brush: kids,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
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

/// 左列页头：歌名 + 双语开关 / 艺人 · 专辑。
class _Head extends StatelessWidget {
  const _Head({
    required this.track,
    required this.titleSize,
    required this.tokens,
    required this.kidsClear,
  });

  final Track? track;
  final double titleSize;
  final AppTokens tokens;
  final bool kidsClear;

  @override
  Widget build(BuildContext context) {
    final bilingual = context.watch<BilingualState>();
    final parts = <String>[
      if (track != null && track!.artist.isNotEmpty) track!.artist,
      if (track != null && track!.album.isNotEmpty) track!.album,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 2, 2, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  track?.title ?? '—',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: titleSize,
                    fontWeight: FontWeight.w700,
                    height: 1.16,
                    letterSpacing: 0.01,
                    color: kidsClear ? KidsInk.text : tokens.text,
                    shadows: kidsClear ? KidsInk.shadow : null,
                  ),
                ),
              ),
              if (bilingual.translatable) ...[
                const SizedBox(width: 8),
                BilingualToggle(
                  enabled: bilingual.enabled,
                  onChanged: bilingual.setEnabled,
                ),
              ],
            ],
          ),
          const SizedBox(height: 3),
          Text(
            parts.isEmpty ? '未知歌手' : parts.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              color: kidsClear ? KidsInk.text : tokens.textDim,
              shadows: kidsClear ? KidsInk.shadowSoft : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// 歌词区：有行就铺满滚动；三态且一行都没有时给居中的一句话 + 重试。
///
/// 与 React `LandscapePlayer` 一样，**ready 态的状态行不显示**（横屏高度紧，
/// 来源 / 译文说明不占这一行），只有 loading / missing / error 的空态块说话。
class _LyricsArea extends StatelessWidget {
  const _LyricsArea({
    required this.lyrics,
    required this.tokens,
    required this.kidsClear,
  });

  final LyricsState lyrics;
  final AppTokens tokens;
  final bool kidsClear;

  @override
  Widget build(BuildContext context) {
    final hasLines = lyrics.cues.isNotEmpty || lyrics.plainLines.isNotEmpty;
    final showBlock = !hasLines && (lyrics.state != LyricsLoad.ready);
    if (showBlock) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              lyrics.status.isNotEmpty ? lyrics.status : '正在加载歌词…',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.6,
                color: kidsClear ? KidsInk.faint : tokens.textDim,
                shadows: kidsClear ? KidsInk.shadowSoft : null,
              ),
            ),
            if (lyrics.showRetry) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: lyrics.retry,
                style: TextButton.styleFrom(
                  foregroundColor: tokens.accentLight,
                  minimumSize: const Size(64, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  textStyle: const TextStyle(fontSize: 12.5),
                ),
                child: const Text('重试'),
              ),
            ],
          ],
        ),
      );
    }
    return const LyricsView(variant: LyricsVariant.landscape);
  }
}
