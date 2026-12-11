/**
 * LibraryMenu.tsx —— 右上角的「更多」按钮 + 从右侧滑出的抽屉
 *
 * 抽屉里只放一级入口：添加音乐 / 清空播放列表 / 睡眠定时器 / 换肤 / 页面切换动画。
 * 换肤与定时器再点一下才弹出二级抽屉（ThemeDrawer / SleepTimerDrawer），
 * 二级选项不混在一级菜单里。
 * 电台 / 休眠页用 `showLibraryActions={false}`：那两页只留「定时器 + 换肤」。
 *
 * 2026-12-01 改版（对齐参考截图的右侧设置抽屉）：
 * · 入口不再「一行一张小卡」，改成**两两成组的一张卡**：组内行与行之间没有描边和
 *   缝隙，只靠整组一块 `--surface-2` 的圆角实卡把语义相近的入口收在一起
 *   （2026-12-09：卡面从半透明 `--tint-1` 改实，玻璃抽屉上不能再叠半透明卡）；
 * · 图标从「34px 色块图标托」换成裸露的线性图标（21px、1.7 描边、正文色），
 *   跟在后面的文案从 14px / 550 提到 15px / 500；
 * · 二级入口的箭头换成一支真正的 16px 折线箭头（原来是用两条边框拼的伪元素），
 *   行尾读数（定时器剩余时间）与箭头右对齐在同一列。
 */

import { useEffect, useRef, useState } from 'react';
import { Drawer, EXIT_MS } from './Drawer';
import { ThemeDrawer } from './ThemeDrawer';
import { SleepTimerDrawer, SleepTimerIcon } from './SleepTimerDrawer';
import { usePageAnim } from '../state/page-anim';
import { useSleepTimerOptional } from '../state/sleep-timer';
import { useCompactLayout } from '../lib/compact-layout';

const MoreIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="currentColor" aria-hidden="true">
    <circle cx="12" cy="5.5" r="1.7" />
    <circle cx="12" cy="12" r="1.7" />
    <circle cx="12" cy="18.5" r="1.7" />
  </svg>
);

/** 添加音乐：圆圈里一个加号（「往曲库里加一首」）。 */
const AddMusicIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <circle cx="12" cy="12" r="8.4" />
    <path d="M12 8.2v7.6M8.2 12h7.6" />
  </svg>
);

const TrashIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M4 7h16M9 7V5h6v2M6 7l1 13h10l1-13" />
  </svg>
);

const PaletteIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M12 3a9 9 0 1 0 0 18h1.3a1.9 1.9 0 0 0 1.5-3.1 1.9 1.9 0 0 1 1.5-3.1h1.4A3.3 3.3 0 0 0 21 11.5C21 6.8 17 3 12 3Z" />
    <circle cx="7.6" cy="11.4" r="1.05" fill="currentColor" stroke="none" />
    <circle cx="10.4" cy="7.6" r="1.05" fill="currentColor" stroke="none" />
    <circle cx="15" cy="8" r="1.05" fill="currentColor" stroke="none" />
  </svg>
);

/** 「页面切换动画」那一行的图标：一个圆 + 圆心那一点 —— 圆是铺开的，点是手指按下的地方 */
const RevealIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" aria-hidden="true">
    <circle cx="12" cy="12" r="7.4" />
    <circle cx="12" cy="12" r="1.5" fill="currentColor" stroke="none" />
  </svg>
);

/** 行尾箭头（二级入口）：一支细折线，与 Flutter 端 `MenuChevron` 同一份几何。 */
const ChevronIcon = () => (
  <svg viewBox="0 0 24 24" className="icon menu-row__chevron" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M9.5 5.5 16 12l-6.5 6.5" />
  </svg>
);

export function LibraryMenu({ onAdd, onClear, showLibraryActions = true, showSleepTimer = false, className = '' }: {
  /** 打开本地文件选择（音频 / .lrc）；只在 `showLibraryActions` 时用到 */
  onAdd?: () => void;
  /** 清空播放列表（内部还有一次确认）；只在 `showLibraryActions` 时用到 */
  onClear?: () => void;
  /** 是否展示添加音乐 / 清空播放列表两条曲库操作。电台页只留「换肤」 */
  showLibraryActions?: boolean;
  /** 是否展示「睡眠定时器」入口。2026-11-29 起音乐页控制条那排不再挂闹钟，
   *  这一行是音乐页的唯一定时器入口；电台 / 休眠页页头自带一颗，不重复放。 */
  showSleepTimer?: boolean;
  /** 额外的按钮类名：电台页的顶栏要比音乐页那排按钮再矮一档 */
  className?: string;
}) {
  const [open, setOpen] = useState(false);
  const [themeOpen, setThemeOpen] = useState(false);
  const [timerOpen, setTimerOpen] = useState(false);
  /** 倒计时跑着时「睡眠定时器」行尾显示的剩余 mm:ss（没有 Provider 时为空） */
  const timer = useSleepTimerOptional();
  /** 整页切换的圆形过渡开关（状态在 state/page-anim.tsx，写 localStorage）。
      两档都缺省开 —— 抽屉里这一行显示**当前屏档**的值，点了只改当前那档，
      所以「手机开着、电脑关着」不会互相覆盖。 */
  const compact = useCompactLayout();
  const { valueFor: pageAnimFor, toggle: togglePageAnim } = usePageAnim();
  const pageAnim = pageAnimFor(compact);
  /** 一级抽屉收完再弹二级的定时器（卸载时清掉）。 */
  const themeTimer = useRef(0);
  /** 「睡眠定时器」也走同一套：一级收完再弹二级（与换肤同序）。 */
  const timerTimer = useRef(0);
  useEffect(
    () => () => {
      window.clearTimeout(themeTimer.current);
      window.clearTimeout(timerTimer.current);
    },
    [],
  );

  return (
    <>
      <button
        className={`btn app__menu${className ? ` ${className}` : ''}`}
        type="button"
        aria-haspopup="dialog"
        aria-expanded={open}
        aria-label="更多"
        title="更多"
        onClick={() => setOpen(true)}
      >
        <MoreIcon />
        <span className="btn__text">更多</span>
      </button>

      <Drawer
        open={open}
        onClose={() => setOpen(false)}
        title="更多"
        hint={showLibraryActions ? '曲库、播放与外观' : '播放与外观'}
        width="narrow"
      >
        <div className="menu-groups">
          {/* 曲库操作只在音乐页出现：电台页是另一条音频链路，
              那页的「更多」只负责换肤 / 定时器，避免在收听中被「清空播放列表」误导。 */}
          {showLibraryActions && (
            <section className="menu-group" aria-label="曲库">
              <button
                className="menu-row"
                type="button"
                onClick={() => {
                  setOpen(false);
                  onAdd?.();
                }}
              >
                <span className="menu-row__icon" aria-hidden="true"><AddMusicIcon /></span>
                <span className="menu-row__title">添加音乐</span>
              </button>

              <button
                className="menu-row menu-row--danger"
                type="button"
                onClick={() => {
                  setOpen(false);
                  onClear?.();
                }}
              >
                <span className="menu-row__icon" aria-hidden="true"><TrashIcon /></span>
                <span className="menu-row__title">清空播放列表</span>
              </button>
            </section>
          )}

          <section className="menu-group" aria-label="播放与外观">
            {/* 睡眠定时器：2026-11-29 起从控制条上那排（T / 水滴 / 闹钟）收进菜单。
                与「换肤」同一套二级时序：先收一级、等它收完再弹二级，两层不叠。
                计时中行尾显示剩余 mm:ss —— 入口搬进菜单后，这是全页唯一能一眼
                看到倒计时的地方。 */}
            {showSleepTimer && (
              <button
                className="menu-row menu-row--sub"
                type="button"
                aria-haspopup="dialog"
                onClick={() => {
                  setOpen(false);
                  window.clearTimeout(timerTimer.current);
                  timerTimer.current = window.setTimeout(
                    () => setTimerOpen(true),
                    EXIT_MS + 20,
                  );
                }}
              >
                <span className="menu-row__icon" aria-hidden="true"><SleepTimerIcon /></span>
                <span className="menu-row__title">睡眠定时器</span>
                {timer && timer.deadline !== null && (
                  <span className="menu-row__value">剩余 {timer.remainingText}</span>
                )}
                <ChevronIcon />
              </button>
            )}

            {/* 二级入口：再点一下才弹换肤抽屉，一级菜单里不混主题选项。
                **先收一级、等它收完再弹二级**：两层抽屉叠着会让 Esc / 遮罩的语义
                变糊（关掉二级还剩一级挡着，点遮罩也说不清关的是哪层）。
                Flutter 端 drawer_menu.dart 是同一套顺序。 */}
            <button
              className="menu-row menu-row--sub"
              type="button"
              aria-haspopup="dialog"
              onClick={() => {
                setOpen(false);
                window.clearTimeout(themeTimer.current);
                themeTimer.current = window.setTimeout(
                  () => setThemeOpen(true),
                  EXIT_MS + 20,
                );
              }}
            >
              <span className="menu-row__icon" aria-hidden="true"><PaletteIcon /></span>
              <span className="menu-row__title">换肤</span>
              <ChevronIcon />
            </button>

            {/* 页面切换动画：进 / 出电台、休眠页时，新页铺不铺那个圆。
                整行可点（热区 58px），右侧是开关本体。两档都缺省开（大屏也播），
                这一行显示的是**当前屏档**的值。 */}
            <button
              className="menu-row menu-row--switch"
              type="button"
              role="switch"
              aria-checked={pageAnim}
              onClick={() => togglePageAnim(compact)}
            >
              <span className="menu-row__icon" aria-hidden="true"><RevealIcon /></span>
              <span className="menu-row__title">页面切换动画</span>
              <span className="menu-row__switch" aria-hidden="true">
                <span className="menu-row__knob" />
              </span>
            </button>
          </section>
        </div>
      </Drawer>

      <ThemeDrawer open={themeOpen} onClose={() => setThemeOpen(false)} />
      {showSleepTimer && (
        <SleepTimerDrawer open={timerOpen} onClose={() => setTimerOpen(false)} />
      )}
    </>
  );
}
