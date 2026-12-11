// test/ui/library_sheet_test.dart
//
// 窄屏播放列表弹层的卡面：经典皮肤照旧两段渐变；中国风按
// `skin-sangmo.css:375-421` 铺「纸 → 半透 → 山水」，日间/夜间各一张画。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/ui/library_sheet.dart';

import 'panel_harness.dart';

Future<void> _openSheet(WidgetTester tester, AppTokens tokens) async {
  final harness = PanelHarness(titles: const ['天涯过客', '娘子']);
  addTearDown(harness.dispose);
  await tester.pumpWidget(
    harness.build(
      child: MaterialApp(
        theme: buildTheme(tokens: tokens),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showLibrarySheet(context),
                child: const Text('打开播放列表'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开播放列表'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('中国风日间：宣纸卡面，底部压日景山水', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 900);
    addTearDown(tester.view.reset);
    await _openSheet(tester, AppTokens.sangmoLight);

    final card = tester.widget<DecoratedBox>(
      find.byKey(const Key('sheet-sangmo-card')),
    );
    final decoration = card.decoration as BoxDecoration;
    expect(decoration.color, const Color(0xFFF5F2EC)); // --sangmo-paper
    // 2026-12-11 设计图：浮卡四面同圆角，且不再画上缘墨线
    expect(decoration.border, isNull);
    expect(decoration.borderRadius, kSheetCardRadius);

    final image = tester.widget<Image>(
      find.byKey(const Key('sheet-sangmo-art')),
    );
    expect(
      (image.image as AssetImage).assetName,
      'assets/sangmo/mountain-day.jpg',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('中国风夜间：纸提亮半档，换夜山', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 900);
    addTearDown(tester.view.reset);
    await _openSheet(tester, AppTokens.sangmoDark);

    final card = tester.widget<DecoratedBox>(
      find.byKey(const Key('sheet-sangmo-card')),
    );
    expect((card.decoration as BoxDecoration).color, const Color(0xFF1B1917));
    final image = tester.widget<Image>(
      find.byKey(const Key('sheet-sangmo-art')),
    );
    expect(
      (image.image as AssetImage).assetName,
      'assets/sangmo/mountain-night.jpg',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('经典皮肤：浮动薄玻璃卡，四面同圆角', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 900);
    addTearDown(tester.view.reset);
    await _openSheet(tester, AppTokens.dark);

    expect(find.byKey(const Key('sheet-sangmo-card')), findsNothing);
    expect(find.byKey(const Key('sheet-sangmo-art')), findsNothing);
    final card = find.byKey(const Key('sheet-glass'));
    expect(card, findsOneWidget);
    expect(
      tester.widget<ClipRRect>(card).borderRadius,
      kSheetCardRadius,
    );
    expect(
      find.descendant(of: card, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
    // 投影不能压进玻璃：`BackdropFilter` 采的是已画好的帧缓冲，卡片自己的
    // `boxShadow` 若挂在卡片外框上会被一起采样进卡背（卡面发灰、发闷、
    // 插画糊成一片）。所以投影由一个 ClipPath 圈在卡片外侧画。
    expect(
      find.ancestor(of: card, matching: find.byType(ClipPath)),
      findsNothing,
      reason: '玻璃本身不该被 ClipPath 包住',
    );
    final ring = tester
        .widgetList<ClipPath>(
          find.descendant(
            of: find.ancestor(of: card, matching: find.byType(Stack)).first,
            matching: find.byType(ClipPath),
          ),
        )
        .where(
          (c) => c.clipper.runtimeType.toString() == '_OutsideRoundedRectClipper',
        );
    expect(ring, hasLength(1), reason: '同一层 Stack 里应有一圈画外侧投影的 ClipPath');
    expect(
      tester
          .widgetList<DecoratedBox>(
            find.ancestor(of: card, matching: find.byType(DecoratedBox)),
          )
          .map((d) => d.decoration)
          .whereType<BoxDecoration>()
          .where((d) => (d.boxShadow ?? const <BoxShadow>[]).isNotEmpty),
      isEmpty,
      reason: '玻璃的祖先上不能挂 boxShadow（会被采样进卡背）',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('插画浅色：薄纸玻璃卡，背景插画透上来', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 900);
    addTearDown(tester.view.reset);
    await _openSheet(tester, AppTokens.kidsLight);

    final card = find.byKey(const Key('sheet-kids-glass'));
    expect(card, findsOneWidget);
    // 外框回到上一版贴底抽屉：420×900 视口里高 min(78%, 640)=640，
    // 宽满 420、下沿贴住视口 → (0,260) 420×640。
    expect(
      tester.getRect(card),
      const Rect.fromLTRB(0, 260, 420, 900),
    );
    final decoration = tester.widget<DecoratedBox>(
      find.descendant(of: card, matching: find.byType(DecoratedBox)).first,
    ).decoration as BoxDecoration;
    expect(decoration.gradient, isNotNull);
    expect(
      (decoration.gradient! as LinearGradient).colors,
      const <Color>[Color(0x7AFFFDF7), Color(0x66FAF9F2)],
    );
    expect(decoration.border, isNull);
    // 新稿卡片和「更多」抽屉一样挂 18px 玻璃模糊；插画本体已在 KidsBackdrop，
    // 这里只是让卡面上再透一层柔光。
    expect(
      find.descendant(of: card, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
    // 同上：投影不许压在玻璃下面（会被采样进卡背，卡面整体掉 20~30 级）。
    expect(
      tester
          .widgetList<DecoratedBox>(
            find.ancestor(of: card, matching: find.byType(DecoratedBox)),
          )
          .map((d) => d.decoration)
          .whereType<BoxDecoration>()
          .where((d) => (d.boxShadow ?? const <BoxShadow>[]).isNotEmpty),
      isEmpty,
      reason: '玻璃的祖先上不能挂 boxShadow（会被采样进卡背）',
    );
    expect(tester.takeException(), isNull);
  });

  // 2026-12-11 反馈：Web 端弹层一开，后面那块可视区域是糊的，Flutter 没有。
  // `.sheet__scrim` 的 `backdrop-filter` 必须补上（插画浅色：blur(2px) +
  // saturate(102%)，遮罩色是那条 10%→22% 的竖向渐变）。
  testWidgets('遮罩带模糊层：插画浅色是 10%→22% 渐变 + 2px 柔化', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 900);
    addTearDown(tester.view.reset);
    await _openSheet(tester, AppTokens.kidsLight);

    final scrim = find.byKey(const Key('sheet-scrim-blur'));
    expect(scrim, findsOneWidget);
    // 铺满整屏（不是只盖住卡片上方那条）
    expect(tester.getRect(scrim), const Rect.fromLTRB(0, 0, 420, 900));

    final box = tester.widget<DecoratedBox>(
      find.descendant(of: scrim, matching: find.byType(DecoratedBox)),
    );
    final gradient = (box.decoration as BoxDecoration).gradient!;
    expect(
      gradient.colors,
      const <Color>[Color(0x1A0A2337), Color(0x380A2337)],
    );
    expect(tester.takeException(), isNull);
  });
}
