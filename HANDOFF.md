# HANDOFF

## 現況總覽（2026-12-10 更新，接手先看這段）
- 正式版功能都已上線（筆記編輯器、分享選單、小工具、專案、待辦／行事曆、記帳器材、AI、課堂錄音、Muse 橋接），細節在下面各節，越下面越新。
- 早期試水溫版的 SPEC.md、使用說明.md 已刪除；`正式版計畫.md` 是每次規劃定案的規格累積。
- **CI（`.github/workflows/build.yml`）**：PR 跑測試（兩台平行：shard a＝前半介面測試，shard b＝其他全部，新加的測試自動落在 b）＋另一台同時打包；合併進 main 只打包＋發佈（不重跑測試，約 10 分鐘）；只改 muse-bridge／文件／design 不觸發；同一 PR 新 push 取消舊的；介面測試失敗自動重試一次；發佈到 Feather 失敗會再試 2 次。新增介面測試要分到 shard a 就把名字加進 `SHARD_A`。
- 使用者偏好：一次做完、CI 過就自己合併發佈、最後一次回報。
- **每次發佈前確保使用者資料已備份（固定流程，2026-12-13 起）**：規則寫在 `CLAUDE.md`「發佈前資料備份」；做法見本檔最後「自動備份」一節。

## 歷史紀錄：試水溫版到第 7 階段（2026-12-09）
- 試水溫版完成；打包規則已修正（PR #1：FlareStore App Group、build 號用 run_number、CLAUDE.md）。
- **正式版第 1 階段（本分支，已開 PR）**：
  - 資料層：SwiftData（`Shared/Models.swift`：Drawer／Note／TodoItem），存在 App Group 容器，不用 CloudKit；App Group 沒帶到時退回 App 沙盒。
  - `Shared/DateParser.swift`：抓「今天／明天／週五／下週三／12/25／下午3點」。`Shared/Capture.swift`：收進來 → 存筆記、猜抽屜；有日期自動變待辦（30 字內的短句只建待辦、不在筆記牆留卡）。
  - 介面（深色）：今日（首頁 D：大標題＋輸入框、彩色週條、當天待辦卡、今天翻到一則、抽屜像專輯）、筆記（B 錯落卡片牆／清單／抽屜、篩選膠囊、搜尋）、內頁 E2（半張卡、去過了／地圖／原貼文／分享）、抽屜管理（新增、刪除搬移、改名、色彩圖示、排序、關鍵字）、設定（診斷區、通知測試）。
  - 小工具仍是舊版：`WidgetSync` 把未完成待辦標題寫進 App Group 給它讀。
  - CI 現在在 PR 上也會編譯（不發佈）；只有 push main／手動才發佈到 Feather。
- **沒有 Mac，Swift 程式沒在本機編譯過**，一切以 CI 為準。

- **第 2 階段（同一個 PR #2，CI 編譯成功）筆記編輯器**：`Shared/Blocks.swift`（區塊模型、範本）、`LazyTodo/Views/Editor/`。區塊式編輯（大／小標題、文字、勾選、項目、收合、提示框、表格、網址預覽、子頁面一層、引用筆記、分隔線）、鍵盤上方玻璃膠囊工具列＋「＋」、「/」插入面板、打字捷徑（# - [] > ---、貼網址變預覽卡）、拖曳把手排序（也可長按選單上移下移）、引用筆記（@ 或面板；同步／連結／複製、「被哪些筆記引用」）、範本選擇（依抽屜推薦）、劇本模式（Enter 自動換格式）、封面色與圖示。內容有日期在離開編輯器時才自動建待辦。
  - 還沒做：圖片／機位圖／分鏡格區塊（面板中顯示灰色「之後」）、範本自己改自己加、網址標題抓取、封面圖示完整選擇器。
  - 限制：因為 Apple 玻璃效果 API 要新版 SDK，目前玻璃用 `.ultraThinMaterial` 模擬；之後可換 `glassEffect`。

- **第 3 階段（PR #3，CI 編譯成功）**：Share Extension `LazyTodoShare`（`com.mrhai.lazytodo.share`，同 App Group；IG／Threads／網頁／文字／截圖，先猜抽屜可改）；`Shared/Media.swift`（PhotoStore 照片存 App Group `Photos/`、OCR 用 Vision、LinkMeta 抓標題縮圖）；今日頁相簿選圖、開 App 問「要存剛剛複製的嗎」；編輯器圖片區塊（長按可辨識文字）；設定顯示照片用量。CI 的內嵌檢查與 ad-hoc 簽名已含分享選單。
  - 沒在實機驗證：分享選單重簽後是否還能讀 App Group（和小工具同類風險）、IG／Threads 實際分享出來的是 URL 還是文字。
  - 還沒做：每則筆記最多 4 張照片的硬限制（目前只限單次選取 4 張）、機位圖／分鏡格區塊。

- **第 4 階段（PR #4，CI 編譯成功）**：
  - 小工具（`LazyTodoWidget/`）：今日待辦、最新筆記（小／中）、快速輸入；直接讀 App Group 的 SwiftData。深層連結 `lazytodo://quick|today|note/<id>`（`Router.swift`、`RootView`）。
  - `Intents.swift`：「記一筆」App Intent（捷徑、動作按鈕、Siri）。
  - `ReviewScheduler.swift`：A（待辦前 3 天／1 天／當天）、D（拍片抽屜有日期的筆記，前一天 18:00 推未勾選的器材）、F（草稿抽屜 3 天沒動）；通知按鈕在 `NotificationHandler.apply` 真的改資料；Note.archived＋設定頁「已收起」。重排時機：App 回前景／進背景。
  - 機位圖畫板 `Views/Editor/CameraPlanView.swift`：格線、拖曳圖示（攝影機／演員／燈／道具／運動箭頭／文字）、旋轉、標籤、手繪。資料存在 Block.plan（座標為 0～1 比例）。
  - 沒在實機驗證：App Intent 在 Feather 重簽後是否出現在捷徑、小工具讀 SwiftData、通知排程、拖曳手感。
  - 還沒做：分鏡格區塊、機位圖匯出成圖片、控制中心按鈕（要 iOS 18 SDK）、範本自訂、封面圖示完整選擇器。

- **第 5 階段（PR #5，CI 編譯成功）**：分鏡格區塊（`StoryboardBlockView`，每格一張草圖＋說明＋鏡頭大小）、機位圖／分鏡匯出 PNG（`PlanImage`，ShareLink）、控制中心按鈕 `QuickAddControl`（iOS 18，`OpenURLIntent` 開 `lazytodo://quick`）、自訂範本（SwiftData `UserTemplate`；編輯器「⋯ → 存成範本」，範本頁長按重新命名／刪除）、玻璃效果在 iOS 26 用原生 `glassEffect`。
  - 沒在實機驗證：控制中心按鈕在 Feather 重簽後是否出現、PNG 匯出、分鏡草圖手感。
  - 自訂範本限制：只能「從筆記存成」，要修改既有範本＝重存一份再刪舊的；內建範本不能改或隱藏；圖片不進範本。

- **第 6 階段 圖示改版（同在 PR #5，CI 編譯成功）**：
  - 素材：`Assets/Icons.xcassets`（Fluent Emoji 3D 50 個，MIT，來源 npm `@lobehub/fluent-emoji-3d`；Simple Icons 24 個 App 圖示，CC0，做成圓角方塊）由三個 target 共用；`Assets/AppIcons.xcassets`（一般／深色／黑白 App 圖示，圖形 A「疊卡＋勾」，用腳本產生，主圖也複製到 `Assets/AppIcon-1024.png` 給 Feather 來源）。素材清單在 `Shared/IconCatalog.swift`。
  - `Shared/Icons.swift`：IconRef 字串（`emoji:`／`app:`／`img:`／`sf:`，沒前綴的舊資料當系統符號）、`IconView`、`IconStore`（上傳與自己畫的圖示存 App Group `Icons/`）、`AppSource`（依網址認出來源 App）。預設抽屜自動從舊 SF 符號遷移成立體圖示。
  - 日期列 W3（玻璃方塊、今天橘框、底下三格忙碌條）；抽屜卡淡色半透明底；空狀態用立體圖示。
  - 共用圖示挑選器 `Views/IconPicker/`：圖示庫（分類＋搜尋）／App／上傳（相簿、相機、檔案；Vision 主體擷取自動去背）／自己畫（點格畫布、7 色、粗細、橡皮擦、復原、自動美化成貼紙）。
  - 已套用：抽屜、筆記標題圖示與封面（純色／大張圖示／照片）、子頁面、機位圖自訂道具、自訂範本（長按換圖示）、設定換 App 圖示配色（`setAlternateIconName`）；筆記卡左下角自動標來源 App，筆記頁可依來源篩選。
  - 沒套用：待辦分組（還沒有這個功能）、小工具另外指定圖示（目前用抽屜圖示）。
  - 沒在實機驗證：自動去背（模擬器不支援）、換 App 圖示、相機權限、舊資料遷移。

- **第 7 階段 專案＋專案日期表（同在 PR #5）**：
  - 模型 `Project`／`Milestone`（`Shared/Models.swift`，`Note.project`；專案與抽屜是兩種分類）；`Shared/ScheduleParser.swift`（規則解析「暫訂12/15拍攝日／12/8 劇本…」、關鍵字→圖示／建議範本對應表、重貼差異 `ScheduleDiff`）；`LazyTodo/ProjectOps.swift`（開始寫、LINE 回報文字、分區、行事曆同步 EventKit）。
  - 介面 `Views/Projects/`：筆記頁新增「專案」分頁（進行中含進度條／倒數，已完成收起）、新增／編輯專案（類型、圖示、日期、期限、提醒、屬於哪門課）、專案頁（倒數卡、進度環、直式時間軸、筆記分區橫滑、底部玻璃條：貼新版／＋／回報）、貼日期表確認清單（暫訂黃色虛線框、可截圖 OCR、提醒開關、「先建好建議的筆記」預設關）。首頁加「進行中的專案」與當天里程碑／期限卡，週條忙碌格也算。編輯器標題下有專案膠囊（最近在寫的排前面）、分享選單可選專案。
  - 提醒（`ReviewScheduler`）：里程碑前一晚 21:00＋當天 9:00，期限前 7／1 天 9:00；通知按鈕可完成／延一天。
  - **轉成專案（雙向連結）**：里程碑長按「轉成專案」、清單任一行（勾選／項目／文字區塊）長按「轉成專案」；專案完成→原本那行自動打勾（`ProjectOps.propagate`），日期雙向同步（專案頁編輯期限→里程碑；重貼日期表改了里程碑→專案期限），點里程碑可跳到專案，專案頁有「屬於《…》的里程碑」可回上層。限制：清單那行只同步完成狀態、不同步日期；編輯器開著時從裡面開的專案完成，要關掉再開才看到打勾。
  - 沒在實機驗證：日期解析的各種寫法、行事曆同步、通知排程、SwiftData 新模型遷移。

- **PDF 匯入（PR #6）**：導演從 Google Drive 傳的劇本／分鏡 PDF。`Shared/PDFStore.swift`（存 App Group `PDFs/`、第一頁縮圖、PDFKit 抽文字層、掃描檔逐頁 Vision OCR 最多 30 頁、`Capture.savePDF`：猜抽屜、文字有日期自動變待辦）。Note 新增 `pdfFileName／pdfPages／pdfOCRPending`，`kindRaw == "pdf"`，文字存在 `note.text`（第一行是標題）所以能搜尋。入口：分享選單（Drive「分享」）、Info.plist 的 PDF 文件類型（「開啟方式」，`RootView.handle` 處理 file URL）、筆記頁「＋ → 匯入 PDF」、專案頁「＋ → 匯入 PDF」。檢視 `Views/PDFViewerScreen.swift`（PDFKit 連續翻頁、分享原檔、換抽屜／專案、重新辨識）。筆記牆卡片顯示縮圖與頁數；專案頁分區（拍片：標題含分鏡→分鏡區、含劇本→劇本區）。@ 引用用既有的筆記引用（PDF 也是筆記）。
  - 分享選單記憶體有限，掃描檔只先標記 `pdfOCRPending`，App 回前景時補做 OCR。
  - 限制／未驗證：刪除筆記時 PDF 檔不會自動清掉（只有 PDF 內頁選單刪除會清）；Drive 分享出來的實際型別（檔案或 URL）未實機驗證；@ 引用 PDF 目前只顯示標題，不顯示縮圖；文字上限 2 萬字。

- **待辦獨立頁＋整月行事曆（2026-12-09 規劃定案；PR①＝資料＋待辦頁＋詳情＋四分頁已實作，PR②＝整月行事曆）**：規格見 `正式版計畫.md` 最後一節「待辦獨立頁＋整月行事曆」，草稿 https://claude.ai/artifact/5nGW5a13yw8DqkLsmZmjAq 。底部改四分頁（今日／待辦／行事曆／筆記），設定移到今日頁右上角。先做「第一批」；iPhone 行事曆不做。
  - PR① 實作重點：`Shared/TodoModels.swift`（TodoList、RepeatRule、子項目）、`Shared/TodoInput.swift`（每週一／#清單／!）、`LazyTodo/TodoOps.swift`（完成會產生下一次重複、延一天）、`Views/Todos/`。分頁編號改用 `AppRouter.today/todos/calendar/notes`（0/1/2/3）；設定改成今日頁右上角齒輪（sheet）。限制：沒在實機驗證；重複待辦取消完成不會刪掉已產生的下一次；清單只能新增、刪除（長按膠囊），改名顏色的 `TodoListEditSheet(list:)` 已寫好但還沒接入口。建議拆兩個 PR：①資料（TodoItem 新欄位、TodoList、重複、解析）＋待辦頁＋詳情＋四分頁；②行事曆頁。

- **2026-12-10 實機回報後全面修正（PR #13，分支 claude/project-thread-7emne3）**：檢查報告 https://claude.ai/artifact/4cxFKVfkVgx9FRX6g1RLdp
  - 資料：編輯器停 0.5 秒存檔＋`DraftBackup`（Application Support/Drafts，當機後救回）；關閉不再刪空筆記；刪除改成先關畫面再刪；畫面用 `isGone` 檢查已刪資料。
  - 效能：不再每字存檔、BlockRow 移除 @Query、引用索引只算一次、PDF 縮圖快取。
  - 編輯器：區塊用 id 綁定；行首刪除鍵併上一行（文字前藏 U+200B 偵測，提示字自己畫）；貼多行拆成多個區塊；復原／重做；把手點一下出改格式選單；換範本（內容保留）；沒設封面不畫色塊；「機位圖」範本。
  - 筆記頁：點卡直接進編輯器（網址／PDF 仍用半張卡）；長按選單（置頂、移抽屜／專案、分享 PDF、收起、刪除）；選取多則；＋ 選單可直接新增機位圖／分鏡。Note 新增 `pinned`。
  - 待辦：輸入框可貼多行一次建多件；長按選單；選取多件（完成／移到今天／移清單／刪除）。
  - 專案：里程碑可新增／點一下編輯／刪除（`MilestoneEditSheet`，依日期排序，不做拖曳）；有 PDF 的分區隱藏空白卡；拍片專案的筆記放「拍片」抽屜；底部留白。
  - 分享：`NoteExport` 輸出 PDF（含圖片、機位圖、分鏡）。PDF 檢視器填滿寬度。
  - 未做：筆記頁整體排版重新設計（要先出草稿）、最近刪除。
- **2026-12-10 全面逐行檢查（PR #14）**：
  - 有文字輸入的區塊不再掛長按選單（長按留給系統選字／貼上）；「轉成專案」改在把手選單。分鏡說明同理，長按選單只掛在草圖上。
  - 刪除一律等選單／畫面收起來再刪（`TodoOps.delete(_:after:)`、筆記 0.4 秒、里程碑、清單）；`NoteCard`／`TodoRow`／`TodoCard`／`ProjectCard` 讀前先看 `isGone`；`Project.liveMilestones` 排除剛刪的。機位圖、分鏡改用 id 綁定（不用 `ForEach($array)`）。
  - 提醒：同 id 一律重新 add（改日期後提醒時間才會跟著改）。點通知本身會打開那件待辦／筆記／專案（`NotificationHandler.openItem`）。
  - 編輯器：標題不能換行（第二行會掉）；切到背景立刻存；剛打開按復原不會清空。
  - 截圖收進來：單獨一行的「今天／昨天」與已過去的日期不建待辦（LINE 聊天截圖）。
  - 日期表重貼：先完全同名、再名稱互相包含、最後同一種且兩邊只剩一個才配對；配對後名稱也更新。刪里程碑／專案會刪行事曆事件。
  - Info.plist 補 `NSPhotoLibraryAddUsageDescription`（分享圖片選「儲存影像」原本會閃退）。
  - 實機未驗證：分享選單裡照片文字辨識的記憶體、備份大量照片時的記憶體、行首刪除偵測和注音輸入法的互動。

- **下一步（2026-12-10 使用者定案）：排版重設計，照草稿做**。草稿 https://claude.ai/artifact/X2DCJ19Y5ZgBP32EMSKCvH ，原始檔在 `design/layout-v2/`（Main＝A 筆記頁、Project＝B 專案頁），使用者說「草稿 OK」。
  - A 筆記頁：拿掉「卡片／清單／抽屜／專案」四段切換，右上角只留一顆「卡片／清單」切換；搜尋框固定在標題下；專案變成上方一排橫滑卡片（倒數、下一步），點了進專案頁；抽屜篩選膠囊（全部／拍片 12／技巧 8…／更多）；置頂筆記排最前；PDF 卡只放第一頁縮圖＋頁數，不攤整段文字；右下角玻璃＋：新增筆記／機位圖／分鏡／匯入 PDF。抽屜管理仍從原本入口進。
  - B 專案頁：倒數＋進度縮成一張卡（2/5、交片還有 5 天、日期）；日期表每行右邊顯示日期，點一下就能改，標題旁＋新增；筆記分區只顯示有內容的，空的劇本／分鏡變成一行虛線「待補」；底部只留一顆＋，「回報 LINE」移到右上角（和 ⋯ 並排）。
  - 不要加新功能；改完 push PR，CI 過就合併發佈（使用者已同意）。
- **排版做完後**：加雲端自動測試（macOS runner 的 iPhone 模擬器跑 XCUITest：新增筆記、打字、完成／返回後內容還在、刪除不閃退、長按選單、日期表；加 DateParser／ScheduleDiff／TodoInput 單元測試），測試沒過不發佈。使用者同意排在排版之後。

## 課堂筆記 × AI 整理（2026-12-10 實作，工作串「實作課堂筆記錄音與 AI 整理」，三段合成一個 PR 省 CI）
- 規格：`正式版計畫.md`「課堂筆記 × AI 整理」；草稿 https://claude.ai/artifact/M2bsDNVKpbphQQ3vbLwkKh （`design/class-ai/`）。
- 程式在 `LazyTodo/Class/`、`ClassShared/`（App＋小工具都編譯）、`Shared/ClassModels.swift`。
  - `ClassRecorder`：AVAudioRecorder，`.playAndRecord`＋`.mixWithOthers`（別的 App 放聲音不會停，但會被錄進去），Info.plist `UIBackgroundModes=audio`。每 5 分鐘切一段 `Audio/<上課id>/seg-NNN.m4a`；來電中斷→收好這段，結束後自動接著錄；上課狀態存 UserDefaults `lazytodo.class.session`，App 被殺重開會重算已錄秒數（最後一段可能沒寫完就跳過），今日頁顯示「上課錄音暫停中」可繼續或下課。下課：`AudioStore.merge`（先 passthrough，不行再 AppleM4A）接成 `Audio/<上課id>.m4a`，接不起來就保留分段（一段一個音訊區塊）。
  - 時間點 `ClassMark`（photo／star／text，秒數＝錄音時間）。即時動態 `ClassActivityAttributes`（`NSSupportsLiveActivities`）：計時、★ 重點（`ClassStarIntent`，LiveActivityIntent → 寫 App Group `lazytodo.class.pendingStars`，錄音每半秒收）、拍簡報（`lazytodo://class/camera`）。
  - 入口：今日頁右上角學士帽、課程專案頁「上課（錄音）」、`lazytodo://class`、控制中心按鈕 `ClassControl`（iOS 18）、捷徑「上課」`StartClassIntent`／「標重點」（可綁動作按鈕）。
  - 課程（`Project` kind course）新欄位：`classSlots`（「1 09:10-12:00;3 13:10-15:00」）、`geminiURL`、`termStart`（第 1 週）。在「編輯專案」設定；按上課時依時段自動選課（提早 20 分、延後 10 分都算）。
  - L2 `ClassNoteBuilder`：筆記「<課名> 12/9 第 N 週」（沒設第 1 週就「第 N 堂」），掛課程專案；`.audio` 區塊（`url`＝檔名、`audioMarks`、`duration`、`week`）＋「時間軸」（`[mm:ss] 簡報 n`＋圖片區塊（`body`＝OCR，可搜尋）、★ 重點、打的字）。`convertedToTodo=true`：標題的上課日不會被當成期限。
  - `AudioBlockView`：播放、進度條白線簡報／黃線重點、點了跳、±15 秒、倍速、「交給 AI 整理」、⋯（本機轉文字、分享錄音檔、刪除錄音只留筆記）。`ClassAudioPlayer` 全 App 一個；任何文字行有 `[12:34]` 會出 ▶ 膠囊，點了播；編輯器底部玻璃迷你播放器。
  - L3 `Handoff.classPayload`：檔名「導演分析課 W13 12-09.m4a」「… 簡報1.jpg」；文字＝我記的時間點＋簡報 OCR＋逐字稿。`HandoffSheet` 課堂區段：錄音／照片各自勾、①複製提示詞＋分享檔案、②打開課程 Gemini 筆記本、只複製文字。內建提示詞「整理成課堂筆記」改成帶 `[分:秒]` 和「## 作業與考試 / - 項目｜M/D｜補充」（使用者沒改過的舊版會自動換，`lazytodo.prompts.classV2`）。課堂的交給紀錄 24 小時內回來都會問要不要貼回（一般 30 分鐘）。
  - L4 `ClassReply.dues`：只抓「作業與考試」那段（也吃表格）→ 待辦（清單「學校」，沒有就建）；考試另外加「複習：…」（考前 3 天）、提醒前 7／1 天、課程日期表里程碑。貼回預設放最上面（錄音下面、原時間軸上面），`PasteBackTarget.insertAtTop`。筆記 ⋯ 也有「貼上 AI 整理」。
  - 選配 `ClassTranscriber`：iOS 26 SpeechAnalyzer（檔案分塊餵）／舊系統 SFSpeech 本機辨識（不支援就不做，不上傳）→ 收合段落「逐字稿（本機轉文字）」。設定 → AI 顯示繁中支援；設定 → 內容顯示「上課錄音用量」。永久刪除筆記時會清掉錄音檔。
- 測試：`LazyTodoTests/ClassNotesTests.swift`（時間標籤、時段、週次、檔名、下課區塊、作業與考試解析、貼回位置、提示詞）；介面 `ClassUITests`（今日頁上課 → 選課畫面）。模擬器不真的錄音。
- **實機要驗證**：背景錄 1.5 小時＋滑 IG／看影片不中斷、來電後恢復、耗電；即時動態與 ★ 按鈕在 Feather 重簽後能不能用；Gemini 在不在分享選單、多檔一次分享、筆記本連結能否直接開 Gemini App；SpeechAnalyzer 繁中；合併 1.5 小時錄音的時間。
- 沒做：自備 Gemini API 金鑰直接整理（規格說第一批不做）；沒走「交給 AI」也自動偵測剪貼簿是課堂整理（要用筆記 ⋯「貼上 AI 整理」）；雲端同步本來就不上傳錄音。

## 雲端自動測試（2026-12-10，分支 claude/project-thread-4z45ai）
- `build.yml` 在打包前先跑 `xcodebuild test`（macOS runner 的 iPhone 模擬器，自動挑第一支可用的 iPhone）；測試沒過就停，不打包、不發佈到 Feather。測試結果（.xcresult）固定上傳成 artifact `test-results`。
- 單元測試 `LazyTodoTests/`：DateParser、TodoInput／RepeatRule、ScheduleParser／ScheduleDiff（固定「現在」＝2026-12-09，不隨日期變動）。
- 介面測試 `LazyTodoUITests/`：四個分頁切換、今日丟一則筆記→筆記頁出現→重開還在、開筆記打字→按完成→再開還在、改標題、長按選單＋刪除、卡片／清單切換、＋選單開機位圖、新增待辦→完成→重開還在、有日期短句變待辦。
- 為了讓測試找得到元件，加了幾個 `accessibilityIdentifier`（today.input／today.send／todos.input／todos.send／todo.toggle／notes.add／editor.title／block.field），沒有改任何功能。
- 沒做／要靠實機：分享選單、OCR 記憶體、注音輸入法、通知、小工具、日期表貼上畫面的點擊（日期表邏輯有單元測試）。
- 測試是在沒有 Mac 的情況下寫的，第一次跑可能要依 CI 失敗訊息調整找元件的方式。

## 下一階段（建議順序）
1. （已完成，見上）分享選單、照片、OCR。
2. （已完成，見上）小工具、回顧機制、機位圖。
3. 等使用者實機回報後修問題。目前計畫內的功能都做完了。
4. 筆記編輯器階段（規格已定案，含「引用其他筆記」：插入面板或打 @ 搜尋筆記（含機位圖、分鏡），三種放法＝只放連結／同步顯示（預設）／複製一份，原筆記列出「被哪些筆記引用」；見分支 claude/project-thread-qmnmji 的 `正式版計畫.md` 最後兩節）：區塊式編輯（12 種區塊、可拖曳、子頁面只開一層）、鍵盤上方玻璃膠囊工具列＋「＋」／「/」插入面板、打字捷徑、圓形勾選與進度、封面圖示、範本選擇（依抽屜推薦）、劇本模式。建議拆成兩個 PR：編輯器核心、範本＋劇本模式。使用者尚未決定階段順序。
- 設計依據：`正式版計畫.md`、草稿 https://claude.ai/artifact/4XYUyt72GBXNgWBXLLbhje

## 購物清單・器材單・記帳（PR #20 實作完成，2026-12-10）
- 資料：`Shared/Money.swift`（`Expense`、`GearItem`、`GearKit`、`GearInfo`、`ExpenseCategory`、`ListTotals`、`SpendStats`、`MoneySettings` 每月預算存 App Group `lazytodo.monthlyBudget`）、`Shared/MoneyParser.swift`、`Shared/SplitCalculator.swift`；`Block` 加 `price/qty/expenseID/categoryKey/gear`、新區塊 `.gear`；`Project` 加 `budget/members`；備份含支出／器材庫／套組（舊備份照讀）。
- 連動：`LazyTodo/MoneyOps.swift`（清單勾掉建支出、刪支出時拿掉清單連結）、`LazyTodo/GearOps.swift`（租金→器材租借支出、押金→押金支出、歸還日→待辦、歸還→待辦完成＋押金已退、要買→「要買的器材」清單）。都在 `NoteEditorView` 的 `onChange(of: blocks)` 觸發。
- 畫面：`Views/Money/`（花費頁 `SpendView`、記一筆 `ExpenseEditSheet`、清單合計卡與價錢 `ShoppingBits`、器材單／器材庫／套組 `GearViews`、專案預算＋分帳 `ProjectBudgetView`）。今日頁：輸入框偵測支出膠囊、本月花費小卡。設定頁：花費與預算、器材庫。
- 購物清單模式＝「要買」抽屜或任何勾選行有價錢；已買的預設收起（合計卡「顯示已買」）。
- 測試：`MoneyParserTests`、`SplitCalculatorTests`、`GearInfoTests`；介面測試：今日記「午餐 120」、清單「450 x2」勾掉→花費頁、器材庫新增。
- 沒在實機驗證：商品網址抓價錢（蝦皮可能擋爬蟲）、收據 OCR 準確度、器材歸還待辦提醒。
- 之後可做：分類自訂、外幣、器材單依分組分區顯示、專案成員在「編輯專案」也能改。

## （規劃紀錄）購物清單・器材單・記帳（2026-12-10 使用者定案「四個全做」）
- 規格在 `正式版計畫.md` 最後一節「購物清單・器材單・記帳」，草稿 https://claude.ai/artifact/33J5ErBw5LpYQb7hEVVYxp （M1–M4）。
- 重點：錢只記在 `Expense` 一個地方，清單／器材單／專案都連到它（使用者特別要求互通）。
- 依序 4 個 PR：①資料層＋MoneyParser＋分帳演算法（單元測試）②M1＋M3 ③M2 器材單＋器材庫＋借租連動 ④M4 專案預算＋分帳＋LINE 結算。CI（含自動測試）過就合併發佈（使用者先前已同意）。
- 建議模型：Opus（新資料模型＋多處連動）。

## 建議模型
- 一般功能開發 Sonnet；CI 卡關或架構問題用 Opus。

## Muse 橋接（2026-12-10，PR #22 Worker＋PR② App）
- Muse＝Meta 的 Muse AI。使用者沒有書面規格，要「Muse 能用 App 的所有東西」（學校、拍片攝影、生活）。設計：
  - **Worker** `muse-bridge/`（名稱 `lazytodo-muse`，Workers Builds 連 repo，Root directory `muse-bridge`，D1 `lazytodo`，表 `muse_*` 第一次請求自動建）。部署與接法見 `muse-bridge/README.md`。
  - **Muse → Worker**：MCP（streamable HTTP，無狀態 JSON-RPC）`/mcp`，Bearer Muse token；Muse 不能填標頭時用 `/mcp/<token>`。工具：`lazytodo_add`（todo／note／checklist／project／expense／template／gear／todolist／drawer）、`lazytodo_change`（12 種修改動作，用快照裡的 id）、`lazytodo_read_snapshot`、`lazytodo_inbox_status`。
  - **所有寫入都進 D1 收件匣**，App 回前景時 `GET /api/inbox` → 套用 → `POST /api/ack`，再 `PUT /api/snapshot` 上傳快照（未完成待辦、7 天內完成、最近 120 則筆記摘要、專案＋里程碑、本月花費、器材庫、各種名稱，全部帶 id）。
  - token：`/setup` 產生一次（`lta_` App、`ltm_` Muse），D1 只存 SHA-256。App token 存 iPhone Keychain。repo、GitHub Secrets 都沒有 token。
- **App**（`LazyTodo/Muse/`）：`MuseInbox.swift`（收件匣模型、`MuseDate` 台灣牆上時間、`MarkdownBlocks` 簡單 Markdown→區塊）、`MuseApply.swift`（新增與修改動作）、`MuseSnapshot.swift`、`MuseSync.swift`（Keychain、HTTP、同步流程；ack 失敗時用 `lazytodo.muse.appliedPendingAck` 防重複）、`MuseSettingsView.swift`（設定 → 連接 → Muse AI 連接）。`RootView` 回前景時同步（30 秒內不重複）。
- 名稱比對：完全相同 → 互相包含；待辦清單找不到就新建，抽屜／專案找不到就不放（筆記會自動猜抽屜）。找不到 id 的修改動作直接略過並 ack。
- 測試：`muse-bridge/test`（Node 內建 SQLite 模擬 D1，CI `muse-bridge.yml`）；`LazyTodoTests/MuseBridgeTests.swift`；介面測試 `testMuseSettingsOpens`。
- 沒驗證／限制：Muse 自訂連接器實際接法（資料來源說 Muse 只在美國、加拿大提供；驗證方式有說 OAuth 有說 Bearer，我們沒做 OAuth）；Muse 不能上傳照片／PDF；刪里程碑不會刪 iPhone 行事曆事件；收起來的筆記不在快照裡（Muse 看不到就不能拿出來）。
- **AI 功能 A 線（工作串「規劃 App 的 AI 功能」交辦，草稿 https://claude.ai/artifact/TDxcNZpe5MbiRV1gPVHRDb ）**：
  - A1 今日頁最上面 `MuseRecentCard`：「Muse 剛幫你加了 N 件」，每行標種類、可逐件復原，右上收起，24 小時後消失。紀錄在 `MuseActivity`（UserDefaults `lazytodo.muse.activity`）；復原資訊 `MuseUndo`（新增→刪掉；修改→還原舊值；刪待辦→重建；刪筆記→從最近刪除救回；刪里程碑→重建）。限制：完成重複待辦後復原，已產生的下一次不會刪。
  - A2 快照加 `today`、`monthRemaining`、專案 `budget`／`spent`／`course`、`upcoming`（未來 30 天待辦、里程碑、期限、開始日）、`courses`、`gearKits`，完成的待辦保留 31 天。
  - A3 讀信更新：不用程式，README 有用法。
  - A4 `kind=project` 可帶 `template`（建一則範本筆記）、`gearKit`（從套組產生器材單筆記）、`budget`。
  - A5 note／checklist／todo 的 `projectName` 等同 `project`。
  - A6 Worker 工具 `lazytodo_summary(period: week|month)`（`summarize()` 純函式，從快照算）。
- 之後可做：OAuth（如果 Muse 只收 OAuth）、推播（現在要打開 App 才生效）。

- **2026-12-10 安全修正＋Claude 專用 token（分支 claude/muse-claude-safety，Worker 1.1.0）**：工作串「規劃讓 Claude 接上 IMBROKESF 記帳 App」交辦；使用者目標是 Muse＋Claude 一起當個人助理，先修懶人待辦的四個問題再接其他 App。
  - 重送防重複：`muse_inbox.fingerprint`（kind＋排序後 JSON 的 SHA-256），10 分鐘內或還沒 ack 的同內容略過。
  - 刪除要確認：Worker 標 `confirm`（delete／batch／rewrite）；App `MuseConfirm` 不管 Worker 版本，三種刪除一律放 `lazytodo.muse.awaitingConfirm`，今日頁 `MuseConfirmCard`（在 `MuseRecentCard` 上面）每行「執行／不要」＋全部執行／全部不要。中斷連接會清掉待確認。
  - note_edit 整篇換內容：快照筆記多 `truncated`／`rich`；Worker 拒絕（舊 App 沒欄位時摘錄滿 1000 字當作截斷）；App `MuseApply` 也檢查 `Note.museRich`／`museTruncated`，不換內容只改其他欄位。短的純文字筆記可以換，但要確認（rewrite）。
  - 快照過期衝突：`lazytodo_change` 的 id 必須在快照裡；Worker 附 `expect`（格式同快照），App 套用前比對，不一樣＝`conflict` 進待確認。同一批前面已改過的對象不算衝突。
  - Claude token：`POST/DELETE /api/claude-token`（App token 驗證），`ltc_`，D1 `muse_config.claude_token_hash`；MCP 接受 Muse 或 Claude token，收件匣 `source` 記 `claude`／`muse`。App 設定頁「Claude」區段產生／複製／換新／停用。
  - 測試：Worker 15 個（新增 6 個）；Swift `MuseBridgeTests` 新增 5 個（CI 驗證，本機沒編譯）。
  - 沒驗證：Claude 自訂連接器實際接法（網址內含 token、驗證留空）；卡片在實機的樣子。
  - 下一步（使用者還沒決定）：ImbrokeAF（記帳，repo `pocket-guardian`）另開端點、不共用 INGEST_TOKEN，唯讀或讓 AI 新增要再問；懶人待辦用 App Group 彙整班表／起床／練壯；公開 repo 的個人資料要清掉。

- **2026-12-10 AI 功能規劃定案（全部要做）**：規格在 `正式版計畫.md` 最後一節「AI 功能」，草稿 https://claude.ai/artifact/TDxcNZpe5MbiRV1gPVHRDb （原始檔 `design/ai-features/`）。
  - A 線（Muse）交給 Muse 橋接工作串（PR #22 那條），這裡不重做。
  - B（iOS 26 Foundation Models 本機模型，不可用時退回規則）＋C（交給 Gemini 等再貼回，和課堂筆記 L3／L4 共用 `MarkdownImporter`／提示詞庫）分 4 個 PR，見規格最後「建議拆 PR」。
  - 不要動設定頁的「連接」區段（Muse，`settings.muse`）與同步程式（RootView 回前景）；AI 開關放設定頁獨立「AI」區段。今日頁最上面留給 Muse 收件卡（A1，橋接 PR③），B6 回顧卡放在它下面。
  - 使用者 iPhone 16 Plus，支援本機模型（要開 Apple Intelligence）。

## 起床 App 解鎖訊號（2026-12-11，分支 claude/wake-unlock-signal，PR #29，使用者 12-11 同意合併）
- 目的：起床 App 解除鬧鐘 → POST 解鎖事件 → Muse 輪詢腳本每分鐘 GET `/wake/today`，`eventId` 沒推過才推今日摘要。不另開 Worker。規格來源：Muse 寫的交接規格（使用者 12/11 轉來），Muse 端摘要內容不歸這裡做。
- 程式在 `muse-bridge/src/wake.js`；`core.js` 只加四行掛鉤（import、`/wake/*` 路由、`TOOLS.push(...WAKE_TOOLS)`、`callTool` 找不到工具前先問 wake），避開 #26／#28 改到的區塊（實測和 #28 合併無衝突）。
- 權杖：`/wake/setup` 用 App token 換兩把——寫入 `ltw_`（`wake_write_token_hash`，起床 App，只能 POST `/wake/unlock`）、讀取 `ltr_`（`wake_read_token_hash`，Muse，只能 GET `/wake/today`）；Claude 的 `claude_token_hash`（#28）也能讀。MCP 唯讀工具 `lazytodo_wake_status`。
- 事件：`{ eventId(UUID), unlockedAt(ISO 8601 含時區), date, test }`；同一天第一筆的 eventId 永遠不變（冪等），重送同 eventId 不重複算；測試事件存 `day='test'`，`?test=1` 讀。
- 資料：`muse_wake` 每天一列，只存時間戳和事件 ID，留 14 天；一天以 Asia/Taipei 04:00 換日。
- 測試：`test/wake.test.js` 7 個。給 Muse 的說明在 `muse-bridge/README.md`「貼給 Muse 的說明」——**格式或端點改了要同步更新它**。
- 起床 App 端：`mrhaibaoseal-lang/wake-up` PR #5 的 `App/UnlockSignal.swift`。
- 下一步：使用者合併（Worker 自動部署）→ `/wake/setup` → 起床 App 貼寫入權杖、送測試事件 → 說明貼給 Muse、讀取權杖走安全輸入 → 隔天早上實測。

## AI 功能實作（2026-12-10，工作串「實作 App 的 AI 功能」，分支 claude/project-thread-9tby0c，PR #24：四段 commit 合成一個 PR，省 CI 等待）
- 程式在 `LazyTodo/AI/`。`LocalAI.swift`：`AIFeature` 開關（UserDefaults `lazytodo.ai.<功能>`，預設開）、`LocalAI.status`（不可用原因）、`LocalAI.engine(for:)`（關掉或不可用回 nil → 呼叫端退回規則）、`AIEngine` protocol（每個 PR 加方法）、`AppleAIEngine`（`@Generable` 結構化輸出）、`FakeAIEngine`（測試；介面測試用 launch 環境變數 `LAZYTODO_FAKE_AI=1` 開）、`LocalAI.chunks` 長文切段。
- FoundationModels 用 `-weak_framework` 弱連結（project.yml），部署目標仍 iOS 17。
- 第①段：B 共用＋設定頁「AI」區段（`AISettingsSection`，插在「內容」下面，不碰 Muse 連接區段）；B1 `SmartSplit`＋`SmartSplitSheet`（今日輸入框、待辦輸入框單行；日期／重複／#清單／! 一律由規則從模型抄回的 phrase 解析，模型不換算日期）；B5 `VoiceInput`（iOS 26 SpeechAnalyzer，不支援就退回 SFSpeechRecognizer zh-TW；按住說話放開結束，文字放進輸入框讓使用者改完再送，不自動送出）。分享選單文字維持規則（擴充功能記憶體有限）。
- 第②段：B4 `ReceiptReader`＋`ReceiptSheet`（今日輸入框左邊照片鈕改成選單「截圖存成筆記／收據記一筆」；清單編輯器的掃收據也走這裡；分享選單傳圖片可打開「這是收據」→ 照片存 App Group、檔名放 `PendingReceipts`，App 回前景時讀）。模型給的金額在 OCR 文字裡找不到就改用規則金額（防亂編）。和「要買」清單未勾的行相似 → 預設「順便打勾」，打勾的行 expenseID 連到這筆收據（不重記）。B3 `DrawerAI`：關鍵字沒把握（沒命中或同分）才問模型；今日頁存完補猜、回前景對最近一天沒分類的筆記補猜（問過的記在 `lazytodo.ai.drawerTried`）；只改「未分類」的，不蓋掉分享選單裡使用者選的抽屜。
- 第③段：B2 `NoteTidy`＋`NoteTidySheet`（編輯器右上 ✨、PDF 內頁 ⋯ →「AI 整理」；結果是新區塊種類 `.aiSummary`，插在筆記最上面，`AISummaryBlockView` 可收起，抓到的待辦放 children（用 `.bullet` 不用 `.todo`，免得被購物清單邏輯當清單行；`checked`＝已加入、`url`＝日期原文給 DateParser）；PDF 的整理結果另存一則新筆記；模型不可用時只剩「抓出有日期的句子」）。B7 `SearchAllView`「可能也是・AI 找到」（停打 0.7 秒才問）。B6 `WeeklyReview`＋`WeeklyReviewCard`（今日頁輸入框／提示下面、週條上面；週日出現、週一只有週日沒看過才出現；✕ 收起本週不再出現；模型只寫一句話，給它的只有數字）。
- 第④段：C1 `Handoff`＋`HandoffSheet`（筆記 ⋯、PDF ⋯、專案 ⋯「交給 AI」；選提示詞 → 自動複製「提示詞＋內容」→ Gemini／ChatGPT 用網址開、Muse／其他走系統分享選單附原檔，檔名「<標題> <M-d>」；記下 `lazytodo.ai.handoff`）。C2 `PasteBackSheet`＋`MarkdownImporter`＋`ReplyPlan`：30 分鐘內剪貼簿換了（不先讀內容，避免一直跳「允許貼上」）→ 編輯器回前景／打開時直接問；今日頁出「AI 的回覆回來了？」橫幅；專案頁回前景也問。分類：有日期→待辦、`- [ ]`→勾選、表格、鏡頭表→另存「<標題> 分鏡表」筆記、「## 器材」底下→`.gear`（器材庫有的連過去，沒有＝要買，已在單子上的跳過）、其餘→筆記最下面（前面加「AI 回覆・M/d」小標）。課堂筆記 L4 請直接用 `MarkdownImporter.parse`／`ReplyPlan.make`。C3 `PromptTemplate`（SwiftData，已加進 schema 與備份）＋`PromptLibraryView`（設定 → AI → 提示詞庫），內建 5 個只在第一次放進去（`lazytodo.prompts.seeded`），代入 `PromptFill`。C4 器材單上方「問 AI 要帶什麼」：預選「列器材清單」、補地點／人數，貼回時清單行都當器材。

## Muse 改進清單三批（2026-12-10，工作串「實作 Muse 提的三批改進」，分支 claude/project-thread-w7igjh）
- 來源：Muse 讀 repo 後列的 14 條，審閱結論見工作串「評估 Muse 提的改進清單」。第 7（快照新鮮度）只做「App 切到背景也上傳快照」；第 10（Codemagic）不做（repo 公開，GitHub Mac 機器免費）。
- **第 1 批 CI**：見上方「現況總覽」。
- **第 2 批 橋接 1.1**（Worker `VERSION 1.1.0`，D1 自動補欄位 `fingerprint`／`result`）：
  - 同樣內容（kind＋title＋欄位）10 分鐘內重送不重複建立，回覆標「已經送過」。
  - `lazytodo_change` 送出時用最新快照檢查 id（依動作種類：待辦／筆記含收起的／專案／里程碑／花費／器材），沒有就馬上拒絕；沒有快照就不檢查。
  - App ack 時帶每筆結果 `results: {id: {status, detail}}`（`MuseApply.applyReporting`：ok／notFound／duplicate／invalid／unsupported＋放到哪個清單／抽屜／專案、指定的專案沒對上），Muse 用 `lazytodo_inbox_status` 的 `recent` 看。
  - 新工具 `lazytodo_cancel`（只能取消還沒被 App 收走的）；add／change 回覆都帶收件匣 id。
  - note／checklist 可帶 `makeTodo: false`（有日期但不另建待辦）。
  - 快照新增：課程 `classSlots`／`geminiURL`／`termStart`、`archivedNotes`（最多 100 則標題）、花費與器材 `id`、`draftDrawer`。
  - 新動作：`expense_edit`／`expense_delete`／`gear_edit`；`project_edit` 可改課程設定。都能在今日頁 Muse 卡片復原（`ExpenseState`／`GearState`）。
- **第 3 批 App**：
  - 抽屜加 `role`（film／draft／shopping，`DrawerRole`、`drawers.with(.film)`、`drawer.hasRole(.draft)`）；舊資料在開 App 時依預設名稱補標（`DrawerDefaults.migrateRoles`）。拍片前一天器材提醒、草稿 3 天提醒、拍片專案筆記歸類、要買清單、週回顧都改認用途，改名照樣有效。沒有做「在抽屜設定裡手動指定用途」的介面。
  - `DateParser`：完整年份（2027/1/16、2027年1月16日）、「8點30分」「3點15」、凌晨／清晨／傍晚／半夜、中文數字（三點、十二月二十五日、三天後；「週三點名」「這一點」「第一點」不換）、有日期時接受單獨「9點」。
  - 重複待辦：`TodoItem.spawnedNextID`；取消完成時，產生的下一次沒被動過（沒完成、標題備註沒改、子項目沒勾）就收回；Muse 復原「完成」也會收回。
- 測試：`muse-bridge/test`（17 項）、`MuseBridgeTests`（名稱比對、回報、makeTodo、花費器材課程修改與復原、快照欄位）、`DateParserTests`（新 5 組）、`RoleAndRepeatTests`（抽屜改名、遷移、重複待辦收回）。
- 部署：Worker 由 Workers Builds 接 main 自動部署，不用手動；舊 App 版本照樣能用（results 欄位是選填）。

## 小工具「本週＋本月」（2026-12-11）
- 草稿 https://claude.ai/artifact/JtmX2wdHvrpBXAv1enqh9Q （使用者要本週在上、本月在下；週一開頭；可直接打勾；小點只算待辦和專案）。
- `Shared/DayAgenda.swift`：某天有哪些事（規則同行事曆頁：待辦要有日期且 showInCalendar；未完成專案的里程碑與期限；不含筆記）、週一開頭的本週／月曆格。`WidgetToggles`：小工具打勾先寫資料庫、記在 App Group `lazytodo.widgetToggles`，並取消那件待辦的待發提醒。
- `TodoOps.applyWidgetToggles`：App 啟動／回前景時補做重複待辦的下一次，接著原本的提醒重排。
- `LazyTodoWidget/AgendaWidget.swift`：大（本週 7 行每天 2 件＋N、本月點點月曆）、中（本週七欄每天 3 件）、小（本月月曆）。待辦是 `Button(intent: ToggleTodoIntent)`，里程碑菱形、期限旗子只顯示。時間線：現在＋午夜各一筆，30 分鐘後再讀。
- 深連結 `lazytodo://calendar/YYYY-MM-DD` → `AppRouter.calendarDay` → 行事曆跳到那天（清單模式會切回月）。
- 舊的「今日待辦／最新筆記／快速輸入」保留。
- 實機未驗證：小工具上打勾後 App 畫面是否立刻更新（跨程序的 SwiftData 快取）、大型在小螢幕 iPhone 是否擠。


- **第二版（2026-12-11，使用者嫌第一版不好看，要現代簡潔、整頁主畫面）**：`LazyTodoWidget/PageWidgets.swift`，跟系統淺色／深色。
  - 大型「週」（`WeekFocusWidget`）：大字日期＋「還有 N 件」、所選那天最多 3 張圓角卡（色條、清單／專案名、+N，待辦點了完成，已完成不顯示）、下方今天起 7 天日期列（選中反白，最多 3 點）。點日期＝`SelectWeekDayIntent` 存 App Group `lazytodo.widgetWeekDay/At`，30 分鐘或午夜後回到今天。
  - 中型「月」（`MonthDeadlineWidget`）：左月曆（週一開頭、今天實心圓、最多 2 點，點日期開行事曆），右「接下來」3 件（今天起 60 天內沒完成的待辦／里程碑／期限，「明天」「12/18 · 7 天後」）。
  - 第一版「本週＋本月」和舊小工具都保留。

- **第三版（2026-12-11，使用者嫌第二版大日期佔空間、一張卡只放 2 件、沒寫時間／截止，下面一週只有小點）**：只改小工具顯示，資料格式、同步沒動。`LazyTodoWidget/PageWidgets.swift`。
  - 大型「週」改成**固定深色**（不跟系統），由上到下：①「週五 12/11」＋右邊橘色「今天 N 件」（拿掉大日期數字）；②今天要做：一行一件（圈圈＋標題＋灰色小字清單／專案名），右邊寫時間（14:30）或「今天截止」（紅），最多 5 件（別忘了有 3 行時 4 件），多的寫「還有 N 件」；圈圈＝完成，點標題開行事曆那天，里程碑菱形、期限旗子只顯示；③「別忘了」橘底區塊最多 3 行：明天截止的事（待辦／里程碑／專案期限）＋今天或明天拍的拍片筆記還沒裝箱的器材（沒有器材單就看舊的勾選清單，規則同拍前一天 18:00 提醒），兩種都有時器材至少留 1 行；④一週（今天起 7 天）：星期、日期、件數；有專案期限那天件數標紅、有里程碑標專案色，今天標橘；點日期開行事曆那天。
  - **拿掉了「點日期切換卡片看別天」**（`SelectWeekDayIntent`／`WeekSelection` 已刪）；那天的事改成點日期去 App 看。要加回來要重新設計頂部「今天 N 件」的意義。
  - 中型「月」：「接下來」第二行改用同樣的標示——「明天截止」「明天 08:00」「12/18 截止 · 7 天後」「明天 · 里程碑」，今天截止標紅。月曆本身沒動，仍跟系統淺色／深色。
  - 共用邏輯在 `Shared/DayAgenda.swift`：`dueLabel`、`gearReminders`、`reminders`（有單元測試 `AgendaTests`）。
  - 實機要看：大型在小螢幕 iPhone 是否擠（高度預算約 320pt）、今天 5 件＋別忘了 3 行同時出現時；橘底上黑字是否清楚；器材行是否讀得到筆記（要有拍片抽屜、拍攝日期在今天或明天、器材單還有「要帶」狀態的行）。

- **第四版（2026-12-11，使用者嫌第三版跟草稿差很多：中間被 Spacer 撐出兩大塊空白、別忘了亮橘底黑字、一週膠囊＋今天灰框）**：**以草稿為準**，草稿 `docs/design/widget-large-draft.html`、截圖 `docs/design/widget-large-draft.png`（3 倍），之後改大型「週」一律拿它對照，不要自己發揮。
  - 由上往下緊排、不用 Spacer；多的空間留在最下面。今天清單用 `ViewThatFits` 試 5→1 件，放得下幾件放幾件（大 iPhone 約 4–5 件，小螢幕自動少放），放不下的在清單下面寫 11pt 灰字「還有 N 件」（對齊標題）。
  - 配色字級照草稿：底 #1c1c1e；頂列 15pt 白／13pt 橘 #ff9f0a；小標「今天要做」11pt #8e8e93；每行 18pt 紫圈 #bf5af2（2pt 線）＋16pt 粗標題＋11pt 灰色清單／專案名＋右邊 12pt 紅 #ff453a「今天截止」或「14:00」（`DayAgenda.todayTag`，不寫「里程碑」），行間 1pt #2c2c2e 線；別忘了 #3a2a0a 圓角 12、11pt 橘粗小標、13pt 一行（第一行白、之後 #d1d1d6），文字來自 `Reminder.line`（「明天：器材單」「明天 08:00：開會」「明天拍片 · 帶 攝影機、腳架」）；一週＝明天起 6 天，星期 10pt 灰、日期 14pt 粗、件數 10pt（有專案期限橘、有里程碑用專案色（草稿 14 號的藍）、其他紫、沒事「–」#636366），沒膠囊、沒今天框。
  - 草稿沒畫、但保留的功能，一律用草稿同一套字級配色：清單／專案名＝標題後 11pt #8e8e93；「還有 N 件」＝11pt 灰（別忘了區塊裡是標題列右邊 11pt #d1d1d6）；今天沒事＝「今天沒有要做的事」13pt 灰、跟一行同高；沒有別忘了＝整塊不出現，一週直接接上來；點標題／日期開行事曆那天、點別忘了開筆記。
  - 只有待辦的圈圈能點完成（打勾後即時更新照舊走 ToggleTodoIntent）；里程碑、期限也畫紫圈但只顯示。TodayRow／ReminderBlock 只有大型用，中型「月」、小型沒動。
  - 同一個 PR：App「今日」頁「今天的事」橫向卡片改成沒完成的排前面、已完成（劃掉）的排最後，同組內照時間（`TodayView.dayTodos`）；行事曆月／週／清單模式的當天清單同樣規則（`CalendarView.items(on:)`，里程碑、期限列仍在待辦前面）。小工具本來就不顯示已完成的（`DayAgenda.items` 也是沒完成的排前面）。

- **第四版補：一週那排換成「這週」直排（2026-12-11，build 122 實機下方約 1/3 空白）**：草稿 `docs/design/widget-large-week-list.html`／`.png`（使用者看過說很好）。曾試過在一週下面加「接下來」，但中型「月」已經有「接下來」，使用者不要重複，所以沒採用。
  - 一週（星期／日期／件數三行）拿掉，改成「這週」11pt 灰小標（上 10 下 2）＋後天起每天一行（明天已在別忘了）：左邊固定 44pt「日 13」（10pt 灰星期＋14pt 粗白日期）、6pt 色點（有專案期限橘、有里程碑用專案色、其他紫）、13pt 白字那天沒完成的事用「、」接成一行、尾端截斷；沒事只寫 #636366「–」不畫點。行上下各 5，行間 1pt #2c2c2e，最後一行沒線。點一行開行事曆那天。
  - 行數：`ViewThatFits` 依序試（今天件數 5→1）×（這週 6→0 天），先縮這週、再縮今天，只放整行。
  - **填滿（使用者 iPhone 16 Plus／iOS 27 實測大型 364×379–382pt，build 122 底部空約 128pt）**：草稿 `docs/design/widget-large-week-16plus.html`／`.png`（364×382 實寸）。「週」關掉系統邊距（`contentMarginsDisabled`），自己留上下 14、左右 16；今天的行最高長到 44、這週的行最高 36，選好行數後多的高度由這些行按比例分掉，不再空在底部（行數少到全部長滿上限才會剩空白）。圈圈和標題間距 8、「今天 N 件」一般字重、別忘了各行不另加上距，照新草稿。
  - 中型「月」沒改：364×170 扣掉系統邊距後內容約 332×138，月曆約 131–133pt、接下來約 125pt，已接近填滿。
- **iOS 27 直式特大（2026-12-11）**：CI 兩個 job 的 runner 從 `macos-26`（Xcode 26.6／iOS 26.5 SDK）換成 GitHub 的 `xcode-27`（預設 Xcode 27.1、iOS 27.1 SDK，有 gh／jq／brew；Feather 發佈 action 不受影響）。App 最低版本仍是 iOS 17。
  - 「週」小工具 `supportedFamilies` 在 iOS 27 以上多 `.systemExtraLargePortrait`（`WeekFocusWidget.families`），舊版只有大型。
  - 版面照使用者確認的草稿 `docs/design/widget-xl-draft.html`／`.png`（364×594）：上半＝大型內容（`WeekTopSection`，字級間距用 `WeekMetrics.xl`：日期 19、件數 15、小標 12、標題 17、這週 14，分隔線 #3a3a3c，上 16 左右 18 下 6），細線左右縮 18，下半固定 170＝`XLBottom`：左 150 寬月曆（12 月 13pt 紅、星期 9pt、格高 19、今天白底黑字 16 圓、過去灰、最多 2 點），右「接下來」3 件（3pt 色條、14pt 粗標題、11pt 灰「12/23 週三」），從這週最後一天之後開始。
  - 大型、特大共用 `WeekTopSection`／`TodayRow`／`ReminderBlock`，差別只在 `WeekMetrics`；行數同樣用 `ViewThatFits` 決定、多的高度分給行。
  - 使用者長按選單在改版前就出現特大型的原因沒查清楚（程式當時沒宣告）；實機看特大型時順便確認。

## AI 寫入後一鍵打開 App（2026-12-11，分支 claude/project-thread-tcn2dx）
- 評估結論：iOS 不能讓 App 自己跳出來；自家 APNs 不可行（推播金鑰在 FlareStore 的開發者帳號，Feather 又改 Bundle ID）。Bark 推播評估過，使用者不想用 → 這次只做深連結，AI 回覆附連結讓使用者點。
- `AppRouter.link(for:)`（`LazyTodo/Router.swift`）把 `lazytodo://` 解析成 `AppRouter.Link`；`RootView.handle` 照它導航。未知路由、格式錯誤（例如 note 的 id 不是 UUID）一律只開今日頁。
- `lazytodo://inbox`：收掉 RootView／今日頁開著的 sheet → 今日頁 → 捲到最上面（`inboxTick`，`MuseConfirmCard`／`MuseRecentCard` 在那）→ `MuseSync.sync(force: true)`。同步正在跑時再點，做完會補拉一次（`rerunRequested`）。已套用的靠原本的 applied 紀錄防重複；連結不帶資料、不觸發確認或刪除。
- `lazytodo://today` 只開今日頁。舊連結（quick／todos／calendar／class／note）行為不變。
- 測試：`LazyTodoTests/DeepLinkTests.swift`。Worker 沒改；`muse-bridge/README.md` 加了「寫完後一鍵打開 App」，給 Muse／Claude 的自訂指示範例。
- 沒做：Bark 推播、小工具「待確認 N 件」（PR #31 已合併，之後可加在「週」小工具）。實機要驗證：App 被滑掉（冷啟動）和在背景（熱啟動）時點連結都停在確認卡；Muse／Claude 聊天裡的 `lazytodo://` 連結點不點得開。

## https 轉址頁＋lazytodo_open_link（2026-12-11，Worker 1.2.0）
- 原因：Claude／Muse 聊天會拿掉或點不開 `lazytodo://`、`feather://`，所以 Worker 給 https 網址再跳 App。
- `muse-bridge/src/open.js`：`GET /o/<OPEN_SECRET>/<代號>`，代號 f＝feather://、i＝lazytodo://inbox、t＝lazytodo://today、s＝shiftpay://pending、b＝imbrokeaf://pending。回小 HTML（`location.replace`＋備用按鈕）。密語不對／沒設（Worker 密鑰 `OPEN_SECRET`，16–128 英數，Cloudflare 後台設定，使用者 12-11 已設）／代號不對一律 404；不碰 D1、不帶資料。
- `lazytodo_add`／`lazytodo_change` 寫入成功時回覆附 `[打開懶人待辦](…/o/<密語>/i)`；唯讀工具 `lazytodo_open_link(code)` 回完整網址，給打工薪水帳、記帳寫完後用。密語不要寫進 repo 或聊天。
- 測試 `muse-bridge/test/open.test.js`。

- **改名「金魚腦」＋換圖示（2026-12-12）**：只改看得到的名字：三個 Info.plist 的 CFBundleDisplayName（金魚腦／金魚腦小工具）、App 內約 19 處文字、Muse 轉址頁與工具回覆的 App 名（Worker 1.2.1）。**Bundle ID、App Group、`lazytodo.` key、`lazytodo://`、target／Worker／MCP 工具名都沒動**，所以 Feather 當成同一個 App 更新、資料不受影響；Feather 來源的名稱由發佈 action 讀 IPA 顯示名自動變成金魚腦。圖示 G2「琥珀玻璃金魚」：原始 SVG 在 `drafts/goldfish-icon/v5/`（一般／深色／黑白），用 `render.js`（Playwright）出 1024 PNG 後放進 `Assets/AppIcons.xcassets` 三個 appiconset 與 `Assets/AppIcon-1024.png`；設定頁換圖示的「主色」預覽色改成深藍。過程中淘汰的草稿在 `drafts/goldfish-icon/`（A／B／C、v2–v4），使用者偏好：要高級感、不要打勾、不要外溢光暈。
- **2026-12-12 里程碑逾期提醒**：
  - `Project.overdueMuted`（Bool，預設 false＝提醒開；用「關掉」當欄位，舊資料遷移後自動是開）＋`overdueAlert` 計算屬性、`dueMilestones()`；`Milestone.overdueDays()`（今天到期＝0、逾期＝正數，只看日期）。備份 `ProjectDTO.overdueMuted` 選填。
  - 今日頁最上方（標題下）「逾期未完成」區塊＋紅色總數徽章：逾期（紅字「逾期 N 天」）與今天到期（橘字「今天到期」）的未完成里程碑，逾期久的排前面；收起時整個區塊最多 3 張：今天到期一律顯示且排前面，剩下位置給逾期最久的，其他收成「還有 N 個」可展開／收起（`OverdueList.visible`；今天到期超過 3 個時全部顯示）；徽章是全部總數；每列只有「完成」按鈕，點左邊進專案。沒有就不顯示。已完成的專案不算。下方「專案」區塊不再重複列出已在逾期區塊的今天到期里程碑。
  - 專案編輯頁「逾期提醒」開關（說明「里程碑過期未完成時，顯示在今日頁」）。關掉＝不進今日頁、時間軸不變紅，里程碑不會被自動標完成。
  - 專案時間軸：逾期未完成的里程碑整列紅底、日期紅字、標「逾期 N 天」（僅提醒開著的專案）。
  - 測試 `LazyTodoTests/OverdueTests.swift`。實機未驗證。

## 按需看整篇筆記（2026-12-12，Worker 1.3.0＋App，工作串「讓 AI 按需看圖片筆記」）
- 目的：快照每篇只有前 1000 字、沒有圖（rich 筆記 AI 只看到標題）。使用者在 Claude／Muse 聊天裡叫 AI 看某一篇＝放行，App 只上傳那一篇，存 7 天（使用者把 24 小時改成 7 天）。規劃文件 https://claude.ai/artifact/RahuxH6sPLXuQ6CjiPmLLE
- **Worker**（`muse-bridge/src/notes.js`）：MCP 工具 `lazytodo_read_note(id, page?, images?)`：第一次叫＝在 D1 `muse_note_share` 記 pending、回打開 App 連結；App 傳好後再叫＝回文字（Markdown）＋MCP `image` 內容（每頁最多 8 張、約 3 MB，`page` 分頁）；Muse 另外附 30 分鐘失效的 `/f/<隨機碼>` 圖片網址（D1 `muse_note_links`）。傳過又改了→先回舊版並重新請求。App API：`GET /api/note-requests`、`PUT /api/note-content/<id>/<版本>/<n>`（圖）、`PUT /api/note-content/<id>/<版本>`（manifest，最後送）、`POST /api/note-refuse/<id>`、`GET /api/note-shares`、`DELETE /api/note-content`。圖在 R2 `lazytodo-files`（binding `FILES`）的 `ondemand/`；每日 cron（台灣 03:17）刪過期，重傳刪舊版。快照工具會在已傳的筆記加 `aiShared`。測試 `muse-bridge/test/notes.test.js`（假 R2 在 `test/d1.js`）。
- **App**（`LazyTodo/Muse/MuseNoteShare.swift`）：`MuseNoteShare.process` 在每次同步（回前景）、進背景、iOS 背景刷新（`MuseBackground`，`.backgroundTask(.appRefresh)`，Info.plist 加 `fetch`＋`BGTaskSchedulerPermittedIdentifiers`）時拉要求 → `MuseNoteExport.build`（區塊轉 Markdown；照片長邊 1568 JPEG＋OCR 文字、機位圖／分鏡用 `PlanImage.render` 出圖＋文字描述擺位、PDF 前 40 頁出圖＋文字層（12/12 使用者要求從 10 頁調高）；最多 40 張、28 MB）→ 上傳。設定頁「Muse 連接」多「AI 看完整筆記」區段（允許／每次先問我／最近傳過／一鍵清除）；「讓 AI 看完整內容」子選單 `MuseNoteShareMenu`（現在傳、不給 AI 看＝`lazytodo.muse.noteShare.locked`）：一般筆記在編輯器 ⋯、PDF 在 PDF 內頁右上 ⋯、所有筆記在筆記牆長按（PDF 入口 12/12 補上，原本漏掉）；今日頁 `MuseNoteShareCard`（正在傳／已傳／先問我的「傳／不要」）。快照筆記多 `blocks` 摘要（`museBlockSummary`）。測試 `LazyTodoTests/MuseNoteShareTests.swift`。
- 實機要驗證：Claude 自訂連接器是否把 MCP 圖片給模型看、Muse 能不能看圖（看不到時有文字版＋Muse 圖片網址）；背景刷新在 Feather 重簽後會不會跑；大篇上傳時間。

## Bark 推播（2026-12-12，Worker 1.4.0，分支 claude/project-thread-lr4oez）
規劃文件：https://claude.ai/artifact/5hfYjZ2K33z6D1J9tUvENv 。App 沒有自己的 APNs，借 Bark App 收推播；**App 端沒有改任何東西**。
- **金鑰（兩個都要，使用者說「全部開加密」）**：lazytodo-muse Worker 的密鑰 `BARK_KEY`（Bark 首頁網址中間那段；整串網址貼進去也認得）＋ `BARK_ENC_KEY`（Bark「加密設定」：演算法 AES256、模式 GCM、填充只有 noPadding、金鑰 32 字（AES128 則 16 字）、IV 用 Bark 產生的就好，Worker 每則自己帶隨機 IV）。**一律加密**：少任何一個就完全不推，不會退回明文；其他 App 經過 PushHub 也一樣自動加密。`PUSH_OFF=1` 全部關掉。
- **程式**：`muse-bridge/src/push.js`（`sendPush` 唯一出口：POST `https://api.day.app/push`、金鑰只在內容、連結白名單 `checkOpen`、頻率、10 分鐘去重、紀錄表 `muse_push` 只存雜湊留 14 天）；`hub.js`（`PushHub` 具名 entrypoint）；`core.js` 工具 `lazytodo_push`、寫入後 `autoPush`；`notes.js` 想看筆記時推；`index.js` 排程（每日清紀錄、每 30 分鐘催收件匣）。
- **通知長相**（使用者定案）：大標題＝App 名字、旁邊頭像＝App 圖示（Bark 的 icon，以通訊通知顯示）、副標題＝這則要講什麼、內容＝細節；每個 App 一個分組（group＝App 名字）。App 身分表 `PUSH_APPS`（lazytodo 金魚腦／feather／shiftpay 打工薪水帳／imbroke ImbrokeAF）；圖示（1.4.1）：內建 App 的圖示放在 `muse-bridge/icons/`（256px，lazytodo／shiftpay／imbroke／feather；薪水帳、記帳取自各自最新 Release 的 feather-icon.png，Feather 取自 khcrysalis/Feather 的 AppIcon），Bark 從 `https://raw.githubusercontent.com/mrhaibaoseal-lang/lazy-todo-ios/main/muse-bridge/icons/<key>.png` 下載；App 換圖示要重做這張。順序：呼叫者指定的 icon → `PUSH_APPS` 內建 → feather-source 通報時學到的（表 `muse_push_icon`，給 UFC 這種不在 `PUSH_APPS` 的 App 用名字對）。加密時 level、icon、url 都放進密文（Bark 解密後整包換掉 userInfo）。
- **不重複推**（1.4.1）：金魚腦寫入、讀筆記，以及薪水帳／記帳 Worker 的寫入都會自己推；工具說明要 AI 寫完不要再 `lazytodo_push`（曾經同一件事 33 秒內推兩次）。
- **聊天時優先用 Bark**（使用者定案）：Claude／Muse 要使用者打開 App 確認或匯入時，先 `lazytodo_push`（open：i 金魚腦收件匣、t 今天、f Feather、s 薪水帳待確認、b 記帳待確認），聊天裡的 https 連結（`lazytodo_open_link`、寫入回覆裡的連結）保留當備用，不要刪。Muse 和 Claude 用同一個金魚腦連接器，工具一樣。
- **金魚腦的通知**（起床早報使用者說不做）：
  1. AI（lazytodo_add／change）寫入後：「Muse／Claude 幫你寫了東西，收件匣有 N 件」→ lazytodo://inbox，Bark id `lazytodo-inbox`（新的蓋掉舊的）。
  2. lazytodo_read_note 第一次要求、App 還沒上傳：「Claude 想看《…》」→ lazytodo://inbox。
  3. 使用者叫 AI 推：`lazytodo_push`（title、body、open、urgent）。
  4. 新版本：feather-source Worker 每 5 分鐘把各 App 最新 Release 交給 `PushHub.releases()`，新的才推「XX 0.2.0 (150) 可以更新了」→ feather://（第一次只記下不推）。
  5. 收件匣放超過 2 小時沒匯入：催一次（同一批不再催；台灣 0–8 點不催）。
- **頻率**：ai 每小時 10／每天 40；lazytodo 10／40；release 15／30；每個 app:<名> 10／30；全部每天 80。
- **連結白名單**：代號 i t f s b、`lazytodo://inbox|today|todos|quick|class|calendar/日期|note/<id>`、`feather://`、`shiftpay://`、`imbrokeaf://`（`PUSH_APPS` 的 scheme，或變數 `PUSH_EXTRA_SCHEMES` 逗號分隔）、`https://*.mr-haibaoseal.workers.dev`、`https://github.com/mrhaibaoseal-lang/…`。其他一律拒絕、整則不推。

### 其他 App 怎麼接（記帳 ImbrokeAF、打工薪水帳、UFC…）
**入口一覽**：Worker 名稱 `lazytodo-muse`（同一個 Cloudflare 帳號）、entrypoint `PushHub`、方法 `notify(msg)`，回 `{ status, ok, message }`。不用金鑰、不用自己加密。
- `msg` 欄位：`app`（必填，小寫短名，例如 `shiftpay`、`imbroke`、`ufc`）、`title`（必填，副標題，60 字內）、`body`（300 字內）、`open`（點了打開，白名單內）、`urgent`（true＝時效性）、`name`（大標題，預設用 `PUSH_APPS` 的名字：shiftpay＝打工薪水帳、imbroke＝ImbrokeAF）、`icon`（選填）、`id`（同 id 新的蓋掉舊的）。
- **App 圖示不用自己給**：feather-source Worker 每 5 分鐘把各 App 的 Release 圖示（`feather-icon.png`）報給 lazytodo-muse，按「App 顯示名稱（Info.plist 的 CFBundleDisplayName）」記下來；推播的大標題跟顯示名稱一樣，圖示就自動對上。顯示名稱跟 `PUSH_APPS` 不同時，傳 `name` 用顯示名稱。要自己指定也可以傳 `icon`，只收 `https://github.com/mrhaibaoseal-lang/…`、`https://raw.githubusercontent.com/mrhaibaoseal-lang/…`、自己的 `*.mr-haibaoseal.workers.dev`（私人 repo 的 raw 網址 Bark 下載不到，不要用）。新 App 要固定圖示，就把 256px PNG 放進 `muse-bridge/icons/` 並加進 `PUSH_APPS`。
1. 那個 App 的 Cloudflare Worker `wrangler.toml` 加：
   ```toml
   [[services]]
   binding = "PUSH"
   service = "lazytodo-muse"
   entrypoint = "PushHub"
   ```
2. 程式裡：
   ```js
   const r = await env.PUSH.notify({ app: "imbroke", title: "本月餐費超過預算", body: "已花 5,200／5,000 元", open: "imbrokeaf://pending", urgent: false });
   // 不在 PUSH_APPS 的 App 可以帶 name（大標題）和 icon（只收 github.com／raw.githubusercontent.com 的 mrhaibaoseal-lang、自己的 workers.dev）
   // r = { status: "sent" | "duplicate" | "limited" | "off" | "invalid" | "failed", ok, message }
   ```
   - `app`：2–20 個小寫英數字，決定頻率額度和通知分組，不能冒用 lazytodo／ai。
   - `open`：只能是白名單；新 App（例如 UFC）建議加進 `push.js` 的 `PUSH_APPS`（名字、scheme）再部署 lazytodo-muse，或在 Cloudflare 設 `PUSH_EXTRA_SCHEMES`。
   - `id`（選填）：同 id 的新通知會蓋掉舊的，適合「目前狀態」類。
   - 失敗不會丟例外，看 `status` 就好；推播失敗不要讓主流程失敗。
3. 沒有 Worker 的 App：新版本通知自動有；自己的事件要先有 Worker，或用 iPhone 本機通知。
4. 鬧鐘、到期這種要準時、離線也要響的，用本機通知，不要用 Bark。
- Service Binding 只有同一個 Cloudflare 帳號、有綁的 Worker 呼叫得到；被綁的 lazytodo-muse 要先部署 1.4.0，綁它的 Worker 才部署得上去。
- 這個雲端環境連不到 workers.dev，實機要使用者自己測：裝 Bark → 貼金鑰 → 叫 Claude「推一則測試給我」。

## 小工具「週」標題被切掉修正（2026-12-13）
- 症狀：直式特大「週」內容太多（今天 3 件＋別忘了 3 行＋這週 6 天＋月曆＋接下來 3 件）時，最上面「週日 12/13／今天 3 件」被切掉一半。原因：選中的組合實際比小工具高，外層 `.frame(maxHeight: .infinity)` 沒設 minHeight 會跟著長高，系統把整塊置中，上下都被裁。
- 修法（`LazyTodoWidget/PageWidgets.swift`）：標題列抽成 `WeekHeader` 固定在最上面，不參與縮減；`weekFits` 改成依序縮：接下來 3→1 → 這週 6→3 → 別忘了 3→1 → 這週→0 → 今天要做→1 → 別忘了、接下來收掉；外層加 `minHeight: 0` ＋ `.clipped()`，萬一還是太高只裁最下面。特大下半高 170→176（月曆 6 列放得下）。

## 自動備份（2026-12-13，使用者：「每次更新都先幫我備份裡面資料，我再安裝」）
- `LazyTodo/AutoBackup.swift`：備份在 App 自己的文件夾 `金魚腦備份/自動備份/<時間>_build<N>/`（檔案 App 看得到；**不在 App Group**，別的 App 洗掉 App Group 也不會連備份一起洗）。每份＝`資料.json`（`Backup.snapshot`，格式同手動匯出但 files 是空的）＋`說明.json`（時間、版本、原因、筆數）＋ Photos／PDFs／Icons／Audio 整個資料夾 `copyItem`（APFS 參照複製，幾乎不佔空間、很快）。先寫 `.tmp` 完成才改名。留最近 5 份，資料最多的那份一定保留。
- 時機：①回前景時查 GitHub Release（`api.github.com/repos/mrhaibaoseal-lang/lazy-todo-ios/releases`，20 分鐘最多一次，標籤 `feather-v…-<build>` 比 CFBundleVersion）有新版 → 立刻備份並跳「已經備份好，可以去 Feather 更新」；②有新版還沒裝時每次切出 App 補一份最新的（距上一份 > 5 分鐘）；③平常每天第一次切出 App 備份一份；④背景刷新（`MuseBackground` 同一個 id，現在沒連 Muse 也會排）也會查新版；⑤Bark「可以更新了」通知（Worker 1.5.0，只有金魚腦）改開 `lazytodo://backup` → 先備份再提示打開 Feather。舊版 App 不認得這個連結，只會開首頁。
- 更新後檢查：`checkDataAfterLaunch`：build 變了且筆數比最新備份少 > 20%（平常少 > 50%）→ 提醒「從備份補回」（只補缺的，同手動還原）。
- 設定 → 備份 →「自動備份」：列表、現在備份、點一份補回、左滑刪除。
- 手動匯出也改成含課堂錄音（`Backup.folders` 加 Audio，子資料夾用 `filePaths` 列舉）。
- 限制：刪掉 App 會連備份一起刪（在 App 文件夾）；手動匯出的單一 JSON 還原時整包讀進記憶體，很大時可能還原失敗，自動備份資料夾沒有這問題。
- 測試 `LazyTodoTests/AutoBackupTests.swift`、`muse-bridge/test/push.test.js`。

## 電腦版第一階段（試用版，2026-12-22）
- 規劃 https://claude.ai/artifact/8U5GteoHVxmgssTxnJFzaT （取代 PR #12 的順序與技術）。格式與 API 定在 `docs/desktop-sync.md`，**手機、雲端、電腦都照它寫，改格式三邊一起改**。
- **雲端**：PR #49 已合併，lazytodo-muse 1.6.0 已部署（`muse-bridge/src/sync.js`）。
- **手機端**：PR #50 已合併，已發佈 build 157（2026-12-22），等實機測試。還沒接過真的 Worker。使用者要先裝好 154 並有自動備份，再裝 157。
- **電腦版**（`desktop/`，Avalonia 12＋C#／.NET 10）：
  - `Core/`：沒有畫面的部分。`Models.cs` 資料與區塊、`DateParser.cs`／`Agenda.cs`（規則照手機的 `Shared/`，手機改規則這裡要跟著改）、`Ops.cs`（電腦的修改＋疊在畫面上的 `View`）、`Store.cs`（`%LOCALAPPDATA%\Goldfish`，權杖用 Windows 帳號加密）、`SyncClient.cs`、`Model.cs`（所有修改的入口）。
  - `App/`：畫面全用 C# 寫，沒有 XAML。內容一變整頁重畫，所以輸入框要由頁面自己留著、不能在 `Render` 裡重建。`Pdf.cs` 直接叫 PDFium（PDFtoImage 套件和 Avalonia 的 SkiaSharp 版本衝突，不能用）。
  - `Tests/`：`SyncTests` 會用 node 跑真正的 Worker 程式來測；`ScreenTests` 用假資料畫每個畫面，`SHOTS=/tmp/shots dotnet test desktop/Tests` 會存截圖。
  - 打包：`.github/workflows/desktop.yml`，在 Windows 上測試、打包、真的打開一次並截圖。合併 main 後放在固定的 Release `desktop-latest`（只換檔案，不新增 Release：手機自動備份只看最近 5 個 Release，不能擠掉 `feather-v…`）。
- 電腦第一版**不能**：改筆記原本的內容、勾筆記裡的清單、聽錄音、刪除。第二階段再做雙向同步和編輯器。
- 等使用者實測：注音輸入（快速記一筆、新筆記）、Ctrl+Shift+Space、Windows「智慧型應用程式控制」會不會擋（沒有簽章）。注音不順就考慮換 WinUI 3，`Core/` 可以沿用。
