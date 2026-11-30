/**
 * t-lyrics-remote.mjs —— 线上绝对代理下的按语言源顺序
 *
 * 与 t-lyrics.mjs 分开跑：LOCAL_PROXY 在模块加载时就定死，必须在 import 之前
 * 设 window.__LIGHT_MUSIC_LYRICS_PROXY__。线上中转只跑酷狗、汽水：
 * - 中文歌：中转（酷狗优先）→ LRCLIB → 网易云；
 * - 西文歌：LRCLIB → 中转（汽水优先）→ 网易云。
 * 本文件把两条顺序都钉住。
 */

const root = new URL('../', import.meta.url);
const store = new Map();
global.window = {
  __LIGHT_MUSIC_LYRICS_PROXY__: 'https://relay.example.com/api/lyrics',
  localStorage: {
    getItem: (key) => (store.has(key) ? store.get(key) : null),
    setItem: (key, value) => store.set(key, String(value)),
    removeItem: (key) => store.delete(key),
  },
};
Object.defineProperty(globalThis, 'navigator', {
  value: { onLine: true },
  configurable: true,
});

const V6 = 'light-music.lyrics-cache.v6';
const V5 = 'light-music.lyrics-cache.v5';
let proxyMode = 'fallback'; // 'fallback' | 'qishui' | 'kugou'
let neteaseHit = false;
let lrclibHit = null;
let lrclibStatus = 404;
const calls = [];

global.fetch = async (url) => {
  const href = String(url);
  calls.push(href);

  if (href.startsWith('https://lrclib.net/api/')) {
    if (lrclibStatus !== 200) {
      return new Response('', { status: lrclibStatus });
    }
    if (href.includes('/search?')) {
      return new Response(JSON.stringify(lrclibHit ? [lrclibHit] : []), {
        status: 200,
        headers: { 'content-type': 'application/json' },
      });
    }
    return new Response(JSON.stringify(lrclibHit), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    });
  }
  if (href.startsWith('https://relay.example.com/api/lyrics')) {
    if (proxyMode === 'qishui') {
      return new Response(JSON.stringify({
        status: 'ok',
        syncedLyrics: '[00:01]汽水词',
        plainLyrics: '',
        source: '汽水音乐',
      }), { status: 200, headers: { 'content-type': 'application/json' } });
    }
    if (proxyMode === 'kugou') {
      return new Response(JSON.stringify({
        status: 'ok',
        syncedLyrics: '[00:01]酷狗词',
        plainLyrics: '',
        source: '酷狗音乐',
      }), { status: 200, headers: { 'content-type': 'application/json' } });
    }
    return new Response(JSON.stringify({ status: 'not-found', fallback: true }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    });
  }
  if (href.startsWith('https://music.163.com/api/search/get')) {
    return new Response(JSON.stringify({
      result: { songs: neteaseHit ? [{ id: 9, name: 'Zzz Unknown Song', artists: [{ name: 'Nobody' }] }] : [] },
    }), { status: 200, headers: { 'content-type': 'application/json' } });
  }
  if (href.startsWith('https://music.163.com/api/song/lyric')) {
    return new Response(JSON.stringify({ lrc: { lyric: '[00:15.54]网易云词' } }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    });
  }
  return new Response('', { status: 404 });
};

const bundleUrl = new URL('.cache/test/lyrics-source.bundle.mjs', root);
const { matchLyrics, clearLyricsCache } = await import(bundleUrl.href);

let failed = 0;
const check = (label, condition, extra = '') => {
  if (condition) {
    console.log(`ok  ${label}`);
  } else {
    console.error(`FAIL ${label}${extra ? ` ${extra}` : ''}`);
    failed += 1;
  }
};

const reset = () => {
  store.clear();
  calls.length = 0;
  proxyMode = 'fallback';
  neteaseHit = false;
  lrclibHit = null;
  lrclibStatus = 404;
};

const chineseTrack = { id: 'r1', title: '十年', artist: '陈奕迅', duration: 300, lyrics: '', lyricsPlain: '' };
const westernTrack = { id: 'r0', title: 'Yellow', artist: 'Coldplay', duration: 266, lyrics: '', lyricsPlain: '' };

// 1) 西文歌 LRCLIB 首命中：代理一次都不该被请求
reset();
lrclibStatus = 200;
lrclibHit = { syncedLyrics: '[00:15.54]LRCLIB 词', plainLyrics: '' };
const first = await matchLyrics(westernTrack);
check('西文歌 LRCLIB 首命中 → ok', first.status === 'ok' && first.source === 'LRCLIB', JSON.stringify(first));
check('西文歌 LRCLIB 是第一个请求源', calls[0]?.includes('lrclib.net'), calls[0]);
check('西文歌 LRCLIB 命中后不请求代理', !calls.some((href) => href.includes('relay.example.com')));
const v6 = JSON.parse(store.get(V6));
check('v6 缓存记下 LRCLIB 来源', v6['yellow|coldplay|266']?.src === 'LRCLIB', JSON.stringify(v6));

// 2) 中文歌：中转先跑，酷狗命中后 LRCLIB / 网易云都不该被请求
reset();
proxyMode = 'kugou';
const chineseFirst = await matchLyrics(chineseTrack);
check('中文歌 → 中转酷狗命中', chineseFirst.status === 'ok' && chineseFirst.source === '酷狗音乐', JSON.stringify(chineseFirst));
check('中文歌中转是第一个请求源', calls[0]?.includes('relay.example.com'), calls[0]);
check('中文歌酷狗命中后不请求 LRCLIB', !calls.some((href) => href.includes('lrclib.net')));
check('中文歌酷狗命中后不请求网易云', !calls.some((href) => href.includes('music.163.com')));

// 3) 中文歌中转没词 → LRCLIB 接棒，且排在网易云前面
reset();
lrclibStatus = 200;
lrclibHit = { syncedLyrics: '[00:15.54]LRCLIB 中文词', plainLyrics: '' };
neteaseHit = true;
const chineseFallback = await matchLyrics(chineseTrack);
check('中文歌中转没词 → LRCLIB 接棒', chineseFallback.status === 'ok' && chineseFallback.source === 'LRCLIB', JSON.stringify(chineseFallback));
check(
  '中文歌线上顺序 中转 → LRCLIB → 网易云',
  calls[0]?.includes('relay.example.com') &&
    calls.findIndex((href) => href.includes('relay.example.com')) <
      calls.findIndex((href) => href.includes('lrclib.net')),
);
check('中文歌 LRCLIB 命中后不请求网易云', !calls.some((href) => href.includes('music.163.com')));

// 4) 西文歌 LRCLIB 没词 → 中转 → 网易云
reset();
proxyMode = 'fallback';
neteaseHit = true;
const westernFallback = await matchLyrics({ ...westernTrack, id: 'r4', title: 'Zzz Unknown Song', artist: 'Nobody', duration: 222 });
check('西文歌 LRCLIB 没词 → 网易云兜底', westernFallback.status === 'ok' && westernFallback.source === '网易云音乐', JSON.stringify(westernFallback));
check(
  '西文歌线上顺序 LRCLIB → 中转 → 网易云',
  calls[0]?.includes('lrclib.net') &&
    calls.findIndex((href) => href.includes('relay.example.com')) <
      calls.findIndex((href) => href.includes('music.163.com')),
);

// 5) LRCLIB 明确失败 → 补位都没词时，保留错误而不是「未找到」
reset();
lrclibStatus = 500;
const failedLrclib = await matchLyrics({ ...westernTrack, id: 'r5', title: 'Zzz Unknown Song', artist: 'Nobody', duration: 222 });
check('LRCLIB 失败不被改写成 not-found', failedLrclib.status === 'error' && /限流|不可用|超时|连接/.test(failedLrclib.message), JSON.stringify(failedLrclib));

// 6) v6 缓存命中后不再联网
reset();
lrclibStatus = 200;
lrclibHit = { syncedLyrics: '[00:15.54]LRCLIB 词', plainLyrics: '' };
const cachedFirst = await matchLyrics(westernTrack);
const cachedCalls = calls.length;
const cachedSecond = await matchLyrics(westernTrack);
check('二次匹配走 v6 缓存', cachedSecond.status === 'ok' && cachedSecond.syncedLyrics === cachedFirst.syncedLyrics);
check('二次匹配不再联网', calls.length === cachedCalls);

clearLyricsCache();
check('clearLyricsCache 清 v5 + v6', !store.has(V5) && !store.has(V6));

if (failed > 0) {
  console.error(`\n${failed} 条失败`);
  process.exit(1);
}
console.log('\n全部通过');
