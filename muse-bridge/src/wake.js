// 起床 App 的「解鎖訊號」
//
// 起床 App 掃 QR／NFC 解除鬧鐘成功 → POST /wake/unlock（事件 ID、解鎖時間、日期）。
// Muse 的輪詢腳本每分鐘 GET /wake/today，看到 unlocked=true 且 eventId 是新的，就叫醒 Muse 推今日摘要。
//
// 兩把權杖，都在 /wake/setup 用 LazyTodo 的 App token 換（只顯示一次，D1 只存雜湊）：
//   - 寫入權杖 ltw_…：給起床 App，只能送解鎖事件，讀不到任何東西。
//   - 讀取權杖 ltr_…：給 Muse，只能讀解鎖狀態，不能寫入或改任何東西（也進不了 /mcp 和 /api）。
//
// 一天一列，只存時間戳和事件 ID（UUID），留 14 天。
// 「一天」以台灣時間（Asia/Taipei）凌晨 4:00 換日：半夜 1 點測試鬧鐘算前一天，Muse 不會一早就推。
// 同一天解鎖多次是冪等的：eventId、unlockedAt 都是當天第一次那筆，不會變，Muse 只推一次。
// 測試事件另外存（day = "test"），不影響真正的今天。

const DAY_START_HOUR = 4; // 台灣時間 04:00 換日
const KEEP_DAYS = 14;
const TZ_MS = 8 * 3600 * 1000;
const MAX_EVENT_IDS = 20;
const TEST_DAY = "test";

let wakeSchemaReady = false;
export function resetWakeSchemaFlagForTests() { wakeSchemaReady = false; }

async function ensureWakeSchema(db) {
  if (wakeSchemaReady) return;
  await db
    .prepare(
      `CREATE TABLE IF NOT EXISTS muse_wake (
         day TEXT PRIMARY KEY,
         date TEXT NOT NULL,
         first_event_id TEXT NOT NULL,
         first_unlock_at INTEGER NOT NULL,
         last_unlock_at INTEGER NOT NULL,
         unlock_count INTEGER NOT NULL DEFAULT 1,
         event_ids TEXT NOT NULL DEFAULT '[]',
         received_at INTEGER NOT NULL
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

const WRITE_KEYS = ["wake_write_token_hash"];
// Muse 用專用讀取權杖；Claude 的連接權杖（PR #28）也可以讀。
const READ_KEYS = ["wake_read_token_hash", "claude_token_hash"];

// ───────── 時間 ─────────

/** 這個時間點屬於哪一天（Asia/Taipei，凌晨 4 點換日）。 */
export function wakeDay(ms) {
  return new Date(ms + TZ_MS - DAY_START_HOUR * 3600 * 1000).toISOString().slice(0, 10);
}

/** 毫秒 → 台灣時間 ISO 8601，例如 2026-12-11T07:42:10+08:00。 */
export function taipeiIso(ms) {
  return ms == null ? null : new Date(ms + TZ_MS).toISOString().slice(0, 19) + "+08:00";
}

/** unlockedAt 要是帶時區的 ISO 8601（也收毫秒數字）。不給＝現在。 */
export function parseUnlockTime(v, nowMs) {
  let ms;
  if (v == null || v === "") ms = nowMs;
  else if (typeof v === "number" && Number.isFinite(v)) ms = Math.round(v);
  else if (typeof v === "string" && /(Z|[+-]\d{2}:?\d{2})$/.test(v.trim())) ms = Date.parse(v.trim());
  else return { error: "unlockedAt 要是帶時區的 ISO 8601，例如 2026-12-11T07:42:10+08:00" };
  if (!Number.isFinite(ms)) return { error: "unlockedAt 看不懂" };
  if (ms > nowMs + 5 * 60 * 1000) return { error: "unlockedAt 在未來" };
  if (ms < nowMs - 36 * 3600 * 1000) return { error: "unlockedAt 太舊（超過 36 小時）" };
  return { ms };
}

const EVENT_ID = /^[A-Za-z0-9-]{8,64}$/;

function rowToStatus(date, row, nowMs, test) {
  return {
    timezone: "Asia/Taipei",
    date,
    dayStartsAt: `${date}T0${DAY_START_HOUR}:00:00+08:00`,
    unlocked: !!row,
    eventId: row?.first_event_id ?? null,
    unlockedAt: taipeiIso(row?.first_unlock_at ?? null),
    lastUnlockedAt: taipeiIso(row?.last_unlock_at ?? null),
    unlockCount: row?.unlock_count ?? 0,
    test,
    now: taipeiIso(nowMs),
  };
}

/** 讀狀態。test=true 讀最近一筆測試事件。 */
export async function wakeStatus(db, { date = null, test = false } = {}, nowMs = Date.now()) {
  await ensureWakeSchema(db);
  if (test) {
    const row = await db.prepare("SELECT * FROM muse_wake WHERE day = ?").bind(TEST_DAY).first();
    return rowToStatus(row?.date ?? wakeDay(nowMs), row, nowMs, true);
  }
  const d = date || wakeDay(nowMs);
  const row = await db.prepare("SELECT * FROM muse_wake WHERE day = ?").bind(d).first();
  return rowToStatus(d, row, nowMs, false);
}

/** 記一筆解鎖事件。回傳 { day, duplicate }。 */
async function recordUnlock(db, { eventId, ms, test }, nowMs) {
  await ensureWakeSchema(db);
  const date = wakeDay(ms);
  const key = test ? TEST_DAY : date;
  if (test) {
    // 測試事件：每次覆蓋，讓 Muse 的腳本可以一直重測
    await db
      .prepare(
        "INSERT OR REPLACE INTO muse_wake (day, date, first_event_id, first_unlock_at, last_unlock_at, unlock_count, event_ids, received_at) VALUES (?, ?, ?, ?, ?, 1, ?, ?)",
      )
      .bind(key, date, eventId, ms, ms, JSON.stringify([eventId]), nowMs)
      .run();
    return { date, duplicate: false };
  }
  const row = await db.prepare("SELECT * FROM muse_wake WHERE day = ?").bind(key).first();
  if (!row) {
    const r = await db
      .prepare(
        "INSERT OR IGNORE INTO muse_wake (day, date, first_event_id, first_unlock_at, last_unlock_at, unlock_count, event_ids, received_at) VALUES (?, ?, ?, ?, ?, 1, ?, ?)",
      )
      .bind(key, date, eventId, ms, ms, JSON.stringify([eventId]), nowMs)
      .run();
    if (r.meta?.changes === 1) {
      await prune(db, nowMs);
      return { date, duplicate: false };
    }
    return recordUnlock(db, { eventId, ms, test }, nowMs); // 同時有另一筆先寫進去了
  }
  let ids = [];
  try { ids = JSON.parse(row.event_ids || "[]"); } catch { ids = []; }
  if (ids.includes(eventId)) return { date, duplicate: true }; // 起床 App 重送同一筆
  ids = [...ids, eventId].slice(-MAX_EVENT_IDS);
  // 冪等：當天第一筆收到的 eventId 永遠不變，Muse 只會推一次。
  // 時間取最早的（離線補送的較早那筆，只更正 unlockedAt）。
  await db
    .prepare(
      "UPDATE muse_wake SET first_unlock_at = MIN(first_unlock_at, ?), last_unlock_at = MAX(last_unlock_at, ?), unlock_count = unlock_count + 1, event_ids = ? WHERE day = ?",
    )
    .bind(ms, ms, JSON.stringify(ids), key)
    .run();
  return { date, duplicate: false };
}

async function prune(db, nowMs) {
  const cutoff = new Date(nowMs + TZ_MS);
  cutoff.setUTCDate(cutoff.getUTCDate() - KEEP_DAYS);
  await db.prepare("DELETE FROM muse_wake WHERE day <> ? AND day < ?").bind(TEST_DAY, cutoff.toISOString().slice(0, 10)).run();
}

// ───────── /wake/setup：用 App token 換寫入、讀取兩把權杖 ─────────

async function handleWakeSetup(request, env, url) {
  const db = env.DB;
  if (!(await getConfig(db, "app_token_hash"))) {
    return html(`<h2>還沒設定 LazyTodo 橋接</h2><p>請先打開 <a href="/setup" style="color:#f90">/setup</a> 產生 token。</p>`, 409);
  }
  const form =
    `<h2>起床 × Muse 連接</h2><p>貼上 LazyTodo 的 <b>App token</b>（lta_ 開頭），換兩把起床專用權杖：</p>` +
    `<ul><li><b>寫入權杖</b>（ltw_）給起床 App，只能送解鎖事件。</li><li><b>讀取權杖</b>（ltr_）給 Muse，只能讀解鎖狀態。</li></ul>` +
    `<p class="warn">重新產生會讓舊的兩把都失效，起床 App 和 Muse 都要換新的。</p>` +
    `<form method="post"><input name="appToken" type="password" autocomplete="off" placeholder="lta_…"><br><br><button>產生權杖</button></form>`;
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
  const writeToken = randomToken("ltw_");
  const readToken = randomToken("ltr_");
  await db.prepare("INSERT OR REPLACE INTO muse_config (key, value) VALUES ('wake_write_token_hash', ?)").bind(await sha256(writeToken)).run();
  await db.prepare("INSERT OR REPLACE INTO muse_config (key, value) VALUES ('wake_read_token_hash', ?)").bind(await sha256(readToken)).run();
  const base = `${url.protocol}//${url.host}`;
  return html(
    `<h2>完成 ✅</h2><p class="warn">這頁關掉後就看不到了，請現在複製。權杖不要貼在聊天裡。</p>` +
      `<div class="box"><b>① 起床 App → 進階 → 起床訊號</b><br>網址<input readonly value="${esc(base)}" onclick="this.select()">` +
      `<br>寫入權杖<input readonly value="${esc(writeToken)}" onclick="this.select()"></div>` +
      `<div class="box"><b>② Muse 的輪詢腳本</b>（用 Muse 的安全輸入框貼）<br>讀取網址<input readonly value="${esc(base)}/wake/today" onclick="this.select()">` +
      `<br>讀取權杖<input readonly value="${esc(readToken)}" onclick="this.select()"></div>`,
  );
}

// ───────── 入口：/wake/* ─────────

export async function handleWake(request, env, path, url) {
  const db = env.DB;
  const now = Date.now();
  if (path === "/wake/setup") return handleWakeSetup(request, env, url);

  // 起床 App：送解鎖事件（含測試事件）
  if (path === "/wake/unlock") {
    if (request.method !== "POST") return json({ error: "method not allowed" }, 405);
    if (!(await tokenMatches(db, bearer(request), WRITE_KEYS))) return json({ error: "unauthorized" }, 401);
    const text = await request.text();
    if (text.length > 2048) return json({ error: "body too large" }, 413);
    let body;
    try { body = JSON.parse(text || "{}"); } catch { return json({ error: "bad json" }, 400); }
    const eventId = typeof body?.eventId === "string" ? body.eventId.trim() : "";
    if (!EVENT_ID.test(eventId)) return json({ error: "eventId 要是 8–64 個英數字或 -（例如 UUID）" }, 422);
    const t = parseUnlockTime(body?.unlockedAt, now);
    if (t.error) return json({ error: t.error }, 422);
    const test = body?.test === true;
    const r = await recordUnlock(db, { eventId, ms: t.ms, test }, now);
    const s = await wakeStatus(db, { date: r.date, test }, now);
    return json({ ok: true, duplicate: r.duplicate, ...s });
  }

  // Muse：讀解鎖狀態（唯讀）
  if (path === "/wake/today") {
    if (request.method !== "GET") return json({ error: "method not allowed" }, 405);
    if (!(await tokenMatches(db, bearer(request), READ_KEYS))) return json({ error: "unauthorized" }, 401);
    const date = url.searchParams.get("date");
    if (date && !/^\d{4}-\d{2}-\d{2}$/.test(date)) return json({ error: "date 要是 YYYY-MM-DD" }, 400);
    const test = url.searchParams.get("test") === "1";
    return json(await wakeStatus(db, { date, test }, now));
  }

  return json({ error: "not found" }, 404);
}

// ───────── MCP 工具（唯讀，給在聊天裡問「我今天幾點起床」） ─────────

export const WAKE_TOOLS = [
  {
    name: "lazytodo_wake_status",
    title: "今天幾點起床（起床 App 解鎖時間）",
    description:
      "Read whether the user has unlocked their wake-up alarm (the 起床 app) today, and when. Read-only. " +
      "A day runs from 04:00 to 04:00 Asia/Taipei. Times are ISO 8601 with +08:00.",
    inputSchema: {
      type: "object",
      properties: { date: { type: "string", description: "哪一天 YYYY-MM-DD（Asia/Taipei，凌晨 4 點換日）；省略＝今天" } },
    },
  },
];

export async function callWakeTool(db, name, args) {
  const date = args?.date;
  if (date != null && date !== "" && !/^\d{4}-\d{2}-\d{2}$/.test(String(date))) {
    return { content: [{ type: "text", text: "date 要是 YYYY-MM-DD" }], isError: true };
  }
  const s = await wakeStatus(db, { date: date || null });
  return { content: [{ type: "text", text: JSON.stringify(s) }] };
}
