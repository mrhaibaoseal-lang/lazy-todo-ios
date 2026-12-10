import SwiftUI
import UIKit

/// 編輯器右上「AI 整理」：選一種整理 → 看結果 → 放到筆記最上面（原文不動）／改成這個標題。
struct NoteTidySheet: View {
    @Environment(\.dismiss) private var dismiss
    let text: String
    /// 放進筆記：AI 整理區塊
    var onInsert: (Block) -> Void
    /// 改標題
    var onTitle: (String) -> Void

    @State private var running: TidyMode?
    @State private var result: TidyResult?
    @State private var error: String?
    private let status = LocalAI.status

    var body: some View {
        NavigationStack {
            List {
                if !status.isAvailable {
                    Section {
                        Label(status.reason, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.yellow)
                    }
                }
                Section("要怎麼整理？") {
                    ForEach(TidyMode.allCases) { m in
                        Button { start(m) } label: {
                            HStack {
                                Label(m.name, systemImage: m.icon).foregroundStyle(enabled(m) ? .white : Theme.tertiary)
                                Spacer()
                                if running == m { ProgressView() }
                            }
                        }
                        .disabled(!enabled(m) || running != nil)
                        .accessibilityIdentifier("tidy.\(m.rawValue)")
                    }
                }
                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                if let r = result { resultSection(r) }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("AI 整理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("關閉") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    /// 模型不可用時，只剩「抓出待辦」（用日期規則）。
    private func enabled(_ m: TidyMode) -> Bool {
        LocalAI.engine(for: .noteTidy) != nil || m == .todos
    }

    private func start(_ m: TidyMode) {
        error = nil
        result = nil
        running = m
        Task {
            defer { running = nil }
            guard let engine = LocalAI.engine(for: .noteTidy) else {
                result = NoteTidy.ruleTodos(text)
                return
            }
            do {
                result = try await NoteTidy.run(text, mode: m, engine: engine)
            } catch {
                self.error = "AI 這次沒整理出來，再試一次看看（\(error.localizedDescription)）"
            }
        }
    }

    @ViewBuilder
    private func resultSection(_ r: TidyResult) -> some View {
        Section {
            switch r.mode {
            case .title:
                Text(r.title.isEmpty ? "（沒想到）" : r.title).font(.title3.weight(.bold))
            case .todos:
                if r.todos.isEmpty { Text("沒找到要做的事").foregroundStyle(Theme.secondary) }
                ForEach(Array(r.todos.enumerated()), id: \.offset) { _, t in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title)
                        if let w = t.when { Text(w).font(.caption).foregroundStyle(Theme.secondary) }
                    }
                }
            case .bullets:
                ForEach(Array(r.lines.enumerated()), id: \.offset) { _, l in Text("• " + l) }
            default:
                ForEach(Array(r.lines.enumerated()), id: \.offset) { _, l in Text(l).textSelection(.enabled) }
            }
        } header: {
            Text(r.byAI ? "AI 的結果（原文不會被改）" : "用日期規則抓到的（本機 AI 不能用）")
        } footer: {
            HStack(spacing: 12) {
                if r.mode == .title {
                    Button("改成這個標題") { onTitle(r.title); dismiss() }
                        .disabled(r.title.isEmpty)
                        .accessibilityIdentifier("tidy.useTitle")
                } else {
                    Button("放到筆記最上面") { onInsert(NoteTidy.block(r)); dismiss() }
                        .accessibilityIdentifier("tidy.insert")
                }
                if r.mode == .formal, let t = r.lines.first {
                    Button("複製") { UIPasteboard.general.string = t }
                }
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.orange)
            .padding(.top, 8)
        }
    }
}
