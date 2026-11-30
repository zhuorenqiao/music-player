/**
 * duration.ts —— 探本地文件的时长并落库
 *
 * 单独成模块是因为有**两个**入口都要它：
 *   1. 导入时（library.tsx）—— 刚入列、duration 还是 NaN；
 *   2. 启动还原时（player.tsx）—— 早于「时长落库」这版逻辑导出的老记录，
 *      IndexedDB 里 duration 是 null，不补探就永远显示「总时长 0:00」，
 *      而且歌词匹配会一直卡在「正在读取音频信息…」（它要求时长有限）。
 *
 * 只丢弃临时 audio 的 src，绝不 revoke 主地址（那会打断正在播的音频）。
 */

import { createLimiter } from '../lib/async-limit.js';
import { patchTrack as patchLocalRecord } from '../lib/local-store.js';
import { DURATION_PROBE_RETRY_TIMEOUT, DURATION_PROBE_TIMEOUT } from './constants';
import type { Track } from './types';

/**
 * 补探的并发上限（1 = 一次只开一个）。
 *
 * 第一次探（导入时，3 并发）是为了「列表快点从 -:-- 变成真实时长」；补探是
 * 为了「把被 3 秒预算掐掉的那几首捞回来」，它跑在背景里、用户不看它，就该
 * 一次只开一个媒体元素，别和正在播的那首抢解码线程。
 */
const retryGate = createLimiter(1);

/**
 * 用临时 audio 预读时长。
 * @param track 已入列的曲目
 * @param onFilled 探到有效时长后的回调：调用方据此立刻刷新列表，不必等整批
 * @param timeoutMs 这一次的预算（补探那一趟会放大，见 [probeTrackDurationWithRetry]）
 * @returns 是否真的填上了一个有效时长
 */
export function probeTrackDuration(
  track: Track,
  onFilled?: (track: Track) => void,
  timeoutMs: number = DURATION_PROBE_TIMEOUT,
): Promise<boolean> {
  if (!track || Number.isFinite(track.duration)) {
    return Promise.resolve(false);
  }
  return new Promise((resolve) => {
    let probe: HTMLAudioElement;
    try {
      probe = new Audio();
    } catch (error) {
      console.error('[duration] 无法创建临时 audio：', error);
      resolve(false);
      return;
    }
    probe.preload = 'metadata';
    let settled = false;

    const finish = (value: number) => {
      if (settled) {
        return;
      }
      settled = true;
      window.clearTimeout(timer);
      try {
        probe.removeAttribute('src');
        probe.load();
      } catch (error) {
        console.error('[duration] 释放临时 audio 失败：', error);
      }
      if (!Number.isFinite(value) || value <= 0) {
        resolve(false);
        return;
      }
      track.duration = value;
      // 必须写回 IndexedDB：本地曲目的 localStorage 序列化会跳过它们，
      // 不补这一刀，刷新后时长又变 NaN。
      void patchLocalRecord(track.id, { duration: value });
      // 列表要在单首探完时就更新；整批几十首并发探，等全部收敛再刷新会让
      // 新导入的曲目在列表里长时间停在「-:--」。
      onFilled?.(track);
      resolve(true);
    };

    const timer = window.setTimeout(() => finish(Number.NaN), timeoutMs);
    probe.addEventListener('loadedmetadata', () => finish(probe.duration), { once: true });
    probe.addEventListener('error', () => finish(Number.NaN), { once: true });
    probe.src = track.src;
  });
}

/**
 * 一次慢速补探（预算 10 秒、串行）。
 *
 * 只给「第一轮 3 秒没赶上」的那几首用：大文件首开、盘还在寻道、媒体线程排队。
 * 串行 + 单独闸门，是因为它跑在背景里、用户不看它，不该和正在播的那首抢解码
 * 线程（几十个 `Audio` 同时开只会更慢，这条经验见 state/duration.ts 头注）。
 */
export function probeTrackDurationSlow(
  track: Track,
  onFilled?: (track: Track) => void,
): Promise<boolean> {
  if (!track || Number.isFinite(track.duration)) {
    return Promise.resolve(false);
  }
  return retryGate(() => probeTrackDuration(track, onFilled, DURATION_PROBE_RETRY_TIMEOUT));
}

/**
 * 探时长（3 秒一趟 + 失败再慢速补一趟）。
 *
 * 「有的时候」探不出来不是文件的结论，而是**这一趟没赶上**：几十个文件一起读、
 * 机械盘还在寻道、正在播的那首占着媒体线程 —— 3 秒预算就掐断了，列表里那一行
 * 从此停在 `--:--`（用户 2026-11-30 报的就是这一条）。启动回填这种「慢慢来也
 * 没关系」的场景直接用这条两步走。
 */
export async function probeTrackDurationWithRetry(
  track: Track,
  onFilled?: (track: Track) => void,
): Promise<boolean> {
  if (!track || Number.isFinite(track.duration)) {
    return false;
  }
  if (await probeTrackDuration(track, onFilled)) {
    return true;
  }
  // 别人已经填上了（同一首被两条链路探到）就不再开第二个媒体元素。
  if (Number.isFinite(track.duration)) {
    return true;
  }
  // 让出这一拍：整批第一轮跑完再补，别在同一瞬间挤在同一个盘上。
  await new Promise<void>((resolve) => {
    window.setTimeout(resolve, 300);
  });
  return probeTrackDurationSlow(track, onFilled);
}

/**
 * 批量探时长。
 * @param tracks 候选曲目
 * @returns 填上了时长的曲目数
 */
export async function probeDurations(tracks: Track[]): Promise<number> {
  let filled = 0;
  // 串行：几十个 Audio 元素同时解码会抢媒体线程，反而更慢
  for (const track of tracks) {
    if (await probeTrackDurationWithRetry(track)) {
      filled += 1;
    }
  }
  return filled;
}
