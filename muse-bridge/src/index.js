// Worker 入口。default＝一般網址；具名匯出 PushHub＝給其他 Worker 的推播入口（Service Binding，見 hub.js）。
// 程式都在 core.js；排程：每天 03:17 清過期的「按需看筆記」與推播紀錄，每 30 分鐘看收件匣有沒有放太久沒匯入（push.js）。
import { handle, ensureSchema } from "./core.js";
import { cleanupNotes } from "./notes.js";
import { cleanupSync } from "./sync.js";
import { cleanupPush, remindStaleInbox } from "./push.js";
export { PushHub } from "./hub.js";

export const DAILY_CRON = "17 19 * * *";

export default {
  fetch: (request, env) => handle(request, env),
  scheduled: (event, env, ctx) => {
    ctx.waitUntil((async () => {
      if (!env.DB) return;
      await ensureSchema(env.DB);
      if (!event?.cron || event.cron === DAILY_CRON) {
        await cleanupNotes(env);
        await cleanupPush(env);
        await cleanupSync(env);
      } else {
        await remindStaleInbox(env);
      }
    })());
  },
};
