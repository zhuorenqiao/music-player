// lib/theme/lyric_fonts.dart
//
// 「T」面板里可选的歌词字体：对译 React 版 `src/lib/lyric-fonts.ts` 的
// `LYRIC_FONTS`（9 款，id 与 React 一字不差 —— 只影响本机 prefs，跨端不必互通，
// 但同一套 id 让两边的设置项看起来是同一件事）。
//
// 两种来源：
//   * 系统已装字体（思源宋 / 汉仪黑 / Noto 黑 / 等线细 / 楷体 / 等宽码）——
//     即时生效、零体积，缺了按 `fallback` 逐级落到同气质的字上；
//   * 随包内置的开源字体（得意黑 / 霞鹜文楷）—— 放在 `assets/fonts`，pubspec
//     里注册成 `LyricSmiley` / `LyricWenKai` 两个家族，离线可用。
//
// 与 React 版的差别只在「怎么找到字体」：Web 那边按 `font-family` 栈逐个试，
// Flutter 这边是 `fontFamily` + `fontFamilyFallback`（引擎按**字形**逐字降级，
// 主家族没有的字自动落到后面几个）；家族名带 Lyric 前缀同样是为了不和用户系统
// 里装的同名开源字体打架。
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import '../core/platform_files.dart';
import 'fallback_fonts.dart';

/// 一款可选字体。
class LyricFontOption {
  const LyricFontOption({
    required this.id,
    required this.name,
    required this.hint,
    this.family = '',
    this.fallback = const <String>[],
  });

  /// 存进 prefs 的 id；改名会让旧值失效，由 [findLyricFont] 兜回默认。
  final String id;

  /// 面板按钮上的文字（用该字体自己渲染）与读屏名。
  final String name;

  /// 提示里的补充说明：这款字是什么气质。
  final String hint;

  /// 主字体家族；空串表示跟随界面默认字体。
  final String family;

  /// 主家族缺字时的降级链（同一套「气质」的字按优先级排）。
  final List<String> fallback;

  /// true = 跟随界面字体（React 的 `stack: ''`）。
  bool get isDefault => family.isEmpty;
}

/// 字体清单（顺序即面板里 3 列网格的排布，默认那款排第一）。
const List<LyricFontOption> kLyricFonts = <LyricFontOption>[
  LyricFontOption(id: 'default', name: '默认', hint: '界面字体'),
  LyricFontOption(
    id: 'song',
    name: '思源宋',
    hint: '粗衬线，海报/杂志感',
    family: 'Source Han Serif SC',
    fallback: <String>['Noto Serif SC', 'Songti SC', 'SimSun', 'serif'],
  ),
  LyricFontOption(
    id: 'hyhei',
    name: '汉仪黑',
    hint: '商业黑体，块面硬朗',
    family: 'HYZhongHei 197',
    fallback: <String>['Noto Sans SC', 'Microsoft YaHei', 'sans-serif'],
  ),
  LyricFontOption(
    id: 'noto',
    name: 'Noto 黑',
    hint: '中性无衬线，干净',
    family: 'Noto Sans SC',
    fallback: <String>['PingFang SC', 'Microsoft YaHei', 'sans-serif'],
  ),
  LyricFontOption(
    id: 'deng',
    name: '等线细',
    hint: '极细笔画，轻盈',
    family: 'DengXian Light',
    fallback: <String>['DengXian', 'Noto Sans SC', 'Microsoft YaHei'],
  ),
  LyricFontOption(
    id: 'kai',
    name: '楷体',
    hint: '手写书法，笔锋',
    family: 'KaiTi',
    fallback: <String>['STKaiti', 'Kaiti SC', 'Noto Serif SC'],
  ),
  LyricFontOption(
    id: 'mono',
    name: '等宽码',
    hint: '终端等宽，科技感',
    family: 'Cascadia Code',
    fallback: <String>['Consolas', 'Noto Sans SC', 'Microsoft YaHei', 'monospace'],
  ),
  LyricFontOption(
    id: 'smiley',
    name: '得意黑',
    hint: '倾斜显示体，最有潮流感',
    // pubspec 里注册的家族名（权重与 React 版一致：它就是唯一的字重）。
    family: 'LyricSmiley',
    fallback: <String>['Smiley Sans Oblique', 'Noto Sans SC', 'Microsoft YaHei'],
  ),
  LyricFontOption(
    id: 'wenkai',
    name: '霞鹜文楷',
    hint: '文楷手写体，温润有笔锋',
    family: 'LyricWenKai',
    fallback: <String>['LXGW WenKai', 'Noto Serif SC', 'KaiTi'],
  ),
];

/// 默认那款（跟随界面字体），也是找不到已存 id 时的兜底。
///
/// 直接取清单第一条，不再另写一份常量：两份定义一旦分叉，面板上的选中态
/// 就会和「当前实际字体」对不上。
final LyricFontOption kDefaultLyricFont = kLyricFonts.first;

/// 按 id 取一款；不认识就兜回默认。
LyricFontOption findLyricFont(String? id) {
  for (final font in kLyricFonts) {
    if (font.id == id) return font;
  }
  return kDefaultLyricFont;
}

/// 歌词字号缩放的取值范围（百分比）。100 = 设计稿原值（React 版
/// `wave-style.tsx:21-23` 同值）。
const int kLyricScaleMin = 70;
const int kLyricScaleMax = 150;
const int kLyricScaleDefault = 100;

/// 字号滑杆的步长（React 版 `step={5}`）。
const int kLyricScaleStep = 5;

/// 百分比 → 缩放系数（1.0 = 原值）。
double lyricScaleFactor(int percent) => percent / 100;

/// 文本样式最后一次装配：主家族 + 降级链，默认那款原样返回（跟随界面字体）。
///
/// `fontFamily` 传空串在 Flutter 里等于「用主题字体」，所以默认那款直接不写。
TextStyle applyLyricFont(TextStyle style, LyricFontOption font) {
  if (font.isDefault) return style;
  return style.copyWith(
    fontFamily: font.family,
    fontFamilyFallback: _fallbackWithLocalCjk(font.fallback),
  );
}

/// 降级链末尾补上随包中文子集（只在 Web）。
///
/// 选的是系统字体（思源宋 / 楷体 / 等宽码……）时，Web 上一款都装不到，
/// 缺字会直接落到引擎的 `fonts.gstatic.com` 兜底 —— 断网环境下歌词迟迟不出来。
/// 把 `LightSans`（GB2312 子集）排在最后，至少常用汉字能就地渲染。
///
/// 再往后排 `LightSansKR`（谚文子集，启动时并发注册）：中文那款没有韩文，
/// 韩语歌词 / 歌名不把这一款垫在后面就还是一行方块（见 `fallback_fonts.dart`）。
List<String>? _fallbackWithLocalCjk(List<String> fallback) {
  final list = fallback.toList();
  if (platformIsWeb) {
    for (final family in <String>['LightSans', kKoreanFallbackFamily]) {
      if (!list.contains(family)) list.add(family);
    }
  }
  return list.isEmpty ? null : list;
}

// ---------------------------------------------------------------------------
// 随包字体的按需注册
// ---------------------------------------------------------------------------

/// 随包字体的资源路径。
///
/// 这两款字体在 `pubspec.yaml` 里是**普通 asset**，不是 `fonts:` —— 写进
/// `fonts:` 会被列进 `assets/FontManifest.json`，而 Flutter Web 引擎会在首帧
/// 之前把清单里所有字体下载完（文楷 24.7MB），首屏就要白等十几秒。改成普通
/// asset 后，只有真正选到这两款字时才走 [ensureLyricFontLoaded] 注册。
const Map<String, String> kBundledLyricFontAssets = <String, String>{
  'LyricSmiley': 'assets/fonts/LyricSmiley.ttf',
  'LyricWenKai': 'assets/fonts/LyricWenKai.ttf',
};

/// 每个家族只跑一次加载；同一字体被并发请求时共用同一个 Future。
final Map<String, Future<bool>> _bundledFontJobs = <String, Future<bool>>{};

/// 已成功注册的家族。
final Set<String> _bundledFontReady = <String>{};

/// 这款家族名是不是随包内置字体（只有内置的才需要运行时注册）。
bool isBundledLyricFont(String family) =>
    kBundledLyricFontAssets.containsKey(family);

/// 随包字体是否已注册进引擎（没注册时文字会落到 `fontFamilyFallback`）。
bool isBundledLyricFontReady(String family) =>
    _bundledFontReady.contains(family);

/// 把随包字体注册进引擎，返回 true 表示字体已就绪。
///
/// 加载失败（缺资源、断网）不抛错也不阻断渲染：歌词继续沿 fallback 链降级，
/// 下次调用会重试（失败的 Future 不会留在缓存里）。
Future<bool> ensureLyricFontLoaded(LyricFontOption font) {
  final asset = kBundledLyricFontAssets[font.family];
  if (asset == null) return Future<bool>.value(false);
  if (_bundledFontReady.contains(font.family)) return Future<bool>.value(true);

  final running = _bundledFontJobs[font.family];
  if (running != null) return running;

  final job = _loadBundledFont(font.family, asset);
  _bundledFontJobs[font.family] = job;
  job.then((ready) {
    if (!ready) _bundledFontJobs.remove(font.family);
  });
  return job;
}

Future<bool> _loadBundledFont(String family, String asset) async {
  try {
    final loader = FontLoader(family)..addFont(rootBundle.load(asset));
    await loader.load();
    _bundledFontReady.add(family);
    return true;
  } catch (_) {
    return false;
  }
}
