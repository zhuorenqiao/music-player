// lib/theme/theme_state.dart
//
// 外观状态机（M3 T4）：九个维度一个 provider 管完，对译 React 的
// theme.tsx（mode/color）+ glass.tsx（transparency/frost）+ wave-style.tsx
// （style/colored/lyricColor/lyricScale/lyricFont）三个 provider —— Flutter 侧
// 合并成一个 ChangeNotifier，消费方（换肤抽屉 / 玻璃滑块 / 波形 / 歌词行）各取
// 所需。
//
// 持久化键全部已留位（storage_keys.dart）：themeMode / themeColor /
// cardTransparency / cardFrost / waveStyle / waveColored / lyricColor /
// lyricScale / lyricFont。
//
// 三条移植要点（每条都有用例钉）：
//   * legacy 迁移（theme.tsx:72-95 逐字）：老 `theme` 键为 system/light/dark
//     → 折进 mode；为 mint/pink/blue → mode 记 dark 且折进 color。
//   * frost 老用户迁移（glass.tsx:37-44）：无 cardFrost 键时 frost =
//     cardTransparency（拆两滑杆前磨砂=透明度）。
//   * glass/frost 值域 0~100，clamp 用 round 语义（Math.round → .round()）。
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/app_prefs.dart';
import '../core/storage_keys.dart';
import 'lyric_fonts.dart';

/// 明暗模式（theme.tsx:18）。
enum ThemeModeSetting { system, light, dark }

/// 主题色（theme.tsx:19）。
enum ThemeColorSetting { mint, pink, blue }

/// 皮肤（theme.tsx 的 SKIN_OPTIONS）：经典 / 中国风 / 插画。
///
/// 中国风与插画都不是「又一档配色」，而是各自一整层独立画框（山水 / 绘本场景），
/// 因此与 [ThemeModeSetting] / [ThemeColorSetting] 并列，而不是折进颜色里。
enum AppSkin { classic, sangmo, kids }

/// 17 波形样式的 id 合法性由 wave_styles.dart 的注册表把关；本层只存字符串。
class ThemeState extends ChangeNotifier {
  ThemeState._(this._prefs, {bool Function()? platformDark})
    : _platformDark = platformDark ?? (() => false);

  /// 装配入口：先把要用到的键都读完再构造（main() 在 runApp 前 await，
  /// 等价 React useLayoutEffect 的「首帧前挂属性」）。
  static Future<ThemeState> load(
    AppPrefs prefs, {
    bool Function()? platformDark,
  }) async {
    final state = ThemeState._(prefs, platformDark: platformDark);
    await state._reload();
    return state;
  }

  /// 兜底构造（默认值，不读 prefs）：给「直接 new AppBootstrap 的测试路径」
  /// 用 —— 要验主题的测试自己传 [load] 出的真实例。
  factory ThemeState.unloaded({bool Function()? platformDark}) =>
      ThemeState._(AppPrefs.inMemory(), platformDark: platformDark);

  final AppPrefs _prefs;
  final bool Function() _platformDark;

  /// 随包字体的加载是异步的，回来时 provider 可能已经 dispose。
  bool _disposed = false;

  ThemeModeSetting _mode = ThemeModeSetting.system;
  ThemeColorSetting _color = ThemeColorSetting.mint;
  AppSkin _skin = AppSkin.classic;
  int _transparency = 0;
  int _frost = 0;
  String _waveStyleId = 'spectrum';
  bool _colored = true;
  String _lyricColor = '';
  int _lyricScale = kLyricScaleDefault;
  String _lyricFontId = 'default';

  /// `system | light | dark`（theme.tsx:18）。
  ThemeModeSetting get mode => _mode;

  /// `mint | pink | blue`。
  ThemeColorSetting get color => _color;

  /// 皮肤：经典 / 中国风 / 插画（见 [AppSkin]）。
  AppSkin get skin => _skin;

  /// 中国风开关：界面里一长串 `skin == AppSkin.sangmo` 读它更清楚。
  bool get isSangmo => _skin == AppSkin.sangmo;

  /// 插画开关（React `data-skin="kids"`）。
  bool get isKids => _skin == AppSkin.kids;

  /// 经典皮肤：主题色只在它下面生效。
  bool get isClassic => _skin == AppSkin.classic;

  /// 0~100，越大越透（glass.tsx:22）。
  int get transparency => _transparency;

  /// 0~100，越大越磨砂。
  int get frost => _frost;

  /// 17 样式之一的 id（缺省 'spectrum'）。
  String get waveStyleId => _waveStyleId;

  /// true = 彩色色带；false = 只留歌词高亮色的亮度层次（wave-style.tsx:21）。
  bool get colored => _colored;

  /// 歌词高亮色 `#rrggbb`；空串 = 跟随主题默认（accentLight）。
  String get lyricColor => _lyricColor;

  /// 歌词字号缩放百分比（[kLyricScaleMin] ~ [kLyricScaleMax]，100 = 设计稿原值）。
  int get lyricScale => _lyricScale;

  /// 缩放系数（1.0 = 原值），歌词行直接乘在字号上。
  double get lyricScaleFactor => _lyricScale / 100;

  /// 歌词字体 id（见 [kLyricFonts]；'default' = 跟随界面字体）。
  String get lyricFontId => _lyricFontId;

  /// 歌词字体本体：存下来的 id 可能已经不在清单里，[findLyricFont] 会兜回默认。
  LyricFontOption get lyricFont => findLyricFont(_lyricFontId);

  /// system 解析后的实际明暗（theme.tsx:113）。
  String get resolvedMode => switch (_mode) {
    ThemeModeSetting.light => 'light',
    ThemeModeSetting.dark => 'dark',
    ThemeModeSetting.system => _platformDark() ? 'dark' : 'light',
  };

  /// 明暗 + 主题色的组合 key：波形这类「变了就重画」的地方拿它当依赖
  ///（theme.tsx:144）。
  String get themeKey => '$resolvedMode-${_color.name}';

  /// 卡面 alpha 缩放系数（app.css --glass-level）：1 = 主题原样，0 = 全透。
  double get glassLevel => 1 - _transparency / 100;

  /// 磨砂强度（app.css --frost-level）：0 = 普通卡面，1 = 全磨砂。
  ///
  /// 与中国风（sangmo）同一套算法：滑杆 0~100 线性，不做皮肤级压缩。
  /// 插画皮肤的整页画由 KidsBackdrop 按 `sigma = frost * 5`（对译 CSS
  /// `blur(frost * 10px)`）+ `brightness(1 + frost * 0.06)` 消费；卡片本身
  /// 不挂 GlassFrostLayer 的 blur（见 PlayerCard / FusedCard 的 kids 分支）。
  double get frostLevel => _frost / 100;

  /// 测试 / 调试可见：legacy 键是否参与了本次迁移。
  bool legacyApplied = false;

  Future<void> _reload() async {
    _mode = await _readMode();
    _color = await _readColor();
    _skin = switch (await _prefs.readString(StorageKeys.themeSkin)) {
      // 显示名从「桑墨」改成「中国风」、从「儿童」改成「插画」，id 不能动：
      // 老用户存下来的皮肤设置要能继续命中。
      'sangmo' => AppSkin.sangmo,
      'kids' => AppSkin.kids,
      _ => AppSkin.classic,
    };
    _transparency = _clamp(
      await _readNumber(StorageKeys.cardTransparency, fallback: 0),
    );
    // frost 老用户迁移（glass.tsx:37-44）：无 cardFrost 键时按透明度回填。
    final hasFrost = _prefs.containsKey(StorageKeys.cardFrost);
    _frost = hasFrost
        ? _clamp(await _readNumber(StorageKeys.cardFrost, fallback: 0))
        : _transparency;
    _waveStyleId =
        (await _prefs.readString(StorageKeys.waveStyle)) ?? 'spectrum';
    // wave-style.tsx:37：`Storage.read(key, true) !== false` —— 只有显式 false 才关。
    _colored = (await _prefs.readString(StorageKeys.waveColored)) != '0';
    _lyricColor = (await _prefs.readString(StorageKeys.lyricColor)) ?? '';
    // 字号：存下来的值可能是旧版写坏的（不是数字 / 越界）—— readNumber 清脏数据，
    // min/max 夹回合法区间（wave-style.tsx:55-62 同语义）。
    final storedScale = await _prefs.readNumber(
      StorageKeys.lyricScale,
      min: kLyricScaleMin,
      max: kLyricScaleMax,
    );
    _lyricScale = storedScale?.round() ?? kLyricScaleDefault;
    // 字体清单可能增删过，存下来的 id 未必还在：findLyricFont 会兜回默认那条。
    _lyricFontId = findLyricFont(await _prefs.readString(StorageKeys.lyricFont)).id;
    // 复古用户：存的是得意黑 / 霞鹜文楷，就先把那份字体挂上（异步，不挡首帧）。
    unawaited(_ensureBundledFont(_lyricFontId));
  }

  /// 随包字体按需注册（见 `lyric_fonts.dart` 的说明：不写进 FontManifest）。
  /// 注册完成后重画一次，让已经渲染的歌词从 fallback 字体切到目标字体。
  Future<void> _ensureBundledFont(String id) async {
    final font = findLyricFont(id);
    if (!isBundledLyricFont(font.family)) return;
    final ready = await ensureLyricFontLoaded(font);
    if (!ready || _disposed || _lyricFontId != id) return;
    notifyListeners();
  }

  Future<int> _readNumber(String key, {required int fallback}) async {
    final raw = await _prefs.readString(key);
    return int.tryParse(raw ?? '') ?? fallback;
  }

  int _clamp(int v) => v.clamp(0, 100);

  /// legacy 迁移（theme.tsx:72-95 逐字）。
  Future<ThemeModeSetting> _readMode() async {
    final stored = await _prefs.readString(StorageKeys.themeMode);
    final parsed = _modeFrom(stored);
    if (parsed != null) return parsed;
    final legacy = await _prefs.readString(StorageKeys.theme);
    switch (legacy) {
      case 'system':
        legacyApplied = true;
        return ThemeModeSetting.system;
      case 'light':
        legacyApplied = true;
        return ThemeModeSetting.light;
      case 'dark':
        legacyApplied = true;
        return ThemeModeSetting.dark;
      case 'mint':
      case 'pink':
      case 'blue':
        // 老的四套主题里，浅色归到 light，其余三色都是深色底。
        legacyApplied = true;
        return ThemeModeSetting.dark;
    }
    return ThemeModeSetting.system;
  }

  Future<ThemeColorSetting> _readColor() async {
    final stored = await _prefs.readString(StorageKeys.themeColor);
    final parsed = _colorFrom(stored);
    if (parsed != null) return parsed;
    final legacy = await _prefs.readString(StorageKeys.theme);
    final legacyColor = _colorFrom(legacy);
    if (legacyColor != null) {
      legacyApplied = true;
      return legacyColor;
    }
    return ThemeColorSetting.mint;
  }

  static ThemeModeSetting? _modeFrom(String? v) => switch (v) {
    'system' => ThemeModeSetting.system,
    'light' => ThemeModeSetting.light,
    'dark' => ThemeModeSetting.dark,
    _ => null,
  };

  static ThemeColorSetting? _colorFrom(String? v) => switch (v) {
    'mint' => ThemeColorSetting.mint,
    'pink' => ThemeColorSetting.pink,
    'blue' => ThemeColorSetting.blue,
    _ => null,
  };

  void setMode(ThemeModeSetting next) {
    if (_mode == next) return;
    _mode = next;
    unawaited(_prefs.writeString(StorageKeys.themeMode, next.name));
    notifyListeners();
  }

  void setColor(ThemeColorSetting next) {
    if (_color == next) return;
    _color = next;
    unawaited(_prefs.writeString(StorageKeys.themeColor, next.name));
    notifyListeners();
  }

  void setSkin(AppSkin next) {
    if (_skin == next) return;
    _skin = next;
    unawaited(_prefs.writeString(StorageKeys.themeSkin, next.name));
    notifyListeners();
  }

  void setTransparency(int value) {
    final v = _clamp(value);
    if (_transparency == v) return;
    _transparency = v;
    unawaited(_prefs.writeString(StorageKeys.cardTransparency, '$v'));
    notifyListeners();
  }

  void setFrost(int value) {
    final v = _clamp(value);
    if (_frost == v) return;
    _frost = v;
    unawaited(_prefs.writeString(StorageKeys.cardFrost, '$v'));
    notifyListeners();
  }

  void setWaveStyle(String id) {
    if (_waveStyleId == id) return;
    _waveStyleId = id;
    unawaited(_prefs.writeString(StorageKeys.waveStyle, id));
    notifyListeners();
  }

  void setColored(bool value) {
    if (_colored == value) return;
    _colored = value;
    unawaited(_prefs.writeString(StorageKeys.waveColored, value ? '1' : '0'));
    notifyListeners();
  }

  void setLyricColor(String hex) {
    if (_lyricColor == hex) return;
    _lyricColor = hex;
    unawaited(_prefs.writeString(StorageKeys.lyricColor, hex));
    notifyListeners();
  }

  /// 字号滑杆：落在 [kLyricScaleMin] ~ [kLyricScaleMax]，取整（wave-style.tsx:84-88）。
  void setLyricScale(int value) {
    final v = value.clamp(kLyricScaleMin, kLyricScaleMax);
    if (_lyricScale == v) return;
    _lyricScale = v;
    unawaited(_prefs.writeNumber(StorageKeys.lyricScale, v));
    notifyListeners();
  }

  /// 字体那一排：不认识的 id 一律折回默认（不写脏值进去）。
  void setLyricFont(String id) {
    final safe = findLyricFont(id).id;
    if (_lyricFontId == safe) return;
    _lyricFontId = safe;
    unawaited(_prefs.writeString(StorageKeys.lyricFont, safe));
    notifyListeners();
    // 得意黑 / 霞鹜文楷是随包 asset，用到时才注册（Web 上按需下载）。
    unawaited(_ensureBundledFont(safe));
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
