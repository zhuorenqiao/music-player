/**
 * components/SplashPage.tsx —— 开屏页（暗色留白排版：左上品牌、大字「听」、一条细线与薄荷绿光点）
 *
 * 与 Flutter `lib/ui/splash_page.dart` 逐项对齐（改一处必须改另一处）：
 * · 两套版式，断点同为 `宽 ≥900 且高 ≥480`：
 *   - 窄屏：品牌行 / 大字 / 竖线光点 / 底部文案，页边距 max(安全区, 28/22/28/26)；
 *   - 大屏：海报式构图 —— 更大的「听」、横贯画面的流动声波线、正中的唱片纹、
 *     右页边的竖线与文案块、左下角一行小字。
 * · 时序按 2 秒归一化，与 Flutter 完全同表（品牌 0–0.26、大字 0.08–0.44、
 *   细线 0.32–0.55、光点 0.50–0.64、底部短线 0.46–0.64、文案 0.54–0.74；
 *   大屏另有声波绘制 0.30–0.64、高光 0.52–1.0、光点 0.66–0.82、文案 0.50–0.72）。
 * · 颜色固定用品牌版（墨黑 + 纸白 + 薄荷绿），**不跟主题**：这是设计稿里的品牌
 *   时刻，浅色主题下也要是这一屏（Flutter 侧 `SplashGate` 注释同义）。
 *
 * 为什么版式数字都写在 JS 里、而不是交给 CSS 媒体查询：Flutter 那套是按
 * 视口宽高算出来的（「听」的字号是 min(内容高 58%, 内容宽 36%, 720)，光点、
 * 声波振幅、文案块位置全都挂在它上面），CSS 里复刻同样的依赖链既写不出来，
 * 也会在缩放时和 Flutter 对不上。这里量一次视口，照抄同样的算式。
 */

import {
  useEffect,
  useId,
  useRef,
  useState,
  type CSSProperties,
  type ReactNode,
} from 'react';

/** 断点：与 Flutter `Breaks.desktop` / `Breaks.ultra` 同值。 */
const BREAK_DESKTOP = 900;
const BREAK_ULTRA = 1680;

/** 大屏海报版的最低高度：横条窗口（例如 1440×360）不硬套海报。 */
const BREAK_LARGE_HEIGHT = 480;

/**
 * 时间轴单帧最多前进多少毫秒（约 6 帧）。
 *
 * 开屏按逐帧累加推进：浏览器掉帧、标签切后台、窗口被遮挡、首屏 JS 还在解析时，
 * rAF 的两帧之间可能隔着几百毫秒。按墙钟算，回到前台的第一帧就直接结算到终态，
 * 用户看到的是「动画没播完就进了首页」。夹住单帧步长，丢掉的时间会在后面补播，
 * 代价只是个位数的毫秒误差（真实 60fps 时一帧 16.7ms，远不到这个上限）。
 */
const MAX_FRAME_STEP_MS = 100;

/**
 * canvas 量字用的字体栈：必须与 `app.css` 的 `--font` 逐字一致。
 *
 * 读 CSS 变量拿不到稳定值（首帧时样式可能还没应用，`--font` 会是空串，
 * 量出来的宽度会退回 serif）—— 这里直接写同一份，改 `--font` 时记得同步。
 */
const SPLASH_FONT =
  '-apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", '
  + '"Hiragino Sans GB", "Microsoft YaHei", "Noto Sans SC", sans-serif';

/** 把 `#rrggbb` 与透明度拼成 `rgba()`。开屏只用固定品牌色，不接主题 token。 */
function withAlpha(hex: string, alpha: number): string {
  const value = Number.parseInt(hex.slice(1), 16);
  const r = (value >> 16) & 0xff;
  const g = (value >> 8) & 0xff;
  const b = value & 0xff;
  return `rgba(${r}, ${g}, ${b}, ${alpha})`;
}

/** 两色线性插值（`Color.lerp` 的同义实现），只用于背景渐变的下端色。 */
function mixHex(from: string, to: string, amount: number): string {
  const parse = (hex: string) => {
    const value = Number.parseInt(hex.slice(1), 16);
    return [(value >> 16) & 0xff, (value >> 8) & 0xff, value & 0xff];
  };
  const [r1, g1, b1] = parse(from);
  const [r2, g2, b2] = parse(to);
  const mix = (a: number, b: number) => Math.round(a + (b - a) * amount);
  return `rgb(${mix(r1, r2)}, ${mix(g1, g2)}, ${mix(b1, b2)})`;
}

const clamp01 = (value: number): number => (value < 0 ? 0 : value > 1 ? 1 : value);

/** 把整体进度 [t]（0~1）映射到 [begin]~[end] 区间并裁剪。 */
function segment(t: number, begin: number, end: number): number {
  if (end <= begin) return t >= end ? 1 : 0;
  return clamp01((t - begin) / (end - begin));
}

const easeOutCubic = (p: number): number => 1 - (1 - p) ** 3;

/** Flutter `Curves.easeOutBack` 的同一条曲线。 */
const easeOutBack = (p: number): number => {
  const c1 = 1.70158;
  const c3 = c1 + 1;
  return 1 + c3 * (p - 1) ** 3 + c1 * (p - 1) ** 2;
};

/** 系统是不是要求减少动效（对应 Flutter 的 `MediaQuery.disableAnimationsOf`）。 */
export function prefersReducedMotion(): boolean {
  return (
    typeof window !== 'undefined'
    && typeof window.matchMedia === 'function'
    && window.matchMedia('(prefers-reduced-motion: reduce)').matches
  );
}

/** 视口宽高（对应 `MediaQuery.sizeOf`）：换窗口大小 / 转屏时重算版式。 */
function useViewportSize(): { width: number; height: number } {
  const [size, setSize] = useState(() => ({
    width: window.innerWidth,
    height: window.innerHeight,
  }));
  useEffect(() => {
    const onChange = () => {
      setSize((prev) => {
        const next = { width: window.innerWidth, height: window.innerHeight };
        return prev.width === next.width && prev.height === next.height ? prev : next;
      });
    };
    window.addEventListener('resize', onChange);
    window.addEventListener('orientationchange', onChange);
    return () => {
      window.removeEventListener('resize', onChange);
      window.removeEventListener('orientationchange', onChange);
    };
  }, []);
  return size;
}

/**
 * 量「听」的排版框：字号 → 字宽 + 墨迹底边到盒顶的距离。
 *
 * 大屏要把大字的**墨迹底边**压在声波线上（Flutter 用
 * `computeDistanceToActualBaseline(ideographic)` + 0.06em 的下伸补偿来落位）。
 * CSS 没有表意基线，这里用 canvas 的字体度量反推：line-height: 1 的行盒里，
 * 基线落在 `(字号 - (ascent + descent)) / 2 + ascent`，再加字形自身的下伸
 * （`actualBoundingBoxDescent`）就是墨迹底边。按文本框底对齐会让大字整体
 * 低 0.1em 上下 —— 声波线就横在字腰上了。
 */
const heroMeasureCache = new Map<string, { width: number; inkBottom: number }>();

function measureHero(fontSize: number, text: string): { width: number; inkBottom: number } {
  // 每帧都要读一次（字号随窗口变），但同一字号的结果不会变 —— 缓存住，
  // 别在 60fps 的循环里反复建 canvas。
  const key = `${fontSize}:${text}`;
  const cached = heroMeasureCache.get(key);
  if (cached) return cached;

  const fallback = { width: fontSize, inkBottom: fontSize * 0.94 };
  if (typeof document === 'undefined') return fallback;
  const context = document.createElement('canvas').getContext('2d');
  if (!context) return fallback;
  context.font = `300 ${fontSize}px ${SPLASH_FONT}`;
  const metrics = context.measureText(text);
  const ascent = metrics.fontBoundingBoxAscent ?? fontSize * 0.88;
  const descent = metrics.fontBoundingBoxDescent ?? fontSize * 0.12;
  const inkDescent = metrics.actualBoundingBoxDescent ?? fontSize * 0.06;
  const baseline = (fontSize - (ascent + descent)) / 2 + ascent;
  const result = { width: metrics.width, inkBottom: baseline + inkDescent };
  heroMeasureCache.set(key, result);
  return result;
}

export interface SplashPageProps {
  /** 动画总时长（毫秒），默认 2000。 */
  duration?: number;
  /** 自定义 Logo（优先级最高，与 Flutter `logo` 同义）。 */
  logo?: ReactNode;
  /** Logo 显示尺寸（正方形边长）。 */
  logoSize?: number;
  /** 品牌名。 */
  title?: string;
  /** 右上角的小号英文。 */
  englishTitle?: string;
  /** 版面中间的大字。 */
  heroText?: string;
  /** 底部文案。 */
  tagline?: string;
  /** 动画播完（默认 2 秒）后的回调，通常在这里切首页。 */
  onCompleted?: () => void;
  /** 暗色背景。 */
  backgroundColor?: string;
  /** 浅色文字（由纸白反相而来）。 */
  textColor?: string;
  /** 点缀色（细线末端的光点、底部短线）。 */
  accentColor?: string;
  /** Logo 底板颜色（深墨绿方块）。 */
  logoTileColor?: string;
  /** Logo 声浪柱颜色（薄荷绿）。 */
  logoBarColor?: string;
  /** 附加类名（`is-leaving` 的淡出就是从这里挂上去的）。 */
  className?: string;
}

export function SplashPage({
  duration = 2000,
  logo,
  logoSize = 40,
  title = '流光音乐',
  englishTitle = 'LIU GUANG',
  heroText = '听',
  tagline = '把此刻，交给声音',
  onCompleted,
  backgroundColor = '#0B0E0D',
  textColor = '#F4F1E9',
  accentColor = '#2DE6A8',
  logoTileColor = '#102223',
  logoBarColor = '#2DE6A8',
  className,
}: SplashPageProps) {
  const { width, height } = useViewportSize();
  const [progress, setProgress] = useState(0);
  const uid = useId().replace(/:/g, '');

  // 回调走 ref：父组件每次重渲染都会重挂一次 `onCompleted`，直接进依赖数组
  // 会让时间轴整段从头开始（开屏就会「重新播一遍」）。
  const completedRef = useRef(onCompleted);
  completedRef.current = onCompleted;

  // 时间轴就是 Flutter 的 AnimationController（线性，0 → 1 走满 duration）。
  // 用 rAF 而不是 CSS 动画：光点呼吸、声波、Logo 声浪柱都按「秒」连续计算，
  // 交给关键帧写不出来，也拿不到逐帧的 seconds。
  //
  // 时间轴按**逐帧累加**推进，而不是 `now - 起点`：
  // 浏览器在标签切到后台、窗口被遮住、主线程被首页挂载占住时，rAF 会停发或
  // 掉帧，两帧之间可能隔着好几百毫秒甚至好几秒。按墙钟算的话，回到前台那
  // 一帧就直接 t = 1 —— 用户看到的就是「动画还没播完就跳到音乐页面」。
  // 单帧最多前进 MAX_FRAME_STEP_MS，等于把丢掉的帧「补播」回来。
  useEffect(() => {
    let frame = 0;
    let last = 0;
    let elapsed = 0;
    let completed = false;
    const finish = () => {
      if (completed) return;
      completed = true;
      completedRef.current?.();
    };
    if (prefersReducedMotion()) {
      // 与 Flutter 同义：直接到终态，并在帧后再回调，不在渲染期间改父组件状态。
      setProgress(1);
      frame = window.requestAnimationFrame(finish);
      return () => window.cancelAnimationFrame(frame);
    }
    // 从后台切回来时重新对齐，不把离开的这段时间算进时间轴（rAF 在后台本来
    // 就停发，这里只是上双保险：某些浏览器只把窗口判为遮挡、不触发停发）。
    const realign = () => {
      last = 0;
    };
    document.addEventListener('visibilitychange', realign);
    // 兜底：万一 rAF 被环境吃掉（文档可见却一帧都不给），别让开屏把界面永久盖住。
    let lastTick = performance.now();
    const watchdog = window.setInterval(() => {
      if (document.visibilityState === 'visible' && performance.now() - lastTick > 4000) finish();
    }, 1000);
    const tick = (now: number) => {
      lastTick = performance.now();
      if (!last) last = now;
      elapsed += Math.min(now - last, MAX_FRAME_STEP_MS);
      last = now;
      const t = Math.min(1, elapsed / duration);
      setProgress(t);
      if (t >= 1) {
        finish();
        return;
      }
      frame = window.requestAnimationFrame(tick);
    };
    frame = window.requestAnimationFrame(tick);
    return () => {
      window.cancelAnimationFrame(frame);
      window.clearInterval(watchdog);
      document.removeEventListener('visibilitychange', realign);
    };
  }, [duration]);

  const t = progress;
  const seconds = (t * duration) / 1000;
  const large = width >= BREAK_DESKTOP && height >= BREAK_LARGE_HEIGHT;
  const background = `linear-gradient(to bottom, ${backgroundColor}, ${mixHex(backgroundColor, accentColor, 0.04)})`;

  return (
    <div className={`splash${className ? ` ${className}` : ''}`} style={{ background }} aria-hidden="true">
      {large && (
        // 一层极淡的薄荷绿底光：铺满整屏（不塞进带页边距的容器里，否则页边
        // 会露出一个色块矩形边界）。只在桌面档加 —— 手机版留白本来就紧凑。
        // 圆心 Alignment(-0.55, 0.32) → 22.5% / 66%；半径 1.15 × 短边。
        <div
          className="splash__glow"
          style={{
            background: `radial-gradient(circle ${1.15 * Math.min(width, height)}px at 22.5% 66%, `
              + `${withAlpha(accentColor, 0.05)}, ${withAlpha(accentColor, 0)} 100%)`,
          }}
        />
      )}
      {large
        ? renderLarge(t, seconds, width, height, {
            logo,
            logoSize,
            title,
            englishTitle,
            heroText,
            tagline,
            textColor,
            accentColor,
            logoTileColor,
            logoBarColor,
            uid,
          })
        : renderCompact(t, seconds, width, {
            logo,
            logoSize,
            title,
            englishTitle,
            heroText,
            tagline,
            textColor,
            accentColor,
            logoTileColor,
            logoBarColor,
          })}
    </div>
  );
}

/** 两套版式共用的那几样入参，收成一个对象免得每层都摊开十几个参数。 */
interface SplashBrand {
  logo?: ReactNode;
  logoSize: number;
  title: string;
  englishTitle: string;
  heroText: string;
  tagline: string;
  textColor: string;
  accentColor: string;
  logoTileColor: string;
  logoBarColor: string;
}

// ---------------------------------------------------------------------------
// 窄屏版（宽 <900 或高 <480）：原移动端版式，与 Flutter `_buildCompact` 同构
// ---------------------------------------------------------------------------

function renderCompact(t: number, seconds: number, width: number, brand: SplashBrand) {
  // 与首页头部同一套品牌比例：窄屏收到 0.86，宽屏不再放大。
  // 分母 334 = 390 - 56，量的是**内容宽**（Flutter 那边 LayoutBuilder 在
  // SafeArea 里，拿到的是扣掉左右 28 之后的宽度，不是视口宽）。
  const contentWidth = width - 56;
  const scale = Math.min(Math.max(contentWidth / 334, 0.86), 1);
  const heroSize = 152 * scale;

  const appear = easeOutCubic(segment(t, 0, 0.26));

  const reveal = easeOutCubic(segment(t, 0.08, 0.44));
  const lineIn = easeOutCubic(segment(t, 0.32, 0.55));
  const dotIn = easeOutBack(segment(t, 0.5, 0.64));
  const pulse = segment(t, 0.66, 1);
  const dotPulse = 1 + 0.1 * Math.max(0, Math.sin(pulse * 2 * Math.PI));

  const lineHeight = heroSize * 0.94;
  const dotSize = 5.5 * scale;

  const ruleIn = easeOutCubic(segment(t, 0.46, 0.64));
  const tagIn = easeOutCubic(segment(t, 0.54, 0.74));

  return (
    <div className="splash__compact">
      {/* 品牌行：Logo / 品牌名 / 右上角小号英文 */}
      <div
        className="splash__brand"
        style={{ opacity: appear, transform: `translateY(${6 * (1 - appear)}px)` }}
      >
        <span className="splash__logo" style={{ width: brand.logoSize, height: brand.logoSize }}>
          <Logo seconds={seconds} size={brand.logoSize} custom={brand.logo} tile={brand.logoTileColor} bar={brand.logoBarColor} />
        </span>
        <span
          style={{
            marginLeft: 10,
            fontSize: 15,
            lineHeight: 1.1,
            fontWeight: 600,
            letterSpacing: '0.6px',
            color: brand.textColor,
          }}
        >
          {brand.title}
        </span>
        <span
          style={{
            marginLeft: 'auto',
            fontSize: 10,
            lineHeight: 1.1,
            fontWeight: 500,
            letterSpacing: '1.7px',
            color: withAlpha(brand.textColor, 0.4),
          }}
        >
          {brand.englishTitle}
        </span>
      </div>

      <div className="splash__spacer" />

      {/* 主视觉：大字从下方轻轻升起；右侧一条竖线长得过程里，末端光点弹出来。 */}
      <div style={{ position: 'relative', flex: 'none', height: heroSize * 1.1 }}>
        <div
          style={{
            position: 'absolute',
            left: 0,
            bottom: 0,
            fontSize: heroSize,
            lineHeight: 1,
            fontWeight: 300,
            whiteSpace: 'nowrap',
            color: brand.textColor,
            opacity: reveal,
            transform: `translateY(${22 * (1 - reveal)}px)`,
          }}
        >
          {brand.heroText}
        </div>
        <div
          style={{
            position: 'absolute',
            top: 2,
            right: 72 * scale,
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
          }}
        >
          <div
            style={{
              width: 1.2,
              height: lineHeight * lineIn,
              background: withAlpha(brand.textColor, 0.2),
            }}
          />
          <div style={{ height: 10 }} />
          <div
            style={{
              width: dotSize,
              height: dotSize,
              borderRadius: '50%',
              background: brand.accentColor,
              opacity: clamp01(dotIn),
              transform: `scale(${(0.5 + 0.5 * dotIn) * dotPulse})`,
              transformOrigin: 'center',
            }}
          />
        </div>
      </div>

      <div className="splash__spacer" />

      {/* 底部文案：一条短线先长出来，文案再跟上 */}
      <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'flex-start', flex: 'none' }}>
        <div
          style={{
            width: 34 * scale * ruleIn,
            height: 2,
            background: brand.accentColor,
          }}
        />
        <div style={{ height: 13 }} />
        <div
          style={{
            fontSize: 12.5,
            lineHeight: 1.2,
            fontWeight: 400,
            letterSpacing: '2px',
            color: withAlpha(brand.textColor, 0.62),
            opacity: tagIn,
            transform: `translateY(${8 * (1 - tagIn)}px)`,
          }}
        >
          {brand.tagline}
        </div>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// 大屏版：海报式构图（与 Flutter `_buildLarge` 同一套算式）
//
//   [logo] 流光音乐                                     LIU GUANG
//
//                                   LISTEN
//                               把此刻，交给声音
//     听  ⟶⟶ 流动声波线 ⟶⟶⟶⟶⟶⟶⟶⟶  ●
// ---------------------------------------------------------------------------

function renderLarge(
  t: number,
  seconds: number,
  width: number,
  height: number,
  brand: SplashBrand & { uid: string },
) {
  const ultra = width >= BREAK_ULTRA;

  const hPad = ultra ? 64 : 48;
  const topPad = ultra ? 40 : 32;
  const bottomPad = ultra ? 52 : 40;
  const logoSize = ultra ? 56 : 52;
  const brandGap = 30;

  const contentW = width - hPad * 2;
  const bodyH = height - topPad - bottomPad - logoSize - brandGap;

  // 主视觉：约占内容高度的 58%，同时不超过内容宽度的 36%，上限 720。
  const heroSize = Math.max(140, Math.min(Math.min(bodyH * 0.58, contentW * 0.36), 720));
  // 声波线所在高度：与「听」的底边齐平，上下页边大致 2:3，版面重心略偏下。
  const lineY = bodyH * 0.72;

  const hero = measureHero(heroSize, brand.heroText);
  const designW = width / 1440;
  const tagSize = 26 + 13 * Math.min(Math.max(designW, 0.9), 1.55);
  const labelSize = 9 + 3 * Math.min(Math.max(designW, 0.9), 1.55);
  const amp = 8 + 5 * Math.min(Math.max(designW, 0.9), 1.5);

  // 声波从大字右侧起笔，一直走到右页边。
  const waveStart = hero.width + 30;
  const waveWidth = Math.max(0, contentW - waveStart);
  const waveBand = amp * 4 + 28;

  const appear = easeOutCubic(segment(t, 0, 0.26));
  const reveal = easeOutCubic(segment(t, 0.08, 0.44));
  const draw = easeOutCubic(segment(t, 0.3, 0.64));
  const pulse = segment(t, 0.52, 1);
  const dotIn = easeOutBack(segment(t, 0.66, 0.82));
  const labelIn = easeOutCubic(segment(t, 0.42, 0.58));
  const tagIn = easeOutCubic(segment(t, 0.5, 0.72));
  const lineIn = easeOutCubic(segment(t, 0.4, 0.68));
  const breath = 1 + 0.08 * Math.max(0, Math.sin(pulse * 2 * Math.PI));
  const dotSize = 6 + 2 * Math.min(Math.max(designW, 0.9), 1.4);
  // 中间的唱片纹：半径跟着内容高度走，宽屏封顶 232，圆心略偏右一点；
  // 圆心定在 43% 让外圈正好与声波线相切（45% 时最外一圈会被切一刀）。
  const grooveIn = easeOutCubic(segment(t, 0.2, 0.54));
  const grooveR = Math.min(bodyH * 0.27, 232);
  const grooveCenterY = bodyH * 0.43;

  const brandRowStyle: CSSProperties = {
    opacity: appear,
    transform: `translateY(${8 * (1 - appear)}px)`,
  };

  return (
    <div
      className="splash__large"
      style={{ padding: `${topPad}px ${hPad}px ${bottomPad}px` }}
    >
      <div style={{ display: 'flex', alignItems: 'center', height: logoSize, ...brandRowStyle }}>
        <span className="splash__logo" style={{ width: logoSize, height: logoSize }}>
          <Logo seconds={seconds} size={logoSize} custom={brand.logo} tile={brand.logoTileColor} bar={brand.logoBarColor} />
        </span>
        <span
          style={{
            marginLeft: logoSize * 0.26,
            fontSize: logoSize * 0.34,
            lineHeight: 1.1,
            fontWeight: 600,
            letterSpacing: '0.8px',
            color: brand.textColor,
          }}
        >
          {brand.title}
        </span>
        <span
          style={{
            marginLeft: 'auto',
            fontSize: logoSize * 0.2,
            lineHeight: 1.1,
            fontWeight: 500,
            letterSpacing: `${logoSize * 0.055}px`,
            color: withAlpha(brand.textColor, 0.4),
          }}
        >
          {brand.englishTitle}
        </span>
      </div>

      <div style={{ height: brandGap }} />

      <div style={{ position: 'relative', width: contentW, height: bodyH }}>
        {/* 唱片纹：一组极细的同心圆，把正中间这块空撑成一个「面」 */}
        <div
          style={{
            position: 'absolute',
            left: contentW * 0.57 - grooveR,
            top: grooveCenterY - grooveR,
            width: grooveR * 2,
            height: grooveR * 2,
            opacity: grooveIn,
            transform: `scale(${0.94 + 0.06 * grooveIn})`,
            transformOrigin: 'center',
          }}
        >
          <Groove
            size={grooveR * 2}
            fill={grooveIn}
            seconds={seconds}
            ringColor={brand.textColor}
            accentColor={brand.accentColor}
          />
        </div>

        {/* 主声波线：一条克制的细线，横贯右侧整片空白 */}
        {waveWidth > 0 && (
          <div
            style={{
              position: 'absolute',
              left: waveStart,
              top: lineY - waveBand / 2,
              width: waveWidth,
              height: waveBand,
            }}
          >
            <SoundFlow
              uid={brand.uid}
              width={waveWidth}
              height={waveBand}
              seconds={seconds}
              progress={draw}
              pulse={pulse}
              amplitude={amp}
              lineColor={withAlpha(brand.textColor, 0.32)}
              accentColor={brand.accentColor}
            />
          </div>
        )}

        {/* 末端光点：随声波线一起出现，之后轻微呼吸 */}
        {waveWidth > 40 && (
          <div
            style={{
              position: 'absolute',
              left: contentW - dotSize / 2,
              top: lineY - dotSize / 2,
              width: dotSize,
              height: dotSize,
              borderRadius: '50%',
              background: brand.accentColor,
              opacity: clamp01(dotIn),
              transform: `scale(${(0.6 + 0.4 * dotIn) * breath})`,
              transformOrigin: 'center',
            }}
          />
        )}

        {/* 大字：左边压住整块版面，墨迹底边正好落在声波线上 */}
        <div
          style={{
            position: 'absolute',
            left: 0,
            top: lineY - hero.inkBottom,
            fontSize: heroSize,
            lineHeight: 1,
            fontWeight: 300,
            whiteSpace: 'nowrap',
            color: brand.textColor,
            opacity: reveal,
            transform: `translateY(${26 * (1 - reveal)}px)`,
          }}
        >
          {brand.heroText}
        </div>

        {/* 右页边一根竖线：从品牌行下方一直垂到声波线末端 */}
        <div
          style={{
            position: 'absolute',
            right: 0,
            top: 0,
            width: 1.2,
            height: lineY * lineIn,
            background: withAlpha(brand.textColor, 0.18),
          }}
        />

        {/* 文案块贴着竖线放在右半幅的中段：底边落在声波线上方 96px */}
        <div
          style={{
            position: 'absolute',
            right: 26,
            bottom: bodyH - lineY + 96,
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'flex-end',
          }}
        >
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              opacity: labelIn,
            }}
          >
            <span
              style={{
                width: labelSize * 0.6,
                height: labelSize * 0.6,
                borderRadius: '50%',
                background: withAlpha(brand.accentColor, 0.7),
              }}
            />
            <span style={{ width: labelSize * 0.9 }} />
            <span
              style={{
                fontSize: labelSize,
                lineHeight: 1,
                fontWeight: 500,
                letterSpacing: `${labelSize * 0.45}px`,
                color: withAlpha(brand.accentColor, 0.85),
              }}
            >
              LISTEN
            </span>
          </div>
          <div style={{ height: tagSize * 0.55 }} />
          <div
            style={{
              fontSize: tagSize,
              lineHeight: 1.2,
              fontWeight: 400,
              letterSpacing: `${tagSize * 0.16}px`,
              color: withAlpha(brand.textColor, 0.78),
              opacity: tagIn,
              transform: `translateY(${10 * (1 - tagIn)}px)`,
            }}
          >
            {brand.tagline}
          </div>
        </div>

        {/* 左下角一行小字：压住底层页边，和大字形成「疏—密」收口 */}
        <div
          style={{
            position: 'absolute',
            left: 0,
            bottom: 4,
            fontSize: labelSize * 0.92,
            lineHeight: 1,
            fontWeight: 500,
            letterSpacing: `${labelSize * 0.3}px`,
            color: withAlpha(brand.textColor, 0.3),
            opacity: tagIn,
          }}
        >
          LIGHT MUSIC PLAYER
        </div>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// 内置 Logo：深墨绿圆角方块 + 5 根薄荷绿声浪柱（与 Flutter `_SoundWaveLogoPainter` 同参数）
// ---------------------------------------------------------------------------

/** 5 根声浪柱的初始高度，比例取自品牌 Logo。 */
const BAR_HEIGHTS = [0.156, 0.468, 0.787, 0.468, 0.156];
/** 每根柱子各自的律动周期，起始相位都为 0，静止时与品牌图形一致。 */
const BAR_PERIODS = [0.85, 0.75, 0.8, 0.75, 0.85];
/** 两侧短柱摆幅更大，中间长柱更稳。 */
const BAR_AMPLITUDES = [0.24, 0.16, 0.12, 0.16, 0.24];

function Logo({
  seconds,
  size,
  custom,
  tile,
  bar,
}: {
  seconds: number;
  size: number;
  custom?: ReactNode;
  tile: string;
  bar: string;
}) {
  if (custom) return <>{custom}</>;

  // 用 0~100 的坐标画，再按 size 缩放：所有比例都与 Flutter 的 side * k 一一对应。
  const barWidth = 7.1;
  const gap = 8.5;
  const total = BAR_HEIGHTS.length * barWidth + (BAR_HEIGHTS.length - 1) * gap;
  const startX = (100 - total) / 2;

  return (
    <svg width={size} height={size} viewBox="0 0 100 100" aria-hidden="true" focusable="false">
      <rect x="0" y="0" width="100" height="100" rx="9" fill={tile} />
      {BAR_HEIGHTS.map((base, index) => {
        // 两侧柱子与中间柱反向摆动，看起来像真的声浪。
        const direction = index === 0 || index === BAR_HEIGHTS.length - 1 ? -1 : 1;
        const oscillation = direction * Math.sin((seconds * 2 * Math.PI) / BAR_PERIODS[index]);
        const height = 100 * base * (1 + BAR_AMPLITUDES[index] * oscillation);
        return (
          <rect
            key={index}
            x={startX + index * (barWidth + gap)}
            y={(100 - height) / 2}
            width={barWidth}
            height={height}
            rx={barWidth * 0.28}
            fill={bar}
          />
        );
      })}
    </svg>
  );
}

// ---------------------------------------------------------------------------
// 大屏开屏的唱片纹：九圈极细的同心圆，越外圈越淡；最外一圈带一小段薄荷绿
// 弧（随时间轻微摆动），圆心一颗小点。
// ---------------------------------------------------------------------------

function Groove({
  size,
  fill,
  seconds,
  ringColor,
  accentColor,
}: {
  size: number;
  fill: number;
  seconds: number;
  ringColor: string;
  accentColor: string;
}) {
  // viewBox 固定 0~100，线宽 / 半径按 size 换算，保证描边永远落在 1px / 1.6px。
  const unit = 100 / size;
  const maxR = 50;
  const rings = 9;
  const center = 50;

  const arcs: string[] = [];
  const arcR = maxR * 0.93;
  const sweep = 0.42 + 0.1 * Math.sin(seconds * 1.2);
  const start = -0.9;
  const end = start + sweep * fill;
  if (fill > 0 && sweep > 0) {
    const from = {
      x: center + arcR * Math.cos(start),
      y: center + arcR * Math.sin(start),
    };
    const to = {
      x: center + arcR * Math.cos(end),
      y: center + arcR * Math.sin(end),
    };
    const large = end - start > Math.PI ? 1 : 0;
    arcs.push(`M${from.x} ${from.y}A${arcR} ${arcR} 0 ${large} 1 ${to.x} ${to.y}`);
  }

  return (
    <svg width={size} height={size} viewBox="0 0 100 100" fill="none" aria-hidden="true" focusable="false">
      {Array.from({ length: rings }, (_, index) => {
        const t = index / (rings - 1);
        const radius = maxR * (0.34 + 0.66 * t) * (0.96 + 0.04 * fill);
        const alpha = (0.22 - 0.13 * t) * fill;
        return (
          <circle
            key={index}
            cx={center}
            cy={center}
            r={radius}
            stroke={ringColor}
            strokeOpacity={Math.max(0, alpha)}
            strokeWidth={unit}
          />
        );
      })}
      {arcs.map((d, index) => (
        <path
          key={index}
          d={d}
          stroke={accentColor}
          strokeOpacity={0.34 * fill}
          strokeWidth={1.6 * unit}
        />
      ))}
      <circle cx={center} cy={center} r={2.6 * unit} fill={accentColor} fillOpacity={0.55 * fill} />
    </svg>
  );
}

// ---------------------------------------------------------------------------
// 大屏开屏的流动声波线：一条随动画从左到右「画」出来的正弦细线，线上有一段
// 薄荷绿高光沿线跑过，末端与光点相接。
// ---------------------------------------------------------------------------

function SoundFlow({
  uid,
  width,
  height,
  seconds,
  progress,
  pulse,
  amplitude,
  lineColor,
  accentColor,
}: {
  uid: string;
  width: number;
  height: number;
  seconds: number;
  progress: number;
  pulse: number;
  amplitude: number;
  lineColor: string;
  accentColor: string;
}) {
  const midY = height / 2;
  const phase = seconds * Math.PI * 0.9;
  const cycles = 4.6;

  // 每 3px 取一个点：够平滑，又不至于每帧拼出几万字符的路径。
  const points: string[] = [];
  for (let x = 0; x <= width; x += 3) {
    const p = x / width;
    // 两端收到 0：起笔贴着「听」，收笔落进光点，中间不会突兀地断掉。
    const envelope = Math.sin(Math.PI * p) ** 0.85;
    const y = midY - Math.sin(p * Math.PI * 2 * cycles + phase) * amplitude * envelope;
    points.push(`${x.toFixed(1)} ${y.toFixed(1)}`);
  }
  const path = `M${points.join('L')}`;

  // 高光段：一段薄荷绿沿线跑过，渐变本身就是头尾淡出的遮罩（与 Flutter 里
  // 「先 clipRect 再套 LinearGradient」等价，渐变按同一段用户坐标算）。
  const span = width * 0.22;
  const center = width * (progress * 0.1 + 0.86 * pulse);
  const rectX = Math.max(0, center - span / 2);
  const showHighlight = pulse > 0 && span > 4;
  const gradientId = `${uid}-flow-hl`;
  const clipId = `${uid}-flow-clip`;
  const blurId = `${uid}-flow-blur`;

  return (
    <svg width={width} height={height} viewBox={`0 0 ${width} ${height}`} fill="none" aria-hidden="true" focusable="false">
      <defs>
        <clipPath id={clipId}>
          {/* 画到哪儿露到哪儿，与 Flutter 的 clipRect(size.width * progress) 同义 */}
          <rect x="0" y="0" width={width * progress} height={height} />
        </clipPath>
        <linearGradient
          id={gradientId}
          gradientUnits="userSpaceOnUse"
          x1={rectX}
          y1="0"
          x2={rectX + span}
          y2="0"
        >
          <stop offset="0" stopColor={accentColor} stopOpacity="0" />
          <stop offset="0.25" stopColor={accentColor} stopOpacity="0.55" />
          <stop offset="0.5" stopColor={accentColor} stopOpacity="0.95" />
          <stop offset="0.75" stopColor={accentColor} stopOpacity="0.55" />
          <stop offset="1" stopColor={accentColor} stopOpacity="0" />
        </linearGradient>
        <filter id={blurId} x="-5%" y="-200%" width="110%" height="500%">
          {/* Flutter 的 MaskFilter.blur(BlurStyle.normal, 4) 一样是 σ = 4 的高斯 */}
          <feGaussianBlur stdDeviation="4" />
        </filter>
      </defs>
      <g clipPath={`url(#${clipId})`}>
        {/* 基础线：纸白细线，克制的一层 */}
        <path d={path} stroke={lineColor} strokeWidth="1.3" />
        {showHighlight && (
          <>
            {/* 一层柔晕 + 一层实线：暗底上才看得出来，又不会发光到什么程度 */}
            <path
              d={path}
              stroke={`url(#${gradientId})`}
              strokeWidth={1.3 * 2.4}
              filter={`url(#${blurId})`}
            />
            <path d={path} stroke={`url(#${gradientId})`} strokeWidth={1.3 * 1.5} />
          </>
        )}
      </g>
    </svg>
  );
}
