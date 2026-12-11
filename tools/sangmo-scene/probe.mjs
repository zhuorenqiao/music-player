/**
 * 探针：把画稿的某一块放大并叠上坐标网格，用来人工确定树 / 水面的精确范围。
 *
 *   node tools/sangmo-scene/probe.mjs
 *
 * 产物写到 tools/sangmo-scene/out/（不入库，仅供看图定位）。
 */
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';

const here = path.dirname(fileURLToPath(import.meta.url));
const art = path.resolve(here, '../../src/assets/sangmo/mountain-day.jpg');
const outDir = path.join(here, 'out');

/** 画一张带网格的放大图：网格线每 step 像素一条，每 labelStep 标一次坐标 */
async function gridCrop({ name, x, y, w, h, scale = 3, step = 20, labelStep = 40 }) {
  const W = Math.round(w * scale);
  const H = Math.round(h * scale);
  let lines = '';
  for (let gx = Math.ceil(x / step) * step; gx <= x + w; gx += step) {
    const px = ((gx - x) * scale).toFixed(1);
    const major = gx % labelStep === 0;
    lines += `<line x1="${px}" y1="0" x2="${px}" y2="${H}" stroke="${
      major ? 'rgba(200,30,30,.75)' : 'rgba(200,30,30,.28)'
    }" stroke-width="${major ? 1.5 : 1}"/>`;
    if (major) {
      lines += `<text x="${(+px + 3).toFixed(1)}" y="13" font-family="monospace" font-size="12" fill="rgba(170,20,20,.95)">${gx}</text>`;
    }
  }
  for (let gy = Math.ceil(y / step) * step; gy <= y + h; gy += step) {
    const py = ((gy - y) * scale).toFixed(1);
    const major = gy % labelStep === 0;
    lines += `<line x1="0" y1="${py}" x2="${W}" y2="${py}" stroke="${
      major ? 'rgba(30,60,200,.75)' : 'rgba(30,60,200,.28)'
    }" stroke-width="${major ? 1.5 : 1}"/>`;
    if (major) {
      lines += `<text x="3" y="${(+py - 3).toFixed(1)}" font-family="monospace" font-size="12" fill="rgba(20,40,170,.95)">${gy}</text>`;
    }
  }
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}">${lines}</svg>`;

  await sharp(art)
    .extract({ left: x, top: y, width: w, height: h })
    .resize(W, H, { kernel: 'nearest' })
    .composite([{ input: Buffer.from(svg) }])
    .png()
    .toFile(path.join(outDir, name));
  console.log('wrote', name, `${W}x${H}`);
}

await mkdir(outDir, { recursive: true });
await gridCrop({ name: 'tree-a.png', x: 660, y: 620, w: 200, h: 130, scale: 5 });
await gridCrop({ name: 'tree-b.png', x: 460, y: 930, w: 380, h: 150, scale: 3.4 });
await gridCrop({ name: 'water.png', x: 1120, y: 660, w: 800, h: 300, scale: 1.5, step: 40, labelStep: 80 });
