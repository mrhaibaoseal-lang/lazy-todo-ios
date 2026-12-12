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
