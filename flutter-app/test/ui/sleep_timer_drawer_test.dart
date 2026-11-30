// test/ui/sleep_timer_drawer_test.dart
//
// 「更多」菜单里的睡眠定时器（2026-11-29 起音乐页的唯一定时器入口）：
//   · 一级抽屉那一行：位置（清空播放列表之后、换肤之前）、计时中的行尾读数；
//   · 点开 → 二级抽屉（标题 / 说明 / 表单卡：滑杆、自定义、开始）；
//   · 开始 → 状态跑起来、抽屉收起；计时中再打开 → 表单顶部多「剩余 + 取消定时」。
//
// 抽屉宿主与生产同一套：`showGeneralDialog` + 右缘 12px 的 288 宽面板。
//
// **计时跑着的时候不能用 `pumpAndSettle`**：倒计时是 1s 一次的周期 Timer，
// 每次触发都会重建一帧，pumpAndSettle 会一直追着新帧跑到超时。这里统一用
// [_settle]（推一帧 + 拨过 240ms 的抽屉动画 + 再推一帧）。
//
// FakeAsync 里有倒计时 ticker，用例体里必须 `await h.cleanup()` 把定时器停掉，
// 留到 tearDown 就晚了（「没有 pending Timer」的断言跑在 tearDown 之前）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/core/app_prefs.dart';
import 'package:light_music/playback/audio_driver.dart';
import 'package:light_music/playback/audio_player.dart';
import 'package:light_music/playback/playlist.dart';
import 'package:light_music/playback/track.dart';
import 'package:light_music/playback/transport_controller.dart';
import 'package:light_music/state/player_state.dart';
import 'package:light_music/state/sleep_timer_state.dart';
import 'package:light_music/state/toast_state.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/ui/drawer_menu.dart';
import 'package:light_music/ui/drawer_shell.dart';
import 'package:light_music/ui/sleep_timer_drawer.dart';
import 'package:provider/provider.dart';

class _NoRecent implements RecentRecorder {
  @override
  void record(Track track, {DateTime? at}) {}
}

Track _track() =>
    Track(id: 't1', src: '/t1.flac', title: '歌', duration: 100);

/// 一套可观测的装配：内核、播放器、提示与定时器（时钟注入、可拨动）。
class _Harness {
  _Harness() {
    driver = FakeAudioDriver();
    toasts = ToastState();
    transport = TransportController(
      player: AudioPlayer(driver, scheduler: (_, _) {}),
      recent: _NoRecent(),
      toasts: toasts,
      playlist: Playlist.fromTracks([_track()]),
    );
    player = PlayerState(prefs: prefs, transport: transport);
    timer = SleepTimerState(
      prefs: prefs,
      player: player,
      toasts: toasts,
      now: () => clock,
    );
  }

  final AppPrefs prefs = AppPrefs.inMemory();
  late final ToastState toasts;
  late final FakeAudioDriver driver;
  late final TransportController transport;
  late final PlayerState player;
  late final SleepTimerState timer;

  /// 可拨动的假时钟。
  DateTime clock = DateTime(2026, 1, 1, 12, 0, 0);

  /// 收尾：把定时器、提示与落盘去抖的 Timer 都停掉（必须在用例体里调）。
  Future<void> cleanup() async {
    timer.cancel();
    toasts.drainForTest();
    await player.flushPersist();
  }

  void dispose() {
    timer.dispose();
    player.dispose();
  }
}

Widget _wrap(_Harness harness, Widget child) =>
    ChangeNotifierProvider<SleepTimerState>.value(
      value: harness.timer,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: Center(child: child)),
      ),
    );

/// 推一帧 + 拨过抽屉的 240ms 动画 + 再推一帧（见文件头，不能 pumpAndSettle）。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 260));
  await tester.pump();
}

/// 按生产时序弹一级抽屉：`showGeneralDialog` + 右缘 12px 的 288 宽面板。
Future<void> _openMenu(WidgetTester tester, _Harness harness) async {
  await tester.pumpWidget(
    _wrap(
      harness,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showGeneralDialog<void>(
            context: context,
            barrierColor: Colors.black54,
            transitionDuration: const Duration(milliseconds: 240),
            pageBuilder: (context, animation, secondaryAnimation) => SafeArea(
              minimum: const EdgeInsets.all(kDrawerMargin),
              child: Align(
                alignment: Alignment.topRight,
                child: DrawerMenu(
                  onAddFiles: () async {},
                  onAddFolder: () async {},
                  onClear: () async {},
                  showSleepTimer: true,
                ),
              ),
            ),
          ),
          child: const Text('开菜单'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('开菜单'));
  await _settle(tester);
}

void main() {
  testWidgets('音乐页的一级抽屉有「睡眠定时器」一行：在清空之后、换肤之前，未计时无读数', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 900);
    addTearDown(tester.view.reset);

    final h = _Harness();
    await _openMenu(tester, h);

    expect(find.text('添加音乐'), findsOneWidget);
    expect(find.text('清空播放列表'), findsOneWidget);
    expect(find.text('睡眠定时器'), findsOneWidget);
    expect(find.text('换肤'), findsOneWidget);

    final clear = tester.getRect(find.text('清空播放列表'));
    final timerRow = tester.getRect(find.text('睡眠定时器'));
    final theme = tester.getRect(find.text('换肤'));
    expect(timerRow.top, greaterThan(clear.bottom), reason: '排在清空播放列表之后');
    expect(theme.top, greaterThan(timerRow.bottom), reason: '排在换肤之前');

    // 未计时：行尾没有读数
    expect(find.textContaining('剩余'), findsNothing);

    await h.cleanup();
    h.dispose();
  });

  testWidgets('计时中行尾显示剩余；点开是二级抽屉，开始后跑起来并收起', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 900);
    addTearDown(tester.view.reset);

    final h = _Harness();
    await _openMenu(tester, h);

    // 计时中：行尾读数是 mm:ss
    h.timer.start(10);
    await tester.pump();
    expect(find.text('剩余 10:00'), findsOneWidget);

    // 点这一行：先收一级、再弹二级（与换肤同序）
    await tester.tap(find.byKey(const Key('menu-sleep-timer')));
    await _settle(tester);
    await _settle(tester); // 一级 pop 完成 → 二级才弹
    expect(find.byType(DrawerMenu), findsNothing, reason: '一级抽屉已收起');
    expect(find.byType(SleepTimerDrawer), findsOneWidget);
    expect(find.text('睡眠定时器'), findsOneWidget, reason: '抽屉标题');
    expect(find.text('到点自动暂停音乐、电台与睡眠声景'), findsOneWidget);
    expect(find.byKey(const Key('sleep-timer-slider')), findsOneWidget);
    expect(find.text('自定义'), findsOneWidget);
    // 已经在跑：按钮是「重新计时」而不是「开始」
    expect(find.text('重新计时'), findsOneWidget);
    expect(find.text('开始'), findsNothing);
    // 顶部多「剩余 + 取消定时」
    expect(find.textContaining('剩余'), findsOneWidget);
    expect(find.text('取消定时'), findsOneWidget);

    // 点「重新计时」：按抽屉里选的分钟数重启、抽屉收起
    await tester.tap(find.text('重新计时'));
    await _settle(tester);
    expect(h.timer.running, isTrue);
    expect(find.byType(SleepTimerDrawer), findsNothing, reason: '开始后收起');

    await h.cleanup();
    h.dispose();
  });

  testWidgets('未计时：抽屉里是「开始」且没有剩余行；点开始就跑起来', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 900);
    addTearDown(tester.view.reset);

    final h = _Harness();
    await tester.pumpWidget(
      _wrap(
        h,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showSleepTimerDrawer(context),
            child: const Text('开定时器'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('开定时器'));
    await _settle(tester);

    expect(find.byType(SleepTimerDrawer), findsOneWidget);
    expect(find.text('开始'), findsOneWidget);
    expect(find.text('重新计时'), findsNothing);
    expect(find.textContaining('剩余'), findsNothing);
    expect(find.text('取消定时'), findsNothing);
    // 默认 10 分钟（`kSleepTimerDefaultMinutes`）
    expect(find.text('10 分钟'), findsOneWidget);

    await tester.tap(find.text('开始'));
    await _settle(tester);
    expect(h.timer.running, isTrue);
    expect(find.byType(SleepTimerDrawer), findsNothing);

    await h.cleanup();
    h.dispose();
  });

  testWidgets('抽屉 288 宽、右缘 12px；取消定时 → 状态清掉、抽屉收起', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 900);
    addTearDown(tester.view.reset);

    final h = _Harness();
    h.timer.start(30);
    await tester.pump();
    await tester.pumpWidget(
      _wrap(
        h,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showSleepTimerDrawer(context),
            child: const Text('开定时器'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('开定时器'));
    await _settle(tester);

    final panel = tester.getRect(find.byType(SleepTimerDrawer));
    expect(panel.width, kSleepTimerDrawerWidth);
    expect(panel.right, 900 - kDrawerMargin);
    expect(panel.top, kDrawerMargin);

    await tester.tap(find.text('取消定时'));
    await _settle(tester);
    expect(h.timer.running, isFalse);
    expect(find.byType(SleepTimerDrawer), findsNothing);

    await h.cleanup();
    h.dispose();
  });
}
