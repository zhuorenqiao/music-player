/**
 * components/TabSlide.tsx —— 分类页签的横向滑动切换（电台页 / 休眠页共用）
 *
 * 页签钉在上面不动，底下的行表整条跟着手指左右平移：往左推，当前那页往左
 * 出画、右边那页跟着进来；往右推，左边那页从左边回来。像微信里左右滑换
 * 一屏的手感 —— 纯横向平移，没有 3D 侧转、没有纸的明暗，手指停在哪儿画面
 * 就停在哪儿，松手要么补完整段、要么退回原位。
 *
 * 三条口径，与 Flutter `lib/ui/tab_slide.dart` 逐项对齐（改一处必须改另一处）：
 *   · 位移阈值 [SWIPE_PX] = 72px：一推就翻，不等半屏（微信是「过一小段就认」，
 *     半屏那种拖到一半才认的手感反而钝）；
 *   · 「甩」：松手时横向速度 ≥ [SWIPE_VEL]（500 px/s）也算翻页，短距离快甩
 *     同样生效，方向以速度为准；速度只看松手前 [VEL_WINDOW] 毫秒；
 *   · 补齐时长 [SLIDE_MS] = 320ms，缓动 `easeOutCubic`。
 *
 * 版面高度：两页行数不一样时（休眠页 6 / 3 / 2 段），滑动期间容器取两页的
 * **较高者**，落定后再回到新页自己的高度 —— 走 CSS 过渡，收尾是滑过去而不是
 * 跳过去。两页都是绝对定位，父容器高度由测量得来（见 [measure]）。
 *
 * 减少动效（`prefers-reduced-motion: reduce`）下不滑：直接换页。
 */

import {
  useCallback,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
  type CSSProperties,
  type MouseEvent as ReactMouseEvent,
  type PointerEvent as ReactPointerEvent,
  type ReactNode,
} from 'react';

/** 一次位移走完的时间（ms）——与 Flutter `kTabSlideMs` 同值。 */
const SLIDE_MS = 320;

/** 松手时横向位移至少这么多才翻页（px）——与 Flutter `kTabSlideSwipePx` 同值。 */
const SWIPE_PX = 72;

/** 松手时的横向速度（px/s）：过了这条线就算「甩」，距离不够也翻页。
 *  与 Flutter `kTabSlideFlickVelPx` 同值。 */
const SWIPE_VEL = 500;

/** 速度采样窗口（ms）：只看松手前这一小段。与 Flutter `kTabSlideFlickWindowMs` 同值。 */
const VEL_WINDOW = 100;

/** 横向位移必须是纵向的这么多倍：竖着划列表不切页。 */
const SWIPE_RATIO = 1.25;

/** 起手死区：没过它之前还看不出方向，不抢手势。 */
const SWIPE_SLOP = 10;

/** 一次滑动的中间态：0 → 1 走完就是「切过去了」。 */
interface Slide {
  /** 切之前的页 */
  from: number;
  /** 切到的目标页 */
  to: number;
  /** +1 往左滑（下一页从右边进来）、-1 往右滑（上一页从左边回来） */
  dir: 1 | -1;
  /** 进度 0~1：手指给多少就是多少，松手后由 CSS 过渡补齐 */
  p: number;
  /**
   * 这一段是谁开的：
   *   · `drag`：跟手拖动，位移由 [p] 逐帧给；
   *   · `click`：点页签，位移整段交给关键帧动画（见 app.css `.is-click`）。
   * 分开是因为点页签时「起点」是个固定的整屏偏移，用关键帧一定播得出来；
   * 走过渡却要先摆一帧起点、再补间，两帧一旦被 React 合进同一次提交，往左
   * 点（轨道净位移为 0，只是内容换了）就硬切了 —— 就是「有时有动画有时没有」。
   */
  mode: 'drag' | 'click';
  /** true = 进度已经交给 CSS 过渡（点击触发的那段整段算已交出） */
  settling: boolean;
}

export interface TabSlideProps {
  /** 当前页序号（父组件持有；点击页签、键盘 ←/→ 都由父组件改它） */
  index: number;
  /** 一共几页 */
  count: number;
  /** 切到第几页：滑动松手过阈、或父组件自己改 `index` 都会落到这里 */
  onChange: (index: number) => void;
  /** 页签条：钉在上面，不参与横滑 */
  tabs: ReactNode;
  /** 渲染某一页（台表 / 声景表）；**不要**在这里写 `id`，见 [panelId] */
  renderPage: (index: number) => ReactNode;
  /** 当前页容器的 id，供页签的 `aria-controls` 指过来 */
  panelId: string;
  /** 当前页的读屏名（跟着页走，例如「音乐台 8 台」） */
  panelLabel: (index: number) => string;
  /** 页面外层附加类名（`.radio-panel` / `.sleep-panel`） */
  className?: string;
}

/** 首帧之后再打开高度过渡：挂载时那一次测量不该被动画成「从 0 长出来」。 */
const useFirstPaintDone = (): boolean => {
  const [done, setDone] = useState(false);
  useEffect(() => {
    setDone(true);
  }, []);
  return done;
};

/** 系统是不是要求减少动效（与 CSS 的 `prefers-reduced-motion` 同一道闸）。 */
const prefersReducedMotion = (): boolean =>
  typeof window !== 'undefined'
  && typeof window.matchMedia === 'function'
  && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

/**
 * 松手瞬间的横向速度（px/s，向右为正），只看最后 [VEL_WINDOW] 毫秒。
 *
 * 不用整段位移 / 整段时长：先推后停的拖拽按平均值算会虚高，猛地起手又停住
 * 的反而算得软 —— 拇指最后那一百毫秒才是他真正的意图。不足两帧采样返回 0。
 */
const velocityOf = (samples: Array<{ t: number; x: number }>): number => {
  if (samples.length < 2) return 0;
  const first = samples[0];
  const last = samples[samples.length - 1];
  const dt = last.t - first.t;
  if (dt <= 0) return 0;
  return ((last.x - first.x) / dt) * 1000;
};

export function TabSlide({
  index,
  count,
  onChange,
  tabs,
  renderPage,
  panelId,
  panelLabel,
  className,
}: TabSlideProps) {
  const [slide, setSlideState] = useState<Slide | null>(null);
  const slideRef = useRef<Slide | null>(null);
  const patchSlide = useCallback((next: Slide | null) => {
    slideRef.current = next;
    setSlideState(next);
  }, []);

  const viewportRef = useRef<HTMLDivElement | null>(null);
  const currentRef = useRef<HTMLDivElement | null>(null);
  const neighborRef = useRef<HTMLDivElement | null>(null);
  /** 两页的自然高度（滑动期间取大者，见文件头「版面高度」）。 */
  const [heights, setHeights] = useState({ current: 0, neighbor: 0 });
  const painted = useFirstPaintDone();

  /** 补进度用的定时器；手势接管、卸载时都要清掉。 */
  const timerRef = useRef<number | undefined>(undefined);
  useEffect(() => () => window.clearTimeout(timerRef.current), []);

  // 手势：起手点、判过的轴、这一滑的目标页。多指只认第一根（id 对不上就整次作废）。
  const dragRef = useRef<{
    id: number;
    x: number;
    y: number;
    axis: 'x' | 'y' | null;
    to: number | null;
    dir: 1 | -1;
    /** 松手前这一小段的指针采样，用来算「甩」的速度（见 [velocityOf]）。 */
    samples: Array<{ t: number; x: number }>;
  } | null>(null);
  /** 拖动过之后浏览器还会补一发 click，用它把那一发吃掉，别误开播 / 误切页。 */
  const suppressClick = useRef(false);

  const slideKey = slide ? `${slide.from}:${slide.to}` : 'rest';

  /**
   * 量两页的自然高度。叶子是绝对定位，父容器不会自己长高，所以必须量；
   * 换肤 / 换字体 / 改窗口宽度都可能让行高变，用 ResizeObserver 跟着改。
   */
  useLayoutEffect(() => {
    const measure = () => {
      const current = currentRef.current;
      const neighbor = neighborRef.current;
      setHeights((prev) => {
        const next = {
          current: current?.offsetHeight ?? 0,
          neighbor: neighbor?.offsetHeight ?? 0,
        };
        return prev.current === next.current && prev.neighbor === next.neighbor
          ? prev
          : next;
      });
    };
    measure();
    if (typeof ResizeObserver !== 'function') {
      window.addEventListener('resize', measure);
      return () => window.removeEventListener('resize', measure);
    }
    const observer = new ResizeObserver(measure);
    if (currentRef.current) observer.observe(currentRef.current);
    if (neighborRef.current) observer.observe(neighborRef.current);
    return () => observer.disconnect();
  }, [index, slideKey]);

  /**
   * 把进度交给 CSS 过渡补齐，[SLIDE_MS] 之后收尾。
   *
   * `p` 一次性设成 0 / 1，浏览器从**当前算出来的**位移接着走 —— 跟手跟到一半
   * 松手也不会跳回 0 再来一遍。
   */
  const runSettle = useCallback((from: Slide, target: 0 | 1, done: () => void) => {
    window.clearTimeout(timerRef.current);
    patchSlide({ ...from, p: target, settling: true });
    timerRef.current = window.setTimeout(() => {
      window.clearTimeout(timerRef.current);
      done();
    }, SLIDE_MS);
  }, [patchSlide]);

  /** 父组件的页号变了（点页签 / 键盘）：从旧页滑到新页。 */
  const prevIndexRef = useRef(index);
  useEffect(() => {
    const prev = prevIndexRef.current;
    prevIndexRef.current = index;
    if (prev === index) return;
    // 自己刚滑过去的那一页：手势已经起过一段了，别叠第二次
    if (slideRef.current?.to === index) return;
    if (prefersReducedMotion()) {
      window.clearTimeout(timerRef.current);
      patchSlide(null);
      return;
    }
    window.clearTimeout(timerRef.current);
    // 方向就是页签的先后：点右边就往左滑（新页从右边进来），点左边就往右滑。
    // 不按「环上最短」算 —— 那套是给无限轮播用的，页签是一行有限的条目：
    // 从第一个点最后一个，用户点的是最右端，画面就该继续往左走；按环上算会
    // 判成「往回退」，最后那个从左边进来，方向正好反了。
    const dir: 1 | -1 = index > prev ? 1 : -1;
    patchSlide({ from: prev, to: index, dir, p: 1, mode: 'click', settling: true });
    // 整段交给关键帧动画（app.css `.tab-slide__track.is-click`）：起点（0 或 -50%）
    // 由动画自己带着，不再「先摆一帧起点、下一帧再补间」—— 那两帧一旦被 React
    // 合进同一次提交，往左点（轨道净位移是 0，只是内容换了）就硬切，正是「有时
    // 有动画、有时没有」。
    timerRef.current = window.setTimeout(() => {
      window.clearTimeout(timerRef.current);
      patchSlide(null);
    }, SLIDE_MS);
  }, [index, patchSlide]);

  const startDragSlide = useCallback((dx: number) => {
    const drag = dragRef.current;
    if (!drag) return;
    drag.dir = dx < 0 ? 1 : -1;
    const to = index + drag.dir;
    drag.to = to >= 0 && to < count ? to : null;
    if (drag.to === null) return;
    patchSlide({ from: index, to: drag.to, dir: drag.dir, p: 0, mode: 'drag', settling: false });
  }, [index, count, patchSlide]);

  const onPointerDown = (event: ReactPointerEvent<HTMLDivElement>) => {
    if (event.pointerType === 'mouse' && event.button !== 0) return;
    if (count < 2) return;
    // 上一页还没收尾就被重新抓住：直接落定，别让半张页粘着新的手指
    if (slideRef.current) {
      window.clearTimeout(timerRef.current);
      patchSlide(null);
    }
    dragRef.current = {
      id: event.pointerId,
      x: event.clientX,
      y: event.clientY,
      axis: null,
      to: null,
      dir: 1,
      samples: [{ t: event.timeStamp, x: event.clientX }],
    };
  };

  const onPointerMove = (event: ReactPointerEvent<HTMLDivElement>) => {
    const drag = dragRef.current;
    if (!drag || drag.id !== event.pointerId) return;
    const dx = event.clientX - drag.x;
    const dy = event.clientY - drag.y;
    if (drag.axis === null) {
      // 死区里还看不出方向；横向不够主导就归纵向，让页面照常滚
      if (Math.abs(dx) < SWIPE_SLOP && Math.abs(dy) < SWIPE_SLOP) return;
      if (Math.abs(dx) <= Math.abs(dy) * SWIPE_RATIO) {
        drag.axis = 'y';
        return;
      }
      drag.axis = 'x';
      suppressClick.current = true;
      try {
        event.currentTarget.setPointerCapture(event.pointerId);
      } catch {
        // 指针已经抬起（浏览器中途取消），捕获失败不影响后面的判定
      }
      // 方向定了才把旁边那页摆出来 —— 起手那一下不预滑
      startDragSlide(dx);
    }
    if (drag.axis !== 'x' || drag.to === null) return;
    // 记一帧采样：算「甩」的速度只看松手前这一小段（见 [velocityOf]）
    const t = event.timeStamp;
    drag.samples.push({ t, x: event.clientX });
    while (drag.samples.length > 2 && t - drag.samples[0].t > VEL_WINDOW) {
      drag.samples.shift();
    }
    const width = viewportRef.current?.clientWidth || 320;
    const p = Math.min(1, Math.abs(dx) / width);
    patchSlide({ from: index, to: drag.to, dir: drag.dir, p, mode: 'drag', settling: false });
  };

  const finishDrag = (event: ReactPointerEvent<HTMLDivElement>, cancelled: boolean) => {
    const drag = dragRef.current;
    if (!drag || drag.id !== event.pointerId) return;
    const current = slideRef.current;
    dragRef.current = null;
    if (drag.axis !== 'x' || !current || drag.to === null) return;
    const dx = event.clientX - drag.x;
    const dy = event.clientY - drag.y;
    const vx = cancelled ? 0 : velocityOf(drag.samples);
    // 甩（flick）：短距离快甩也翻；速度不够时才回到 72px 的位移阈值上判
    const fling = !cancelled && Math.abs(vx) >= SWIPE_VEL;
    const pushed = !cancelled
      && Math.abs(dx) >= SWIPE_PX
      && Math.abs(dx) > Math.abs(dy) * SWIPE_RATIO;
    if (!fling && !pushed) {
      if (prefersReducedMotion()) {
        patchSlide(null);
        return;
      }
      runSettle(current, 0, () => patchSlide(null));
      return;
    }
    // 方向以「甩」为准：拇指最后那一下的走向，才是他想去的那一页
    const dir: 1 | -1 = fling ? (vx < 0 ? 1 : -1) : (dx < 0 ? 1 : -1);
    const to = index + dir;
    if (to < 0 || to >= count) {
      if (prefersReducedMotion()) {
        patchSlide(null);
        return;
      }
      runSettle(current, 0, () => patchSlide(null));
      return;
    }
    if (dir !== current.dir) {
      // 拖到一半又反手甩回去：这一段作废，交给父组件的页号变化重新起滑
      window.clearTimeout(timerRef.current);
      patchSlide(null);
      onChange(to);
      return;
    }
    // 页号先落定：页签下划线当场跟手，画面继续滑完最后一段
    onChange(to);
    if (prefersReducedMotion()) {
      patchSlide(null);
      return;
    }
    runSettle(current, 1, () => patchSlide(null));
  };

  const onPointerUp = (event: ReactPointerEvent<HTMLDivElement>) => {
    finishDrag(event, false);
    // 拖过页签后浏览器会补一发 click；有些浏览器要等一拍，留 300ms 兜底
    window.setTimeout(() => { suppressClick.current = false; }, 300);
  };

  const onPointerCancel = (event: ReactPointerEvent<HTMLDivElement>) => {
    finishDrag(event, true);
    window.setTimeout(() => { suppressClick.current = false; }, 300);
  };

  const onClickCapture = (event: ReactMouseEvent<HTMLDivElement>) => {
    if (!suppressClick.current) return;
    suppressClick.current = false;
    event.preventDefault();
    event.stopPropagation();
  };

  // —— 这一帧画哪两页、整条轨道挪多少 ——
  // 两页并排放在**同一条轨道**里，一整条一起平移；不是两页各自 translate。
  // 各自平移时两个页面会被浏览器提成两张独立图层、各自把原点圆整到设备像素，
  // 拖动到亚像素位置时接缝处就闪出一条缝 —— 就是那股「撕裂」感。一整条只有
  // 一次位移、一个图层，接缝永远是齐的。
  //
  // 轨道宽度是视口的两倍，所以「移出一屏」= translateX(50%)。
  // 往左滑：当前页在左格、隔壁在右格，轨道 0 → -50%；
  // 往右滑：隔壁在左格、当前页在右格，轨道 -50% → 0（手指往右拉，画面跟着往右）。
  const p = slide ? slide.p : 0;
  const pages: Array<{ index: number; current: boolean }> = slide
    ? (slide.dir > 0
        ? [{ index: slide.from, current: true }, { index: slide.to, current: false }]
        : [{ index: slide.to, current: false }, { index: slide.from, current: true }])
    : [{ index, current: true }];
  // 点页签那一段的位移交给关键帧（`.is-click`），这里不给内联 transform，
  // 否则会把动画的首帧顶掉（两股值打架就成了硬切）
  const draggable = slide !== null && slide.mode === 'drag';
  const shift = draggable ? (slide.dir > 0 ? -p * 50 : -(1 - p) * 50) : 0;

  const viewportHeight = slide
    ? Math.max(heights.current, heights.neighbor)
    : heights.current;
  const viewportStyle: CSSProperties = viewportHeight > 0
    ? { height: `${viewportHeight}px` }
    : {};
  // 跟手拖动时不要 `translate3d(0)` 这种空值兜底：`p` 是 0 也要写上，
  // 免得从「上次补间留下的 style」跳到 0 时被过渡补成一小段回弹
  const trackStyle: CSSProperties = !draggable
    ? {}
    : { transform: `translate3d(${shift}%, 0, 0)` };
  const trackClass = [
    'tab-slide__track',
    slide ? 'is-sliding' : '',
    draggable && !slide.settling ? 'is-dragging' : '',
    slide && slide.mode === 'click' ? 'is-click' : '',
  ].filter(Boolean).join(' ');

  return (
    <div
      className={`tab-slide${className ? ` ${className}` : ''}`}
      onPointerDown={onPointerDown}
      onPointerMove={onPointerMove}
      onPointerUp={onPointerUp}
      onPointerCancel={onPointerCancel}
      onClickCapture={onClickCapture}
    >
      {tabs}

      <div
        ref={viewportRef}
        className={`tab-slide__viewport${painted ? ' is-painted' : ''}`}
        style={viewportStyle}
      >
        {/* 滑动中的轨道整体不吃点、不念：两张表同时在场，谁都不该被点中 */}
        <div
          className={trackClass}
          style={trackStyle}
          data-dir={slide && slide.mode === 'click' ? String(slide.dir) : undefined}
          {...(slide ? { 'aria-hidden': 'true' } : {})}
        >
          {pages.map((page, slot) => (
            <div
              key={`${slot}-${page.index}`}
              ref={(element) => {
                if (slot === 0) currentRef.current = element;
                else neighborRef.current = element;
                if (element) element.inert = Boolean(slide);
              }}
              className="tab-slide__page"
              {...(page.current && !slide
                ? { id: panelId, role: 'tabpanel', 'aria-label': panelLabel(page.index) }
                : {})}
            >
              {renderPage(page.index)}
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}
