// https 轉址頁：Claude／Muse 的聊天會拿掉或點不開 feather://、lazytodo:// 這種連結，
// 所以給 AI 一個 https 網址，打開後立刻跳去 App。
//
// GET /o/<OPEN_SECRET>/<代號>：只認下面白名單，其他（包括密語不對、沒設密語）一律 404。
// OPEN_SECRET 是 Worker 的密鑰（Cloudflare 後台設定，不在 repo 裡），讓網址猜不到。
// 不需要 token、不帶任何資料、不讀也不寫 D1；網址後面多帶的參數全部不理。

export const OPEN_TARGETS = {
  f: { url: "feather://", name: "Feather" },
  i: { url: "lazytodo://inbox", name: "懶人待辦" },
  t: { url: "lazytodo://today", name: "懶人待辦" },
  s: { url: "shiftpay://pending", name: "打工薪水帳" },
  b: { url: "imbrokeaf://pending", name: "ImbrokeAF" },
};

/** 密語至少 16 個英數字（-、_ 也可以）；不合格就當作沒設定，整個轉址頁關閉。 */
export function openSecret(env) {
  const s = typeof env?.OPEN_SECRET === "string" ? env.OPEN_SECRET.trim() : "";
  return /^[A-Za-z0-9_-]{16,128}$/.test(s) ? s : null;
}

/** 給 AI 的打開網址；沒設密語就回 null（不附連結）。 */
export function openURL(env, origin, code) {
  const s = openSecret(env);
  return s && OPEN_TARGETS[code] ? `${origin}/o/${s}/${code}` : null;
}

function sameText(a, b) {
  // 長度不同直接不同；相同長度逐字比完，不提早結束
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

const HEADERS = {
  "content-type": "text/html; charset=utf-8",
  "cache-control": "no-store",
  "x-robots-tag": "noindex, nofollow",
  "referrer-policy": "no-referrer",
  "x-content-type-options": "nosniff",
  "content-security-policy": "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
};

const notFound = () =>
  new Response("not found", { status: 404, headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store", "x-robots-tag": "noindex" } });

function page(t) {
  // 目標全部來自上面的白名單（固定字串），不會把網址裡的任何東西放進頁面
  return (
    `<!DOCTYPE html><html lang="zh-Hant"><head><meta charset="utf-8">` +
    `<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow">` +
    `<title>打開${t.name}</title>` +
    `<style>body{font-family:-apple-system,system-ui,sans-serif;background:#111;color:#eee;margin:0;min-height:100vh;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:18px;text-align:center;padding:24px;box-sizing:border-box}` +
    `a{display:inline-block;padding:16px 34px;border-radius:14px;background:#f90;color:#000;font-weight:700;font-size:20px;text-decoration:none}p{color:#999;font-size:14px;margin:0}</style>` +
    `</head><body>` +
    `<a href="${t.url}">打開${t.name}</a>` +
    `<p>沒有自動跳過去的話，點上面的按鈕。</p>` +
    `<script>location.replace(${JSON.stringify(t.url)});</script>` +
    `</body></html>`
  );
}

/** /o 底下都由這裡處理。 */
export function handleOpen(request, env, path) {
  const m = path.match(/^\/o\/([A-Za-z0-9_-]{16,128})\/([a-z])$/);
  const secret = openSecret(env);
  if (!m || !secret || !sameText(m[1], secret) || !Object.hasOwn(OPEN_TARGETS, m[2])) return notFound();
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method Not Allowed", { status: 405, headers: { allow: "GET, HEAD" } });
  }
  return new Response(request.method === "HEAD" ? null : page(OPEN_TARGETS[m[2]]), { status: 200, headers: HEADERS });
}
