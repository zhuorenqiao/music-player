// test/ui/chrome_alignment_test.dart
//
// 三页右上角那一排的**绝对落位**必须一致：音乐页顶栏、电台页页头、休眠页页头
// 切来切去时，同一颗按钮（「更多」）不该横跳 / 上下跳。
//
// 2026-11-30 用户报「大屏切页时右上角按钮抖」：满宽档（≥1680）音乐页的外边距
// 是 32/28/32/32（`kUltraPadding`），而电台 / 休眠页还按 28/24 排 —— ⋯ 在
// 前者是 (1768, 30)，后者是 (1772, 26)，差 4px + 4px。这里把三页在同一尺寸下
// 摆在一起量，锁住这条口径。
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
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/theme/theme_state.dart';
import 'package:light_music/ui/header.dart';
import 'package:light_music/ui/radio_page.dart';
import 'package:light_music/ui/shell.dart';
import 'package:light_music/ui/sleep_page.dart';
import 'package:provider/provider.dart';

class _NoRecent implements RecentRecorder {
  @override
  void record(Track track, {DateTime? at}) {}
}

class _FakeCache implements SleepAudioCache {
  @override
  Future<String> fileFor(SleepTrack track) async => '/fake/${track.id}.wav';
}

Track _track() => Track(id: 't1', src: '/t1.flac', title: '歌', duration: 100);

ThemeData _theme() => buildTheme().copyWith(
  extensions: const [AppTokensData(tokens: AppTokens.dark)],
);

void main() {
  /// 她在 1920（满宽档）和 1440（桌面档）两种窗口下切页；两档的按钮都必须停在同一处。
  for (final size in const [
    Size(1920, 1080),
    Size(1440, 900),
    Size(1280, 800),
  ]) {
    testWidgets('三页「更多」同落位 @${size.width.toInt()}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      final theme = await ThemeState.load(AppPrefs.inMemory());
      addTearDown(theme.dispose);

      // 音乐页：真实骨架（HomeLayout + AppHeader）
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme(),
          home: Scaffold(
            body: MultiProvider(
              providers: [
                ChangeNotifierProvider<ThemeState>.value(value: theme),
              ],
              child: HomeLayout(
                header: AppHeader(
                  onAddFiles: () async {},
                  onAddFolder: () async {},
                  onClearPlaylist: () async {},
                  onOpenRadio: () {},
                  onOpenSleep: () {},
                  onSwitchView: () {},
                ),
                stage: const SizedBox(width: 600, height: 300),
                panel: const SizedBox(width: 400, height: 300),
                transport: const SizedBox(width: 600, height: 120),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final musicMore = tester.getRect(find.byKey(const Key('menu-button')));

      // 电台页
      final radio = RadioState(engine: FakeRadioEngine());
      addTearDown(radio.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme(),
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider<ThemeState>.value(value: theme),
              ChangeNotifierProvider<RadioState>.value(value: radio),
            ],
            child: RadioPage(onBack: () {}, onOpenSleep: () {}),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final radioMore = tester.getRect(find.byKey(const Key('menu-button')));
      final radioBack = tester.getRect(
        find.byKey(const Key('radio-back-button')),
      );
      final radioSleep = tester.getRect(
        find.byKey(const Key('radio-sleep-button')),
      );

      // 休眠页
      final driver = FakeAudioDriver();
      final transport = TransportController(
        player: AudioPlayer(driver, scheduler: (_, _) {}),
        recent: _NoRecent(),
        toasts: ToastState(),
        playlist: Playlist.fromTracks([_track()]),
      );
      final player = PlayerState(
        prefs: AppPrefs.inMemory(),
        transport: transport,
      );
      final sleep = SleepState(
        player: player,
        radio: radio,
        engine: FakeSleepEngine(),
        cache: _FakeCache(),
      );
      addTearDown(sleep.dispose);
      addTearDown(player.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: _theme(),
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider<ThemeState>.value(value: theme),
              ChangeNotifierProvider<SleepState>.value(value: sleep),
            ],
            child: SleepPage(onBack: () {}, onOpenRadio: () {}),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final sleepMore = tester.getRect(find.byKey(const Key('menu-button')));
      final sleepBack = tester.getRect(
        find.byKey(const Key('sleep-back-button')),
      );
      final sleepRadio = tester.getRect(
        find.byKey(const Key('sleep-radio-button')),
      );

      final where = '@${size.width.toInt()}';
      expect(radioMore, musicMore, reason: '$where：电台页「更多」要和音乐页同落位');
      expect(sleepMore, musicMore, reason: '$where：休眠页「更多」要和音乐页同落位');
      // 两张外页的「音乐」回退与邻居入口同一行（y / height 一致）
      expect(radioBack.top, musicMore.top, reason: '$where：电台页「音乐」与 ⋯ 同一行');
      expect(radioBack.height, musicMore.height, reason: '$where：都是 36 高的胶囊');
      expect(radioSleep.top, musicMore.top, reason: '$where：电台页「助眠」同一行');
      expect(sleepBack.top, musicMore.top, reason: '$where：休眠页「音乐」同一行');
      expect(sleepRadio.top, musicMore.top, reason: '$where：休眠页「电台」同一行');

      await tester.pumpWidget(const SizedBox());
    });
  }
}
