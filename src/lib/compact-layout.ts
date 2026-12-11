/**
 * compact-layout.ts —— 移动端断点判断
 *
 * 必须与 CSS 的 `max-width: 899px` 保持一致：这个宽度以下面板改为底部弹层，
 * 桌面右栏才常驻。
 *
 * 抽成单独模块是因为有两个地方要读同一份判断：App 的布局分支，和「更多」抽屉里
 * 「页面切换动画」那一行（开关按当前屏档分别记值，两档缺省都开）。
 * 两处各写一份字符串，迟早会有一处对歪。
 */
import { useEffect, useState } from 'react';

export const COMPACT_LAYOUT_QUERY = '(max-width: 899px)';

/**
 * 小尺寸横屏（手机横屏）：宽高比 ≥ 3/2 且高度 ≤ 700px。
 *
 * 不能只看宽度：横过来的手机（932×430、844×390，甚至 1386×640 的 2K 屏）
 * 往往比 900 还宽，会落进桌面双栏；但高度只剩四百来像素，桌面那套
 * 「列表 400 + 封面 46vh + 控制条」根本排不下，播放卡被顶出视口、
 * 进度条压在歌词上。这里单开一档：只按横屏 + 矮视口判定，桌面把窗口
 * 压到同样矮时也走这套（比被裁掉一截更可用）。
 *
 * 与 Flutter 的 `isHandsetLandscape(Size)` 同一套数字。
 */
export const HANDSET_LANDSCAPE_QUERY =
  '(orientation: landscape) and (max-height: 700px) and (min-aspect-ratio: 3/2)';

/**
 * 大屏（宽 ≥1280）：与 CSS `@media (min-width: 1280px)` 同一档。
 *
 * 2026-12-09 起顶栏那颗「全屏 / 退出全屏」只在这一档出现 —— 全屏做的是
 * 「把左侧播放列表整块滑出去、播放卡铺满整卡」，这需要左列本来就存在
 * （900~1279 那档虽然也有左列，但按用户要求按钮只留大屏这一档）。
 */
export const WIDE_LAYOUT_QUERY = '(min-width: 1280px)';

/** 一条媒体查询的当前值：首帧同步读一次，之后跟着 change 事件走。 */
function useMediaQuery(query: string): boolean {
  const [matches, setMatches] = useState(() => window.matchMedia(query).matches);
  useEffect(() => {
    const mql = window.matchMedia(query);
    const onChange = (event: MediaQueryListEvent) => setMatches(event.matches);
    // 首帧到 effect 之间可能已经转过一次屏，补读一次
    setMatches(mql.matches);
    mql.addEventListener('change', onChange);
    return () => mql.removeEventListener('change', onChange);
  }, [query]);
  return matches;
}

export function useCompactLayout(): boolean {
  return useMediaQuery(COMPACT_LAYOUT_QUERY);
}

/**
 * 小尺寸横屏：布局换成「左歌词、右封面」的单视图，模式切换整个不出现。
 * 判断口径见 [HANDSET_LANDSCAPE_QUERY]。
 */
export function useHandsetLandscape(): boolean {
  return useMediaQuery(HANDSET_LANDSCAPE_QUERY);
}

export function useWideLayout(): boolean {
  return useMediaQuery(WIDE_LAYOUT_QUERY);
}
