import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/ui/drawer_menu.dart';
import 'package:light_music/ui/drawer_shell.dart';

void main() {
  testWidgets('插画浅色更多抽屉：360×960、贴边整高、浅色磨砂', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1912, 960);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: [AppTokensData(tokens: AppTokens.kidsLight)],
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: DrawerMenu(
              onAddFiles: () async {},
              onAddFolder: () async {},
              onClear: () async {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final card = tester.getRect(find.byKey(const Key('light-glass-drawer')));
    expect(card.left, 1552);
    expect(card.top, 0);
    expect(card.width, 360);
    expect(card.height, 960);
    expect(card.right, 1912);
    expect(card.bottom, 960);

    // 菜单组与行都落在整高浅色玻璃里，行仍是 58 高。
    final group = tester.getRect(find.byType(MenuGroup).first);
    expect(group.left, 1568);
    expect(group.right, 1896);
    final row = tester.getRect(
      find
          .ancestor(of: find.text('添加音乐'), matching: find.byType(InkWell))
          .first,
    );
    expect(row.height, 58);
    expect(tester.takeException(), isNull);
  });

  testWidgets('插画浅色更多抽屉（小屏）：360×769、贴边整高', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(496, 769);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: [AppTokensData(tokens: AppTokens.kidsLight)],
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: DrawerMenu(
              onAddFiles: () async {},
              onAddFolder: () async {},
              onClear: () async {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final card = tester.getRect(find.byKey(const Key('light-glass-drawer')));
    expect(card.left, 136);
    expect(card.top, 0);
    expect(card.width, 360);
    expect(card.height, 769);
    expect(card.right, 496);
    expect(card.bottom, 769);
    expect(tester.takeException(), isNull);
  });

  testWidgets('插画深色抽屉：保持贴边整高，只把玻璃罩换成夜色磨砂', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1912, 960);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: [AppTokensData(tokens: AppTokens.kidsDark)],
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: DrawerPanel(
              baseWidth: 392,
              title: '换肤',
              hint: '皮肤、明暗和主题色分开设置，选择会记住',
              closeLabel: '关闭换肤',
              onClose: () {},
              children: const [SizedBox(height: 20)],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final card = tester.getRect(find.byKey(const Key('dark-glass-drawer')));
    expect(card.left, 1520);
    expect(card.top, 0);
    expect(card.width, 392);
    expect(card.height, 960);
    expect(card.right, 1912);
    expect(tester.takeException(), isNull);
  });

  testWidgets('经典 / 中国风更多抽屉：厚度统一，罩色各走自己的皮肤', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1912, 960);
    addTearDown(tester.view.reset);

    const expected = <String, List<Color>>{
      // 经典薄荷：accent 调出的浅青瓷 / 深青瓷。
      'mint-light': [Color(0x8FEEFAF7), Color(0x70D6F0E9)],
      'mint-dark': [Color(0x5C0D3B2F), Color(0x3D08221B)],
      // 中国风：日间宣纸、夜间暖墨。
      'sangmo-light': [Color(0x8FFBF8F3), Color(0x70ECE5D8)],
      'sangmo-dark': [Color(0x5C3A3124), Color(0x3D1D1812)],
    };

    for (final tokens in [
      AppTokens.lightMint,
      AppTokens.dark,
      AppTokens.sangmoLight,
      AppTokens.sangmoDark,
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme().copyWith(
            extensions: [AppTokensData(tokens: tokens)],
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerRight,
              child: DrawerPanel(
                baseWidth: 360,
                title: '更多',
                hint: '曲库、播放与外观',
                closeLabel: '关闭更多',
                onClose: () {},
                children: const [SizedBox(height: 20)],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final isDark = tokens.brightness == Brightness.dark;
      final key = isDark
          ? const Key('dark-glass-drawer')
          : const Key('light-glass-drawer');
      expect(find.byKey(key), findsOneWidget, reason: tokens.name);

      final gradients = tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byKey(key),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((decoration) => decoration.gradient)
          .whereType<LinearGradient>()
          .where((gradient) => gradient.colors.length == 2)
          .toList();
      expect(gradients, isNotEmpty, reason: tokens.name);
      expect(
        gradients.first.colors,
        expected[tokens.name],
        reason: '${tokens.name} 应使用自己皮肤的玻璃罩色',
      );

      final filter = tester
          .widget<BackdropFilter>(
            find
                .descendant(
                  of: find.byKey(key),
                  matching: find.byType(BackdropFilter),
                )
                .first,
          )
          .filter;
      expect(filter.toString(), contains('18'), reason: tokens.name);

      await tester.pumpWidget(const SizedBox.shrink());
    }
    expect(tester.takeException(), isNull);
  });
}
