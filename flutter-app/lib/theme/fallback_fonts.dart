// lib/theme/fallback_fonts.dart
//
// Web 端随包兜底字体的**第二档：韩文**。
//
// 背景与中文那一档相同（见 `app_theme.dart` 的 `_webCjkFallback`）：CanvasKit
// 下没有系统字体，主家族缺的字会落到引擎自己的兜底 —— 去 `fonts.gstatic.com`
// 按 unicode-range 拉 Noto 分片。国内网络基本拉不全那份韩文分片，于是一行韩语
// 歌词里「有的字出来了、有的还是方块」（线上的截图就是这样：`가▢ 아파하는
// 너를 볼 때마다`，同一行两种结果，正是分片半途失败的样子）。
//
// 中文那一档已经随包（`LightSans`，Noto Sans SC 的 GB2312 子集）—— GB2312 里
// 一个谚文都没有，所以韩语歌词永远轮到引擎兜底。这里再随包一份 Noto Sans KR
// 的**谚文子集**：
//
//   `assets/fonts/LightSansKR.ttf`，2.26MB，由 fontTools 从 Noto Sans KR Regular
//   （SIL OFL，LICENSE 同目录）裁出：现代音节 U+AC00–D7A3 全部 11172 个、谚文字母
//   U+1100–11FF / U+3130–318F、ASCII 与常用标点、全角；丢掉 GSUB/GPOS 等排版表。
//
// 为什么是 `assets:` 而不是 `fonts:`：写进 `fonts:` 会被列进 `FontManifest.json`，
// Flutter Web 会在首帧前把清单里的字体全部下载完（1.58MB 的中文子集还能忍，
// 2.26MB 会再拖慢首帧）。按普通 asset 打包，由 [ensureKoreanFallbackLoaded]
// 在**启动时**并发注册（`main.dart` 里 unawaited，与 prefs / 曲库还原并行）——
// 这一份只影响韩文，绝不拿它挡首帧；开屏那 2 秒足够它落地。
//
// 只在 Web 上注册：桌面 / 移动有系统韩文字体，不必多背一份 2.26MB 的常驻内存。
// 家族名带 `Light` 前缀与中文那份同一套命名，排在 `LightSans` 之后：GB2312 子集
// 里没有谚文，引擎按字形逐个降级时会自然跳到这一款。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/platform_files.dart';

/// 韩文兜底字体的家族名（`pubspec.yaml` 里是普通 asset，靠 FontLoader 注册）。
const String kKoreanFallbackFamily = 'LightSansKR';

/// 字体资源的路径（相对项目根，与 pubspec 的 `assets:` 条目一字不差）。
const String kKoreanFallbackAsset = 'assets/fonts/LightSansKR.ttf';

/// 谚文区：字母 U+1100–11FF、兼容字母 U+3130–318F、现代音节 U+AC00–D7A3。
final RegExp _hangul = RegExp(
  r'[\u1100-\u11ff\u3130-\u318f\uac00-\ud7a3]',
);

/// 这段文字里有没有韩文（单个字母「ㄱ」这种也算）。
///
/// 歌词页当前没用到它（字体是启动时就拉的），留着给「只给含韩文的段落额外
/// 安排对位 / 字距」这类后续调整，也方便测试断言。
bool hasHangul(String text) => _hangul.hasMatch(text);

/// 兜底字体注册成功的次数。
///
/// `app.dart` 监听它：字体到货时整树重建一次，让已经按「没这款字」排过版的段落
/// 重新排版（否则那几行方块会一直留在画面上，直到下一次真的重排）。
final ValueNotifier<int> kFallbackFontEpoch = ValueNotifier<int>(0);

/// 韩文兜底字体是否已注册进引擎（没注册时韩文仍会落到引擎兜底）。
bool get koreanFallbackReady => _ready;
bool _ready = false;

Future<bool>? _job;

/// 把韩文兜底字体注册进引擎，返回 true 表示已就绪。
///
/// 幂等：同一份字体被并发请求时共用同一个 Future；失败不抛错（歌词继续沿
/// fallback 链降级，只是韩文仍然可能画方块），清掉缓存后下次调用可重试。
/// 非 Web 平台直接返回 false —— 那边有系统韩文字体，不需要这一档。
Future<bool> ensureKoreanFallbackLoaded() {
  if (!platformIsWeb) return Future<bool>.value(false);
  if (_ready) return Future<bool>.value(true);

  final running = _job;
  if (running != null) return running;

  final job = _register();
  _job = job;
  unawaited(job.then((ready) {
    if (!ready) _job = null;
  }));
  return job;
}

Future<bool> _register() async {
  try {
    final loader = FontLoader(kKoreanFallbackFamily)
      ..addFont(rootBundle.load(kKoreanFallbackAsset));
    await loader.load();
    _ready = true;
    kFallbackFontEpoch.value += 1;
    return true;
  } catch (error) {
    // 缺资源 / 断网都走这里：不抛、不阻断渲染，下次调用重试。
    debugPrint('korean fallback font unavailable: $error');
    return false;
  }
}
