import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/ui/android_landscape_system_ui.dart';

void main() {
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  bool sawMode(String mode) => calls.any(
    (call) =>
        call.method == 'SystemChrome.setEnabledSystemUIMode' &&
        call.arguments.toString().contains(mode),
  );

  testWidgets('Android 横屏隐藏系统栏，转回竖屏恢复 edgeToEdge', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(932, 430);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: AndroidLandscapeSystemUi(child: SizedBox.expand()),
        ),
      );
      await tester.pump();

      expect(sawMode('immersiveSticky'), isTrue);

      calls.clear();
      tester.view.physicalSize = const Size(430, 932);
      await tester.pump();
      await tester.pump();

      expect(sawMode('edgeToEdge'), isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('非 Android 平台不碰系统栏通道', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(932, 430);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: AndroidLandscapeSystemUi(child: SizedBox.expand()),
        ),
      );
      await tester.pump();

      expect(
        calls.where(
          (call) => call.method == 'SystemChrome.setEnabledSystemUIMode',
        ),
        isEmpty,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
