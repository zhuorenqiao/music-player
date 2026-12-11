// test/ui/parity_regression_test.dart
//
// 与 React 版并排比对后的差异回归：这几处曾经与原版对不上，现钉住.
//
//   1. 头部右上角是「更多」（三点竖排图标 + 文字），不是「菜单」+ 汉堡线；
//   2. 歌词页右栏封面是**圆角方形**（24px 圆角 + 1px 描边），不是黑胶圆碟；
//   3. 桌面控制条在歌词页时补一颗「播放列表」入口（React
//      `body.is-lyrics-page .controls__queue`）；
//   4. 抽屉/弹层遮罩取 `--scrim`（压暗），不是「页面底色 + 66% 透明度」
//      —— 后者在浅色主题里是一层白纱，把背景漂白（React `.drawer__scrim`
//      用的是 `var(--scrim)`，app.css:3207）。
//   5. 抽屉玻璃（2026-12-09 按「玻璃感不自然」重做）：78%→72% 面板色 +
//      blur 32 / saturate 112%，卡片是实心 `--surface-2`（见最后一组）。
//
// 频谱柱体清晰度的回归在 test/wave/wave_styles_test.dart 里（像素级断言）。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/core/app_prefs.dart';
import 'package:light_music/lyrics/lyrics_source.dart';
import 'package:light_music/lyrics/query.dart';
import 'package:light_music/lyrics/translate_source.dart';
import 'package:light_music/lyrics/upstream.dart';
import 'package:light_music/playback/audio_driver.dart';
import 'package:light_music/playback/audio_player.dart';
import 'package:light_music/playback/playlist.dart';
import 'package:light_music/playback/track.dart';
import 'package:light_music/playback/transport_controller.dart';
import 'package:light_music/state/bilingual_state.dart';
import 'package:light_music/state/lyrics_page_controller.dart';
import 'package:light_music/state/lyrics_state.dart';
import 'package:light_music/state/player_state.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/theme/theme_state.dart';
import 'package:light_music/ui/drawer_menu.dart';
import 'package:light_music/ui/drawer_shell.dart';
import 'package:light_music/ui/header.dart';
import 'package:light_music/ui/lyrics_page.dart';
import 'package:light_music/ui/transport.dart';
import 'package:light_music/ui/vinyl_deck.dart';
import 'package:provider/provider.dart';

class _NullRecent implements RecentRecorder {
  const _NullRecent();
  @override
  void record(Track track, {DateTime? at}) {}
}

class _SilentToasts implements ToastSink {
  const _SilentToasts();
  @override
  void show(String message, {String key = '', int durationMs = 3200}) {}
  @override
  void info(String message) {}
  @override
  void error(String message, {int durationMs = 3200}) {}
}

class _NoMatch implements LyricsMatcher {
  @override
  Future<LyricsMatch> match(
    LyricsQuery query, {
    CancelToken? cancel,
    bool useCache = true,
  }) async => const LyricsMatch(status: 'not-found');
}

class _NoTranslation implements TranslationFetcher {
  @override
  Future<TranslationResult> fetch({
    required String title,
    required String artist,
    required double duration,
    String lyricsText = '',
    CancelToken? cancel,
    bool useCache = true,
  }) async => const TranslationResult(status: 'not-found');
}

void main() {
  group('头部：右上角是「更多」', () {
    testWidgets('视觉文案与读屏名都是「更多」', (tester) async {
      tester.view.devicePixelRatio = 1;
      // 1200×400 会命中「手机横屏」断点（高度 ≤700、宽高比 ≥3/2），头部按设计
      // 只剩图标；这条测的是桌面档的「更多」文案，换成不会误判的竖高窗口。
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme().copyWith(
            extensions: const [AppTokensData(tokens: AppTokens.dark)],
          ),
          home: Scaffold(
            body: AppHeader(
              onAddFiles: () async {},
              onAddFolder: () async {},
              onClearPlaylist: () async {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('更多'), findsOneWidget);
      expect(find.text('菜单'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('歌词页右栏封面：圆角方形而非黑胶圆碟', () {
    testWidgets('封面是方图（无 ClipOval 圆碟）', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.reset);

      final track = Track(
        id: 't1',
        src: '/music/t1.flac',
        title: '谁稀罕',
        artist: '周杰伦',
      );
      final player = PlayerState(
        prefs: AppPrefs.inMemory(),
        transport: TransportController(
          player: AudioPlayer(FakeAudioDriver()),
          recent: const _NullRecent(),
          toasts: const _SilentToasts(),
          playlist: Playlist.fromTracks([track]),
        ),
      );
      final page = LyricsPageController();
      final theme = ThemeState.unloaded();
      // delay 注入一个永不完成的 Future：attach 会排 4s 慢提示 Timer，
      // 而 testWidgets 收尾要求「没有 pending Timer」（既有 lyrics_page 用例
      // 的同一套手法）。
      Future<void> neverFire(Duration _) => Completer<void>().future;
      final lyrics = LyricsState(source: _NoMatch(), delay: neverFire);
      final bilingual = BilingualState(
        lyrics: lyrics,
        source: _NoTranslation(),
      );
      lyrics.attach(track);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<PlayerState>.value(value: player),
            ChangeNotifierProvider<LyricsPageController>.value(value: page),
            ChangeNotifierProvider<ThemeState>.value(value: theme),
            ChangeNotifierProvider<LyricsState>.value(value: lyrics),
            ChangeNotifierProvider<BilingualState>.value(value: bilingual),
          ],
          child: MaterialApp(
            theme: buildTheme().copyWith(
              extensions: const [AppTokensData(tokens: AppTokens.dark)],
            ),
            home: const Scaffold(body: LyricsPage()),
          ),
        ),
      );
      await tester.pump();

      // 封面节点存在。
      expect(find.byKey(const Key('lyrics-page-cover')), findsOneWidget);
      // **不再是黑胶碟面**：CoverDisc 会带一整套 vinyl 部件（碟面 / 标签 /
      // 反光），歌词页不该有它们。
      expect(find.byKey(const Key('vinyl-label')), findsNothing);
      expect(find.byType(CoverDisc), findsNothing);
      expect(tester.takeException(), isNull);

      addTearDown(player.dispose);
      addTearDown(page.dispose);
      addTearDown(theme.dispose);
      addTearDown(lyrics.dispose);
      addTearDown(bilingual.dispose);
    });
  });

  group('桌面控制条：歌词页时补列表入口', () {
    testWidgets('歌词页开着 → 有「播放列表」按钮；关掉 → 没有', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 400);
      addTearDown(tester.view.reset);

      final player = PlayerState(
        prefs: AppPrefs.inMemory(),
        transport: TransportController(
          player: AudioPlayer(FakeAudioDriver()),
          recent: const _NullRecent(),
          toasts: const _SilentToasts(),
          playlist: Playlist(),
        ),
      );
      final page = LyricsPageController();
      final theme = ThemeState.unloaded();

      Widget app() => MultiProvider(
        providers: [
          ChangeNotifierProvider<PlayerState>.value(value: player),
          ChangeNotifierProvider<LyricsPageController>.value(value: page),
          ChangeNotifierProvider<ThemeState>.value(value: theme),
        ],
        child: MaterialApp(
          theme: buildTheme().copyWith(
            extensions: const [AppTokensData(tokens: AppTokens.dark)],
          ),
          home: const Scaffold(body: TransportBar()),
        ),
      );

      await tester.pumpWidget(app());
      await tester.pump();
      expect(
        find.byKey(const Key('btn-queue')),
        findsNothing,
        reason: '桌面平时左栏常驻列表，不重复给入口',
      );

      page.open();
      await tester.pumpWidget(app());
      await tester.pump();
      expect(
        find.byKey(const Key('btn-queue')),
        findsOneWidget,
        reason: '歌词页占掉右栏，要补列表入口（React 同款规则）',
      );
      // 入口不另占宽度：它与音量排在同一条右留白里（音量在左、入口贴右端），
      // 左右留白因此仍等宽 → 三键照旧压在卡中线上
      // （React 侧是「与音量同一格、各自贴右」，app.css 的 1100 档）。
      final play = tester.getRect(find.byKey(const Key('btn-play')));
      final volume = tester.getRect(find.byKey(const Key('volume-slider')));
      final queue = tester.getRect(find.byKey(const Key('btn-queue')));
      expect(play.center.dx, closeTo(600, 1), reason: '歌词页多一颗列表入口，三键仍在卡中线');
      expect(queue.right, closeTo(1200 - 16, 0.5), reason: '入口贴右端');
      expect(
        volume.right,
        closeTo(queue.left - 12, 0.5),
        reason: '音量让出入口的 40 钮 + 12 间距',
      );
      expect(tester.takeException(), isNull);

      // ≥1280：歌词页左列常驻列表，这颗入口就多余了
      // （`body.is-lyrics-page .controls__queue { display: none }`，app.css:5035-5037）
      tester.view.physicalSize = const Size(1400, 400);
      await tester.pumpWidget(app());
      await tester.pump();
      expect(find.byKey(const Key('btn-queue')), findsNothing);

      addTearDown(player.dispose);
      addTearDown(page.dispose);
      addTearDown(theme.dispose);
    });

    testWidgets('大屏全屏：控制条不再显示「播放列表」入口（2026-12-10 起）', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 400);
      addTearDown(tester.view.reset);

      final player = PlayerState(
        prefs: AppPrefs.inMemory(),
        transport: TransportController(
          player: AudioPlayer(FakeAudioDriver()),
          recent: const _NullRecent(),
          toasts: const _SilentToasts(),
          playlist: Playlist(),
        ),
      );
      final page = LyricsPageController();
      final theme = ThemeState.unloaded();

      Widget app() => MultiProvider(
        providers: [
          ChangeNotifierProvider<PlayerState>.value(value: player),
          ChangeNotifierProvider<LyricsPageController>.value(value: page),
          ChangeNotifierProvider<ThemeState>.value(value: theme),
        ],
        child: MaterialApp(
          theme: buildTheme().copyWith(
            extensions: const [AppTokensData(tokens: AppTokens.dark)],
          ),
          home: const Scaffold(body: TransportBar()),
        ),
      );

      // 全屏就是要「只看播放页」：列表入口一律不显示，所有皮肤同一套逻辑
      // （想开列表先点顶栏「退出全屏」让右栏滑回来）。
      await tester.pumpWidget(app());
      await tester.pump();
      expect(find.byKey(const Key('btn-queue')), findsNothing);

      // 歌词页也不改变这条规则：大屏（≥1280）左列常驻，入口恒不显示
      page.open();
      await tester.pumpWidget(app());
      await tester.pump();
      expect(find.byKey(const Key('btn-queue')), findsNothing);

      addTearDown(player.dispose);
      addTearDown(page.dispose);
      addTearDown(theme.dispose);
    });
  });

  group('抽屉遮罩：取 --scrim，不用底色派生', () {
    test('六套主题的遮罩都等于 token.scrim，浅色是压暗而非白纱', () {
      const all = [
        AppTokens.dark,
        AppTokens.darkPink,
        AppTokens.darkBlue,
        AppTokens.lightMint,
        AppTokens.lightPink,
        AppTokens.lightBlue,
      ];
      for (final tokens in all) {
        expect(
          scrimColor(tokens),
          tokens.scrim,
          reason: '${tokens.name}：遮罩应逐字取 --scrim（app.css:82/:190/:294/:336）',
        );
      }

      // 浅色主题的 `--bg` 近白：用底色派生出来是一层亮纱（RX 实测约 0.9），
      // 而 --scrim 是 rgba(28, 42, 56, 0.3) 的压暗色。亮度差就是「背景被漂白」
      // 与「背景被推远」的差。
      for (final tokens in [
        AppTokens.lightMint,
        AppTokens.lightPink,
        AppTokens.lightBlue,
      ]) {
        expect(
          scrimColor(tokens).computeLuminance(),
          lessThan(0.2),
          reason: '${tokens.name}：遮罩必须是暗色，不能是 bg 派生的白纱',
        );
      }
    });

    testWidgets('浅色主题下抽屉真的压了一层暗色遮罩', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 800);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme().copyWith(
            extensions: const [AppTokensData(tokens: AppTokens.lightPink)],
          ),
          home: Scaffold(
            body: AppHeader(
              onAddFiles: () async {},
              onAddFolder: () async {},
              onClearPlaylist: () async {},
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('menu-button')));
      await tester.pumpAndSettle();

      // 2026-12-10：遮罩不再挂在 ModalBarrier 上（那层会被 BackdropFilter
      // 一起糊进抽屉玻璃、把面板压暗 20~30 级），改由 `showDrawerRoute` 的
      // 路由体自己铺一条 `ColoredBox`，只铺到抽屉左缘。
      final scrims = tester
          .widgetList<ColoredBox>(find.byKey(const Key('drawer-scrim')))
          .toList();
      expect(scrims, isNotEmpty, reason: '抽屉路由必须带遮罩');
      for (final scrim in scrims) {
        expect(
          scrim.color,
          AppTokens.lightPink.scrim,
          reason: '遮罩色应为 --scrim，而不是亮色白纱',
        );
      }
      // 路由层自己必须留透明，否则又会被玻璃采样进去。
      final barriers = tester
          .widgetList<ModalBarrier>(find.byType(ModalBarrier))
          .where((barrier) => barrier.color != null && barrier.color!.a > 0)
          .toList();
      expect(barriers, isEmpty, reason: 'ModalBarrier 只负责点关闭，不能带色');
    });
  });

  group('抽屉玻璃：一块干净的薄玻璃（2026-12-10 全皮肤）', () {
    testWidgets('面板 = 56%→44% 面板色 + 18px blur / 104% 饱和，不铺磨砂膜与颗粒', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme().copyWith(
            extensions: const [AppTokensData(tokens: AppTokens.lightMint)],
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerRight,
              child: DrawerPanel(
                baseWidth: 360,
                title: '更多',
                closeLabel: '关闭菜单',
                onClose: () {},
                children: const [SizedBox(height: 160)],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // CSS `backdrop-filter: blur(18px) saturate(104%)`：和插画夜色播放
      // 列表同一档薄磨砂，模糊值从 44 收到 18。
      final filter = tester
          .widget<BackdropFilter>(find.byType(BackdropFilter))
          .filter
          .toString();
      expect(filter, contains('blur'));
      expect(filter, contains('18.0'));
      expect(filter, contains('matrix'), reason: '饱和度矩阵不能被省略');

      // 玻璃罩：`linear-gradient(180deg, tint-a 56%, tint-b 44%)`
      // （亮色经典走 accent 调出的浅青瓷，不再借插画纸白）。
      final gradients = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((decoration) => decoration.gradient)
          .whereType<LinearGradient>()
          .toList();
      expect(gradients, isNotEmpty, reason: '面板必须铺一层线性玻璃罩');
      final glass = gradients.first;
      expect(glass.colors, const [Color(0x8FEEFAF7), Color(0x70D6F0E9)]);

      // 2026-12-10：亮色也走插画纸白，不再叠乳白磨砂膜与颗粒。
      final films = gradients.where((g) => g.colors.length == 3).toList();
      expect(films, isEmpty, reason: '亮色面板不再铺磨砂膜');

      // 2026-12-10 用户「不要有磨砂效果了，参考插画皮肤」：经典 / 中国风
      // 不再铺磨砂颗粒，只留薄玻璃罩 + 18px 模糊这层干净的透。
      final grains = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .where((decoration) => decoration.image != null)
          .toList();
      expect(grains, isEmpty, reason: '经典 / 中国风不再铺磨砂颗粒');
    });

    testWidgets('夜色插画：18% 颗粒铺回来，且薄光画在罩色之上', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme().copyWith(
            extensions: [AppTokensData(tokens: AppTokens.kidsDark)],
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerRight,
              child: DrawerPanel(
                baseWidth: 360,
                title: '更多',
                closeLabel: '关闭菜单',
                onClose: () {},
                children: const [SizedBox(height: 160)],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // `.drawer__panel::before` + `--drawer-grain-alpha: .18`（只有夜色插画）
      final grain = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((decoration) => decoration.image)
          .whereType<DecorationImage>()
          .toList();
      expect(grain, isNotEmpty, reason: '夜色插画必须铺回那层颗粒');
      expect(
        (grain.first.image as AssetImage).assetName,
        'assets/frost/frost-grain-384.png',
        reason: '和 Web 同一张 384px 噪点图',
      );
      expect(grain.first.scale, 3, reason: 'CSS background-size: 128px = 384/3');
      final opacity = tester
          .widgetList<Opacity>(find.byType(Opacity))
          .map((w) => w.opacity)
          .firstWhere((value) => (value - 0.18).abs() < 0.001, orElse: () => -1);
      expect(opacity, 0.18, reason: '--drawer-grain-alpha: 0.18');

      // CSS `background: 薄光, 罩色` —— 第一条在最上层。Flutter 是先画外层
      // 再画内层，所以薄光必须在罩色的**内层**，否则会被罩色压暗打折。
      final gradients = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((decoration) => decoration.gradient)
          .whereType<LinearGradient>()
          .toList();
      expect(gradients, isNotEmpty);
      // 外圈（先出现）是竖直罩色，第二层才是 155° 薄光。
      expect(gradients.first.begin, Alignment.topCenter);
      expect(gradients.first.colors.length, 2);
      expect(gradients[1].colors.length, 3, reason: '155° 薄光是三档渐变');
      expect(gradients[1].begin, const Alignment(-0.4226, -0.9063));
    });

    testWidgets('菜单卡是半透明卡面（和插画皮肤同一档通透感）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme().copyWith(
            extensions: const [AppTokensData(tokens: AppTokens.lightMint)],
          ),
          home: Scaffold(
            body: MenuGroup(
              children: [
                MenuRow(icon: Icons.add, label: '添加音乐', onTap: () async {}),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final rings = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .where(
            (decoration) =>
                (decoration.boxShadow ?? const <BoxShadow>[]).isNotEmpty,
          )
          .toList();
      final cards = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .where(
            (decoration) =>
                decoration.borderRadius == BorderRadius.circular(16) &&
                decoration.color != null,
          )
          .toList();
      expect(cards, isNotEmpty, reason: '菜单分组必须是一张 16 圆角的卡');
      // 2026-12-11：卡面从实心 --surface-2 改成半透明（浅色 40% 白），
      // 和插画皮肤的 40% 白纸片同一档通透感 —— 用户「中国风、经典皮肤的两个
      // 区块仍然不是和插画皮肤那样透明的」。
      expect(
        cards.first.color,
        const Color(0x66FFFFFF),
        reason: '经典浅色的卡面是 40% 白，山水要能透进来',
      );
      // 2026-12-11：阴影不许挂在卡自己的 decoration 上 —— Flutter 会把
      // `BoxShadow` 裁进卡的圆角里，`-20` 的内缩正好在卡底压出一条暗带
      //（夜色皮肤下卡底比卡顶暗 15 级，用户说「下面有个黑色的底色」）。
      // 投影改由 `_MenuCardShadowRing` 画在卡外，这里守住这条不变式。
      expect(
        cards.first.boxShadow,
        isNull,
        reason: '卡面自身不能挂 boxShadow（会被裁进卡内侧压出暗带）',
      );
      expect(rings, isNotEmpty, reason: '投影必须另画在卡外的一圈上');
    });
  });
}
