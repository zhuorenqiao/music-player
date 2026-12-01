// lib/ui/track_artwork.dart
//
// 方图封面（歌词页右栏 / 小尺寸横屏右栏共用）。
//
// 规格逐字取自 app.css 的 `.lyrics-page__cover`：
//   * 1:1 方图、24px 圆角、1px `--border-strong` 描边、`--shadow-card` 落影；
//   * 图底下垫一层 `--tint-1`，没有封面文件时画生成卡；
//   * 点击开灯箱由 [onOpenLightbox] 决定，null 时是不可点容器（纯展示测试）。
//
// 从 `lyrics_page.dart` 抽出来，是因为 2026-11-30 的小横屏唯一视图
// （`landscape_player.dart`）右列需要同一张图 —— 两处各画一份的话，
// 圆角 / 描边 / 生成卡很容易在后续改动里走样。
import 'package:flutter/material.dart';

import '../core/breakpoints.dart';
import '../core/platform_files.dart';
import '../cover/generated_cover.dart';
import '../theme/app_tokens.dart';
import 'generated_cover_view.dart';
import 'local_track_cover.dart';

class TrackArtwork extends StatelessWidget {
  const TrackArtwork({
    required this.size,
    required this.coverPath,
    this.fallbackArtist = '',
    this.fallbackTitle = '',
    this.onOpenLightbox,
    this.artworkKey,
    super.key,
  });

  /// 方图边长（调用方按列宽 / 视口高度自己夹）。
  final double size;

  /// 当前封面路径；空串走生成卡。
  final String coverPath;

  /// 生成卡派生字段（无封面文件时画生成卡）。
  final String fallbackArtist;
  final String fallbackTitle;

  /// 点封面开灯箱；null = 不可点。
  final VoidCallback? onOpenLightbox;

  /// 挂在方图容器上的 Key（既有测试用 `lyrics-page-cover` 找它）。
  final Key? artworkKey;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final art = ClipRRect(
      borderRadius: BorderRadius.circular(kRadiusXl),
      child: Container(
        key: artworkKey,
        width: size,
        height: size,
        decoration: BoxDecoration(
          border: Border.all(color: tokens.borderStrong),
          borderRadius: BorderRadius.circular(kRadiusXl),
          color: tokens.tint1,
          boxShadow: tokens.shadowCard,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(kRadiusXl - 1),
          child: Builder(
            builder: (context) {
              // 图源走平台层：桌面是磁盘文件，Web 是内存图片。
              final provider =
                  coverPath.isNotEmpty && platformExistsSync(coverPath)
                  ? platformImageProvider(coverPath)
                  : null;
              if (provider == null) {
                return _GeneratedCover(
                  artist: fallbackArtist,
                  title: fallbackTitle,
                );
              }
              return Image(
                image: provider,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (context, error, stack) => _GeneratedCover(
                  artist: fallbackArtist,
                  title: fallbackTitle,
                ),
              );
            },
          ),
        ),
      ),
    );
    if (onOpenLightbox == null) return art;
    return Semantics(
      button: true,
      label: '放大封面图片',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpenLightbox,
        child: Focus(canRequestFocus: true, child: art),
      ),
    );
  }
}

/// 无封面文件时的生成卡（与 [TrackArtwork] 同一套派生）。
class _GeneratedCover extends StatelessWidget {
  const _GeneratedCover({required this.artist, required this.title});

  final String artist;
  final String title;

  @override
  Widget build(BuildContext context) {
    if (artist.isEmpty) {
      return const LocalTrackCover(key: Key('lyrics-page-placeholder'));
    }
    return GeneratedCoverView(
      spec: generatedCoverSpec(artist, title),
      size: double.infinity,
    );
  }
}
