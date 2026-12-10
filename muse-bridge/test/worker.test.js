import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { summarize, validateInboxItem, validateAction, normalizeDue, filterSnapshot, resetSchemaFlagForTests, TOOLS, snapshotIds, checkActionTarget } from "../src/core.js";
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

  const big = await call("/api/snapshot", { method: "PUT", headers: { authorization: `Bearer ${app}` }, body: JSON.stringify({ x: "a".repeat(1600 * 1024) }) });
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

const SNAP = {
  generatedAt: "2026-12-10T12:00:00Z",
  todos: [{ id: "T1", title: "交報告", due: "2026-12-20" }, { id: "T2", title: "買電池" }],
  doneTodos: [{ id: "T9", title: "做完了", doneAt: "2026-12-09T10:00" }],
  notes: [
    { id: "N1", title: "短筆記", updated: "2026-12-09 21:00", excerpt: "一行", truncated: false, rich: false },
    { id: "N2", title: "長筆記", updated: "2026-12-08 10:00", excerpt: "很長", truncated: true, rich: false },
    { id: "N3", title: "有圖", updated: "2026-12-08 10:00", excerpt: "圖", truncated: false, rich: true },
    { id: "N4", title: "舊版App", updated: "2026-12-08 10:00", excerpt: "a".repeat(1000) },
  ],
  projects: [{ id: "P1", name: "畢製", deadline: "2027-01-30", milestones: [{ id: "M1", title: "開拍", date: "2027-01-10", done: false }] }],
};

async function putSnap(app, snap = SNAP) {
  const r = await call("/api/snapshot", { method: "PUT", headers: { authorization: `Bearer ${app}` }, body: JSON.stringify(snap) });
  assert.equal(r.status, 200);
}

const change = async (token, actions) =>
  (await (await rpc(token, { jsonrpc: "2.0", id: 9, method: "tools/call", params: { name: "lazytodo_change", arguments: { actions } } })).json()).result;

const inboxOf = async (app) => (await (await call("/api/inbox", { headers: { authorization: `Bearer ${app}` } })).json()).items;

test("lazytodo_change：動作排進收件匣，App 拿到 targetId", async () => {
  const { app, muse } = await setup();
  await putSnap(app);
  const r = await (await rpc(muse, {
    jsonrpc: "2.0", id: 1, method: "tools/call",
    params: { name: "lazytodo_change", arguments: { actions: [
      { action: "todo_complete", id: "T1" },
      { action: "todo_edit", id: "T2", title: "新標題", due: "", list: "學校" },
      { action: "note_append", id: "N1", body: "- [ ] 補拍" },
      { action: "project_add_milestones", id: "P1", milestones: [{ title: "試映", date: "2027-02-20" }] },
      { action: "todo_complete" },
      { action: "explode", id: "x" },
    ] } },
  })).json();
  // 一次 6 個（超過 3 個）→ 全部要使用者確認
  assert.match(r.result.content[0].text, /4 個動作要使用者在 App 裡按確認/);
  assert.match(r.result.content[0].text, /沒排進去 2 個/);
  const inbox = await (await call("/api/inbox", { headers: { authorization: `Bearer ${app}` } })).json();
  assert.equal(inbox.items.length, 4);
  const [a, b, c, d] = inbox.items;
  assert.equal(a.kind, "action");
  assert.equal(a.action, "todo_complete");
  assert.equal(a.targetId, "T1");
  assert.equal(a.title, "");
  assert.notEqual(a.id, "T1");
  assert.equal(b.title, "新標題");
  assert.equal(b.due, "");
  assert.equal(b.list, "學校");
  assert.equal(c.body, "- [ ] 補拍");
  assert.equal(d.milestones[0].date, "2027-02-20");
  assert.equal(a.confirm, "batch");
  assert.deepEqual(a.expect, { title: "交報告", due: "2026-12-20" });
  assert.deepEqual(b.expect, { title: "買電池", due: "" });
  assert.deepEqual(c.expect, { updated: "2026-12-09 21:00" });
  assert.equal(a.source, "muse");
});

test("沒快照、id 不在快照裡都不能改", async () => {
  const { app, muse } = await setup();
  let r = await change(muse, [{ action: "todo_complete", id: "T1" }]);
  assert.equal(r.isError, true);
  assert.match(r.content[0].text, /還沒上傳過快照/);
  await putSnap(app);
  r = await change(muse, [{ action: "todo_complete", id: "NOPE" }, { action: "milestone_done", id: "T1" }]);
  assert.equal(r.isError, true);
  assert.match(r.content[0].text, /快照裡沒有這個/);
  r = await change(muse, [{ action: "todo_reopen", id: "T9" }, { action: "milestone_done", id: "M1" }]);
  assert.ok(!r.isError);
  const items = await inboxOf(app);
  assert.equal(items.length, 2);
  assert.deepEqual(items[1].expect, { title: "開拍", date: "2027-01-10" });
  assert.equal(items[0].confirm, undefined);
});

test("刪除一定要確認；3 個以內的一般修改不用", async () => {
  const { app, muse } = await setup();
  await putSnap(app);
  const r = await change(muse, [
    { action: "todo_delete", id: "T2" },
    { action: "todo_complete", id: "T1" },
    { action: "note_delete", id: "N1" },
  ]);
  assert.match(r.content[0].text, /2 個動作要使用者在 App 裡按確認/);
  assert.match(r.content[0].text, /已排進 LazyTodo 收件匣 1 個動作/);
  const items = await inboxOf(app);
  assert.deepEqual(items.map((i) => i.confirm ?? null), ["delete", null, "delete"]);
});

test("note_edit 整篇換內容：長的、有圖的、舊版看不全的都拒絕；短的要確認", async () => {
  const { app, muse } = await setup();
  await putSnap(app);
  for (const id of ["N2", "N3", "N4"]) {
    const r = await change(muse, [{ action: "note_edit", id, body: "全部換掉" }]);
    assert.equal(r.isError, true, id);
    assert.match(r.content[0].text, /note_append/);
  }
  const ok = await change(muse, [{ action: "note_edit", id: "N1", body: "新內容" }, { action: "note_edit", id: "N2", title: "只改標題" }]);
  assert.ok(!ok.isError);
  const items = await inboxOf(app);
  assert.equal(items.length, 2);
  assert.equal(items[0].confirm, "rewrite");
  assert.equal(items[1].confirm, undefined);
});

test("重送一樣的內容只收一次", async () => {
  const { app, muse } = await setup();
  await putSnap(app);
  const add = (title) => rpc(muse, { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "lazytodo_add", arguments: { items: [{ kind: "todo", title, due: "2026-12-20" }] } } });
  await add("交報告");
  const again = await (await add("交報告")).json();
  assert.ok(!again.result.isError);
  assert.match(again.result.content[0].text, /已經送過一樣的/);
  // 同一次呼叫裡重複的也只收一次；鍵順序不同也算同一筆
  await rpc(muse, { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "lazytodo_add", arguments: { items: [{ kind: "todo", title: "A" }, { title: "A", kind: "todo" }] } } });
  await change(muse, [{ action: "todo_complete", id: "T1" }]);
  const dup = await change(muse, [{ action: "todo_complete", id: "T1" }]);
  assert.match(dup.content[0].text, /已經送過一樣的/);
  const items = await inboxOf(app);
  assert.deepEqual(items.map((i) => i.title), ["交報告", "A", ""]);
});

test("Claude 專用 token：App 產生、可以用、停用後失效、不影響 Muse", async () => {
  const { app, muse } = await setup();
  const st0 = await (await call("/api/status", { headers: { authorization: `Bearer ${app}` } })).json();
  assert.equal(st0.claudeConnected, false);
  assert.equal((await call("/api/claude-token", { method: "POST" })).status, 401);
  assert.equal((await call("/api/claude-token", { method: "POST", headers: { authorization: `Bearer ${muse}` } })).status, 401);

  const made = await (await call("/api/claude-token", { method: "POST", headers: { authorization: `Bearer ${app}` } })).json();
  assert.match(made.token, /^ltc_[0-9a-f]+$/);
  assert.equal(made.mcpUrl, `${BASE}/mcp/${made.token}`);
  const page = await (await call("/setup")).text();
  assert.ok(!page.includes(made.token));

  const r = await rpc(null, { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "lazytodo_add", arguments: { items: [{ kind: "todo", title: "Claude 加的" }] } } }, `/mcp/${made.token}`);
  assert.equal(r.status, 200);
  const items = await inboxOf(app);
  assert.equal(items[0].source, "claude");
  assert.equal((await (await call("/api/status", { headers: { authorization: `Bearer ${app}` } })).json()).claudeConnected, true);

  // 再產生一次：舊的失效
  const again = await (await call("/api/claude-token", { method: "POST", headers: { authorization: `Bearer ${app}` } })).json();
  assert.equal((await rpc(made.token, { jsonrpc: "2.0", id: 2, method: "ping" })).status, 401);
  assert.equal((await rpc(again.token, { jsonrpc: "2.0", id: 2, method: "ping" })).status, 200);

  const del = await call("/api/claude-token", { method: "DELETE", headers: { authorization: `Bearer ${app}` } });
  assert.equal(del.status, 200);
  assert.equal((await rpc(again.token, { jsonrpc: "2.0", id: 3, method: "ping" })).status, 401);
  assert.equal((await rpc(muse, { jsonrpc: "2.0", id: 3, method: "ping" })).status, 200);
  // App token 不能拿來當 MCP token
  assert.equal((await rpc(app, { jsonrpc: "2.0", id: 4, method: "ping" })).status, 401);
});

test("新種類：器材、清單、抽屜", () => {
  const g = validateInboxItem({ kind: "gear", title: "Rode 麥克風", group: "收音", ownership: "rent", rentPerDay: 300 });
  assert.equal(g.item.group, "收音");
  assert.equal(g.item.rentPerDay, 300);
  assert.equal(validateInboxItem({ kind: "drawer", title: "旅行", keywords: ["機票"] }).item.keywords[0], "機票");
  assert.ok(validateAction({ action: "note_append", id: "x" }).error);
  assert.equal(validateAction({ action: "milestone_done", id: "m" }).item.done, true);
});

test("週／月摘要", () => {
  const snap = {
    today: "2026-12-10",
    todos: [{ id: "a", title: "過期的", due: "2026-12-08" }, { id: "b", title: "下週", due: "2026-12-15" }],
    doneTodos: [{ title: "做完了", doneAt: "2026-12-09T10:00" }, { title: "太早", doneAt: "2026-11-20T10:00" }],
    upcoming: [{ type: "milestone", title: "開拍", date: "2026-12-14" }, { type: "deadline", title: "畢製交片", date: "2027-01-30" }],
    expenses: [{ title: "午餐", amount: 120, category: "food", date: "2026-12-09" }, { title: "租燈", amount: 900, category: "gearRent", date: "2026-12-02" }],
    monthBudget: 800, monthSpent: 1020, monthRemaining: -220,
    projects: [{ name: "畢製", budget: 500, spent: 900, finished: false }],
    notes: [{ id: "n", title: "舊草稿", drawer: "草稿", updated: "2026-12-01T10:00" }],
  };
  const w = summarize(snap, "week", 0);
  assert.equal(w.completedCount, 1);
  assert.equal(w.overdue[0].title, "過期的");
  assert.deepEqual(w.upcoming.map((u) => u.title), ["開拍"]);
  assert.equal(w.spending.spent, 120);
  assert.equal(w.spending.overBudget, true);
  assert.equal(w.spending.projectsOverBudget[0].name, "畢製");
  assert.equal(w.staleDrafts[0].title, "舊草稿");
  const m = summarize(snap, "month", 0);
  assert.equal(m.from, "2026-12-01");
  assert.equal(m.until, "2026-12-31");
  assert.equal(m.spending.spent, 1020);
  assert.equal(m.spending.byCategory[0].category, "gearRent");
});

// ───────── 1.1：防重送、送出時檢查 id、取消、App 回報結果 ─────────

const tool = async (token, name, args, id = 1) =>
  (await (await rpc(token, { jsonrpc: "2.0", id, method: "tools/call", params: { name, arguments: args } })).json()).result;
const appGet = (app, path) => call(path, { headers: { authorization: `Bearer ${app}` } });
const appPost = (app, path, body) =>
  call(path, { method: "POST", headers: { authorization: `Bearer ${app}`, "content-type": "application/json" }, body: JSON.stringify(body) });

test("同樣內容 10 分鐘內重送不會重複建立", async () => {
  const { app, muse } = await setup();
  const item = { kind: "todo", title: "交報告", due: "2026-12-20", list: "學校" };
  const first = await tool(muse, "lazytodo_add", { items: [item] });
  assert.match(first.content[0].text, /已放進 LazyTodo 收件匣 1 筆/);
  const again = await tool(muse, "lazytodo_add", { items: [item, { kind: "todo", title: "另一件" }] });
  assert.ok(!again.isError);
  assert.match(again.content[0].text, /已經送過一樣的/);
  assert.match(again.content[0].text, /已放進 LazyTodo 收件匣 1 筆/);
  const inbox = await (await appGet(app, "/api/inbox")).json();
  assert.equal(inbox.items.length, 2);

  // App 收走之後再重送（10 分鐘內）也不會重複
  await appPost(app, "/api/ack", { ids: inbox.items.map((i) => i.id) });
  const third = await tool(muse, "lazytodo_add", { items: [item] });
  assert.match(third.content[0].text, /已經送過一樣的/);
  assert.equal((await (await appGet(app, "/api/inbox")).json()).items.length, 0);

  // 超過 10 分鐘就當作新的一筆
  env.DB.raw.prepare("UPDATE muse_inbox SET created_at = created_at - 11 * 60000").run();
  const later = await tool(muse, "lazytodo_add", { items: [item] });
  assert.match(later.content[0].text, /已放進 LazyTodo 收件匣 1 筆/);

  // 同一個修改動作重送也一樣（修改要先有快照）
  await putSnap(app);
  await tool(muse, "lazytodo_change", { actions: [{ action: "todo_complete", id: "T1" }] });
  const dupAction = await tool(muse, "lazytodo_change", { actions: [{ action: "todo_complete", id: "T1" }] });
  assert.match(dupAction.content[0].text, /已經送過一樣的/);
});

test("修改動作：快照裡沒有的 id 送出時就拒絕", async () => {
  const { app, muse } = await setup();
  const snap = {
    todos: [{ id: "T1", title: "a" }], doneTodos: [{ id: "T9", title: "done" }],
    notes: [{ id: "N1", title: "n" }], archivedNotes: [{ id: "N2", title: "收起來的" }],
    projects: [{ id: "P1", name: "畢製", milestones: [{ id: "M1", title: "開拍", date: "2027-01-10" }] }],
    expenses: [{ id: "E1", title: "午餐", amount: 120 }], gear: [{ id: "G1", name: "A7IV" }],
  };
  await call("/api/snapshot", { method: "PUT", headers: { authorization: `Bearer ${app}` }, body: JSON.stringify(snap) });
  const r = await tool(muse, "lazytodo_change", { actions: [
    { action: "todo_complete", id: "T1" },
    { action: "todo_reopen", id: "T9" },
    { action: "note_edit", id: "N2", archived: false },
    { action: "milestone_done", id: "M1" },
    { action: "expense_edit", id: "E1", amount: 150 },
    { action: "gear_edit", id: "G1", rentPerDay: 500 },
    { action: "todo_complete", id: "沒有這個" },
    { action: "note_append", id: "T1", body: "x" },
  ] });
  assert.match(r.content[0].text, /6 個動作/);
  assert.match(r.content[0].text, /沒排進去 2 個/);
  assert.match(r.content[0].text, /快照裡沒有這個待辦 id/);
  assert.match(r.content[0].text, /快照裡沒有這個筆記 id/);

  const ids = snapshotIds(snap);
  assert.equal(checkActionTarget("milestone_edit", "M1", ids), null);
  assert.ok(checkActionTarget("project_edit", "M1", ids));
  assert.equal(checkActionTarget("todo_edit", "任何", null), null); // 沒快照就不擋
});

test("取消還沒匯入的；已匯入的取消不了", async () => {
  const { app, muse } = await setup();
  const add = await tool(muse, "lazytodo_add", { items: [{ title: "要取消的" }, { title: "會被收走的" }] });
  const ids = [...add.content[0].text.matchAll(/id ([0-9a-f-]{36})/g)].map((m) => m[1]);
  assert.equal(ids.length, 2);
  await appPost(app, "/api/ack", { ids: [ids[1]] });
  const c = await tool(muse, "lazytodo_cancel", { ids: [ids[0], ids[1], "nope"] });
  assert.match(c.content[0].text, /已取消 1 筆/);
  assert.match(c.content[0].text, /1 筆已經被 App 收走/);
  assert.match(c.content[0].text, /找不到這個收件匣 id/);
  assert.equal((await (await appGet(app, "/api/inbox")).json()).items.length, 0);
});

test("App ack 帶結果 → Muse 在 inbox_status 看得到", async () => {
  const { app, muse } = await setup();
  await putSnap(app);
  await tool(muse, "lazytodo_add", { items: [{ title: "交報告", project: "畢製" }] });
  await tool(muse, "lazytodo_change", { actions: [{ action: "todo_complete", id: "T1" }] });
  const inbox = await (await appGet(app, "/api/inbox")).json();
  const [todo, act] = inbox.items;
  await appPost(app, "/api/ack", {
    ids: [todo.id, act.id],
    results: {
      [todo.id]: { status: "ok", detail: "放在專案《畢製》" },
      [act.id]: { status: "notFound", detail: "找不到要改的對象" },
    },
  });
  const st = JSON.parse((await tool(muse, "lazytodo_inbox_status", {})).content[0].text);
  assert.equal(st.pending, 0);
  const byId = Object.fromEntries(st.recent.map((r) => [r.id, r]));
  assert.equal(byId[todo.id].status, "ok");
  assert.equal(byId[todo.id].detail, "放在專案《畢製》");
  assert.equal(byId[act.id].status, "notFound");
  assert.equal(byId[act.id].targetId, "T1");
});

test("舊版資料庫（沒有 fingerprint／result 欄位）會自動補上", async () => {
  const db = fakeD1();
  db.raw.exec(`CREATE TABLE muse_inbox (id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL, payload TEXT NOT NULL DEFAULT '{}', source TEXT NOT NULL DEFAULT 'muse', created_at INTEGER NOT NULL, acked_at INTEGER)`);
  db.raw.exec(`INSERT INTO muse_inbox (id, kind, title, created_at) VALUES ('old', 'todo', '舊的', 1)`);
  env = { DB: db };
  const { app, muse } = await setup();
  await tool(muse, "lazytodo_add", { items: [{ title: "新的" }] });
  const inbox = await (await appGet(app, "/api/inbox")).json();
  assert.deepEqual(inbox.items.map((i) => i.title), ["舊的", "新的"]);
});

test("草稿抽屜改名後，摘要照樣算放太久的草稿", () => {
  const snap = { today: "2026-12-10", draftDrawer: "提示詞", notes: [{ id: "n", title: "舊的", drawer: "提示詞", updated: "2026-12-01T10:00" }, { id: "m", title: "別的", drawer: "草稿", updated: "2026-12-01T10:00" }] };
  assert.deepEqual(summarize(snap, "week", 0).staleDrafts.map((n) => n.title), ["舊的"]);
});

test("新欄位檢查：makeTodo、課程設定、花費／器材修改", () => {
  assert.equal(validateInboxItem({ kind: "note", title: "a", due: "2026-12-20", makeTodo: false }).item.makeTodo, false);
  assert.equal(validateInboxItem({ kind: "note", title: "a" }).item.makeTodo, undefined);
  const pe = validateAction({ action: "project_edit", id: "P", classSlots: "1 09:10-12:00 ; 3 13:10-15:00", geminiURL: "https://gemini.google.com/x", termStart: "2027-02-17" });
  assert.equal(pe.item.classSlots, "1 09:10-12:00;3 13:10-15:00");
  assert.equal(pe.item.termStart, "2027-02-17");
  assert.ok(validateAction({ action: "project_edit", id: "P", classSlots: "週一早上" }).error);
  assert.ok(validateAction({ action: "project_edit", id: "P", geminiURL: "javascript:alert(1)" }).error);
  assert.equal(validateAction({ action: "expense_edit", id: "E", amount: 150, category: "food" }).item.amount, 150);
  assert.ok(validateAction({ action: "expense_edit", id: "E", amount: -5 }).error);
  assert.equal(validateAction({ action: "gear_edit", id: "G", rentPerDay: 0 }).item.rentPerDay, 0);
  assert.deepEqual(filterSnapshot({ notes: [], archivedNotes: [{ id: "x" }] }, "notes").archivedNotes, [{ id: "x" }]);
});
