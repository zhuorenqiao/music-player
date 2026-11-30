import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/core/app_prefs.dart';
import 'package:light_music/lyrics/translate_cache.dart';
import 'package:light_music/lyrics/translate_source.dart';
import 'package:light_music/lyrics/upstream.dart';

/// 按 host 分流：网易云一律网络失败（等价浏览器里被 CORS 拦），
/// MyMemory 返回逐行「中译：…」。
class WebLikeClient implements HttpJsonClient {
  WebLikeClient({this.machineFail});

  final JsonOutcome? machineFail;
  final List<String> hosts = [];

  @override
  Future<JsonOutcome> getJson(
    Uri url, {
    required Duration timeout,
    required Map<String, String> headers,
  }) async {
    hosts.add(url.host);
    if (url.host.contains('mymemory')) {
      if (machineFail != null) return machineFail!;
      final lines = (url.queryParameters['q'] ?? '').split('\n');
      return JsonOk({
        'responseStatus': 200,
        'responseData': {
          'translatedText': [for (final line in lines) '中译：$line'].join('\n'),
        },
      });
    }
    return const JsonNetwork();
  }
}

void main() {
  late Directory dir;
  late TranslationDiskCache disk;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('translate-machine-test');
    disk = TranslationDiskCache(directory: dir.path);
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('web：人工译文连不上 → 机翻命中，source 标「机器翻译」', () async {
    final client = WebLikeClient();
    final result = await TranslateSource(
      client: client,
      disk: disk,
      machineFallback: true,
    ).fetch(
      title: 'Yesterday',
      artist: 'The Beatles',
      duration: 125,
      lyricsText: '[00:01.00]Yesterday\n[00:05.00]All my troubles seemed so far away',
    );

    expect(result.status, 'ok');
    expect(result.source, '机器翻译 · MyMemory');
    expect(result.reason, isEmpty);
    // 时间轴原样保留：对齐层按原句落位
    expect(result.translatedLyrics, contains('[00:01.00]中译：Yesterday'));
    // 网易云仍然先试过（追问链路保持原顺序）
    expect(client.hosts.first, 'music.163.com');
    expect(client.hosts.last, 'api.mymemory.translated.net');
  });

  test('安卓 / 桌面：machineFallback 关闭时行为和以前完全一样（error）', () async {
    final client = WebLikeClient();
    final result = await TranslateSource(
      client: client,
      disk: disk,
    ).fetch(
      title: 'Yesterday',
      artist: 'The Beatles',
      duration: 125,
      lyricsText: '[00:01.00]Yesterday',
    );

    expect(result.status, 'error');
    expect(result.reason, 'unreachable');
    expect(result.message, contains('连不上译文库'));
    expect(client.hosts.every((host) => host == 'music.163.com'), isTrue);
  });

  test('web 但没有歌词原文时不做机翻（没有可翻的行）', () async {
    final client = WebLikeClient();
    final result = await TranslateSource(
      client: client,
      disk: disk,
      machineFallback: true,
    ).fetch(title: 'Yesterday', artist: 'The Beatles', duration: 125);

    expect(result.status, 'error');
    expect(client.hosts.every((host) => host == 'music.163.com'), isTrue);
  });

  test('机翻额度用尽：状态是 error，话术说清原因', () async {
    final client = WebLikeClient(
      machineFail: const JsonOk({
        'responseStatus': 403,
        'responseDetails': 'You have reached the quota limit',
      }),
    );
    final result = await TranslateSource(
      client: client,
      disk: disk,
      machineFallback: true,
    ).fetch(
      title: 'Yesterday',
      artist: 'The Beatles',
      duration: 125,
      lyricsText: '[00:01.00]Yesterday',
    );

    expect(result.status, 'error');
    expect(result.reason, 'machine-quota');
    expect(result.message, contains('机器翻译额度已用完'));
  });

  test('机翻成功的结果会写进索引缓存，第二次不再打网络', () async {
    final client = WebLikeClient();
    final prefs = AppPrefs.inMemory();
    final source = TranslateSource(
      client: client,
      disk: disk,
      index: TranslationIndexCache(prefs),
      machineFallback: true,
    );
    const lyrics = '[00:01.00]Yesterday';
    final first = await source.fetch(
      title: 'Yesterday',
      artist: 'The Beatles',
      duration: 125,
      lyricsText: lyrics,
    );
    expect(first.status, 'ok');

    final callsAfterFirst = client.hosts.length;
    final second = await TranslateSource(
      client: client,
      disk: disk,
      index: TranslationIndexCache(prefs),
      machineFallback: true,
    ).fetch(
      title: 'Yesterday',
      artist: 'The Beatles',
      duration: 125,
      lyricsText: lyrics,
    );
    expect(second.status, 'ok');
    expect(second.source, '机器翻译 · MyMemory');
    expect(client.hosts.length, callsAfterFirst);
  });
}
