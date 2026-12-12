import SwiftUI
import SwiftData
import PhotosUI

/// 全螢幕筆記編輯器：封面（玻璃圓形按鈕）、標題、屬性膠囊、區塊內容。
struct NoteEditorView: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]
    @Query private var allProjects: [Project]
    @Query(sort: \UserTemplate.createdAt) private var userTemplates: [UserTemplate]
    @Query private var allExpenses: [Expense]

    @State private var title = ""
    @State private var blocks: [Block] = []
    @State private var loaded = false
    @State private var confirmDelete = false
    @State private var deleted = false
    @State private var savingTemplate = false
    @State private var templateName = ""
    @State private var showIconPicker = false
    @State private var coverPhotoPicker = false
    @State private var coverPhotoItem: PhotosPickerItem?
    @State private var saveTask: Task<Void, Never>?
    @State private var refs: [Note] = []
    @State private var parsedDate: Date?
    @State private var shareURL: URL?
    // 購物清單
    @State private var listFilter: ExpenseCategory?
    @State private var showBought = false
    @State private var pricePrompt: BlockRef?
    @State private var uncheckPrompt: BlockRef?
    @State private var addLine = ""
    @State private var scanItem: PhotosPickerItem?
    @State private var showScan = false
    @State private var receiptCard: ReceiptCard?
    @State private var showTidy = false
    @State private var handoff: HandoffPayload?
    @State private var aiShareMessage: String?
    @State private var aiLocked = false
    @State private var pasteBack: PasteBackItem?
    @State private var transcribeFile: TranscribeJob?
    @FocusState private var addLineFocused: Bool
    // 器材單
    @State private var gearFilter: String?
    @State private var showGearPick = false
    @State private var showGearLibrary = false

    struct BlockRef: Identifiable { let id: UUID }


    var body: some View {
        if note.isGone {
            Color.clear.onAppear { dismiss() }
        } else {
            editorBody
        }
    }

    private var editorBody: some View {
        NavigationStack {
            BlockEditorSurface(blocks: $blocks, isScript: note.isScript, allowSubpage: true, currentNoteID: note.id,
                               shopping: isShopping, hiddenIDs: hiddenIDs) {
                headerView
            } footer: {
                referencedBy
            }
            .environment(\.shoppingList, isShopping)
            .environment(\.noteAudioFile, blocks.first { $0.type == .audio }?.url)
            .environment(\.classNoteActions, ClassNoteActions(
                handoff: { handoff = Handoff.payload(note: note, title: title, blocks: blocks) },
                transcribe: { transcribeFile = TranscribeJob(file: $0) }))
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom) {
                if isShopping { addLineBar }
            }
            .overlay(alignment: .bottom) { ClassMiniPlayer() }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
        .sheet(isPresented: $showIconPicker) { IconPickerSheet { note.iconName = $0 } }
        .photosPicker(isPresented: $coverPhotoPicker, selection: $coverPhotoItem, matching: .images)
        .onChange(of: coverPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let name = PhotoStore.save(data: data) {
                    note.coverPhoto = name
                    note.coverStyle = "photo"
                }
                coverPhotoItem = nil
            }
        }
        // 打字時只改畫面；停 0.5 秒才寫進資料庫（並存備份草稿），不會每個字都重畫整個 App
        .onChange(of: blocks) { old, new in
            syncMoney(old, new)
            syncGear(old, new)
            scheduleSave()
        }
        .sheet(isPresented: $showGearPick) { GearPickSheet { addGear($0) } }
        .sheet(isPresented: $showGearLibrary) { GearLibraryView() }
        .sheet(item: $pricePrompt) { r in
            PriceEditSheet(block: blockBinding(r.id), title: "買了！花多少？")
        }
        .confirmationDialog("也刪掉那筆支出嗎？", isPresented: Binding(get: { uncheckPrompt != nil }, set: { if !$0 { uncheckPrompt = nil } }),
                            titleVisibility: .visible) {
            Button("刪掉支出", role: .destructive) {
                guard let id = uncheckPrompt?.id else { return }
                MoneyOps.delete(blocks.find(id)?.expenseID, in: context)
                blocks.mutate(id) { $0.expenseID = nil }
                uncheckPrompt = nil
            }
            Button("留著（真的有買）", role: .cancel) { uncheckPrompt = nil }
        } message: {
            Text("這一項取消勾選了。之前勾掉時記的那筆支出要一起刪掉嗎？")
        }
        .photosPicker(isPresented: $showScan, selection: $scanItem, matching: .images)
        .onChange(of: scanItem) { _, item in
            guard let item else { return }
            Task { await scanReceipt(item) }
        }
        .sheet(isPresented: $showTidy) {
            NoteTidySheet(text: ([title] + [blocks.filter { $0.type != .aiSummary }.plainText]).joined(separator: "\n") + (note.kindRaw == "pdf" ? "\n" + note.text : "")) { b in
                blocks.insert(b, at: 0)
            } onTitle: { t in
                title = t
            }
        }
        .sheet(item: $receiptCard) { c in
            ReceiptSheet(photo: c.photo, guess: c.guess, matches: c.matches, projectID: c.projectID) { e, ids in
                // 清單上和收據品項相同的行打勾（錢已經記在收據那一筆，不重記）
                guard !ids.isEmpty else { return }
                func walk(_ arr: inout [Block]) {
                    for i in arr.indices {
                        if ids.contains(arr[i].id) { arr[i].checked = true; arr[i].expenseID = e.id }
                        walk(&arr[i].children)
                    }
                }
                var bs = blocks
                walk(&bs)
                blocks = bs
            }
        }
        .onChange(of: title) { _, t in
            // 標題只能一行：按換行會讓第二行在下次打開時不見
            if t.contains("\n") { title = t.replacingOccurrences(of: "\n", with: " "); return }
            scheduleSave()
        }
        // 切到別的 App、鎖螢幕：馬上存（不等 0.5 秒），被系統關掉也不會掉字
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active, loaded, !deleted, !note.isGone else { return }
            saveTask?.cancel()
            DraftBackup.save(note.id, title: title, blocks: blocks)
            persist()
            try? context.save()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { checkPasteBack() }
        }
        .onDisappear {
            if let f = ClassAudioPlayer.shared.file, AudioStore.files(in: blocks).contains(f) { ClassAudioPlayer.shared.stop() }
            finish()
        }
        .sheet(item: $transcribeFile) { job in
            TranscribeSheet(file: job.file) { text in
                // 逐字稿放在錄音下面，收合起來（可搜尋）
                var t = Block(.toggle, text: "逐字稿（本機轉文字）")
                t.body = text
                t.collapsed = true
                blocks.removeAll { $0.type == .toggle && $0.text.hasPrefix("逐字稿") }
                blocks = PasteBackTarget.insertAtTop([t], into: blocks)
            }
        }
        .sheet(item: $shareURL) { ActivityView(items: [$0]) }
        .sheet(item: $handoff) { HandoffSheet(payload: $0) }
        .task {
            // 回來後才打開這則筆記：一樣問要不要貼回
            try? await Task.sleep(nanoseconds: 600_000_000)
            checkPasteBack()
        }
        .sheet(item: $pasteBack) { item in
            PasteBackSheet(record: item.record, text: item.text,
                           existingGear: Set(blocks.filter { $0.type == .gear }.map { $0.text.lowercased() })) { new in
                blocks.append(contentsOf: new)
            } onPrepend: { new in
                blocks = PasteBackTarget.insertAtTop(new, into: blocks)
            }
        }
        .alert(aiShareMessage ?? "", isPresented: Binding(get: { aiShareMessage != nil }, set: { if !$0 { aiShareMessage = nil } })) {
            Button("好") { aiShareMessage = nil }
        }
        .onAppear { aiLocked = MuseNoteShare.isLocked(note.id) }
        .alert("存成範本", isPresented: $savingTemplate) {
            TextField("範本名稱", text: $templateName)
            Button("取消", role: .cancel) {}
            Button("存起來") { saveAsTemplate() }
        } message: {
            Text("之後新增筆記時，可以從「我的」範本開始。")
        }
        .confirmationDialog("刪除這則筆記？（30 天內可在 設定 → 最近刪除 救回）", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("刪除", role: .destructive) {
                // 先關掉畫面，等後面的畫面不再讀這則筆記，才真的刪（避免讀到已刪資料閃退）
                deleted = true
                saveTask?.cancel()
                DraftBackup.clear(note.id)
                let n = note, ctx = context
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    NoteTrash.trash([n], in: ctx)
                }
            }
        }
    }

    // MARK: - 讀寫

    private func load() {
        guard !loaded else { return }
        loaded = true
        let lines = note.text.components(separatedBy: "\n")
        title = lines.first ?? ""
        // 沒有標題的筆記：text 只有內文，第一行不是標題（不然每次打開都會把內文第一行複製成標題）
        if note.hasBlocks, !note.text.isEmpty, note.text == note.blocks.plainText { title = "" }
        refs = ReferenceIndex.referencing(note, in: (try? context.fetch(FetchDescriptor<Note>())) ?? [])
        if let d = DraftBackup.load(note.id), d.savedAt > note.updatedAt.addingTimeInterval(1) {
            // 上次沒存進資料庫就中斷（例如當機）：用備份草稿救回來
            title = d.title
            blocks = d.blocks
            persist()
            try? context.save()
        } else if note.hasBlocks {
            blocks = note.blocks
        } else {
            let rest = lines.dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            var photos: [Block] = []
            if note.kindRaw != "url" {
                photos = note.photoFileNames.map { name in
                    var b = Block(.image)
                    b.photo = name
                    return b
                }
            }
            blocks = photos + rest.map { Block(.text, text: $0) }
        }
        parsedDate = note.isScript ? nil : DateParser.parse(dateSource, requireDay: true)?.date
    }

    private func persist() {
        guard loaded, !deleted else { return }
        note.blocks = blocks
        // 網址、PDF 筆記保留原本的種類（不然 PDF 會變成一般筆記、看不到原檔）
        if note.kindRaw != "url" && note.kindRaw != "pdf" {
            let names = blocks.filter { $0.type == .image }.compactMap { $0.photo }
            note.photoFileNames = names
            note.kindRaw = names.isEmpty ? "text" : "photo"
        }
        note.text = [title, blocks.plainText].filter { !$0.isEmpty }.joined(separator: "\n")
        note.updatedAt = Date()
        parsedDate = note.isScript ? nil : DateParser.parse(dateSource, requireDay: true)?.date
    }

    /// 找日期只看標題和前三行（內文深處的日期多半是在描述事情）。
    private var dateSource: String {
        ([title] + blocks.plainText.components(separatedBy: "\n").prefix(3)).joined(separator: "\n")
    }

    private func scheduleSave() {
        guard loaded, !deleted else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, !deleted, !note.isGone else { return }
            DraftBackup.save(note.id, title: title, blocks: blocks)
            persist()
            try? context.save()
        }
    }

    /// 換範本：已經寫的內容保留，接在新範本後面。
    private func applyTemplate(_ t: NoteTemplate) {
        let kept = blocks.filter { b in
            switch b.type {
            case .h1, .h2, .scene: return false
            case .text, .todo, .bullet, .callout, .action, .character, .dialogue, .transition, .toggle:
                return !b.text.trimmingCharacters(in: .whitespaces).isEmpty || !b.body.isEmpty
            default: return true
            }
        }
        var new = t.make()
        if !kept.isEmpty { new += [Block(.divider)] + kept }
        note.isScript = t.isScript
        if t.id != "blank" { note.iconName = t.icon }
        blocks = new
    }

    private func saveAsTemplate() {
        let name = templateName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        // 範本只留結構：勾選全部取消，圖片檔不放進範本（避免範本和筆記共用檔案）
        var copy = blocks.map { $0.fresh() }
        for i in copy.indices {
            copy[i].checked = false
            if copy[i].type == .image { copy[i].photo = nil }
        }
        copy.removeAll { $0.type == .image }
        let t = UserTemplate(name: name, icon: note.iconName ?? note.drawer.displayIcon, summary: "",
                             blocks: copy, isScript: note.isScript, drawerName: note.drawer?.name)
        context.insert(t)
        try? context.save()
    }

    /// 關閉編輯器：一律存起來，不再刪任何筆記（之前「沒內容就刪」會連帶造成閃退與內容不見）。
    private func finish() {
        guard !deleted, !note.isGone else { return }
        saveTask?.cancel()
        DraftBackup.save(note.id, title: title, blocks: blocks)
        persist()
        createTodoIfDated()
        do {
            try context.save()
            DraftBackup.clear(note.id)
        } catch {
            // 存失敗就留著備份草稿，下次打開會救回來
        }
        WidgetSync.refresh(context)
    }

    /// 內容裡出現日期，自動變待辦（只在離開編輯器時建立，避免打到一半抓錯）。
    private func createTodoIfDated() {
        // 劇本不自動變待辦；只看標題和前三行
        guard !note.convertedToTodo, !note.isScript,
              let p = DateParser.parse(dateSource, requireDay: true) else { return }
        let todo = TodoItem(title: String((title.isEmpty ? note.headline : title).prefix(40)), dueDate: p.date, hasTime: p.hasTime)
        todo.sourceNoteID = note.id
        context.insert(todo)
        note.dueDate = p.date
        note.convertedToTodo = true
    }

    // MARK: - 標題區

    private var headerView: some View {
        VStack(alignment: .leading, spacing: 14) {
            cover
            HStack(alignment: .top, spacing: 10) {
                Button { showIconPicker = true } label: {
                    IconView(ref: note.iconName ?? note.drawer.displayIcon, size: 40)
                }
                .buttonStyle(.plain)
                TextField("標題", text: $title, axis: .vertical)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("editor.title")
            }
            chips
            if hasGear {
                GearSummaryCard(lines: blocks.gearLines, filter: $gearFilter,
                                onLibrary: { showGearLibrary = true }, onKit: { showGearPick = true })
                // C4：問 AI 要帶什麼（帶入專案類型、拍攝日；地點、人數在半張裡填）
                Button {
                    persist()
                    var p = Handoff.payload(note: note, title: title, blocks: blocks)
                    p.scope = .project
                    p.gearMode = true
                    p.preselect = "gear"
                    p.content = "已經有的器材：" + blocks.gearLines.map(\.text).filter { !$0.isEmpty }.joined(separator: "、")
                    p.files = []
                    handoff = p
                } label: {
                    Label("問 AI 要帶什麼", systemImage: "sparkles")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("editor.askGear")
            }
            if isShopping {
                ListTotalsCard(totals: listTotals, budget: note.project?.budget, budgetSpent: projectSpent,
                               categories: listCategories, filter: $listFilter, showBought: $showBought,
                               onScan: { showScan = true })
            }
        }
    }

    private var coverBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [note.coverTint, note.coverTint.opacity(0.35)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            if note.coverStyle == "photo", let name = note.coverPhoto, let img = PhotoStore.load(name, thumb: false) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: 130)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            } else if note.coverStyle == "icon" {
                IconView(ref: note.iconName ?? note.drawer.displayIcon, size: 96)
            }
        }
    }

    /// 沒設封面就不畫那塊大色塊，只留一排按鈕，標題直接頂上去。
    private var hasCover: Bool { note.coverStyle != nil || note.coverColorKey != nil }

    private var cover: some View {
        Group {
            if hasCover { coverBackground } else { Color.clear }
        }
        .frame(height: hasCover ? 130 : 54)
        .overlay(alignment: .topLeading) {
            glassButton("chevron.left") { dismiss() }.padding(12)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 10) {
                if AIFeature.noteTidy.isOn {
                    glassButton("sparkles") { showTidy = true }
                        .accessibilityLabel("AI 整理")
                        .accessibilityIdentifier("editor.aiTidy")
                }
                Menu {
                    Menu {
                        ForEach(DrawerColor.allCases, id: \.rawValue) { c in
                            Button(c.rawValue) { note.coverColorKey = c.rawValue }
                        }
                        Button("跟著抽屜") { note.coverColorKey = nil }
                    } label: { Label("封面顏色", systemImage: "paintpalette") }
                    Menu {
                        Button { note.coverStyle = nil; note.coverColorKey = nil } label: { Label("不要封面", systemImage: "rectangle.slash") }
                        Button { note.coverStyle = "color" } label: { Label("純色", systemImage: "square.fill") }
                        Button { note.coverStyle = "icon" } label: { Label("大張圖示", systemImage: "face.smiling") }
                        Button { coverPhotoPicker = true } label: { Label("照片…", systemImage: "photo") }
                    } label: { Label("封面樣式", systemImage: "rectangle.on.rectangle") }
                    Button { showIconPicker = true } label: { Label("更換圖示", systemImage: "face.smiling") }
                    if note.iconName != nil {
                        Button { note.iconName = nil } label: { Label("圖示跟著抽屜", systemImage: "arrow.uturn.backward") }
                    }
                    Menu {
                        ForEach(NoteTemplate.all) { t in
                            Button(t.name) { applyTemplate(t) }
                        }
                        ForEach(userTemplates) { u in
                            if let t = NoteTemplate.resolve("u-\(u.id.uuidString)", user: userTemplates) {
                                Button(u.name) { applyTemplate(t) }
                            }
                        }
                    } label: { Label("換範本（內容保留）", systemImage: "rectangle.2.swap") }
                    Button {
                        persist()
                        shareURL = NoteExport.pdf(note)
                    } label: { Label("分享（PDF，含圖片）", systemImage: "square.and.arrow.up") }
                    Button {
                        persist()
                        handoff = Handoff.payload(note: note, title: title, blocks: blocks)
                    } label: { Label("交給 AI（Gemini／Muse…）", systemImage: "paperplane") }
                    if MuseSync.shared.isConnected {
                        Menu {
                            if !aiLocked {
                                Button {
                                    persist()
                                    Task {
                                        let err = await MuseNoteShare.shared.upload(note, context: context)
                                        aiShareMessage = err ?? "已傳給 Claude／Muse（7 天後自動刪）。回聊天說「看我剛剛傳的《\(note.headline)》」。"
                                    }
                                } label: { Label("現在傳給 Claude／Muse 看", systemImage: "eye") }
                            }
                            Button {
                                aiLocked.toggle()
                                MuseNoteShare.setLocked(note.id, aiLocked)
                            } label: {
                                Label(aiLocked ? "允許 AI 看這篇" : "不給 AI 看這篇", systemImage: aiLocked ? "lock.open" : "lock")
                            }
                        } label: { Label("讓 AI 看完整內容", systemImage: "eye") }
                    }
                    Button {
                        // 手動貼上：剪貼簿裡的 AI 整理直接放回這則（課堂筆記會抓作業與考試）
                        let text = UIPasteboard.general.string ?? ""
                        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        let isClass = blocks.contains { $0.type == .audio }
                        let rec = HandoffRecord(at: Date(), title: title.isEmpty ? note.headline : title, noteID: note.id,
                                                projectID: note.project?.id, gearMode: false, changeCount: -1,
                                                isClass: isClass ? true : nil)
                        pasteBack = PasteBackItem(record: rec, text: text)
                    } label: { Label("貼上 AI 整理", systemImage: "doc.on.clipboard") }
                    Button {
                        templateName = title
                        savingTemplate = true
                    } label: { Label("存成範本", systemImage: "square.on.square") }
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("刪除筆記", systemImage: "trash")
                    }
                } label: {
                    glassLabel("ellipsis")
                }
                Button {
                    dismiss()
                } label: {
                    Text("完成")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .background(Theme.accent, in: Capsule())
                }
            }
            .padding(12)
        }
    }

    private func glassButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glassLabel(icon) }
    }

    private func glassLabel(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .glass(Circle())
    }

    private var chips: some View {
        let progress = blocks.todoProgress
        let parsed = parsedDate.map { (date: $0, hasTime: false) }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(drawers) { d in
                        Button { note.drawer = d } label: { IconLabel(title: d.name, ref: d.icon) }
                    }
                    Button { note.drawer = nil } label: { Label("未分類", systemImage: "tray") }
                } label: {
                    chip(note.drawer.displayName, icon: note.drawer.displayIcon, color: note.drawer.tint)
                }
                Menu {
                    ForEach(allProjects.filter { !$0.finished }.sorted { $0.lastActivity > $1.lastActivity }) { p in
                        Button { note.project = p } label: { IconLabel(title: p.name, ref: p.icon) }
                    }
                    Button { note.project = nil } label: { Label("不放進專案", systemImage: "xmark") }
                } label: {
                    chip(note.project?.name ?? "專案", icon: note.project?.icon ?? "sf:folder",
                         color: note.project == nil ? Theme.secondary : Color.purple)
                }
                if let p = parsed {
                    chip(DateText.mdE(p.date), icon: "sf:calendar", color: .orange)
                }
                if progress.total > 0 {
                    chip("\(progress.done)/\(progress.total)", icon: "sf:checkmark.circle", color: Theme.accent)
                }
            }
        }
    }

    private func chip(_ text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 5) {
            IconView(ref: icon, size: 16)
            Text(text).font(.footnote.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(color.opacity(0.18), in: Capsule())
    }

    // MARK: - 購物清單（M1）

    /// 「要買」抽屜的筆記，或有任何一行填了價錢。
    private var isShopping: Bool {
        guard !note.isScript else { return false }
        return (note.drawer?.hasRole(.shopping) ?? false) || blocks.contains { $0.type == .todo && $0.price != nil }
    }

    private func lineCategory(_ b: Block) -> ExpenseCategory {
        b.categoryKey.flatMap(ExpenseCategory.init(rawValue:)) ?? ExpenseCategory.guess(b.text) ?? MoneyOps.defaultCategory(note)
    }

    private var listCategories: [ExpenseCategory] {
        let used = Set(blocks.filter { $0.type == .todo }.map(lineCategory))
        return ExpenseCategory.allCases.filter { used.contains($0) }
    }

    private var hiddenIDs: Set<UUID> {
        var out = Set<UUID>()
        if let f = gearFilter {
            out.formUnion(blocks.filter { $0.type == .gear && ($0.gear?.status ?? "need") != f }.map(\.id))
        }
        guard isShopping else { return out }
        return out.union(blocks.filter { b in
            guard b.type == .todo else { return false }
            if b.checked && !showBought { return true }
            if let f = listFilter, lineCategory(b) != f { return true }
            return false
        }.map(\.id))
    }

    private var listTotals: ListTotals {
        let ids = Set(blocks.flattened.compactMap(\.expenseID))
        var spent: [UUID: Int] = [:]
        for e in allExpenses where ids.contains(e.id) && !e.isGone { spent[e.id] = e.amount }
        return ListTotals.compute(blocks, spent: spent)
    }

    private var projectSpent: Int {
        guard let pid = note.project?.id else { return 0 }
        return allExpenses.filter { !$0.isGone && $0.projectID == pid && $0.countsAsSpending }.reduce(0) { $0 + $1.amount }
    }

    private func blockBinding(_ id: UUID) -> Binding<Block> {
        Binding(get: { blocks.find(id) ?? Block(.todo) }, set: { nb in blocks.mutate(id) { $0 = nb } })
    }

    /// 勾掉＝買了 → 記一筆支出；取消勾選 → 問要不要刪那筆；已買的改價錢 → 支出金額跟著改。
    private func syncMoney(_ old: [Block], _ new: [Block]) {
        guard loaded, !deleted, !note.isGone else { return }
        let before = Dictionary(old.flattened.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var links: [(UUID, UUID)] = []
        for b in new.flattened where b.type == .todo {
            guard let o = before[b.id] else { continue }
            if b.checked, b.expenseID == nil, (!o.checked || o.lineTotal == nil) {
                guard isShopping else { continue }
                if b.lineTotal != nil {
                    if let e = MoneyOps.recordPurchase(b, note: note, in: context) { links.append((b.id, e.id)) }
                } else if !o.checked {
                    pricePrompt = BlockRef(id: b.id)
                }
            } else if !b.checked, o.checked, b.expenseID != nil {
                uncheckPrompt = BlockRef(id: b.id)
            } else if b.checked, let eid = b.expenseID, b.lineTotal != o.lineTotal, let t = b.lineTotal,
                      let e = MoneyOps.expense(eid, in: context) {
                e.amount = t
            }
        }
        if !links.isEmpty {
            var bs = blocks
            for (bid, eid) in links { bs.mutate(bid) { $0.expenseID = eid } }
            blocks = bs
        }
    }

    /// 底部玻璃輸入列：打「SD卡 450 x2」或貼商品網址，加一項。
    private var addLineBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill").foregroundStyle(.green).font(.title3)
            TextField("加一項：SD卡 450 x2，或貼商品網址", text: $addLine)
                .focused($addLineFocused)
                .submitLabel(.done)
                .onSubmit(addFromBar)
                .accessibilityIdentifier("list.addLine")
            if !addLine.isEmpty {
                Button("加入", action: addFromBar).font(.subheadline.weight(.bold)).foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .glass(Capsule())
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    private func addFromBar() {
        let raw = addLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        addLine = ""
        if let u = LinkTools.firstURL(in: raw), u.absoluteString == raw {
            let b = Block(.todo, text: raw)
            let id = b.id
            insertLine(b)
            Task {
                let meta = await ProductMeta.fetch(u)
                blocks.mutate(id) { x in
                    if let t = meta.title { x.text = String(t.prefix(60)) + " " + raw }
                    if x.price == nil { x.price = meta.price }
                }
            }
            return
        }
        let r = MoneyParser.parseLine(raw)
        var b = Block(.todo, text: r.title.isEmpty ? raw : r.title)
        b.price = r.price
        b.qty = r.qty
        insertLine(b)
        addLineFocused = true
    }

    /// 加在最後一個勾選行後面（沒有就加在最後）。
    private func insertLine(_ b: Block) {
        if let last = blocks.lastIndex(where: { $0.type == .todo }) {
            // 最後一行是空的勾選行：直接填進去
            if blocks[last].text.isEmpty && blocks[last].price == nil {
                let keep = blocks[last].id
                blocks[last] = b
                blocks[last].id = keep
            } else {
                blocks.insert(b, at: last + 1)
            }
        } else {
            blocks.append(b)
        }
    }

    /// C2：交給 AI 之後回來，剪貼簿有新東西 → 問要不要放回這則。
    private func checkPasteBack() {
        guard pasteBack == nil, let r = Handoff.pending(noteID: note.id) else { return }
        let text = UIPasteboard.general.string ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        pasteBack = PasteBackItem(record: r, text: text)
    }

    /// 拍收據：文字辨識（＋本機 AI）抓店家、合計、日期、品項，和這張清單比對要不要順便打勾。
    private func scanReceipt(_ item: PhotosPickerItem) async {
        defer { scanItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        var r = await ReceiptReader.read(data)
        if r.guess.store.isEmpty { r.guess.store = title.isEmpty ? "收據" : title }
        if r.guess.category == .other { r.guess.category = MoneyOps.defaultCategory(note) }
        receiptCard = ReceiptCard(photo: r.photo, guess: r.guess,
                                  matches: ReceiptReader.matches(items: r.guess.items, blocks: blocks, noteID: note.id),
                                  projectID: note.project?.id)
    }

    // MARK: - 器材單（M2）

    private var hasGear: Bool { blocks.contains { $0.type == .gear } }

    private func syncGear(_ old: [Block], _ new: [Block]) {
        guard loaded, !deleted, !note.isGone, old.contains(where: { $0.type == .gear }) || hasGear else { return }
        let out = GearOps.sync(old: old, new: new, note: note, in: context)
        if out != new { blocks = out }
    }

    /// 帶入套組／器材：加在最後一個器材行後面。
    private func addGear(_ lines: [Block]) {
        guard !lines.isEmpty else { return }
        let existing = Set(blocks.gearLines.compactMap { $0.gear?.itemID })
        let fresh = lines.filter { $0.gear?.itemID == nil || !existing.contains($0.gear!.itemID!) }
        if let last = blocks.lastIndex(where: { $0.type == .gear }) {
            // 空白的器材行先用掉
            var rest = fresh
            var i = 0
            while i < blocks.count, !rest.isEmpty {
                if blocks[i].type == .gear, blocks[i].text.isEmpty, blocks[i].gear?.itemID == nil {
                    let keep = blocks[i].id
                    blocks[i] = rest.removeFirst()
                    blocks[i].id = keep
                }
                i += 1
            }
            let at = (blocks.lastIndex(where: { $0.type == .gear }) ?? last) + 1
            blocks.insert(contentsOf: rest, at: min(at, blocks.count))
        } else {
            blocks.append(contentsOf: fresh)
        }
    }

    // MARK: - 被哪些筆記引用

    @ViewBuilder
    private var referencedBy: some View {
        if !refs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("被這些筆記引用").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                ForEach(refs) { r in
                    Label(r.headline.isEmpty ? "（無標題）" : r.headline, systemImage: "arrow.turn.up.left")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

/// 子頁面編輯（只開一層）。
struct SubpageEditor: View {
    @Binding var block: Block

    var body: some View {
        BlockEditorSurface(blocks: $block.children, allowSubpage: false) {
            TextField("子頁面標題", text: $block.text, axis: .vertical)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
                .padding(.top, 8)
        } footer: {
            EmptyView()
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}
