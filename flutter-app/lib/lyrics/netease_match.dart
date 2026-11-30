// lib/lyrics/netease_match.dart
//
// 对译 React 版 src/server/music-api.ts:417-561：normText、coreTitle、artistNames、
// artistHitSong、pickTranslatableSong、translatePairs，以及搜索结果 `result.songs`
// 的安全解析（music-api.ts:524-529）。纯函数、无 IO、无状态、无 Flutter 依赖。
//
// 移植时守住的非显而易见 JS 语义（每条都有用例钉，见 test/lyrics/netease_match_test.dart）：
// * normText 的字符类是**第三套**，与 T9 的 translate_lang / translate_align 都不同：
//   含全角 `！？` 和 `«»『』「」`，但**不含**括号（括号留给 coreTitle 的前缀逻辑）。
//   别改去复用 T9 那两套，否则全角问号的歌名会归一不一致；
// * coreTitle 的括号剥离是 while 到不动点（`(Live)(Remastered)` 要逐层剥，见
//   `(feat. a) [Live] 【伴奏】` 那条），且括号内容类排除括号本身 → **不跨嵌套**
//   （`十年 (甲 (乙))` 剥不动）；剥完括号再单剥一个尾部分隔符，分隔符只认半角 `-–—:,;`，
//   而且**只剥一个**（`十年 - ,` 留 `十年 - `）；
// * trimEnd / trim 用的是 JS 的空白集合（== `\s`），不是 Dart 的 `trim()`：
//   Dart 还认 U+0085（NEL），JS 不认，所以不能直接用内建 trim；
// * artistHitSong 先按 `/ 、 , & feat.` 拆成一个个歌手名再比：只做「整串包含」会误配
//   （`Zzzx Nope` 归一后能包含 `nope`，点号被 normText 吃掉了）；token 长度 ≥3 才开
//   前缀比较，且前缀是**双向**的（token 以 wantArtist 开头 或 wantArtist 以 token 开头）。
//   `feat.` 的 `\b` 会切出一个带点的碎片（`A feat. B` → `A ` / `. B`），靠 normText 吃掉点；
//   入参 wantArtist 由调用方先归一化，本函数**不再**归一化（JS 就是直接比）；
// * pickTranslatableSong 里 song.duration 是**毫秒**，要 /1000 再与秒级 duration 比；
//   无法折算时 diff = +Infinity（Dart 用 double.infinity），于是前缀路径只能靠歌手；
//   前缀路径另有硬上限 diff > 20 直接淘汰（diff === 20 保留）；
// * titleExact 第三条分支与 titlePrefix 各有一个 `>= 3` 门槛，方向别混：前者比的是
//   归一后的**曲名本体** wantCore，后者比的是**整串** wantTitle；
// * score > bestScore 是**严格大于**：同分保留搜索结果里靠前的，bestScore 初值 0 → 0 分不选；
// * translatePairs 的去重发生在「对调 + 拆分」都 push 完之后；调用方在**去重之后**才追加
//   `{name: trackName, artist: '', strict: false}`，那条不参与去重（见 translate_source.dart）。
//
// 与 JS 的一处有意加固：parseNetEaseSong 只收 String 类型的 artists[].name / alias[]，
// JSON 的 num 只收有限数，不做 `String(...)` 强转——搜索结果里混一条怪数据不该让整次匹配
// 失败，也不该被强转成一个能误配的歌手名。

import 'opencc/converter.dart';

/// 归一化要剥的空白：`\s` 之外**额外**含全角空格 U+3000，music-api.ts:420。
final RegExp _spaces = RegExp(r'[\s　]');

/// 归一化要剥的标点，music-api.ts:421。全角 `！？` 与 `«»『』「」` 都在。
///
/// 逐字照抄，不要与 T9 的 translate_align（只有半角 `!`）合并。
final RegExp _punct = RegExp(r'''[,.;:!?·、。，．：；！？"'«»『』「」]''');

/// 尾部括号说明，music-api.ts:433。括号内含 `[^()（）【】\[\]]` → 遇嵌套即不匹配。
final RegExp _tailParen = RegExp(r'\s*[(（【[][^()（）【】\[\]]*[)）】\]]\s*$');

/// 尾部分隔符，music-api.ts:435。只认半角，全角 `：，` 不在类里。
final RegExp _tailSeparator = RegExp(r'\s*[-–—:,;]\s*$');

/// 歌手名拆分符，music-api.ts:450。`feat.` 的 `\b` 会留下一个点，由 [_punct] 吃掉。
final RegExp _artistSep = RegExp(
  r'/|[、,，&；;]|\bfeat\.?\b',
  caseSensitive: false,
);

/// 曲名里内嵌歌手的写法：`刀馬旦 - 李玟` / `刀馬旦-李玟` / `刀馬旦·李玟` / `刀馬旦 | 李玟`。
/// 下载站与本地文件极常见，也是「歌名明明是 A - B，歌词却永远匹配不上」的根因。
/// 两侧各 2 字起才拆：`A - B` / `甲 - 乙` 这种单字既像歌手缩写又像歌名，拆了只会添乱。
final RegExp _embedSpaced = RegExp(r'^(.{2,60}?)\s+[-–—－·|_]\s+(.{2,80})$');
final RegExp _embedTight = RegExp(r'^(.{2,60}?)[-–—－·|_](.{2,80})$');

/// 汉字判定：`track-02` / `Jay-Z` 这类纯拉丁串不该被紧凑分隔符拆开。
final RegExp _cjk = RegExp(r'[\u3400-\u9fff\uf900-\ufaff]');

/// 拉丁 / 数字（normText 之后已全小写）：用来识别 `CoCo李玟` 这种「外文名前缀 + 中文名」。
final RegExp _latin = RegExp(r'[a-z0-9]');

/// 版本标记：拆出来的一段如果是这些词，说明它是后缀而不是歌手名，不能当曲名候选。
final RegExp _versionNoise = RegExp(
  r'^(?:live|remix|remaster(?:ed)?|伴奏|纯伴奏|伴奏版|纯音乐|完整版|超清|无损|官方版|正式版|试听版|现场版?|演唱会版?|mv|hd|hq)$',
  caseSensitive: false,
);

/// 是否按「中文歌」处理：曲名或歌手带汉字（不含假名 / 谚文）。
///
/// 中文曲库（酷狗、汽水）对中文歌的覆盖与响应速度都优于 LRCLIB，中文歌先问这两家；
/// 纯拉丁的曲名与歌手仍保持 LRCLIB 先跑。
bool isChineseTrack(String trackName, String artistName) =>
    _cjk.hasMatch(trackName) || _cjk.hasMatch(artistName);

/// 一条网易云搜索结果（music-api.ts:398-404）。
class NetEaseSong {
  const NetEaseSong({
    required this.id,
    required this.name,
    this.durationMs = 0,
    this.artists = const [],
    this.alias = const [],
    this.albumPicUrl = '',
  });

  final int id;

  final String name;

  /// 毫秒。与 [pickTranslatableSong] 的 `duration`（秒）不是同一单位。
  final double durationMs;

  /// 歌手名，已由 [parseNetEaseSong] 拍平成字符串。
  final List<String> artists;

  /// 别名（同名不同语的曲名）。
  final List<String> alias;

  /// 专辑封面原图地址（`al.picUrl` / `album.picUrl`），没解析到时为 `''`。
  ///
  /// **只有封面链路会读它**：歌词/译文链路完全不碰这个字段，所以给了默认值 ——
  /// 汽水等其它源构造 [NetEaseSong] 时不必补。
  ///
  /// 网易云给的是 CDN 原图，尺寸靠 `?param=NyN` 在取图时派生
  /// （见 cover/cover_sizes.dart 的 [coverUrlAt]），这里不预缩放：同一张图会被
  /// 列表、卡片、播放页按不同档位分别取用。
  final String albumPicUrl;
}

/// 一次认歌尝试的「曲名 + 歌手」，music-api.ts:541-561。
class TranslateCandidate {
  const TranslateCandidate({
    required this.name,
    required this.artist,
    required this.strict,
  });

  final String name;

  final String artist;

  /// 派生候选（对调、从曲名里拆出来的）必须另有歌手证据才认，music-api.ts:462-463。
  final bool strict;

  /// 搜索词：`[artist, name]` 用单空格连接，**歌手在前**（music-api.ts:572）。
  String get keyword =>
      [artist, name].where((part) => part.isNotEmpty).join(' ');
}

/// 匹配用的归一化：繁→简、小写、去空白与常见标点，括号说明留着（靠前缀判断）。
///
/// music-api.ts:417-421。标点类见 [_punct] 的注释。
/// 繁→简与 React 侧同步加在 `normText` 里：网易云结果写成繁体（陳奕迅 / 吻別）时，
/// 逐字比较会判成「歌手对不上」，译文便永远匹配不到（与歌词同一条 root cause）。
String normText(String value) => toSimplified(value)
    .toLowerCase()
    .replaceAll(_spaces, '')
    .replaceAll(_punct, '');

/// 去掉尾部的括号说明与分隔符，得到「歌名本体」，music-api.ts:428-436。
///
/// 《Old Town Road (feat. X)》→《Old Town Road》。循环到不动点，
/// 所以 `(Live)[Remastered]` 这种连写的后缀能逐层剥干净。
///
/// 用 `\s` 而不是 Dart 的 `trim()`：JS 的 trim 不认 U+0085（NEL），Dart 认。
String coreTitle(String value) {
  var text = value;
  var before = '';
  while (before != text) {
    before = text;
    text = text.replaceFirst(_tailParen, '').replaceFirst(_tailSpace, '');
  }
  return text
      .replaceFirst(_tailSeparator, '')
      .replaceFirst(_headSpace, '')
      .replaceFirst(_tailSpace, '');
}

/// JS 语义的「尾部空白」（== `\s`，不含 Dart 独有的 U+0085）。
final RegExp _tailSpace = RegExp(r'\s+$');

/// JS 语义的「首部空白」。
final RegExp _headSpace = RegExp(r'^\s+');

/// JS 语义的 `String.prototype.trim`：两端各剥一遍 `\s`（不含 U+0085）。
String _jsTrim(String value) =>
    value.replaceFirst(_headSpace, '').replaceFirst(_tailSpace, '');

/// 歌手名，只留非空的（music-api.ts:423-425 的 `artistNames`）。
List<String> _artistNames(NetEaseSong song) => [
  for (final name in song.artists)
    if (name.isNotEmpty) name,
];

/// 把「歌名 - 歌手」形式的曲名拆成两段，拆不出返回 null。
///
/// 与 `core/name_split.dart` 的 splitArtistTitleOrNull 不是同一个函数：那边只服务
/// 文件名（`歌手 - 歌名` 一个方向），这边两段都可能是歌名，交给调用方两种顺序都试。
///
/// 紧凑分隔符只在两侧都是中文时认，否则 `track-02` / `Jay-Z` 会被误拆。
({String head, String tail})? splitTitleArtist(String title) {
  // JS 的 `title.trim()` 不含 NEL；Dart 内建 trim 会剥，走 _jsTrim 保持逐字一致。
  final value = _jsTrim(title);
  if (value.isEmpty) return null;
  final spaced = _embedSpaced.firstMatch(value);
  if (spaced != null) {
    final head = _jsTrim(spaced.group(1)!);
    final tail = _jsTrim(spaced.group(2)!);
    return head.isNotEmpty && tail.isNotEmpty
        ? (head: head, tail: tail)
        : null;
  }
  final tight = _embedTight.firstMatch(value);
  if (tight != null) {
    final head = _jsTrim(tight.group(1)!);
    final tail = _jsTrim(tight.group(2)!);
    // 紧凑写法要求分隔符两侧没有空白：否则 `甲 - 乙` 会把空格吞进两段里当成
    // 「甲 」「 乙」的紧凑拆法，绕开 2 字门槛。
    if (head.isNotEmpty &&
        tail.isNotEmpty &&
        head == tight.group(1) &&
        tail == tight.group(2) &&
        _cjk.hasMatch(head) &&
        _cjk.hasMatch(tail)) {
      return (head: head, tail: tail);
    }
  }
  return null;
}

/// 曲名里能拿来当「歌名」比较的几个写法：整串、破折号前段、破折号后段。
///
/// `刀馬旦 - 李玟` → `[刀馬旦 - 李玟, 刀馬旦, 李玟]`。版本标记（`- Live` / `- 伴奏`）
/// 的那一段不进候选，避免把版本号当歌名。
List<String> titleAliases(String title) {
  final full = _jsTrim(title);
  if (full.isEmpty) return const [];
  final out = <String>[full];
  final parts = splitTitleArtist(full);
  if (parts != null &&
      !_versionNoise.hasMatch(parts.head) &&
      !_versionNoise.hasMatch(parts.tail)) {
    out.addAll([parts.head, parts.tail]);
  }
  final seen = <String>{};
  return [
    for (final value in out)
      if (seen.add(normText(value)) && normText(value).isNotEmpty) value,
  ];
}

/// 去掉曲名里内嵌的歌手：`刀馬旦 - 李玟` + 歌手「李玟」→ `刀馬旦`。
///
/// 歌手标签常常是专辑层面的（`周杰伦、方文山`），曲名里却写着真正的演唱者；
/// 不剥掉的话搜索词会变成「周杰伦、方文山 刀馬旦 - 李玟」，每家源都搜不到。
/// 两段都像歌手时无法判断，原样返回（交给候选列表两种顺序都试）。
String stripEmbeddedArtist(String title, String artist) {
  final wantArtist = normText(artist);
  var text = _jsTrim(title);
  if (wantArtist.isEmpty) return text;
  // 最多剥两层：`歌名 - 歌手 - 歌手` 这种叠写也见过。
  for (var round = 0; round < 2; round += 1) {
    final parts = splitTitleArtist(text);
    if (parts == null ||
        _versionNoise.hasMatch(parts.head) ||
        _versionNoise.hasMatch(parts.tail)) {
      break;
    }
    final headHit = artistTokenHit(normText(parts.head), wantArtist);
    final tailHit = artistTokenHit(normText(parts.tail), wantArtist);
    if (tailHit && !headHit) {
      text = parts.head;
      continue;
    }
    if (headHit && !tailHit) {
      text = parts.tail;
      continue;
    }
    break;
  }
  return _jsTrim(text);
}

/// 单个歌手 token 是否算「对上了」。
///
/// 除了全等与双向**前缀**（原规则，token ≥3 才开闸），再加一条**中文后缀**规则：
/// 酷狗把李玟写成 `CoCo李玟`、邓紫棋写成 `G.E.M.邓紫棋`，只比前缀永远对不上。
/// 后缀只认「token 里有拉丁/数字前缀、中文名在尾部」这一种形态，且 ≥2 字：
/// 否则 `陈奕迅` 会以 `奕迅` 后缀配上半个名字，`Zzzx Nope` 也会以 `nope` 后缀误配。
bool artistTokenHit(String token, String wantArtist) {
  if (token.isEmpty || wantArtist.isEmpty) return false;
  if (token == wantArtist) return true;
  if (token.length >= 3 &&
      (token.startsWith(wantArtist) || wantArtist.startsWith(token))) {
    return true;
  }
  if (wantArtist.length >= 2 &&
      _cjk.hasMatch(wantArtist) &&
      _latin.hasMatch(token) &&
      token.endsWith(wantArtist)) {
    return true;
  }
  if (token.length >= 2 &&
      _cjk.hasMatch(token) &&
      wantArtist.endsWith(token)) {
    return true;
  }
  return false;
}

/// 歌手字段（可能是 `A / B`、`feat. X`）里是否有任一人对上。
bool artistHitText(String artistText, String wantArtist) {
  final want = normText(wantArtist);
  if (want.isEmpty) return false;
  for (final part in artistText.split(_artistSep)) {
    final token = normText(part);
    if (token.isNotEmpty && artistTokenHit(token, want)) return true;
  }
  return false;
}

/// 歌手证据，music-api.ts:445-455。
///
/// [wantArtist] 由调用方先 `normText`（本函数不再归一化，与 JS 一致）。
bool artistHitSong(NetEaseSong song, String wantArtist) {
  if (wantArtist.isEmpty) return false;
  final tokens = <String>[];
  for (final value in _artistNames(song)) {
    for (final part in value.split(_artistSep)) {
      final token = normText(part);
      if (token.isNotEmpty) tokens.add(token);
    }
  }
  return tokens.any((token) => artistTokenHit(token, wantArtist));
}

/// 从搜索结果里挑唯一可信的一条，music-api.ts:465-522。
///
/// 译文库错配比歌词错配更糟——整页中文都是别的歌的，用户很难当场发现。
/// 所以门槛收紧：歌名必须一致（整串 / 去掉版本后缀的本体 / 从「歌名 - 歌手」
/// 里拆出的片段都算），且歌手对得上或时长差在 6 秒内。
///
/// 片段按「本体命中」算（34 分，比整串 40 略低）：`刀馬旦 - 李玟` 在库里叫
/// `刀馬旦`，这是本地文件最常见的写法；片段是**全等**比较，不走前缀，所以
/// `Yellow` vs `Yellow Live` 的旧门槛不受影响。
///
/// [duration] 是**秒**，0 表示未知；[strict] 为真时必须有歌手证据：
/// 派生候选里「歌手」本身是猜的，只靠时长很容易配上同名不相干的歌。
NetEaseSong? pickTranslatableSong(
  List<NetEaseSong> songs, {
  required String trackName,
  required String artistName,
  required int duration,
  bool strict = false,
}) {
  final aliases = [
    for (final alias in titleAliases(trackName))
      (name: normText(alias), core: normText(coreTitle(alias))),
  ];
  final wantTitle = aliases.isEmpty ? '' : aliases.first.name;
  final wantCore = aliases.isEmpty ? '' : aliases.first.core;
  final wantArtist = normText(artistName);
  if (wantTitle.isEmpty) return null;
  // 既没有歌手也没有时长可比：只剩歌名这一个证据，歌名全等就认。
  final onlyTitle = wantArtist.isEmpty && !(duration > 0);

  NetEaseSong? best;
  var bestScore = 0;
  for (final song in songs) {
    final name = normText(song.name);
    if (name.isEmpty || song.id == 0) continue;
    final core = normText(coreTitle(song.name));
    // 2 = 整串/别名/本体；1 = 从曲名里拆出的片段；0 = 走前缀兜底。
    var titleLevel = 0;
    if (name == wantTitle ||
        song.alias.any((alias) => normText(alias) == wantTitle) ||
        (wantCore.length >= 3 && core == wantCore)) {
      titleLevel = 2;
    } else {
      for (var index = 1; index < aliases.length; index += 1) {
        final alias = aliases[index];
        if (alias.core.length >= 2 && core == alias.core) {
          titleLevel = 1;
          break;
        }
      }
    }
    // 「Yellow (Acoustic)」「Yellow (Live)」这类带后缀的版本；单向，且 wantTitle 要够长。
    final titlePrefix =
        titleLevel == 0 && wantTitle.length >= 3 && name.startsWith(wantTitle);
    if (titleLevel == 0 && !titlePrefix) continue;
    final artistHit = artistHitSong(song, wantArtist);
    // song.duration 是毫秒；无法折算时按「不知道」处理（JS 的 +Infinity）。
    final millis = song.durationMs;
    final diff = duration > 0 && millis.isFinite && millis > 0
        ? (millis / 1000 - duration).abs()
        : double.infinity;
    final durHit = diff <= 6;
    if (titlePrefix) {
      // 前缀命中必须靠时长或歌手背书，否则「Yellow」会配上「Yellow (Live)」那种
      // 6 分钟版本；背书之后还有 20 秒的硬上限。
      if (!artistHit && !durHit) continue;
      if (diff > 20) continue;
    } else if (titleLevel == 1) {
      // 片段命中：歌名全等已经很强，但仍要歌手或时长之一兜底（同名歌太多）
      if (!artistHit && !durHit) continue;
    } else if (!artistHit && !durHit && !onlyTitle) {
      continue;
    }
    if (strict && !artistHit) continue;
    final score =
        (titleLevel == 2 ? 40 : titleLevel == 1 ? 34 : 18) +
        (artistHit ? 25 : 0) +
        (durHit ? 25 : 0);
    // 严格大于：同分保留搜索结果里靠前的；初值 0 → 0 分不选。
    if (score > bestScore) {
      best = song;
      bestScore = score;
    }
  }
  return best;
}

/// 四种（曲名, 歌手）拆法，music-api.ts:541-561。
///
/// 本地导入的标签有四种写法，顺序即优先级：
///   1. 曲名里内嵌歌手且歌手标签也对得上 → 先剥掉再搜（`刀馬旦 - 李玟` → `刀馬旦`）；
///   2. 正拆；3. 反拆；4. 曲名本身写着「歌名 - 歌手」的两段（两种顺序）。
///
/// 末尾那条 `{name: trackName, artist: '', strict: false}` **不在这里**：
/// 调用方是在去重之后才追加的（artist 为空时会重复搜一次，照抄原版）。
List<TranslateCandidate> translatePairs(String trackName, String artistName) {
  final pairs = <TranslateCandidate>[];
  final stripped = stripEmbeddedArtist(trackName, artistName);
  if (artistName.isNotEmpty &&
      stripped.isNotEmpty &&
      normText(stripped) != normText(trackName)) {
    pairs.add(
      TranslateCandidate(name: stripped, artist: artistName, strict: false),
    );
  }
  pairs.add(TranslateCandidate(name: trackName, artist: artistName, strict: false));
  if (artistName.isNotEmpty && artistName != trackName) {
    pairs.add(
      TranslateCandidate(name: artistName, artist: trackName, strict: true),
    );
  }
  final split = splitTitleArtist(trackName);
  if (split != null &&
      !_versionNoise.hasMatch(split.head) &&
      !_versionNoise.hasMatch(split.tail)) {
    // JS 的 `head.trim()` / `tail.trim()` 用的是 JS 空白集合（== `\s`），
    // **不含** Dart 独有的 U+0085（NEL）——见文件头与 coreTitle 的同一条裁定。
    // 内建 `.trim()` 在 NEL 边界上与 JS 不同（实测 'ab\u0085' 会被 Dart 剥成
    // 'ab' 而 JS 保留），所以这里用与 `\s` 同集合的正则 trim。
    final head = _jsTrim(split.head);
    final tail = _jsTrim(split.tail);
    pairs.add(TranslateCandidate(name: head, artist: tail, strict: true));
    pairs.add(TranslateCandidate(name: tail, artist: head, strict: true));
  }
  final seen = <String>{};
  return [
    for (final pair in pairs)
      if (seen.add('${normText(pair.name)}|${normText(pair.artist)}')) pair,
  ];
}

/// 供四源（LRCLIB / 汽水 / 酷狗 / 网易云）共用的完整候选表：
/// [translatePairs] 再接一条「只搜曲名」（歌手字段写得花哨时它往往才是对的）。
///
/// 以前只有网易云吃这份候选，汽水 / 酷狗 / LRCLIB 拿整串「刀馬旦 - 李玟」当搜索词，
/// 一旦网易云连不上就整首没词 —— 就是那两张截图的成因。
List<TranslateCandidate> lyricsCandidates(String trackName, String artistName) {
  final list = translatePairs(trackName, artistName);
  if (artistName.trim().isNotEmpty) {
    final titleOnly = TranslateCandidate(
      name: trackName,
      artist: '',
      strict: false,
    );
    final key = '${normText(titleOnly.name)}|${normText(titleOnly.artist)}';
    if (!list.any(
      (pair) => '${normText(pair.name)}|${normText(pair.artist)}' == key,
    )) {
      list.add(titleOnly);
    }
  }
  return list;
}

/// 从 JSON 里安全取一条 [NetEaseSong]，脏数据返回 null（music-api.ts:524-529）。
///
/// `id` 必须是 num、有限、> 0、整数值（JSON 里的 `5.0` 也接受，取 `5`），否则整条丢掉；
/// `name` 非 String → `''`；`duration` 非有限 num → `0`；`artists` 逐条取非空 `name`；
/// `alias` 只收 String。**绝不抛**：搜索结果里混一条怪数据不该让整次匹配失败。
NetEaseSong? parseNetEaseSong(Object? raw) {
  if (raw is! Map) return null;
  final id = _readId(raw['id']);
  if (id == null) return null;
  final duration = raw['duration'];
  return NetEaseSong(
    id: id,
    name: _readString(raw['name']) ?? '',
    durationMs: duration is num && duration.isFinite ? duration.toDouble() : 0,
    artists: _readArtistNames(raw['artists']),
    alias: _readStrings(raw['alias']),
    // 老接口叫 album、新版 eapi 叫 al，两个都要认（取不到给空串）。
    albumPicUrl: _readPicUrl(raw['al']) ?? _readPicUrl(raw['album']) ?? '',
  );
}

/// 从专辑对象里取封面地址：只收非空 String，其余（缺字段 / 数字 / null）当没有。
String? _readPicUrl(Object? raw) {
  if (raw is! Map) return null;
  final picture = raw['picUrl'];
  if (picture is! String) return null;
  final trimmed = picture.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// `id` 必须是正整数值的 num；`5.0` 收，`5.5` / `'5'` / `0` 不收。
int? _readId(Object? raw) {
  if (raw is! num || !raw.isFinite || raw <= 0) return null;
  if (raw != raw.truncateToDouble()) return null;
  return raw.toInt();
}

String? _readString(Object? raw) => raw is String ? raw : null;

/// `artists` 逐条取 `{name: String}` 的非空 name，其余（字符串、null、缺 name）丢掉。
List<String> _readArtistNames(Object? raw) {
  if (raw is! List) return const [];
  final names = <String>[];
  for (final artist in raw) {
    if (artist is! Map) continue;
    final name = _readString(artist['name']);
    if (name != null && name.isNotEmpty) names.add(name);
  }
  return names;
}

/// `alias` 只收 String。
List<String> _readStrings(Object? raw) {
  if (raw is! List) return const [];
  return [
    for (final value in raw)
      if (value is String) value,
  ];
}

/// 读曲目列表：搜索接口在 `result.songs`、`song/detail` 在顶层 `songs`，
/// 非 Map / 非数组给空表（music-api.ts:527-528）。
///
/// **为什么要认顶层 `songs`**（2026-11 实测）：搜索接口返回的 `album` 只有数字
/// `picId`，**没有** `picUrl` —— 拼不出图片地址（网易云 CDN 路径带加密段）。
/// 要拿封面必须再打一次 `/api/song/detail?ids=[id]`，那一步的响应是
/// `{songs: [...]}`，`album.picUrl` 就在里面。两处共用这个解析器。
///
/// 逐条过 [parseNetEaseSong] 并丢掉 null，所以脏条目只损失它自己。
List<NetEaseSong> parseNetEaseSongs(Object? raw) {
  if (raw is! Map) return const [];
  // 顶层 songs（song/detail）优先，其次 result.songs（搜索）。
  final top = raw['songs'];
  final nested = raw['result'];
  final songs = top is List
      ? top
      : nested is Map
          ? nested['songs']
          : null;
  if (songs is! List) return const [];
  final parsed = <NetEaseSong>[];
  for (final song in songs) {
    final one = parseNetEaseSong(song);
    if (one != null) parsed.add(one);
  }
  return parsed;
}
