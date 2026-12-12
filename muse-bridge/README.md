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
- **Claude 也能接**（1.1.0）：App 的設定頁可以另外產生一組 Claude 專用 token（`ltc_`），和 Muse 用同一個收件匣和快照，但可以單獨停用。

## 安全規則（1.1.0）

- **重送只收一次**：同樣內容 10 分鐘內（或還沒被 App 收走時）再送一次會被略過，工具會回「剛才已經送過」。
- **改東西前要先讀快照**：`lazytodo_change` 的 id 一定要在快照裡，否則拒絕。Worker 把快照裡看到的值（待辦標題／日期、筆記更新時間、專案名稱／日期、里程碑標題／日期）記成 `expect` 一起送給 App。
- **你改過的不直接套用**：App 套用前比對 `expect`，不一樣＝你在手機上改過 → 放到今日頁「要你確認」卡片。
- **要你按確認才做**：刪除（待辦、筆記、里程碑）、一次超過 3 個動作、整篇換掉筆記內容。App 舊版收到也一樣，刪除一律先問。
- **筆記整篇換內容的限制**：快照裡 `truncated: true`（全文比 1000 字長）或 `rich: true`（有圖片、分鏡、錄音、引用、格式等）的筆記，Worker 直接拒絕，只能用 `note_append`；App 端也會再檢查一次。
- 快照多了 `awaitingConfirm`：還在等你按的修改，AI 看得到就不會重送。

## Muse 能用的工具（MCP）

| 工具 | 做什麼 |
|---|---|
| `lazytodo_add` | 新增 1–50 筆。`kind`：`todo` 待辦、`note` 筆記（body 可用簡單 Markdown）、`checklist` 清單、`project` 專案＋日期表、`expense` 花費、`template` 範本、`gear` 器材、`todolist` 待辦清單、`drawer` 抽屜 |
| `lazytodo_change` | 改已有的東西 1–50 個動作：待辦完成／取消完成／修改／刪除、筆記加內容／修改／搬移／置頂／收起／刪除（進最近刪除）、專案修改（含課程的上課時段、Gemini 筆記本、第 1 週）／加日期、里程碑打勾／修改／刪除、花費修改／刪除、器材修改。快照裡沒有的 id 送出時就拒絕 |
| `lazytodo_read_snapshot` | 讀快照（可只看 todos／notes／projects／expenses／gear／names，可搜尋） |
| `lazytodo_summary` | 週／月摘要：完成幾件、快到期、逾期、花費 vs 預算（總額、分類、專案）、放太久的草稿 |
| `lazytodo_inbox_status` | 看還有哪些沒被 App 收走（pending），以及最近 24 小時 App 怎麼處理每一筆（recent：ok／notFound／duplicate…＋放到哪個清單／抽屜／專案） |
| `lazytodo_cancel` | 取消還沒被 App 收走的（用回覆裡的收件匣 id） |
| `lazytodo_read_note` | 看整篇筆記（含照片、截圖、分鏡、機位圖、PDF 頁面和圖裡辨識出的字）。使用者叫 AI 看某一篇時才用；第一次叫是「要求」，回 `pending`＋打開 App 的連結，使用者打開 App 自動上傳那一篇後再叫一次就是完整內容。存 7 天。見下面「按需看整篇筆記」 |
| `lazytodo_open_link` | 唯讀：拿「一鍵打開 App」的 https 網址（代號 i／t／f／s／b，見下面轉址頁）。用打工薪水帳、記帳的工具寫完後，跟它拿連結附在回覆最後；密語一直留在 Cloudflare |

同樣內容 10 分鐘內重送會被忽略（Muse 重試不會重複建立）。名稱（清單／抽屜／專案）要完整：有好幾個相近的就不猜，結果會寫在 inbox_status。

## 在 Muse 裡可以這樣說

- 學校：「把這學期導演分析課的作業和考試日期加到 LazyTodo 的學校清單」「把剛剛的課堂重點寫成筆記，掛在《導演分析課》專案底下」
- 拍片／攝影：「幫我建畢製專案，用拍片企劃範本、訪談組器材，1/10 開拍、3/1 交片，預算 2 萬」「外拍器材清單：A7IV、三腳架、Rode 麥克風」
- 生活：「午餐 120」「把買電池改到明天」「我交完報告了」「這週要交什麼？」「這個月預算還剩多少？」
- **讀信後幫你更新（A3）**：把老師或劇組的信貼給 Muse（或讓 Muse 讀 Gmail 連接器），說「照這封信更新 LazyTodo」。Muse 會先 `lazytodo_read_snapshot` 找到相關專案和待辦，再用 `lazytodo_change` 改日期（`todo_edit` 的 `due`、`milestone_edit` 的 `date`）或 `project_add_milestones` 加新日期；沒有的才用 `lazytodo_add` 新增。
- 定時摘要：在 Muse 設定每週日晚上「用 lazytodo_summary 給我這週摘要」。
- 看圖片筆記：「幫我看《12/20 拍攝 分鏡》」「看一下我昨天拍的簡報筆記，整理重點」。

## 按需看整篇筆記（1.3.0）

平常快照每篇只有前 1000 字、沒有圖（`rich=true` 的筆記 AI 只看得到標題）。使用者在聊天裡叫 AI 看某一篇，就是放行，不用在 App 按同意。

1. AI 用 `lazytodo_read_snapshot` 找 id，呼叫 `lazytodo_read_note(id)`。
2. 7 天內傳過、之後沒改 → 直接回：第 1 個內容是整篇文字（Markdown：內文、勾選、表格、劇本、每張圖的位置 `[圖 n]`＋圖裡辨識出的字、分鏡每格說明、機位圖用文字描述擺位、PDF 文字），後面是圖片（MCP `image` 格式，長邊最多 1568 像素）。圖多會分頁（每頁最多 8 張、約 3 MB），`page=2` 繼續；`images=false` 只要文字。
3. 還沒傳 → 回 `status: "pending"`＋`[打開金魚腦](…)` 連結。使用者點了打開 App，App 會自動上傳那一篇（今日頁頂端會閃「正在傳給 Claude／Muse」），好了再叫一次。30 分鐘內沒打開要重新要求。App 進背景、iOS 背景刷新時也會順便檢查。
4. 傳過之後使用者又改了 → 先回舊版（標明是舊的），同時請 App 重傳。
5. 使用者在 App 設定關掉「允許 AI 要求看完整筆記」、或那篇設成「不給 AI 看」→ AI 會收到原因。設定也可以選「每次傳之前先問我」。

**存哪、多久、誰看得到**：圖片放 R2 `lazytodo-files` 的 `ondemand/<筆記id>/<版本>/`，D1 `muse_note_share` 記清單；7 天後每日排程（台灣 03:17）刪掉，同一篇改過重傳會立刻刪舊版。只有 Muse／Claude token 能要求、能讀；給 Claude 的圖直接放在工具回覆裡、沒有網址；給 Muse 另外附 30 分鐘失效的 `/f/<隨機碼>` 圖片網址（以防 Muse 不吃 MCP 圖片格式）。App 設定頁可一鍵「清除已傳給 AI 的內容」。

**貼給 Muse 的一句話**：使用者叫你看金魚腦裡的某一篇筆記時，先用 lazytodo_read_snapshot 找 id，再用 lazytodo_read_note 讀；回 pending 就把連結給使用者，請他點了打開 App，他說好了再讀一次。如果看不到圖片，就開回覆最後的圖片網址。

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

## 寫完後一鍵打開 App（https 轉址頁 /o/…）

寫入要等你打開 App 才生效。Claude／Muse 的聊天會拿掉或點不開 `lazytodo://`、`feather://` 這種連結，所以 Worker 提供 https 轉址頁：點了先閃一下瀏覽器，再跳進 App（iOS 可能問一次「要在 … 打開嗎」；沒跳過去就點頁面上的大按鈕）。

網址是 `網址/o/<密語>/<代號>`。密語是 Worker 的密鑰 `OPEN_SECRET`，只存在 Cloudflare，不在 repo 裡，讓別人猜不到網址。

| 代號 | 跳到 |
|---|---|
| `i` | `lazytodo://inbox`：金魚腦今日頁最上面的「待確認／剛匯入」，並立刻同步收件匣 |
| `t` | `lazytodo://today`：金魚腦今日頁 |
| `f` | `feather://`：Feather |
| `s` | `shiftpay://pending`：打工薪水帳待確認 |
| `b` | `imbrokeaf://pending`：ImbrokeAF 待確認 |

### 設定密語（一次）
Cloudflare → Workers & Pages → `lazytodo-muse` → 設定（Settings）→ 變數和密鑰（Variables and Secrets）→ 新增 → 類型選「密鑰（Secret）」→ 名稱 `OPEN_SECRET`，值打 16～128 個英文字母／數字（可用 - _）→ 部署。沒設或太短，整個轉址頁都是 404、工具回覆也不附連結。想換網址就換密語，舊網址立刻失效。

### 規則
- 只認上面五個代號，其他（包括密語不對）一律 404；不需要 token、不帶資料、不讀寫資料庫，網址後面多帶的參數全部不理。
- 對應的 App 要已經登記這個連結開頭才跳得過去（金魚腦從 PR #32 起有 `lazytodo://inbox`）。
- 連結只負責打開 App：已處理過的不會重複套用，刪除、大量修改照樣要你在 App 裡按確認。
- `lazytodo_add`／`lazytodo_change` 寫入成功時，工具回覆最後會自動附上 `[打開金魚腦](網址/o/<密語>/i)`，AI 會轉給你，不用另外設定。
- 其他 App（打工薪水帳 `s`、記帳 `b`、Feather `f`）：AI 用 `lazytodo_open_link` 拿網址。密語不用告訴任何人、不要貼在聊天裡。

## 接到 App

LazyTodo → 今日頁右上角齒輪 → **Muse 連接** → 貼上「網址」和「App token」→ 按「連接並同步」。

## 接到 Muse

Muse → 設定 → **Connectors（連接器）** → **Add custom connector**：

- 網址：`網址/mcp`
- 驗證：Bearer token / API key → 貼「Muse token」
- 如果 Muse 只讓你填網址（或只給 OAuth 選項）：改填 setup 頁第三格那個「token 包在網址裡」的網址，驗證選 None。這個網址等於密碼，不要給別人。

也可以直接在 Muse 聊天說：「幫我加一個自訂連接器，名稱 LazyTodo，網址 …/mcp，用 Bearer token 驗證」，它會跳出安全的輸入框讓你貼 token。

## 接到 Claude

1. LazyTodo → 設定 → **Muse 連接** → 「Claude」區段 → **產生 Claude 連接網址** → 複製（只顯示這一次）。
2. Claude（網頁或 App）→ 設定 → **連接器** → **新增自訂連接器** → 名稱 `LazyTodo`，網址貼剛剛那個，驗證不用填（token 已經在網址裡）。
3. 不想讓 Claude 用了：同一個地方按「停用 Claude」，網址立刻失效，Muse 不受影響。按「換一組新的」舊網址也會失效。

## 忘了 token / 想換 token

Cloudflare → **Storage & Databases → D1 → lazytodo → Console**，執行：

```sql
DELETE FROM muse_config;
```

再打開 `網址/setup` 重新產生；App 和 Muse 都要貼新的，Claude 也要在 App 裡重新產生。

## 起床 App 解鎖訊號（給 Muse 推今日摘要）

起床 App 掃 QR／NFC 解除鬧鐘成功後，送一筆「解鎖事件」到這個 Worker；Muse 的輪詢腳本每分鐘來讀一次，看到今天解鎖了就叫醒 Muse 推今日摘要。
程式在 `src/wake.js`，資料表 `muse_wake` 每天一列，只存時間戳和事件 ID（UUID），留 14 天。

- **只認鬧鐘解鎖成功**：起床 App 只在「上膛後掃碼／NFC 解除成功、鬧鐘已取消」之後送；打開 App、進階頁的測試掃描都不送。
- **一天以 Asia/Taipei 凌晨 4:00 換日**：半夜 1 點測試鬧鐘算前一天，Muse 不會一早就推。
- **冪等**：同一天解鎖幾次，`eventId` 和 `unlockedAt` 都是當天第一次那筆、不會變；起床 App 背景重試同一筆不會重複算。
- **兩把權杖分開**：寫入權杖（`ltw_`）給起床 App，只能送事件；讀取權杖（`ltr_`）給 Muse，只能讀解鎖狀態，不能寫入、進不了 `/mcp` 和 `/api`。

### 設定（約 2 分鐘）

1. 瀏覽器打開 `網址/wake/setup` → 貼 LazyTodo 的 **App token**（lta_ 開頭）→ 產生兩把權杖（只顯示一次；重產會讓舊的兩把都失效）。
2. 起床 App → 進階 → 起床訊號（給 Muse）→ 打開開關、貼網址和**寫入權杖** → 儲存 → 「送測試事件」。
3. 把下面「貼給 Muse 的說明」貼給 Muse；**讀取權杖不要貼在聊天裡**，用 Muse 的安全輸入框給它。

| 方法 | 路徑 | 權杖 | 說明 |
|---|---|---|---|
| POST | `/wake/unlock` | 寫入 `ltw_` | 起床 App 送事件：`{ "eventId": UUID, "unlockedAt": "2026-12-11T07:42:10+08:00", "date": "2026-12-11", "test": false }`。`date` 只是參考，Worker 依 `unlockedAt` 自己算 |
| GET | `/wake/today` | 讀取 `ltr_`（或 Claude 的連接 token） | 今天解鎖了沒。`?date=YYYY-MM-DD` 看別天，`?test=1` 看最近一筆測試事件 |

MCP 也多一個唯讀工具 `lazytodo_wake_status`（內容同 `/wake/today`），在聊天裡問「我今天幾點起床」用。
格式或端點之後有改，要同步更新下面這段說明，再請使用者轉給 Muse。

### 貼給 Muse 的說明

```
起床 App × 今日摘要：輪詢腳本說明（Worker 端 v1）

【讀取端點】
GET https://lazytodo-muse.<你的子網域>.workers.dev/wake/today
（網址就是 LazyTodo 橋接的網址加上 /wake/today；使用者會給你完整網址）

【權杖】
標頭：Authorization: Bearer <讀取權杖，ltr_ 開頭>
權杖由使用者用安全輸入框給你，不要寫進聊天或程式碼。這把只能讀解鎖狀態，不能寫入或改任何東西。

【建議排程】
每天 Asia/Taipei 05:00–12:00，每 1 分鐘一次。

【回傳：還沒解鎖】HTTP 200
{
  "timezone": "Asia/Taipei",
  "date": "2026-12-11",
  "dayStartsAt": "2026-12-11T04:00:00+08:00",
  "unlocked": false,
  "eventId": null,
  "unlockedAt": null,
  "lastUnlockedAt": null,
  "unlockCount": 0,
  "test": false,
  "now": "2026-12-11T06:58:00+08:00"
}

【回傳：已解鎖】HTTP 200
{
  "timezone": "Asia/Taipei",
  "date": "2026-12-11",
  "dayStartsAt": "2026-12-11T04:00:00+08:00",
  "unlocked": true,
  "eventId": "3F2A9C1E-6B7D-4E21-9A0C-5D8E7F6A1B2C",
  "unlockedAt": "2026-12-11T07:42:10+08:00",
  "lastUnlockedAt": "2026-12-11T07:42:10+08:00",
  "unlockCount": 1,
  "test": false,
  "now": "2026-12-11T07:43:00+08:00"
}

【欄位】
- date：哪一天（Asia/Taipei，凌晨 4:00 換日，Worker 自己算，不用帶參數）
- eventId：當天第一次解鎖的事件 ID，當天不會再變
- unlockedAt：當天第一次解鎖時間（ISO 8601，+08:00）
- unlockCount、lastUnlockedAt：同一天又解鎖（例如午睡鬧鐘）才會變，不用理它

【什麼時候推摘要】
unlocked 為 true，且 eventId 和你上次推過的不同，才推一次今日摘要，推完把這個 eventId 存起來（要存在重開也不會消失的地方）。
同一天 eventId 不變，所以只會推一次；隔天會是新的 eventId。

【錯誤碼】
- 200：正常
- 400：date 參數格式錯（要 YYYY-MM-DD）
- 401：權杖錯或沒帶，請告訴使用者（可能重產過權杖），不要一直重試
- 404：網址錯（路徑要是 /wake/today）
- 405：方法錯（只能 GET）
- 5xx 或連不上：Worker 暫時有問題，下一分鐘再試就好

【測試】
1. 使用者在起床 App「進階 → 起床訊號 → 送測試事件」送一筆測試事件（不會影響真正的今天）。
2. 你讀 GET …/wake/today?test=1，會看到 "test": true、"unlocked": true 和新的 eventId。
3. 用同一套「eventId 沒推過才推」的邏輯跑一次，確認會推、而且只推一次；每送一次測試事件會換新的 eventId。
測試完記得把腳本改回讀 /wake/today（不帶 test=1）。

【原則】
這個端點只能讀解鎖狀態。不能遠端解鎖、改鬧鐘或影響起床 App；起床 App 也不會接受任何指令。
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
| GET | `/api/status` | 連線檢查：`{ ok, version, pending, snapshotUpdatedAt, claudeConnected }` |
| POST | `/api/claude-token` | 產生（換新）Claude token，回 `{ token, mcpUrl }`，舊的失效 |
| DELETE | `/api/claude-token` | 停用 Claude |
| GET | `/api/inbox` | 還沒 ack 的項目（最舊的在前，最多 500） |
| POST | `/api/ack` | `{ "ids": [...] }`，順便清掉 30 天前已 ack 的 |
| PUT | `/api/snapshot` | 上傳快照 JSON（最大 1.5 MB） |
| GET | `/api/note-requests` | AI 要看、還沒上傳的筆記 `{ requests: [{ noteId, requestedBy, requestedAt }], limits }`（30 分鐘內的） |
| PUT | `/api/note-content/<筆記id>/<版本>/<n>` | 上傳第 n 張圖（`image/jpeg`／`image/png`，每張 ≤5 MB，最多 40 張） |
| PUT | `/api/note-content/<筆記id>/<版本>` | 最後送：`{ title, updated, markdown, images: [{ n, mime, caption }] }` → 標成可讀 7 天、刪掉舊版本 |
| POST | `/api/note-refuse/<筆記id>` | `{ reason }`：不給看（設定關掉、單篇鎖住、使用者按不要） |
| GET | `/api/note-shares` | 目前可讀的筆記與被讀次數 |
| DELETE | `/api/note-content` | 一鍵清除全部已傳內容 |

收件匣項目：`{ id, kind, title, source, createdAt, ...欄位 }`，欄位見 `src/core.js` 的 `validateInboxItem`。
修改動作：`kind: "action"`，`{ id, action, targetId, title(新標題或空字串), label, expect, confirm?, basedOn, ...欄位 }`，欄位見 `validateAction`；欄位是空字串＝清掉。`source` 是 `muse` 或 `claude`；`confirm` 是 `delete`／`batch`／`rewrite`。
日期一律 `YYYY-MM-DD` 或 `YYYY-MM-DDTHH:mm`（台灣時間的牆上時間，不帶時區）。
