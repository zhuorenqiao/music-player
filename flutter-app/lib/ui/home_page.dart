// lib/ui/home_page.dart
//
// 首页：把 [HomeLayout] 的四个区域接到业务 widget 上的薄壳。
//
// T25 起头部是真的 [AppHeader]（品牌 + 菜单抽屉），T26 换了曲目区，T28 换了
// 列表面板，T29 换了控制条（进度、五个按钮、音量、窄屏列表入口）—— 四个槽
// 全是真 widget 了。
// **结构不再改**：后续任务只替换传给 [HomeLayout] 的子 widget，`shell.dart`
// 与这里的接线不动。
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/breakpoints.dart';
import '../core/file_picking.dart';
import '../state/cover_state.dart';
import '../state/library_state.dart';
import '../state/lightbox_controller.dart';
import '../state/lyrics_page_controller.dart';
import '../state/player_state.dart';
import '../theme/app_tokens.dart';
import '../theme/theme_state.dart';
import 'cover_lightbox.dart';
import 'page_wash.dart';
import 'header.dart';
import 'kids_panel_frame.dart';
import 'landscape_player.dart';
import 'lyrics_page.dart';
import 'page_reveal.dart';
import 'panel.dart';
import 'radio_bar.dart';
import 'radio_page.dart';
import 'shell.dart';
import 'sleep_bar.dart';
import 'sleep_page.dart';
import 'stage.dart';
import 'transport.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  /// 全屏（2026-12-09）：把左侧播放列表整块滑出去，播放卡铺满整卡。
  ///
  /// 只在大屏（≥1280）且不是小横屏时有效 —— 窗口缩回小屏 / 转成小横屏时
  /// 立刻退回普通形态：那两档连按钮都不渲染，状态不能留在一个够不着的地方。
  /// 动画本体在 `shell.dart`（左列宽度收窄 + 右对齐裁切，面板整块往左滑出），
  /// 这里只管状态与顶栏那颗按钮的回调。
  bool _fullscreen = false;

  /// 新版纸卡统计行的「定位当前」桥；面板自己会在播放列表 body 挂载时接上。
  final PanelLocateController _panelLocate = PanelLocateController();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final viewport = MediaQuery.sizeOf(context);
    // 小尺寸横屏：唯一视图，全屏按钮不渲染，歌词页 overlay 也不接。
    final handsetLandscape = isHandsetLandscape(
      viewport.width,
      viewport.height,
    );
    // 大屏档（≥1280）：全屏按钮与「隐藏左列」只这一档成立
    // （React `useWideLayout` 的同一条媒体查询）。
    final wide = isWide(viewport.width);
    final fullscreen = _fullscreen && wide && !handsetLandscape;
    if (_fullscreen && !fullscreen) {
      // 掉出大屏档：下一帧把状态也退回来（按钮已经不再渲染，不能留在隐藏列表的
      // 形态里）。build 里不能直接 setState，丢到帧后。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _fullscreen) {
          setState(() => _fullscreen = false);
        }
      });
    }
    // 抽屉的动作要落在同一份曲库状态上；先取出来，回调触发时再 await，
    // 不在 await 之后碰 context。
    final library = context.read<LibraryState>();
    // 歌词页开合（T18 的控制器）：开着时把整块内容区换成 [LyricsPage]，
    // 头部与控制条两档都留着（见 [HomeLayout.overlay] 的注释）。
    final page = context.watch<LyricsPageController>();
    // 灯箱开合（M2b T9/T11）：叠在**最顶层**（歌词页保持其下渲染 ——
    // App.tsx:1707 的 lyricsPage 与 :1406 的 Lightbox 是两层独立结构）。
    final lightbox = context.watch<LightboxController>();
    // 封面 resolver：Stage/Panel 内部各自 watch；这里额外取一次当前封面，
    // 给 `.player` 卡的玻璃后垫（React `App.tsx:1483` 的 playerCover）。
    final cover = context.watch<CoverState>();
    final player = context.watch<PlayerState>();
    final current = player.view.value.current;
    final coverPath = current == null
        ? ''
        : cover.coverForDisplay(
            cover: current.cover,
            artist: current.artist,
            title: current.title,
            trackId: current.id,
          );
    // 中国风 / 插画：整页让位给底层那张画（`skin-sangmo.css` / `skin-kids.css`
    // 都把 body / .app 改成 transparent），这里就不再铺纸色与对角渐变。
    final theme = context.watch<ThemeState>();
    final sangmo = theme.isSangmo;
    final kids = theme.isKids;
    // 插画：桌面左栏在浅 / 暗两档都换成浮在插画上的圆角卡
    // （浅色纸感 3.1d、夜色玻璃 3.1h）；小屏弹层不套这层外壳。
    final kidsPanelTone = kids
        ? (tokens.brightness == Brightness.dark
              ? KidsPanelTone.darkGlass
              : KidsPanelTone.paper)
        : null;
    final hasBackdrop = sangmo || kids;
    // 中国风：React 侧 `.sangmo .glass-frost { display: none }`，磨砂整层关掉；
    // 否则整窗 BackdropFilter（sigma 16+）会把山水糊成一片灰雾。
    // 插画：封面糊成的色雾也整层关掉（只糊整页画），但磨砂滑杆仍有效。
    final frostLevel = sangmo ? 0.0 : theme.frostLevel;
    final glassLevel = theme.glassLevel;
    // 插画不垫封面雾：`GlassFrostLayer` 的 cover 层在 kids 下是 display:none。
    final cardCoverPath = hasBackdrop ? '' : coverPath;
    return PopScope(
      // 遥控器返回键 = Android back。歌词页 / 封面放大层是页面内的 overlay，
      // 不是路由 —— 系统默认会直接把 Activity 收掉（电视上就是退回桌面）。
      // 有层时拦下返回并关层，没层时才放行给系统（手机上等于退出应用）。
      canPop: !page.isOpen && !lightbox.isOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (lightbox.isOpen) {
          lightbox.close();
        } else if (page.isOpen) {
          page.close();
        }
      },
      child: Scaffold(
        backgroundColor: hasBackdrop ? Colors.transparent : tokens.bg,
        // `body::before`：一整面对角渐变，不参与滚动
        body: PageWash(
          enabled: !hasBackdrop,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [tokens.bgGradA, tokens.bgGradB],
          ),
          child: Stack(
            children: [
              HomeLayout(
                header: AppHeader(
                  onAddFiles: () => _addFiles(library),
                  onAddFolder: () => _addFolder(library),
                  onClearPlaylist: library.clearPlaylist,
                  // 「电台」入口（T31）：整页切过去；回来时电台继续在后台放，
                  // 由控制条上方那条迷你电台条交代状态（见 RadioBar）。
                  onOpenRadio: () => _openRadio(context),
                  // 「休眠」入口（T32）：整页切过去；回来时声景继续在后台放，
                  // 由控制条上方那条迷你休眠条交代状态（见 SleepBar）。
                  onOpenSleep: () => _openSleep(context),
                  // 全屏（2026-12-09）：原来这里是「模式切换」—— 桌面点曲目区
                  // 就能进歌词页、点正文留白 / Esc 就能退回来，那颗按钮是重复的，
                  // 按用户要求整颗拿掉，位置换成「全屏 / 退出全屏」。
                  // 只在大屏（≥1280）且非小横屏渲染（`AppHeader` 自己判宽，
                  // 这里把条件传齐）：点了把左侧播放列表从右往左滑出去。
                  onToggleFullscreen: () =>
                      setState(() => _fullscreen = !_fullscreen),
                  isFullscreen: fullscreen,
                ),
                stage: const Stage(), // T26 起是真的播放卡
                panel: Panel(
                  // M3 D.6：面板与播放卡共用同一套磨砂膜（`.panel::before`）。
                  coverPath: cardCoverPath,
                  frostLevel: frostLevel,
                  kidsCardPanel: kids,
                  locateController: _panelLocate,
                  // 表头「隐藏播放列表」（2026-12-10，三种皮肤都有）：与顶栏
                  // 那颗全屏同一个开关。只在 ≥1280 成立 —— 更窄的桌面档虽然
                  // 还有左栏，但没有「列宽收到 0」那套布局，按钮摆出来是死的。
                  onCollapse: wide && !handsetLandscape
                      ? () => setState(() => _fullscreen = !_fullscreen)
                      : null,
                ),
                // 控制条：T29 进度、五个按钮、音量与窄屏列表入口。
                // 2026-12-10 起全屏不在控制条上补「队列入口」（所有皮肤同一
                // 逻辑：全屏只看播放页）；列表的回程改由下面 `onShowPanel`
                // 那枚卡左缘拉手承担。
                transport: const TransportBar(),
                // 迷你条：休眠声景在后台放时贴在最上面，电台条在其下。
                // 两条都自己判空，没在响的那一条不占位。
                radioBar: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SleepBar(onOpen: () => _openSleep(context)),
                    RadioBar(onOpen: () => _openRadio(context)),
                  ],
                ),
                coverPath: cardCoverPath,
                frostLevel: frostLevel,
                // 融合卡整张底色的 alpha 缩放（`.app__main` 的 color-mix）
                glassLevel: glassLevel,
                kids: kids,
                kidsPanelTone: kidsPanelTone,
                // 左缘拉手要按皮肤换纸面（插画 / 中国风 / 经典各一份色值）
                skin: theme.skin,
                // 全屏（2026-12-09）：左列播放列表整块滑出，播放卡铺满整卡。
                // 只在 ≥1280 成立（下面 `wide` 已经是同一条媒体查询）。
                fullscreen: fullscreen,
                // 全屏时卡左缘的「播放列表」拉手（2026-12-10）：
                // 与顶栏「退出全屏」同一个开关 —— 鼠标停在画面左侧时就近
                // 点它让列表滑回来，不必横跨整屏回右上角。
                onShowPanel: () => setState(() => _fullscreen = false),
                // 小尺寸横屏的唯一视图；HomeLayout 只在断点成立时采用它。
                landscape: LandscapePlayer(
                  onOpenSleep: () => _openSleep(context),
                  onOpenRadio: () => _openRadio(context),
                ),
                // 小横屏不接歌词页 overlay：它只有一个视图，没有「简约 / 沉浸」可切。
                overlay: !handsetLandscape && page.isOpen
                    ? const LyricsPage()
                    : null,
              ),
              // 放大层（M2b T11）：全屏 Stack 顶层；关闭走 controller.close
              //（焦点归还给封面热区，T11 的入口接线）。
              if (lightbox.isOpen)
                Positioned.fill(child: CoverLightbox(onClose: lightbox.close)),
            ],
          ),
        ),
      ),
    );
  }

  /// 推入一页整页（[replace] 为真时原位替换），等它被 pop 才返回。
  ///
  /// 两个入口共用这一段：建路由的顺序与 push / pushReplacement 的选择
  /// 只在这里出现一次。
  Future<void> _pushReveal(
    BuildContext context,
    Route<void> route, {
    bool replace = false,
  }) async {
    final navigator = Navigator.of(context);
    if (replace) {
      await navigator.pushReplacement<void, void>(route);
    } else {
      await navigator.push<void>(route);
    }
  }

  /// 「电台」：整页切到电台页。
  ///
  /// 页面是**独立路由**而不是同一棵树里的第 4 个区域：电台页有自己的顶栏
  ///（标题 + 回音乐按钮）和自己的滚动区，塞进 [HomeLayout] 的槽位只会把
  /// 两套骨架搅在一起。
  ///
  /// 返回后**不停台**：电台继续在后台放，音乐页底部那条 [RadioBar] 接着交代
  ///「还在响的是哪一台」，点它就能回到电台页。关掉只有两条路：条上的暂停 /
  /// 关闭，或者在音乐页按下播放（音乐一开声，电台自动让位）。
  ///
  /// 过渡交给 [pageRevealRoute]：窄屏上从手指按下的那一点长出一个圆铺满整屏，
  /// 返回时沿同一圆心缩回去；大屏与改动前一样即时换页（原来是 320ms 淡入）。
  ///
  /// [replace] 只给「电台 ⇄ 休眠」互跳用：两页是同一层路由，**原位替换**。
  /// pop + 下一帧 push 那套在圆形过渡下会拆成「缩回音乐页 → 再从音乐页铺开」
  /// 两段动画，换成 pushReplacement 才是从当前这一页上长出来。
  Future<void> _openRadio(BuildContext context, {bool replace = false}) async {
    final navigator = Navigator.of(context);
    final route = pageRevealRoute(
      context: context,
      builder: (_) => RadioPage(
        onBack: navigator.pop,
        // 「休眠」互跳：原位换成休眠页（pushReplacement），不先退回音乐页。两页永远是
        // 同一层路由，来回切几次也不会把返回栈越压越深。
        onOpenSleep: () => _openSleep(context, replace: true),
      ),
    );
    await _pushReveal(context, route, replace: replace);
  }

  /// 「休眠」：整页切到休眠页，过渡与电台页同一套（[pageRevealRoute]）。
  ///
  /// 与电台页同一条「独立路由」的做法；区别是**返回后不停声** —— 睡前声景要
  /// 一直放到睡着，音乐页底部那条 [SleepBar] 接着交代「还在响的是哪一段」，
  /// 点它回页面，暂停 / 关闭在条上。
  Future<void> _openSleep(BuildContext context, {bool replace = false}) async {
    final navigator = Navigator.of(context);
    final route = pageRevealRoute(
      context: context,
      builder: (_) => SleepPage(
        onBack: navigator.pop,
        // 「电台」互跳：与电台页那颗「休眠」同一套 —— 原位替换，
        // 保证页面上永远只有一层子页面。
        onOpenRadio: () => _openRadio(context, replace: true),
      ),
    );
    await _pushReveal(context, route, replace: replace);
  }

  /// 「添加音乐」：选完文件再交给状态层。取消（空结果）什么都不做 ——
  /// 导入服务自己会挡掉不支持的格式与空结果，这里不弹提示。
  Future<void> _addFiles(LibraryState library) async {
    final paths = await pickAudioFiles();
    if (paths.isEmpty) return;
    await library.importPaths(paths);
  }

  /// 「添加整个文件夹」：同理，取消不提示。
  ///
  /// Android 给的是 SAF `content://` 树 URI，走原生桥接复制成本地文件再导入；
  /// 桌面给的是 `file` URI，按本地目录扫描导入。
  ///
  /// **Web 上这一路永远走不到**：浏览器没有目录选择，菜单里也不再有这个入口
  /// （`AppHeader` / `MoreMenu` 的 `showFolderImport` 在 `kIsWeb` 时为 false，
  /// 见 `drawer_menu.dart`）。这里保留接线只是为了让三端共用同一套 [AppHeader]
  /// 参数，不在 UI 层分叉。
  Future<void> _addFolder(LibraryState library) async {
    final uri = await pickAudioFolder();
    if (uri == null) return;
    if (uri.isScheme('content')) {
      await library.importSafTree(uri.toString());
    } else {
      await library.importDirectory(uri.toFilePath());
    }
  }
}
