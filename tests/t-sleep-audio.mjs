// tests/t-sleep-audio.mjs —— 助眠声景的离线体检（不进应用运行时）
//
// 生成 12 条 WAV，核对：文件结构 / 时长 / 峰值 / RMS / 四段频谱占比 /
// 逐秒包络起伏 / 左右声道相关度 / 循环接缝 / 生成耗时。
// 用法：node tests/t-sleep-audio.mjs [--write]
//   --write 把 WAV 落到 .cache/sleep-audio（想亲耳听时用播放器打开）。

import { mkdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { sleepWavBytes, SLEEP_TRACKS, SLEEP_SAMPLE_RATE, SLEEP_LOOP_SECONDS } from '../.cache/sleep-audio.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const outDir = path.resolve(here, '../.cache/sleep-audio');

function readSamples(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const frames = (bytes.length - 44) / 4;
  const left = new Float64Array(frames);
  const right = new Float64Array(frames);
  for (let i = 0; i < frames; i += 1) {
    left[i] = view.getInt16(44 + i * 4, true) / 32768;
    right[i] = view.getInt16(46 + i * 4, true) / 32768;
  }
  return { left, right, frames };
}

// 迭代基 2 FFT，取若干窗口的幅度平方平均值
function spectrum(samples, from, size) {
  const re = new Float64Array(size);
  const im = new Float64Array(size);
  for (let i = 0; i < size; i += 1) {
    const w = 0.5 - 0.5 * Math.cos((2 * Math.PI * i) / size); // Hann
    re[i] = samples[from + i] * w;
  }
  for (let i = 1, j = 0; i < size; i += 1) {
    let bit = size >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) {
      [re[i], re[j]] = [re[j], re[i]];
      [im[i], im[j]] = [im[j], im[i]];
    }
  }
  for (let len = 2; len <= size; len <<= 1) {
    const angle = -2 * Math.PI / len;
    const wr = Math.cos(angle);
    const wi = Math.sin(angle);
    for (let i = 0; i < size; i += len) {
      let cr = 1;
      let ci = 0;
      for (let k = 0; k < len / 2; k += 1) {
        const a = i + k;
        const b = a + len / 2;
        const tr = re[b] * cr - im[b] * ci;
        const ti = re[b] * ci + im[b] * cr;
        re[b] = re[a] - tr;
        im[b] = im[a] - ti;
        re[a] += tr;
        im[a] += ti;
        const nr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = nr;
      }
    }
  }
  const power = new Float64Array(size / 2);
  for (let i = 0; i < size / 2; i += 1) {
    power[i] = re[i] * re[i] + im[i] * im[i];
  }
  return power;
}

function bandEnergy(power, lo, hi) {
  const bin = SLEEP_SAMPLE_RATE / (power.length * 2);
  let sum = 0;
  for (let i = Math.max(0, Math.floor(lo / bin)); i < Math.min(power.length, Math.ceil(hi / bin)); i += 1) {
    sum += power[i];
  }
  return sum;
}

function analyze(track) {
  const t0 = performance.now();
  const bytes = sleepWavBytes(track.recipe, track.seed);
  const elapsed = performance.now() - t0;
  const { left, right, frames } = readSamples(bytes);

  const expected = 44 + SLEEP_SAMPLE_RATE * SLEEP_LOOP_SECONDS * 4;
  let peak = 0;
  let sumSq = 0;
  let sumLR = 0;
  let sumL = 0;
  let sumR = 0;
  for (let i = 0; i < frames; i += 1) {
    const l = left[i];
    const r = right[i];
    peak = Math.max(peak, Math.abs(l), Math.abs(r));
    sumSq += l * l + r * r;
    sumLR += l * r;
    sumL += l * l;
    sumR += r * r;
  }
  const rms = Math.sqrt(sumSq / (frames * 2));
  const correlation = sumLR / Math.sqrt(Math.max(1e-12, sumL * sumR));

  // 频谱：8 个 16384 点窗口的平均，低频分辨率 2.7Hz
  const size = 16384;
  const aggregate = new Float64Array(size / 2);
  const count = Math.min(8, Math.floor(frames / size));
  for (let w = 0; w < count; w += 1) {
    const start = Math.floor((frames - size) * (w / Math.max(1, count - 1)));
    const power = spectrum(left, start, size);
    for (let i = 0; i < power.length; i += 1) aggregate[i] += power[i] / count;
  }
  const total = bandEnergy(aggregate, 20, SLEEP_SAMPLE_RATE / 2);
  const bands = {
    sub: bandEnergy(aggregate, 20, 200) / total,
    low: bandEnergy(aggregate, 200, 1200) / total,
    high: bandEnergy(aggregate, 1200, 6000) / total,
    air: bandEnergy(aggregate, 6000, SLEEP_SAMPLE_RATE / 2) / total,
  };
  const bin = SLEEP_SAMPLE_RATE / size;
  let centroid = 0;
  for (let i = 0; i < aggregate.length; i += 1) centroid += aggregate[i] * i * bin;
  centroid /= total;

  // 逐 0.5 秒 RMS：动态起伏与「留白」占比
  const win = SLEEP_SAMPLE_RATE / 2;
  const windows = [];
  for (let start = 0; start + win <= frames; start += win) {
    let sq = 0;
    for (let i = start; i < start + win; i += 1) sq += (left[i] * left[i] + right[i] * right[i]) / 2;
    windows.push(Math.sqrt(sq / win));
  }
  const sorted = [...windows].sort((a, b) => a - b);
  const median = sorted[Math.floor(sorted.length / 2)];
  const envelope = Math.max(...windows) / Math.max(1e-6, Math.min(...windows));
  const quietRatio = windows.filter((v) => v < median * 0.35).length / windows.length;

  const seam = Math.abs(left[0] - left[frames - 1]) + Math.abs(right[0] - right[frames - 1]);
  // 高频噪声相邻样本本来就会跳：拿接缝跳变和全曲平均相邻差比，才判得出「接缝」
  let deltaSum = 0;
  for (let i = 1; i < frames; i += 1) {
    deltaSum += Math.abs(left[i] - left[i - 1]) + Math.abs(right[i] - right[i - 1]);
  }
  const deltaAvg = deltaSum / (frames - 1);
  const seamRatio = seam / Math.max(1e-9, deltaAvg);
  let dcSum = 0;
  for (let i = 0; i < frames; i += 1) dcSum += left[i] + right[i];
  const dc = dcSum / (frames * 2);

  return {
    id: track.id,
    name: track.name,
    bytes,
    expected,
    frames,
    peak,
    rms,
    correlation,
    centroid,
    bands,
    envelope,
    quietRatio,
    seam,
    seamRatio,
    dc,
    elapsed,
  };
}

const results = [];
for (const track of SLEEP_TRACKS) {
  results.push(analyze(track));
}

if (process.argv.includes('--write')) {
  mkdirSync(outDir, { recursive: true });
  for (const result of results) {
    writeFileSync(path.join(outDir, `${result.id}.wav`), result.bytes);
  }
  console.log(`WAV 已写到 ${outDir}`);
}

console.log('id                  peak   rms    corr  centroid  sub/low/high/air         env   quiet  seamX  dc      ms   bytes');
for (const r of results) {
  const pct = (v) => `${(v * 100).toFixed(0)}%`.padStart(3);
  console.log(
    `${r.id.padEnd(18)} ${r.peak.toFixed(2)}  ${r.rms.toFixed(3)}  ${r.correlation.toFixed(2)}  ${r.centroid.toFixed(0).padStart(6)}Hz  `
    + `${pct(r.bands.sub)}/${pct(r.bands.low)}/${pct(r.bands.high)}/${pct(r.bands.air)}  `
    + `${r.envelope.toFixed(1).padStart(5)}  ${(r.quietRatio * 100).toFixed(0).padStart(3)}%  ${r.seamRatio.toFixed(1).padStart(5)}  `
    + `${r.dc.toFixed(4).padStart(7)}  ${r.elapsed.toFixed(0).padStart(4)}  ${r.bytes.length}`,
  );
}

const bad = results.filter((r) => r.bytes.length !== r.expected || r.peak < 0.15 || r.peak > 0.83
  || r.seamRatio > 3.5 || Math.abs(r.dc) > 0.02);
if (bad.length) {
  console.error('不合格：', bad.map((r) => r.id).join(', '));
  process.exitCode = 1;
}
