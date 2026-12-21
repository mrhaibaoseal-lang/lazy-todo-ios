// 測試用：把真正的 Worker 程式（muse-bridge）跑在本機，資料庫和 R2 用測試的模擬版。
import http from "node:http";
import worker from "../../muse-bridge/src/index.js";
import { fakeD1, fakeR2 } from "../../muse-bridge/test/d1.js";

const env = { DB: fakeD1(), FILES: fakeR2() };
const server = http.createServer(async (req, res) => {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  const body = Buffer.concat(chunks);
  const r = await worker.fetch(new Request(`http://localhost${req.url}`, { method: req.method, headers: req.headers, body: body.length ? body : undefined }), env, { waitUntil() {} });
  res.writeHead(r.status, Object.fromEntries(r.headers));
  res.end(Buffer.from(await r.arrayBuffer()));
});
server.listen(0, "127.0.0.1", async () => {
  const html = await (await worker.fetch(new Request("http://localhost/setup", { method: "POST" }), env)).text();
  console.log(JSON.stringify({ port: server.address().port, app: html.match(/lta_[0-9a-f]+/)[0] }));
});
process.stdin.on("end", () => process.exit(0)).resume();
