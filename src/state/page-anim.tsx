/**
 * page-anim.tsx —— 「页面切换动画」开关
 *
 * 音乐 / 电台 / 休眠三页互相切换时，新页以手指按下那一点为圆心圆形铺开（见
 * page-swap.tsx；Flutter 端是 page_reveal.dart）。这段 0.8 秒的过渡有人喜欢，
 * 也有人觉得拖沓 —— 开关放在「更多」抽屉里，选择写进 localStorage。
 *
 * **两档都缺省开**（2026-12-01 起）：
 *   · 小屏（`COMPACT_LAYOUT_QUERY`，<=899px）缺省**开** —— 这是加开关之前的行为，
 *     手机上整页长在指尖底下说得通；
 *   · 大屏缺省**开** —— 原来大屏默认原地换页（怕 0.8 秒铺开看不出从哪儿长出来），
 *     但既然这套过渡是产品的一部分，就不该按设备尺寸偷偷砍掉；觉得拖沓的人可以
 *     自己在抽屉里关掉（两档各存一个键）。
 *
 * 抽屉里那一行永远显示**当前屏档**的值，点了只改当前档：手机开着、电脑关着这种
 * 组合仍然合法（用户主动关过的那一档要留住），不会互相覆盖。
 */

import {
  createContext, useCallback, useContext, useMemo, useState, type ReactNode,
} from 'react';
import { Storage, readBoolean } from '../lib/storage.js';
import { STORAGE_KEYS } from './constants';

interface PageAnimContextValue {
  /** 小屏档：缺省开 */
  compact: boolean;
  /** 大屏档：缺省开 */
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
  // 只认真正的 true / false：两档都缺省开（没存过 = 开，用户手动关过才写 false）
  const [compact, setCompact] = useState<boolean>(
    () => readBoolean(STORAGE_KEYS.pageAnim, true),
  );
  const [wide, setWide] = useState<boolean>(
    () => readBoolean(STORAGE_KEYS.pageAnimWide, true),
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
