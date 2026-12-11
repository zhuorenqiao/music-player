// test/ui/sangmo_backdrop_test.dart
//
// 中国风背景的**真实渲染**核对：
//
//   · 两棵树是不是落在画上该在的地方（与 React 端同一套画稿坐标）；
//   · 树是不是**真的不动**（2026-12-07 起树改成静止，雾与水整层删除，
//     全皮肤只剩落花在动）；
//   · t=0 与 t=2 两帧存成 golden —— 差的那部分应该只有花瓣。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/core/app_prefs.dart';
import 'package:light_music/playback/audio_driver.dart';
import 'package:light_music/playback/audio_player.dart';
import 'package:light_music/playback/playlist.dart';
import 'package:light_music/playback/track.dart';
import 'package:light_music/playback/transport_controller.dart';
import 'package:light_music/radio/radio_engine.dart';
import 'package:light_music/radio/radio_state.dart';
import 'package:light_music/sleep/sleep_audio.dart';
import 'package:light_music/sleep/sleep_state.dart';
import 'package:light_music/sleep/sleep_track.dart';
import 'package:light_music/state/player_state.dart';
import 'package:light_music/state/toast_state.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/theme_state.dart';
import 'package:light_music/ui/sangmo_backdrop.dart';
import 'package:provider/provider.dart';

class _NoRecent implements RecentRecorder {
  @override
  void record(Track track, {DateTime? at}) {}
}

class _FakeCache implements SleepAudioCache {
  @override
  Future<String> fileFor(SleepTrack track) async => '/fake/${track.id}.wav';
}

/// 画框的取景（与 `_ArtFrame.of` 同一套算式，这里独立算一遍当对照）：
/// 画稿 1920×1080，铺法 cover + 底边贴齐，画框比视口四周各外扩 48px。
({Rect frame, Size box}) _frameOf(Size screen) {
  const outset = 48.0;
  final box = Size(screen.width + outset * 2, screen.height + outset * 2);
  final scale = (box.width / 1920) > (box.height / 1080)
      ? box.width / 1920
      : box.height / 1080;
  final w = 1920 * scale;
  final h = 1080 * scale;
  return (
    frame: Rect.fromLTWH((box.width - w) / 2, box.height - h, w, h),
    box: box,
  );
}

/// 画稿坐标 → 屏幕坐标（画框再往左上挪 outset）。
Rect _artToScreen(Size screen, double x, double y, double w, double h) {
  final f = _frameOf(screen);
  final s = f.frame.width / 1920;
  return Rect.fromLTWH(
    f.frame.left + x * s - 48,
    f.frame.top + y * s - 48,
    w * s,
    h * s,
  );
}

void main() {
  for (final screen in const [Size(1440, 900), Size(390, 844)]) {
    testWidgets('中国风背景：树落在画上该在的位置，且不再摆动 @${screen.width.toInt()}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = screen;
      addTearDown(tester.view.reset);

    final theme = await ThemeState.load(AppPrefs.inMemory());
    addTearDown(theme.dispose);
    theme.setSkin(AppSkin.sangmo);
    theme.setMode(ThemeModeSetting.light);

    final driver = FakeAudioDriver();
    final transport = TransportController(
      player: AudioPlayer(driver, scheduler: (_, _) {}),
      recent: _NoRecent(),
      toasts: ToastState(),
      playlist: Playlist.fromTracks([
        Track(id: 't1', src: '/t1.flac', title: '歌', duration: 100),
      ]),
    );
    final player = PlayerState(prefs: AppPrefs.inMemory(), transport: transport);
    final radio = RadioState(engine: FakeRadioEngine());
    final sleep = SleepState(
      player: player,
      radio: radio,
      engine: FakeSleepEngine(),
      cache: _FakeCache(),
    );
    addTearDown(sleep.dispose);
    addTearDown(player.dispose);
    addTearDown(radio.dispose);

    // 出声 → 落花显影
    driver.emitPlaying(true);

    final clock = ValueNotifier<double>(0);
    addTearDown(clock.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeState>.value(value: theme),
          ChangeNotifierProvider<PlayerState>.value(value: player),
          ChangeNotifierProvider<RadioState>.value(value: radio),
          ChangeNotifierProvider<SleepState>.value(value: sleep),
        ],
        child: MaterialApp(
          theme: buildTheme(),
          home: SangmoBackdrop(clock: clock),
        ),
      ),
    );
    await tester.pump();
    // 图片解码要走真实的异步 IO，widget 测试的假时钟不会替它跑：
    // 不在这里让出一段真实时间，画与树在截图里就是一片空白。
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000)); // 落花淡入

    // 两棵树都在
    final hill = find.byKey(const ValueKey('sangmo-tree-hill'));
    final grove = find.byKey(const ValueKey('sangmo-tree-grove'));
    expect(hill, findsOneWidget);
    expect(grove, findsOneWidget);

    // 位置：山脚那棵在画稿 (694,630) 起，右下角那丛在 (490,914)
    final hillRect = tester.getRect(hill);
    final groveRect = tester.getRect(grove);
    expect(hillRect.left, closeTo(_artToScreen(screen, 694, 630, 106, 114).left, 1));
    expect(hillRect.top, closeTo(_artToScreen(screen, 694, 630, 106, 114).top, 1));
    expect(groveRect.left, closeTo(_artToScreen(screen, 490, 914, 364, 166).left, 1));
    expect(groveRect.top, closeTo(_artToScreen(screen, 490, 914, 364, 166).top, 1));

    // t=0 存一张
    final tag = '${screen.width.toInt()}';
    await expectLater(
      find.byType(SangmoBackdrop),
      matchesGoldenFile('goldens/sangmo_backdrop_${tag}_t0.png'),
    );

    // 时钟推到 2 秒：树**一动不动**（2026-12-07 起树改成静止，
    // 全皮肤只剩落花在动）—— 再摇回去就是回退了这个需求
    clock.value = 2;
    await tester.pump();

    final hillRect2 = tester.getRect(hill);
    final groveRect2 = tester.getRect(grove);
    expect(
      (hillRect2.center.dx - hillRect.center.dx).abs(),
      lessThan(0.01),
      reason: '山脚那棵树已经改成静止，2 秒后不该有位移',
    );
    expect(
      (groveRect2.center.dx - groveRect.center.dx).abs(),
      lessThan(0.01),
      reason: '左下角那丛树已经改成静止，2 秒后不该有位移',
    );

    await expectLater(
      find.byType(SangmoBackdrop),
      matchesGoldenFile('goldens/sangmo_backdrop_${tag}_t2.png'),
    );
    });
  }
}
