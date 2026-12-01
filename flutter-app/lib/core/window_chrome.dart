// lib/core/window_chrome.dart
//
// Windows 无边框窗口的原生出口。通道对端在 `windows/runner/flutter_window.cpp`
// （`light_music/window_chrome`），无边框的窗口样式在 `win32_window.cpp`。
//
// 为什么要有这一层：Windows 端不再用系统那条标题栏 —— 系统的最小化 / 最大化 /
// 关闭与「流光音乐」的卡片是两种材质，用户要求像酷狗桌面端那样把三颗按钮画进
// 卡片里（见 `ui/window_title_bar.dart`）。窗口一旦去掉 WS_CAPTION，最小化 /
// 最大化 / 拖动 / 八向缩放就全落到应用自己身上，这个文件是那组动作的唯一出口。
//
// 约定（与 `core/platform_services.dart` 同一套「平台能力可缺席」的思路）：
//   * 非 Windows / Web 上一律 [isSupported] = false，方法全是空操作，界面原样；
//   * 调用失败（插件缺失、窗口已销毁、widget 测试里没有原生端）只 debugPrint，
//     绝不抛 —— 一颗点不动的按钮不该把界面打崩；
//   * [maximized] 由原生在每次 WM_SIZE 之后推回来，标题栏据此在「最大化 /
//     还原」两种图标之间切。
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 窗口边缘，与 Windows 的 `HT*` 命中码一一对应（见原生 `ResizeEdgeToHitTest`）。
enum WindowResizeEdge {
  left,
  right,
  top,
  bottom,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
}

/// 窗口动作的 Dart 侧包装。
class WindowChrome {
  WindowChrome._();

  static const MethodChannel _channel = MethodChannel('light_music/window_chrome');

  /// 当前平台是不是「自己画标题栏」的 Windows 桌面。
  ///
  /// `defaultTargetPlatform` 而不是 `Platform.isWindows`：widget 测试与
  /// `debugDefaultTargetPlatformOverride` 都靠它生效，也顺手把 Web 挡在外面。
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// 窗口当前是否最大化。初值 false，[bind] 之后由原生推真实值。
  static final ValueNotifier<bool> maximized = ValueNotifier<bool>(false);

  static bool _bound = false;

  /// 挂上原生的回调并拉一次初始状态。幂等：`WindowFrame` 挂载时调，重复调无害。
  static void bind() {
    if (!isSupported || _bound) return;
    _bound = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'maximizedChanged') {
        final value = call.arguments;
        if (value is bool) maximized.value = value;
      }
      return null;
    });
    // 首帧之前窗口已经建好，先问一次：用快捷键 / 任务栏最大化启动时会直接
    // 落在最大化态，图标不能默认画成「最大化」。
    _invoke<bool>('isMaximized').then((value) {
      if (value != null) maximized.value = value;
    });
  }

  /// 最小化到任务栏。
  static Future<void> minimize() => _invoke<void>('minimize');

  /// 最大化 ⇄ 还原。
  static Future<void> toggleMaximize() => _invoke<void>('toggleMaximize');

  /// 关闭窗口（走正常的 WM_CLOSE，退出逻辑与点系统叉一样）。
  static Future<void> close() => _invoke<void>('close');

  /// 开始拖动窗口。由标题栏的空白处触发。
  ///
  /// 原生端是 `WM_NCLBUTTONDOWN(HTCAPTION)`：交给系统的模态移动循环，因此
  /// 贴边分屏（Aero Snap）、拖到顶部最大化这些系统手势都还在。
  static Future<void> startDragging() => _invoke<void>('startDragging');

  /// 从某条边开始缩放。由铺在窗口四周的热区触发（见 `WindowFrame`）。
  static Future<void> startResizing(WindowResizeEdge edge) => _invoke<void>(
    'startResizing',
    <String, Object?>{'edge': edge.name},
  );

  static Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } catch (error) {
      // MissingPluginException / 通道关闭都不该冒到界面：窗口按钮是锦上添花，
      // 退化成「点了没反应」远好过红屏。
      debugPrint('window chrome "$method" failed: $error');
      return null;
    }
  }

  /// 仅供测试：把绑定状态与最大化标记复位（`testWidgets` 之间不共享静态态）。
  @visibleForTesting
  static void debugReset() {
    _bound = false;
    maximized.value = false;
  }
}
