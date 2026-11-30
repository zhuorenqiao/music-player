// lib/sleep/sleep_audio_cache_io.dart
//
// 助手声景缓存（桌面 / 移动）：临时目录下 `light_music_sleep/<id>-v7.wav`。
//
// 文件名带版本号：声景配方改过之后，旧缓存（`<id>.wav` / `-v2.wav` / `-v3.wav` / `-v4.wav` / `-v5.wav` / `-v6.wav`）必须作废，
// 否则用户重装/重启后听到的还是上一版的「沙沙」噪声。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'sleep_audio.dart' show SleepAudioCache, generateSleepWavForId;
import 'sleep_track.dart';

/// 工厂：`folderOverride` 声明成 `Object?` 是为了与 Web 版签名一致
/// （Web 上没有 `Directory` 这个概念）；桌面这里只接受 `Directory`，
/// 其余值按「没有覆盖」处理（测试传错类型时退回临时目录）。
SleepAudioCache createSleepAudioCache({Object? folderOverride}) =>
    SleepAudioCacheImpl(
      folderOverride: folderOverride is Directory ? folderOverride : null,
    );

/// 生产实现见 `sleep_audio.dart` 的 [SleepAudioCache]；Web 端是另一个人实现。
class SleepAudioCacheImpl implements SleepAudioCache {
  SleepAudioCacheImpl({this.folderOverride});

  /// 当前声景配方版本；改动 `_buildRain` / `_buildOcean` / `_buildWind`
  /// 等生成逻辑时同步 +1。
  static const String version = 'v7';

  /// 测试用：指定一个现成目录，避免碰 path_provider 的平台通道。
  final Directory? folderOverride;

  final Map<String, String> _paths = <String, String>{};

  Future<Directory> _folder() async {
    final base =
        folderOverride ??
        Directory('${(await getTemporaryDirectory()).path}/light_music_sleep');
    if (!await base.exists()) {
      await base.create(recursive: true);
    }
    return base;
  }

  @override
  Future<String> fileFor(SleepTrack track) async {
    final cached = _paths[track.id];
    if (cached != null && await File(cached).exists()) return cached;
    final folder = await _folder();

    // 旧版缓存直接删掉：一条 32 秒 WAV 有 4.1MB，留着只会占空间，
    // 更麻烦的是旧声音会被继续播出来。
    for (final legacyName in <String>['${track.id}.wav', '${track.id}-v2.wav', '${track.id}-v3.wav', '${track.id}-v4.wav', '${track.id}-v5.wav', '${track.id}-v6.wav']) {
      final legacy = File('${folder.path}/$legacyName');
      if (await legacy.exists()) {
        await legacy.delete();
      }
    }

    final file = File('${folder.path}/${track.id}-$version.wav');
    if (!await file.exists() || await file.length() < 1024) {
      final bytes = await compute(generateSleepWavForId, track.id);
      await file.writeAsBytes(bytes, flush: true);
    }
    _paths[track.id] = file.path;
    return file.path;
  }
}
