/**
 * page-anim.tsx —— 「页面切换动画」开关
 *
 * 音乐 / 电台 / 休眠三页互相切换时，新页以手指按下那一点为圆心圆形铺开（见
 * page-swap.tsx；Flutter 端是 page_reveal.dart）。这段 0.8 秒的过渡有人喜欢，
 * 也有人觉得拖沓 —— 开关放在「更多」抽屉里，选择写进 localStorage。
 *
 * **按屏档分别记值**：
 *   · 小屏（`COMPACT_LAYOUT_QUERY`，<=899px）缺省**开** —— 这是加开关之前的行为，
 *     手机上整页长在指尖底下说得通；
 *   · 大屏缺省**关** —— 桌面上页面本来就是一整块，铺开要多等 0.8 秒却看不出从哪儿
 *     长出来，所以默认还是原地换页，但**用户可以自己打开**（两档各存一个键）。
 *
 * 抽屉里那一行永远显示**当前屏档**的值，点了只改当前档：手机开着、电脑关着这种
 * 组合是合法的，不会互相覆盖。
 */

import {
  createContext, useCallback, useContext, useMemo, useState, type ReactNode,
} from 'react';
import { Storage, readBoolean } from '../lib/storage.js';
import { STORAGE_KEYS } from './constants';

interface PageAnimContextValue {
  /** 小屏档：缺省开 */
  compact: boolean;
  /** 大屏档：缺省关 */
  wide: boolean;
  /** 当前屏档要不要播（传 `useCompactLayout()` 的结果） */
  valueFor: (compactLayout: boolean) => boolean;
  /** 只翻当前屏档 */
  toggle: (compactLayout: boolean) => void;
  /** 直接把当前屏档设成某个值（写进 localStorage） */
  setFor: (compactLayout: boolean, next: boolean) => void;
}

const PageAnimContext = createContext<PageAnimContextValue | null>(null);

export function PageAnimProvider({ children }: { children: ReactNode }) {
  // 只认真正的 true / false：小屏缺省开（加开关之前的行为），大屏缺省关
  const [compact, setCompact] = useState<boolean>(
    () => readBoolean(STORAGE_KEYS.pageAnim, true),
  );
  const [wide, setWide] = useState<boolean>(
    () => readBoolean(STORAGE_KEYS.pageAnimWide, false),
  );

  const setFor = useCallback((compactLayout: boolean, next: boolean) => {
    if (compactLayout) {
      setCompact(next);
      Storage.write(STORAGE_KEYS.pageAnim, next);
    } else {
      setWide(next);
      Storage.write(STORAGE_KEYS.pageAnimWide, next);
    }
  }, []);

  const valueFor = useCallback(
    (compactLayout: boolean) => (compactLayout ? compact : wide),
    [compact, wide],
  );

  const toggle = useCallback(
    (compactLayout: boolean) => setFor(compactLayout, !(compactLayout ? compact : wide)),
    [compact, wide, setFor],
  );

  const value = useMemo(
    () => ({ compact, wide, valueFor, toggle, setFor }),
    [compact, wide, valueFor, toggle, setFor],
  );

  return <PageAnimContext.Provider value={value}>{children}</PageAnimContext.Provider>;
}

export function usePageAnim(): PageAnimContextValue {
  const ctx = useContext(PageAnimContext);
  if (!ctx) {
    throw new Error('usePageAnim 必须在 PageAnimProvider 内使用');
  }
  return ctx;
}
