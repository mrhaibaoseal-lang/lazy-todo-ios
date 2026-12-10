// Worker 入口：主模組只能有 default export（其他具名 export 會被當成 entrypoint）。
// 程式都在 core.js。
import { handle } from "./core.js";

export default {
  fetch: (request, env) => handle(request, env),
};
