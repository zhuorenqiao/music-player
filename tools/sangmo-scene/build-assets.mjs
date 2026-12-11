/**
 * 中国风皮肤「活的山水」—— 图层资源生成器
 *
 *   node tools/sangmo-scene/build-assets.mjs
 *
 * 画稿 `mountain-day.jpg` 是一张整图，树、雾、水全烘在里面。要让树单独摇起来，
 * 就得把树从画里拆出来。这里不去精确抠树的轮廓（这幅水墨的树冠里本身就有浅色块，
 * 岸坡又比雾暗，按亮度抠会把整条岸坡都带走），而是利用「摇动幅度只有 3~4 像素」
 * 这一点：
 *
 *   1. 图层：把树连同周围一小圈（雾 / 岸坡）整块裁出来，边缘羽化成 alpha；
 *   2. 底图：把这一块往里收 8px 的范围用周围颜色填平（push-pull 多尺度填充），
 *      得到「没有树」的 `mountain-day-plate.jpg`；
 *   3. 运行时：底图铺在 body::before，树作为独立图层盖在上面，绕树干根部小幅转动。
 *
 * 关键在于「填平的范围比图层小一圈」：静止时图层把填平的部分完全盖住，
 * 画面与原图逐像素一致；摇动时露出来的只有图层边缘那一弯，而那一弯在底图上
 * 是**原画**（填平范围没到那儿），所以看不到任何补出来的痕迹。
 * 只要摆幅小于那 8px 的余量，就不会露出补图。
 *
 * 夜间画稿是另一幅构图（没有湖、树也不在同一个位置），所以只处理日间这张。
 *
 * 产物（都写进 src/assets/sangmo/）：
 *   mountain-day-plate.jpg   无树底图（与原图同尺寸）
 *   tree-hill.webp           山脚那棵独立的树（带 alpha）
 *   tree-grove.webp          画面左下角那一丛树（带 alpha）
 *
 * 另外往 out/ 写几张校验图（不入库）：图层、底图、以及「底图 + 静止的树」与原图的
 * 差异图 —— 差异应该几乎为零。
 */
import { mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';

const here = path.dirname(fileURLToPath(import.meta.url));
const artPath = path.resolve(here, '../../src/assets/sangmo/mountain-day.jpg');
const assetDir = path.resolve(here, '../../src/assets/sangmo');
const outDir = path.join(here, 'out');

/**
 * 两处会摇的树。坐标都是画稿像素（1920×1080）。
 *
 *   shape    图层形状：ellipse（椭圆）或 rect（矩形），必须把整棵树包在里面，
 *            边界尽量落在雾 / 岸坡这些平缓的地方
 *   feather  图层边缘的羽化宽度（像素）
 *   inset    底图要填平的范围比图层往里收多少（像素），必须大于最大摆幅
 *   pivot    摇动的支点（树干根部）
 */
const ZONES = [
  {
    id: 'hill',
    label: '山脚那棵树',
    shape: { type: 'ellipse', cx: 747, cy: 687, rx: 47, ry: 51 },
    feather: 6,
    inset: 8,
    pivot: { x: 748, y: 724 },
  },
  {
    id: 'grove',
    label: '左下角那一丛',
    // 这一丛的树干被画面底边切掉，底边给到画面外（不羽化）
    shape: { type: 'rect', x0: 496, y0: 920, x1: 848, y1: 1092 },
    feather: 6,
    inset: 8,
    pivot: { x: 672, y: 1088 },
  },
];

// —— 基础工具 ——————————————————————————————————————————————————————————

const clamp01 = (v) => (v < 0 ? 0 : v > 1 ? 1 : v);

/** 盒式模糊（羽化用） */
function blur(src, W, H, radius) {
  const r = Math.max(1, Math.round(radius));
  const tmp = new Float32Array(W * H);
  const out = new Float32Array(W * H);
  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      let acc = 0;
      for (let k = -r; k <= r; k++) acc += src[y * W + Math.min(W - 1, Math.max(0, x + k))];
      tmp[y * W + x] = acc / (2 * r + 1);
    }
  }
  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      let acc = 0;
      for (let k = -r; k <= r; k++) acc += tmp[Math.min(H - 1, Math.max(0, y + k)) * W + x];
      out[y * W + x] = acc / (2 * r + 1);
    }
  }
  return out;
}

/**
 * 点到形状边界的有符号距离（内部为负）。ellipse 用归一化半径近似，
 * rect 用到四条边的最小距离。
 */
function signedDistance(shape, x, y, shrink = 0) {
  if (shape.type === 'ellipse') {
    const rx = shape.rx - shrink;
    const ry = shape.ry - shrink;
    const t = Math.sqrt(((x - shape.cx) / rx) ** 2 + ((y - shape.cy) / ry) ** 2);
    // 归一化半径换算成像素：沿较短的半轴方向 1 个单位 ≈ ry 像素
    return (t - 1) * Math.min(rx, ry);
  }
  const x0 = shape.x0 + shrink;
  const y0 = shape.y0 + shrink;
  const x1 = shape.x1 - shrink;
  const y1 = shape.y1 - shrink;
  const dx = Math.max(x0 - x, x - x1);
  const dy = Math.max(y0 - y, y - y1);
  if (dx > 0 || dy > 0) return Math.hypot(Math.max(dx, 0), Math.max(dy, 0));
  return Math.max(dx, dy);
}

/**
 * push-pull 多尺度填充：把 w=0 的像素用周围有效像素的颜色填平。
 * 逐级降采样求加权平均（pull），再逐级升采样把空洞补上（push）。
 */
function pushPull(rgb, w, W, H) {
  const levels = [{ c: rgb, w, W, H }];
  while (levels[levels.length - 1].W > 1 || levels[levels.length - 1].H > 1) {
    const cur = levels[levels.length - 1];
    const nW = Math.max(1, Math.ceil(cur.W / 2));
    const nH = Math.max(1, Math.ceil(cur.H / 2));
    const c = new Float32Array(nW * nH * 3);
    const ww = new Float32Array(nW * nH);
    for (let y = 0; y < nH; y++) {
      for (let x = 0; x < nW; x++) {
        let sr = 0;
        let sg = 0;
        let sb = 0;
        let sw = 0;
        for (let dy = 0; dy < 2; dy++) {
          for (let dx = 0; dx < 2; dx++) {
            const cx = x * 2 + dx;
            const cy = y * 2 + dy;
            if (cx >= cur.W || cy >= cur.H) continue;
            const i = cy * cur.W + cx;
            const wi = cur.w[i];
            if (wi <= 0) continue;
            sr += cur.c[i * 3] * wi;
            sg += cur.c[i * 3 + 1] * wi;
            sb += cur.c[i * 3 + 2] * wi;
            sw += wi;
          }
        }
        const o = y * nW + x;
        if (sw > 0) {
          c[o * 3] = sr / sw;
          c[o * 3 + 1] = sg / sw;
          c[o * 3 + 2] = sb / sw;
          ww[o] = Math.min(1, sw / 4);
        }
      }
    }
    levels.push({ c, w: ww, W: nW, H: nH });
  }

  // push：自粗向细，把上一级的颜色按权重混进来
  for (let k = levels.length - 2; k >= 0; k--) {
    const fine = levels[k];
    const coarse = levels[k + 1];
    for (let y = 0; y < fine.H; y++) {
      const fy = Math.min(coarse.H - 1, Math.max(0, (y - 0.5) / 2));
      const y0 = Math.floor(fy);
      const y1 = Math.min(coarse.H - 1, y0 + 1);
      const ty = fy - y0;
      for (let x = 0; x < fine.W; x++) {
        const i = y * fine.W + x;
        const wf = fine.w[i];
        if (wf >= 1) continue;
        const fx = Math.min(coarse.W - 1, Math.max(0, (x - 0.5) / 2));
        const x0 = Math.floor(fx);
        const x1 = Math.min(coarse.W - 1, x0 + 1);
        const tx = fx - x0;
        const p00 = y0 * coarse.W + x0;
        const p10 = y0 * coarse.W + x1;
        const p01 = y1 * coarse.W + x0;
        const p11 = y1 * coarse.W + x1;
        for (let ch = 0; ch < 3; ch++) {
          const up =
            (coarse.c[p00 * 3 + ch] * (1 - tx) + coarse.c[p10 * 3 + ch] * tx) * (1 - ty) +
            (coarse.c[p01 * 3 + ch] * (1 - tx) + coarse.c[p11 * 3 + ch] * tx) * ty;
          fine.c[i * 3 + ch] = fine.c[i * 3 + ch] * wf + up * (1 - wf);
        }
      }
    }
  }
  return levels[0].c;
}

// —— 主流程 ——————————————————————————————————————————————————————————

await mkdir(outDir, { recursive: true });
await mkdir(assetDir, { recursive: true });

const { data, info } = await sharp(artPath).raw().toBuffer({ resolveWithObject: true });
const W = info.width;
const H = info.height;
if (info.channels !== 3) throw new Error(`画稿应为 3 通道，实际 ${info.channels}`);

/** 图层 alpha（覆盖全图，只在意形状范围内） */
const cutAlpha = new Float32Array(W * H);
/** 底图上要填平的像素 */
const hole = new Uint8Array(W * H);

const report = [];

for (const zone of ZONES) {
  const { shape, feather, inset } = zone;

  // 图层范围：形状外扩一个羽化宽度，裁到画面内
  const bx0 = Math.max(0, Math.floor(shape.type === 'ellipse' ? shape.cx - shape.rx - feather : shape.x0 - feather));
  const by0 = Math.max(0, Math.floor(shape.type === 'ellipse' ? shape.cy - shape.ry - feather : shape.y0 - feather));
  const bx1 = Math.min(W, Math.ceil(shape.type === 'ellipse' ? shape.cx + shape.rx + feather : shape.x1 + feather));
  const by1 = Math.min(H, Math.ceil(shape.type === 'ellipse' ? shape.cy + shape.ry + feather : shape.y1 + feather));
  const bw = bx1 - bx0;
  const bh = by1 - by0;

  // 1) 图层 alpha：形状内部 1，边界按 feather 羽化到 0
  const inside = new Float32Array(bw * bh);
  for (let y = 0; y < bh; y++) {
    for (let x = 0; x < bw; x++) {
      const d = signedDistance(shape, bx0 + x + 0.5, by0 + y + 0.5);
      inside[y * bw + x] = d <= -feather / 2 ? 1 : d >= feather / 2 ? 0 : 0.5 - d / feather;
    }
  }
  const soft = blur(inside, bw, bh, 1);
  for (let y = 0; y < bh; y++) {
    for (let x = 0; x < bw; x++) {
      const a = clamp01(soft[y * bw + x]);
      if (a > 0) cutAlpha[(by0 + y) * W + (bx0 + x)] = a;
    }
  }

  // 2) 底图要填平的范围：形状往里收 inset（必须大于最大摆幅）
  for (let y = by0; y < by1; y++) {
    for (let x = bx0; x < bx1; x++) {
      if (signedDistance(shape, x + 0.5, y + 0.5, inset) <= 0) hole[y * W + x] = 1;
    }
  }

  // 3) 抠图：裁到图层范围，alpha = 羽化后的形状
  const rgba = Buffer.alloc(bw * bh * 4);
  for (let y = 0; y < bh; y++) {
    for (let x = 0; x < bw; x++) {
      const gi = (by0 + y) * W + (bx0 + x);
      const o = (y * bw + x) * 4;
      rgba[o] = data[gi * 3];
      rgba[o + 1] = data[gi * 3 + 1];
      rgba[o + 2] = data[gi * 3 + 2];
      rgba[o + 3] = Math.round(clamp01(cutAlpha[gi]) * 255);
    }
  }
  const cutFile = `tree-${zone.id}.webp`;
  await sharp(rgba, { raw: { width: bw, height: bh, channels: 4 } })
    .webp({ quality: 94, alphaQuality: 100, effort: 6 })
    .toFile(path.join(assetDir, cutFile));

  report.push({
    id: zone.id,
    file: cutFile,
    // 在画稿里的位置与尺寸（百分比，CSS 里按这个摆）
    left: +((bx0 / W) * 100).toFixed(4),
    top: +((by0 / H) * 100).toFixed(4),
    width: +((bw / W) * 100).toFixed(4),
    height: +((bh / H) * 100).toFixed(4),
    // 支点相对这张图层的百分比
    originX: +(((zone.pivot.x - bx0) / bw) * 100).toFixed(3),
    originY: +(((zone.pivot.y - by0) / bh) * 100).toFixed(3),
    pixels: `${bw}x${bh} @ (${bx0},${by0})`,
  });

  // 校验图：图层范围叠在原图上
  const maskRgb = Buffer.alloc(bw * bh * 3);
  for (let y = 0; y < bh; y++) {
    for (let x = 0; x < bw; x++) {
      const gi = (by0 + y) * W + (bx0 + x);
      const o = (y * bw + x) * 3;
      const a = clamp01(soft[y * bw + x]) * 0.5;
      maskRgb[o] = Math.round(data[gi * 3] * (1 - a) + 220 * a);
      maskRgb[o + 1] = Math.round(data[gi * 3 + 1] * (1 - a) + 40 * a);
      maskRgb[o + 2] = Math.round(data[gi * 3 + 2] * (1 - a) + 60 * a);
    }
  }
  await sharp(maskRgb, { raw: { width: bw, height: bh, channels: 3 } })
    .resize(bw * 3, bh * 3, { kernel: 'nearest' })
    .png()
    .toFile(path.join(outDir, `mask-${zone.id}.png`));
}

// —— 底图：把图层内部那一块填平 ——————————————————————————————————————

const rgb = new Float32Array(W * H * 3);
const valid = new Float32Array(W * H);
for (let i = 0; i < W * H; i++) {
  rgb[i * 3] = data[i * 3];
  rgb[i * 3 + 1] = data[i * 3 + 1];
  rgb[i * 3 + 2] = data[i * 3 + 2];
  valid[i] = hole[i] ? 0 : 1;
}
const filled = pushPull(rgb, valid, W, H);

// 填好的地方按 1px 羽化混回去，避免洞的边缘出现一道硬线
const holeSoft = blur(hole, W, H, 1);
const plate = Buffer.alloc(W * H * 3);
for (let i = 0; i < W * H; i++) {
  const m = clamp01(holeSoft[i]);
  for (let ch = 0; ch < 3; ch++) {
    plate[i * 3 + ch] = Math.round(
      Math.min(255, Math.max(0, data[i * 3 + ch] * (1 - m) + filled[i * 3 + ch] * m)),
    );
  }
}
await sharp(plate, { raw: { width: W, height: H, channels: 3 } })
  .jpeg({ quality: 92, chromaSubsampling: '4:4:4' })
  .toFile(path.join(assetDir, 'mountain-day-plate.jpg'));

// —— 校验：底图 + 静止的树，与原图差多少 ————————————————————————————

const rest = Buffer.from(plate);
for (let i = 0; i < W * H; i++) {
  const a = clamp01(cutAlpha[i]);
  if (a <= 0) continue;
  for (let ch = 0; ch < 3; ch++) {
    rest[i * 3 + ch] = Math.round(rest[i * 3 + ch] * (1 - a) + data[i * 3 + ch] * a);
  }
}
const diff = Buffer.alloc(W * H * 3);
let maxDiff = 0;
let sumDiff = 0;
for (let i = 0; i < W * H; i++) {
  const d = Math.max(
    Math.abs(rest[i * 3] - data[i * 3]),
    Math.abs(rest[i * 3 + 1] - data[i * 3 + 1]),
    Math.abs(rest[i * 3 + 2] - data[i * 3 + 2]),
  );
  maxDiff = Math.max(maxDiff, d);
  sumDiff += d;
  const v = Math.min(255, d * 8);
  diff[i * 3] = v;
  diff[i * 3 + 1] = v;
  diff[i * 3 + 2] = v;
}
await sharp(diff, { raw: { width: W, height: H, channels: 3 } })
  .png()
  .toFile(path.join(outDir, 'rest-diff.png'));

for (const zone of ZONES) {
  const { shape } = zone;
  const x0 = Math.max(0, Math.floor(shape.type === 'ellipse' ? shape.cx - shape.rx - 40 : shape.x0 - 40));
  const y0 = Math.max(0, Math.floor(shape.type === 'ellipse' ? shape.cy - shape.ry - 30 : shape.y0 - 30));
  const x1 = Math.min(W, Math.ceil(shape.type === 'ellipse' ? shape.cx + shape.rx + 40 : shape.x1 + 40));
  const y1 = Math.min(H, Math.ceil(shape.type === 'ellipse' ? shape.cy + shape.ry + 30 : shape.y1 + 30));
  await sharp(plate, { raw: { width: W, height: H, channels: 3 } })
    .extract({ left: x0, top: y0, width: x1 - x0, height: y1 - y0 })
    .resize((x1 - x0) * 3, (y1 - y0) * 3, { kernel: 'nearest' })
    .png()
    .toFile(path.join(outDir, `plate-${zone.id}.png`));
}

await writeFile(path.join(outDir, 'zones.json'), JSON.stringify(report, null, 2) + '\n');
console.log(JSON.stringify(report, null, 2));
console.log(`静止合成与原图的最大差异 ${maxDiff}（0~255），平均 ${(sumDiff / (W * H)).toFixed(4)}`);
