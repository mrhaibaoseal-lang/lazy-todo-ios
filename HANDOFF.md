# HANDOFF

## 目前進度（2026-12-09）
- 試水溫版完成；打包規則已修正（PR #1：FlareStore App Group、build 號用 run_number、CLAUDE.md）。
- **正式版第 1 階段（本分支，已開 PR）**：
  - 資料層：SwiftData（`Shared/Models.swift`：Drawer／Note／TodoItem），存在 App Group 容器，不用 CloudKit；App Group 沒帶到時退回 App 沙盒。
  - `Shared/DateParser.swift`：抓「今天／明天／週五／下週三／12/25／下午3點」。`Shared/Capture.swift`：收進來 → 存筆記、猜抽屜；有日期自動變待辦（30 字內的短句只建待辦、不在筆記牆留卡）。
  - 介面（深色）：今日（首頁 D：大標題＋輸入框、彩色週條、當天待辦卡、今天翻到一則、抽屜像專輯）、筆記（B 錯落卡片牆／清單／抽屜、篩選膠囊、搜尋）、內頁 E2（半張卡、去過了／地圖／原貼文／分享）、抽屜管理（新增、刪除搬移、改名、色彩圖示、排序、關鍵字）、設定（診斷區、通知測試）。
  - 小工具仍是舊版：`WidgetSync` 把未完成待辦標題寫進 App Group 給它讀。
  - CI 現在在 PR 上也會編譯（不發佈）；只有 push main／手動才發佈到 Feather。
- **沒有 Mac，Swift 程式沒在本機編譯過**，一切以 CI 為準。

## 下一階段（建議順序）
1. 第 2 階段：Share Extension（IG／Threads／網址／截圖進來、網頁標題抓取）、照片筆記（存 App Group、縮圖）、開 App 問「要存剛剛複製的嗎」、截圖 OCR（Vision）。
2. 第 3 階段：小工具改版（今日／最新筆記／快速輸入）、回顧機制 A（日期前提醒）、D（拍片日前一天推器材單）、F（草稿 3 天沒動問）、E 已在首頁（每日固定翻一則，不推通知）。
3. 第 4 階段：機位圖畫板（有格線，拖攝影機／演員／燈／道具／運動箭頭＋手繪）、分享卡／編輯抽屜深色細修。
4. 筆記編輯器階段（規格已定案，見分支 claude/project-thread-qmnmji 的 `正式版計畫.md` 最後兩節）：區塊式編輯（12 種區塊、可拖曳、子頁面只開一層）、鍵盤上方玻璃膠囊工具列＋「＋」／「/」插入面板、打字捷徑、圓形勾選與進度、封面圖示、範本選擇（依抽屜推薦）、劇本模式。建議拆成兩個 PR：編輯器核心、範本＋劇本模式。使用者尚未決定階段順序。
- 設計依據：`正式版計畫.md`、草稿 https://claude.ai/artifact/4XYUyt72GBXNgWBXLLbhje

## 建議模型
- 一般功能開發 Sonnet；CI 卡關或架構問題用 Opus。
