# LazyTodo × Muse 橋接（Cloudflare Worker）

讓 Meta 的 **Muse AI** 幫你用 LazyTodo 的幾乎所有東西：學校作業、拍片／攝影的器材清單和日期表、生活待辦、筆記、範本、記帳、器材庫；也能完成、修改、搬移、刪除已有的東西。

```
Muse ──(MCP 自訂連接器)──▶ Worker /mcp ──▶ D1 收件匣
                                           ▲      │
                     App 回前景：上傳快照 ─┘      ▼ App 回前景：拉取 → 建立 → ack
```

- **收件匣（inbox）**：Muse 寫進來的東西先放在 D1，App 打開時拉下來變成真的待辦／筆記／專案，再回報「收到了」（ack）。
- **快照（snapshot）**：App 每次打開都把目前的待辦、最近筆記、專案、本月花費、器材庫、清單／抽屜／範本名稱（都帶 id）上傳一份。Muse 讀快照找到 id，再用 `lazytodo_change` 排「修改動作」進收件匣；所有寫入都經過收件匣，App 打開時才套用。
- **token**：在 `/setup` 頁產生兩組（App 用一組、Muse 用一組），**只顯示一次**，D1 只存雜湊。repo 裡沒有任何 token。
- 用現有的 D1 `lazytodo`，資料表都以 `muse_` 開頭，Worker 第一次收到請求時自動建表，不用跑 migration。

## Muse 能用的工具（MCP）

| 工具 | 做什麼 |
|---|---|
| `lazytodo_add` | 新增 1–50 筆。`kind`：`todo` 待辦、`note` 筆記（body 可用簡單 Markdown）、`checklist` 清單、`project` 專案＋日期表、`expense` 花費、`template` 範本、`gear` 器材、`todolist` 待辦清單、`drawer` 抽屜 |
| `lazytodo_change` | 改已有的東西 1–50 個動作：待辦完成／取消完成／修改／刪除、筆記加內容／修改／搬移／置頂／收起／刪除（進最近刪除）、專案修改／加日期、里程碑打勾／修改／刪除 |
| `lazytodo_read_snapshot` | 讀快照（可只看 todos／notes／projects／expenses／gear／names，可搜尋） |
| `lazytodo_summary` | 週／月摘要：完成幾件、快到期、逾期、花費 vs 預算（總額、分類、專案）、放太久的草稿 |
| `lazytodo_inbox_status` | 看還有哪些沒被 App 收走 |

## 在 Muse 裡可以這樣說

- 學校：「把這學期導演分析課的作業和考試日期加到 LazyTodo 的學校清單」「把剛剛的課堂重點寫成筆記，掛在《導演分析課》專案底下」
- 拍片／攝影：「幫我建畢製專案，用拍片企劃範本、訪談組器材，1/10 開拍、3/1 交片，預算 2 萬」「外拍器材清單：A7IV、三腳架、Rode 麥克風」
- 生活：「午餐 120」「把買電池改到明天」「我交完報告了」「這週要交什麼？」「這個月預算還剩多少？」
- **讀信後幫你更新（A3）**：把老師或劇組的信貼給 Muse（或讓 Muse 讀 Gmail 連接器），說「照這封信更新 LazyTodo」。Muse 會先 `lazytodo_read_snapshot` 找到相關專案和待辦，再用 `lazytodo_change` 改日期（`todo_edit` 的 `due`、`milestone_edit` 的 `date`）或 `project_add_milestones` 加新日期；沒有的才用 `lazytodo_add` 新增。
- 定時摘要：在 Muse 設定每週日晚上「用 lazytodo_summary 給我這週摘要」。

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

## 起床 App 解鎖訊號（給 Muse 推今日摘要）

起床 App 掃碼解除鬧鐘後，把「幾點解鎖」送到這個 Worker；Muse 每分鐘來看一次，看到解鎖就推今日摘要。
程式在 `src/wake.js`，資料表 `muse_wake` 每天一列，只存時間戳（第一次／最後一次解鎖、次數、摘要送出時間），留 14 天。

**一天的分界是台灣時間凌晨 4:00**：凌晨 1 點測試鬧鐘算前一天，Muse 不會半夜推摘要。

### 設定（約 2 分鐘）

1. 瀏覽器打開 `網址/wake/setup` → 貼 LazyTodo 的 **App token**（lta_ 開頭）→ 產生 **起床 token**（ltw_ 開頭，只顯示一次）。
   起床 token 只能寫解鎖時間，讀不到待辦、筆記；重產會讓舊的失效。
2. 起床 App → 進階 → 起床訊號（給 Muse）→ 打開開關、貼網址和起床 token → 儲存 → 測試連線（不會記成今天起床）。
3. 把下面那段貼給 Muse，讓它寫輪詢腳本。Muse 用它原本的 **Muse token**（ltm_ 開頭）。

| 方法 | 路徑 | token | 說明 |
|---|---|---|---|
| POST | `/wake/unlock` | 起床 | `{ "unlockedAt": 毫秒數字 或 帶時區的 ISO }`，省略＝現在。同一個時間重送不重複算 |
| POST | `/wake/ping` | 起床 | 只檢查 token |
| GET | `/wake/today[?day=YYYY-MM-DD]` | Muse（或 Claude） | 今天解鎖了沒 |
| POST | `/wake/summary-sent[?day=YYYY-MM-DD]` | Muse（或 Claude） | 標記今天的摘要已送；還沒解鎖回 409 |

MCP 也多一個唯讀工具 `lazytodo_wake_status`（同 `/wake/today` 的內容），在聊天裡問「我今天幾點起床」用。

### 貼給 Muse 的說明

```
請寫一個早上的背景輪詢腳本，起床解鎖後推今日摘要給我：

- 時間：每天台灣時間 05:00–12:00，每 1 分鐘一次。
- 讀取：GET {網址}/wake/today
  標頭：Authorization: Bearer {你的 Muse token，ltm_ 開頭}
- 回傳範例（時間都是台灣時間 +08:00）：
  {
    "day": "2026-12-11",
    "dayStartsAt": "2026-12-11T04:00:00+08:00",
    "unlocked": true,
    "firstUnlockAt": "2026-12-11T07:42:10+08:00",
    "lastUnlockAt": "2026-12-11T07:42:10+08:00",
    "unlockCount": 1,
    "summarySentAt": null,
    "now": "2026-12-11T07:43:00+08:00"
  }
  還沒解鎖時 unlocked 是 false，三個時間是 null。
- 規則：unlocked 為 true 且 summarySentAt 為 null，才生成並推今日摘要。
- 推完之後：POST {網址}/wake/summary-sent（同一個標頭），這天就不會再推。
  就算你的腳本沒記住狀態，靠 summarySentAt 也不會重複推。
- 「今天」以台灣時間凌晨 4:00 換日，Worker 會自己算，不用帶 day。
- 401 代表 token 錯，請告訴我；連線失敗下一分鐘再試就好。
- 這個端點只能讀解鎖時間和標記摘要已送，不能改鬧鐘；起床 App 也不會接受任何指令。
```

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
| PUT | `/api/snapshot` | 上傳快照 JSON（最大 1.5 MB） |

收件匣項目：`{ id, kind, title, source, createdAt, ...欄位 }`，欄位見 `src/core.js` 的 `validateInboxItem`。
修改動作：`kind: "action"`，`{ id, action, targetId, title(新標題或空字串), label, ...欄位 }`，欄位見 `validateAction`；欄位是空字串＝清掉。
日期一律 `YYYY-MM-DD` 或 `YYYY-MM-DDTHH:mm`（台灣時間的牆上時間，不帶時區）。
