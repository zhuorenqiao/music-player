// test/cover/netease_cover_test.dart
//
// 第二源（网易云）的认歌与取图。**两步链路**：搜索 → 认歌 → song/detail 取图。
// 2026-11 实测：搜索响应里的 album 只有数字 picId，没有 picUrl，拼不出图片地址。
// 网络走假 client，绝不打真接口。
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/cover/netease_cover.dart';
import 'package:light_music/lyrics/query.dart';
import 'package:light_music/lyrics/upstream.dart';

/// 假 HttpJsonClient：记录请求，按 handler 返回预设 outcome。
class FakeJsonClient implements HttpJsonClient {
  FakeJsonClient(this.handler);

  final JsonOutcome Function(Uri url) handler;

  final List<Uri> requests = <Uri>[];
  final List<Duration> timeouts = <Duration>[];
  final List<Map<String, String>> headers = <Map<String, String>>[];

  bool get hitDetail => requests.any((url) => url.path.endsWith('/song/detail'));

  @override
  Future<JsonOutcome> getJson(
    Uri url, {
    required Duration timeout,
    required Map<String, String> headers,
  }) async {
    requests.add(url);
    timeouts.add(timeout);
    this.headers.add(headers);
    return handler(url);
  }
}

/// 搜索响应里的一条曲目：**只有 album.picId，没有 picUrl**（真实形状）。
Map<String, Object?> searchSong({
  Object? id = 1,
  String? name = '晴天',
  double? duration = 269000,
  List<Object?>? artists,
}) => <String, Object?>{
  'id': id,
  'name': name,
  'duration': duration,
  'artists': artists ?? <Object?>[
    <String, Object?>{'id': 6452, 'name': '周杰伦'},
  ],
  'alias': <Object?>[],
  // 真实响应就长这样：picId 是数字，没有任何 URL 字段。
  'album': <String, Object?>{'id': 185811, 'name': '叶惠美', 'picId': 109951170413587092},
};

Map<String, Object?> searchPayload(List<Map<String, Object?>> songs) => <String, Object?>{
  'result': <String, Object?>{'songs': songs, 'songCount': songs.length},
};

/// `song/detail` 的响应：顶层 songs，album.picUrl 在这里。
Map<String, Object?> detailPayload(String picUrl) => <String, Object?>{
  'songs': <Object?>[
    <String, Object?>{
      'id': 1,
      'name': '晴天',
      'duration': 269000,
      'artists': <Object?>[
        <String, Object?>{'name': '周杰伦'},
      ],
      'album': <String, Object?>{'id': 185811, 'name': '叶惠美', 'picUrl': picUrl},
    },
  ],
};

/// 搜索返回命中、detail 返回指定图（或 null 表示 detail 失败）。
FakeJsonClient clientWith({String? picUrl, bool searchHit = true}) => FakeJsonClient((url) {
  if (url.path.endsWith('/song/detail')) {
    return picUrl == null ? const JsonStatus(500) : JsonOk(detailPayload(picUrl));
  }
  return JsonOk(searchPayload(searchHit ? <Map<String, Object?>>[searchSong()] : <Map<String, Object?>>[]));
});

LyricsQuery queryOf({
  String title = '晴天',
  String artist = '周杰伦',
  int duration = 269,
}) => normalizeQuery(title: title, artist: artist, duration: duration.toDouble());

void main() {
  test('搜索命中 → detail 取图 → 按 full 档派生尺寸，来源标 Netease', () async {
    final client = clientWith(picUrl: 'https://p2.music.126.net/-NVLOT5==/109951170413587092.jpg');

    final result = await neteaseCoverSearch(query: queryOf(), client: client);

    expect(result.status, 'ok');
    expect(result.source, 'Netease');
    // 网易云的尺寸参数是「宽y高」，不是 x。
    expect(
      result.url,
      'https://p2.music.126.net/-NVLOT5==/109951170413587092.jpg?param=600y600',
    );
    expect(client.hitDetail, isTrue, reason: '必须走 song/detail，搜索响应里没有可用 URL');
    // 两跳：搜索 + detail。
    expect(client.requests, hasLength(2));
    expect(client.requests.first.queryParameters['type'], '1');
    expect(client.requests.first.queryParameters['limit'], '20');
    expect(client.requests.first.queryParameters['s'], isNotEmpty);
    expect(client.requests.last.queryParameters['ids'], '[1]');
    expect(client.timeouts.first, const Duration(seconds: 8));
    expect(client.headers.first['Accept'], 'application/json');
    expect(client.headers.first['User-Agent'], 'light-music-react/1.0 (+vite dev middleware)');
  });

  test('saver（弱网/省流量）时按 card 档派生尺寸', () async {
    final client = clientWith(picUrl: 'https://p2.music.126.net/-NVLOT5==/109951170413587092.jpg');

    final result = await neteaseCoverSearch(query: queryOf(), client: client, saver: true);

    expect(result.status, 'ok');
    expect(
      result.url,
      'https://p2.music.126.net/-NVLOT5==/109951170413587092.jpg?param=320y320',
      reason: 'saver 封顶 card(320)，省七成字节而观感几乎无差',
    );
  });

  test('搜索命中但 detail 没有图 → not-found', () async {
    final client = clientWith(picUrl: null);
    final result = await neteaseCoverSearch(query: queryOf(), client: client);
    expect(result.status, 'not-found');
  });

  test('搜索没命中：不浪费一次 detail 请求', () async {
    final client = clientWith(picUrl: 'https://p2.music.126.net/x.jpg', searchHit: false);
    final result = await neteaseCoverSearch(query: queryOf(), client: client);
    expect(result.status, 'not-found');
    expect(client.hitDetail, isFalse);
  });

  test('空曲名：不发请求，直接 empty-query', () async {
    final client = clientWith(picUrl: 'https://p2.music.126.net/x.jpg');
    final result = await neteaseCoverSearch(
      query: queryOf(title: '  ', artist: ''),
      client: client,
    );
    expect(result.status, 'empty-query');
    expect(client.requests, isEmpty);
  });

  test('预先取消 → aborted', () async {
    final cancel = CancelToken()..cancel();
    final client = clientWith(picUrl: 'https://p2.music.126.net/x.jpg');
    final result = await neteaseCoverSearch(
      query: queryOf(),
      client: client,
      cancel: cancel,
    );
    expect(result.status, 'aborted');
    expect(client.requests, isEmpty);
  });

  test('上游非 200 / 超时 / 连不上 → 当 miss，不外抛', () async {
    for (final outcome in <JsonOutcome>[
      const JsonStatus(503),
      const JsonTimeout(),
      const JsonNetwork(),
      const JsonBadPayload(),
    ]) {
      final client = FakeJsonClient((_) => outcome);
      final result = await neteaseCoverSearch(query: queryOf(), client: client);
      expect(result.status, 'not-found');
    }
  });

  test('client 抛异常 → 当 miss，不外抛', () async {
    final result = await neteaseCoverSearch(query: queryOf(), client: _ThrowingClient());
    expect(result.status, 'not-found');
  });

  test('歌名对不上的结果不给图（宁可不返回也不给错图）', () async {
    final client = FakeJsonClient((url) {
      if (url.path.endsWith('/song/detail')) {
        return JsonOk(detailPayload('https://p2.music.126.net/live.jpg'));
      }
      return JsonOk(
        searchPayload(<Map<String, Object?>>[
          searchSong(name: '晴天 (Live)', duration: 300000),
        ]),
      );
    });
    final result = await neteaseCoverSearch(query: queryOf(duration: 269), client: client);
    expect(result.status, 'not-found', reason: '时长差 31 秒，前缀命中也没有背书');
    expect(client.hitDetail, isFalse);
  });
}

/// 每次 getJson 都抛：验证封面链路会把异常吞掉。
class _ThrowingClient implements HttpJsonClient {
  @override
  Future<JsonOutcome> getJson(
    Uri url, {
    required Duration timeout,
    required Map<String, String> headers,
  }) async {
    throw StateError('boom');
  }
}
