// 測試用：Node 沒有 cloudflare:workers，給一個最小的 WorkerEntrypoint。
export class WorkerEntrypoint {
  constructor(ctx, env) { this.ctx = ctx; this.env = env; }
}
