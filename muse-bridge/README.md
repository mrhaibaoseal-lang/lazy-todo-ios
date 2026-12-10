# LazyTodo × Muse 橋接（Cloudflare Worker）

讓 Meta 的 **Muse AI** 幫你把東西寫進 LazyTodo：學校作業、拍片／攝影的器材清單和日期表、生活待辦、筆記、範本、記帳。

```
Muse ──(MCP 自訂連接器)──▶ Worker /mcp ──▶ D1 收件匣
                                           ▲      │
                     App 回前景：上傳快照 ─┘      ▼ App 回前景：拉取 → 建立 → ack
```

- **收件匣（inbox）**：Muse 寫進來的東西先放在 D1，App 打開時拉下來變成真的待辦／筆記／專案，再回報「收到了」（ack）。
- **唯讀快照（snapshot）**：App 每次打開都把目前的待辦、最近筆記、專案、清單／抽屜／範本名稱上傳一份。Muse 只能讀，不能改。
- **token**：在 `/setup` 頁產生兩組（App 用一組、Muse 用一組），**只顯示一次**，D1 只存雜湊。repo 裡沒有任何 token。
- 用現有的 D1 `lazytodo`，資料表都以 `muse_` 開頭，Worker 第一次收到請求時自動建表，不用跑 migration。

## Muse 能用的工具（MCP）

| 工具 | 做什麼 |
|---|---|
| `lazytodo_add` | 一次寫 1–50 筆。`kind`：`todo` 待辦、`note` 筆記（body 可用簡單 Markdown）、`checklist` 清單、`project` 專案＋日期表、`expense` 花費、`template` 範本 |
| `lazytodo_read_snapshot` | 讀 App 的唯讀快照（可只看 todos／notes／projects／names，可搜尋） |
| `lazytodo_inbox_status` | 看還有哪些沒被 App 收走 |

## 部署（第一次，約 5 分鐘）

1. 打開 Cloudflare 後台 → 左邊 **Workers & Pages** → **Create（建立）** → **Import a repository（匯入存放庫）**。
2. 選 GitHub、授權後選 `mrhaibaoseal-lang/lazy-todo-ios`。
3. 設定：
   - **Project name**：`lazytodo-muse`（要跟 `wrangler.toml` 的 name 一樣）
   - **Root directory**（進階設定裡）：`muse-bridge`
   - **Build command**：留空
   - **Deploy command**：`npx wrangler deploy`（預設值就是）
4. 按 **Deploy**。完成後會看到網址，像 `https://lazytodo-muse.你的子網域.workers.dev`。
5. 用瀏覽器打開 `網址/setup` → 按「產生 token」→ 把整頁內容存到備忘錄（只會顯示這一次）。

之後 main 有改到 `muse-bridge/` 就會自動重新部署，token 不會變。

## 接到 App

LazyTodo → 今日頁右上角齒輪 → **Muse 連接** → 貼上「網址」和「App token」→ 按「連接並同步」。

## 接到 Muse

Muse → 設定 → **Connectors（連接器）** → **Add custom connector**：

- 網址：`網址/mcp`
- 驗證：Bearer token / API key → 貼「Muse token」
- 如果 Muse 只讓你填網址（或只給 OAuth 選項）：改填 setup 頁第三格那個「token 包在網址裡」的網址，驗證選 None。這個網址等於密碼，不要給別人。

也可以直接在 Muse 聊天說：「幫我加一個自訂連接器，名稱 LazyTodo，網址 …/mcp，用 Bearer token 驗證」，它會跳出安全的輸入框讓你貼 token。

## 忘了 token / 想換 token

Cloudflare → **Storage & Databases → D1 → lazytodo → Console**，執行：

```sql
DELETE FROM muse_config;
```

再打開 `網址/setup` 重新產生；App 和 Muse 都要貼新的。

## 開發

```bash
cd muse-bridge
npm test                     # Node 22 內建 SQLite 模擬 D1
npx wrangler dev             # 本機跑（會用本機 D1）
```

注意：`src/index.js` 只能有 default export（Workers 會把具名 export 當成 entrypoint），程式寫在 `src/core.js`。

## App API（給 LazyTodo App，Bearer App token）

| 方法 | 路徑 | 說明 |
|---|---|---|
| GET | `/api/status` | 連線檢查：`{ ok, version, pending, snapshotUpdatedAt }` |
| GET | `/api/inbox` | 還沒 ack 的項目（最舊的在前，最多 500） |
| POST | `/api/ack` | `{ "ids": [...] }`，順便清掉 30 天前已 ack 的 |
| PUT | `/api/snapshot` | 上傳快照 JSON（最大 512 KB） |

收件匣項目：`{ id, kind, title, source, createdAt, ...欄位 }`，欄位見 `src/core.js` 的 `validateInboxItem`。
日期一律 `YYYY-MM-DD` 或 `YYYY-MM-DDTHH:mm`（台灣時間的牆上時間，不帶時區）。
