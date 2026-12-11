// lib/ui/glass_frost.dart
//
// 玻璃卡（M4 重建）：逐条对译 `src/styles/app.css` 的 `.player` / `.panel` /
// `.app__main` 那三套「透明 + 磨砂」，**按 CSS 的绘制层序**重排。
//
// ---- CSS 事实（app.css:430-507 / 4797-4873 / 1422-1449）----
//   · `.player` / `.panel` / `.app__main` 自己画：卡面渐变（165deg / 170deg）、
//     1px 描边、`--shadow-card`、`inset 0 1px 0 rgb(255 255 255 / frost*0.22)`、
//     `backdrop-filter: blur(16px+frost*34px) saturate(100%+frost*20%)`。
//   · 插画皮肤例外（2026-12-09，与中国风同算法）：磨砂只糊 KidsBackdrop
//     那张整页画（CSS `blur(frost * 10px)` / Flutter sigma `frost * 5`），
//     卡片本身不挂本层的 blur / 膜 / 高光；`frostBlurBase/Span` 只在其余皮肤用。
//   · `.glass-frost`（z-index:-2，元素里第一个子节点）：当前封面 `<img>`，
//     `inset:-16% / 132%`、`filter: blur(64px) saturate(1.06) brightness(0.68)`
//     （浅色 saturate 1.12 / brightness 1.24）、`opacity: frost*--frost-cover-opacity`
//     （深色 1.0、浅色 0.9，磨砂拉满时封面铺满整卡，只留一种色相）。
//   · `::before`（z-index:-1）：磨砂膜，`opacity: frost`，四层背景
//     （150deg sheen / 160deg veil / 左上 bloom 椭圆 / 右下 tint 椭圆）。
//     2026-11-30 起去掉 160px 颗粒层：1 图素 1 象素的噪声在手机上约占 3 个物理像素，
//     放大后就是「大颗粒、显脏」。干净磨砂靠模糊与雾面，不靠噪点。
//   · 负 z-index 子节点画在**元素的背景之上、内容之下**，所以真实层序是：
//         页面底色 → 卡面渐变 → 模糊封面色雾 → 磨砂膜 → 内容
//
// ---- 旧实现错在哪（用户「透明和磨砂的效果很差」）----
//   1. 整个玻璃层是 `GlassFrostLayer(child: 已经画好渐变的卡片)` —— 卡面渐变
//      最后画，把色雾与磨砂膜全压在下面：磨砂调得再高也只是一层几乎看不见的雾。
//   2. 封面 `<img>` 只是 `Image.file` 原图，`blur(44px) saturate brightness`
//      三个滤镜**一个都没接**（token 里有 `frostCoverBlur/Sat/Brightness` 但没人用）：
//      玻璃后面是一张锐利照片在半透明下透出来，而不是 React 那种一片色雾。
//   3. 少了 `inset 0 1px 0` 顶部高光；渐变角度写成 135deg（CSS 是 165/170deg）。
//   4. 颗粒用 8px 网格的稀疏白点，观感是「脏点」而不是胶片颗粒。
//
// ---- 2026-11-30（用户「透明和磨砂拉满，背景颗粒度很大、显得很脏」）----
//   旧实现把 CSS 的 160px feTurbulence 灰纱做成 1 图素 = 1 逻辑像素的贴图，
//   3x 屏上一颗颗粒就是 3 个物理像素；frost=1 时整层 100% 叠在背景上，
//   于是整屏都是粗颗粒。现在颗粒层彻底删掉，磨砂只留「强模糊 + 轻雾面 + 柔高光」，
//   背景是封面糊成的一片干净色雾，向酷狗那种干净底靠近。
//
// ---- 2026-11-28 再对一次（用户「磨砂背景还是有不同」）----
//   拿 Edge 单独渲染 `.app__main` 那一套 CSS 量出来的事实：
//   · 角度渐变（150/160/165deg）在 CSS 里的起止点是**按盒子投影算的**，
//     落在盒子外面（例：165deg 在 1618×808 的卡上是 (799,-89)→(1110,1070)）。
//     旧实现拿 `Alignment` 直接当端点，等于把渐变线压进盒子里：sheen 在左上
//     被压亮、卡面渐变在右下偏暗，两头都不对。
//
// ---- 2026-11-28 第三次（用户「图2背景有音符轮廓，图1没有」）----
//   `.glass-frost` 里那个 `<img>` 在 CSS 里**永远有 src**：没曲目时是
//   `DEFAULT_COVER`（`assets/covers/cover-default.svg`，就是黑胶上那张
//   「LOCAL TRACK」音符图），有曲目但四级兜底全空时是生成卡
//   （covers.tsx:72-84）。img 铺到卡面的 132% 再 `blur(64px)`，空态那张方图
//   被撑满整卡宽度、上下裁掉 —— React 截图里那个占半个卡面的巨大音符就是它。
//   Flutter 的 `coverPath` 在这两种情况下都是 `''`（cover_state.dart:96-101），
//   旧实现 `if (coverPath.isNotEmpty)` 直接把整层色雾跳过了，于是卡背后只剩
//   一条平滑渐变。现在色雾不再依赖「有没有封面文件」，空态自己补默认封面 /
//   生成卡当底图。
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/breakpoints.dart';
import '../core/platform_files.dart';
import '../cover/generated_cover.dart';
import '../playback/track.dart';
import '../state/player_state.dart';
import '../theme/app_tokens.dart';
import 'local_track_cover.dart';

/// CSS 角度（0deg = 朝上，顺时针）→ Flutter 的渐变轴。
///
/// `linear-gradient(<deg>, …)` 的方向向量在屏幕坐标（x 向右、y 向下）里是
/// `(sin θ, -cos θ)`；`begin/end` 取这条轴的 ±，Flutter 会按盒子把两端映射成
/// 对齐点。旧实现一律写 `topLeft→bottomRight`（= 135deg），与 165/170deg
/// 差出来的那点倾角正是「卡面看着不像 React」的来源之一。
({Alignment begin, Alignment end}) cssGradientAxis(double degrees) {
  final rad = degrees * math.pi / 180;
  final dx = math.sin(rad);
  final dy = -math.cos(rad);
  return (begin: Alignment(-dx, -dy), end: Alignment(dx, dy));
}

/// CSS 角度渐变在一张 [size] 的盒子里**真正的**起止点。
///
/// `linear-gradient(<deg>, …)` 的渐变线过盒子中心、方向 `(sin θ, -cos θ)`，
/// 长度是盒子在这条方向上的投影 `|w·sinθ| + |h·cosθ|`；起止点在线的两端，
/// 通常落在盒子**外面**（165deg 在 1618×808 上就是 (799,-89)→(1110,1070)）。
///
/// [cssGradientAxis] 给的 `Alignment` 会被 Flutter 解到盒内（±1 = 盒子边），
/// 等于把渐变线压短，斜角越大偏得越多：sheen 在左上被压亮、卡面渐变在右下
/// 偏暗。要逐像素对齐 CSS，端点必须按盒子算。
({Offset start, Offset end}) cssLinearGradientPoints(
  Size size,
  double degrees,
) {
  final rad = degrees * math.pi / 180;
  final dx = math.sin(rad);
  final dy = -math.cos(rad);
  final length = size.width * dx.abs() + size.height * dy.abs();
  final half = Offset(dx, dy) * (length / 2);
  final center = Offset(size.width / 2, size.height / 2);
  return (start: center - half, end: center + half);
}

/// 盒子坐标 → Flutter `Alignment`（允许超出 ±1：Flutter 会线性外推到盒外）。
Alignment _alignmentOf(Offset point, Size size) {
  if (size.width <= 0 || size.height <= 0) return Alignment.topLeft;
  return Alignment(
    point.dx / size.width * 2 - 1,
    point.dy / size.height * 2 - 1,
  );
}

/// `saturate()` + `brightness()` 合成为一个 4×5 颜色矩阵（先饱和后乘亮度，
/// 与 CSS 滤镜列表从左到右的作用顺序一致）。
List<double> saturateBrightnessMatrix(double saturate, double brightness) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722; // Rec.709 亮度权重（CSS/浏览器同口径）
  final sr = (1 - saturate) * lr;
  final sg = (1 - saturate) * lg;
  final sb = (1 - saturate) * lb;
  final b = brightness;
  return <double>[
    (sr + saturate) * b, sg * b, sb * b, 0, 0, //
    sr * b, (sg + saturate) * b, sb * b, 0, 0, //
    sr * b, sg * b, (sb + saturate) * b, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}

/// 磨砂玻璃卡：卡面渐变 + 模糊封面色雾 + 磨砂膜 + 顶部高光，全部按 CSS 层序。
///
/// [frostLevel] == 0 且不给 [colorA]/[colorB] 时原样返回 child（零开销，
/// 纯展示 / 测试 harness 的既有契约）。
class GlassFrostLayer extends StatelessWidget {
  const GlassFrostLayer({
    required this.child,
    required this.coverPath,
    this.frostLevel = 0,
    this.glassLevel = 1,
    this.frostBlurBase = 16,
    this.frostBlurSpan = 34,
    this.colorA,
    this.colorB,
    this.gradientDegrees = 165,
    this.shadow,
    this.radius = kRadiusXl,
    super.key,
  });

  final Widget child;

  /// 卡面圆角（裁剪用）。`0` = 铺满档：窄屏的播放卡直角铺到视口边缘
  /// （React `@media (max-width: 899px) { .player { border-radius: 0 } }`）。
  final double radius;

  /// 玻璃后垫的封面路径（`coverForDisplay` 的当前那张）；空串不垫。
  final String coverPath;

  /// 磨砂强度 0~1（ThemeState.frostLevel）。
  final double frostLevel;

  /// 背景模糊的**固定底噪**（sigma）：CSS `blur(16px + var(--frost-level) * 34px)`。
  ///
  /// 只给经典皮肤用。插画皮肤不再由本层糊卡（frostLevel 传 0），磨砂改由
  /// KidsBackdrop 糊整页画，与中国风 `sigma = frost * 5` 同口径。
  final double frostBlurBase;

  /// 背景模糊随磨砂增长的增量（sigma）：CSS `blur(... + frost * 34px)`。
  final double frostBlurSpan;

  /// 卡面不透明度 0~1（ThemeState.glassLevel）：卡面渐变色的 alpha 按它缩放
  /// （CSS `color-mix(in srgb, --card-a calc(--glass-level * 100%), transparent)`）。
  final double glassLevel;

  /// 卡面渐变两端色（**未缩放**的 token 原色，如 `cardA/cardB`）。
  /// 传了就由本层在磨砂层之下画卡面；不传就沿用调用方自己画好的卡面。
  final Color? colorA;
  final Color? colorB;

  /// 卡面渐变角度（`.player` = 165、`.panel` = 170，app.css:444/:1435）。
  final double gradientDegrees;

  /// 卡外投影（CSS `box-shadow: var(--shadow-card)`）。
  ///
  /// **必须由本层在最外层画**：卡面渐变已经搬到本层内部，投影若还留在调用方的
  /// 装饰里，就会画在卡面/磨砂层之上（实测表现为播放列上盖着一块灰色板）。
  final List<BoxShadow>? shadow;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final frost = frostLevel.clamp(0.0, 1.0);
    final level = glassLevel.clamp(0.0, 1.0);
    final hasFace = colorA != null && colorB != null;
    if (frost <= 0 && !hasFace) return child;

    final axis = cssGradientAxis(gradientDegrees);
    final face = hasFace
        ? LayoutBuilder(
            key: const Key('glass-face'),
            builder: (context, constraints) {
              // 端点要按盒子的实际尺寸算（CSS 的渐变线两端在盒外）；拿不到
              // 有限约束时退回旧的 Alignment 口径。
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              final points = size.width.isFinite && size.height.isFinite
                  ? cssLinearGradientPoints(size, gradientDegrees)
                  : null;
              return DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: points == null
                        ? axis.begin
                        : _alignmentOf(points.start, size),
                    end: points == null
                        ? axis.end
                        : _alignmentOf(points.end, size),
                    colors: [
                      colorA!.withValues(alpha: colorA!.a * level),
                      colorB!.withValues(alpha: colorB!.a * level),
                    ],
                  ),
                ),
              );
            },
          )
        : null;

    // 1~5 全是**静态**装饰：卡面渐变、背景模糊、封面雾、磨砂膜、上沿高光。
    // 它们单独装进一个 RepaintBoundary —— 内容层（黑胶旋转、频谱、歌词滚动）
    // 逐帧重绘时不会把它们带着一起重绘。
    //
    // 这条对 Windows 端是决定性的一步：`BackdropFilter` 的整卡大半径高斯模糊
    // （sigma 16+frost*26，覆盖一整张卡）是栅格化阶段才执行的图层，它所在的
    // 边界一旦被重绘，模糊就每帧重算一遍。原来装饰层和内容层同在一个 Stack、
    // 同一个边界里，于是播放（黑胶/频谱逐帧）、滚动列表、拖动缩放窗口这三种
    // 情况都会让整卡重做一次模糊 —— 核显机型上正好把 GPU 顶到接近满载。
    // 隔开边界之后，模糊只在窗口尺寸/主题变化时重算一次，播放中每帧只剩
    // 黑胶和频谱自己那块小面积绘制。
    final decorations = Stack(
      children: [
        // 1 · 背景模糊由外层的 blurLayer 负责（不能进 RepaintBoundary）。
        // 2 · 卡面渐变（alpha 跟「透明」滑杆）
        if (face != null) Positioned.fill(child: face),
        // 3 · 玻璃后封面雾（`.glass-frost`，z-index -2）
        //
        // 不再用 `coverPath.isNotEmpty` 当开关：CSS 的 `<img>` 在空态也有 src
        // （DEFAULT_COVER / 生成卡），只是 Flutter 这边拿不到文件路径而已。
        if (frost > 0)
          Positioned.fill(
            key: const Key('glass-cover-fog'),
            child: Opacity(
              opacity: (frost * tokens.frostCoverOpacity).clamp(0.0, 1.0),
              child: _CoverFog(path: coverPath, tokens: tokens),
            ),
          ),
        // 4 · 磨砂膜（`::before`，z-index -1）
        if (frost > 0)
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: frost,
                // 膜本身是静态画面：单独栅格化一次，之后每帧只做图层合成。
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _FrostMembranePainter(tokens: tokens),
                    isComplex: true,
                    willChange: false,
                  ),
                ),
              ),
            ),
          ),
        // 5 · `inset 0 1px 0 rgb(255 255 255 / frost*0.22)`：玻璃上沿那道细高光
        if (frost > 0)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 1,
            child: IgnorePointer(
              child: ColoredBox(
                key: const Key('glass-top-highlight'),
                color: const Color(0xFFFFFFFF).withValues(alpha: frost * 0.22),
              ),
            ),
          ),
      ],
    );

    final surface = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        // 内容（最后一个非定位子节点）决定盒子大小；装饰层用 Positioned.fill
        // 铺满它 —— 这样窄屏「高度由内容决定」的卡片也不会拿到无界约束。
        // （内层 Stack 只有定位子节点，会直接取满 tighten 后的约束。）
        children: [
          // 0 · 背景模糊（`backdrop-filter`）。**不能放进 RepaintBoundary**：
          //     BackdropFilter 只能糊同一图层里它之前画过的内容，被边界隔开
          //     之后父图层里只剩它自己，模糊就完全失效 —— 这正是「磨砂滑杆
          //     拖了没反应」的原因。单独做成一层，滑杆变化时换 key 强制重做。
          if (frost > 0)
            Positioned.fill(
              child: BackdropFilter(
                key: ValueKey<String>('glass-blur-${(frost * 100).round()}'),
                filter: ui.ImageFilter.compose(
                  outer: ui.ColorFilter.saturation(1 + frost * 0.20),
                  inner: ui.ImageFilter.blur(
                    sigmaX: frostBlurBase + frost * frostBlurSpan,
                    sigmaY: frostBlurBase + frost * frostBlurSpan,
                  ),
                ),
                child: const SizedBox.expand(),
              ),
            ),
          Positioned.fill(child: RepaintBoundary(child: decorations)),
          // 6 · 内容（画在最后 = 最上层）
          child,
        ],
      ),
    );

    // 卡外投影：**只画在盒子外面**（CSS `box-shadow` 的语义）。
    //
    // Flutter 的 BoxShadow 是「把整个盒子填一遍再模糊」，盒子内部那块会被
    // 卡面（半透明渐变）透出来 —— 透明度调高时整列会长出一块灰板，而 CSS 里
    // 盒子下面根本没有阴影。所以这里自己画「盒子外那一圈」。
    // 卡外投影同样是静态的：60px 的大半径阴影（sigma≈30）盖住一整块环，每帧
    // 重画一次也不便宜，所以和装饰层一样单独栅格化一次。它画在卡面**之后**
    // （z 更靠下），顺序与原来的 CustomPaint(child: surface) 一致。
    if (shadow == null || shadow!.isEmpty) return surface;
    return Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _OutsideShadowPainter(shadows: shadow!, radius: radius),
            ),
          ),
        ),
        surface,
      ],
    );
  }
}

/// 把 `box-shadow` 画成盒子外面的环：盒子内部留空（挖掉圆角矩形）。
class _OutsideShadowPainter extends CustomPainter {
  const _OutsideShadowPainter({required this.shadows, required this.radius});

  final List<BoxShadow> shadows;

  /// 盒子圆角（与 [GlassFrostLayer.radius] 同源；0 表示直角铺满档）。
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    // 卡片在换主题/换档位的那一帧可能拿到 0 尺寸；负 spread 会把空盒子再缩成
    // 负宽高，RRect 构造直接断言失败（debug 下崩在这一帧）。
    if (size.isEmpty) return;
    final box = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(math.min(radius, size.shortestSide / 2)),
    );
    final hole = Path()..addRRect(box);
    for (final s in shadows) {
      final spread = s.spreadRadius;
      final rect = (Offset.zero & size).shift(s.offset).inflate(spread);
      if (rect.width <= 0 || rect.height <= 0) continue;
      final radius = math.max(0.0, this.radius + spread);
      final shape = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            rect,
            Radius.circular(math.min(radius, rect.shortestSide / 2)),
          ),
        );
      final ring = Path.combine(PathOperation.difference, shape, hole);
      final paint = Paint()..color = s.color;
      if (s.blurRadius > 0) {
        // Skia 的 BoxShadow 模糊半径 ≈ 2σ。
        paint.maskFilter = MaskFilter.blur(BlurStyle.normal, s.blurRadius / 2);
      }
      canvas.drawPath(ring, paint);
    }
  }

  @override
  bool shouldRepaint(_OutsideShadowPainter old) =>
      old.shadows != shadows || old.radius != radius;
}

/// `.glass-frost img`：当前封面 → 一片色雾。
///
/// CSS 是 `<img>` 铺到 132%（inset -16%）再套 `blur(64px) saturate(1.06)
/// brightness(0.68)`。这里同样 1.32 倍外扩，模糊 + 饱和/亮度矩阵走
/// `ImageFiltered`（先模糊、后调色，与 CSS 滤镜顺序一致）。解码按 256px 宽
/// 预缩：64px 的高斯模糊本来就把细节抹平了，省掉一次大图解码。
///
/// 没有封面文件时退回 React 的兜底链（covers.tsx:72-84）：
///   · 当前没有曲目 → `DEFAULT_COVER`（黑胶上那张「LOCAL TRACK」音符图）；
///   · 有曲目但内嵌 / 在线匹配 / 写真三级都空 → 生成卡（`GeneratedCoverPainter`，
///     与碟面、灯箱用的是同一份派生量）。
/// 两者都是方图套 `object-fit: cover` 铺到 132%：空态那张音符会被撑到整卡
/// 宽度、上下裁掉 —— 正是 React 截图里那个巨大音符轮廓的来源。
class _CoverFog extends StatelessWidget {
  const _CoverFog({required this.path, required this.tokens});

  final String path;
  final AppTokens tokens;

  @override
  Widget build(BuildContext context) {
    // 只在「没有封面文件」时才需要知道当前曲目（决定用默认封面还是生成卡）；
    // 空态用 nullable 泛型取：测试里没有 Provider 时返回 null，不抛。
    final track = context.watch<PlayerState?>()?.current;
    // 图源走平台层（桌面 FileImage / Web MemoryImage）；拿不到就走兜底图。
    final provider = path.isNotEmpty && platformExistsSync(path)
        ? platformImageProvider(path)
        : null;

    final Widget artwork;
    if (provider != null) {
      artwork = Image(
        image: ResizeImage(provider, width: 256),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        errorBuilder: (context, error, stack) => _FallbackCoverArt(track),
      );
    } else {
      artwork = _FallbackCoverArt(track);
    }

    return RepaintBoundary(
      child: ImageFiltered(
        imageFilter: ui.ImageFilter.compose(
          outer: ui.ColorFilter.matrix(
            saturateBrightnessMatrix(
              tokens.frostCoverSat,
              tokens.frostCoverBrightness,
            ),
          ),
          inner: ui.ImageFilter.blur(
            sigmaX: tokens.frostCoverBlur,
            sigmaY: tokens.frostCoverBlur,
          ),
        ),
        child: Transform.scale(scale: 1.32, child: artwork),
      ),
    );
  }
}

/// 无封面文件时的底图：方图按 `object-fit: cover` 铺满外扩后的 ≥ 卡面。
///
/// CSS 里 `<img>` 是「方图 + object-fit: cover」，所以在宽卡上会按**宽**放大、
/// 上下裁掉；`FittedBox(fit: BoxFit.cover)` 逐字等价（`LocalTrackCoverPainter`
/// 自己按短边铺、多出的一侧居中，只在正方盒里等价，不能直接当 cover 用）。
class _FallbackCoverArt extends StatelessWidget {
  const _FallbackCoverArt(this.track);

  /// null = 还没有曲目 → 默认封面；非 null = 生成卡。
  final Track? track;

  @override
  Widget build(BuildContext context) {
    final track = this.track;
    final painter = track == null
        ? const LocalTrackCoverPainter()
        : GeneratedCoverPainter(generatedCoverSpec(track.artist, track.title));
    return FittedBox(
      // 600 是生成卡的设计边长、400 是默认封面；方盒只当「可缩放的原图」，
      // 具体比例由 FittedBox 决定，两者都清晰（矢量画）。
      fit: BoxFit.cover,
      child: SizedBox.square(
        dimension: 600,
        child: CustomPaint(painter: painter, isComplex: true),
      ),
    );
  }
}

/// 磨砂膜 painter：`::before` 的四层背景，逐条对译 app.css。
class _FrostMembranePainter extends CustomPainter {
  _FrostMembranePainter({required this.tokens});

  final AppTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // CSS 的 `background-image` 第一层在最上面，所以这里**倒着画**：
    // tint（最底）→ bloom → veil → sheen（最上）。
    // 旧实现按 CSS 书写顺序画，sheen 反而沉到最底，被 veil 压暗。
    // 1) tint：`radial-gradient(90% 80% at 100% 100%, tint, transparent 64%)`
    _ellipseRadial(
      canvas,
      size,
      center: Offset(size.width, size.height),
      rx: size.width * 0.9,
      ry: size.height * 0.8,
      color: tokens.frostTint,
      stop: 0.64,
    );
    // 2) bloom：`radial-gradient(120% 90% at 16% 0%, bloom, transparent 62%)`
    _ellipseRadial(
      canvas,
      size,
      center: Offset(size.width * 0.16, 0),
      rx: size.width * 1.2,
      ry: size.height * 0.9,
      color: tokens.frostBloom,
      stop: 0.62,
    );
    // 3) veil：`linear-gradient(160deg, veil-a, veil-b)`
    final veil = cssLinearGradientPoints(size, 160);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(veil.start, veil.end, [
          tokens.frostVeilA,
          tokens.frostVeilB,
        ]),
    );
    // 4) sheen：`linear-gradient(150deg, sheen-a, sheen-b 58%, transparent)`
    final sheen = cssLinearGradientPoints(size, 150);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          sheen.start,
          sheen.end,
          [
            tokens.frostSheenA,
            tokens.frostSheenB,
            tokens.frostSheenA.withValues(alpha: 0),
          ],
          [0, 0.58, 1],
        ),
    );
  }

  /// CSS 的 `at 16% 0%` 之类是**椭圆**径向：Flutter 的 radial 只有圆，所以
  /// 先把画布按 ry/rx 压扁，再按 rx 画圆。
  void _ellipseRadial(
    Canvas canvas,
    Size size, {
    required Offset center,
    required double rx,
    required double ry,
    required Color color,
    required double stop,
  }) {
    if (rx <= 0 || ry <= 0) return;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(1, ry / rx);
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        Offset.zero,
        rx,
        [color, color.withValues(alpha: 0)],
        [0, stop],
      );
    // 压扁后的坐标系里铺一张足够大的矩形；shader 默认 clamp，超出即全透明。
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset.zero,
        width: size.width * 3,
        height: size.height * 3 * (rx / ry),
      ),
      paint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FrostMembranePainter oldDelegate) =>
      oldDelegate.tokens != tokens;
}
