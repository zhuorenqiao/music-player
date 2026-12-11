// test/ui/fullscreen_layout_test.dart
//
// 全屏（2026-12-09）：左侧播放列表整块**从右往左**滑出，播放卡铺满整卡；
// 退出全屏原路滑回。与 React `body.is-fullscreen` 同一套规格：
//   · 380ms / cubic-bezier(0.22, 1, 0.36, 1)；
//   · 列宽 400（歌词页是 clamp）→ 0 与「面板整块平移」同时进行；
//   · 只在大屏（≥1280）成立 —— 900~1279 与窄屏没有这颗按钮，传 true 也不生效。
//
// 只量几何：panel / stage 各挂一个带 key 的 Text，`getRect` 量到的就是骨架
// 分给它的那一格；`desktop-panel-clip` 是包住「面板 + 竖线」的那层裁切盒，
// 它的宽度就是这一列当前的可视宽度。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/ui/shell.dart';

HomeLayout buildLayout({bool fullscreen = false, VoidCallback? onShowPanel}) =>
    HomeLayout(
      header: const Text('HEADER', key: Key('header')),
      stage: const Text('STAGE', key: Key('stage')),
      panel: const Text('PANEL', key: Key('panel')),
      transport: const Text('TRANSPORT', key: Key('transport')),
      fullscreen: fullscreen,
      onShowPanel: onShowPanel,
    );

Widget wrap({bool fullscreen = false, VoidCallback? onShowPanel}) => MaterialApp(
  theme: buildTheme(),
  home: Scaffold(
    body: buildLayout(fullscreen: fullscreen, onShowPanel: onShowPanel),
  ),
);

/// 按逻辑像素设视口再 pump：`SizedBox` 套在 home 里没用 —— Scaffold 的父级
/// 约束是紧的，会被压回默认的 800×600。
Future<void> pumpAt(
  WidgetTester tester,
  double width,
  double height, {
  bool fullscreen = false,
  VoidCallback? onShowPanel,
}) async {
  addTearDown(tester.view.reset);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  await tester.pumpWidget(
    wrap(fullscreen: fullscreen, onShowPanel: onShowPanel),
  );
}

double clipWidth(WidgetTester tester) =>
    tester.getSize(find.byKey(const Key('desktop-panel-clip'))).width;

void main() {
  testWidgets('大屏全屏：左列收到 0、播放卡铺满整卡，面板整块滑到卡外', (tester) async {
    await pumpAt(tester, 1400, 800);

    // 入场：普通两列
    expect(clipWidth(tester), closeTo(401, 0.5));
    final stageBefore = tester.getRect(find.byKey(const Key('stage')));
    expect(stageBefore.left, closeTo(401, 0.5));
    expect(stageBefore.right, closeTo(1400, 0.5));

    // 点「全屏」：同一棵树重建成 fullscreen: true，走 380ms 动画
    await tester.pumpWidget(wrap(fullscreen: true));
    await tester.pump(); // 动画第 0 帧
    expect(clipWidth(tester), closeTo(401, 1));

    await tester.pumpAndSettle();
    // 列宽归零，播放卡吃掉整卡；面板自己仍是 400 宽（不是被压扁），
    // 只是整块滑到了窗口左缘之外（右缘 = 列边 - 1px 竖线 = -1）
    expect(clipWidth(tester), closeTo(0, 0.5));
    final stage = tester.getRect(find.byKey(const Key('stage')));
    expect(stage.left, closeTo(0, 0.5));
    expect(stage.right, closeTo(1400, 0.5));
    final panel = tester.getRect(find.byKey(const Key('panel')));
    expect(panel.width, closeTo(400, 0.5));
    expect(panel.right, closeTo(-1, 0.5));
    // 竖线跟着面板的右缘一起滑出去，不会留在卡左缘露出一条孤线
    expect(
      tester.getRect(find.byKey(const Key('fused-divider-line'))).right,
      closeTo(0, 0.5),
    );
  });

  testWidgets('滑出途中：可视宽度单调收窄，面板右缘始终贴住列边', (tester) async {
    await pumpAt(tester, 1400, 800);
    await tester.pumpWidget(wrap(fullscreen: true));
    await tester.pump();

    // 380ms 的曲线在 150ms 左右已经走掉大半，但一定还没到头
    await tester.pump(const Duration(milliseconds: 150));
    final midClip = clipWidth(tester);
    expect(midClip, greaterThan(0));
    expect(midClip, lessThan(401));
    final panel = tester.getRect(find.byKey(const Key('panel')));
    final stage = tester.getRect(find.byKey(const Key('stage')));
    // 面板宽度不变（内容不挤压），整块跟着列边往左走；
    // 露出来的永远是面板的右缘那一段，播放卡从列边开始
    expect(panel.width, closeTo(400, 0.5));
    expect(panel.right, closeTo(midClip - 1, 0.5), reason: '面板右缘 = 列边 - 1px 竖线');
    expect(stage.left, closeTo(midClip, 0.5));

    await tester.pumpAndSettle();
    expect(clipWidth(tester), closeTo(0, 0.5));
  });

  testWidgets('退出全屏：面板滑回原位，播放卡让回 401', (tester) async {
    await pumpAt(tester, 1400, 800, fullscreen: true);
    await tester.pumpAndSettle();
    expect(clipWidth(tester), closeTo(0, 0.5));

    await tester.pumpWidget(wrap(fullscreen: false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(clipWidth(tester), greaterThan(0));
    expect(clipWidth(tester), lessThan(401));

    await tester.pumpAndSettle();
    expect(clipWidth(tester), closeTo(401, 0.5));
    final panel = tester.getRect(find.byKey(const Key('panel')));
    final stage = tester.getRect(find.byKey(const Key('stage')));
    expect(panel.left, closeTo(0, 0.5));
    expect(panel.width, closeTo(400, 0.5));
    expect(stage.left, closeTo(401, 0.5));
  });

  testWidgets('900~1279 没有全屏按钮，传 true 也不隐藏列表', (tester) async {
    await pumpAt(tester, 1200, 800, fullscreen: true);

    // 这一档左列还在常驻：与普通两列完全一样（React `useWideLayout` 同一条）
    expect(clipWidth(tester), closeTo(401, 0.5));
    expect(tester.getRect(find.byKey(const Key('panel'))).left, closeTo(0, 0.5));
    expect(tester.getRect(find.byKey(const Key('stage'))).left, closeTo(401, 0.5));
  });

  testWidgets('全屏时左缘的「播放列表」拉手：贴边居中，点一下退出全屏', (tester) async {
    var taps = 0;
    await pumpAt(
      tester,
      1400,
      800,
      fullscreen: true,
      onShowPanel: () => taps += 1,
    );
    await tester.pumpAndSettle();

    final handle = find.byKey(const Key('panel-handle'));
    expect(handle, findsOneWidget);
    final rect = tester.getRect(handle);
    // 贴卡左缘（x=0）、垂直居中
    expect(rect.left, closeTo(0, 0.5));
    expect(rect.center.dy, closeTo(400, 1));
    // 宽 30 的竖排书签；高度由内容撑开（图标 + 四字 + 上下 padding ≈ 118）
    expect(rect.width, closeTo(30, 0.5));
    expect(rect.height, greaterThan(100));

    await tester.tap(handle);
    expect(taps, 1, reason: '点拉手 = 点顶栏「退出全屏」');
  });

  testWidgets('非全屏时拉手让出点击：左缘仍是常驻播放列表', (tester) async {
    var taps = 0;
    await pumpAt(tester, 1400, 800, onShowPanel: () => taps += 1);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('panel-handle')), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('panel-handle')),
      warnIfMissed: false,
    );
    expect(taps, 0, reason: '列表常驻时不该还能在同一个位置点到拉手');
  });
}
