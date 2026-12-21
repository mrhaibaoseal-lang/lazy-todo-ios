// 電腦版同步（1.6.0）：手機單向上傳全部內容 → 電腦下載來看；電腦的新增／修改走現有收件匣，手機打開時才套用。
// 格式與流程的說明在 repo 的 docs/desktop-sync.md，手機（Swift）和電腦（C#）都照那份寫，改這裡要一起改。
//
// 權杖：手機用 App token（lta_）；電腦用配對碼換來的 ltd_（D1 只存雜湊，手機可以隨時停用）。
// D1 免費版一次請求最多 50 個查詢，所以整批用 json_each 一次寫，不要逐筆跑。
import { json, sha256, checkAppToken, bearer, randomToken, validateInboxItem, validateAction, ACTIONS, LIMITS, CONFIRM_ACTIONS } from "./core.js";
import { notifyInbox } from "./push.js";

export const SYNC_KINDS = ["drawer", "list", "note", "todo", "project", "expense", "gear", "gearkit", "prompt", "template"];
export const SYNC_LIMITS = {
  pushRecords: 200,
  pushBytes: 20 * 1024 * 1024,
  /** 單筆超過這麼大改放 R2（D1 一列最多 2 MB） */
  inlineBytes: 200 * 1024,
  pullRecords: 60,
  /** 一次刪超過這麼多要使用者在手機上確認過 */
  deletesWithoutConfirm: 9,
  historyDays: 30,
  /** 同一筆連續改，舊版本最多每 10 分鐘留一份 */
  historyGapMs: 10 * 60000,
  fileBytes: 90 * 1024 * 1024,
  warnBytes: 9e9,
  maxBytes: 9.9e9,
  pairMinutes: 10,
  pairTries: 5,
  ops: 50,
};
export const FILE_FOLDERS = ["Photos", "PDFs", "Icons"];
const DAY = 86400000;

const SYNC_SCHEMA = [
  `CREATE TABLE IF NOT EXISTS sync_records (
     kind TEXT NOT NULL, id TEXT NOT NULL,
     seq INTEGER NOT NULL, hash TEXT NOT NULL,
     json TEXT, blob TEXT,
     deleted INTEGER NOT NULL DEFAULT 0, updated_at INTEGER NOT NULL,
     PRIMARY KEY (kind, id)
   )`,
  `CREATE INDEX IF NOT EXISTS sync_records_seq ON sync_records (seq)`,
  `CREATE TABLE IF NOT EXISTS sync_history (
     kind TEXT NOT NULL, id TEXT NOT NULL, seq INTEGER NOT NULL,
     json TEXT, blob TEXT, saved_at INTEGER NOT NULL,
     PRIMARY KEY (kind, id, seq)
   )`,
  `CREATE TABLE IF NOT EXISTS sync_files (path TEXT PRIMARY KEY, size INTEGER NOT NULL, updated_at INTEGER NOT NULL)`,
  `CREATE TABLE IF NOT EXISTS sync_devices (id TEXT PRIMARY KEY, name TEXT NOT NULL, token_hash TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL, last_seen INTEGER)`,
  `CREATE TABLE IF NOT EXISTS sync_pair (id INTEGER PRIMARY KEY CHECK (id = 1), code_hash TEXT NOT NULL, expires_at INTEGER NOT NULL, tries INTEGER NOT NULL)`,
];
const readyFor = new WeakSet();
async function ensureSyncSchema(db) {
  if (readyFor.has(db)) return;
  for (const sql of SYNC_SCHEMA) await db.prepare(sql).run();
  readyFor.add(db);
}

const ID = /^[A-Za-z0-9-]{8,64}$/;
const HASH = /^[a-f0-9]{16,64}$/;
/** 檔名：不收路徑、.. 和奇怪字元。 */
const FILE_NAME = /^[A-Za-z0-9_][A-Za-z0-9_.-]{0,199}$/;

async function deviceFor(db, token) {
  if (!token || !token.startsWith("ltd_")) return null;
  return db.prepare("SELECT id, name, last_seen FROM sync_devices WHERE token_hash = ?").bind(await sha256(token)).first();
}

const setConfig = (db, key, value) =>
  db.prepare("INSERT INTO muse_config (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value").bind(key, String(value)).run();
const getNumber = async (db, key) => Number((await db.prepare("SELECT value FROM muse_config WHERE key = ?").bind(key).first())?.value || 0);

/** /api/sync/*。沒有對到路徑回 null。 */
export async function handleSync(request, env, path, url) {
  const db = env.DB;
  if (path !== "/api/sync" && !path.startsWith("/api/sync/")) return null;
  await ensureSyncSchema(db);
  const route = `${request.method} ${path.slice("/api/sync".length)}`;

  // 唯一不用權杖的：電腦拿 6 位數配對碼來換自己的權杖
  if (route === "POST /pair/claim") return claimPair(request, db);

  const token = bearer(request);
  const isPhone = await checkAppToken(db, token);
  const device = isPhone ? null : await deviceFor(db, token);
  if (!isPhone && !device) return json({ error: "unauthorized" }, 401);
  if (device && Date.now() - (device.last_seen || 0) > 5 * 60000) {
    await db.prepare("UPDATE sync_devices SET last_seen = ? WHERE id = ?").bind(Date.now(), device.id).run();
  }

  // 兩邊都能讀
  if (route === "GET /pull") return pull(db, url, device);
  if (route === "GET /status") return status(db);
  if (path.startsWith("/api/sync/file/")) {
    const rel = decodeURIComponent(path.slice("/api/sync/file/".length));
    const [folder, name, extra] = rel.split("/");
    if (extra !== undefined || !FILE_FOLDERS.includes(folder) || !FILE_NAME.test(name || "")) return json({ error: "bad path" }, 400);
    if (request.method === "GET") return getR2(env, `sync/files/${folder}/${name}`);
    if (request.method === "PUT" && isPhone) return putFile(request, env, `${folder}/${name}`);
  }
  if (route === "GET /record") {
    const kind = url.searchParams.get("kind"), id = url.searchParams.get("id");
    const row = await db.prepare("SELECT blob FROM sync_records WHERE kind = ? AND id = ?").bind(kind, id).first();
    return row?.blob ? getR2(env, row.blob) : json({ error: "not found" }, 404);
  }

  if (device) {
    if (route === "POST /ops") return desktopOps(request, env, device);
    return json({ error: "forbidden" }, 403);
  }

  // 以下只有手機
  switch (route) {
    case "POST /push": return push(request, env);
    case "GET /manifest": {
      const { results } = await db.prepare("SELECT kind, id, hash FROM sync_records WHERE deleted = 0").all();
      return json({ records: results || [] });
    }
    case "GET /files": {
      const { results } = await db.prepare("SELECT path, size FROM sync_files").all();
      return json({ files: results || [] });
    }
    case "POST /pair": return makePair(db);
    case "GET /devices": {
      const { results } = await db.prepare("SELECT id, name, created_at AS createdAt, last_seen AS lastSeen FROM sync_devices ORDER BY created_at").all();
      return json({ devices: results || [] });
    }
  }
  const m = path.match(/^\/api\/sync\/devices\/([A-Za-z0-9-]+)$/);
  if (m && request.method === "DELETE") {
    await db.prepare("DELETE FROM sync_devices WHERE id = ?").bind(m[1]).run();
    return json({ ok: true });
  }
  return json({ error: "not found" }, 404);
}

// ───────── 手機上傳 ─────────

async function push(request, env) {
  const db = env.DB;
  const text = await request.text();
  if (text.length > SYNC_LIMITS.pushBytes) return json({ error: "too large" }, 413);
  let body;
  try { body = JSON.parse(text); } catch { return json({ error: "bad json" }, 400); }
  const records = Array.isArray(body?.records) ? body.records : [];
  const deletes = Array.isArray(body?.deletes) ? body.deletes : [];
  if (records.length > SYNC_LIMITS.pushRecords || deletes.length > 2000) return json({ error: "too many" }, 413);
  // 整批先檢查完才寫：有一筆不對就全部不動
  for (const r of records) {
    if (!SYNC_KINDS.includes(r?.kind) || !ID.test(r?.id || "") || !HASH.test(r?.hash || "") || typeof r.json !== "string") return json({ error: "bad record" }, 400);
    try { if (typeof JSON.parse(r.json) !== "object") throw 0; } catch { return json({ error: `bad record json: ${r.kind} ${r.id}` }, 400); }
  }
  for (const d of deletes) if (!SYNC_KINDS.includes(d?.kind) || !ID.test(d?.id || "")) return json({ error: "bad delete" }, 400);
  // 手機資料庫壞掉或變空時，不能把雲端也清掉
  if (deletes.length > SYNC_LIMITS.deletesWithoutConfirm && body.confirmedDeletes !== true) {
    return json({ error: "too many deletes", needConfirm: deletes.length }, 409);
  }

  const now = Date.now();
  if (records.length) {
    const rows = [];
    for (const r of records) {
      if (r.json.length * 3 > SYNC_LIMITS.inlineBytes && new TextEncoder().encode(r.json).length > SYNC_LIMITS.inlineBytes) {
        const key = `sync/records/${r.kind}/${r.id}/${r.hash}`;
        await env.FILES.put(key, new TextEncoder().encode(r.json), { httpMetadata: { contentType: "application/json; charset=utf-8" } });
        rows.push({ kind: r.kind, id: r.id, hash: r.hash, json: null, blob: key });
      } else rows.push({ kind: r.kind, id: r.id, hash: r.hash, json: r.json, blob: null });
    }
    // 分批，單一參數不要超過 D1 的 2 MB
    for (const part of chunks(rows, 1_200_000)) {
      await keepHistory(db, part, now);
      await db.prepare(
        `INSERT INTO sync_records (kind, id, seq, hash, json, blob, deleted, updated_at)
         SELECT j.value ->> 'kind', j.value ->> 'id', (SELECT COALESCE(MAX(seq), 0) FROM sync_records) + j.key + 1,
                j.value ->> 'hash', j.value ->> 'json', j.value ->> 'blob', 0, ?1
         FROM json_each(?2) j WHERE true
         ON CONFLICT (kind, id) DO UPDATE SET seq = excluded.seq, hash = excluded.hash, json = excluded.json, blob = excluded.blob,
           deleted = 0, updated_at = excluded.updated_at
         WHERE sync_records.hash <> excluded.hash OR sync_records.deleted = 1`,
      ).bind(now, JSON.stringify(part)).run();
    }
  }
  if (deletes.length) {
    const keys = deletes.map((d) => ({ kind: d.kind, id: d.id, hash: "" }));
    await keepHistory(db, keys, now, true);
    await db.prepare(
      `UPDATE sync_records SET deleted = 1, json = NULL, blob = NULL, hash = '', updated_at = ?1,
         seq = (SELECT MAX(seq) FROM sync_records) + (SELECT j.key + 1 FROM json_each(?2) j WHERE j.value ->> 'kind' = sync_records.kind AND j.value ->> 'id' = sync_records.id LIMIT 1)
       WHERE deleted = 0 AND EXISTS (SELECT 1 FROM json_each(?2) j WHERE j.value ->> 'kind' = sync_records.kind AND j.value ->> 'id' = sync_records.id)`,
    ).bind(now, JSON.stringify(keys)).run();
  }
  // done＝這一輪全部送完（沒有東西要送也要報到，電腦靠它知道手機上次同步的時間）
  if (body.done === true) await setConfig(db, "sync_last_push", now);
  return json({ ok: true, serverTime: now });
}

/** 蓋掉之前留舊版（30 天）。刪除一定留；一般修改同一筆每 10 分鐘最多留一份。 */
function keepHistory(db, rows, now, always = false) {
  const keys = rows.map((r) => ({ kind: r.kind, id: r.id, hash: r.hash }));
  return db.prepare(
    `INSERT OR IGNORE INTO sync_history (kind, id, seq, json, blob, saved_at)
     SELECT r.kind, r.id, r.seq, r.json, r.blob, ?1
     FROM json_each(?2) j JOIN sync_records r ON r.kind = j.value ->> 'kind' AND r.id = j.value ->> 'id'
     WHERE r.deleted = 0 AND r.hash <> j.value ->> 'hash'
       AND (?3 = 1 OR NOT EXISTS (SELECT 1 FROM sync_history h WHERE h.kind = r.kind AND h.id = r.id AND h.saved_at > ?1 - ?4))`,
  ).bind(now, JSON.stringify(keys), always ? 1 : 0, SYNC_LIMITS.historyGapMs).run();
}

function* chunks(rows, maxChars) {
  let part = [], size = 0;
  for (const r of rows) {
    const n = (r.json?.length ?? 0) * 2 + 200;
    if (part.length && size + n > maxChars) { yield part; part = []; size = 0; }
    part.push(r); size += n;
  }
  if (part.length) yield part;
}

async function usedBytes(db) {
  return (await db.prepare("SELECT COALESCE(SUM(size), 0) AS n FROM sync_files").first())?.n ?? 0;
}

async function putFile(request, env, path) {
  const db = env.DB;
  const size = Number(request.headers.get("content-length") || 0);
  if (size > SYNC_LIMITS.fileBytes) return json({ error: "too large" }, 413);
  const used = await usedBytes(db);
  if (used + size > SYNC_LIMITS.maxBytes) return json({ error: "storage full", used }, 507);
  const buf = await request.arrayBuffer();
  if (!buf.byteLength || buf.byteLength > SYNC_LIMITS.fileBytes) return json({ error: "bad size" }, 400);
  const ext = path.split(".").pop().toLowerCase();
  const type = { jpg: "image/jpeg", jpeg: "image/jpeg", png: "image/png", pdf: "application/pdf" }[ext] || "application/octet-stream";
  await env.FILES.put(`sync/files/${path}`, buf, { httpMetadata: { contentType: type } });
  await db.prepare("INSERT INTO sync_files (path, size, updated_at) VALUES (?, ?, ?) ON CONFLICT(path) DO UPDATE SET size = excluded.size, updated_at = excluded.updated_at")
    .bind(path, buf.byteLength, Date.now()).run();
  return json({ ok: true, used: used + buf.byteLength, warn: used + buf.byteLength > SYNC_LIMITS.warnBytes });
}

async function getR2(env, key) {
  const o = await env.FILES?.get(key);
  if (!o) return json({ error: "not found" }, 404);
  const ext = key.split(".").pop().toLowerCase();
  const type = { jpg: "image/jpeg", jpeg: "image/jpeg", png: "image/png", pdf: "application/pdf" }[ext] || (key.startsWith("sync/records/") ? "application/json; charset=utf-8" : "application/octet-stream");
  return new Response(o.body, { headers: { "content-type": type, "cache-control": "private, max-age=86400", "x-content-type-options": "nosniff" } });
}

// ───────── 下載 ─────────

async function status(db) {
  const c = await db.prepare("SELECT COUNT(*) AS n, COALESCE(MAX(seq), 0) AS seq FROM sync_records").first();
  return json({
    ok: true, seq: c?.seq ?? 0, records: c?.n ?? 0,
    lastPhoneSync: (await getNumber(db, "sync_last_push")) || null,
    fileBytes: await usedBytes(db), warnBytes: SYNC_LIMITS.warnBytes, maxBytes: SYNC_LIMITS.maxBytes,
  });
}

async function pull(db, url, device) {
  const since = Math.max(0, Number(url.searchParams.get("since")) || 0);
  const { results } = await db
    .prepare("SELECT kind, id, seq, hash, deleted, json, blob FROM sync_records WHERE seq > ? ORDER BY seq LIMIT ?")
    .bind(since, SYNC_LIMITS.pullRecords + 1).all();
  const more = results.length > SYNC_LIMITS.pullRecords;
  const rows = results.slice(0, SYNC_LIMITS.pullRecords);
  const out = {
    records: rows.map((r) => ({ kind: r.kind, id: r.id, seq: r.seq, hash: r.hash, deleted: !!r.deleted, ...(r.blob ? { large: true } : r.deleted ? {} : { json: r.json }) })),
    next: rows.length ? rows[rows.length - 1].seq : since,
    more,
    lastPhoneSync: (await getNumber(db, "sync_last_push")) || null,
  };
  // 電腦送出的修改處理到哪了（最後一頁才附）
  if (device && !more) {
    const ops = await db.prepare("SELECT id, acked_at, result FROM muse_inbox WHERE source = 'desktop' AND (acked_at IS NULL OR acked_at > ?) ORDER BY created_at DESC LIMIT 500")
      .bind(Date.now() - 7 * DAY).all();
    out.ops = (ops.results || []).map((o) => {
      let r = null;
      try { r = o.result ? JSON.parse(o.result) : null; } catch { /* 舊格式 */ }
      return { id: o.id, ackedAt: o.acked_at ?? null, ...(o.acked_at ? { status: r?.status ?? "ok", ...(r?.detail ? { detail: r.detail } : {}) } : {}) };
    });
  }
  return json(out);
}

// ───────── 電腦送出修改（進收件匣） ─────────

/**
 * body: { ops: [{ uid, item: {...} }] }。item 和 lazytodo_add／lazytodo_change 的一筆相同，修改動作另外可以帶 expect。
 * uid 由電腦產生（UUID）就是收件匣 id：斷線重送同一個 uid 不會重複。不做「10 分鐘內容相同」的防重，因為使用者可能勾了又取消又勾。
 */
async function desktopOps(request, env, device) {
  const db = env.DB;
  let body;
  try { body = await request.json(); } catch { return json({ error: "bad json" }, 400); }
  const ops = Array.isArray(body?.ops) ? body.ops : [];
  if (!ops.length || ops.length > SYNC_LIMITS.ops) return json({ error: `ops 要 1–${SYNC_LIMITS.ops} 筆` }, 400);
  const pending = (await db.prepare("SELECT COUNT(*) AS n FROM muse_inbox WHERE acked_at IS NULL").first())?.n ?? 0;
  if (pending + ops.length > LIMITS.pending) return json({ error: "手機太久沒打開，等待套用的修改已經滿了" }, 429);

  const now = Date.now();
  const rows = [], results = [];
  let soon = false;
  const limit = taipeiDay(now + DAY);
  ops.forEach((op, i) => {
    if (!ID.test(op?.uid || "")) { results.push({ uid: op?.uid ?? null, error: "uid 不對" }); return; }
    const isAction = !!op.item?.action;
    const v = isAction ? validateAction(op.item) : validateInboxItem(op.item);
    if (v.error) { results.push({ uid: op.uid, error: v.error }); return; }
    let kind = "action", title, payload;
    if (isAction) {
      if (v.item.action === "note_edit" && v.item.body != null) { results.push({ uid: op.uid, error: "電腦版還不能整篇換掉筆記內容" }); return; }
      title = ACTIONS[v.item.action];
      payload = { ...v.item };
      const expect = cleanExpect(op.item.expect);
      if (expect) payload.expect = expect;
      if (CONFIRM_ACTIONS.includes(v.item.action)) payload.confirm = "delete";
    } else {
      ({ kind, title, ...payload } = v.item);
    }
    const due = v.item.due || v.item.date;
    if ((kind === "todo" || v.item.action === "todo_edit") && due && due.slice(0, 10) <= limit) soon = true;
    // 同一批照順序套用
    rows.push({ id: op.uid, kind, title, payload: JSON.stringify(payload), at: now + i });
    results.push({ uid: op.uid, ok: true });
  });
  let inserted = 0;
  if (rows.length) {
    const r = await db.prepare(
      `INSERT OR IGNORE INTO muse_inbox (id, kind, title, payload, source, created_at)
       SELECT j.value ->> 'id', j.value ->> 'kind', j.value ->> 'title', j.value ->> 'payload', 'desktop', j.value ->> 'at' FROM json_each(?) j`,
    ).bind(JSON.stringify(rows)).run();
    inserted = r.meta?.changes ?? 0;
  }
  // 今天或明天到期的才推 Bark：手機沒打開就不會跳提醒
  if (soon && inserted) { try { await notifyInbox(env, "desktop"); } catch { /* 推播失敗不影響 */ } }
  return json({ ok: true, results });
}

function cleanExpect(e) {
  if (!e || typeof e !== "object" || Array.isArray(e)) return null;
  const out = {};
  for (const k of ["title", "due", "date", "name", "start", "deadline"]) if (typeof e[k] === "string") out[k] = e[k].slice(0, LIMITS.body);
  return Object.keys(out).length ? out : null;
}

function taipeiDay(ms) {
  return new Date(ms + 8 * 3600000).toISOString().slice(0, 10);
}

// ───────── 配對 ─────────

async function makePair(db) {
  // 拒絕取樣，讓每個 6 位數機率一樣
  let n;
  do { n = crypto.getRandomValues(new Uint32Array(1))[0]; } while (n >= 4294000000);
  const code = String(n % 1000000).padStart(6, "0");
  const expiresAt = Date.now() + SYNC_LIMITS.pairMinutes * 60000;
  await db.prepare("INSERT INTO sync_pair (id, code_hash, expires_at, tries) VALUES (1, ?, ?, 0) ON CONFLICT(id) DO UPDATE SET code_hash = excluded.code_hash, expires_at = excluded.expires_at, tries = 0")
    .bind(await sha256(`pair:${code}`), expiresAt).run();
  return json({ code, expiresAt });
}

async function claimPair(request, db) {
  let body;
  try { body = await request.json(); } catch { return json({ error: "bad json" }, 400); }
  const code = String(body?.code ?? "").replace(/\D/g, "");
  const bad = () => json({ error: "配對碼不對或已經過期，請在手機重新產生" }, 403);
  if (code.length !== 6) return bad();
  // 先扣次數再比對，猜 5 次就作廢
  const t = await db.prepare("UPDATE sync_pair SET tries = tries + 1 WHERE id = 1 AND tries < ? AND expires_at > ?").bind(SYNC_LIMITS.pairTries, Date.now()).run();
  if (!t.meta?.changes) return bad();
  // 刪得掉才算配對成功：同一組碼只能用一次
  const used = await db.prepare("DELETE FROM sync_pair WHERE id = 1 AND code_hash = ?").bind(await sha256(`pair:${code}`)).run();
  if (!used.meta?.changes) return bad();
  const token = randomToken("ltd_");
  const id = crypto.randomUUID();
  const name = String(body?.name ?? "").trim().slice(0, 60) || "電腦";
  await db.prepare("INSERT INTO sync_devices (id, name, token_hash, created_at, last_seen) VALUES (?, ?, ?, ?, ?)").bind(id, name, await sha256(token), Date.now(), Date.now()).run();
  return json({ token, deviceId: id });
}

/** 每天一次：清掉超過 30 天的舊版本和它們在 R2 的檔案。 */
export async function cleanupSync(env, now = Date.now()) {
  const db = env.DB;
  await ensureSyncSchema(db);
  const before = now - SYNC_LIMITS.historyDays * DAY;
  const { results } = await db.prepare(
    `SELECT DISTINCT blob FROM sync_history h WHERE saved_at < ?1 AND blob IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM sync_records r WHERE r.blob = h.blob)
       AND NOT EXISTS (SELECT 1 FROM sync_history k WHERE k.blob = h.blob AND k.saved_at >= ?1) LIMIT 1000`,
  ).bind(before).all();
  const keys = (results || []).map((r) => r.blob);
  if (keys.length) await env.FILES.delete(keys);
  await db.prepare("DELETE FROM sync_history WHERE saved_at < ?").bind(before).run();
}
