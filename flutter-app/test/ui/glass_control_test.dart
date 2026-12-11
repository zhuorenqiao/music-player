// test/ui/glass_control_test.dart
//
// M3 T7：玻璃双滑块 —— 面板渲染、滑杆写 ThemeState 并持久化、glassLevel 换算。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/core/app_prefs.dart';
import 'package:light_music/core/storage_keys.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/theme/theme_state.dart';
import 'package:light_music/ui/glass_control.dart';
import 'package:light_music/ui/lyric_color_button.dart';
import 'package:provider/provider.dart';

Widget wrap(ThemeState state, {AppTokens tokens = AppTokens.dark}) => MultiProvider(
  providers: [ChangeNotifierProvider<ThemeState>.value(value: state)],
  child: MaterialApp(
    theme: buildTheme(tokens: tokens),
    home: Scaffold(
      body: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [const LyricColorButton(), const SizedBox(width: 8), const GlassControl()],
        ),
      ),
    ),
  ),
);

void main() {
  /// 水滴那颗图标（`Icons.water_drop_outlined`）的 Icon widget。
  Icon dropIcon(WidgetTester tester) => tester.widget<Icon>(
    find.byWidgetPredicate(
      (w) => w is Icon && w.icon == Icons.water_drop_outlined,
    ),
  );

  testWidgets('水滴按钮打开面板：透明/磨砂两行滑杆与 % 文案', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 600);
    addTearDown(tester.view.reset);
    final state = await ThemeState.load(AppPrefs.inMemory());
    await tester.pumpWidget(wrap(state));

    expect(find.bySemanticsLabel('卡面透明度与毛玻璃'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('卡面透明度与毛玻璃'));
    await tester.pump();

    expect(find.text('透明'), findsOneWidget);
    expect(find.text('磨砂'), findsOneWidget);
    expect(find.text('0%'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('拖滑杆写 ThemeState 并持久化（50%）', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 600);
    addTearDown(tester.view.reset);
    final prefs = AppPrefs.inMemory();
    final state = await ThemeState.load(prefs);
    await tester.pumpWidget(wrap(state));

    await tester.tap(find.bySemanticsLabel('卡面透明度与毛玻璃'));
    await tester.pump();

    // 滑杆是 Material Slider：直接向滑轨中点拖（分度 100，中点 = 50）。
    final track = find.byType(Slider).first;
    final rect = tester.getRect(track);
    await tester.dragFrom(
      rect.centerLeft,
      Offset(rect.width / 2, 0),
    );
    await tester.pumpAndSettle();

    expect(state.transparency, 50, reason: '滑轨中点 ≈ 50（divisions=100）');
    expect(state.glassLevel, closeTo(0.5, 0.001));
    expect(await prefs.readString(StorageKeys.cardTransparency), '50');
    expect(tester.takeException(), isNull);
  });

  testWidgets('拖滑杆不弹百分比气泡：两根滑杆都关掉 value indicator', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 600);
    addTearDown(tester.view.reset);
    final state = await ThemeState.load(AppPrefs.inMemory());
    await tester.pumpWidget(wrap(state));

    await tester.tap(find.bySemanticsLabel('卡面透明度与毛玻璃'));
    await tester.pump();

    // 透明 / 磨砂两根滑杆各自解析出的主题都必须是 never（默认 onlyForDiscrete
    // 会在拖拽时弹气泡，这条断言就是用来区分旧行为的）。
    final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
    expect(sliders, hasLength(2));
    for (final slider in sliders) {
      final theme = SliderTheme.of(tester.element(find.byWidget(slider)));
      expect(theme.showValueIndicator, ShowValueIndicator.never);
    }

    // 关掉气泡不影响拖动本身：拖到中点仍然写 50%。
    final rect = tester.getRect(find.byType(Slider).first);
    final gesture = await tester.startGesture(rect.centerLeft);
    await gesture.moveBy(Offset(rect.width / 2, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(state.transparency, 50);
    expect(
      find.text('50%'),
      findsOneWidget,
      reason: '拖完之后仍由右侧那格静态文案报数',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('水滴颜色跟顶栏那三颗图标同一档：暗色纯白', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 600);
    addTearDown(tester.view.reset);

    // 与 header.dart 的 `ink` 一样：暗色统一纯白，不再吃 accentLight。
    final state = await ThemeState.load(AppPrefs.inMemory());
    await tester.pumpWidget(wrap(state, tokens: AppTokens.dark));
    await tester.pump();
    expect(dropIcon(tester).color, Colors.white);
  });

  testWidgets('水滴颜色跟顶栏那三颗图标同一档：浅色 text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 600);
    addTearDown(tester.view.reset);

    // 浅色与顶栏图标同一档主文本色（CSS `--text` → AppTokens.text）。
    final state = await ThemeState.load(AppPrefs.inMemory());
    await tester.pumpWidget(wrap(state, tokens: AppTokens.lightMint));
    await tester.pump();
    expect(
      tester.element(find.byType(GlassControl)).tokens.brightness,
      Brightness.light,
      reason: '前提：浅色 token 表确实是 light',
    );
    expect(dropIcon(tester).color, AppTokens.lightMint.text);
  });

  test('glassLevel 换算：0→1、100→0、50→0.5', () async {
    final state = await ThemeState.load(AppPrefs.inMemory());
    state.setTransparency(0);
    expect(state.glassLevel, 1.0);
    state.setTransparency(100);
    expect(state.glassLevel, 0.0);
    state.setTransparency(50);
    expect(state.glassLevel, closeTo(0.5, 0.001));
  });
}
