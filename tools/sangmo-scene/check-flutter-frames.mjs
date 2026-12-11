// tools/sangmo-scene/check-flutter-frames.mjs
// 对比 Flutter 端的两帧截图（t=0 / t=2）：放大树所在区域 + 统计两帧差异。
// 用法：node tools/sangmo-scene/check-flutter-frames.mjs
import sharp from 'sharp';
import { mkdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const dir = path.join(root, 'flutter-app/test/ui/goldens');
const out = path.join(root, 'tools/sangmo-scene/out');
mkdirSync(out, { recursive: true });

/** 每一档：截图名 + 要盯的区域 + 区域在画稿里的说明 */
const CASES = [
  {
    tag: '1440',
    size: [1440, 900],
    crops: [
      { name: 'hill', left: 430, top: 480, width: 200, height: 200, note: '山脚那棵' },
      { name: 'grove', left: 240, top: 750, width: 420, height: 150, note: '左下角那丛' },
    ],
  },
  {
    tag: '390',
    size: [390, 844],
    crops: [
      { name: 'hill', left: 0, top: 430, width: 90, height: 160, note: '山脚那棵（左边缘只剩一条）' },
      { name: 'grove', left: 0, top: 740, width: 130, height: 104, note: '左下角那丛' },
    ],
  },
];

for (const c of CASES) {
  const a = await sharp(path.join(dir, `sangmo_backdrop_${c.tag}_t0.png`)).raw().toBuffer({ resolveWithObject: true });
  const b = await sharp(path.join(dir, `sangmo_backdrop_${c.tag}_t2.png`)).raw().toBuffer({ resolveWithObject: true });
  const { width, height, channels } = a.info;

  for (const cr of c.crops) {
    let diff = 0;
    let maxDiff = 0;
    for (let y = cr.top; y < Math.min(cr.top + cr.height, height); y++) {
      for (let x = cr.left; x < Math.min(cr.left + cr.width, width); x++) {
        const o = (y * width + x) * channels;
        const d = Math.abs(a.data[o] - b.data[o]);
        if (d > 3) diff++;
        if (d > maxDiff) maxDiff = d;
      }
    }
    const px = cr.width * cr.height;
    console.log(
      `${c.tag} ${cr.name}(${cr.note}): 变化 ${diff}/${px} px (${((diff / px) * 100).toFixed(1)}%)，最大灰阶差 ${maxDiff}`,
    );
    for (const [tag, img] of [['t0', a], ['t2', b]]) {
      await sharp(img.data, { raw: { width, height, channels } })
        .extract(cr)
        .resize(cr.width * 4, cr.height * 4, { kernel: 'nearest' })
        .png()
        .toFile(path.join(out, `flutter-${c.tag}-${cr.name}-${tag}.png`));
    }
  }
}
console.log('放大图:', out);
