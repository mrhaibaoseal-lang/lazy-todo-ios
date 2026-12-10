import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { resetSchemaFlagForTests, TOOLS } from "../src/core.js";
import { resetWakeSchemaFlagForTests, wakeDay, taipeiIso, parseUnlockTime } from "../src/wake.js";
import { fakeD1 } from "./d1.js";

const BASE = "https://muse.example.workers.dev";
let env;

beforeEach(() => {
  resetSchemaFlagForTests();
  resetWakeSchemaFlagForTests();
  env = { DB: fakeD1() };
});

const call = (path, init = {}) => worker.fetch(new Request(BASE + path, init), env);
const auth = (t) => ({ authorization: `Bearer ${t}` });
let n = 0;
const uuid = () => `00000000-0000-4000-8000-${String(++n).padStart(12, "0")}`;

async function setup() {
  const page = await (await call("/setup", { method: "POST" })).text();
  return { app: page.match(/lta_[0-9a-f]+/)[0], muse: page.match(/ltm_[0-9a-f]+/)[0] };
}

async function wakeTokens(app) {
  const form = new FormData();
  form.set("appToken", app);
  const res = await call("/wake/setup", { method: "POST", body: form });
  assert.equal(res.status, 200);
  const page = await res.text();
  return { write: page.match(/ltw_[0-9a-f]+/)[0], read: page.match(/ltr_[0-9a-f]+/)[0] };
}

const unlock = (token, body) =>
  call("/wake/unlock", { method: "POST", headers: { "content-type": "application/json", ...auth(token) }, body: JSON.stringify(body) });
const today = (token, q = "") => call("/wake/today" + q, { headers: auth(token) });

test("凌晨 4 點換日、ISO 8601 含時區", () => {
  assert.equal(wakeDay(Date.parse("2026-12-10T19:59:00Z")), "2026-12-10"); // 台灣 12-11 03:59
  assert.equal(wakeDay(Date.parse("2026-12-10T20:00:00Z")), "2026-12-11"); // 台灣 12-11 04:00
  assert.equal(taipeiIso(Date.parse("2026-12-10T23:42:10.500Z")), "2026-12-11T07:42:10+08:00");
  const now = Date.parse("2026-12-11T00:00:00Z");
  assert.ok(parseUnlockTime("2026-12-11T07:00:00", now).error, "沒時區要拒絕");
  assert.ok(parseUnlockTime(now + 10 * 60 * 1000, now).error, "未來要拒絕");
  assert.ok(parseUnlockTime(now - 40 * 3600 * 1000, now).error, "太舊要拒絕");
  assert.equal(parseUnlockTime("2026-12-11T07:00:00+08:00", now).ms, Date.parse("2026-12-10T23:00:00Z"));
});

test("兩把權杖：要 App token 才換得到、只存雜湊、重產讓舊的失效", async () => {
  const { app, muse } = await setup();
  const bad = new FormData();
  bad.set("appToken", muse);
  assert.equal((await call("/wake/setup", { method: "POST", body: bad })).status, 401);
  const t1 = await wakeTokens(app);
  for (const r of env.DB.raw.prepare("SELECT value FROM muse_config").all()) {
    assert.ok(!r.value.includes(t1.write) && !r.value.includes(t1.read));
  }
  assert.equal((await today(t1.read)).status, 200);
  const t2 = await wakeTokens(app);
  assert.equal((await today(t1.read)).status, 401);
  assert.equal((await unlock(t1.write, { eventId: uuid() })).status, 401);
  assert.equal((await today(t2.read)).status, 200);
  assert.equal((await unlock(t2.write, { eventId: uuid() })).status, 200);
});

test("權限分開：寫入權杖讀不到、讀取權杖寫不了也進不了 MCP 和 App API", async () => {
  const { app, muse } = await setup();
  const t = await wakeTokens(app);
  const mcp = (tok) =>
    call("/mcp", { method: "POST", headers: { "content-type": "application/json", ...auth(tok) }, body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/list" }) });
  // 寫入權杖
  assert.equal((await today(t.write)).status, 401);
  assert.equal((await call("/api/inbox", { headers: auth(t.write) })).status, 401);
  assert.equal((await mcp(t.write)).status, 401);
  // 讀取權杖
  assert.equal((await unlock(t.read, { eventId: uuid() })).status, 401);
  assert.equal((await call("/api/inbox", { headers: auth(t.read) })).status, 401);
  assert.equal((await call("/api/snapshot", { method: "PUT", headers: auth(t.read), body: "{}" })).status, 401);
  assert.equal((await mcp(t.read)).status, 401);
  assert.equal((await call("/wake/today", { method: "POST", headers: auth(t.read) })).status, 405);
  // 其他權杖
  assert.equal((await unlock(muse, { eventId: uuid() })).status, 401);
  assert.equal((await unlock(app, { eventId: uuid() })).status, 401);
  assert.equal((await today(muse)).status, 401);
  assert.equal((await call("/wake/today")).status, 401);
});

test("解鎖 → 讀到；重送同一筆不重複；同天再解鎖 eventId 不變", async () => {
  const { app } = await setup();
  const t = await wakeTokens(app);

  let s = await (await today(t.read)).json();
  assert.equal(s.unlocked, false);
  assert.equal(s.eventId, null);
  assert.equal(s.unlockedAt, null);
  assert.equal(s.timezone, "Asia/Taipei");

  const now = Date.now();
  const first = Math.max(now - 30 * 60_000, Date.parse(wakeDay(now) + "T04:00:00+08:00"));
  const e1 = uuid();
  const r1 = await (await unlock(t.write, { eventId: e1, unlockedAt: taipeiIso(first), date: wakeDay(first) })).json();
  assert.equal(r1.ok, true);
  assert.equal(r1.duplicate, false);
  assert.equal(r1.eventId, e1);

  // 背景重試同一筆
  const r2 = await (await unlock(t.write, { eventId: e1, unlockedAt: taipeiIso(first) })).json();
  assert.equal(r2.duplicate, true);
  s = await (await today(t.read, `?date=${r1.date}`)).json();
  assert.equal(s.unlockCount, 1);

  // 同一天又解鎖一次（例如午睡鬧鐘）：eventId、unlockedAt 都不變
  if (wakeDay(now) === r1.date) {
    await unlock(t.write, { eventId: uuid(), unlockedAt: taipeiIso(now) });
    s = await (await today(t.read)).json();
    assert.equal(s.unlocked, true);
    assert.equal(s.eventId, e1);
    assert.equal(s.unlockedAt, taipeiIso(Math.floor(first / 1000) * 1000));
    assert.equal(s.unlockCount, 2);
  }

  // 只存時間戳和事件 ID
  const cols = env.DB.raw.prepare("PRAGMA table_info(muse_wake)").all().map((c) => c.name);
  assert.deepEqual(cols, ["day", "date", "first_event_id", "first_unlock_at", "last_unlock_at", "unlock_count", "event_ids", "received_at"]);
});

test("測試事件不影響真正的今天，每次都是新的 eventId", async () => {
  const { app } = await setup();
  const t = await wakeTokens(app);
  const e = uuid();
  const r = await (await unlock(t.write, { eventId: e, test: true })).json();
  assert.equal(r.test, true);
  assert.equal(r.eventId, e);
  assert.equal((await (await today(t.read)).json()).unlocked, false);
  let s = await (await today(t.read, "?test=1")).json();
  assert.equal(s.unlocked, true);
  assert.equal(s.test, true);
  assert.equal(s.eventId, e);
  const e2 = uuid();
  await unlock(t.write, { eventId: e2, test: true });
  s = await (await today(t.read, "?test=1")).json();
  assert.equal(s.eventId, e2);
});

test("壞輸入", async () => {
  const { app } = await setup();
  const t = await wakeTokens(app);
  assert.equal((await unlock(t.write, {})).status, 422, "沒有 eventId");
  assert.equal((await unlock(t.write, { eventId: "x" })).status, 422);
  assert.equal((await unlock(t.write, { eventId: uuid(), unlockedAt: "明天" })).status, 422);
  assert.equal((await unlock(t.write, { eventId: uuid(), unlockedAt: Date.now() + 3600_000 })).status, 422);
  assert.equal((await call("/wake/unlock", { method: "POST", headers: auth(t.write), body: "{" })).status, 400);
  assert.equal((await call("/wake/unlock", { headers: auth(t.write) })).status, 405);
  assert.equal((await today(t.read, "?date=nope")).status, 400);
});

test("MCP 工具 lazytodo_wake_status（唯讀）", async () => {
  const { app, muse } = await setup();
  const t = await wakeTokens(app);
  assert.ok(TOOLS.some((x) => x.name === "lazytodo_wake_status"));
  const rpc = async (args) =>
    (await (await call("/mcp", {
      method: "POST",
      headers: { "content-type": "application/json", ...auth(muse) },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "lazytodo_wake_status", arguments: args } }),
    })).json()).result;
  assert.equal(JSON.parse((await rpc({})).content[0].text).unlocked, false);
  await unlock(t.write, { eventId: uuid() });
  assert.equal(JSON.parse((await rpc({})).content[0].text).unlocked, true);
  assert.equal((await rpc({ date: "nope" })).isError, true);
});
