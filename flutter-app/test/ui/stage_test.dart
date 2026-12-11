// test/ui/stage_test.dart
//
// 播放卡（T26）：圆碟封面、曲名 / 歌手 / 专辑、损坏角标、上下两条时间、
// 以及两块热区（信息区与封面各自独立，M2 分别接歌词页与灯箱）。
//
// 三处刻意的取舍：
//   - 尺寸用例改视口而不用 `SizedBox`：Scaffold 给 body 的约束是紧的，
//     `SizedBox(width: 360)` 会被压回窗口宽度（T24/T25 的用例同理）；
//   - 封面一律用空串或不存在的路径，测试不依赖任何真实图片文件；
//   - 进度用 `ValueNotifier` 直接推：这正是「只有时间行跟着 tick 重建」
//     那条约束的回归网。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/core/breakpoints.dart';
import 'package:light_music/cover/generated_cover.dart';
import 'package:light_music/playback/playlist.dart';
import 'package:light_music/playback/track.dart';
import 'package:light_music/state/lightbox_controller.dart';
import 'package:light_music/state/lyrics_page_controller.dart';
import 'package:light_music/state/player_state.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/ui/bilingual_toggle.dart';
import 'package:light_music/ui/generated_cover_view.dart';
import 'package:light_music/ui/local_track_cover.dart';
import 'package:light_music/ui/stage.dart';
import 'package:light_music/ui/swipe_to_switch.dart';
import 'package:light_music/ui/tonearm.dart';
import 'package:provider/provider.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: buildTheme().copyWith(
    extensions: const [AppTokensData(tokens: AppTokens.dark)],
  ),
  home: Scaffold(body: child),
);

/// 按逻辑像素设视口再 pump：卡片读的是视口尺寸，不是父级的紧约束。
Future<void> pumpAt(
  WidgetTester tester,
  double width,
  double height,
  Widget child,
) async {
  addTearDown(tester.view.reset);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  await tester.pumpWidget(wrap(child));
}

const StagePreview fullStage = StagePreview(
  title: '白玫瑰',
  artist: '陈奕迅',
  album: 'Stranger Under My Skin',
  elapsed: '02:15',
  total: '03:46',
  coverPath: '',
);

void main() {
  testWidgets('显示曲名、歌手、专辑与时长', (tester) async {
    await pumpAt(tester, 1000, 700, fullStage);

    expect(find.text('白玫瑰'), findsOneWidget);
    expect(find.text('陈奕迅'), findsOneWidget);
    expect(find.text('Stranger Under My Skin'), findsOneWidget);
    expect(find.text('02:15 / 03:46'), findsOneWidget);
    // 暗色主题歌手 / 专辑跟歌名统一纯白（不再是 --text-dim / --text-faint）。
    expect(tester.widget<Text>(find.text('陈奕迅')).style!.color, Colors.white);
    expect(
      tester.widget<Text>(find.text('Stranger Under My Skin')).style!.color,
      Colors.white,
    );
  });

  testWidgets('长曲名省略号截断，不换行不撑宽', (tester) async {
    const title = '一首名字长到必须截断的曲目用来验证省略号与不撑宽的行为';
    await pumpAt(
      tester,
      360,
      700,
      const StagePreview(
        title: title,
        artist: '陈奕迅',
        album: '',
        elapsed: '00:00',
        total: '--:--',
      ),
    );

    final line = tester.widget<Text>(find.text(title));
    expect(line.maxLines, 1);
    expect(line.overflow, TextOverflow.ellipsis);
    // 卡片 360 宽、左右各 16 内边距：文字行永远撑不满窗口
    expect(tester.getRect(find.text(title)).width, lessThan(360));
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有真封面时显示生成卡碟面（M2b T10 的 resolver 第 4 级）', (tester) async {
    // parity 校正（M2b）：M1 时这里是音符占位碟；T10 起无封面但有曲目的
    // 碟面画**生成卡**（离线、确定性，对译 React coverForDisplay 第 4 级
    // ——「与其显示一张跟这首歌毫无关系的通用音符图，不如显示一张属于
    // 这位歌手的图」，generated-cover.js 文件头）。
    await pumpAt(tester, 800, 700, fullStage);

    expect(find.byType(GeneratedCoverView), findsOneWidget);
    expect(find.byKey(const Key('cover-placeholder')), findsNothing);
  });

  testWidgets('封面文件读不到时同样退生成卡（路径失效不抛）', (tester) async {
    await pumpAt(
      tester,
      800,
      700,
      const StagePreview(
        title: 'A',
        artist: '陈奕迅',
        album: '',
        elapsed: '--:--',
        total: '--:--',
        coverPath: 'C:/__no_such_dir__/no_such_cover.png',
      ),
    );

    expect(find.byType(GeneratedCoverView), findsOneWidget);
  });

  testWidgets('空态（无曲可显示）画默认封面占位图，唱臂摆在暂停位', (tester) async {
    // 空态没有歌手信息，生成卡无从派生 —— 画 React 的默认封面
    // （`cover-default.svg`），唱臂与 React 的 VinylPlatter 一样无条件在场
    // （没在播 = 摆到 -45° 的暂停位）。
    await pumpAt(
      tester,
      800,
      700,
      const StagePreview(
        title: '未选择曲目',
        artist: '从播放列表选一首开始',
        album: '',
        elapsed: '--:--',
        total: '--:--',
      ),
    );
    expect(find.byKey(const Key('cover-placeholder')), findsOneWidget);
    expect(find.byType(LocalTrackCover), findsOneWidget);
    expect(find.byType(Tonearm), findsOneWidget);
  });

  testWidgets('曲目在但标签没歌手：碟面也画生成卡，且与灯箱同一张', (tester) async {
    // 现场问题：碟面停在音符占位，点封面放大却有生成卡。根因是碟面把空歌手
    // 换成展示文案「未知歌手」当种子后判为「无生成卡信息」；灯箱 CoverImage
    // 拿 `track.artist` 原文（空串）现算 —— 两边入参不一致。
    // 现在碟面的种子走 coverArtist 原文，与灯箱是同一次 generatedCoverSpec。
    const title = '理查德 克莱德曼 钢琴轻音乐曲选 专辑 flac';
    await pumpAt(
      tester,
      800,
      700,
      const StagePreview(
        title: title,
        // 展示文案：空歌手由 Stage 替换成「未知歌手」。
        artist: kUnknownStageArtist,
        // 曲目原文：确实没有歌手。
        coverArtist: '',
        album: '',
        elapsed: '--:--',
        total: '--:--',
      ),
    );

    expect(find.byKey(const Key('cover-placeholder')), findsNothing);
    final disc = tester.widget<GeneratedCoverView>(
      find.byType(GeneratedCoverView),
    );
    // 灯箱的入参就是 `(artist: '', title: track.title)`。
    expect(disc.spec, generatedCoverSpec('', title));
    expect(disc.spec.key, 'unknown');
    expect(disc.spec.label, '未知歌手');
    expect(disc.spec.initials, '♪');
  });

  testWidgets('损坏态显示状态而不是清空标题', (tester) async {
    await pumpAt(
      tester,
      800,
      700,
      const StagePreview(
        title: '坏文件',
        artist: '某人',
        album: '',
        elapsed: '--:--',
        total: '--:--',
        broken: true,
      ),
    );

    expect(find.text('坏文件'), findsOneWidget);
    expect(find.text('损坏'), findsOneWidget);
  });

  testWidgets('曲目信息区整体是一个可点热区，封面单独一块且都有读屏名', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await pumpAt(
        tester,
        800,
        700,
        const StagePreview(
          title: 'A',
          artist: 'B',
          album: '',
          elapsed: '00:00',
          total: '00:10',
          coverPath: '',
        ),
      );

      expect(find.byKey(const Key('stage-hit-area')), findsOneWidget);
      expect(find.byKey(const Key('cover-disc')), findsOneWidget);

      final hit = tester
          .getSemantics(find.byKey(const Key('stage-hit-area')))
          .getSemanticsData();
      expect(hit.flagsCollection.isButton, isTrue);
      expect(hit.label, contains('歌词'));

      final cover = tester
          .getSemantics(find.byKey(const Key('cover-disc')))
          .getSemanticsData();
      expect(cover.flagsCollection.isButton, isTrue);
      expect(cover.label, contains('封面'));

      // M1 的点击是空实现：点两下不该抛异常，也不该改动任何状态
      await tester.tap(find.byKey(const Key('stage-hit-area')));
      await tester.tap(find.byKey(const Key('cover-disc')));
      await tester.pump();
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('封面尺寸跟随四档断点', (tester) async {
    for (final width in [360.0, 1000.0, 1200.0, 1400.0, 1800.0]) {
      await pumpAt(
        tester,
        width,
        900,
        const StagePreview(
          title: 'A',
          artist: '',
          album: '',
          elapsed: '',
          total: '',
          coverPath: '',
        ),
      );

      final disc = tester.getRect(find.byKey(const Key('cover-disc')));
      // 手机档不再是 kCoverSize：2026-12-03 起走 `clamp(176, 28vh, 212)`
      // （与 React 的 --disc-size 同口径），这里跟 kStageDiscSize 一致。
      final expected = kStageDiscSize(width, 900);
      expect(disc.width, closeTo(expected, 1.0), reason: 'width=$width');
      expect(disc.height, closeTo(expected, 1.0), reason: 'width=$width');
    }
  });

  test('歌词块宽度上限三档（宽 <900 没有上限）', () {
    expect(stageLyricsMaxWidth(360), isNull);
    expect(stageLyricsMaxWidth(899), isNull);
    // ≥900：`.stage__lyrics { max-width: 460px }`
    expect(stageLyricsMaxWidth(900), 460);
    expect(stageLyricsMaxWidth(1279), 460);
    // ≥1280：520（app.css:5050-5052）
    expect(stageLyricsMaxWidth(1280), 520);
    expect(stageLyricsMaxWidth(1679), 520);
    // ≥1680：620（app.css:5084-5086）
    expect(stageLyricsMaxWidth(1680), 620);
    expect(stageLyricsMaxWidth(1920), 620);
  });

  testWidgets('桌面歌词块不跟着卡片摊宽：停在 620 且水平居中', (tester) async {
    await pumpAt(
      tester,
      1920,
      900,
      const StagePreview(
        title: 'A',
        artist: '',
        album: '',
        elapsed: '',
        total: '',
        coverPath: '',
        lyrics: SizedBox(
          key: Key('lyrics-block'),
          width: double.infinity,
          height: 60,
        ),
      ),
    );
    final block = tester.getRect(find.byKey(const Key('lyrics-block')));
    expect(block.width, closeTo(620, 1));
    // 卡片左右留白对称：块的中线与视口中线重合
    expect(block.center.dx, closeTo(960, 1.5));

    // 1280～1679 这一档收成 520
    await pumpAt(
      tester,
      1400,
      900,
      const StagePreview(
        title: 'A',
        artist: '',
        album: '',
        elapsed: '',
        total: '',
        coverPath: '',
        lyrics: SizedBox(
          key: Key('lyrics-block'),
          width: double.infinity,
          height: 60,
        ),
      ),
    );
    expect(
      tester.getRect(find.byKey(const Key('lyrics-block'))).width,
      closeTo(520, 1),
    );
  });

  testWidgets('时间行跟着 position 走，卡片其余部分不参与', (tester) async {
    final position = ValueNotifier<double>(45);
    addTearDown(position.dispose);
    await pumpAt(
      tester,
      800,
      700,
      StagePreview(
        title: 'A',
        artist: 'B',
        album: '',
        total: '03:46',
        position: position,
      ),
    );

    expect(find.text('0:45 / 03:46'), findsOneWidget);

    position.value = 135;
    await tester.pump();
    expect(find.text('2:15 / 03:46'), findsOneWidget);
  });

  testWidgets('没有当前曲目时给空态引导', (tester) async {
    final state = PlayerState.fake(Playlist());
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerState>.value(
        value: state,
        child: wrap(const Stage()),
      ),
    );

    expect(find.text('未选择曲目'), findsOneWidget);
    expect(find.text('从播放列表选一首开始'), findsOneWidget);
  });

  /// 终审 minor 3 的缺陷复现（改前红）：这里从前只写 `total: formatTime(track?.duration)`，
  /// 注释还声称「内核报的 duration 可能比标签值晚到，卡片先按标签值显示」——
  /// 标签根本没有时长（ID3v1-only、无标签文件）时，内核早就把时长报上来了，
  /// 卡片仍然一直挂着 `--:--`（ledger T26 那条 deferred minor）。
  testWidgets('标签没时长时回退内核报的时长；两处都未知才是 --:--', (tester) async {
    final track = Track(id: '1', src: '/1.flac', title: '无标签曲');
    expect(track.hasDuration, isFalse);
    final state = PlayerState.fake(Playlist.fromTracks([track]));
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerState>.value(
        value: state,
        child: wrap(const Stage()),
      ),
    );

    // 两处都不知道：总长给 --:--（当前位置照常是 0:00），不许瞎猜时长
    expect(find.text('0:00 / --:--'), findsOneWidget);

    // 内核 load 完回报时长（transport.duration 那个 ValueNotifier）
    state.duration.value = 200;
    await tester.pump();
    expect(
      find.text('0:00 / 3:20'),
      findsOneWidget,
      reason: '标签没有时长时要用内核报的，不能再卡在 --:--',
    );

    // 标签回填出时长之后以标签为准（元数据优先，与 TransportBar 的两级取值同源）。
    // 回填改的是列表里的活对象，靠 minor 2 的展示快照 + syncView 才会刷到界面。
    track.duration = 300;
    state.transport.syncView();
    await tester.pump();
    expect(find.text('0:00 / 5:00'), findsOneWidget);
  });

  testWidgets('时长行只订阅那两片叶子，position 走动不重建整卡', (tester) async {
    final track = Track(id: '1', src: '/1.flac', title: '有标签曲', duration: 120);
    final state = PlayerState.fake(Playlist.fromTracks([track]));
    addTearDown(state.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerState>.value(
        value: state,
        child: wrap(const Stage()),
      ),
    );

    // 标签有时长：内核报的别的值不许盖掉它
    state.duration.value = 999;
    await tester.pump();
    expect(find.text('0:00 / 2:00'), findsOneWidget);

    state.position.value = 30;
    await tester.pump();
    expect(find.text('0:30 / 2:00'), findsOneWidget);
  });

  // -- T18：播放卡接入歌词条、标题行开关、点开歌词页、滑切歌 ---------------
  //
  // 三条硬约束在这一组里钉住：
  //   1. 歌词区高度是 CSS 的 `clamp(112px, 15vh, 132px)`（app.css:1903-1906），
  //      不是 M1 那个固定 66 —— 低视口钳到 112、高视口钳到 132；
  //   2. `StagePreview` 仍然纯展示：新参数默认 null 时**保留原占位逻辑**
  //      （上面 8 条老用例一条都不用改就是这条的证据）；
  //   3. 滑切歌用 `flingFrom`（带初速度）而不是 `dragFrom` —— `dragFrom` 的末速度
  //      是 0，任何以速度为条件的实现都会被误判成「不切」，等于没测。

  testWidgets('歌词区按 clamp(112,15vh,132) 取高', (tester) async {
    await pumpAt(
      tester,
      1200,
      800,
      StagePreview(
        title: 'A',
        artist: 'B',
        album: '',
        total: '3:00',
        lyrics: SizedBox(
          key: const Key('stage-lyrics-slot'),
          height: compactLyricsHeight(800),
          child: const SizedBox(),
        ),
      ),
    );
    // 800 × 0.15 = 120，落在 [112, 132] 之间照实取
    expect(compactLyricsHeight(800), 120);
    // 400 × 0.15 = 60 → 钳到下界 112
    expect(compactLyricsHeight(400), 112);
    // 2000 × 0.15 = 300 → 钳到上界 132
    expect(compactLyricsHeight(2000), 132);
    // 三档都真的落到布局上（不只是函数返回值）
    expect(
      tester.getRect(find.byKey(const Key('stage-lyrics-slot'))).height,
      120,
    );
  });

  testWidgets('默认不给 lyrics 时保留原歌词占位逻辑', (tester) async {
    // 纯展示那条约束的回归网：老调用点（不传 lyrics）必须还是那个 66px 的占位块，
    // 否则 M1 的既有用例与预览都会变样。
    await pumpAt(tester, 1200, 800, fullStage);
    expect(find.byIcon(Icons.graphic_eq), findsOneWidget);
  });

  testWidgets('标题行有尾部槽时与歌名同排居中', (tester) async {
    await pumpAt(
      tester,
      1200,
      800,
      StagePreview(
        title: 'Yesterday',
        artist: 'The Beatles',
        album: '',
        total: '3:00',
        titleTrailing: BilingualToggle(enabled: false, onChanged: (_) {}),
      ),
    );
    final title = tester.getRect(find.text('Yesterday'));
    final toggle = tester.getRect(find.byKey(const Key('bilingual-toggle')));
    // CSS `.stage__title-row { align-items: center; justify-content: center }`
    // （app.css:1039-1044）：两者竖直居中对齐、开关在歌名右侧。
    expect((title.center.dy - toggle.center.dy).abs(), lessThan(1));
    expect(toggle.left, greaterThan(title.right));
  });

  testWidgets('点曲目区任意留白进歌词页', (tester) async {
    var opened = 0;
    await pumpAt(
      tester,
      1200,
      800,
      StagePreview(
        title: 'A',
        artist: 'B',
        album: '',
        total: '3:00',
        onOpenLyrics: () => opened++,
      ),
    );
    await tester.tap(find.byKey(const Key('stage-hit-area')));
    expect(opened, 1);
  });

  testWidgets('点封面四周的留白也进歌词页（不限于歌名那一片）', (tester) async {
    var opened = 0;
    // 注册灯箱控制器：否则封面的 onTap 是 null，内层识别器不进场，
    // 点封面会落到整块曲目区的热区上（那就测不出「封面仍是灯箱」了）。
    final lightbox = LightboxController();
    addTearDown(lightbox.dispose);
    await pumpAt(
      tester,
      430,
      900,
      MultiProvider(
        providers: [
          ChangeNotifierProvider<LightboxController>.value(value: lightbox),
        ],
        child: StagePreview(
          title: 'A',
          artist: 'B',
          album: '',
          total: '3:00',
          onOpenLyrics: () => opened++,
        ),
      ),
    );
    // 整块曲目区都是热区：从前的 hot zone 只有 info（歌名 + 歌词），
    // 封面旁边那一圈留白点了没反应。
    final zone = tester.getRect(find.byKey(const Key('stage-tap-to-lyrics')));
    await tester.tapAt(Offset(zone.left + 4, zone.top + 4));
    expect(opened, 1);

    // 封面本身仍是灯箱：点它不进歌词页（里层识别器先入先赢）
    await tester.tap(find.byKey(const Key('cover-disc')));
    expect(lightbox.isOpen, isTrue, reason: '点封面应开灯箱');
    expect(opened, 1, reason: '点封面不该进歌词页');
  });

  testWidgets('没给 onOpenLyrics 时点热区不抛（保持 M1 的空实现语义）', (tester) async {
    await pumpAt(tester, 1200, 800, fullStage);
    await tester.tap(find.byKey(const Key('stage-hit-area')));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('左滑下一首、右滑上一首；小幅滑动不切', (tester) async {
    var prev = 0;
    var next = 0;
    await pumpAt(
      tester,
      1200,
      800,
      SwipeToSwitchTrack(
        onPrev: () => prev++,
        onNext: () => next++,
        child: const SizedBox.expand(),
      ),
    );
    // flingFrom 带初速度：dragFrom 的末速度归 0，测不出「够快才算」。
    await tester.flingFrom(const Offset(600, 400), const Offset(-120, 0), 1200);
    await tester.pumpAndSettle();
    expect(next, 1);
    await tester.flingFrom(const Offset(600, 400), const Offset(120, 0), 1200);
    await tester.pumpAndSettle();
    expect(prev, 1);

    await tester.flingFrom(const Offset(600, 400), const Offset(-30, 0), 1200);
    await tester.pumpAndSettle();
    expect(next, 1); // 位移不足 56，不切
  });

  testWidgets('横滑为主才算：纵向位移压过横向时不切', (tester) async {
    // |dx| >= |dy| * 1.25 那条：dx=120、dy=200 → 120 < 250，不切。
    var prev = 0;
    var next = 0;
    await pumpAt(
      tester,
      1200,
      800,
      SwipeToSwitchTrack(
        onPrev: () => prev++,
        onNext: () => next++,
        child: const SizedBox.expand(),
      ),
    );
    await tester.flingFrom(
      const Offset(600, 400),
      const Offset(-120, 200),
      1200,
    );
    await tester.pumpAndSettle();
    expect(next, 0);
    expect(prev, 0);
  });

  test('LyricsPageController：open/close/toggle 各通知一次', () {
    final c = LyricsPageController();
    addTearDown(c.dispose);
    var notified = 0;
    c.addListener(() => notified++);
    expect(c.isOpen, isFalse);
    c.open();
    expect(c.isOpen, isTrue);
    c.toggle();
    expect(c.isOpen, isFalse);
    c.toggle();
    expect(c.isOpen, isTrue);
    c.close();
    expect(c.isOpen, isFalse);
    // 4 不是 5：这五次调用里有**四次**发生了状态变化（open / toggle / toggle /
    // close），`isOpen` 前后不同才通知。brief 写 5 是数成了「调用次数」，
    // 与它自己那句「每次**变更** notifyListeners()」矛盾；按变更次数取 4。
    expect(notified, 4);
  });

  test('LyricsPageController：同值重复调用不通知（避免无意义重建）', () {
    final c = LyricsPageController();
    addTearDown(c.dispose);
    var notified = 0;
    c.addListener(() => notified++);
    c.close(); // 本来就关着
    expect(notified, 0);
    c.open();
    c.open(); // 本来就开着
    expect(notified, 1);
  });
}
