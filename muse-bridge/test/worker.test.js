import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { validateInboxItem, normalizeDue, filterSnapshot, resetSchemaFlagForTests, TOOLS } from "../src/core.js";
import { fakeD1 } from "./d1.js";

const BASE = "https://muse.example.workers.dev";
let env;

beforeEach(() => {
  resetSchemaFlagForTests();
  env = { DB: fakeD1() };
});

const call = (path, init = {}) => worker.fetch(new Request(BASE + path, init), env);

async function setup() {
  const page = await (await call("/setup", { method: "POST" })).text();
  const app = page.match(/lta_[0-9a-f]+/)[0];
  const muse = page.match(/ltm_[0-9a-f]+/)[0];
  return { app, muse };
}

const rpc = (token, body, path = "/mcp") =>
  call(path, {
    method: "POST",
    headers: { "content-type": "application/json", accept: "application/json, text/event-stream", ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify(body),
  });

test("setup 只能做一次，token 不存明碼", async () => {
  const { app, muse } = await setup();
  assert.match(app, /^lta_/);
  assert.match(muse, /^ltm_/);
  const again = await (await call("/setup", { method: "POST" })).text();
  assert.doesNotMatch(again, /lta_/);
  const rows = env.DB.raw.prepare("SELECT value FROM muse_config").all();
  for (const r of rows) assert.ok(!r.value.includes(app) && !r.value.includes(muse));
});

test("沒 token 或拿錯 token 都進不去", async () => {
  const { app, muse } = await setup();
  assert.equal((await call("/api/inbox")).status, 401);
  assert.equal((await call("/api/inbox", { headers: { authorization: `Bearer ${muse}` } })).status, 401);
  assert.equal((await rpc(app, { jsonrpc: "2.0", id: 1, method: "tools/list" })).status, 401);
  assert.equal((await rpc(null, { jsonrpc: "2.0", id: 1, method: "tools/list" })).status, 401);
});

test("MCP initialize / tools/list / 通知", async () => {
  const { muse } = await setup();
  const init = await (await rpc(muse, { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-03-26", capabilities: {}, clientInfo: { name: "t", version: "1" } } })).json();
  assert.equal(init.result.protocolVersion, "2025-03-26");
  assert.ok(init.result.capabilities.tools);
  const note = await rpc(muse, { jsonrpc: "2.0", method: "notifications/initialized" });
  assert.equal(note.status, 202);
  const list = await (await rpc(muse, { jsonrpc: "2.0", id: 2, method: "tools/list" })).json();
  assert.deepEqual(list.result.tools.map((t) => t.name), TOOLS.map((t) => t.name));
  const bad = await (await rpc(muse, { jsonrpc: "2.0", id: 3, method: "nope" })).json();
  assert.equal(bad.error.code, -32601);
});

test("token 放在網址路徑也可以", async () => {
  const { muse } = await setup();
  const r = await rpc(null, { jsonrpc: "2.0", id: 1, method: "ping" }, `/mcp/${muse}`);
  assert.equal(r.status, 200);
});

test("Muse 寫入 → App 拉取 → ack 後不再出現", async () => {
  const { app, muse } = await setup();
  const add = await (await rpc(muse, {
    jsonrpc: "2.0", id: 5, method: "tools/call",
    params: { name: "lazytodo_add", arguments: { items: [
      { kind: "todo", title: "交導演分析報告", due: "2026-12-20", list: "學校" },
      { kind: "checklist", title: "外拍器材", items: ["A7IV", "三腳架"], drawer: "拍片" },
      { kind: "project", title: "畢製", projectKind: "film", milestones: [{ title: "開拍", date: "2027-01-10" }] },
      { kind: "expense", title: "午餐", amount: 120, category: "food" },
      { kind: "todo", title: "" },
    ] } },
  })).json();
  assert.ok(!add.result.isError);
  assert.match(add.result.content[0].text, /4 筆/);
  assert.match(add.result.content[0].text, /沒放進去 1 筆/);

  const inbox = await (await call("/api/inbox", { headers: { authorization: `Bearer ${app}` } })).json();
  assert.equal(inbox.items.length, 4);
  assert.equal(inbox.items[0].due, "2026-12-20");
  assert.equal(inbox.items[0].list, "學校");
  assert.deepEqual(inbox.items[1].items, ["A7IV", "三腳架"]);
  assert.equal(inbox.items[2].milestones[0].date, "2027-01-10");
  assert.equal(inbox.items[3].amount, 120);

  const ack = await (await call("/api/ack", {
    method: "POST",
    headers: { authorization: `Bearer ${app}`, "content-type": "application/json" },
    body: JSON.stringify({ ids: inbox.items.slice(0, 3).map((i) => i.id) }),
  })).json();
  assert.equal(ack.acked, 3);
  const after = await (await call("/api/inbox", { headers: { authorization: `Bearer ${app}` } })).json();
  assert.equal(after.items.length, 1);

  const st = await (await rpc(muse, { jsonrpc: "2.0", id: 6, method: "tools/call", params: { name: "lazytodo_inbox_status", arguments: {} } })).json();
  assert.match(st.result.content[0].text, /"pending":1/);
});

test("App 上傳快照 → Muse 唯讀讀取＋篩選", async () => {
  const { app, muse } = await setup();
  const empty = await (await rpc(muse, { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "lazytodo_read_snapshot", arguments: {} } })).json();
  assert.equal(empty.result.isError, true);

  const snap = {
    generatedAt: "2026-12-10T12:00:00Z",
    lists: ["學校", "拍片"], drawers: ["拍片"], templates: [], projectNames: ["畢製"],
    todos: [{ title: "交報告", due: "2026-12-20" }, { title: "買電池" }],
    notes: [{ title: "導演分析課 第12週", excerpt: "期中要交分鏡" }],
    projects: [],
  };
  const put = await call("/api/snapshot", { method: "PUT", headers: { authorization: `Bearer ${app}` }, body: JSON.stringify(snap) });
  assert.equal(put.status, 200);
  const read = await (await rpc(muse, { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "lazytodo_read_snapshot", arguments: { section: "todos", query: "報告" } } })).json();
  const data = JSON.parse(read.result.content[0].text);
  assert.equal(data.todos.length, 1);
  assert.equal(data.notes, undefined);
  const names = JSON.parse((await (await rpc(muse, { jsonrpc: "2.0", id: 3, method: "tools/call", params: { name: "lazytodo_read_snapshot", arguments: { section: "names" } } })).json()).result.content[0].text);
  assert.deepEqual(names.lists, ["學校", "拍片"]);

  const big = await call("/api/snapshot", { method: "PUT", headers: { authorization: `Bearer ${app}` }, body: JSON.stringify({ x: "a".repeat(600 * 1024) }) });
  assert.equal(big.status, 413);
});

test("欄位檢查", () => {
  assert.equal(normalizeDue("2026-12-20"), "2026-12-20");
  assert.equal(normalizeDue("2026-12-20T09:30"), "2026-12-20T09:30");
  assert.equal(normalizeDue("12/20"), undefined);
  assert.equal(normalizeDue("2026-13-01"), undefined);
  assert.ok(validateInboxItem({ kind: "todo", title: "a", due: "明天" }).error);
  assert.ok(validateInboxItem({ kind: "weird", title: "a" }).error);
  assert.ok(validateInboxItem({ kind: "checklist", title: "a" }).error);
  assert.ok(validateInboxItem({ kind: "expense", title: "a", amount: -1 }).error);
  assert.equal(validateInboxItem({ title: "預設是待辦" }).item.kind, "todo");
  assert.deepEqual(filterSnapshot({ todos: [{ title: "x" }], notes: [] }, "notes").notes, []);
});
