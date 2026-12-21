import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { resetSchemaFlagForTests } from "../src/core.js";
import { cleanupSync, SYNC_LIMITS } from "../src/sync.js";
import { fakeD1, fakeR2 } from "./d1.js";

const BASE = "https://muse.example.workers.dev";
let env, app;
const call = (path, { token, body, ...init } = {}) =>
  worker.fetch(new Request(BASE + path, { ...init, headers: { ...(token ? { authorization: `Bearer ${token}` } : {}) }, body: body === undefined ? undefined : body instanceof Uint8Array ? body : JSON.stringify(body) }), env);
const post = (path, token, body) => call(path, { method: "POST", token, body });
const uid = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const rec = (kind, n, data, hash = "a".repeat(16)) => ({ kind, id: uid(n), hash, json: JSON.stringify(data) });

beforeEach(async () => {
  resetSchemaFlagForTests();
  env = { DB: fakeD1(), FILES: fakeR2() };
  app = (await (await call("/setup", { method: "POST" })).text()).match(/lta_[0-9a-f]+/)[0];
});
async function pair() {
  const { code } = await (await post("/api/sync/pair", app, {})).json();
  return (await (await post("/api/sync/pair/claim", null, { code, name: "桌機" })).json()).token;
}
const pull = async (token, since = 0) => (await call(`/api/sync/pull?since=${since}`, { token })).json();

test("手機上傳、電腦分頁下載、只拿有改的", async () => {
  const pc = await pair();
  const many = Array.from({ length: 130 }, (_, i) => rec("todo", i, { title: `待辦${i}` }));
  assert.equal((await post("/api/sync/push", app, { records: many, done: true })).status, 200);
  let since = 0, got = [], pages = 0, r;
  do { r = await pull(pc, since); got.push(...r.records); since = r.next; pages++; } while (r.more);
  assert.equal(got.length, 130);
  assert.equal(new Set(got.map((x) => x.seq)).size, 130);
  assert.equal(pages, 3);
  assert.ok(r.lastPhoneSync);
  // 沒變的重送不會再下載一次
  await post("/api/sync/push", app, { records: many });
  assert.equal((await pull(pc, since)).records.length, 0);
  await post("/api/sync/push", app, { records: [rec("todo", 5, { title: "改過" }, "b".repeat(16))] });
  const d = await pull(pc, since);
  assert.deepEqual(d.records.map((x) => JSON.parse(x.json).title), ["改過"]);
});

test("一次刪很多要確認；刪除會傳到電腦、舊版留著", async () => {
  const pc = await pair();
  await post("/api/sync/push", app, { records: Array.from({ length: 12 }, (_, i) => rec("note", i, { text: "內容" + i })) });
  const { next } = await pull(pc);
  const deletes = Array.from({ length: 10 }, (_, i) => ({ kind: "note", id: uid(i) }));
  const no = await post("/api/sync/push", app, { deletes });
  assert.equal(no.status, 409);
  assert.equal((await no.json()).needConfirm, 10);
  assert.equal((await pull(pc, next)).records.length, 0);
  assert.equal((await post("/api/sync/push", app, { deletes, confirmedDeletes: true })).status, 200);
  const d = await pull(pc, next);
  assert.equal(d.records.length, 10);
  assert.ok(d.records.every((x) => x.deleted && x.json === undefined));
  assert.equal(new Set(d.records.map((x) => x.seq)).size, 10);
  assert.equal(env.DB.raw.prepare("SELECT COUNT(*) n FROM sync_history").get().n, 10);
  assert.equal((await (await call("/api/sync/manifest", { token: app })).json()).records.length, 2);
  // 刪掉後又出現（從最近刪除救回）
  await post("/api/sync/push", app, { records: [rec("note", 0, { text: "內容0" })] });
  assert.equal((await pull(pc, d.next)).records[0].deleted, false);
});

test("很大的筆記放 R2，電腦另外拿", async () => {
  const pc = await pair();
  const big = { text: "分鏡".repeat(60000) };
  await post("/api/sync/push", app, { records: [rec("note", 1, big), rec("note", 2, { text: "小" })] });
  const r = await pull(pc);
  assert.equal(r.records[0].large, true);
  const got = await call(`/api/sync/record?kind=note&id=${uid(1)}`, { token: pc });
  assert.deepEqual(await got.json(), big);
  // 換掉後舊檔 30 天後清掉，新的留著
  await post("/api/sync/push", app, { records: [rec("note", 1, { text: "分鏡".repeat(60001) }, "c".repeat(16))] });
  assert.equal(env.FILES.map.size, 2);
  await cleanupSync(env, Date.now() + 31 * 86400000);
  assert.equal(env.FILES.map.size, 1);
  assert.equal((await call(`/api/sync/record?kind=note&id=${uid(1)}`, { token: pc })).status, 200);
});

test("照片上傳下載、路徑檢查、滿了就擋", async () => {
  const pc = await pair();
  const img = new Uint8Array([1, 2, 3, 4]);
  assert.equal((await call("/api/sync/file/Photos/A-1.jpg", { method: "PUT", token: app, body: img })).status, 200);
  const g = await call("/api/sync/file/Photos/A-1.jpg", { token: pc });
  assert.deepEqual(new Uint8Array(await g.arrayBuffer()), img);
  assert.equal(g.headers.get("content-type"), "image/jpeg");
  assert.equal((await call("/api/sync/file/Photos/A-1.jpg", { method: "PUT", token: pc, body: img })).status, 403);
  for (const p of ["Audio/a.m4a", "Photos/..%2F..%2Fx", "Photos/%2e%2e", "Photos/a/b.jpg"]) {
    assert.ok([400, 404].includes((await call(`/api/sync/file/${p}`, { token: app })).status), p);
  }
  env.DB.raw.prepare("INSERT INTO sync_files VALUES ('Photos/x.jpg', ?, 0)").run(SYNC_LIMITS.maxBytes);
  assert.equal((await call("/api/sync/file/Photos/B.jpg", { method: "PUT", token: app, body: img })).status, 507);
});

test("配對碼：只能用一次、猜 5 次作廢、過期、可停用", async () => {
  const { code } = await (await post("/api/sync/pair", app, {})).json();
  assert.match(code, /^\d{6}$/);
  const wrong = String((Number(code) + 1) % 1000000).padStart(6, "0");
  for (let i = 0; i < 5; i++) assert.equal((await post("/api/sync/pair/claim", null, { code: wrong })).status, 403);
  assert.equal((await post("/api/sync/pair/claim", null, { code })).status, 403);
  const again = await (await post("/api/sync/pair", app, {})).json();
  const ok = await post("/api/sync/pair/claim", null, { code: again.code });
  assert.equal(ok.status, 200);
  const { token, deviceId } = await ok.json();
  assert.equal((await post("/api/sync/pair/claim", null, { code: again.code })).status, 403);
  const third = await (await post("/api/sync/pair", app, {})).json();
  env.DB.raw.prepare("UPDATE sync_pair SET expires_at = 1").run();
  assert.equal((await post("/api/sync/pair/claim", null, { code: third.code })).status, 403);
  // 電腦不能上傳、不能用其他 App API、不能開 MCP
  assert.equal((await post("/api/sync/push", token, { records: [] })).status, 403);
  assert.equal((await call("/api/inbox", { token })).status, 401);
  assert.equal((await post("/mcp", token, {})).status, 401);
  await call(`/api/sync/devices/${deviceId}`, { method: "DELETE", token: app });
  assert.equal((await call("/api/sync/pull", { token })).status, 401);
});

test("電腦的修改進收件匣：重送不重複、同內容可以再送、結果回得來", async () => {
  const pc = await pair();
  const ops = [
    { uid: uid(901), item: { kind: "todo", title: "買電池", due: "2026-12-30" } },
    { uid: uid(902), item: { action: "todo_complete", id: uid(1), expect: { title: "舊的", due: "", evil: "x" } } },
    { uid: uid(903), item: { action: "todo_reopen", id: uid(1) } },
    { uid: uid(904), item: { action: "todo_complete", id: uid(1), expect: { title: "舊的", due: "" } } },
    { uid: uid(905), item: { action: "todo_delete", id: uid(1) } },
    { uid: uid(906), item: { kind: "todo", title: "" } },
    { uid: uid(907), item: { action: "note_edit", id: uid(3), body: "整篇換掉" } },
  ];
  const r = await (await post("/api/sync/ops", pc, { ops })).json();
  assert.deepEqual(r.results.map((x) => !!x.ok), [true, true, true, true, true, false, false]);
  await post("/api/sync/ops", pc, { ops });
  const { items } = await (await call("/api/inbox", { token: app })).json();
  assert.deepEqual(items.map((i) => i.id), [901, 902, 903, 904, 905].map(uid));
  assert.equal(items[0].source, "desktop");
  assert.equal(items[1].targetId, uid(1));
  assert.deepEqual(items[1].expect, { title: "舊的", due: "" });
  assert.equal(items[4].confirm, "delete");
  await post("/api/ack", app, { ids: [uid(901), uid(902)], results: { [uid(902)]: { status: "awaitingConfirm" } } });
  const st = Object.fromEntries((await pull(pc)).ops.map((o) => [o.id, o]));
  assert.equal(st[uid(901)].status, "ok");
  assert.equal(st[uid(902)].status, "awaitingConfirm");
  assert.equal(st[uid(903)].ackedAt, null);
});

test("格式不對整批不寫", async () => {
  for (const bad of [{ kind: "x" }, { id: "../a" }, { hash: "zz" }, { json: "{" }]) {
    const r = await post("/api/sync/push", app, { records: [rec("todo", 1, { a: 1 }), { ...rec("todo", 2, {}), ...bad }] });
    assert.equal(r.status, 400);
  }
  assert.equal((await (await call("/api/sync/manifest", { token: app })).json()).records.length, 0);
});
