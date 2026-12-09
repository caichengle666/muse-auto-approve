'use strict';
/*
 * muse-approver：自动批准器专用单目标反向代理（Cloudflare Workers）
 *
 * 只转发以下请求，其他路径一律 404：
 *   /v1/noise?...            -> wss://hatch.metaaivm.com/v1/noise?...（批准器 Noise WebSocket）
 *   /api/session             -> https://muse.ai/api/session（vmId 发现）
 *   /api/hatch/token         -> https://muse.ai/api/hatch/token（mint token）
 *   /api/auth/native/*       -> https://muse.ai/api/auth/native/*（自动登录自愈，仅会话失效时走）
 *
 * 不是通用代理：目标写死以上两个 host，不接受任意目标；不记任何日志；
 * 上游的鉴权（auth_token / hatch_sess cookie）由 daemon 自带，Worker 只透传。
 */

const RULES = [
  { path: /^\/v1\/noise$/, target: 'https://hatch.metaaivm.com' },
  { path: /^\/api\/session$/, target: 'https://muse.ai' },
  { path: /^\/api\/hatch\/token$/, target: 'https://muse.ai' },
  { path: /^\/api\/auth\/native\//, target: 'https://muse.ai' },
];

export default {
  async fetch(request) {
    const url = new URL(request.url);
    const rule = RULES.find((r) => r.path.test(url.pathname));
    if (!rule) return new Response('Not found', { status: 404 });
    const target = new URL(rule.target + url.pathname + url.search);
    const headers = new Headers(request.headers);
    headers.delete('host');
    const init = { method: request.method, headers, redirect: 'manual' };
    if (request.method !== 'GET' && request.method !== 'HEAD') init.body = request.body;
    return fetch(new Request(target, init));
  },
};
