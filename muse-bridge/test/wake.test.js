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

async function setup() {
  const page = await (await call("/setup", { method: "POST" })).text();
  return { app: page.match(/lta_[0-9a-f]+/)[0], muse: page.match(/ltm_[0-9a-f]+/)[0] };
}

async function wakeToken(app) {
  const form = new FormData();
  form.set("appToken", app);
  const res = await call("/wake/setup", { method: "POST", body: form });
  assert.equal(res.status, 200);
  return (await res.text()).match(/ltw_[0-9a-f]+/)[0];
}

const unlock = (token, unlockedAt) =>
  call("/wake/unlock", {
    method: "POST",
    headers: { "content-type": "application/json", ...auth(token) },
    body: JSON.stringify(unlockedAt === undefined ? {} : { unlockedAt }),
  });

test("凌晨 4 點換日、台灣時間格式", () => {
  // 2026-12-11 03:59 台灣 = 12-10 19:59Z → 算 12-10
  assert.equal(wakeDay(Date.parse("2026-12-10T19:59:00Z")), "2026-12-10");
  // 2026-12-11 04:00 台灣 = 12-10 20:00Z → 算 12-11
  assert.equal(wakeDay(Date.parse("2026-12-10T20:00:00Z")), "2026-12-11");
  assert.equal(taipeiIso(Date.parse("2026-12-10T23:42:10.500Z")), "2026-12-11T07:42:10+08:00");
  const now = Date.parse("2026-12-11T00:00:00Z");
  assert.ok(parseUnlockTime("2026-12-11T07:00:00", now).error, "沒時區要拒絕");
  assert.ok(parseUnlockTime(now + 10 * 60 * 1000, now).error, "未來要拒絕");
  assert.ok(parseUnlockTime(now - 40 * 3600 * 1000, now).error, "太舊要拒絕");
  assert.equal(parseUnlockTime("2026-12-11T07:00:00+08:00", now).ms, Date.parse("2026-12-10T23:00:00Z"));
  assert.equal(parseUnlockTime(undefined, now).ms, now);
});

test("起床 token：要 App token 才換得到，只存雜湊，重產會讓舊的失效", async () => {
  const { app, muse } = await setup();
  const bad = new FormData();
  bad.set("appToken", muse);
  assert.equal((await call("/wake/setup", { method: "POST", body: bad })).status, 401);
  const w1 = await wakeToken(app);
  assert.match(w1, /^ltw_/);
  const rows = env.DB.raw.prepare("SELECT value FROM muse_config").all();
  for (const r of rows) assert.ok(!r.value.includes(w1));
  assert.equal((await call("/wake/ping", { method: "POST", headers: auth(w1) })).status, 200);
  const w2 = await wakeToken(app);
  assert.equal((await call("/wake/ping", { method: "POST", headers: auth(w1) })).status, 401);
  assert.equal((await call("/wake/ping", { method: "POST", headers: auth(w2) })).status, 200);
});

test("權限分開：起床 token 讀不到東西，Muse token 寫不了解鎖", async () => {
  const { app, muse } = await setup();
  const w = await wakeToken(app);
  assert.equal((await call("/wake/today", { headers: auth(w) })).status, 401);
  assert.equal((await call("/api/inbox", { headers: auth(w) })).status, 401);
  assert.equal(
    (await call("/mcp", { method: "POST", headers: { "content-type": "application/json", ...auth(w) }, body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/list" }) })).status,
    401,
  );
  assert.equal((await unlock(muse)).status, 401);
  assert.equal((await unlock(app)).status, 401);
  assert.equal((await call("/wake/today")).status, 401);
});

test("解鎖 → Muse 讀得到 → 標記摘要已送（只標一次）", async () => {
  const { app, muse } = await setup();
  const w = await wakeToken(app);

  let s = await (await call("/wake/today", { headers: auth(muse) })).json();
  assert.equal(s.unlocked, false);
  assert.equal(s.firstUnlockAt, null);
  assert.equal((await call("/wake/summary-sent", { method: "POST", headers: auth(muse) })).status, 409);

  const t = Date.now() - 60_000;
  const r = await (await unlock(w, t)).json();
  assert.equal(r.ok, true);
  assert.equal(r.firstUnlockAt, taipeiIso(t));
  // 離線補送同一個時間：不重複算
  await unlock(w, t);
  s = await (await call(`/wake/today?day=${r.day}`, { headers: auth(muse) })).json();
  assert.equal(s.unlocked, true);
  assert.equal(s.unlockCount, 1);
  assert.equal(s.summarySentAt, null);

  const a = await (await call(`/wake/summary-sent?day=${r.day}`, { method: "POST", headers: auth(muse) })).json();
  assert.equal(a.alreadySent, false);
  assert.ok(a.summarySentAt);
  const b = await (await call(`/wake/summary-sent?day=${r.day}`, { method: "POST", headers: auth(muse) })).json();
  assert.equal(b.alreadySent, true);
  assert.equal(b.summarySentAt, a.summarySentAt);

  // 只存時間戳
  const cols = env.DB.raw.prepare("PRAGMA table_info(muse_wake)").all().map((c) => c.name);
  assert.deepEqual(cols, ["day", "first_unlock_at", "last_unlock_at", "unlock_count", "received_at", "summary_sent_at"]);
});

test("同一天第二次解鎖：第一次時間不變", async () => {
  const { app, muse } = await setup();
  const w = await wakeToken(app);
  const now = Date.now();
  // 選一個確定和 now 同一天的較早時間
  const first = Math.max(now - 30 * 60_000, Date.parse(wakeDay(now) + "T04:00:00+08:00"));
  await unlock(w, first);
  await unlock(w, now);
  const s = await (await call("/wake/today", { headers: auth(muse) })).json();
  if (first !== now) {
    assert.equal(s.firstUnlockAt, taipeiIso(first));
    assert.equal(s.lastUnlockAt, taipeiIso(now));
    assert.equal(s.unlockCount, 2);
  }
});

test("壞輸入", async () => {
  const { app } = await setup();
  const w = await wakeToken(app);
  assert.equal((await unlock(w, "明天")).status, 422);
  assert.equal((await unlock(w, Date.now() + 3600_000)).status, 422);
  assert.equal((await call("/wake/unlock", { method: "POST", headers: auth(w), body: "{" })).status, 400);
  assert.equal((await call("/wake/unlock", { headers: auth(w) })).status, 405);
});

test("MCP 工具 lazytodo_wake_status", async () => {
  const { app, muse } = await setup();
  const w = await wakeToken(app);
  assert.ok(TOOLS.some((t) => t.name === "lazytodo_wake_status"));
  const rpc = async (args) =>
    (await (await call("/mcp", {
      method: "POST",
      headers: { "content-type": "application/json", ...auth(muse) },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: "lazytodo_wake_status", arguments: args } }),
    })).json()).result;
  let res = await rpc({});
  assert.equal(JSON.parse(res.content[0].text).unlocked, false);
  await unlock(w);
  res = await rpc({});
  assert.equal(JSON.parse(res.content[0].text).unlocked, true);
  assert.equal((await rpc({ day: "nope" })).isError, true);
});
