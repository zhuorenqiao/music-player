// lib/sleep/sleep_audio.dart
//
// 助眠声景的程序化生成 + 本地缓存 + media_kit 播放内核（Flutter 端）。
//
// 每条曲目都是 32 秒、32000Hz、立体声 16bit 的 WAV，用一条短循环换来：
//   · 不依赖网络 / 版权音频，离线也能播；
//   · 包体不增加一个字节；
//   · 与 React 端同一套配方（`src/lib/sleep-audio.ts`），听感对齐。
//
// 这一版不再用「一条低通噪声换几个截止频率」：
//   · 噪声先做粉噪（1/f）整形，再按低频厚度 / 中频水体 / 高频细节分层，
//     每层都有自己的动态包络 —— 不会整段只剩一层「沙」；
//   · 每条曲目都有自己的标志事件（雨点、浪涌、阵风、气泡、鸟鸣、噼啪、
//     蟋蟀脉冲、水花），事件带随机相位和声像，听感不再雷同；
//   · 左右声道各自取噪声（低频共用，避免空心），末尾过一遍短混响，
//     声场有宽度、有空间；
//   · 所有调制周期取 32 秒的整分数，循环接缝不跳变。
//
// 生成流程：先按配方算出 32s + 0.8s 的浮点样本（立体声），再把尾巴线性
// 折回开头（循环接缝处听不出断点），归一化后编码成 WAV 字节。首播前跑一次
// `compute`（独立 isolate），不会卡住界面；生成结果写进临时目录，
// 同一首第二次点开直接拿文件。
//
// 性能约定：正弦走 2048 点查表，包络走等比衰减（不逐样本 exp），
// 慢速调制每 64 个样本算一次 —— 与 React 端同一套取舍。
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../core/platform_files.dart';
import 'sleep_audio_cache.dart';
import 'sleep_track.dart';

// 声景缓存的两种实现（桌面 = 临时目录文件 / Web = 内存 Blob）都从这里导出，
// 装配层只认 [SleepAudioCache] 接口，不需要知道平台。
export 'sleep_audio_cache.dart';

const int _kSampleRate = kSleepSampleRate;
const int _kLoopSeconds = kSleepLoopSeconds;
const int _kFrames = _kSampleRate * _kLoopSeconds;
const int _kBlock = 64;

/// 折叠进开头的尾巴长度（0.8s）：事件余响与混响都靠它接上循环。
final int _kTailFrames = (_kSampleRate * 0.8).floor();
final int _kTotal = _kFrames + _kTailFrames;

/// 立体声缓冲：左右各一条，长度都含尾巴。
class _Bus {
  _Bus(this.left, this.right);
  final Float64List left;
  final Float64List right;
}

_Bus _createBus() => _Bus(Float64List(_kTotal), Float64List(_kTotal));

/// 确定性伪随机：同一首每次生成的噪声完全一样，重启不会换一段雨。
/// 与 React `mulberry32` 同一条公式（32 位环绕）。
class _Rng {
  _Rng(int seed) : _a = seed & 0xFFFFFFFF;

  int _a;

  double next() {
    _a = (_a + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _a;
    t = ((t ^ (t >>> 15)) * (t | 1)) & 0xFFFFFFFF;
    t ^= (t + ((t ^ (t >>> 7)) * (t | 61))) & 0xFFFFFFFF;
    return ((t ^ (t >>> 14)) & 0xFFFFFFFF) / 4294967296.0;
  }
}

/// 一阶低通系数：fc 为 -3dB 截止频率（Hz）。
double _lowA(double fc) => 1 - math.exp(-2 * math.pi * fc / _kSampleRate);

/// 一阶低通：状态自带，按采样逐个推进。
class _OnePole {
  _OnePole(double fc) : a = _lowA(fc);
  final double a;
  double y = 0;

  double next(double x) {
    y += a * (x - y);
    return y;
  }
}

/// 2048 点正弦表 + 线性插值：比逐样本 `math.sin` 快一个数量级。
const int _kSineSize = 2048;
final Float64List _sineTable = _buildSineTable();

Float64List _buildSineTable() {
  final table = Float64List(_kSineSize + 1);
  for (var i = 0; i <= _kSineSize; i++) {
    table[i] = math.sin(2 * math.pi * i / _kSineSize);
  }
  return table;
}

/// phase 以「圈」为单位（1 = 2π），任意正负都行。
double _sineCycle(double phase) {
  final wrapped = phase - phase.floorToDouble();
  final x = wrapped * _kSineSize;
  final index = x.floor();
  final frac = x - index;
  final a = _sineTable[index];
  final b = _sineTable[index + 1];
  return a + (b - a) * frac;
}

/// 粉噪（Paul Kellet 的七段一阶滤波）：白噪按 1/f 整形后，低频更厚、
/// 高频不刺，这是所有「自然声」的底子。输出量级约 ±1。
class _PinkNoise {
  double b0 = 0;
  double b1 = 0;
  double b2 = 0;
  double b3 = 0;
  double b4 = 0;
  double b5 = 0;
  double b6 = 0;

  double next(double white) {
    b0 = 0.99886 * b0 + white * 0.0555179;
    b1 = 0.99332 * b1 + white * 0.0750759;
    b2 = 0.969 * b2 + white * 0.153852;
    b3 = 0.8665 * b3 + white * 0.3104856;
    b4 = 0.55 * b4 + white * 0.5329522;
    b5 = -0.7616 * b5 - white * 0.016898;
    final out = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362;
    b6 = white * 0.115926;
    return out * 0.32;
  }
}

/// 声像 → 左右增益（等功率）：pan = -1 全左，+1 全右。
/// 事件函数里直接算，避免每颗粒都分配一个 List。

/// 一颗带限噪声颗粒：雨点、噼啪、水花都是这个。
/// `lowFc`~`highFc` 决定颗粒的「材质」，包络 2ms 起音 + 指数衰减，
/// 两端都在 0 附近收住，密集叠起来是纹理，不是一条持续的沙。
void _addGrain(
  _Bus bus,
  _Rng rng,
  double at,
  double amp,
  double life,
  double attack,
  double decay,
  double lowFc,
  double highFc,
  double pan,
) {
  final start = (at * _kSampleRate).floor();
  final count = (life * _kSampleRate).floor();
  final aLow = _lowA(highFc);
  final aHigh = _lowA(lowFc);
  // 一阶带通的 RMS 约 √(带宽/(3·SR))，这里补回成 ~1，amp 才可按峰值估。
  final compensation = math.sqrt((3 * _kSampleRate) / (math.max(1, highFc - lowFc) * math.pi));
  final angle = (pan.clamp(-1.0, 1.0) + 1) * math.pi / 4;
  final gl = math.cos(angle);
  final gr = math.sin(angle);
  final attackSamples = math.max(1, (attack * _kSampleRate).floor());
  final decayStep = math.exp(-decay / _kSampleRate);
  final releaseSamples = math.max(1, (0.002 * _kSampleRate).floor());
  var low = 0.0;
  var high = 0.0;
  var env = 1.0;
  for (var i = 0; i < count; i++) {
    final index = start + i;
    if (index >= _kTotal) break;
    final attackEnv = i < attackSamples ? i / attackSamples : 1.0;
    final releaseEnv = math.min(1.0, (count - i) / releaseSamples);
    final white = rng.next() * 2 - 1;
    low += aLow * (white - low);
    high += aHigh * (white - high);
    if (index >= 0) {
      final value = (low - high) * compensation * amp * attackEnv * env * releaseEnv;
      bus.left[index] += value * gl;
      bus.right[index] += value * gr;
    }
    env *= decayStep;
  }
}

/// 一枚有泛音的音：雨滴、水滴、音乐盒、鸟鸣、琴音都用它。
/// 相位按 f0·t + (f1-f0)·t²/(2·life) 积分，滑音是均匀过去的；
/// 包络两端都收到 0，不会留一声「咔」。
void _addTone(
  _Bus bus,
  double at,
  double freq,
  double amp,
  double life,
  double decay,
  double pan, {
  double glide = 1,
  double h2 = 0,
  double h3 = 0,
  double attack = 0.008,
  double vibratoHz = 0,
  double vibratoDepth = 0,
  double phaseOffset = 0,
}) {
  final start = (at * _kSampleRate).floor();
  final count = (life * _kSampleRate).floor();
  final angle = (pan.clamp(-1.0, 1.0) + 1) * math.pi / 4;
  final gl = math.cos(angle);
  final gr = math.sin(angle);
  final attackSamples = math.max(1, (attack * _kSampleRate).floor());
  final releaseSamples = math.max(1, (0.02 * _kSampleRate).floor());
  final decayStep = math.exp(-decay / _kSampleRate);
  // 相位以「圈」为单位；滑音的步长逐样本累加
  var phase = phaseOffset / (2 * math.pi) + freq * (start > 0 ? start : 0) / _kSampleRate;
  var step = freq / _kSampleRate;
  final stepDelta = ((glide - 1) * freq) / (life * _kSampleRate);
  var vibPhase = 0.0;
  final vibStep = vibratoHz / _kSampleRate;
  final vibCycles = vibratoDepth / (2 * math.pi);
  var env = 1.0;
  for (var i = 0; i < count; i++) {
    final index = start + i;
    if (index >= _kTotal) break;
    final vib = vibCycles != 0 ? vibCycles * _sineCycle(vibPhase) : 0.0;
    var value = _sineCycle(phase + vib);
    if (h2 != 0) value += h2 * _sineCycle(2 * (phase + vib) + 0.6 / (2 * math.pi));
    if (h3 != 0) value += h3 * _sineCycle(3 * (phase + vib) + 1.2 / (2 * math.pi));
    if (index >= 0) {
      final attackEnv = i < attackSamples ? i / attackSamples : 1.0;
      final releaseEnv = math.min(1.0, (count - i) / releaseSamples);
      final sample = value * env * attackEnv * releaseEnv * amp;
      bus.left[index] += sample * gl;
      bus.right[index] += sample * gr;
    }
    phase += step;
    step += stepDelta;
    vibPhase += vibStep;
    env *= decayStep;
  }
}

/// 鸟的颤音：一条连续的哨音，频率以 16~22Hz 来回摆（±11%），
/// 而不是「一叠 20ms 的短音」—— 后者听起来像鼓点或电钻。
/// 起音 60ms、收尾 60ms，两端都软，不会在耳朵里砸出一下「咚」。
void _addTrill(
  _Bus bus,
  double at,
  double freq,
  double amp,
  double life,
  double decay,
  double pan,
  double rate,
) {
  final start = (at * _kSampleRate).floor();
  final count = (life * _kSampleRate).floor();
  final angle = (pan.clamp(-1.0, 1.0) + 1) * math.pi / 4;
  final gl = math.cos(angle);
  final gr = math.sin(angle);
  final attackSamples = math.max(1, (0.06 * _kSampleRate).floor());
  final releaseSamples = math.max(1, (0.06 * _kSampleRate).floor());
  final decayStep = math.exp(-decay / _kSampleRate);
  const depth = 0.09;
  var phase = freq * (start > 0 ? start : 0) / _kSampleRate;
  var modPhase = 0.0;
  final modStep = rate / _kSampleRate;
  var env = 1.0;
  for (var i = 0; i < count; i++) {
    final index = start + i;
    if (index >= _kTotal) break;
    if (index >= 0) {
      // 句尾略往下落，像鸟把音收回去
      final bend = 1 - 0.06 * (i / count);
      final instant = freq * bend * (1 + depth * _sineCycle(modPhase));
      final value = _sineCycle(phase) + 0.12 * _sineCycle(2 * phase + 0.5 / (2 * math.pi));
      final attackEnv = i < attackSamples ? i / attackSamples : 1.0;
      final releaseEnv = math.min(1.0, (count - i) / releaseSamples);
      final sample = value * amp * attackEnv * env * releaseEnv;
      bus.left[index] += sample * gl;
      bus.right[index] += sample * gr;
      phase += instant / _kSampleRate;
    } else {
      phase += freq / _kSampleRate;
    }
    modPhase += modStep;
    env *= decayStep;
  }
}

/// 蟋蟀 / 蝉一类「脉冲串」：载波被一个 sin⁴ 的脉冲包络切开，
/// 听起来是一声声摩擦，而不是一条 4kHz 的蜂鸣。
void _addPulseVoice(
  _Bus bus,
  double at,
  double duration,
  double carrier,
  double pulseHz,
  double amp,
  double pan,
) {
  final start = (at * _kSampleRate).floor();
  final count = (duration * _kSampleRate).floor();
  final angle = (pan.clamp(-1.0, 1.0) + 1) * math.pi / 4;
  final gl = math.cos(angle);
  final gr = math.sin(angle);
  const edge = 0.012;
  var carrierPhase = carrier * (start > 0 ? start : 0) / _kSampleRate;
  final carrierStep = carrier / _kSampleRate;
  var pulsePhase = 0.0;
  final pulseStep = pulseHz / _kSampleRate;
  for (var i = 0; i < count; i++) {
    final index = start + i;
    if (index >= _kTotal) break;
    if (index >= 0) {
      final t = i / _kSampleRate;
      final envelope = math.min(1.0, t / edge) * math.min(1.0, (duration - t) / edge);
      final half = 0.5 + 0.5 * _sineCycle(pulsePhase);
      final pulse = half * half * half * half;
      final value = envelope * pulse * amp *
          (_sineCycle(carrierPhase) + 0.18 * _sineCycle(2 * carrierPhase + 0.4 / (2 * math.pi)));
      bus.left[index] += value * gl;
      bus.right[index] += value * gr;
    }
    carrierPhase += carrierStep;
    pulsePhase += pulseStep;
  }
}

/// 深夜窗外的车：低频胎噪（40~90Hz）由远及近、再走远，
/// 中频是车身擦过空气的闷响，高频只留一点轮胎压过路面的「沙」。
/// 声像从 -0.8 移到 +0.8 —— 听起来是横着过去，不是原地一起一伏。
/// 包络是偏前的高斯 + 两端软收，绝不用正弦，避免又变成「海浪」。
void _addCarPass(_Bus bus, int seed, double at, double duration, double amp) {
  final rng = _Rng(seed);
  final start = (at * _kSampleRate).floor();
  final count = (duration * _kSampleRate).floor();
  final lpLow = _OnePole(85);
  final lpBodyL = _OnePole(620);
  final hpBodyL = _OnePole(140);
  final lpBodyR = _OnePole(620);
  final hpBodyR = _OnePole(140);
  final lpTireL = _OnePole(2600);
  final hpTireL = _OnePole(700);
  final lpTireR = _OnePole(2600);
  final hpTireR = _OnePole(700);
  var brown = 0.0;
  for (var i = 0; i < count; i++) {
    final index = start + i;
    if (index >= _kTotal) break;
    final u = i / count;
    final d = (u - 0.46) / 0.20;
    final env = math.exp(-0.5 * d * d) *
        math.min(1.0, u / 0.08) *
        math.min(1.0, (1 - u) / 0.12);
    final pan = -0.8 + 1.6 * u;
    final angle = (pan.clamp(-1.0, 1.0) + 1) * math.pi / 4;
    final gl = math.cos(angle);
    final gr = math.sin(angle);
    final wL = rng.next() * 2 - 1;
    final wR = rng.next() * 2 - 1;
    brown = (brown + 0.02 * wL) * 0.995;
    final low = lpLow.next(brown);
    final bodyL = lpBodyL.next(wL) - hpBodyL.next(wL);
    final bodyR = lpBodyR.next(wR) - hpBodyR.next(wR);
    final tireL = lpTireL.next(wL) - hpTireL.next(wL);
    final tireR = lpTireR.next(wR) - hpTireR.next(wR);
    if (index >= 0) {
      final carL = (low * 25.0 + bodyL * 5.0 + tireL * 3.5) * amp * env;
      final carR = (low * 25.0 + bodyR * 5.0 + tireR * 3.5) * amp * env;
      bus.left[index] += carL * gl;
      bus.right[index] += carR * gr;
    }
  }
}

/// 夜雨 · 屋檐：
/// 主体是「屋顶的湿气」—— 260~3000Hz 的水膜噪声，下面垫 95Hz 的闷响；
/// 上面撒 1500 颗极短的雨点（每秒约 47 颗），再加 9 颗从瓦片滴到石阶的檐滴。
/// 雨点的包络短、频率高，叠出来是「密而软」的拍打感，不是持续的沙。
_Bus _buildRain(int seed) {
  final bus = _createBus();
  final rngBedL = _Rng(seed);
  final rngBedR = _Rng(seed + 0x51ed2701);
  final rngEvents = _Rng(seed + 977);
  final pinkL = _PinkNoise();
  final pinkR = _PinkNoise();
  final bodyLpL = _OnePole(3000);
  final bodyLpR = _OnePole(3000);
  final subLpL = _OnePole(280);
  final subLpR = _OnePole(280);
  final lowLp = _OnePole(95);

  for (var chunk = 0; chunk < _kTotal; chunk += _kBlock) {
    final t = chunk / _kSampleRate;
    // 8 秒一轮的雨势呼吸（32/4）：雨在密，不是在开合闸门
    final drift = 0.84 + 0.16 * _sineCycle(t / 8 + 0.31);
    final end = math.min(_kTotal, chunk + _kBlock);
    for (var i = chunk; i < end; i++) {
      final pL = pinkL.next(rngBedL.next() * 2 - 1);
      final pR = pinkR.next(rngBedR.next() * 2 - 1);
      final bodyL = bodyLpL.next(pL) - subLpL.next(pL);
      final bodyR = bodyLpR.next(pR) - subLpR.next(pR);
      // 低频的闷响左右共用：雨落在同一个屋檐上，低频不会两边不一样
      final rumble = lowLp.next(pL);
      bus.left[i] = bodyL * 1.75 * drift + rumble * 1.1 * (0.9 + 0.1 * drift);
      bus.right[i] = bodyR * 1.75 * drift + rumble * 1.1 * (0.9 + 0.1 * drift);
    }
  }

  // 密雨：1500 颗 / 32 秒；颗粒很短，频率在 600~7000Hz 之间随机，
  // 声像全撒开 —— 听感是「四周都在下」，不是一条居中的噪声。
  for (var d = 0; d < 1500; d++) {
    final at = rngEvents.next() * _kLoopSeconds;
    final amp = 0.016 + rngEvents.next() * 0.040;
    final life = 0.018 + rngEvents.next() * 0.030;
    final decay = 90 + rngEvents.next() * 90;
    _addGrain(
      bus,
      rngEvents,
      at,
      amp,
      life,
      0.0015,
      decay,
      600 + rngEvents.next() * 700,
      3200 + rngEvents.next() * 3800,
      rngEvents.next() * 2 - 1,
    );
  }

  // 檐滴：32 秒 9 颗，比雨点慢、比雨点清，带一点下行滑音
  for (var d = 0; d < 9; d++) {
    final at = (_kLoopSeconds / 9) * d + 0.5 + rngEvents.next() * 1.4;
    _addTone(
      bus,
      at,
      760 + rngEvents.next() * 620,
      0.035 + rngEvents.next() * 0.02,
      0.55,
      7 + rngEvents.next() * 4,
      rngEvents.next() * 1.6 - 0.8,
      glide: 0.72 + rngEvents.next() * 0.1,
      h2: 0.16,
      attack: 0.004,
    );
  }

  return bus;
}

/// 潮汐 · 退岸：
/// 16 秒一次的慢涨落（32 秒正好两轮），波谷只剩 60Hz 的深水涌动，
/// 波峰才把 1.2~6kHz 的泡沫推上来；浪头用「快涨慢退」的包络，
/// 不是对称的正弦，听起来才像海水拍岸又退回去。
_Bus _buildOcean(int seed) {
  final bus = _createBus();
  final rngL = _Rng(seed);
  final rngR = _Rng(seed + 0x2545f491);
  final pinkL = _PinkNoise();
  final pinkR = _PinkNoise();
  final bodyLpL = _OnePole(1000);
  final bodyLpR = _OnePole(1000);
  final bodySubL = _OnePole(140);
  final bodySubR = _OnePole(140);
  final deepLp = _OnePole(65);
  final foamLpL = _OnePole(6000);
  final foamHpL = _OnePole(1200);
  final foamLpR = _OnePole(6000);
  final foamHpR = _OnePole(1200);
  var brown = 0.0;

  for (var chunk = 0; chunk < _kTotal; chunk += _kBlock) {
    final t = chunk / _kSampleRate;
    final swell = 0.5 - 0.5 * _sineCycle(t / 16 + 0.25);
    // 浪头：1.2 秒推上来，之后 8 秒退下去（每个 16 秒周期重复）
    final u = t % 16;
    final wash = u < 1.2 ? u / 1.2 : math.exp(-(u - 1.2) * 0.55);
    final crest = wash * wash;
    final end = math.min(_kTotal, chunk + _kBlock);
    for (var i = chunk; i < end; i++) {
      final wL = rngL.next() * 2 - 1;
      final wR = rngR.next() * 2 - 1;
      brown = (brown + 0.012 * wL) * 0.996;
      final pL = pinkL.next(wL);
      final pR = pinkR.next(wR);
      final bodyL = bodyLpL.next(pL) - bodySubL.next(pL);
      final bodyR = bodyLpR.next(pR) - bodySubR.next(pR);
      final deep = deepLp.next(brown);
      final foamL = foamLpL.next(wL) - foamHpL.next(wL);
      final foamR = foamLpR.next(wR) - foamHpR.next(wR);
      final lowSwell = _sineCycle(43 * t) * 0.018 * swell;
      bus.left[i] = deep * 2.4 * (0.16 + 0.84 * swell) +
          bodyL * 1.25 * (0.18 + 0.82 * wash) +
          foamL * 0.55 * crest +
          lowSwell;
      bus.right[i] = deep * 2.4 * (0.16 + 0.84 * swell) +
          bodyR * 1.25 * (0.18 + 0.82 * wash) +
          foamR * 0.55 * crest +
          lowSwell;
    }
  }

  // 退潮时石砾互相摩擦：50 颗压得很低的短颗粒，跟着浪头走
  final rngPebble = _Rng(seed + 731);
  for (var p = 0; p < 50; p++) {
    final at = (p / 50) * _kLoopSeconds + rngPebble.next() * 0.4;
    _addGrain(bus, rngPebble, at, 0.02 + rngPebble.next() * 0.03, 0.05, 0.004, 45, 180, 900, rngPebble.next() * 2 - 1);
  }

  return bus;
}

/// 林风 · 晚径：
/// 阵风不是正弦呼吸，而是 7 段高斯包络前后叠出来的「一阵一阵」；
/// 风弱时只留 80~700Hz 的低频空气，风强时才带起 2.5~7kHz 的叶摩擦，
/// 再叠两条 300 / 430Hz 的窄带哨音。这样不会一直「沙」。
_Bus _buildWind(int seed) {
  final bus = _createBus();
  final rngL = _Rng(seed);
  final rngR = _Rng(seed + 0x68e31da4);
  final pinkL = _PinkNoise();
  final pinkR = _PinkNoise();
  final lpWideL = _OnePole(800);
  final lpWideR = _OnePole(800);
  final lpNarrowL = _OnePole(95);
  final lpNarrowR = _OnePole(95);
  final lpRustleL = _OnePole(7000);
  final hpRustleL = _OnePole(2600);
  final lpRustleR = _OnePole(7000);
  final hpRustleR = _OnePole(2600);
  final lpLow = _OnePole(55);

  // 阵风包络：中心 / 宽度 / 强度，跨过 32 秒首尾（尾巴会折回开头）
  final gust = Float64List(_kTotal);
  for (var i = 0; i < _kTotal; i++) {
    gust[i] = 0.035;
  }
  const gusts = <List<double>>[
    [2.1, 2.2, 0.62],
    [6.6, 3.0, 0.95],
    [11.5, 2.3, 0.66],
    [16.8, 3.5, 1.10],
    [22.1, 2.5, 0.78],
    [27.0, 3.0, 0.98],
    [31.3, 2.1, 0.64],
  ];
  for (final gustInfo in gusts) {
    final center = gustInfo[0];
    final width = gustInfo[1];
    final strength = gustInfo[2];
    final from = math.max(0, ((center - 3.2 * width) * _kSampleRate).floor());
    final to = math.min(_kTotal, ((center + 3.2 * width) * _kSampleRate).ceil());
    for (var i = from; i < to; i++) {
      final t = i / _kSampleRate;
      final d = (t - center) / width;
      gust[i] += strength * math.exp(-0.5 * d * d);
    }
  }

  // 哨音的相位要逐样本积分（频率在摆动），先建两条相位轨道
  var whistlePhaseA = 0.0;
  var whistlePhaseB = 0.0;
  var whistleModA = 0.0;
  var whistleModB = 0.0;

  for (var chunk = 0; chunk < _kTotal; chunk += _kBlock) {
    final g = gust[chunk];
    final rustleGain = g * g * 0.45;
    final whistleGain = g * g * g * 0.06;
    final end = math.min(_kTotal, chunk + _kBlock);
    for (var i = chunk; i < end; i++) {
      final wL = rngL.next() * 2 - 1;
      final wR = rngR.next() * 2 - 1;
      final pL = pinkL.next(wL);
      final pR = pinkR.next(wR);
      final airL = lpWideL.next(pL) - lpNarrowL.next(pL);
      final airR = lpWideR.next(pR) - lpNarrowR.next(pR);
      final rustleL = lpRustleL.next(wL) - hpRustleL.next(wL);
      final rustleR = lpRustleR.next(wR) - hpRustleR.next(wR);
      final low = lpLow.next(pL);

      final whistle = _sineCycle(whistlePhaseA) + 0.55 * _sineCycle(whistlePhaseB);
      whistlePhaseA += (302 + 14 * _sineCycle(whistleModA)) / _kSampleRate;
      whistlePhaseB += (431 + 11 * _sineCycle(whistleModB)) / _kSampleRate;
      whistleModA += 1 / 5.3333 / _kSampleRate;
      whistleModB += 1 / 4 / _kSampleRate;

      // 低频也随风走：风弱时只剩一线气，风强时才压出山谷的厚度
      final base = 0.02 + 0.98 * g;
      bus.left[i] = airL * 1.35 * base +
          rustleL * rustleGain +
          low * 0.55 * (0.2 + 0.8 * g) +
          whistle * whistleGain;
      bus.right[i] = airR * 1.35 * base +
          rustleR * rustleGain +
          low * 0.55 * (0.2 + 0.8 * g) +
          whistle * whistleGain;
    }
  }

  return bus;
}

/// 溪涧 · 石上：
/// 350~4500Hz 的水面带叠 2.67 秒一股的推流，下面垫 80~350Hz 的石底；
/// 320 颗上滑的气泡是这条曲目的辨识点 —— 气泡密而短，水才是活的。
_Bus _buildStream(int seed) {
  final bus = _createBus();
  final rngL = _Rng(seed);
  final rngR = _Rng(seed + 0x1b873593);
  final rngEvents = _Rng(seed + 1237);
  final pinkL = _PinkNoise();
  final pinkR = _PinkNoise();
  final lpHighL = _OnePole(4500);
  final lpHighR = _OnePole(4500);
  final lpMidL = _OnePole(350);
  final lpMidR = _OnePole(350);
  final lpLowL = _OnePole(350);
  final lpLowR = _OnePole(350);
  final lpDeep = _OnePole(80);

  for (var chunk = 0; chunk < _kTotal; chunk += _kBlock) {
    final t = chunk / _kSampleRate;
    // 12 轮推流 + 4 轮水位：水在走，但不会起伏成潮汐
    final flow = 0.78 + 0.22 * _sineCycle(t / 2.6667 + 0.6);
    final breath = 0.86 + 0.14 * _sineCycle(t / 8 + 1.3);
    final end = math.min(_kTotal, chunk + _kBlock);
    for (var i = chunk; i < end; i++) {
      final pL = pinkL.next(rngL.next() * 2 - 1);
      final pR = pinkR.next(rngR.next() * 2 - 1);
      final highL = lpHighL.next(pL) - lpMidL.next(pL);
      final highR = lpHighR.next(pR) - lpMidR.next(pR);
      // 石底低频左右共用一份（只推一次），不然两声道会被同一只滤波器揉成反相
      final deep = lpDeep.next(pL);
      final lowL = lpLowL.next(pL) - deep;
      final lowR = lpLowR.next(pR) - deep;
      bus.left[i] = highL * 1.15 * flow * breath + lowL * 0.95 * breath;
      bus.right[i] = highR * 1.15 * flow * breath + lowR * 0.95 * breath;
    }
  }

  // 气泡：320 颗，频率 500~1500Hz 上滑 1.5~2 倍，短促而圆
  for (var b = 0; b < 320; b++) {
    final at = rngEvents.next() * _kLoopSeconds;
    final f0 = 480 + rngEvents.next() * 900;
    _addTone(
      bus,
      at,
      f0,
      0.028 + rngEvents.next() * 0.036,
      0.045 + rngEvents.next() * 0.075,
      45 + rngEvents.next() * 40,
      rngEvents.next() * 2 - 1,
      glide: 1.5 + rngEvents.next() * 0.5,
      h2: 0.10,
      attack: 0.004,
    );
  }

  // 小股水撞在石面上：24 团更钝的噪声，给气泡留个底
  for (var g = 0; g < 24; g++) {
    final at = rngEvents.next() * _kLoopSeconds;
    _addGrain(bus, rngEvents, at, 0.055 + rngEvents.next() * 0.03, 0.18 + rngEvents.next() * 0.18, 0.02, 16, 180, 1400, rngEvents.next() * 2 - 1);
  }

  return bus;
}

/// 晨林 · 鸟鸣：
/// 林子的底压得很低（只剩远处的树叶湿气），大部分时间是留白；
/// 十余声鸟叫分 4 个「物种」：上扬的长句、两声哨、连续颤音、远处的咕咕。
/// 关键是「不规则」：间隔按随机累加，不在 2 秒的格子上排队；每声都是
/// 30~60ms 的软起音，不是短促的敲击 —— 否则听起来就是鼓点。
_Bus _buildBirds(int seed) {
  final bus = _createBus();
  final rngL = _Rng(seed);
  final rngR = _Rng(seed + 0x9e3779b9);
  final rngCalls = _Rng(seed + 1543);
  final pinkL = _PinkNoise();
  final pinkR = _PinkNoise();
  final lpBedL = _OnePole(520);
  final lpBedR = _OnePole(520);
  final lpRustleL = _OnePole(7000);
  final hpRustleL = _OnePole(2200);
  final lpRustleR = _OnePole(7000);
  final hpRustleR = _OnePole(2200);

  for (var chunk = 0; chunk < _kTotal; chunk += _kBlock) {
    final t = chunk / _kSampleRate;
    final light = 0.5 - 0.5 * _sineCycle(t / 8 + 0.44);
    final end = math.min(_kTotal, chunk + _kBlock);
    for (var i = chunk; i < end; i++) {
      final wL = rngL.next() * 2 - 1;
      final wR = rngR.next() * 2 - 1;
      final bedL = lpBedL.next(pinkL.next(wL));
      final bedR = lpBedR.next(pinkR.next(wR));
      final rustleL = lpRustleL.next(wL) - hpRustleL.next(wL);
      final rustleR = lpRustleR.next(wR) - hpRustleR.next(wR);
      bus.left[i] = bedL * 0.10 + rustleL * 0.04 * light;
      bus.right[i] = bedR * 0.10 + rustleR * 0.04 * light;
    }
  }

  // 鸟叫不在固定的 2 秒格子上：从 0.6~1.8s 起，之后每次隔 1.3~3.9s 随机。
  // 听感是「几声、歇一会、又一声」，不是每两秒敲一下。
  var at = 0.6 + rngCalls.next() * 1.2;
  for (var c = 0; c < 14; c++) {
    if (at > _kLoopSeconds - 0.5) break;
    final pan = rngCalls.next() * 2 - 1;
    final near = 0.55 + rngCalls.next() * 0.45;
    final species = (rngCalls.next() * 4).floor();
    if (species == 0) {
      // 上扬长句：3~5 个音，音与音之间留 0.18~0.25s、基本不重叠 ——
      // 两个同频段的音叠在一起会「打架」，听感像抖动 / 鼓点。
      final notes = 3 + (rngCalls.next() * 3).floor();
      final base = 2200 + rngCalls.next() * 700;
      for (var k = 0; k < notes; k++) {
        _addTone(
          bus,
          at + k * (0.18 + rngCalls.next() * 0.07),
          base * (1 + k * (0.04 + rngCalls.next() * 0.03)),
          (0.18 + rngCalls.next() * 0.04) * near,
          0.16 + rngCalls.next() * 0.06,
          9 + rngCalls.next() * 5,
          pan,
          glide: 1.08 + rngCalls.next() * 0.06,
          h2: 0.10,
          attack: 0.04,
        );
      }
    } else if (species == 1) {
      // 两声哨：长音带一点很浅的颤，第二声低下去、收得慢
      final base = 2000 + rngCalls.next() * 500;
      _addTone(bus, at, base, 0.20 * near, 0.38, 7, pan,
          glide: 0.92, h2: 0.14, attack: 0.05, vibratoHz: 4.5, vibratoDepth: 0.35);
      _addTone(bus, at + 0.42, base * 0.93, 0.17 * near, 0.32, 8, pan,
          glide: 0.9, h2: 0.12, attack: 0.05, vibratoHz: 3.8, vibratoDepth: 0.28);
    } else if (species == 2) {
      // 连续颤音：一条 FM 哨音，14~20Hz 快速摆动；不是 12 个 20ms 短音
      _addTrill(bus, at, 3600 + rngCalls.next() * 600, 0.18 * near,
          0.5 + rngCalls.next() * 0.2, 5 + rngCalls.next() * 3, pan, 14 + rngCalls.next() * 6);
    } else {
      // 远处咕咕：两声低频长音，起音 60ms，带很轻的颤
      final base = 680 + rngCalls.next() * 160;
      _addTone(
        bus,
        at,
        base,
        0.17 * near,
        0.40,
        5,
        pan,
        glide: 0.96,
        h2: 0.12,
        attack: 0.06,
        vibratoHz: 4.2,
        vibratoDepth: 0.30,
      );
      _addTone(
        bus,
        at + 0.55,
        base * 0.96,
        0.15 * near,
        0.36,
        6,
        pan,
        glide: 0.94,
        h2: 0.10,
        attack: 0.06,
        vibratoHz: 3.6,
        vibratoDepth: 0.24,
      );
    }
    at += 1.3 + rngCalls.next() * 2.6;
  }

  return bus;
}

/// 篝火 · 木屋（助眠场景版）：
/// 深夜森林里的小木屋，壁炉在中前方，窗外有风和远处的虫鸣。
/// 声音层次：稳定的软噼啪 / 260Hz 以下的木柴呼呼 / 偶尔的热胀咔嗒 /
/// 壁炉的暖混响 / 两侧窗外的树叶沙沙 / 极轻的远处虫鸣 / 4 声木屋轻响。
/// 这一版刻意压掉爆发：没有大爆响、没有连响簇、没有高频嘶声，
/// 峰值上限收到 0.62，动态范围小，适合整夜循环。
_Bus _buildCampfire(int seed) {
  final bus = _createBus();
  final rngL = _Rng(seed);
  final rngR = _Rng(seed + 0x85ebca6b);
  final rngEvents = _Rng(seed + 1861);
  final pinkL = _PinkNoise();
  final pinkR = _PinkNoise();
  // 火：低频呼呼 + 中频木柴体 + 一点点很克制的高频热气
  final lpFire = _OnePole(260);
  final lpBodyL = _OnePole(900);
  final hpBodyL = _OnePole(180);
  final lpBodyR = _OnePole(900);
  final hpBodyR = _OnePole(180);
  final lpHissL = _OnePole(4800);
  final hpHissL = _OnePole(2500);
  final lpHissR = _OnePole(4800);
  final hpHissR = _OnePole(2500);
  // 窗外：树叶摩擦收在 700~2800Hz，只留一层很薄的沙沙，不做宽带嘶声
  final lpWindL = _OnePole(2800);
  final hpWindL = _OnePole(700);
  final lpWindR = _OnePole(2800);
  final hpWindR = _OnePole(700);
  final lpWindLowL = _OnePole(500);
  final hpWindLowL = _OnePole(180);
  final lpWindLowR = _OnePole(500);
  final hpWindLowR = _OnePole(180);
  var brown = 0.0;

  for (var chunk = 0; chunk < _kTotal; chunk += _kBlock) {
    final t = chunk / _kSampleRate;
    // 火苗：只做 ±5% 的慢呼吸，不做大起大落
    final glow = 0.96 +
        0.03 * _sineCycle(t / 5.3333 + 0.3) +
        0.02 * _sineCycle(t / 2.9091 + 0.7);
    // 窗外风：10.7 秒与 5.3 秒两条很浅的起伏，像风一阵阵掠过窗棂
    final wind = 0.55 +
        0.25 * _sineCycle(t / 10.6667 + 0.2) +
        0.12 * _sineCycle(t / 5.3333 + 1.1);
    final end = math.min(_kTotal, chunk + _kBlock);
    for (var i = chunk; i < end; i++) {
      final wL = rngL.next() * 2 - 1;
      final wR = rngR.next() * 2 - 1;
      brown = (brown + 0.016 * wL) * 0.995;
      final pL = pinkL.next(wL);
      final pR = pinkR.next(wR);
      final fireLow = lpFire.next(brown);
      final fireBodyL = lpBodyL.next(pL) - hpBodyL.next(pL);
      final fireBodyR = lpBodyR.next(pR) - hpBodyR.next(pR);
      final fireHissL = lpHissL.next(wL) - hpHissL.next(wL);
      final fireHissR = lpHissR.next(wR) - hpHissR.next(wR);
      final windL = lpWindL.next(wL) - hpWindL.next(wL);
      final windR = lpWindR.next(wR) - hpWindR.next(wR);
      final windLowL = lpWindLowL.next(pL) - hpWindLowL.next(pL);
      final windLowR = lpWindLowR.next(pR) - hpWindLowR.next(pR);
      bus.left[i] = fireLow * 0.55 * glow +
          fireBodyL * 0.30 * glow +
          fireHissL * 0.07 +
          windL * 0.08 * wind +
          windLowL * 0.04 * wind;
      bus.right[i] = fireLow * 0.55 * glow +
          fireBodyR * 0.30 * glow +
          fireHissR * 0.07 +
          windR * 0.08 * wind +
          windLowR * 0.04 * wind;
    }
  }

  // 稳定的软噼啪：560 颗，起音 2ms、带通 500~2200Hz，听感是「噼啪」不是「爆」
  for (var p = 0; p < 560; p++) {
    final at = rngEvents.next() * _kLoopSeconds;
    _addGrain(bus, rngEvents, at, 0.012 + rngEvents.next() * 0.018,
        0.006 + rngEvents.next() * 0.008, 0.002, 150 + rngEvents.next() * 80,
        500 + rngEvents.next() * 400, 1600 + rngEvents.next() * 600,
        rngEvents.next() * 2 - 1);
  }

  // 40 颗稍清楚一点的噼啪：只提一点音量，不做密集连响
  for (var p = 0; p < 40; p++) {
    final at = rngEvents.next() * _kLoopSeconds;
    _addGrain(bus, rngEvents, at, 0.030 + rngEvents.next() * 0.015,
        0.005 + rngEvents.next() * 0.006, 0.0015, 180, 400 + rngEvents.next() * 300,
        1200 + rngEvents.next() * 400, rngEvents.next() * 2 - 1);
  }

  // 木柴热胀的「咔嗒」：10 声，低频带、很短、很轻
  for (var p = 0; p < 10; p++) {
    final at = rngEvents.next() * _kLoopSeconds;
    _addGrain(bus, rngEvents, at, 0.025 + rngEvents.next() * 0.012,
        0.012 + rngEvents.next() * 0.008, 0.002, 70, 250 + rngEvents.next() * 150,
        700 + rngEvents.next() * 300, rngEvents.next() * 2 - 1);
  }

  // 木屋结构偶尔的轻响：4 声，低而钝，像梁木在夜里收缩了一下；时间刻意不规则
  const creakTimes = <double>[2.6, 9.4, 21.7, 27.9];
  for (var p = 0; p < creakTimes.length; p++) {
    final at = creakTimes[p] + rngEvents.next() * 1.2;
    _addGrain(bus, rngEvents, at, 0.020, 0.35 + rngEvents.next() * 0.15, 0.04, 9,
        120, 320, rngEvents.next() * 0.8 - 0.4);
  }

  // 极远处的虫鸣：5 声，极低音量，只放在两侧，不抢篝火
  const cricketTimes = <double>[5.5, 12.0, 18.5, 25.0, 30.0];
  for (var c = 0; c < cricketTimes.length; c++) {
    final pan = c % 2 == 0 ? -0.8 : 0.8;
    _addPulseVoice(bus, cricketTimes[c], 0.10, 3400 + rngEvents.next() * 200, 38, 0.035, pan);
  }

  return bus;
}

/// 虫鸣 · 夏夜：
/// 夜气的底压到 320Hz 以下；三只蟋蟀各有各的节奏（3 声一组的短 chirp、
/// 半秒的长颤音、远处的稀疏轻响），全靠脉冲串发声，不是 4kHz 的持续蜂鸣。
_Bus _buildCrickets(int seed) {
  final bus = _createBus();
  final rngL = _Rng(seed);
  final rngR = _Rng(seed + 0xc2b2ae35);
  final pinkL = _PinkNoise();
  final pinkR = _PinkNoise();
  final lpAirL = _OnePole(320);
  final lpAirR = _OnePole(320);
  final lpHighL = _OnePole(9000);
  final hpHighL = _OnePole(4200);
  final lpHighR = _OnePole(9000);
  final hpHighR = _OnePole(4200);

  for (var i = 0; i < _kTotal; i++) {
    final wL = rngL.next() * 2 - 1;
    final wR = rngR.next() * 2 - 1;
    final airL = lpAirL.next(pinkL.next(wL));
    final airR = lpAirR.next(pinkR.next(wR));
    final highL = lpHighL.next(wL) - hpHighL.next(wL);
    final highR = lpHighR.next(wR) - hpHighR.next(wR);
    bus.left[i] = airL * 0.12 + highL * 0.08;
    bus.right[i] = airR * 0.12 + highR * 0.08;
  }

  // 蟋蟀 A：1.6 秒一轮（32/20），每轮 3 声短 chirp
  for (var k = 0; k < 20; k++) {
    final at = k * 1.6 + 0.35;
    final pan = -0.55 + (k % 3) * 0.12;
    _addPulseVoice(bus, at, 0.085, 4350, 46, 0.55, pan);
  }

  // 蟋蟀 B：2.46 秒一轮（32/13），0.5 秒的长颤音
  for (var k = 0; k < 13; k++) {
    final at = k * 2.4615 + 0.9;
    final pan = 0.62 - (k % 2) * 0.08;
    _addPulseVoice(bus, at, 0.5, 3880, 31, 0.30, pan);
  }

  // 蟋蟀 C：远处的 2.9kHz，4 秒一次（32/8），很轻
  for (var k = 0; k < 8; k++) {
    final at = k * 4 + 2.2;
    _addPulseVoice(bus, at, 0.14, 2980, 24, 0.16, 0.15 + (k % 2) * 0.12);
  }

  return bus;
}

/// 深夜白噪：
/// 「白噪」做成粉噪（1/f），再压掉 30Hz 以下和 5.2kHz 以上的边缘，
/// 只剩一层很稳、很软的底噪 —— 助眠要的是「盖住环境」，不是一条刺耳的沙。
/// 窗外偶尔过一辆车：低频胎噪从远到近再走远，立体声横着移过去，
/// 三条随机间隔（约 9~11 秒）不一刀切，才像真实的夜街。
_Bus _buildNoise(int seed) {
  final bus = _createBus();
  final rngL = _Rng(seed);
  final rngR = _Rng(seed + 0x27d4eb2f);
  final pinkL = _PinkNoise();
  final pinkR = _PinkNoise();
  final lpTopL = _OnePole(5200);
  final lpTopR = _OnePole(5200);
  final lpBottom = _OnePole(28);
  final lpBrown = _OnePole(70);
  var brown = 0.0;

  for (var chunk = 0; chunk < _kTotal; chunk += _kBlock) {
    final t = chunk / _kSampleRate;
    // 32 秒一整轮的极轻呼吸：是房间在变，不是音量在抖
    final breath = 0.91 + 0.09 * _sineCycle(t / 32 + 0.37);
    final end = math.min(_kTotal, chunk + _kBlock);
    for (var i = chunk; i < end; i++) {
      final wL = rngL.next() * 2 - 1;
      final wR = rngR.next() * 2 - 1;
      brown = (brown + 0.02 * wL) * 0.995;
      final pL = pinkL.next(wL);
      final pR = pinkR.next(wR);
      final topL = lpTopL.next(pL);
      final topR = lpTopR.next(pR);
      final bottom = lpBottom.next(pL);
      final brownSmooth = lpBrown.next(brown);
      bus.left[i] = (topL - bottom * 0.9 + brownSmooth * 0.35) * 1.15 * breath;
      bus.right[i] = (topR - bottom * 0.9 + brownSmooth * 0.35) * 1.15 * breath;
    }
  }

  // 三辆车：4~6.5s 第一辆，之后每辆隔 9~11.5s；都在 32 秒内收干净
  final carRng = _Rng(seed + 3391);
  var carAt = 4 + carRng.next() * 2.5;
  for (var c = 0; c < 3; c++) {
    _addCarPass(bus, seed + 3391 + c * 131, carAt, 3.2 + carRng.next() * 0.8, 0.45 + carRng.next() * 0.08);
    carAt += 9 + carRng.next() * 2.5;
  }

  return bus;
}

/// 飞瀑 · 白噪：
/// 和深夜白噪同源，但更宽、更亮：250~7000Hz 的水体 + 120Hz 的落差，
/// 再撒 2400 颗极短的水花。8 秒一轮的推水（32/4），
/// 比白噪多一层「水量」，但同样不刺耳。
_Bus _buildWaterfall(int seed) {
  final bus = _createBus();
  final rngL = _Rng(seed);
  final rngR = _Rng(seed + 0x165667b1);
  final rngEvents = _Rng(seed + 2143);
  final pinkL = _PinkNoise();
  final pinkR = _PinkNoise();
  final lpBrightL = _OnePole(7000);
  final hpBrightL = _OnePole(240);
  final lpBrightR = _OnePole(7000);
  final hpBrightR = _OnePole(240);
  final lpBodyL = _OnePole(240);
  final lpBodyR = _OnePole(240);
  final lpDeep = _OnePole(80);
  var brown = 0.0;

  for (var chunk = 0; chunk < _kTotal; chunk += _kBlock) {
    final t = chunk / _kSampleRate;
    final swell = 0.86 + 0.14 * _sineCycle(t / 8 + 0.05);
    final end = math.min(_kTotal, chunk + _kBlock);
    for (var i = chunk; i < end; i++) {
      final wL = rngL.next() * 2 - 1;
      final wR = rngR.next() * 2 - 1;
      brown = (brown + 0.022 * wL) * 0.995;
      final pL = pinkL.next(wL);
      final pR = pinkR.next(wR);
      final brightL = lpBrightL.next(pL) - hpBrightL.next(pL);
      final brightR = lpBrightR.next(pR) - hpBrightR.next(pR);
      final bodyL = lpBodyL.next(pL);
      final bodyR = lpBodyR.next(pR);
      final deep = lpDeep.next(brown);
      bus.left[i] = brightL * 2.4 * swell + bodyL * 1.0 + deep * 1.5;
      bus.right[i] = brightR * 2.4 * swell + bodyR * 1.0 + deep * 1.5;
    }
  }

  // 水花：2400 颗极短的高频颗粒，叠在宽带上，让瀑布有「颗粒」而不是一条沙
  for (var g = 0; g < 2400; g++) {
    final at = rngEvents.next() * _kLoopSeconds;
    _addGrain(bus, rngEvents, at, 0.012 + rngEvents.next() * 0.022, 0.010 + rngEvents.next() * 0.014, 0.0015, 260 + rngEvents.next() * 160, 2400, 9000, rngEvents.next() * 2 - 1);
  }

  return bus;
}

/// 把一条单声道垫子摆到左右：右声道错开 3.5ms，混一点点——有宽度，不成回声。
class _Widener {
  _Widener(int size) : buffer = Float64List(size);
  final Float64List buffer;
  int index = 0;

  double next(double mono) {
    final delayed = buffer[index];
    buffer[index] = mono;
    index = (index + 1) % buffer.length;
    return mono * 0.94 + delayed * 0.14;
  }
}

/// 月光摇篮：
/// 四段和弦（每段 8 秒）用「带三次泛音的软垫」而不是三枚纯正弦 —— 有厚度，
/// 不嗡；16 枚琶音每 2 秒一枚，音色像手指轻点琴键。混响 0.3，房间是暖的。
_Bus _buildLullaby(int seed) {
  final bus = _createBus();
  final rng = _Rng(seed + 2269);
  const chords = <List<double>>[
    [220, 261.63, 329.63],
    [174.61, 220, 261.63],
    [196, 246.94, 293.66],
    [130.81, 196, 246.94],
  ];
  const segment = 8;
  final phase = <double>[0, 0, 0];
  final widener = _Widener((0.0035 * _kSampleRate).floor());
  // 一点极轻的「房间空气」：纯和弦容易闷成一块，留一条窄窄的高频底
  final rngAir = _Rng(seed + 313);
  final airPink = _PinkNoise();
  final airTop = _OnePole(4000);
  final airBottom = _OnePole(1200);

  for (var chunk = 0; chunk < _kTotal; chunk += _kBlock) {
    final breath = 0.86 + 0.14 * _sineCycle(chunk / _kSampleRate / 8 + 0.08);
    final end = math.min(_kTotal, chunk + _kBlock);
    for (var i = chunk; i < end; i++) {
      final t = i / _kSampleRate;
      final which = (t / segment).floor() % chords.length;
      final inSegment = t % segment;
      final fade = math.min(1.0, inSegment / 0.7) * math.min(1.0, (segment - inSegment) / 0.9);
      final chord = chords[which];
      var voice = 0.0;
      for (var n = 0; n < chord.length; n++) {
        phase[n] += chord[n] / _kSampleRate;
        final gain = 0.062 - n * 0.008;
        voice += (_sineCycle(phase[n]) +
                0.40 * _sineCycle(2 * phase[n] + 0.4 / (2 * math.pi)) +
                0.18 * _sineCycle(3 * phase[n] + 0.9 / (2 * math.pi))) *
            gain;
      }
      final white = rngAir.next() * 2 - 1;
      final pinkAir = airPink.next(white);
      final air = (airTop.next(pinkAir) - airBottom.next(pinkAir)) * 0.08;
      final pad = (voice + 0.010 * _sineCycle(t * 110) + air) * fade * breath;
      bus.left[i] = pad;
      bus.right[i] = widener.next(pad);
    }
  }

  // 琶音：一段很慢的摇篮旋律（16 枚 / 32 秒），每枚都带二次泛音
  const melody = <double>[
    523.25, 659.25, 783.99, 659.25, 440, 523.25, 659.25, 523.25,
    349.23, 440, 523.25, 440, 392, 493.88, 587.33, 493.88,
  ];
  for (var k = 0; k < melody.length; k++) {
    final pan = ((k % 3) - 1) * 0.45;
    _addTone(
      bus,
      k * 2 + 0.35 + rng.next() * 0.12,
      melody[k],
      0.040,
      2.6,
      1.9,
      pan,
      h2: 0.35,
      h3: 0.10,
      attack: 0.012,
    );
  }

  return bus;
}

/// 星子入梦：
/// 音乐盒的音色靠「基音 + 二次 + 三次 + 非整数泛音」撑起来，衰减比摇篮快；
/// 每 2 秒一枚，先有一声很小的机括「嗒」，再落音。底下只留一层极轻的暖垫。
_Bus _buildMusicbox(int seed) {
  final bus = _createBus();
  final rng = _Rng(seed + 2411);
  const notes = <double>[783.99, 987.77, 1174.66, 1318.51, 1046.5, 880];
  final widener = _Widener((0.0035 * _kSampleRate).floor());

  for (var i = 0; i < _kTotal; i++) {
    final t = i / _kSampleRate;
    // 暖垫用 293.66 / 392（D4/G4）：比 146Hz 更轻，不会把整段压成低鸣
    final pad = 0.007 * _sineCycle(t * 293.66) + 0.004 * _sineCycle(t * 392 + 0.2);
    bus.left[i] = pad;
    bus.right[i] = widener.next(pad);
  }

  for (var k = 0; k < 16; k++) {
    final at = k * 2 + 0.28 + rng.next() * 0.12;
    final note = notes[(k * 3) % notes.length];
    // 机括：一声 6ms 的金属轻响，落在音头前 40ms
    _addGrain(bus, rng, at - 0.04, 0.03, 0.006, 0.001, 380, 2200, 7000, (k % 2) * 0.4 - 0.2);
    _addTone(
      bus,
      at,
      note,
      0.125,
      2.4,
      3.1,
      ((k * 5) % 7) / 3.5 - 1,
      h2: 0.38,
      h3: 0.15,
      attack: 0.006,
    );
    // 非整数泛音（2.76 倍）只给一点，像簧片的「星芒」
    _addTone(bus, at, note * 2.76, 0.024, 1.4, 6.5, ((k * 3) % 5) / 2.5 - 1, attack: 0.004);
  }

  return bus;
}

/// 夜曲 · 低回：
/// Dm → Bb → F → C，每段 8 秒，四段低音垫叠到四次泛音，根音再低一个八度；
/// 10 枚慢句在 3.2 秒的间隔上，衰减长、声像轻移。整条几乎没有 1.2kHz 以上。
_Bus _buildNocturne(int seed) {
  final bus = _createBus();
  final rng = _Rng(seed + 2557);
  const chords = <List<double>>[
    [146.83, 174.61, 220],
    [116.54, 146.83, 174.61],
    [174.61, 220, 261.63],
    [130.81, 164.81, 196],
  ];
  const segment = 8;
  final phase = <double>[0, 0, 0];
  final widener = _Widener((0.0035 * _kSampleRate).floor());

  for (var chunk = 0; chunk < _kTotal; chunk += _kBlock) {
    final end = math.min(_kTotal, chunk + _kBlock);
    for (var i = chunk; i < end; i++) {
      final t = i / _kSampleRate;
      final which = (t / segment).floor() % chords.length;
      final inSegment = t % segment;
      final fade = math.min(1.0, inSegment / 0.9) * math.min(1.0, (segment - inSegment) / 1.0);
      final chord = chords[which];
      var voice = 0.0;
      for (var n = 0; n < chord.length; n++) {
        phase[n] += chord[n] / _kSampleRate;
        final gain = 0.055 - n * 0.010;
        voice += (_sineCycle(phase[n]) +
                0.26 * _sineCycle(2 * phase[n] + 0.35 / (2 * math.pi)) +
                0.13 * _sineCycle(3 * phase[n] + 0.85 / (2 * math.pi)) +
                0.06 * _sineCycle(4 * phase[n] + 1.3 / (2 * math.pi))) *
            gain;
      }
      final sub = _sineCycle(t * (chord[0] / 2)) * 0.030;
      final pad = (voice + sub) * fade;
      bus.left[i] = pad;
      bus.right[i] = widener.next(pad);
    }
  }

  const melody = <double>[196, 233.08, 261.63, 220, 174.61, 146.83, 261.63, 233.08, 196, 164.81];
  for (var k = 0; k < melody.length; k++) {
    final pan = ((k % 4) - 1.5) * 0.3;
    _addTone(
      bus,
      k * 3.2 + 0.5 + rng.next() * 0.3,
      melody[k],
      0.034,
      3.4,
      0.95,
      pan,
      h2: 0.18,
      h3: 0.06,
      attack: 0.03,
    );
  }

  return bus;
}

/// 一颗延迟线梳状滤波器：混响的骨架（带一阶阻尼）。
class _Comb {
  _Comb(int size, this.feedback, this.damping) : buffer = Float64List(size);
  final Float64List buffer;
  final double feedback;
  final double damping;
  int index = 0;
  double damped = 0;

  double process(double input) {
    final output = buffer[index];
    damped = output * (1 - damping) + damped * damping;
    buffer[index] = input + damped * feedback;
    index = (index + 1) % buffer.length;
    return output;
  }
}

/// 全通滤波器：把梳状的染色抹匀，混响才不像「回声」。
class _Allpass {
  _Allpass(int size) : buffer = Float64List(size);
  final Float64List buffer;
  final double feedback = 0.5;
  int index = 0;

  double process(double input) {
    final buffered = buffer[index];
    final output = -input + buffered;
    buffer[index] = input + buffered * feedback;
    index = (index + 1) % buffer.length;
    return output;
  }
}

/// 短混响：4 条梳状 + 2 条全通，左右两套延迟错开 —— 声场宽度靠它，
/// 混响量按曲目给（雨小、鸟鸣大、音乐盒中等）。
void _applyReverb(_Bus bus, double amount) {
  if (amount <= 0) return;
  final scale = _kSampleRate / 44100;
  final combL = <_Comb>[
    _Comb((1116 * scale).floor(), 0.68, 0.34),
    _Comb((1188 * scale).floor(), 0.66, 0.32),
    _Comb((1275 * scale).floor(), 0.64, 0.30),
    _Comb((1356 * scale).floor(), 0.62, 0.28),
  ];
  final combR = <_Comb>[
    _Comb((1139 * scale).floor(), 0.68, 0.34),
    _Comb((1211 * scale).floor(), 0.66, 0.32),
    _Comb((1298 * scale).floor(), 0.64, 0.30),
    _Comb((1381 * scale).floor(), 0.62, 0.28),
  ];
  final apL1 = _Allpass((225 * scale).floor());
  final apL2 = _Allpass((556 * scale).floor());
  final apR1 = _Allpass((248 * scale).floor());
  final apR2 = _Allpass((579 * scale).floor());

  for (var i = 0; i < _kTotal; i++) {
    final inL = bus.left[i];
    final inR = bus.right[i];
    var wetL = 0.0;
    var wetR = 0.0;
    for (var c = 0; c < 4; c++) {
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

/// 每条曲目的混响量：从「贴耳的屋檐」到「树林深处」的层次。
const Map<SleepRecipe, double> _kReverbAmount = <SleepRecipe, double>{
  SleepRecipe.rain: 0.18,
  SleepRecipe.ocean: 0.12,
  SleepRecipe.wind: 0.15,
  SleepRecipe.stream: 0.20,
  SleepRecipe.birds: 0.20,
  SleepRecipe.campfire: 0.18,
  SleepRecipe.crickets: 0.24,
  SleepRecipe.lullaby: 0.30,
  SleepRecipe.musicbox: 0.28,
  SleepRecipe.noise: 0.10,
  SleepRecipe.waterfall: 0.16,
  SleepRecipe.nocturne: 0.26,
};

/// 归一化：按 RMS 定响度，同时设峰值上限。
///
/// 只按峰值归一化时，稀疏的雨滴 / 鸟叫会把整段底噪一起拉响 —— 听感就是
/// 「沙沙声很大」。这里每条曲目都有自己的睡眠响度目标（ambient 垫在
/// 环境里，不能抢过正常听歌的响度），gain 再收一道 maxGain 上限。
void _normalize(_Bus bus, SleepRecipe recipe) {
  var peak = 0.0;
  var sumSq = 0.0;
  for (var i = 0; i < _kFrames; i++) {
    final l = bus.left[i];
    final r = bus.right[i];
    final abs = math.max(l.abs(), r.abs());
    if (abs > peak) peak = abs;
    sumSq += l * l + r * r;
  }
  final rms = math.sqrt(sumSq / (_kFrames * 2));

  var rmsTarget = 0.06;
  var peakLimit = 0.72;
  var maxGain = 1.8;
  switch (recipe) {
    case SleepRecipe.rain:
      rmsTarget = 0.075;
      peakLimit = 0.72;
      maxGain = 1.8;
    case SleepRecipe.ocean:
      rmsTarget = 0.070;
      peakLimit = 0.70;
      maxGain = 1.8;
    case SleepRecipe.wind:
      rmsTarget = 0.060;
      peakLimit = 0.70;
      maxGain = 1.9;
    case SleepRecipe.stream:
      rmsTarget = 0.080;
      peakLimit = 0.72;
      maxGain = 1.7;
    case SleepRecipe.birds:
      rmsTarget = 0.050;
      peakLimit = 0.72;
      maxGain = 2.1;
    case SleepRecipe.campfire:
      rmsTarget = 0.060;
      peakLimit = 0.62;
      maxGain = 1.8;
    case SleepRecipe.crickets:
      rmsTarget = 0.045;
      peakLimit = 0.68;
      maxGain = 2.2;
    case SleepRecipe.noise:
      rmsTarget = 0.095;
      peakLimit = 0.75;
      maxGain = 1.4;
    case SleepRecipe.waterfall:
      rmsTarget = 0.095;
      peakLimit = 0.75;
      maxGain = 1.4;
    case SleepRecipe.lullaby:
      rmsTarget = 0.052;
      peakLimit = 0.76;
      maxGain = 1.6;
    case SleepRecipe.musicbox:
      rmsTarget = 0.050;
      peakLimit = 0.76;
      maxGain = 2.0;
    case SleepRecipe.nocturne:
      rmsTarget = 0.060;
      peakLimit = 0.72;
      maxGain = 1.5;
  }

  var gain = peak > 0 ? peakLimit / peak : 1.0;
  if (rms > 0) {
    gain = math.min(gain, rmsTarget / rms);
  }
  gain = math.min(gain, maxGain);
  for (var i = 0; i < _kFrames; i++) {
    bus.left[i] = (bus.left[i] * gain).clamp(-1.0, 1.0);
    bus.right[i] = (bus.right[i] * gain).clamp(-1.0, 1.0);
  }
}

_Bus _buildBus(SleepRecipe recipe, double seed) {
  final rngSeed = (seed * 1000000).floor() + 17;
  switch (recipe) {
    case SleepRecipe.rain:
      return _buildRain(rngSeed);
    case SleepRecipe.ocean:
      return _buildOcean(rngSeed);
    case SleepRecipe.wind:
      return _buildWind(rngSeed);
    case SleepRecipe.lullaby:
      return _buildLullaby(rngSeed);
    case SleepRecipe.musicbox:
      return _buildMusicbox(rngSeed);
    case SleepRecipe.stream:
      return _buildStream(rngSeed);
    case SleepRecipe.birds:
      return _buildBirds(rngSeed);
    case SleepRecipe.campfire:
      return _buildCampfire(rngSeed);
    case SleepRecipe.crickets:
      return _buildCrickets(rngSeed);
    case SleepRecipe.nocturne:
      return _buildNocturne(rngSeed);
    case SleepRecipe.waterfall:
      return _buildWaterfall(rngSeed);
    case SleepRecipe.noise:
      return _buildNoise(rngSeed);
  }
}

_Bus _buildSamples(SleepRecipe recipe, double seed) {
  final bus = _buildBus(recipe, seed);
  _applyReverb(bus, _kReverbAmount[recipe]!);
  // 尾巴线性折回开头：out[i] 与 out[_kFrames + i] 是同一时刻的连续样本，
  // 折叠后最后一个样本（_kFrames-1）与第一个样本接得上，循环无「咔哒」。
  for (var i = 0; i < _kTailFrames; i++) {
    final w = i / _kTailFrames;
    bus.left[i] = bus.left[i] * w + bus.left[_kFrames + i] * (1 - w);
    bus.right[i] = bus.right[i] * w + bus.right[_kFrames + i] * (1 - w);
  }
  _normalize(bus, recipe);
  return bus;
}

/// 浮点立体声样本 → 16bit WAV 字节（PCM，44 字节头）。
Uint8List _encodeWav(_Bus bus) {
  final bytes = Uint8List(44 + _kFrames * 4);
  final view = ByteData.view(bytes.buffer);

  void writeString(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      view.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  writeString(0, 'RIFF');
  view.setUint32(4, bytes.length - 8, Endian.little);
  writeString(8, 'WAVE');
  writeString(12, 'fmt ');
  view.setUint32(16, 16, Endian.little);
  view.setUint16(20, 1, Endian.little);
  view.setUint16(22, 2, Endian.little);
  view.setUint32(24, _kSampleRate, Endian.little);
  view.setUint32(28, _kSampleRate * 4, Endian.little);
  view.setUint16(32, 4, Endian.little);
  view.setUint16(34, 16, Endian.little);
  writeString(36, 'data');
  view.setUint32(40, _kFrames * 4, Endian.little);

  var offset = 44;
  for (var i = 0; i < _kFrames; i++) {
    final left = bus.left[i].clamp(-1.0, 1.0);
    final right = bus.right[i].clamp(-1.0, 1.0);
    view.setInt16(offset, left < 0 ? (left * 0x8000).round() : (left * 0x7fff).round(), Endian.little);
    view.setInt16(offset + 2, right < 0 ? (right * 0x8000).round() : (right * 0x7fff).round(), Endian.little);
    offset += 4;
  }
  return bytes;
}

/// isolate 入口：只收一个 id，目录表在两边都有一份，传字符串最稳。
Uint8List generateSleepWavForId(String id) {
  final track = sleepTrackById(id);
  if (track == null) {
    throw StateError('未知的休眠曲目：$id');
  }
  return _encodeWav(_buildSamples(track.recipe, track.seed));
}

/// 助手声景缓存：**接口**。桌面实现在 `sleep_audio_cache_io.dart`（临时目录
/// `light_music_sleep/<id>-v7.wav`，文件名带版本号：声景配方改过之后旧缓存必须
/// 作废），Web 实现在 `sleep_audio_cache_web.dart`（内存 + Blob URL）。
///
/// 调用方只认 [fileFor]，拿到的字符串直接交给 [SleepAudioEngine.open]
/// （桌面是文件路径，Web 是资源引用，平台层各自换成可播放形态）。
abstract class SleepAudioCache {
  factory SleepAudioCache({Object? folderOverride}) =>
      createSleepAudioCache(folderOverride: folderOverride);

  /// 当前声景配方版本；改动 `_buildRain` / `_buildOcean` / `_buildWind`
  /// 等生成逻辑时同步 +1。
  static const String version = 'v7';

  /// 取一首声景的可播放来源（生成只做一次，复用同一份）。
  Future<String> fileFor(SleepTrack track);
}

/// 休眠声景播放内核：与电台 / 曲库各用一台 Player，三条链路互不打扰。
abstract class SleepAudioEngine {
  Future<bool> open(String path);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> setVolume(double value);
  Future<void> dispose();

  Stream<bool> get playingStream;
  Stream<bool> get loadingStream;
  Stream<String> get errorStream;

  bool get isPlaying;
}

class MediaKitSleepEngine implements SleepAudioEngine {
  Player? _player;
  bool _disposed = false;

  final _playing = StreamController<bool>.broadcast();
  final _loading = StreamController<bool>.broadcast();
  final _errors = StreamController<String>.broadcast();

  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _loadingSub;
  StreamSubscription<String>? _errorSub;

  Player _ensure() {
    final existing = _player;
    if (existing != null) return existing;
    final player = Player();
    _player = player;
    _playingSub = player.stream.playing.listen(
      (value) => _push(_playing, value),
    );
    _loadingSub = player.stream.buffering.listen(
      (value) => _push(_loading, value),
    );
    _errorSub = player.stream.error.listen((message) {
      if (MediaKitSleepEngine.isNonFatalNoise(message)) return;
      _push(_errors, message);
    });
    return player;
  }

  /// 本地 WAV 不该出这些，但 mpv 仍会为临时缓存报同样的日志。
  static bool isNonFatalNoise(String message) =>
      message.contains('Failed to create file cache') ||
      message.contains('Cache ended before') ||
      message.contains('Failed to recognize file format');

  @override
  Future<bool> open(String path) async {
    if (_disposed) return false;
    try {
      final player = _ensure();
      // 桌面传入的是临时文件路径，Web 传入的是资源引用：平台层统一换成
      // media_kit 能开的来源（file URI / Blob URL）。
      await player.open(Media(platformPlayableUri(path)), play: false);
      // 32 秒的循环要无缝接上，交给 mpv 的 playlist loop
      await player.setPlaylistMode(PlaylistMode.loop);
      return true;
    } catch (error) {
      _push(_errors, error.toString());
      return false;
    }
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    try {
      await _ensure().play();
    } catch (error) {
      _push(_errors, error.toString());
    }
  }

  @override
  Future<void> pause() async {
    // 还没开过任何一条声景时不创建内核：tune() 起手会先 pause 一次让位，
    // 这一步不该顺手把 mpv 拉起来。
    final player = _player;
    if (_disposed || player == null) return;
    try {
      await player.pause();
    } catch (_) {
      // 暂停失败没有可操作的东西，静默
    }
  }

  @override
  Future<void> stop() async {
    final player = _player;
    if (_disposed || player == null) return;
    try {
      await player.stop();
    } catch (_) {
      // 同上
    }
  }

  @override
  Future<void> setVolume(double value) async {
    final player = _player;
    if (_disposed || player == null) return;
    try {
      await player.setVolume(value * 100);
    } catch (_) {
      // 同上
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _playingSub?.cancel();
    await _loadingSub?.cancel();
    await _errorSub?.cancel();
    try {
      await _player?.dispose();
    } catch (_) {
      // 原生实例释放失败不反过来打断收尾
    }
    _player = null;
    await _playing.close();
    await _loading.close();
    await _errors.close();
  }

  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<bool> get loadingStream => _loading.stream;
  @override
  Stream<String> get errorStream => _errors.stream;
  @override
  bool get isPlaying => _player?.state.playing ?? false;

  void _push<T>(StreamController<T> controller, T value) {
    if (_disposed || controller.isClosed) return;
    controller.add(value);
  }
}

/// 可脚本化的替身：组件测试注入它，既不开原生库、也不写临时文件。
class FakeSleepEngine implements SleepAudioEngine {
  final List<String> calls = <String>[];

  bool failNextOpen = false;

  final _playing = StreamController<bool>.broadcast();
  final _loading = StreamController<bool>.broadcast();
  final _errors = StreamController<String>.broadcast();

  bool _playingValue = false;
  bool _disposed = false;

  void emitPlaying(bool value) {
    _playingValue = value;
    _push(_playing, value);
  }

  void emitLoading(bool value) => _push(_loading, value);

  void emitError(String message) => _push(_errors, message);

  @override
  Future<bool> open(String path) async {
    calls.add('open:$path');
    if (failNextOpen) {
      failNextOpen = false;
      _push(_errors, 'wav unavailable');
      return false;
    }
    return true;
  }

  @override
  Future<void> play() async {
    calls.add('play');
    emitPlaying(true);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    emitPlaying(false);
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    emitPlaying(false);
  }

  @override
  Future<void> setVolume(double value) async {
    calls.add('volume:${value.toStringAsFixed(2)}');
  }

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    if (_disposed) return;
    _disposed = true;
    await _playing.close();
    await _loading.close();
    await _errors.close();
  }

  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<bool> get loadingStream => _loading.stream;
  @override
  Stream<String> get errorStream => _errors.stream;
  @override
  bool get isPlaying => _playingValue;

  void _push<T>(StreamController<T> controller, T value) {
    if (_disposed || controller.isClosed) return;
    controller.add(value);
  }
}
