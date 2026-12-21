# 電腦版同步：格式與 API（第一階段）

規劃：https://claude.ai/artifact/8U5GteoHVxmgssTxnJFzaT 。畫面草稿 W1–W10：https://claude.ai/artifact/FDKDHNjYxJCCxtcMMi458w

手機（Swift）、雲端（`muse-bridge/src/sync.js`）、電腦（`desktop/`）都照這份寫。**改格式要三邊一起改。**

第一階段原則：**手機的資料是正本，手機只上傳，不從雲端改自己的資料庫。** 電腦的新增／修改走現有收件匣，由 `MuseSync.pullInbox` 套用。

## 資料

| kind | JSON 內容（`Backup.swift` 的 DTO） |
|---|---|
| `drawer` | `DrawerDTO` |
| `list` | `TodoListDTO` |
| `note` | `NoteDTO`（`blocksData` 是 base64 的 `[Block]` JSON） |
| `todo` | `TodoDTO` |
| `project` | `ProjectDTO`（含 `milestones`，依 id 排序） |
| `expense`／`gear`／`gearkit`／`prompt`／`template` | 對應的 DTO（電腦第一版先存不顯示） |

- 日期 ISO 8601 UTC（`.iso8601`，沒有小數秒）；沒有值的欄位省略。`blocksData` 裡面若有日期是 Swift 預設格式（2001-01-01 起的秒數）。
- 只有日期沒有時間的待辦，存的是手機當地（台灣）那天 00:00 的 UTC 時間。
- 看不懂的欄位和區塊種類一律忽略、不報錯。
- DTO 新增的選填欄位（舊備份沒有，要能照讀）：`DrawerDTO.role`、`ProjectDTO.classSlots／geminiURL／termStart`、`TodoDTO.repeatSpawned／spawnedNextID`、`NoteDTO.pdfOCRPending`、`MilestoneDTO.eventID`。
- 檔案路徑 `Photos/<名>`、`PDFs/<名>`、`Icons/<名>`，和手機 App Group 資料夾相同；縮圖是同資料夾的 `t_<名>`（PDF 縮圖是 `t_<名>.jpg`）。**錄音 `Audio/` 不上傳。** 檔案一旦存了就不會改內容，所以同名不用重傳。

## API（全部在 `lazytodo-muse` Worker）

權杖放 `Authorization: Bearer …`。手機＝App token（`lta_`，`MuseKeychain`）；電腦＝`ltd_`。

### 手機

| 方法 | 路徑 | 說明 |
|---|---|---|
| POST | `/api/sync/push` | `{ records: [{kind, id, hash, json}], deletes: [{kind, id}], confirmedDeletes?, done? }`。`json` 是**字串**；`hash`＝該字串 UTF-8 的 SHA-256（小寫 hex）；id 用大寫 UUID 字串。一次最多 200 筆，手機端請控制在約 900 KB（單筆超過就自己一批）。任何一筆格式錯＝400、整批不寫。一次刪 10 筆以上沒帶 `confirmedDeletes: true`＝409 `{needConfirm}`。這一輪最後一次帶 `done: true`，**沒有東西要送也要送一次空的** |
| GET | `/api/sync/manifest` | `{ records: [{kind, id, hash}] }` 雲端現有的（不含已刪） |
| GET | `/api/sync/files` | `{ files: [{path, size}] }` |
| PUT | `/api/sync/file/<資料夾>/<檔名>` | 內容就是檔案。回 `{used, warn}`；413 太大（90 MB）；507 雲端滿了（9.9 GB） |
| POST | `/api/sync/pair` | `{ code: "123456", expiresAt: 毫秒 }`，10 分鐘有效、只能用一次、猜錯 5 次作廢 |
| GET／DELETE | `/api/sync/devices`、`/api/sync/devices/<id>` | `{ devices: [{id, name, createdAt, lastSeen}] }`；刪除＝那台立刻失效 |
| GET | `/api/sync/status` | `{ records, lastPhoneSync, fileBytes, warnBytes, maxBytes }` |
| GET | `/api/sync/pull`、`/record`、`/file/…` | 同電腦；「從雲端補回」用 |

### 電腦

| 方法 | 路徑 | 說明 |
|---|---|---|
| POST | `/api/sync/pair/claim` | 不用權杖。`{ code, name }` → `{ token, deviceId }`；錯＝403 |
| GET | `/api/sync/pull?since=<seq>` | `{ records: [{kind, id, seq, hash, deleted, json | large: true}], next, more, lastPhoneSync, ops? }`。`more` 就用 `next` 再拿。`ops` 只在最後一頁：`[{id, ackedAt, status?, detail?}]` |
| GET | `/api/sync/record?kind=&id=` | `large: true` 的那筆 JSON |
| GET | `/api/sync/file/<資料夾>/<檔名>` | 照片、PDF、圖示 |
| POST | `/api/sync/ops` | `{ ops: [{uid, item}] }` → `{ results: [{uid, ok | error}] }`，一次最多 50。`uid` 是電腦產生的 UUID，就是收件匣 id，重送不會重複。`item` 和 `lazytodo_add`／`lazytodo_change` 一筆相同；修改可帶 `expect: {title, due}`（台灣牆上時間 `YYYY-MM-DD` 或 `YYYY-MM-DDTHH:mm`，沒有＝空字串），手機上已經不一樣就會等使用者確認 |

電腦把自己還沒生效的修改疊在畫面上；某筆 `ackedAt` 有值、而且 `lastPhoneSync > ackedAt` 才拿掉（那時雲端已經是新資料）。`status` 是 `awaitingConfirm` 就顯示「等手機確認」。

## 手機端要做的（第一階段）

1. **補備份漏掉的欄位**（上面「DTO 新增的選填欄位」），`snapshot` 與 `apply` 兩邊都要；加測試：舊備份 JSON 照讀、新欄位來回不掉。
2. **`DesktopSync`**：把 `Backup.snapshot` 轉成上面的 records。JSON 用 `.sortedKeys`＋`.iso8601`，內容沒變 hash 就要一樣（關聯陣列先依 id 排序）。
   - 上次送過的 `kind/id → hash` 存成 Application Support 裡的檔案（**不在 App Group、不加 SwiftData 欄位**）。新的或 hash 不同＝上傳；以前有現在沒有＝刪除。伺服器回 200 之後才更新紀錄。
   - 沒有這個檔（第一次、重裝）就先拿 `/api/sync/manifest` 當作上次的紀錄。
   - **防清空**：下面任一種情況就不送刪除，設定頁和今日頁顯示「手機少了 N 筆，要連雲端一起刪嗎？」，使用者按了才帶 `confirmedDeletes: true`：①一次要刪 10 筆以上；②筆記和待辦都變成 0 筆但上次有；③`Persistence.warning != nil`（資料庫沒正常打開）——這種連上傳都不要做。
   - 時機：`MuseSync.sync` 的 **ack 之後**、`uploadSnapshotOnLeave`、背景刷新。同時只跑一個。失敗不能影響原本的收件匣同步，也不能卡畫面（編碼、雜湊、傳檔放背景；SwiftData 只在 main actor 讀）。
   - 檔案：比對 `/api/sync/files`（結果可存本機），缺的才傳，記錄都送完後才傳檔案；507 就停下來並在設定頁說明。
3. **設定頁「電腦版」**（Muse 連接頁旁邊，要先連好 Worker 才能開）：同步開關（**預設關閉**）、狀態與上次同步、用量（9 GB 變橘色）、「產生配對碼」（大字、倒數）、已連線的電腦與停用、「從雲端補回缺少的」（拿全部 records 組成 `BackupFile` 走 `Backup.apply`，只補缺的，再補檔案）。
4. `MusePendingConfirm.sourceName`、今日頁卡片：`source == "desktop"` 顯示「電腦版」。
5. 不能改：SwiftData 模型、資料庫路徑、App Group、`CLAUDE.md`「發佈前資料備份」列的東西。PR 要有「資料安全」一段。
