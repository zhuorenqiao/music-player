/**
 * lib/sleep-audio.ts —— 助眠声景的程序化生成（React 端）
 *
 * 每条曲目都是 32 秒、44100Hz、立体声 16bit 的 WAV，用一条短循环换来：
 *   · 不依赖网络 / 版权音频，离线也能播；
 *   · 包体不增加一个字节；
 *   · 与 Flutter 端同一套配方（`lib/sleep/sleep_audio.dart`），听感对齐。
 *
 * 这一版不再用「一条低通噪声换几个截止频率」：
 *   · 噪声先做粉噪（1/f）整形，再按低频厚度 / 中频水体 / 高频细节分层，
 *     每层都有自己的动态包络 —— 不会整段只剩一层「沙」；
 *   · 每条曲目都有自己的标志事件（雨点、浪涌、阵风、气泡、鸟鸣、噼啪、
 *     蟋蟀脉冲、水花），事件带随机相位和声像，听感不再雷同；
 *   · 左右声道各自取噪声（低频共用，避免空心），末尾过一遍短混响，
 *     声场有宽度、有空间；
 *   · 所有调制周期取 32 秒的整分数，循环接缝不跳变。
 *
 * 生成流程：先按配方算出 32s + 0.8s 的浮点样本（立体声），再把尾巴线性
 * 折回开头（循环接缝处听不出断点），归一化后编码成 WAV Blob。整个过程是
 * 纯计算，不碰 Web Audio 的调度，暂停 / 续播都交给一枚常驻 `<audio loop>`。
 *
 * 性能约定：正弦走 2048 点查表，包络走等比衰减（不逐样本 exp），
 * 慢速调制每 64 个样本算一次 —— 12 条曲目在浏览器里首次生成要压在一秒内。
 */

import { SLEEP_LOOP_SECONDS, SLEEP_SAMPLE_RATE, type SleepRecipe } from './sleep';

const SR = SLEEP_SAMPLE_RATE;
const LOOP = SLEEP_LOOP_SECONDS;
const FRAMES = SR * LOOP;
/** 折叠进开头的尾巴长度（0.8s）：事件余响与混响都靠它接上循环。 */
const TAIL = Math.floor(SR * 0.8);
const TOTAL = FRAMES + TAIL;
/** 慢速调制（雨势 / 潮汐 / 阵风 / 火苗）的分块粒度。 */
const BLOCK = 64;

/** 立体声缓冲：左右各一条，长度都含尾巴。 */
interface Bus {
  left: Float64Array;
  right: Float64Array;
}

function createBus(): Bus {
  return {
    left: new Float64Array(TOTAL),
    right: new Float64Array(TOTAL),
  };
}

/** 确定性伪随机：同一首每次生成的噪声完全一样，刷新不会换一段雨。 */
function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a += 0x6D2B79F5;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** 一阶低通系数：fc 为 -3dB 截止频率（Hz）。 */
function lowA(fc: number): number {
  return 1 - Math.exp(-2 * Math.PI * fc / SR);
}

/** 一阶低通：状态自带，按采样逐个推进。 */
class OnePole {
  private readonly a: number;
  private y = 0;

  constructor(fc: number) {
    this.a = lowA(fc);
  }

  next(x: number): number {
    this.y += this.a * (x - this.y);
    return this.y;
  }
}

/** 2048 点正弦表 + 线性插值：比逐样本 `Math.sin` 快一个数量级。 */
const SINE_SIZE = 2048;
const SINE_TABLE = new Float64Array(SINE_SIZE + 1);
for (let i = 0; i <= SINE_SIZE; i += 1) {
  SINE_TABLE[i] = Math.sin((2 * Math.PI * i) / SINE_SIZE);
}

/** phase 以「圈」为单位（1 = 2π），任意正负都行。 */
function sineCycle(phase: number): number {
  const wrapped = phase - Math.floor(phase);
  const x = wrapped * SINE_SIZE;
  const index = x | 0;
  const frac = x - index;
  const a = SINE_TABLE[index];
  const b = SINE_TABLE[index + 1];
  return a + (b - a) * frac;
}

/**
 * 粉噪（Paul Kellet 的七段一阶滤波）：白噪按 1/f 整形后，低频更厚、
 * 高频不刺，这是所有「自然声」的底子。输出量级约 ±1。
 */
class PinkNoise {
  private b0 = 0;
  private b1 = 0;
  private b2 = 0;
  private b3 = 0;
  private b4 = 0;
  private b5 = 0;
  private b6 = 0;

  next(white: number): number {
    this.b0 = 0.99886 * this.b0 + white * 0.0555179;
    this.b1 = 0.99332 * this.b1 + white * 0.0750759;
    this.b2 = 0.969 * this.b2 + white * 0.153852;
    this.b3 = 0.8665 * this.b3 + white * 0.3104856;
    this.b4 = 0.55 * this.b4 + white * 0.5329522;
    this.b5 = -0.7616 * this.b5 - white * 0.016898;
    const out = this.b0 + this.b1 + this.b2 + this.b3 + this.b4 + this.b5 + this.b6 + white * 0.5362;
    this.b6 = white * 0.115926;
    return out * 0.32;
  }
}

/** 声像 → 左右增益（等功率）：pan = -1 全左，+1 全右。 */
function panGains(pan: number): [number, number] {
  const angle = (Math.max(-1, Math.min(1, pan)) + 1) * Math.PI / 4;
  return [Math.cos(angle), Math.sin(angle)];
}

/**
 * 一颗带限噪声颗粒：雨点、噼啪、水花都是这个。
 * `lowFc`~`highFc` 决定颗粒的「材质」，包络 2ms 起音 + 指数衰减，
 * 两端都在 0 附近收住，密集叠起来是纹理，不是一条持续的沙。
 */
function addGrain(
  bus: Bus,
  rng: () => number,
  at: number,
  amp: number,
  life: number,
  attack: number,
  decay: number,
  lowFc: number,
  highFc: number,
  pan: number,
): void {
  const start = Math.floor(at * SR);
  const count = Math.floor(life * SR);
  const aLow = lowA(highFc);
  const aHigh = lowA(lowFc);
  // 一阶带通的 RMS 约 √(带宽/(3·SR))，这里补回成 ~1，amp 才可按峰值估。
  const compensation = Math.sqrt((3 * SR) / (Math.max(1, highFc - lowFc) * Math.PI));
  const [gl, gr] = panGains(pan);
  const attackSamples = Math.max(1, Math.floor(attack * SR));
  const decayStep = Math.exp(-decay / SR);
  const releaseSamples = Math.max(1, Math.floor(0.002 * SR));
  let low = 0;
  let high = 0;
  let env = 1;
  for (let i = 0; i < count; i += 1) {
    const index = start + i;
    if (index >= TOTAL) break;
    const attackEnv = i < attackSamples ? i / attackSamples : 1;
    const releaseEnv = Math.min(1, (count - i) / releaseSamples);
    const white = rng() * 2 - 1;
    low += aLow * (white - low);
    high += aHigh * (white - high);
    if (index >= 0) {
      const value = (low - high) * compensation * amp * attackEnv * env * releaseEnv;
      bus.left[index] += value * gl;
      bus.right[index] += value * gr;
    }
    env *= decayStep;
  }
}

interface ToneOptions {
  /** 终点频率倍数：1 = 不滑音，0.8 = 下行，1.4 = 上行 */
  glide?: number;
  /** 二次 / 三次泛音比例：让音色像「木头 / 金属」，不是纯正弦 */
  h2?: number;
  h3?: number;
  attack?: number;
  vibratoHz?: number;
  vibratoDepth?: number;
  phase?: number;
}

/**
 * 一枚有泛音的音：雨滴、水滴、音乐盒、鸟鸣、琴音都用它。
 * 相位按 f0·t + (f1-f0)·t²/(2·life) 积分，滑音是均匀过去的；
 * 包络两端都收到 0，不会留一声「咔」。
 */
function addTone(
  bus: Bus,
  at: number,
  freq: number,
  amp: number,
  life: number,
  decay: number,
  pan: number,
  options: ToneOptions = {},
): void {
  const start = Math.floor(at * SR);
  const count = Math.floor(life * SR);
  const glide = options.glide ?? 1;
  const h2 = options.h2 ?? 0;
  const h3 = options.h3 ?? 0;
  const attack = options.attack ?? 0.008;
  const vibHz = options.vibratoHz ?? 0;
  const vibDepth = options.vibratoDepth ?? 0;
  const [gl, gr] = panGains(pan);
  const attackSamples = Math.max(1, Math.floor(attack * SR));
  const releaseSamples = Math.max(1, Math.floor(0.02 * SR));
  const decayStep = Math.exp(-decay / SR);
  // 相位以「圈」为单位；滑音的步长逐样本累加
  let phase = (options.phase ?? 0) / (2 * Math.PI) + freq * Math.max(0, start) / SR;
  let step = freq / SR;
  const stepDelta = ((glide - 1) * freq) / (life * SR);
  let vibPhase = 0;
  const vibStep = vibHz / SR;
  const vibCycles = vibDepth / (2 * Math.PI);
  let env = 1;
  for (let i = 0; i < count; i += 1) {
    const index = start + i;
    if (index >= TOTAL) break;
    const vib = vibCycles ? vibCycles * sineCycle(vibPhase) : 0;
    let value = sineCycle(phase + vib);
    if (h2) value += h2 * sineCycle(2 * (phase + vib) + 0.6 / (2 * Math.PI));
    if (h3) value += h3 * sineCycle(3 * (phase + vib) + 1.2 / (2 * Math.PI));
    if (index >= 0) {
      const attackEnv = i < attackSamples ? i / attackSamples : 1;
      const releaseEnv = Math.min(1, (count - i) / releaseSamples);
      const sample = value * env * attackEnv * releaseEnv * amp;
      bus.left[index] += sample * gl;
      bus.right[index] += sample * gr;
    }
    phase += step;
    step += stepDelta;
    vibPhase += vibStep;
    env *= decayStep;
  }
}

/**
 * 鸟的颤音：一条连续的哨音，频率以 16~22Hz 来回摆（±11%），
 * 而不是「一叠 20ms 的短音」—— 后者听起来像鼓点或电钻。
 * 起音 60ms、收尾 60ms，两端都软，不会在耳朵里砸出一下「咚」。
 */
function addTrill(
  bus: Bus,
  at: number,
  freq: number,
  amp: number,
  life: number,
  decay: number,
  pan: number,
  rate: number,
): void {
  const start = Math.floor(at * SR);
  const count = Math.floor(life * SR);
  const [gl, gr] = panGains(pan);
  const attackSamples = Math.max(1, Math.floor(0.06 * SR));
  const releaseSamples = Math.max(1, Math.floor(0.06 * SR));
  const decayStep = Math.exp(-decay / SR);
  const depth = 0.09;
  let phase = freq * Math.max(0, start) / SR;
  let modPhase = 0;
  const modStep = rate / SR;
  let env = 1;
  for (let i = 0; i < count; i += 1) {
    const index = start + i;
    if (index >= TOTAL) break;
    if (index >= 0) {
      // 句尾略往下落，像鸟把音收回去
      const bend = 1 - 0.06 * (i / count);
      const instant = freq * bend * (1 + depth * sineCycle(modPhase));
      const value = sineCycle(phase) + 0.12 * sineCycle(2 * phase + 0.5 / (2 * Math.PI));
      const attackEnv = i < attackSamples ? i / attackSamples : 1;
      const releaseEnv = Math.min(1, (count - i) / releaseSamples);
      const sample = value * amp * attackEnv * env * releaseEnv;
      bus.left[index] += sample * gl;
      bus.right[index] += sample * gr;
      phase += instant / SR;
    } else {
      phase += freq / SR;
    }
    modPhase += modStep;
    env *= decayStep;
  }
}

/**
 * 蟋蟀 / 蝉一类「脉冲串」：载波被一个 sin⁴ 的脉冲包络切开，
 * 听起来是一声声摩擦，而不是一条 4kHz 的蜂鸣。
 */
function addPulseVoice(
  bus: Bus,
  at: number,
  duration: number,
  carrier: number,
  pulseHz: number,
  amp: number,
  pan: number,
): void {
  const start = Math.floor(at * SR);
  const count = Math.floor(duration * SR);
  const [gl, gr] = panGains(pan);
  const edge = 0.012;
  let carrierPhase = carrier * Math.max(0, start) / SR;
  const carrierStep = carrier / SR;
  let pulsePhase = 0;
  const pulseStep = pulseHz / SR;
  for (let i = 0; i < count; i += 1) {
    const index = start + i;
    if (index >= TOTAL) break;
    if (index >= 0) {
      const t = i / SR;
      const envelope = Math.min(1, t / edge) * Math.min(1, (duration - t) / edge);
      const half = 0.5 + 0.5 * sineCycle(pulsePhase);
      const pulse = half * half * half * half;
      const value = envelope * pulse * amp
        * (sineCycle(carrierPhase) + 0.18 * sineCycle(2 * carrierPhase + 0.4 / (2 * Math.PI)));
      bus.left[index] += value * gl;
      bus.right[index] += value * gr;
    }
    carrierPhase += carrierStep;
    pulsePhase += pulseStep;
  }
}

/**
 * 深夜窗外的车：低频胎噪（40~90Hz）由远及近、再走远，
 * 中频是车身擦过空气的闷响，高频只留一点轮胎压过路面的「沙」。
 * 声像从 -0.8 移到 +0.8 —— 听起来是横着过去，不是原地一起一伏。
 * 包络是偏前的高斯 + 两端软收，绝不用正弦，避免又变成「海浪」。
 */
function addCarPass(bus: Bus, seed: number, at: number, duration: number, amp: number): void {
  const rng = mulberry32(seed);
  const start = Math.floor(at * SR);
  const count = Math.floor(duration * SR);
  const lpLow = new OnePole(85);
  const lpBodyL = new OnePole(620);
  const hpBodyL = new OnePole(140);
  const lpBodyR = new OnePole(620);
  const hpBodyR = new OnePole(140);
  const lpTireL = new OnePole(2600);
  const hpTireL = new OnePole(700);
  const lpTireR = new OnePole(2600);
  const hpTireR = new OnePole(700);
  let brown = 0;
  for (let i = 0; i < count; i += 1) {
    const index = start + i;
    if (index >= TOTAL) break;
    const u = i / count;
    const env = Math.exp(-0.5 * ((u - 0.46) / 0.20) ** 2)
      * Math.min(1, u / 0.08)
      * Math.min(1, (1 - u) / 0.12);
    const pan = -0.8 + 1.6 * u;
    const [gl, gr] = panGains(pan);
    const wL = rng() * 2 - 1;
    const wR = rng() * 2 - 1;
    brown = (brown + 0.02 * wL) * 0.995;
    const low = lpLow.next(brown);
    const bodyL = lpBodyL.next(wL) - hpBodyL.next(wL);
    const bodyR = lpBodyR.next(wR) - hpBodyR.next(wR);
    const tireL = lpTireL.next(wL) - hpTireL.next(wL);
    const tireR = lpTireR.next(wR) - hpTireR.next(wR);
    if (index >= 0) {
      const carL = (low * 25.0 + bodyL * 5.0 + tireL * 3.5) * amp * env;
      const carR = (low * 25.0 + bodyR * 5.0 + tireR * 3.5) * amp * env;
      bus.left[index] += carL * gl;
      bus.right[index] += carR * gr;
    }
  }
}

/**
 * 夜雨 · 屋檐：
 * 主体是「屋顶的湿气」—— 260~3000Hz 的水膜噪声，下面垫 95Hz 的闷响；
 * 上面撒 1500 颗极短的雨点（每秒约 47 颗），再加 9 颗从瓦片滴到石阶的檐滴。
 * 雨点的包络短、频率高，叠出来是「密而软」的拍打感，不是持续的沙。
 */
function buildRain(seed: number): Bus {
  const bus = createBus();
  const rngBedL = mulberry32(seed);
  const rngBedR = mulberry32(seed + 0x51ed2701);
  const rngEvents = mulberry32(seed + 977);
  const pinkL = new PinkNoise();
  const pinkR = new PinkNoise();
  const bodyLpL = new OnePole(3000);
  const bodyLpR = new OnePole(3000);
  const subLpL = new OnePole(280);
  const subLpR = new OnePole(280);
  const lowLp = new OnePole(95);

  for (let chunk = 0; chunk < TOTAL; chunk += BLOCK) {
    const t = chunk / SR;
    // 8 秒一轮的雨势呼吸（32/4）：雨在密，不是在开合闸门
    const drift = 0.84 + 0.16 * sineCycle(t / 8 + 0.31);
    const end = Math.min(TOTAL, chunk + BLOCK);
    for (let i = chunk; i < end; i += 1) {
      const pL = pinkL.next(rngBedL() * 2 - 1);
      const pR = pinkR.next(rngBedR() * 2 - 1);
      const bodyL = bodyLpL.next(pL) - subLpL.next(pL);
      const bodyR = bodyLpR.next(pR) - subLpR.next(pR);
      // 低频的闷响左右共用：雨落在同一个屋檐上，低频不会两边不一样
      const rumble = lowLp.next(pL);
      bus.left[i] = bodyL * 1.75 * drift + rumble * 1.1 * (0.9 + 0.1 * drift);
      bus.right[i] = bodyR * 1.75 * drift + rumble * 1.1 * (0.9 + 0.1 * drift);
    }
  }

  // 密雨：1500 颗 / 32 秒；颗粒很短，频率在 600~7000Hz 之间随机，
  // 声像全撒开 —— 听感是「四周都在下」，不是一条居中的噪声。
  for (let d = 0; d < 1500; d += 1) {
    const at = rngEvents() * LOOP;
    const amp = 0.016 + rngEvents() * 0.040;
    const life = 0.018 + rngEvents() * 0.030;
    const decay = 90 + rngEvents() * 90;
    addGrain(
      bus,
      rngEvents,
      at,
      amp,
      life,
      0.0015,
      decay,
      600 + rngEvents() * 700,
      3200 + rngEvents() * 3800,
      rngEvents() * 2 - 1,
    );
  }

  // 檐滴：32 秒 9 颗，比雨点慢、比雨点清，带一点下行滑音
  for (let d = 0; d < 9; d += 1) {
    const at = (LOOP / 9) * d + 0.5 + rngEvents() * 1.4;
    addTone(bus, at, 760 + rngEvents() * 620, 0.035 + rngEvents() * 0.02, 0.55, 7 + rngEvents() * 4, rngEvents() * 1.6 - 0.8, {
      glide: 0.72 + rngEvents() * 0.1,
      h2: 0.16,
      attack: 0.004,
    });
  }

  return bus;
}

/**
 * 潮汐 · 退岸：
 * 16 秒一次的慢涨落（32 秒正好两轮），波谷只剩 60Hz 的深水涌动，
 * 波峰才把 1.2~6kHz 的泡沫推上来；浪头用「快涨慢退」的包络，
 * 不是对称的正弦，听起来才像海水拍岸又退回去。
 */
function buildOcean(seed: number): Bus {
  const bus = createBus();
  const rngL = mulberry32(seed);
  const rngR = mulberry32(seed + 0x2545f491);
  const pinkL = new PinkNoise();
  const pinkR = new PinkNoise();
  const bodyLpL = new OnePole(1000);
  const bodyLpR = new OnePole(1000);
  const bodySubL = new OnePole(140);
  const bodySubR = new OnePole(140);
  const deepLp = new OnePole(65);
  const foamLpL = new OnePole(6000);
  const foamHpL = new OnePole(1200);
  const foamLpR = new OnePole(6000);
  const foamHpR = new OnePole(1200);
  let brown = 0;

  for (let chunk = 0; chunk < TOTAL; chunk += BLOCK) {
    const t = chunk / SR;
    const swell = 0.5 - 0.5 * sineCycle(t / 16 + 0.25);
    // 浪头：1.2 秒推上来，之后 8 秒退下去（每个 16 秒周期重复）
    const u = t % 16;
    const wash = u < 1.2 ? u / 1.2 : Math.exp(-(u - 1.2) * 0.55);
    const crest = wash * wash;
    const end = Math.min(TOTAL, chunk + BLOCK);
    for (let i = chunk; i < end; i += 1) {
      const wL = rngL() * 2 - 1;
      const wR = rngR() * 2 - 1;
      brown = (brown + 0.012 * wL) * 0.996;
      const pL = pinkL.next(wL);
      const pR = pinkR.next(wR);
      const bodyL = bodyLpL.next(pL) - bodySubL.next(pL);
      const bodyR = bodyLpR.next(pR) - bodySubR.next(pR);
      const deep = deepLp.next(brown);
      const foamL = foamLpL.next(wL) - foamHpL.next(wL);
      const foamR = foamLpR.next(wR) - foamHpR.next(wR);
      const lowSwell = sineCycle(43 * t) * 0.018 * swell;
      bus.left[i] = deep * 2.4 * (0.16 + 0.84 * swell)
        + bodyL * 1.25 * (0.18 + 0.82 * wash)
        + foamL * 0.55 * crest
        + lowSwell;
      bus.right[i] = deep * 2.4 * (0.16 + 0.84 * swell)
        + bodyR * 1.25 * (0.18 + 0.82 * wash)
        + foamR * 0.55 * crest
        + lowSwell;
    }
  }

  // 退潮时石砾互相摩擦：50 颗压得很低的短颗粒，跟着浪头走
  const rngPebble = mulberry32(seed + 731);
  for (let p = 0; p < 50; p += 1) {
    const at = (p / 50) * LOOP + rngPebble() * 0.4;
    addGrain(bus, rngPebble, at, 0.02 + rngPebble() * 0.03, 0.05, 0.004, 45, 180, 900, rngPebble() * 2 - 1);
  }

  return bus;
}

/**
 * 林风 · 晚径：
 * 阵风不是正弦呼吸，而是 7 段高斯包络前后叠出来的「一阵一阵」；
 * 风弱时只留 80~700Hz 的低频空气，风强时才带起 2.5~7kHz 的叶摩擦，
 * 再叠两条 300 / 430Hz 的窄带哨音。这样不会一直「沙」。
 */
function buildWind(seed: number): Bus {
  const bus = createBus();
  const rngL = mulberry32(seed);
  const rngR = mulberry32(seed + 0x68e31da4);
  const pinkL = new PinkNoise();
  const pinkR = new PinkNoise();
  const lpWideL = new OnePole(800);
  const lpWideR = new OnePole(800);
  const lpNarrowL = new OnePole(95);
  const lpNarrowR = new OnePole(95);
  const lpRustleL = new OnePole(7000);
  const hpRustleL = new OnePole(2600);
  const lpRustleR = new OnePole(7000);
  const hpRustleR = new OnePole(2600);
  const lpLow = new OnePole(55);

  // 阵风包络：中心 / 宽度 / 强度，跨过 32 秒首尾（尾巴会折回开头）
  const gust = new Float64Array(TOTAL);
  gust.fill(0.035);
  const gusts: [number, number, number][] = [
    [2.1, 2.2, 0.62],
    [6.6, 3.0, 0.95],
    [11.5, 2.3, 0.66],
    [16.8, 3.5, 1.10],
    [22.1, 2.5, 0.78],
    [27.0, 3.0, 0.98],
    [31.3, 2.1, 0.64],
  ];
  for (const [center, width, strength] of gusts) {
    const from = Math.max(0, Math.floor((center - 3.2 * width) * SR));
    const to = Math.min(TOTAL, Math.ceil((center + 3.2 * width) * SR));
    for (let i = from; i < to; i += 1) {
      const t = i / SR;
      gust[i] += strength * Math.exp(-0.5 * ((t - center) / width) ** 2);
    }
  }

  // 哨音的相位要逐样本积分（频率在摆动），先建两条相位轨道
  let whistlePhaseA = 0;
  let whistlePhaseB = 0;
  let whistleModA = 0;
  let whistleModB = 0;

  for (let chunk = 0; chunk < TOTAL; chunk += BLOCK) {
    const g = gust[Math.min(TOTAL - 1, chunk)];
    const rustleGain = g * g * 0.45;
    const whistleGain = g * g * g * 0.06;
    const end = Math.min(TOTAL, chunk + BLOCK);
    for (let i = chunk; i < end; i += 1) {
      const wL = rngL() * 2 - 1;
      const wR = rngR() * 2 - 1;
      const pL = pinkL.next(wL);
      const pR = pinkR.next(wR);
      const airL = lpWideL.next(pL) - lpNarrowL.next(pL);
      const airR = lpWideR.next(pR) - lpNarrowR.next(pR);
      const rustleL = lpRustleL.next(wL) - hpRustleL.next(wL);
      const rustleR = lpRustleR.next(wR) - hpRustleR.next(wR);
      const low = lpLow.next(pL);

      const whistle = sineCycle(whistlePhaseA) + 0.55 * sineCycle(whistlePhaseB);
      whistlePhaseA += (302 + 14 * sineCycle(whistleModA)) / SR;
      whistlePhaseB += (431 + 11 * sineCycle(whistleModB)) / SR;
      whistleModA += 1 / 5.3333 / SR;
      whistleModB += 1 / 4 / SR;

      // 低频也随风走：风弱时只剩一线气，风强时才压出山谷的厚度
      const base = 0.02 + 0.98 * g;
      bus.left[i] = airL * 1.35 * base
        + rustleL * rustleGain
        + low * 0.55 * (0.2 + 0.8 * g)
        + whistle * whistleGain;
      bus.right[i] = airR * 1.35 * base
        + rustleR * rustleGain
        + low * 0.55 * (0.2 + 0.8 * g)
        + whistle * whistleGain;
    }
  }

  return bus;
}

/**
 * 溪涧 · 石上：
 * 350~4500Hz 的水面带叠 2.67 秒一股的推流，下面垫 80~350Hz 的石底；
 * 320 颗上滑的气泡是这条曲目的辨识点 —— 气泡密而短，水才是活的。
 */
function buildStream(seed: number): Bus {
  const bus = createBus();
  const rngL = mulberry32(seed);
  const rngR = mulberry32(seed + 0x1b873593);
  const rngEvents = mulberry32(seed + 1237);
  const pinkL = new PinkNoise();
  const pinkR = new PinkNoise();
  const lpHighL = new OnePole(4500);
  const lpHighR = new OnePole(4500);
  const lpMidL = new OnePole(350);
  const lpMidR = new OnePole(350);
  const lpLowL = new OnePole(350);
  const lpLowR = new OnePole(350);
  const lpDeep = new OnePole(80);

  for (let chunk = 0; chunk < TOTAL; chunk += BLOCK) {
    const t = chunk / SR;
    // 12 轮推流 + 4 轮水位：水在走，但不会起伏成潮汐
    const flow = 0.78 + 0.22 * sineCycle(t / 2.6667 + 0.6);
    const breath = 0.86 + 0.14 * sineCycle(t / 8 + 1.3);
    const end = Math.min(TOTAL, chunk + BLOCK);
    for (let i = chunk; i < end; i += 1) {
      const pL = pinkL.next(rngL() * 2 - 1);
      const pR = pinkR.next(rngR() * 2 - 1);
      const highL = lpHighL.next(pL) - lpMidL.next(pL);
      const highR = lpHighR.next(pR) - lpMidR.next(pR);
      // 石底低频左右共用一份（只推一次），不然两声道会被同一只滤波器揉成反相
      const deep = lpDeep.next(pL);
      const lowL = lpLowL.next(pL) - deep;
      const lowR = lpLowR.next(pR) - deep;
      bus.left[i] = highL * 1.15 * flow * breath + lowL * 0.95 * breath;
      bus.right[i] = highR * 1.15 * flow * breath + lowR * 0.95 * breath;
    }
  }

  // 气泡：320 颗，频率 500~1500Hz 上滑 1.5~2 倍，短促而圆
  for (let b = 0; b < 320; b += 1) {
    const at = rngEvents() * LOOP;
    const f0 = 480 + rngEvents() * 900;
    addTone(bus, at, f0, 0.028 + rngEvents() * 0.036, 0.045 + rngEvents() * 0.075, 45 + rngEvents() * 40, rngEvents() * 2 - 1, {
      glide: 1.5 + rngEvents() * 0.5,
      h2: 0.10,
      attack: 0.004,
    });
  }

  // 小股水撞在石面上：24 团更钝的噪声，给气泡留个底
  for (let g = 0; g < 24; g += 1) {
    const at = rngEvents() * LOOP;
    addGrain(bus, rngEvents, at, 0.055 + rngEvents() * 0.03, 0.18 + rngEvents() * 0.18, 0.02, 16, 180, 1400, rngEvents() * 2 - 1);
  }

  return bus;
}

/**
 * 晨林 · 鸟鸣：
 * 林子的底压得很低（只剩远处的树叶湿气），大部分时间是留白；
 * 十余声鸟叫分 4 个「物种」：上扬的长句、两声哨、连续颤音、远处的咕咕。
 * 关键是「不规则」：间隔按随机累加，不在 2 秒的格子上排队；每声都是
 * 30~60ms 的软起音，不是短促的敲击 —— 否则听起来就是鼓点。
 */
function buildBirds(seed: number): Bus {
  const bus = createBus();
  const rngL = mulberry32(seed);
  const rngR = mulberry32(seed + 0x9e3779b9);
  const rngCalls = mulberry32(seed + 1543);
  const pinkL = new PinkNoise();
  const pinkR = new PinkNoise();
  const lpBedL = new OnePole(520);
  const lpBedR = new OnePole(520);
  const lpRustleL = new OnePole(7000);
  const hpRustleL = new OnePole(2200);
  const lpRustleR = new OnePole(7000);
  const hpRustleR = new OnePole(2200);

  for (let chunk = 0; chunk < TOTAL; chunk += BLOCK) {
    const t = chunk / SR;
    const light = 0.5 - 0.5 * sineCycle(t / 8 + 0.44);
    const end = Math.min(TOTAL, chunk + BLOCK);
    for (let i = chunk; i < end; i += 1) {
      const wL = rngL() * 2 - 1;
      const wR = rngR() * 2 - 1;
      const bedL = lpBedL.next(pinkL.next(wL));
      const bedR = lpBedR.next(pinkR.next(wR));
      const rustleL = lpRustleL.next(wL) - hpRustleL.next(wL);
      const rustleR = lpRustleR.next(wR) - hpRustleR.next(wR);
      bus.left[i] = bedL * 0.10 + rustleL * 0.04 * light;
      bus.right[i] = bedR * 0.10 + rustleR * 0.04 * light;
    }
  }

  // 鸟叫不在固定的 2 秒格子上：从 0.6~1.8s 起，之后每次隔 1.3~3.9s 随机。
  // 听感是「几声、歇一会、又一声」，不是每两秒敲一下。
  let at = 0.6 + rngCalls() * 1.2;
  for (let c = 0; c < 14; c += 1) {
    if (at > LOOP - 0.5) break;
    const pan = rngCalls() * 2 - 1;
    const near = 0.55 + rngCalls() * 0.45;
    const species = Math.floor(rngCalls() * 4);
    if (species === 0) {
      // 上扬长句：3~5 个音，音与音之间留 0.18~0.25s、基本不重叠 ——
      // 两个同频段的音叠在一起会「打架」，听感像抖动 / 鼓点。
      const notes = 3 + Math.floor(rngCalls() * 3);
      const base = 2200 + rngCalls() * 700;
      for (let k = 0; k < notes; k += 1) {
        addTone(
          bus,
          at + k * (0.18 + rngCalls() * 0.07),
          base * (1 + k * (0.04 + rngCalls() * 0.03)),
          (0.18 + rngCalls() * 0.04) * near,
          0.16 + rngCalls() * 0.06,
          9 + rngCalls() * 5,
          pan,
          { glide: 1.08 + rngCalls() * 0.06, h2: 0.10, attack: 0.04 },
        );
      }
    } else if (species === 1) {
      // 两声哨：长音带一点很浅的颤，第二声低下去、收得慢
      const base = 2000 + rngCalls() * 500;
      addTone(bus, at, base, 0.20 * near, 0.38, 7, pan, {
        glide: 0.92, h2: 0.14, attack: 0.05, vibratoHz: 4.5, vibratoDepth: 0.35,
      });
      addTone(bus, at + 0.42, base * 0.93, 0.17 * near, 0.32, 8, pan, {
        glide: 0.9, h2: 0.12, attack: 0.05, vibratoHz: 3.8, vibratoDepth: 0.28,
      });
    } else if (species === 2) {
      // 连续颤音：一条 FM 哨音，14~20Hz 快速摆动；不是 12 个 20ms 短音
      addTrill(bus, at, 3600 + rngCalls() * 600, 0.18 * near, 0.5 + rngCalls() * 0.2, 5 + rngCalls() * 3, pan, 14 + rngCalls() * 6);
    } else {
      // 远处咕咕：两声低频长音，起音 60ms，带很轻的颤
      const base = 680 + rngCalls() * 160;
      addTone(bus, at, base, 0.17 * near, 0.40, 5, pan, {
        glide: 0.96, h2: 0.12, attack: 0.06, vibratoHz: 4.2, vibratoDepth: 0.30,
      });
      addTone(bus, at + 0.55, base * 0.96, 0.15 * near, 0.36, 6, pan, {
        glide: 0.94, h2: 0.10, attack: 0.06, vibratoHz: 3.6, vibratoDepth: 0.24,
      });
    }
    at += 1.3 + rngCalls() * 2.6;
  }

  return bus;
}

/**
 * 篝火 · 木屋（助眠场景版）：
 * 深夜森林里的小木屋，壁炉在中前方，窗外有风和远处的虫鸣。
 * 声音层次：稳定的软噼啪 / 260Hz 以下的木柴呼呼 / 偶尔的热胀咔嗒 /
 * 壁炉的暖混响 / 两侧窗外的树叶沙沙 / 极轻的远处虫鸣 / 4 声木屋轻响。
 * 这一版刻意压掉爆发：没有大爆响、没有连响簇、没有高频嘶声，
 * 峰值上限收到 0.62，动态范围小，适合整夜循环。
 */
function buildCampfire(seed: number): Bus {
  const bus = createBus();
  const rngL = mulberry32(seed);
  const rngR = mulberry32(seed + 0x85ebca6b);
  const rngEvents = mulberry32(seed + 1861);
  const pinkL = new PinkNoise();
  const pinkR = new PinkNoise();
  // 火：低频呼呼 + 中频木柴体 + 一点点很克制的高频热气
  const lpFire = new OnePole(260);
  const lpBodyL = new OnePole(900);
  const hpBodyL = new OnePole(180);
  const lpBodyR = new OnePole(900);
  const hpBodyR = new OnePole(180);
  const lpHissL = new OnePole(4800);
  const hpHissL = new OnePole(2500);
  const lpHissR = new OnePole(4800);
  const hpHissR = new OnePole(2500);
  // 窗外：树叶摩擦收在 700~2800Hz，只留一层很薄的沙沙，不做宽带嘶声
  const lpWindL = new OnePole(2800);
  const hpWindL = new OnePole(700);
  const lpWindR = new OnePole(2800);
  const hpWindR = new OnePole(700);
  const lpWindLowL = new OnePole(500);
  const hpWindLowL = new OnePole(180);
  const lpWindLowR = new OnePole(500);
  const hpWindLowR = new OnePole(180);
  let brown = 0;

  for (let chunk = 0; chunk < TOTAL; chunk += BLOCK) {
    const t = chunk / SR;
    // 火苗：只做 ±5% 的慢呼吸，不做大起大落
    const glow = 0.96
      + 0.03 * sineCycle(t / 5.3333 + 0.3)
      + 0.02 * sineCycle(t / 2.9091 + 0.7);
    // 窗外风：10.7 秒与 5.3 秒两条很浅的起伏，像风一阵阵掠过窗棂
    const wind = 0.55
      + 0.25 * sineCycle(t / 10.6667 + 0.2)
      + 0.12 * sineCycle(t / 5.3333 + 1.1);
    const end = Math.min(TOTAL, chunk + BLOCK);
    for (let i = chunk; i < end; i += 1) {
      const wL = rngL() * 2 - 1;
      const wR = rngR() * 2 - 1;
      brown = (brown + 0.016 * wL) * 0.995;
      const pL = pinkL.next(wL);
      const pR = pinkR.next(wR);
      const fireLow = lpFire.next(brown);
      const fireBodyL = lpBodyL.next(pL) - hpBodyL.next(pL);
      const fireBodyR = lpBodyR.next(pR) - hpBodyR.next(pR);
      const fireHissL = lpHissL.next(wL) - hpHissL.next(wL);
      const fireHissR = lpHissR.next(wR) - hpHissR.next(wR);
      const windL = lpWindL.next(wL) - hpWindL.next(wL);
      const windR = lpWindR.next(wR) - hpWindR.next(wR);
      const windLowL = lpWindLowL.next(pL) - hpWindLowL.next(pL);
      const windLowR = lpWindLowR.next(pR) - hpWindLowR.next(pR);
      bus.left[i] = fireLow * 0.55 * glow
        + fireBodyL * 0.30 * glow
        + fireHissL * 0.07
        + windL * 0.08 * wind
        + windLowL * 0.04 * wind;
      bus.right[i] = fireLow * 0.55 * glow
        + fireBodyR * 0.30 * glow
        + fireHissR * 0.07
        + windR * 0.08 * wind
        + windLowR * 0.04 * wind;
    }
  }

  // 稳定的软噼啪：560 颗，起音 2ms、带通 500~2200Hz，听感是「噼啪」不是「爆」
  for (let p = 0; p < 560; p += 1) {
    const at = rngEvents() * LOOP;
    addGrain(bus, rngEvents, at, 0.012 + rngEvents() * 0.018, 0.006 + rngEvents() * 0.008, 0.002, 150 + rngEvents() * 80, 500 + rngEvents() * 400, 1600 + rngEvents() * 600, rngEvents() * 2 - 1);
  }

  // 40 颗稍清楚一点的噼啪：只提一点音量，不做密集连响
  for (let p = 0; p < 40; p += 1) {
    const at = rngEvents() * LOOP;
    addGrain(bus, rngEvents, at, 0.030 + rngEvents() * 0.015, 0.005 + rngEvents() * 0.006, 0.0015, 180, 400 + rngEvents() * 300, 1200 + rngEvents() * 400, rngEvents() * 2 - 1);
  }

  // 木柴热胀的「咔嗒」：10 声，低频带、很短、很轻
  for (let p = 0; p < 10; p += 1) {
    const at = rngEvents() * LOOP;
    addGrain(bus, rngEvents, at, 0.025 + rngEvents() * 0.012, 0.012 + rngEvents() * 0.008, 0.002, 70, 250 + rngEvents() * 150, 700 + rngEvents() * 300, rngEvents() * 2 - 1);
  }

  // 木屋结构偶尔的轻响：4 声，低而钝，像梁木在夜里收缩了一下；时间刻意不规则
  const creakTimes = [2.6, 9.4, 21.7, 27.9];
  for (let p = 0; p < creakTimes.length; p += 1) {
    const at = creakTimes[p]! + rngEvents() * 1.2;
    addGrain(bus, rngEvents, at, 0.020, 0.35 + rngEvents() * 0.15, 0.04, 9, 120, 320, rngEvents() * 0.8 - 0.4);
  }

  // 极远处的虫鸣：5 声，极低音量，只放在两侧，不抢篝火
  const cricketTimes = [5.5, 12.0, 18.5, 25.0, 30.0];
  for (let c = 0; c < cricketTimes.length; c += 1) {
    const pan = c % 2 === 0 ? -0.8 : 0.8;
    addPulseVoice(bus, cricketTimes[c]!, 0.10, 3400 + rngEvents() * 200, 38, 0.035, pan);
  }

  return bus;
}

/**
 * 虫鸣 · 夏夜：
 * 夜气的底压到 320Hz 以下；三只蟋蟀各有各的节奏（3 声一组的短 chirp、
 * 半秒的长颤音、远处的稀疏轻响），全靠脉冲串发声，不是 4kHz 的持续蜂鸣。
 */
function buildCrickets(seed: number): Bus {
  const bus = createBus();
  const rngL = mulberry32(seed);
  const rngR = mulberry32(seed + 0xc2b2ae35);
  const pinkL = new PinkNoise();
  const pinkR = new PinkNoise();
  const lpAirL = new OnePole(320);
  const lpAirR = new OnePole(320);
  const lpHighL = new OnePole(9000);
  const hpHighL = new OnePole(4200);
  const lpHighR = new OnePole(9000);
  const hpHighR = new OnePole(4200);

  for (let i = 0; i < TOTAL; i += 1) {
    const wL = rngL() * 2 - 1;
    const wR = rngR() * 2 - 1;
    const airL = lpAirL.next(pinkL.next(wL));
    const airR = lpAirR.next(pinkR.next(wR));
    const highL = lpHighL.next(wL) - hpHighL.next(wL);
    const highR = lpHighR.next(wR) - hpHighR.next(wR);
    bus.left[i] = airL * 0.12 + highL * 0.08;
    bus.right[i] = airR * 0.12 + highR * 0.08;
  }

  // 蟋蟀 A：1.6 秒一轮（32/20），每轮 3 声短 chirp
  for (let k = 0; k < 20; k += 1) {
    const at = k * 1.6 + 0.35;
    const pan = -0.55 + (k % 3) * 0.12;
    addPulseVoice(bus, at, 0.085, 4350, 46, 0.55, pan);
  }

  // 蟋蟀 B：2.46 秒一轮（32/13），0.5 秒的长颤音
  for (let k = 0; k < 13; k += 1) {
    const at = k * 2.4615 + 0.9;
    const pan = 0.62 - (k % 2) * 0.08;
    addPulseVoice(bus, at, 0.5, 3880, 31, 0.30, pan);
  }

  // 蟋蟀 C：远处的 2.9kHz，4 秒一次（32/8），很轻
  for (let k = 0; k < 8; k += 1) {
    const at = k * 4 + 2.2;
    addPulseVoice(bus, at, 0.14, 2980, 24, 0.16, 0.15 + (k % 2) * 0.12);
  }

  return bus;
}

/**
 * 深夜白噪：
 * 「白噪」做成粉噪（1/f），再压掉 30Hz 以下和 5.2kHz 以上的边缘，
 * 只剩一层很稳、很软的底噪 —— 助眠要的是「盖住环境」，不是一条刺耳的沙。
 * 窗外偶尔过一辆车：低频胎噪从远到近再走远，立体声横着移过去，
 * 三条随机间隔（约 9~11 秒）不一刀切，才像真实的夜街。
 */
function buildNoise(seed: number): Bus {
  const bus = createBus();
  const rngL = mulberry32(seed);
  const rngR = mulberry32(seed + 0x27d4eb2f);
  const pinkL = new PinkNoise();
  const pinkR = new PinkNoise();
  const lpTopL = new OnePole(5200);
  const lpTopR = new OnePole(5200);
  const lpBottom = new OnePole(28);
  const lpBrown = new OnePole(70);
  let brown = 0;

  for (let chunk = 0; chunk < TOTAL; chunk += BLOCK) {
    const t = chunk / SR;
    // 32 秒一整轮的极轻呼吸：是房间在变，不是音量在抖
    const breath = 0.91 + 0.09 * sineCycle(t / 32 + 0.37);
    const end = Math.min(TOTAL, chunk + BLOCK);
    for (let i = chunk; i < end; i += 1) {
      const wL = rngL() * 2 - 1;
      const wR = rngR() * 2 - 1;
      brown = (brown + 0.02 * wL) * 0.995;
      const pL = pinkL.next(wL);
      const pR = pinkR.next(wR);
      const topL = lpTopL.next(pL);
      const topR = lpTopR.next(pR);
      const bottom = lpBottom.next(pL);
      const brownSmooth = lpBrown.next(brown);
      bus.left[i] = (topL - bottom * 0.9 + brownSmooth * 0.35) * 1.15 * breath;
      bus.right[i] = (topR - bottom * 0.9 + brownSmooth * 0.35) * 1.15 * breath;
    }
  }

  // 三辆车：4~6.5s 第一辆，之后每辆隔 9~11.5s；都在 32 秒内收干净
  const carRng = mulberry32(seed + 3391);
  let carAt = 4 + carRng() * 2.5;
  for (let c = 0; c < 3; c += 1) {
    addCarPass(bus, seed + 3391 + c * 131, carAt, 3.2 + carRng() * 0.8, 0.45 + carRng() * 0.08);
    carAt += 9 + carRng() * 2.5;
  }

  return bus;
}

/**
 * 飞瀑 · 白噪：
 * 和深夜白噪同源，但更宽、更亮：250~7000Hz 的水体 + 120Hz 的落差，
 * 再撒 2400 颗极短的水花。8 秒一轮的推水（32/4），
 * 比白噪多一层「水量」，但同样不刺耳。
 */
function buildWaterfall(seed: number): Bus {
  const bus = createBus();
  const rngL = mulberry32(seed);
  const rngR = mulberry32(seed + 0x165667b1);
  const rngEvents = mulberry32(seed + 2143);
  const pinkL = new PinkNoise();
  const pinkR = new PinkNoise();
  const lpBrightL = new OnePole(7000);
  const hpBrightL = new OnePole(240);
  const lpBrightR = new OnePole(7000);
  const hpBrightR = new OnePole(240);
  const lpBodyL = new OnePole(240);
  const lpBodyR = new OnePole(240);
  const lpDeep = new OnePole(80);
  let brown = 0;

  for (let chunk = 0; chunk < TOTAL; chunk += BLOCK) {
    const t = chunk / SR;
    const swell = 0.86 + 0.14 * sineCycle(t / 8 + 0.05);
    const end = Math.min(TOTAL, chunk + BLOCK);
    for (let i = chunk; i < end; i += 1) {
      const wL = rngL() * 2 - 1;
      const wR = rngR() * 2 - 1;
      brown = (brown + 0.022 * wL) * 0.995;
      const pL = pinkL.next(wL);
      const pR = pinkR.next(wR);
      const brightL = lpBrightL.next(pL) - hpBrightL.next(pL);
      const brightR = lpBrightR.next(pR) - hpBrightR.next(pR);
      const bodyL = lpBodyL.next(pL);
      const bodyR = lpBodyR.next(pR);
      const deep = lpDeep.next(brown);
      bus.left[i] = brightL * 2.4 * swell + bodyL * 1.0 + deep * 1.5;
      bus.right[i] = brightR * 2.4 * swell + bodyR * 1.0 + deep * 1.5;
    }
  }

  // 水花：2400 颗极短的高频颗粒，叠在宽带上，让瀑布有「颗粒」而不是一条沙
  for (let g = 0; g < 2400; g += 1) {
    const at = rngEvents() * LOOP;
    addGrain(bus, rngEvents, at, 0.012 + rngEvents() * 0.022, 0.010 + rngEvents() * 0.014, 0.0015, 260 + rngEvents() * 160, 2400, 9000, rngEvents() * 2 - 1);
  }

  return bus;
}

/** 把一条单声道垫子摆到左右：右声道错开 3.5ms，混一点点——有宽度，不成回声。 */
class Widener {
  private readonly buffer: Float64Array;
  private index = 0;

  constructor(size: number) {
    this.buffer = new Float64Array(size);
  }

  next(mono: number): number {
    const delayed = this.buffer[this.index];
    this.buffer[this.index] = mono;
    this.index = (this.index + 1) % this.buffer.length;
    return mono * 0.94 + delayed * 0.14;
  }
}

/**
 * 月光摇篮：
 * 四段和弦（每段 8 秒）用「带三次泛音的软垫」而不是三枚纯正弦 —— 有厚度，
 * 不嗡；16 枚琶音每 2 秒一枚，音色像手指轻点琴键。混响 0.3，房间是暖的。
 */
function buildLullaby(seed: number): Bus {
  const bus = createBus();
  const rng = mulberry32(seed + 2269);
  const chords: number[][] = [
    [220, 261.63, 329.63],
    [174.61, 220, 261.63],
    [196, 246.94, 293.66],
    [130.81, 196, 246.94],
  ];
  const segment = 8;
  const phase = [0, 0, 0];
  const widener = new Widener(Math.floor(0.0035 * SR));
  // 一点极轻的「房间空气」：纯和弦容易闷成一块，留一条窄窄的高频底
  const rngAir = mulberry32(seed + 313);
  const airPink = new PinkNoise();
  const airTop = new OnePole(4000);
  const airBottom = new OnePole(1200);

  for (let chunk = 0; chunk < TOTAL; chunk += BLOCK) {
    const breath = 0.86 + 0.14 * sineCycle(chunk / SR / 8 + 0.08);
    const end = Math.min(TOTAL, chunk + BLOCK);
    for (let i = chunk; i < end; i += 1) {
      const t = i / SR;
      const which = Math.floor(t / segment) % chords.length;
      const inSegment = t % segment;
      const fade = Math.min(1, inSegment / 0.7) * Math.min(1, (segment - inSegment) / 0.9);
      const chord = chords[which];
      let voice = 0;
      for (let n = 0; n < chord.length; n += 1) {
        phase[n] += chord[n] / SR;
        const gain = 0.062 - n * 0.008;
        voice += (sineCycle(phase[n])
          + 0.40 * sineCycle(2 * phase[n] + 0.4 / (2 * Math.PI))
          + 0.18 * sineCycle(3 * phase[n] + 0.9 / (2 * Math.PI))) * gain;
      }
      const white = rngAir() * 2 - 1;
      const pinkAir = airPink.next(white);
      const air = (airTop.next(pinkAir) - airBottom.next(pinkAir)) * 0.08;
      const pad = (voice + 0.010 * sineCycle(t * 110) + air) * fade * breath;
      bus.left[i] = pad;
      bus.right[i] = widener.next(pad);
    }
  }

  // 琶音：一段很慢的摇篮旋律（16 枚 / 32 秒），每枚都带二次泛音
  const melody = [523.25, 659.25, 783.99, 659.25, 440, 523.25, 659.25, 523.25,
    349.23, 440, 523.25, 440, 392, 493.88, 587.33, 493.88];
  for (let k = 0; k < melody.length; k += 1) {
    const pan = ((k % 3) - 1) * 0.45;
    addTone(bus, k * 2 + 0.35 + rng() * 0.12, melody[k], 0.040, 2.6, 1.9, pan, {
      h2: 0.20,
      h3: 0.06,
      attack: 0.012,
    });
  }

  return bus;
}

/**
 * 星子入梦：
 * 音乐盒的音色靠「基音 + 二次 + 三次 + 非整数泛音」撑起来，衰减比摇篮快；
 * 每 2 秒一枚，先有一声很小的机括「嗒」，再落音。底下只留一层极轻的暖垫。
 */
function buildMusicbox(seed: number): Bus {
  const bus = createBus();
  const rng = mulberry32(seed + 2411);
  const notes = [783.99, 987.77, 1174.66, 1318.51, 1046.5, 880];
  const widener = new Widener(Math.floor(0.0035 * SR));

  for (let i = 0; i < TOTAL; i += 1) {
    const t = i / SR;
    // 暖垫用 293.66 / 392（D4/G4）：比 146Hz 更轻，不会把整段压成低鸣
    const pad = 0.007 * sineCycle(t * 293.66) + 0.004 * sineCycle(t * 392 + 0.2);
    bus.left[i] = pad;
    bus.right[i] = widener.next(pad);
  }

  for (let k = 0; k < 16; k += 1) {
    const at = k * 2 + 0.28 + rng() * 0.12;
    const note = notes[(k * 3) % notes.length];
    // 机括：一声 6ms 的金属轻响，落在音头前 40ms
    addGrain(bus, rng, at - 0.04, 0.03, 0.006, 0.001, 380, 2200, 7000, (k % 2) * 0.4 - 0.2);
    addTone(bus, at, note, 0.125, 2.4, 3.1, ((k * 5) % 7) / 3.5 - 1, {
      h2: 0.38,
      h3: 0.15,
      attack: 0.006,
    });
    // 非整数泛音（2.76 倍）只给一点，像簧片的「星芒」
    addTone(bus, at, note * 2.76, 0.024, 1.4, 6.5, ((k * 3) % 5) / 2.5 - 1, { attack: 0.004 });
  }

  return bus;
}

/**
 * 夜曲 · 低回：
 * Dm → Bb → F → C，每段 8 秒，四段低音垫叠到四次泛音，根音再低一个八度；
 * 10 枚慢句在 3.2 秒的间隔上，衰减长、声像轻移。整条几乎没有 1.2kHz 以上。
 */
function buildNocturne(seed: number): Bus {
  const bus = createBus();
  const rng = mulberry32(seed + 2557);
  const chords: number[][] = [
    [146.83, 174.61, 220],
    [116.54, 146.83, 174.61],
    [174.61, 220, 261.63],
    [130.81, 164.81, 196],
  ];
  const segment = 8;
  const phase = [0, 0, 0];
  const widener = new Widener(Math.floor(0.0035 * SR));

  for (let chunk = 0; chunk < TOTAL; chunk += BLOCK) {
    const end = Math.min(TOTAL, chunk + BLOCK);
    for (let i = chunk; i < end; i += 1) {
      const t = i / SR;
      const which = Math.floor(t / segment) % chords.length;
      const inSegment = t % segment;
      const fade = Math.min(1, inSegment / 0.9) * Math.min(1, (segment - inSegment) / 1.0);
      const chord = chords[which];
      let voice = 0;
      for (let n = 0; n < chord.length; n += 1) {
        phase[n] += chord[n] / SR;
        const gain = 0.055 - n * 0.010;
        voice += (sineCycle(phase[n])
          + 0.26 * sineCycle(2 * phase[n] + 0.35 / (2 * Math.PI))
          + 0.13 * sineCycle(3 * phase[n] + 0.85 / (2 * Math.PI))
          + 0.06 * sineCycle(4 * phase[n] + 1.3 / (2 * Math.PI))) * gain;
      }
      const sub = sineCycle(t * (chord[0] / 2)) * 0.030;
      const pad = (voice + sub) * fade;
      bus.left[i] = pad;
      bus.right[i] = widener.next(pad);
    }
  }

  const melody = [196, 233.08, 261.63, 220, 174.61, 146.83, 261.63, 233.08, 196, 164.81];
  for (let k = 0; k < melody.length; k += 1) {
    const pan = ((k % 4) - 1.5) * 0.3;
    addTone(bus, k * 3.2 + 0.5 + rng() * 0.3, melody[k], 0.034, 3.4, 0.95, pan, {
      h2: 0.18,
      h3: 0.06,
      attack: 0.03,
    });
  }

  return bus;
}

/** 一颗延迟线梳状滤波器：混响的骨架（带一阶阻尼）。 */
class Comb {
  private readonly buffer: Float64Array;
  private index = 0;
  private damped = 0;
  private readonly feedback: number;
  private readonly damping: number;

  constructor(size: number, feedback: number, damping: number) {
    this.buffer = new Float64Array(size);
    this.feedback = feedback;
    this.damping = damping;
  }

  process(input: number): number {
    const output = this.buffer[this.index];
    this.damped = output * (1 - this.damping) + this.damped * this.damping;
    this.buffer[this.index] = input + this.damped * this.feedback;
    this.index = (this.index + 1) % this.buffer.length;
    return output;
  }
}

/** 全通滤波器：把梳状的染色抹匀，混响才不像「回声」。 */
class Allpass {
  private readonly buffer: Float64Array;
  private index = 0;
  private readonly feedback: number;

  constructor(size: number, feedback = 0.5) {
    this.buffer = new Float64Array(size);
    this.feedback = feedback;
  }

  process(input: number): number {
    const buffered = this.buffer[this.index];
    const output = -input + buffered;
    this.buffer[this.index] = input + buffered * this.feedback;
    this.index = (this.index + 1) % this.buffer.length;
    return output;
  }
}

/**
 * 短混响：4 条梳状 + 2 条全通，左右两套延迟错开 —— 声场宽度靠它，
 * 混响量按曲目给（雨小、鸟鸣大、音乐盒中等）。
 */
function applyReverb(bus: Bus, amount: number): void {
  if (amount <= 0) return;
  const scale = SR / 44100;
  const combL = [
    new Comb(Math.floor(1116 * scale), 0.68, 0.34),
    new Comb(Math.floor(1188 * scale), 0.66, 0.32),
    new Comb(Math.floor(1275 * scale), 0.64, 0.30),
    new Comb(Math.floor(1356 * scale), 0.62, 0.28),
  ];
  const combR = [
    new Comb(Math.floor(1139 * scale), 0.68, 0.34),
    new Comb(Math.floor(1211 * scale), 0.66, 0.32),
    new Comb(Math.floor(1298 * scale), 0.64, 0.30),
    new Comb(Math.floor(1381 * scale), 0.62, 0.28),
  ];
  const apL1 = new Allpass(Math.floor(225 * scale));
  const apL2 = new Allpass(Math.floor(556 * scale));
  const apR1 = new Allpass(Math.floor(248 * scale));
  const apR2 = new Allpass(Math.floor(579 * scale));

  for (let i = 0; i < TOTAL; i += 1) {
    const inL = bus.left[i];
    const inR = bus.right[i];
    let wetL = 0;
    let wetR = 0;
    for (let c = 0; c < 4; c += 1) {
      wetL += combL[c].process(inL);
      wetR += combR[c].process(inR);
    }
    wetL *= 0.25;
    wetR *= 0.25;
    wetL = apL2.process(apL1.process(wetL));
    wetR = apR2.process(apR1.process(wetR));
    bus.left[i] = inL + wetL * amount;
    bus.right[i] = inR + wetR * amount;
  }
}

/** 每条曲目的混响量：从「贴耳的屋檐」到「树林深处」的层次。 */
const REVERB_AMOUNT: Record<SleepRecipe, number> = {
  rain: 0.18,
  ocean: 0.12,
  wind: 0.15,
  stream: 0.20,
  birds: 0.20,
  campfire: 0.18,
  crickets: 0.24,
  lullaby: 0.30,
  musicbox: 0.28,
  noise: 0.10,
  waterfall: 0.16,
  nocturne: 0.26,
};

/**
 * 归一化：按 RMS 定响度，同时设峰值上限。
 *
 * 只按峰值归一化时，稀疏的雨滴 / 鸟叫会把整段底噪一起拉响 —— 听感就是
 * 「沙沙声很大」。这里每条曲目都有自己的睡眠响度目标（ambient 垫在
 * 环境里，不能抢过正常听歌的响度），gain 再收一道 maxGain 上限。
 */
function normalize(bus: Bus, recipe: SleepRecipe): void {
  let peak = 0;
  let sumSq = 0;
  for (let i = 0; i < FRAMES; i += 1) {
    const l = bus.left[i];
    const r = bus.right[i];
    const abs = Math.max(Math.abs(l), Math.abs(r));
    if (abs > peak) peak = abs;
    sumSq += l * l + r * r;
  }
  const rms = Math.sqrt(sumSq / (FRAMES * 2));

  let rmsTarget: number;
  let peakLimit: number;
  let maxGain: number;
  switch (recipe) {
    case 'rain':
      rmsTarget = 0.075;
      peakLimit = 0.72;
      maxGain = 1.8;
      break;
    case 'ocean':
      rmsTarget = 0.070;
      peakLimit = 0.70;
      maxGain = 1.8;
      break;
    case 'wind':
      rmsTarget = 0.060;
      peakLimit = 0.70;
      maxGain = 1.9;
      break;
    case 'stream':
      rmsTarget = 0.080;
      peakLimit = 0.72;
      maxGain = 1.7;
      break;
    case 'birds':
      rmsTarget = 0.050;
      peakLimit = 0.72;
      maxGain = 2.1;
      break;
    case 'campfire':
      rmsTarget = 0.060;
      peakLimit = 0.62;
      maxGain = 1.8;
      break;
    case 'crickets':
      rmsTarget = 0.045;
      peakLimit = 0.68;
      maxGain = 2.2;
      break;
    case 'noise':
      rmsTarget = 0.095;
      peakLimit = 0.75;
      maxGain = 1.4;
      break;
    case 'waterfall':
      rmsTarget = 0.095;
      peakLimit = 0.75;
      maxGain = 1.4;
      break;
    case 'lullaby':
      rmsTarget = 0.052;
      peakLimit = 0.76;
      maxGain = 1.6;
      break;
    case 'musicbox':
      rmsTarget = 0.050;
      peakLimit = 0.76;
      maxGain = 2.0;
      break;
    case 'nocturne':
      rmsTarget = 0.060;
      peakLimit = 0.72;
      maxGain = 1.5;
      break;
    default:
      rmsTarget = 0.06;
      peakLimit = 0.72;
      maxGain = 1.8;
      break;
  }

  let gain = peak > 0 ? peakLimit / peak : 1;
  if (rms > 0) {
    gain = Math.min(gain, rmsTarget / rms);
  }
  gain = Math.min(gain, maxGain);
  for (let i = 0; i < FRAMES; i += 1) {
    bus.left[i] = Math.max(-1, Math.min(1, bus.left[i] * gain));
    bus.right[i] = Math.max(-1, Math.min(1, bus.right[i] * gain));
  }
}

function buildBus(recipe: SleepRecipe, seed: number): Bus {
  const rngSeed = Math.floor(seed * 1_000_000) + 17;
  switch (recipe) {
    case 'rain':
      return buildRain(rngSeed);
    case 'ocean':
      return buildOcean(rngSeed);
    case 'wind':
      return buildWind(rngSeed);
    case 'lullaby':
      return buildLullaby(rngSeed);
    case 'musicbox':
      return buildMusicbox(rngSeed);
    case 'stream':
      return buildStream(rngSeed);
    case 'birds':
      return buildBirds(rngSeed);
    case 'campfire':
      return buildCampfire(rngSeed);
    case 'crickets':
      return buildCrickets(rngSeed);
    case 'nocturne':
      return buildNocturne(rngSeed);
    case 'waterfall':
      return buildWaterfall(rngSeed);
    case 'noise':
    default:
      return buildNoise(rngSeed);
  }
}

/** 浮点立体声样本 → 16bit WAV 字节（PCM，44 字节头）。 */
function encodeWav(bus: Bus): Uint8Array<ArrayBuffer> {
  const bytes = 44 + FRAMES * 4;
  const buffer = new Uint8Array(bytes);
  const view = new DataView(buffer.buffer);
  const writeString = (offset: number, text: string) => {
    for (let i = 0; i < text.length; i += 1) {
      view.setUint8(offset + i, text.charCodeAt(i));
    }
  };

  writeString(0, 'RIFF');
  view.setUint32(4, bytes - 8, true);
  writeString(8, 'WAVE');
  writeString(12, 'fmt ');
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, 2, true);
  view.setUint32(24, SR, true);
  view.setUint32(28, SR * 4, true);
  view.setUint16(32, 4, true);
  view.setUint16(34, 16, true);
  writeString(36, 'data');
  view.setUint32(40, FRAMES * 4, true);

  let offset = 44;
  for (let i = 0; i < FRAMES; i += 1) {
    const left = Math.max(-1, Math.min(1, bus.left[i]));
    const right = Math.max(-1, Math.min(1, bus.right[i]));
    view.setInt16(offset, left < 0 ? left * 0x8000 : left * 0x7fff, true);
    view.setInt16(offset + 2, right < 0 ? right * 0x8000 : right * 0x7fff, true);
    offset += 4;
  }
  return buffer;
}

function buildSamples(recipe: SleepRecipe, seed: number): Bus {
  const bus = buildBus(recipe, seed);
  applyReverb(bus, REVERB_AMOUNT[recipe]);
  // 尾巴线性折回开头：out[i] 与 out[FRAMES + i] 是同一时刻的连续样本，
  // 折叠后最后一个样本（FRAMES-1）与第一个样本接得上，循环无「咔哒」。
  for (let i = 0; i < TAIL; i += 1) {
    const w = i / TAIL;
    bus.left[i] = bus.left[i] * w + bus.left[FRAMES + i] * (1 - w);
    bus.right[i] = bus.right[i] * w + bus.right[FRAMES + i] * (1 - w);
  }
  normalize(bus, recipe);
  return bus;
}

/**
 * 生成一首曲目的 WAV 字节。
 * 对外暴露是为了让离线脚本能核对频谱 / 动态（页面播放走 `sleepAudioUrl`）。
 */
export function sleepWavBytes(recipe: SleepRecipe, seed: number): Uint8Array<ArrayBuffer> {
  return encodeWav(buildSamples(recipe, seed));
}

/** 已生成曲目的 Blob URL 缓存：同一首第二次点开是瞬时的。 */
const urlCache = new Map<string, string>();

/** 取一条曲目的可播放 URL（首次调用会做一次生成）。 */
export function sleepAudioUrl(id: string, recipe: SleepRecipe, seed: number): string {
  const cached = urlCache.get(id);
  if (cached) return cached;
  const url = URL.createObjectURL(new Blob([sleepWavBytes(recipe, seed)], { type: 'audio/wav' }));
  urlCache.set(id, url);
  return url;
}
