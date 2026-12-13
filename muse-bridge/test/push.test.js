import { test, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import worker, { PushHub } from "../src/index.js";
import { resetSchemaFlagForTests } from "../src/core.js";
import {
  checkOpen, barkKey, sendPush, notifyReleases, remindStaleInbox, resetPushSchemaFlagForTests, PUSH_LIMITS, encryptPayload,
} from "../src/push.js";
import { fakeD1 } from "./d1.js";

const KEY = "AbCdEf1234567890xyz";
const EK = "0123456789abcdef0123456789abcdef";

async function decrypt(ek, b) {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", enc.encode(ek), { name: "AES-GCM" }, false, ["decrypt"]);
  const data = Uint8Array.from(atob(b.ciphertext), (c) => c.charCodeAt(0));
  return JSON.parse(new TextDecoder().decode(await crypto.subtle.decrypt({ name: "AES-GCM", iv: enc.encode(b.iv) }, key, data)));
}
const BASE = "https://lazytodo-muse.mr-haibaoseal.workers.dev";
let env, sent, realFetch;

function fakeBark(status = 200, code = 200) {
  return async (url, init) => {
    const raw = JSON.parse(init.body);
    // 測試方便：把解密後的內容攤開在 body，原始送出的放 raw
    sent.push({ url, raw, body: { ...raw, ...(raw.ciphertext ? await decrypt(EK, raw) : {}) } });
    return new Response(JSON.stringify({ code, message: "x" }), { status });
  };
}

beforeEach(() => {
  resetSchemaFlagForTests();
  resetPushSchemaFlagForTests();
  env = { DB: fakeD1(), BARK_KEY: KEY, BARK_ENC_KEY: EK };
  sent = [];
  realFetch = globalThis.fetch;
  globalThis.fetch = fakeBark();
});
afterEach(() => { globalThis.fetch = realFetch; });

test("金鑰：整串網址貼進來也認得，亂打的不認", () => {
  assert.equal(barkKey({ BARK_KEY: ` ${KEY} ` }), KEY);
  assert.equal(barkKey({ BARK_KEY: `https://api.day.app/${KEY}/這裡改成你自己的推送內容` }), KEY);
  assert.equal(barkKey({ BARK_KEY: "有空白 的" }), null);
  assert.equal(barkKey({}), null);
});

test("連結白名單", () => {
  const ok = (s) => assert.ok(checkOpen(s, {}).url, s);
  const bad = (s) => assert.ok(checkOpen(s, {}).error, s);
  ok("i"); ok("f"); ok("lazytodo://inbox"); ok("lazytodo://backup"); ok("lazytodo://calendar/2026-12-20"); ok("lazytodo://note/ABC-123");
  ok("feather://"); ok("shiftpay://pending"); ok("imbrokeaf://pending");
  ok(`${BASE}/o/x`); ok("https://github.com/mrhaibaoseal-lang/lazy-todo-ios/actions");
  bad("https://evil.example.com/"); bad("https://github.com/someone-else/x"); bad("http://lazytodo-muse.mr-haibaoseal.workers.dev/");
  bad("javascript://alert(1)"); bad("lazytodo://settings/delete-all"); bad("ufc://home"); bad("shiftpay://a b");
  bad("https://user:pw@lazytodo-muse.mr-haibaoseal.workers.dev/");
  assert.ok(checkOpen("ufc://home", { PUSH_EXTRA_SCHEMES: "ufc, x" }).url);
  assert.equal(checkOpen("", {}).url, null);
});

test("沒設金鑰就安靜跳過，不打 Bark", async () => {
  delete env.BARK_KEY;
  const r = await sendPush(env, { source: "ai", title: "嗨" });
  assert.equal(r.status, "off");
  assert.equal(sent.length, 0);
  const off = await sendPush({ ...env, BARK_KEY: KEY, PUSH_OFF: "1" }, { source: "ai", title: "嗨" });
  assert.equal(off.status, "off");
  // 只有金鑰、沒有加密金鑰：一律不推明文
  const plain = await sendPush({ ...env, BARK_KEY: KEY, BARK_ENC_KEY: undefined }, { source: "ai", title: "嗨" });
  assert.equal(plain.status, "off");
  assert.match(plain.message, /加密/);
  assert.equal(sent.length, 0);
});

test("推一則：POST、金鑰在內容裡、回覆不含金鑰、紀錄不含內容", async () => {
  const r = await sendPush(env, { source: "ai", app: "lazytodo", title: "交報告", body: "明天中午前", open: "t", urgent: true });
  assert.equal(r.status, "sent");
  assert.equal(sent.length, 1);
  assert.equal(sent[0].url, "https://api.day.app/push");
  assert.equal(sent[0].body.device_key, KEY);
  assert.equal(sent[0].body.title, "金魚腦");
  assert.equal(sent[0].body.subtitle, "交報告");
  assert.equal(sent[0].body.group, "金魚腦");
  assert.equal(sent[0].body.url, "lazytodo://today");
  assert.equal(sent[0].body.level, "timeSensitive");
  assert.ok(!JSON.stringify(r).includes(KEY));
  // 明文欄位只有金鑰、等級、分組、加密資料，看不到內容
  assert.deepEqual(Object.keys(sent[0].raw).sort(), ["ciphertext", "device_key", "group", "iv", "level"]);
  assert.ok(!JSON.stringify(sent[0].raw).includes("交報告"));
  assert.ok(!JSON.stringify(sent[0].raw).includes(EK));
  const rows = env.DB.raw.prepare("SELECT * FROM muse_push").all();
  assert.equal(rows.length, 1);
  assert.ok(!JSON.stringify(rows).includes("交報告"));
});

test("Bark 回錯誤時不洩漏金鑰", async () => {
  globalThis.fetch = fakeBark(400, 400);
  const r = await sendPush(env, { source: "ai", title: "x" });
  assert.equal(r.status, "failed");
  assert.ok(!r.message.includes(KEY));
  globalThis.fetch = async () => { throw new Error(`boom https://api.day.app/${KEY}`); };
  const r2 = await sendPush(env, { source: "ai", title: "y" });
  assert.equal(r2.status, "failed");
  assert.ok(!r2.message.includes(KEY));
});

test("不合格的連結整則不推", async () => {
  const r = await sendPush(env, { source: "ai", title: "x", open: "https://evil.example.com" });
  assert.equal(r.status, "invalid");
  assert.equal(sent.length, 0);
});

test("10 分鐘內同樣內容只推一次；每小時上限", async () => {
  assert.equal((await sendPush(env, { source: "ai", title: "同一則" })).status, "sent");
  assert.equal((await sendPush(env, { source: "ai", title: "同一則" })).status, "duplicate");
  for (let i = 1; i < PUSH_LIMITS.perSource.ai.hour; i++) assert.equal((await sendPush(env, { source: "ai", title: `第 ${i}` })).status, "sent");
  assert.equal((await sendPush(env, { source: "ai", title: "太多了" })).status, "limited");
  // 別的來源各自計算
  assert.equal((await sendPush(env, { source: "app:imbroke", title: "超支" })).status, "sent");
});

test("加密：AES-GCM，level／icon／url 都在密文裡", async () => {
  const r = await sendPush(env, { source: "ai", app: "lazytodo", title: "秘密標題", body: "秘密內容", open: "i" });
  assert.equal(r.status, "sent");
  const b = sent[0].raw;
  assert.equal(b.iv.length, 12);
  const plain = await decrypt(EK, b);
  assert.equal(plain.title, "金魚腦");
  assert.equal(plain.subtitle, "秘密標題");
  assert.equal(plain.body, "秘密內容");
  assert.equal(plain.level, "active");
  assert.equal(plain.url, "lazytodo://inbox");
  assert.ok(plain.icon);
  assert.equal(typeof (await encryptPayload(EK, "abcdefghijkl", {})), "string");
});

test("新版本：第一次只記下不推，之後新的才推", async () => {
  const v1 = [{ repo: "lazy-todo-ios", tag: "feather-v0.2.0-140", name: "金魚腦", version: "0.2.0", build: "140" }];
  const a = await notifyReleases(env, v1);
  assert.equal(a.pushed, 0);
  assert.equal(sent.length, 0);
  assert.equal((await notifyReleases(env, v1)).pushed, 0);
  const icon = "https://github.com/mrhaibaoseal-lang/lazy-todo-ios/releases/download/feather-v0.2.0-150/feather-icon.png";
  const v2 = [{ repo: "lazy-todo-ios", tag: "feather-v0.2.0-150", name: "金魚腦", version: "0.2.0", build: "150", icon, notes: "Merge pull request #42 from x/y\n\n加 Bark 推播\n細節" }];
  assert.equal((await notifyReleases(env, v2)).pushed, 1);
  assert.equal(sent[0].body.title, "金魚腦");
  assert.equal(sent[0].body.subtitle, "0.2.0 (150) 可以更新了");
  assert.equal(sent[0].body.icon, icon);
  assert.equal(sent[0].body.group, "金魚腦");
  assert.equal(sent[0].body.body, "點這則會先自動備份，再帶你去 Feather 更新。加 Bark 推播");
  assert.equal(sent[0].body.url, "lazytodo://backup");
  assert.equal((await notifyReleases(env, v2)).pushed, 0);
  // 學到的圖示給不在 PUSH_APPS 的 App 用（用名字對）；內建 App 用內建圖示
  await notifyReleases(env, [{ repo: "ufc", tag: "u1", name: "UFC FightCard", icon: "https://github.com/mrhaibaoseal-lang/ufc/releases/download/u1/feather-icon.png" }]);
  assert.equal(sent.at(-1).body.url, "feather://"); // 其他 App 照舊直接開 Feather
  await new PushHub({}, env).notify({ app: "ufc", name: "UFC FightCard", title: "今晚主賽" });
  assert.equal(sent.at(-1).body.icon, "https://github.com/mrhaibaoseal-lang/ufc/releases/download/u1/feather-icon.png");
  await sendPush(env, { source: "ai", app: "lazytodo", title: "測試" });
  assert.match(sent.at(-1).body.icon, /muse-bridge\/icons\/lazytodo\.png$/);
  // 別人網站的圖示不收
  await notifyReleases(env, [{ repo: "x", tag: "t1", name: "壞", icon: "https://evil.example/i.png" }]);
  assert.equal(env.DB.raw.prepare("SELECT COUNT(*) AS n FROM muse_push_icon WHERE name = '壞'").get().n, 0);
});

test("PushHub：其他 App 用自己的名字推，不能冒用金魚腦或 AI", async () => {
  const hub = new PushHub({}, env);
  const r = await hub.notify({ app: "imbroke", title: "本月超支 300 元", open: "imbrokeaf://pending" });
  assert.equal(r.status, "sent");
  assert.equal(sent[0].body.group, "ImbrokeAF");
  assert.match(sent[0].body.icon, /icons\/imbroke\.png$/);
  assert.equal(sent[0].body.title, "ImbrokeAF");
  assert.equal(sent[0].body.subtitle, "本月超支 300 元");
  await hub.notify({ app: "ufc", name: "UFC 賽程", title: "今晚主賽" });
  assert.equal(sent.at(-1).body.title, "UFC 賽程");
  assert.equal((await hub.notify({ app: "lazytodo", title: "冒用" })).status, "invalid");
  const rows = env.DB.raw.prepare("SELECT source FROM muse_push").all();
  assert.equal(rows[0].source, "app:imbroke");
  assert.equal((await hub.notify({ app: "", title: "x" })).status, "invalid");
  assert.equal((await hub.notify({ app: "Bad App!", title: "x" })).status, "invalid");
});

// ───────── 透過 MCP ─────────

const call = (path, init = {}) => worker.fetch(new Request(BASE + path, init), env);
async function museToken() {
  const page = await (await call("/setup", { method: "POST" })).text();
  return page.match(/ltm_[0-9a-f]+/)[0];
}
const rpc = (token, name, args) =>
  call("/mcp", {
    method: "POST",
    headers: { "content-type": "application/json", authorization: `Bearer ${token}` },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } }),
  }).then((r) => r.json());

test("lazytodo_push 工具", async () => {
  const t = await museToken();
  const r = await rpc(t, "lazytodo_push", { title: "記得帶電池", open: "lazytodo://todos" });
  assert.ok(!r.result.isError);
  assert.equal(JSON.parse(r.result.content[0].text).status, "sent");
  assert.equal(sent[0].body.url, "lazytodo://todos");
  assert.equal(sent[0].body.title, "金魚腦");
  assert.equal(sent[0].body.icon, "https://raw.githubusercontent.com/mrhaibaoseal-lang/lazy-todo-ios/main/muse-bridge/icons/lazytodo.png");
  // 薪水帳待確認：名字跟著 open
  await rpc(t, "lazytodo_push", { title: "新班表等你確認", open: "s" });
  assert.equal(sent.at(-1).body.title, "打工薪水帳");
  assert.equal(sent.at(-1).body.group, "打工薪水帳");
  assert.equal(sent.at(-1).body.url, "shiftpay://pending");
  assert.match(sent.at(-1).body.icon, /icons\/shiftpay\.png$/);
  for (const [open, k] of [["b", "imbroke"], ["f", "feather"]]) {
    await rpc(t, "lazytodo_push", { title: `圖示 ${k}`, open });
    assert.match(sent.at(-1).body.icon, new RegExp(`icons/${k}\\.png$`));
  }
  const bad = await rpc(t, "lazytodo_push", { title: "x", open: "https://phish.example" });
  assert.ok(bad.result.isError);
});

test("AI 寫入後自動推「收件匣有 N 件」，用固定 id 蓋掉舊的", async () => {
  const t = await museToken();
  const r = await rpc(t, "lazytodo_add", { items: [{ kind: "todo", title: "交分鏡" }, { kind: "todo", title: "買電池" }] });
  assert.ok(!r.result.isError);
  assert.match(r.result.content[0].text, /已自動推通知/);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].body.id, "lazytodo-inbox");
  assert.equal(sent[0].body.title, "金魚腦");
  assert.match(sent[0].body.subtitle, /Muse 幫你寫了東西，收件匣有 2 件/);
  assert.match(sent[0].body.body, /交分鏡|買電池/);
  assert.equal(sent[0].body.url, "lazytodo://inbox");
});

test("沒設金鑰時寫入照常、不提推播", async () => {
  delete env.BARK_ENC_KEY;
  const t = await museToken();
  const r = await rpc(t, "lazytodo_add", { items: [{ kind: "todo", title: "交分鏡" }] });
  assert.ok(!r.result.isError);
  assert.doesNotMatch(r.result.content[0].text, /推通知/);
  assert.equal(sent.length, 0);
});

test("收件匣放超過 2 小時沒匯入：白天催一次，半夜不催", async () => {
  const t = await museToken();
  delete env.BARK_KEY; // 寫入時先不推
  await rpc(t, "lazytodo_add", { items: [{ kind: "todo", title: "交分鏡" }] });
  env.BARK_KEY = KEY;
  const created = env.DB.raw.prepare("SELECT created_at FROM muse_inbox").get().created_at;
  // 台灣凌晨 3 點：不催
  const night = Date.UTC(2026, 11, 12, 19, 0) ; // 03:00 台灣
  env.DB.raw.prepare("UPDATE muse_inbox SET created_at = ?").run(night - 3 * 3600000);
  assert.equal(await remindStaleInbox(env, night), null);
  // 台灣早上 10 點：催一次
  const day = Date.UTC(2026, 11, 13, 2, 0);
  env.DB.raw.prepare("UPDATE muse_inbox SET created_at = ?").run(day - 3 * 3600000);
  const r = await remindStaleInbox(env, day);
  assert.equal(r.status, "sent");
  assert.match(sent[0].body.subtitle, /還有 1 件/);
  // 同一批不再催
  assert.equal(await remindStaleInbox(env, day + 1800000), null);
  assert.ok(created > 0);
});

test("排程：每日那個清紀錄，其他的看收件匣", async () => {
  const waits = [];
  const ctx = { waitUntil: (p) => waits.push(p) };
  worker.scheduled({ cron: "17 19 * * *" }, env, ctx);
  worker.scheduled({ cron: "*/30 * * * *" }, env, ctx);
  await Promise.all(waits);
});
