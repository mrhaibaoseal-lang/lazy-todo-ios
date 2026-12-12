// 給其他 Worker 用的推播入口（Service Binding，名稱 PushHub）。
// 只有同一個 Cloudflare 帳號、在 wrangler.toml 綁定的 Worker 能呼叫，公開網址打不到。
//
// 其他 Worker 的 wrangler.toml：
//   [[services]]
//   binding = "PUSH"
//   service = "lazytodo-muse"
//   entrypoint = "PushHub"
// 程式裡：await env.PUSH.notify({ app: "imbroke", title: "…", body: "…", open: "imbrokeaf://pending" })
// 詳細用法見 repo 的 HANDOFF.md「Bark 推播」。

import { WorkerEntrypoint } from "cloudflare:workers";
import { sendPush, notifyReleases, PUSH_APPS } from "./push.js";

export class PushHub extends WorkerEntrypoint {
  /**
   * 其他 App 推一則。msg：{ app, title, body?, open?, urgent?, name?, icon?, id? }。回 { status, ok, message }。
   * 通知大標題＝App 名字（PUSH_APPS 裡有就用那個，不然用 name），副標題＝title。
   */
  async notify(msg) {
    const app = String(msg?.app || "").trim().toLowerCase();
    if (!/^[a-z0-9-]{2,20}$/.test(app) || app === "lazytodo") return { status: "invalid", ok: false, message: "app 要是 2–20 個小寫英數字（不能用 lazytodo）" };
    const { title, body, open, urgent, name, icon, id } = msg || {};
    const known = Object.hasOwn(PUSH_APPS, app) ? app : null;
    return sendPush(this.env, { source: `app:${app}`, app: known, appName: known ? undefined : (typeof name === "string" ? name : app), title, body, open, urgent, icon, id });
  }

  /** feather-source Worker 排程呼叫：各 App 最新一版 [{ repo, tag, name, version, build, notes }]。 */
  async releases(apps) {
    return notifyReleases(this.env, apps);
  }
}
