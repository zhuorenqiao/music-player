// test/ui/page_reveal_pref_test.dart
//
// 「页面切换动画」开关的四件事：
//   1. 路由层：小屏档缺省开（820ms 圆形扩散）、关掉给「时长 0」；
//   2. 屏档：大屏也缺省开（820ms），关掉才给 0 时长；两档互不覆盖；
//   3. 菜单层：「更多」抽屉里那一行显示并只改**当前屏档**的那一份，写回持久化；
//   4. 开关在**路由已经上栈之后**才被拨动时，返回也要立刻按新档走
//      （曾经的不动点：关着进电台页 → 打开开关 → 点「音乐」，返回没有动画）。
// 四条一起才等于「开关真的管住了那片圆」—— 少一条，断掉也看不出来。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/state/page_anim_pref.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/ui/drawer_menu.dart';
import 'package:light_music/ui/page_reveal.dart';

/// 每个用例开头 / 结尾都复原：静态持有不会随 widget 树消失。
/// 两个参数都不传 = 两档都回到缺省（都开）。
void resetPref() {
  PageAnimPref.load();
  PageAnimPref.attachPersist((isWide, value) {});
}

/// 用给定视口尺寸造一条整页路由，读出它的时长（路由本身不用挂上）。
Future<Duration> revealDuration(WidgetTester tester, Size size) async {
  var duration = const Duration(microseconds: -1);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(size: size),
      child: Builder(
        builder: (context) {
          final route = pageRevealRoute(
            context: context,
            builder: (_) => const SizedBox.shrink(),
          );
          duration = (route as TransitionRoute<void>).transitionDuration;
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return duration;
}

/// 把测试视口改成指定逻辑尺寸（`MediaQuery` 由 `WidgetsApp` 从 view 推出来，
/// 所以只能从 view 这一层下手）。
void useView(WidgetTester tester, Size logical, {double ratio = 3}) {
  tester.view.physicalSize = Size(
    logical.width * ratio,
    logical.height * ratio,
  );
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.reset);
}

/// 挂一个 MaterialApp，从它里面推一条整页路由上去，返回那条路由的 Navigator。
Future<GlobalKey<NavigatorState>> pushRevealPage(WidgetTester tester) async {
  final navKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navKey,
      home: const Scaffold(body: Text('音乐页')),
    ),
  );
  navKey.currentState!.push(
    pageRevealRoute(
      context: navKey.currentContext!,
      builder: (_) => const Scaffold(body: Text('电台页')),
    ),
  );
  await tester.pump(); // 装路由 + 起过渡
  await tester.pump(); // 不播时是 0 时长，这一帧就落位
  return navKey;
}

/// 把一个抽屉挂起来（换肤 / 曲库动作都给了空实现，测试不碰 file_picker）。
Future<void> pumpDrawer(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme().copyWith(
        extensions: const [AppTokensData(tokens: AppTokens.dark)],
      ),
      home: Scaffold(
        body: DrawerMenu(
          onAddFiles: () async {},
          onAddFolder: () async {},
          onClear: () async {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('小屏档缺省开：窄屏路由是 820ms 的圆形扩散', (tester) async {
    resetPref();
    expect(PageAnimPref.valueFor(isWide: false), isTrue);
    expect(await revealDuration(tester, const Size(390, 844)), kRevealDuration);
  });

  testWidgets('小屏档关掉：窄屏路由是 0 时长（即时换页）', (tester) async {
    resetPref();
    PageAnimPref.load(compactStored: '0');
    expect(PageAnimPref.valueFor(isWide: false), isFalse);
    expect(await revealDuration(tester, const Size(390, 844)), Duration.zero);
  });

  testWidgets('大屏档也缺省开：宽屏同样是 820ms；关掉后 0 时长', (tester) async {
    resetPref();
    expect(PageAnimPref.valueFor(isWide: true), isTrue);
    expect(
      await revealDuration(tester, const Size(1280, 720)),
      kRevealDuration,
    );

    // 嫌拖沓的人可以在大屏档自己关掉（诉求：默认播，但开关仍然管用）
    PageAnimPref.load(wideStored: '0');
    expect(PageAnimPref.valueFor(isWide: true), isFalse);
    expect(await revealDuration(tester, const Size(1280, 720)), Duration.zero);
    resetPref();
  });

  testWidgets('两档互不覆盖：小屏关、大屏开可以同时成立', (tester) async {
    resetPref();
    PageAnimPref.load(compactStored: '0', wideStored: '1');
    expect(await revealDuration(tester, const Size(390, 844)), Duration.zero);
    expect(
      await revealDuration(tester, const Size(1280, 720)),
      kRevealDuration,
    );
    resetPref();
  });

  testWidgets('预置值：两档都只认 "0" 为关', (tester) async {
    for (final stored in <String?>[null, '', '1', 'true']) {
      PageAnimPref.load(compactStored: stored);
      expect(
        PageAnimPref.valueFor(isWide: false),
        isTrue,
        reason: 'stored=$stored 应当算开',
      );
    }
    PageAnimPref.load(compactStored: '0');
    expect(PageAnimPref.valueFor(isWide: false), isFalse);

    // 大屏档 2026-12-01 起与小屏同一条规矩：键不存在 / 非 '0' 都当开
    for (final stored in <String?>[null, '', '1', 'true']) {
      PageAnimPref.load(wideStored: stored);
      expect(
        PageAnimPref.valueFor(isWide: true),
        isTrue,
        reason: 'stored=$stored 应当算开',
      );
    }
    PageAnimPref.load(wideStored: '0');
    expect(PageAnimPref.valueFor(isWide: true), isFalse);
    resetPref();
  });

  testWidgets('关着进页、页内打开开关：返回时补上 620ms 的收缩', (tester) async {
    resetPref();
    useView(tester, const Size(390, 844));
    PageAnimPref.load(compactStored: '0');
    expect(PageAnimPref.valueFor(isWide: false), isFalse);

    final navKey = await pushRevealPage(tester);
    expect(find.text('电台页'), findsOneWidget);

    // 就在电台页里把开关打开（模拟抽屉里那一行），此时路由已经在栈上
    PageAnimPref.set(isWide: false, value: true);
    navKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // 收缩还没走完：620ms 那一档才可能在 300ms 处还看得见这一页，
    // 而且这时它应该是被一个圆裁着的（不是普通淡出 / 滑出）
    expect(find.text('电台页'), findsOneWidget);
    expect(find.byType(ClipPath), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('电台页'), findsNothing);
    expect(find.text('音乐页'), findsOneWidget);
    resetPref();
  });

  testWidgets('开着进页、页内关掉开关：返回不再有收缩，直接落位', (tester) async {
    resetPref();
    useView(tester, const Size(390, 844));
    expect(PageAnimPref.valueFor(isWide: false), isTrue);

    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        home: const Scaffold(body: Text('音乐页')),
      ),
    );
    navKey.currentState!.push(
      pageRevealRoute(
        context: navKey.currentContext!,
        builder: (_) => const Scaffold(body: Text('电台页')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('电台页'), findsOneWidget);

    PageAnimPref.set(isWide: false, value: false);
    navKey.currentState!.pop();
    await tester.pump();
    await tester.pump();
    expect(find.text('电台页'), findsNothing);
    resetPref();
  });

  testWidgets('大屏上也能打开：宽屏路由返回时同样走 620ms 收缩', (tester) async {
    resetPref();
    useView(tester, const Size(1280, 720), ratio: 1.5);
    PageAnimPref.load(wideStored: '0');
    expect(PageAnimPref.valueFor(isWide: true), isFalse);

    final navKey = await pushRevealPage(tester);
    expect(find.text('电台页'), findsOneWidget);

    PageAnimPref.set(isWide: true, value: true);
    navKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('电台页'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('电台页'), findsNothing);
    resetPref();
  });

  testWidgets('抽屉那一行（小屏）：缺省开，点一下翻面并写回小屏档', (tester) async {
    resetPref();
    useView(tester, const Size(390, 844));
    final written = <String>[];
    PageAnimPref.attachPersist(
      (isWide, value) => written.add('${isWide ? 'wide' : 'compact'}:$value'),
    );

    await pumpDrawer(tester);
    expect(find.text('页面切换动画'), findsOneWidget);
    expect(PageAnimPref.valueFor(isWide: false), isTrue);

    await tester.tap(find.text('页面切换动画'));
    await tester.pumpAndSettle();
    expect(PageAnimPref.valueFor(isWide: false), isFalse);
    expect(written, ['compact:false']);

    await tester.tap(find.text('页面切换动画'));
    await tester.pumpAndSettle();
    expect(PageAnimPref.valueFor(isWide: false), isTrue);
    expect(written, ['compact:false', 'compact:true']);

    resetPref();
  });

  testWidgets('抽屉那一行（大屏）：缺省开，点一下只改大屏档', (tester) async {
    resetPref();
    useView(tester, const Size(1280, 720), ratio: 1.5);
    final written = <String>[];
    PageAnimPref.attachPersist(
      (isWide, value) => written.add('${isWide ? 'wide' : 'compact'}:$value'),
    );

    await pumpDrawer(tester);
    expect(find.text('页面切换动画'), findsOneWidget);
    expect(PageAnimPref.valueFor(isWide: true), isTrue);
    // 点大屏这一行不该动到小屏档
    expect(PageAnimPref.valueFor(isWide: false), isTrue);

    await tester.tap(find.text('页面切换动画'));
    await tester.pumpAndSettle();
    expect(PageAnimPref.valueFor(isWide: true), isFalse);
    expect(PageAnimPref.valueFor(isWide: false), isTrue);
    expect(written, ['wide:false']);

    resetPref();
  });
}
