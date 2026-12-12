// 按需看整篇筆記（1.3.0）
//
// 平常快照只有每篇前 1000 字、沒有圖。使用者在聊天裡叫 AI 看某一篇時，AI 呼叫 lazytodo_read_note：
//   - 7 天內 App 傳過、而且之後沒改過 → 直接回完整內容（文字＋圖片）。
//   - 還沒傳 → 記下「要看這一篇」（pending），回打開 App 的連結；App 打開（或進背景／背景刷新）時
//     GET /api/note-requests 看到 → 把那一篇匯出成文字＋圖片 → 一張一張 PUT 到 R2 → 最後 PUT manifest 標成 ready。
//   - App 設定關掉、或那篇設成「不給 AI 看」→ App 回 refuse，AI 會看到原因。
// 圖片放 R2（binding FILES，bucket lazytodo-files）的 ondemand/<筆記id>/<版本>/<n>；7 天後由每日排程刪掉。
// 只有 Muse／Claude token 能要求、能讀；給 Claude 的圖直接放在 MCP 回覆裡（不開網址），
// Muse 另外附 30 分鐘就失效的圖片網址（/f/<隨機碼>），以免它不吃 MCP 的圖片格式。

import { json, readSnapshot } from "./core.js";
import { notifyNoteRequest } from "./push.js";

export const NOTE_LIMITS = {
  keepDays: 7,
  pendingMinutes: 30,
  linkMinutes: 30,
  maxImages: 40,
  imageBytes: 5 * 1024 * 1024,
  totalBytes: 30 * 1024 * 1024,
  markdownChars: 200000,
  pageImages: 8,
  pageBytes: 3 * 1024 * 1024,
};

const DAY = 86400000;

export const NOTE_SCHEMA = [
  `CREATE TABLE IF NOT EXISTS muse_note_share (
     note_id TEXT PRIMARY KEY,
     status TEXT NOT NULL,
     requested_by TEXT,
     requested_at INTEGER,
     ready_at INTEGER,
     expires_at INTEGER,
     version TEXT,
     note_updated TEXT,
     manifest TEXT,
     bytes INTEGER NOT NULL DEFAULT 0,
     detail TEXT,
     reads INTEGER NOT NULL DEFAULT 0,
     last_read_by TEXT,
     last_read_at INTEGER
   )`,
  `CREATE TABLE IF NOT EXISTS muse_note_links (token TEXT PRIMARY KEY, r2key TEXT NOT NULL, mime TEXT NOT NULL, expires_at INTEGER NOT NULL)`,
];

const ID_RE = /^[A-Za-z0-9_-]{1,80}$/;
const VERSION_RE = /^[A-Za-z0-9_-]{6,64}$/;
const MIMES = ["image/jpeg", "image/png"];

function r2key(noteId, version, n) { return `ondemand/${noteId}/${version}/${n}`; }

function randomHex(bytes = 24) {
  return [...crypto.getRandomValues(new Uint8Array(bytes))].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function b64(buf) {
  const u8 = new Uint8Array(buf);
  let s = "";
  for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode(...u8.subarray(i, i + 0x8000));
  return btoa(s);
}

async function getShare(db, noteId) {
  return db.prepare("SELECT * FROM muse_note_share WHERE note_id = ?").bind(noteId).first();
}

/** 快照裡找筆記（一般＋收起來的）。 */
function findNote(snap, id) {
  const arr = (k) => (Array.isArray(snap?.[k]) ? snap[k] : []);
  return [...arr("notes"), ...arr("archivedNotes")].find((n) => n?.id != null && String(n.id) === String(id)) || null;
}

async function deletePrefix(bucket, prefix) {
  if (!bucket) return 0;
  let cursor, n = 0;
  do {
    const list = await bucket.list({ prefix, cursor });
    const keys = list.objects.map((o) => o.key);
    if (keys.length) { await bucket.delete(keys); n += keys.length; }
    cursor = list.truncated ? list.cursor : undefined;
  } while (cursor);
  return n;
}

// ───────── MCP 工具 ─────────

export const NOTE_TOOLS = [
  {
    name: "lazytodo_read_note",
    title: "看整篇筆記（含圖片）",
    description:
      "Read one whole note from the user's LazyTodo (金魚腦) app, including photos, screenshots, storyboards, camera plans, PDF pages and the text recognized in them. " +
      "Use it when the user asks you to look at a specific note (the user asking in chat is the permission; no in-app approval needed). Get the id from lazytodo_read_snapshot " +
      "(rich=true notes have images/storyboards the snapshot cannot show). If the app has not uploaded that note yet, this call registers the request and returns " +
      "status=pending with a link: give the link to the user, ask them to tap it to open the app, and call this tool again after they say it's done. " +
      `Uploaded notes stay readable for ${NOTE_LIMITS.keepDays} days. Long notes are split into pages of images (pass page=2, 3…). Do not request notes the user did not ask about.`,
    inputSchema: {
      type: "object",
      properties: {
        id: { type: "string", description: "筆記 id（lazytodo_read_snapshot 的 notes[].id）" },
        page: { type: "integer", minimum: 1, description: "圖片第幾頁，預設 1（文字只在第 1 頁）" },
        images: { type: "boolean", description: "false＝只要文字（含圖裡辨識出的字），預設 true" },
      },
      required: ["id"],
    },
  },
];

function text(t, isError = false) { return { content: [{ type: "text", text: t }], ...(isError ? { isError: true } : {}) }; }

export async function callNoteTool(env, name, args, source, openLinks = {}, origin = "") {
  const db = env.DB;
  const id = typeof args?.id === "string" ? args.id.trim() : "";
  if (!ID_RE.test(id)) return text("id 格式不對，請用 lazytodo_read_snapshot 裡 notes[].id。", true);
  const snap = await readSnapshot(db);
  if (!snap) return text("App 還沒上傳過快照，請使用者先打開金魚腦一次。", true);
  const note = findNote(snap.snapshot, id);
  if (!note) return text(`快照裡沒有 id ${id} 的筆記（可能刪掉了、或快照太舊）。請先 lazytodo_read_snapshot 找 id。`, true);
  const now = Date.now();
  const row = await getShare(db, id);
  const link = openLinks.i ? `[打開金魚腦](${openLinks.i})` : "（請使用者自己打開金魚腦 App）";
  const ready = row && row.status === "ready" && row.expires_at > now && row.manifest;
  const stale = ready && note.updated && row.note_updated && String(note.updated) > String(row.note_updated);

  if (ready) {
    if (stale && row.requested_at == null) {
      // 傳過之後使用者又改了：先給舊版，同時請 App 再傳一次
      await db.prepare("UPDATE muse_note_share SET requested_by = ?, requested_at = ? WHERE note_id = ?").bind(source, now, id).run();
    }
    return serve(env, row, args, source, origin, stale ? `注意：這是 ${row.note_updated} 的版本，使用者之後改過；已請 App 重新上傳，使用者打開 App 後再讀一次會是新的。${link}` : "");
  }
  // 剛被 App 拒絕（30 分鐘內）就直接說原因；更久以前的再要一次（使用者可能已經改了設定）
  if (row && row.status === "refused" && row.ready_at && now - row.ready_at < NOTE_LIMITS.pendingMinutes * 60000) {
    return text(JSON.stringify({ status: "refused", title: note.title ?? "", message: row.detail || "使用者的 App 設定不給 AI 看這篇。" }), true);
  }
  if (row && row.status === "pending" && row.requested_at && now - row.requested_at < NOTE_LIMITS.pendingMinutes * 60000) {
    return text(JSON.stringify({
      status: "pending",
      title: note.title ?? "",
      message: `還在等使用者打開金魚腦上傳「${note.title ?? ""}」。請使用者點連結打開 App（打開就會自動上傳，不用按別的），好了再呼叫一次。`,
      link: openLinks.i ?? null,
    }));
  }
  await db.prepare(
    `INSERT INTO muse_note_share (note_id, status, requested_by, requested_at) VALUES (?, 'pending', ?, ?)
     ON CONFLICT(note_id) DO UPDATE SET status = CASE WHEN status = 'ready' AND expires_at > ? THEN status ELSE 'pending' END,
       requested_by = excluded.requested_by, requested_at = excluded.requested_at`,
  ).bind(id, source, now, now).run();
  // 有設 Bark 就推「Claude 想看《…》」，使用者點了打開 App 就會上傳
  const pushed = await notifyNoteRequest(env, source, note.title);
  const refusedBefore = row && row.status === "refused" ? `（上次被拒絕：${row.detail || "App 設定不給看"}；已重新請求一次）` : "";
  return text(JSON.stringify({
    status: "pending",
    title: note.title ?? "",
    message: `金魚腦還沒上傳「${note.title ?? ""}」${refusedBefore}。${pushed?.ok ? "已推通知到使用者的 iPhone，他點通知就會打開 App；也" : ""}請把下面的連結給使用者，請他點一下打開 App（打開就會自動上傳這一篇），他說好了之後再呼叫一次 lazytodo_read_note。${NOTE_LIMITS.pendingMinutes} 分鐘內沒打開就要重新要求。`,
    link: openLinks.i ?? null,
    markdown: link,
  }));
}

async function serve(env, row, args, source, origin, warning) {
  const db = env.DB;
  let m;
  try { m = JSON.parse(row.manifest); } catch { return text("上傳的內容壞掉了，請再要求一次。", true); }
  const images = Array.isArray(m.images) ? m.images : [];
  const wantImages = args?.images !== false;
  // 分頁：每頁最多 pageImages 張、pageBytes
  const pages = [];
  let cur = [], curBytes = 0;
  for (const im of images) {
    const sz = Number(im.bytes) || 0;
    if (cur.length && (cur.length >= NOTE_LIMITS.pageImages || curBytes + sz > NOTE_LIMITS.pageBytes)) { pages.push(cur); cur = []; curBytes = 0; }
    cur.push(im); curBytes += sz;
  }
  if (cur.length) pages.push(cur);
  const page = Math.max(1, Math.min(Number.isInteger(args?.page) ? args.page : 1, Math.max(1, pages.length)));
  const these = wantImages ? pages[page - 1] || [] : [];
  const now = Date.now();
  await db.prepare("UPDATE muse_note_share SET reads = reads + 1, last_read_by = ?, last_read_at = ? WHERE note_id = ?").bind(source, now, row.note_id).run();

  const head = [
    `# ${m.title || "（無標題）"}`,
    `筆記 id ${row.note_id}｜App 上傳於 ${new Date(row.ready_at).toISOString()}｜看得到到 ${new Date(row.expires_at).toISOString()}｜共 ${images.length} 張圖${pages.length > 1 ? `，分 ${pages.length} 頁（這是第 ${page} 頁` + (these.length ? `：圖 ${these[0].n}–${these[these.length - 1].n}` : "") + "）" : ""}`,
    warning,
    !wantImages && images.length ? "（只要文字：圖片沒附，圖裡辨識出的字在內文 [圖 n] 後面）" : "",
    pages.length > 1 && page < pages.length && wantImages ? `還有圖片：呼叫 lazytodo_read_note(id, page=${page + 1})。` : "",
  ].filter(Boolean).join("\n");
  const content = [];
  if (page === 1) content.push({ type: "text", text: `${head}\n\n${m.markdown || ""}` });
  else content.push({ type: "text", text: head });

  const linkLines = [];
  for (const im of these) {
    const key = r2key(row.note_id, row.version, im.n);
    const obj = env.FILES ? await env.FILES.get(key) : null;
    if (!obj) { content.push({ type: "text", text: `[圖 ${im.n}] 讀不到檔案（可能已過期）` }); continue; }
    const buf = await obj.arrayBuffer();
    const mime = MIMES.includes(im.mime) ? im.mime : "image/jpeg";
    content.push({ type: "text", text: `[圖 ${im.n}]${im.caption ? " " + String(im.caption).slice(0, 300) : ""}` });
    content.push({ type: "image", data: b64(buf), mimeType: mime });
    if (source === "muse" && origin) {
      const token = randomHex(24);
      await db.prepare("INSERT INTO muse_note_links (token, r2key, mime, expires_at) VALUES (?, ?, ?, ?)").bind(token, key, mime, now + NOTE_LIMITS.linkMinutes * 60000).run();
      linkLines.push(`[圖 ${im.n}] ${origin}/f/${token}`);
    }
  }
  if (linkLines.length) content.push({ type: "text", text: `如果上面的圖片看不到，可以開這些網址（${NOTE_LIMITS.linkMinutes} 分鐘內有效，不要分享出去）：\n${linkLines.join("\n")}` });
  return { content };
}

/** 給 lazytodo_read_snapshot：哪些筆記已經傳過、看到幾點。 */
export async function sharedNotes(db) {
  const r = await db.prepare("SELECT note_id, expires_at FROM muse_note_share WHERE status = 'ready' AND expires_at > ?").bind(Date.now()).all();
  return Object.fromEntries((r.results || []).map((x) => [x.note_id, new Date(x.expires_at).toISOString()]));
}

// ───────── App API（已經過 App token 驗證） ─────────

export async function handleNoteApi(request, env, path) {
  const db = env.DB;
  const now = Date.now();

  if (path === "/api/note-requests" && request.method === "GET") {
    const r = await db.prepare(
      "SELECT note_id, requested_by, requested_at FROM muse_note_share WHERE requested_at IS NOT NULL AND requested_at > ? ORDER BY requested_at",
    ).bind(now - NOTE_LIMITS.pendingMinutes * 60000).all();
    return json({
      requests: (r.results || []).map((x) => ({ noteId: x.note_id, requestedBy: x.requested_by, requestedAt: x.requested_at })),
      limits: { maxImages: NOTE_LIMITS.maxImages, imageBytes: NOTE_LIMITS.imageBytes, totalBytes: NOTE_LIMITS.totalBytes, keepDays: NOTE_LIMITS.keepDays },
    });
  }

  if (path === "/api/note-shares" && request.method === "GET") {
    const r = await db.prepare(
      "SELECT note_id, ready_at, expires_at, bytes, reads, last_read_by, last_read_at FROM muse_note_share WHERE status = 'ready' AND expires_at > ? ORDER BY ready_at DESC",
    ).bind(now).all();
    return json({ shares: (r.results || []).map((x) => ({ noteId: x.note_id, readyAt: x.ready_at, expiresAt: x.expires_at, bytes: x.bytes, reads: x.reads, lastReadBy: x.last_read_by, lastReadAt: x.last_read_at })) });
  }

  if (path === "/api/note-content" && request.method === "DELETE") {
    const n = await deletePrefix(env.FILES, "ondemand/");
    await db.prepare("DELETE FROM muse_note_share").run();
    await db.prepare("DELETE FROM muse_note_links").run();
    return json({ ok: true, deletedFiles: n });
  }

  let m = path.match(/^\/api\/note-refuse\/([^/]+)$/);
  if (m && request.method === "POST") {
    const noteId = decodeURIComponent(m[1]);
    if (!ID_RE.test(noteId)) return json({ error: "bad id" }, 400);
    let body = {};
    try { body = await request.json(); } catch {}
    const reason = typeof body?.reason === "string" ? body.reason.slice(0, 200) : "使用者的 App 設定不給 AI 看這篇。";
    await db.prepare(
      `INSERT INTO muse_note_share (note_id, status, ready_at, detail) VALUES (?, 'refused', ?, ?)
       ON CONFLICT(note_id) DO UPDATE SET status = 'refused', requested_at = NULL, ready_at = excluded.ready_at, detail = excluded.detail, manifest = NULL, expires_at = NULL`,
    ).bind(noteId, now, reason).run();
    await deletePrefix(env.FILES, `ondemand/${noteId}/`);
    return json({ ok: true });
  }

  // 一張圖：PUT /api/note-content/<筆記id>/<版本>/<n>
  m = path.match(/^\/api\/note-content\/([^/]+)\/([^/]+)\/(\d{1,3})$/);
  if (m && request.method === "PUT") {
    const [noteId, version, n] = [decodeURIComponent(m[1]), m[2], Number(m[3])];
    if (!ID_RE.test(noteId) || !VERSION_RE.test(version) || n < 1 || n > NOTE_LIMITS.maxImages) return json({ error: "bad path" }, 400);
    if (!env.FILES) return json({ error: "R2 binding FILES is missing" }, 500);
    const mime = (request.headers.get("content-type") || "").split(";")[0].trim();
    if (!MIMES.includes(mime)) return json({ error: "only image/jpeg or image/png" }, 415);
    const buf = await request.arrayBuffer();
    if (!buf.byteLength) return json({ error: "empty" }, 400);
    if (buf.byteLength > NOTE_LIMITS.imageBytes) return json({ error: "image too large" }, 413);
    await env.FILES.put(r2key(noteId, version, n), buf, { httpMetadata: { contentType: mime } });
    return json({ ok: true, bytes: buf.byteLength });
  }

  // 內容說明（最後送）：PUT /api/note-content/<筆記id>/<版本>  {title, updated, markdown, images:[{n, mime, caption}]}
  m = path.match(/^\/api\/note-content\/([^/]+)\/([^/]+)$/);
  if (m && request.method === "PUT") {
    const [noteId, version] = [decodeURIComponent(m[1]), m[2]];
    if (!ID_RE.test(noteId) || !VERSION_RE.test(version)) return json({ error: "bad path" }, 400);
    let body;
    try { body = await request.json(); } catch { return json({ error: "bad json" }, 400); }
    const markdown = typeof body?.markdown === "string" ? body.markdown.slice(0, NOTE_LIMITS.markdownChars) : "";
    const list = Array.isArray(body?.images) ? body.images.slice(0, NOTE_LIMITS.maxImages) : [];
    const images = [];
    let total = 0;
    for (const im of list) {
      const n = Number(im?.n);
      if (!Number.isInteger(n) || n < 1 || n > NOTE_LIMITS.maxImages) continue;
      const head = env.FILES ? await env.FILES.head(r2key(noteId, version, n)) : null;
      if (!head) return json({ error: `image ${n} not uploaded` }, 409);
      total += head.size;
      images.push({ n, mime: MIMES.includes(im.mime) ? im.mime : "image/jpeg", caption: typeof im.caption === "string" ? im.caption.slice(0, 300) : "", bytes: head.size });
    }
    if (total > NOTE_LIMITS.totalBytes) {
      await deletePrefix(env.FILES, `ondemand/${noteId}/${version}/`);
      return json({ error: "too large" }, 413);
    }
    const manifest = JSON.stringify({ title: String(body?.title ?? "").slice(0, 200), markdown, images });
    const old = await getShare(db, noteId);
    const expires = now + NOTE_LIMITS.keepDays * DAY;
    await db.prepare(
      `INSERT INTO muse_note_share (note_id, status, requested_at, ready_at, expires_at, version, note_updated, manifest, bytes, detail)
       VALUES (?, 'ready', NULL, ?, ?, ?, ?, ?, ?, NULL)
       ON CONFLICT(note_id) DO UPDATE SET status = 'ready', requested_at = NULL, ready_at = excluded.ready_at, expires_at = excluded.expires_at,
         version = excluded.version, note_updated = excluded.note_updated, manifest = excluded.manifest, bytes = excluded.bytes, detail = NULL`,
    ).bind(noteId, now, expires, version, typeof body?.updated === "string" ? body.updated.slice(0, 40) : null, manifest, total + markdown.length).run();
    if (old?.version && old.version !== version) await deletePrefix(env.FILES, `ondemand/${noteId}/${old.version}/`);
    return json({ ok: true, expiresAt: expires, images: images.length, bytes: total });
  }

  return null;
}

// ───────── 給 Muse 的短效圖片網址 ─────────

export async function handleFile(env, token) {
  if (!/^[0-9a-f]{48}$/.test(token)) return new Response("not found", { status: 404 });
  const row = await env.DB.prepare("SELECT r2key, mime, expires_at FROM muse_note_links WHERE token = ?").bind(token).first();
  if (!row || row.expires_at < Date.now() || !env.FILES) return new Response("not found", { status: 404 });
  const obj = await env.FILES.get(row.r2key);
  if (!obj) return new Response("not found", { status: 404 });
  return new Response(obj.body, { headers: { "content-type": row.mime, "cache-control": "private, no-store", "x-robots-tag": "noindex" } });
}

// ───────── 每日排程：清過期 ─────────

export async function cleanupNotes(env, now = Date.now()) {
  const db = env.DB;
  const expired = await db.prepare("SELECT note_id FROM muse_note_share WHERE status = 'ready' AND expires_at <= ?").bind(now).all();
  let files = 0;
  for (const r of expired.results || []) files += await deletePrefix(env.FILES, `ondemand/${r.note_id}/`);
  await db.prepare("DELETE FROM muse_note_share WHERE (status = 'ready' AND expires_at <= ?) OR (status != 'ready' AND COALESCE(requested_at, ready_at, 0) < ?)").bind(now, now - DAY).run();
  await db.prepare("DELETE FROM muse_note_links WHERE expires_at < ?").bind(now).run();
  // 保險：R2 裡超過保存天數＋1 天還在的（例如 D1 紀錄被清掉）也刪
  if (env.FILES) {
    let cursor;
    do {
      const list = await env.FILES.list({ prefix: "ondemand/", cursor });
      const old = list.objects.filter((o) => o.uploaded && new Date(o.uploaded).getTime() < now - (NOTE_LIMITS.keepDays + 1) * DAY).map((o) => o.key);
      if (old.length) { await env.FILES.delete(old); files += old.length; }
      cursor = list.truncated ? list.cursor : undefined;
    } while (cursor);
  }
  return { files };
}
