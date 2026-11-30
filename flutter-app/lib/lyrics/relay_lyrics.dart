// lib/lyrics/relay_lyrics.dart
//
// Web 专用补位源：把汽水 / 酷狗 / 网易云交给 CloudBase 中转（lyrics-relay）。
//
// 为什么 web 需要这一层：这三家的接口都没有 `Access-Control-Allow-Origin`，
// 浏览器 XHR 会被 CORS 直接拦掉；汽水还要抓分享页、必须用移动端 UA，而浏览器
// 里 `User-Agent` 是 forbidden header，设上去也会被静默丢弃。结果就是 web 上
// 四源只剩 LRCLIB 一条腿，中文歌大量「搜不到 / 搜错」。React 版早就用
// `cloudfunctions/lyrics-relay` 解决了同一个问题（src/lib/lyrics-source.js:53），
// Flutter 版移植时把代理砍成了直连（只在安卓/Windows 成立）。
//
// 中转只返回一家最优结果（服务端按语言裁决：中文歌 酷狗 → 汽水，西文歌 汽水 → 酷狗），
// 查不到时回 `status: not-found`；这里一律吞成 null，让外层接着走剩下的补位链
// —— 与其余 LyricsProvider 的失败语义一致（静默、不改写整体结论）。
import 'lyrics_cache.dart';
import 'lyrics_provider.dart';
import 'query.dart';
import 'upstream.dart';

/// 中转默认地址。需要切环境时用
/// `--dart-define=LIGHT_MUSIC_LYRICS_RELAY=<url>` 覆盖，不影响已发布的构建。
const String _defaultEndpoint = String.fromEnvironment(
  'LIGHT_MUSIC_LYRICS_RELAY',
  defaultValue:
      'https://caidan-1-d9glqugbu5be15778-1316655607.ap-shanghai.app.tcloudbase.com'
      '/api/lyrics',
);

/// 单程预算：服务端三家并行跑，最慢的一家 16s，留一倍余量。
const Duration _timeout = Duration(seconds: 25);

/// 中转查不到的兜底来源字面量（映射不到具体站点时界面只说「线上歌词库」）。
const String _fallbackSource = '线上歌词库';

/// 通过 CloudBase 中转取歌词（仅 web 装配使用）。
class RelayLyrics implements LyricsProvider {
  RelayLyrics({
    required this.client,
    this.endpoint = _defaultEndpoint,
    this.timeout = _timeout,
    this.sleep,
  });

  final HttpJsonClient client;
  final String endpoint;
  final Duration timeout;
  final Future<void> Function(Duration)? sleep;

  @override
  Future<LyricsRecord?> lookup(LyricsQuery query, {CancelToken? cancel}) async {
    if (query.trackName.isEmpty) {
      return null;
    }
    final url = Uri.parse(endpoint).replace(
      queryParameters: {
        'track_name': query.trackName,
        if (query.artistName.isNotEmpty) 'artist_name': query.artistName,
        if (query.duration > 0) 'duration': '${query.duration}',
      },
    );
    try {
      final json = await requestJsonClientPolicy(
        client,
        url,
        timeout: timeout,
        attempts: 1,
        classify: _classify,
        cancel: cancel,
        sleep: sleep,
      );
      return _toRecord(json);
    } on RequestAborted {
      // 取消不是「这家没词」，原样上抛，由外层静默处理。
      rethrow;
    } catch (_) {
      return null;
    }
  }

  /// 中转的响应与 `/api/lyrics`（music-api.ts）同构：`status` + 两个歌词栏。
  /// `not-found` / `fallback` / 缺正文一律 null。
  LyricsRecord? _toRecord(Object? json) {
    if (json is! Map) {
      return null;
    }
    if (json['status'] != 'ok') {
      return null;
    }
    final synced = json['syncedLyrics'] is String
        ? json['syncedLyrics'] as String
        : '';
    final plain = json['plainLyrics'] is String
        ? json['plainLyrics'] as String
        : '';
    if (synced.trim().isEmpty && plain.trim().isEmpty) {
      return null;
    }
    final source = json['source'] is String && (json['source'] as String).trim().isNotEmpty
        ? (json['source'] as String).trim()
        : _fallbackSource;
    return LyricsRecord(
      status: 'ok',
      synced: synced,
      plain: plain,
      source: source,
    );
  }
}

UpstreamFailure _classify(JsonOutcome outcome) =>
    classifyOutcome(outcome, '歌词中转');
