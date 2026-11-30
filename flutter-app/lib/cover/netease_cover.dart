// lib/cover/netease_cover.dart
//
// 第二封面源：网易云音乐。iTunes 未命中之后才轮到它。
//
// 为什么要第二源：iTunes 只覆盖「上架了 Apple Music」的专辑。华语流行、网络歌手、
// 内地独立发行、数字专辑、OST 这些经常压根不在 iTunes 曲库里 —— 而这恰恰是
// 中文用户曲库的主体。反过来，这些歌在网易云上几乎都有专辑图（网易云给的是
// CDN 原图，`?param=NyN` 就能派生任意尺寸）。
//
// **认歌规则不另造一套**，直接复用歌词链路的 translatePairs → parseNetEaseSongs
// → pickTranslatableSong（见 lyrics/netease_match.dart）。那套规则已经被
// 「前缀命中必须有时长或歌手背书」「派生候选必须严格」「时长差 >20 秒直接淘汰」
// 这些门槛磨过多轮，能挡住「Yellow」配上「Yellow (Live)」这类错配。
// 封面链路另写一套打分几乎是必然错位的：同一个曲名，歌词认对了封面认错，
// 用户看到的就是「歌词是这首、封面是另一首」。
//
// 三个刻意的取舍：
// * **只在 iTunes 之后跑**：网易云搜索要串行试多个候选（还带派生候选），
//   比 iTunes 的一次两区搜索重得多。封面是可选装饰，不值得为它阻塞首屏。
// * **两步走**：搜索 → 认歌 → `song/detail` 取图。搜索响应里的 `album.picId`
//   是个数字，拼不出图片地址（CDN 路径带加密段）。多一次请求只发生在「认到了歌」
//   之后，没认到就直接跳过。
// * **不重试、不进冷却闸**：封面链路失败一律静默下沉（Global Constraints），
//   错误不打扰、下次还值得一试。重试会把「网易云暂时抽风」放大成整批预取变慢。
// * **命中但没图 = 继续试下一个候选**：候选不同往往对应不同歌（对调、从曲名里
//   拆出来的），这首没图不代表别的候选也没图。
//
// 纯 Dart + HttpJsonClient 接缝，测试不碰真网络。
import '../lyrics/netease_match.dart'
    show TranslateCandidate, parseNetEaseSongs, pickTranslatableSong, translatePairs;
import '../lyrics/query.dart' show LyricsQuery;
import '../lyrics/upstream.dart' show CancelToken, HttpJsonClient, JsonOk;
import 'cover_sizes.dart' show CoverScene, coverSizeFor, coverUrlAt;
import 'itunes_source.dart' show CoverMatch;

/// 上游：网易云搜索（与歌词/译文链路同一个接口、同一份参数语义）。
final Uri _searchEndpoint = Uri.parse('https://music.163.com/api/search/get');

/// 上游：歌曲详情。搜索响应里只有 `album.picId`（数字），**没有可用 URL** ——
/// 网易云图片 CDN 的路径带一段加密哈希（`p2.music.126.net/-NVLOT5vt9I91LRiZV1TCQ==/...jpg`），
/// 从 picId 拼不出来；`song/detail?ids=[id]` 的响应才带 `album.picUrl`。
/// 2026-11 实测确认，别改成「从搜索结果直接取」。
final Uri _detailEndpoint = Uri.parse('https://music.163.com/api/song/detail');

/// 单候选超时：对齐 React 侧 TRANSLATE_TIMEOUT = 8s（music-api.ts:69）。
const Duration _searchTimeout = Duration(seconds: 8);

/// 与歌词链路逐字一致的上游请求头（upstream.dart:37-41 / music-api.ts:77-80）：
/// 不带 Referer / Cookie / 浏览器 UA —— 这三样都会让网易云的风控更敏感。
const Map<String, String> _upstreamHeaders = <String, String>{
  'Accept': 'application/json',
  'User-Agent': 'light-music-react/1.0 (+vite dev middleware)',
};

/// 网易云封面匹配。永不抛错；失败一律以 [CoverMatch.status] 表达。
///
/// 流程：`translatePairs` 生成候选 → 逐个候选搜 `type=1&limit=20` →
/// `pickTranslatableSong` 认歌 → 取 `albumPicUrl` → 按 full 档派生尺寸。
///
/// 候选追加 `{name: trackName, artist: ''}` 发生在 translatePairs 去重**之后**
///（与歌词链路同款，见 translate_source.dart:229-234 的注释）—— 同一关键词
/// 可能多搜一次，这是照抄原版的行为，不要「优化」掉：artist 为空的候选在
/// 本地文件歌手字段脏掉时是唯一的救命稻草。
Future<CoverMatch> neteaseCoverSearch({
  required LyricsQuery query,
  required HttpJsonClient client,
  CancelToken? cancel,
  bool saver = false,
}) async {
  if (query.trackName.isEmpty) {
    return const CoverMatch(status: 'empty-query', message: '曲目信息不足，无法匹配封面');
  }
  if (cancel?.isCancelled ?? false) {
    return const CoverMatch(status: 'aborted');
  }

  final candidates = <TranslateCandidate>[
    ...translatePairs(query.trackName, query.artistName),
    TranslateCandidate(name: query.trackName, artist: '', strict: false),
  ];

  for (final candidate in candidates) {
    if (cancel?.isCancelled ?? false) {
      return const CoverMatch(status: 'aborted');
    }
    final keyword = candidate.keyword;
    if (keyword.isEmpty) {
      continue;
    }
    try {
      final outcome = await client.getJson(
        _searchEndpoint.replace(queryParameters: <String, String>{
          's': keyword,
          'type': '1',
          'limit': '20',
        }),
        timeout: _searchTimeout,
        headers: _upstreamHeaders,
      );
      // 非 200 / 超时 / 连不上 / 坏 JSON 一律当该候选 miss，继续下一个。
      if (outcome is! JsonOk) {
        continue;
      }
      final songs = parseNetEaseSongs(outcome.json);
      final song = pickTranslatableSong(
        songs,
        trackName: candidate.name,
        artistName: candidate.artist,
        duration: query.duration,
        strict: candidate.strict,
      );
      if (song == null) {
        continue;
      }
      // 认到歌之后才查封面（多一次请求，但只在命中时发）。
      final picture = await _fetchSongPicture(song.id, client);
      if (picture.isEmpty) {
        // 认到了歌但没专辑图 —— 换下一个候选还有机会（候选不同往往不是同一首）。
        continue;
      }
      return CoverMatch(
        status: 'ok',
        // 落盘统一用 full 档：一张图同时喂列表、卡片、播放页（小档靠显示层
        // 降采样，见 cover_sizes.dart 的「尺寸不进缓存键」约定）。
        // saver（弱网 / 省流量）封顶到 card，省七成字节而观感几乎无差。
        url: coverUrlAt(picture, coverSizeFor(CoverScene.full, saver: saver)),
        source: 'Netease',
      );
    } catch (_) {
      // client 抛异常（含取消）：封面链路一律下沉，不区分原因。
      continue;
    }
  }
  return const CoverMatch(status: 'not-found');
}

/// 取一首歌的专辑封面地址；查不到 / 任何失败都返回 `''`（静默下沉，不抛）。
///
/// `ids` 参数是 JSON 数组字面量（`[123]`），`Uri.replace` 会负责把方括号编码成
/// `%5B` / `%5D` —— 服务端两侧都接受。
Future<String> _fetchSongPicture(int songId, HttpJsonClient client) async {
  try {
    final outcome = await client.getJson(
      _detailEndpoint.replace(queryParameters: <String, String>{
        'ids': '[$songId]',
      }),
      timeout: _searchTimeout,
      headers: _upstreamHeaders,
    );
    if (outcome is! JsonOk) {
      return '';
    }
    final songs = parseNetEaseSongs(outcome.json);
    return songs.isEmpty ? '' : songs.first.albumPicUrl;
  } catch (_) {
    return '';
  }
}
