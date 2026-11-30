// test/sleep/sleep_audio_test.dart
//
// 程序化助眠声景：WAV 头 / 长度 / 非静音 / 同种子可复现，以及目录表约束。
// 这些是「不上版权音频」的底线 —— 只要公式或采样参数被改坏，两端听到的
// 时长与文件结构就会先对不上。
//
// 这一版声景是 32kHz **立体声**（每条 4.1MB）：左右声道各自取噪声，
// 所以下面的读取、相关度、响度都要按「帧」而不是「样本」来算。
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/sleep/sleep_audio.dart';
import 'package:light_music/sleep/sleep_track.dart';

const int _frames = kSleepSampleRate * kSleepLoopSeconds;
const int _frameBytes = 4;

/// 读一帧里某一侧的 16 位有符号采样（44 字节头 + 每帧 4 字节）。
int _sampleAt(Uint8List wav, int frame, int channel) =>
    ByteData.sublistView(wav).getInt16(44 + frame * _frameBytes + channel * 2, Endian.little);

/// 声景的听感指标：
/// · rms / peak：整体响度与峰值（立体声两声道一起算）；
/// · highRatio：1.2kHz 以上能量占比 —— 「沙沙声」的量化；
/// · airRatio：2.4kHz 以上能量占比 —— 区分「亮」和「闷」；
/// · envelope：0.5 秒窗 RMS 的最大/最小 —— 有没有涨落；
/// · corr：左右声道相关度 —— 声场有没有宽度。
({double rms, double peak, double highRatio, double airRatio, double envelope, double corr})
_scapeMetrics(Uint8List wav) {
  final view = ByteData.sublistView(wav);
  final lp12k = _OnePole(1200);
  final lp24k = _OnePole(2400);
  var sumSq = 0.0;
  var monoSumSq = 0.0;
  var highSq = 0.0;
  var airSq = 0.0;
  var peak = 0.0;
  var sumLR = 0.0;
  var sumL2 = 0.0;
  var sumR2 = 0.0;

  for (var i = 0; i < _frames; i++) {
    final l = view.getInt16(44 + i * 4, Endian.little) / 0x7fff;
    final r = view.getInt16(46 + i * 4, Endian.little) / 0x7fff;
    final x = (l + r) * 0.5;
    // 响度按「每声道」算：左右独立时，单声道混音的 RMS 会比每声道低 3dB，
    // 用它来卡阈值会把所有声景都误判成偏轻。
    sumSq += (l * l + r * r) * 0.5;
    monoSumSq += x * x;
    peak = math.max(peak, math.max(l.abs(), r.abs()));
    final low12 = lp12k.next(x);
    final high = x - low12;
    highSq += high * high;
    final low24 = lp24k.next(x);
    final air = x - low24;
    airSq += air * air;
    sumLR += l * r;
    sumL2 += l * l;
    sumR2 += r * r;
  }

  // 0.5 秒窗：既能看见潮汐的 16 秒周期，也不会被单颗雨点带偏
  final window = kSleepSampleRate ~/ 2;
  final windowRms = <double>[];
  for (var start = 0; start < _frames; start += window) {
    var sq = 0.0;
    var count = 0;
    for (var i = start; i < start + window && i < _frames; i++) {
      final l = view.getInt16(44 + i * 4, Endian.little) / 0x7fff;
      final r = view.getInt16(46 + i * 4, Endian.little) / 0x7fff;
      sq += (l * l + r * r) * 0.5;
      count++;
    }
    windowRms.add(math.sqrt(sq / count));
  }

  final rms = math.sqrt(sumSq / _frames);
  return (
    rms: rms,
    peak: peak,
    // 频谱占比用「单声道混音」做分母：高频是从混音里滤出来的，两边口径要一致
    highRatio: monoSumSq > 0 ? highSq / monoSumSq : 0,
    airRatio: monoSumSq > 0 ? airSq / monoSumSq : 0,
    envelope: windowRms.reduce(math.min) > 0
        ? windowRms.reduce(math.max) / windowRms.reduce(math.min)
        : 999,
    corr: (sumL2 > 0 && sumR2 > 0) ? sumLR / math.sqrt(sumL2 * sumR2) : 0,
  );
}

/// 测试里用的一阶低通（与生成器同一形式，只是系数按 1.2k / 2.4k 取）。
class _OnePole {
  _OnePole(double fc) : a = 1 - math.exp(-2 * math.pi * fc / kSleepSampleRate);
  final double a;
  double y = 0;
  double next(double x) {
    y += a * (x - y);
    return y;
  }
}

void main() {
  late Map<String, Uint8List> wavs;
  late Map<String, ({double rms, double peak, double highRatio, double airRatio, double envelope, double corr})> metrics;

  setUpAll(() {
    wavs = <String, Uint8List>{};
    for (final track in kSleepTracks) {
      wavs[track.id] = generateSleepWavForId(track.id);
    }
    metrics = <String, ({double rms, double peak, double highRatio, double airRatio, double envelope, double corr})>{};
    for (final track in kSleepTracks) {
      metrics[track.id] = _scapeMetrics(wavs[track.id]!);
    }
  });

  test('每条声景都生成合法 WAV：44 字节头 + 32 秒立体声 16bit', () {
    final expected = 44 + _frames * 4;
    for (final track in kSleepTracks) {
      final wav = wavs[track.id]!;
      expect(wav.lengthInBytes, expected, reason: track.id);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
      expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');

      final view = ByteData.sublistView(wav);
      expect(view.getUint16(20, Endian.little), 1, reason: 'PCM');
      expect(view.getUint16(22, Endian.little), 2, reason: '立体声');
      expect(view.getUint32(24, Endian.little), kSleepSampleRate);
      expect(view.getUint32(28, Endian.little), kSleepSampleRate * 4, reason: '每帧 4 字节');
      expect(view.getUint16(32, Endian.little), 4, reason: '对齐');
      expect(view.getUint16(34, Endian.little), 16);
      expect(view.getUint32(40, Endian.little), wav.lengthInBytes - 44);
    }
  });

  test('目录：id 唯一、三个页签都有货、副标题都写 32 秒循环', () {
    final ids = kSleepTracks.map((track) => track.id).toList();
    expect(ids.toSet().length, ids.length, reason: 'id 是缓存与播放态的主键');
    for (final track in kSleepTracks) {
      expect(track.detail, contains('32 秒循环'), reason: track.id);
    }
    for (final tab in kSleepTabs) {
      expect(sleepTracksOf(tab.id), isNotEmpty, reason: '${tab.label} 页签不能空');
    }
    expect(
      sleepTracksOf(SleepCategory.scape).length,
      greaterThanOrEqualTo(5),
      reason: '环境声是主入口，不能只有三首',
    );
  });

  test('有声、不削波：峰值落在 0.15~0.83 之间', () {
    for (final track in kSleepTracks) {
      final m = metrics[track.id]!;
      expect(m.peak, greaterThan(0.15), reason: '${track.id} 不能是静音');
      expect(m.peak, lessThanOrEqualTo(0.83), reason: '${track.id} 别削波');
    }
  });

  test('同一条曲目两次生成逐字节一致（缓存与双端校验都靠它）', () {
    final a = generateSleepWavForId('sleep-rain');
    final b = generateSleepWavForId('sleep-rain');
    expect(a, orderedEquals(b));
  });

  test('循环接缝：第一个样本紧接最后一个样本，不跳变', () {
    // 生成器把尾巴折回开头：第 0 帧等于「第 L 帧」（fold 权重 0），
    // 因此循环点两侧是同一段连续噪声的两个相邻采样，不应出现半个量程的跳变。
    for (final track in kSleepTracks) {
      final wav = wavs[track.id]!;
      for (final channel in <int>[0, 1]) {
        final first = _sampleAt(wav, 0, channel);
        final last = _sampleAt(wav, _frames - 1, channel);
        expect(
          (first - last).abs(),
          lessThan(0.2 * 0x7fff),
          reason: '${track.id} ch$channel',
        );
      }
    }
  });

  test('12 条各是各的声音：响度分档、明暗跨度、立体声宽度', () {
    // 需求原话：「所有的曲目很相似，很多都是莎莎声，听起来像噪音」。
    // 这组断言守住三件事：响度按曲目分档、明暗跨度足够大（不是一片沙）、
    // 声场有宽有窄（不是 12 条同一条单声道噪声换名字）。
    const targets = <String, (double, double)>{
      // id: (RMS 下限, RMS 上限)
      'sleep-rain': (0.065, 0.086),
      'sleep-ocean': (0.058, 0.080),
      'sleep-wind': (0.050, 0.072),
      'sleep-lullaby': (0.044, 0.060),
      'sleep-musicbox': (0.036, 0.052),
      'sleep-noise': (0.082, 0.108),
      'sleep-stream': (0.068, 0.092),
      'sleep-birds': (0.042, 0.060),
      'sleep-campfire': (0.058, 0.078),
      'sleep-crickets': (0.036, 0.056),
      'sleep-nocturne': (0.050, 0.072),
      'sleep-waterfall': (0.082, 0.108),
    };
    for (final entry in targets.entries) {
      final m = metrics[entry.key]!;
      expect(m.rms, inInclusiveRange(entry.value.$1, entry.value.$2), reason: '${entry.key} 响度');
    }

    // 明暗：12 条里最亮的（虫鸣 2.5kHz 左右）要比最闷的（夜曲 170Hz 左右）
    // 明显更亮，否则又是一片同质的沙。
    double spread(String a, String b) => metrics[a]!.highRatio / math.max(0.001, metrics[b]!.highRatio);
    expect(spread('sleep-crickets', 'sleep-nocturne'), greaterThan(10), reason: '虫鸣 vs 夜曲');
    expect(spread('sleep-waterfall', 'sleep-ocean'), greaterThan(1.5), reason: '飞瀑 vs 潮汐');

    // 宽度：白噪左右独立（接近 0），摇篮 / 夜曲是单声道垫子 + 轻微偏移（>0.5）。
    expect(metrics['sleep-noise']!.corr, lessThan(0.2), reason: '白噪左右独立');
    expect(metrics['sleep-waterfall']!.corr, lessThan(0.3), reason: '飞瀑左右独立');
    expect(metrics['sleep-lullaby']!.corr, greaterThan(0.5), reason: '摇篮是单声道垫子');
    expect(metrics['sleep-nocturne']!.corr, greaterThan(0.5), reason: '夜曲是单声道垫子');
    expect(metrics['sleep-musicbox']!.corr, greaterThan(0.3), reason: '音乐盒是单声道垫子');
  });

  test('雨 / 潮 / 风：三个「环境声」不再共用一条噪声', () {
    final rain = metrics['sleep-rain']!;
    final ocean = metrics['sleep-ocean']!;
    final wind = metrics['sleep-wind']!;

    // 雨：密而稳，不能整段大起大落
    expect(rain.envelope, lessThan(3.0), reason: '雨要稳');
    expect(rain.highRatio, greaterThan(0.1), reason: '雨点在 3~7kHz 有颗粒');
    expect(rain.airRatio, greaterThan(0.03), reason: '雨的颗粒要出得来');

    // 潮：16 秒一轮的大涨落，低频为主
    expect(ocean.envelope, greaterThan(3.0), reason: '潮汐要一涨一落');
    expect(ocean.highRatio, lessThan(0.25), reason: '潮汐以低频为主');

    // 风：7 段阵风，包络起伏要大；高频只占一小撮
    expect(wind.envelope, greaterThan(1.8), reason: '林风要一阵一阵');
    expect(wind.highRatio, lessThan(0.25), reason: '风里的叶摩擦只是一层');
  });

  test('溪 / 鸟 / 火 / 虫 / 瀑：每条都有自己的辨识点', () {
    // 溪涧：气泡是上滑的短音，高频占比不低，但整体是匀的
    final stream = metrics['sleep-stream']!;
    expect(stream.rms, inInclusiveRange(0.068, 0.092), reason: '溪涧');
    expect(stream.highRatio, greaterThan(0.10), reason: '水面带 + 气泡');
    expect(stream.envelope, lessThan(3.2), reason: '流水要匀，不能一阵一阵');

    // 鸟鸣：大部分时间留白，叫声落在 2~4kHz，高频占比明显
    final birds = metrics['sleep-birds']!;
    expect(birds.highRatio, greaterThan(0.05), reason: '鸟叫要在高频留下痕迹');
    expect(birds.envelope, greaterThan(1.2), reason: '鸟鸣有留白');

    // 篝火：低频热气打底，噼啪只是一颗颗的尖
    expect(metrics['sleep-campfire']!.rms, inInclusiveRange(0.058, 0.078), reason: '篝火');

    // 虫鸣：脉冲串 → 包络大起大落，能量集中在 3~4kHz
    final crickets = metrics['sleep-crickets']!;
    expect(crickets.highRatio, greaterThan(0.30), reason: '蟋蟀是高音');
    expect(crickets.envelope, greaterThan(1.4), reason: '虫鸣是脉冲，不是稳态噪声');

    // 飞瀑：比深夜白噪亮一档（2.4kHz 以上更多）
    final waterfall = metrics['sleep-waterfall']!;
    final noise = metrics['sleep-noise']!;
    expect(waterfall.airRatio, greaterThan(noise.airRatio), reason: '飞瀑要更亮');
  });

  test('缓存文件名带版本：旧版 WAV 会被清掉，不会继续放旧声音', () async {
    final dir = Directory.systemTemp.createTempSync('sleep_audio_cache_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final legacy = File('${dir.path}/sleep-rain.wav')..writeAsStringSync('old');
    final legacyV2 = File('${dir.path}/sleep-rain-v2.wav')..writeAsStringSync('old2');
    final legacyV3 = File('${dir.path}/sleep-rain-v3.wav')..writeAsStringSync('old3');
    final legacyV4 = File('${dir.path}/sleep-rain-v4.wav')..writeAsStringSync('old4');
    final legacyV5 = File('${dir.path}/sleep-rain-v5.wav')..writeAsStringSync('old5');
    final cache = SleepAudioCache(folderOverride: dir);
    final path = await cache.fileFor(kSleepTracks.first);

    expect(path, endsWith('sleep-rain-${SleepAudioCache.version}.wav'));
    expect(SleepAudioCache.version, 'v7');
    expect(await legacy.exists(), isFalse, reason: '旧文件名必须清掉');
    expect(await legacyV2.exists(), isFalse, reason: 'v2 文件名必须清掉');
    expect(await legacyV3.exists(), isFalse, reason: 'v3 文件名必须清掉');
    expect(await legacyV4.exists(), isFalse, reason: 'v4 文件名必须清掉');
    expect(await legacyV5.exists(), isFalse, reason: 'v5 文件名必须清掉');
    expect(await File(path).length(), 44 + _frames * 4);
  });
}
