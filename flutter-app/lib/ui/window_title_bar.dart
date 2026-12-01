// lib/ui/window_title_bar.dart
//
// Windows 端「画进卡片里」的窗口标题栏。
//
// 用户要求：不要系统那条最小化 / 最大化 / 关闭（原生标题栏的材质与卡片对不上），
// 像酷狗桌面端那样把三颗按钮集成在卡片里。于是窗口去掉了 WS_CAPTION
// （`windows/runner/win32_window.cpp`），这一层接管标题栏：
//
//   ┌────────────────────────────────────────────────────────────────────┐
//   │ ▮ 流光音乐  LIU GUANG                       [—]   [▢]   [✕]        │ 46
//   ├────────────────────────────────────────────────────────────────────┤
//   │ 页面本体（音乐页 / 电台 / 休眠 / 完整歌词页 ……）                    │
//   └────────────────────────────────────────────────────────────────────┘
//
// 三条承重设计：
//   1. **底色接着页面的渐变**，不是另起一条灰带：[_BackdropSlice] 把「整个窗口」
//      的那张对角渐变裁出顶上 46px 贴在标题栏里，接缝处与页面自己那张
//      `body::before` 渐变同色同向 —— 看上去就是同一张卡往上延了 46px，
//      这也是「集成在卡片里」而不是「上面又压了一条系统栏」的关键；
//   2. **三颗按钮是自绘的细线图标**（1px 描边、10px 画面），平常只有图标，
//      悬停才浮出圆角底，关闭悬停才转红 —— 与卡片里其它按钮同一套「素壳 +
//      悬停」语言，不抢内容区；
//   3. **拖动 / 双击最大化 / 八向缩放都落在这里**：原生端只收指令
//      （见 `core/window_chrome.dart`），命中区域由 Flutter 画，所以标题栏能
//      与卡片同高、同色、同圆角，而系统那圈非客户区（含 8px 看不见的缩放边）
//      已经在原生侧整块让给了客户区。
//
// 只有 Windows 桌面会看到这一层：其它平台 [WindowFrame] 原样返回 child，
// 一行都不多画（Web / 安卓的版式与像素不受影响）。
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/window_chrome.dart';
import '../theme/app_tokens.dart';

/// 标题栏高度。46 = 36px 的按钮（与顶栏胶囊同高）+ 上下各 5px 呼吸。
const double kWindowTitleBarHeight = 46;

/// 右侧三颗按钮占掉的宽度：3×44 + 2×2 间距 + 8 右内边距。
/// 拖动热区让开这一段，按钮才收得到点击。
const double kWindowControlsWidth = 3 * 44 + 2 * 2 + 8;

/// 窗口外框：Windows 桌面换成自绘标题栏，其它平台原样返回。
///
/// 挂在 `MaterialApp.builder` 上（见 `app.dart`）：在路由之上、`Navigator`
/// 之外，所以音乐页、电台页、休眠页、提示条、灯箱全都在它下面 —— 换页时
/// 标题栏不重建、不闪，窗口按钮在每一页都在同一处。
class WindowFrame extends StatefulWidget {
  const WindowFrame({required this.child, super.key});

  final Widget child;

  @override
  State<WindowFrame> createState() => _WindowFrameState();
}

class _WindowFrameState extends State<WindowFrame> {
  @override
  void initState() {
    super.initState();
    // 幂等：原生回调 + 初始最大化状态都在这里挂上。
    WindowChrome.bind();
    WindowChrome.maximized.addListener(_onMaximizedChanged);
  }

  @override
  void dispose() {
    WindowChrome.maximized.removeListener(_onMaximizedChanged);
    super.dispose();
  }

  /// 最大化态变了：重画还原图标，同时收起 / 铺开八条缩放热区
  /// （最大化时窗口不该还能拖边）。
  void _onMaximizedChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!WindowChrome.isSupported) return widget.child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final maximized = WindowChrome.maximized.value;
        // 标题栏吃掉 46px，MediaQuery 也跟着矮 46px：stage / 抽屉 / 波形选择器
        // 这些按视口高度算尺寸的地方，不该把标题栏也算进「可视高度」。
        final pageHeight = math.max(0.0, size.height - kWindowTitleBarHeight);
        return Stack(
          children: [
            Column(
              children: [
                WindowTitleBar(viewport: size),
                Expanded(
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      size: Size(size.width, pageHeight),
                    ),
                    child: widget.child,
                  ),
                ),
              ],
            ),
            if (!maximized) ..._resizeHandles(size),
          ],
        );
      },
    );
  }

  /// 八条缩放热区：四条边 + 四个角，铺在最上层。
  ///
  /// 为什么不用系统的非客户区：WM_NCCALCSIZE 已经把整圈非客户区让给客户区
  /// （标题栏要贴到窗口边），系统那圈看不见的缩放边随之消失，只能自己补。
  /// 宽度 6px（角 12px）与 Windows 自带的手感一致；按下即发
  /// [WindowChrome.startResizing]，不等手势 slop，缩放窗口才跟手。
  List<Widget> _resizeHandles(Size size) {
    const edge = 6.0;
    const corner = 13.0;
    final w = size.width;
    final h = size.height;
    return [
      _ResizeHandle(
        edge: WindowResizeEdge.top,
        cursor: SystemMouseCursors.resizeUpDown,
        left: corner,
        top: 0,
        width: math.max(0, w - corner * 2),
        height: edge,
      ),
      _ResizeHandle(
        edge: WindowResizeEdge.bottom,
        cursor: SystemMouseCursors.resizeUpDown,
        left: corner,
        top: math.max(0, h - edge),
        width: math.max(0, w - corner * 2),
        height: edge,
      ),
      _ResizeHandle(
        edge: WindowResizeEdge.left,
        cursor: SystemMouseCursors.resizeLeftRight,
        left: 0,
        top: corner,
        width: edge,
        height: math.max(0, h - corner * 2),
      ),
      _ResizeHandle(
        edge: WindowResizeEdge.right,
        cursor: SystemMouseCursors.resizeLeftRight,
        left: math.max(0, w - edge),
        top: corner,
        width: edge,
        height: math.max(0, h - corner * 2),
      ),
      _ResizeHandle(
        edge: WindowResizeEdge.topLeft,
        cursor: SystemMouseCursors.resizeUpLeftDownRight,
        left: 0,
        top: 0,
        width: corner,
        height: corner,
      ),
      _ResizeHandle(
        edge: WindowResizeEdge.topRight,
        cursor: SystemMouseCursors.resizeUpRightDownLeft,
        left: math.max(0, w - corner),
        top: 0,
        width: corner,
        height: corner,
      ),
      _ResizeHandle(
        edge: WindowResizeEdge.bottomLeft,
        cursor: SystemMouseCursors.resizeUpRightDownLeft,
        left: 0,
        top: math.max(0, h - corner),
        width: corner,
        height: corner,
      ),
      _ResizeHandle(
        edge: WindowResizeEdge.bottomRight,
        cursor: SystemMouseCursors.resizeUpLeftDownRight,
        left: math.max(0, w - corner),
        top: math.max(0, h - corner),
        width: corner,
        height: corner,
      ),
    ];
  }
}

class _ResizeHandle extends StatelessWidget {
  const _ResizeHandle({
    required this.edge,
    required this.cursor,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final WindowResizeEdge edge;
  final MouseCursor cursor;
  final double left;
  final double top;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: MouseRegion(
        cursor: cursor,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => WindowChrome.startResizing(edge),
        ),
      ),
    );
  }
}

/// 标题栏：左边品牌，右边三颗窗口按钮。
class WindowTitleBar extends StatelessWidget {
  const WindowTitleBar({required this.viewport, super.key});

  /// 整个窗口的尺寸（含标题栏）：[_BackdropSlice] 要用它算渐变。
  final Size viewport;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<AppTokensData>()?.tokens;
    final t = tokens ?? AppTokens.dark;
    final ink = t.brightness == Brightness.dark ? Colors.white : t.text;
    return SizedBox(
      key: const Key('window-title-bar'),
      height: kWindowTitleBarHeight,
      child: Stack(
        children: [
          // 底下这一层：整窗渐变的顶上 46px（见文件头第 1 条）。
          Positioned.fill(child: _BackdropSlice(viewport: viewport, tokens: t)),
          // 收口细线：与页面里那张卡的描边同档，明暗都只是一道 7%~12% 的线。
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: t.border)),
              ),
            ),
          ),
          // 拖动区：从左边一直到三颗按钮之前。
          Positioned.fill(
            right: kWindowControlsWidth,
            child: _DragRegion(
              child: Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _BrandMark(color: t.accent),
                    const SizedBox(width: 9),
                    Text(
                      '流光音乐',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.1,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                        color: ink,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'LIU GUANG',
                      style: TextStyle(
                        fontSize: 9,
                        height: 1.1,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 1.6,
                        color: ink.withValues(alpha: 0.34),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Align(
            alignment: Alignment.centerRight,
            child: _WindowControls(),
          ),
        ],
      ),
    );
  }
}

/// 标题栏底色：把「整个窗口」那张对角渐变裁出顶上 [kWindowTitleBarHeight]。
///
/// 不能直接在本层画一个 46px 高的渐变 —— 渐变轴会挤成近水平，右端直接跑到
/// 终点色，接缝处与页面顶部差一截。这里用一个整窗大小的盒子、上对齐、外圈
/// 裁掉，露出来的就是同一张渐变的上沿，页面在它下面接着画同一张（起点同为
/// `bgGradA`），接缝自然连上。
class _BackdropSlice extends StatelessWidget {
  const _BackdropSlice({required this.viewport, required this.tokens});

  final Size viewport;
  final AppTokens tokens;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topCenter,
        minWidth: 0,
        maxWidth: double.infinity,
        minHeight: 0,
        maxHeight: double.infinity,
        child: SizedBox(
          width: math.max(viewport.width, 1),
          height: math.max(viewport.height, kWindowTitleBarHeight),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [tokens.bgGradA, tokens.bgGradB],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 品牌标：与开屏同一个「深色圆角砖 + 五根声浪柱」的图形，只是静止版。
class _BrandMark extends StatelessWidget {
  const _BrandMark({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 20,
      height: 20,
      child: CustomPaint(painter: _BrandMarkPainter(color: color)),
    );
  }
}

class _BrandMarkPainter extends CustomPainter {
  const _BrandMarkPainter({required this.color});

  final Color color;

  /// 五根柱子的高度比例（与 `splash_page.dart` 的品牌图形同一套）。
  static const List<double> _bars = [0.30, 0.66, 1.0, 0.66, 0.30];

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    // 砖：深墨绿，明暗两套主题都压得住（与开屏 logo 同一块底）。
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(side * 0.24),
      ),
      Paint()..color = const Color(0xFF102223),
    );
    final barWidth = side * 0.083;
    final gap = side * 0.105;
    final total = _bars.length * barWidth + (_bars.length - 1) * gap;
    final startX = (side - total) / 2;
    final maxHeight = side * 0.46;
    final paint = Paint()..color = color;
    for (var i = 0; i < _bars.length; i++) {
      final height = maxHeight * _bars[i];
      final rect = Rect.fromLTWH(
        startX + i * (barWidth + gap),
        (side - height) / 2,
        barWidth,
        height,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(barWidth * 0.32)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BrandMarkPainter oldDelegate) => oldDelegate.color != color;
}

/// 拖动热区：按下即交给系统的模态移动循环，双击切最大化 / 还原。
///
/// 用 [Listener] 而不是 `GestureDetector.onPanStart`：手势要等 18px 的 slop
/// 才开始，窗口会「先不动、再一顿跳」；真实标题栏是按下就跟手。双击也只能
/// 自己数（按下就被系统接管，Dart 侧拿不到第二次 tap 的完整手势）。
class _DragRegion extends StatefulWidget {
  const _DragRegion({required this.child});

  final Widget child;

  @override
  State<_DragRegion> createState() => _DragRegionState();
}

class _DragRegionState extends State<_DragRegion> {
  static const Duration _doubleTapWindow = Duration(milliseconds: 320);

  DateTime? _lastDownAt;
  Offset? _lastDownPosition;

  void _onPointerDown(PointerDownEvent event) {
    // 只认左键（0x01）：右键留给将来的系统菜单，中键 / 侧键不拖窗口。
    if (event.buttons != 0x01) return;
    final now = DateTime.now();
    final lastAt = _lastDownAt;
    final lastPosition = _lastDownPosition;
    final isDoubleTap =
        lastAt != null &&
        lastPosition != null &&
        now.difference(lastAt) <= _doubleTapWindow &&
        (event.position - lastPosition).distance <= 6;
    if (isDoubleTap) {
      // 第二下不再进移动循环，否则系统会把「拖」和「双击最大化」两件事
      // 叠在一起，窗口先粘手再跳一下。
      _lastDownAt = null;
      _lastDownPosition = null;
      WindowChrome.toggleMaximize();
      return;
    }
    _lastDownAt = now;
    _lastDownPosition = event.position;
    WindowChrome.startDragging();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onPointerDown,
      child: widget.child,
    );
  }
}

/// 右侧三颗窗口按钮：最小化 / 最大化（还原）/ 关闭。
class _WindowControls extends StatelessWidget {
  const _WindowControls();

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<AppTokensData>()?.tokens;
    final t = tokens ?? AppTokens.dark;
    final ink = t.brightness == Brightness.dark ? Colors.white : t.text;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ValueListenableBuilder<bool>(
        valueListenable: WindowChrome.maximized,
        builder: (context, maximized, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _WindowButton(
              key: const Key('window-minimize'),
              label: '最小化',
              icon: _WindowIcon.minimize,
              ink: ink,
              hoverColor: t.border,
              onTap: WindowChrome.minimize,
            ),
            const SizedBox(width: 2),
            _WindowButton(
              key: const Key('window-maximize'),
              label: maximized ? '还原' : '最大化',
              icon: maximized ? _WindowIcon.restore : _WindowIcon.maximize,
              ink: ink,
              hoverColor: t.border,
              onTap: WindowChrome.toggleMaximize,
            ),
            const SizedBox(width: 2),
            _WindowButton(
              key: const Key('window-close'),
              label: '关闭',
              icon: _WindowIcon.close,
              ink: ink,
              hoverColor: const Color(0xFFE81123),
              hoverInk: Colors.white,
              onTap: WindowChrome.close,
            ),
          ],
        ),
      ),
    );
  }
}

enum _WindowIcon { minimize, maximize, restore, close }

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    required this.label,
    required this.icon,
    required this.ink,
    required this.hoverColor,
    required this.onTap,
    this.hoverInk,
    super.key,
  });

  final String label;
  final _WindowIcon icon;
  final Color ink;
  final Color hoverColor;
  final Color? hoverInk;
  final VoidCallback onTap;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ink = _hovered ? (widget.hoverInk ?? widget.ink) : widget.ink;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            canRequestFocus: true,
            onTap: widget.onTap,
            customBorder: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            overlayColor: WidgetStateProperty.resolveWith((states) {
              if (!states.contains(WidgetState.focused)) return null;
              return widget.hoverColor.withValues(alpha: 0.45);
            }),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
              width: 44,
              height: 30,
              decoration: BoxDecoration(
                color: _hovered ? widget.hoverColor : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: SizedBox(
                width: 12,
                height: 12,
                child: CustomPaint(
                  painter: _WindowIconPainter(widget.icon, ink),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 三颗 12×12 的细线图标（1px 描边，与顶栏那几颗 SVG 图标同一档观感）。
class _WindowIconPainter extends CustomPainter {
  const _WindowIconPainter(this.icon, this.color);

  final _WindowIcon icon;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 12;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, 1.0 * s)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final rect = Rect.fromLTWH(0, 0, 12 * s, 12 * s).deflate(0.5 * s);

    switch (icon) {
      case _WindowIcon.minimize:
        // 一条 10px 的横线，压在下半格（视觉重心与另两颗对齐）。
        canvas.drawLine(
          Offset(1 * s, 6.5 * s),
          Offset(11 * s, 6.5 * s),
          stroke,
        );
      case _WindowIcon.maximize:
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(1.6 * s)),
          stroke,
        );
      case _WindowIcon.restore:
        // 前窗 + 后窗的一道「右上」折线，与 Windows 的还原图标同构。
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0.5 * s, 3.5 * s, 7.5 * s, 8 * s),
            Radius.circular(1.4 * s),
          ),
          stroke,
        );
        final path = Path()
          ..moveTo(3.5 * s, 1.0 * s)
          ..lineTo(11 * s, 1.0 * s)
          ..lineTo(11 * s, 8.5 * s);
        canvas.drawPath(path, stroke);
      case _WindowIcon.close:
        canvas.drawLine(
          Offset(1.5 * s, 1.5 * s),
          Offset(10.5 * s, 10.5 * s),
          stroke,
        );
        canvas.drawLine(
          Offset(10.5 * s, 1.5 * s),
          Offset(1.5 * s, 10.5 * s),
          stroke,
        );
    }
  }

  @override
  bool shouldRepaint(_WindowIconPainter oldDelegate) =>
      oldDelegate.icon != icon || oldDelegate.color != color;
}
