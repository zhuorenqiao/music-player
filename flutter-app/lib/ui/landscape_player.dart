// lib/ui/landscape_player.dart
//
// 小尺寸横屏（手机横过来 / 矮窗口）的**唯一视图**：
// 左边歌词、右边封面，控制条收在歌词列底部。
//
// 为什么要单独一页（与 React `LandscapePlayer` 一一对应）：
//   * 宽度可能 ≥900（932×430、1386×640），桌面双栏会挂上 400px 列表；
//   * 高度只有 390–640，`Stage` 那套「封面 46vh + 信息 + 歌词 + 控制条」
//     纵向叠不下，标题与进度条会被顶出视口；
//   * `LyricsPage` 虽然也是「左歌词、右封面」，但它的控制条在整页最底下，
//     封面被挤成 360 的小方图，且顶栏还留着「简约 / 沉浸」切换。
//
// 所以这一档把两页拼成一张卡：左列「歌名 → 歌词 → 迷你条 → 控制条」一列
// 到底，右列封面吃满剩余高度（顶部给顶栏那排图标留 44）。没有第二个视图
// 可切，`TransportBar(landscape: true)` 不显示频谱、不接管进退沉浸的手势。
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
import 'bilingual_toggle.dart';
import 'lyrics_view.dart';
import 'radio_bar.dart';
import 'sleep_bar.dart';
import 'track_artwork.dart';
import 'transport.dart';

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
    final track = player.view.value.current;
    final lyrics = context.watch<LyricsState>();
    final cover = context.watch<CoverState?>();
    final lightbox = context.read<LightboxController?>();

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
      padding: EdgeInsets.fromLTRB(
        18 + insets.left,
        10 + insets.top,
        18 + insets.right,
        8 + insets.bottom,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 56,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Head(track: track, titleSize: titleSize, tokens: tokens),
                const SizedBox(height: 2),
                Expanded(
                  child: _LyricsArea(lyrics: lyrics, tokens: tokens),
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
              // 顶栏那排图标浮在封面右上角：封面从它下沿开始；底边再留 6，
              // 与 React `.landscape-player__art { padding: 44px 4px 6px }` 同。
              padding: const EdgeInsets.only(top: 44, bottom: 6),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // 方图边长与 React `min(100%, calc(100svh - 96px), 520px)`
                  // 同口径：高度先减 96（顶栏 44 + 上下呼吸位），宽了再让列宽收。
                  final side = math.min(
                    math.min(constraints.maxWidth, size.height - 96),
                    520.0,
                  );
                  if (side <= 0) return const SizedBox.shrink();
                  return Center(
                    child: TrackArtwork(
                      size: side,
                      coverPath: coverPath,
                      fallbackArtist: track?.artist ?? '',
                      fallbackTitle: track?.title ?? '',
                      onOpenLightbox: lightbox?.open,
                      artworkKey: const Key('landscape-cover'),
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
  });

  final Track? track;
  final double titleSize;
  final AppTokens tokens;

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
                    color: tokens.text,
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
            style: TextStyle(fontSize: 12.5, color: tokens.textDim),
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
  const _LyricsArea({required this.lyrics, required this.tokens});

  final LyricsState lyrics;
  final AppTokens tokens;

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
                color: tokens.textDim,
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
