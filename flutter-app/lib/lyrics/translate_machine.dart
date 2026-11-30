// lib/lyrics/translate_machine.dart
//
// Web 专用译文兜底：机器翻译（MyMemory）。
//
// 为什么要这一层：人工译文只在网易云 `song/lyric?tv=1`，该域名没有
// `Access-Control-Allow-Origin`，浏览器直连必然被 CORS 拦掉 —— Flutter Web 上
// 「双语」一点就失败，Android / Windows 却能出译文，根因和歌词那三家一样。
// React 版早就给了兜底（src/lib/translate-source.js:380-427）：用 CORS 开放的
// MyMemory 逐行机翻，并在来源上明确标注「机翻」。这里把同一套兜底搬过来，
// 只由 web 装配启用（`TranslateSource.machineFallback`），安卓行为不变。
//
// 与 React 版的两处差异（都是修 bug，别照着改回去）：
// 1. React 传的是 `langpair=Autodetect|zh-CN`，实测**不会翻译**（原样回源文），
//    所以这里按字符集自己判源语言再拼 `xx|zh-CN`；判不出的一律按 en 处理。
// 2. React 把机翻结果按「展示行」逐行回填；这里返回带时间轴的 LRC，交给
//    alignTranslation 走同一条对齐路径 —— 时间轴与手上歌词完全一致，
//    1:1 落位，不需要额外对齐层。纯文本歌词没有时间轴，就按行号造等距时间戳，
//    原文与译文同刻，纯文本路径按「原文相同」匹配，同样能落回每一行。
import 'dart:async';

import 'lrc_parser.dart';
import 'upstream.dart';

/// MyMemory 免费接口（CORS 开放，浏览器可直接调用）。
const String _endpoint = 'https://api.mymemory.translated.net/get';

/// 单次查询上限 500 字符，留 50 字符余量（React 同值）。
const int _chunkChars = 450;

/// 单包预算；一首先行 3 包左右，整体由 [_maxChunks] 兜住。
const Duration _chunkTimeout = Duration(seconds: 12);

/// 一首歌最多发几包：防止超长歌词把等待拖成分钟级。
const int _maxChunks = 8;

/// 机翻结果：成功时两段 LRC（译文 / 原文，后者只在纯文本路径需要），
/// 失败时给出与界面一致的 reason / message。
class MachineTranslation {
  const MachineTranslation.ok({
    required this.translatedLrc,
    required this.originalLrc,
  }) : status = 'ok',
       reason = '',
       message = '';

  const MachineTranslation.failed(this.reason, this.message)
    : status = 'error',
      translatedLrc = '',
      originalLrc = '';

  final String status;
  final String translatedLrc;
  final String originalLrc;
  final String reason;
  final String message;

  bool get isOk => status == 'ok';
}

/// 一行待翻的歌词：`time` 为 NaN 表示原文没有时间轴（纯文本歌词）。
typedef _SourceLine = ({double time, String text});

/// 逐行机翻整首歌词。失败一律以 [MachineTranslation] 表达，不抛错（取消除外）。
Future<MachineTranslation> fetchMachineTranslation(
  HttpJsonClient client, {
  required String lyricsText,
  CancelToken? cancel,
}) async {
  final lines = _splitSourceLines(lyricsText);
  if (lines.isEmpty) {
    return const MachineTranslation.failed('machine', '没有可翻译的歌词行');
  }

  final chunks = _chunk(lines);
  final out = List<String>.filled(lines.length, '');
  for (var index = 0; index < chunks.length; index += 1) {
    if (index >= _maxChunks) break;
    final items = chunks[index];
    if (cancel?.isCancelled ?? false) throw const RequestAborted();
    final texts = [for (final item in items) item.text];
    try {
      final parts = await _request(client, texts, cancel: cancel);
      for (var i = 0; i < items.length; i += 1) {
        out[items[i].index] = parts.length > i ? parts[i] : '';
      }
    } on RequestAborted {
      rethrow;
    } on _MachineQuota catch (quota) {
      return MachineTranslation.failed(quota.reason, quota.message);
    } catch (error) {
      // 网络类失败（连不上 / 超时 / 限流）逐行重试也救不回来，直接把原因带出去；
      // 只有行数对不上、单包解析失败这类才值得拆成逐行再试（React 同策）。
      if (error is UpstreamFailure && error.reason != UpstreamReason.upstream) {
        return MachineTranslation.failed(reasonId(error.reason), error.message);
      }
      // 整包行数对不上 / 单包失败：拆成逐行再试，慢一点但不会整首丢（React 同策）。
      try {
        for (final item in items) {
          final parts = await _request(client, [item.text], cancel: cancel);
          out[item.index] = parts.isNotEmpty ? parts.first : '';
        }
      } on RequestAborted {
        rethrow;
      } on _MachineQuota catch (quota) {
        return MachineTranslation.failed(quota.reason, quota.message);
      } catch (error) {
        return MachineTranslation.failed(
          'machine',
          error is UpstreamFailure ? error.message : '机器翻译失败',
        );
      }
    }
  }

  if (out.every((line) => line.trim().isEmpty)) {
    return const MachineTranslation.failed('machine', '机器翻译没有返回内容');
  }

  // 时间轴与原文一致 → alignTranslation 的带时间轴路径直接 1:1 落位。
  final timed = lines.first.time.isFinite;
  final times = timed
      ? [for (final line in lines) line.time]
      // 纯文本：按行号造等距时间戳（秒），原文与译文同刻，纯文本路径按行匹配。
      : [for (var i = 0; i < lines.length; i += 1) i.toDouble()];
  return MachineTranslation.ok(
    translatedLrc: _toLrc(times, out),
    originalLrc: _toLrc(times, [for (final line in lines) line.text]),
  );
}

/// 拆行：有 `[mm:ss.xx]` 走解析器；整份没有时间标签时按换行拆，时间置 NaN。
///
/// `parseLrc` 会丢弃无时间标签的行，所以纯文本歌词必须自己拆，不能复用它。
List<_SourceLine> _splitSourceLines(String lyricsText) {
  final parsed = parseLrc(lyricsText);
  if (parsed.lines.isNotEmpty) {
    return [
      for (final line in parsed.lines)
        if (line.text.trim().isNotEmpty) (time: line.time, text: line.text.trim()),
    ];
  }
  return [
    for (final raw in lyricsText.split(RegExp(r'\r?\n')))
      if (raw.trim().isNotEmpty) (time: double.nan, text: raw.trim()),
  ];
}

/// 按 450 字符上限打包，一包内的行数必须能原样拆回来（换行不会丢）。
List<List<({int index, String text})>> _chunk(List<_SourceLine> lines) {
  final groups = <List<({int index, String text})>>[];
  var group = <({int index, String text})>[];
  var size = 0;
  for (var i = 0; i < lines.length; i += 1) {
    final text = lines[i].text;
    if (group.isNotEmpty && size + text.length + 1 > _chunkChars) {
      groups.add(group);
      group = [];
      size = 0;
    }
    group.add((index: i, text: text));
    size += text.length + 1;
  }
  if (group.isNotEmpty) groups.add(group);
  return groups;
}

/// 一次请求。行数对不上抛普通异常，交给调用方拆成逐行重试。
Future<List<String>> _request(
  HttpJsonClient client,
  List<String> lines, {
  CancelToken? cancel,
}) async {
  if (cancel?.isCancelled ?? false) throw const RequestAborted();
  final url = Uri.parse(_endpoint).replace(
    queryParameters: {
      'q': lines.join('\n'),
      // 实测 `Autodetect|zh-CN` 不翻译（原样回源文），必须自己判源语言。
      'langpair': '${_sourceLang(lines.join(' '))}|zh-CN',
    },
  );
  final outcome = await client.getJson(
    url,
    timeout: _chunkTimeout,
    headers: const {'Accept': 'application/json'},
  );
  if (outcome is! JsonOk) {
    throw classifyOutcome(outcome, '机器翻译');
  }
  final json = outcome.json;
  if (json is! Map) {
    throw const UpstreamFailure(UpstreamReason.unreachable, '机器翻译返回了无法解析的内容');
  }
  final status = json['responseStatus'];
  if (status is num && status != 200) {
    final detail = '${json['responseDetails'] ?? ''}';
    final quota = RegExp(
      'quota|limit|额度',
      caseSensitive: false,
    ).hasMatch(detail);
    throw quota
        ? const _MachineQuota('machine-quota', '机器翻译额度已用完（仅网页静态版）')
        : _MachineQuota('machine', detail.isEmpty ? '机器翻译失败' : detail);
  }
  final data = json['responseData'];
  final translated = data is Map && data['translatedText'] is String
      ? (data['translatedText'] as String).replaceAll('\r', '')
      : '';
  final parts = [for (final line in translated.split('\n')) line.trim()];
  if (parts.length != lines.length) {
    throw UpstreamFailure(
      UpstreamReason.upstream,
      '机器翻译行数对不上：${parts.length}/${lines.length}',
    );
  }
  return parts;
}

/// 源语言判定：假名→日、谚文→韩、西里尔→俄，其余按英文。
String _sourceLang(String text) {
  if (RegExp(r'[\u3040-\u30ff]').hasMatch(text)) return 'ja';
  if (RegExp(r'[\u3130-\u318f\uac00-\ud7a3]').hasMatch(text)) return 'ko';
  if (RegExp(r'[\u0400-\u04ff]').hasMatch(text)) return 'ru';
  if (RegExp(r'[\u0590-\u05ff]').hasMatch(text)) return 'he';
  if (RegExp(r'[\u0e00-\u0e7f]').hasMatch(text)) return 'th';
  return 'en';
}

/// 时间戳格式：`[mm:ss.cc]`，与 LRC 解析器认的那套一致。
String _stamp(double seconds) {
  final safe = seconds.isFinite && seconds > 0 ? seconds : 0.0;
  final minutes = safe ~/ 60;
  final rest = safe - minutes * 60;
  final whole = rest.floor();
  final centis = ((rest - whole) * 100).round();
  return '[${minutes.toString().padLeft(2, '0')}:'
      '${whole.toString().padLeft(2, '0')}.'
      '${centis.toString().padLeft(2, '0')}]';
}

String _toLrc(List<double> times, List<String> texts) {
  final buffer = StringBuffer();
  for (var i = 0; i < texts.length; i += 1) {
    if (texts[i].trim().isEmpty) continue;
    buffer
      ..write(_stamp(times[i]))
      ..write(texts[i].trim())
      ..write('\n');
  }
  return buffer.toString();
}

/// 额度类失败：单独抛，避免被「拆成逐行重试」的逻辑吞掉。
class _MachineQuota implements Exception {
  const _MachineQuota(this.reason, this.message);

  final String reason;
  final String message;
}
