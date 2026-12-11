// test/ui/header_test.dart
//
// 顶栏与一级抽屉（T25）：品牌区、右侧唯一的「更多」按钮（视觉文案与读屏名
// 都是「更多」，对译 React `LibraryMenu.tsx` 的 `btn__text`）、一级抽屉里的
// 「添加音乐 / 清空播放列表 / 换肤」三条入口、「添加音乐」的二级筛选
// （音频文件 / 整个文件夹）、清空前的二次确认、抽屉宽度。
//
// 三个回调全部由测试注入 —— 测试绝不碰 file_picker（真实选择器在
// `core/file_picking.dart` 里，由 `HomePage` 接线）。
//
// 宽度相关用例必须改视口：`AppHeader` 读 `MediaQuery` 的窗口宽度，
// 在 Scaffold body 里套 SizedBox 是改不动的（父级约束是紧的）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:light_music/theme/app_theme.dart';
import 'package:light_music/theme/app_tokens.dart';
import 'package:light_music/ui/drawer_menu.dart';
import 'package:light_music/ui/header.dart';

/// 三个入口各自被调用的次数。
class Calls {
  int addFiles = 0;
  int addFolder = 0;
  int cleared = 0;
}

/// 按逻辑像素设视口，pump 一个只挂顶栏的页面。
///
/// [onToggleFullscreen] / [isFullscreen] 用来展开「全屏 / 退出全屏」按钮：
/// 它只在大屏（≥1280）渲染 —— 900~1279 与窄屏都不出现（与 React
/// `showFullscreen = wide && !handsetLandscape` 同一条）。
Future<Calls> pumpHeader(
  WidgetTester tester,
  double width, {
  VoidCallback? onToggleFullscreen,
  bool isFullscreen = false,
  VoidCallback? onOpenSleep,
  VoidCallback? onOpenRadio,
  bool showFolderImport = true,
}) async {
  addTearDown(tester.view.reset);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);

  final calls = Calls();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme().copyWith(
        extensions: const [AppTokensData(tokens: AppTokens.dark)],
      ),
      home: Scaffold(
        body: AppHeader(
          onAddFiles: () async => calls.addFiles++,
          onAddFolder: () async => calls.addFolder++,
          onClearPlaylist: () async => calls.cleared++,
          onToggleFullscreen: onToggleFullscreen,
          isFullscreen: isFullscreen,
          onOpenSleep: onOpenSleep,
          onOpenRadio: onOpenRadio,
          showFolderImport: showFolderImport,
        ),
      ),
    ),
  );
  return calls;
}

/// `find.bySemanticsLabel` 要求语义树已开启，而 handle 必须在用例体**内**销毁：
/// `addTearDown` 跑在框架的收尾校验之后，会被判成泄漏。
void headerTest(
  String description,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(description, (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await body(tester);
    } finally {
      semantics.dispose();
    }
  });
}

Future<void> openMenu(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('更多'));
  await tester.pumpAndSettle();
}

void main() {
  headerTest('桌面也没有品牌区：顶栏只剩那一排按钮', (tester) async {
    await pumpHeader(tester, 1200, onOpenSleep: () {}, onOpenRadio: () {});

    // 2026-11-30 起桌面卡片铺满窗口，左上角就是播放列表本身，品牌（logo +
    // 「流光音乐」+ 英文副标题）整块不再渲染 —— 与小屏同一套。
    expect(find.text('流光音乐'), findsNothing);
    expect(find.text('LIGHT MUSIC PLAYER'), findsNothing);
    expect(find.byKey(const Key('brand-logo')), findsNothing);
    // 右侧那一排入口都在，且整条顶栏收成按钮自身的大小（浮在卡片角上，
    // 不能撑满整行横着压住曲目区）。1200 还不到大屏档（≥1280）：
    // 「全屏」不出现，那一排只有助眠 / 电台 / 更多。
    expect(find.byKey(const Key('fullscreen-button')), findsNothing);
    expect(find.bySemanticsLabel('助眠'), findsOneWidget);
    expect(find.bySemanticsLabel('电台'), findsOneWidget);
    expect(find.bySemanticsLabel('更多'), findsOneWidget);
    // 视觉文字与读屏名都是「更多」（React `LibraryMenu.tsx:65` 的
    // `<span className="btn__text">更多</span>`）：语义里只能有一套名字，
    // 否则「更多」会作为第二个按钮名冒出来。
    expect(find.text('更多'), findsOneWidget);
    expect(find.bySemanticsLabel('菜单'), findsNothing);
  });

  headerTest('窄屏（<900）不显示品牌，只剩一颗透明的 ⋯', (tester) async {
    await pumpHeader(tester, 420);

    // 小屏铺满后品牌整块让位给卡片（`@media (max-width: 899px)` 的 `.brand`）
    expect(find.text('流光音乐'), findsNothing);
    expect(find.text('LIGHT MUSIC PLAYER'), findsNothing);
    // `.btn__text { display: none }`：只留图标
    expect(find.text('更多'), findsNothing);
    expect(tester.getSize(find.bySemanticsLabel('更多')), const Size(32, 32));
    // 按钮的「地」也去掉（`border: 0; background: none`）：壳里不再有带装饰的
    // Container，只剩那颗 19px 的 ⋯ 自己
    expect(
      find.descendant(
        of: find.byKey(const Key('menu-button')),
        matching: find.byType(Container),
      ),
      findsNothing,
      reason: '窄屏是透明点击区，不再套胶囊外壳',
    );
  });

  headerTest('所有尺寸「助眠 / 电台」图标与「更多」同用中性 token', (tester) async {
    for (final width in [390.0, 899.0, 900.0, 1200.0]) {
      await pumpHeader(tester, width, onOpenSleep: () {}, onOpenRadio: () {});

      final tokens = tester.element(find.byType(AppHeader)).tokens;
      final menuPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byKey(const Key('menu-button')),
          matching: find.byType(CustomPaint),
        ),
      );
      final expected = (menuPaint.painter! as dynamic).color as Color;
      expect(expected, isNot(tokens.accent));
      for (final key in ['sleep-button', 'radio-button']) {
        final paint = tester.widget<CustomPaint>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(CustomPaint),
          ),
        );
        expect(
          (paint.painter! as dynamic).color,
          expected,
          reason: '$width px: $key',
        );
      }
    }
  });

  headerTest('桌面顶栏四颗胶囊是同一套素壳（surface + border）', (tester) async {
    // 用户反馈过「电台按钮和其它按钮样式不统一」：从前那颗是 accent 描边 +
    // 淡渐变底，在暗色顶栏里亮出一块，看着像被选中。现在全屏 / 助眠 /
    // 电台 / 更多共用同一套素壳，身份只靠图标与文案（React 侧同一条：
    // app.css 的 `.app__fullscreen` / `.app__radio` / `.app__sleep`
    // 都只是 `--surface` + `--border`）。
    await pumpHeader(
      tester,
      1280,
      onToggleFullscreen: () {},
      onOpenSleep: () {},
      onOpenRadio: () {},
    );

    final tokens = tester.element(find.byType(AppHeader)).tokens;
    for (final key in [
      'fullscreen-button',
      'sleep-button',
      'radio-button',
      'menu-button',
    ]) {
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(Container),
        ),
      );
      final decoration = container.decoration! as BoxDecoration;
      expect(decoration.color, tokens.surface, reason: '$key 的底色');
      expect(
        (decoration.border! as Border).top.color,
        tokens.border,
        reason: '$key 的描边',
      );
      // 素壳：不许再挂渐变（那正是「亮出一块」的来源）
      expect(decoration.gradient, isNull, reason: '$key 不该有渐变底');
    }
  });

  headerTest('全屏按钮只在大屏（≥1280）出现', (tester) async {
    // 900~1279：左列虽然也在，但按用户要求这颗按钮只留大屏
    await pumpHeader(tester, 1200, onToggleFullscreen: () {});
    expect(find.byKey(const Key('fullscreen-button')), findsNothing);

    // 窄屏：没有左列可让位，整个不渲染
    await pumpHeader(tester, 420, onToggleFullscreen: () {});
    expect(find.byKey(const Key('fullscreen-button')), findsNothing);
    expect(find.bySemanticsLabel('更多'), findsOneWidget);
    expect(tester.getSize(find.bySemanticsLabel('更多')), const Size(32, 32));

    // 大屏：出现，四字胶囊宽（100，两态钉死同宽 —— 「全屏」71 /「退出全屏」98
    // 自由撑开会差 25，进出全屏时整排按钮会左右跳）
    await pumpHeader(tester, 1280, onToggleFullscreen: () {});
    expect(find.byKey(const Key('fullscreen-button')), findsOneWidget);
    expect(find.text('全屏'), findsOneWidget);
    final size = tester.getSize(find.bySemanticsLabel('全屏（隐藏播放列表）'));
    expect(size.height, 36);
    expect(size.width, 100);
  });

  headerTest('全屏 / 退出全屏两态同一格宽：切换时旁边按钮不跳', (tester) async {
    await pumpHeader(
      tester,
      1280,
      onToggleFullscreen: () {},
      onOpenSleep: () {},
      onOpenRadio: () {},
    );
    final sleepLeft = tester.getRect(find.bySemanticsLabel('助眠')).left;
    final normal = tester.getSize(find.bySemanticsLabel('全屏（隐藏播放列表）'));

    await pumpHeader(
      tester,
      1280,
      onToggleFullscreen: () {},
      onOpenSleep: () {},
      onOpenRadio: () {},
      isFullscreen: true,
    );
    final full = tester.getSize(find.bySemanticsLabel('退出全屏（显示播放列表）'));
    expect(full.width, normal.width, reason: '「全屏」与「退出全屏」占同一格');
    expect(
      tester.getRect(find.bySemanticsLabel('助眠')).left,
      sleepLeft,
      reason: '文案变长也不把旁边的助眠 / 电台挤走',
    );
  });

  headerTest('全屏态：文案换「退出全屏」、图标换成收拢的四角，点了回调', (tester) async {
    var toggles = 0;
    await pumpHeader(
      tester,
      1280,
      onToggleFullscreen: () => toggles++,
      isFullscreen: true,
    );

    expect(find.text('退出全屏'), findsOneWidget);
    expect(find.text('全屏'), findsNothing);
    expect(find.bySemanticsLabel('退出全屏（显示播放列表）'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('退出全屏（显示播放列表）'));
    expect(toggles, 1);
  });

  headerTest('大屏还是文字胶囊：36px 高、宽度撑开', (tester) async {
    await pumpHeader(tester, 1280, onToggleFullscreen: () {});
    expect(find.text('全屏'), findsOneWidget);
    expect(find.text('更多'), findsOneWidget);
    final menuSize = tester.getSize(find.bySemanticsLabel('更多'));
    expect(menuSize.height, 36);
    expect(menuSize.width, greaterThan(32));
  });

  headerTest('「更多」是白底（--surface），不是透明底', (tester) async {
    await pumpHeader(tester, 1200);

    final finder = find.descendant(
      of: find.byKey(const Key('menu-button')),
      matching: find.byType(Container),
    );
    expect(finder, findsOneWidget, reason: '胶囊外壳就一个 Container');
    final decoration =
        tester.widget<Container>(finder).decoration! as BoxDecoration;
    expect(
      decoration.color,
      AppTokens.dark.surface,
      reason: '白底与旁边排序圆钮、卡片里 T/水滴/闹钟同一档',
    );
    final border = decoration.border! as Border;
    expect(border.top.color, AppTokens.dark.border, reason: '1px --border 不清掉');
  });

  headerTest('菜单里只有一级入口，且不出现说明文字', (tester) async {
    await pumpHeader(tester, 1200);
    await openMenu(tester);

    expect(find.text('添加音乐'), findsOneWidget);
    // 文件夹入口收进「添加音乐」二级抽屉，一级不再单列。
    expect(find.text('添加整个文件夹'), findsNothing);
    expect(find.text('清空播放列表'), findsOneWidget);
    expect(find.text('换肤'), findsOneWidget);
    expect(find.textContaining('把音频文件'), findsNothing); // 一级行不带说明
  });

  headerTest('「添加音乐」二级抽屉：音频文件与整个文件夹各一个入口', (tester) async {
    await pumpHeader(tester, 1200);
    await openMenu(tester);

    await tester.tap(find.text('添加音乐'));
    await tester.pumpAndSettle();

    expect(find.byType(AddDrawer), findsOneWidget);
    expect(find.byType(DrawerMenu), findsNothing);
    expect(find.text('选择音频文件'), findsOneWidget);
    expect(find.text('选择整个文件夹'), findsOneWidget);
    // 二级抽屉也保持窄档、58px 行高，与一级菜单同一套分组卡。
    final panel = tester.getRect(find.byType(AddDrawer));
    expect(panel.width, AddDrawer.width);
    final row = tester.getRect(
      find
          .ancestor(of: find.text('选择音频文件'), matching: find.byType(InkWell))
          .first,
    );
    expect(row.height, 58);
  });

  headerTest('Web 端没有「选择整个文件夹」：一次点击直选文件，不弹二级抽屉', (tester) async {
    // Web（kIsWeb）→ showFolderImport 为 false：浏览器没有目录选择，
    // 「添加音乐」直接接选文件，任何地方都不应再出现文件夹入口。
    final calls = await pumpHeader(tester, 1200, showFolderImport: false);
    await openMenu(tester);

    expect(find.text('添加音乐'), findsOneWidget);
    expect(find.text('选择整个文件夹'), findsNothing);
    expect(find.textContaining('文件夹'), findsNothing);

    await tester.tap(find.text('添加音乐'));
    await tester.pumpAndSettle();

    // 没有二级抽屉，抽屉收掉、回调直接打到选文件那一路。
    expect(find.byType(AddDrawer), findsNothing);
    expect(find.byType(DrawerMenu), findsNothing);
    expect(calls.addFiles, 1);
    expect(calls.addFolder, 0);
  });

  headerTest('Web 端的一级行不带二级箭头', (tester) async {
    await pumpHeader(tester, 1200, showFolderImport: false);
    await openMenu(tester);

    // 二级入口的小箭头（6×6、转 45° 的方块）是 `_SubChevron` 的产物：
    // 只剩「换肤」还该有箭头的场合之外，添加音乐这一行不该再有。
    final row = find
        .ancestor(of: find.text('添加音乐'), matching: find.byType(InkWell))
        .first;
    expect(
      find.descendant(of: row, matching: find.byType(Transform)),
      findsNothing,
      reason: '点下去没有下一层，就不该画出「还有一层」的箭头',
    );
  });

  headerTest('二级抽屉按开关裁掉文件夹那一行', (tester) async {
    // 兜底：即使有调用点误开二级抽屉，Web 那一档也不该露出死钮。
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme().copyWith(
          extensions: const [AppTokensData(tokens: AppTokens.dark)],
        ),
        home: Scaffold(
          body: AddDrawer(
            onAddFiles: () async {},
            onAddFolder: () async {},
            showFolderImport: false,
          ),
        ),
      ),
    );

    expect(find.text('选择音频文件'), findsOneWidget);
    expect(find.text('选择整个文件夹'), findsNothing);
    expect(find.text('从设备中多选音频文件'), findsOneWidget);
  });

  headerTest('清空是二次确认，不在菜单里直接执行', (tester) async {
    final calls = await pumpHeader(tester, 1200);
    await openMenu(tester);

    await tester.tap(find.text('清空播放列表'));
    await tester.pumpAndSettle();

    expect(find.text('确定清空播放列表吗？'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(calls.cleared, 0);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(find.text('确定清空播放列表吗？'), findsNothing);
    expect(calls.cleared, 0);
  });

  headerTest('点「清空」才真的清空，抽屉随手收掉', (tester) async {
    final calls = await pumpHeader(tester, 1200);
    await openMenu(tester);

    await tester.tap(find.text('清空播放列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();

    expect(calls.cleared, 1);
    expect(find.byType(DrawerMenu), findsNothing);
  });

  headerTest('添加类入口先收一级抽屉，二级选完再回调', (tester) async {
    final calls = await pumpHeader(tester, 1200);

    await openMenu(tester);
    await tester.tap(find.text('添加音乐'));
    await tester.pumpAndSettle();
    expect(calls.addFiles, 0, reason: '一级入口只负责进二级，不直接选文件');
    expect(find.byType(DrawerMenu), findsNothing);
    expect(find.byType(AddDrawer), findsOneWidget);

    await tester.tap(find.text('选择音频文件'));
    await tester.pumpAndSettle();
    expect(calls.addFiles, 1);
    expect(find.byType(AddDrawer), findsNothing);

    await openMenu(tester);
    await tester.tap(find.text('添加音乐'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择整个文件夹'));
    await tester.pumpAndSettle();
    expect(calls.addFolder, 1);
    expect(find.byType(AddDrawer), findsNothing);
  });

  headerTest('抽屉贴右边缘、占满整高', (tester) async {
    await pumpHeader(tester, 1200);

    await tester.tap(find.bySemanticsLabel('更多'));
    await tester.pump();
    // 滑入动画 240ms 走完再量位置：`SlideTransition` 在 t=0 时整页还在屏幕外。
    await tester.pump(const Duration(milliseconds: 320));

    final sheet = tester.getRect(find.byType(DrawerMenu));
    expect(sheet.width, DrawerMenu.width);
    // 2026-12-01 起是「贴边整高」的侧面板：右边、上边、下边都贴屏幕边。
    expect(sheet.right, 1200);
    expect(sheet.top, 0);
    expect(sheet.height, tester.view.physicalSize.height);
  });

  headerTest('与 Web 对齐：360 宽、58px 分组行、抬头是「更多」', (tester) async {
    await pumpHeader(tester, 1200);
    await openMenu(tester);

    // `.drawer__panel--narrow { width: min(360px, 86vw) }`
    expect(tester.getRect(find.byType(DrawerMenu)).width, 360);

    // `.menu-row { min-height: 58px }`：一行 58（旧版是 54 的独立小卡）。
    final row = tester.getRect(
      find
          .ancestor(of: find.text('添加音乐'), matching: find.byType(InkWell))
          .first,
    );
    expect(row.height, 58);

    // 2026-12-01 起同组内行与行**贴着**（`.menu-group` 是一张卡里排若干行），
    // 左右各留 14px（`.drawer__body { padding: 8px 14px 26px }`）+ 1px 面板左边线。
    final row2 = tester.getRect(
      find
          .ancestor(of: find.text('清空播放列表'), matching: find.byType(InkWell))
          .first,
    );
    expect(row2.top - row.bottom, 0, reason: '同组行间距 0');
    final panel = tester.getRect(find.byType(DrawerMenu));
    expect(
      row.left - panel.left,
      closeTo(15, 0.1),
      reason: '左边距 14px + 描边 1px',
    );
    expect(
      panel.right - row.right,
      closeTo(15, 0.1),
      reason: '右边距 14px + 描边 1px',
    );

    // 抬头标题与 Web 同名「更多」（旧实现写的是小字「菜单」）。
    expect(find.text('更多'), findsNWidgets(2)); // 顶栏胶囊 + 抽屉抬头
    expect(find.text('菜单'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
