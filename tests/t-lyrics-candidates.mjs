/**
 * t-lyrics-candidates.mjs —— 候选表 + 模糊匹配（曲名内嵌歌手 / 带前缀的歌手名）
 *
 * 运行（Node 不认 .ts，先用 esbuild 打包）：
 *   node_modules\.bin\esbuild.cmd tests/t-lyrics-candidates.mjs --bundle --format=esm --platform=node --outfile=.cache/test/lyrics-candidates.bundle.mjs
 *   node .cache/test/lyrics-candidates.bundle.mjs
 *
 * 覆盖两张截图里的真实曲目：
 *   - `刀馬旦 - 李玟`（酷狗把歌手写作 `CoCo李玟`）
 *   - `禁止悲傷 - 許茹芸`
 */

import { artistTokenHit, isChineseTrack, lyricsCandidates, pickNetEaseSong, titleAliases } from '../src/lib/netease-match';
import { normalizeQuery } from '../src/lib/lyrics-source.js';

let failed = 0;
const check = (label, condition, extra = '') => {
  if (condition) {
    console.log(`ok  ${label}`);
  } else {
    console.error(`FAIL ${label}${extra ? ` ${extra}` : ''}`);
    failed += 1;
  }
};

// -- 候选表 ---------------------------------------------------------------

const withArtist = lyricsCandidates('刀馬旦 - 李玟', '李玟');
check(
  '内嵌歌手 + 歌手标签一致 → 先剥歌手',
  withArtist[0]?.name === '刀馬旦' && withArtist[0]?.artist === '李玟',
  JSON.stringify(withArtist),
);
check(
  '仍保留整串候选',
  withArtist.some((pair) => pair.name === '刀馬旦 - 李玟'),
  JSON.stringify(withArtist),
);

const junkArtist = lyricsCandidates('刀馬旦 - 李玟', '周杰伦、方文山');
check(
  '歌手标签对不上时，拆段候选兜底',
  junkArtist.some((pair) => pair.name === '刀馬旦' && pair.artist === '李玟' && pair.strict),
  JSON.stringify(junkArtist),
);

const ban = lyricsCandidates('禁止悲傷 - 許茹芸', '許茹芸');
check('繁体曲名剥歌手', ban[0]?.name === '禁止悲傷' && ban[0]?.artist === '許茹芸', JSON.stringify(ban));

const tight = lyricsCandidates('刀馬旦-李玟', '李玟');
check('无空格破折号也剥', tight[0]?.name === '刀馬旦', JSON.stringify(tight));

const version = titleAliases('十年 - Live');
check('版本尾巴不当曲名候选', version.length === 1 && version[0] === '十年 - Live', JSON.stringify(version));

const normal = titleAliases('十年');
check('普通歌名只有一个候选', normal.length === 1);

// -- 歌手模糊 -------------------------------------------------------------

check('CoCo李玟 ↔ 李玟（中文后缀）', artistTokenHit('coco李玟', '李玟'));
check('G.E.M.邓紫棋 ↔ 邓紫棋', artistTokenHit('gem邓紫棋', '邓紫棋'));
check('Zzzx Nope 不能以 nope 后缀误配', !artistTokenHit('zzzxnope', 'nope'));
check('后缀精确到尾部：coco李玟翰 不认李玟', !artistTokenHit('coco李玟翰', '李玟'));
check('纯中文名不走后缀：陈奕迅 不认 奕迅', !artistTokenHit('陈奕迅', '奕迅'));

// -- 认歌 -----------------------------------------------------------------

const kugouSongs = [
  { id: 1, name: '刀马旦', durationMs: 192000, artists: ['CoCo李玟、周杰伦'], alias: [] },
  { id: 2, name: '刀马旦 (Live)', durationMs: 252000, artists: ['G.E.M.邓紫棋、CoCo李玟'], alias: [] },
];
const pickNoArtist = pickNetEaseSong(kugouSongs, {
  trackName: '刀馬旦 - 李玟',
  artistName: '',
  duration: 192,
});
check('曲名内嵌歌手 + 无歌手标签 → 认到刀马旦', pickNoArtist?.id === 1);

const pickWrongArtist = pickNetEaseSong(kugouSongs, {
  trackName: '刀馬旦 - 李玟',
  artistName: '周杰伦、方文山',
  duration: 192,
});
check('歌手标签是别人 → 仍认到刀马旦', pickWrongArtist?.id === 1);

const pickCoCo = pickNetEaseSong(kugouSongs, {
  trackName: '刀马旦',
  artistName: '李玟',
  duration: 192,
  strict: true,
});
check('CoCo李玟 的歌手证据算命中', pickCoCo?.id === 1);

const liveOnly = pickNetEaseSong(kugouSongs, {
  trackName: '刀馬旦 - 李玟',
  artistName: '',
  duration: 300,
});
check('时长差太大不认 Live 版', liveOnly === null, JSON.stringify(liveOnly));

const banSongs = [
  { id: 3, name: '禁止悲伤', durationMs: 327000, artists: ['许茹芸'], alias: [] },
];
const banPick = pickNetEaseSong(banSongs, {
  trackName: '禁止悲傷 - 許茹芸',
  artistName: '許茹芸',
  duration: 329,
  strict: true,
});
check('禁止悲傷 → 禁止悲伤（繁简 + 内嵌歌手）', banPick?.id === 3);

// -- 查询归一 -------------------------------------------------------------

const q = normalizeQuery({ title: '刀馬旦 - 李玟', artist: '李玟', duration: 192 });
check('normalizeQuery 剥掉曲名里的歌手', q.trackName === '刀馬旦' && q.artistName === '李玟', JSON.stringify(q));

const qWrong = normalizeQuery({ title: '刀馬旦 - 李玟', artist: '周杰伦、方文山', duration: 192 });
check('歌手标签无关时不剥（交给候选表两种顺序）', qWrong.trackName === '刀馬旦 - 李玟', JSON.stringify(qWrong));

// -- 中文歌识别（决定四源顺序）--------------------------------------------

check('汉字曲名 → 中文歌', isChineseTrack('刀馬旦 - 李玟', '李玟') === true);
check('汉字歌手 → 中文歌', isChineseTrack('Yellow', '陈奕迅') === true);
check('纯拉丁曲名 + 歌手 → 西文歌', isChineseTrack('Yellow', 'Coldplay') === false);
check('日文假名 / 韩文不误判', isChineseTrack('ありがとう', 'いきものがかり') === false && isChineseTrack('Dynamite', '방탄소년단') === false);

if (failed > 0) {
  console.error(`\n${failed} 条失败`);
  process.exit(1);
}
console.log('\n全部通过');
