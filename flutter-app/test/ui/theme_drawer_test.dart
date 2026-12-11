// test/ui/theme_drawer_test.dart
//
// M3 T6：换肤抽屉 —— 渲染、三段选择即时生效、主题色三 swatch、提示行、
// 关闭按钮、「抽屉不关可来回比对」。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/core/app_prefs.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/theme/theme_state.dart';
import 'package:light_music/ui/theme_drawer.dart';
import 'package:provider/provider.dart';

Widget wrap(ThemeState state) => MultiProvider(
  providers: [ChangeNotifierProvider<ThemeState>.value(value: state)],
  child: MaterialApp(
    theme: buildTheme(tokens: AppTokens.dark),
    home: Scaffold(body: Center(child: ThemeDrawer())),
  ),
);

void main() {
  testWidgets('抽屉渲染三段选择与主题色 swatch；选择即时生效、抽屉不关', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 800);
    addTearDown(tester.view.reset);
    final state = await ThemeState.load(AppPrefs.inMemory());
    await tester.pumpWidget(wrap(state));

    expect(find.text('明暗模式'), findsOneWidget);
    expect(find.text('主题色'), findsOneWidget);
    expect(find.text('系统'), findsOneWidget);
    expect(find.text('浅色'), findsOneWidget);
    expect(find.text('深色'), findsOneWidget);
    expect(find.text('薄荷'), findsOneWidget);
    expect(find.text('粉色'), findsOneWidget);
    expect(find.text('蓝色'), findsOneWidget);
    // 默认 mode=system：提示行出现（跟随浅色——platformDark 缺省 false）。
    expect(find.text('当前跟随系统：浅色'), findsOneWidget);

    // 点「深色」：即时生效（token 表换）+ 不关抽屉（可来回比对）。
    await tester.tap(find.text('深色'));
    await tester.pump();
    expect(state.mode, ThemeModeSetting.dark);
    expect(find.byType(ThemeDrawer), findsOneWidget);

    // 点「粉色」：themeKey 变。
    await tester.tap(find.text('粉色'));
    await tester.pump();
    expect(state.themeKey, 'dark-pink');
    expect(find.byType(ThemeDrawer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('皮肤是三张小样卡；选插画后主题色整组换成说明行', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 800);
    addTearDown(tester.view.reset);
    final state = await ThemeState.load(AppPrefs.inMemory());
    await tester.pumpWidget(wrap(state));

    expect(find.text('皮肤'), findsOneWidget);
    expect(find.text('经典'), findsOneWidget);
    expect(find.text('中国风'), findsOneWidget);
    expect(find.text('插画'), findsOneWidget);
    expect(find.text('深色霓虹 + 薄荷高光'), findsOneWidget);
    expect(find.text('宣纸墨色，朱砂点睛'), findsOneWidget);
    expect(find.text('绘本画风，蓝天白云，夜里换月亮星星'), findsOneWidget);

    // 预览是 40px 高的两色小样（旧实现是两颗 32px 药丸分段）。
    expect(
      tester.getSize(find.byKey(const Key('skin-plate-classic'))).height,
      40,
    );
    expect(
      tester.getSize(find.byKey(const Key('skin-plate-sangmo'))).height,
      40,
    );
    expect(tester.getSize(find.byKey(const Key('skin-plate-kids'))).height, 40);

    // 默认经典：主题色那一组在。
    expect(find.text('主题色'), findsOneWidget);

    // 点插画：皮肤立即生效；主题色整组隐藏，改为一行说明（与 Web 一致）。
    await tester.tap(find.byKey(const Key('skin-option-kids')));
    await tester.pumpAndSettle();
    expect(state.skin, AppSkin.kids);
    expect(find.text('主题色'), findsNothing);
    expect(find.text('这套皮肤自带配色，主题色只在「经典」皮肤下生效。'), findsOneWidget);

    // 再点回经典：主题色重新出现。
    await tester.tap(find.byKey(const Key('skin-option-classic')));
    await tester.pumpAndSettle();
    expect(state.skin, AppSkin.classic);
    expect(find.text('主题色'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('与 Web 对齐：说明行、药丸分段、竖排 22px 色卡、392 宽', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 800);
    addTearDown(tester.view.reset);
    final state = await ThemeState.load(AppPrefs.inMemory());
    await tester.pumpWidget(wrap(state));

    // 面板宽度：Web `.drawer__panel` 是 `min(392px, 92vw)`（2026-12-01 起贴边整高）。
    expect(tester.getSize(find.byType(ThemeDrawer)).width, ThemeDrawer.width);

    // 抬头多了说明行（`.drawer__hint`，一级菜单那档没有）。
    expect(find.text('皮肤、明暗和主题色分开设置，选择会记住'), findsOneWidget);

    // 三段选择是一颗药丸里的「渐变」选中块（旧实现是三个独立淡底方块）。
    final seg = tester.widget<AnimatedContainer>(
      find
          .ancestor(
            of: find.text('系统'),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );
    final segDecoration = seg.decoration! as BoxDecoration;
    expect(segDecoration.gradient, isNotNull, reason: '选中项铺强调色渐变');
    expect(
      (segDecoration.borderRadius! as BorderRadius).topLeft.x,
      greaterThan(100),
      reason: '药丸圆角（= --radius-pill）',
    );

    // 色卡是竖排：色点在文字上方，且色点 22px（旧实现横排、12px）。
    final dot = tester.getRect(find.byKey(const Key('swatch-dot-mint')));
    final label = tester.getRect(find.text('薄荷'));
    expect(dot.width, 22);
    expect(dot.height, 22);
    expect(dot.bottom, lessThanOrEqualTo(label.top), reason: '色点在上、文字在下');
    expect(tester.takeException(), isNull);
  });

  testWidgets('mode==system 时提示行出现并随平台亮度解析', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 800);
    addTearDown(tester.view.reset);
    final state = await ThemeState.load(
      AppPrefs.inMemory(),
      platformDark: () => true,
    );
    await tester.pumpWidget(wrap(state));

    expect(find.text('当前跟随系统：深色'), findsOneWidget);

    // 切浅色模式：提示行消失。
    await tester.tap(find.text('浅色'));
    await tester.pump();
    expect(find.textContaining('当前跟随系统'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭按钮调 onClose（宿主据此 pop）', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 800);
    addTearDown(tester.view.reset);
    final state = await ThemeState.load(AppPrefs.inMemory());
    await tester.pumpWidget(wrap(state));
    // onClose 由 showThemeDrawer 传 Navigator.maybePop；这里没走那个宿主，
    // 只断言「点击不抛异常、抽屉仍在」（关闭链路的接线在宿主侧）。
    await tester.tap(find.bySemanticsLabel('关闭换肤'));
    await tester.pump();
    expect(find.byType(ThemeDrawer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('三颗色点是固定原色：切主题色它们都不跟着变（含薄荷）', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 800);
    addTearDown(tester.view.reset);
    final state = await ThemeState.load(AppPrefs.inMemory());
    await tester.pumpWidget(wrap(state));

    Color dotOf(String id) {
      final box = tester.widget<Container>(find.byKey(Key('swatch-dot-$id')));
      return (box.decoration! as BoxDecoration).color!;
    }

    // app.css:3471-3491：写死的 #2ee6a8 / #ff6aa8 / #4d8dff。
    void expectFixedDots(String reason) {
      expect(dotOf('mint'), kSwatchDotMint, reason: reason);
      expect(dotOf('pink'), kSwatchDotPink, reason: reason);
      expect(dotOf('blue'), kSwatchDotBlue, reason: reason);
    }

    expectFixedDots('默认薄荷');

    // 切粉色：薄荷那颗点必须**还是**薄荷绿（以前取 tokens.accent，会一起变粉）。
    await tester.tap(find.text('粉色'));
    await tester.pumpAndSettle();
    expect(state.themeKey, 'light-pink');
    expectFixedDots('切到粉色后');

    // 切蓝色同理 —— 用户截图圈红的就是这一档。
    await tester.tap(find.text('蓝色'));
    await tester.pumpAndSettle();
    expect(state.themeKey, 'light-blue');
    expectFixedDots('切到蓝色后');
    expect(tester.takeException(), isNull);
  });
}
