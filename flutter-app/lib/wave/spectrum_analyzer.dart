// lib/wave/spectrum_analyzer.dart
//
// 频谱计算核心：PCM → 帧表。**纯 Dart**，桌面 / 移动 / Web 共用。
//
// 为什么单独一个文件：桌面那条管线（`spectrum_pipeline.dart`）跑在 compute
// isolate 里，Web 那条（`spectrum_pipeline_web.dart`）跑在主线程 —— 两边的
// 「解码」完全不同（一边 audio_decoder 平台通道，一边 Web Audio 的
// decodeAudioData），但「解码之后怎么切窗、算 FFT、折 64 段、抽 128 点包络」
// 必须是同一套算法，否则同一首歌在两端画出来的频谱会不一样，Web 端会变成
// 又一个「看着像频谱的假货」。所以算法只写这一份，两边都 import 它。
//
// 这一份不许出现 `dart:io` / `dart:isolate` / 平台通道：它要被 Web 编译。
//
// 分片（[SpectrumAnalyzer.analyzeNext]）是为 Web 准备的：整轨 4000+ 帧在主
// 线程一口气算会把界面冻住一两秒，Web 侧每算 N 槽就 `await` 让出一次；桌面
// isolate 里直接 [SpectrumAnalyzer.analyzeAll]，语义完全一样 —— 平滑状态
// 跨片延续，分片不会让接缝处的频段跳一下。
import 'dart:math' as math;
import 'dart:typed_data';

import 'spectrum_table.dart';

/// 幅度谱 → AnalyserNode 的 0..255 字节语义
/// （getByteFrequencyData：dB 域 minDecibels=-90 / maxDecibels=-15 线性映射）。
/// 独立函数便于测试。
int dbToByte(double dB) {
  const minDb = -90.0;
  const maxDb = -15.0;
  final t = (dB - minDb) / (maxDb - minDb);
  return clampi((t * 255).round(), 0, 255);
}

int clampi(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

double clampd(double v, double lo, double hi) =>
    v < lo ? lo : (v > hi ? hi : v);

/// 就地基数-2 FFT（原地、零分配）。
///
/// 为什么不继续用 `package:fft`：它的 `FFT.Transform` 每帧都要把 2048 个
/// double 逐个包成 `Complex` 对象、再递归拆成子列表，一首 4 分钟的曲目
///（每 50ms 一帧 → 4000+ 帧，且原实现每槽算两次）实测要 60s 以上。频谱要
/// 「跟着音乐动」，就得在用户打开歌词页后的几秒内算完 —— 这条路线走不通。
/// 就地实现只借用两块 Float64List，一帧 2048 点约 0.1ms。
///
/// [re]/[im] 长度必须相等且为 2 的幂；返回时两块缓冲里就是变换结果。
void fftInPlace(Float64List re, Float64List im) {
  final n = re.length;
  // 位反转置换。
  var j = 0;
  for (var i = 1; i < n; i++) {
    var bit = n >> 1;
    while ((j & bit) != 0) {
      j ^= bit;
      bit >>= 1;
    }
    j |= bit;
    if (i < j) {
      final tr = re[i];
      re[i] = re[j];
      re[j] = tr;
      final ti = im[i];
      im[i] = im[j];
      im[j] = ti;
    }
  }
  // 蝶形：len 从 2 涨到 n。
  for (var len = 2; len <= n; len <<= 1) {
    final half = len >> 1;
    final angle = -2 * math.pi / len;
    final wRe = math.cos(angle);
    final wIm = math.sin(angle);
    for (var base = 0; base < n; base += len) {
      var curRe = 1.0;
      var curIm = 0.0;
      for (var k = 0; k < half; k++) {
        final aRe = re[base + k];
        final aIm = im[base + k];
        final bRe = re[base + k + half];
        final bIm = im[base + k + half];
        final tRe = bRe * curRe - bIm * curIm;
        final tIm = bRe * curIm + bIm * curRe;
        re[base + k] = aRe + tRe;
        im[base + k] = aIm + tIm;
        re[base + k + half] = aRe - tRe;
        im[base + k + half] = aIm - tIm;
        final nextRe = curRe * wRe - curIm * wIm;
        curIm = curRe * wIm + curIm * wRe;
        curRe = nextRe;
      }
    }
  }
}

/// 一帧表的增量分析器：把整段 PCM 切 50ms 槽、逐槽挑「能量最大的候选窗」，
/// 算谱、折带、抽包络。
///
/// 用法：
///   桌面：`SpectrumAnalyzer(...).analyzeAll()` 一次算完；
///   Web：`while (!done) { analyzeNext(200); await Future.delayed(...); }`
///        —— 分片只影响「什么时候算完」，不影响结果。
class SpectrumAnalyzer {
  SpectrumAnalyzer({
    required this.pcm,
    required this.sampleRate,
    this.startMs = 0,
  }) : framesPerBin = sampleRate * kFrameMs ~/ 1000 {
    final slots = pcm.length < kFrameSize
        ? 0
        : ((pcm.length - kFrameSize) ~/ framesPerBin + 1);
    slotCount = slots;
    bands = Uint8List(slots * kBandCount);
    wave = Int8List(slots * kWavCount);

    // Hann 窗（逐字公式，预生成一次）。
    _window = Float64List(kFrameSize);
    for (var n = 0; n < kFrameSize; n++) {
      _window[n] = 0.5 * (1 - math.cos(2 * math.pi * n / (kFrameSize - 1)));
    }

    _binCount = kFrameSize ~/ 2;
    _fftRe = Float64List(kFrameSize);
    _fftIm = Float64List(kFrameSize);
    _byteBuf = Uint8List(_binCount);
    _smooth = Float64List(_binCount);

    // readBands 折叠的预计算（与帧无关）：bin 索引 + tilt。
    final binWidth = sampleRate / kFrameSize;
    final maxBin = clampi((10000 / binWidth).round(), 8, _binCount - 1);
    _maxBin = maxBin;
    _bandBins = Uint16List(kBandCount);
    _bandTilts = Float64List(kBandCount);
    for (var i = 0; i < kBandCount; i++) {
      final t = i / (kBandCount - 1);
      _bandBins[i] = clampi(math.pow(maxBin, t).round(), 1, maxBin);
      _bandTilts[i] = 0.78 + 0.72 * t;
    }
    _slotBands = Uint8List(kBandCount);
    _slotWave = Int8List(kWavCount);
  }

  /// 单声道 16bit PCM（多声道由调用方先折成单声道）。
  final Int16List pcm;
  final int sampleRate;

  /// 这段 PCM 在曲目时间轴上的起点（ms）；整轨恒 0，窗口表是段起点。
  final int startMs;

  /// 每个 50ms 槽的样本数（44.1k → 2205）。
  final int framesPerBin;

  late final int slotCount;
  late final Uint8List bands;
  late final Int8List wave;

  late final Float64List _window;
  late final int _binCount;
  late final int _maxBin;
  late final Float64List _fftRe;
  late final Float64List _fftIm;
  late final Uint8List _byteBuf;
  late final Float64List _smooth;
  late final Uint16List _bandBins;
  late final Float64List _bandTilts;
  late final Uint8List _slotBands;
  late final Int8List _slotWave;

  int _nextSlot = 0;
  double _energy = 0;

  /// 是否所有槽都算完了。
  bool get done => _nextSlot >= slotCount;

  /// 已算好的槽数（分片时用来判断进度）。
  int get resolvedSlots => _nextSlot;

  /// 接着算最多 [maxSlots] 个槽，返回这次真的算了几槽（算完返回 0）。
  int analyzeNext(int maxSlots) {
    if (maxSlots <= 0) return 0;
    var done = 0;
    while (done < maxSlots && _nextSlot < slotCount) {
      _analyzeSlot(_nextSlot);
      _nextSlot += 1;
      done += 1;
    }
    return done;
  }

  /// 一次算完（桌面 isolate 路径）。
  void analyzeAll() {
    while (!done) {
      analyzeNext(slotCount - _nextSlot);
    }
  }

  /// 生成帧表。只覆盖已算好的槽（[analyzeAll] 之后就是全曲）。
  SpectrumFrameTable toTable() {
    final frames = _nextSlot;
    return SpectrumFrameTable(
      sampleRate: sampleRate,
      frameMs: kFrameMs,
      frameCount: frames,
      bands: frames == slotCount
          ? bands
          : Uint8List.sublistView(bands, 0, frames * kBandCount),
      wave: frames == slotCount
          ? wave
          : Int8List.sublistView(wave, 0, frames * kWavCount),
      startMs: startMs,
    );
  }

  // —— 内部：与 spectrum_pipeline.dart 里原 `computeSpectrumSync` 逐字一致 ——

  /// 加窗 + 窗内能量。**不做 FFT**：候选帧比较只需要能量，先筛出来再算谱。
  ///
  /// PCM 归一化到 [-1,1]（AnalyserNode 的字节语义是 float 域 dB 映射——直接
  /// 喂 int16 会整体抬高 ~90dB 令全段饱和）。
  void _windowFrame(int start) {
    _energy = 0;
    for (var n = 0; n < kFrameSize; n++) {
      final idx = start + n;
      final s = idx < pcm.length ? pcm[idx] : 0;
      final w = _window[n] * (s / 32768.0);
      _fftRe[n] = w;
      _fftIm[n] = 0;
      _energy += w * w;
    }
  }

  /// 对当前窗做 FFT，把幅度谱按 AnalyserNode 的 0..255 语义填进 byteBuf。
  ///
  /// **必须先归一化**：Hann 相干增益 0.5 × 单边谱系数 2/N → 满幅正弦的峰
  /// 幅度等于 `kFrameSize / 4`，除以它才是「满幅 ≈ 0dB」的同量纲数值
  ///（AnalyserNode.getFloatFrequencyData 就是这个量纲）。直接拿未归一化的
  /// |X[k]| 取 dB，相当于把整条 dB 轴抬高 20log10(N/4) ≈ +54dB：-90..-15
  /// 的映射窗里所有真实分量（连旁瓣和噪声底）都被顶到 255 饱和，折完的
  /// 64 段一起贴在 0.6~1.0，频谱的形状与起伏全被压平。
  void _analyzeFrame(int start) {
    _windowFrame(start);
    fftInPlace(_fftRe, _fftIm);
    const double norm = kFrameSize / 4;
    for (var k = 0; k < _binCount; k++) {
      final re = _fftRe[k];
      final im = _fftIm[k];
      final mag = math.sqrt(re * re + im * im);
      _byteBuf[k] = dbToByte(20 * math.log(mag / norm + 1e-9) / math.ln10);
    }
  }

  /// 跨帧一阶时间平滑，等价 AnalyserNode 的 `smoothingTimeConstant = 0.78`。
  ///
  /// 分析器每 16.7ms 回调一次、系数 0.78，时间常数 τ ≈ 75ms；我们入库帧是
  /// 50ms 一帧，等 τ 的系数 = exp(-50/75) ≈ 0.47。没有这层平滑时，20fps 的
  /// 真实频段会一跳一跳（比 React 的 60fps 采样粗得多）。
  ///
  /// **只在「获胜帧」上平滑**：候选帧扫描只走 [_windowFrame]（不要谱数据），
  /// 不会推进平滑状态，实际入库的数据不会被污染。
  void _smoothSpectrum() {
    const double keep = 0.47;
    for (var k = 0; k < _binCount; k++) {
      _smooth[k] = _smooth[k] * keep + _byteBuf[k] * (1 - keep);
    }
  }

  void _foldBands() {
    for (var i = 0; i < kBandCount; i++) {
      final bin = _bandBins[i];
      final hi = bin + 1 > _maxBin ? _maxBin : bin + 1;
      final value = math.max(_smooth[bin], _smooth[hi]);
      final tilt = _bandTilts[i];
      final out = clampd(math.pow(value / 255, 1.35) * tilt * 1.05, 0.02, 1.0);
      _slotBands[i] = (out * 255).round();
    }
  }

  void _foldWave(int frameStart) {
    // 获胜帧的 2048 点窗 → 128 点：每 16 样本块取「abs 最大样本」的带符号
    // 值（峰谷包络：绝对值峰值及其真实极性）→ int8。
    const chunk = kFrameSize ~/ kWavCount; // 16
    for (var i = 0; i < kWavCount; i++) {
      var best = 0;
      var bestAbs = -1;
      final base = frameStart + i * chunk;
      for (var j = 0; j < chunk; j++) {
        final idx = base + j;
        final s = idx < pcm.length ? pcm[idx] : 0;
        final a = s.abs();
        if (a > bestAbs) {
          bestAbs = a;
          best = s;
        }
      }
      _slotWave[i] = clampi((best / 32768 * 127).round(), -128, 127);
    }
  }

  /// 算第 [slot] 槽：在槽内扫候选起点（hop=1024）挑能量最大者，再算它。
  ///
  /// hop=1024（23.22ms @44.1k），入库帧对齐 50ms（2205 样本）：每个 50ms 槽内
  /// 扫 hop 帧（槽头 0 与 1024 两个候选起点，视口 2048）取「能量最大者」入库。
  void _analyzeSlot(int slot) {
    final slotStart = slot * framesPerBin;
    var bestEnergy = -1.0;
    var bestStart = -1;
    for (var off = 0; off + 1 < kFrameSize; off += kHop) {
      final start = slotStart + off;
      if (start >= pcm.length) break;
      _windowFrame(start);
      if (bestStart < 0 || _energy > bestEnergy) {
        bestEnergy = _energy;
        bestStart = start;
      }
    }
    if (bestStart < 0) {
      // 尾巴槽视口完全溢出——用补零窗口（_windowFrame 对越界补 0）当获胜帧。
      bestStart = slotStart;
    }
    // 只给获胜帧算一遍谱：候选帧扫描不做 FFT（原来每槽两次 FFT，
    // 加上 `package:fft` 每次都要建 2048 个 Complex 对象，4 分钟一首要
    // 60s+；换成就地基数-2 + 单次谱，实测降到秒级）。
    _analyzeFrame(bestStart);
    // 时间平滑只在这里推进（候选帧扫描不能改平滑状态）。
    _smoothSpectrum();
    _foldBands();
    _foldWave(bestStart);
    bands.setRange(slot * kBandCount, (slot + 1) * kBandCount, _slotBands);
    wave.setRange(slot * kWavCount, (slot + 1) * kWavCount, _slotWave);
  }
}

/// 便捷入口：整段 PCM 一次算完（桌面 isolate 用；Web 想分片请直接用
/// [SpectrumAnalyzer]）。
SpectrumFrameTable computeSpectrumFromSamples(
  Int16List pcm,
  int sampleRate, {
  int startMs = 0,
}) {
  final analyzer = SpectrumAnalyzer(
    pcm: pcm,
    sampleRate: sampleRate,
    startMs: startMs,
  );
  analyzer.analyzeAll();
  return analyzer.toTable();
}
