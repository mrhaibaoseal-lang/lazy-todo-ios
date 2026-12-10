// 起床 App 的「解鎖訊號」
//
// 起床 App 掃 QR／NFC 解除鬧鐘成功 → POST /wake/unlock（只送解鎖時間）。
// Muse 的背景腳本每分鐘 GET /wake/today，看到 unlocked=true 就推今日摘要，
// 推完 POST /wake/summary-sent，之後同一天就不會再推。
//
// 權限分開：
//   - 起床 App 用「起床 token」（ltw_…）：只能寫解鎖時間，讀不到任何待辦、筆記。
//     在 /wake/setup 用 LazyTodo 的 App token 換一組（只顯示一次，D1 只存雜湊；重產會讓舊的失效）。
//   - 讀取用 Muse token（或之後的 Claude token）。
//
// 只存時間戳：每天一列（第一次解鎖、最後一次解鎖、次數、摘要送出時間），留 14 天。
// 「一天」以台灣時間凌晨 4:00 分界：半夜 1 點測試鬧鐘算前一天，不會讓 Muse 半夜推摘要。

const DAY_START_HOUR = 4; // 台灣時間 04:00 換日
const KEEP_DAYS = 14;
const TZ_MS = 8 * 3600 * 1000;

let wakeSchemaReady = false;
export function resetWakeSchemaFlagForTests() { wakeSchemaReady = false; }

async function ensureWakeSchema(db) {
  if (wakeSchemaReady) return;
  await db
    .prepare(
      `CREATE TABLE IF NOT EXISTS muse_wake (
         day TEXT PRIMARY KEY,
         first_unlock_at INTEGER NOT NULL,
         last_unlock_at INTEGER NOT NULL,
         unlock_count INTEGER NOT NULL DEFAULT 1,
         received_at INTEGER NOT NULL,
         summary_sent_at INTEGER
       )`,
    )
    .run();
  wakeSchemaReady = true;
}

// ───────── 小工具（core.js 的同名函式沒有匯出，這裡各寫一份，避免動到 core.js 太多） ─────────

async function sha256(text) {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function randomToken(prefix) {
  const bytes = crypto.getRandomValues(new Uint8Array(24));
  return prefix + [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
}

function esc(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

function html(body, status = 200) {
  return new Response(
    `<!DOCTYPE html><html lang="zh-Hant"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>起床 × LazyTodo</title>` +
      `<style>body{font-family:-apple-system,system-ui,sans-serif;max-width:640px;margin:40px auto;padding:0 16px;line-height:1.6;background:#111;color:#eee}` +
      `code,input{font-family:ui-monospace,Menlo,monospace}input{width:100%;padding:8px;background:#222;color:#fff;border:1px solid #444;border-radius:6px;box-sizing:border-box}` +
      `button{padding:10px 18px;border-radius:8px;border:0;background:#f90;color:#000;font-weight:600;font-size:16px}.box{background:#1c1c1e;padding:14px;border-radius:10px;margin:14px 0}.warn{color:#fc6}</style></head><body>${body}</body></html>`,
    { status, headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" } },
  );
}

async function getConfig(db, key) {
  const row = await db.prepare("SELECT value FROM muse_config WHERE key = ?").bind(key).first();
  return row ? row.value : null;
}

function bearer(request) {
  const h = request.headers.get("authorization") || "";
  const m = h.match(/^Bearer\s+(.+)$/i);
  return m ? m[1].trim() : null;
}

/** token 符合 keys 裡任何一個設定好的雜湊就回傳那個 key，否則 null。 */
async function tokenMatches(db, token, keys) {
  if (!token) return null;
  const h = await sha256(token);
  for (const key of keys) {
    const want = await getConfig(db, key);
    if (want && want === h) return key;
  }
  return null;
}

const READER_KEYS = ["muse_token_hash", "claude_token_hash"];

// ───────── 時間 ─────────

/** 這個時間點屬於哪一天（台灣時間，凌晨 4 點換日）。 */
export function wakeDay(ms) {
  return new Date(ms + TZ_MS - DAY_START_HOUR * 3600 * 1000).toISOString().slice(0, 10);
}

/** 毫秒 → 台灣時間 ISO 字串，例如 2026-12-11T07:42:10+08:00。 */
export function taipeiIso(ms) {
  return ms == null ? null : new Date(ms + TZ_MS).toISOString().slice(0, 19) + "+08:00";
}

/** 起床 App 送來的時間：毫秒數字，或帶時區的 ISO 字串。不給＝現在。回傳毫秒或錯誤訊息。 */
export function parseUnlockTime(v, nowMs) {
  let ms;
  if (v == null || v === "") ms = nowMs;
  else if (typeof v === "number" && Number.isFinite(v)) ms = Math.round(v);
  else if (typeof v === "string" && /(Z|[+-]\d{2}:?\d{2})$/.test(v.trim())) ms = Date.parse(v.trim());
  else return { error: "unlockedAt 要是毫秒數字，或帶時區的 ISO 時間" };
  if (!Number.isFinite(ms)) return { error: "unlockedAt 看不懂" };
  if (ms > nowMs + 5 * 60 * 1000) return { error: "unlockedAt 在未來" };
  if (ms < nowMs - 36 * 3600 * 1000) return { error: "unlockedAt 太舊（超過 36 小時）" };
  return { ms };
}

function rowToStatus(day, row, nowMs) {
  return {
    day,
    dayStartsAt: `${day}T0${DAY_START_HOUR}:00:00+08:00`,
    unlocked: !!row,
    firstUnlockAt: taipeiIso(row?.first_unlock_at ?? null),
    lastUnlockAt: taipeiIso(row?.last_unlock_at ?? null),
    unlockCount: row?.unlock_count ?? 0,
    summarySentAt: taipeiIso(row?.summary_sent_at ?? null),
    now: taipeiIso(nowMs),
  };
}

export async function wakeStatus(db, day, nowMs = Date.now()) {
  await ensureWakeSchema(db);
  const d = day || wakeDay(nowMs);
  const row = await db.prepare("SELECT * FROM muse_wake WHERE day = ?").bind(d).first();
  return rowToStatus(d, row, nowMs);
}

async function recordUnlock(db, ms, nowMs) {
  await ensureWakeSchema(db);
  const day = wakeDay(ms);
  const row = await db.prepare("SELECT * FROM muse_wake WHERE day = ?").bind(day).first();
  if (!row) {
    await db
      .prepare("INSERT OR IGNORE INTO muse_wake (day, first_unlock_at, last_unlock_at, unlock_count, received_at) VALUES (?, ?, ?, 1, ?)")
      .bind(day, ms, ms, nowMs)
      .run();
  } else if (ms !== row.first_unlock_at && ms !== row.last_unlock_at) {
    // 同一個時間重送（離線補送）不重複算
    await db
      .prepare("UPDATE muse_wake SET first_unlock_at = MIN(first_unlock_at, ?), last_unlock_at = MAX(last_unlock_at, ?), unlock_count = unlock_count + 1 WHERE day = ?")
      .bind(ms, ms, day)
      .run();
  }
  const cutoff = new Date(nowMs + TZ_MS);
  cutoff.setUTCDate(cutoff.getUTCDate() - KEEP_DAYS);
  await db.prepare("DELETE FROM muse_wake WHERE day < ?").bind(cutoff.toISOString().slice(0, 10)).run();
  return day;
}

// ───────── /wake/setup：用 App token 換一組起床 token ─────────

async function handleWakeSetup(request, env, url) {
  const db = env.DB;
  if (!(await getConfig(db, "app_token_hash"))) {
    return html(`<h2>還沒設定 LazyTodo 橋接</h2><p>請先打開 <a href="/setup" style="color:#f90">/setup</a> 產生 token。</p>`, 409);
  }
  const form =
    `<h2>起床 App 連接</h2><p>貼上 LazyTodo 的 <b>App token</b>（lta_ 開頭）換一組<b>起床專用 token</b>。` +
    `起床 token 只能送「今天幾點解鎖」，讀不到你的待辦和筆記。</p>` +
    `<p class="warn">重新產生會讓舊的起床 token 失效，起床 App 要貼新的。</p>` +
    `<form method="post"><input name="appToken" type="password" autocomplete="off" placeholder="lta_…"><br><br><button>產生起床 token</button></form>`;
  if (request.method !== "POST") return html(form);

  let appToken = "";
  try {
    const data = await request.formData();
    appToken = String(data.get("appToken") || "").trim();
  } catch {
    return html(form, 400);
  }
  if (!(await tokenMatches(db, appToken, ["app_token_hash"]))) {
    return html(`<p class="warn">App token 不對。</p>` + form, 401);
  }
  const wakeToken = randomToken("ltw_");
  await db.prepare("INSERT OR REPLACE INTO muse_config (key, value) VALUES ('wake_token_hash', ?)").bind(await sha256(wakeToken)).run();
  const base = `${url.protocol}//${url.host}`;
  return html(
    `<h2>完成 ✅</h2><p class="warn">這頁關掉後就看不到了，請現在複製到起床 App。</p>` +
      `<div class="box"><b>起床 App → 進階 → 起床訊號</b><br>網址<input readonly value="${esc(base)}" onclick="this.select()">` +
      `<br>起床 token<input readonly value="${esc(wakeToken)}" onclick="this.select()"></div>`,
  );
}

// ───────── 入口：/wake/* ─────────

export async function handleWake(request, env, path, url) {
  const db = env.DB;
  const now = Date.now();
  if (path === "/wake/setup") return handleWakeSetup(request, env, url);

  // 起床 App：送解鎖時間／測試連線
  if (path === "/wake/unlock" || path === "/wake/ping") {
    if (request.method !== "POST") return json({ error: "method not allowed" }, 405);
    if (!(await tokenMatches(db, bearer(request), ["wake_token_hash"]))) return json({ error: "unauthorized" }, 401);
    if (path === "/wake/ping") return json({ ok: true, now: taipeiIso(now) });
    let body = {};
    const text = await request.text();
    if (text.length > 2048) return json({ error: "body too large" }, 413);
    if (text.trim()) {
      try { body = JSON.parse(text); } catch { return json({ error: "bad json" }, 400); }
    }
    const t = parseUnlockTime(body?.unlockedAt, now);
    if (t.error) return json({ error: t.error }, 422);
    const day = await recordUnlock(db, t.ms, now);
    const s = await wakeStatus(db, day, now);
    return json({ ok: true, day, firstUnlockAt: s.firstUnlockAt });
  }

  // Muse／Claude：讀今天解鎖了沒、標記摘要已送
  if (path === "/wake/today" || path === "/wake/summary-sent") {
    if (!(await tokenMatches(db, bearer(request), READER_KEYS))) return json({ error: "unauthorized" }, 401);
    const day = url.searchParams.get("day");
    if (day && !/^\d{4}-\d{2}-\d{2}$/.test(day)) return json({ error: "day 要是 YYYY-MM-DD" }, 400);
    if (path === "/wake/today") {
      if (request.method !== "GET") return json({ error: "method not allowed" }, 405);
      return json(await wakeStatus(db, day, now));
    }
    if (request.method !== "POST") return json({ error: "method not allowed" }, 405);
    const d = day || wakeDay(now);
    const s = await wakeStatus(db, d, now);
    if (!s.unlocked) return json({ error: "這天還沒解鎖", ...s }, 409);
    const already = s.summarySentAt != null;
    if (!already) await db.prepare("UPDATE muse_wake SET summary_sent_at = ? WHERE day = ? AND summary_sent_at IS NULL").bind(now, d).run();
    return json({ ok: true, alreadySent: already, ...(await wakeStatus(db, d, now)) });
  }

  return json({ error: "not found" }, 404);
}

// ───────── MCP 工具（唯讀） ─────────

export const WAKE_TOOLS = [
  {
    name: "lazytodo_wake_status",
    title: "今天幾點起床（起床 App 解鎖時間）",
    description:
      "Read whether the user has unlocked their wake-up alarm (the 起床 app) today, and when. Read-only. " +
      "A day runs from 04:00 to 04:00 Taipei time. Times are Taipei time (+08:00). " +
      "summarySentAt shows whether the morning summary has already been sent today.",
    inputSchema: {
      type: "object",
      properties: { day: { type: "string", description: "哪一天 YYYY-MM-DD（台灣時間，凌晨 4 點換日）；省略＝今天" } },
    },
  },
];

export async function callWakeTool(db, name, args) {
  const day = args?.day;
  if (day != null && day !== "" && !/^\d{4}-\d{2}-\d{2}$/.test(String(day))) {
    return { content: [{ type: "text", text: "day 要是 YYYY-MM-DD" }], isError: true };
  }
  const s = await wakeStatus(db, day || null);
  return { content: [{ type: "text", text: JSON.stringify(s) }] };
}
