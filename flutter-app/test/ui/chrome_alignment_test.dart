// test/ui/chrome_alignment_test.dart
//
// 三页右上角那一排的**绝对落位**：
//
//   - 音乐页 2026-11-30 起整卡铺满窗口、顶栏浮在卡片右上角 —— ⋯ 上缘 12、
//     右缘缩进 10（`app.css` 桌面铺满档，与小屏同一口径）；
//   - 电台 / 休眠两页是带页边的长页（不是铺满的卡），仍按各自的页边距
//     （900 档 28/24、满宽档 32/28）落位。
//
// 两页外页之间必须仍然严格同落位（2026-11-30 用户报过「大屏切页时右上角按钮
// 抖」：满宽档 32/28/32/32 对 28/24，⋯ 差 4px + 4px）。音乐页那排现在按
// 卡片角走，与外页的差值是这一版设计有意留下的（见 app.css「11.5 桌面铺满」）。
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
    testWidgets('音乐页 ⋯ 贴卡片角、两张外页同落位 @${size.width.toInt()}', (tester) async {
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
      // 音乐页：整卡铺满，⋯ 贴卡片右上角 —— 上缘 12、右侧缩进 10
      expect(musicMore.top, closeTo(12, 0.5), reason: '$where：音乐页 ⋯ 上缘 12');
      expect(
        size.width - musicMore.right,
        closeTo(10, 0.5),
        reason: '$where：音乐页 ⋯ 右侧缩进 10',
      );
      // 两张外页（电台 / 休眠）彼此严格同落位
      expect(radioMore, sleepMore, reason: '$where：电台页「更多」要和休眠页同落位');
      // 两张外页的「音乐」回退与邻居入口同一行（y / height 一致）
      expect(radioBack.top, radioMore.top, reason: '$where：电台页「音乐」与 ⋯ 同一行');
      expect(radioBack.height, radioMore.height, reason: '$where：都是 36 高的胶囊');
      expect(radioSleep.top, radioMore.top, reason: '$where：电台页「助眠」同一行');
      expect(sleepBack.top, sleepMore.top, reason: '$where：休眠页「音乐」同一行');
      expect(sleepRadio.top, sleepMore.top, reason: '$where：休眠页「电台」同一行');

      await tester.pumpWidget(const SizedBox());
    });
  }
}
