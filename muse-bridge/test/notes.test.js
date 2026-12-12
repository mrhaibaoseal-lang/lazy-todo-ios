import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { resetSchemaFlagForTests, TOOLS } from "../src/core.js";
import { cleanupNotes, NOTE_LIMITS } from "../src/notes.js";
import { fakeD1, fakeR2 } from "./d1.js";

const BASE = "https://muse.example.workers.dev";
let env;
beforeEach(() => {
  resetSchemaFlagForTests();
  env = { DB: fakeD1(), FILES: fakeR2(), OPEN_SECRET: "testsecret1234567890" };
});
const call = (path, init = {}) => worker.fetch(new Request(BASE + path, init), env);
async function setup() {
  const page = await (await call("/setup", { method: "POST" })).text();
  return { app: page.match(/lta_[0-9a-f]+/)[0], muse: page.match(/ltm_[0-9a-f]+/)[0] };
}
const auth = (t) => ({ authorization: `Bearer ${t}` });
async function tool(token, name, args) {
  const r = await call("/mcp", { method: "POST", headers: { "content-type": "application/json", ...auth(token) }, body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } }) });
  return (await r.json()).result;
}
async function snapshot(app, notes) {
  await call("/api/snapshot", { method: "PUT", headers: auth(app), body: JSON.stringify({ notes }) });
}
const IMG = new Uint8Array([0xff, 0xd8, 0xff, 1, 2, 3, 4, 5]);
async function upload(app, id, version, n = 2, updated = "2026-12-12T10:00:00") {
  for (let i = 1; i <= n; i++) {
    const r = await call(`/api/note-content/${id}/${version}/${i}`, { method: "PUT", headers: { ...auth(app), "content-type": "image/jpeg" }, body: IMG });
    assert.equal(r.status, 200);
  }
  return call(`/api/note-content/${id}/${version}`, {
    method: "PUT", headers: auth(app),
    body: JSON.stringify({ title: "分鏡", updated, markdown: "## 第一場\n[圖 1] 遠景", images: Array.from({ length: n }, (_, i) => ({ n: i + 1, mime: "image/jpeg", caption: `第 ${i + 1} 格` })) }),
  });
}

test("工具有列出來", () => {
  assert.ok(TOOLS.some((t) => t.name === "lazytodo_read_note"));
});

test("沒傳過 → pending＋打開連結 → App 看到要求 → 上傳 → 讀得到文字和圖", async () => {
  const { app, muse } = await setup();
  await snapshot(app, [{ id: "n1", title: "分鏡", updated: "2026-12-12T10:00:00", rich: true }]);
  const first = await tool(muse, "lazytodo_read_note", { id: "n1" });
  const j = JSON.parse(first.content[0].text);
  assert.equal(j.status, "pending");
  assert.match(j.link, /\/o\/testsecret1234567890\/i$/);
  // 再叫一次還是 pending、不重複建
  assert.equal(JSON.parse((await tool(muse, "lazytodo_read_note", { id: "n1" })).content[0].text).status, "pending");
  const reqs = await (await call("/api/note-requests", { headers: auth(app) })).json();
  assert.deepEqual(reqs.requests.map((r) => [r.noteId, r.requestedBy]), [["n1", "muse"]]);
  assert.equal((await upload(app, "n1", "ver001")).status, 200);
  assert.equal((await (await call("/api/note-requests", { headers: auth(app) })).json()).requests.length, 0);
  const got = await tool(muse, "lazytodo_read_note", { id: "n1" });
  assert.match(got.content[0].text, /# 分鏡/);
  assert.match(got.content[0].text, /第一場/);
  const imgs = got.content.filter((c) => c.type === "image");
  assert.equal(imgs.length, 2);
  assert.equal(Buffer.from(imgs[0].data, "base64").length, IMG.length);
  // Muse 另外有短效網址，開得到
  const link = got.content.at(-1).text.match(/\/f\/([0-9a-f]{48})/)[1];
  const f = await call(`/f/${link}`);
  assert.equal(f.status, 200);
  assert.equal(f.headers.get("content-type"), "image/jpeg");
  assert.equal((await call(`/f/${"0".repeat(48)}`)).status, 404);
  // 只要文字
  const textOnly = await tool(muse, "lazytodo_read_note", { id: "n1", images: false });
  assert.equal(textOnly.content.filter((c) => c.type === "image").length, 0);
  // 快照標出已傳
  const snap = JSON.parse((await tool(muse, "lazytodo_read_snapshot", { section: "notes" })).content[0].text);
  assert.ok(snap.notes[0].aiShared);
});

test("快照裡沒有的 id、亂寫的 id 都拒絕", async () => {
  const { app, muse } = await setup();
  await snapshot(app, [{ id: "n1", title: "a" }]);
  assert.equal((await tool(muse, "lazytodo_read_note", { id: "zz" })).isError, true);
  assert.equal((await tool(muse, "lazytodo_read_note", { id: "../x" })).isError, true);
});

test("沒 App token 不能上傳；非圖片、太大都拒絕；圖沒傳完 manifest 409", async () => {
  const { app, muse } = await setup();
  assert.equal((await call("/api/note-content/n1/ver001/1", { method: "PUT", headers: { ...auth(muse), "content-type": "image/jpeg" }, body: IMG })).status, 401);
  assert.equal((await call("/api/note-content/n1/ver001/1", { method: "PUT", headers: { ...auth(app), "content-type": "text/html" }, body: "x" })).status, 415);
  const big = new Uint8Array(NOTE_LIMITS.imageBytes + 1);
  assert.equal((await call("/api/note-content/n1/ver001/1", { method: "PUT", headers: { ...auth(app), "content-type": "image/jpeg" }, body: big })).status, 413);
  const r = await call("/api/note-content/n1/ver001", { method: "PUT", headers: auth(app), body: JSON.stringify({ title: "x", markdown: "", images: [{ n: 1 }] }) });
  assert.equal(r.status, 409);
});

test("App 拒絕 → AI 看到原因", async () => {
  const { app, muse } = await setup();
  await snapshot(app, [{ id: "n1", title: "日記" }]);
  await tool(muse, "lazytodo_read_note", { id: "n1" });
  await call("/api/note-refuse/n1", { method: "POST", headers: auth(app), body: JSON.stringify({ reason: "這篇設定為不給 AI 看" }) });
  const r = await tool(muse, "lazytodo_read_note", { id: "n1" });
  assert.equal(r.isError, true);
  assert.match(r.content[0].text, /不給 AI 看/);
});

test("傳過之後又改了 → 先給舊版並重新請求；重傳新版會刪掉舊版檔案", async () => {
  const { app, muse } = await setup();
  await snapshot(app, [{ id: "n1", title: "分鏡", updated: "2026-12-12T10:00:00" }]);
  await tool(muse, "lazytodo_read_note", { id: "n1" });
  await upload(app, "n1", "ver001");
  await snapshot(app, [{ id: "n1", title: "分鏡", updated: "2026-12-12T11:00:00" }]);
  const r = await tool(muse, "lazytodo_read_note", { id: "n1" });
  assert.match(r.content[0].text, /使用者之後改過/);
  assert.equal((await (await call("/api/note-requests", { headers: auth(app) })).json()).requests.length, 1);
  await upload(app, "n1", "ver002", 1, "2026-12-12T11:00:00");
  assert.ok(![...env.FILES.map.keys()].some((k) => k.includes("ver001")));
  assert.doesNotMatch((await tool(muse, "lazytodo_read_note", { id: "n1" })).content[0].text, /改過/);
});

test("圖多會分頁", async () => {
  const { app, muse } = await setup();
  await snapshot(app, [{ id: "n1", title: "分鏡" }]);
  await tool(muse, "lazytodo_read_note", { id: "n1" });
  await upload(app, "n1", "ver001", 10);
  const p1 = await tool(muse, "lazytodo_read_note", { id: "n1" });
  assert.equal(p1.content.filter((c) => c.type === "image").length, NOTE_LIMITS.pageImages);
  assert.match(p1.content[0].text, /page=2/);
  const p2 = await tool(muse, "lazytodo_read_note", { id: "n1", page: 2 });
  assert.equal(p2.content.filter((c) => c.type === "image").length, 2);
});

test("7 天後排程清掉；一鍵清除", async () => {
  const { app, muse } = await setup();
  await snapshot(app, [{ id: "n1", title: "分鏡" }, { id: "n2", title: "b" }]);
  await tool(muse, "lazytodo_read_note", { id: "n1" });
  await upload(app, "n1", "ver001");
  await cleanupNotes(env, Date.now() + (NOTE_LIMITS.keepDays - 1) * 86400000);
  assert.equal(env.FILES.map.size, 2);
  await cleanupNotes(env, Date.now() + NOTE_LIMITS.keepDays * 86400000 + 1000);
  assert.equal(env.FILES.map.size, 0);
  const again = JSON.parse((await tool(muse, "lazytodo_read_note", { id: "n1" })).content[0].text);
  assert.equal(again.status, "pending");
  await upload(app, "n2", "ver001");
  const del = await (await call("/api/note-content", { method: "DELETE", headers: auth(app) })).json();
  assert.equal(del.deletedFiles, 2);
  assert.equal(env.FILES.map.size, 0);
});

test("排程入口可以跑", async () => {
  await setup();
  const waits = [];
  worker.scheduled({}, env, { waitUntil: (p) => waits.push(p) });
  await Promise.all(waits);
});
