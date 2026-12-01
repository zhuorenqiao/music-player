// test/window_title_bar_test.dart
//
// Windows 自绘标题栏（用户要求：不要系统那条最小化 / 最大化 / 关闭，像酷狗
// 桌面端那样集成进卡片里）。这一份只测「界面这一层」：
//   * 非 Windows 平台一行都不多画（Web / 安卓的版式不受影响）；
//   * Windows 上标题栏 46px，品牌与三颗按钮都在，点下去发的是对应指令；
//   * 最大化态由原生推回来时，图标从「最大化」切到「还原」；
//   * 在空白处按下鼠标 = 开始拖窗口（不是等手势滑够距离）。
//
// 原生那一半（窗口样式 / WM_NCCALCSIZE / 模态移动循环）只能真机看，见
// `windows/runner/win32_window.cpp` 与 `flutter_window.cpp`。
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:light_music/core/window_chrome.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/ui/window_title_bar.dart';

void main() {
  final calls = <MethodCall>[];
  const channel = MethodChannel('light_music/window_chrome');

  setUp(() {
    calls.clear();
    WindowChrome.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'isMaximized') return false;
          return null;
        });
  });

  tearDown(() {
    WindowChrome.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  /// 在指定「当前平台」下跑一段测试。
  ///
  /// `debugDefaultTargetPlatformOverride` 必须在测试体返回**之前**复位：
  /// 框架的 invariant 检查发生在测试体结束、tearDown 之前。
  Future<void> onPlatform(
    TargetPlatform platform,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  Future<void> pumpFrame(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTokens.dark.themeData,
        home: const Scaffold(body: WindowFrame(child: Text('页面'))),
      ),
    );
    await tester.pump();
  }

  /// 原生 → Dart 的调用（`maximizedChanged`）。
  Future<void> pushMaximized(WidgetTester tester, bool value) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'light_music/window_chrome',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('maximizedChanged', value),
          ),
          (_) {},
        );
    await tester.pump();
  }

  testWidgets('非 Windows 平台原样返回，不画标题栏', (tester) async {
    await onPlatform(TargetPlatform.macOS, () async {
      await pumpFrame(tester);

      expect(find.byKey(const Key('window-title-bar')), findsNothing);
      expect(find.text('流光音乐'), findsNothing);
      expect(find.text('页面'), findsOneWidget);
      // 页面从窗口顶端开始，没有被标题栏切走 46px。
      expect(tester.getTopLeft(find.text('页面')).dy, 0);
      expect(calls, isEmpty);
    });
  });

  testWidgets('Windows：标题栏 46px，品牌 + 三颗按钮就位', (tester) async {
    await onPlatform(TargetPlatform.windows, () async {
      await pumpFrame(tester);

      final bar = find.byKey(const Key('window-title-bar'));
      expect(bar, findsOneWidget);
      expect(tester.getSize(bar).height, kWindowTitleBarHeight);
      expect(tester.getSize(bar).width, 1200);
      expect(find.text('流光音乐'), findsOneWidget);
      expect(find.byKey(const Key('window-minimize')), findsOneWidget);
      expect(find.byKey(const Key('window-maximize')), findsOneWidget);
      expect(find.byKey(const Key('window-close')), findsOneWidget);
      // 页面被让到标题栏下面。
      expect(
        tester.getTopLeft(find.text('页面')).dy,
        greaterThanOrEqualTo(kWindowTitleBarHeight),
      );
    });
  });

  testWidgets('三颗按钮发出对应的原生指令', (tester) async {
    await onPlatform(TargetPlatform.windows, () async {
      await pumpFrame(tester);

      await tester.tap(find.byKey(const Key('window-minimize')));
      await tester.tap(find.byKey(const Key('window-maximize')));
      await tester.tap(find.byKey(const Key('window-close')));
      await tester.pump();

      expect(
        calls
            .map((call) => call.method)
            .where((method) => method != 'isMaximized'),
        ['minimize', 'toggleMaximize', 'close'],
      );
    });
  });

  testWidgets('窗口按钮可用 Tab 聚焦并按 Enter 激活', (tester) async {
    await onPlatform(TargetPlatform.windows, () async {
      await pumpFrame(tester);
      calls.clear();

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(
        calls.map((call) => call.method),
        contains('minimize'),
      );
    });
  });

  testWidgets('最大化态由原生推回来：图标切到「还原」', (tester) async {
    await onPlatform(TargetPlatform.windows, () async {
      await pumpFrame(tester);

      expect(find.bySemanticsLabel('最大化'), findsOneWidget);
      expect(find.bySemanticsLabel('还原'), findsNothing);

      await pushMaximized(tester, true);
      expect(find.bySemanticsLabel('还原'), findsOneWidget);
      expect(find.bySemanticsLabel('最大化'), findsNothing);

      await pushMaximized(tester, false);
      expect(find.bySemanticsLabel('最大化'), findsOneWidget);
    });
  });

  testWidgets('标题栏空白处按下即开始拖窗，双击切最大化', (tester) async {
    await onPlatform(TargetPlatform.windows, () async {
      await pumpFrame(tester);

      // 品牌右侧的空白（避开三颗按钮与品牌文字）。
      const blank = Offset(600, kWindowTitleBarHeight / 2);
      final gesture = await tester.startGesture(blank);
      // 不移动、不等手势 slop：按下这一帧就该发指令。
      await tester.pump();
      expect(calls.where((call) => call.method == 'startDragging'), hasLength(1));
      await gesture.up();
      await tester.pump();

      // 双击（两次同点按下）→ toggleMaximize。
      calls.clear();
      await tester.tapAt(blank);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tapAt(blank);
      await tester.pump();
      expect(calls.map((call) => call.method), contains('toggleMaximize'));
    });
  });

  testWidgets('八条缩放热区只在非最大化时铺开', (tester) async {
    await onPlatform(TargetPlatform.windows, () async {
      await pumpFrame(tester);

      // 右下角：按下即发 startResizing（bottomRight）。
      await tester.tapAt(const Offset(1197, 797));
      await tester.pump();
      final resize = calls.where((call) => call.method == 'startResizing');
      expect(resize, isNotEmpty);
      expect((resize.first.arguments as Map)['edge'], 'bottomRight');

      calls.clear();
      await pushMaximized(tester, true);
      await tester.tapAt(const Offset(1197, 797));
      await tester.pump();
      expect(calls.where((call) => call.method == 'startResizing'), isEmpty);
    });
  });
}
