/**
 * t-lyrics-live-fallback.mjs —— 真实网络下验证「网易云不可用时的补位」（手动运行）
 *
 * 运行：
 *   node_modules\.bin\esbuild.cmd tests/t-lyrics-live-fallback.mjs --bundle --format=esm --platform=node --outfile=.cache/test/live-fallback.bundle.mjs
 *   node .cache/test/live-fallback.bundle.mjs
 *
 * 只调汽水 / 酷狗两个服务端源，不碰网易云 —— 用来证明「刀馬旦 - 李玟」这类
 * 曲名内嵌歌手的歌，即使网易云连不上也能从补位源拿到词。
 */

import { fetchKugouLyrics, fetchQishuiLyrics } from '../src/server/lyrics-providers.ts';

const cases = [
  ['刀馬旦 - 李玟', '李玟', 192],
  ['禁止悲傷 - 許茹芸', '許茹芸', 329],
  ['刀馬旦 - 李玟', '周杰伦、方文山', 192],
  ['刀馬旦 - 李玟', '', 192],
];

for (const [title, artist, duration] of cases) {
  for (const [label, run] of [
    ['酷狗', fetchKugouLyrics],
    ['汽水', fetchQishuiLyrics],
  ]) {
    const started = Date.now();
    let hit = null;
    try {
      hit = await run(title, artist, duration);
    } catch (error) {
      console.log(`ERR  ${label} "${title}" / "${artist}" → ${error}`);
      continue;
    }
    const elapsed = ((Date.now() - started) / 1000).toFixed(1);
    console.log(
      `${
        hit ? 'HIT' : 'MISS'
      }  ${label} "${title}" / "${artist}" → ${hit?.trackName ?? '-'} / ${hit?.artistName ?? '-'} (${elapsed}s)`,
    );
  }
}
