// lib/ui/shell.dart
//
// 应用骨架：对译 `src/styles/app.css` 的两档结构（`.app` + `.app__main`）。
//
//   - 宽 ≥900：整页只有**一张融合卡**（`app.css` 桌面档把边框 / 圆角 / 玻璃底 /
//     磨砂搬到 `.app__main`），贴满窗口四边（直角、无描边 —— app.css「11.5 桌面
//     铺满」，2026-11-30）；左列是固定 400px 的面板、右列是曲目区 + 控制区，
//     中间一条 1px 竖线（[FusedDivider]，上下各留 18px），两列同顶同底 ——
//     原版「控制区底边与左栏面板底边对齐」那条验收；
//   - 宽 <900：单列，只有那张 `.player` 卡（曲目区吃掉封面/信息区以外的高度，
//     控制条贴在卡内底部），padding 0。列表面板按 React
//     `App.tsx:1714` 的 `{!compact && <Panel/>}` 收进底部弹层，窄屏不再常驻
//     一张中间卡片 —— 这是 React 窄屏截图与旧三段式布局最大的差别。
//
// 两档的顶栏都不再占一行：它只是卡片右上角的一层浮标（上缘 12、右侧内侧 10，
// 简约 / 沉浸两页同一处；品牌区在桌面也已整块不渲染，见 `header.dart`）。
//
// 从前桌面档有「顶栏一行 + 18px 间距 + 版心 1180/1360/1680 居中 + 24/28/28
// 外边距」，2026-11-30 用户要求卡片铺满、按钮进卡内，这套外边距随之作废
// （[kDesktopPadding] / [kUltraPadding] 只剩电台 / 休眠两页自己的页头在用）。
//
// 沉浸模式（完整歌词页）在大屏（≥1280）把列表面板放回左列，与右列那张播放卡
// 同住一张融合卡（`body.is-lyrics-page .panel`，app.css）；中小屏仍是
// 歌词页独占整宽、列表靠控制条入口唤出弹层。
//
// **只管摆放，不碰业务**：四个区域由调用方传入，后续任务只换子 widget，
// 这个文件的结构不再改。
import 'package:flutter/material.dart';

import '../core/breakpoints.dart';
import '../theme/app_tokens.dart';
import '../theme/theme_state.dart';
import 'fused_card.dart';
import 'kids_panel_frame.dart';
import 'player_card.dart';

/// 窄屏的内容最大宽度：`.app { max-width: 1180px }`（配合 `margin: 0 auto` 居中）。
///
/// 窄屏档 `.app { padding: 0 }`，所以整页盒与内容同宽，直接拿这个数当约束。
/// 桌面档铺满后不再有版心（见文件头）。
const double kMaxContentWidth = 1180;

/// 旧桌面档的外层边距：`padding: 24px 28px 28px`。
///
/// 音乐页 2026-11-30 起铺满窗口、不再用这条（卡片直贴四边）；这两个常量
/// 现在只剩「电台 / 休眠两页页头按同一套边距落位」的参照意义，别再往
/// `HomeLayout` 里加回去。
const EdgeInsets kDesktopPadding = EdgeInsets.fromLTRB(28, 24, 28, 28);

/// 旧满宽档外层边距：`padding: 28px 32px 32px`（电台 / 休眠两页仍按这档落位）。
const EdgeInsets kUltraPadding = EdgeInsets.fromLTRB(32, 28, 32, 32);

/// 窄屏外层边距：`padding: 0`。
///
/// 小屏（<900）现在「页面铺满」：React 侧把 `.app { padding: 16px 14px 14px }`
/// 改成了 `padding: 0`，同时 `.player { border: none; border-radius: 0 }`，
/// 边角交给外层容器（窗口 / 手机屏幕）去裁 —— 不再有「卡片套在窗口里」的
/// 双层留白。原来那句「底部留白：整张播放卡浮在页面里，底边圆角与边距都要
/// 露出来」随铺满作废，控制条自己补 30px 底内边距（见 [TransportBar]）。
const EdgeInsets kNarrowPadding = EdgeInsets.zero;

/// 桌面左列（列表面板）的固定宽度：`grid-template-columns: 400px minmax(0, 1fr)`。
const double kDesktopPanelWidth = 400;

/// 全屏（左列滑出）的时长与缓动：与 React `body.is-fullscreen` 那一组
/// `0.38s cubic-bezier(0.22, 1, 0.36, 1)` 同一口径 —— 两端「列表滑出 / 滑回」
/// 与「播放卡铺满」同时开始、同时结束。
const Duration kPanelSlideDuration = Duration(milliseconds: 380);
const Cubic kPanelSlideCurve = Cubic(0.22, 1, 0.36, 1);

/// 桌面：左列（面板）、右列（曲目区 + 控制区），两列同高。
class HomeLayout extends StatelessWidget {
  const HomeLayout({
    required this.header,
    required this.stage,
    required this.panel,
    required this.transport,
    this.radioBar,
    this.landscape,
    this.coverPath = '',
    this.frostLevel = 0,
    this.glassLevel = 1,
    this.kids = false,
    this.kidsPanelTone,
    this.fullscreen = false,
    this.onShowPanel,
    this.skin = AppSkin.classic,
    this.overlay,
    super.key,
  });

  final Widget header;
  final Widget stage;
  final Widget panel;
  final Widget transport;

  /// 小尺寸横屏的完整内容（左歌词、右封面，控制条在内部）。
  ///
  /// 非空且 [isHandsetLandscape] 成立时，整页只渲染它 —— 不挂列表面板、
  /// 不挂 `stage` / `transport`、也不接受 `overlay`（小横屏只有一个视图）。
  /// null 时保持原有两档结构（测试 / 纯展示）。
  final Widget? landscape;

  /// 迷你电台条（T31）：电台在后台放时，贴在控制条**正上方**的那一条。
  ///
  /// 位置刻意放在卡内最底、紧邻控制条：窄屏上它就是「播放器底部的一条迷你条」
  /// （与流媒体 App 的下栏同位），桌面则落在右列控制区上方 —— 两档都不需要
  /// 另起一行动骨架，卡还是同一张卡。[RadioBar] 自己在无当前台时返回空，
  /// 所以这里不必判空。
  final Widget? radioBar;

  /// 播放卡玻璃后垫的封面路径（React `.glass-frost` 用 `useCover(current)`）。
  /// 由 [HomePage] 注入；不传时为空串（纯展示 / 测试）。
  final String coverPath;

  /// 磨砂强度（ThemeState.frostLevel）；不传按 0（普通卡面）。
  final double frostLevel;

  /// 卡面不透明度（ThemeState.glassLevel）；融合卡整张底色的 alpha 缩放。
  final double glassLevel;

  /// 插画皮肤：桌面卡面圆角 26（React `skin-kids.css:131`），其余皮肤 24。
  final bool kids;

  /// 插画桌面左栏的浮动卡材质（`skin-kids.css` 3.1d 浅色 / 3.1h 暗色）。
  ///
  /// 非 null 时左列不再与播放卡共用融合卡：列宽仍按 400（= React 的
  /// `--panel-width`），里面是一张距左 / 上 / 下 20、右 18 的圆角卡（362×920），
  /// 中间那条竖线也撤掉。播放卡从 x=400 起，与 React 同一条分界。
  /// [KidsPanelTone.paper] 是浅色纸感，[KidsPanelTone.darkGlass] 是夜色玻璃，
  /// 两档几何完全一致。
  final KidsPanelTone? kidsPanelTone;

  /// 全屏（2026-12-09）：把左侧播放列表整块滑出去、播放卡铺满整卡。
  ///
  /// 只在**大屏**（≥1280）成立（React `useWideLayout` / `body.is-fullscreen`
  /// 那一族的同一条媒体查询）；低于这一档时即使传 true 也按普通两列渲染
  /// （`_fusedColumns` 里再判一次宽），避免 900~1279 把列表藏进一个没有开关的形态。
  ///
  /// 滑出的实现见 [fusedColumns] 里那段 [TweenAnimationBuilder]：列宽收到 0 +
  /// 面板右对齐硬裁，视觉上就是「列表从右往左滑出整卡」，退出全屏原路滑回。
  final bool fullscreen;

  /// 全屏时卡左缘那枚「播放列表」拉手的回调（React `.queue-handle`）。
  ///
  /// 列表整块滑出后，唯一的回程原本只有顶栏「退出全屏」；鼠标停在画面左侧
  /// 要横跨整屏去点。拉手与顶栏是同一个开关，点它把列表原路滑回。
  /// null（测试 / 纯展示）时不渲染。
  final VoidCallback? onShowPanel;

  /// 当前皮肤：只给左缘拉手挑纸面（`_PanelHandle` 不读 provider，
  /// 纯布局测试传默认的 classic 也能照常铺开）。
  final AppSkin skin;

  /// 盖住「曲目区 + 面板」的可选整块内容（T19 的全屏歌词页）。
  ///
  /// 只在**内容区**替换，不碰骨架：头部仍在上、`transport` 仍在卡内最底
  /// （原版 `App.tsx:1707` 是把 `<LyricsPage>` 与 `<Stage>` 二选一渲染，
  /// 控制条在两者之外、但**同在那张 `.player` 卡里**，所以切到歌词页时播放
  /// 控制既可见可操作、又不会多冒出一张卡）。
  ///
  /// 两档的替换范围不同，随各自骨架走，但都收进**同一张卡**：
  ///   - 桌面：替换整个 `Row`（左右两列一起让位），只剩一张融合卡，
  ///     卡内是 `歌词页 → 控制条`；**大屏（≥1280）例外** —— 左列把播放列表
  ///     放回来（`body.is-lyrics-page .panel`），卡内是 `列表 | 竖线 | 歌词页 → 控制条`；
  ///   - 窄屏：替换 `stage + panel`，那张 `.player` 卡里是 `歌词页 → 控制条`。
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final size = MediaQuery.sizeOf(context);
        final insets = MediaQuery.paddingOf(context);
        // 小尺寸横屏：唯一视图「左歌词、右封面」，由 HomePage 注入完整内容。
        // 这里刻意不挂列表面板 / stage / transport / overlay —— 小横屏没有
        // 第二个视图，也没有「简约 / 沉浸」可切（React `.app--landscape`）。
        final landscapeContent = landscape;
        if (landscapeContent != null &&
            isHandsetLandscape(size.width, size.height)) {
          return Stack(
            children: [
              Positioned.fill(
                child: PlayerCard(
                  coverPath: coverPath,
                  frostLevel: frostLevel,
                  glassLevel: glassLevel,
                  kids: kids,
                  radius: 0,
                  contentInsets: EdgeInsets.zero,
                  children: [Expanded(child: landscapeContent)],
                ),
              ),
              Positioned(
                top: insets.top + 8,
                right: insets.right + 10,
                child: header,
              ),
            ],
          );
        }
        final desktop = isDesktop(width);
        // 大屏档（≥1280）：沉浸模式把列表面板放回左列 ——
        // `body.is-lyrics-page .panel:not(.panel--sheet) { display: flex; grid-area: panel }`
        // 与 `--panel-width: clamp(300px, 26vw, 400px)` 那一档
        // （app.css:5003-5018）。窄屏 / 中等屏维持原样：歌词页独占整宽，
        // 列表靠控制条那颗入口唤出弹层。
        final wideLyrics = isWide(MediaQuery.sizeOf(context).width);
        // 全屏只在 ≥1280 成立（与 `wideLyrics` 同一条媒体查询，与 React
        // `useWideLayout` 一致）；小横屏在上面已经整页返回，走不到这里。
        final fullscreenActive = fullscreen && wideLyrics;
        // 公共字段不参与类型提升，先取到局部变量（`overlay != null` 之后才好用）。
        final overlay = this.overlay;
        // `.player`：曲目区与控制区合成一张卡（app.css:427-518）。两档都用它，
        // 差异只在「卡外还有没有一张常驻面板」。
        //
        // 窄屏铺满：`radius` 传 0，卡面只留玻璃底、边框与卡外投影一并去掉
        // （React `@media (max-width: 899px) { .player { border: none;
        // border-radius: 0 } }`）。
        //
        // [contentInsets] 是「卡面铺满、内容让位」的那一半：卡面（玻璃底 +
        // 渐变）一直铺到屏幕四边 —— 状态栏 / 手势条底下也是卡面，系统栏透明
        // 之后就看不到那条没被背景盖住的黑边；卡里的内容再按 insets 内缩，
        // 文字与按钮不会钻到系统栏下面。把 SafeArea 加在卡外做不到这一点：
        // 卡本身会被挤离屏幕顶边（那正是顶部那块黑色的来路）。
        Widget playerCard(
          Widget content, {
          EdgeInsets contentInsets = EdgeInsets.zero,
        }) => PlayerCard(
          coverPath: coverPath,
          frostLevel: frostLevel,
          glassLevel: glassLevel,
          kids: kids,
          radius: desktop ? (kids ? kKidsRadiusXl : kRadiusXl) : 0,
          contentInsets: contentInsets,
          children: [
            Expanded(child: content),
            ?radioBar,
            transport,
          ],
        );
        // 面板 + 竖线 + 播放卡：两张子卡同住在一张融合卡里，中间一条 1px 竖线
        // （`.panel::after` / [FusedDivider]）。简约模式左列固定 400，沉浸模式
        // 换成随视口伸缩的 clamp（见 [lyricsDockedPanelWidth]）。
        //
        // 全屏（2026-12-09）：这一行左边那段「面板 + 竖线」包进一个宽度会动的
        // 裁切盒 —— 列宽 400（歌词页是 clamp）→ 0，播放卡吃掉整卡。子树的宽度
        // 固定，盒子右对齐 + 硬裁：列宽收窄时露出的始终是面板的右缘那一段，
        // 内容整体往左走，看上去就是整块列表**从右往左**滑出；退出时原路滑回。
        // 与 React `grid-template-columns: 0` + `transform: translateX(-100%)`
        // 同一观感、同一 380ms / cubic-bezier(0.22, 1, 0.36, 1)。
        Widget fusedColumns({
          required double panelWidth,
          required Widget player,
        }) {
          // 插画浮动卡：列宽仍是实打实的 400（与 React `--panel-width` 同值），
          // 卡由 [KidsPanelFrame] 的 20 左 / 18 右边距在里面收出 362 —— 那 18
          // 不是白留的：Web 的 `.panel { width: calc(100% - 38px); margin: 20px
          // 18px 20px 20px }` 同样把它留在列内，播放卡仍从 400 起。
          //
          // 2026-12-10 修：这一列此前写成 `panelWidth - 18`（列宽 382、卡贴到
          // 382），播放卡因此左移 18、整卡宽 18。宽屏控制行是「左右等宽留白 +
          // 中间三键」，卡变宽 18 → 三键左移 9、贴左的模式键左移 18、贴右的
          // 音量不动，正是用户截图里量到的 18 / 9 / 0 三个偏移。
          final tone = kidsPanelTone;
          final columnWidth = panelWidth;
          final totalWidth = columnWidth + (tone != null ? 0 : 1);
          final collapsedWidth = fullscreenActive ? 0.0 : totalWidth;
          return Row(
            key: const Key('desktop-grid'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TweenAnimationBuilder<double>(
                key: const Key('desktop-panel-clip'),
                // begin 直接取当前目标：跨页切换（简约 ↔ 歌词）重建这棵树时
                // 不该再演一遍滑出；只有 end 变化（点全屏）才走动画。
                tween: Tween<double>(
                  begin: collapsedWidth,
                  end: collapsedWidth,
                ),
                duration: kPanelSlideDuration,
                curve: kPanelSlideCurve,
                // 子树不随帧重建，只重建外面这层裁切盒
                child: SizedBox(
                  width: totalWidth,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: columnWidth,
                        child: tone != null
                            ? KidsPanelFrame(tone: tone, child: panel)
                            : panel,
                      ),
                      if (tone == null) const FusedDivider(),
                    ],
                  ),
                ),
                builder: (context, clipWidth, child) => SizedBox(
                  width: clipWidth,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.centerRight,
                      minWidth: totalWidth,
                      maxWidth: totalWidth,
                      child: child,
                    ),
                  ),
                ),
              ),
              Expanded(child: player),
            ],
          );
        }

        // 桌面铺满（app.css「11.5 桌面铺满」，2026-11-30）：外层不再留边距，
        // 整页只有那张融合卡、贴满窗口四边（直角、无描边，形状交给窗口），
        // 顶栏那排按钮浮在卡片右上角 —— 上缘 12、右侧内侧 10，与小屏同一口径。
        // 从前桌面是「顶栏一行 + 下面一张卡 + 24/28/28 的外边距」，
        // 品牌区也在顶栏左侧；现在品牌整块不渲染（见 `header.dart`），
        // 顶栏只是卡上的一层浮标。
        // 从前这里还给左列铺过一层 `KidsListMist` 晨雾；用户 2026-12-09
        // 口径是「移除播放列表里的白色遮罩」，整层已经删掉 —— 桌面左列
        // 直接坐在插画上（文字转白的活由 [Panel] 里的 KidsClearScope 接）。
        final dockedWidth = wideLyrics
            ? lyricsDockedPanelWidth(MediaQuery.sizeOf(context).width)
            : 0.0;
        final card = overlay != null
            // 沉浸模式（完整歌词页）也只剩**一张卡**：歌词页与控制条
            // 同住在这张卡里，卡面 chrome（边框 / 圆角 / 玻璃底 /
            // 磨砂）由外层融合卡承担、与简约模式那张卡一模一样。
            //
            // 大屏（≥1280）左列把播放列表放回来 —— 1920 这类宽屏上
            // 歌词页原本两侧空出几百像素，列表放回左侧正好补上
            // （app.css:4980-5024）。歌词与控制条仍是右列那张
            // 播放卡里的两段，左列面板与它同住一张融合卡。
            ? FusedCard(
                coverPath: coverPath,
                frostLevel: frostLevel,
                glassLevel: glassLevel,
                kids: kids,
                radius: 0,
                bordered: false,
                child: wideLyrics
                    ? fusedColumns(
                        panelWidth: dockedWidth,
                        player: playerCard(overlay),
                      )
                    : playerCard(overlay),
              )
            // 双栏融合成一张卡：外层 [FusedCard] 画边框 / 圆角 / 玻璃底
            // / 磨砂，里面才是「面板 + 竖线 + 播放卡」，两张子卡各自
            // 只留内容（`FusedCardScope`）。宽度仍是面板固定 400、
            // 播放卡吃掉余量（`grid-template-columns: 400px 1px minmax(0,1fr)`）。
            : FusedCard(
                coverPath: coverPath,
                frostLevel: frostLevel,
                glassLevel: glassLevel,
                kids: kids,
                radius: 0,
                bordered: false,
                child: fusedColumns(
                  panelWidth: kDesktopPanelWidth,
                  player: playerCard(stage),
                ),
              );

        if (desktop) {
          final onShowPanel = this.onShowPanel;
          // 卡片铺满整屏，顶栏浮在它右上角。版心宽度那套（`contentMaxWidth()`
          // 的 1360 / 1680）只还在电台 / 休眠两页自己的页头里用 ——
          // 音乐页铺满后不再有「版心」。
          return Stack(
            children: [
              Positioned.fill(child: card),
              // 全屏时卡左缘的「播放列表」拉手（React `.queue-handle`）：
              // 列表整块滑出后，鼠标停在画面左侧就近也能点回来，不必再回
              // 顶栏找「退出全屏」。几何 / 动效与 React 同值（宽 30、竖排
              // 四字、380ms 同一条缓动），三套皮肤的纸面在 [_PanelHandle] 里。
              if (onShowPanel != null)
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _PanelHandle(
                      key: const Key('panel-handle'),
                      visible: fullscreenActive,
                      skin: skin,
                      onTap: onShowPanel,
                    ),
                  ),
                ),
              // app.css: `.app__header { position: absolute; top: 12px;
              // right: 0; padding: 0 10px }` —— 卡片铺满后它与视口同边。
              Positioned(top: 12, right: 10, child: header),
            ],
          );
        }

        // 窄屏：两种模式共用同一套 —— 卡片铺满整屏（歌词页的歌词与
        // 控制条也在这一张卡里），顶栏那颗 ⋯ 浮在卡片右上角。
        return Center(
          child: ConstrainedBox(
            // `.app { max-width: 1180px; margin: 0 auto }`（窄屏档）
            constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
            child: Stack(
              children: [
                Positioned.fill(
                  // 卡面铺满整屏（含系统栏底下），内容按 insets 内缩。
                  child: playerCard(overlay ?? stage, contentInsets: insets),
                ),
                // 顶栏贴视口右上角、右侧内侧 10px，纵向 = 安全区 + 12
                // （三页同一口径：按钮上缘 12、图标中心 28，与电台 / 休眠
                //   两页右上角那几颗同一条水平线；对译 app.css 小屏媒体块的
                //  `body:not(.is-lyrics-page) .app__header,
                //   body.is-lyrics-page .app__header { top: 12px;
                //   right: 0; padding: 0 10px }`）。
                Positioned(
                  top: insets.top + 12,
                  right: insets.right + 10,
                  child: header,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 全屏时卡左缘的「播放列表」拉手（React `.queue-handle`）。
///
/// 贴着卡左缘、垂直居中：上方是 Material `queue_music` 图标，下面竖排
/// 「播放列表」四个字（逐字正立，读起来像书脊上的一行字）。点一下与顶栏
/// 那颗「退出全屏」是同一个开关，列表按 380ms 原路滑回。
///
/// 只在全屏时可见 / 可点：其余时候整枚书签往左缩出去并让出点击与读屏，
/// 列表滑回时不会压在列表上面。纸面按三套皮肤各给一份色值 —— 与
/// `app.css` / `skin-kids.css` / `skin-sangmo.css` 的 `--qh-*` 同源。
class _PanelHandle extends StatefulWidget {
  const _PanelHandle({
    super.key,
    required this.visible,
    required this.skin,
    required this.onTap,
  });

  final bool visible;
  final AppSkin skin;
  final VoidCallback onTap;

  @override
  State<_PanelHandle> createState() => _PanelHandleState();
}

class _PanelHandleState extends State<_PanelHandle> {
  bool _hover = false;
  bool _focused = false;

  /// hover 或键盘聚焦都算「勾出来了」：整枚书签往卡里探 4px、图标换成强调色。
  bool get _active => _hover || _focused;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final dark = tokens.brightness == Brightness.dark;

    final Color bg;
    final Color bgHover;
    final Color line;
    final Color ink;
    final Color inkHover;
    final Color accent;
    if (widget.skin == AppSkin.kids) {
      if (dark) {
        // 插画夜色：深蓝玻璃 + 月光黄
        bg = const Color(0xB8141C34);
        bgHover = const Color(0xE0142440);
        line = const Color(0x24D6E6FF);
        ink = const Color(0x99E8F1FF);
        inkHover = const Color(0xFFF4F8FF);
        accent = const Color(0xFFFFD166);
      } else {
        // 插画日间：与左栏同一张白纸、同一颗玫粉
        bg = const Color(0xD1FFFDF7);
        bgHover = const Color(0xF2FFFFFF);
        line = const Color(0x1F16324F);
        ink = const Color(0x8C16324F);
        inkHover = const Color(0xFF16324F);
        accent = const Color(0xFFEF5A7C);
      }
    } else if (widget.skin == AppSkin.sangmo) {
      if (dark) {
        // 中国风夜色：墨签 + 朱砂
        bg = const Color(0xD1181614);
        bgHover = const Color(0xF0221F1C);
        line = const Color(0x24F3EFE8);
        ink = const Color(0x99F3EFE8);
        inkHover = const Color(0xFFF3EFE8);
        accent = const Color(0xFFD07C58);
      } else {
        // 中国风日间：宣纸签 + 朱砂
        bg = const Color(0xE6FBF8F3);
        bgHover = const Color(0xFFFFFDF8);
        line = const Color(0x29564A3A);
        ink = const Color(0x993D372E);
        inkHover = const Color(0xFF3D372E);
        accent = const Color(0xFFB0563A);
      }
    } else if (dark) {
      // 经典（深色霓虹）：比卡面亮一档的深灰，靠白描边与阴影浮起来
      bg = const Color(0xC71F2733);
      bgHover = const Color(0xEB2B3646);
      line = const Color(0x29FFFFFF);
      ink = const Color(0x99E9F1F7);
      inkHover = const Color(0xFFEEF6FB);
      accent = tokens.accent;
    } else {
      // 经典浅色：白纸 + 深墨
      bg = const Color(0xDBFAFBFD);
      bgHover = const Color(0xF2FFFFFF);
      line = const Color(0x2412263A);
      ink = const Color(0x8C12263A);
      inkHover = const Color(0xFF12263A);
      accent = tokens.accent;
    }

    final shadow = BoxShadow(
      color: dark ? const Color(0x66000000) : const Color(0x40173E60),
      blurRadius: _active ? 30 : 24,
      spreadRadius: -12,
      offset: const Offset(6, 10),
    );

    final body = Semantics(
      button: true,
      label: '显示播放列表',
      child: Tooltip(
        message: '显示播放列表',
        waitDuration: const Duration(milliseconds: 480),
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) => setState(() => _hover = value),
          onFocusChange: (value) => setState(() => _focused = value),
          canRequestFocus: widget.visible,
          borderRadius: const BorderRadius.horizontal(right: Radius.circular(16)),
          // 书签自己画 hover（探出 + 换色），不要 Material 的水波与底色
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            width: 30,
            padding: const EdgeInsets.fromLTRB(0, 14, 0, 18),
            transform: Matrix4.translationValues(_active ? 4 : 0, 0, 0),
            decoration: BoxDecoration(
              color: _active ? bgHover : bg,
              border: Border(
                top: BorderSide(color: line),
                right: BorderSide(color: line),
                bottom: BorderSide(color: line),
              ),
              borderRadius:
                  const BorderRadius.horizontal(right: Radius.circular(16)),
              boxShadow: [shadow],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.queue_music,
                  size: 18,
                  color: _active ? accent : ink,
                ),
                const SizedBox(height: 8),
                // 竖排逐字正立：与 CSS `writing-mode: vertical-rl` 同一读法
                for (final ch in const ['播', '放', '列', '表'])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      ch,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.1,
                        fontWeight: FontWeight.w500,
                        color: _active ? inkHover : ink,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    return IgnorePointer(
      ignoring: !widget.visible,
      child: ExcludeSemantics(
        excluding: !widget.visible,
        child: AnimatedOpacity(
          opacity: widget.visible ? 1 : 0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          child: AnimatedSlide(
            offset: widget.visible ? Offset.zero : const Offset(-1, 0),
            duration: const Duration(milliseconds: 300),
            curve: kPanelSlideCurve,
            child: body,
          ),
        ),
      ),
    );
  }
}
