// 用 Node 內建 SQLite 模擬 Cloudflare D1（只做 Worker 用到的 prepare/bind/run/first/all）。
import { DatabaseSync } from "node:sqlite";

export function fakeD1() {
  const db = new DatabaseSync(":memory:");
  const stmt = (sql, params = []) => ({
    bind: (...p) => stmt(sql, p),
    async run() {
      const r = db.prepare(sql).run(...params);
      return { success: true, meta: { changes: Number(r.changes) } };
    },
    async first() {
      const row = db.prepare(sql).get(...params);
      return row ? { ...row } : null;
    },
    async all() {
      return { results: db.prepare(sql).all(...params).map((r) => ({ ...r })) };
    },
  });
  return { prepare: (sql) => stmt(sql), raw: db };
}
