import { test } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { OPEN_TARGETS, openURL } from "../src/open.js";
import { fakeD1 } from "./d1.js";
import { resetSchemaFlagForTests } from "../src/core.js";

const BASE = "https://muse.example.workers.dev";
const SECRET = "Test1234abcdEFGH5678";
// 不給 DB：證明 /o 完全不碰 D1
const call = (path, init = {}, env = { OPEN_SECRET: SECRET }) => worker.fetch(new Request(BASE + path, init), env);

test("白名單：每個代號都轉到對的 App 連結", async () => {
  const want = { f: "feather://", i: "lazytodo://inbox", t: "lazytodo://today", s: "shiftpay://pending", b: "imbrokeaf://pending" };
  assert.deepEqual(Object.fromEntries(Object.entries(OPEN_TARGETS).map(([k, v]) => [k, v.url])), want);
  for (const [code, url] of Object.entries(want)) {
    const r = await call(`/o/${SECRET}/${code}`);
    assert.equal(r.status, 200, code);
    assert.equal(r.headers.get("cache-control"), "no-store");
    const body = await r.text();
    assert.ok(body.includes(`location.replace(${JSON.stringify(url)})`), code);
    assert.ok(body.includes(`href="${url}"`), code);
    assert.ok(!body.includes(SECRET), "頁面不能出現密語");
  }
});

test("結尾斜線、多帶參數不影響；參數不會出現在頁面裡", async () => {
  const r = await call(`/o/${SECRET}/i/?token=lta_secret&x=<b>`);
  assert.equal(r.status, 200);
  const body = await r.text();
  assert.ok(body.includes("lazytodo://inbox"));
  assert.ok(!body.includes("lta_secret") && !body.includes("<b>"));
});

test("密語不對、代號不在白名單、格式不對一律 404", async () => {
  const wrong = SECRET.slice(0, -1) + "X";
  for (const p of ["/o", "/o/", `/o/${SECRET}`, `/o/${SECRET}/`, `/o/${wrong}/f`, `/o/${SECRET}x/f`, `/o/${SECRET}/z`, `/o/${SECRET}/F`, `/o/${SECRET}/f/x`, `/o/f`]) {
    assert.equal((await call(p)).status, 404, p);
  }
});

test("沒設或設太短的密語：整個轉址頁關閉", async () => {
  assert.equal((await call(`/o/${SECRET}/f`, {}, {})).status, 404);
  assert.equal((await call("/o/short/f", {}, { OPEN_SECRET: "short" })).status, 404);
  assert.equal(openURL({}, BASE, "i"), null);
  assert.equal(openURL({ OPEN_SECRET: SECRET }, BASE, "i"), `${BASE}/o/${SECRET}/i`);
});

test("只收 GET／HEAD", async () => {
  assert.equal((await call(`/o/${SECRET}/f`, { method: "POST" })).status, 405);
  const h = await call(`/o/${SECRET}/f`, { method: "HEAD" });
  assert.equal(h.status, 200);
  assert.equal(await h.text(), "");
});

async function mcpAdd(env, args, name = "lazytodo_add") {
  resetSchemaFlagForTests();
  const f = (path, init = {}) => worker.fetch(new Request(BASE + path, init), env);
  if (!env.muse) {
    const page = await (await f("/setup", { method: "POST" })).text();
    env.muse = page.match(/ltm_[0-9a-f]+/)[0];
  }
  const res = await f("/mcp", {
    method: "POST",
    headers: { "content-type": "application/json", authorization: `Bearer ${env.muse}` },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } }),
  });
  const r = (await res.json()).result;
  return name === "lazytodo_add" ? r.content[0].text : r;
}

test("寫入成功後，工具回覆附 https 打開連結；失敗或沒設密語不附", async () => {
  const env = { DB: fakeD1(), OPEN_SECRET: SECRET };
  const ok = await mcpAdd(env, { items: [{ kind: "todo", title: "買電池" }] });
  assert.ok(ok.includes(`${BASE}/o/${SECRET}/i`), ok);
  const bad = await mcpAdd(env, { items: [{ kind: "nope", title: "x" }] });
  assert.ok(!bad.includes("/o/"), bad);
  const plain = { DB: fakeD1() };
  const noSecret = await mcpAdd(plain, { items: [{ kind: "todo", title: "買電池" }] });
  assert.ok(!noSecret.includes("/o/"), noSecret);
});

test("lazytodo_open_link：回完整網址、不寫入；代號不對或沒設密語回錯誤", async () => {
  const env = { DB: fakeD1(), OPEN_SECRET: SECRET };
  for (const code of ["f", "i", "t", "s", "b"]) {
    const r = await mcpAdd(env, { code }, "lazytodo_open_link");
    assert.ok(!r.isError, code);
    const data = JSON.parse(r.content[0].text);
    assert.equal(data.url, `${BASE}/o/${SECRET}/${code}`);
    assert.ok(data.markdown.includes(data.url));
  }
  const bad = await mcpAdd(env, { code: "x" }, "lazytodo_open_link");
  assert.equal(bad.isError, true);
  assert.equal(env.DB.raw.prepare("SELECT COUNT(*) AS n FROM muse_inbox").get().n, 0, "不能寫入收件匣");
  const off = await mcpAdd({ DB: fakeD1() }, { code: "f" }, "lazytodo_open_link");
  assert.equal(off.isError, true);
  assert.ok(!off.content[0].text.includes("/o/"));
});
