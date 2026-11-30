import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/breakpoints.dart';

/// 开屏页：暗色留白排版 —— 左上品牌、大字「听」、一条细线与薄荷绿光点。
///
/// 两套版式：
/// - 窄屏（宽 <900）沿用移动端版：品牌行 / 大字 / 竖线光点 / 底部文案；
/// - 大屏（宽 ≥900）另做一套海报式构图：更大的「听」、横贯画面的流动声波线、
///   右端对齐的文案块 —— 1920 上原来的「一个大字 + 一片黑」太空，靠这条声波
///   把左右两侧连起来，同时把文字信息补到右上，形成对角平衡。
///
/// 使用方式：
/// ```dart
/// SplashPage(
///   onCompleted: () => Navigator.of(context).pushReplacementNamed('/home'),
/// );
/// ```
class SplashPage extends StatefulWidget {
  const SplashPage({
    super.key,
    this.duration = const Duration(seconds: 2),
    this.logo,
    this.logoAsset,
    this.logoSize = 40,
    this.title = '流光音乐',
    this.englishTitle = 'LIU GUANG',
    this.heroText = '听',
    this.tagline = '把此刻，交给声音',
    this.onCompleted,
    this.backgroundColor = const Color(0xFF0B0E0D),
    this.textColor = const Color(0xFFF4F1E9),
    this.accentColor = const Color(0xFF2DE6A8),
    this.logoTileColor = const Color(0xFF102223),
    this.logoBarColor = const Color(0xFF2DE6A8),
  });

  /// 动画总时长，默认 2 秒。
  final Duration duration;

  /// 自定义 Logo 组件，优先级最高。
  final Widget? logo;

  /// Logo 图片资源路径，例如 `assets/images/logo.png`。
  final String? logoAsset;

  /// Logo 显示尺寸（正方形边长）。
  final double logoSize;

  /// 品牌名。
  final String title;

  /// 右上角的小号英文。
  final String englishTitle;

  /// 版面中间的大字。
  final String heroText;

  /// 底部文案。
  final String tagline;

  /// 动画播放完（默认 2 秒）后的回调，通常在这里跳转首页。
  final VoidCallback? onCompleted;

  /// 暗色背景。
  final Color backgroundColor;

  /// 浅色文字（由纸白反相而来）。
  final Color textColor;

  /// 点缀色（细线末端的光点、底部短线）。
  final Color accentColor;

  /// Logo 底板颜色（深墨绿方块）。
  final Color logoTileColor;

  /// Logo 声浪柱颜色（薄荷绿）。
  final Color logoBarColor;

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage>
    with SingleTickerProviderStateMixin {
  /// 手机版的页边距，与改动前保持一致。
  static const EdgeInsets _compactPadding =
      EdgeInsets.fromLTRB(28, 22, 28, 26);

  late final AnimationController _controller;

  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener(_handleStatus)
      ..forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 系统开启“减弱动画”时，直接展示最终状态并结束。
    if (MediaQuery.disableAnimationsOf(context) && !_completed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _controller.value = 1;
        _notifyCompleted();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _notifyCompleted();
    }
  }

  void _notifyCompleted() {
    if (_completed) return;
    _completed = true;
    final callback = widget.onCompleted;
    if (callback == null) return;
    // 放到下一帧再回调，避免在动画 tick 中直接发起路由跳转。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) callback();
    });
  }

  /// 把整体进度 [t]（0~1）映射到 [begin]~[end] 区间并裁剪。
  double _segment(double t, double begin, double end) {
    if (end <= begin) return t >= end ? 1 : 0;
    return ((t - begin) / (end - begin)).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    // 开屏颜色跟随应用主题；浅色主题下必须把系统栏图标翻成深色，
    // 否则状态栏 / 手势条会是白字白底。
    final lightBackground = widget.backgroundColor.computeLuminance() > 0.4;
    final iconBrightness = lightBackground ? Brightness.dark : Brightness.light;
    final size = MediaQuery.sizeOf(context);
    // 桌面档（宽 ≥900 且不至于没有纵向空间）走海报版式；
    // 其余沿用移动端版，避免平板竖屏、窄窗口被硬套。
    final large = size.width >= Breaks.desktop && size.height >= 480;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: iconBrightness,
        statusBarBrightness: lightBackground
            ? Brightness.light
            : Brightness.dark,
        systemNavigationBarColor: widget.backgroundColor,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: iconBrightness,
      ),
      child: Scaffold(
        backgroundColor: widget.backgroundColor,
        body: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      widget.backgroundColor,
                      Color.lerp(
                        widget.backgroundColor,
                        widget.accentColor,
                        0.04,
                      )!,
                    ],
                  ),
                ),
              ),
            ),
            // 一层极淡的薄荷绿底光（铺满整屏，避免出现色块边界）：
            // 大字周围有一点「流光」的层次，整块黑不至于死平。
            // 只在桌面档加；手机版的留白本来就紧凑，不需要这层。
            if (large)
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(-0.55, 0.32),
                        radius: 1.15,
                        colors: [
                          widget.accentColor.withValues(alpha: 0.05),
                          widget.accentColor.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            SafeArea(
              // 手机版沿用原边距（SafeArea 的 minimum 是下限，不会被系统栏叠成双倍）；
              // 桌面档边距由 _buildLarge 自己按档位算。
              minimum: large ? EdgeInsets.zero : _compactPadding,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) => large
                        ? _buildLarge(
                            constraints.maxWidth,
                            constraints.maxHeight,
                          )
                        : _buildCompact(constraints.maxWidth),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 窄屏版（原移动端版式，保持不变）
  // ---------------------------------------------------------------------------

  Widget _buildCompact(double width) {
    // 与首页头部同一套品牌比例：窄屏收到 0.86，宽屏不再放大。
    final scale = (width / 334).clamp(0.86, 1.0);
    return _buildCompactContent(scale);
  }

  Widget _buildCompactContent(double scale) {
    final t = _controller.value;
    final seconds = t * widget.duration.inMilliseconds / 1000.0;
    final heroSize = 152.0 * scale;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildBrandRow(t, seconds, scale),
        const Spacer(flex: 3),
        _buildHeroRow(t, heroSize, scale),
        const Spacer(flex: 3),
        _buildFooter(t, scale),
      ],
    );
  }

  Widget _buildBrandRow(double t, double seconds, double scale) {
    final appear = Curves.easeOutCubic.transform(_segment(t, 0.0, 0.26));

    return Opacity(
      opacity: appear,
      child: Transform.translate(
        offset: Offset(0, 6 * (1 - appear)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: widget.logoSize,
              height: widget.logoSize,
              child: _buildLogo(seconds),
            ),
            const SizedBox(width: 10),
            Text(
              widget.title,
              style: TextStyle(
                fontSize: 15,
                height: 1.1,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
                color: widget.textColor,
              ),
            ),
            const Spacer(),
            Text(
              widget.englishTitle,
              style: TextStyle(
                fontSize: 10,
                height: 1.1,
                fontWeight: FontWeight.w500,
                letterSpacing: 1.7,
                color: widget.textColor.withValues(alpha: 0.40),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroRow(double t, double heroSize, double scale) {
    final reveal = Curves.easeOutCubic.transform(_segment(t, 0.08, 0.44));
    final lineIn = Curves.easeOutCubic.transform(_segment(t, 0.32, 0.55));
    final dotIn = Curves.easeOutBack.transform(_segment(t, 0.50, 0.64));
    final pulse = _segment(t, 0.66, 1.0);
    final dotPulse = 1 + 0.10 * math.max(0.0, math.sin(pulse * 2 * math.pi));

    final lineHeight = heroSize * 0.94;
    final dotSize = 5.5 * scale;

    return SizedBox(
      height: heroSize * 1.1,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 大字：从下方轻轻升起。
          Positioned(
            left: 0,
            bottom: 0,
            child: Opacity(
              opacity: reveal,
              child: Transform.translate(
                offset: Offset(0, 22 * (1 - reveal)),
                child: Text(
                  widget.heroText,
                  style: TextStyle(
                    fontSize: heroSize,
                    height: 1.0,
                    fontWeight: FontWeight.w300,
                    color: widget.textColor,
                  ),
                ),
              ),
            ),
          ),
          // 竖向细线 + 末端光点。
          Positioned(
            right: 72 * scale,
            top: 2,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 1.2,
                  height: lineHeight * lineIn,
                  color: widget.textColor.withValues(alpha: 0.20),
                ),
                const SizedBox(height: 10),
                Opacity(
                  opacity: dotIn.clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: (0.5 + 0.5 * dotIn) * dotPulse,
                    child: Container(
                      width: dotSize,
                      height: dotSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: widget.accentColor,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(double t, double scale) {
    final ruleIn = Curves.easeOutCubic.transform(_segment(t, 0.46, 0.64));
    final tagIn = Curves.easeOutCubic.transform(_segment(t, 0.54, 0.74));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34 * scale * ruleIn,
          height: 2,
          color: widget.accentColor,
        ),
        const SizedBox(height: 13),
        Opacity(
          opacity: tagIn,
          child: Transform.translate(
            offset: Offset(0, 8 * (1 - tagIn)),
            child: Text(
              widget.tagline,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.2,
                fontWeight: FontWeight.w400,
                letterSpacing: 2.0,
                color: widget.textColor.withValues(alpha: 0.62),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 大屏版：海报式构图
  //
  //   [logo] 流光音乐                                     LIU GUANG
  //
  //                                   LISTEN
  //                               把此刻，交给声音
  //     听  ⟶⟶ 流动声波线 ⟶⟶⟶⟶⟶⟶⟶⟶  ●
  //
  // 大字压在左下的视觉重心，文案压在右上，中间由一条声波线连起来；
  // 声波线末端的光点沿线跑一遍，替代移动端那根竖线。
  // ---------------------------------------------------------------------------

  Widget _buildLarge(double width, double height) {
    final t = _controller.value;
    final seconds = t * widget.duration.inMilliseconds / 1000.0;
    final ultra = width >= Breaks.ultra;

    final hPad = ultra ? 64.0 : 48.0;
    final topPad = ultra ? 40.0 : 32.0;
    final bottomPad = ultra ? 52.0 : 40.0;
    final logoSize = ultra ? 56.0 : 52.0;
    const brandGap = 30.0;

    final contentW = width - hPad * 2;
    final bodyH = height - topPad - bottomPad - logoSize - brandGap;

    // 主视觉：约占内容高度的 58%，同时不超过内容宽度的 36%，上限 720。
    // 上限别收紧到 520 左右：2560×1440 上大字会显得比 1080p 还小，上半屏又空回去。
    final heroSize = math.max(
      140.0,
      math.min(math.min(bodyH * 0.58, contentW * 0.36), 720.0),
    );
    // 声波线所在高度：与「听」的底边齐平，上下页边大致 2:3，版面重心略偏下。
    final lineY = bodyH * 0.72;

    // 大字按「表意基线」落位：中文字形坐在表意基线上，而字体自身的下伸空间
    // （Noto 约 0.06em）会让字形再往下压一点 —— 补掉这段，字形底边才真的贴着
    // 声波线；按文本框底 / 西文基线对齐都会把大字推低一截。
    final heroStyle = TextStyle(
      fontSize: heroSize,
      height: 1.0,
      fontWeight: FontWeight.w300,
      color: widget.textColor,
    );
    final heroPainter = TextPainter(
      text: TextSpan(text: widget.heroText, style: heroStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    final heroIdeoBaseline = heroPainter
        .computeDistanceToActualBaseline(TextBaseline.ideographic);
    final heroInkDrop = heroSize * 0.06;
    final heroWidth = heroPainter.width;

    final designW = width / 1440.0;
    final tagSize = 26.0 + 13.0 * designW.clamp(0.9, 1.55);
    final labelSize = 9.0 + 3.0 * designW.clamp(0.9, 1.55);
    final amp = 8.0 + 5.0 * designW.clamp(0.9, 1.5);

    // 声波从大字右侧起笔，一直走到右页边。
    final waveStart = heroWidth + 30.0;
    final waveWidth = math.max(0.0, contentW - waveStart);
    final waveBand = amp * 4 + 28;

    final reveal = Curves.easeOutCubic.transform(_segment(t, 0.08, 0.44));
    final draw = Curves.easeOutCubic.transform(_segment(t, 0.30, 0.64));
    final pulse = _segment(t, 0.52, 1.0);
    final dotIn = Curves.easeOutBack.transform(_segment(t, 0.66, 0.82));
    final labelIn = Curves.easeOutCubic.transform(_segment(t, 0.42, 0.58));
    final tagIn = Curves.easeOutCubic.transform(_segment(t, 0.50, 0.72));
    final lineIn = Curves.easeOutCubic.transform(_segment(t, 0.40, 0.68));
    final breath = 1 + 0.08 * math.max(0.0, math.sin(pulse * 2 * math.pi));
    final dotSize = 6.0 + 2.0 * designW.clamp(0.9, 1.4);
    // 中间的唱片纹：半径跟着内容高度走，宽屏封顶 232，圆心略偏右一点，
    // 给左边的「听」留出呼吸，也避开右页边的竖线与文案块。
    final grooveIn = Curves.easeOutCubic.transform(_segment(t, 0.20, 0.54));
    final grooveR = math.min(bodyH * 0.27, 232.0);
    // 圆心略高一点，外圈正好与声波线相切（压在线上的话，最外一圈会被切一刀）。
    final grooveCenterY = bodyH * 0.43;

    final body = SizedBox(
      width: contentW,
      height: bodyH,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 唱片纹：一组极细的同心圆，把正中间这块空撑成一个「面」。
          Positioned(
            left: contentW * 0.57 - grooveR,
            top: grooveCenterY - grooveR,
            width: grooveR * 2,
            height: grooveR * 2,
            child: Opacity(
              opacity: grooveIn,
              child: Transform.scale(
                scale: 0.94 + 0.06 * grooveIn,
                child: CustomPaint(
                  painter: _GroovePainter(
                    fill: grooveIn,
                    seconds: seconds,
                    ringColor: widget.textColor.withValues(alpha: 0.16),
                    accentColor: widget.accentColor,
                  ),
                ),
              ),
            ),
          ),
          // 主声波线：一条克制的细线，横贯右侧整片空白。
          Positioned(
            left: waveStart,
            top: lineY - waveBand / 2,
            width: waveWidth,
            height: waveBand,
            child: CustomPaint(
              painter: _SoundFlowPainter(
                seconds: seconds,
                progress: draw,
                pulse: pulse,
                lineColor: widget.textColor.withValues(alpha: 0.32),
                accentColor: widget.accentColor,
                amplitude: amp,
              ),
            ),
          ),
          // 末端光点：随声波线一起出现，之后轻微呼吸。
          if (waveWidth > 40)
            Positioned(
              left: contentW - dotSize / 2,
              top: lineY - dotSize / 2,
              child: Opacity(
                opacity: dotIn.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: (0.6 + 0.4 * dotIn) * breath,
                  child: Container(
                    width: dotSize,
                    height: dotSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: widget.accentColor,
                    ),
                  ),
                ),
              ),
            ),
          // 大字：左边压住整块版面，底边正好落在声波线上。
          Positioned(
            left: 0,
            top: lineY - heroIdeoBaseline - heroInkDrop,
            child: Opacity(
              opacity: reveal,
              child: Transform.translate(
                offset: Offset(0, 26 * (1 - reveal)),
                child: Text(widget.heroText, style: heroStyle),
              ),
            ),
          ),
          // 右页边一根竖线：从品牌行下方一直垂到声波线末端，替代移动端那根短线。
          Positioned(
            right: 0,
            top: 0,
            bottom: bodyH - lineY,
            child: FractionallySizedBox(
              alignment: Alignment.topRight,
              heightFactor: lineIn,
              child: Container(
                width: 1.2,
                color: widget.textColor.withValues(alpha: 0.18),
              ),
            ),
          ),
          // 文案块贴着竖线放在右半幅的中段：大字挂左下、文案挂右中，
          // 两块分量对上，右半幅不再只剩一条空边。
          Positioned(
            right: 26,
            bottom: bodyH - (lineY - 96),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Opacity(
                  opacity: labelIn,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: labelSize * 0.6,
                        height: labelSize * 0.6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.accentColor.withValues(alpha: 0.7),
                        ),
                      ),
                      SizedBox(width: labelSize * 0.9),
                      Text(
                        'LISTEN',
                        style: TextStyle(
                          fontSize: labelSize,
                          height: 1.0,
                          fontWeight: FontWeight.w500,
                          letterSpacing: labelSize * 0.45,
                          color: widget.accentColor.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: tagSize * 0.55),
                Opacity(
                  opacity: tagIn,
                  child: Transform.translate(
                    offset: Offset(0, 10 * (1 - tagIn)),
                    child: Text(
                      widget.tagline,
                      style: TextStyle(
                        fontSize: tagSize,
                        height: 1.2,
                        fontWeight: FontWeight.w400,
                        letterSpacing: tagSize * 0.16,
                        color: widget.textColor.withValues(alpha: 0.78),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 左下角一行小字：压住底层页边，和大字形成「疏—密」收口。
          Positioned(
            left: 0,
            bottom: 4,
            child: Opacity(
              opacity: tagIn,
              child: Text(
                'LIGHT MUSIC PLAYER',
                style: TextStyle(
                  fontSize: labelSize * 0.92,
                  height: 1.0,
                  fontWeight: FontWeight.w500,
                  letterSpacing: labelSize * 0.30,
                  color: widget.textColor.withValues(alpha: 0.30),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, topPad, hPad, bottomPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildLargeBrandRow(t, seconds, logoSize),
          const SizedBox(height: brandGap),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _buildLargeBrandRow(double t, double seconds, double logoSize) {
    final appear = Curves.easeOutCubic.transform(_segment(t, 0.0, 0.26));

    return Opacity(
      opacity: appear,
      child: Transform.translate(
        offset: Offset(0, 8 * (1 - appear)),
        child: SizedBox(
          height: logoSize,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: logoSize,
                height: logoSize,
                child: _buildLogo(seconds, size: logoSize),
              ),
              SizedBox(width: logoSize * 0.26),
              Text(
                widget.title,
                style: TextStyle(
                  fontSize: logoSize * 0.34,
                  height: 1.1,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                  color: widget.textColor,
                ),
              ),
              const Spacer(),
              Text(
                widget.englishTitle,
                style: TextStyle(
                  fontSize: logoSize * 0.20,
                  height: 1.1,
                  fontWeight: FontWeight.w500,
                  letterSpacing: logoSize * 0.055,
                  color: widget.textColor.withValues(alpha: 0.40),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLogo(double seconds, {double? size}) {
    final custom = widget.logo;
    if (custom != null) return custom;

    final side = size ?? widget.logoSize;
    final asset = widget.logoAsset;
    if (asset != null) {
      return Image.asset(
        asset,
        width: side,
        height: side,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
      );
    }

    return _SoundWaveLogo(
      size: side,
      seconds: seconds,
      barColor: widget.logoBarColor,
      tileColor: widget.logoTileColor,
    );
  }
}

/// 大屏开屏的唱片纹：九圈极细的同心圆，越外圈越淡；最外一圈带一小段薄荷绿
/// 弧（随时间轻微摆动），圆心一颗小点。作用是把正中间的空白撑成一个面，
/// 同时和右页边的竖线、下方的声波线保持同一套「细线」语言。
class _GroovePainter extends CustomPainter {
  _GroovePainter({
    required this.fill,
    required this.seconds,
    required this.ringColor,
    required this.accentColor,
  });

  final double fill;
  final double seconds;
  final Color ringColor;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (fill <= 0 || size.width <= 0) return;
    final center = size.center(Offset.zero);
    final maxR = size.shortestSide / 2;
    final rings = 9;

    for (var i = 0; i < rings; i++) {
      final t = i / (rings - 1);
      final radius = maxR * (0.34 + 0.66 * t) * (0.96 + 0.04 * fill);
      final alpha = (0.22 - 0.13 * t) * fill;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0
          ..color = ringColor.withValues(alpha: alpha),
      );
    }

    // 一小段薄荷绿弧：当作唱针扫过的痕迹，也是整组圆里唯一的高光。
    final arcRect = Rect.fromCircle(center: center, radius: maxR * 0.93);
    final sweep = 0.42 + 0.10 * math.sin(seconds * 1.2);
    canvas.drawArc(
      arcRect,
      -0.9,
      sweep * fill,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = accentColor.withValues(alpha: 0.34 * fill),
    );

    canvas.drawCircle(
      center,
      2.6,
      Paint()..color = accentColor.withValues(alpha: 0.55 * fill),
    );
  }

  @override
  bool shouldRepaint(covariant _GroovePainter oldDelegate) {
    return oldDelegate.fill != fill ||
        oldDelegate.seconds != seconds ||
        oldDelegate.ringColor != ringColor ||
        oldDelegate.accentColor != accentColor;
  }
}

/// 大屏开屏的流动声波线：一条随动画从左到右“画”出来的正弦细线，
/// 线上有一段薄荷绿高光沿线跑过，末端与光点相接。
///
/// 移动端那根竖线解决不了横向空白 —— 这里换成横线，并且用曲线（而非直线）
/// 承接「声音」的语义：线在两端衰减到零，中段起伏，视觉上像一段被拉长的声浪。
class _SoundFlowPainter extends CustomPainter {
  _SoundFlowPainter({
    required this.seconds,
    required this.progress,
    required this.pulse,
    required this.lineColor,
    required this.accentColor,
    required this.amplitude,
  });

  final double seconds;
  final double progress;
  final double pulse;
  final Color lineColor;
  final Color accentColor;
  final double amplitude;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final midY = size.height / 2;
    final phase = seconds * math.pi * 0.9;
    const cycles = 4.6;
    const step = 3.0;

    final path = Path();
    var first = true;
    for (double x = 0; x <= size.width; x += step) {
      final p = x / size.width;
      // 两端收到 0：起笔贴着「听」，收笔落进光点，中间不会突兀地断掉。
      final envelope = math.pow(math.sin(math.pi * p), 0.85).toDouble();
      final y =
          midY - math.sin(p * math.pi * 2 * cycles + phase) * amplitude * envelope;
      if (first) {
        path.moveTo(x, y);
        first = false;
      } else {
        path.lineTo(x, y);
      }
    }

    final stroke = 1.3;

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));

    // 基础线：纸白细线，克制的一层。
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = lineColor,
    );

    // 高光段：一段薄荷绿沿线跑过，用渐变遮罩做出头尾淡出。
    if (pulse > 0) {
      final center = size.width * (progress * 0.1 + 0.86 * pulse);
      final span = size.width * 0.22;
      final rect = Rect.fromLTWH(
        math.max(0, center - span / 2),
        0,
        math.min(span, size.width),
        size.height,
      );
      if (rect.width > 4) {
        final shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            accentColor.withValues(alpha: 0),
            accentColor.withValues(alpha: 0.55),
            accentColor.withValues(alpha: 0.95),
            accentColor.withValues(alpha: 0.55),
            accentColor.withValues(alpha: 0),
          ],
          stops: const [0, 0.25, 0.5, 0.75, 1],
        ).createShader(rect);

        canvas.save();
        canvas.clipRect(rect);
        // 一层柔晕 + 一层实线：暗底上才看得出来，又不会发光到什么程度。
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke * 2.4
            ..shader = shader
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke * 1.5
            ..shader = shader,
        );
        canvas.restore();
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SoundFlowPainter oldDelegate) {
    return oldDelegate.seconds != seconds ||
        oldDelegate.progress != progress ||
        oldDelegate.pulse != pulse ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.amplitude != amplitude;
  }
}

/// 内置 Logo：深墨绿圆角方块 + 薄荷绿声浪柱，无发光。
class _SoundWaveLogo extends StatelessWidget {
  const _SoundWaveLogo({
    required this.size,
    required this.seconds,
    required this.barColor,
    required this.tileColor,
  });

  final double size;
  final double seconds;
  final Color barColor;
  final Color tileColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _SoundWaveLogoPainter(
        seconds: seconds,
        barColor: barColor,
        tileColor: tileColor,
      ),
    );
  }
}

class _SoundWaveLogoPainter extends CustomPainter {
  _SoundWaveLogoPainter({
    required this.seconds,
    required this.barColor,
    required this.tileColor,
  });

  final double seconds;
  final Color barColor;
  final Color tileColor;

  /// 5 根声浪柱的初始高度，比例取自品牌 Logo。
  static const List<double> _barHeights = [0.156, 0.468, 0.787, 0.468, 0.156];

  /// 每根柱子各自的律动周期，起始相位都为 0，静止时与品牌图形一致。
  static const List<double> _barPeriods = [0.85, 0.75, 0.80, 0.75, 0.85];

  /// 两侧短柱摆幅更大，中间长柱更稳。
  static const List<double> _barAmplitudes = [0.24, 0.16, 0.12, 0.16, 0.24];

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final bounds = Offset.zero & size;

    // 深色圆角底板。
    canvas.drawRRect(
      RRect.fromRectAndRadius(bounds, Radius.circular(side * 0.09)),
      Paint()..color = tileColor,
    );

    // 居中声浪柱。
    final barWidth = side * 0.071;
    final gap = side * 0.085;
    final totalWidth =
        _barHeights.length * barWidth + (_barHeights.length - 1) * gap;
    final startX = (side - totalWidth) / 2;
    final barPaint = Paint()..color = barColor;

    for (var i = 0; i < _barHeights.length; i++) {
      // 两侧柱子与中间柱反向摆动，看起来像真的声浪。
      final oscillation = i == 0 || i == _barHeights.length - 1
          ? -math.sin(seconds * 2 * math.pi / _barPeriods[i])
          : math.sin(seconds * 2 * math.pi / _barPeriods[i]);
      final height =
          side * _barHeights[i] * (1 + _barAmplitudes[i] * oscillation);
      final rect = Rect.fromLTWH(
        startX + i * (barWidth + gap),
        (side - height) / 2,
        barWidth,
        height,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(barWidth * 0.28)),
        barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SoundWaveLogoPainter oldDelegate) {
    return oldDelegate.seconds != seconds ||
        oldDelegate.barColor != barColor ||
        oldDelegate.tileColor != tileColor;
  }
}
