import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/playback/audio_driver.dart' show FakeAudioDriver;
import 'package:light_music/playback/audio_player.dart';
import 'package:light_music/playback/playlist.dart';
import 'package:light_music/playback/transport_controller.dart';
import 'package:light_music/core/app_prefs.dart';
import 'package:light_music/lyrics/lyrics_source.dart';
import 'package:light_music/lyrics/query.dart';
import 'package:light_music/lyrics/translate_source.dart';
import 'package:light_music/lyrics/upstream.dart';
import 'package:light_music/playback/track.dart';
import 'package:light_music/state/bilingual_state.dart';
import 'package:light_music/state/lyrics_page_controller.dart';
import 'package:light_music/state/lyrics_state.dart';
import 'package:light_music/state/player_state.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/ui/lyrics_page.dart';
import 'package:light_music/ui/tool_buttons.dart';
import 'package:light_music/ui/wave_style_picker.dart';
import 'package:provider/provider.dart';

class _Matcher implements LyricsMatcher {
  @override
  Future<LyricsMatch> match(
    LyricsQuery query, {
    CancelToken? cancel,
    bool useCache = true,
  }) async => const LyricsMatch(
    status: 'ok',
    synced: '[00:01]Hello\n[00:05]Darkness',
    plain: '',
  );
}

class _Fetcher implements TranslationFetcher {
  @override
  Future<TranslationResult> fetch({
    required String title,
    required String artist,
    required double duration,
    String lyricsText = '',
    CancelToken? cancel,
    bool useCache = true,
  }) async => const TranslationResult(
    status: 'ok',
    translatedLyrics: '[00:01]你好\n[00:05]黑暗',
    originalLyrics: '[00:01]Hello\n[00:05]Darkness',
  );
}

class _PlainMatcher implements LyricsMatcher {
  @override
  Future<LyricsMatch> match(
    LyricsQuery query, {
    CancelToken? cancel,
    bool useCache = true,
  }) async => const LyricsMatch(status: 'ok', synced: '', plain: '第一句\n第二句');
}

class _NotFoundMatcher implements LyricsMatcher {
  @override
  Future<LyricsMatch> match(
    LyricsQuery query, {
    CancelToken? cancel,
    bool useCache = true,
  }) async => const LyricsMatch(status: 'not-found');
}

class _NoRecent implements RecentRecorder {
  const _NoRecent();
  @override
  void record(Track track, {DateTime? at}) {}
}

class _NoToasts implements ToastSink {
  const _NoToasts();
  @override
  void show(String message, {String key = '', int durationMs = 3200}) {}
  @override
  void info(String message) {}
  @override
  void error(String message, {int durationMs = 3200}) {}
}

/// `LyricsPage` 真正消费 `LyricsView(full)`，而它订阅 `PlayerState`（进度）。
/// 所以 harness 必须同时提供三个 provider —— brief 的骨架只给了两个，
/// 少了 `PlayerState` 会在 pump 时直接 Provider 抛错。
Widget harness({
  required LyricsState lyrics,
  required BilingualState bilingual,
  required PlayerState player,
  LyricsPageController? page,
  required Widget child,
}) => MultiProvider(
  providers: [
    ChangeNotifierProvider<LyricsState>.value(value: lyrics),
    ChangeNotifierProvider<BilingualState>.value(value: bilingual),
    ChangeNotifierProvider<PlayerState>.value(value: player),
    // 歌词页开合：不传就是纯展示（旧用例一律不传，行为不变）。
    if (page != null)
      ChangeNotifierProvider<LyricsPageController>.value(value: page),
  ],
  child: MaterialApp(
    theme: buildTheme().copyWith(
      extensions: const [AppTokensData(tokens: AppTokens.dark)],
    ),
    home: Scaffold(body: child),
  ),
);

PlayerState makePlayer({FakeAudioDriver? driver}) {
  final transport = TransportController(
    player: AudioPlayer(driver ?? FakeAudioDriver()),
    recent: const _NoRecent(),
    toasts: const _NoToasts(),
    playlist: Playlist.fromTracks(const <Track>[]),
  );
  return PlayerState(prefs: AppPrefs.inMemory(), transport: transport);
}

/// 桌面视口（1280×900）：brief 骨架的两条用例（「头部」「空态」）都断言了
/// `lyrics-page-cover` 存在，说明它们的前提是桌面档 —— 而 flutter_test 默认视口是
/// 800×600，`isDesktop(800)` 为 false，会走窄屏分支（封面按规格藏掉）。
/// 所以这里按用例自己的意图显式设桌面视口。
void useDesktopViewport(WidgetTester tester) {
  addTearDown(tester.view.reset);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 900);
}

void main() {
  late LyricsState lyrics;
  late BilingualState bilingual;
  late PlayerState player;
  late FakeAudioDriver driver;

  /// 状态机注入一个**永不到点**的延时：T13 的慢提示 / 自动重试都是
  /// `Future.delayed`，在 widget 测试的 fake-async 里会留下一个 pending Timer，
  /// 用例结束时报「A Timer is still pending」。这里让它们永远挂着（也不真等），
  /// 本文件也不关心那两档文案 —— 真要验它们的是 T13 自己的用例。
  Future<void> neverFire(Duration _) => Completer<void>().future;

  void useLyrics(LyricsMatcher source) {
    lyrics = LyricsState(source: source, delay: neverFire);
    bilingual = BilingualState(lyrics: lyrics, source: _Fetcher());
  }

  setUp(() {
    useLyrics(_Matcher());
    driver = FakeAudioDriver();
    player = makePlayer(driver: driver);
  });

  tearDown(() {
    player.dispose();
    bilingual.dispose();
    lyrics.dispose();
  });

  testWidgets('头部：歌名、双语开关、三颗工具按钮；正文有歌词行', (tester) async {
    useDesktopViewport(tester);
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'Yesterday',
        artist: 'The Beatles',
        album: 'Help!',
        duration: 125,
        isLocal: true,
      ),
    );
    await bilingual.settle();

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();

    // 原版头部只有「歌名块 + 三颗工具按钮 + 波形下拉」，没有「返回」胶囊
    // （退出走 Esc / L，见 lib/ui/lyrics_page.dart 文件头）。这条断言把
    // 「别再把返回按钮加回来」钉住。
    expect(find.text('返回'), findsNothing);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('The Beatles · Help!'), findsOneWidget);
    expect(find.byKey(const Key('bilingual-toggle')), findsOneWidget);
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('你好'), findsOneWidget);
    expect(find.byKey(const Key('lyrics-page-cover')), findsOneWidget);
  });

  testWidgets('大屏（≥1280）右栏放宽，但封面图被 360 卡住', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'A',
        artist: 'B',
        duration: 60,
        isLocal: true,
      ),
    );
    await bilingual.settle();

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();
    final cover = tester.getRect(find.byKey(const Key('lyrics-page-cover')));
    // app.css:5049-5052：≥1280 换 `clamp(280px, 24vw, 400px)`，1400×0.24 = 336 ——
    // 列宽本身就小于 360，图取列宽（与 React 的 `max-width: 360` 不冲突）。
    expect(cover.width, closeTo(336, 0.6));

    // ≥1680 列宽抬到 `clamp(360px, 25vw, 480px)`（1700×0.25 = 425），
    // 但 `.lyrics-page__cover` 的 `max-width: 360px`（app.css:3842）把图封在 360，
    // 多余宽度均分到两侧 —— React 端 1920 满宽截图里封面就是 360。
    tester.view.physicalSize = const Size(1700, 900);
    await tester.pumpAndSettle();
    final wide = tester.getRect(find.byKey(const Key('lyrics-page-cover')));
    expect(wide.width, closeTo(360, 0.6));
    expect(wide.height, closeTo(360, 0.6));
    // 图在 425 宽的右栏里水平居中：右栏列宽仍是 425（两列一起居中，所以它的
    // 位置本身会随内容宽度挪），图 360 居中 → 两侧各留 (425-360)/2 = 32.5。
    final column = tester.getRect(
      find.byKey(const Key('lyrics-page-art-column')),
    );
    expect(column.width, closeTo(425, 0.6));
    expect(wide.center.dx, closeTo(column.center.dx, 0.6));
    expect(column.right - wide.right, closeTo((425 - 360) / 2, 0.6));
  });

  testWidgets('窄屏隐藏封面', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 900);
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'A',
        artist: 'B',
        duration: 60,
        isLocal: true,
      ),
    );
    await bilingual.settle();

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lyrics-page-cover')), findsNothing);
  });

  testWidgets('窄屏长歌名在「助眠 / 电台 / 更多」这排图标左侧省略', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    const longTitle = '一路向北(頭文字D THE MOVIE插入曲)';
    const artist = '周杰倫';
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: longTitle,
        artist: artist,
        duration: 297,
        isLocal: true,
      ),
    );
    await bilingual.settle();

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();

    final title = tester.widget<Text>(find.text(longTitle));
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);

    // 页头右缘要给顶栏那一整排让位：三颗 32 + 两个 8 + 右缩进 10 + 空隙 8 = 122
    // （从屏幕右缘量）。页头自身左右各 16，所以内容右缘 = 390 - 16 - 114 = 260；
    // 顶栏最左那颗（助眠）在 390 - 122 = 268，中间还剩 8px。
    // 旧值只让一颗 ⋯（42），歌名会一直画到 332，压住月亮与广播图标。
    final titleRect = tester.getRect(find.text(longTitle));
    expect(titleRect.right, lessThanOrEqualTo(260.1), reason: '长歌名不能钻到右上角图标底下');
    final artistRect = tester.getRect(find.text(artist));
    expect(artistRect.right, lessThanOrEqualTo(260.1), reason: '艺人行同样受页头约束');
  });

  testWidgets('没有歌词时显示状态块与重试', (tester) async {
    useDesktopViewport(tester);
    lyrics.dispose();
    bilingual.dispose();
    useLyrics(_NotFoundMatcher());
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'A',
        artist: 'B',
        duration: 60,
        isLocal: true,
      ),
    );
    await bilingual.settle();

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('未找到「A」的歌词'), findsOneWidget);
    expect(find.byKey(const Key('lyrics-retry')), findsOneWidget);
  });

  testWidgets('页面内边距分档：桌面 18/20/6，窄屏 16/16/6', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'A',
        artist: 'B',
        duration: 60,
        isLocal: true,
      ),
    );
    await bilingual.settle();

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();

    // 桌面：`.lyrics-page { padding: 18px 20px 6px }`（≥900，app.css:4944-4949）
    tester.view.physicalSize = const Size(1280, 900);
    await tester.pumpAndSettle();
    // `Padding` 自身的 rect 就是外框，量不到留白；量它里面那层内容列。
    final desktop = tester.getRect(
      find
          .descendant(
            of: find.byKey(const Key('lyrics-page-body')),
            matching: find.byType(Column),
          )
          .first,
    );
    final card = tester.getRect(find.byType(LyricsPage));
    expect(desktop.left - card.left, closeTo(20, 0.6)); // padding 左右 20
    expect(desktop.top - card.top, closeTo(18, 0.6)); // padding 上 18

    // 窄屏：`padding: 16px 16px 6px`
    tester.view.physicalSize = const Size(700, 900);
    await tester.pumpAndSettle();
    final narrow = tester.getRect(
      find
          .descendant(
            of: find.byKey(const Key('lyrics-page-body')),
            matching: find.byType(Column),
          )
          .first,
    );
    final narrowCard = tester.getRect(find.byType(LyricsPage));
    expect(narrow.left - narrowCard.left, closeTo(16, 0.6));
    expect(narrow.top - narrowCard.top, closeTo(16, 0.6));
  });

  testWidgets('小屏：点正文空白切回简约模式；点歌词行仍定位、不退出', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    // 手机档（<900）：热区只在这一档存在
    tester.view.physicalSize = const Size(430, 900);
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'A',
        artist: 'B',
        duration: 60,
        isLocal: true,
      ),
    );
    await bilingual.settle();
    final page = LyricsPageController()..open();
    addTearDown(page.dispose);

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        page: page,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('lyrics-tap-to-simple')), findsOneWidget);

    driver.emitDuration(60);
    await tester.pump();
    await tester.tap(find.text('Darkness'));
    await tester.pumpAndSettle();
    expect(driver.calls, contains('seek:5.0'));
    expect(page.isOpen, isTrue, reason: '点歌词文字仍是定位，不该切回简约模式');
    await tester.pump(const Duration(seconds: 1));

    // 点正文底部留白（最后一行歌词之下）：切回简约模式
    final zone = tester.getRect(find.byKey(const Key('lyrics-tap-to-simple')));
    await tester.tapAt(Offset(zone.left + 4, zone.bottom - 4));
    await tester.pumpAndSettle();
    expect(page.isOpen, isFalse, reason: '点空白应切回简约模式');
  });

  testWidgets('小屏：点无时间轴的歌词不退出，只有点空白才切回简约模式', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 900);
    useLyrics(_PlainMatcher());
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'A',
        artist: 'B',
        duration: 60,
        isLocal: true,
      ),
    );
    await bilingual.settle();
    final page = LyricsPageController()..open();
    addTearDown(page.dispose);

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        page: page,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('第一句'));
    await tester.pumpAndSettle();
    expect(page.isOpen, isTrue);
    expect(player.position.value, 0);

    final zone = tester.getRect(find.byKey(const Key('lyrics-tap-to-simple')));
    await tester.tapAt(Offset(zone.left + 4, zone.bottom - 4));
    await tester.pumpAndSettle();
    expect(page.isOpen, isFalse);
  });

  testWidgets('小屏：点歌名那条带（页头）也能切回简约模式', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 900);
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'A',
        artist: 'B',
        duration: 60,
        isLocal: true,
      ),
    );
    await bilingual.settle();
    final page = LyricsPageController()..open();
    addTearDown(page.dispose);

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        page: page,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();

    // 热区包住整页（含页头）：从前只包正文，点歌名那一带没反应
    await tester.tap(find.text('A').first);
    await tester.pumpAndSettle();
    expect(page.isOpen, isFalse, reason: '点歌名那一带也应切回简约模式');
  });

  testWidgets('桌面（≥900）点正文留白切回简约模式；点页头与歌词文字不退出', (tester) async {
    useDesktopViewport(tester);
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'A',
        artist: 'B',
        duration: 60,
        isLocal: true,
      ),
    );
    await bilingual.settle();
    final page = LyricsPageController()..open();
    addTearDown(page.dispose);

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        page: page,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lyrics-tap-to-simple')), findsOneWidget);

    // 页头（歌名）在桌面不算空白：鼠标误点最多的一带，点它不退出
    await tester.tap(find.text('A').first);
    await tester.pumpAndSettle();
    expect(page.isOpen, isTrue, reason: '桌面点页头不该切回简约模式');

    // 歌词文字仍是定位播放
    await tester.tap(find.text('Darkness'));
    await tester.pumpAndSettle();
    expect(page.isOpen, isTrue, reason: '点歌词文字仍是定位，不该切回简约模式');

    // 正文底部留白：桌面也切回简约模式（与 React onBlankClick 同一条判据）
    final zone = tester.getRect(find.byKey(const Key('lyrics-tap-to-simple')));
    await tester.tapAt(Offset(zone.left + 4, zone.bottom - 4));
    await tester.pumpAndSettle();
    expect(page.isOpen, isFalse, reason: '桌面点正文留白应切回简约模式');
  });

  testWidgets('窄屏页头不再挂「T/水滴/闹钟」与波形下拉（它们下移到控制条）', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 900);
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'A',
        artist: 'B',
        duration: 60,
        isLocal: true,
      ),
    );
    await bilingual.settle();
    final page = LyricsPageController()..open();
    addTearDown(page.dispose);

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        page: page,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();

    // 页头只剩歌名 + 艺人（见 transport.dart 的 `_WaveRow`：窄屏那组搬到频谱上方）
    expect(find.byType(ToolButtons), findsNothing);
    expect(find.byType(WaveStylePicker), findsNothing);
  });

  testWidgets('桌面页头也不再放波形下拉，两档都收进控制条工具行', (tester) async {
    useDesktopViewport(tester);
    lyrics.attach(
      Track(
        id: 't',
        src: '/m/t.flac',
        title: 'A',
        artist: 'B',
        duration: 60,
        isLocal: true,
      ),
    );
    await bilingual.settle();
    final page = LyricsPageController()..open();
    addTearDown(page.dispose);

    await tester.pumpWidget(
      harness(
        lyrics: lyrics,
        bilingual: bilingual,
        player: player,
        page: page,
        child: const LyricsPage(),
      ),
    );
    await tester.pumpAndSettle();

    // 页头只剩歌名 / 艺人；波形下拉与 T / 水滴一起在控制条的工具行
    // （见 transport.dart 的 `_WaveRow`），页头两档宽度都不再挂它。
    expect(find.byType(ToolButtons), findsNothing);
    expect(find.byType(WaveStylePicker), findsNothing);
  });
}
