// lib/core/device_profile.dart
//
// 设备形态：这一版只关心「是不是电视」。
//
// 为什么必须在 runApp 之前问一次：电视与手机在**按键语义**上是相反的 ——
// 桌面版把 ←→ 绑成快退 / 快进、↑↓ 绑成音量（`core/shortcuts.dart`），而电视
// 遥控器只有一组方向键，它必须留给 Focus 遍历，否则焦点永远停在原地，界面上
// 除了播放键以外什么都点不到。这套分流没有「首帧之后再切」的余地：快捷键表
// 是编译期常量之外的运行期读值，晚了就会先吞掉几次按键。
//
// 判定放在原生（MainActivity 的 `com.lightmusic.light_music/device` 通道）：
// UiMode TELEVISION / leanback 特性 / android.hardware.type.television 三条里
// 任意一条成立即算电视 —— Android TV、小米电视、部分盒子都能命中。
//
// 桌面（Windows / macOS / Linux）与 Web 一律按非电视处理；Web 上
// MethodChannel 没有实现，异常直接吞掉，行为与改动前完全一致。
//
// 调试：`flutter run --dart-define=TV_MODE=true` 可以在桌面 / 浏览器上强制
// 打开电视模式（焦点导航 + 放大字号），用来在没有电视的情况下核对版式。
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 电视模式的全局字号放大倍数（10-foot UI 的粗调）。
///
/// 1080p 电视在 Android 上常见两种逻辑尺寸：1920×1080dp（density 1.0）与
/// 960×540dp（density 2.0）。后者的 13~14sp 正文字在 2.5~3 米外偏小，整页
/// 放大 20% 后接近电视上常见的 16~17sp 观感；版式本身已经有三档断点，
/// 1.2 倍仍在各档的余量内（960×540 走「手机横屏」那套单视图）。
const double kTvTextScale = 1.2;

/// 设备形态快照（启动时探测一次，之后只读）。
abstract final class DeviceProfile {
  static bool _tv = false;
  static bool _touch = true;
  static bool _detected = false;

  /// 当前设备是不是电视（遥控器为主输入）。
  static bool get isTv => _tv;

  /// 当前设备有没有触摸屏。电视通常为 false；接了鼠标也不影响这个值。
  static bool get hasTouchscreen => _touch;

  /// 启动时调用一次。重复调用（热重启 / 测试）不会重复走通道。
  ///
  /// 失败一律回落到「不是电视」：探测出错时宁可走手机 / 桌面那套已知可用的
  /// 交互，也不要把方向键从桌面快捷键手里抢走。
  static Future<void> detect() async {
    if (_detected) return;
    _detected = true;
    // 调试开关优先：桌面 / Web 也能复现电视版式。
    if (const bool.fromEnvironment('TV_MODE')) {
      _tv = true;
      _touch = false;
      return;
    }
    if (kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      const channel = MethodChannel('com.lightmusic.light_music/device');
      _tv = await channel.invokeMethod<bool>('isTelevision') ?? false;
      _touch = await channel.invokeMethod<bool>('hasTouchscreen') ?? true;
    } catch (_) {
      // 通道不存在 / 原生异常：保持默认（非电视）。
    }
  }

  /// 测试与「桌面端预览电视版式」用：直接改快照，不再走通道。
  @visibleForTesting
  static void debugSet({required bool isTv, bool hasTouchscreen = false}) {
    _tv = isTv;
    _touch = hasTouchscreen;
    _detected = true;
  }
}
