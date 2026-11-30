// lib/wave/spectrum_pipeline.dart
//
// M3 Task 8：离线频谱管线（spec §10.1）。
//
// 管线（两段式，MethodChannel 只能跑在主 isolate）：
//   主 isolate：SpectrumPipeline.request
//     → await AudioDecoder.convertToWav（平台通道，**只能在主 isolate**；
//       compute 的 isolate 里没有插件宿主，调了就 MissingPluginException）
//     → File.readAsBytesSync 读出 WAV 字节（纯 IO，isolate 无关）
//   compute isolate：computeSpectrumSync
//     → 解析 WAV 头 + 16bit PCM → Hann 窗分帧 → fft 包幅度谱
//       → readBands 64 段折叠 + 128 点峰谷包络 → SpectrumFrameTable
//   回主 isolate：写 spectrum/<trackKey>.bin 缓存。
//
// 缓存帧格式（spec §10.1 逐字）：头 = 魔数 'LSPC' + 版本 1 + sampleRate +
// frameMs + bandCount + waveCount + frameCount，共 20 字节；每帧
// bands 64×uint8 + wave 128×int8 = 192 字节。**头实际 20B 而非 spec 行文里
// 的「16 字节头」——spec 同一行枚举的七个字段加起来就是 20B（4+2+4+2+2+2+4），
// 「16 字节」是行文笔误，此处以字段清单为准；kBinHeaderSize 记录真实头长，
// 读取端按它校验，不按「16」。
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audio_decoder/audio_decoder.dart';
import 'package:flutter/foundation.dart';

import 'spectrum_analyzer.dart';
import 'spectrum_source.dart';
import 'spectrum_table.dart';

// —— 帧表模型与源接口在纯 Dart 文件里（Web 端也要用这三份）——
// spectrum_table.dart：常量 + SpectrumFrameTable（读写缓存走平台文件层）
// spectrum_source.dart：SpectrumSource / SpectrumWindowSource 接口
// spectrum_analyzer.dart：切窗 / FFT / 折带 / 包络（纯 Dart，Web 端共用同一份）
//
// 这里顺手 re-export 三份，保持改造前「import 本文件就能拿到模型与接口」的
// 用法不变（测试与老调用点不必逐个改 import）。
//
// 本文件是桌面 / 移动的实现：audio_decoder 平台通道 + compute isolate + FFT。
// Web 上是 spectrum_pipeline_web.dart（Web Audio 解码 + 同一套分析器，见
// wave/spectrum.dart 的条件导出）。
export 'spectrum_analyzer.dart';
export 'spectrum_source.dart';
export 'spectrum_table.dart';

/// 缓存 key 指纹：'$path|$mtimeMs|$size'。
/// mtimeMs/size 缺省时从 File.statSync 读（stat 失败或路径不存在记 -1，
/// 仍能成指纹——不存在的文件指纹稳定，不会反复触发重算）。
String spectrumFingerprint(String path, {int? mtimeMs, int? size}) {
  var m = mtimeMs;
  var s = size;
  if (m == null || s == null) {
    try {
      final st = File(path).statSync();
      if (st.type == FileSystemEntityType.notFound) {
        m ??= -1;
        s ??= -1;
      } else {
        m ??= st.modified.millisecondsSinceEpoch;
        s ??= st.size;
      }
    } on FileSystemException {
      m ??= -1;
      s ??= -1;
    }
  }
  return '$path|$m|$s';
}

/// 缓存文件名：指纹哈希（FNV-1a 64 → hex）。路径含非法文件名字符也不炸。
String spectrumCacheName(String fingerprint) {
  const mask = 0xFFFFFFFFFFFFFFFF;
  var h = 0xCBF29CE484222325 & mask;
  for (final cu in fingerprint.codeUnits) {
    h ^= cu & mask;
    h = (h * 0x100000001B3) & mask;
  }
  return h.toRadixString(16).padLeft(16, '0');
}

/// 纯计算核心：WAV(PCM/16bit) → 帧表。
///
/// 真正的切窗 / FFT / 折带 / 包络在 `spectrum_analyzer.dart`
///（[computeSpectrumFromSamples]，纯 Dart，Web 端用同一份算法）。这里只剩
///「读盘 + 解析 WAV 头」，因为两端的解码路径完全不同：桌面走 audio_decoder
/// 平台通道，Web 走 Web Audio 的 decodeAudioData。
///
/// 采样率**从 WAV 头里读**，不再写死 44100：分段解析走 `trimAudio`，它按源
/// 采样率出 WAV（48k 的 FLAC/MP3 很常见），如果强行按 44100 算，帧步长会偏，
/// 30 秒就能漂出半秒。帧长 2048 点在不同采样率下时长略有差别（46.4ms @44.1k、
/// 42.7ms @48k），但入库帧仍按 50ms 槽对齐，视觉上无差别。
///
/// [startMs] 是这段 WAV 在曲目时间轴上的起点；整轨解析传 0。
SpectrumFrameTable computeSpectrumSync(String wavPath, {int startMs = 0}) {
  final bytes = File(wavPath).readAsBytesSync();
  final pcmFile = _parseWavPcm(bytes);
  return computeSpectrumFromSamples(
    pcmFile.samples,
    pcmFile.sampleRate,
    startMs: startMs,
  );
}

/// 解析出来的 PCM：单声道 16bit 样本 + 源采样率。
class _WavPcm {
  const _WavPcm(this.samples, this.sampleRate);
  final Int16List samples;
  final int sampleRate;
}

/// 解析标准 44 字节 RIFF 头 + 16bit PCM（decode_probe 的 _parseWav 泛化版）。
///
/// 与旧实现的两点差别，都是为了接住 `trimAudio` 的分段输出：
///   * **不要求 44100**——采样率从 WAV 头读（48k 源很常见）；
///   * 多声道按**平均**折成单声道，而不是求和。求和会把 0dBFS 立体声
///     直接顶到 2 倍满幅再削平，频谱整体比整轨路径亮一截，切换那一下
///     会看到「突然变亮」。convertToWav 的 mono 混音也是平均。
_WavPcm _parseWavPcm(Uint8List bytes) {
  if (bytes.length < 44) {
    throw const FormatException('WAV 太短：无合法 RIFF 头');
  }
  if (ascii.decode(bytes.sublist(0, 4)) != 'RIFF' ||
      ascii.decode(bytes.sublist(8, 12)) != 'WAVE') {
    throw const FormatException('WAV：非 RIFF/WAVE');
  }
  final bd = ByteData.sublistView(bytes);
  final audioFormat = bd.getUint16(20, Endian.little);
  final channels = bd.getUint16(22, Endian.little);
  final sr = bd.getUint32(24, Endian.little);
  final bitsPerSample = bd.getUint16(34, Endian.little);
  // convertToWav / trimAudio 输出恒为 PCM(1)/16bit；防呆：非 PCM 头直接拒。
  if (audioFormat != 1) {
    throw const FormatException('WAV：audioFormat 非 PCM（预期已归一化为 16bit PCM）');
  }
  if (bitsPerSample != 16) {
    throw const FormatException('WAV：预期 16bit（trimAudio/convertToWav 输出）');
  }
  if (channels <= 0 || sr <= 0) {
    throw FormatException('WAV：非法声道/采样率（$channels/$sr）');
  }
  // data chunk（标准布局在 offset 36）；头里自带 data 长度。
  const dataHeaderAt = 36;
  if (ascii.decode(bytes.sublist(dataHeaderAt, dataHeaderAt + 4)) != 'data') {
    throw const FormatException('WAV：data chunk 不在标准位置');
  }
  final declared = bd.getUint32(dataHeaderAt + 4, Endian.little);
  final dataSize = math.min(declared, bytes.length - (dataHeaderAt + 8));
  final sampleCount = dataSize ~/ 2 ~/ channels;
  final out = Int16List(sampleCount);
  for (var i = 0; i < sampleCount; i++) {
    var acc = 0;
    for (var c = 0; c < channels; c++) {
      final off = dataHeaderAt + 8 + (i * channels + c) * 2;
      acc += bd.getInt16(off, Endian.little);
    }
    out[i] = (acc / channels).round();
  }
  return _WavPcm(out, sr);
}

/// 带串行队列的入口：主 isolate 侧（平台通道只能在这跑）。
class SpectrumPipeline implements SpectrumWindowSource {
  SpectrumPipeline({required this.cacheDirectory});

  /// '$dataDirectory/spectrum'。
  final String cacheDirectory;

  final Queue<_Job> _queue = Queue();
  bool _draining = false;

  /// 窗口请求的紧急通道：和整轨任务**并行**跑。
  ///
  /// Windows 的 MediaFoundation 对 FLAC 的 seek 会从头解到目标位置，60s 处的
  /// 20s 窗口实测要 1.7s。如果窗口排在同一队列里，切歌时新歌首段就得等上一首
  /// 的整轨解码跑完（几秒），又回到「先假后真」。分开跑后新歌首段约 0.5s 就能
  /// 出真谱，旧任务的结果反正会按 generation 丢弃。
  final Queue<_Job> _queueUrgent = Queue();

  /// 测试/调试用的队列快照（trackKey 顺序，队首在前）。
  List<String> get queueSnapshot => _queue.map((j) => j.trackKey).toList();

  /// 当前缓存中的帧表（命中时直接读，不排队；trackKey 与指纹同源冗余）。
  @override
  Future<SpectrumFrameTable?> cached(String trackKey, String audioPath) {
    // trackKey 不参与缓存定位（缓存名 = 指纹哈希），保留入参对齐 request。
    final name = spectrumCacheName(spectrumFingerprint(audioPath));
    return SpectrumFrameTable.loadFrom('$cacheDirectory/$name.bin');
  }

  /// 请求帧表：缓存命中（指纹一致）直接读；否则串行排队重算（compute）。
  /// [prioritize] 为 true（当前曲目）时插队到队首。
  /// 返回 null = 解码失败（调用方走装饰回退），不抛。
  @override
  Future<SpectrumFrameTable?> request(
    String trackKey,
    String audioPath, {
    bool prioritize = false,
  }) {
    final completer = Completer<SpectrumFrameTable?>();
    _queue.add(_Job(
      kind: _JobKind.full,
      trackKey: trackKey,
      audioPath: audioPath,
      completer: completer,
    ));
    if (prioritize && _queue.length > 1) {
      final job = _queue.removeLast();
      _queue.addFirst(job);
    }
    _drain();
    return completer.future;
  }

  /// 解一段 [startMs, endMs) 的窗口表（不读整轨缓存，直接 trimAudio）。
  ///
  /// 窗口任务走紧急通道（见 [_queueUrgent]），与整轨任务、以及与旧曲目尚未
  /// 结束的旧窗口都并行；[prioritize] 只影响排队顺序（新歌首段排到队首）。
  @override
  Future<SpectrumFrameTable?> requestWindow(
    String trackKey,
    String audioPath, {
    required int startMs,
    required int endMs,
    bool prioritize = false,
  }) {
    final completer = Completer<SpectrumFrameTable?>();
    _queueUrgent.add(_Job(
      kind: _JobKind.window,
      trackKey: trackKey,
      audioPath: audioPath,
      completer: completer,
      startMs: startMs,
      endMs: endMs,
    ));
    if (prioritize && _queueUrgent.length > 1) {
      final job = _queueUrgent.removeLast();
      _queueUrgent.addFirst(job);
    }
    _drainUrgent();
    return completer.future;
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    try {
      while (_queue.isNotEmpty) {
        final job = _queue.removeFirst();
        SpectrumFrameTable? table;
        try {
          table = await _runJob(job);
        } catch (_) {
          table = null; // 任何失败 → null（装饰回退），不外抛。
        }
        if (!job.completer.isCompleted) job.completer.complete(table);
      }
    } finally {
      _draining = false;
    }
  }

  /// 窗口任务**并发**跑，不排队。
  ///
  /// 同一首歌的两段窗口由 [SpectrumState] 顺序 await，正常只跑一个；真正的
  /// 并发来自「上一首的窗口还没解完，用户已经切歌」——这时新歌首段必须马上
  /// 开跑，不能排在旧窗口（Windows 上 20s 窗口要 1.7s）后面。
  void _drainUrgent() {
    while (_queueUrgent.isNotEmpty) {
      final job = _queueUrgent.removeFirst();
      unawaited(_runUrgentJob(job));
    }
  }

  Future<void> _runUrgentJob(_Job job) async {
    SpectrumFrameTable? table;
    try {
      table = await _runJob(job);
    } catch (_) {
      table = null;
    }
    if (!job.completer.isCompleted) job.completer.complete(table);
  }

  Future<SpectrumFrameTable?> _runJob(_Job job) {
    if (job.kind == _JobKind.window) return _runWindowJob(job);
    return _runFullJob(job);
  }

  Future<SpectrumFrameTable?> _runFullJob(_Job job) async {
    final cacheDir = Directory(cacheDirectory);
    if (!cacheDir.existsSync()) cacheDir.createSync(recursive: true);

    // —— 缓存命中路径 ——
    final fingerprint = spectrumFingerprint(job.audioPath);
    final cachePath = '$cacheDirectory/${spectrumCacheName(fingerprint)}.bin';
    final hit = await SpectrumFrameTable.loadFrom(cachePath);
    if (hit != null) return hit;

    // —— 重算路径 ——
    // 1) 主 isolate：convertToWav（MethodChannel 不能进 compute isolate）。
    final tmpDir = await Directory.systemTemp.createTemp('lspc-');
    final wavPath = '${tmpDir.path}${Platform.pathSeparator}pcm.wav';
    try {
      final impl = _audioDecoderOverride ?? defaultSpectrumAudioDecoder;
      await impl(job.audioPath, wavPath);
      // 2) compute isolate：纯计算 WAV → 帧表（compute 回调必须顶层/static；
      //    只传 Map，函数体是纯 IO + 算术，无平台依赖）。
      final table = await compute(
        _computeSpectrumJob,
        <String, Object?>{'wavPath': wavPath, 'startMs': 0},
      );
      // 3) 主 isolate：落盘。
      await table.saveTo(cachePath);
      return table;
    } finally {
      try {
        tmpDir.deleteSync(recursive: true);
      } on FileSystemException {
        // 临时目录清不掉不影响结果。
      }
    }
  }

  /// 分段重算路径：trimAudio 只解一小段 → compute 算这一段的帧。
  Future<SpectrumFrameTable?> _runWindowJob(_Job job) async {
    final startMs = job.startMs;
    final endMs = job.endMs;
    if (startMs < 0 || endMs <= startMs) return null;
    final tmpDir = await Directory.systemTemp.createTemp('lspc-win-');
    final wavPath = '${tmpDir.path}${Platform.pathSeparator}seg.wav';
    try {
      final impl = _trimDecoderOverride ?? defaultSpectrumTrimDecoder;
      await impl(
        job.audioPath,
        wavPath,
        Duration(milliseconds: startMs),
        Duration(milliseconds: endMs),
      );
      final table = await compute(
        _computeSpectrumJob,
        <String, Object?>{'wavPath': wavPath, 'startMs': startMs},
      );
      // 空表（读到文件尾之后 / 解码尾段全是缺帧）→ null，调用方判定为末尾。
      return table.frameCount == 0 ? null : table;
    } finally {
      try {
        tmpDir.deleteSync(recursive: true);
      } on FileSystemException {
        // 临时目录清不掉不影响结果。
      }
    }
  }
}

/// compute 的入口：Map 参数在 isolate 间可安全传递。
SpectrumFrameTable _computeSpectrumJob(Map<String, Object?> args) {
  return computeSpectrumSync(
    args['wavPath']! as String,
    startMs: (args['startMs'] as int?) ?? 0,
  );
}

enum _JobKind { full, window }

class _Job {
  _Job({
    required this.kind,
    required this.trackKey,
    required this.audioPath,
    required this.completer,
    this.startMs = 0,
    this.endMs = 0,
  });

  final _JobKind kind;
  final String trackKey;
  final String audioPath;
  final Completer<SpectrumFrameTable?> completer;
  final int startMs;
  final int endMs;
}

/// audio_decoder 的调用缝：[SpectrumPipeline] 的 convertToWav 走这里。
/// 单元测试注入 fake（平台通道在 `flutter test` 里无宿主，MissingPluginException）；
/// 生产缺省走 [defaultSpectrumAudioDecoder]（真插件）。
typedef SpectrumAudioDecoder = Future<String> Function(
    String inputPath, String outputPath);

/// 真实现：主 isolate 调 audio_decoder 插件（平台通道），
/// 输出归一化 44100Hz / mono / 16bit WAV。
Future<String> defaultSpectrumAudioDecoder(
    String inputPath, String outputPath) {
  return AudioDecoder.convertToWav(
    inputPath,
    outputPath,
    sampleRate: kTargetSampleRate,
    channels: 1,
    bitDepth: 16,
  );
}

/// 测试注入点：替换 [SpectrumPipeline] 里 convertToWav 的实现
/// （传 null 恢复真实现）。
void setSpectrumAudioDecoderForTest(SpectrumAudioDecoder? impl) {
  _audioDecoderOverride = impl;
}

SpectrumAudioDecoder? _audioDecoderOverride;

/// 分段解码的调用缝：`trimAudio` 只解 [start, end) 这一段时间。
///
/// 与 [SpectrumAudioDecoder] 分开注入：单测要分别验「整轨缓存路径」和
/// 「分段渐进路径」，一个 fake 管两条路会互相干扰。
typedef SpectrumTrimDecoder = Future<String> Function(
  String inputPath,
  String outputPath,
  Duration start,
  Duration end,
);

/// 真实现：按源采样率/声道输出 16bit WAV。采样率不在这里归一化 ——
/// [computeSpectrumSync] 会读 WAV 头，按真实采样率算帧步长。
Future<String> defaultSpectrumTrimDecoder(
  String inputPath,
  String outputPath,
  Duration start,
  Duration end,
) {
  return AudioDecoder.trimAudio(inputPath, outputPath, start, end);
}

/// 测试注入点：替换 [SpectrumPipeline] 里 trimAudio 的实现
/// （传 null 恢复真实现）。
void setSpectrumTrimDecoderForTest(SpectrumTrimDecoder? impl) {
  _trimDecoderOverride = impl;
}

SpectrumTrimDecoder? _trimDecoderOverride;
