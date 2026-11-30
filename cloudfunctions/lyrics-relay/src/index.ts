/**
 * lyrics-relay —— 线上网页的歌词中转（CloudBase HTTP 云函数）。
 *
 * 浏览器拿不到汽水 / 酷狗 / 网易云的响应，因为上游都没有 CORS 头；这个函数把
 * 酷狗 + 汽水 跑在服务端，只对浏览器暴露 `/api/lyrics`。中文歌由中转先跑（酷狗优先），
 * 西文歌仍由客户端先直连 LRCLIB，中转只负责「LRCLIB 没词时」那一段。
 *
 * 网易云**不进中转**（2026-11-26 决定）：它在浏览器里同样没有 CORS 头，但补进来
 * 只多一家兜底、要额外维护一次部署；现阶段先维持「酷狗 + 汽水」两家。
 *
 * 两家**并行**发出、按语言裁决：中文歌 酷狗 → 汽水，西文歌 汽水 → 酷狗。
 * 串行最坏是 16s + 12s = 28s，已经超过客户端的 25s 预算；并行的上限只有最慢的一家。
 *
 * 查不到时返回 `fallback: true`，客户端据此继续走自己的链路，不能把整条截断。
 * 纯 fetch、无本地磁盘缓存，冷启动不依赖任何文件。
 */

import http from 'node:http';
import { isChineseTrack } from '../../../src/lib/netease-match';
import { fetchKugouLyrics, fetchQishuiLyrics } from '../../../src/server/lyrics-providers';

type LyricsPayload = {
  status: 'ok' | 'not-found';
  syncedLyrics?: string;
  plainLyrics?: string;
  source?: string;
  trackName?: string;
  artistName?: string;
  duration?: number;
  fallback?: boolean;
};

async function findLyrics(
  trackName: string,
  artistName: string,
  duration: number,
): Promise<LyricsPayload> {
  // 两家并行：任何一家抛错（超时 / 限流）都只是「这家没词」，不影响另一家。
  const [qishui, kugou] = await Promise.all([
    fetchQishuiLyrics(trackName, artistName.trim(), duration).catch(() => null),
    fetchKugouLyrics(trackName, artistName.trim(), duration).catch(() => null),
  ]);

  // 裁决顺序与客户端直连时一致：中文歌 酷狗 → 汽水，西文歌 汽水 → 酷狗。
  const hit = isChineseTrack(trackName, artistName) ? kugou ?? qishui : qishui ?? kugou;
  if (hit) {
    return hit;
  }
  // 两家都没有：让客户端继续走自己的链路（LRCLIB 直连等），不能把整个链路截断。
  return { status: 'not-found', fallback: true };
}

function sendJson(res: http.ServerResponse, statusCode: number, payload: unknown): void {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'Access-Control-Allow-Origin': '*',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', 'http://127.0.0.1');

  if (req.method === 'OPTIONS') {
    // 体验版环境无法把 doubao.link 加进「安全域名」白名单，网关也不会自己补
    // Access-Control-Allow-Origin；这里对一个只读的公开接口直接放开 `*`。
    res.writeHead(204, {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type',
      'Access-Control-Max-Age': '600',
    });
    res.end();
    return;
  }

  if (req.method === 'GET' && url.pathname === '/health') {
    sendJson(res, 200, { ok: true, service: 'lyrics-relay' });
    return;
  }

  if (req.method !== 'GET' || url.pathname !== '/api/lyrics') {
    sendJson(res, 404, { status: 'error', reason: 'not-found' });
    return;
  }

  const trackName = (url.searchParams.get('track_name') ?? '').trim().slice(0, 200);
  const artistName = (url.searchParams.get('artist_name') ?? '').trim().slice(0, 200);
  const duration = Number(url.searchParams.get('duration')) || 0;
  if (!trackName) {
    sendJson(res, 400, { status: 'error', reason: 'bad-request', message: 'track_name 不能为空' });
    return;
  }

  try {
    sendJson(res, 200, await findLyrics(trackName, artistName, duration));
  } catch {
    sendJson(res, 502, {
      status: 'error',
      reason: 'upstream',
      message: '歌词服务暂时不可用，请稍后重试',
    });
  }
});

server.listen(9000, '0.0.0.0');
