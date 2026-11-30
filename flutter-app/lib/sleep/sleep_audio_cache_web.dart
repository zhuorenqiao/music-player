// lib/sleep/sleep_audio_cache_web.dart
//
// 助手声景缓存（Web）：没有临时目录，生成的 WAV 字节直接进平台资源层，
// 返回一个引用（`webdata/sleep/<id>-v7.wav`），播放时由平台层换成 Blob URL。
//
// 语义与桌面一致：同 id 复用同一份字节（本次会话内），生成后不再重算。
// 例外是「刷新后」：字节不进 IndexedDB（一条 32 秒 WAV 4.1MB，没必要为了
// 睡眠音常驻存储配额），下次启动会重新生成一次（`compute` 在 Web 上就是
// 同线程执行）。
import 'package:flutter/foundation.dart';

import '../core/platform_files.dart';
import 'sleep_audio.dart' show SleepAudioCache, generateSleepWavForId;
import 'sleep_track.dart';

SleepAudioCache createSleepAudioCache({Object? folderOverride}) =>
    SleepAudioCacheImpl();

class SleepAudioCacheImpl implements SleepAudioCache {
  static const String version = 'v7';

  static const String _directory = 'webdata/sleep';

  final Map<String, String> _refs = <String, String>{};

  @override
  Future<String> fileFor(SleepTrack track) async {
    final cached = _refs[track.id];
    if (cached != null && platformExistsSync(cached)) return cached;

    final bytes = await compute(generateSleepWavForId, track.id);
    final ref = platformJoin(_directory, '${track.id}-$version.wav');
    await platformRegisterAudio(
      ref: ref,
      bytes: bytes,
      mime: 'audio/wav',
      // 睡眠声景一首 4.1MB，刷新后重新生成不到一秒 —— 不占音频库的配额。
      persist: false,
    );
    _refs[track.id] = ref;
    return ref;
  }
}
