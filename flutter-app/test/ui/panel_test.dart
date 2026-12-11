// test/ui/panel_test.dart
//
// 播放列表面板（T28）：两个 tab、200ms 防抖搜索、统计行、空态、常驻提示。
// 装配壳见 `panel_harness.dart`：真状态层 + 内存 prefs + 临时目录仓储，
// 播放列表与最近条目都是构造出来的假数据（不碰文件与音频 IO）。
//
// 两条测试规则：
//   - 语义 handle 必须在用例体内 dispose：`addTearDown` 跑在框架收尾校验之后，
//     会被判成泄漏（同 header_test）；
//   - 音柱 ticker 在「当前行 + 播放中」时按 60fps 跑，这类用例一律
//     `pump(Duration)`，绝不 `pumpAndSettle`（永远 settle 不了）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/playback/track.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/theme/kids_clear_scope.dart';
import 'package:light_music/theme/kids_ink.dart';
import 'package:light_music/theme/theme_state.dart';
import 'package:light_music/ui/fused_card.dart';
import 'package:light_music/ui/panel.dart';
import 'package:light_music/ui/track_row.dart';

import 'panel_harness.dart';

/// 搜索框 finder。Flutter 3.47 的 `CommonFinders` 没有 `find.byPlaceholder`
/// （brief 里的写法抄自 React 版测试），这里按 key 取同一个 TextField；
/// 「placeholder 文案逐字」由 `find.text('搜索歌名')` 断言（面板用自绘 hint，
/// 视觉上仍是 `搜索歌名`）。
Finder searchField() => find.byKey(const Key('panel-search'));

/// 搜索框的放大镜：自绘的 15×15 CustomPaint，painter 是私有类，只能按类型名认。
Finder searchGlyph() => find.byWidgetPredicate(
  (w) =>
      w is CustomPaint && '${w.painter.runtimeType}' == '_SearchGlyphPainter',
);

/// 搜索框那颗 36 高的胶囊 Container（TextField 最近的 Container 祖先）。
Finder searchBox() =>
    find.ancestor(of: searchField(), matching: find.byType(Container)).first;

/// 最近列表里的标题。`find.text` 也会命中输入框的 `EditableText`，关键词
/// 恰好等于某个歌名时（`十年`）两种文本同时在树上，断言只取列表里的那份。
Finder recentListText(String title) => find.descendant(
  of: find.byKey(const Key('recent-list')),
  matching: find.text(title),
);

void main() {
  Future<void> pump(WidgetTester tester, PanelHarness harness) =>
      tester.pumpWidget(
        MaterialApp(
          theme: buildTheme().copyWith(
            extensions: const [AppTokensData(tokens: AppTokens.dark)],
          ),
          home: Scaffold(
            body: SizedBox(width: 420, height: 700, child: harness.build()),
          ),
        ),
      );

  testWidgets('默认在播放列表 tab，显示统计行', (tester) async {
    final harness = PanelHarness(titles: ['十年', '白玫瑰']);
    addTearDown(harness.dispose);
    await pump(tester, harness);
    expect(find.text('播放列表'), findsOneWidget);
    expect(find.text('最近'), findsOneWidget);
    expect(find.text('2 首 · 总时长 7:32'), findsOneWidget);
    expect(find.text('十年'), findsOneWidget);
  });

  testWidgets('搜索框 placeholder 与 aria 文案逐字', (tester) async {
    final handle = tester.ensureSemantics();
    final harness = PanelHarness(titles: ['十年']);
    addTearDown(harness.dispose);
    await pump(tester, harness);
    expect(find.text('搜索歌名'), findsOneWidget); // 占位文案逐字
    expect(searchField(), findsOneWidget);
    expect(find.bySemanticsLabel('搜索歌名'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('占位文字和放大镜落在同一条中线上', (tester) async {
    final harness = PanelHarness(titles: ['十年']);
    addTearDown(harness.dispose);
    await pump(tester, harness);

    final icon = tester.getRect(searchGlyph());
    final hint = tester.getRect(find.text('搜索歌名'));
    final box = tester.getRect(searchBox());

    expect(box.height, 36);
    // 2026-12-03 用户截图：InputDecorator 的 hint 槽把占位压到图标下方 4.5px。
    // 现在占位和输入共用同一个行盒，三者中线必须对齐。
    expect(hint.center.dy, closeTo(icon.center.dy, 1), reason: '占位与放大镜同中线');
    expect(hint.center.dy, closeTo(box.center.dy, 1), reason: '占位在搜索框中线');
    expect(hint.height, closeTo(icon.height, 2), reason: '行盒高度接近 15 的图标');
  });

  testWidgets('中国风搜索框铺 --surface（纸白），经典仍铺 --tint-1', (tester) async {
    final harness = PanelHarness(titles: ['十年']);
    addTearDown(harness.dispose);

    // harness 内部已经把 [harness.theme] 挂成 Provider，直接改它的皮肤即可。
    Future<Color?> fillOf(AppTokens tokens, AppSkin skin) async {
      harness.theme.setSkin(skin);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme().copyWith(
            extensions: [AppTokensData(tokens: tokens)],
          ),
          home: Scaffold(
            body: SizedBox(width: 420, height: 700, child: harness.build()),
          ),
        ),
      );
      // MaterialApp 换 theme 走 200ms 的 AnimatedTheme，一帧内读到的还是旧 token。
      await tester.pump(const Duration(milliseconds: 300));
      final container = tester.widget<Container>(searchBox());
      return (container.decoration as BoxDecoration?)?.color;
    }

    expect(
      await fillOf(AppTokens.sangmoLight, AppSkin.sangmo),
      AppTokens.sangmoLight.surface,
      reason: 'skin-sangmo.css:643 把底色改成 --surface',
    );
    expect(
      await fillOf(AppTokens.dark, AppSkin.classic),
      AppTokens.dark.tint1,
      reason: '经典皮肤保持 --tint-1',
    );
  });

  testWidgets('输入后 200ms 才生效，期间列表不跳', (tester) async {
    final harness = PanelHarness(titles: ['十年', '白玫瑰']);
    addTearDown(harness.dispose);
    await pump(tester, harness);
    await tester.enterText(searchField(), '十年');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('白玫瑰'), findsOneWidget); // 未生效
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('白玫瑰'), findsNothing); // 已生效
    expect(find.text('找到 1 首 · 共 2 首'), findsOneWidget);
  });

  testWidgets('清空关键词后恢复完整列表且不闪', (tester) async {
    final harness = PanelHarness(titles: ['十年', '白玫瑰']);
    addTearDown(harness.dispose);
    await pump(tester, harness);
    await tester.enterText(searchField(), 'zzz');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('没有找到《zzz》'), findsOneWidget);
    await tester.enterText(searchField(), '');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('十年'), findsOneWidget);
  });

  testWidgets('空列表空态居中且无装饰框', (tester) async {
    final harness = PanelHarness();
    addTearDown(harness.dispose);
    await pump(tester, harness);
    expect(find.text('播放列表是空的'), findsOneWidget);
    expect(find.text('点击「添加音乐」，或把音频文件拖到页面上'), findsOneWidget);
    expect(find.byKey(const Key('empty-dashed-border')), findsNothing);
    final rect = tester.getRect(find.text('播放列表是空的'));
    expect(rect.center.dy, greaterThan(200)); // 在内容区中部，不贴顶
  });

  testWidgets('最近 tab 顶部说明与清空按钮', (tester) async {
    final harness = PanelHarness(recentCount: 2);
    addTearDown(harness.dispose);
    await pump(tester, harness);
    await tester.tap(find.text('最近'));
    await tester.pumpAndSettle();
    expect(find.text('按播放时间排序，最多保留 50 首'), findsOneWidget);
    expect(find.text('清空历史'), findsOneWidget);
  });

  testWidgets('最近为空时清空按钮禁用', (tester) async {
    final harness = PanelHarness();
    addTearDown(harness.dispose);
    await pump(tester, harness);
    await tester.tap(find.text('最近'));
    await tester.pumpAndSettle();
    expect(find.text('还没有播放记录'), findsOneWidget);
    final button = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '清空历史'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('常驻错误横幅优先于列表内容', (tester) async {
    final harness = PanelHarness(titles: ['十年'], notice: '音频解码失败，文件可能已损坏');
    addTearDown(harness.dispose);
    await pump(tester, harness);
    expect(find.text('音频解码失败，文件可能已损坏'), findsOneWidget);
    expect(find.text('继续播放'), findsOneWidget);
    // 提示条在列表之上：两行垂直位置上下有序
    final notice = tester.getRect(find.text('音频解码失败，文件可能已损坏'));
    final row = tester.getRect(find.text('十年'));
    expect(notice.bottom, lessThanOrEqualTo(row.top));
  });

  // 终审 I5 / ledger T28 那条 deferred minor：这颗按钮从前只是画出来，
  // 没有任何断言证明它接到 `userGesture()`。
  testWidgets('「继续播放」按下去就是一次 userGesture 重试', (tester) async {
    final harness = PanelHarness(titles: ['十年'], notice: '音频解码失败，文件可能已损坏');
    addTearDown(harness.dispose);
    await pump(tester, harness);

    expect(harness.gestureCalls, 0);
    await tester.tap(find.text('继续播放'));
    await tester.pump();
    expect(harness.gestureCalls, 1);

    await tester.tap(find.text('继续播放'));
    await tester.pump();
    expect(harness.gestureCalls, 2, reason: '每次点击各算一次手势');
  });

  testWidgets('熔断提示单独一条文案，带说明', (tester) async {
    final harness = PanelHarness(titles: ['十年'], circuitOpen: true);
    addTearDown(harness.dispose);
    await pump(tester, harness);
    expect(find.textContaining('已停止自动切歌'), findsOneWidget);
    // 熔断时不提供「继续播放」：自动跳已经停手，点了也没有可重试的目标
    expect(find.text('继续播放'), findsNothing);
  });

  testWidgets('过滤时列表高度不塌（固定行不参与收缩）', (tester) async {
    final harness = PanelHarness(titles: ['十年', '白玫瑰'], tall: true);
    addTearDown(harness.dispose);
    await pump(tester, harness);
    final headerBefore = tester.getRect(find.byKey(const Key('panel-header')));
    await tester.enterText(searchField(), '十年');
    await tester.pump(const Duration(milliseconds: 300));
    final headerAfter = tester.getRect(find.byKey(const Key('panel-header')));
    expect(headerAfter.top, headerBefore.top);
    expect(headerAfter.height, headerBefore.height);
  });

  testWidgets('表头「重新获取」：空列表禁用，有歌时交给状态机', (tester) async {
    final empty = PanelHarness();
    addTearDown(empty.dispose);
    await pump(tester, empty);
    expect(find.byKey(const Key('panel-refresh')), findsOneWidget);
    await tester.tap(find.byKey(const Key('panel-refresh')));
    await tester.pump();
    expect(empty.toasts.items, isEmpty, reason: '空列表按钮禁用，不弹提示');

    final harness = PanelHarness(titles: ['十年']);
    addTearDown(harness.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: const [AppTokensData(tokens: AppTokens.dark)],
        ),
        home: Scaffold(
          body: SizedBox(width: 420, height: 700, child: harness.build()),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('panel-refresh')));
    await tester.pump();
    // 装配壳的替身是离线的：命中真实状态机的离线短路，只提示、不发请求。
    expect(harness.toasts.items.single.kind.name, 'error');
    harness.toasts.drainForTest();
  });

  testWidgets('320 宽表头不溢出：tab + 重新获取 + 收起都放得下', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    final harness = PanelHarness(titles: ['十年', '白玫瑰']);
    addTearDown(harness.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: const [AppTokensData(tokens: AppTokens.dark)],
        ),
        home: Scaffold(body: harness.build(onCollapse: () {})),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('panel-refresh')), findsOneWidget);
    expect(find.byKey(const Key('panel-collapse')), findsOneWidget);
    expect(find.byKey(const Key('panel-tabs')), findsOneWidget);
  });

  testWidgets('点击已失效的最近记录只提示，不播放', (tester) async {
    final harness = PanelHarness(titles: ['十年'], recentCount: 1);
    addTearDown(harness.dispose);
    await pump(tester, harness);
    await tester.tap(find.text('最近'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('旧歌0'));
    await tester.pump();
    expect(harness.toasts.items.single.message, '这首歌已经不在播放列表里了');
    expect(harness.player.playing, isFalse);
    // 定时器不能留到用例结束（框架会判 pending timer）
    harness.toasts.drainForTest();
  });

  testWidgets('最近 tab 跟随同一关键词过滤，清空后恢复', (tester) async {
    final harness = PanelHarness(titles: ['十年', '白玫瑰']);
    addTearDown(harness.dispose);
    // 装配壳的最近条目固定叫「旧歌N」，这里自己记两条，其中一条命中关键词
    harness.recent.store
      ..record(
        Track(
          id: 'r0',
          src: '/r0.flac',
          title: '十年',
          artist: '旧人',
          duration: 180,
        ),
        at: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      )
      ..record(
        Track(
          id: 'r1',
          src: '/r1.flac',
          title: '白玫瑰',
          artist: '旧人',
          duration: 180,
        ),
        at: DateTime.fromMillisecondsSinceEpoch(1699999940000),
      );
    // record 自己不通知：借校正失效标记的那一次把首帧建起来
    await harness.recent.refresh(const <String>{});
    await pump(tester, harness);
    await tester.tap(find.text('最近'));
    // 最近行可能落在「当前 + 播放中」，一律定时 pump，不 pumpAndSettle
    await tester.pump(const Duration(milliseconds: 250));
    expect(recentListText('十年'), findsOneWidget);
    expect(recentListText('白玫瑰'), findsOneWidget);

    await tester.enterText(searchField(), '十年');
    await tester.pump(const Duration(milliseconds: 250));
    expect(recentListText('十年'), findsOneWidget); // 命中的那行还在
    expect(recentListText('白玫瑰'), findsNothing); // 没命中的被滤掉
    expect(find.text('找到 1 首 · 共 2 首'), findsOneWidget);

    await tester.enterText(searchField(), '');
    await tester.pump(const Duration(milliseconds: 250));
    expect(recentListText('十年'), findsOneWidget);
    expect(recentListText('白玫瑰'), findsOneWidget);
    expect(find.text('2 首 · 总时长 7:32'), findsOneWidget);

    // 第四种空态：有记录但关键词全没命中（文案与播放列表的搜索空态相同）
    await tester.enterText(searchField(), 'zzz');
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('没有找到《zzz》'), findsOneWidget);
    expect(find.text('换个关键词试试'), findsOneWidget);
    // 「清空历史」读未过滤的条目：历史还在，按钮不该跟着关键词变灰
    final clear = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '清空历史'),
    );
    expect(clear.onPressed, isNotNull);
  });

  // ---- 打开播放列表时把当前行滚到中间（原版 src/App.tsx:671-689） ----

  List<String> manyTitles(int count) => [for (var i = 0; i < count; i++) '歌$i'];

  testWidgets('打开播放列表时当前行落在列表垂直中间', (tester) async {
    final harness = PanelHarness(titles: manyTitles(30));
    addTearDown(harness.dispose);
    harness.playlist.setCurrentById('15');
    await pump(tester, harness);
    // 定位发生在挂载后的首帧回调里：再走一帧让 jumpTo 生效
    await tester.pump();

    final list = tester.getRect(find.byKey(const Key('playlist-list')));
    final row = tester.getRect(find.byKey(const ValueKey('15')));
    expect(
      (row.center.dy - list.center.dy).abs(),
      lessThan(2),
      reason: '当前行应停在列表视口的正中，而不是从第 1 首开始列',
    );
    // 顶部那几首确实被滚出去了（否则「居中」只是一句空话）
    expect(find.byKey(const ValueKey('0')), findsNothing);
  });

  testWidgets('当前曲目变化时列表不跟着拽走（只在打开 / 切 tab 时定位）', (tester) async {
    final harness = PanelHarness(titles: manyTitles(30));
    addTearDown(harness.dispose);
    harness.playlist.setCurrentById('15');
    await pump(tester, harness);
    await tester.pump();
    final before = tester.getRect(find.byKey(const ValueKey('15')));

    // 播放中自动切到别的首：用户正在翻看的列表不该被拽走
    harness.playlist.setCurrentById('0');
    await tester.pump();
    harness.playlist.setCurrentById('28');
    await tester.pump();

    expect(find.byKey(const ValueKey('15')), findsOneWidget);
    expect(tester.getRect(find.byKey(const ValueKey('15'))).top, before.top);
  });

  testWidgets('切回「播放列表」标签时重新定位当前行', (tester) async {
    final harness = PanelHarness(titles: manyTitles(30));
    addTearDown(harness.dispose);
    harness.playlist.setCurrentById('15');
    await pump(tester, harness);
    await tester.pump();

    await tester.tap(find.byKey(const Key('panel-tab-recent')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('playlist-list')), findsNothing);
    await tester.tap(find.byKey(const Key('panel-tab-playlist')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('playlist-list')), findsOneWidget);
    // 定位在挂载后的首帧回调里生效，jumpTo 的布局落下一帧（同首屏用例）
    await tester.pump();

    final list = tester.getRect(find.byKey(const Key('playlist-list')));
    final row = tester.getRect(find.byKey(const ValueKey('15')));
    expect((row.center.dy - list.center.dy).abs(), lessThan(2));
  });

  testWidgets('当前那首被搜索滤掉时不乱滚', (tester) async {
    final harness = PanelHarness(titles: manyTitles(30));
    addTearDown(harness.dispose);
    harness.playlist.setCurrentById('15');
    await pump(tester, harness);
    await tester.pump();

    await tester.enterText(searchField(), '歌3');
    await tester.pump(const Duration(milliseconds: 300));
    // 只剩「歌3 / 歌30…歌39」，当前那首（歌15）被滤掉：目标行没了也不能
    // 抛异常、不能把列表滚到奇怪的位置
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('playlist-list')), findsOneWidget);
    expect(tester.getRect(find.byKey(const ValueKey('3'))).top, lessThan(700));
  });

  testWidgets('插画浅色桌面左栏：文字、线条与竖线全部转白', (tester) async {
    final harness = PanelHarness(titles: ['十年']);
    addTearDown(harness.dispose);
    // 桌面融合卡 + 插画浅色：左栏的纸面已经撤掉（见 shell.dart），面板
    // 走 `_whitePanelTokens`；这里把两个作用域的标记都摆上，断言真转白。
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: [AppTokensData(tokens: AppTokens.kidsLight)],
        ),
        home: KidsClearScope(
          enabled: true,
          child: FusedCardScope(
            child: Scaffold(
              body: SizedBox(
                width: 420,
                height: 700,
                child: Row(
                  children: [
                    Expanded(child: harness.build()),
                    const FusedDivider(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final title = tester.widget<Text>(
      find.descendant(of: find.byType(TrackRow), matching: find.text('十年')),
    );
    expect(title.style?.color, KidsInk.text);
    final divider = tester.widget<ColoredBox>(
      find.byKey(const Key('fused-divider-line')),
    );
    expect(divider.color, const Color(0x42FFFFFF));
  });

  testWidgets('插画浅色纸卡：搜索占位、定位当前与深墨标题就位', (tester) async {
    final harness = PanelHarness(titles: ['十年', '白玫瑰']);
    addTearDown(harness.dispose);
    final locate = PanelLocateController();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: [AppTokensData(tokens: AppTokens.kidsLight)],
        ),
        home: FusedCardScope(
          child: Scaffold(
            body: SizedBox(
              width: 362,
              height: 700,
              child: harness.build(
                child: Panel(
                  kidsCardPanel: true,
                  locateController: locate,
                  flush: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('搜索歌名、歌手...'), findsOneWidget);
    expect(find.byKey(const Key('panel-locate')), findsOneWidget);
    final title = tester.widget<Text>(
      find.descendant(
        of: find.byType(TrackRow).at(1),
        matching: find.text('白玫瑰'),
      ),
    );
    expect(title.style?.color, const Color(0xFF16324F));
    // 纸卡行尾删除叉仍在树上（热区可点），但默认透明、只在悬停时显形。
    final remove = tester.widget<AnimatedOpacity>(
      find
          .ancestor(
            of: find.byKey(const Key('track-remove')),
            matching: find.byType(AnimatedOpacity),
          )
          .first,
    );
    expect(remove.opacity, 0);
  });

  testWidgets('插画暗色浮动卡：月光黄页签、38 搜索、58 行与定位当前', (tester) async {
    final harness = PanelHarness(titles: ['十年', '白玫瑰']);
    addTearDown(harness.dispose);
    final locate = PanelLocateController();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: [AppTokensData(tokens: AppTokens.kidsDark)],
        ),
        home: FusedCardScope(
          child: Scaffold(
            body: SizedBox(
              width: 362,
              height: 700,
              child: harness.build(
                child: Panel(
                  kidsCardPanel: true,
                  locateController: locate,
                  flush: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('搜索歌名、歌手...'), findsOneWidget);
    expect(find.byKey(const Key('panel-locate')), findsOneWidget);
    final tab = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const Key('panel-tab-playlist')),
        matching: find.text('播放列表'),
      ),
    );
    expect(tab.style?.color, const Color(0xFFFFE3A3));
    final search = tester.getSize(searchBox());
    expect(search.height, 38);
    final firstRow = tester.getSize(find.byType(TrackRow).first);
    expect(firstRow.height, 58);
    // 2026-12-11：统计行那条 1px 分隔线与第一行之间要留出面板的 10px 间距
    // （Web `.panel { gap: 10px }`）—— 此前是 0，选中行的描边直接贴线。
    expect(
      tester.getSize(find.byKey(const Key('panel-body-gap'))).height,
      10,
    );
    final title = tester.widget<Text>(
      find.descendant(
        of: find.byType(TrackRow).at(1),
        matching: find.text('白玫瑰'),
      ),
    );
    expect(title.style?.color, const Color(0xFFF3F8FF));
    final remove = tester.widget<AnimatedOpacity>(
      find
          .ancestor(
            of: find.byKey(const Key('track-remove')),
            matching: find.byType(AnimatedOpacity),
          )
          .first,
    );
    expect(remove.opacity, 0);
  });

  testWidgets('经典皮肤：表头「隐藏播放列表」与统计行「定位当前」都在', (tester) async {
    var collapsed = 0;
    final harness = PanelHarness(titles: ['十年', '白玫瑰']);
    addTearDown(harness.dispose);
    final locate = PanelLocateController();
    // 经典皮肤（非插画卡）的常驻面板：收起与定位当前都必须出现。
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: const [AppTokensData(tokens: AppTokens.dark)],
        ),
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 700,
            child: harness.build(
              child: Panel(
                onCollapse: () => collapsed += 1,
                locateController: locate,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('panel-collapse')), findsOneWidget);
    expect(find.byKey(const Key('panel-locate')), findsOneWidget);
    await tester.tap(find.byKey(const Key('panel-collapse')));
    expect(collapsed, 1);
    // 有当前曲目：定位当前是亮的（播放列表第一首默认成为光标）。
    expect(
      tester
          .widget<Opacity>(
            find
                .ancestor(
                  of: find.byKey(const Key('panel-locate')),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity,
      1,
    );
  });

  testWidgets('空列表没有当前曲目：定位当前置灰', (tester) async {
    final harness = PanelHarness();
    addTearDown(harness.dispose);
    final locate = PanelLocateController();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: const [AppTokensData(tokens: AppTokens.dark)],
        ),
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 700,
            child: harness.build(locateController: locate),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('panel-locate')), findsOneWidget);
    expect(
      tester
          .widget<Opacity>(
            find
                .ancestor(
                  of: find.byKey(const Key('panel-locate')),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity,
      0.42,
    );
  });

  testWidgets('播放列表滚到底：最后一行不贴视口下沿', (tester) async {
    final harness = PanelHarness(
      titles: List<String>.generate(30, (i) => '歌$i'),
    );
    addTearDown(harness.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: const [AppTokensData(tokens: AppTokens.dark)],
        ),
        home: Scaffold(
          body: SizedBox(width: 400, height: 600, child: harness.build()),
        ),
      ),
    );
    await tester.pump();
    await tester.drag(
      find.byKey(const Key('playlist-list')),
      const Offset(0, -4000),
    );
    await tester.pumpAndSettle();
    final list = tester.getRect(find.byKey(const Key('playlist-list')));
    final last = tester.getRect(find.byType(TrackRow).last);
    // 10px 滚动余量：最后一行的底边（含当前行描边）完整落在视口里。
    expect(list.bottom - last.bottom, closeTo(10, 0.5));
  });

  testWidgets('弹层（flush）不画「隐藏播放列表」', (tester) async {
    final harness = PanelHarness(titles: ['十年']);
    addTearDown(harness.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: const [AppTokensData(tokens: AppTokens.dark)],
        ),
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 700,
            child: harness.build(flush: true),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('panel-collapse')), findsNothing);
  });
}
