// lib/ui/track_row.dart
//
// 播放列表行：对译 `src/App.tsx:726-770` 与 `src/styles/app.css` 的 `.track` 一族
// （:3463-3599）。
//
//   ┌───────────────────────────────────────────────┐
//   │ [44 封面] 曲名  损坏  ……  03:46  [×44/34]     │
//   │           歌手 · 专辑        ▮▮▮（当前项音柱） │
//   └───────────────────────────────────────────────┘
//
// 四条硬约束：
//   1. 整行就是播放热区，删除按钮却在它里面 —— 删除必须吃掉自己那一下点击，
//      不能冒泡成「播放」（用例 `删除按钮点击不冒泡到播放` 钉住）；
//   2. 删除按钮视觉 34×34、热区 44×44（桌面行窄，不缩小图标而是放大热区）；
//   3. 当前行：`accentLine` 1px 描边 + 左→右 `accentSoft` 渐变；非当前行也要
//      占住这 1px，否则切歌时行内容会横移；
//   4. 颜色只取 token 表；这里不出现任何表外色值。
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../core/breakpoints.dart';
import '../core/device_profile.dart';
import '../theme/app_tokens.dart';
import 'cover_thumb.dart';
import 'tv_focus.dart';

/// 一行的固定高度：经典档 `minHeight: 56`；插画浮动卡 58（`skin-kids` 3.1d/3.1h）。
/// 曲名与副行都是单行（长名走省略号），所以每一行正好这个高度 ——
/// 列表若是懒建的，「滚到当前行」只能靠 `index * extent` 算偏移（滚出屏幕的
/// 行没有 Element，`ensureVisible` 无从下手），改行高务必同步这里。
const double kTrackRowExtent = 56;

/// 插画浮动卡的行高：CSS 是 58，比经典档多 2。
const double kKidsCardTrackRowExtent = 58;

/// 当前字号 / 行样式下的行高。
///
/// 桌面上经典档就是 56；电视模式整页字号放 1.2 倍，行高也跟着放到 67.2，
/// 否则两行文字在 56 里会溢出（`test/integration/m1_smoke_test.dart` 抓过）。
/// 插画浮动卡在桌面是 58，电视同样按字号放大。
double trackRowExtentFor(BuildContext context, {bool cardStyle = false}) {
  final base = cardStyle ? kKidsCardTrackRowExtent : kTrackRowExtent;
  final scale = MediaQuery.textScalerOf(context).scale(1);
  return base * (scale > 1 ? scale : 1);
}

/// 一行曲目。纯 props，不碰状态层 —— 播放列表面板（T28）负责把
/// `Track` / `index` 映射成这些字段。
class TrackRow extends StatefulWidget {
  const TrackRow({
    required this.title,
    required this.artistLine,
    required this.duration,
    required this.active,
    required this.playing,
    required this.broken,
    required this.onPlay,
    required this.onRemove,
    this.coverPath = '',
    this.coverArtist = '',
    this.coverTitle = '',
    this.autofocus = false,
    this.cardStyle = false,
    this.sheetStyle = false,
    this.hoverOnlyRemove = false,
    super.key,
  });

  /// 曲名（一行省略号）。
  final String title;

  /// 副行文案，原版是 `歌手 · 专辑`（缺哪个就少哪段）；调用方拼好再传。
  final String artistLine;

  /// 时长文案，已格式化（未知时 `--:--`）。
  final String duration;

  /// 是否是当前曲目。
  final bool active;

  /// 当前曲目是否正在播放：只影响音柱动不动。
  final bool playing;

  /// 加载失败（`损坏` 角标）。
  final bool broken;

  final VoidCallback onPlay;
  final VoidCallback onRemove;

  /// 封面文件绝对路径；空串表示没有封面。
  final String coverPath;

  /// 生成卡派生字段（M2b T10）：无内嵌/在线封面时缩略图画生成卡。
  final String coverArtist;
  final String coverTitle;

  /// 首帧是否抢焦点。只给「电视上刚被打开的播放列表弹层」的第一行用：
  /// 遥控器没有指针，弹层开出来时必须有一行带着描边，方向键才有起点。
  final bool autofocus;

  /// 插画浮动卡：行高 58、封面 38、圆角 11、左缘 3px 当前条；
  /// 墨色 / 强调色由 [Panel] 注入的卡内 token 决定（浅色玫粉、暗色月光黄）。
  final bool cardStyle;

  /// 小屏浮层卡（Web `.panel--sheet`）：当前行不画 1px 描边，
  /// 只留左缘强调竖条；经典 / 中国风也吃这一条。
  final bool sheetStyle;

  /// 删除叉只在指针悬停到这一行时出现（桌面纸卡），触摸端仍常显。
  final bool hoverOnlyRemove;

  @override
  State<TrackRow> createState() => _TrackRowState();
}

class _TrackRowState extends State<TrackRow> {
  bool _hovering = false;

  /// 触摸端弹层（安卓 / iOS 原生）删除叉常显：Web 端没有 hover 也按设计图
  /// 收起（行尾只留时长），但原生端真没有 hover，藏起来就等于删不掉歌。
  /// 桌面纸卡（[TrackRow.cardStyle] 非弹层）始终 hover-only，不受这里影响。
  bool get _pinnedRemove =>
      widget.hoverOnlyRemove &&
      widget.sheetStyle &&
      !kIsWeb &&
      DeviceProfile.hasTouchscreen;

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final artistLine = widget.artistLine;
    final duration = widget.duration;
    final active = widget.active;
    final playing = widget.playing;
    final broken = widget.broken;
    final onPlay = widget.onPlay;
    final onRemove = widget.onRemove;
    final coverPath = widget.coverPath;
    final coverArtist = widget.coverArtist;
    final coverTitle = widget.coverTitle;
    final autofocus = widget.autofocus;
    final cardStyle = widget.cardStyle;
    final hoverOnlyRemove = widget.hoverOnlyRemove;
    final tokens = context.tokens;
    // 小屏弹层新稿：设计图 420×936 里一行 72、封面 48；
    // 侧栏纸卡与普通列表仍走各自原来的行高。
    final rowHeight = widget.sheetStyle
        ? 72.0
        : trackRowExtentFor(context, cardStyle: cardStyle);
    final thumbSize = widget.sheetStyle
        ? 48.0
        : (cardStyle ? 38.0 : kTrackThumb);
    final activeGradient = active
        ? LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: <Color>[
              tokens.accentSoft,
              tokens.accentSoft.withValues(alpha: 0.02),
            ],
          )
        : null;
    // 语义结构照抄原版 DOM：`<li>` 里是「播放」主按钮 + 独立的「移除」按钮。
    // 所以播放的那块语义只包住主内容（封面 / 曲名 / 时长），移除按钮是它的
    // 兄弟 —— 两个标签各自成一个节点，互不吞并。
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: TvFocus(
        debugLabel: 'tv-track-row',
        onActivate: onPlay,
        autofocus: autofocus,
        builder: (context, _, focused) {
          // 小屏弹层新稿：选中行是 12 圆角块（Web `.panel--sheet .track.is-active`），
          // 侧栏纸卡仍是 11，普通列表沿用全局半径。
          final radius = widget.sheetStyle
              ? 12.0
              : (cardStyle ? 11.0 : kRadiusLg);
          // 新稿（2026-12-11）：当前行是一块 12 圆角色卡，不再通栏；
          // 描边 1px accentLine。弹层那档画在 foregroundDecoration 上 ——
          // Container 会把 decoration 的 border 算进内边距（封面右移 1px），
          // 而 Web 的 `box-shadow: inset` 不吃布局，两边就对不齐了。
          final ringColor = focused && DeviceProfile.isTv
              ? tokens.accent
              : active
              ? tokens.accentLine
              : const Color(0x00000000);
          final border = widget.sheetStyle
              ? Border.all(color: const Color(0x00000000), width: 0)
              : Border.all(color: ringColor);
          final foreRing = widget.sheetStyle
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(color: ringColor),
                )
              : null;
          return InkWell(
            // 电视：确认键（遥控器 OK）由外层 TvFocus 直接触发 onPlay；InkWell 这颗
            // 节点在电视上关掉，避免「两层 Focus 共用一颗节点」的断言。
            canRequestFocus: !DeviceProfile.isTv,
            focusColor: Colors.transparent,
            onTap: onPlay,
            borderRadius: BorderRadius.circular(radius),
            child: Container(
              constraints: BoxConstraints(minHeight: rowHeight),
              padding: widget.sheetStyle
                  // 弹层：行已从卡沿让进 11，行内左 4 / 右 10 —— 封面落在
                  // 卡内 15、时长右缘落在卡内 10（Web `padding: 11px 10px 11px 4px`）。
                  ? const EdgeInsets.fromLTRB(4, 11, 10, 11)
                  : cardStyle
                  ? const EdgeInsets.fromLTRB(7, 7, 4, 7)
                  : const EdgeInsets.fromLTRB(8, 7, 4, 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                // 浮动卡当前行是 1px 强调色描边 + 左缘 3px 竖条；普通行三边透明，
                // 电视仍用 accent 描边 + 外发光。
                border: border,
                // 电视焦点：1px 描边之外再补一圈外发光 —— 电视桌面上这几行是
                // 遥控器主要的活动区，3 米外必须一眼看出「现在选中谁」。
                boxShadow: focused && DeviceProfile.isTv
                    ? <BoxShadow>[
                        BoxShadow(
                          color: tokens.accent.withValues(alpha: 0.45),
                          blurRadius: 14,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
                gradient: activeGradient,
              ),
              foregroundDecoration: foreRing,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          button: true,
                          label: '播放《$title》',
                          excludeSemantics: true,
                          onTap: onPlay,
                          child: Row(
                            children: [
                              CoverThumb(
                                key: const Key('track-thumb'),
                                path: coverPath,
                                size: thumbSize,
                                fallbackArtist: coverArtist,
                                fallbackTitle: coverTitle,
                              ),
                              SizedBox(width: widget.sheetStyle ? 12 : 11),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: widget.sheetStyle
                                                  ? 14.5
                                                  : cardStyle
                                                  ? 13
                                                  : 13.5,
                                              fontWeight: FontWeight.w600,
                                              color: active
                                                  ? tokens.accentLight
                                                  : tokens.text,
                                            ),
                                          ),
                                        ),
                                        if (broken)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              left: 6,
                                            ),
                                            child: _BrokenBadge(tokens: tokens),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      artistLine,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: widget.sheetStyle
                                            ? 12.5
                                            : 11.5,
                                        color: tokens.textFaint,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              // `.track__tail { display: flex; align-items: center;
                              // gap: 6px }`（app.css:4251-4256）：音柱和时长是**同一行**，
                              // 垂直居中，音柱在时长左边。
                              // 旧实现把音柱挂在副标题那行的末尾 —— 它于是掉到时长下面、
                              // 贴着卡面右边，与时长既不同行也不同心（截图里就是这个样子）。
                              const SizedBox(width: 6),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (active) ...[
                                    // 音柱是常驻动画（60fps 重绘）。不加隔离的话它每帧都会
                                    // 把**整行**标脏，而整行和兄弟行共处同一个列表图层 ——
                                    // 为了 12×13px 的三根小条，整屏列表跟着重光栅化。
                                    RepaintBoundary(
                                      child: BarsIndicator(playing: playing),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  // 触摸端删除叉常显时，时长提前 26 让出叉的位置
                                  // （Web `@media (hover: none)` 同一套）。
                                  Padding(
                                    padding: EdgeInsets.only(
                                      right: _pinnedRemove ? 26 : 0,
                                    ),
                                    child: AnimatedOpacity(
                                      duration: const Duration(
                                        milliseconds: 140,
                                      ),
                                      opacity: hoverOnlyRemove && _hovering
                                          ? 0
                                          : 1,
                                      child: Text(
                                        duration,
                                        style: TextStyle(
                                          fontSize: widget.sheetStyle
                                              ? 12
                                              : 11.5,
                                          color:
                                              active &&
                                                  (cardStyle ||
                                                      widget.sheetStyle)
                                              ? tokens.accent
                                              : tokens.textDim,
                                          // 等宽数字：时长列不抖
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (!hoverOnlyRemove) ...[
                        const SizedBox(width: 2),
                        Semantics(
                          button: true,
                          label: '从播放列表移除《$title》',
                          excludeSemantics: true,
                          onTap: onRemove,
                          child: _RemoveButton(onTap: onRemove),
                        ),
                      ],
                    ],
                  ),
                  // 小屏弹层：行间没有空隙，靠贴着行底的 1px 细线分隔；
                  // 当前行是一块圆角色卡，不画线（与 Web `.track::after` 同口径）。
                  if (widget.sheetStyle && !active)
                    Positioned(
                      // 与 Web `.track::after { left: 8; right: 8 }` 同一段线：
                      // 从行的左右各让 8，不伸进中间的 1px 分隔缝。
                      left: 8,
                      right: 8,
                      bottom: -11,
                      child: Container(height: 1, color: tokens.border),
                    ),
                  if ((cardStyle || widget.sheetStyle) && active)
                    Positioned(
                      // Web 的竖条落在列表让出的海里：弹层 `left: -7`（相对行
                      // 盒子，距内容左缘 4）。Flutter 的 Stack 以内边距为原点
                      // （弹层 4、纸卡 7），所以要再退一段才对上同一列。
                      left: widget.sheetStyle ? -11 : -5,
                      // 设计图里竖条只有行高的五成（27/54.5）：弹层 72 的行 = 36。
                      // 注意这里的 Stack 是「行内盒」——行 72 减去上下各 11 的内边
                      // 距只剩 50，所以上下各让 7 才是 36 高并居中（让 18 只剩 14）；
                      // 纸卡 58 的行仍是 6。
                      top: widget.sheetStyle ? 7 : 6,
                      bottom: widget.sheetStyle ? 7 : 6,
                      child: Container(
                        width: widget.sheetStyle ? 4 : 3,
                        decoration: BoxDecoration(
                          color: tokens.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  if (hoverOnlyRemove)
                    Positioned(
                      // 热区 44、视觉 28 居中：视觉叉右缘落在行右缘内 2
                      // （Web `.track__remove { right: 2px }`）。弹层行右侧有
                      // 10 的内边距，Stack 以内边距为原点，所以要再退 10。
                      right: widget.sheetStyle ? -16 : -4,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 140),
                          opacity: _hovering || _pinnedRemove ? 1 : 0,
                          child: IgnorePointer(
                            ignoring: !(_hovering || _pinnedRemove),
                            child: Semantics(
                              button: true,
                              label: '从播放列表移除《$title》',
                              excludeSemantics: true,
                              onTap: onRemove,
                              child: _RemoveButton(
                                onTap: onRemove,
                                compact: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 「损坏」角标：10px 字，`dangerSoft` 底 + `dangerLine` 描边，6 圆角。
class _BrokenBadge extends StatelessWidget {
  const _BrokenBadge({required this.tokens});

  final AppTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: tokens.dangerSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: tokens.dangerLine),
      ),
      child: Text(
        '损坏',
        style: TextStyle(fontSize: 10, color: tokens.dangerInk),
      ),
    );
  }
}

/// 删除按钮：视觉 34×34 圆角 10，热区 44×44。
///
/// 用 `GestureDetector(behavior: opaque)` 而不是再套一层 InkWell：热区要覆盖
/// 到 44，而视觉只有 34，中间那圈留白也得能点。
class _RemoveButton extends StatefulWidget {
  const _RemoveButton({required this.onTap, this.compact = false});

  final VoidCallback onTap;

  /// 纸卡行尾：视觉 28，仍保留 44 的热区，悬停才出现。
  final bool compact;

  @override
  State<_RemoveButton> createState() => _RemoveButtonState();
}

class _RemoveButtonState extends State<_RemoveButton> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final dark = tokens.brightness == Brightness.dark;
    // 浮动卡：hover 只把叉抬成卡内强调色（浅色玫粉 / 暗色月光黄），
    // 底是薄白；经典档仍走 danger。
    final hoverInk = widget.compact ? tokens.accent : tokens.danger;
    final hoverFill = widget.compact
        ? Colors.white.withValues(alpha: dark ? 0.09 : 0.62)
        : tokens.dangerSoft;
    return Tooltip(
      message: '从播放列表中移除',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (event) => setState(() => _hovering = true),
        onExit: (event) => setState(() => _hovering = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: SizedBox(
            key: const Key('track-remove'),
            width: kTouchTarget,
            height: kTouchTarget,
            child: Center(
              child: AnimatedContainer(
                key: const Key('track-remove-visual'),
                duration: const Duration(milliseconds: 140),
                width: widget.compact ? 28 : 34,
                height: widget.compact ? 28 : 34,
                decoration: BoxDecoration(
                  // 未悬停时不着色（null 即不画），悬停才铺一层薄底
                  color: _hovering ? hoverFill : null,
                  borderRadius: BorderRadius.circular(widget.compact ? 8 : 10),
                ),
                child: Icon(
                  Icons.close,
                  size: widget.compact ? 12 : 14,
                  color: _hovering ? hoverInk : tokens.textFaint,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
