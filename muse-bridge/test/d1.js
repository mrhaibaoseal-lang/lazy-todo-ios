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

// 模擬 R2（只做 Worker 用到的 put/get/head/list/delete）。
export function fakeR2() {
  const m = new Map();
  return {
    map: m,
    async put(key, buf, opts = {}) { m.set(key, { buf: new Uint8Array(buf), type: opts.httpMetadata?.contentType, uploaded: new Date() }); },
    async get(key) {
      const o = m.get(key);
      if (!o) return null;
      return { arrayBuffer: async () => o.buf.buffer.slice(o.buf.byteOffset, o.buf.byteOffset + o.buf.byteLength), body: o.buf, size: o.buf.byteLength };
    },
    async head(key) { const o = m.get(key); return o ? { size: o.buf.byteLength } : null; },
    async list({ prefix = "" } = {}) {
      return { objects: [...m.entries()].filter(([k]) => k.startsWith(prefix)).map(([key, o]) => ({ key, size: o.buf.byteLength, uploaded: o.uploaded })), truncated: false };
    },
    async delete(keys) { for (const k of [].concat(keys)) m.delete(k); },
  };
}
