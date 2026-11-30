import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/lyrics/query.dart';
import 'package:light_music/lyrics/relay_lyrics.dart';
import 'package:light_music/lyrics/upstream.dart';

/// 记录 URL、按预设应答的假上游。
class FakeClient implements HttpJsonClient {
  FakeClient(this.reply);

  FutureOr<JsonOutcome> Function(Uri url) reply;
  final List<Uri> calls = [];

  @override
  Future<JsonOutcome> getJson(
    Uri url, {
    required Duration timeout,
    required Map<String, String> headers,
  }) async {
    calls.add(url);
    return reply(url);
  }
}

final query = normalizeQuery(title: '孤勇者', artist: '陈奕迅', duration: 256);

void main() {
  group('RelayLyrics', () {
    test('把归一化参数原样带进查询串，并读回 ok 结果', () async {
      final client = FakeClient(
        (url) => JsonOk({
          'status': 'ok',
          'syncedLyrics': '[00:01.00]都是勇敢的',
          'plainLyrics': '',
          'source': '酷狗音乐',
        }),
      );
      final relay = RelayLyrics(client: client);

      final record = await relay.lookup(query);

      expect(record, isNotNull);
      expect(record!.status, 'ok');
      expect(record.synced, '[00:01.00]都是勇敢的');
      expect(record.source, '酷狗音乐');
      expect(client.calls.single.path, '/api/lyrics');
      expect(client.calls.single.queryParameters, {
        'track_name': '孤勇者',
        'artist_name': '陈奕迅',
        'duration': '256',
      });
    });

    test('中转说查不到（fallback / not-found）一律当这家没词', () async {
      final client = FakeClient(
        (_) => const JsonOk({'status': 'not-found', 'fallback': true}),
      );
      final relay = RelayLyrics(client: client);

      expect(await relay.lookup(query), isNull);
    });

    test('status ok 但两个歌词栏都空，同样当没词', () async {
      final client = FakeClient(
        (_) => const JsonOk({
          'status': 'ok',
          'syncedLyrics': '',
          'plainLyrics': '   ',
          'source': '汽水音乐',
        }),
      );
      final relay = RelayLyrics(client: client);

      expect(await relay.lookup(query), isNull);
    });

    test('纯文本歌词按 plain 收下，source 缺失时退回通用文案', () async {
      final client = FakeClient(
        (_) => const JsonOk({
          'status': 'ok',
          'syncedLyrics': '',
          'plainLyrics': '第一句\n第二句',
        }),
      );
      final relay = RelayLyrics(client: client);

      final record = await relay.lookup(query);

      expect(record, isNotNull);
      expect(record!.synced, '');
      expect(record.plain, '第一句\n第二句');
      expect(record.source, '线上歌词库');
    });

    test('网络失败 / 限流 / 超时都吞成 null，不改写整体结论', () async {
      for (final outcome in <JsonOutcome>[
        const JsonNetwork(),
        const JsonTimeout(),
        const JsonStatus(429),
        const JsonStatus(502),
      ]) {
        final client = FakeClient((_) => outcome);
        final relay = RelayLyrics(client: client);
        expect(await relay.lookup(query), isNull, reason: '$outcome');
      }
    });

    test('取消原样上抛（它不是「这家没词」）', () async {
      final cancel = CancelToken()..cancel();
      final client = FakeClient((_) => const JsonOk({'status': 'ok'}));
      final relay = RelayLyrics(client: client);

      expect(
        () => relay.lookup(query, cancel: cancel),
        throwsA(isA<RequestAborted>()),
      );
      expect(client.calls, isEmpty);
    });

    test('曲名空时不发请求', () async {
      final client = FakeClient((_) => const JsonOk({'status': 'ok'}));
      final relay = RelayLyrics(client: client);
      final empty = normalizeQuery(title: '', artist: '', duration: 0);

      expect(await relay.lookup(empty), isNull);
      expect(client.calls, isEmpty);
    });
  });
}
