// lib/wave/spectrum_table.dart
//
// 频谱缓存帧表：**纯 Dart 模型**，不含任何平台 IO。
//
// 这个文件被 Web 端直接编译（`spectrum_pipeline_web.dart` 的实现为空，但
// `SpectrumFrameTable` 这个模型仍要给 UI / 状态层用），所以这里不许出现
// `dart:io`、`dart:isolate`、平台通道或 64 位整数常量 —— 读 / 写缓存统一走
// `core/platform_files.dart`（桌面 = 文件，Web = 内存 + IndexedDB）。
//
// 缓存帧格式（spec §10.1 逐字）：头 = 魔数 'LSPC' + 版本 + sampleRate +
// frameMs + bandCount + waveCount + frameCount，共 20 字节；每帧
// bands 64×uint8 + wave 128×int8 = 192 字节。**头实际 20B 而非 spec 行文里
// 的「16 字节头」——spec 同一行枚举的七个字段加起来就是 20B（4+2+4+2+2+2+4），
// 「16 字节」是行文笔误，此处以字段清单为准；kBinHeaderSize 记录真实头长，
// 读取端按它校验，不按「16」。
import 'dart:convert';
import 'dart:typed_data';

import '../core/platform_files.dart';

/// FFT 帧长（spec §10.1）。
const int kFrameSize = 2048;
/// Hann 窗 hop（≈23.2ms @44100；入库帧对齐 50ms，见下）。
const int kHop = 1024;
/// 折叠段数（缓存帧格式）。
const int kBandCount = 64;
/// 时域包络点数（缓存帧格式）。
const int kWavCount = 128;
/// 缓存头字节数（'LSPC'4 + ver2 + sr4 + frameMs2 + bands2 + wave2 + frames4）。
const int kBinHeaderSize = 20;
/// 每帧负载字节数（64×uint8 + 128×int8）。
const int kFrameBytes = kBandCount + kWavCount;
/// 解码目标采样率（convertToWav 归一化输出）。
const int kTargetSampleRate = 44100;
/// 入库帧对齐周期（ms，spec §10.1「每 50ms 一帧」）。
const int kFrameMs = 50;
/// 缓存魔数。
const String kBinMagic = 'LSPC';
/// 缓存格式版本。
///
/// 2：把 `computeSpectrumSync` 的幅度谱改成**归一化**语义（除以
/// `kFrameSize / 4`，即 Hann 相干增益 0.5 × 单边谱 2/N）。版本 1 的缓存是
/// 未归一化的原始 |X[k]|，dB 整体高出约 +54dB，所有频段一起被打到饱和
///（实测旧缓存的 64 段均值全在 0.64~0.69、段间形状差 < 0.08），画出来就是
/// 一条「不动的一整面格子」——用户看到的「假频谱」正是这批缓存。
/// 旧文件仍会被当成未命中（[SpectrumFrameTable.fromBin] 按版本拒收），
/// 下次播放同一首时按同指纹路径重算覆盖。
const int kBinVersion = 2;

/// 缓存帧表：解析结果，读取端按 positionSeconds 插值取帧。
class SpectrumFrameTable {
  const SpectrumFrameTable({
    required this.sampleRate,
    required this.frameMs,
    required this.frameCount,
    required this.bands,
    required this.wave,
    this.startMs = 0,
  });

  /// PCM 采样率（整轨表恒为 44100；分段表可能是源采样率，48k 等）。
  final int sampleRate;
  /// 入库帧周期 ms（恒为 50）。
  final int frameMs;
  /// 入库帧数（每帧 64 bands + 128 wave 点）。
  final int frameCount;
  /// frameCount × 64，uint8。
  final Uint8List bands;
  /// frameCount × 128，int8（时域峰谷包络）。
  final Int8List wave;

  /// 本表第 0 帧对应的曲目时间轴偏移（ms）。
  ///
  /// 整轨表恒为 0；分段解析出的「窗口表」用它把帧号映射回真实进度 ——
  /// WaveSource 取帧时先减掉它，再按 [frameMs] 找帧。缓存只存整轨表，
  /// 所以这个字段不进 .bin 头（[fromBin] 读出来永远是 0）。
  final int startMs;

  /// 本表最后一帧之后的时间轴位置（ms，开区间）。
  int get endMs => startMs + frameCount * frameMs;

  /// 起始进度（秒）。
  double get startSeconds => startMs / 1000.0;

  /// 结束进度（秒，开区间）。
  double get endSeconds => endMs / 1000.0;

  /// 当前进度是否落在本表覆盖范围内。
  ///
  /// [toleranceSeconds] 给边界留一点余量：WaveClock 允许领跑音频最多
  /// 1.25s，而相邻两段解码在接缝处可能差一两帧，不留余量会在接缝上
  /// 闪一帧装饰波形。
  bool covers(double positionSeconds, {double toleranceSeconds = 0}) {
    if (frameCount <= 0) return false;
    return positionSeconds >= startSeconds - toleranceSeconds &&
        positionSeconds <= endSeconds + toleranceSeconds;
  }

  /// 追加一段**更靠后**的分段表（首段 0~8s、后续 8~28s…）。
  ///
  /// 段与段之间允许最多 [maxGapMs] 的空档（trimAudio 按同步帧切，接缝处
  /// 可能丢几十毫秒的样本），缺口用前一段的最后一帧补齐 —— 一帧 50ms，
  /// 视觉上完全看不出。起点不连续（seek 到远处 / 倒着回来）时调用方应该
  /// 直接换表（rebase），不要调这里。
  SpectrumFrameTable append(SpectrumFrameTable next, {int maxGapMs = 600}) {
    if (next.frameMs != frameMs || next.startMs < startMs) {
      throw ArgumentError('分段表无法追加：frameMs 不一致或起点倒退');
    }
    final gapMs = next.startMs - endMs;
    if (gapMs < -frameMs || gapMs > maxGapMs) {
      throw ArgumentError('分段表缺口 $gapMs ms 超出可补范围');
    }
    final gapFrames = gapMs <= 0 ? 0 : (gapMs / frameMs).round();
    final total = frameCount + gapFrames + next.frameCount;
    final newBands = Uint8List(total * kBandCount);
    final newWave = Int8List(total * kWavCount);
    newBands.setRange(0, bands.length, bands);
    newWave.setRange(0, wave.length, wave);
    if (gapFrames > 0 && frameCount > 0) {
      final lastRow = (frameCount - 1) * kBandCount;
      final lastWaveRow = (frameCount - 1) * kWavCount;
      for (var g = 0; g < gapFrames; g++) {
        final dst = (frameCount + g) * kBandCount;
        newBands.setRange(
          dst,
          dst + kBandCount,
          newBands.sublist(lastRow, lastRow + kBandCount),
        );
        final dstWave = (frameCount + g) * kWavCount;
        newWave.setRange(
          dstWave,
          dstWave + kWavCount,
          newWave.sublist(lastWaveRow, lastWaveRow + kWavCount),
        );
      }
    }
    final nextOffset = (frameCount + gapFrames) * kBandCount;
    newBands.setRange(nextOffset, nextOffset + next.bands.length, next.bands);
    final nextWaveOffset = (frameCount + gapFrames) * kWavCount;
    newWave.setRange(
      nextWaveOffset,
      nextWaveOffset + next.wave.length,
      next.wave,
    );
    return SpectrumFrameTable(
      sampleRate: next.sampleRate,
      frameMs: frameMs,
      frameCount: total,
      bands: newBands,
      wave: newWave,
      startMs: startMs,
    );
  }

  /// 从缓存字节反序列化。头校验（魔数 LSPC、版本、字段一致、长度自洽）
  /// 失败返回 null，调用方走重算/装饰回退。
  static SpectrumFrameTable? fromBin(Uint8List bytes) {
    if (bytes.length < kBinHeaderSize) return null;
    final magic = ascii.decode(bytes.sublist(0, 4), allowInvalid: false);
    if (magic != kBinMagic) return null;
    final bd = ByteData.sublistView(bytes);
    final version = bd.getUint16(4, Endian.little);
    if (version != kBinVersion) return null;
    final sampleRate = bd.getUint32(6, Endian.little);
    final frameMs = bd.getUint16(10, Endian.little);
    final bandCount = bd.getUint16(12, Endian.little);
    final waveCount = bd.getUint16(14, Endian.little);
    final frameCount = bd.getUint32(16, Endian.little);
    if (sampleRate <= 0 || frameMs <= 0 || bandCount == 0 || waveCount == 0) {
      return null;
    }
    final need = kBinHeaderSize + frameCount * (bandCount + waveCount);
    if (bytes.length != need) return null;
    final bands = Uint8List.sublistView(
      bytes,
      kBinHeaderSize,
      kBinHeaderSize + frameCount * bandCount,
    );
    final wave = Int8List.sublistView(
      bytes,
      kBinHeaderSize + frameCount * bandCount,
      need,
    );
    return SpectrumFrameTable(
      sampleRate: sampleRate,
      frameMs: frameMs,
      frameCount: frameCount,
      bands: bands,
      wave: wave,
    );
  }

  /// 序列化为缓存字节（头小端）。
  ///
  /// 只允许整轨表：缓存头里没有 startMs，窗口表落盘后会被读成「从 0 开始」，
  /// 帧号整体错位。分段解析在覆盖整轨后先把段拼成 startMs=0 的表再落盘。
  Uint8List toBin() {
    if (startMs != 0) {
      throw StateError('窗口帧表（startMs=$startMs）不能落缓存');
    }
    final out = BytesBuilder();
    out.add(ascii.encode(kBinMagic));
    final bd = ByteData(16);
    bd.setUint16(0, kBinVersion, Endian.little);
    bd.setUint32(2, sampleRate, Endian.little);
    bd.setUint16(6, frameMs, Endian.little);
    bd.setUint16(8, bandCountOf(this), Endian.little);
    bd.setUint16(10, waveCountOf(this), Endian.little);
    bd.setUint32(12, frameCount, Endian.little);
    out.add(bd.buffer.asUint8List());
    out.add(bands);
    out.add(Uint8List.view(wave.buffer, wave.offsetInBytes, wave.length));
    return out.toBytes();
  }

  /// 原子落盘（桌面 .tmp + rename，Web 一次 IndexedDB put；都避免读到半截缓存）。
  Future<void> saveTo(String path) async {
    await platformWriteBytesAt(path, toBin());
  }

  /// 读缓存；头校验失败 / IO 失败返回 null（调用方重算或走装饰回退）。
  static Future<SpectrumFrameTable?> loadFrom(String path) async {
    try {
      final bytes = await platformReadBytes(path);
      if (bytes == null) return null;
      return fromBin(bytes);
    } catch (_) {
      return null;
    }
  }
}

// 字段一致性取值（fromBin 已校验一致，这里只是序列化时的口径）。
int bandCountOf(SpectrumFrameTable t) {
  final n = t.frameCount == 0 ? 0 : t.bands.length ~/ t.frameCount;
  return n > 0 ? n : kBandCount;
}

int waveCountOf(SpectrumFrameTable t) {
  final n = t.frameCount == 0 ? 0 : t.wave.length ~/ t.frameCount;
  return n > 0 ? n : kWavCount;
}
