/**
 * netease-match.ts —— 网易云「认歌 + 取词归一」的纯函数（无 IO、无状态）。
 *
 * 三处共用这一份，别再各抄一套：
 *   - src/server/music-api.ts（/api/translate、/api/lyrics 的服务端）；
 *   - src/lib/lyrics-source.js（静态发布没有代理时，浏览器直连网易云）；
 *   - flutter-app/lib/lyrics/netease_match.dart 是同一套规则的 Dart 对译（注释更细）。
 *
 * 规则与 Dart 版逐字对齐（Dart 版又对译自原 music-api.ts 417-561），
 * 包括几个非显而易见的点：
 *   - normText 的字符类含全角 `！？` 和 `«»『』「」`，但不含括号（括号留给 coreTitle）；
 *   - coreTitle 的括号剥离循环到不动点，且不跨嵌套；剥完再单剥一个尾部分隔符；
 *   - artistHitSong 先按 `/ 、 , & feat.` 拆 token，长度 ≥3 才开前缀比较，且前缀双向；
 *     2026-11 追加：中文名允许**后缀**比较（酷狗写作 `CoCo李玟` / `G.E.M.邓紫棋`），
 *     只对含汉字的一侧、≥2 字开闸，`Zzzx Nope` 仍不会误配；
 *   - 曲名允许「内嵌歌手」：`刀馬旦 - 李玟` 会在比较时拆出 `刀馬旦` 当歌名本体
 *     （34 分，低于整串全等的 40），候选表也会先剥掉歌手再搜；
 *   - duration 在网易云结果是毫秒，比较前 /1000；折算不了按 Infinity；
 *   - pickNetEaseSong 的 score 比较是严格大于，同分保留搜索结果里靠前的。
 */

import { toSimplified } from './chinese';

/** 一条网易云搜索结果（已解析成稳定形状）。 */
export interface NetEaseSong {
  id: number;
  name: string;
  /** 毫秒。与 pickNetEaseSong 的 duration（秒）不是同一单位。 */
  durationMs: number;
  artists: string[];
  alias: string[];
  /**
   * 专辑封面原图地址（`al.picUrl` / `album.picUrl`），没解析到时为 undefined。
   *
   * **只有封面链路会读它**：歌词链路（译文 / 歌词）完全不碰这个字段，
   * 所以它是可选的 —— `KugouSong extends NetEaseSong` 等外部实现不必补。
   *
   * 网易云给的是 CDN 原图，尺寸靠 `?param=NyN` 在取图时派生（见 cover-sizes.js），
   * 这里不预缩放：同一张图会被列表、卡片、播放页分别按不同档位取用。
   */
  albumPicUrl?: string;
}

/** 一次认歌尝试的「曲名 + 歌手」。 */
export interface NetEaseCandidate {
  name: string;
  artist: string;
  /** 派生候选（对调、从曲名里拆出来的）必须另有歌手证据才认。 */
  strict: boolean;
}

const SPACES = /[\s　]/g;
const PUNCT = /[,.;:!?·、。，．：；！？"'«»『』「」]/g;
const TAIL_PAREN = /\s*[(（【[][^()（）【】\[\]]*[)）】\]]\s*$/;
const TAIL_SEPARATOR = /\s*[-–—:,;]\s*$/;
const ARTIST_SEP = /[/、,，&；;]|\bfeat\.?\b/gi;

/** 汉字判定：`track-02` / `Jay-Z` 这类纯拉丁串不该被紧凑分隔符拆开。 */
const CJK = /[\u3400-\u9fff\uf900-\ufaff]/;

/** 拉丁 / 数字（normText 之后已全小写）：用来识别 `CoCo李玟` 这种「外文名前缀 + 中文名」。 */
const LATIN = /[a-z0-9]/;

/**
 * 是否按「中文歌」处理：曲名或歌手带汉字（不含假名 / 谚文）。
 *
 * 中文曲库（酷狗、汽水）对中文歌的覆盖与响应速度都优于 LRCLIB，中文歌先问这两家；
 * 纯拉丁的曲名与歌手（含日韩转写）仍保持 LRCLIB 先跑。
 */
export function isChineseTrack(trackName: unknown, artistName: unknown): boolean {
  return CJK.test(String(trackName ?? '')) || CJK.test(String(artistName ?? ''));
}

/**
 * 曲名里内嵌歌手的写法：`刀馬旦 - 李玟`、`刀馬旦-李玟`、`刀馬旦·李玟`、`刀馬旦 | 李玟`。
 * 下载站与本地文件极常见，也是「歌名明明是 A - B，歌词却永远匹配不上」的根因。
 * 两侧各 2 字起才拆：`A - B` / `甲 - 乙` 这种单字既像歌手缩写又像歌名，拆了只会添乱。
 */
const EMBED_SEP = '[-–—－·|_]';
const EMBED_SPACED = new RegExp(`^(.{2,60}?)\\s+${EMBED_SEP}\\s+(.{2,80})$`);
const EMBED_TIGHT = new RegExp(`^(.{2,60}?)${EMBED_SEP}(.{2,80})$`);

/** 版本标记：拆出来的一段如果是这些词，说明它是后缀而不是歌手名，不能当曲名候选。 */
const VERSION_NOISE = /^(?:live|remix|remaster(?:ed)?|伴奏|纯伴奏|伴奏版|纯音乐|完整版|超清|无损|官方版|正式版|试听版|现场版?|演唱会版?|mv|hd|hq)$/i;

/** 匹配用的归一化：繁→简、小写、去空白与常见标点，括号说明留着（靠前缀判断）。 */
export function normText(value: unknown): string {
  return toSimplified(String(value ?? ''))
    .toLowerCase()
    .replace(SPACES, '')
    .replace(PUNCT, '');
}

/** 去掉尾部的括号说明与分隔符：`Old Town Road (feat. X)` → `Old Town Road`。 */
export function coreTitle(value: unknown): string {
  let text = String(value ?? '');
  let before = '';
  while (before !== text) {
    before = text;
    text = text.replace(TAIL_PAREN, '').trimEnd();
  }
  return text.replace(TAIL_SEPARATOR, '').trim();
}

/**
 * 把「歌名 - 歌手」形式的曲名拆成两段，拆不出返回 null。
 *
 * 与 `lyrics-source.js` 的 `splitArtistTitle` 不是同一个函数：那边只服务文件名
 * （`歌手 - 歌名` 一个方向），这边两段都可能是歌名，交给调用方两种顺序都试。
 */
export function splitTitleArtist(title: unknown): { head: string; tail: string } | null {
  const value = String(title ?? '').trim();
  if (!value) {
    return null;
  }
  const spaced = value.match(EMBED_SPACED);
  if (spaced) {
    const head = spaced[1].trim();
    const tail = spaced[2].trim();
    return head && tail ? { head, tail } : null;
  }
  const tight = value.match(EMBED_TIGHT);
  if (tight) {
    const head = tight[1].trim();
    const tail = tight[2].trim();
    // 紧凑写法要求分隔符两侧没有空白：否则 `甲 - 乙` 会把空格吞进两段里当成
    // 「甲 」「 乙」的紧凑拆法，绕开 2 字门槛。
    if (head && tail && head === tight[1] && tail === tight[2] && CJK.test(head) && CJK.test(tail)) {
      return { head, tail };
    }
  }
  return null;
}

/**
 * 曲名里能拿来当「歌名」比较的几个写法：整串、破折号前段、破折号后段。
 *
 * `刀馬旦 - 李玟` → `[刀馬旦 - 李玟, 刀馬旦, 李玟]`。版本标记（`- Live` / `- 伴奏`）
 * 的那一段不进候选，避免把版本号当歌名。
 */
export function titleAliases(title: unknown): string[] {
  const full = String(title ?? '').trim();
  if (!full) {
    return [];
  }
  const out = [full];
  const parts = splitTitleArtist(full);
  if (parts && !VERSION_NOISE.test(parts.head) && !VERSION_NOISE.test(parts.tail)) {
    out.push(parts.head, parts.tail);
  }
  const seen = new Set<string>();
  return out.filter((value) => {
    const key = normText(value);
    if (!key || seen.has(key)) {
      return false;
    }
    seen.add(key);
    return true;
  });
}

/**
 * 去掉曲名里内嵌的歌手：`刀馬旦 - 李玟` + 歌手「李玟」→ `刀馬旦`。
 *
 * 歌手标签常常是专辑层面的（`周杰伦、方文山`），曲名里却写着真正的演唱者；
 * 不剥掉的话搜索词会变成「周杰伦、方文山 刀馬旦 - 李玟」，每家源都搜不到。
 * 两段都像歌手时无法判断，原样返回（交给候选列表两种顺序都试）。
 */
export function stripEmbeddedArtist(title: unknown, artist: unknown): string {
  const wantArtist = normText(artist);
  let text = String(title ?? '').trim();
  if (!wantArtist) {
    return text;
  }
  // 最多剥两层：`歌名 - 歌手 - 歌手` 这种叠写也见过。
  for (let round = 0; round < 2; round += 1) {
    const parts = splitTitleArtist(text);
    if (!parts || VERSION_NOISE.test(parts.head) || VERSION_NOISE.test(parts.tail)) {
      break;
    }
    const headHit = artistTokenHit(normText(parts.head), wantArtist);
    const tailHit = artistTokenHit(normText(parts.tail), wantArtist);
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
  return text.trim();
}

/**
 * 单个歌手 token 是否算「对上了」。
 *
 * 除了全等与双向**前缀**（原规则，token ≥3 才开闸），再加一条**中文后缀**规则：
 * 酷狗把李玟写成 `CoCo李玟`、邓紫棋写成 `G.E.M.邓紫棋`，只比前缀永远对不上。
 * 后缀只认「token 里有拉丁/数字前缀、中文名在尾部」这一种形态，且 ≥2 字：
 * 否则 `陈奕迅` 会以 `奕迅` 后缀配上半个名字，`Zzzx Nope` 也会以 `nope` 后缀误配。
 */
export function artistTokenHit(token: string, wantArtist: string): boolean {
  if (!token || !wantArtist) {
    return false;
  }
  if (token === wantArtist) {
    return true;
  }
  if (token.length >= 3 && (token.startsWith(wantArtist) || wantArtist.startsWith(token))) {
    return true;
  }
  const wantCjk = CJK.test(wantArtist);
  if (wantArtist.length >= 2 && wantCjk && LATIN.test(token) && token.endsWith(wantArtist)) {
    return true;
  }
  if (token.length >= 2 && CJK.test(token) && wantArtist.endsWith(token)) {
    return true;
  }
  return false;
}

/** 歌手字段（可能是 `A / B`、`feat. X`）里是否有任一人对上。 */
export function artistHitText(artistText: unknown, wantArtist: string): boolean {
  const want = normText(wantArtist);
  if (!want) {
    return false;
  }
  return String(artistText ?? '')
    .split(ARTIST_SEP)
    .map(normText)
    .filter(Boolean)
    .some((token) => artistTokenHit(token, want));
}

/** 歌手证据。 */
function artistHitSong(song: NetEaseSong, wantArtist: string): boolean {
  if (!wantArtist) {
    return false;
  }
  const tokens = song.artists
    .flatMap((value) => value.split(ARTIST_SEP))
    .map(normText)
    .filter(Boolean);
  return tokens.some((token) => artistTokenHit(token, wantArtist));
}

/**
 * 从搜索结果里挑唯一可信的一条。
 *
 * 歌名必须一致（整串 / 去掉版本后缀的本体 / 从「歌名 - 歌手」里拆出的片段都算），
 * 且歌手对得上或时长差 ≤6 秒；`strict` 时必须有歌手证据（派生候选里的歌手本身是猜的）。
 *
 * 拆出来的片段按「本体命中」算（34 分，比整串 40 略低）：`刀馬旦 - 李玟` 在库里叫
 * `刀馬旦`，这是本地文件最常见的写法；片段是**全等**比较，不走前缀，所以
 * `Yellow` vs `Yellow Live` 的旧门槛不受影响。
 *
 * @param duration 秒；0 表示未知。
 */
export function pickNetEaseSong(
  songs: NetEaseSong[],
  { trackName, artistName, duration, strict = false }: {
    trackName: string;
    artistName: string;
    duration: number;
    strict?: boolean;
  },
): NetEaseSong | null {
  const aliases = titleAliases(trackName).map((alias) => ({
    name: normText(alias),
    core: normText(coreTitle(alias)),
  }));
  const wantTitle = aliases[0]?.name ?? '';
  const wantCore = aliases[0]?.core ?? '';
  const wantArtist = normText(artistName);
  if (!wantTitle) {
    return null;
  }
  const onlyTitle = !wantArtist && !(duration > 0);

  let best: NetEaseSong | null = null;
  let bestScore = 0;
  for (const song of songs) {
    const name = normText(song.name);
    if (!name || !song.id) {
      continue;
    }
    const core = normText(coreTitle(song.name));
    /** 2 = 整串/别名/本体；1 = 从曲名里拆出的片段；0 = 走前缀兜底。 */
    let titleLevel = 0;
    if (
      name === wantTitle
      || song.alias.some((alias) => normText(alias) === wantTitle)
      || (wantCore.length >= 3 && core === wantCore)
    ) {
      titleLevel = 2;
    } else {
      for (let index = 1; index < aliases.length; index += 1) {
        const alias = aliases[index];
        if (alias.core.length >= 2 && core === alias.core) {
          titleLevel = 1;
          break;
        }
      }
    }
    const titlePrefix = titleLevel === 0 && wantTitle.length >= 3 && name.startsWith(wantTitle);
    if (titleLevel === 0 && !titlePrefix) {
      continue;
    }
    const artistHit = artistHitSong(song, wantArtist);
    const millis = song.durationMs;
    const diff = duration > 0 && Number.isFinite(millis) && millis > 0
      ? Math.abs(millis / 1000 - duration)
      : Number.POSITIVE_INFINITY;
    const durHit = diff <= 6;
    if (titlePrefix) {
      // 前缀命中必须靠时长或歌手背书，否则「Yellow」会配上「Yellow (Live)」那种 6 分钟版本
      if (!artistHit && !durHit) {
        continue;
      }
      if (diff > 20) {
        continue;
      }
    } else if (titleLevel === 1) {
      // 片段命中：歌名全等已经很强，但仍要歌手或时长之一兜底（同名歌太多）
      if (!artistHit && !durHit) {
        continue;
      }
    } else if (!artistHit && !durHit && !onlyTitle) {
      continue;
    }
    if (strict && !artistHit) {
      continue;
    }
    const score = (titleLevel === 2 ? 40 : titleLevel === 1 ? 34 : 18)
      + (artistHit ? 25 : 0)
      + (durHit ? 25 : 0);
    if (score > bestScore) {
      best = song;
      bestScore = score;
    }
  }
  return best;
}

/** 从专辑对象里取封面地址：老接口叫 `album`、新版 eapi 叫 `al`，两个都要认。 */
function albumPictureOf(raw: unknown): string {
  if (!raw || typeof raw !== 'object') {
    return '';
  }
  const picture = (raw as { picUrl?: unknown }).picUrl;
  return typeof picture === 'string' ? picture.trim() : '';
}

/**
 * 解析曲目列表：搜索接口在 `result.songs`、`song/detail` 在顶层 `songs`，
 * 也接受已经拍平成数组的输入；怪数据跳过，不强转。
 *
 * **为什么要认顶层 `songs`**（2026-11 实测）：搜索接口返回的 `album` 对象只有
 * 数字 `picId`，**没有** `picUrl` —— 拼不出图片地址（网易云 CDN 路径带加密段）。
 * 要拿封面必须再打一次 `/api/song/detail?ids=[id]`，那一步的响应是
 * `{songs: [...]}`，`album.picUrl` 就在里面。所以两处共用这个解析器。
 *
 * 封面地址另走 [albumPictureOf]：`al` / `album` 两种键名都认，取不到就给空串
 * —— 封面链路据此判断「这首歌有图可拿」，歌词链路则根本不看这个字段。
 */
export function parseNetEaseSongs(raw: unknown): NetEaseSong[] {
  const source = raw as { songs?: unknown; result?: { songs?: unknown } } | null;
  const list = Array.isArray(raw)
    ? raw
    : (source?.songs ?? source?.result?.songs);
  if (!Array.isArray(list)) {
    return [];
  }
  const parsed: NetEaseSong[] = [];
  for (const item of list) {
    const song = item as {
      id?: unknown;
      name?: unknown;
      duration?: unknown;
      artists?: unknown;
      alias?: unknown;
      al?: unknown;
      album?: unknown;
    };
    if (typeof song?.id !== 'number' || !Number.isFinite(song.id) || song.id <= 0) {
      continue;
    }
    if (typeof song.name !== 'string' || !song.name.trim()) {
      continue;
    }
    const artists = Array.isArray(song.artists)
      ? song.artists
        .map((artist) => (artist as { name?: unknown })?.name)
        .filter((name): name is string => typeof name === 'string')
      : [];
    const alias = Array.isArray(song.alias)
      ? song.alias.filter((name): name is string => typeof name === 'string')
      : [];
    const durationMs = typeof song.duration === 'number' && Number.isFinite(song.duration)
      ? song.duration
      : 0;
    parsed.push({
      id: Math.trunc(song.id),
      name: song.name.trim(),
      durationMs,
      artists,
      alias,
      albumPicUrl: albumPictureOf(song.al) || albumPictureOf(song.album),
    });
  }
  return parsed;
}

/**
 * （曲名, 歌手）候选。
 *
 * 本地标签的四种写法都试，顺序即优先级：
 *   1. 曲名里内嵌歌手且歌手标签也对得上 → 先剥掉再搜（`刀馬旦 - 李玟` → `刀馬旦`）；
 *   2. 原方向；3. 对调；4. 曲名本身写着「歌名 - 歌手」的两段（两种顺序）。
 * 派生候选标 strict（歌手是猜的，必须另有歌手证据）。
 */
export function neteaseCandidates(trackName: string, artistName: string): NetEaseCandidate[] {
  const pairs: NetEaseCandidate[] = [];
  const stripped = stripEmbeddedArtist(trackName, artistName);
  if (artistName && stripped && normText(stripped) !== normText(trackName)) {
    pairs.push({ name: stripped, artist: artistName, strict: false });
  }
  pairs.push({ name: trackName, artist: artistName, strict: false });
  if (artistName && artistName !== trackName) {
    pairs.push({ name: artistName, artist: trackName, strict: true });
  }
  const split = splitTitleArtist(trackName);
  if (split && !VERSION_NOISE.test(split.head) && !VERSION_NOISE.test(split.tail)) {
    pairs.push({ name: split.head, artist: split.tail, strict: true });
    pairs.push({ name: split.tail, artist: split.head, strict: true });
  }
  const seen = new Set<string>();
  return pairs.filter((pair) => {
    const key = `${normText(pair.name)}|${normText(pair.artist)}`;
    if (!key || seen.has(key)) {
      return false;
    }
    seen.add(key);
    return true;
  });
}

/**
 * 供四源（LRCLIB / 汽水 / 酷狗 / 网易云）共用的完整候选表：
 * 上面的候选再接一条「只搜曲名」（歌手字段写得花哨时它往往才是对的）。
 *
 * 以前只有网易云吃这份候选，汽水 / 酷狗 / LRCLIB 拿整串「刀馬旦 - 李玟」当搜索词，
 * 一旦网易云连不上就整首没词 —— 就是这两张截图的成因。
 */
export function lyricsCandidates(trackName: string, artistName: string): NetEaseCandidate[] {
  const list = neteaseCandidates(trackName, artistName);
  if (artistName.trim()) {
    const titleOnly: NetEaseCandidate = { name: trackName, artist: '', strict: false };
    const key = `${normText(titleOnly.name)}|${normText(titleOnly.artist)}`;
    if (!list.some((pair) => `${normText(pair.name)}|${normText(pair.artist)}` === key)) {
      list.push(titleOnly);
    }
  }
  return list;
}

/** 搜索词：歌手在前，单空格连接。 */
export const candidateKeyword = (candidate: NetEaseCandidate): string =>
  [candidate.artist, candidate.name].filter(Boolean).join(' ');

/** 时间标签：`[00:01]` / `[00:01.2]` / `[00:01.23]` / `[00:01.234]`。 */
const TIME_TAG = /\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]/;

/** 开头制作署名：`作曲 :` / `录音师 :` / `混音工程师 :` …… */
// 冒号后必须还有内容，避免把「鼓声响起：……」这类正文当成署名；
// OP / SP 单独一条大小写敏感规则，否则英文歌词的 `Open your eyes:` 会被误判。
const CREDIT_LINE = /^(?:作词|作曲|编曲|词|曲|制作人|制作|出品|监制|混音|母带|录音|和声|合声|伴唱|吉他|贝斯|鼓|键盘|弦乐|统筹|发行|策划|演唱|原唱|配唱|编写)[^:：]{0,14}[:：]\s*\S/i;
// 英文署名（`Lyrics by：` / `Composed by:`，酷狗英文歌词常见），与 Dart 版同一条规则。
const CREDIT_WORDS = /^(?:lyrics|composed|arranged|written|produced|mixed|mastered|recorded|performed|translated)\s*(?:by\s*)?[:：]\s*\S/i;
const CREDIT_LATIN = /^(?:OP|SP)\s*[:：]\s*\S/;

/** 开头署名行的扫描上限。 */
const CREDIT_SCAN_LIMIT = 12;

/** 正文是否有时间轴（决定放 synced 还是 plain）。 */
export const looksSynced = (text: string): boolean => TIME_TAG.test(text);

/**
 * 剥掉开头连续的制作署名行（带不带时间轴都剥）。
 *
 * 解析器的署名清理只扫前 4 行，网易云的署名常有一整串（8 行上下），
 * 多出来的会在歌词页顶上排成一片。这里先把开头连续的署名剥掉，遇到正文即停。
 */
export function stripLeadingCredits(lyric: string): string {
  const lines = lyric.split(/\r?\n/);
  let index = 0;
  while (index < lines.length && index < CREDIT_SCAN_LIMIT) {
    const text = lines[index].replace(TIME_TAG, '').trim();
    if (!text) {
      index += 1;
      continue;
    }
    if (!CREDIT_LINE.test(text) && !CREDIT_WORDS.test(text) && !CREDIT_LATIN.test(text)) {
      break;
    }
    index += 1;
  }
  if (index === 0) {
    return lyric;
  }
  return lines.slice(index).join('\n').trim();
}
