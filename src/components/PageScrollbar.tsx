/**
 * PageScrollbar.tsx —— 页面级（window）滚动条
 *
 * 电台 / 休眠两页整页长、滚动的是文档本身。系统那根常驻灰条（Windows 上还带
 * 上下箭头）既显眼又跟这套深色界面不搭，所以把系统条整个藏掉，右缘自己画
 * 一条 4px 的浮条：滚动时才浮现、停手 900ms 收回，还能按住拖。
 *
 * 与 `useAutoHideScroll`（列表用）同一条规矩：只认**用户滚动** —— 滚轮 / 触摸 /
 * 滚动键 / 拖滚动条；切页时的 `scrollTo(0)` 属于程序化滚动，不点亮。
 *
 * 为什么用 DOM 而不是 CSS `::-webkit-scrollbar`：Chrome 121+ 的滚动条颜色由
 * `scrollbar-color` 接管后就忽略伪元素（Windows 上还会退回带箭头的原生条），
 * 各浏览器表现不一；一条自己画的浮条才能真正做到「细、圆、只在动的时候出现」。
 */

import { useEffect, useRef } from 'react';

/** 停止滚动多久后收回（毫秒），与列表同值。 */
const HIDE_DELAY = 900;

/** 用户输入之后多久内的滚动算「用户滚动」（毫秒）。 */
const USER_INPUT_WINDOW = 700;

/** 会把页面滚起来的按键。 */
const SCROLL_KEYS = new Set(['ArrowUp', 'ArrowDown', 'PageUp', 'PageDown', 'Home', 'End', ' ']);

/** 浮条最矮多少（px）——再长的页面也留一截能看见、能拖。 */
const MIN_THUMB = 36;

export function PageScrollbar() {
  const trackRef = useRef<HTMLDivElement>(null);
  const thumbRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const root = document.documentElement;
    const track = trackRef.current;
    const thumb = thumbRef.current;
    if (!track || !thumb) {
      return;
    }

    let timer = 0;
    let raf = 0;
    let lastInputAt = 0;
    let visible = false;
    let dragging = false;
    let dragStartY = 0;
    let dragStartTop = 0;

    /** 按当前滚动位置摆好滑块；页面短到不需要滚时返回 null。 */
    const measure = () => {
      const scrollH = root.scrollHeight;
      const clientH = root.clientHeight;
      if (scrollH - clientH < 2) {
        return null;
      }
      const trackH = track.clientHeight;
      const thumbH = Math.max(MIN_THUMB, Math.round((trackH * clientH) / scrollH));
      const maxTop = Math.max(0, trackH - thumbH);
      const top = maxTop === 0 ? 0 : Math.round((maxTop * root.scrollTop) / (scrollH - clientH));
      thumb.style.height = `${thumbH}px`;
      thumb.style.transform = `translate3d(0, ${top}px, 0)`;
      return { scrollH, clientH, trackH, thumbH, maxTop, top };
    };

    const hide = () => {
      visible = false;
      track.classList.remove('is-active');
      track.style.opacity = '0';
    };

    const show = () => {
      if (!visible) {
        visible = true;
        track.classList.add('is-active');
        // 透明度走内联而不是类：类规则上的 opacity 过渡在部分环境下会卡在起点
        // （transition 处于 running 但值不动），内联赋值实测稳定，动画照常生效
        track.style.opacity = '1';
      }
      window.clearTimeout(timer);
      timer = window.setTimeout(hide, HIDE_DELAY);
    };

    const schedule = () => {
      if (raf) {
        return;
      }
      raf = window.requestAnimationFrame(() => {
        raf = 0;
        if (!measure()) {
          hide();
        }
      });
    };

    const markInput = () => {
      lastInputAt = Date.now();
    };

    const onKeyDown = (event: KeyboardEvent) => {
      if (SCROLL_KEYS.has(event.key)) {
        markInput();
      }
    };

    const onScroll = () => {
      const m = measure();
      if (!m) {
        hide();
        return;
      }
      // 程序化滚动（切页 scrollTo(0)、点行定位）不点亮；已经在显示的这一次要跟着滚完
      const userDriven = Date.now() - lastInputAt <= USER_INPUT_WINDOW;
      if (!userDriven && !visible && !dragging) {
        return;
      }
      show();
    };

    const onResize = () => {
      schedule();
    };

    const onPointerDown = (event: PointerEvent) => {
      if (event.button !== 0) {
        return;
      }
      const m = measure();
      if (!m) {
        return;
      }
      const box = track.getBoundingClientRect();
      const y = event.clientY - box.top;
      // 按在空白轨道上：先把滑块中心挪到手指处，再进入拖拽
      if (y < m.top || y > m.top + m.thumbH) {
        const ratio = Math.min(1, Math.max(0, (y - m.thumbH / 2) / (m.maxTop || 1)));
        root.scrollTop = ratio * (m.scrollH - m.clientH);
      }
      dragging = true;
      dragStartY = event.clientY;
      dragStartTop = root.scrollTop;
      markInput();
      show();
      track.setPointerCapture?.(event.pointerId);
      event.preventDefault();
    };

    const onPointerMove = (event: PointerEvent) => {
      if (!dragging) {
        return;
      }
      const m = measure();
      if (!m) {
        return;
      }
      const delta = event.clientY - dragStartY;
      const move = m.maxTop === 0 ? 0 : (delta * (m.scrollH - m.clientH)) / m.maxTop;
      root.scrollTop = dragStartTop + move;
      show();
    };

    const onPointerUp = () => {
      if (!dragging) {
        return;
      }
      dragging = false;
      markInput();
      show();
    };

    measure();

    window.addEventListener('scroll', onScroll, { passive: true });
    window.addEventListener('wheel', markInput, { passive: true });
    window.addEventListener('touchmove', markInput, { passive: true });
    window.addEventListener('keydown', onKeyDown);
    window.addEventListener('resize', onResize);
    track.addEventListener('pointerdown', onPointerDown);
    track.addEventListener('pointermove', onPointerMove);
    track.addEventListener('pointerup', onPointerUp);
    track.addEventListener('pointercancel', onPointerUp);

    return () => {
      window.clearTimeout(timer);
      if (raf) {
        window.cancelAnimationFrame(raf);
      }
      window.removeEventListener('scroll', onScroll);
      window.removeEventListener('wheel', markInput);
      window.removeEventListener('touchmove', markInput);
      window.removeEventListener('keydown', onKeyDown);
      window.removeEventListener('resize', onResize);
      track.removeEventListener('pointerdown', onPointerDown);
      track.removeEventListener('pointermove', onPointerMove);
      track.removeEventListener('pointerup', onPointerUp);
      track.removeEventListener('pointercancel', onPointerUp);
    };
  }, []);

  return (
    <div className="page-scrollbar" ref={trackRef} aria-hidden="true">
      <div className="page-scrollbar__thumb" ref={thumbRef} />
    </div>
  );
}
