// lib/ui/drawer_menu.dart
//
// 一级抽屉菜单：添加音乐 / 清空播放列表 / 睡眠定时器 / 换肤 四个入口。
// 「添加音乐」再进一层二级抽屉，选「选择音频文件」或「选择整个文件夹」——
// 系统选择器没法一次同时选文件和目录，两个动作保留、一级只占一行。
// 「睡眠定时器」也进一层（2026-11-29 起音乐 / 电台 / 休眠三页的定时器入口都收进
// 各自的「更多」，页头与控制条不再挂闹钟）。
//
// **Web 端没有「选择整个文件夹」**：浏览器不给目录选择（`pickAudioFolder()`
// 在 Web 恒返回 null，`audio_filter_scan_web.dart` 也没有可枚举的目录树），
// 那一行留着就是一颗点了没反应的死钮。所以 Web 上「添加音乐」直接接选文件，
// 不再进一层只剩一行的二级抽屉（箭头也一并去掉）。
// 外观逐条对译 Web 端 `src/components/LibraryMenu.tsx` + `app.css:3488-3560`：
//
//   ┌────────────────────────┐
//   │ ● 更多            (×)  │  ← `.drawer__head`：点题圆点 + 16px 标题 + 正圆关闭钮
//   │ [＋] 添加音乐      ›    │  ← `.menu-row--sub`：进二级选文件 / 文件夹
//   │ [▤] 清空播放列表   (红) │  ← `.menu-row--danger`
//   │ [⏰] 睡眠定时器     ›    │  ← 二级抽屉（`showSleepTimer` 时才有；计时中行尾显示剩余）
//   │ [◐] 换肤           ›    │  ← `.menu-row--sub`
//   └────────────────────────┘
//
// 面板宽度是 `min(288px, 82vw)`（`.drawer__panel--narrow`），比换肤那档窄一档。
// 只画内容与二级抽屉的打开时序；遮罩、滑入动画在 `more_menu.dart` 的宿主里。
// 三个回调都由调用方注入，测试不碰 file_picker。
import 'dart:math' as math;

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
export 'drawer_shell.dart' show menuCardBorder, scrimColor;

/// 抽屉里的一个入口动作。
typedef MenuAction = Future<void> Function();

/// 右侧一级抽屉。宽度固定 [width]，屏幕更窄时按 `82vw` 收。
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

  /// 一级菜单档位宽度：Web `.drawer__panel--narrow` 是 `min(288px, 82vw)`。
  static const double width = 288;

  @override
  Widget build(BuildContext context) {
    // 开关按屏档分别记值：抽屉里这一行显示**当前档**的值（<900 小屏档 / >=900
    // 大屏档），点了也只改当前那档。与 React 的 LibraryMenu 同一套判断。
    final isWide = isDesktop(MediaQuery.sizeOf(context).width);
    // 计时中行尾要显示剩余 mm:ss；纯展示环境里没挂这份状态时按「未启用」处理。
    final timer = context.watch<SleepTimerState?>();
    return DrawerPanel(
      baseWidth: width,
      viewportFraction: 0.82,
      title: '更多',
      closeLabel: '关闭菜单',
      // `.menu-list { display: flex; flex-direction: column; gap: 8px }`
      gap: 8,
      onClose: () => Navigator.of(context).maybePop(),
      children: [
        // 曲库操作只在音乐页出现：电台页是另一条音频链路，那页的「更多」
        // 只负责换肤，避免收听中被「清空播放列表」误导。
        if (showLibraryActions) ...[
          // 「添加音乐」是二级抽屉：里面再选音频文件 / 整个文件夹。
          // 浏览器与移动端的系统选择器都没法一次同时选文件和目录，所以
          // 两个动作保留，但一级菜单只占一行。
          // Web 上没有文件夹那一项，二级抽屉只剩一行，就把选文件直接挂在
          // 这一行（不留箭头 —— 点了不再有下一层）。
          if (showFolderImport)
            MenuRow(
              icon: Icons.add,
              label: '添加音乐',
              sub: true,
              onTap: () => _closeAnd(context, () => _openAdd(context)),
            )
          else
            MenuRow(
              icon: Icons.add,
              label: '添加音乐',
              onTap: () => _closeAnd(context, onAddFiles),
            ),
          MenuRow(
            icon: Icons.delete_outline,
            label: '清空播放列表',
            danger: true,
            onTap: () => _confirmClear(context),
          ),
        ],
        // 睡眠定时器：与「换肤」同一套二级时序（先收一级、等它收完再弹二级）。
        // 计时中行尾显示剩余 mm:ss —— 入口搬进菜单后，这是全页唯一能一眼看到
        // 倒计时的地方。
        if (showSleepTimer)
          MenuRow(
            key: const Key('menu-sleep-timer'),
            iconWidget: SleepTimerIcon(
              size: 17,
              color: context.tokens.accentLight,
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
        // 小屏档缺省开、大屏档缺省关（大屏也可以自己打开）；三页的「更多」里都有
        // 它（含 showLibraryActions: false 的电台 / 休眠页）—— 这三页之间都能切。
        MenuToggleRow(
          label: '页面切换动画',
          value: PageAnimPref.listenable(isWide: isWide),
          onToggle: () => PageAnimPref.toggle(isWide: isWide),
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
/// 任一导入方式藏掉。宽度、行高、图标托与一级抽屉完全相同，保持像素级一致。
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
      viewportFraction: 0.82,
      title: '添加音乐',
      hint: showFolderImport ? '选择音频文件，或导入整个文件夹' : '从设备中多选音频文件',
      closeLabel: '关闭添加音乐',
      gap: 8,
      onClose: () => Navigator.of(context).maybePop(),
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
  final tokens = context.tokens;
  showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭添加音乐',
    barrierColor: scrimColor(tokens),
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (context, animation, secondaryAnimation) => SafeArea(
      minimum: const EdgeInsets.all(kDrawerMargin),
      child: Align(
        alignment: Alignment.topRight,
        child: AddDrawer(
          onAddFiles: onAddFiles,
          onAddFolder: onAddFolder,
          showFolderImport: showFolderImport,
        ),
      ),
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

/// 菜单行（`.menu-row`）：54px 小卡，34px 图标托 + 14px 文案。一级和二级抽屉共用。
///
/// 三档变体与 CSS 一一对应：
///   · 默认：`--tint-1` 底 + 1px 描边（[menuCardBorder]），图标托 `--accent-soft`
///     / 图标 `--accent-light`；
///   · [danger]：整行字色 `--danger`，图标托换 `--danger-soft`（清空播放列表）；
///   · [sub]：右侧补一个 6px 小箭头（`.menu-row--sub::after`），提示还能再点进去。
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

  /// 二级入口：行尾画一颗指向右侧的小箭头。
  final bool sub;

  /// 行尾的次要读数（定时器行显示「剩余 mm:ss」，Web 是 `.menu-row__value`）。
  /// 给了它就跟在标题后面、靠右排；箭头各留各的位。
  final String? value;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final color = danger ? tokens.danger : tokens.text;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        overlayColor: WidgetStatePropertyAll<Color>(
          danger ? tokens.dangerSoft : tokens.accentSoft,
        ),
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          // `.menu-row { padding: 9px 12px }`；二级入口额外 `padding-right: 34px`
          //（15 右边距 + 6 箭头 + 13 间隙），箭头位置才和 Web 一致。
          padding: EdgeInsets.fromLTRB(12, 9, sub ? 15 : 12, 9),
          decoration: BoxDecoration(
            color: tokens.tint1,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: menuCardBorder(tokens)),
          ),
          child: Row(
            children: [
              // `.menu-row__icon`：34×34、11 圆角、`--accent-soft` 托、17px 图标
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(11),
                  color: danger ? tokens.dangerSoft : tokens.accentSoft,
                ),
                child:
                    iconWidget ??
                    Icon(
                      icon,
                      size: 17,
                      color: danger ? tokens.danger : tokens.accentLight,
                    ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    // CSS `font-weight: 550`：Flutter 的字重只有整百档，取 600。
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 8),
                Text(
                  value!,
                  maxLines: 1,
                  // 12px `--text-dim`、等宽数字：mm:ss 每秒跳动时行宽不抖
                  //（Web `.menu-row__value`）。
                  style: TextStyle(
                    fontSize: 12,
                    color: tokens.textDim,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (sub) ...[const SizedBox(width: 13), const _SubChevron()],
            ],
          ),
        ),
      ),
    );
  }
}

/// `.menu-row--sub::after`：6×6 的「上 + 右」两条边，转 45° 成一颗右向箭头。
class _SubChevron extends StatelessWidget {
  const _SubChevron();

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Transform.rotate(
      angle: math.pi / 4,
      child: Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: tokens.textFaint, width: 1.6),
            right: BorderSide(color: tokens.textFaint, width: 1.6),
          ),
        ),
      ),
    );
  }
}

/// 开关行（Web `.menu-row--switch`）：整行都可点，右侧一枚 36×20 的开关。
///
/// 与按钮行同规格（54px 小卡 / 34px 图标托 / 14px 文案），只是行尾换成开关，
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
    return ValueListenableBuilder<bool>(
      valueListenable: value,
      builder: (context, on, _) => Semantics(
        toggled: on,
        label: label,
        excludeSemantics: true,
        onTap: onToggle,
        child: InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(14),
          overlayColor: WidgetStatePropertyAll<Color>(tokens.accentSoft),
          child: Container(
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
            decoration: BoxDecoration(
              color: tokens.tint1,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: menuCardBorder(tokens)),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    color: tokens.accentSoft,
                  ),
                  child: Center(
                    child:
                        icon ??
                        SizedBox(
                          width: 17,
                          height: 17,
                          child: CustomPaint(
                            painter: _RevealIconPainter(tokens.accentLight),
                          ),
                        ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      // CSS `font-weight: 550`：Flutter 只有整百档，取 600。
                      fontWeight: FontWeight.w600,
                      color: tokens.text,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                _MiniSwitch(on: on),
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
  const _MiniSwitch({required this.on});

  final bool on;

  static const Duration _slide = Duration(milliseconds: 180);

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return AnimatedContainer(
      duration: _slide,
      curve: Curves.easeOut,
      width: 36,
      height: 20,
      decoration: BoxDecoration(
        color: on ? tokens.accentSoft : tokens.tint1,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: on ? tokens.accentLine : tokens.border),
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
              color: on ? tokens.accent : tokens.textFaint,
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
