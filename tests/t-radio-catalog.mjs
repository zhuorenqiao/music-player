/**
 * tests/t-radio-catalog.mjs —— 电台目录的「双端同源」守门
 *
 * 这条测试不碰音频，只比两张表：React `src/lib/radio.ts` 与 Flutter
 * `flutter-app/lib/radio/radio_station.dart`。两端的 id / 台名 / 频率 / 城市 /
 * 分类 / 简介 / 流地址 / 视觉种子必须**逐条、同序**一致 —— 只要有一边手工加了台
 * 忘了另一边，页签计数和「第 n 台」就会错位，而 UI 是像素级对齐的，错位会直接
 * 显形。所以把它钉在测试里，改目录时先跑一遍。
 *
 * 顺带守三条硬约束（选台口径写在两个目录文件的头部注释里）：
 *   1. id 不重复；
 *   2. 流地址必须是 http(s) 直连，不能是 m3u8 —— 桌面 Chrome 不放 HLS；
 *   3. 每个分类都得有台，且分类必须是五个页签里的一个。
 *
 * 用法：node tests/t-radio-catalog.mjs
 */
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');

let failures = 0;
function check(name, ok, detail = '') {
  if (ok) {
    console.log(`  ok   ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL ${name}${detail ? ` — ${detail}` : ''}`);
  }
}

/** React 目录：每条是一行对象字面量，顺序即界面顺序。 */
function readReactCatalog() {
  const text = readFileSync(join(root, 'src/lib/radio.ts'), 'utf8');
  const rows = [];
  const line = /{ id: '([^']+)', name: '([^']+)', freq: '([^']*)', city: '([^']+)', kind: '([^']+)', category: '([^']+)', streamUrl: '([^']+)', seed: ([0-9.]+), intro: '([^']+)' }/g;
  for (const m of text.matchAll(line)) {
    rows.push({ id: m[1], name: m[2], freq: m[3], city: m[4], kind: m[5], category: m[6], streamUrl: m[7], seed: m[8], intro: m[9] });
  }
  return rows;
}

/** Flutter 目录：每条是一个多行 RadioStation(...)，字段顺序固定。 */
function readFlutterCatalog() {
  const text = readFileSync(join(root, 'flutter-app/lib/radio/radio_station.dart'), 'utf8');
  const rows = [];
  const block = /RadioStation\(\s*id: '([^']+)',\s*name: '([^']+)',\s*freq: '([^']*)',\s*city: '([^']+)',\s*kind: '([^']+)',\s*category: RadioCategory\.([a-z]+),\s*streamUrl: '([^']+)',\s*seed: ([0-9.]+),\s*intro: '([^']+)',\s*\)/g;
  for (const m of text.matchAll(block)) {
    rows.push({ id: m[1], name: m[2], freq: m[3], city: m[4], kind: m[5], category: m[6], streamUrl: m[7], seed: m[8], intro: m[9] });
  }
  return rows;
}

const react = readReactCatalog();
const flutter = readFlutterCatalog();

/** seed 在两端一个写 0.2、一个写 0.20，比字符串会误判；统一按两位小数归一。 */
const norm = (rows) => rows.map((row) => ({ ...row, seed: Number(row.seed).toFixed(2) }));

console.log('电台目录 · 双端同源');
check('React 目录里读到了台', react.length > 0, `${react.length} 台`);
check('Flutter 目录里读到了台', flutter.length > 0, `${flutter.length} 台`);
check('两端台数一致', react.length === flutter.length, `${react.length} vs ${flutter.length}`);
check(
  '两端顺序与字段逐条一致',
  JSON.stringify(norm(react)) === JSON.stringify(norm(flutter)),
  react
    .map((row, index) => (JSON.stringify(norm(flutter)[index]) === JSON.stringify(norm([row])[0]) ? '' : row.id))
    .filter(Boolean)
    .join(', '),
);

const ids = new Set();
for (const s of react) {
  if (ids.has(s.id)) check(`id 唯一：${s.id}`, false, '重复');
  ids.add(s.id);
}
check('id 全局唯一', ids.size === react.length, `${ids.size}/${react.length}`);

const badStream = react.filter((s) => !/^https:\/\//.test(s.streamUrl) || /\.m3u8(\?|$)/.test(s.streamUrl));
check('流地址都是 https 直连（不含 m3u8）', badStream.length === 0, badStream.map((s) => s.id).join(', '));

const categories = ['music', 'traffic', 'news', 'arts', 'net'];
const wrongCategory = react.filter((s) => !categories.includes(s.category));
check('分类都在五个页签之内', wrongCategory.length === 0, wrongCategory.map((s) => s.id).join(', '));

for (const category of categories) {
  const count = react.filter((s) => s.category === category).length;
  check(`分类「${category}」有台`, count > 0, `${count} 台`);
}

const halfBaked = react.filter((s) => !s.intro || s.intro.length < 6);
check('每台都有一句像样的简介', halfBaked.length === 0, halfBaked.map((s) => s.id).join(', '));

// 同一座城市里不能出现两条同频（那多半是把同一台录了两遍）；跨城市同频是常态，
// 例如长沙与四川交通都是 FM101.7。
const cityFreq = new Set();
const duplicateFreq = [];
for (const s of react) {
  if (!s.freq) continue;
  const key = `${s.city}|${s.freq}`;
  if (cityFreq.has(key)) duplicateFreq.push(`${key}(${s.id})`);
  cityFreq.add(key);
}
check('同城同频只出现一次', duplicateFreq.length === 0, duplicateFreq.join(', '));

console.log(`\n共 ${react.length} 台 / ${categories.length} 类`);
if (failures > 0) {
  console.error(`\n${failures} 项未通过`);
  process.exit(1);
}
console.log('全部通过');
