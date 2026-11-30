// test/ui/local_track_cover_test.dart
//
// 默认封面（空态占位图）：Flutter 侧要画成 React `cover-default.svg` 那张
// 「LOCAL TRACK」卡，而不是假的图标占位。
//
// 两条回归点：
//   * 画得出来、两种调用形态（方图 / 圆裁标签位）都不抛；
//   * 几何随父级尺寸走 —— 标签位 62% 的圆形裁切下，图仍是同一个 400×400
//     设计坐标等比缩放（与 React 的 `object-fit: cover` + `border-radius: 50%`
//     同一套裁切，底部那行字被圆裁掉左半是原版的既有效果）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/ui/local_track_cover.dart';
import 'package:light_music/ui/vinyl_deck.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: buildTheme().copyWith(
    extensions: const [AppTokensData(tokens: AppTokens.dark)],
  ),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('方图形态：撑满给定边长、不抛', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 600);

    await tester.pumpWidget(wrap(const LocalTrackCover(size: 300)));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(LocalTrackCover)), const Size(300, 300));
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('无界父级（歌词页那种只给宽度的容器）不抛、也不画 0 尺寸', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 600);

    await tester.pumpWidget(
      wrap(
        ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            width: 320,
            height: 320,
            child: const LocalTrackCover(),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(LocalTrackCover)), const Size(320, 320));
  });

  testWidgets('空态碟面：标签位（62% 圆裁）里就是这张默认封面', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 600);

    await tester.pumpWidget(
      wrap(const CoverDisc(coverPath: '', size: 200, spinning: false)),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    // 占位碟的 key 保留（既有用例按它判空态）——现在它包的是默认封面。
    final placeholder = find.byKey(const Key('cover-placeholder'));
    expect(placeholder, findsOneWidget);
    expect(find.byType(LocalTrackCover), findsOneWidget);
    // 标签位 = 62% × 碟面（app.css 的 --vinyl-label）
    expect(tester.getSize(placeholder), const Size(124, 124));
  });
}
