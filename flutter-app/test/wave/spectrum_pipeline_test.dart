// test/wave/spectrum_pipeline_test.dart
//
// M3 Task 8：离线频谱管线测试（spec §10.1）。
// 真解码（audio_decoder 平台通道）在 `flutter test` 无宿主，管线入口的
// convertToWav 缝隙注入 fake（直接写合成 WAV）；纯计算核心 computeSpectrumSync
// 是纯 Dart，直测真跑。
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/wave/spectrum_pipeline.dart';

/// 合成 WAV：44100Hz/mono/16bit，固定 4 秒——前 1 秒 440Hz、后 3 秒静音。
/// 返回字节（标准 44B RIFF 头）。
const double amplitude = 0.5;
const int freq = 440;

Uint8List synthWav() {
  const totalSamples = 4 * 44100;
  const toneSamples = 1 * 44100;
  const freq = 440.0;
  const amplitude = 0.5;
  const sr = 44100;
  final data = BytesBuilder();
  for (var i = 0; i < totalSamples; i++) {
    final v = i < toneSamples
        ? (amplitude *
                32767 *
                math.sin(2 * math.pi * freq * i / sr))
            .round()
        : 0;
    data.add([v & 0xFF, (v >> 8) & 0xFF]);
  }
  final pcm = data.takeBytes();
  final header = BytesBuilder();
  void u32(int v) =>
      header.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
  void u16(int v) => header.add([v & 0xFF, (v >> 8) & 0xFF]);
  header.add('RIFF'.codeUnits);
  u32(36 + pcm.length);
  header.add('WAVE'.codeUnits);
  header.add('fmt '.codeUnits);
  u32(16);
  u16(1); // PCM
  u16(1); // mono
  u32(sr);
  u32(sr * 2);
  u16(2);
  u16(16);
  header.add('data'.codeUnits);
  u32(pcm.length);
  return Uint8List.fromList([...header.takeBytes(), ...pcm]);
}

/// 合成 **48000Hz / 16bit** 的 2 秒正弦 WAV（声道数和幅度可调）。
///
/// 用于钉「采样率从 WAV 头读 + 立体声按平均折单声道」：trimAudio 的分段输出
/// 就是源采样率、源声道，48k 的 FLAC/MP3 在曲库里很常见。测试拿「立体声」
/// 与「同幅单声道」两张表的谱值对比：平均折法两者应一致，求和会高出一档。
Uint8List synthWav48k({int channels = 2, double amplitude = 0.05}) {
  const sr = 48000;
  const seconds = 2;
  final data = BytesBuilder();
  for (var i = 0; i < sr * seconds; i++) {
    final v =
        (amplitude * 32767 * math.sin(2 * math.pi * 440 * i / sr)).round();
    for (var c = 0; c < channels; c++) {
      data.add([v & 0xFF, (v >> 8) & 0xFF]);
    }
  }
  final pcm = data.takeBytes();
  final header = BytesBuilder();
  void u32(int v) =>
      header.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
  void u16(int v) => header.add([v & 0xFF, (v >> 8) & 0xFF]);
  header.add('RIFF'.codeUnits);
  u32(36 + pcm.length);
  header.add('WAVE'.codeUnits);
  header.add('fmt '.codeUnits);
  u32(16);
  u16(1); // PCM
  u16(channels);
  u32(sr);
  u32(sr * channels * 2);
  u16(channels * 2);
  u16(16);
  header.add('data'.codeUnits);
  u32(pcm.length);
  return Uint8List.fromList([...header.takeBytes(), ...pcm]);
}

/// 3 帧窗口表：整张表的值都是 [value]，起点 [startMs]。
SpectrumFrameTable _window(int startMs, int frames, int value) {
  final bands = Uint8List(frames * 64)..fillRange(0, frames * 64, value);
  final wave = Int8List(frames * 128)..fillRange(0, frames * 128, value);
  return SpectrumFrameTable(
    sampleRate: 44100,
    frameMs: 50,
    frameCount: frames,
    bands: bands,
    wave: wave,
    startMs: startMs,
  );
}

/// 与 lib 侧 dbToByte 相同的映射，测试用它换算期望值。
int expectDbToByte(double dB) {
  const minDb = -90.0;
  const maxDb = -15.0;
  final t = (dB - minDb) / (maxDb - minDb);
  return ((t * 255).round()).clamp(0, 255);
}

void main() {
  late Directory tmp;
  late File wavFile; // 4 秒：前 1 秒 440Hz、后 3 秒静音

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('lspc-test-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    wavFile = File('${tmp.path}/tone.wav')..writeAsBytesSync(synthWav());
  });

  test('computeSpectrumSync：帧数 ≈ 80（±2）+ 头字段', () {
    final t = computeSpectrumSync(wavFile.path);
    // 4s → 4000 样本/50ms 槽 2205 → 期望 80（尾槽补零视口内）。
    expect(t.frameCount, inInclusiveRange(78, 82),
        reason: '4000/2205 ≈ 80，±2 容差');
    expect(t.sampleRate, 44100);
    expect(t.frameMs, 50);
    expect(t.bands.length, t.frameCount * 64);
    expect(t.wave.length, t.frameCount * 128);
  });

  test('computeSpectrumSync：440Hz 峰段显著高于两端；静音段贴 0.02 下限', () {
    final t = computeSpectrumSync(wavFile.path);
    // 第一帧（440Hz 主能量）。对数折叠下 440Hz 落在 bin 20-21 →
    // 464^t = 20 → t ≈ 0.488 → 段 30-31（不是「低段」——对数轴上 440Hz
    // 在 0~10kHz 的中点附近）。峰段应显著高于两端（Hann 旁瓣 + 0.02 下限）。
    final f0 = t.bands.sublist(0, 64);
    final peakAvg = _avg(f0.sublist(28, 34));
    final lowAvg = _avg(f0.sublist(0, 8));
    final highAvg = _avg(f0.sublist(56, 64));
    expect(peakAvg, greaterThan(lowAvg * 1.5),
        reason: '440Hz 的峰段（对数轴中段）应显著高于低频端');
    expect(peakAvg, greaterThan(highAvg * 1.5),
        reason: '峰段应显著高于高频端（高频只有 Hann 旁瓣）');
    expect(peakAvg, greaterThan(60), reason: '0.5 幅度正弦的峰段字节值应可观');

    // 静音段（后 3 秒，帧 ≥ 20）：折叠公式 out ≥ 0.02 下限 → uint8 ≥ 5。
    final silent = t.bands.sublist(40 * 64, 60 * 64);
    for (final v in silent) {
      expect(v, lessThanOrEqualTo(8),
          reason: '静音帧 pow(≈0/255,1.35)*tilt*1.05 贴 0.02 下限 → ≤8');
      expect(v, greaterThanOrEqualTo(5), reason: '下限 0.02*255≈5.1 → ≥5');
    }
    // 静音段时域包络全 0。
    final silentWave = t.wave.sublist(40 * 128, 60 * 128);
    expect(silentWave.every((v) => v == 0), isTrue);
  });

  test('computeSpectrumSync：归一化回归——纯音不该把 64 段整体顶到饱和', () {
    final t = computeSpectrumSync(wavFile.path);
    // 用第 5 帧（时间平滑已收敛）看稳态。
    final f5 = t.bands.sublist(5 * 64, 6 * 64);
    final lowEnd = _avg(f5.sublist(0, 16));
    final highEnd = _avg(f5.sublist(40, 64));
    final peak = f5.reduce((a, b) => a > b ? a : b);
    // 旧实现：|X[k]| 未归一化，dB 整体 +54dB → 连 Hann 旁瓣与噪声底都贴到
    // 映射窗高位，低频端均值实测 135（0.53），64 段一起挤在 130~255。
    // 归一化后：440Hz 谱线只在段 30-31，其余应接近 0.02 下限。
    expect(lowEnd, lessThan(12), reason: '低频端在谱线之外，应贴 0.02 下限');
    expect(highEnd, lessThan(40), reason: '高频端同理');
    expect(peak, greaterThan(150), reason: '峰段仍应点亮');
  });

  test('fftInPlace：与朴素 DFT 逐 bin 一致（n=64）', () {
    const n = 64;
    final re = Float64List(n);
    for (var i = 0; i < n; i++) {
      re[i] = 0.7 * math.sin(2 * math.pi * 5 * i / n) +
          0.3 * math.cos(2 * math.pi * 13 * i / n) +
          0.1;
    }
    // 朴素 DFT 作基准。
    final refRe = Float64List(n);
    final refIm = Float64List(n);
    for (var k = 0; k < n; k++) {
      var sr = 0.0;
      var si = 0.0;
      for (var i = 0; i < n; i++) {
        final ang = -2 * math.pi * k * i / n;
        sr += re[i] * math.cos(ang);
        si += re[i] * math.sin(ang);
      }
      refRe[k] = sr;
      refIm[k] = si;
    }
    final im = Float64List(n);
    fftInPlace(re, im);
    for (var k = 0; k < n; k++) {
      expect(re[k], closeTo(refRe[k], 1e-9), reason: 'bin $k 实部');
      expect(im[k], closeTo(refIm[k], 1e-9), reason: 'bin $k 虚部');
    }
  });

  test('toBin/fromBin 往返：字段一致、bands/wave 逐位一致', () {
    final t = computeSpectrumSync(wavFile.path);
    final bin = t.toBin();

    // 头字段直接断言（小端）。
    expect(String.fromCharCodes(bin.sublist(0, 4)), 'LSPC');
    final bd = ByteData.sublistView(bin);
    expect(bd.getUint16(4, Endian.little), kBinVersion);
    expect(bd.getUint32(6, Endian.little), 44100);
    expect(bd.getUint16(10, Endian.little), 50);
    expect(bd.getUint16(12, Endian.little), 64);
    expect(bd.getUint16(14, Endian.little), 128);
    expect(bd.getUint32(16, Endian.little), t.frameCount);
    expect(bin.length, 20 + t.frameCount * 192);

    final back = SpectrumFrameTable.fromBin(bin)!;
    expect(back.sampleRate, t.sampleRate);
    expect(back.frameMs, t.frameMs);
    expect(back.frameCount, t.frameCount);
    expect(back.bands.length, t.bands.length);
    expect(back.wave.length, t.wave.length);
    // 逐位一致。
    var same = true;
    for (var i = 0; i < t.bands.length; i++) {
      if (t.bands[i] != back.bands[i]) {
        same = false;
        break;
      }
    }
    expect(same, isTrue, reason: 'bands 逐位一致');
    for (var i = 0; i < t.wave.length; i++) {
      if (t.wave[i] != back.wave[i]) {
        same = false;
        break;
      }
    }
    expect(same, isTrue, reason: 'wave 逐位一致');
  });

  test('fromBin：坏头/坏版本/长度不符 → null', () {
    final t = SpectrumFrameTable(
      sampleRate: 44100,
      frameMs: 50,
      frameCount: 2,
      bands: Uint8List(2 * 64),
      wave: Int8List(2 * 128),
    );
    final bin = t.toBin();

    // 魔数坏。
    final badMagic = Uint8List.fromList(bin);
    badMagic[0] = 0x58; // 'X'
    expect(SpectrumFrameTable.fromBin(badMagic), isNull);
    // 版本坏（kBinVersion 是 2，改成 1 也算坏——旧版缓存必须被拒收）。
    final badVer = Uint8List.fromList(bin);
    ByteData.sublistView(badVer).setUint16(4, 1, Endian.little);
    expect(SpectrumFrameTable.fromBin(badVer), isNull,
        reason: 'v1 缓存（未归一化的饱和谱）必须被拒收，触发重算');
    // 长度不符（截尾）。
    expect(SpectrumFrameTable.fromBin(bin.sublist(0, bin.length - 1)), isNull);
    // 太短。
    expect(SpectrumFrameTable.fromBin(Uint8List(8)), isNull);
  });

  test('saveTo/loadFrom 往返（真临时目录）', () async {
    final t = computeSpectrumSync(wavFile.path);
    final path = '${tmp.path}/track.bin';
    await t.saveTo(path);
    expect(File(path).existsSync(), isTrue);

    final back = await SpectrumFrameTable.loadFrom(path);
    expect(back, isNotNull);
    expect(back!.frameCount, t.frameCount);
    expect(back.sampleRate, t.sampleRate);
    var same = true;
    for (var i = 0; i < t.bands.length; i++) {
      if (t.bands[i] != back.bands[i]) {
        same = false;
        break;
      }
    }
    expect(same, isTrue, reason: '落盘后 bands 逐位一致');
  });

  test('spectrumFingerprint：同参数同值；mtime/size 变化 → 指纹变化', () {
    final fp1 = spectrumFingerprint(wavFile.path);
    final fp2 = spectrumFingerprint(wavFile.path);
    expect(fp1, equals(fp2));
    expect(fp1.split('|').length, 3, reason: 'path|mtimeMs|size 三段');

    // 显式 mtime/size 同参同值。
    expect(spectrumFingerprint(wavFile.path, mtimeMs: 5, size: 10),
        spectrumFingerprint(wavFile.path, mtimeMs: 5, size: 10));
    expect(spectrumFingerprint(wavFile.path, mtimeMs: 5, size: 10),
        isNot(spectrumFingerprint(wavFile.path, mtimeMs: 6, size: 10)));
    expect(spectrumFingerprint(wavFile.path, mtimeMs: 5, size: 10),
        isNot(spectrumFingerprint(wavFile.path, mtimeMs: 5, size: 11)));

    // touch 文件（mtime 变）→ 指纹变。
    final before = spectrumFingerprint(wavFile.path);
    // 同 stat 粒度下 mtime 可能不变——先确保过 1ms 再 touch。
    final newTime = DateTime.now().add(const Duration(milliseconds: 50));
    File(wavFile.path).setLastModifiedSync(newTime);
    final after = spectrumFingerprint(wavFile.path);
    expect(after, isNot(before), reason: 'mtime 变 → 指纹变');

    // 不存在的文件：stat 失败记 -1，仍成指纹（不抛）。
    final fpMissing = spectrumFingerprint('${tmp.path}/no-such.wav');
    expect(fpMissing.endsWith('|-1|-1'), isTrue,
        reason: 'stat 失败 → mtimeMs=-1、size=-1');
  });

  test('dbToByte：-90→0、-15→255、线性中点、clamp 上下界', () {
    expect(dbToByte(-90), 0);
    expect(dbToByte(-15), 255);
    expect(dbToByte(-52.5), expectDbToByte(-52.5)); // 中点 127/128
    expect(dbToByte(-100), 0, reason: '低于 minDb clamp 到 0');
    expect(dbToByte(0), 255, reason: '高于 maxDb clamp 到 255');
    // 独立映射核对：-30dB → (60/75)*255 = 204。
    expect(dbToByte(-30), 204);
  });

  test('SpectrumPipeline：第一次重算、第二次命中缓存（解码调用计数 1）', () async {
    var decodeCalls = 0;
    setSpectrumAudioDecoderForTest((input, output) async {
      decodeCalls++;
      // fake 解码：直接把合成 WAV 拷成「归一化输出」。
      File(output).writeAsBytesSync(File(input).readAsBytesSync());
      return output;
    });
    addTearDown(() => setSpectrumAudioDecoderForTest(null));

    final cacheDir = '${tmp.path}/spectrum';
    final p = SpectrumPipeline(cacheDirectory: cacheDir);
    final t1 = await p.request('track-a', wavFile.path);
    expect(t1, isNotNull);
    expect(decodeCalls, 1, reason: '首次未命中缓存 → 解码一次');
    expect(Directory(cacheDir).existsSync(), isTrue);

    final t2 = await p.request('track-a', wavFile.path);
    expect(t2, isNotNull);
    expect(decodeCalls, 1, reason: '第二次同 key 同指纹 → 缓存命中，不再解码');
    expect(t2!.frameCount, t1!.frameCount);
    expect(t2.bands.length, t1.bands.length);
  });

  test('SpectrumPipeline：prioritize 插队到队首', () async {
    // 不消费结果前先排队三个，观察 queueSnapshot 顺序。
    setSpectrumAudioDecoderForTest((input, output) async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      File(output).writeAsBytesSync(File(input).readAsBytesSync());
      return output;
    });
    addTearDown(() => setSpectrumAudioDecoderForTest(null));

    final p = SpectrumPipeline(cacheDirectory: '${tmp.path}/spectrum2');
    // 让第一条阻塞队（fake 延时 5ms），随后两条压入，当前曲目插队。
    final f1 = p.request('track-1', wavFile.path);
    // 等到 _drain 确实摘走第一条（fake 已开跑）再排队断言。
    await Future<void>.delayed(const Duration(milliseconds: 2));
    unawaited(p.request('track-2', wavFile.path));
    unawaited(p.request('track-3', wavFile.path));
    expect(p.queueSnapshot, ['track-2', 'track-3']);
    unawaited(p.request('track-now', wavFile.path, prioritize: true));
    expect(p.queueSnapshot, ['track-now', 'track-2', 'track-3'],
        reason: 'prioritize 把当前曲目插到队首');
    await f1;
    await p.request('track-now', wavFile.path);
    await p.request('track-2', wavFile.path);
    await p.request('track-3', wavFile.path);
  });

  test('SpectrumPipeline：坏文件路径 → request 返回 null 不抛', () async {
    // fake 解码器模拟 AudioConversionException：输出文件不写 + 抛。
    setSpectrumAudioDecoderForTest((input, output) async {
      throw FileSystemException('decode failed', input);
    });
    addTearDown(() => setSpectrumAudioDecoderForTest(null));

    final p = SpectrumPipeline(cacheDirectory: '${tmp.path}/spectrum3');
    final t = await p.request('track-bad', '${tmp.path}/no-such-file.mp3');
    expect(t, isNull, reason: '解码失败 → null（调用方走装饰回退）');
  });

  group('分段渐进（首段先出真谱）', () {
    test('computeSpectrumSync：48k 立体声 WAV 按头里的采样率算，声道按平均', () {
      final stereoPath = '${tmp.path}/tone48k-stereo.wav';
      final monoPath = '${tmp.path}/tone48k-mono.wav';
      File(stereoPath).writeAsBytesSync(synthWav48k());
      File(monoPath).writeAsBytesSync(synthWav48k(channels: 1));

      final stereo = computeSpectrumSync(stereoPath);
      final mono = computeSpectrumSync(monoPath);

      expect(stereo.sampleRate, 48000, reason: '采样率来自 WAV 头，不是写死 44100');
      // 2s / 50ms = 40 帧（2400 样本/槽，96000 样本）。
      expect(stereo.frameCount, inInclusiveRange(38, 41));
      expect(stereo.frameMs, 50);
      expect(stereo.startMs, 0);

      // 左右同相同幅：平均折单声道后应与「同幅单声道」完全同谱；
      // 如果误用求和，电平翻倍，折带后的字节会整体高一小截。
      final stereoPeak = stereo.bands.sublist(5 * 64, 6 * 64).reduce(math.max);
      final monoPeak = mono.bands.sublist(5 * 64, 6 * 64).reduce(math.max);
      expect(stereoPeak, lessThanOrEqualTo(monoPeak + 2),
          reason: '立体声平均折法与单声道应一致；求和折法会高出一档');
    });

    test('requestWindow：只解 [start,end)，表带 startMs', () async {
      final calls = <String>[];
      setSpectrumTrimDecoderForTest((input, output, start, end) async {
        calls.add('${start.inMilliseconds}-${end.inMilliseconds}');
        File(output).writeAsBytesSync(synthWav()); // fake：4s 合成音频
        return output;
      });
      addTearDown(() => setSpectrumTrimDecoderForTest(null));

      final p = SpectrumPipeline(cacheDirectory: '${tmp.path}/window');
      final t = await p.requestWindow(
        'track-a',
        wavFile.path,
        startMs: 20000,
        endMs: 40000,
      );
      expect(calls, ['20000-40000'], reason: '只 trim 请求的这一段');
      expect(t, isNotNull);
      expect(t!.startMs, 20000, reason: '帧号要能映射回曲目时间轴');
      expect(t.sampleRate, 44100);
      expect(t.frameCount, inInclusiveRange(78, 82));
    });

    test('requestWindow：空表（读到文件尾）→ null，调用方据此收工', () async {
      setSpectrumTrimDecoderForTest((input, output, start, end) async {
        // 只写 44B 头，没有任何 PCM。
        File(output).writeAsBytesSync(synthWav().sublist(0, 44));
        return output;
      });
      addTearDown(() => setSpectrumTrimDecoderForTest(null));

      final p = SpectrumPipeline(cacheDirectory: '${tmp.path}/window-empty');
      final t = await p.requestWindow(
        'track-a',
        wavFile.path,
        startMs: 60000,
        endMs: 80000,
      );
      expect(t, isNull);
    });

    test('窗口请求并发：旧曲目窗口未结束，新曲目首段也能立刻开跑', () async {
      final started = <String>[];
      final gates = <Completer<void>>[];
      setSpectrumTrimDecoderForTest((input, output, start, end) async {
        started.add('${start.inMilliseconds}-${end.inMilliseconds}');
        final gate = Completer<void>();
        gates.add(gate);
        await gate.future;
        File(output).writeAsBytesSync(synthWav());
        return output;
      });
      addTearDown(() => setSpectrumTrimDecoderForTest(null));

      final p = SpectrumPipeline(cacheDirectory: '${tmp.path}/window-parallel');
      final a = p.requestWindow('a', wavFile.path, startMs: 0, endMs: 8000);
      for (var i = 0; i < 100 && started.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(started.length, 1, reason: 'a 已进入解码');

      final b = p.requestWindow('b', wavFile.path, startMs: 0, endMs: 8000);
      for (var i = 0; i < 100 && started.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(started.length, 2,
          reason: 'b 不排在 a 的窗口后面（切歌首段不能等旧曲目解码）');

      for (final gate in gates) {
        gate.complete();
      }
      final tables = await Future.wait([a, b]);
      expect(tables[0], isNotNull);
      expect(tables[1], isNotNull);
    });

    test('append：接缝一帧补齐；起点倒退/缺口过大不硬拼', () {
      final a = _window(0, 2, 10);
      final b = _window(100, 3, 20);
      final merged = a.append(b);
      expect(merged.frameCount, 5);
      expect(merged.startMs, 0);
      expect(merged.bands.sublist(0, 64), everyElement(10));
      expect(merged.bands.sublist(128, 192), everyElement(20),
          reason: '第 2 段从 100ms 起，紧接第 0/1 帧');

      // 50ms 缺口（接缝丢样本）→ 用前一段最后一帧补一格。
      final gapped = _window(0, 2, 10).append(_window(150, 2, 20));
      expect(gapped.frameCount, 5);
      expect(gapped.bands.sublist(128, 192), everyElement(10),
          reason: '缺口帧复制上一帧');
      expect(gapped.bands.sublist(192, 256), everyElement(20));

      // 起点倒退（seek 回原处）由调用方换表，append 必须拒绝。
      expect(
        () => _window(1000, 2, 10).append(_window(0, 2, 20)),
        throwsArgumentError,
      );
      // 缺口超过 maxGapMs：不补，避免把两段不相邻的数据硬拼成连续谱。
      expect(
        () => _window(0, 2, 10).append(_window(5000, 2, 20)),
        throwsArgumentError,
      );
    });

    test('toBin：窗口表（startMs != 0）不能落缓存', () {
      expect(() => _window(20000, 2, 10).toBin(), throwsStateError);
      // 整轨表仍按老格式往返。
      final bin = _window(0, 2, 10).toBin();
      expect(SpectrumFrameTable.fromBin(bin)!.startMs, 0);
    });
  });
}

double _avg(List<int> xs) {
  if (xs.isEmpty) return 0;
  var s = 0;
  for (final v in xs) {
    s += v;
  }
  return s / xs.length;
}
