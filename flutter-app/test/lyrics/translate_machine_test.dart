import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/lyrics/lrc_parser.dart';
import 'package:light_music/lyrics/translate_align.dart';
import 'package:light_music/lyrics/translate_machine.dart';
import 'package:light_music/lyrics/upstream.dart';

/// 按 URL 应答的假上游；记下每次请求的 langpair / q，方便断言分片与语言判定。
class FakeClient implements HttpJsonClient {
  FakeClient(this.reply);

  FutureOr<JsonOutcome> Function(Uri url, int call) reply;
  final List<Uri> calls = [];

  @override
  Future<JsonOutcome> getJson(
    Uri url, {
    required Duration timeout,
    required Map<String, String> headers,
  }) async {
    calls.add(url);
    return reply(url, calls.length - 1);
  }
}

/// 按行数原样「翻译」的应答：`中译：<原文>`，行数与入参一致。
JsonOutcome echoZh(Uri url) {
  final q = url.queryParameters['q'] ?? '';
  final lines = q.split('\n');
  return JsonOk({
    'responseStatus': 200,
    'responseData': {
      'translatedText': [for (final line in lines) '中译：$line'].join('\n'),
    },
  });
}

void main() {
  group('fetchMachineTranslation', () {
    test('带时间轴的歌词：原时间轴逐行回填，langpair 按字符集判成 en', () async {
      final client = FakeClient((url, _) => echoZh(url));
      final lyrics =
          '[00:10.00]Never gonna give you up\n'
          '[00:14.00]Never gonna let you down';

      final result = await fetchMachineTranslation(client, lyricsText: lyrics);

      expect(result.isOk, isTrue);
      expect(result.translatedLrc, contains('[00:10.00]中译：Never gonna give you up'));
      expect(result.translatedLrc, contains('[00:14.00]中译：Never gonna let you down'));
      expect(client.calls.single.queryParameters['langpair'], 'en|zh-CN');
    });

    test('译完能按原时间轴 1:1 落回展示行', () async {
      final client = FakeClient((url, _) => echoZh(url));
      final lyrics = '[00:10.00]Hello\n[00:14.00]World';
      final result = await fetchMachineTranslation(client, lyricsText: lyrics);
      final display = [
        const LyricLine(time: 10, text: 'Hello'),
        const LyricLine(time: 14, text: 'World'),
      ];

      final slots = alignTranslation(display, result.translatedLrc, result.originalLrc);

      expect(slots, ['中译：Hello', '中译：World']);
    });

    test('纯文本歌词：造等距时间戳，原文 + 译文同刻，纯文本路径按行匹配', () async {
      final client = FakeClient((url, _) => echoZh(url));
      final result = await fetchMachineTranslation(
        client,
        lyricsText: 'Hello\nWorld',
      );

      expect(result.translatedLrc, '[00:00.00]中译：Hello\n[00:01.00]中译：World\n');
      expect(result.originalLrc, '[00:00.00]Hello\n[00:01.00]World\n');
      final slots = alignTranslation(
        [
          const LyricLine(time: double.nan, text: 'Hello'),
          const LyricLine(time: double.nan, text: 'World'),
        ],
        result.translatedLrc,
        result.originalLrc,
      );
      expect(slots, ['中译：Hello', '中译：World']);
    });

    test('日文歌词判成 ja（假名优先于拉丁）', () async {
      final client = FakeClient((url, _) => echoZh(url));
      await fetchMachineTranslation(client, lyricsText: '君の知らない物語');

      expect(client.calls.single.queryParameters['langpair'], 'ja|zh-CN');
    });

    test('超过 450 字符自动分片，逐包请求', () async {
      final lines = [
        for (var i = 0; i < 40; i += 1)
          '[00:${i.toString().padLeft(2, '0')}.00]line $i ${'x' * 20}',
      ];
      final client = FakeClient((url, _) => echoZh(url));
      final result = await fetchMachineTranslation(
        client,
        lyricsText: lines.join('\n'),
      );

      expect(result.isOk, isTrue);
      expect(client.calls.length, greaterThan(1));
      // 每包都不超过 450 字符
      for (final url in client.calls) {
        expect((url.queryParameters['q'] ?? '').length, lessThanOrEqualTo(450));
      }
    });

    test('行数对不上时拆成逐行重试，不会整首丢', () async {
      final client = FakeClient((url, call) {
        final q = url.queryParameters['q'] ?? '';
        final count = q.split('\n').length;
        // 第一包故意少回一行
        if (call == 0 && count > 1) {
          return const JsonOk({
            'responseStatus': 200,
            'responseData': {'translatedText': '只有一行'},
          });
        }
        return echoZh(url);
      });
      final result = await fetchMachineTranslation(
        client,
        lyricsText: 'Hello\nWorld',
      );

      expect(result.isOk, isTrue);
      expect(result.translatedLrc, contains('中译：Hello'));
      expect(result.translatedLrc, contains('中译：World'));
    });

    test('额度用尽：reason 是 machine-quota，话术与 React 一致', () async {
      final client = FakeClient(
        (_, _) => const JsonOk({
          'responseStatus': 403,
          'responseDetails': 'You have reached the quota limit',
        }),
      );
      final result = await fetchMachineTranslation(client, lyricsText: 'Hello');

      expect(result.isOk, isFalse);
      expect(result.reason, 'machine-quota');
      expect(result.message, '机器翻译额度已用完（仅网页静态版）');
    });

    test('HTTP 不通：按 unreachable 归类，不吞成「没译文」', () async {
      final client = FakeClient((_, _) => const JsonNetwork());
      final result = await fetchMachineTranslation(client, lyricsText: 'Hello');

      expect(result.isOk, isFalse);
      expect(result.reason, 'unreachable');
      expect(result.message, contains('连不上机器翻译'));
    });

    test('空歌词行不发请求', () async {
      final client = FakeClient((url, _) => echoZh(url));
      final result = await fetchMachineTranslation(client, lyricsText: '   \n\n');

      expect(result.isOk, isFalse);
      expect(client.calls, isEmpty);
    });
  });
}
