/**
 * SangmoScene —— 中国风皮肤「活的山水」
 *
 * 皮肤本身是一张静态山水（`body::before` 的 `--sangmo-art-plate`）。这一层叠在画上：
 *
 *   · 树   —— 两处树（山脚那棵、左下角那一丛），**静止**。它必须一直在：
 *             底图里树已经补平，藏了那一块就成了空白；
 *   · 落花 —— 十四片花瓣被同一阵风斜斜送下来，这是唯一的动效。
 *
 * 2026-12-07 撤掉了「雾在飘、水在动」：这两层整层删除（`.sangmo-air` 连同它的
 * 絮状纹理、波光、游走轨迹一起），树也不再摇。现在出声时只有落花在落，
 * 其余就是那张静止的画。
 *
 * 三条规矩：
 *   1. **只在出声时动 / 显影**。暂停 / 停止即定格，不回卷 —— 由 body 上的
 *      `is-sangmo-alive` 切 `--scene-play`，CSS 里所有动画共用这一个开关；
 *   2. **静着就是原画**。落花默认 opacity:0，出声才淡入；
 *   3. **不抢内容**。两层都是 `z-index:-1`、`pointer-events:none`，压在所有面板之下。
 *
 * 经典皮肤下直接不渲染；`prefers-reduced-motion` 时落花整层隐藏（见 skin-sangmo.css）。
 */

import { useEffect, useState } from 'react';
import { useTheme } from '../state/theme';
import { usePlayer } from '../state/player';
import { useRadio } from '../state/radio';
import { useSleep } from '../state/sleep';

/** 落花数量：14 片，够密才像「一阵风过」 */
const PETALS = 14;

export function SangmoScene() {
  const { skin } = useTheme();
  const { playing } = usePlayer();
  const { playing: radioPlaying } = useRadio();
  const { playing: sleepPlaying } = useSleep();
  /** 树图层没加载出来（极少见）：整页退回原画，别在画上留一块补过的空白 */
  const [artBroken, setArtBroken] = useState(false);

  /** 谁在响，落花就落；三种声源都算「播放中」 */
  const alive = skin === 'sangmo' && (playing || radioPlaying || sleepPlaying);

  useEffect(() => {
    document.body.classList.toggle('is-sangmo-alive', alive);
    return () => document.body.classList.remove('is-sangmo-alive');
  }, [alive]);

  useEffect(() => {
    document.body.classList.toggle('is-sangmo-art-fallback', artBroken);
    return () => document.body.classList.remove('is-sangmo-art-fallback');
  }, [artBroken]);

  /**
   * 树图裂了怎么办：底图（无树底图）里树的位置是补平的，图一裂就留下一块
   * 补过的空白。CSS 背景图裂掉不会派发 error 事件，所以这里拿计算样式里
   * 已经解析好的地址去预载一次，裂了就退回原画。
   */
  useEffect(() => {
    if (skin !== 'sangmo') return;
    const probe = document.querySelector('.sangmo-trees__tree--hill');
    if (!(probe instanceof HTMLElement)) return;
    const raw = getComputedStyle(probe).backgroundImage;
    const url = raw.startsWith('url(') ? raw.slice(4, -1).replace(/^["']|["']$/g, '') : '';
    if (!url) return;
    const img = new Image();
    img.onerror = () => setArtBroken(true);
    img.src = url;
  }, [skin]);

  if (skin !== 'sangmo') {
    return null;
  }

  /**
   * 三层，靠 DOM 顺序叠（都是 z-index:-1 的固定层）：
   *   .sangmo-trees  树     —— 盖在画上、纸雾之下；**一直都在**，静止；
   *   .sangmo-veil   纸雾   —— 从 body::before 搬过来的那套雾（见 skin-sangmo.css 第 17 节），
   *                            这是**静态**的底色，不是动画；
   *   .sangmo-glow   落花   —— 出声才显影。
   */
  return (
    <>
      <div className="sangmo-trees" aria-hidden="true">
        <div className="sangmo-trees__frame">
          {/* 树图在 CSS 里（.sangmo-trees__tree--hill / --grove .sangmo-trees__leaf）：
              平台发布会把 JS 里的资源地址改成不带签名的 CDN 绝对地址，图会裂掉；
              CSS 的 url() 才走得通 */}
          <div className="sangmo-trees__tree sangmo-trees__tree--hill" />
          <div className="sangmo-trees__tree sangmo-trees__tree--grove">
            {/* 树冠那张图挂在内层：外层只负责落位，图层结构与 build-assets.mjs 对齐 */}
            <span className="sangmo-trees__leaf" />
          </div>
        </div>
      </div>
      <div className="sangmo-veil" aria-hidden="true" />
      <div className="sangmo-glow" aria-hidden="true">
        {/* 落花：位置 / 速度 / 风向都错开 */}
        <div className="sangmo-scene__petals">
          {Array.from({ length: PETALS }, (_, i) => (
            <span key={i} className="sangmo-scene__petal" />
          ))}
        </div>
      </div>
    </>
  );
}
