/**
 * t-cover-sizes.mjs —— 封面取图档位（纯函数）
 *
 * 与 flutter-app/test/cover/cover_sizes_test.dart **用例表逐条对应**（同名同值）。
 * 两侧任何一条期望值不一致，就说明双端取图口径已经漂了 —— 改一边必须改两边。
 * 只测纯函数；网络编排在 t-cover-* 的其它脚本里。
 */

const root = new URL('../', import.meta.url);
const { COVER_SIZES, clampCoverSize, coverSizeFor, coverUrlAt, isCoverSaverMode, sourceOfCoverUrl } =
  await import(new URL('src/lib/cover-sizes.js', root).href);

let failed = 0;
const check = (label, actual, expected) => {
  const ok = actual === expected;
  if (ok) {
    console.log(`ok  ${label}`);
  } else {
    console.error(`FAIL ${label}\n     actual:   ${JSON.stringify(actual)}\n     expected: ${JSON.stringify(expected)}`);
    failed += 1;
  }
};

// --- 档位常量 --------------------------------------------------------------
check('thumb = 160', COVER_SIZES.thumb, 160);
check('card = 320', COVER_SIZES.card, 320);
check('full = 600', COVER_SIZES.full, 600);
check('hero = 1000', COVER_SIZES.hero, 1000);

// --- clampCoverSize --------------------------------------------------------
check('clamp 160 原样', clampCoverSize(160), 160);
check('clamp 320 原样', clampCoverSize(320), 320);
check('clamp 1000 原样', clampCoverSize(1000), 1000);
check('clamp 小于下界 → 160', clampCoverSize(80), 160);
check('clamp 大于上界 → 1000', clampCoverSize(5000), 1000);
check('clamp 0 → 默认 600', clampCoverSize(0), 600);
check('clamp 负数 → 默认 600', clampCoverSize(-1), 600);
check('clamp NaN → 默认 600', clampCoverSize(Number.NaN), 600);
check('clamp Infinity → 默认 600', clampCoverSize(Number.POSITIVE_INFINITY), 600);
check('clamp 字符串数字', clampCoverSize('320'), 320);
check('clamp 非数字字符串 → 默认', clampCoverSize('abc'), 600);
check('clamp null → 默认', clampCoverSize(null), 600);
check('clamp undefined → 默认', clampCoverSize(undefined), 600);
check('clamp 小数四舍五入', clampCoverSize(333.6), 334);

// --- sourceOfCoverUrl ------------------------------------------------------
check('iTunes CDN → itunes',
  sourceOfCoverUrl('https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/100x100bb.jpg'), 'itunes');
check('iTunes 搜索域名 → itunes',
  sourceOfCoverUrl('https://itunes.apple.com/search?term=x'), 'itunes');
check('网易云图片 → netease',
  sourceOfCoverUrl('https://p1.music.126.net/6y-UleORITEDbvrOLV0Q8A==/5639395138885805.jpg'), 'netease');
check('网易云接口域名 → netease',
  sourceOfCoverUrl('https://music.163.com/api/search/get'), 'netease');
check('QQ 图片 CDN → qq',
  sourceOfCoverUrl('https://y.gtimg.cn/music/photo_new/T002R300x300M000001mrdzu00xMPx.jpg'), 'qq');
check('QQ 站内图片路径 → qq',
  sourceOfCoverUrl('https://y.qq.com/music/photo_new/T002R300x300M000abc.jpg'), 'qq');
check('本地代理地址 → unknown', sourceOfCoverUrl('/api/cover/img?id=abc123'), 'unknown');
check('file 路径 → unknown', sourceOfCoverUrl('file:///C:/covers/a.jpg'), 'unknown');
check('data URL → unknown', sourceOfCoverUrl('data:image/svg+xml;charset=utf-8,<svg/>'), 'unknown');
check('空串 → unknown', sourceOfCoverUrl(''), 'unknown');
check('null → unknown', sourceOfCoverUrl(null), 'unknown');

// --- coverUrlAt：iTunes ----------------------------------------------------
const itunes100 = 'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/100x100bb.jpg';
check('iTunes 100 → 160',
  coverUrlAt(itunes100, COVER_SIZES.thumb),
  'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/160x160bb.jpg');
check('iTunes 100 → 600',
  coverUrlAt(itunes100, COVER_SIZES.full),
  'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/600x600bb.jpg');
check('iTunes 保留 png 扩展名',
  coverUrlAt('https://is1-ssl.mzstatic.com/x/100x100bb.png', COVER_SIZES.hero),
  'https://is1-ssl.mzstatic.com/x/1000x1000bb.png');
check('iTunes 保留查询串',
  coverUrlAt('https://is1-ssl.mzstatic.com/x/60x60bb.jpg?max_age=2592000', COVER_SIZES.card),
  'https://is1-ssl.mzstatic.com/x/320x320bb.jpg?max_age=2592000');
check('iTunes 无尺寸段原样返回',
  coverUrlAt('https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/source.jpg', COVER_SIZES.card),
  'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/source.jpg');
// 显式 source 不受域名判定影响（上游已明确告诉我们这是 iTunes 的图）。
check('显式 source 覆盖域名判定',
  coverUrlAt('https://x.example/a/100x100bb.png', COVER_SIZES.full, 'itunes'),
  'https://x.example/a/600x600bb.png');
check('显式 source 对未知地址也生效（无尺寸段仍原样）',
  coverUrlAt('https://x.example/a/cover.png', COVER_SIZES.full, 'itunes'),
  'https://x.example/a/cover.png');

// --- coverUrlAt：网易云 ----------------------------------------------------
check('网易云 追加 param',
  coverUrlAt('https://p1.music.126.net/abc==/109951.jpg', COVER_SIZES.thumb),
  'https://p1.music.126.net/abc==/109951.jpg?param=160y160');
check('网易云 替换已有 param（宽高用 y）',
  coverUrlAt('https://p1.music.126.net/abc==/109951.jpg?param=300y300', COVER_SIZES.full),
  'https://p1.music.126.net/abc==/109951.jpg?param=600y600');
check('网易云 保留其它查询参数',
  coverUrlAt('https://p1.music.126.net/abc==/109951.jpg?imageView&thumbnail=100y100', COVER_SIZES.card),
  'https://p1.music.126.net/abc==/109951.jpg?param=320y320&imageView&thumbnail=100y100');
check('网易云 保留 hash 片段',
  coverUrlAt('https://p1.music.126.net/abc==/109951.jpg#frag', COVER_SIZES.thumb),
  'https://p1.music.126.net/abc==/109951.jpg?param=160y160#frag');

// --- coverUrlAt：QQ 音乐 ---------------------------------------------------
check('QQ 专辑图 T002 改尺寸',
  coverUrlAt('https://y.gtimg.cn/music/photo_new/T002R300x300M000001mrdzu00xMPx.jpg', COVER_SIZES.thumb),
  'https://y.gtimg.cn/music/photo_new/T002R160x160M000001mrdzu00xMPx.jpg');
check('QQ 歌手图 T001 前缀保留',
  coverUrlAt('https://y.gtimg.cn/music/photo_new/T001R150x150M000abc.jpg', COVER_SIZES.full),
  'https://y.gtimg.cn/music/photo_new/T001R600x600M000abc.jpg');
check('QQ 歌单图 T003 前缀保留',
  coverUrlAt('https://y.gtimg.cn/music/photo_new/T003R300x300M000abc.jpg', COVER_SIZES.hero),
  'https://y.gtimg.cn/music/photo_new/T003R1000x1000M000abc.jpg');

// --- coverSizeFor / isCoverSaverMode（弱网降级）-----------------------------
check('full 正常 = 600', coverSizeFor('full', { saver: false }), 600);
check('full saver 封顶 card = 320', coverSizeFor('full', { saver: true }), 320);
check('hero 正常 = 1000', coverSizeFor('hero', { saver: false }), 1000);
check('hero saver 封顶 card = 320', coverSizeFor('hero', { saver: true }), 320);
check('card 正常 = 320', coverSizeFor('card', { saver: false }), 320);
check('card saver 不变 = 320', coverSizeFor('card', { saver: true }), 320);
check('thumb saver 不被抬高 = 160', coverSizeFor('thumb', { saver: true }), 160);
check('未知场景退回默认 600', coverSizeFor('nope', { saver: false }), 600);
check('未知场景 saver 也封顶', coverSizeFor('nope', { saver: true }), 320);

// Node 下没有 navigator：判定不出来就走正常画质（渐进增强，不降观质）。
check('无 navigator → 正常模式', isCoverSaverMode(), false);

const setNavigator = (value) => {
  Object.defineProperty(globalThis, 'navigator', {
    value,
    configurable: true,
    writable: true,
  });
};

setNavigator({ connection: { saveData: true } });
check('saveData=true → saver', isCoverSaverMode(), true);

setNavigator({ connection: { effectiveType: 'slow-2g' } });
check('slow-2g → saver', isCoverSaverMode(), true);

setNavigator({ connection: { effectiveType: '2g' } });
check('2g → saver', isCoverSaverMode(), true);

setNavigator({ connection: { effectiveType: '3g' } });
check('3g → saver', isCoverSaverMode(), true);

setNavigator({ connection: { effectiveType: '4g' } });
check('4g → 正常', isCoverSaverMode(), false);

setNavigator({});
check('有 navigator 无 connection → 正常', isCoverSaverMode(), false);

// 省略 saver 时自动读上述信号（此刻是 {}，应得 600）。
check('省略 saver 走自动判定', coverSizeFor('full'), 600);

setNavigator({ connection: { saveData: true } });
check('省略 saver 且 saveData → 320', coverSizeFor('full'), 320);

delete globalThis.navigator;
check('删除 navigator 后回到正常', coverSizeFor('full'), 600);

// --- coverUrlAt：兜底 ------------------------------------------------------
check('本地代理地址原样', coverUrlAt('/api/cover/img?id=abc123', COVER_SIZES.thumb),
  '/api/cover/img?id=abc123');
check('file 路径原样', coverUrlAt('file:///C:/covers/a.jpg', COVER_SIZES.hero),
  'file:///C:/covers/a.jpg');
check('data URL 原样', coverUrlAt('data:image/svg+xml;charset=utf-8,<svg/>', COVER_SIZES.thumb),
  'data:image/svg+xml;charset=utf-8,<svg/>');
check('空串 → 空串', coverUrlAt('', COVER_SIZES.thumb), '');
check('null → 空串', coverUrlAt(null, COVER_SIZES.thumb), '');
check('不传档位 → full', coverUrlAt(itunes100),
  'https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/600x600bb.jpg');

if (failed > 0) {
  console.error(`\n${failed} 条失败`);
  process.exit(1);
}
console.log('\n全部通过');
