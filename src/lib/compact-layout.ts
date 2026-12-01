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

export function useCompactLayout(): boolean {
  const [compact, setCompact] = useState(() => window.matchMedia(COMPACT_LAYOUT_QUERY).matches);
  useEffect(() => {
    const query = window.matchMedia(COMPACT_LAYOUT_QUERY);
    const onChange = (event: MediaQueryListEvent) => setCompact(event.matches);
    // 首帧到 effect 之间可能已经转过一次屏，补读一次
    setCompact(query.matches);
    query.addEventListener('change', onChange);
    return () => query.removeEventListener('change', onChange);
  }, []);
  return compact;
}

/**
 * 小尺寸横屏：布局换成「左歌词、右封面」的单视图，模式切换整个不出现。
 * 判断口径见 [HANDSET_LANDSCAPE_QUERY]。
 */
export function useHandsetLandscape(): boolean {
  const [landscape, setLandscape] = useState(
    () => window.matchMedia(HANDSET_LANDSCAPE_QUERY).matches,
  );
  useEffect(() => {
    const query = window.matchMedia(HANDSET_LANDSCAPE_QUERY);
    const onChange = (event: MediaQueryListEvent) => setLandscape(event.matches);
    setLandscape(query.matches);
    query.addEventListener('change', onChange);
    return () => query.removeEventListener('change', onChange);
  }, []);
  return landscape;
}
