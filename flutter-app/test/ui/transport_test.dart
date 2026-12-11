// test/ui/transport_test.dart
//
// 控制条（T29）：进度三层、音量、五个 40px 按钮与窄屏列表弹层。
//
// 装配风格沿用 T23/T28：只挂状态层 + 内存 prefs + 假播放内核（`FakeAudioDriver`），
// 测试不碰任何音频 IO；面板那一侧复用 `panel_harness.dart` 的假数据。
//
// 四条测试规则：
//   - 宽度用例改视口，不用 `SizedBox`：Scaffold 给 body 的约束是紧的，
//     `SizedBox(width: …)` 会被压回窗口宽度，而控制条读的正是视口宽度（断点）；
//   - `find.bySemanticsLabel` 要求语义树已开启，handle 必须在用例体**内**销毁；
//   - 全程不 `pumpAndSettle`：拖拽中的滑轨、加载中的转圈都可能永远 settle 不了；
//   - 控制条自己没有 ticker（进度条是静态绘制），所以 `pump(Duration)` 就够。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/playback/play_mode.dart';
import 'package:light_music/playback/playlist.dart';
import 'package:light_music/state/cover_state.dart';
import 'package:light_music/state/library_state.dart';
import 'package:light_music/state/lyrics_page_controller.dart';
import 'package:light_music/state/media_refresh_state.dart';
import 'package:light_music/state/panel_controller.dart';
import 'package:light_music/state/player_state.dart';
import 'package:light_music/state/recent_state.dart';
import 'package:light_music/theme/theme_state.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/ui/panel.dart';
import 'package:light_music/ui/progress_slider.dart';
import 'package:light_music/ui/tool_buttons.dart';
import 'package:light_music/ui/transport.dart';
import 'package:light_music/ui/volume_slider.dart';
import 'package:light_music/ui/wave_strip.dart';
import 'package:light_music/ui/wave_style_picker.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import 'panel_harness.dart';

/// 窄屏控制行的五个按钮（模式 / 上一首 / 播放 / 下一首 / 播放列表）。
const List<Key> kButtonKeys = <Key>[
  Key('btn-mode'),
  Key('btn-prev'),
  Key('btn-play'),
  Key('btn-next'),
  Key('btn-queue'),
];

/// 按逻辑像素设视口，把控制条贴在页面底部。
///
/// [skin] 缺省经典皮肤。宽屏（≥1100）控制行「三键居中」2026-12-08 起与皮肤
/// 无关，这个参数仍然显式给 —— 进度滑杆读的是同一颗 ThemeState（中国风换船形
/// 滑块），用例要能一眼看出自己跑在哪套皮肤上。
Future<void> pump(
  WidgetTester tester,
  Widget child, {
  double width = 1200,
  double height = 320,
  AppSkin skin = AppSkin.classic,
  List<SingleChildWidget> providers = const <SingleChildWidget>[],
}) async {
  addTearDown(tester.view.reset);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  final Widget app = MaterialApp(
    theme: buildTheme().copyWith(
      extensions: const [AppTokensData(tokens: AppTokens.dark)],
    ),
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(width: width, child: child),
      ),
    ),
  );
  // 进度滑杆要读 ThemeState（中国风换船形滑块），用例没自带就补一颗缺省的，
  // 免得「找不到 Provider」把排版断言淹掉。
  final hasTheme = providers.any(
    (p) => p is ChangeNotifierProvider<ThemeState>,
  );
  final all = <SingleChildWidget>[
    if (!hasTheme) ...[
      ChangeNotifierProvider<ThemeState>(
        create: (_) => ThemeState.unloaded()..setSkin(skin),
      ),
    ],
    ...providers,
  ];
  await tester.pumpWidget(MultiProvider(providers: all, child: app));
}

/// 点窄屏的列表按钮并把入场动画走完。
///
/// 三帧缺一不可，而且绝不 `pumpAndSettle`（弹层里若是「当前行 + 播放中」，音柱
/// 永远 settle 不了）：第一帧才把路由插进 Overlay 并启动动画，第二帧用 320ms
/// 把动画推到终点（`pump(Duration)` 只出一帧，同一帧里动画还停在 0），第三帧
/// 让弹层按量到的内容高度重新贴底 —— 少一帧就会看到卡片整块悬在屏幕下方。
Future<void> openQueue(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('btn-queue')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  await tester.pump();
}

/// 退场：同样是「一帧启动 + 一帧推进 + 一帧收尾」，只是时长给到 400ms。
Future<void> settleOut(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

void main() {
  testWidgets('五个按钮同尺寸 40px 且等距', (tester) async {
    await pump(
      tester,
      TransportBar.preview(
        playing: false,
        modeLabel: '列表循环',
        positionSeconds: 0,
        totalSeconds: 100,
      ),
      width: 420,
    );

    for (final key in kButtonKeys) {
      final rect = tester.getRect(find.byKey(key));
      expect(rect.width, 40, reason: '$key 宽');
      expect(rect.height, 40, reason: '$key 高');
    }
    // space-between 均分：四段间距相等，且真的摊开（不是挤成一团）
    final gaps = <double>[
      for (var i = 1; i < kButtonKeys.length; i++)
        tester.getRect(find.byKey(kButtonKeys[i])).left -
            tester.getRect(find.byKey(kButtonKeys[i - 1])).right,
    ];
    for (final gap in gaps) {
      expect(gap, closeTo(gaps.first, 0.6));
    }
    expect(gaps.first, greaterThan(0));
    // 窄屏不摆音量块（原版 .volume 在 <900 隐藏）
    expect(find.byKey(const Key('volume-slider')), findsNothing);
  });

  testWidgets('窄屏隐藏音量，桌面显示', (tester) async {
    await pump(
      tester,
      TransportBar.preview(
        playing: true,
        modeLabel: '列表循环',
        positionSeconds: 10,
        totalSeconds: 100,
      ),
      width: 420,
    );
    expect(find.byKey(const Key('volume-slider')), findsNothing);

    await pump(
      tester,
      TransportBar.preview(
        playing: true,
        modeLabel: '列表循环',
        positionSeconds: 10,
        totalSeconds: 100,
      ),
      width: 1100,
    );
    expect(find.byKey(const Key('volume-slider')), findsOneWidget);
    expect(find.byKey(const Key('volume-input')), findsOneWidget);
    // 桌面左栏常驻列表，列表入口不在控制条上重复出现
    expect(find.byKey(const Key('btn-queue')), findsNothing);
  });

  testWidgets('宽屏（≥1100）两套皮肤同一套排布：三键居中，模式贴左、音量贴右', (
    tester,
  ) async {
    const width = 1440.0;

    for (final skin in AppSkin.values) {
      await pump(
        tester,
        TransportBar.preview(
          playing: false,
          modeLabel: '列表循环',
          positionSeconds: 0,
          totalSeconds: 100,
        ),
        width: width,
        skin: skin,
      );

      final mode = tester.getRect(find.byKey(const Key('btn-mode')));
      final prev = tester.getRect(find.byKey(const Key('btn-prev')));
      final play = tester.getRect(find.byKey(const Key('btn-play')));
      final next = tester.getRect(find.byKey(const Key('btn-next')));
      final volume = tester.getRect(find.byKey(const Key('volume-slider')));

      // 三键这一组的中心就是播放卡中线（预览里整条铺满 1440，左右内边距对称）
      expect(
        (prev.left + next.right) / 2,
        closeTo(width / 2, 1),
        reason: '${skin.name}：三键组居中',
      );
      expect(
        play.center.dx,
        closeTo(width / 2, 1),
        reason: '${skin.name}：播放键在中线',
      );
      // 模式键贴左、音量块贴右（两侧留白等宽 → 都是 16px 内边距起排）
      expect(mode.left, closeTo(16, 0.5), reason: '${skin.name}：模式键贴左');
      expect(
        volume.right,
        closeTo(width - 16, 0.5),
        reason: '${skin.name}：音量块贴右',
      );
      // 三键之间仍是 12px
      expect(prev.right, closeTo(play.left - 12, 0.5));
      expect(play.right, closeTo(next.left - 12, 0.5));
      // 模式键与第一颗之间被留白拉开，绝不再是紧跟的 12px
      expect(prev.left - mode.right, greaterThan(40));
    }
  });

  testWidgets('1100 以下仍是四个按钮靠左（1000 档、两套皮肤都不变）', (tester) async {
    for (final skin in AppSkin.values) {
      await pump(
        tester,
        TransportBar.preview(
          playing: false,
          modeLabel: '列表循环',
          positionSeconds: 0,
          totalSeconds: 100,
        ),
        width: 1000,
        skin: skin,
      );

      final mode = tester.getRect(find.byKey(const Key('btn-mode')));
      final prev = tester.getRect(find.byKey(const Key('btn-prev')));
      expect(mode.left, closeTo(16, 0.5), reason: '${skin.name}：模式键贴左');
      expect(
        prev.left,
        closeTo(mode.right + 12, 0.5),
        reason: '${skin.name}：还是紧跟 12px',
      );
    }
  });

  testWidgets('播放按钮语义在播放/暂停间切换，模式文案跟着 cycleMode 走', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await pump(
        tester,
        TransportBar.preview(
          playing: false,
          modeLabel: '列表循环',
          positionSeconds: 0,
          totalSeconds: 100,
        ),
      );
      expect(find.bySemanticsLabel('播放'), findsOneWidget);
      expect(find.bySemanticsLabel('暂停'), findsNothing);

      await pump(
        tester,
        TransportBar.preview(
          playing: true,
          modeLabel: '随机播放',
          positionSeconds: 0,
          totalSeconds: 100,
        ),
      );
      expect(find.bySemanticsLabel('暂停'), findsOneWidget);
      expect(find.bySemanticsLabel('播放'), findsNothing);
      expect(find.bySemanticsLabel('播放模式：随机播放'), findsOneWidget);
      expect(find.bySemanticsLabel('上一首'), findsOneWidget);
      expect(find.bySemanticsLabel('下一首'), findsOneWidget);
    } finally {
      semantics.dispose();
    }

    // 真接线：点模式按钮 = player.cycleMode()，文案随之换
    final player = PlayerState.fake(Playlist());
    addTearDown(player.dispose);
    await pump(
      tester,
      const TransportBar(),
      providers: [ChangeNotifierProvider<PlayerState>.value(value: player)],
    );
    expect(find.bySemanticsLabel('播放模式：列表循环'), findsOneWidget);
    await tester.tap(find.byKey(const Key('btn-mode')));
    await tester.pump();
    expect(player.view.value.mode, PlayMode.one);
    expect(find.bySemanticsLabel('播放模式：单曲循环'), findsOneWidget);
  });

  testWidgets('拖拽期间不跟随播放进度，松手才 seek', (tester) async {
    final seeks = <double>[];
    final updates = <double>[];

    Widget slider(double position) => ProgressSlider(
      position: position,
      buffered: 40,
      duration: 100,
      onSeekStart: () {},
      onSeekUpdate: updates.add,
      onSeekEnd: seeks.add,
    );

    await pump(tester, slider(10), width: 600, height: 120);
    final track = tester.getSize(find.byKey(const Key('progress-slider')));
    final fill = find.byKey(const Key('progress-fill'));
    final before = tester.getRect(fill);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('progress-slider'))),
    );
    await gesture.moveBy(Offset(track.width * 0.5, 0));
    await tester.pump();

    // 拖拽中：只报进度，绝不 seek（原版 scrub 态直到 change 才落）
    expect(seeks, isEmpty);
    expect(updates, isNotEmpty);
    expect(updates.last, closeTo(60, 2)); // 起点 10s + 半条 50s
    final during = tester.getRect(fill);
    expect(during.right, greaterThan(before.right)); // 填充跟着手指走

    // 拖拽期间播放进度继续 tick：滑块不许被拽回播放位置
    await pump(tester, slider(95), width: 600, height: 120);
    await tester.pump();
    expect(tester.getRect(fill), during);

    await gesture.up();
    await tester.pump();
    expect(seeks, hasLength(1));
    expect(seeks.single, closeTo(60, 2));
  });

  testWidgets('缓冲层宽度不大于填充层以外区域', (tester) async {
    await pump(
      tester,
      ProgressSlider(
        position: 20,
        buffered: 60,
        duration: 100,
        onSeekStart: () {},
        onSeekUpdate: (_) {},
        onSeekEnd: (_) {},
      ),
      width: 600,
      height: 120,
    );
    final fill = tester.getRect(find.byKey(const Key('progress-fill')));
    final buffer = tester.getRect(find.byKey(const Key('progress-buffer')));
    expect(buffer.right, greaterThan(fill.right));
    expect(buffer.width, lessThanOrEqualTo(600));
  });

  testWidgets('时长未知按 0 处理：两端 0:00、圆点停在 0 位（半透明）', (tester) async {
    await pump(
      tester,
      ProgressSlider(
        position: 0,
        buffered: null,
        duration: null,
        enabled: false,
        onSeekStart: () {},
        onSeekUpdate: (_) {},
        onSeekEnd: (_) {},
      ),
      width: 600,
      height: 120,
    );
    // React 的右端直接 `formatTime(total)`，没有曲目时 total = 0 → `0:00`
    // （不是 `--:--`）；thumb 也照画，靠 `:disabled { opacity: .5 }` 压暗。
    expect(find.text('0:00'), findsWidgets);
    expect(find.byKey(const Key('progress-thumb')), findsOneWidget);
    expect(tester.getRect(find.byKey(const Key('progress-fill'))).width, 0);
    expect(tester.getRect(find.byKey(const Key('progress-buffer'))).width, 0);
  });

  testWidgets('音量滑块拖动改变音量，静音按钮可切换', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final values = <double>[];
      var mutes = 0;
      await pump(
        tester,
        VolumeSlider(
          value: 0.5,
          muted: false,
          onChanged: values.add,
          onToggleMute: () => mutes++,
        ),
        width: 220,
        height: 120,
      );

      expect(find.bySemanticsLabel('静音'), findsOneWidget);
      expect(find.bySemanticsLabel('音量'), findsOneWidget);

      // 静音钮与播放 / 上一首 / 下一首同规格（React `.btn { background:
      // var(--surface); color: var(--text) }`）：白底实心圆 + 正常墨色图标。
      // 少了底色它在插画皮肤下只是一圈细描边，草绿会从按钮里透上来。
      final muteBox = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byKey(const Key('volume-mute')),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(
        (muteBox.decoration as BoxDecoration).color,
        AppTokens.dark.surface,
      );
      final muteIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key('volume-mute')),
          matching: find.byType(Icon),
        ),
      );
      expect(muteIcon.color, AppTokens.dark.text);
      expect(
        tester.getSemantics(find.byKey(const Key('volume-input'))).value,
        '50%',
      );

      await tester.drag(
        find.byKey(const Key('volume-input')),
        const Offset(60, 0),
      );
      await tester.pump();
      expect(values, isNotEmpty);
      expect(values.last, greaterThan(0.5));

      await tester.tap(find.byKey(const Key('volume-mute')));
      await tester.pump();
      expect(mutes, 1);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('减少动态效果时加载转圈不走动画，也不留常驻 ticker', (tester) async {
    // 视口设窄一点：桌面档的控制行还要放音量，420 那档只有一排按钮，转圈看得见
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 320);

    Future<void> pumpLoading(bool reduceMotion) => tester.pumpWidget(
      // 进度滑杆要读 ThemeState（中国风换船形滑块），这条用例自己拼树，
      // 补一颗缺省的经典皮肤状态的，否则「找不到 Provider」会盖掉转圈断言。
      ChangeNotifierProvider<ThemeState>(
        create: (_) => ThemeState.unloaded(),
        child: MaterialApp(
          theme: buildTheme().copyWith(
            extensions: const [AppTokensData(tokens: AppTokens.dark)],
          ),
          home: MediaQuery(
            data: MediaQueryData.fromView(tester.view)
                .copyWith(disableAnimations: reduceMotion),
            child: const Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: 420,
                  child: TransportBar.preview(
                    playing: false,
                    loading: true,
                    modeLabel: '列表循环',
                    positionSeconds: 0,
                    totalSeconds: 100,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    // 常态：不确定态的转圈（value 为 null）+ 一个一直在跑的 ticker
    await pumpLoading(false);
    await tester.pump();
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      isNull,
    );
    expect(tester.binding.transientCallbackCount, greaterThan(0));

    // 减少动态效果：换成静止的 1/4 弧（给了 value 就不起 AnimationController），
    // 并且一帧都没有排下去 —— 装饰动画全部关掉，读屏与省电都受益。
    await pumpLoading(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      isNotNull,
    );
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏列表按钮打开与侧栏同一个面板弹层', (tester) async {
    final harness = PanelHarness(titles: <String>['十年']);
    addTearDown(harness.dispose);
    await pump(
      tester,
      const TransportBar(),
      width: 420,
      height: 700,
      providers: <SingleChildWidget>[
        ChangeNotifierProvider<LibraryState>.value(value: harness.library),
        ChangeNotifierProvider<PlayerState>.value(value: harness.player),
        ChangeNotifierProvider<RecentState>.value(value: harness.recent),
        // M2b T10：面板的封面 resolver 也要在位（弹层里的 Panel 会 watch）。
        ChangeNotifierProvider<CoverState>.value(value: harness.cover),
        // 表头「重新获取封面与歌词」的状态机（弹层里的 Panel 会 read）。
        ChangeNotifierProvider<MediaRefreshState>.value(
          value: harness.mediaRefresh,
        ),
        // M3 T7：面板的 glassLevel 走 ThemeState。
        ChangeNotifierProvider<ThemeState>.value(value: harness.theme),
        ChangeNotifierProvider<PanelController>(
          create: (_) => PanelController(),
        ),
      ],
    );

    await openQueue(tester);

    expect(find.byType(Panel), findsOneWidget);
    expect(find.text('十年'), findsOneWidget);
    final sheet = tester.getRect(find.byType(Panel));
    // 外框回到上一版贴底抽屉：420×700 视口里高 min(78%, 640)=546，
    // 宽满 420、下沿贴住视口 → (0,154) 420×546。
    expect(sheet, const Rect.fromLTRB(0, 154, 420, 700));
    // 弹层右上角恢复上一版的 ✕ 收起，不再用「隐藏播放列表」面板图标
    expect(find.byKey(const Key('panel-close')), findsOneWidget);
    expect(find.byKey(const Key('panel-collapse')), findsNothing);

    // 出口一：点遮罩（弹层上方）关闭
    await tester.tapAt(const Offset(10, 10));
    await settleOut(tester);
    expect(find.byType(Panel), findsNothing);
    expect(tester.takeException(), isNull);

    // 出口二：再开一次，点右上角 ✕ 关闭
    await openQueue(tester);
    expect(find.byType(Panel), findsOneWidget);
    expect(tester.getRect(find.byType(Panel)).bottom, closeTo(700, 1));
    await tester.tap(find.byKey(const Key('panel-close')));
    await settleOut(tester);
    expect(find.byType(Panel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌词页波形行高度分档：48，满宽档（≥1680）56', (tester) async {
    final harness = PanelHarness(titles: <String>['十年']);
    addTearDown(harness.dispose);
    final lyricsPage = LyricsPageController();
    addTearDown(lyricsPage.dispose);
    lyricsPage.open();

    List<SingleChildWidget> providers() => <SingleChildWidget>[
      ChangeNotifierProvider<LibraryState>.value(value: harness.library),
      ChangeNotifierProvider<PlayerState>.value(value: harness.player),
      ChangeNotifierProvider<RecentState>.value(value: harness.recent),
      ChangeNotifierProvider<CoverState>.value(value: harness.cover),
      ChangeNotifierProvider<ThemeState>.value(value: harness.theme),
      ChangeNotifierProvider<PanelController>(create: (_) => PanelController()),
      ChangeNotifierProvider<LyricsPageController>.value(value: lyricsPage),
    ];

    // 1440：`.lyrics-page__wave { height: 48px }` 基数
    await pump(
      tester,
      const TransportBar(),
      width: 1440,
      height: 900,
      providers: providers(),
    );
    expect(find.byType(WaveStrip), findsOneWidget);
    expect(tester.getSize(find.byType(WaveStrip)).height, kWaveStripHeight);

    // 1800：≥1680 抬到 56px（app.css:5098-5100）
    await pump(
      tester,
      const TransportBar(),
      width: 1800,
      height: 900,
      providers: providers(),
    );
    expect(
      tester.getSize(find.byType(WaveStrip)).height,
      kWaveStripHeightUltra,
    );
  });

  testWidgets('窄屏歌词页：那组控件下移到频谱条上方，左端与简约模式对齐', (tester) async {
    final harness = PanelHarness(titles: <String>['十年']);
    addTearDown(harness.dispose);
    final lyricsPage = LyricsPageController();
    addTearDown(lyricsPage.dispose);

    List<SingleChildWidget> providers() => <SingleChildWidget>[
      ChangeNotifierProvider<LibraryState>.value(value: harness.library),
      ChangeNotifierProvider<PlayerState>.value(value: harness.player),
      ChangeNotifierProvider<RecentState>.value(value: harness.recent),
      ChangeNotifierProvider<CoverState>.value(value: harness.cover),
      ChangeNotifierProvider<ThemeState>.value(value: harness.theme),
      ChangeNotifierProvider<PanelController>(create: (_) => PanelController()),
      ChangeNotifierProvider<LyricsPageController>.value(value: lyricsPage),
    ];

    // 简约模式：三颗按钮在进度条上方那行的左端，这一档没有波形下拉
    await pump(
      tester,
      const TransportBar(),
      width: 420,
      height: 800,
      providers: providers(),
    );
    final simpleLeft = tester.getRect(find.byType(ToolButtons)).left;
    expect(find.byType(WaveStylePicker), findsNothing);

    // 简约模式：三颗按钮右边的空白也是「点一下进沉浸模式」的热区
    // 简约模式：三颗按钮右边的空白也是「点一下进沉浸模式」的热区
    final simpleZone = tester.getRect(
      find.byKey(const Key('transport-wave-tap-to-lyrics')),
    );

    // 简约模式：`.transport { gap: 12px }` 被 `.transport__wave { margin-bottom:
    // -4px }` 抵掉 4px → 这行到进度条净剩 8px（app.css:1159-1163）。
    expect(
      tester.getRect(find.byKey(const Key('progress-slider'))).top -
          tester.getRect(find.byType(ToolButtons)).bottom,
      closeTo(8, 0.1),
      reason: '图标行与进度条之间 8px',
    );

    // 歌词页（窄屏）：同一组挪到频谱条上方单独成行 —— 左端必须与简约模式
    // 完全同一个 x（都是控制条自己的 14px 内边距起排），下拉跟到同一行右端。
    // 从这里进沉浸模式：点那一行按钮右边的空白（不点按钮本身）
    await tester.tapAt(Offset(simpleZone.right - 8, simpleZone.center.dy));
    await tester.pump();
    expect(lyricsPage.isOpen, isTrue, reason: '点工具行空白应进沉浸模式');

    final tools = tester.getRect(find.byType(ToolButtons));
    final wave = tester.getRect(find.byType(WaveStrip));
    expect(tools.left, closeTo(simpleLeft, 0.5), reason: '左边距要和简约模式那三颗一致');
    expect(tools.bottom, lessThan(wave.top), reason: '整组在频谱条上方');
    final picker = tester.getRect(find.byType(WaveStylePicker));
    expect(
      picker.center.dy,
      closeTo(tools.center.dy, 0.5),
      reason: '下拉与三颗按钮同一行',
    );
    expect(picker.right, greaterThan(tools.right), reason: '下拉贴右');

    // 频谱条底边到进度条顶边：Web 是 2px（`row-gap: 0` +
    // `.transport__wave { padding-bottom: 2px }`，app.css:1173-1188）。
    final progress = tester.getRect(find.byKey(const Key('progress-slider')));
    expect(progress.top - wave.bottom, closeTo(2, 0.1), reason: '频谱与进度条之间 2px');

    // 这一行里控件之外的空白也是热区：点三颗按钮与下拉之间的空处应切回简约模式
    final zone = tester.getRect(
      find.byKey(const Key('transport-tap-to-simple')),
    );
    await tester.tapAt(zone.center);
    await tester.pump();
    expect(lyricsPage.isOpen, isFalse, reason: '点工具行空白应切回简约模式');
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面歌词页：三颗按钮在频谱上方且与简约模式左对齐', (tester) async {
    final harness = PanelHarness(titles: <String>['十年']);
    addTearDown(harness.dispose);
    final lyricsPage = LyricsPageController();
    addTearDown(lyricsPage.dispose);

    List<SingleChildWidget> providers() => <SingleChildWidget>[
      ChangeNotifierProvider<LibraryState>.value(value: harness.library),
      ChangeNotifierProvider<PlayerState>.value(value: harness.player),
      ChangeNotifierProvider<RecentState>.value(value: harness.recent),
      ChangeNotifierProvider<CoverState>.value(value: harness.cover),
      ChangeNotifierProvider<ThemeState>.value(value: harness.theme),
      ChangeNotifierProvider<PanelController>(create: (_) => PanelController()),
      ChangeNotifierProvider<LyricsPageController>.value(value: lyricsPage),
    ];

    await pump(
      tester,
      const TransportBar(),
      width: 1440,
      height: 900,
      providers: providers(),
    );
    final simpleTools = tester.getRect(find.byType(ToolButtons));
    expect(find.byType(WaveStrip), findsNothing);

    lyricsPage.open();
    await tester.pump();

    expect(find.byType(ToolButtons), findsOneWidget);
    final tools = tester.getRect(find.byType(ToolButtons));
    final wave = tester.getRect(find.byType(WaveStrip));
    expect(tools.left, closeTo(simpleTools.left, 0.5));
    expect(tools.size, simpleTools.size);
    expect(tools.bottom, lessThan(wave.top));
    // 桌面同样把波形下拉排进工具行：与两颗按钮同一个中线、贴行右端、等高
    // （26px）—— 行高不变，频谱条与进度条的 y 位置才不受影响。
    final picker = tester.getRect(find.byType(WaveStylePicker));
    expect(
      picker.center.dy,
      closeTo(tools.center.dy, 0.5),
      reason: '下拉与 T / 水滴同一行',
    );
    expect(picker.right, greaterThan(tools.right), reason: '下拉贴行右端');
    expect(
      picker.height,
      closeTo(tools.height, 0.5),
      reason: '下拉与工具按钮等高，行高不变',
    );
    expect(
      tester.getRect(find.byKey(const Key('progress-slider'))).top - wave.bottom,
      closeTo(2, 0.1),
    );
  });
}
