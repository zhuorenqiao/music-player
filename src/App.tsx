/**
 * App.tsx —— 界面层
 *
 * 结构与 vanilla 版 index.html 一一对应（类名保持一致，直接复用搬过来的 styles.css），
 * 差别只在「谁驱动渲染」：vanilla 是命令式改 DOM，这里是 React 状态。
 *
 * 几个刻意保留的细节：
 * · 主封面 / 歌词页头部封面由 CSS 动画驱动，播放时 running、
 *   暂停时 paused —— 停在当前角度而不是跳回 0deg；**换曲目时归零**（等于
 *   换一张唱片重新放上唱机，见 Stage 里那个拨回 currentTime 的 effect）。
 * · 黑胶整张一起转：封面（标签位）与外圈盘面（`.stage__vinyl-disc`）共用同一条
 *   cover-rotate 动画、同一个相位；斜向反光留在不转的外层（灯不随唱片转）。
 * · 点封面 = 放大看完整方图；点曲目区其它位置 = 进完整歌词页；点歌词行 = 定位播放。
 * · 进度值走 usePlaybackTime()（useSyncExternalStore），不会带着整棵树每帧重渲染。
 */

import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { debounce } from 'lodash-es';
import { ToastProvider, useToast } from './state/toast';
import { PlayerProvider, usePlayer, usePlaybackTime, useBufferedEnd } from './state/player';
import { CoverProvider, coverForDisplay, useCover } from './state/covers';
import { COVER_SIZES } from './lib/cover-sizes';
import { useCompactLayout, useHandsetLandscape, useWideLayout } from './lib/compact-layout';
import { LyricsProvider, useLyrics, findActiveCue, type Cue } from './state/lyrics';
import { isMediaRefreshRunning, refreshAllMedia } from './state/media-refresh';
import { SleepTimerProvider } from './state/sleep-timer';
import { RadioProvider } from './state/radio';
import { MediaSessionProvider } from './state/media-session';
import { WaveStyleProvider } from './state/wave-style';
import { PageAnimProvider, usePageAnim } from './state/page-anim';
import { ThemeProvider } from './state/theme';
import { GlassProvider } from './state/glass';
import { useLibrary } from './state/library';
import { useAutoHideScroll } from './state/useAutoHideScroll';
import { PageScrollbar } from './components/PageScrollbar';
import { SplashGate } from './components/SplashGate';
import { WaveStrip } from './components/WaveStrip';
import { BilingualToggle } from './components/BilingualToggle';
import { LyricColorButton } from './components/LyricColorButton';
import { GlassControl } from './components/GlassControl';
import { LibraryMenu } from './components/LibraryMenu';
import { BroadcastIcon, MoonIcon } from './components/PageIcons';
import { RadioPage } from './components/RadioPage';
import { MiniRadio } from './components/MiniRadio';
import { SleepPage } from './components/SleepPage';
import { MiniSleep } from './components/MiniSleep';
import { SleepProvider } from './state/sleep';
import { PageSwap, usePageSwap, type PageId } from './state/page-swap';
import { WaveStylePicker } from './components/WaveStylePicker';
import { SangmoScene } from './components/SangmoScene';
import { clearRecent as clearRecentStore, formatRelativeTime } from './lib/recent-store.js';
import { isOnline } from './lib/lyrics-source.js';
import { remove as removeLocalRecord } from './lib/local-store.js';
import { DEFAULT_COVER } from './lib/demo-data.js';
import { APP_TITLE, IDLE_ARTIST, IDLE_TITLE, SEEK_STEP, VOLUME_STEP } from './state/constants';
import type { Track } from './state/types';

// ---------------------------------------------------------------------------
// 图标
// ---------------------------------------------------------------------------

const PlayIcon = () => (
  <svg viewBox="0 0 24 24" className="icon icon--play" fill="currentColor" aria-hidden="true">
    {/* 三角形包围盒已对齐 viewBox 中心 (12,12) */}
    <path d="M6.46 6a1 1 0 0 1 1.5-.87l9.1 6.03a1 1 0 0 1 0 1.7l-9.1 6.02A1 1 0 0 1 6.46 18z" />
  </svg>
);

const PauseIcon = () => (
  <svg viewBox="0 0 24 24" className="icon icon--pause" fill="currentColor" aria-hidden="true">
    <path d="M7 5h3.2a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1m6.8 0H17a1 1 0 0 1 1 1v12a1 1 0 0 1-1 1h-3.2a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1" />
  </svg>
);

const PrevIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="currentColor" aria-hidden="true">
    <path d="M7 5a1 1 0 0 1 2 0v5.2l8.4-5.6A1 1 0 0 1 19 5.4v13.2a1 1 0 0 1-1.6.8L9 13.8V19a1 1 0 0 1-2 0z" />
  </svg>
);

const NextIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="currentColor" aria-hidden="true">
    <path d="M17 5a1 1 0 0 0-2 0v5.2L6.6 4.6A1 1 0 0 0 5 5.4v13.2a1 1 0 0 0 1.6.8l8.4-5.6V19a1 1 0 0 0 2 0z" />
  </svg>
);

/**
 * 播放模式图标：与 Flutter 端 `transport.dart` 的 `Icons.repeat` /
 * `Icons.repeat_one` / `Icons.shuffle` 同一套字形。
 *
 * 路径不是手绘的 —— 直接从 Flutter SDK 自带的 `MaterialIcons-Regular.otf`
 * 里取这三颗字形，按 upem 512 → 24 换算、翻转 y 轴后落进 24×24 网格
 * （字形 bbox 与 Material 官方 SVG 一致：repeat 3–21/2–22、shuffle 4–20/4–20）。
 * 所以两端是同一几何，只是 web 用 currentColor 填充。
 */
const MODE_ICON_PATHS: Record<'list' | 'one' | 'shuffle', string> = {
  // Icons.repeat
  list: 'M6.98 6.98H17.02V9.98L21 6L17.02 2.02V5.02H5.02V11.02H6.98V6.98ZM17.02 17.02H6.98V14.02L3 18L6.98 21.98V18.98H18.98V12.98H17.02V17.02Z',
  // Icons.repeat_one
  one: 'M6.98 6.98H17.02V9.98L21 6L17.02 2.02V5.02H5.02V11.02H6.98V6.98ZM17.02 17.02H6.98V14.02L3 18L6.98 21.98V18.98H18.98V12.98H17.02V17.02ZM12.98 15V9H12L9.98 9.98V11.02H11.48V15H12.98Z',
  // Icons.shuffle
  shuffle: 'M10.59 9.19 5.39 3.98 3.98 5.39 9.19 10.59 10.59 9.19ZM14.48 3.98 16.55 6.05 3.98 18.61 5.39 20.02 17.95 7.45 20.02 9.52V3.98H14.48ZM14.81 13.41 13.41 14.81 16.55 17.95 14.48 20.02H20.02V14.48L17.95 16.55L14.81 13.41Z',
};

const ModeIcon = ({ name }: { name: 'list' | 'one' | 'shuffle' }) => (
  <svg viewBox="0 0 24 24" className="icon" fill="currentColor" aria-hidden="true">
    <path d={MODE_ICON_PATHS[name]} />
  </svg>
);

const VolumeIcon = ({ level }: { level: 'high' | 'low' | 'mute' }) => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M11 5 6.5 9H3v6h3.5L11 19z" />
    {level === 'high' && <path d="M15.5 8.5a5 5 0 0 1 0 7" />}
    {level === 'high' && <path d="M18.5 6a9 9 0 0 1 0 12" />}
    {level === 'low' && <path d="M15.5 8.5a5 5 0 0 1 0 7" />}
    {level === 'mute' && <path d="M16 9.5l5 5M21 9.5l-5 5" />}
  </svg>
);

/**
 * 全屏入口：四只向外展开的角托（24×24、1.8 描边、圆端）。
 * 与 Flutter 端 `header.dart` 的 `_FullscreenIconPainter` 同一份几何。
 */
const FullscreenIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" aria-hidden="true">
    <path d="M4.5 9.5V4.5h5" />
    <path d="M14.5 4.5h5v5" />
    <path d="M19.5 14.5v5h-5" />
    <path d="M9.5 19.5h-5v-5" />
  </svg>
);

/** 退出全屏：四只向内收拢的角托（FullscreenIcon 的镜像），点了把列表滑回来 */
const ExitFullscreenIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" aria-hidden="true">
    <path d="M9.5 4.5v5H4.5" />
    <path d="M14.5 4.5v5h5" />
    <path d="M19.5 14.5h-5v5" />
    <path d="M4.5 14.5h5v5" />
  </svg>
);

const CloseIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" aria-hidden="true">
    <path d="M6 6l12 12M18 6L6 18" />
  </svg>
);

/** 重新获取封面与歌词：Material `refresh` 字形（与 Flutter 的 Icons.refresh 同形）。 */
const RefreshIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M20 11a8 8 0 1 1-2.6-5.9" />
    <path d="M20 4v7h-7" />
  </svg>
);

/**
 * 播放列表入口：Material `queue_music` 字形，与 Flutter 端
 * `transport.dart` 的 `Icons.queue_music` 完全同形（三条列表线 + 一个音符）。
 * 路径同样取自 MaterialIcons-Regular.otf，bbox 3–22 / 6–20。
 */
const QueueIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="currentColor" aria-hidden="true">
    <path d="M15 6H3V8.02H15V6ZM15 9.98H3V12H15V9.98ZM3 15.98H11.02V14.02H3V15.98ZM17.02 6V14.2C16.69 14.06 16.36 14.02 15.98 14.02C14.34 14.02 12.98 15.33 12.98 17.02C12.98 18.66 14.34 20.02 15.98 20.02C17.67 20.02 18.98 18.66 18.98 17.02V8.02H21.98V6H17.02Z" />
  </svg>
);

const SearchIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" aria-hidden="true">
    <circle cx="10.8" cy="10.8" r="6.3" />
    <path d="M15.5 15.5L20 20" />
  </svg>
);

const ClearIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true">
    <path d="M7 7l10 10M17 7L7 17" />
  </svg>
);

/** 定位当前：十字准星 + 中心点，和参考稿统计行右侧那颗同形。 */
const LocateCurrentIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" aria-hidden="true">
    <path d="M12 3v3.2M12 17.8V21M3 12h3.2M17.8 12H21" />
    <circle cx="12" cy="12" r="4.4" />
    <circle cx="12" cy="12" r="1.2" fill="currentColor" stroke="none" />
  </svg>
);

/** 收起左栏：方框左侧一条竖线，与参考稿表头右上那颗同形。 */
const PanelLeftIcon = () => (
  <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <rect x="3.5" y="4.5" width="17" height="15" rx="2.6" />
    <path d="M9.3 4.5v15" />
  </svg>
);

// ---------------------------------------------------------------------------
// 工具
// ---------------------------------------------------------------------------

const formatTime = (seconds: number): string => {
  if (!Number.isFinite(seconds) || seconds < 0) {
    return '--:--';
  }
  const total = Math.floor(seconds);
  const minutes = Math.floor(total / 60);
  const rest = total % 60;
  return `${minutes}:${String(rest).padStart(2, '0')}`;
};

/**
 * 移动端断点（`useCompactLayout`）在 `lib/compact-layout.ts`：「更多」抽屉里那个
 * 开关也要按同一份判断区分小屏 / 大屏档。
 */

// ---------------------------------------------------------------------------
// 顶部栏
// ---------------------------------------------------------------------------

function Header({ fullscreen, showFullscreen, onToggleFullscreen, onOpenRadio, onOpenSleep, onAdd, onClear }: {
  /** 当前是不是全屏（左侧播放列表已滑出） */
  fullscreen: boolean;
  /** 是否渲染全屏按钮：只有大屏（≥1280）且不是小横屏时为 true */
  showFullscreen: boolean;
  /** 全屏 / 退出全屏：切换左侧播放列表的滑出与滑回 */
  onToggleFullscreen: () => void;
  /** 「电台」入口：切到电台页 */
  onOpenRadio: () => void;
  /** 「休眠」入口：切到休眠页（排在电台左边） */
  onOpenSleep: () => void;
  /** 打开本地文件选择（音频 / .lrc）；input 挂在 Shell 上，两页共用一份 */
  onAdd: () => void;
  /** 清空播放列表（内部还有一次确认） */
  onClear: () => void;
}) {
  /**
   * 窄屏顶栏左边那块「歌名 / 艺人」。
   *
   * 只在小屏出现（≥900 时品牌与它都不显示）：桌面左列常驻播放列表，曲目信息在
   * 唱片下面；手机上顶栏是一条 54px 的标题带，与预览稿一致。桌面档这一块
   * `display: none`，不影响顶栏那排胶囊的位置。
   */
  const { current } = usePlayer();
  const headerSub = [current?.artist, current?.album].filter(Boolean).join(' · ');

  return (
    <header className="app__header">
      <div className="app__header-txt">
        <b title={current?.title ?? IDLE_TITLE}>{current?.title ?? IDLE_TITLE}</b>
        <span title={headerSub || IDLE_ARTIST}>{headerSub || IDLE_ARTIST}</span>
      </div>
      <div className="brand">
        <span className="brand__logo" aria-hidden="true">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round">
            <path d="M4 10v4M8 6v12M12 3v18M16 7v10M20 10v4" />
          </svg>
        </span>
        <span className="brand__text">
          <span className="brand__title">流光音乐</span>
          <span className="brand__sub">LIGHT MUSIC PLAYER</span>
        </span>
      </div>
      <div className="app__actions">
        {/* 全屏 / 退出全屏（2026-12-09）：原来这里是「沉浸模式」模式切换 ——
            桌面点曲目区就能进歌词页、点正文留白 / Esc 就能退回来，那颗按钮是
            重复的，按用户要求整颗拿掉，位置换成全屏。
            点了把左侧播放列表从右往左整块滑出去、播放卡铺满整卡，退出时滑回
            （动画在 app.css ≥1280 那一档的 `body.is-fullscreen` 一组里）。
            只在**大屏**（≥1280）出现：900~1279 与窄屏没有这颗按钮。 */}
        {showFullscreen && (
          <button
            className="btn app__fullscreen"
            type="button"
            aria-label={fullscreen ? '退出全屏（显示播放列表）' : '全屏（隐藏播放列表）'}
            title={fullscreen ? '退出全屏（显示播放列表）' : '全屏（隐藏播放列表）'}
            aria-pressed={fullscreen}
            onClick={onToggleFullscreen}
          >
            {fullscreen ? <ExitFullscreenIcon /> : <FullscreenIcon />}
            <span className="btn__text">{fullscreen ? '退出全屏' : '全屏'}</span>
          </button>
        )}
        {/* 助眠入口：排在「电台」**左侧**、全屏按钮右侧。它是第二条「另一个页面」
            的入口，但顶栏**不靠底色区分身份**：这一排（全屏 / 助眠 / 电台 /
            更多）共用同一套素壳，换肤时整排一起翻。 */}
        <button
          className="btn app__sleep"
          type="button"
          aria-label="助眠"
          title="助眠"
          onClick={onOpenSleep}
        >
          <MoonIcon />
          <span className="btn__text">助眠</span>
        </button>
        {/* 电台入口：在「更多」**左侧**、全屏按钮右侧。与旁边几颗同宽同高同色的
            素壳胶囊 —— 从前它带 accent 描边 + 淡渐变底，在暗色顶栏里亮出一块，
            看着像「被选中」，用户反馈与其它按钮不统一。 */}
        <button
          className="btn app__radio"
          type="button"
          aria-label="电台"
          title="电台"
          onClick={onOpenRadio}
        >
          <BroadcastIcon />
          <span className="btn__text">电台</span>
        </button>
        <LibraryMenu onAdd={onAdd} onClear={onClear} showSleepTimer />
      </div>
    </header>
  );
}

// ---------------------------------------------------------------------------
// 歌词视图（紧凑预览 / 完整页共用）
// ---------------------------------------------------------------------------

/**
 * 把第 [index] 行滚到视图垂直中线；上下夹取交给浏览器的 scrollTo。
 *
 * `animate` = false 用于「刚进入这个视图」的首次定位（简约 ⇄ 沉浸切换会重新
 * 挂载整棵歌词树）：切过去时视图本来就该停在当前行上，从第一行滑过去会让人
 * 以为高亮没跟上播放。
 */
function centerLyricLine(list: HTMLUListElement, index: number, animate: boolean): void {
  const line = list.children[index] as HTMLElement | undefined;
  if (!line) {
    return;
  }
  list.scrollTo({
    top: line.offsetTop - (list.clientHeight - line.clientHeight) / 2,
    behavior: animate ? 'smooth' : 'auto',
  });
}

function LyricsView({ variant }: { variant: 'compact' | 'full' }) {
  const { cues, plain, plainLines, trans } = useLyrics();
  const { seek, current } = usePlayer();
  const time = usePlaybackTime();
  const activeIndex = useMemo(() => findActiveCue(cues, time), [cues, time]);
  // 这个 ref 同时用于「滚动到当前行」和「滚动时才显示滚动条」
  const { ref: listRef, scrolling } = useAutoHideScroll<HTMLUListElement>();

  // 当前行滚到中间；手动滚动后 2.6s 再回到跟随
  const manualUntil = useRef(0);
  /**
   * 上一次的歌词内容（列表身份）：换了就说明是换歌、或同一首的纯文本升级成了带时间轴。
   *
   * 判定用**身份**而不是逐字比较：cues / plainLines 都是 useMemo 的产物，只有内容
   * 真换了才会换身份 —— 同一首歌的译文刷新、进度推进都不会动它。
   */
  const lastContent = useRef<{ cues: Cue[]; plainLines: string[] } | null>(null);
  /** 当前行号的最新值：首次定位与尺寸变化的回调都是异步的，不能读闭包里的旧值。 */
  const activeIndexRef = useRef(activeIndex);
  activeIndexRef.current = activeIndex;

  /**
   * 首次进入这个视图（简约 ⇄ 沉浸切换会把歌词树重新挂载）：
   * 不等下一行变化，直接停到当前行上，而且不做滚动动画。
   *
   * 必须等一帧：父层 Shell 是在自己的 effect 里才给 <body> 挂
   * `is-lyrics-page`，而这个类会改 `.app` / `.app__main` 的高度 ——
   * 在本层 effect 里量到的 clientHeight / offsetTop 还是切换前的布局，
   * 算出来的位置会偏（多半一路顶到底部），于是「高亮和播放对不上」。
   */
  useEffect(() => {
    const raf = window.requestAnimationFrame(() => {
      const list = listRef.current;
      const index = activeIndexRef.current;
      if (!list || index < 0) {
        return;
      }
      centerLyricLine(list, index, false);
    });
    return () => window.cancelAnimationFrame(raf);
  }, [listRef]);

  /**
   * 视图尺寸变了（切模式后布局改写、窗口缩放、字号 / 字体换档）：
   * 用旧尺寸算出来的位置已经不对了，把当前行重新放回中间。
   * 手动滚动后的 2.6s 窗口内不动，尊重用户当前看的位置。
   */
  useEffect(() => {
    const list = listRef.current;
    if (!list || typeof ResizeObserver === 'undefined') {
      return;
    }
    const observer = new ResizeObserver(() => {
      window.requestAnimationFrame(() => {
        const next = listRef.current;
        const index = activeIndexRef.current;
        if (!next || index < 0 || Date.now() < manualUntil.current) {
          return;
        }
        centerLyricLine(next, index, false);
      });
    });
    observer.observe(list);
    return () => observer.disconnect();
  }, [listRef]);

  useEffect(() => {
    const list = listRef.current;
    if (!list) {
      return;
    }
    const prev = lastContent.current;
    lastContent.current = { cues, plainLines };
    /**
     * 第一次进来不做跟随：定位交给上面那个首帧 effect（这里的尺寸还没稳定）。
     */
    if (prev === null) {
      return;
    }
    /**
     * 歌词内容换了 → 旧歌的滚动位置不能留给新歌：拨回最上方。
     * <ul> 是同一个 DOM 节点，不拨回去的话新歌会停在旧歌滚到的位置（多半是中间）。
     * 瞬时跳（没有 behavior），从旧歌中段一路滑到新歌顶部显得拖沓。
     * 这一轮不做居中：新歌的当前行会立刻把视图从顶部拉走，「回到最上方」就看不见了。
     */
    if (prev.cues !== cues || prev.plainLines !== plainLines) {
      list.scrollTo({ top: 0 });
      return;
    }
    if (activeIndex < 0 || Date.now() < manualUntil.current) {
      return;
    }
    centerLyricLine(list, activeIndex, true);
  }, [activeIndex, cues, plainLines, listRef]);

  if (cues.length === 0 && plain) {
    // 纯文本歌词已在 provider 里按原文换行拆好：直接塞进容器会被 HTML 折叠成一整段
    return (
      <ul
        ref={listRef}
        className={`lyrics lyrics--${variant} lyrics--plain${scrolling ? ' is-scrolling' : ''}`}
        aria-label="歌词"
      >
        {plainLines.map((text, index) => (
          <li
            key={index}
            className={`lyrics__line lyrics__line--plain${text ? '' : ' lyrics__line--gap'}`}
          >
            <span className="lyrics__text">{text || '·'}</span>
            {trans[index] && <span className="lyrics__text lyrics__trans">{trans[index]}</span>}
          </li>
        ))}
      </ul>
    );
  }
  if (cues.length === 0) {
    return <ul ref={listRef} className={`lyrics lyrics--${variant}${scrolling ? ' is-scrolling' : ''}`} aria-label="歌词" />;
  }

  return (
    <ul
      ref={listRef}
      className={`lyrics lyrics--${variant}${scrolling ? ' is-scrolling' : ''}`}
      aria-label="歌词"
      onWheel={() => { manualUntil.current = Date.now() + 2600; }}
      onTouchMove={() => { manualUntil.current = Date.now() + 2600; }}
    >
      {cues.map((cue, index) => (
        <li
          key={`${cue.time}-${index}`}
          className={[
            'lyrics__line',
            index === activeIndex ? 'is-active' : '',
            index < activeIndex ? 'is-past' : '',
          ].filter(Boolean).join(' ')}
        >
          {/* 只有点中文字才跳转：行内的左右留白不算（译文也算文字） */}
          <span
            className="lyrics__text"
            title={current ? `跳到 ${formatTime(cue.time)}` : undefined}
            onClick={() => seek(cue.time)}
          >
            {cue.text || '·'}
          </span>
          {trans[index] && (
            <span className="lyrics__text lyrics__trans" onClick={() => seek(cue.time)}>{trans[index]}</span>
          )}
        </li>
      ))}
    </ul>
  );
}

// ---------------------------------------------------------------------------
// 曲目区
// ---------------------------------------------------------------------------

/** 左右滑动切歌的最小横向位移（px）；小于它按点击 / 滚动处理 */
const SWIPE_SWITCH_PX = 56;

/**
 * 手机左右滑切歌（简约页 / 歌词页共用）：
 * 单指、横向为主、位移够大且够快才算；纵向手势留给歌词滚动，
 * 从按钮 / 输入框 / 波形样式下拉上起手的不参与（避免误触）。
 */
function useTrackSwipe() {
  const { playNext, playPrevTrack } = usePlayer();
  const start = useRef<{ x: number; y: number; at: number } | null>(null);

  const onTouchStart = (event: React.TouchEvent<HTMLElement>) => {
    if (event.touches.length !== 1) {
      start.current = null;
      return;
    }
    // 封面本身也能滑：它是一个用于放大的按钮，但横滑不算点击
    // 那三颗小按钮（.lyric-tools）连同它们弹出的面板一并排除：
    // 面板里能拖滑杆（拖动 = 横向手势），不能被当成「左右滑切歌」
    if ((event.target as Element).closest('button:not(.stage__cover-wrap), input, select, textarea, .wave-style, .lyric-tools')) {
      start.current = null;
      return;
    }
    const touch = event.touches[0];
    start.current = { x: touch.clientX, y: touch.clientY, at: Date.now() };
  };

  const onTouchEnd = (event: React.TouchEvent<HTMLElement>) => {
    const from = start.current;
    start.current = null;
    if (!from || event.changedTouches.length !== 1) {
      return;
    }
    const touch = event.changedTouches[0];
    const dx = touch.clientX - from.x;
    const dy = touch.clientY - from.y;
    if (Date.now() - from.at > 700) {
      return;
    }
    if (Math.abs(dx) < SWIPE_SWITCH_PX || Math.abs(dx) < Math.abs(dy) * 1.25) {
      return;
    }
    // 左滑下一首、右滑上一首（右滑不受「回到开头」的按钮约定影响）
    if (dx < 0) {
      playNext();
    } else {
      playPrevTrack();
    }
  };

  return {
    onTouchStart,
    onTouchEnd,
    onTouchCancel: () => { start.current = null; },
  };
}

/**
 * 黑胶盘面（不带封面）：简朴模式与歌词页右栏共用同一套纹路 / 反光 / 唱臂。
 *
 * 盘面分两层：`.stage__vinyl-disc` 是跟着唱片转的那层（纹路 + 柔和高光 +
 * 一道很淡的弧形高光），外层 `.stage__vinyl` 只留反光与内阴影 —— 灯光固定
 * 不动，唱片转。反光留在外层才不会跟着盘面一起转。
 */
function VinylPlatter({ spinning, platterRef }: {
  spinning: boolean;
  /** 盘面那层（跟着唱片转的那部分）：Stage 在换曲目时拿它把旋转相位拨回 0° */
  platterRef?: React.RefObject<HTMLSpanElement>;
}) {
  return (
    <>
      <span className="stage__vinyl" aria-hidden="true">
        <span ref={platterRef} className={`stage__vinyl-disc${spinning ? ' is-spinning' : ''}`} />
      </span>
      {/* 唱臂：播放时落到盘面，暂停时摆到右侧（由 .is-playing 驱动） */}
      <span className="stage__tonearm" aria-hidden="true">
        <svg className="stage__tonearm-metal" viewBox="0 0 100 100" xmlns="http://www.w3.org/2000/svg">
          <defs>
            {/* 金属臂杆：从支点到唱头方向的高光渐变。
                经典皮肤用这根金属臂；桑墨会把它整体隐藏，换成下面那条细墨线 */}
            <linearGradient id="stageArmMetal" gradientUnits="userSpaceOnUse" x1="97" y1="3" x2="78.5" y2="29.5">
              <stop offset="0%" stopColor="var(--tonearm-metal-1, #e4e9ed)" />
              <stop offset="48%" stopColor="var(--tonearm-metal-2, #97a2aa)" />
              <stop offset="100%" stopColor="var(--tonearm-metal-3, #525b62)" />
            </linearGradient>
            {/* 支点底座：深色同心金属盘 */}
            <radialGradient id="stageArmBase" cx="0.42" cy="0.38" r="0.62">
              <stop offset="0%" stopColor="var(--tonearm-base-1, #39424a)" />
              <stop offset="62%" stopColor="var(--tonearm-base-2, #171c20)" />
              <stop offset="100%" stopColor="var(--tonearm-base-3, #0a0e11)" />
            </radialGradient>
          </defs>
          {/* 支点底座 + 薄荷绿轴心 */}
          <circle cx="97" cy="3" r="3.6" fill="url(#stageArmBase)" stroke="var(--tonearm-ring, rgba(255,255,255,0.3))" strokeWidth="0.5" />
          <circle cx="97" cy="3" r="1.5" fill="none" stroke="url(#stageArmMetal)" strokeWidth="0.7" />
          <circle cx="97" cy="3" r="0.75" fill="var(--accent, #2ee6a8)" />
          {/* 臂杆：投影 → 深色轮廓 → 金属内芯 → 顶部高光 */}
          <path d="M95.6 4.6 C 91 12, 85 21, 78.5 29.5" fill="none" stroke="var(--tonearm-shadow, rgba(0,0,0,0.55))" strokeWidth="3" strokeLinecap="round" transform="translate(0.7,0.9)" />
          <path d="M95.6 4.6 C 91 12, 85 21, 78.5 29.5" fill="none" stroke="var(--tonearm-body, #0a0e11)" strokeWidth="2.5" strokeLinecap="round" />
          <path d="M95.6 4.6 C 91 12, 85 21, 78.5 29.5" fill="none" stroke="url(#stageArmMetal)" strokeWidth="1.7" strokeLinecap="round" />
          <path d="M95.6 4.6 C 91 12, 85 21, 78.5 29.5" fill="none" stroke="var(--tonearm-hi, rgba(255,255,255,0.5))" strokeWidth="0.5" strokeLinecap="round" transform="translate(0.15,-0.3)" />
          {/* 唱头：深色壳体 + 薄荷绿识别线 */}
          <g transform="rotate(-45 78.5 29.5)">
            <rect x="75" y="27.5" width="7" height="4" rx="2" fill="var(--tonearm-head, #12181c)" stroke="var(--tonearm-head-ring, rgba(255,255,255,0.26))" strokeWidth="0.4" />
            <rect x="76.4" y="28.9" width="4.2" height="1.1" rx="0.55" fill="var(--accent, #2ee6a8)" opacity="0.9" />
          </g>
        </svg>
        {/* 插画皮肤：扁平墨色笔杆 + 毛笔尖。坐标与金属臂同一套（支点 97,3，
            落针点 78.5,29.5），外层 .stage__tonearm 的旋转与过冲动画直接沿用 */}
        <svg className="stage__tonearm-brush" viewBox="0 0 100 100" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">
          <circle cx="97" cy="3" r="2.3" fill="#26342c" opacity="0.92" />
          <circle cx="96.55" cy="2.5" r="0.2" fill="#f6f0e2" opacity="0.8" />
          {/* 一笔从支点按下去，收尖到落针点；不另加笔杆，免得小尺寸像别针 */}
          <path d="M96.8 3.2 C 92.6 11.4, 86 22, 79.2 29.1 C 82.9 26.2, 87.6 20.4, 94.7 3 Z" fill="#26342c" opacity="0.94" />
          <path d="M96.6 3.6 C 92.3 11.6, 86.2 21.8, 79.9 28.7" fill="none" stroke="rgba(255, 255, 255, 0.16)" strokeWidth="0.35" />
        </svg>
        {/* 桑墨：方案 A 原图唱臂抠成透明墨迹贴片，位置按盘径百分比对译；经典皮肤不显示 */}
        <span className="stage__tonearm-ink" aria-hidden="true" />
      </span>
    </>
  );
}

function Stage({ onOpenLightbox, discRef }: { onOpenLightbox: (trigger?: HTMLElement | null) => void; discRef: React.RefObject<HTMLImageElement> }) {
  const { current, playing, loading, seek } = usePlayer();
  const { cues, status, state, showRetry, retry, trans, transNote } = useLyrics();
  const swipe = useTrackSwipe();
  const time = usePlaybackTime();
  const cover = useCover(current);
  const activeIndex = useMemo(() => findActiveCue(cues, time), [cues, time]);
  /** 盘面那层（`.stage__vinyl-disc`）：与封面共用 cover-rotate，切歌时一起归零 */
  const platterRef = useRef<HTMLSpanElement>(null);

  /**
   * 换曲目 = 换一张唱片：把两条 cover-rotate（盘面 + 标签封面）的时间轴拨回
   * 0deg，新歌的第一圈从 12 点方向转起。
   *
   * 平时的语义是「暂停冻住当前角度、恢复接着转」（见 app.css 的 cover-rotate
   * 那几段注释），相位会跨曲目一直累下去 —— 但换唱片时不该从上一张停下的角度接着
   * 转。这里不摘动画、也不重挂 <img>（重挂会让封面重新下载、闪一帧白），只把两条
   * 动画的 currentTime 归零：暂停态会停在 0°，按播放再从 0° 接着转。
   *
   * 用 layout effect 是为了赶在下一帧绘制之前归零，别让新封面先带着旧角度露一帧。
   */
  useLayoutEffect(() => {
    for (const node of [platterRef.current, discRef.current]) {
      if (!node) {
        continue;
      }
      for (const animation of node.getAnimations()) {
        if ((animation as CSSAnimation).animationName === 'cover-rotate') {
          animation.currentTime = 0;
        }
      }
    }
  }, [current?.id, discRef]);

  // 首页紧凑歌词也做成可滚动列表：默认跟随当前行，手动滑动后 2.6s 再恢复跟随
  const compactScroll = useAutoHideScroll<HTMLUListElement>();
  const compactManualUntil = useRef(0);
  /** 上一次的歌词内容（列表身份）：换了 = 换歌 / 纯文本升级成带时间轴。 */
  const compactLastCues = useRef<Cue[] | null>(null);
  /** 当前行号的最新值（供首帧定位 / 尺寸变化的异步回调读）。 */
  const compactActiveRef = useRef(activeIndex);
  compactActiveRef.current = activeIndex;

  /**
   * 首次进入简约模式（从沉浸模式切回来会重新挂载整棵歌词树）：
   * 直接把当前行放到中间，不从第一行滑过去、也不等下一次换行。
   * 挪到下一帧是为了让父层的布局（body 的 `is-lyrics-page` 已摘掉）先落定。
   */
  useEffect(() => {
    const raf = window.requestAnimationFrame(() => {
      const list = compactScroll.ref.current;
      const index = compactActiveRef.current;
      if (!list || index < 0) {
        return;
      }
      centerLyricLine(list, index, false);
    });
    return () => window.cancelAnimationFrame(raf);
  }, [compactScroll.ref]);

  /** 紧凑歌词区尺寸变了（切模式重建卡片、窗口缩放、字号换档）→ 重新对到当前行。 */
  useEffect(() => {
    const list = compactScroll.ref.current;
    if (!list || typeof ResizeObserver === 'undefined') {
      return;
    }
    const observer = new ResizeObserver(() => {
      window.requestAnimationFrame(() => {
        const next = compactScroll.ref.current;
        const index = compactActiveRef.current;
        if (!next || index < 0 || Date.now() < compactManualUntil.current) {
          return;
        }
        centerLyricLine(next, index, false);
      });
    });
    observer.observe(list);
    return () => observer.disconnect();
  }, [compactScroll.ref]);

  useEffect(() => {
    const list = compactScroll.ref.current;
    if (!list) {
      return;
    }
    const prevCues = compactLastCues.current;
    compactLastCues.current = cues;
    // 第一次进来交给上面的首帧定位：这里的尺寸还没稳定。
    if (prevCues === null) {
      return;
    }
    /**
     * 歌词内容换了 → 回到最上方（与完整歌词页同一套判定，见 LyricsView）。
     * 这一轮不做居中：新歌的当前行会立刻把视图从顶部拉走，「回到最上方」就看不见了。
     */
    if (prevCues !== cues) {
      list.scrollTo({ top: 0 });
      return;
    }
    if (activeIndex < 0) {
      list.scrollTo({ top: 0 });
      return;
    }
    if (Date.now() < compactManualUntil.current) {
      return;
    }
    centerLyricLine(list, activeIndex, true);
  }, [activeIndex, cues, compactScroll.ref]);

  const onStageClick = useCallback((event: React.MouseEvent<HTMLElement>) => {
    const target = event.target as HTMLElement;
    // 歌词文字 = 定位播放；按钮 = 各自的交互（封面放大、重试）。
    // 行内留白不算歌词，点它照常进歌词页。
    if (target.closest('.lyrics__text, button, a, input, [role="button"]')) {
      return;
    }
    if (window.getSelection()?.toString()) {
      return;
    }
    window.dispatchEvent(new CustomEvent('app:open-lyrics-page'));
  }, []);

  return (
    <section className="stage" aria-label="当前播放曲目" onClick={onStageClick} {...swipe}>
      <button
        className={`stage__cover-wrap${playing ? ' is-playing' : ''}`}
        type="button"
        aria-label="放大封面图片"
        title="点击放大封面"
        onClick={(event) => {
          event.stopPropagation();
          onOpenLightbox(event.currentTarget);
        }}
      >
        {/*
          盘面分两层：`.stage__vinyl-disc` 是跟着唱片转的那层（纹路 + 柔和高光 +
          一道很淡的弧形高光），外层 `.stage__vinyl` 只留反光与内阴影 —— 灯光固定
          不动，唱片转。反光留在外层才不会跟着盘面一起转。
          与歌词页右栏的唱片外观共用同一个组件（见 VinylPlatter）。
        */}
        <VinylPlatter spinning={playing} platterRef={platterRef} />
        <img
          ref={discRef}
          className={`stage__cover${playing ? ' is-spinning' : ''}`}
          src={cover}
          alt={current ? `${current.title} 封面` : ''}
          width={400}
          height={400}
          decoding="async"
          onError={(event) => {
            const img = event.currentTarget;
            if (img.dataset.fallbackApplied === '1') return;
            img.dataset.fallbackApplied = '1';
            img.src = DEFAULT_COVER;
          }}
        />
        {/* 封面/音频加载中的微光骨架屏（vanilla 用 #coverSkeleton + .is-visible） */}
        <span className={`stage__skeleton${loading ? ' is-visible' : ''}`} aria-hidden="true" />
      </button>

      <div className="stage__meta">
        {/* 歌名和「双语」并排居中：只有非中文歌词才出这个开关 */}
        <div className="stage__title-row">
          <h1 className="stage__title" title={current?.title}>{current?.title ?? IDLE_TITLE}</h1>
          <BilingualToggle />
        </div>
        <p className="stage__artist">{current?.artist || IDLE_ARTIST}</p>
        {current?.album ? <p className="stage__album">{current.album}</p> : <p className="stage__album" hidden />}
      </div>

      <div className="stage__lyrics">
        {(transNote || status) && (
          <p className="stage__lyrics-status" data-state={state} role="status" aria-live="polite">
            {/* 译文有话要说时先说译文：来源标注是背景信息，取不到译文才是要处理的 */}
            <span className="stage__lyrics-status-text">{transNote || status}</span>
            {showRetry && (
              <button className="stage__lyrics-retry" type="button" onClick={(event) => { event.stopPropagation(); retry(); }}>
                重试
              </button>
            )}
          </p>
        )}
        <ul
          ref={compactScroll.ref}
          className={`lyrics lyrics--compact${compactScroll.scrolling ? ' is-scrolling' : ''}`}
          aria-label="歌词"
          onWheel={() => { compactManualUntil.current = Date.now() + 2600; }}
          onTouchMove={() => { compactManualUntil.current = Date.now() + 2600; }}
        >
          {cues.map((cue, index) => (
            <li
              key={`${cue.time}-${index}`}
              className={['lyrics__line', index === activeIndex ? 'is-active' : '', index < activeIndex ? 'is-past' : ''].filter(Boolean).join(' ')}
            >
              {/* 只有点中文字才跳转：行内的左右留白不算（译文也算文字） */}
              <span className="lyrics__text" onClick={() => seek(cue.time)}>{cue.text || '·'}</span>
              {trans[index] && (
                <span className="lyrics__text lyrics__trans" onClick={() => seek(cue.time)}>{trans[index]}</span>
              )}
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}

// ---------------------------------------------------------------------------
// 全屏时左缘的「播放列表」拉手
// ---------------------------------------------------------------------------

/**
 * 列表整块滑出卡外之后，左缘留下的那枚竖排书签。
 *
 * 原来收起后唯一的回程是顶栏那颗「退出全屏」—— 鼠标停在画面左侧时要横跨
 * 整屏去点。这里把「左栏」自己的边缘做成入口：贴卡左缘、竖排写字，点一下
 * 与顶栏是同一个开关（`toggleFullscreen`，带同一段 380ms 滑回动画）。
 *
 * 只在全屏时可见 / 可点：其余时候它缩在卡外、`visibility: hidden`，不占
 * Tab 顺序 —— 列表滑回时不会压在列表上面。
 */
function QueueHandle({ onShow }: { onShow: () => void }) {
  return (
    <button
      className="queue-handle"
      type="button"
      aria-label="显示播放列表"
      title="显示播放列表"
      onClick={onShow}
    >
      <span className="queue-handle__body">
        <span className="queue-handle__icon" aria-hidden="true"><QueueIcon /></span>
        <span className="queue-handle__label" aria-hidden="true">播放列表</span>
      </span>
    </button>
  );
}

// ---------------------------------------------------------------------------
// 右侧面板（播放列表 / 最近）
// ---------------------------------------------------------------------------

function Panel({ onClose, onNavigate, onCollapse }: {
  /** 传了就以「底部弹层里的一版」呈现：隐藏提示、右上角出关闭按钮 */
  onClose?: () => void;
  /** 选中曲目开始播放后调用（弹层据此收起） */
  onNavigate?: () => void;
  /** 桌面左栏的「收起」：与顶栏全屏开关同一条路径，收起后仍能从顶栏叫回来 */
  onCollapse?: () => void;
} = {}) {
  const { current, tracks, currentIndex, playing, playAt, removeTrack, removeRecent, recent, syncRecent, failedIds, notice, hideNotice, resumeAutoplay, refresh, persist } = usePlayer();
  /** 播放列表卡跟着播放卡一起做磨砂：用当前曲目的封面当模糊底 */
  const panelCover = useCover(current);
  const { show } = useToast();
  const [tab, setTab] = useState<'playlist' | 'recent'>('playlist');
  /** 全量刷新封面 / 歌词：按钮转圈，完成后给出结果（弹层被关掉也继续跑） */
  const [refreshing, setRefreshing] = useState(() => isMediaRefreshRunning());
  // 弹层关掉再打开时，上一轮可能已经在后台跑完：轮询到结束就把转圈收掉，
  // 否则重开的按钮会一直停在「进行中」。
  useEffect(() => {
    if (!refreshing) {
      return;
    }
    const timer = window.setInterval(() => {
      if (!isMediaRefreshRunning()) {
        setRefreshing(false);
      }
    }, 800);
    return () => window.clearInterval(timer);
  }, [refreshing]);
  const refreshMedia = useCallback(async () => {
    if (refreshing) {
      return;
    }
    if (tracks.length === 0) {
      show('播放列表是空的，先添加歌曲', 'info');
      return;
    }
    if (!isOnline()) {
      show('当前处于离线状态，无法重新获取封面与歌词', 'error', 6000);
      return;
    }
    setRefreshing(true);
    show(`正在重新获取 ${tracks.length} 首歌曲的封面与歌词…`, 'info', 6000);
    try {
      const result = await refreshAllMedia(tracks, { onUpdate: refresh, onCommit: persist });
      if (result.offline) {
        show('当前处于离线状态，无法重新获取封面与歌词', 'error', 6000);
      } else if (result.lyrics === 0 && result.covers === 0) {
        show('没有获取到新的歌词或封面，请检查网络后重试', 'error', 6000);
      } else {
        const manual = result.manual > 0 ? `（保留手动歌词 ${result.manual} 首）` : '';
        show(`已重新获取：歌词 ${result.lyrics} 首 · 封面 ${result.covers} 张${manual}`, 'info', 6000);
      }
    } catch (error) {
      console.error('[panel] 重新获取封面与歌词失败：', error);
      show('重新获取失败，请稍后重试', 'error', 6000);
    } finally {
      setRefreshing(false);
    }
  }, [persist, refresh, refreshing, show, tracks]);
  /**
   * 搜索：输入框即时回显，过滤用防抖后的值 —— 输入法打一个词会连发好几次 change，
   * 逐键重建整张列表没必要。清空 / Esc 走 cancel，点了就要立刻看到完整列表。
   */
  const [query, setQuery] = useState('');
  const [keyword, setKeyword] = useState('');
  /**
   * 搜索期间锁住面板高度：底部弹层是按内容定高的，结果一少卡片就往上缩、
   * 标题行跟着跳。开搜那一刻量一次原始高度。
   */
  const panelRef = useRef<HTMLElement>(null);
  const [heightLock, setHeightLock] = useState<number | null>(null);
  const searchRef = useRef<HTMLInputElement>(null);
  const applyKeyword = useMemo(
    () => debounce((value: string) => setKeyword(value.trim().toLowerCase()), 200),
    [],
  );
  useEffect(() => () => applyKeyword.cancel(), [applyKeyword]);
  /**
   * 锁跟着「已生效的关键词」走，而不是输入框的即时值：删到空时关键词还在防抖里，
   * 这时先解锁的话，列表还是过滤后的高度，会缩一下再弹回来。
   */
  const activeHeightLock = onClose && keyword ? heightLock : null;
  useEffect(() => {
    if (!keyword) {
      setHeightLock(null);
    }
  }, [keyword]);
  const clearSearch = useCallback(() => {
    applyKeyword.cancel();
    setQuery('');
    setKeyword('');
    searchRef.current?.focus();
  }, [applyKeyword]);
  const onSearchInput = (value: string) => {
    setQuery(value);
    applyKeyword(value);
    if (onClose && value.trim() && heightLock === null) {
      setHeightLock(panelRef.current?.getBoundingClientRect().height ?? null);
    }
  };
  /**
   * 过滤结果带着原始下标：playAt 要的是播放列表里的位置，不是过滤后的位置。
   * 不用 useMemo —— tracks 是原地变更的同一个数组引用，依赖永远不变。
   */
  const visibleTracks: { track: Track; index: number }[] = [];
  tracks.forEach((track, index) => {
    const haystack = `${track.title} ${track.artist} ${track.album}`.toLowerCase();
    if (!keyword || haystack.includes(keyword)) {
      visibleTracks.push({ track, index });
    }
  });
  const visibleRecent = keyword
    ? recent.filter((entry) => `${entry.title} ${entry.artist}`.toLowerCase().includes(keyword))
    : recent;
  // 两个列表各自滚动，滚动条都在滚动时才浮现
  const playlistScroll = useAutoHideScroll<HTMLUListElement>();
  const recentScroll = useAutoHideScroll<HTMLUListElement>();

  /** 把当前曲目滚到列表可视区中间；返回是否真的找到了这一行。 */
  const scrollToCurrentTrack = useCallback((behavior: ScrollBehavior = 'smooth') => {
    const list = playlistScroll.ref.current;
    const item = list?.querySelector<HTMLElement>('.track.is-active');
    if (!list || !item) {
      return false;
    }
    // 用相对位置算，别依赖 offsetTop 的定位祖先
    const listRect = list.getBoundingClientRect();
    const itemRect = item.getBoundingClientRect();
    const offset = list.scrollTop + itemRect.top - listRect.top - (list.clientHeight - itemRect.height) / 2;
    // 小屏弹层：行高 72、行间无间隙，把落点吸到整行边界上，
    // 否则「当前行居中」会让列表顶部露出上一行的半截封面。侧栏仍是精确居中。
    const top = list.closest('.sheet')
      ? Math.round(offset / 72) * 72
      : offset;
    list.scrollTo({ top, behavior });
    return true;
  }, [playlistScroll.ref]);

  /**
   * 打开播放列表时把正在播放的那首滚到可视区中间。
   * 只在挂载（弹层打开 / 页面载入）与切回「播放列表」标签时执行；
   * 不跟当前曲目变化联动，避免播放中自动切歌把用户正在翻看的列表拽走。
   */
  useEffect(() => {
    if (tab !== 'playlist') {
      return;
    }
    scrollToCurrentTrack('auto');
  }, [tab, scrollToCurrentTrack]);

  /** 统计行右侧「定位当前」：如果在搜索中，先清掉筛选再平滑滚过去。 */
  const locateCurrentTrack = useCallback(() => {
    if (tab !== 'playlist') {
      setTab('playlist');
    }
    const scroll = () => {
      if (!scrollToCurrentTrack('smooth')) {
        show(current ? '当前歌曲不在列表里' : '还没有正在播放的歌曲', 'info');
      }
    };
    if (keyword) {
      applyKeyword.cancel();
      setQuery('');
      setKeyword('');
      // 等筛选结果重新铺回列表后再找 .track.is-active
      requestAnimationFrame(() => requestAnimationFrame(scroll));
      return;
    }
    scroll();
  }, [applyKeyword, current, keyword, scrollToCurrentTrack, show, tab]);

  /**
   * 总时长就地算，不要 useMemo。
   * `Playlist.tracks` getter 返回的是同一个数组引用，时长又是入列后异步探到、
   * 原地写回对象字段的 —— memo 的依赖永远不变，结果会一直停在首次的 0:00。
   */
  const totalDuration = tracks.reduce(
    (sum, track) => sum + (Number.isFinite(track.duration) ? track.duration : 0),
    0,
  );

  return (
    <aside
      ref={panelRef}
      className={`panel${onClose ? ' panel--sheet' : ''}`}
      style={activeHeightLock === null ? undefined : { minHeight: activeHeightLock }}
      aria-label="播放列表与最近播放"
    >
      <div className="glass-frost" aria-hidden="true">
        <img src={panelCover} alt="" />
      </div>
      <div className="panel__head">
        <div
          className="panel__tabs"
          role="tablist"
          aria-label="面板内容"
          onKeyDown={(event) => {
            // WAI-ARIA tabs：← → 在标签间移动焦点并跟随切换
            if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') {
              return;
            }
            event.preventDefault();
            event.stopPropagation();
            const next = event.key === 'ArrowRight' ? 'recent' : 'playlist';
            setTab(next);
            // roving tabindex：焦点搬到新页签按钮，不能留在已经 tabIndex=-1 的旧按钮上（同 RadioTabs）
            event.currentTarget
              .querySelector<HTMLButtonElement>(`[aria-controls="${next === 'recent' ? 'paneRecent' : 'panePlaylist'}"]`)
              ?.focus();
          }}
        >
          <button className="panel__tab" role="tab" type="button" tabIndex={tab === 'playlist' ? 0 : -1} aria-selected={tab === 'playlist'} aria-controls="panePlaylist" onClick={() => setTab('playlist')}>
            播放列表<span className="panel__tab-count">{tracks.length}</span>
          </button>
          <button className="panel__tab" role="tab" type="button" tabIndex={tab === 'recent' ? 0 : -1} aria-selected={tab === 'recent'} aria-controls="paneRecent" onClick={() => setTab('recent')}>
            最近<span className="panel__tab-count">{recent.length}</span>
          </button>
        </div>
        <div className="panel__head-actions">
          <button
            className={`panel__refresh${refreshing ? ' is-busy' : ''}`}
            type="button"
            aria-label="重新获取全部歌曲的封面与歌词"
            title="重新获取封面与歌词"
            aria-busy={refreshing}
            disabled={refreshing || tracks.length === 0}
            onClick={() => { void refreshMedia(); }}
          >
            <RefreshIcon />
          </button>
          {onCollapse && (
            <button className="panel__collapse" type="button" aria-label="隐藏播放列表" title="隐藏播放列表" onClick={onCollapse}>
              <PanelLeftIcon />
            </button>
          )}
          {onClose && (
            <button className="panel__close" type="button" aria-label="收起播放列表" title="收起" onClick={onClose}>
              <CloseIcon />
            </button>
          )}
        </div>
      </div>

      <div className="panel__search" role="search" aria-label="搜索歌曲">
        <span className="panel__search-icon" aria-hidden="true"><SearchIcon /></span>
        <input
          ref={searchRef}
          className="panel__search-input"
          type="search"
          value={query}
          placeholder="搜索歌名、歌手..."
          aria-label="搜索歌名、歌手"
          enterKeyHint="search"
          onChange={(event) => onSearchInput(event.target.value)}
          onKeyDown={(event) => {
            if (event.key === 'Escape' && query) {
              event.preventDefault();
              event.stopPropagation();
              clearSearch();
            }
          }}
        />
        {query && (
          <button className="panel__search-clear" type="button" aria-label="清空搜索" title="清空搜索" onClick={clearSearch}>
            <ClearIcon />
          </button>
        )}
      </div>

      <div className="panel__count-row">
        <p className="panel__count" role="status" aria-live="polite">
          {keyword
            ? `找到 ${visibleTracks.length} 首 · 共 ${tracks.length} 首`
            : `${tracks.length} 首 · 总时长 ${formatTime(totalDuration)}`}
        </p>
        {tab === 'playlist' && (
          <button
            className="panel__locate"
            type="button"
            disabled={!current}
            aria-label="定位到当前播放歌曲"
            title="定位到当前播放歌曲"
            onClick={locateCurrentTrack}
          >
            <LocateCurrentIcon />
            定位当前
          </button>
        )}
      </div>

      {/* 常驻提示条：自动播放被拦、全列表失败这类事不该用会消失的 toast。位置与 vanilla 一致 */}
      {notice && (
        <div className="panel__notice" role="alert">
          <span className="panel__notice-text">{notice.message}</span>
          {notice.actionLabel && (
            <button className="panel__notice-action" type="button" onClick={resumeAutoplay}>
              {notice.actionLabel}
            </button>
          )}
          <button className="panel__notice-close" type="button" aria-label="关闭提示" onClick={hideNotice}>✕</button>
        </div>
      )}

      <div className="panel__body">
        <div className="panel__pane" id="panePlaylist" role="tabpanel" hidden={tab !== 'playlist'}>
          <ul ref={playlistScroll.ref} className={`panel__list${playlistScroll.scrolling ? ' is-scrolling' : ''}`}>
            {visibleTracks.map(({ track, index }) => {
              const isActive = index === currentIndex;
              return (
                <li key={track.id} className={`track${isActive ? ' is-active' : ''}`}>
                  <button
                    className="track__main"
                    type="button"
                    data-action="play"
                    aria-label={`播放《${track.title}》`}
                    aria-current={isActive ? 'true' : undefined}
                    onClick={() => { playAt(index, { autoplay: true }); onNavigate?.(); }}
                  >
                    <img className="track__cover" src={coverForDisplay(track, COVER_SIZES.card)} alt="" width={44} height={44} loading="lazy" />
                    <span className="track__info">
                      <span className="track__title">{track.title}</span>
                      <span className="track__sub">{[track.artist, track.album].filter(Boolean).join(' · ')}</span>
                    </span>
                    <span className="track__tail">
                      {isActive && (
                        <span className={`track__bars${playing ? ' is-playing' : ''}`} aria-hidden="true">
                          {/* 3 根，与 vanilla 同数；动画挂在 .is-playing 上，少了这个类就是静止的 */}
                          <i />
                          <i />
                          <i />
                        </span>
                      )}
                      <span className="track__duration">{formatTime(track.duration)}</span>
                      {failedIds.includes(track.id) && (
                        <span className="track__badge" title="该曲目加载失败">损坏</span>
                      )}
                    </span>
                  </button>
                  <button
                    className="track__remove"
                    type="button"
                    data-action="remove"
                    aria-label={`从播放列表移除《${track.title}》`}
                    title="从播放列表中移除"
                    onClick={() => { removeTrack(track.id); show(`已移除《${track.title}》`, 'info'); }}
                  >
                    ✕
                  </button>
                </li>
              );
            })}
          </ul>
          {tracks.length === 0 && (
            <div className="panel__empty">
              <p className="panel__empty-title">播放列表是空的</p>
              <p className="panel__empty-text">点击「添加音乐」，或把音频文件拖到页面上</p>
            </div>
          )}
          {keyword && tracks.length > 0 && visibleTracks.length === 0 && (
            <div className="panel__empty">
              <p className="panel__empty-title">没有找到《{query.trim()}》</p>
              <p className="panel__empty-text">换个歌名或歌手试试</p>
            </div>
          )}
        </div>

        <div className="panel__pane" id="paneRecent" role="tabpanel" hidden={tab !== 'recent'}>
          <div className="recent__bar">
            <span className="recent__hint">按播放时间排序，最多保留 50 首</span>
            <button className="recent__clear" type="button" disabled={recent.length === 0} onClick={() => { clearRecentStore(); syncRecent(); }}>清空历史</button>
          </div>
          <ul ref={recentScroll.ref} className={`recent${recentScroll.scrolling ? ' is-scrolling' : ''}`} aria-label="最近播放">
            {visibleRecent.map((entry) => {
              const stillIn = tracks.some((track) => track.id === entry.id);
              return (
                <li key={entry.id} className="recent__row">
                  <button className={`recent__item${stillIn ? '' : ' is-missing'}`} type="button" aria-label={stillIn ? `播放 ${entry.title}` : `${entry.title}（已不在播放列表中）`} onClick={() => {
                    const at = tracks.findIndex((track) => track.id === entry.id);
                    if (at >= 0) {
                      playAt(at, { autoplay: true });
                      onNavigate?.();
                    } else {
                      show('这首歌已经不在播放列表里了', 'info');
                    }
                  }}>
                    <img className="recent__cover" src={coverForDisplay(entry, COVER_SIZES.card)} alt="" loading="lazy" />
                    <span className="recent__info">
                      <span className="recent__title">{entry.title}</span>
                      <span className="recent__meta">{formatRelativeTime(entry.at)}</span>
                    </span>
                    <span className="recent__time">{formatTime(entry.duration ?? Number.NaN)}</span>
                  </button>
                  <button
                    className="recent__remove"
                    type="button"
                    aria-label={`从最近播放中移除《${entry.title}》`}
                    title="从最近播放中移除"
                    onClick={() => { removeRecent(entry.id); show(`已从最近播放移除《${entry.title}》`, 'info'); }}
                  >
                    ✕
                  </button>
                </li>
              );
            })}
          </ul>
          {recent.length === 0 && (
            <div className="panel__empty">
              <p className="panel__empty-title">还没有播放记录</p>
              <p className="panel__empty-text">播放过的歌会自动出现在这里</p>
            </div>
          )}
          {keyword && recent.length > 0 && visibleRecent.length === 0 && (
            <div className="panel__empty">
              <p className="panel__empty-title">没有找到《{query.trim()}》</p>
              <p className="panel__empty-text">换个歌名或歌手试试</p>
            </div>
          )}
        </div>
      </div>
    </aside>
  );
}

// ---------------------------------------------------------------------------
// 移动端播放列表弹层（桌面不出场：右栏常驻）
// ---------------------------------------------------------------------------

/** 关闭时的滑落时长，略短于入场（退出不能拖沓）。与 CSS 的 sheet 动画时长一致。 */
const SHEET_EXIT_MS = 220;

function PlaylistSheet({ open, onClose, children }: {
  open: boolean;
  onClose: () => void;
  children: React.ReactNode;
}) {
  /** 保留到退场动画结束再卸载，否则面板会瞬间消失 */
  const [mounted, setMounted] = useState(open);
  const [phase, setPhase] = useState<'in' | 'out'>('in');
  const cardRef = useRef<HTMLDivElement>(null);
  const returnFocus = useRef<HTMLElement | null>(null);

  useEffect(() => {
    if (open) {
      returnFocus.current = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      setMounted(true);
      setPhase('in');
      document.body.classList.add('is-sheet-open');
      return () => document.body.classList.remove('is-sheet-open');
    }
    setPhase('out');
    const timer = window.setTimeout(() => setMounted(false), SHEET_EXIT_MS);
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

  // 卡片挂载之后才聚焦：依赖 mounted 而不是在开层那次 effect 里抢先跑
  useEffect(() => {
    if (open && mounted) {
      cardRef.current?.focus({ preventScroll: true });
    }
  }, [open, mounted]);

  if (!mounted) {
    return null;
  }

  /** 简易焦点环：Tab / Shift+Tab 在弹层内循环，不跑到背后的播放器上 */
  const trapFocus = (event: React.KeyboardEvent<HTMLDivElement>) => {
    if (event.key !== 'Tab' || !cardRef.current) {
      return;
    }
    const items = Array.from(
      cardRef.current.querySelectorAll<HTMLElement>('button:not([disabled]), [href], input:not([disabled]), [tabindex]:not([tabindex="-1"])'),
    ).filter((element) => element.offsetParent !== null);
    if (items.length === 0) {
      return;
    }
    const first = items[0];
    const last = items[items.length - 1];
    if (event.shiftKey && (document.activeElement === first || !cardRef.current.contains(document.activeElement))) {
      event.preventDefault();
      last.focus();
    } else if (!event.shiftKey && (document.activeElement === last || !cardRef.current.contains(document.activeElement))) {
      event.preventDefault();
      first.focus();
    }
  };

  return (
    <div className={`sheet sheet--${phase}`}>
      <div className="sheet__scrim" onClick={onClose} />
      <div
        ref={cardRef}
        id="playlistSheet"
        className="sheet__card"
        role="dialog"
        aria-modal="true"
        aria-label="播放列表"
        tabIndex={-1}
        onKeyDown={trapFocus}
      >
        {children}
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// 控制区
// ---------------------------------------------------------------------------

/**
 * 两颗「设置类」小按钮：「T」（歌词高亮色）、水滴（卡面毛玻璃）。
 *
 * 两种模式都排在进度条上方：简约模式直接占该行，沉浸模式单独放在频谱条上方。
 * 面板统一向上弹（下面是音谱条与进度条）。
 *
 * 睡眠定时器原先也在这排第三颗，2026-11-29 起收进了顶栏「更多」菜单
 * （`LibraryMenu` 的 `showSleepTimer`）—— 这排只留与「当前视图」直接相关的两颗。
 */
function ToolButtons() {
  return (
    <div className="lyric-tools">
      <LyricColorButton />
      <GlassControl />
    </div>
  );
}

/**
 * 窄屏（<900）沉浸模式的点击热区判据：除了下面这些控件，点哪儿都算「切回简约模式」。
 * 两处共用 —— 歌词页本体（[LyricsPage.onBlankClick]）与控制条上的工具行
 * （[Transport] 的 `transport__lyric-row`，那一行在歌词页子树之外）。
 */
const IMMERSIVE_TAP_EXCLUDE =
  'button, a, input, textarea, select, [role="button"], .lyrics__text, .lyrics-page__status, .wave-style, .lyric-tools';

/**
 * 窄屏点卡片任意处 → 切回简约模式（封面页）。
 *
 * 有意不接管：按钮 / 表单控件（各有自己的交互）、歌词文字（点它是定位到那句）、
 * 三颗工具按钮与波形下拉（连同它们弹出的面板，里面有滑杆和输入框）。
 * 频谱条不在此列 —— 它在 `transport__wave` 那一行，纯装饰。
 */
function closeImmersiveOnTap(event: React.MouseEvent<HTMLElement>) {
  if (window.getSelection()?.toString()) {
    return;
  }
  const target = event.target as Element;
  if (target.closest(IMMERSIVE_TAP_EXCLUDE)) {
    return;
  }
  // 交给 App 层的 close()，它顺手把焦点还给曲目区
  window.dispatchEvent(new CustomEvent('app:close-lyrics-page'));
}

/**
 * 窄屏点简约页（封面页）的空白处 → 进入沉浸模式（歌词页）。
 *
 * 与 [closeImmersiveOnTap] 共用同一张排除表：文字、按钮、滑杆、下拉各有自己的
 * 交互，其余留白都算。曲目区本体由 [Stage] 的整块 `onStageClick` 接管；
 * 这里补的是控制条上方那排工具右边的空白（那一行在曲目区子树之外）。
 */
function openImmersiveOnTap(event: React.MouseEvent<HTMLElement>) {
  if (window.getSelection()?.toString()) {
    return;
  }
  const target = event.target as Element;
  if (target.closest(IMMERSIVE_TAP_EXCLUDE)) {
    return;
  }
  window.dispatchEvent(new CustomEvent('app:open-lyrics-page'));
}

function Transport({ onOpenQueue, queueOpen, immersive, landscape = false }: {
  /** 打开播放列表弹层（只在移动端渲染入口） */
  onOpenQueue: () => void;
  queueOpen: boolean;
  immersive: boolean;
  /** 小尺寸横屏：控制条收进左侧歌词列，不再接管「点空白进/退沉浸」的手势 */
  landscape?: boolean;
}) {
  const { current, playing, loading, duration, volume, muted, mode, modeLabel, togglePlay, playNext, playPrev, seek, setVolume, toggleMute, cycleMode } = usePlayer();
  const { importFiles } = useLibrary();
  const time = usePlaybackTime();
  const buffered = useBufferedEnd();
  // 歌词页的波形下拉与两颗工具按钮同排（两档宽度一致）；`compact` 只决定
  // 这一行多余的空白要不要接管成「点一下退回简约模式」。
  const compact = useCompactLayout();
  /**
   * 拖拽中：本地暂存目标位置，**不 seek**，也不让 timeupdate 把滑块拽回去。
   * 松手（pointerup）才真正跳转，blur / pointercancel 兜底复位 —— 与 vanilla 的 isSeeking 同一套语义。
   * 少了它，拖动过程中每移一格都在 seek，播放时钟会跟手指打架。
   * draggingRef 用 ref 而非 state：事件回调里要拿到「此刻是否在拖」的实时值。
   */
  const [scrub, setScrub] = useState<number | null>(null);
  const draggingRef = useRef(false);
  const shownTime = scrub ?? time;
  /**
   * 总时长：优先播放器报的 duration，其次曲目元数据。
   * 两处都可能是 NaN（刚切歌、或时长还没探到），而 NaN 灌进 <input max> 会让 React 报
   * 「Received NaN for the max attribute」，所以必须显式收敛成 0。
   */
  const metaDuration = current && Number.isFinite(current.duration) ? current.duration : 0;
  const total = Number.isFinite(duration) && duration > 0 ? duration : metaDuration;
  const percent = total > 0 ? Math.min(100, (shownTime / total) * 100) : 0;
  const bufferedPercent = total > 0 ? Math.min(100, (buffered / total) * 100) : 0;
  const fileRef = useRef<HTMLInputElement>(null);

  const volumePercent = muted ? 0 : Math.round(volume * 100);
  const level = muted || volume === 0 ? 'mute' : volume < 0.5 ? 'low' : 'high';

  return (
    <section className="transport" aria-label="播放控制">
      {/* 沉浸模式的工具行紧贴频谱条上方：左端 T / 水滴，右端波形样式下拉，
          两档宽度都排在同一行（下拉原先浮在页头右上角，2026-11-30 起归位）。 */}
      {immersive && (
        <div className="transport__lyric-row" onClick={compact && !landscape ? closeImmersiveOnTap : undefined}>
          <ToolButtons />
          <WaveStylePicker />
        </div>
      )}
      <div
        className="transport__wave"
        // 简约模式（窄屏）：三颗按钮右边的空白也是「点一下进沉浸模式」的热区，
        // 与曲目区整块 onStageClick 连成一片；沉浸模式里这一行是频谱条，不接管。
        // 小尺寸横屏只有一个视图，空白不接管，避免误触切模式。
        onClick={!immersive && compact && !landscape ? openImmersiveOnTap : undefined}
      >
        {!immersive && <ToolButtons />}
        {immersive && <WaveStrip />}
      </div>
      <div className="progress">
        <span className="progress__time">{formatTime(shownTime)}</span>
        <div className="progress__slider">
          <span className="progress__rail" aria-hidden="true" />
          <span className="progress__buffer" aria-hidden="true" style={{ width: `${bufferedPercent}%` }} />
          <span className="progress__fill" aria-hidden="true" style={{ width: `${percent}%` }} />
          <input
            className="progress__input"
            type="range"
            min={0}
            max={Math.max(total, 0.1)}
            step={0.1}
            value={Math.min(shownTime, total || 0)}
            aria-label="播放进度"
            aria-valuetext={`${formatTime(shownTime)} / ${formatTime(total)}`}
            disabled={!current}
            onPointerDown={(event) => {
              draggingRef.current = true;
              // 抓住指针：松手时指针即使已移出滑块，pointerup 也会回到这里提交
              event.currentTarget.setPointerCapture(event.pointerId);
              setScrub(time);
            }}
            onInput={(event) => {
              if (draggingRef.current) setScrub(Number(event.currentTarget.value));
            }}
            onChange={(event) => {
              // React 对 range 的 onChange 等价于原生 input，拖动每一格都会触发：
              // 拖动中只暂存、不 seek（由 pointerup 提交）；键盘方向键没有 pointer 事件，这里直接跳转。
              if (draggingRef.current) return;
              seek(Number(event.currentTarget.value));
              setScrub(null);
            }}
            onPointerUp={(event) => {
              if (!draggingRef.current) return;
              draggingRef.current = false;
              seek(Number(event.currentTarget.value));
              setScrub(null);
            }}
            onPointerCancel={() => {
              draggingRef.current = false;
              setScrub(null);
            }}
            onBlur={() => {
              draggingRef.current = false;
              setScrub(null);
            }}
          />
        </div>
        <span className="progress__time">{formatTime(total)}</span>
      </div>

      <div className="controls">
        <button className="btn btn--icon" type="button" aria-label={`播放模式：${modeLabel}`} title={modeLabel} onClick={cycleMode}>
          <ModeIcon name={mode === 'one' ? 'one' : mode === 'shuffle' ? 'shuffle' : 'list'} />
        </button>
        <button className="btn btn--icon" type="button" aria-label="上一首" title="上一首" onClick={playPrev}><PrevIcon /></button>
        <button className={`btn btn--play${loading ? ' is-loading' : ''}`} type="button" aria-label={playing ? '暂停' : '播放'} title={playing ? '暂停' : '播放'} onClick={togglePlay}>
          {playing ? <PauseIcon /> : <PlayIcon />}
          <span className="btn__spinner" aria-hidden="true" />
        </button>
        <button className="btn btn--icon" type="button" aria-label="下一首" title="下一首" onClick={() => playNext()}><NextIcon /></button>

        <div className="volume">
          <button className="btn btn--icon" type="button" aria-label={muted ? '取消静音' : '静音'} title={muted ? '取消静音' : '静音'} onClick={toggleMute}>
            <VolumeIcon level={level} />
          </button>
          <input
            className="volume__input"
            type="range"
            min={0}
            max={100}
            step={1}
            value={volumePercent}
            aria-label="音量"
            aria-valuetext={`${volumePercent}%`}
            style={{ ['--volume-percent' as string]: `${volumePercent}%` }}
            onChange={(event) => setVolume(Number(event.target.value) / 100)}
          />
        </div>

        {/* 列表入口：手机常驻；桌面右栏常驻列表，只有歌词页（右栏让位）才出现，排在音量右侧 */}
        <button
          className="btn btn--icon controls__queue"
          type="button"
          aria-label="播放列表"
          title="播放列表"
          aria-haspopup="dialog"
          aria-expanded={queueOpen}
          onClick={(event) => {
            // 触摸设备点按按钮不会自动聚焦，先钉住焦点，关闭弹层时才能还回来
            event.currentTarget.focus({ preventScroll: true });
            onOpenQueue();
          }}
        >
          <QueueIcon />
        </button>
      </div>

      <input ref={fileRef} type="file" accept="audio/*,.lrc" multiple hidden onChange={(event) => {
        if (event.target.files?.length) void importFiles(event.target.files);
        event.target.value = '';
      }} />
    </section>
  );
}

// ---------------------------------------------------------------------------
// 完整歌词页 / 放大层 / 拖放 / 轻提示
// ---------------------------------------------------------------------------

function LyricsPage({ onOpenLightbox }: { onOpenLightbox: (trigger?: HTMLElement | null) => void }) {
  const { current, playing } = usePlayer();
  const { status, state, showRetry, retry, transNote } = useLyrics();
  const cover = useCover(current);
  const swipe = useTrackSwipe();
  /**
   * 右栏封面：只是展示，点击打开灯箱（放大），不再兼「翻面成唱片」。
   * 整页的空白点击让给「切回简约模式」，见下面的 onBlankClick。
   */
  /** 窄屏（<900）：页头那条带也算空白；桌面把页头排除，避免鼠标误触 */
  const compact = useCompactLayout();

  /**
   * 点卡片上的非控件区域 → 一律切回简约模式（封面页），桌面与小屏同一套。
   *
   * 窄屏为什么要整片热区：手机上没有 Esc / L，页头也不放「返回」（与原版一致），
   * 2026-12-09 起顶栏那颗「模式切换」也整颗拿掉了（位置换成了只在大屏出现的
   * 「全屏」）—— 退出就只剩这条「点空白处」热区，所以它必须够大。
   * 于是**歌名那条带 + 正文 + 控制条上的工具行**（`.lyrics-page__head`、
   * `.lyrics-page__body`、`transport__lyric-row`）整片都算，点哪儿都能切回简约模式；
   * 桌面同样点正文留白退（页头那一带除外），另外还有 Esc / L 两个快捷键。
   *
   * 有意不接管的几处（判据见 closeImmersiveOnTap）：
   *   · 歌词文字 / 译文（`.lyrics__text`）—— 点它是定位到那句；
   *   · 三颗工具按钮与波形下拉，连同它们弹出的面板；
   *   · 频谱条 —— 在 `Transport` 的 `transport__wave` 行，不在 `.lyrics-page` 子树里。
   * 按钮、输入框、封面本身各有自己的交互，也不参与。
   */
  const onBlankClick = (event: React.MouseEvent<HTMLElement>) => {
    if (!compact) {
      /**
       * 桌面：顶部那条带（歌名 / 工具按钮 / 波形下拉）整片都不算空白 —— 那是最容易误触的一带。
       * 用坐标判断而不是只靠 `.lyrics-page__head`：
       * 头部行是 flex 布局且左右有页面内边距，点在这条带上但落在头部行的
       * 左右 padding 里时，target 是 section 本身而非 head，只按 closest 会漏。
       */
      const head = event.currentTarget.querySelector<HTMLElement>('.lyrics-page__head');
      if (head !== null && event.clientY <= head.getBoundingClientRect().bottom) {
        return;
      }
    }
    closeImmersiveOnTap(event);
  };

  return (
    <section
      className="lyrics-page"
      aria-label="完整歌词"
      onClick={onBlankClick}
      {...swipe}
    >
      <header className="lyrics-page__head">
        <div className="lyrics-page__meta">
          {/* 歌名与「双语」并排：按钮小一号，跟在标题后面 */}
          <div className="lyrics-page__title-row">
            {/* 窄屏右上角浮着「助眠 / 电台 / 更多」三颗图标，页头的右内边距按这排的
                实际宽度算（app.css 小屏媒体块），歌名占剩下的宽度并省略；
                `title` 兜一份完整曲名，桌面被截断时悬停能看全。 */}
            <p className="lyrics-page__title" title={current?.title ?? '—'}>{current?.title ?? '—'}</p>
            <BilingualToggle />
          </div>
          <p className="lyrics-page__artist">{[current?.artist, current?.album].filter(Boolean).join(' · ') || '未知歌手'}</p>
        </div>
      </header>
      {/* 左歌词、右封面；封面在这页只是展示用，不参与旋转（没有 is-spinning） */}
      <div className="lyrics-page__body">
        {state === 'loading' || state === 'missing' || state === 'error' ? (
          <div className="lyrics-page__empty" role="status" aria-live="polite">
            <p className="lyrics-page__empty-title">{status || '正在加载歌词…'}</p>
            {showRetry && (
              <button className="lyrics-page__retry" type="button" onClick={retry}>
                重试
              </button>
            )}
          </div>
        ) : (
          <LyricsView variant="full" />
        )}
        <aside className={`lyrics-page__art${playing ? ' is-playing' : ''}`}>
          <button
            className="lyrics-page__art-btn"
            type="button"
            aria-label="放大封面图片"
            title="点击放大封面"
            onClick={(event) => onOpenLightbox(event.currentTarget)}
          >
            <img
              className="lyrics-page__cover"
              src={cover}
              alt=""
              width={600}
              height={600}
              decoding="async"
              onError={(event) => {
                const img = event.currentTarget;
                if (img.dataset.fallbackApplied === '1') return;
                img.dataset.fallbackApplied = '1';
                img.src = DEFAULT_COVER;
              }}
            />
          </button>
          {/* 封面下的两行小字：歌手 · 专辑，再一行歌词来源（预览 .cover-card） */}
          <p className="lyrics-page__caption">
            {[current?.artist, current?.album].filter(Boolean).join(' · ') || '未知歌手'}
          </p>
          {/* 律动频谱已搬到进度条上方（Transport 的 transport__wave 行）；
              这里只留歌词来源：桌面放在封面下方，窄屏该栏隐藏也就不再显示 */}
          {state === 'ready' && (transNote || status) && (
            <p className="lyrics-page__status lyrics-page__status--art" role="status" aria-live="polite">{transNote || status}</p>
          )}
        </aside>
      </div>
    </section>
  );
}

/**
 * 小尺寸横屏（手机横过来）的唯一视图：左歌词、右唱片。
 *
 * 为什么不是把 Stage / LyricsPage 压扁：
 *   · 横屏只有 390–640px 高，桌面那套「封面 46vh + 信息 + 歌词 + 控制条」
 *     纵向叠不下，会被顶出视口、进度条压到歌词上；
 *   · 沉浸页那套「左歌词、右封面」本来就是对的方向，但它的控制条在整页
 *     最底下，封面被挤成一张小方图，且顶栏还留着「简约 / 沉浸」切换。
 *
 * 这里把两页拼成一张卡：左列从歌名到控制条一列到底，右列是与 Stage 同款的
 * 唱片（皮肤决定盘面 / 唱臂 / 标签比例），盘径仍按视口高度收一档（0.66）
 * 并在列内上下居中，上下留白相等。小横屏没有第二个视图可切，所以
 * Transport 只拿工具行 + 进度 + 控制，不挂「点空白进/退沉浸」的手势。
 */
function LandscapePlayer({ onOpenLightbox, onOpenQueue, queueOpen, onOpenSleep, onOpenRadio }: {
  onOpenLightbox: (trigger?: HTMLElement | null) => void;
  onOpenQueue: () => void;
  queueOpen: boolean;
  onOpenSleep: () => void;
  onOpenRadio: () => void;
}) {
  const { current, playing } = usePlayer();
  const { status, state, showRetry, retry } = useLyrics();
  const cover = useCover(current);
  // 横着也能左右滑切歌：歌词区纵向滚动，两个方向不打架
  const swipe = useTrackSwipe();

  return (
    <section className="landscape-player" aria-label="当前播放" {...swipe}>
      <div className="landscape-player__main">
        <header className="landscape-player__head">
          <div className="landscape-player__title-row">
            <p className="landscape-player__title" title={current?.title ?? '—'}>
              {current?.title ?? '—'}
            </p>
            <BilingualToggle />
          </div>
          <p className="landscape-player__artist">
            {[current?.artist, current?.album].filter(Boolean).join(' · ') || '未知歌手'}
          </p>
        </header>
        <div className={`landscape-player__lyrics${playing ? ' is-playing' : ''}`}>
          {state === 'loading' || state === 'missing' || state === 'error' ? (
            <div className="landscape-player__empty" role="status" aria-live="polite">
              <p className="landscape-player__empty-title">{status || '正在加载歌词…'}</p>
              {showRetry && (
                <button className="lyrics-page__retry" type="button" onClick={retry}>
                  重试
                </button>
              )}
            </div>
          ) : (
            <LyricsView variant="full" />
          )}
        </div>
        <MiniSleep onOpen={onOpenSleep} />
        <MiniRadio onOpen={onOpenRadio} />
        <Transport onOpenQueue={onOpenQueue} queueOpen={queueOpen} immersive={false} landscape />
      </div>
      <aside className="landscape-player__art">
        {/* 换曲目时整块重挂：唱片的 CSS 动画从 0° 重新转起（和 Stage 里
            拨 currentTime 的语义一致，横屏没有 ref 也能拿到同样的效果）。 */}
        <button
          key={current?.id ?? 'idle'}
          className={`landscape-player__art-btn stage__cover-wrap${playing ? ' is-playing' : ''}`}
          type="button"
          aria-label="放大封面图片"
          title="点击放大封面"
          onClick={(event) => onOpenLightbox(event.currentTarget)}
        >
          {/* 与 Stage 同一套唱片：黑胶盘面 + 唱臂 + 中央标签封面。
              皮肤（经典 / 桑墨）的盘面纹理、唱臂、标签比例都由
              `.stage__cover-wrap` / `.stage__vinyl` / `.stage__cover` 的规则自动接管。 */}
          <VinylPlatter spinning={playing} />
          <img
            className={`stage__cover${playing ? ' is-spinning' : ''}`}
            src={cover}
            alt=""
            width={600}
            height={600}
            decoding="async"
            onError={(event) => {
              const img = event.currentTarget;
              if (img.dataset.fallbackApplied === '1') return;
              img.dataset.fallbackApplied = '1';
              img.src = DEFAULT_COVER;
            }}
          />
        </button>
      </aside>
    </section>
  );
}

/** 放大层里缩放的上限（再大就是马赛克了）。 */
const LIGHTBOX_MAX_SCALE = 4;

/** 滚轮一格缩放多少（指数缩放，手感均匀）。 */
const LIGHTBOX_ZOOM_RATE = 0.0016;

/** 双击图片一次放大多少倍。 */
const LIGHTBOX_DOUBLE_SCALE = 2;

function Lightbox({ open, onClose }: { open: boolean; onClose: () => void }) {
  const { current } = usePlayer();
  const cover = useCover(current);
  const closeRef = useRef<HTMLButtonElement>(null);
  const stageRef = useRef<HTMLDivElement>(null);
  const imgRef = useRef<HTMLImageElement>(null);
  const [scale, setScale] = useState(1);
  const [offset, setOffset] = useState({ x: 0, y: 0 });
  /**
   * 视图状态以 ref 为准，state 只用于渲染。
   * 滚轮事件可能在同一帧内连发（触控板惯性就是），若每次都从 state 读 scale，
   * 后面的几次都会基于旧值计算，八次缩放只生效一次 —— 手感和数值都不对。
   */
  const scaleRef = useRef(1);
  const offsetRef = useRef({ x: 0, y: 0 });
  const applyView = useCallback((nextScale: number, nextOffset: { x: number; y: number }) => {
    scaleRef.current = nextScale;
    offsetRef.current = nextOffset;
    setScale(nextScale);
    setOffset(nextOffset);
  }, []);
  const dragging = useRef<{ pointerId: number; startX: number; startY: number; baseX: number; baseY: number } | null>(null);
  /** 当前按在图片上的指针：双指缩放要同时跟踪两根手指 */
  const pointers = useRef<Map<number, { x: number; y: number }>>(new Map());
  /**
   * 双指缩放的基准：起始指距、起始缩放、未位移的图片中心，
   * 以及起始两指中点在图片坐标系里的位置（保证缩放时指间内容不漂移）。
   */
  const pinch = useRef<{
    distance: number;
    scale: number;
    center: { x: number; y: number };
    local: { x: number; y: number };
  } | null>(null);
  const [isDragging, setIsDragging] = useState(false);

  const beginPinch = useCallback(() => {
    const img = imgRef.current;
    const fingers = [...pointers.current.values()];
    if (!img || fingers.length < 2) {
      pinch.current = null;
      return;
    }
    const [a, b] = fingers;
    const rect = img.getBoundingClientRect();
    const viewX = rect.left + rect.width / 2;
    const viewY = rect.top + rect.height / 2;
    const currentScale = scaleRef.current;
    const currentOffset = offsetRef.current;
    const mid = { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
    pinch.current = {
      distance: Math.hypot(a.x - b.x, a.y - b.y) || 1,
      scale: currentScale,
      // getBoundingClientRect 的中心含位移，减掉 offset 才是图片自身的中心
      center: { x: viewX - currentOffset.x, y: viewY - currentOffset.y },
      local: { x: (mid.x - viewX) / currentScale, y: (mid.y - viewY) / currentScale },
    };
    dragging.current = null;
    setIsDragging(false);
  }, []);

  useEffect(() => {
    if (open) {
      closeRef.current?.focus();
    }
  }, [open]);

  // 每次打开 / 换图都回到 1×居中，不把上一首的缩放状态带过去
  useEffect(() => {
    applyView(1, { x: 0, y: 0 });
    pointers.current.clear();
    pinch.current = null;
    dragging.current = null;
    setIsDragging(false);
  }, [applyView, open, cover]);

  /**
   * 把位移限制在「图片边缘不跑到视口里」的范围内。
   * 图片是居中 + 以自身中心缩放，所以单边最大位移 = 尺寸 × (scale - 1) / 2。
   */
  const clampOffset = useCallback((next: { x: number; y: number }, nextScale: number) => {
    const img = imgRef.current;
    if (!img) {
      return next;
    }
    const maxX = (img.offsetWidth * (nextScale - 1)) / 2;
    const maxY = (img.offsetHeight * (nextScale - 1)) / 2;
    return {
      x: Math.min(maxX, Math.max(-maxX, next.x)),
      y: Math.min(maxY, Math.max(-maxY, next.y)),
    };
  }, []);

  /**
   * 以视口坐标 (clientX, clientY) 为锚点缩放到 nextScale：
   * 锚点底下那片像素保持不动（滚轮和双击共用这一套换算）。
   */
  const zoomAt = useCallback((nextScale: number, clientX: number, clientY: number) => {
    const img = imgRef.current;
    if (!img) {
      return;
    }
    const current = scaleRef.current;
    if (nextScale === current) {
      return;
    }
    const currentOffset = offsetRef.current;
    const rect = img.getBoundingClientRect();
    // 锚点相对图片中心的坐标
    const cx = clientX - (rect.left + rect.width / 2);
    const cy = clientY - (rect.top + rect.height / 2);
    // 换算到缩放前的图片本地坐标，缩放后让同一点落回锚点下
    const localX = (cx - currentOffset.x) / current;
    const localY = (cy - currentOffset.y) / current;
    applyView(nextScale, clampOffset(
      { x: cx - localX * nextScale, y: cy - localY * nextScale },
      nextScale,
    ));
  }, [applyView, clampOffset]);

  /**
   * 滚轮缩放，以光标位置为锚点：光标底下那片像素保持不动。
   *
   * 必须用原生非 passive 监听：React 的 onWheel 绑在根节点上且是 passive 的，
   * 里面 preventDefault 不生效（浏览器会警告并继续滚页面）。
   */
  useEffect(() => {
    const stage = stageRef.current;
    if (!open || !stage) {
      return;
    }
    const onWheel = (event: WheelEvent) => {
      event.preventDefault();
      const nextScale = Math.min(
        LIGHTBOX_MAX_SCALE,
        Math.max(1, scaleRef.current * Math.exp(-event.deltaY * LIGHTBOX_ZOOM_RATE)),
      );
      zoomAt(nextScale, event.clientX, event.clientY);
    };
    stage.addEventListener('wheel', onWheel, { passive: false });
    return () => stage.removeEventListener('wheel', onWheel);
  }, [open, zoomAt]);

  const onPointerDown = (event: React.PointerEvent<HTMLImageElement>) => {
    try {
      // 指针捕获让手指/鼠标移出图片后仍能继续拖；个别环境会抛 NotFoundError，不该影响拖拽
      event.currentTarget.setPointerCapture(event.pointerId);
    } catch {
      // 忽略：没有捕获时，指针离开图片会中断拖拽，属于可接受的降级
    }
    pointers.current.set(event.pointerId, { x: event.clientX, y: event.clientY });

    if (pointers.current.size >= 2) {
      // 第二根手指落下：从单指拖拽切到双指缩放
      beginPinch();
      return;
    }
    // 1× 时没有可拖的内容，交给外层「点空白关闭」的逻辑
    if (scaleRef.current <= 1) {
      return;
    }
    dragging.current = {
      pointerId: event.pointerId,
      startX: event.clientX,
      startY: event.clientY,
      baseX: offsetRef.current.x,
      baseY: offsetRef.current.y,
    };
    setIsDragging(true);
  };

  const onPointerMove = (event: React.PointerEvent<HTMLImageElement>) => {
    if (!pointers.current.has(event.pointerId)) {
      return;
    }
    pointers.current.set(event.pointerId, { x: event.clientX, y: event.clientY });

    const pinchState = pinch.current;
    if (pinchState && pointers.current.size >= 2) {
      const [a, b] = [...pointers.current.values()];
      const distance = Math.hypot(a.x - b.x, a.y - b.y) || 1;
      const mid = { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
      const nextScale = Math.min(
        LIGHTBOX_MAX_SCALE,
        Math.max(1, pinchState.scale * (distance / pinchState.distance)),
      );
      // 两指中点对应的图片内容保持不动：中点的移动同时当作平移
      applyView(nextScale, clampOffset({
        x: mid.x - pinchState.center.x - pinchState.local.x * nextScale,
        y: mid.y - pinchState.center.y - pinchState.local.y * nextScale,
      }, nextScale));
      return;
    }

    const state = dragging.current;
    if (!state || state.pointerId !== event.pointerId) {
      return;
    }
    applyView(scaleRef.current, clampOffset({
      x: state.baseX + (event.clientX - state.startX),
      y: state.baseY + (event.clientY - state.startY),
    }, scaleRef.current));
  };

  const onPointerEnd = (event: React.PointerEvent<HTMLImageElement>) => {
    pointers.current.delete(event.pointerId);
    try {
      event.currentTarget.releasePointerCapture(event.pointerId);
    } catch {
      // 没捕获成功过，忽略
    }

    if (pointers.current.size >= 2) {
      // 三指变两指等场景：按剩下的两指重新定基准
      beginPinch();
      return;
    }
    pinch.current = null;

    if (pointers.current.size === 1 && scaleRef.current > 1) {
      // 双指松开一根：剩下那根继续平移，不跳回
      const [pointerId, point] = [...pointers.current.entries()][0];
      dragging.current = {
        pointerId,
        startX: point.x,
        startY: point.y,
        baseX: offsetRef.current.x,
        baseY: offsetRef.current.y,
      };
      setIsDragging(true);
      return;
    }

    if (dragging.current?.pointerId === event.pointerId) {
      dragging.current = null;
    }
    setIsDragging(false);
  };

  if (!open || !current) {
    return null;
  }
  return (
    <div
      ref={stageRef}
      className="lightbox"
      role="dialog"
      aria-modal="true"
      aria-label="封面大图"
      onClick={(event) => {
        if (event.target === event.currentTarget) onClose();
      }}
    >
      <button className="lightbox__close" ref={closeRef} type="button" aria-label="关闭大图（Esc）" title="关闭（Esc）" onClick={onClose}>
        <CloseIcon />
      </button>
      <img
        ref={imgRef}
        className={`lightbox__img${scale > 1 ? ' is-zoomed' : ''}${isDragging ? ' is-dragging' : ''}`}
        src={cover}
        alt={`${current.title} 封面大图`}
        width={600}
        height={600}
        decoding="async"
        draggable={false}
        style={{ transform: `translate(${offset.x}px, ${offset.y}px) scale(${scale})` }}
        onPointerDown={onPointerDown}
        onPointerMove={onPointerMove}
        onPointerUp={onPointerEnd}
        onPointerCancel={onPointerEnd}
        onDoubleClick={(event) => {
          event.preventDefault();
          const current = scaleRef.current;
          // 双击逐级放大：1× → 2× → 4×（上限）→ 回到 1×，不留死角
          const next = current >= LIGHTBOX_MAX_SCALE
            ? 1
            : Math.min(LIGHTBOX_MAX_SCALE, current * LIGHTBOX_DOUBLE_SCALE);
          zoomAt(next, event.clientX, event.clientY);
        }}
      />
      <p className="lightbox__caption">{[current.title, current.artist, current.album].filter(Boolean).join(' · ')}</p>
    </div>
  );
}

function Toasts() {
  const { toasts, dismiss } = useToast();
  return (
    <div className="toast-host" aria-live="polite">
      {toasts.map((toast) => (
        <div key={toast.id} className={`toast toast--${toast.kind}`} role="status">
          <span className="toast__text">{toast.message}</span>
          <button className="toast__close" type="button" aria-label="关闭提示" onClick={() => dismiss(toast.id)}>×</button>
        </div>
      ))}
    </div>
  );
}

function DropOverlay({ visible }: { visible: boolean }) {
  return (
    <div className={`drop-overlay${visible ? ' is-visible' : ''}`} aria-hidden="true">
      <div className="drop-overlay__inner">
        <svg viewBox="0 0 24 24" className="icon" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
          <path d="M12 16V4M8 8l4-4 4 4" /><path d="M4 16v2a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-2" />
        </svg>
        <p>松手即可添加到播放列表</p>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// 外壳：视图切换、快捷键、拖放
// ---------------------------------------------------------------------------

function Shell() {
  const { current, togglePlay, seekBy, setVolume, volume, playNext, playPrev, resumeAutoplay, clearList, playlist, refresh, persist } = usePlayer();
  /** 毛玻璃背后的模糊封面：用显示层当前那张，切歌后自动跟着换 */
  const playerCover = useCover(current);
  const { importFiles } = useLibrary();
  const { show } = useToast();
  /** 「更多」里的添加 / 清空在音乐页和电台页共用同一份输入与回调。
      输入框挂在这里而不是 Header 里：电台页整页替换掉音乐页时，它不该跟着卸载。 */
  const menuInputRef = useRef<HTMLInputElement>(null);
  const onMenuAdd = useCallback(() => menuInputRef.current?.click(), []);
  const onMenuFiles = useCallback((event: React.ChangeEvent<HTMLInputElement>) => {
    const files = event.target.files;
    if (files && files.length > 0) {
      void importFiles(files);
    }
    event.target.value = '';
  }, [importFiles]);
  const onMenuClear = useCallback(() => {
    if (playlist.size === 0) {
      show('播放列表已经是空的', 'info');
      return;
    }
    if (!window.confirm('确定清空播放列表？本地音频的缓存记录也会一并删除。')) {
      return;
    }
    (playlist.tracks as Track[]).filter((track) => track.isLocal).forEach((track) => {
      void removeLocalRecord(track.id);
      if (track.src.startsWith('blob:')) {
        URL.revokeObjectURL(track.src);
      }
    });
    clearList();
    show('已清空播放列表', 'success');
    refresh();
    persist();
  }, [clearList, persist, playlist, refresh, show]);
  const [lyricsPage, setLyricsPage] = useState(false);
  const [lightbox, setLightbox] = useState(false);
  /**
   * 全屏（2026-12-09）：只做「把左侧播放列表整块滑出去」这一件事，不调
   * `requestFullscreen` —— 用户要的效果就是列表让位、播放卡铺满整卡，
   * 浏览器 / 桌面壳的窗口全屏另外有系统入口，混在一起反而说不清哪层在管。
   *
   * 只在**大屏**（≥1280）可用（`useWideLayout`），并且窗口一旦缩回小屏、
   * 或转成小横屏，立刻回到「列表常驻」的普通形态 —— 那两档根本没有这颗按钮，
   * 不能把列表藏在一个够不着的状态里。
   */
  const [fullscreen, setFullscreen] = useState(false);
  const wide = useWideLayout();
  /** 放大层可以用两个入口打开（曲目区封面 / 歌词页右栏），焦点要还给实际的那个 */
  const lightboxReturnFocus = useRef<HTMLElement | null>(null);
  const openLightbox = useCallback((trigger?: HTMLElement | null) => {
    lightboxReturnFocus.current = trigger
      ?? (document.activeElement instanceof HTMLElement ? document.activeElement : null);
    setLightbox(true);
  }, []);
  const closeLightbox = useCallback(() => {
    setLightbox(false);
    const back = lightboxReturnFocus.current;
    lightboxReturnFocus.current = null;
    window.requestAnimationFrame(() => {
      if (back && document.contains(back)) {
        back.focus({ preventScroll: true });
      }
    });
  }, []);
  const [dragging, setDragging] = useState(false);
  const dragDepth = useRef(0);
  const compact = useCompactLayout();
  /** 小尺寸横屏：全部内容收进「左歌词、右封面」的一张卡，全屏按钮不参与 */
  const handsetLandscape = useHandsetLandscape();
  /** 移动端播放列表弹层；切回桌面时立刻收起（右栏会接管） */
  const [queueOpen, setQueueOpen] = useState(false);
  useEffect(() => {
    if (!compact) {
      setQueueOpen(false);
    }
  }, [compact]);
  /** 打开歌词页前的焦点元素，返回时还回去 —— 键盘用户按 Esc 后不该掉到 body 上。
      必须声明在组件顶层，放 useEffect 回调里就是非法 hook 调用（会把整棵树弄崩）。 */
  const returnFocus = useRef<HTMLElement | null>(null);
  const stageDiscRef = useRef<HTMLImageElement>(null);

  /** 「页面切换动画」开关（「更多」抽屉里的那一行）：切页时铺不铺那个圆。
      两档都缺省开，取当前档的值（见 state/page-anim.tsx）。 */
  const pageAnim = usePageAnim();

  /**
   * 音乐 / 电台 / 休眠：三张互斥的整页，切换状态交给 state/page-swap 那一层。
   *
   * 原来这里是 radioPage / sleepPage 两个布尔，切页就是整棵树直接换掉 —— 上
   * 一帧旧页、下一帧新页。现在点右上角那几颗入口按钮，新页会以手指按下的那
   * 一点为圆心铺开，返回时原路收回（见 state/page-swap.tsx）：过渡的那几百
   * 毫秒里两页同时在屏上，旧页留在下面被一点点盖住。
   *
   * `page` 是**目标页**，点下去立刻就是它。body 上那套页面类（`is-radio-page`
   * / `is-sleep-page`）交给 usePageSwap 同步挂 / 摘：过渡里先全摘掉，两页各按
   * 自己的 `.app--radio` / `.app--sleep` 排版 —— 否则旧页的类会把同时挂着的
   * 另一页也按长列表（`gap: 0` / `height: auto`）的量法排一遍。
   *
   * 播不播那圈圆交给「更多」抽屉里的开关，**按屏档分别记值、两档都缺省开**：
   * 小屏（<=899px）手机上整页从指尖底下长出来；大屏（桌面 / 平板横屏）同样默认
   * 铺开 —— 页面切换的观感不按设备尺寸打折，参数只留给「有人嫌拖沓时自己关掉」
   * （取 `pageAnim.valueFor(compact)`，两档各存一个键，互不覆盖）。
   */
  const swap = usePageSwap(
    'music',
    { radio: 'is-radio-page', sleep: 'is-sleep-page' },
    pageAnim.valueFor(compact),
  );
  const page: PageId = swap.state.to;

  /**
   * 歌词页开 / 关。所有入口（Esc、快捷键 L、「模式」按钮、点空白手势、切去
   * 电台 / 休眠页）都走这两个函数：close() 顺手把焦点还给开页前的元素，绕过它
   * 键盘用户按 Esc 后就掉到 body 上。
   */
  const open = useCallback(() => {
    if (!document.body.classList.contains('is-lyrics-page')) {
      returnFocus.current = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    }
    setLyricsPage(true);
  }, []);
  const close = useCallback(() => {
    setLyricsPage(false);
    /**
     * 同步摘掉 body 上的沉浸页类，不等下面那个 effect。切去电台 / 休眠页时，
     * 音乐页会留在屏上当下层 0.5 秒：类要是晚一帧才摘，第一帧里它还被
     * `body.is-lyrics-page .app { height: 100vh; overflow: hidden }` 锁着一屏高，
     * 下一帧再放开，底下那层就会跳一下。
     */
    document.body.classList.remove('is-lyrics-page');
    const back = returnFocus.current;
    returnFocus.current = null;
    window.requestAnimationFrame(() => {
      const target = back && document.contains(back) ? back : document.querySelector<HTMLElement>('.stage__cover-wrap');
      target?.focus({ preventScroll: true });
    });
  }, []);
  const toggle = useCallback(
    () => (document.body.classList.contains('is-lyrics-page') ? close() : open()),
    [close, open],
  );

  const openRadio = useCallback(() => {
    // 进电台页等于离开音乐页的沉浸视图：不同步退出的话 body 上的 is-lyrics-page
    // 会继续锁住整页高度（那边 `body.is-lyrics-page .app { height: 100vh;
    // overflow: hidden }` 的优先级比 .app--radio 高），电台列表就滚不动了。
    // 走 close() 而不是 setLyricsPage(false)：要触发焦点归还
    close();
    // 从休眠页点「电台」过来时也走这条：画个圆把新页铺上来，休眠页跟着收走，
    // 不会再出现两页的 body 类互相打架的情况（过渡里谁都不挂）
    swap.go('radio');
  }, [close, swap.go]);
  /**
   * 回音乐页：**不停台**。电台继续在后台放，`.player` 卡内那条 MiniRadio
   * 交代「还在响的是哪一台」；要停只有两条路 —— 条上的暂停 / 关闭，或者
   * 在音乐页按下播放（音乐一开声，电台自动让位，见 RadioProvider）。
   */
  const closeRadio = useCallback(() => swap.go('music'), [swap.go]);

  /**
   * 休眠页：与电台页同级的一条「另一页」。同样整页切过去，但**离开页面不停止
   * 声景** —— 睡前放的声音要能一直响到睡着；音乐页底部的 MiniSleep 接着交代
   * 状态，点它回页面，暂停 / 关闭在条上。
   */
  const openSleep = useCallback(() => {
    // 与进电台页同理：先退出沉浸歌词页，否则 body 上的高度锁会把休眠页的滚动锁死。
    // 走 close() 而不是 setLyricsPage(false)：要触发焦点归还
    close();
    swap.go('sleep');
  }, [close, swap.go]);
  const closeSleep = useCallback(() => swap.go('music'), [swap.go]);

  // 视图切换：body 上的类决定布局（与 vanilla 同一套 CSS 开关）。
  // `is-radio-page` / `is-sleep-page` 两个由 usePageSwap 自己同步挂 / 摘，
  // 因为过渡期间「哪个类该挂」跟动画的时机绑在一起。
  // 小横屏只有一个视图：沉浸页状态可以留着（转回竖屏还回原来的页），
  // 但 body 上的高度锁不能挂上，否则这套单屏布局会被 `height: 100vh` 再锁一遍。
  useEffect(() => {
    document.body.classList.toggle('is-lyrics-page', lyricsPage && !handsetLandscape);
  }, [lyricsPage, handsetLandscape]);

  /**
   * 全屏开关：列表的滑出 / 滑回全部由 CSS 的 `body.is-fullscreen` 一族驱动
   * （app.css ≥1280 那一档），这里只负责状态与那两枚类。
   *
   * `body.is-panel-sliding` 只在「点按钮」后 420ms 内存在：把 380ms 的过渡
   * 限定在全屏开关上 —— 否则 1280 档里切「简约 ↔ 歌词」时左列宽度
   * 400 → clamp(...) 也会跟着动画，那是另一件事（封面雾还是瞬变的，会错位）。
   */
  const [panelSliding, setPanelSliding] = useState(false);
  const slideTimer = useRef<number | undefined>(undefined);
  const toggleFullscreen = useCallback(() => {
    if (!wide || handsetLandscape) {
      return;
    }
    setPanelSliding(true);
    window.clearTimeout(slideTimer.current);
    slideTimer.current = window.setTimeout(() => setPanelSliding(false), 420);
    setFullscreen((value) => !value);
  }, [handsetLandscape, wide]);
  useEffect(() => () => window.clearTimeout(slideTimer.current), []);
  useEffect(() => {
    // 窗口缩到 1280 以下 / 转成小横屏时，按钮已经不再渲染：状态必须跟着退回，
    // 否则回来时列表凭空消失，用户还找不到开关。
    if (!wide || handsetLandscape) {
      setFullscreen(false);
    }
  }, [wide, handsetLandscape]);
  useEffect(() => {
    document.body.classList.toggle('is-fullscreen', fullscreen);
  }, [fullscreen]);
  useEffect(() => {
    document.body.classList.toggle('is-panel-sliding', panelSliding);
  }, [panelSliding]);
  useEffect(() => {
    document.body.classList.toggle('is-lightbox-open', lightbox);
  }, [lightbox]);

  // 跨组件入口（曲目区 / 控制条的点空白手势）从 window 事件进来
  useEffect(() => {
    window.addEventListener('app:open-lyrics-page', open);
    window.addEventListener('app:close-lyrics-page', close);
    window.addEventListener('app:toggle-lyrics-page', toggle);
    return () => {
      window.removeEventListener('app:open-lyrics-page', open);
      window.removeEventListener('app:close-lyrics-page', close);
      window.removeEventListener('app:toggle-lyrics-page', toggle);
    };
  }, [close, open, toggle]);

  /**
   * 任意一次真实交互都可能解除自动播放限制 —— 但只试有限次（计数在 player 里）。
   * 播放按钮和列表项自己的点击本来就会发起播放，交给它们，别互相打断；
   * 空格 / 回车会触发按钮自身的 click，同样让开。
   */
  useEffect(() => {
    const onPointerDown = (event: PointerEvent) => {
      const target = event.target;
      if (target instanceof Element && target.closest('.btn--play, .panel__list')) {
        return;
      }
      resumeAutoplay();
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.code === 'Space' || event.code === 'Enter') {
        return;
      }
      resumeAutoplay();
    };
    document.addEventListener('pointerdown', onPointerDown, true);
    document.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('pointerdown', onPointerDown, true);
      document.removeEventListener('keydown', onKey, true);
    };
  }, [resumeAutoplay]);

  // 快捷键：放大层 / 弹层开着时只认 Esc
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      // 休眠页：只认 Esc（空格 / 方向键不该在背后改音乐播放状态）
      if (page === 'sleep') {
        if (event.key === 'Escape') {
          event.preventDefault();
          closeSleep();
        }
        return;
      }
      // 电台页同理：只认 Esc（空格 / 方向键不该在背后改音乐播放状态）
      if (page === 'radio') {
        if (event.key === 'Escape') {
          event.preventDefault();
          closeRadio();
        }
        return;
      }
      if (lightbox) {
        if (event.key === 'Escape') {
          event.preventDefault();
          // 走 closeLightbox 而不是 setLightbox(false)：要触发焦点归还
          closeLightbox();
        }
        return;
      }
      if (queueOpen) {
        // 弹层盖住播放器时，别的快捷键不该在背后改播放状态
        if (event.key === 'Escape') {
          event.preventDefault();
          setQueueOpen(false);
        }
        return;
      }
      if (event.key === 'Escape' && lyricsPage) {
        event.preventDefault();
        // 走 close 而不是 setLyricsPage(false)：要触发焦点归还
        close();
        return;
      }
      if (event.altKey || event.ctrlKey || event.metaKey) {
        return;
      }
      const target = event.target as HTMLElement | null;
      const tag = target?.tagName ?? '';
      const isRange = tag === 'INPUT' && (target as HTMLInputElement).type === 'range';
      if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || target?.isContentEditable) {
        return;
      }
      switch (event.code) {
        case 'Space':
          if (tag === 'BUTTON' || tag === 'A') return;
          event.preventDefault();
          togglePlay();
          break;
        case 'ArrowLeft':
          if (isRange) return;
          event.preventDefault();
          seekBy(-SEEK_STEP);
          break;
        case 'ArrowRight':
          if (isRange) return;
          event.preventDefault();
          seekBy(SEEK_STEP);
          break;
        case 'ArrowUp':
          if (isRange) return;
          event.preventDefault();
          setVolume(Math.min(1, volume + VOLUME_STEP));
          break;
        case 'ArrowDown':
          if (isRange) return;
          event.preventDefault();
          setVolume(Math.max(0, volume - VOLUME_STEP));
          break;
        case 'KeyN':
          playNext();
          break;
        case 'KeyP':
          playPrev();
          break;
        case 'KeyL':
          // 走 toggle：开页要记录 returnFocus，关页要归还焦点
          toggle();
          break;
        default:
          break;
      }
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [close, closeLightbox, closeRadio, closeSleep, lightbox, lyricsPage, page, playNext, playPrev, queueOpen, seekBy, setVolume, toggle, togglePlay, volume]);

  // 整页拖放导入
  useEffect(() => {
    const onDragEnter = (event: DragEvent) => {
      if (!event.dataTransfer?.types.includes('Files')) return;
      dragDepth.current += 1;
      setDragging(true);
    };
    const onDragOver = (event: DragEvent) => {
      if (event.dataTransfer?.types.includes('Files')) {
        event.preventDefault();
      }
    };
    const onDragLeave = () => {
      dragDepth.current = Math.max(0, dragDepth.current - 1);
      if (dragDepth.current === 0) setDragging(false);
    };
    const onDrop = (event: DragEvent) => {
      if (!event.dataTransfer?.files?.length) return;
      event.preventDefault();
      dragDepth.current = 0;
      setDragging(false);
      void importFiles(event.dataTransfer.files);
    };
    window.addEventListener('dragenter', onDragEnter);
    window.addEventListener('dragover', onDragOver);
    window.addEventListener('dragleave', onDragLeave);
    window.addEventListener('drop', onDrop);
    return () => {
      window.removeEventListener('dragenter', onDragEnter);
      window.removeEventListener('dragover', onDragOver);
      window.removeEventListener('dragleave', onDragLeave);
      window.removeEventListener('drop', onDrop);
    };
  }, [importFiles]);

  useEffect(() => {
    document.title = current ? `${current.title} · 流光音乐` : APP_TITLE;
  }, [current]);

  /**
   * 三页各自的整棵树。切页时 [PageSwap] 会在两个槽位里各挂一棵（旧页 + 新页），
   * 动画播完旧的那棵才卸载 —— 所以这里只负责「某页长什么样」，不关心谁在台上。
   */
  const renderPage = (id: PageId) => {
    if (id === 'radio') {
      return (
        <div className="app app--radio">
          <RadioPage onBack={closeRadio} onSleep={openSleep} />
        </div>
      );
    }
    if (id === 'sleep') {
      return (
        <div className="app app--sleep">
          <SleepPage onBack={closeSleep} onRadio={openRadio} />
        </div>
      );
    }
    return (
      <>
        <a className="skip-link" href="#btnPlay">跳到播放控制</a>
        <div className={`app${handsetLandscape ? ' app--landscape' : ''}`}>
          <Header
            fullscreen={fullscreen}
            showFullscreen={wide && !handsetLandscape}
            onToggleFullscreen={toggleFullscreen}
            onOpenRadio={openRadio}
            onOpenSleep={openSleep}
            onAdd={onMenuAdd}
            onClear={onMenuClear}
          />
          <main className="app__main">
            <div className="player">
              <div className="glass-frost" aria-hidden="true">
                <img src={playerCover} alt="" />
              </div>
              {/* 远山交给整页铺底的山水长卷（skin-sangmo.css 的 #root::before），这里不再画 SVG */}
              {handsetLandscape ? (
                <LandscapePlayer
                  onOpenLightbox={openLightbox}
                  onOpenQueue={() => setQueueOpen(true)}
                  queueOpen={queueOpen}
                  onOpenSleep={openSleep}
                  onOpenRadio={openRadio}
                />
              ) : lyricsPage ? (
                <LyricsPage onOpenLightbox={openLightbox} />
              ) : (
                <Stage onOpenLightbox={openLightbox} discRef={stageDiscRef} />
              )}
              {/* 小横屏把迷你条与控制条都收进了 LandscapePlayer，外层不再叠一套 */}
              {!handsetLandscape && (
                <>
                  {/* 迷你条：休眠声景在后台放时贴在最上面，电台条在其下 */}
                  <MiniSleep onOpen={openSleep} />
                  {/* 迷你电台条：电台在后台放时贴在控制条正上方（没有当前台时自己返回 null） */}
                  <MiniRadio onOpen={openRadio} />
                  <Transport
                    onOpenQueue={() => setQueueOpen(true)}
                    queueOpen={queueOpen}
                    immersive={lyricsPage}
                  />
                </>
              )}
            </div>
            {/* 全屏时左缘的拉手：列表收起后的第二条回程，点它和点顶栏
                「退出全屏」是同一个开关。摆在前面的 DOM 位次是为了 Tab：
                全屏时列表虽然移出视口、里面的行仍可聚焦，拉手先到才不用
                穿过去；非全屏时它 `visibility: hidden`，不进 Tab 顺序。
                与那颗收起按钮同一档才渲染（≥1280、非小横屏），窄屏没有
                「列表已收起」这个状态。 */}
            {wide && !handsetLandscape && <QueueHandle onShow={toggleFullscreen} />}
            {/* 全屏（隐藏左列）只在 ≥1280 成立：更窄的桌面档虽然还有左栏，
                但没有「列宽收到 0」的那套布局，按钮摆出来也是死的 */}
            {!compact && !handsetLandscape && (
              <Panel onCollapse={wide ? toggleFullscreen : undefined} />
            )}
          </main>
        </div>
      </>
    );
  };

  return (
    <>
      {/* 中国风皮肤的「活山水」：整页最底下一层，只在出声时动（经典皮肤下不渲染） */}
      <SangmoScene />
      {/* 整页层：圆形扩散的过渡全在这一层里（见 state/page-swap.tsx） */}
      <PageSwap control={swap} renderPage={renderPage} />
      {/* 下面这些浮层只属于音乐页：目标页一离开音乐就把它们收掉，免得压在扩散层上 */}
      {page === 'music' && <Lightbox open={lightbox} onClose={closeLightbox} />}
      {/* 窄屏一直是弹层；桌面只在歌词页（右栏让位）由按钮唤起，所以不做 compact 门限 */}
      {page === 'music' && (
        <PlaylistSheet open={queueOpen} onClose={() => setQueueOpen(false)}>
          <Panel
            onClose={() => setQueueOpen(false)}
            onNavigate={() => setQueueOpen(false)}
          />
        </PlaylistSheet>
      )}
      {page === 'music' && <DropOverlay visible={dragging} />}
      {/* 两页共用的文件选择器：抽屉从哪一页打开都落到同一份「添加音乐」 */}
      <input ref={menuInputRef} type="file" accept="audio/*,.mp3,.flac,.m4a,.wav,.ogg,.opus,.lrc" multiple hidden onChange={onMenuFiles} />
      <Toasts />
      {/* 页面级滚动条：右缘那条 4px 浮条，滚动时才浮现（系统条在 CSS 里藏掉了） */}
      <PageScrollbar />
    </>
  );
}

/**
 * LyricsProvider 需要 current，而 current 来自 PlayerProvider，
 * 所以中间隔一层把两者接起来。
 */
function WithLyrics() {
  const { current } = usePlayer();
  return (
    <LyricsProvider track={current}>
      <Shell />
    </LyricsProvider>
  );
}

export default function App() {
  return (
    <ThemeProvider>
      {/* 整页切换动画的开关：Shell 读它决定要不要铺那个圆，
          「更多」抽屉里的那一行读 / 写它。放在最外层，谁都能取到 */}
      <PageAnimProvider>
        <GlassProvider>
          <ToastProvider>
            <WaveStyleProvider>
              <PlayerProvider>
                <CoverProvider>
                {/* 电台要能暂停音乐（usePlayer），所以挂在 PlayerProvider 里面 */}
                <RadioProvider>
                  {/* 休眠要暂停音乐 / 电台（usePlayer / useRadio），同时音乐、
                      电台一开声它也要让位；排序在 RadioProvider 内、定时器外。
                      定时器到点读 useSleep() 把声景一并暂停。 */}
                  <SleepProvider>
                    {/* 系统媒体卡片：谁在响谁接管（音乐 / 电台），要同时读两份状态，
                        所以挂在 RadioProvider 里面 */}
                    <MediaSessionProvider>
                      {/* 睡眠定时器要暂停音乐、也要暂停电台与休眠声景，并弹提示
                          （useToast），所以挂在 PlayerProvider / RadioProvider /
                          ToastProvider 里面 */}
                      <SleepTimerProvider>
                        {/* 开屏：2 秒品牌版动画盖在首页上，播完 360ms 淡出
                            （与 Flutter `ui/splash_gate.dart` 同一条时间线）。
                            放在最里层是因为它只是「盖一层」，不该影响任何 provider
                            的顺序；首页照常在下面挂载、照常开始读曲库与封面。 */}
                        <SplashGate>
                          <WithLyrics />
                        </SplashGate>
                      </SleepTimerProvider>
                    </MediaSessionProvider>
                  </SleepProvider>
                </RadioProvider>
                </CoverProvider>
              </PlayerProvider>
            </WaveStyleProvider>
          </ToastProvider>
        </GlassProvider>
      </PageAnimProvider>
    </ThemeProvider>
  );
}

