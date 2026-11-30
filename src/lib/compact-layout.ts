/**
 * compact-layout.ts —— 移动端断点判断
 *
 * 必须与 CSS 的 `max-width: 899px` 保持一致：这个宽度以下面板改为底部弹层，
 * 桌面右栏才常驻。
 *
 * 抽成单独模块是因为有两个地方要读同一份判断：App 的布局分支，和「更多」抽屉里
 * 「页面切换动画」那一行（开关按当前屏档分别记值：小屏缺省开、大屏缺省关）。
 * 两处各写一份字符串，迟早会有一处对歪。
 */
import { useEffect, useState } from 'react';

export const COMPACT_LAYOUT_QUERY = '(max-width: 899px)';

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
