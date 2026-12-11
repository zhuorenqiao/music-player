// lib/ui/drawer_menu.dart
//
// 一级抽屉菜单：添加音乐 / 清空播放列表 / 睡眠定时器 / 换肤 / 页面切换动画。
// 「添加音乐」再进一层二级抽屉，选「选择音频文件」或「选择整个文件夹」——
// 系统选择器没法一次同时选文件和目录，两个动作保留、一级只占一行。
// 「睡眠定时器」也进一层（2026-11-29 起音乐 / 电台 / 休眠三页的定时器入口都收进
// 各自的「更多」，页头与控制条不再挂闹钟）。
//
// **Web 端没有「选择整个文件夹」**：浏览器不给目录选择（`pickAudioFolder()`
// 在 Web 恒返回 null），那一行留着就是一颗点了没反应的死钮。所以 Web 上
// 「添加音乐」直接接选文件，不再进一层只剩一行的二级抽屉（箭头也一并去掉）。
//
// ---- 2026-12-01 改版（对齐参考截图的右侧设置抽屉）----
//   ┌──────────────────────────┐
//   │ 更多                  (×) │  ← `.drawer__head`：19px 标题 + 说明行 + 正圆关闭钮
//   │ 曲库、播放与外观          │
//   │ ┌──────────────────────┐ │
//   │ │ ⊕ 添加音乐            │ │  ← `MenuGroup`：一组一块 `--surface-2` 实卡圆角面，
//   │ │ ⌫ 清空播放列表（红）  │ │     组内行与行**不描边、不缝隙**（旧版一行一张小卡）
//   │ ├──────────────────────┤ │
//   │ │ ⏱ 睡眠定时器    剩余 › │ │  ← 二级入口：行尾一支 16px 细折线
//   │ │ ◐ 换肤              › │ │
//   │ │ ◎ 页面切换动画   (开关) │ │
//   │ └──────────────────────┘ │
//   └──────────────────────────┘
//
// 外观逐条对译 Web 端 `src/components/LibraryMenu.tsx` + `app.css`（`.menu-group` 一族）：
// 行高 58、左右 16 内边距、22px 图标位 / 21px 线性图标、15px 文案、
// 组卡 16 圆角 + 1px 描边、组间 12。
// 面板宽度是 `min(360px, 86vw)`（`.drawer__panel--narrow`）。
// 只画内容与二级抽屉的打开时序；遮罩、滑入、右滑收起在 `drawer_shell.dart` 里。
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/breakpoints.dart';
import '../state/sleep_timer_state.dart';
import '../theme/app_tokens.dart';
import '../state/page_anim_pref.dart';
import 'drawer_shell.dart';
import 'sleep_timer_button.dart' show SleepTimerIcon;
import 'sleep_timer_drawer.dart' show showSleepTimerDrawer;
import 'theme_drawer.dart' show showThemeDrawer;

// 遮罩色 / 菜单卡描边这两条原先住在这个文件里，现在挪进 `drawer_shell.dart`
// （定时器二级抽屉也要用）。这里照样转出去：`library_sheet.dart` 等老调用点
// 写的是 `import 'drawer_menu.dart' show scrimColor`，不用改。
export 'drawer_shell.dart' show menuCardBorder, menuCardColor, scrimColor;

/// 抽屉里的一个入口动作。
typedef MenuAction = Future<void> Function();

/// 右侧一级抽屉。宽度固定 [width]，屏幕更窄时按 `86vw` 收。
class DrawerMenu extends StatelessWidget {
  const DrawerMenu({
    required this.onAddFiles,
    required this.onAddFolder,
    required this.onClear,
    this.showLibraryActions = true,
    this.showSleepTimer = false,
    this.showFolderImport = !kIsWeb,
    super.key,
  });

  final MenuAction onAddFiles;
  final MenuAction onAddFolder;
  final MenuAction onClear;

  /// 是否展示「添加音乐 / 清空播放列表」两条曲库操作。
  /// 电台 / 休眠页传 false：那两页只留「睡眠定时器 + 换肤」，不掺音乐曲库的动作。
  final bool showLibraryActions;

  /// 是否展示「睡眠定时器」入口。
  ///
  /// 2026-11-29 起三页（音乐 / 电台 / 休眠）都传 true：定时器全站只从「更多」进，
  /// 页头与控制条都不再挂那颗闹钟。
  final bool showSleepTimer;

  /// 是否提供「选择整个文件夹」入口。Web 恒为 false（见文件头）：
  /// 那种平台上「添加音乐」直接选中文件，不弹二级抽屉。
  final bool showFolderImport;

  /// 一级菜单档位宽度：Web `.drawer__panel--narrow` 是 `min(360px, 86vw)`。
  static const double width = 360;

  @override
  Widget build(BuildContext context) {
    // 开关按屏档分别记值：抽屉里这一行显示**当前档**的值（<900 小屏档 / >=900
    // 大屏档），点了也只改当前那档。与 React 的 LibraryMenu 同一套判断。
    final isWide = isDesktop(MediaQuery.sizeOf(context).width);
    // 计时中行尾要显示剩余 mm:ss；纯展示环境里没挂这份状态时按「未启用」处理。
    final timer = context.watch<SleepTimerState?>();
    return DrawerPanel(
      baseWidth: width,
      viewportFraction: 0.86,
      title: '更多',
      hint: showLibraryActions ? '曲库、播放与外观' : '播放与外观',
      closeLabel: '关闭菜单',
      // `.menu-groups { gap: 12px }`：组与组之间 12
      gap: 12,
      onClose: () => Navigator.of(context).maybePop(),
      children: [
        // 曲库操作只在音乐页出现：电台页是另一条音频链路，那页的「更多」
        // 只负责换肤 / 定时器，避免收听中被「清空播放列表」误导。
        if (showLibraryActions)
          MenuGroup(
            index: 0,
            children: [
              // 「添加音乐」是二级抽屉：里面再选音频文件 / 整个文件夹。
              // 浏览器与移动端的系统选择器都没法一次同时选文件和目录，所以
              // 两个动作保留，但一级菜单只占一行。
              // Web 上没有文件夹那一项，二级抽屉只剩一行，就把选文件直接挂在
              // 这一行（不留箭头 —— 点了不再有下一层）。
              if (showFolderImport)
                MenuRow(
                  iconWidget: const AddMusicIcon(),
                  label: '添加音乐',
                  sub: true,
                  onTap: () => _closeAnd(context, () => _openAdd(context)),
                )
              else
                MenuRow(
                  iconWidget: const AddMusicIcon(),
                  label: '添加音乐',
                  onTap: () => _closeAnd(context, onAddFiles),
                ),
              MenuRow(
                iconWidget: const TrashIcon(),
                label: '清空播放列表',
                danger: true,
                onTap: () => _confirmClear(context),
              ),
            ],
          ),
        // 播放与外观：定时器 / 换肤（二级抽屉）+ 页面切换动画（开关）
        MenuGroup(
          index: 1,
          children: [
            // 睡眠定时器：与「换肤」同一套二级时序（先收一级、等它收完再弹二级）。
            // 计时中行尾显示剩余 mm:ss —— 入口搬进菜单后，这是全页唯一能一眼看到
            // 倒计时的地方。
            if (showSleepTimer)
              MenuRow(
                key: const Key('menu-sleep-timer'),
                iconWidget: SleepTimerIcon(
                  size: 21,
                  color: context.tokens.text,
                ),
                label: '睡眠定时器',
                sub: true,
                value: timer != null && timer.running
                    ? '剩余 ${timer.remainingText}'
                    : null,
                onTap: () => _closeAnd(context, () => _openSleepTimer(context)),
              ),
            MenuRow(
              icon: Icons.palette_outlined,
              label: '换肤',
              sub: true,
              // 换肤是二级抽屉：先收一级再弹二级（与 LibraryMenu 的二级入口同序）——
              // 两层叠着会让 Esc/遮罩语义变糊。
              onTap: () => _closeAnd(context, () => _openTheme(context)),
            ),
            // 页面切换动画：进 / 出电台、休眠页时，新页铺不铺那个圆。
            // 两档都缺省开（大屏也播，觉得拖沓的人自己关掉）；三页的「更多」里都有
            // 它（含 showLibraryActions: false 的电台 / 休眠页）—— 这三页之间都能切。
            MenuToggleRow(
              label: '页面切换动画',
              value: PageAnimPref.listenable(isWide: isWide),
              onToggle: () => PageAnimPref.toggle(isWide: isWide),
            ),
          ],
        ),
      ],
    );
  }

  /// 先收抽屉再执行：选择器弹在抽屉之上、回来时抽屉已经不在，避免叠两层。
  Future<void> _closeAnd(BuildContext context, MenuAction action) {
    _close(context);
    return action();
  }

  /// 打开二级抽屉：先等一级抽屉**真的收完**再弹，两级遮罩叠着会互相吞
  /// Esc / 遮罩点击。
  ///
  /// 这里不能用固定延时去猜。抽屉收起动画 240ms，`pop` 一结束它的 Element 就
  /// 被拆掉；以前写的是「等 260ms 再用一级抽屉的 context 弹」，只要路由先拆完
  /// （真机稳定帧率下就是这样），计时器回来时 `context.mounted == false`，直接
  /// return —— 用户看到的就是「抽屉收起来了，二级抽屉没出来」。
  ///
  /// 现在改成两件确定性的事：
  /// 1. 等 `ModalRoute.completed`，也就是这条抽屉路由自己播完收起动画；
  /// 2. 用 `NavigatorState` 的 context 去弹（路由层，抽屉收起后依然在树上，
  ///    且仍在 MultiProvider / Theme 之下，`context.tokens` 与
  ///    `context.watch<ThemeState>()` 都照常可用）。
  Future<void> _openSubDrawer(
    BuildContext context,
    void Function(BuildContext host) show,
  ) async {
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (route != null) {
      await route.completed;
    }
    final host = navigator.context;
    if (!host.mounted) return;
    show(host);
  }

  Future<void> _openTheme(BuildContext context) =>
      _openSubDrawer(context, showThemeDrawer);

  Future<void> _openSleepTimer(BuildContext context) =>
      _openSubDrawer(context, showSleepTimerDrawer);

  Future<void> _openAdd(BuildContext context) => _openSubDrawer(
    context,
    (host) => showAddDrawer(
      host,
      onAddFiles: onAddFiles,
      onAddFolder: onAddFolder,
      showFolderImport: showFolderImport,
    ),
  );

  void _close(BuildContext context) {
    Navigator.of(context).maybePop();
  }

  /// 清空是破坏性操作：先问一句，确认了才交给状态层。
  Future<void> _confirmClear(BuildContext context) async {
    final tokens = context.tokens;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: scrimColor(tokens),
      builder: (dialogContext) => AlertDialog(
        backgroundColor: tokens.sheetA,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusLg),
          side: BorderSide(color: tokens.borderStrong),
        ),
        title: Text(
          '确定清空播放列表吗？',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: tokens.text,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            style: TextButton.styleFrom(
              foregroundColor: tokens.textDim,
              minimumSize: const Size(0, 36),
            ),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: tokens.danger,
              foregroundColor: tokens.dangerInk,
              minimumSize: const Size(0, 36),
            ),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    _close(context);
    await onClear();
  }
}

/// 「添加音乐」二级抽屉：只保留一个一级入口，进去再选文件或文件夹。
///
/// 为什么不直接合并成一次点击：系统选择器没有能同时选择文件和目录的对话框，
/// 文件多选与目录选择是两个互斥的入口；拆成二级既能只占一行菜单，也不会把
/// 任一导入方式藏掉。宽度、行高、图标位与一级抽屉完全相同，保持像素级一致。
///
/// Web 上 [showFolderImport] 为 false：这时二级抽屉根本不会被打开（一级
/// 「添加音乐」直接选文件），这里仍按开关裁掉文件夹那一行，避免别的调用点
/// 误开时露出死钮。
class AddDrawer extends StatelessWidget {
  const AddDrawer({
    required this.onAddFiles,
    required this.onAddFolder,
    this.showFolderImport = !kIsWeb,
    super.key,
  });

  final MenuAction onAddFiles;
  final MenuAction onAddFolder;

  /// 是否画「选择整个文件夹」那一行（Web 上为 false）。
  final bool showFolderImport;

  /// 与一级抽屉同宽：Web 两个抽屉都走 `.drawer__panel--narrow`。
  static const double width = DrawerMenu.width;

  @override
  Widget build(BuildContext context) {
    return DrawerPanel(
      baseWidth: width,
      viewportFraction: 0.86,
      title: '添加音乐',
      hint: showFolderImport ? '选择音频文件，或导入整个文件夹' : '从设备中多选音频文件',
      closeLabel: '关闭添加音乐',
      gap: 12,
      onClose: () => Navigator.of(context).maybePop(),
      children: [
        MenuGroup(
          index: 0,
          children: [
            MenuRow(
              icon: Icons.add,
              label: '选择音频文件',
              onTap: () => _closeAnd(context, onAddFiles),
            ),
            if (showFolderImport)
              MenuRow(
                icon: Icons.folder_open,
                label: '选择整个文件夹',
                onTap: () => _closeAnd(context, onAddFolder),
              ),
          ],
        ),
      ],
    );
  }

  /// 先收抽屉再执行：选择器弹在抽屉之上、回来时抽屉已经不在，避免叠两层。
  Future<void> _closeAnd(BuildContext context, MenuAction action) {
    Navigator.of(context).maybePop();
    return action();
  }
}

/// 打开「添加音乐」二级抽屉。时序与 [DrawerMenu] 的换肤入口同一套：
/// 一级抽屉收起完成后再弹，避免两层遮罩互相吞 Esc / 点击。
void showAddDrawer(
  BuildContext context, {
  required MenuAction onAddFiles,
  required MenuAction onAddFolder,
  bool showFolderImport = !kIsWeb,
}) {
  showDrawerRoute<void>(
    context,
    barrierLabel: '关闭添加音乐',
    baseWidth: AddDrawer.width,
    viewportFraction: 0.86,
    drawer: AddDrawer(
      onAddFiles: onAddFiles,
      onAddFolder: onAddFolder,
      showFolderImport: showFolderImport,
    ),
  );
}

/// 菜单分组卡（`.menu-group`）：一组入口收在同一块 `--surface-2` 圆角面里。
///
/// 组内行与行之间**没有描边、没有缝隙** —— 旧版是一行一张带描边的小卡，
/// 一屏看下来像一串浮起来的按钮；参考截图的设置列表是「一张卡里排若干行」。
///
/// 卡面必须**实**（2026-12-09）：玻璃抽屉 + 半透明卡是两层透明叠着，背后插画
/// 会在卡面里再糊一遍，浅色主题下就是一块发灰的脏板。旧版读 `--tint-1`
/// （4.5% 深色薄纱）正是用户截图里那两块的来历；现在读主题自己的「卡面」
/// `--surface-2`（浅色近白实卡 / 深色 7.5% 提亮面），再用一层向下的浅投影
/// 把卡从玻璃上抬起来。
///
/// [index] 只用于入场错峰：第 2 组比第 1 组晚 40ms 浮上来（Web 用
/// `.menu-group:nth-child(2) { animation-delay: .05s }`）。
class MenuGroup extends StatelessWidget {
  const MenuGroup({required this.children, this.index = 0, super.key});

  final List<Widget> children;
  final int index;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final paper = tokens.name == 'kids-light';
    final delay = Duration(milliseconds: 40 * index);
    final total = const Duration(milliseconds: 420) + delay;
    final radius = BorderRadius.circular(paper ? 14 : 16);
    // `.menu-group { box-shadow: 0 10px 24px -20px rgba(8,18,28,.45) }`
    final shadows = paper
        ? const [
            BoxShadow(
              color: Color(0x30143C64),
              offset: Offset(0, 8),
              blurRadius: 18,
              spreadRadius: -18,
            ),
          ]
        : const [
            BoxShadow(
              color: Color(0x7308121C),
              offset: Offset(0, 10),
              blurRadius: 24,
              spreadRadius: -20,
            ),
          ];
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: total,
      // 前 40ms×index 停在 0，之后 420ms 走完（等价于 CSS 的 animation-delay）
      curve: Interval(
        delay.inMilliseconds / total.inMilliseconds,
        1,
        curve: Curves.easeOutCubic,
      ),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 12 * (1 - t)),
          child: child,
        ),
      ),
      // 2026-12-11 修（用户「这 2 个区块下面有个黑色的底色」）：投影必须先
      // **挖掉卡自己那块圆角**再画。旧版把 `boxShadow` 挂在 `Container` 的
      // `decoration` 上、又开了 `clipBehavior`，Container 是「先 DecoratedBox
      // 再 ClipPath」——阴影被裁进卡的内侧，`-20` 的内缩正好在卡底压出一条
      // 20~40px 的暗带（夜色皮肤下实测卡底比卡顶暗 15 级）。CSS 的
      // `box-shadow` 只画在边框盒之外，所以 React 那张卡是均匀的。
      child: Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          Positioned.fill(
            child: _MenuCardShadowRing(radius: radius, shadow: shadows),
          ),
          ClipRRect(
            borderRadius: radius,
            child: DecoratedBox(
              decoration: BoxDecoration(
                // 卡面半透明：插画 40% 白纸片 / 经典·中国风浅色 50% 白 /
                // 中国风夜色 50% 墨 / 经典·插画夜色 7.5~11% 提亮面（见 `menuCardColor`）。
                color: menuCardColor(tokens),
                borderRadius: radius,
                border: Border.all(
                  color: paper
                      ? const Color(0x1716324F)
                      : menuCardBorder(tokens),
                ),
              ),
              child: Padding(
                // Web 的 1px 描边在 border-box 内占掉子行宽；Flutter 的
                // `BoxDecoration` 只画线不占位（旧版靠 `Container` 自动把
                // `decoration.padding` 补成 1px 内缩），这里显式补回 1px，
                // 行左右缘才与 React 同一条线。
                padding: const EdgeInsets.all(1),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 菜单卡的投影圈：只画在圆角矩形**之外**。
///
/// 与 `kids_panel_frame.dart` 里 `_PanelShadowRing` 同一套做法：外扩一大圈、
/// 再用 `PathFillType.evenOdd` 挖掉卡自己那块圆角（`Path.combine` 在 CanvasKit
/// 上会退回 winding，洞会被填回去）。
class _MenuCardShadowRing extends StatelessWidget {
  const _MenuCardShadowRing({required this.radius, required this.shadow});

  final BorderRadius radius;
  final List<BoxShadow> shadow;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ClipPath(
        clipper: _OutsideMenuCardClipper(radius),
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: radius, boxShadow: shadow),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _OutsideMenuCardClipper extends CustomClipper<Path> {
  const _OutsideMenuCardClipper(this.radius);

  final BorderRadius radius;

  @override
  Path getClip(Size size) {
    final Rect box = Offset.zero & size;
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(box.inflate(120))
      ..addRRect(radius.toRRect(box));
  }

  @override
  bool shouldReclip(_OutsideMenuCardClipper oldDelegate) =>
      oldDelegate.radius != radius;
}

/// 菜单行（`.menu-row`）：58px 一行，22px 图标位 + 15px 文案。一级和二级抽屉共用。
///
/// 三档变体与 CSS 一一对应：
///   · 默认：整行透明，hover 才铺一层 `--tint-2`；
///   · [danger]：整行字色 / 图标色换 `--danger`，hover 铺 `--danger-soft`
///     （清空播放列表）；
///   · [sub]：右侧补一支 16px 折线箭头（`.menu-row__chevron`），提示还能再点进去。
class MenuRow extends StatelessWidget {
  const MenuRow({
    this.icon,
    this.iconWidget,
    required this.label,
    required this.onTap,
    this.danger = false,
    this.sub = false,
    this.value,
    super.key,
  }) : assert(icon != null || iconWidget != null, '菜单行要么给 IconData，要么给自绘图标');

  final IconData? icon;

  /// 自绘图标（定时器那颗闹钟要跟 React 的 SVG 逐像素一致，Material 里没有同款）。
  /// 给了它就盖过 [icon]。
  final Widget? iconWidget;

  final String label;
  final MenuAction onTap;
  final bool danger;

  /// 二级入口：行尾画一支指向右侧的细箭头。
  final bool sub;

  /// 行尾的次要读数（定时器行显示「剩余 mm:ss」，Web 是 `.menu-row__value`）。
  /// 给了它就跟在标题后面、靠右排；箭头各留各的位。
  final String? value;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final paper = tokens.name == 'kids-light';
    // 纸卡上的「清空」仍保留警示红，但不跳成另一颗红：和左栏一样收进玫粉族，
    // 避免右侧出现第二种强调色。
    final color = danger
        ? (paper ? const Color(0xFFE8466D) : tokens.danger)
        : tokens.text;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        overlayColor: WidgetStatePropertyAll<Color>(
          danger
              ? (paper ? const Color(0x1AEF5A7C) : tokens.dangerSoft)
              : (paper ? const Color(0x61FFFFFF) : tokens.tint1),
        ),
        child: Container(
          constraints: const BoxConstraints(minHeight: 58),
          // `.menu-row { padding: 9px 16px }`（纸卡 14px）
          padding: EdgeInsets.symmetric(
            horizontal: paper ? 14 : 16,
            vertical: 9,
          ),
          child: Row(
            children: [
              // `.menu-row__icon`：22px 图标位、21px 线性图标，直接落在卡面上
              SizedBox(
                width: 22,
                height: 22,
                child: Center(
                  // 自绘图标自己画描边色，`danger: true` 时统一染成 danger
                  // （CSS 的 `.menu-row--danger` 是 `color: var(--danger)` + `currentColor` 描边，
                  //  自绘图标不改色就会跟 React 端一红一白）。
                  child: iconWidget == null
                      ? Icon(icon, size: 21, color: color)
                      : (danger
                            ? ColorFiltered(
                                colorFilter: ColorFilter.mode(
                                  color,
                                  BlendMode.srcIn,
                                ),
                                child: iconWidget!,
                              )
                            : iconWidget!),
                ),
              ),
              SizedBox(width: paper ? 12 : 14),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: paper ? 14.5 : 15,
                    // CSS `font-weight: 500`
                    fontWeight: FontWeight.w500,
                    letterSpacing: paper ? 0.145 : 0.15,
                    color: color,
                  ),
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 8),
                Text(
                  value!,
                  maxLines: 1,
                  // 12.5px `--text-dim`、等宽数字：mm:ss 每秒跳动时行宽不抖
                  //（Web `.menu-row__value`）。
                  style: TextStyle(
                    fontSize: paper ? 11.5 : 12.5,
                    color: paper ? const Color(0x9916324F) : tokens.textDim,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (sub) ...[
                const SizedBox(width: 10),
                _MenuChevron(paper: paper),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// `.menu-row__chevron`：24 视口里的 `M9.5 5.5 L16 12 L9.5 18.5`，1.8 描边，画成 16px。
class _MenuChevron extends StatelessWidget {
  const _MenuChevron({this.paper = false});

  final bool paper;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final color = paper ? const Color(0x7516324F) : tokens.textFaint;
    return SizedBox(
      width: 16,
      height: 16,
      child: CustomPaint(painter: _ChevronPainter(color)),
    );
  }
}

class _ChevronPainter extends CustomPainter {
  const _ChevronPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final path = Path()
      ..moveTo(9.5 * s, 5.5 * s)
      ..lineTo(16 * s, 12 * s)
      ..lineTo(9.5 * s, 18.5 * s);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8 * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ChevronPainter oldDelegate) => oldDelegate.color != color;
}

/// 开关行（Web `.menu-row--switch`）：整行都可点，右侧一枚 36×20 的开关。
///
/// 与按钮行同规格（58 行高 / 22px 图标位 / 15px 文案），只是行尾换成开关，
/// 而不是箭头或红字。整行当热区是故意的：iOS 那种「只能戳开关本体」的 36×20
/// 目标太小，手指一点就偏。
class MenuToggleRow extends StatelessWidget {
  const MenuToggleRow({
    required this.label,
    required this.value,
    required this.onToggle,
    this.icon,
    super.key,
  });

  final String label;

  /// 开关状态：直接传 [PageAnimPref.enabled] 这类可监听值，翻转后自动重画。
  final ValueListenable<bool> value;

  final VoidCallback onToggle;

  /// 图标默认是「圆环 + 圆心一点」（对译 React `RevealIcon`）。
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final paper = tokens.name == 'kids-light';
    return ValueListenableBuilder<bool>(
      valueListenable: value,
      builder: (context, on, _) => Semantics(
        toggled: on,
        label: label,
        excludeSemantics: true,
        onTap: onToggle,
        child: InkWell(
          onTap: onToggle,
          overlayColor: WidgetStatePropertyAll<Color>(
            paper ? const Color(0x61FFFFFF) : tokens.tint1,
          ),
          child: Container(
            constraints: const BoxConstraints(minHeight: 58),
            padding: EdgeInsets.symmetric(
              horizontal: paper ? 14 : 16,
              vertical: 9,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Center(
                    child:
                        icon ??
                        SizedBox(
                          width: 21,
                          height: 21,
                          child: CustomPaint(
                            painter: _RevealIconPainter(tokens.text),
                          ),
                        ),
                  ),
                ),
                SizedBox(width: paper ? 12 : 14),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: paper ? 14.5 : 15,
                      fontWeight: FontWeight.w500,
                      letterSpacing: paper ? 0.145 : 0.15,
                      color: tokens.text,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _MiniSwitch(on: on, paper: paper),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 开关本体：36×20、圆角 999、1px 描边、14px 圆钮。
///
/// 逐项对译 Web `.menu-row__switch` / `.menu-row__knob`：描边占 1px，钮离外沿
/// 3px —— 关在左（3..17），开在右（19..33），两端留白完全对称。
class _MiniSwitch extends StatelessWidget {
  const _MiniSwitch({required this.on, this.paper = false});

  final bool on;
  final bool paper;

  static const Duration _slide = Duration(milliseconds: 180);

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final accent = paper ? const Color(0xFFEF5A7C) : tokens.accent;
    final accentSoft = paper ? const Color(0x24EF5A7C) : tokens.accentSoft;
    final accentLine = paper ? const Color(0x7AEF5A7C) : tokens.accentLine;
    final border = paper ? const Color(0x1F16324F) : tokens.border;
    return AnimatedContainer(
      duration: _slide,
      curve: Curves.easeOut,
      width: 36,
      height: 20,
      decoration: BoxDecoration(
        color: on
            ? accentSoft
            : (paper ? const Color(0x57FFFFFF) : tokens.tint1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: on ? accentLine : border),
      ),
      child: AnimatedAlign(
        duration: _slide,
        curve: Curves.easeOut,
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: AnimatedContainer(
            duration: _slide,
            curve: Curves.easeOut,
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: on
                  ? accent
                  : (paper ? const Color(0x6B16324F) : tokens.textFaint),
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}

/// React `RevealIcon` 的等价物：24 视口里 r=7.4 的圆环 + 圆心 r=1.5 的实心点
/// （「从一点长成一个圆」）。描边 1.7 按实际尺寸等比缩放。
class _RevealIconPainter extends CustomPainter {
  const _RevealIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final center = Offset(12 * s, 12 * s);
    canvas.drawCircle(
      center,
      7.4 * s,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7 * s,
    );
    canvas.drawCircle(center, 1.5 * s, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_RevealIconPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 生成「往曲库里加一首」的加号图标（React `AddMusicIcon`：24 视口里 r=8.4 的圆
/// 加一条 8.2..15.8 的十字），Material 的 `Icons.add_circle_outline` 线条太细、
/// 圆太大，逐像素对不上，所以这里自己画。
class AddMusicIcon extends StatelessWidget {
  const AddMusicIcon({this.size = 21, this.color, super.key});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _AddMusicPainter(color ?? context.tokens.text),
      ),
    );
  }
}

class _AddMusicPainter extends CustomPainter {
  const _AddMusicPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(Offset(12 * s, 12 * s), 8.4 * s, paint);
    canvas.drawLine(Offset(12 * s, 8.2 * s), Offset(12 * s, 15.8 * s), paint);
    canvas.drawLine(Offset(8.2 * s, 12 * s), Offset(15.8 * s, 12 * s), paint);
  }

  @override
  bool shouldRepaint(_AddMusicPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// React `TrashIcon` 的等价物：桶盖 + 提手 + 桶身三笔（`M4 7h16M9 7V5h6v2M6 7l1 13h10l1-13`）。
/// Material 的 `delete_outline` 多了内壁竖线与圆角，21px 下能看出不是同一枚。
class TrashIcon extends StatelessWidget {
  const TrashIcon({this.size = 21, this.color, super.key});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _TrashPainter(color ?? context.tokens.text)),
    );
  }
}

class _TrashPainter extends CustomPainter {
  const _TrashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawLine(Offset(4 * s, 7 * s), Offset(20 * s, 7 * s), paint);
    canvas.drawPath(
      Path()
        ..moveTo(9 * s, 7 * s)
        ..lineTo(9 * s, 5 * s)
        ..lineTo(15 * s, 5 * s)
        ..lineTo(15 * s, 7 * s),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(6 * s, 7 * s)
        ..lineTo(7 * s, 20 * s)
        ..lineTo(17 * s, 20 * s)
        ..lineTo(18 * s, 7 * s),
      paint,
    );
  }

  @override
  bool shouldRepaint(_TrashPainter oldDelegate) => oldDelegate.color != color;
}
