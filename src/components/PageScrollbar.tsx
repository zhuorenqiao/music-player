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
 *
 * 触摸设备（手机 / 平板）整块不挂载：那边浏览器画的是合成层 overlay 滚动条，
 * `scrollbar-width` / `::-webkit-scrollbar` 都管不到它，自绘条再叠上去就是右缘
 * 并排**两根**（2026-11-30 用户报，手机浏览器滑电台 / 休眠页最明显 —— 全站只有
 * 这两页滚的是文档本身）。触摸端只留系统那根随滚动浮现的，与 Flutter 安卓端
 * `SingleChildScrollView`（不带 Scrollbar）观感一致。
 */

import { useEffect, useRef, useState } from 'react';

/**
 * 「没有精确指针」的判据：手机 / 平板命中，鼠标 / 触控板不命中
 * （二合一笔电插着鼠标仍算桌面，浮条照旧）。
 * 用媒体查询而不是 UA：UA 里塞满各种国产内核，指不准。
 */
const TOUCH_QUERY = '(hover: none), (pointer: coarse)';

function isTouchPrimary(): boolean {
  return typeof window !== 'undefined' && window.matchMedia(TOUCH_QUERY).matches;
}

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

  /**
   * 触摸设备不挂这条浮条（原因见文件头）。挂载后再切成鼠标（例如二合一平板
   * 接上鼠标 / 外接屏当副屏）也要跟着恢复，所以订阅一次媒体查询的 change。
   */
  const [touch, setTouch] = useState(isTouchPrimary);
  useEffect(() => {
    const mq = window.matchMedia(TOUCH_QUERY);
    const onChange = () => setTouch(mq.matches);
    onChange();
    if (typeof mq.addEventListener === 'function') {
      mq.addEventListener('change', onChange);
      return () => mq.removeEventListener('change', onChange);
    }
    // Safari 13 及更早只有已废弃的 addListener
    mq.addListener(onChange);
    return () => mq.removeListener(onChange);
  }, []);

  useEffect(() => {
    if (touch) {
      return undefined;
    }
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
  }, [touch]);

  if (touch) {
    return null;
  }

  return (
    <div className="page-scrollbar" ref={trackRef} aria-hidden="true">
      <div className="page-scrollbar__thumb" ref={thumbRef} />
    </div>
  );
}
