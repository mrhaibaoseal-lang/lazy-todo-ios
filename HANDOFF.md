# HANDOFF

## 目前進度（2026-12-09）
- 「試水溫版」完成：SwiftUI + Widget + 通知按鈕，CI 產未簽名 IPA 並發佈到 Feather 私人來源。
- 已依 feather-source 共用規則修正：App Group 改為 FlareStore 支援的 `group.81c139ae9a27a7f8.1`～`.5`（程式依序試）、資料 key 加 `lazytodo.` 前綴、build 號用 `github.run_number`、新增 CLAUDE.md。
- 圖示暫不做。

## 下一步
1. 使用者從 Feather 更新並實機測試試水溫版：診斷區四行、小工具是否讀到資料、通知按鈕。
2. 依回報結果，才開始正式版（見 `正式版計畫.md`）。

## 建議模型
- 等實機回報；若診斷失敗要除錯用 Opus，正式版功能開發用 Sonnet。
