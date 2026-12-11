import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/ui/kids_panel_frame.dart';

void main() {
  testWidgets('插画浅色纸卡：362×920、左 20 上 20 右 18，圆角 24', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 960,
            child: KidsPanelFrame(
              tone: KidsPanelTone.paper,
              child: SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(const Key('paper-panel-card')));
    expect(rect.left, 20);
    expect(rect.top, 20);
    expect(rect.width, 362);
    expect(rect.height, 920);
    // 列宽仍是 400（= React `--panel-width`），卡右缘 382：右侧留 18 的缝，
    // 与 `.panel { width: calc(100% - 38px); margin: 20px 18px 20px 20px }` 一致。
    expect(rect.right, 382);
    final box = tester.widget<DecoratedBox>(
      find.byKey(const Key('paper-panel-card')),
    );
    final decoration = box.decoration as BoxDecoration;
    expect(decoration.gradient, isA<LinearGradient>());
    expect(find.byType(BackdropFilter), findsOneWidget);
    // 回归：投影只许画在卡外。玻璃卡的投影若压在卡内，会被 BackdropFilter
    // 采进卡背，整块左栏就会发黑（React 的 CSS 不含元素自身投影）。
    expect(_shadowUnderGlass(), isFalse);
    // 卡缘那 1px 必须画在玻璃**上面**，否则会被磨砂采样糊掉、被渐变盖住 ——
    // 卡就只剩一条硬边（2026-12-11「投影生硬」）。浅色纸卡是 48% 白。
    expect(
      _frameBorderColor(tester),
      const Color(0x92FFFFFF), // CSS .48 白，按 1px 抗锯齿摊薄补到 .57
    );
    expect(_borderInsideGlass(), isFalse);
  });

  testWidgets('插画暗色夜色玻璃：同一副 362×920 几何', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        themeMode: ThemeMode.dark,
        darkTheme: ThemeData.dark(),
        home: const Scaffold(
          body: SizedBox(
            width: 400,
            height: 960,
            child: KidsPanelFrame(
              tone: KidsPanelTone.darkGlass,
              child: SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(const Key('dark-panel-card')));
    expect(rect.left, 20);
    expect(rect.top, 20);
    expect(rect.width, 362);
    expect(rect.height, 920);
    // 列宽仍是 400（= React `--panel-width`），卡右缘 382：右侧留 18 的缝，
    // 与 `.panel { width: calc(100% - 38px); margin: 20px 18px 20px 20px }` 一致。
    expect(rect.right, 382);
    final box = tester.widget<DecoratedBox>(
      find.byKey(const Key('dark-panel-card')),
    );
    final decoration = box.decoration as BoxDecoration;
    final gradient = decoration.gradient! as LinearGradient;
    expect(gradient.colors.first, const Color(0x94142E5C));
    expect(gradient.colors.last, const Color(0x75091630));
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(_shadowUnderGlass(), isFalse);
    // 夜色玻璃的冷光边：CSS 是 rgba(196,220,255,.17)，CanvasKit 的 1px 描边在
    // 非整数 DPR 下被抗锯齿摊薄，故按 .24 补回渲染亮度。
    expect(_frameBorderColor(tester), const Color(0x3DC4DCFF));
    expect(_borderInsideGlass(), isFalse);
  });
}

/// 卡缘那层 1px 描边的颜色（[KidsPanelFrame] 的 `panel-frame-border`）。
Color _frameBorderColor(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(
    find.byKey(const Key('panel-frame-border')),
  );
  return (box.decoration as BoxDecoration).border!.top.color;
}

/// 描边有没有被塞进玻璃（`BackdropFilter` 之下）：在里面就等于没画。
bool _borderInsideGlass() {
  return find
      .ancestor(
        of: find.byKey(const Key('panel-frame-border')),
        matching: find.byType(BackdropFilter),
      )
      .evaluate()
      .isNotEmpty;
}

/// 玻璃（`ClipRRect` → `BackdropFilter`）**祖先链**上有没有带 boxShadow 的
/// `DecoratedBox`：有就说明投影画在卡内，会污染 `BackdropFilter` 的采样。
bool _shadowUnderGlass() {
  final ancestors = find
      .ancestor(
        of: find.byType(BackdropFilter),
        matching: find.byType(DecoratedBox),
      )
      .evaluate();
  for (final element in ancestors) {
    final decoration = (element.widget as DecoratedBox).decoration;
    if (decoration is BoxDecoration && decoration.boxShadow != null) return true;
  }
  return false;
}

