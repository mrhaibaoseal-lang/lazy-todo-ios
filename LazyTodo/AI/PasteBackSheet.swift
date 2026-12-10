import SwiftUI
import SwiftData
import UIKit

/// C2 貼回自動拆：AI 回覆 → 待辦／勾選清單／表格／分鏡筆記／器材單／其餘內容，各自可關。
struct PasteBackSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \GearItem.sortIndex) private var library: [GearItem]

    let record: HandoffRecord
    let text: String
    /// 已經在筆記裡的器材名稱（跳過）
    var existingGear: Set<String> = []
    /// 要放進筆記的區塊（呼叫端決定放哪：開著的編輯器、或直接改筆記）
    var onAppend: ([Block]) -> Void

    @State private var plan = ReplyPlan()
    @State private var useTodos = true
    @State private var useChecklist = true
    @State private var useTables = true
    @State private var useShots = true
    @State private var useGear = true
    @State private var useRest = true
    @State private var loaded = false

    private var newGear: [String] {
        plan.gear.filter { !existingGear.contains($0.lowercased()) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(String(text.prefix(300)) + (text.count > 300 ? "…" : ""))
                        .font(.caption).foregroundStyle(Theme.secondary).lineLimit(6)
                } header: {
                    Text("要放進《\(record.title)》嗎？")
                }
                Section("看出來的東西") {
                    if !plan.todos.isEmpty { row($useTodos, "有日期的 \(plan.todos.count) 件 → 待辦", "calendar.badge.plus") }
                    if plan.checklistCount > 0 { row($useChecklist, "勾選清單 \(plan.checklistCount) 行", "checklist") }
                    if plan.tableCount > 0 { row($useTables, "表格 \(plan.tableCount) 個", "tablecells") }
                    if !plan.shotTables.isEmpty { row($useShots, "鏡頭表 → 另存分鏡筆記", "film") }
                    if !plan.gear.isEmpty {
                        row($useGear, newGear.isEmpty ? "器材都已經在單子上了" : "器材 \(newGear.count) 項 → 器材單" + (plan.gear.count > newGear.count ? "（\(plan.gear.count - newGear.count) 項已有，跳過）" : ""), "camera")
                    }
                    if plan.restCount > 0 { row($useRest, "其他內容 → 筆記最下面", "text.alignleft") }
                }
                if !plan.todos.isEmpty && useTodos {
                    Section("會加的待辦") {
                        ForEach(Array(plan.todos.enumerated()), id: \.offset) { _, t in
                            Text(t.title).font(.footnote)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("貼回 AI 的回覆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("不要") { Handoff.markHandled(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("放進去") { save() }.fontWeight(.bold).accessibilityIdentifier("pasteBack.save")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                plan = ReplyPlan.make(text, gearMode: record.gearMode)
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func row(_ on: Binding<Bool>, _ title: String, _ icon: String) -> some View {
        Toggle(isOn: on) { Label(title, systemImage: icon) }.tint(.orange)
    }

    private func save() {
        var bs: [Block] = []
        var body = plan.blocks.filter { b in
            switch b.type {
            case .todo: return useChecklist
            case .table: return useTables
            default: return useRest
            }
        }
        // 開頭結尾的分隔線拿掉
        while body.first?.type == .divider { body.removeFirst() }
        while body.last?.type == .divider { body.removeLast() }
        if useGear {
            for name in newGear {
                var b = Block(.gear, text: name)
                var g = GearInfo()
                if let item = library.first(where: { $0.name.lowercased() == name.lowercased() || name.lowercased().contains($0.name.lowercased()) }) {
                    g.itemID = item.id
                    g.ownership = item.owned ? "own" : item.defaultOwnership
                    g.lender = item.defaultLender
                    b.text = item.name
                } else {
                    g.ownership = "buy"     // 器材庫沒有＝要買（或之後改成借／租）
                }
                b.gear = g
                body.append(b)
            }
        }
        if !body.isEmpty {
            let f = DateFormatter()
            f.dateFormat = "M/d"
            bs = [Block(.h2, text: "AI 回覆・\(f.string(from: Date()))")] + body
            onAppend(bs)
        }
        var made = 0
        if useTodos {
            for t in plan.todos {
                var c = Block(.bullet, text: t.title)
                c.url = t.when
                if NoteTidy.addTodo(c, noteID: record.noteID, in: context) != nil { made += 1 }
            }
        }
        if useShots, !plan.shotTables.isEmpty {
            let n = Note(text: record.title + " 分鏡表")
            n.blocks = [Block(.h1, text: record.title + " 分鏡表")] + plan.shotTables
            if let pid = record.projectID {
                n.project = (try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == pid })))?.first
            }
            context.insert(n)
        }
        try? context.save()
        if made > 0 { Task { await ReviewScheduler.reschedule(context) } }
        WidgetSync.refresh(context)
        Handoff.markHandled()
        dismiss()
    }
}

/// 不在編輯器裡（今日頁、專案頁）時，把區塊加到筆記最下面；交給的是專案就另開一則筆記。
enum PasteBackTarget {
    @MainActor
    static func append(_ blocks: [Block], record: HandoffRecord, in ctx: ModelContext) {
        if let nid = record.noteID,
           let note = (try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == nid })))?.first, !note.isGone,
           note.kindRaw != "pdf" {
            // 原本的內容不動，接在最下面（PDF 筆記不改，另開一則）
            note.blocks = note.blocksOrLegacy + blocks
            note.text += "\n" + blocks.plainText
            note.updatedAt = Date()
        } else {
            let n = Note(text: "AI：" + record.title)
            n.blocks = [Block(.h1, text: "AI：" + record.title)] + blocks
            if let pid = record.projectID {
                n.project = (try? ctx.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == pid })))?.first
            }
            ctx.insert(n)
        }
        try? ctx.save()
    }

    static func existingGear(noteID: UUID?, in ctx: ModelContext) -> Set<String> {
        guard let nid = noteID,
              let note = (try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == nid })))?.first else { return [] }
        return Set(note.blocksOrLegacy.filter { $0.type == .gear }.map { $0.text.lowercased() })
    }
}

struct PasteBackItem: Identifiable {
    let id = UUID()
    var record: HandoffRecord
    var text: String
}
