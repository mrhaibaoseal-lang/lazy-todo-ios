# 給 Claude 的說明（LazyTodo）

打包、簽名、Bundle ID、FlareStore 憑證能力等共用規則，一律以這份為準（開工前先讀）：
https://github.com/mrhaibaoseal-lang/feather-source/blob/main/CLAUDE.md

## 本專案重點
- 原生 SwiftUI + Widget，XcodeGen 產生專案；CI 在 `.github/workflows/build.yml` 打包未簽名 IPA 並發佈到 Feather 私人來源。
- App 顯示名稱「金魚腦」（2026-12-12 起，原「懶人待辦」）；內部識別全部沿用 LazyTodo／lazytodo，不要改。
- Bundle ID：`com.mrhai.lazytodo`（小工具 `.widget`）。
- App Group 用 `group.81c139ae9a27a7f8.1`～`.5`（entitlements 寫 .1，`SharedStore` 依序測試），資料 key 前綴 `lazytodo.`。
- build 號由 CI 的 `github.run_number` 帶入。
- 使用者是 Windows，無法本機編譯，驗證靠 push 後 CI。
- 進度與下一步見 `HANDOFF.md`。

## 發佈前資料備份（固定流程，2026-12-13 起）
使用者要求「每次更新都先備份資料，我再安裝」。金魚腦內建自動備份（`LazyTodo/AutoBackup.swift`），每次發佈都要守住：
- **不要動**：自動備份資料夾（App 文件夾 `金魚腦備份/自動備份/`，不在 App Group）、`資料.json`／`說明.json` 格式、`lazytodo://backup` 連結、GitHub Release 標籤格式 `feather-v<版本>-<build>`（App 靠它判斷有新版）、資料庫路徑與 App Group。
- **新增或改 SwiftData 欄位／模型時**，同一個 PR 要把它加進 `Backup.swift` 的 DTO（`snapshot` 與 `apply` 兩邊），否則備份會漏。新的檔案資料夾要加進 `Backup.folders`。
- **PR 說明要有「資料安全」一段**：這版會不會改資料模型／遷移、舊資料會不會受影響、備份是否涵蓋。會改資料結構的版本，發佈前先跟使用者說，請他先打開舊版金魚腦（或點「可以更新了」通知）讓它備份，到 設定 → 自動備份 看最新一份時間對了再去 Feather 安裝。
- 更新後打開 App 會自動比對筆數，少很多會提醒從備份補回；有回報資料變少時先看這個。
