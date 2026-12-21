// Bark 推播中心（1.4.0）
//
// 使用者的 iPhone 裝 Bark App，金鑰存在這個 Worker 的密鑰 BARK_KEY（Cloudflare 後台設定，不在 repo 裡）。
// 所有推播都經過 sendPush()：
//   - 收件人固定是 BARK_KEY，呼叫的人不能指定別的裝置。
//   - 點了打開的連結只認白名單（自己 App 的 scheme、Feather、自己的 Worker、自己的 GitHub）。
//   - 每個來源各自限頻率；同樣內容 10 分鐘內只推一次；全部加起來每天有上限。
//   - 金鑰用 POST 放在內容裡（網址裡沒有），錯誤訊息只回狀態碼，任何回覆都不含金鑰。
//   - 一律加密（使用者要求「全部開加密」）：用 BARK_ENC_KEY 做 AES-GCM（Bark App 的加密設定），Bark 伺服器看不到內容。
//     沒設或格式不對就不推（不會退回明文）。其他 App 經過這裡也一樣，不用各自處理。
//   - D1 只記時間、來源、內容雜湊、結果，留 14 天，不存通知文字。
//   - 沒設 BARK_KEY／BARK_ENC_KEY、或設了 PUSH_OFF，全部安靜跳過。
//
// 來源（source）：
//   ai        Claude／Muse 用 lazytodo_push 主動推（使用者叫它推的）
//   lazytodo  金魚腦自動通知（AI 寫入後叫你匯入、Claude 想看筆記、收件匣太久沒匯入）
//   release   新版本發佈到 Feather（feather-source Worker 透過 PushHub 通知）
//   app:<名>  其他 App 的 Worker 透過 Service Binding（PushHub.notify）推，例如 app:imbroke、app:shiftpay、app:ufc

import { OPEN_TARGETS } from "./open.js";

export const PUSH_LIMITS = {
  title: 60, // 顯示成副標題；通知的大標題固定是 App 名字
  body: 300,
  dedupMinutes: 10,
  keepDays: 14,
  totalPerDay: 80,
  perSource: {
    ai: { hour: 10, day: 40 },
    lazytodo: { hour: 10, day: 40 },
    release: { hour: 15, day: 30 },
    app: { hour: 10, day: 30 }, // 每個 app:<名> 各自一份
  },
};

export const PUSH_SCHEMA = [
  `CREATE TABLE IF NOT EXISTS muse_push (
     id INTEGER PRIMARY KEY AUTOINCREMENT,
     source TEXT NOT NULL,
     fp TEXT NOT NULL,
     status TEXT NOT NULL,
     created_at INTEGER NOT NULL
   )`,
  `CREATE INDEX IF NOT EXISTS muse_push_src ON muse_push (source, created_at)`,
  `CREATE TABLE IF NOT EXISTS muse_push_release (tag TEXT PRIMARY KEY, seen_at INTEGER NOT NULL)`,
  // 各 App 的圖示：feather-source 每次通報新版本時順便帶來（Release 裡的 feather-icon.png），用名字查
  `CREATE TABLE IF NOT EXISTS muse_push_icon (name TEXT PRIMARY KEY, icon TEXT NOT NULL, updated_at INTEGER NOT NULL)`,
];

/**
 * 推播用的 App 身分：通知的大標題＝App 名字、頭像＝App 圖示、每個 App 一個分組。
 * key 是 PushHub.notify 的 app、也是 lazytodo_push 的 app。
 */
// 圖示放在這個 repo（public）的 muse-bridge/icons/，256px，Bark 用 raw.githubusercontent.com 下載。
const ICON_BASE = "https://raw.githubusercontent.com/mrhaibaoseal-lang/lazy-todo-ios/main/muse-bridge/icons/";
export const PUSH_APPS = {
  lazytodo: { name: "金魚腦", schemes: ["lazytodo"], codes: ["i", "t"], icon: ICON_BASE + "lazytodo.png" },
  feather: { name: "Feather", schemes: ["feather"], codes: ["f"], icon: ICON_BASE + "feather.png" },
  shiftpay: { name: "打工薪水帳", schemes: ["shiftpay"], codes: ["s"], icon: ICON_BASE + "shiftpay.png" },
  imbroke: { name: "ImbrokeAF", schemes: ["imbrokeaf"], codes: ["b"], icon: ICON_BASE + "imbroke.png" },
};

/** 從要打開的連結猜是哪個 App（猜不到就是金魚腦）。 */
export function appForOpen(open) {
  const s = typeof open === "string" ? open.trim() : "";
  const scheme = (s.match(/^([a-z][a-z0-9+.-]*):\/\//i)?.[1] || "").toLowerCase();
  for (const [k, a] of Object.entries(PUSH_APPS)) if (a.codes.includes(s) || a.schemes.includes(scheme)) return k;
  return "lazytodo";
}

/** 圖示網址只收自己的 GitHub、自己的 Worker。 */
export function checkIcon(icon) {
  if (typeof icon !== "string" || !icon) return null;
  let u;
  try { u = new URL(icon); } catch { return null; }
  if (u.protocol !== "https:" || u.username || u.password || u.port) return null;
  const h = u.hostname.toLowerCase();
  const p = u.pathname;
  if ((h === "github.com" || h === "raw.githubusercontent.com") && p.startsWith("/mrhaibaoseal-lang/")) return u.toString();
  if (h.endsWith(".mr-haibaoseal.workers.dev")) return u.toString();
  return null;
}

async function iconFor(db, name, fallback) {
  try {
    const row = await db.prepare("SELECT icon FROM muse_push_icon WHERE name = ?").bind(name).first();
    if (row?.icon) return row.icon;
  } catch { /* 表還沒建 */ }
  return fallback || null;
}

let pushSchemaReady = false;
export function resetPushSchemaFlagForTests() { pushSchemaReady = false; }
export async function ensurePushSchema(db) {
  if (pushSchemaReady) return;
  for (const sql of PUSH_SCHEMA) await db.prepare(sql).run();
  pushSchemaReady = true;
}

const BARK_SERVER = "https://api.day.app";

/** 取金鑰：允許使用者整串網址貼進來（https://api.day.app/<金鑰>/…），只留金鑰本身。 */
export function barkKey(env) {
  let s = typeof env?.BARK_KEY === "string" ? env.BARK_KEY.trim() : "";
  const m = s.match(/^https?:\/\/[^/]+\/([A-Za-z0-9]+)(?:[/?#]|$)/);
  if (m) s = m[1];
  return /^[A-Za-z0-9]{8,64}$/.test(s) ? s : null;
}

/** 加密金鑰：Bark 加密設定 AES-128（16 字）或 AES-256（32 字），模式 GCM。不合格就不加密。 */
export function encKey(env) {
  const s = typeof env?.BARK_ENC_KEY === "string" ? env.BARK_ENC_KEY.trim() : "";
  return s.length === 16 || s.length === 32 ? s : null;
}

/** 金鑰、加密金鑰都設好了，而且沒關掉。 */
export function pushReady(env) {
  return !!(barkKey(env) && encKey(env) && !pushOff(env));
}

function pushOff(env) {
  const v = typeof env?.PUSH_OFF === "string" ? env.PUSH_OFF.trim().toLowerCase() : "";
  return v !== "" && v !== "0" && v !== "false";
}

// ───────── 連結白名單 ─────────

const LAZYTODO_PATHS = /^lazytodo:\/\/(inbox|today|todos|quick|class|backup|calendar(\/\d{4}-\d{2}-\d{2})?|note\/[A-Za-z0-9_-]{1,80})$/;
/** 其他自己的 App 的 scheme（從 PUSH_APPS 來）。新 App 要能被點開就加進 PUSH_APPS（或用 PUSH_EXTRA_SCHEMES 變數，逗號分隔）。 */
const APP_SCHEMES = () => Object.values(PUSH_APPS).flatMap((a) => a.schemes).filter((x) => x !== "lazytodo");
const SAFE_PATH = /^[A-Za-z0-9._~\/-]{0,120}(\?[A-Za-z0-9._~=&%-]{0,200})?$/;

/**
 * 檢查點了要打開的連結，回傳可以用的網址或 null。
 * 可以是代號（i t f s b，同 lazytodo_open_link）、lazytodo:// 幾個固定頁面、白名單 App 的 scheme、
 * 自己的 workers.dev 網址、自己的 GitHub。
 */
export function checkOpen(open, env) {
  if (open == null || open === "") return { url: null };
  if (typeof open !== "string") return { error: "open 要是字串" };
  const s = open.trim();
  if (Object.hasOwn(OPEN_TARGETS, s)) return { url: OPEN_TARGETS[s].url };
  if (s.startsWith("lazytodo://")) return LAZYTODO_PATHS.test(s) ? { url: s } : { error: `金魚腦只能開 inbox、today、todos、backup、calendar/日期、note/<id>：${s}` };
  const m = s.match(/^([a-z][a-z0-9+.-]{1,30}):\/\/(.*)$/i);
  if (!m) return { error: "連結格式不對" };
  const scheme = m[1].toLowerCase();
  const rest = m[2];
  const extra = String(env?.PUSH_EXTRA_SCHEMES || "").split(",").map((x) => x.trim().toLowerCase()).filter((x) => /^[a-z][a-z0-9+.-]{1,30}$/.test(x));
  if (scheme === "https") {
    let u;
    try { u = new URL(s); } catch { return { error: "網址格式不對" }; }
    if (u.username || u.password || u.port) return { error: "網址不能帶帳號密碼或連接埠" };
    const host = u.hostname.toLowerCase();
    if (host.endsWith(".mr-haibaoseal.workers.dev")) return { url: u.toString() };
    if (host === "github.com" && u.pathname.startsWith("/mrhaibaoseal-lang/")) return { url: u.toString() };
    return { error: `這個網站不在白名單：${host}` };
  }
  if (scheme === "http" || scheme === "javascript" || scheme === "data" || scheme === "file") return { error: "不允許這種連結" };
  if (!APP_SCHEMES().includes(scheme) && !extra.includes(scheme)) return { error: `不在白名單的 App：${scheme}://` };
  if (!SAFE_PATH.test(rest)) return { error: "連結裡有不允許的字元" };
  return { url: `${scheme}://${rest}` };
}

// ───────── 小工具 ─────────

async function sha256hex(text) {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function clip(s, n) {
  const t = String(s ?? "").replace(/\s+/g, " ").trim();
  return t.length > n ? t.slice(0, n - 1) + "…" : t;
}

const IV_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
function randomIv() {
  // Bark 的 IV 是 12 個字元（直接當位元組用），每則隨機
  return [...crypto.getRandomValues(new Uint8Array(12))].map((b) => IV_CHARS[b % IV_CHARS.length]).join("");
}

function b64(u8) {
  let s = "";
  for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode(...u8.subarray(i, i + 0x8000));
  return btoa(s);
}

/** AES-GCM 加密，輸出 base64(密文＋16 位元組 tag)，跟 Bark App（CryptoSwift GCM combined）一樣。 */
export async function encryptPayload(keyText, ivText, obj) {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", enc.encode(keyText), { name: "AES-GCM" }, false, ["encrypt"]);
  const out = await crypto.subtle.encrypt({ name: "AES-GCM", iv: enc.encode(ivText) }, key, enc.encode(JSON.stringify(obj)));
  return b64(new Uint8Array(out));
}

function bucketOf(source) {
  return source.startsWith("app:") ? PUSH_LIMITS.perSource.app : PUSH_LIMITS.perSource[source] || PUSH_LIMITS.perSource.app;
}

const SOURCE_RE = /^(ai|lazytodo|release|app:[a-z0-9-]{2,20})$/;

/**
 * 送一則推播。msg：{ source, title, body?, open?, urgent?, app?, appName?, icon?, id? }
 * 通知長相：大標題＝App 名字（旁邊是 App 圖示）、副標題＝title、內容＝body；每個 App 一個分組。
 * 回 { status: "sent" | "duplicate" | "limited" | "off" | "invalid" | "failed", message, ok }
 * 永遠不丟例外（推播失敗不該讓呼叫的工具失敗）。
 */
export async function sendPush(env, msg, fetchImpl = fetch) {
  try {
    const source = String(msg?.source || "");
    if (!SOURCE_RE.test(source)) return res("invalid", "來源不對");
    const title = clip(msg?.title, PUSH_LIMITS.title);
    const body = clip(msg?.body, PUSH_LIMITS.body);
    if (!title) return res("invalid", "title 不能空白");
    const o = checkOpen(msg?.open, env);
    if (o.error) return res("invalid", o.error);
    const key = barkKey(env);
    const ek = encKey(env);
    if (!key || !ek || pushOff(env)) {
      return res("off", !key ? "還沒設定 Bark（Worker 沒有 BARK_KEY），沒有推" : !ek ? "還沒設定加密金鑰（BARK_ENC_KEY），為了安全一律不推明文" : "推播已關閉（PUSH_OFF）");
    }
    const db = env.DB;
    if (!db) return res("failed", "沒有資料庫");
    await ensurePushSchema(db);

    const now = Date.now();
    const fp = await sha256hex(JSON.stringify([source, title, body, o.url || ""]));
    const dup = await db
      .prepare("SELECT id FROM muse_push WHERE fp = ? AND status = 'sent' AND created_at > ? LIMIT 1")
      .bind(fp, now - PUSH_LIMITS.dedupMinutes * 60000).first();
    if (dup) return res("duplicate", `${PUSH_LIMITS.dedupMinutes} 分鐘內推過一樣的，沒有再推`);

    const lim = bucketOf(source);
    const count = async (where, since, ...b) =>
      (await db.prepare(`SELECT COUNT(*) AS n FROM muse_push WHERE ${where} AND status IN ('sent','failed') AND created_at > ?`).bind(...b, since).first())?.n ?? 0;
    if ((await count("source = ?", now - 3600000, source)) >= lim.hour) return limited(db, source, fp, now, `每小時最多 ${lim.hour} 則`);
    if ((await count("source = ?", now - 86400000, source)) >= lim.day) return limited(db, source, fp, now, `每天最多 ${lim.day} 則`);
    if ((await count("1 = 1", now - 86400000)) >= PUSH_LIMITS.totalPerDay) return limited(db, source, fp, now, `全部加起來每天最多 ${PUSH_LIMITS.totalPerDay} 則`);

    const appKey = typeof msg?.app === "string" && PUSH_APPS[msg.app] ? msg.app : null;
    const appName = clip(msg?.appName || (appKey ? PUSH_APPS[appKey].name : "") || defaultGroup(source), 30);
    // 圖示：呼叫的人指定的 → PUSH_APPS 內建的 → feather-source 通報新版本時學到的（用 App 名字對）
    const icon = checkIcon(msg?.icon) || (appKey ? PUSH_APPS[appKey].icon : null) || await iconFor(db, appName, null);
    const group = appName;
    const level = msg?.urgent ? "timeSensitive" : "active";
    const payload = { device_key: key, level, group };
    if (typeof msg?.id === "string" && /^[A-Za-z0-9_-]{1,64}$/.test(msg.id)) payload.id = msg.id; // 同 id 會蓋掉上一則
    {
      const iv = randomIv();
      // Bark 解密後整包換掉 userInfo，所以 level、icon、url 都要放在密文裡
      payload.ciphertext = await encryptPayload(ek, iv, {
        title: appName, subtitle: title, body: body || " ", group, level,
        ...(icon ? { icon } : {}), ...(o.url ? { url: o.url } : {}),
      });
      payload.iv = iv;
    }

    let status = "failed", detail = "";
    try {
      const r = await fetchImpl(`${(env.BARK_SERVER || BARK_SERVER).replace(/\/+$/, "")}/push`, {
        method: "POST",
        headers: { "content-type": "application/json; charset=utf-8" },
        body: JSON.stringify(payload),
      });
      let code = r.status;
      try { const j = await r.json(); if (typeof j?.code === "number") code = j.code; } catch { /* 不是 JSON */ }
      if (r.ok && code === 200) status = "sent";
      else detail = `Bark 回應 ${code}${code === 400 ? "（金鑰可能不對，請重新複製 Bark 首頁的金鑰）" : ""}`;
    } catch {
      detail = "連不到 Bark 伺服器";
    }
    await db.prepare("INSERT INTO muse_push (source, fp, status, created_at) VALUES (?, ?, ?, ?)").bind(source, fp, status, now).run();
    return status === "sent" ? res("sent", "已推到使用者的 iPhone（加密）") : res("failed", detail);
  } catch (e) {
    return res("failed", "推播時發生錯誤");
  }
}

function res(status, message) { return { status, ok: status === "sent", message }; }

async function limited(db, source, fp, now, why) {
  await db.prepare("INSERT INTO muse_push (source, fp, status, created_at) VALUES (?, ?, 'limited', ?)").bind(source, fp, now).run();
  return res("limited", `超過推播次數上限（${why}），這則沒有推`);
}

function defaultGroup(source) {
  if (source.startsWith("app:")) return source.slice(4);
  return "金魚腦";
}

/** 每日排程：清掉 14 天前的紀錄。 */
export async function cleanupPush(env) {
  if (!env?.DB) return;
  await ensurePushSchema(env.DB);
  await env.DB.prepare("DELETE FROM muse_push WHERE created_at < ?").bind(Date.now() - PUSH_LIMITS.keepDays * 86400000).run();
}

/** 更新說明取第一行有意義的（跳過「Merge pull request #…」「Merge branch …」）。 */
function firstNoteLine(notes) {
  return String(notes || "").split("\n").map((l) => l.trim()).find((l) => l && !/^Merge (pull request|branch)\b/i.test(l)) || "";
}

// ───────── 新版本發佈（feather-source Worker 透過 PushHub.releases 傳來） ─────────

/**
 * apps：[{ repo, tag, name, version, build, notes?, icon? }]（每個 App 最新一版；repo＋tag 當作唯一鍵）。
 * 第一次（表是空的）只記下來不推，避免一次跳十幾則；之後新的 tag 才推。
 */
export async function notifyReleases(env, apps, fetchImpl = fetch) {
  const db = env?.DB;
  if (!db || !Array.isArray(apps)) return { pushed: 0, seen: 0 };
  await ensurePushSchema(db);
  const list = apps
    .map((a) => ({ ...a, key: `${a?.repo || ""}@${a?.tag}` }))
    .filter((a) => typeof a.tag === "string" && /^[A-Za-z0-9._\/@-]{2,200}$/.test(a.key))
    .slice(0, 50);
  const first = !(await db.prepare("SELECT tag FROM muse_push_release LIMIT 1").first());
  let pushed = 0, seen = 0;
  const now = Date.now();
  // 記下各 App 的圖示（有變才寫）
  for (const a of list) {
    const icon = checkIcon(a.icon);
    const name = typeof a.name === "string" ? a.name.trim().slice(0, 30) : "";
    if (!icon || !name) continue;
    const old = await db.prepare("SELECT icon FROM muse_push_icon WHERE name = ?").bind(name).first();
    if (old?.icon !== icon) {
      await db.prepare("INSERT INTO muse_push_icon (name, icon, updated_at) VALUES (?, ?, ?) ON CONFLICT(name) DO UPDATE SET icon = excluded.icon, updated_at = excluded.updated_at")
        .bind(name, icon, now).run();
    }
  }
  for (const a of list) {
    const known = await db.prepare("SELECT tag FROM muse_push_release WHERE tag = ?").bind(a.key).first();
    if (known) continue;
    await db.prepare("INSERT OR IGNORE INTO muse_push_release (tag, seen_at) VALUES (?, ?)").bind(a.key, now).run();
    seen++;
    if (first) continue;
    const ver = [a.version, a.build ? `(${a.build})` : ""].filter(Boolean).join(" ");
    // 金魚腦：點了先開金魚腦自動備份，備份好再帶去 Feather（使用者要求「每次更新都先備份」）
    const lazy = a.repo === "lazy-todo-ios";
    const r = await sendPush(env, {
      source: "release",
      appName: clip(a.name || "App", 30),
      icon: a.icon,
      title: `${ver} 可以更新了`.trim(),
      body: lazy
        ? clip(["點這則會先自動備份，再帶你去 Feather 更新", firstNoteLine(a.notes)].filter(Boolean).join("。"), 160)
        : clip(firstNoteLine(a.notes), 120) || "點了打開 Feather 更新",
      open: lazy ? "lazytodo://backup" : "feather://",
    }, fetchImpl);
    if (r.ok) pushed++;
  }
  return { pushed, seen, first };
}

// ───────── 金魚腦自動通知 ─────────

const WHO = { claude: "Claude", muse: "Muse", desktop: "電腦版" };

/** 金魚腦目前台灣時間幾點（0–23）。 */
export function taipeiHour(ms) {
  return new Date(ms + 8 * 3600000).getUTCHours();
}

/**
 * 功能 1：AI 寫進收件匣之後，推「收件匣有 N 件，點了匯入」。
 * 用固定 id，新的一則會蓋掉舊的，不會一直疊。
 */
export async function notifyInbox(env, caller, fetchImpl = fetch) {
  const db = env?.DB;
  if (!db || !pushReady(env)) return null;
  const rows = (await db.prepare("SELECT title FROM muse_inbox WHERE acked_at IS NULL ORDER BY created_at DESC LIMIT 4").all()).results || [];
  const total = (await db.prepare("SELECT COUNT(*) AS n FROM muse_inbox WHERE acked_at IS NULL").first())?.n ?? 0;
  if (!total) return null;
  const names = rows.slice(0, 3).map((r) => clip(r.title, 20)).join("、");
  return sendPush(env, {
    source: "lazytodo",
    app: "lazytodo",
    id: "lazytodo-inbox",
    title: caller === "desktop" ? `電腦版改了東西，有 ${total} 件等手機收下` : `${WHO[caller] || "AI"} 幫你寫了東西，收件匣有 ${total} 件`,
    body: `${names}${total > 3 ? " 等" : ""}。點了打開金魚腦匯入`,
    open: "i",
  }, fetchImpl);
}

/** 功能 2：AI 要看某篇筆記、App 還沒上傳時，推「Claude 想看《…》」。 */
export async function notifyNoteRequest(env, caller, title, fetchImpl = fetch) {
  if (!pushReady(env)) return null;
  return sendPush(env, {
    source: "lazytodo",
    app: "lazytodo",
    title: `${WHO[caller] || "AI"} 想看《${clip(title || "筆記", 24)}》`,
    body: "點了打開金魚腦，會自動上傳這一篇",
    open: "i",
  }, fetchImpl);
}

export const STALE_HOURS = 2;

/**
 * 功能 3：收件匣有東西超過 2 小時還沒匯入，催一次（每批只催一次；半夜 0–8 點不催，等早上）。
 * 排程每 30 分鐘跑一次。
 */
export async function remindStaleInbox(env, now = Date.now(), fetchImpl = fetch) {
  const db = env?.DB;
  if (!db || !pushReady(env)) return null;
  const h = taipeiHour(now);
  if (h < 8) return null;
  const marker = Number((await db.prepare("SELECT value FROM muse_config WHERE key = 'push_stale_upto'").first())?.value || 0);
  const row = await db
    .prepare("SELECT COUNT(*) AS n, MAX(created_at) AS last FROM muse_inbox WHERE acked_at IS NULL AND created_at < ? AND created_at > ?")
    .bind(now - STALE_HOURS * 3600000, marker).first();
  if (!row?.n) return null;
  const total = (await db.prepare("SELECT COUNT(*) AS n FROM muse_inbox WHERE acked_at IS NULL").first())?.n ?? row.n;
  const r = await sendPush(env, {
    source: "lazytodo",
    app: "lazytodo",
    id: "lazytodo-inbox",
    title: `還有 ${total} 件等你匯入金魚腦`,
    body: "AI 或電腦版送來的東西還在收件匣，點了打開金魚腦",
    open: "i",
  }, fetchImpl);
  if (r.status !== "failed") {
    await db.prepare("INSERT INTO muse_config (key, value) VALUES ('push_stale_upto', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value")
      .bind(String(row.last)).run();
  }
  return r;
}
