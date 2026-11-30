// lib/wave/spectrum_pipeline_web.dart
//
// 频谱管线的 Web 实现：**浏览器里真正算频谱**（以前这里是恒 null 的占位）。
//
// 桌面那条管线依赖两样浏览器拿不到的东西 ——
//   1. `audio_decoder` 的平台通道（Android / Windows 的原生解码器）；
//   2. `compute`（后台 isolate）做 FFT。
// Web 换成：Web Audio 的 `decodeAudioData`（浏览器自带解码器，MP3 / AAC /
// FLAC / OGG / WAV 都能解）拿 Float32 PCM，再喂给**同一份**
// `spectrum_analyzer.dart`（切窗 / 2048 点 Hann / 基数-2 FFT / 折 64 段 /
// 128 点包络）。所以两端画出来的频谱形状一致，不同的只是「谁解码」。
//
// 三件事与桌面不同，都在这里兜住：
//   1. **没有 isolate**。整轨 4000+ 帧在主线程一口气算会冻界面 0.4~1s，所以
//      整轨走分片（每片 [kSlotsPerSlice] 槽，`await` 一次让出事件循环）；窗口
//      只有 160~400 槽（16~40ms），一次算完。
//   2. **没有 mtime**。桌面缓存指纹是 `path|mtime|size`；Web 的 ref 里已经带了
//      导入时算的 sha1 前 8 位（`webdata/audio/<digest>/<名字>`），ref 本身就是
//      稳定的内容指纹 → `web|<ref>` 哈希成文件名（见 [_webCacheName]）。
//   3. **字节不再只属于本次会话**。音频字节在导入时落 IndexedDB 音频库
//      （`light_music_audio`），刷新后 `platformBytesSync` 仍然是 null（音频
//      不预热进内存，一首无损几十 MB），但 `_decode` 会改走异步的
//      `platformReadBytes` 把整首懒读出来解一次 —— 只在这一刻占内存，解完就放。
//       `.bin` 走平台文件层写进 `light_music_assets`，刷新后 `cached()` 直接
//      命中，频谱照样是真的、且零解码。
import 'dart:async';
import 'dart:collection';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../core/platform_files.dart';
import 'spectrum_analyzer.dart';
import 'spectrum_source.dart';
import 'spectrum_table.dart';

/// 整轨分片粒度：一次让出前算多少槽。
///
/// 一帧 2048 点 FFT ≈ 0.1ms，120 槽约 12ms —— 比 16.7ms 一帧的预算短，
/// 界面不会觉得卡；4 分钟 4000+ 槽也就 30 多次让出。
const int kSlotsPerSlice = 120;

/// 会话内缓存的解码 PCM 上限（首）。一首 4 分钟 48k 单声道 Int16 ≈ 23MB，
/// 留两首够「听完切回去」的场景，再多就压不住内存了。
const int kMaxCachedPcm = 2;

/// 会话内缓存的帧表上限（首）。每首 ≈ 768KB（4000 帧 × 192B）。
const int kMaxCachedTables = 3;

/// 一段解码好的整轨 PCM：单声道 16bit + 真实采样率。
///
/// 采样率不归一化到 44100：`decodeAudioData` 会把音频重采样到 AudioContext
/// 的采样率（Chrome 常见 48k），按 `buffer.sampleRate` 算帧步长才是 50ms 一槽
/// —— 写死 44100 会让 48k 源音乐 30 秒漂出半秒。
class _WebPcm {
  const _WebPcm(this.samples, this.sampleRate);

  final Int16List samples;
  final int sampleRate;
}

class SpectrumPipeline implements SpectrumWindowSource {
  SpectrumPipeline({required this.cacheDirectory});

  /// 桌面是 `$dataDirectory/spectrum`；Web 上 `$dataDirectory` = `webdata`，
  /// 缓存文件落在 IndexedDB 的 `webdata/spectrum/<hash>.bin`。
  final String cacheDirectory;

  /// 解码好的 PCM（LRU）：窗口请求与整轨请求共用，避免同一首歌解三遍。
  final LinkedHashMap<String, _WebPcm> _pcms = LinkedHashMap<String, _WebPcm>();

  /// 已解析的帧表（LRU）：先给内存，再给 IndexedDB。
  final LinkedHashMap<String, SpectrumFrameTable> _tables =
      LinkedHashMap<String, SpectrumFrameTable>();

  /// 正在解码的 ref → future（同一首歌的两段窗口并发时不重复 decode）。
  final Map<String, Future<_WebPcm?>> _decoding = <String, Future<_WebPcm?>>{};

  /// 解码失败过的 ref：同一会话不再重试（浏览器解码器对坏文件只会一直失败，
  /// 每次重试都要几百毫秒）。
  final Set<String> _decodeFailed = <String>{};

  /// 正在跑的整轨任务（同一首歌重复 request 时复用）。
  final Map<String, Future<SpectrumFrameTable?>> _pendingFull =
      <String, Future<SpectrumFrameTable?>>{};

  /// 整轨任务的世代号：新歌 request 一进来，旧的分片循环在下一片就退出，
  /// 不再抢主线程（状态层的 generation 只能丢弃结果，丢不掉 CPU）。
  int _fullSeq = 0;

  @override
  Future<SpectrumFrameTable?> cached(String trackKey, String audioPath) async {
    final mem = _tables[audioPath];
    if (mem != null) {
      _touchTable(audioPath, mem);
      return mem;
    }
    final table = await SpectrumFrameTable.loadFrom(_cachePath(audioPath));
    if (table == null) return null;
    _touchTable(audioPath, table);
    return table;
  }

  @override
  Future<SpectrumFrameTable?> request(
    String trackKey,
    String audioPath, {
    bool prioritize = false,
  }) {
    final mem = _tables[audioPath];
    if (mem != null) {
      _touchTable(audioPath, mem);
      return Future<SpectrumFrameTable?>.value(mem);
    }
    final pending = _pendingFull[audioPath];
    if (pending != null) return pending;
    final future = _requestFull(audioPath);
    _pendingFull[audioPath] = future;
    unawaited(
      future.whenComplete(() {
        _pendingFull.remove(audioPath);
      }),
    );
    return future;
  }

  Future<SpectrumFrameTable?> _requestFull(String audioPath) async {
    try {
      final cached = await this.cached('', audioPath);
      if (cached != null) return cached;
      final pcm = await _pcmFor(audioPath);
      if (pcm == null) return null;

      final token = ++_fullSeq;
      final analyzer = SpectrumAnalyzer(
        pcm: pcm.samples,
        sampleRate: pcm.sampleRate,
      );
      while (!analyzer.done) {
        // 被新歌顶掉：这一片算完就收手（结果也不会被状态层采用）。
        if (token != _fullSeq) return null;
        analyzer.analyzeNext(kSlotsPerSlice);
        await Future<void>.delayed(Duration.zero);
      }
      final table = analyzer.toTable();
      if (table.frameCount == 0) return null;
      _touchTable(audioPath, table);
      try {
        await table.saveTo(_cachePath(audioPath));
      } catch (_) {
        // 落缓存失败不影响本次显示（下次再算一遍而已）。
      }
      return table;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<SpectrumFrameTable?> requestWindow(
    String trackKey,
    String audioPath, {
    required int startMs,
    required int endMs,
    bool prioritize = false,
  }) async {
    if (startMs < 0 || endMs <= startMs) return null;
    final pcm = await _pcmFor(audioPath);
    if (pcm == null) return null;
    final sr = pcm.sampleRate;
    final from = (startMs * sr) ~/ 1000;
    final to = math.min(pcm.samples.length, (endMs * sr) ~/ 1000);
    if (from >= to || to - from < kFrameSize) return null;
    // 零拷贝切片：分析器只读，`Int16List.sublistView` 不复制内存。
    final seg = Int16List.sublistView(pcm.samples, from, to);
    final analyzer = SpectrumAnalyzer(
      pcm: seg,
      sampleRate: sr,
      startMs: startMs,
    );
    // 8s 窗口 ≈ 160 槽 ≈ 16ms，一步算完不冻界面。
    analyzer.analyzeAll();
    final table = analyzer.toTable();
    return table.frameCount == 0 ? null : table;
  }

  /// 拿整轨 PCM：内存 → 正在解 → 新解。
  Future<_WebPcm?> _pcmFor(String ref) {
    final hit = _pcms.remove(ref);
    if (hit != null) {
      _pcms[ref] = hit;
      return Future<_WebPcm?>.value(hit);
    }
    final pending = _decoding[ref];
    if (pending != null) return pending;
    if (_decodeFailed.contains(ref)) {
      return Future<_WebPcm?>.value(null);
    }
    final future = _decode(ref).then<_WebPcm?>((pcm) {
      if (pcm == null) return null;
      _touchPcm(ref, pcm);
      return pcm;
    });
    _decoding[ref] = future;
    unawaited(
      future.whenComplete(() {
        _decoding.remove(ref);
      }),
    );
    return future;
  }

  /// Web Audio 解码：字节 → AudioBuffer → 单声道 Int16。
  ///
  /// 内存表命中就直接用（本次会话导入的曲目）；刷新后内存表是空的，改从
  /// IndexedDB 音频库**异步整读**一次。整读只发生在「要算这首歌的谱」这一刻，
  /// 解完 PCM 留在 `_pcms` LRU 里（最多两首），音频字节本身不常驻。
  Future<_WebPcm?> _decode(String ref) async {
    final bytes = platformBytesSync(ref) ?? await platformReadBytes(ref);
    if (bytes == null || bytes.isEmpty) return null;
    web.AudioContext? ctx;
    try {
      ctx = web.AudioContext();
      final buffer = await ctx.decodeAudioData(_toArrayBuffer(bytes)).toDart;
      return _flatten(buffer);
    } catch (_) {
      // 只有「字节在、却解不开」才记失败：下一次同一 ref 不再重试。
      // 字节读不出来（还没落库 / 已被浏览器回收）不记，留给恢复后重试。
      _decodeFailed.add(ref);
      return null;
    } finally {
      try {
        ctx?.close().toDart.ignore();
      } catch (_) {
        // 关不掉只是占一个 suspened context，不影响结果。
      }
    }
  }

  /// 多声道按平均折单声道，Float32 [-1,1] → Int16。
  ///
  /// 与桌面 `_parseWavPcm` 的折法一致（平均而不是取首通道），否则两端频谱
  /// 的低频段会不一样。
  _WebPcm? _flatten(web.AudioBuffer buffer) {
    final channels = buffer.numberOfChannels;
    final length = buffer.length;
    if (channels <= 0 || length <= 0) return null;
    final mono = Float32List(length);
    for (var c = 0; c < channels; c++) {
      final channel = buffer.getChannelData(c).toDart;
      final n = channel.length < length ? channel.length : length;
      for (var i = 0; i < n; i++) {
        mono[i] += channel[i];
      }
    }
    final gain = channels > 1 ? 1.0 / channels : 1.0;
    final samples = Int16List(length);
    for (var i = 0; i < length; i++) {
      final v = mono[i] * gain * 32768.0;
      samples[i] = v <= -32768.0 ? -32768 : (v >= 32767.0 ? 32767 : v.round());
    }
    final sr = buffer.sampleRate.round();
    return sr <= 0 ? null : _WebPcm(samples, sr);
  }

  /// 字节 → JS ArrayBuffer。
  ///
  /// `decodeAudioData` 只认 ArrayBuffer；如果 `Uint8List` 是别人缓冲区上的
  /// 一段视图（offset ≠ 0），直接 `.buffer` 会把前后无关字节一起交给解码器，
  /// 所以先规范化成「独占整块」。
  JSArrayBuffer _toArrayBuffer(Uint8List bytes) {
    final full =
        bytes.offsetInBytes == 0 &&
        bytes.lengthInBytes == bytes.buffer.lengthInBytes;
    final normalized = full ? bytes : Uint8List.fromList(bytes);
    return normalized.buffer.toJS;
  }

  String _cachePath(String ref) => '$cacheDirectory/${_webCacheName(ref)}.bin';

  void _touchPcm(String ref, _WebPcm pcm) {
    _pcms.remove(ref);
    _pcms[ref] = pcm;
    while (_pcms.length > kMaxCachedPcm) {
      _pcms.remove(_pcms.keys.first);
    }
  }

  void _touchTable(String ref, SpectrumFrameTable table) {
    _tables.remove(ref);
    _tables[ref] = table;
    while (_tables.length > kMaxCachedTables) {
      _tables.remove(_tables.keys.first);
    }
  }
}

/// Web 端的缓存文件名：32 位安全哈希（`web|<ref>` → 8 位 hex）。
///
/// 为什么不复用桌面的 [`spectrumCacheName`]：它是 64 位 FNV-1a，而 dart2js
/// 里 `int` 是 IEEE double —— 64 位乘法每步都会丢精度（只剩十几位有效），
/// 几首曲目就可能撞名，然后读到别人的 `.bin`（频谱串歌）。这里只用
/// 「乘以小于 2^47 的因子 + 取模」：所有中间值 < 2^53，VM 与 Web 逐位一致。
/// 32 位对几十首曲目的碰撞概率可以忽略；就算真撞了，`fromBin` 的头校验也
/// 只是读到一张「格式合法但属于别曲」的表 —— 概率约 2^-32。
String _webCacheName(String ref) {
  var h = 0x811C9DC5;
  for (final unit in 'web|$ref'.codeUnits) {
    h = (h + unit * 0x9E3779B1) % 0xFFFFFFFF;
    h = (h + (h % 977) * 0x85EBCA6B) % 0xFFFFFFFF;
  }
  h = (h + (h % 65521) * 0x27D4EB2F) % 0xFFFFFFFF;
  return h.toRadixString(16).padLeft(8, '0');
}
