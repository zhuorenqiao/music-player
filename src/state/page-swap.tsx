/**
 * state/page-swap.tsx —— 页面之间的「圆形扩散」过渡
 *
 * 音乐页 / 电台页 / 休眠页是三张互斥的整页，右上角那几颗入口按钮一点就把整棵树
 * 换掉：上一帧还是旧页，下一帧整屏已经是新页，切换生硬。这里把它做成一次以
 * 「手指按下的那一点」为圆心的圆形展开 —— 新页从指尖铺开，直到盖满整个屏幕；
 * 返回时反过来，旧页顺着同一个圆心缩回去，露出下面的音乐页。
 *
 * 没有用 View Transitions（Safari / Firefox 那边还放着锚点，能不能用全看浏览器
 * 版本），自己搭两层：
 *
 * - **两个槽位常驻**：`.page-swap__layer` 一共就两个，空槽只是个高度为 0 的
 *   div。页面换到哪一侧都不重新挂载 —— 动画结束只是「换个槽位继续待着」，
 *   不会因为二次挂载把滚动位置、页签选中的那档、列表里正在播的那行重置掉。
 * - **过渡中的那层绝对定位贴住文档左上角**（不套 position: relative，免得把
 *   页面里那些绝对定位的装饰件换了个包含块），用 clip-path 的 circle() 裁切，
 *   WAAPI 跑 keyframe —— React 不再往这层写 style，重渲染不会打断动画。
 * - **圆心用「视口在层内坐标」算**：层贴在文档顶，页面滚到哪里，rect.top 就
 *   负到哪里，换算回来正好是手指按下的那一点；半径取到视口四角的最大距离，
 *   各方向同时到边，不会出现某个角先露出来。
 *
 * 与 Flutter 的关系：这是 web 专有的交互（手机端没有「光标点在哪」这一说，
 * Flutter 侧整页切换沿用原来的节奏），只改这一端。
 */

import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { ReactNode, RefObject } from 'react';

export type PageId = 'music' | 'radio' | 'sleep';

/** 槽位下标；两个槽位在树里位置固定，靠 key 区分 */
type Slot = 0 | 1;
const SLOTS = [0, 1] as const;

/**
 * 铺开的节奏：0.82 秒铺满整屏，缓动是对称的 easeInOutSine（起步和收尾都压住，
 * 中段才是稳定的那一段）。
 *
 * 这道圆是从**右上角**那排入口按钮长出来的，半径还没走到一半，屏幕就已经被盖掉
 * 大半了（圆心贴着角，覆盖面涨得比半径快）。所以曲线不能像缓出那样前段猛冲：
 * 试过 cubic-bezier(0.18, 0.88, …)，120ms 就铺掉七成，只剩「闪现」；0.5 秒那版
 * 用的 easeOutQuad 也一样，手都还没感觉，整屏已经盖完了。现在 0.82 秒 + 对称
 * 缓动，半径在 37% 处才走到 40%，中段能看清那圈边在扫。
 */
const REVEAL = { ms: 820, easing: 'cubic-bezier(0.45, 0, 0.55, 1)' };

/** 收回的节奏：同一条对称曲线，只是倒着放；比铺开略短，手感像被指尖吸回去。 */
const RETRACT = { ms: 620, easing: 'cubic-bezier(0.45, 0, 0.55, 1)' };

export interface PageSwapState {
  /** 两个槽位各自挂着哪一页；空槽是 null */
  pages: [PageId | null, PageId | null];
  /** 常驻槽位：留在文档流里的那一层 */
  base: Slot;
  /** 正在动画的槽位；null = 不在过渡中 */
  over: Slot | null;
  /** expand：新页从点击点铺开；collapse：旧页收回点击点 */
  mode: 'expand' | 'collapse';
  /** 手指 / 光标按下时的视口坐标（px） */
  origin: { x: number; y: number };
  /** 这次切换的目标页：点下去立刻就是它，动画结束才真正落到常驻槽位 */
  to: PageId;
  /** 这次切换放不放动画。两档都缺省开（大屏也播）；只有用户在「更多」里关掉才走原地换页 */
  animate: boolean;
  /**
   * 点下去那一刻页面的滚动位置。过渡里两层都钉在视口上，旧页靠这个值往上顶
   * 同样的距离，看上去还停在刚才滚动到的地方 —— 否则旧页（尤其从滚了半屏的
   * 电台 / 休眠页返回）会在第一帧被弹回顶端，整屏内容跳一下。
   */
  scroll: number;
}

export interface PageSwapControl {
  state: PageSwapState;
  /** 切到某一页。过渡中重复点击直接忽略（两层正在交叠，再叠一层没意义） */
  go: (to: PageId) => void;
  /** 动画播完（或被打断）时把目标页落到常驻槽位 */
  settle: () => void;
}

/** 键盘触发（回车 / 空格）没有指针位置：落到当前焦点元素中心，没有就视口中心 */
function focusPoint(): { x: number; y: number } {
  const active = document.activeElement;
  if (active instanceof HTMLElement && active !== document.body) {
    const rect = active.getBoundingClientRect();
    return { x: rect.left + rect.width / 2, y: rect.top + rect.height / 2 };
  }
  return { x: window.innerWidth / 2, y: window.innerHeight / 2 };
}

/**
 * @param initial 起始页
 * @param pageClasses 每页在 `<body>` 上挂的布局类（电台 / 休眠那种放开长列表的
 *   开关）。必须由这一层管：过渡期间两页同时在屏上，body 类只能代表**已经落位**
 *   的那一页，否则旧页的类会套到新页头上（比如从休眠页回音乐页，长列表那套
 *   `gap: 0 / height: auto` 会把音乐页也按长列表排一遍）。而且在 `go()` /
 *   `settle()` 里同步改，才能赶在动画布局测量之前生效 —— 放进 useEffect 就要
 *   等下一帧，第一帧的尺寸就是错的。
 * @param animate 这次切换要不要放那段圆形扩散。缺省开、**与屏档无关**（2026-12-01
 *   起大屏也播）：只有用户在「更多」抽屉里手动关掉才走原地换页 —— 关掉时仍在同一
 *   帧里换页（两层的落位逻辑照旧，只是不等动画）。
 */
export function usePageSwap(
  initial: PageId,
  pageClasses: Partial<Record<PageId, string>> = {},
  animate = true,
): PageSwapControl {
  const [state, setState] = useState<PageSwapState>(() => ({
    pages: [initial, null],
    base: 0,
    over: null,
    mode: 'expand',
    origin: { x: 0, y: 0 },
    to: initial,
    animate,
    scroll: 0,
  }));

  /** 状态镜像：`go` / `settle` 要在 setState 之前读一眼当前是哪种状态 */
  const stateRef = useRef(state);
  stateRef.current = state;

  /**
   * 动画开关也取最新那一份：窗口拖过断点（比如把桌面窗口缩到平板宽度）之后
   * 下一次切页就该换一种走法，不必重挂整棵树。
   */
  const animateRef = useRef(animate);
  animateRef.current = animate;

  /** body 布局类的配置只取首帧那一份（调用处传的是字面量对象，每次渲染都是新的） */
  const classesRef = useRef(pageClasses);
  const classNames = useRef(Object.values(classesRef.current).filter((name): name is string => !!name));

  /**
   * 把 body 上的页面类切到 [page] 那一页；传 null = 全摘掉（过渡中）。
   * 同步执行，不留到下一帧。
   */
  const applyBodyPage = useCallback((page: PageId | null) => {
    for (const name of classNames.current) {
      document.body.classList.toggle(name, page !== null && classesRef.current[page] === name);
    }
  }, []);

  useEffect(() => () => applyBodyPage(null), [applyBodyPage]);

  /**
   * 最后一次指针按下的视口坐标。挂在 document 上「按一次记一次」，入口按钮
   * 就不必层层往下改签名传事件（顶栏、迷你条、两页右上角都是同一份回调）。
   * 键盘按下时清空：这时人不是在「点」，动画该从焦点按钮长出来。
   */
  const press = useRef<{ x: number; y: number } | null>(null);

  useEffect(() => {
    const onPointerDown = (event: PointerEvent) => {
      press.current = { x: event.clientX, y: event.clientY };
    };
    const onKeyDown = () => {
      press.current = null;
    };
    document.addEventListener('pointerdown', onPointerDown, { capture: true, passive: true });
    document.addEventListener('keydown', onKeyDown, { capture: true, passive: true });
    return () => {
      document.removeEventListener('pointerdown', onPointerDown, { capture: true });
      document.removeEventListener('keydown', onKeyDown, { capture: true });
    };
  }, []);

  const go = useCallback((to: PageId) => {
    const prev = stateRef.current;
    if (prev.over !== null || prev.to === to) {
      return;
    }
    // 一步跨两页的过渡开始了：body 上的页面类先全摘掉，两页各按自己的
    // `.app--xxx` 排版，谁也不受旧页那套量法影响
    applyBodyPage(null);
    const slot: Slot = prev.base === 0 ? 1 : 0;
    const pages: [PageId | null, PageId | null] = [prev.pages[0], prev.pages[1]];
    pages[slot] = to;
    /**
     * 回音乐页 = 收回：目标页**立刻**进文档流当底（不裁），旧页挪到动画层，
     * 从满圆沿着点击点缩回去 —— 收回的是手上这一页，不是新页反过来长出来。
     * 去电台 / 休眠 = 铺开：旧页留在底层，新页当动画层从指尖长出来。
     * 两种情况下的动画层都还是「同一侧的那个槽」，落位时不会二次挂载。
     */
    const collapse = to === 'music';
    setState({
      pages,
      base: collapse ? slot : prev.base,
      over: collapse ? prev.base : slot,
      mode: collapse ? 'collapse' : 'expand',
      origin: press.current ?? focusPoint(),
      to,
      animate: animateRef.current,
      // 钉住旧页的滚动位置：过渡开始的一瞬文档会缩成 0 高，滚动被浏览器夹回 0，
      // 不记下这个数，旧页就会在动画第一帧整体往上跳一段
      scroll: window.scrollY,
    });
  }, [applyBodyPage]);

  const settle = useCallback(() => {
    const prev = stateRef.current;
    if (prev.over === null) {
      return;
    }
    // 先把目标页的页面类挂上，再交还给 React：随后那次提交里，这层已经变成
    // 普通页面，量到的就是最终布局
    applyBodyPage(prev.to);
    // 铺开：目标页在「动画层」那边；收回：目标页本来就躺在常驻层里
    const slot: Slot = prev.mode === 'expand' ? prev.over : prev.base;
    const pages: [PageId | null, PageId | null] = [null, null];
    pages[slot] = prev.to;
    setState({
      pages,
      base: slot,
      over: null,
      mode: prev.mode,
      origin: prev.origin,
      to: prev.to,
      animate: prev.animate,
      scroll: prev.scroll,
    });
  }, [applyBodyPage]);

  return { state, go, settle };
}

/**
 * 两层页面容器。其余组件只管通过 [renderPage] 交给它一棵树，槽位、动画、
 * 「哪个槽是活的」都在这里收口。
 */
export function PageSwap({ control, renderPage }: {
  control: PageSwapControl;
  renderPage: (page: PageId) => ReactNode;
}) {
  const { state, settle } = control;
  const slotA = useRef<HTMLDivElement>(null);
  const slotB = useRef<HTMLDivElement>(null);
  const slots: [RefObject<HTMLDivElement>, RefObject<HTMLDivElement>] = [slotA, slotB];

  /**
   * 起动画。放在 layoutEffect 里：DOM 已经挂上、浏览器还没画第一帧，先写死
   * 首帧的 clip 再交棒给 WAAPI，不会闪出一整帧的新页。
   */
  useLayoutEffect(() => {
    if (state.over === null) {
      return;
    }
    /**
     * 开关关掉时不放动画：直接落位。这一帧里两层的槽位关系已经排好了（目标页在它
     * 该在的那一侧），settle 只是把它认成常驻层，所以看到的还是「原地换页」，
     * 跟没有这层过渡时一样，不会多闪一帧。
     */
    if (!state.animate) {
      settle();
      return;
    }
    const layer = slots[state.over].current;
    const base = slots[state.base].current;
    if (!layer) {
      return;
    }

    /**
     * 过渡里两层都钉在视口上（见 .page-swap.is-swapping .page-swap__layer）：
     * 这么一来文档会缩成 0 高、滚动被浏览器夹回顶端，旧页就得自己往上游同样的
     * 距离，画面上才还停在刚才滚到的地方。新页不跟：它落位后就在顶端，跟着
     * 动反而会「从半路开始」。
     */
    const oldLayer = state.mode === 'expand' ? base : layer;
    const newLayer = state.mode === 'expand' ? layer : base;
    oldLayer?.style.setProperty('--swap-offset', `${-state.scroll}px`);
    newLayer?.style.setProperty('--swap-offset', '0px');

    const rect = layer.getBoundingClientRect();
    const ox = state.origin.x - rect.left;
    const oy = state.origin.y - rect.top;
    // 视口在「层内坐标」里的矩形：层贴在文档左上角，滚多少只体现在 rect.top
    const left = -rect.left;
    const top = -rect.top;
    const right = left + window.innerWidth;
    const bottom = top + window.innerHeight;
    const radius = Math.max(
      Math.hypot(ox - left, oy - top),
      Math.hypot(right - ox, oy - top),
      Math.hypot(ox - left, bottom - oy),
      Math.hypot(right - ox, bottom - oy),
    ) + 2;

    const expand = state.mode === 'expand';
    const from = expand ? 0 : radius;
    const to = expand ? radius : 0;
    const timing = expand ? REVEAL : RETRACT;
    const still = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;

    layer.style.clipPath = `circle(${from}px at ${ox}px ${oy}px)`;
    const animation = layer.animate(
      [
        { clipPath: `circle(${from}px at ${ox}px ${oy}px)` },
        { clipPath: `circle(${to}px at ${ox}px ${oy}px)` },
      ],
      { duration: still ? 0 : timing.ms, easing: timing.easing, fill: 'forwards' },
    );
    animation.onfinish = () => settle();

    return () => {
      animation.cancel();
      /**
       * 这一层接下来要当普通页面用：clip / 高度 / overflow 都得还回去。留着
       * circle() 的话，首屏以下的内容永远被裁在圆外，一滚就穿帮。
       */
      layer.style.clipPath = '';
      layer.style.height = '';
      layer.style.overflow = '';
      oldLayer?.style.removeProperty('--swap-offset');
      newLayer?.style.removeProperty('--swap-offset');
    };
    // state 只在切页那一刻换新对象；同一场过渡里重渲染不会让动画重跑
  }, [state, settle]);

  return (
    <div className={`page-swap${state.over === null ? '' : ' is-swapping'}`}>
      {SLOTS.map((slot) => {
        const id = state.pages[slot];
        const isOver = state.over === slot;
        return (
          <div
            key={slot}
            ref={slots[slot]}
            className={`page-swap__layer${isOver ? ' page-swap__layer--reveal' : ''}`}
          >
            {id ? renderPage(id) : null}
          </div>
        );
      })}
    </div>
  );
}
