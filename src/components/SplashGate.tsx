/**
 * components/SplashGate.tsx —— 启动闸门：先播 2 秒开屏，再淡入真正的首页
 *
 * 与 Flutter `lib/ui/splash_gate.dart` 同义（改一处必须改另一处）：
 * · 开屏固定用暗色品牌版，不跟随 App 主题 —— 这是设计稿里的品牌时刻；
 * · 播完 360ms 交叉淡出到首页（Flutter 是 AnimatedSwitcher 的 360ms，
 *   `easeOutCubic` 进、`easeInCubic` 出；这里是开屏盖在首页上淡出，合成结果
 *   与交叉淡入淡出一致）。
 *
 * 与 Flutter 的差别只有一处，且是有意的：Flutter 在开屏这 2 秒里**还没建**首页，
 * React 这边首页一直挂着、只是被盖住。原因是 Web 版的曲库、封面、音频内核都是
 * 挂载之后才开始读的 —— 延后 2 秒建树，等于让首屏数据白等这 2 秒。
 */

import { useEffect, useState, type ReactNode } from 'react';
import { SplashPage, prefersReducedMotion } from './SplashPage';

/** 开屏 → 首页的淡出时长，与 Flutter 的 AnimatedSwitcher 同值。 */
const FADE_MS = 360;

export interface SplashGateProps {
  /** 开屏结束后要显示的界面。 */
  children: ReactNode;
  /** 开屏时长（毫秒），默认 2000。 */
  duration?: number;
  /** 关掉开屏（测试 / 调试用），直接显示 [children]。 */
  enabled?: boolean;
}

export function SplashGate({ children, duration = 2000, enabled = true }: SplashGateProps) {
  // 系统「减少动态效果」开着时两边都跳过：Flutter 那边开屏会瞬间到终态、
  // 淡入时长归零，用户看到的同样是「没有开屏」。这里在首帧前就判掉，
  // 免得先闪一帧满屏大字。
  const skip = !enabled || prefersReducedMotion();
  const [revealed, setRevealed] = useState(skip);
  const [gone, setGone] = useState(skip);

  // 淡出收尾：360ms 后把开屏整层摘掉，页面上不再留一个盖着全屏的 div。
  useEffect(() => {
    if (!revealed || gone) return undefined;
    const timer = window.setTimeout(() => setGone(true), FADE_MS);
    return () => window.clearTimeout(timer);
  }, [revealed, gone]);

  return (
    <>
      {children}
      {!gone && (
        <SplashPage
          duration={duration}
          className={revealed ? 'is-leaving' : undefined}
          onCompleted={() => setRevealed(true)}
        />
      )}
    </>
  );
}
