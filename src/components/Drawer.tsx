/**
 * Drawer.tsx —— 从右边缘整高滑入的抽屉
 *
 * 换肤、定时器、「更多」菜单共用：遮罩、滑入/滑出动画、焦点进出、Esc 关闭、
 * Tab 环路、触摸右滑收起，都在这里；内容由调用方通过 children 传进来。
 *
 * 2026-12-01 改版（参考手机端音乐 App 的右侧设置抽屉）：
 * · 面板从「浮在右边的一张小卡」改成**贴右边缘、占满整高的一块面板**，
 *   上 / 右 / 下都不留边，只留一条 1px 的左描边和一层向左的投影；
 * · 进 / 出动画改用独立的 `translate` 属性（不是 `transform`）——
 *   这样触摸拖动写进 `transform` 的位移不会和入场动画抢同一个属性，
 *   拖动到一半松手也能平滑弹回；
 * · 粗细指针分开：鼠标不触发拖动（桌面上拖抽屉只会误选文字），
 *   手指 / 触控笔右滑超过 88px（或甩得够快）就收起。
 *
 * 2026-12-08：面板面改成**磨砂玻璃**；2026-12-09 两改 —— 先按「玻璃感不自然」
 * 撤掉 160% 饱和与右上角主题色晕；再按「还要再透明，有玻璃磨砂质感」把罩色从
 * 78%→72% 降到 60%→54%、模糊 32 → 42px，并加一层 `--frost-sheen-*` 磨砂膜
 * （见 app.css `.drawer__panel`）。遮罩仍然只压暗不糊 —— 玻璃只糊自己那 360px
 * 宽的一条，页面其余部分保持清楚，层级才不糊成一片。卡片是实心 `--surface-2`
 * （见 `.menu-group`），玻璃上不再叠第二层半透明。
 *
 * 2026-12-10：插画浅色皮肤下改成与左侧播放列表同一张**浮动纸卡**：四周留 20px
 * 海（手机 12px）、圆角 24（手机 20）、纸色 .62→.54 + 22px 磨砂；其他皮肤
 * 仍是上面那块贴边整高的玻璃板（见 skin-kids.css 3.1e）。`translate` 的滑出
 * 距离由 `100%` 改成 `calc(100% + 20px)`，把右边那段海一起带走。
 */

import { useEffect, useRef, useState, type KeyboardEvent, type PointerEvent as ReactPointerEvent, type ReactNode } from 'react';

/** 抽屉滑出 / 收回的时长（与 CSS 动画一致）。 */
export const EXIT_MS = 200;

/** 触摸右滑多少像素算「要收起」；小于它就弹回去。 */
const DRAG_CLOSE_DISTANCE = 88;
/** 甩动速度（px/ms）超过它，即使距离不够也收起。 */
const DRAG_CLOSE_VELOCITY = 0.5;
/** 松手时只认可最近一段时间内的移动速度，避免停住后仍按旧速度误判。 */
const DRAG_VELOCITY_WINDOW_MS = 100;

const CloseIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true">
    <path d="M6 6l12 12M18 6L6 18" />
  </svg>
);

export function Drawer({ open, onClose, title, hint, label, width = 'default', children }: {
  open: boolean;
  onClose: () => void;
  title: string;
  hint?: string;
  /** 读屏用的对话框名称，默认用 title */
  label?: string;
  /** narrow：一级菜单那种窄抽屉；default：内容型（换肤） */
  width?: 'narrow' | 'default';
  children: ReactNode;
}) {
  /** 保留到退场动画结束再卸载，否则抽屉会瞬间消失 */
  const [mounted, setMounted] = useState(open);
  const [phase, setPhase] = useState<'in' | 'out'>('in');
  /** 触摸右滑的位移（px）。0 = 贴住右边缘。 */
  const [dragX, setDragX] = useState(0);
  /** 刚松手、正在弹回（这一小段才挂过渡，入场动画用独立的 translate，不冲突） */
  const [settling, setSettling] = useState(false);
  /** 开始拖动时冻结入场动画当前的 translate，避免取消动画后面板跳回原位。 */
  const [frozenTranslate, setFrozenTranslate] = useState<string | null>(null);
  /** `setDragX` 是异步的，松手时要读最新位移，单存一份 ref。 */
  const dragXRef = useRef(0);
  const panelRef = useRef<HTMLDivElement>(null);
  const returnFocus = useRef<HTMLElement | null>(null);
  const settleTimer = useRef<number | null>(null);
  /** 一次拖动的过程状态：起点、是否已经越过起始阈值、面板宽度、上一帧时间。 */
  const drag = useRef<{ id: number; x: number; y: number; active: boolean; width: number; lastX: number; lastT: number; velocity: number } | null>(null);

  useEffect(() => {
    if (open) {
      if (settleTimer.current !== null) {
        window.clearTimeout(settleTimer.current);
        settleTimer.current = null;
      }
      returnFocus.current = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      setMounted(true);
      setPhase('in');
      setDragX(0);
      dragXRef.current = 0;
      setFrozenTranslate(null);
      setSettling(false);
      return;
    }
    setPhase('out');
    setDragX(0);
    dragXRef.current = 0;
    setFrozenTranslate(null);
    const timer = window.setTimeout(() => setMounted(false), EXIT_MS);
    const back = returnFocus.current;
    returnFocus.current = null;
    if (back) {
      window.requestAnimationFrame(() => {
        if (document.contains(back)) {
          back.focus({ preventScroll: true });
        }
      });
    }
    return () => window.clearTimeout(timer);
  }, [open]);

  useEffect(() => () => {
    if (settleTimer.current !== null) {
      window.clearTimeout(settleTimer.current);
    }
  }, []);

  /** 打开时把焦点放进抽屉；Tab 在抽屉里循环，不跑到背后的播放器上 */
  useEffect(() => {
    if (open && mounted) {
      panelRef.current?.focus({ preventScroll: true });
    }
  }, [open, mounted]);

  if (!mounted) {
    return null;
  }

  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      onClose();
      return;
    }
    if (event.key !== 'Tab' || !panelRef.current) {
      return;
    }
    const items = Array.from(
      panelRef.current.querySelectorAll<HTMLElement>('button:not([disabled]), [href], input:not([disabled]), [tabindex]:not([tabindex="-1"])'),
    ).filter((element) => element.offsetParent !== null);
    if (items.length === 0) {
      return;
    }
    const first = items[0];
    const last = items[items.length - 1];
    if (event.shiftKey && (document.activeElement === first || !panelRef.current.contains(document.activeElement))) {
      event.preventDefault();
      last.focus();
    } else if (!event.shiftKey && (document.activeElement === last || !panelRef.current.contains(document.activeElement))) {
      event.preventDefault();
      first.focus();
    }
  };

  // ---- 触摸右滑收起 -------------------------------------------------------
  const onPointerDown = (event: ReactPointerEvent<HTMLDivElement>) => {
    // 鼠标不参与：桌面端拖抽屉只会误选文字，关掉靠 Esc / 关闭钮 / 点遮罩
    if (event.pointerType === 'mouse') {
      return;
    }
    drag.current = {
      id: event.pointerId,
      x: event.clientX,
      y: event.clientY,
      active: false,
      width: panelRef.current?.offsetWidth ?? 360,
      lastX: event.clientX,
      lastT: event.timeStamp,
      velocity: 0,
    };
  };

  const onPointerMove = (event: ReactPointerEvent<HTMLDivElement>) => {
    const state = drag.current;
    if (!state || state.id !== event.pointerId) {
      return;
    }
    const dx = event.clientX - state.x;
    const dy = event.clientY - state.y;
    if (!state.active) {
      // 先判方向：横向分量要明显大于纵向（否则是在滚正文），且至少 10px
      if (Math.abs(dx) < 10 || Math.abs(dx) <= Math.abs(dy)) {
        return;
      }
      if (dx < 0) {
        // 往左推不动：这是右抽屉，只认向右
        drag.current = null;
        return;
      }
      state.active = true;
      const panel = event.currentTarget;
      const translate = window.getComputedStyle(panel).translate;
      setFrozenTranslate(translate && translate !== 'none' ? translate : '0px');
      panel.setPointerCapture(event.pointerId);
    }
    const dt = Math.max(1, event.timeStamp - state.lastT);
    state.velocity = (event.clientX - state.lastX) / dt;
    state.lastX = event.clientX;
    state.lastT = event.timeStamp;
    const nextDragX = Math.min(state.width, Math.max(0, dx));
    dragXRef.current = nextDragX;
    setDragX(nextDragX);
  };

  const endDrag = (event: ReactPointerEvent<HTMLDivElement>, cancelled: boolean) => {
    const state = drag.current;
    drag.current = null;
    if (!state || !state.active) {
      dragXRef.current = 0;
      setDragX(0);
      return;
    }
    if (event.currentTarget.hasPointerCapture(event.pointerId)) {
      event.currentTarget.releasePointerCapture(event.pointerId);
    }
    const velocity = event.timeStamp - state.lastT <= DRAG_VELOCITY_WINDOW_MS
      ? state.velocity
      : 0;
    if (!cancelled && (dragXRef.current >= DRAG_CLOSE_DISTANCE || velocity >= DRAG_CLOSE_VELOCITY)) {
      onClose();
      return;
    }
    // 没到阈值：弹回去（`.drawer__panel--settle` 给 0.24s 的过渡，结束后摘掉）
    if (settleTimer.current !== null) {
      window.clearTimeout(settleTimer.current);
    }
    setSettling(true);
    setFrozenTranslate('0px');
    dragXRef.current = 0;
    setDragX(0);
    settleTimer.current = window.setTimeout(() => {
      settleTimer.current = null;
      setSettling(false);
      setFrozenTranslate(null);
    }, 260);
  };

  return (
    <div className={`drawer drawer--${phase}`}>
      <div
        className="drawer__scrim"
        onClick={onClose}
        style={dragX > 0 ? { opacity: Math.max(0, 1 - dragX / (panelRef.current?.offsetWidth || 360)) } : undefined}
      />
      <div
        ref={panelRef}
        className={`drawer__panel${width === 'narrow' ? ' drawer__panel--narrow' : ''}${phase === 'in' && dragX > 0 ? ' drawer__panel--drag' : ''}${settling ? ' drawer__panel--settle' : ''}`}
        role="dialog"
        aria-modal="true"
        aria-label={label ?? title}
        tabIndex={-1}
        style={{
          translate: frozenTranslate ?? undefined,
          transform: dragX > 0 ? `translateX(${dragX}px)` : undefined,
        }}
        onKeyDown={onKeyDown}
        onPointerDown={onPointerDown}
        onPointerMove={onPointerMove}
        onPointerUp={(event) => endDrag(event, false)}
        onPointerCancel={(event) => endDrag(event, true)}
      >
        <header className="drawer__head">
          <div className="drawer__titles">
            <p className="drawer__title">{title}</p>
            {hint && <p className="drawer__hint">{hint}</p>}
          </div>
          <button className="drawer__close" type="button" aria-label={`关闭${title}`} title="关闭" onClick={onClose}>
            <CloseIcon />
          </button>
        </header>
        <div className="drawer__body">{children}</div>
      </div>
    </div>
  );
}
