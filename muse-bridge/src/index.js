// Worker 入口：主模組只能有 default export（其他具名 export 會被當成 entrypoint）。
// 程式都在 core.js；scheduled＝每日排程清掉過期的「按需看筆記」內容（notes.js）。
import { handle, ensureSchema } from "./core.js";
import { cleanupNotes } from "./notes.js";

export default {
  fetch: (request, env) => handle(request, env),
  scheduled: (event, env, ctx) => {
    ctx.waitUntil((async () => {
      if (!env.DB) return;
      await ensureSchema(env.DB);
      await cleanupNotes(env);
    })());
  },
};
