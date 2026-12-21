import SwiftUI
import SwiftData
import PhotosUI
import UIKit

/// 首頁 D：大標題＋輸入框、彩色週條、當天的事（左右滑卡片）、今天翻到一則、抽屜（像專輯封面）。
struct TodayView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TodoItem.createdAt) private var todos: [TodoItem]
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]
    @Query(sort: \Project.createdAt, order: .reverse) private var projects: [Project]
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]

    @State private var selectedDay = Calendar.current.startOfDay(for: Date())
    @State private var input = ""
    @State private var toast: Toast?
    @State private var detailNote: Note?
    @State private var detailTodo: TodoItem?
    @State private var editingNote: Note?
    @State private var showSettings = false
    @State private var showSearch = false
    @FocusState private var inputFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var clipboardPending = false
    @State private var spendGuess: MoneyParser.Spend?
    @State private var spendDismissedFor = ""
    @State private var editSpend: ExpenseDraft?
    @State private var showSpend = false
    @State private var splitCard: SplitCard?
    @State private var receiptCard: ReceiptCard?
    @State private var receiptPicker = false
    @State private var receiptItem: PhotosPickerItem?
    @State private var notePicker = false
    @State private var foregroundBusy = false
    @State private var aiPaste: HandoffRecord?
    @State private var pasteBack: PasteBackItem?
    @State private var overdueExpanded = false
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var muse = MuseSync.shared
    @ObservedObject private var desktop = DesktopSync.shared
    @ObservedObject private var noteShare = MuseNoteShare.shared

    /// 讀 activityTick 讓 Muse 有新動作、復原、收起時重畫。
    private var museHasRecent: Bool {
        _ = muse.activityTick
        return !MuseActivity.visible().isEmpty
    }

    /// AI 送來、等你按確認的修改。
    private var museHasPending: Bool {
        _ = muse.activityTick
        return !MuseConfirm.load().isEmpty
    }

    private static let clipKey = "lazytodo.lastClipCount"
    private static let topID = "today.top"

    struct SplitCard: Identifiable {
        let id = UUID()
        var original: String
        var drafts: [SplitDraft]
    }

    struct Toast: Identifiable {
        let id = UUID()
        var text: String
        var note: Note?
    }

    private var cal: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                        .id(Self.topID)
                    overdueSection
                    ClassActiveBanner { ClassRecorder.shared.open() }
                    if MuseNoteShareCard.visible(noteShare) { MuseNoteShareCard() }
                    if museHasPending { MuseConfirmCard() }
                    if desktop.showDeleteCard { DesktopDeleteCard() }
                    if museHasRecent { MuseRecentCard() }
                    if let w = Persistence.warning {
                        Label(w, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    if let g = spendGuess { spendChip(g) }
                    inputBar
                    if let r = aiPaste { aiPasteBanner(r) } else if clipboardPending { clipboardBanner }
                    if let toast { toastView(toast) }
                    WeeklyReviewCard()
                    weekStrip
                    todoSection
                    projectDaySection
                    spendCard
                    activeProjectsRow
                    discoverSection
                    drawerSection
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: router.inboxTick) { _, _ in
                // lazytodo://inbox：收掉今日頁開著的畫面，捲回最上面（待確認／剛匯入卡在這）
                detailNote = nil; detailTodo = nil; showSettings = false; showSearch = false
                inputFocused = false
                withAnimation { scroller.scrollTo(Self.topID, anchor: .top) }
            }
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $detailNote) { note in
            NoteDetailSheet(note: note)
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showSearch) { SearchAllView() }
        .sheet(item: $detailTodo) { TodoDetailSheet(todo: $0) }
        .sheet(isPresented: $showSpend) { SpendView() }
        .sheet(item: $splitCard) { card in
            SmartSplitSheet(original: card.original, drafts: card.drafts) { result in
                if let result { showPlainToast(result) } else { saveText(card.original) }
            }
        }
        .sheet(item: $receiptCard) { c in
            ReceiptSheet(photo: c.photo, guess: c.guess, matches: c.matches, projectID: c.projectID) { e, ids in
                ReceiptReader.tick(ids, expense: e.id, in: notes, ctx: context)
                showMoneyToast(e)
            }
        }
        .photosPicker(isPresented: $notePicker, selection: $photoItems, maxSelectionCount: 4, matching: .images)
        .photosPicker(isPresented: $receiptPicker, selection: $receiptItem, matching: .images)
        .onChange(of: receiptItem) { _, item in
            guard let item else { return }
            receiptItem = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self) else { return }
                toast = Toast(text: "讀收據中…", note: nil)
                let r = await ReceiptReader.read(data)
                toast = nil
                openReceipt(r.guess, photo: r.photo)
            }
        }
        .sheet(item: $pasteBack) { item in
            PasteBackSheet(record: item.record, text: item.text,
                           existingGear: PasteBackTarget.existingGear(noteID: item.record.noteID, in: context)) { blocks in
                PasteBackTarget.append(blocks, record: item.record, in: context)
                showPlainToast("放進《\(item.record.title)》了")
            } onPrepend: { blocks in
                PasteBackTarget.append(blocks, record: item.record, atTop: true, in: context)
                showPlainToast("放進《\(item.record.title)》了")
            }
        }
        .sheet(item: $editSpend) { d in
            ExpenseEditSheet(initial: d) { e in
                input = ""
                spendGuess = nil
                showMoneyToast(e)
            }
        }
        .onChange(of: input) { _, t in
            let g = t == spendDismissedFor ? nil : MoneyParser.detectExpense(t)
            if g != spendGuess { spendGuess = g }
        }
        .fullScreenCover(item: $editingNote) { NoteEditorView(note: $0) }
        .onAppear(perform: checkClipboard)
        .onChange(of: router.quickTick) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { inputFocused = true }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                checkClipboard()
                Task { await afterForeground() }
            }
        }
        .task { await afterForeground() }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotos(items) }
        }
    }

    // MARK: - 標題與輸入

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Button { router.tab = AppRouter.calendar } label: {
                    HStack(spacing: 4) {
                        Text(DateText.mdE(Date()))
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                }
                .buttonStyle(.plain)
                Text("今天")
                    .font(.system(size: 38, weight: .bold))
                    .foregroundStyle(.white)
            }
            Spacer()
            Button { ClassRecorder.shared.open() } label: {
                Image(systemName: "graduationcap.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 40, height: 40)
                    .glass(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("上課")
            .accessibilityIdentifier("today.class")
            Button { showSearch = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 40, height: 40)
                    .glass(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜尋全部")
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 40, height: 40)
                    .glass(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("設定")
        }
        .padding(.top, 12)
    }

    private var trimmedInput: String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Menu {
                Button { notePicker = true } label: { Label("截圖、照片存成筆記", systemImage: "photo") }
                Button { receiptPicker = true } label: { Label("收據／付款截圖記一筆", systemImage: "doc.text.viewfinder") }
            } label: {
                Image(systemName: "photo")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 32, height: 34)
            }
            .accessibilityIdentifier("today.photoMenu")
            if AIFeature.voice.isOn {
                MicButton(liveText: $input) { t in
                    input = t
                    inputFocused = true
                }
            }
            TextField("丟進來：想法、網址、「週五交報告」", text: $input, axis: .vertical)
                .lineLimit(1...5)
                .focused($inputFocused)
                .padding(.vertical, 4)
                .accessibilityIdentifier("today.input")
            Button(action: submit) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(trimmedInput.isEmpty ? Theme.tertiary : Color.orange)
            }
            .disabled(trimmedInput.isEmpty)
            .accessibilityIdentifier("today.send")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func submit() {
        let text = input
        input = ""
        inputFocused = false
        // 看起來是支出（輸入框上方出現了「看起來是支出」膠囊）：記一筆，不存成筆記
        if let g = spendGuess {
            spendGuess = nil
            let e = MoneyOps.add(amount: g.amount, title: g.title, category: g.category, in: context)
            showMoneyToast(e)
            return
        }
        // B1：一句話可能有好幾件事 → 問本機 AI 拆開，給確認卡；簡單句照舊直接存
        if SmartSplit.needsModel(text), let engine = LocalAI.engine(for: .smartInput) {
            toast = Toast(text: "AI 看看這句有幾件事…", note: nil)
            Task {
                let items = (try? await engine.splitInput(text)) ?? []
                let drafts = SmartSplit.resolve(items)
                toast = nil
                if drafts.count >= 2 {
                    splitCard = SplitCard(original: text, drafts: drafts)
                } else {
                    saveText(text)
                }
            }
            return
        }
        saveText(text)
    }

    /// 回前景：分享選單丟進來的收據 → 確認頁；剛收進來沒分類的筆記 → 問 AI 補猜。
    private func afterForeground() async {
        guard !foregroundBusy else { return }
        foregroundBusy = true
        defer { foregroundBusy = false }
        if receiptCard == nil, let name = PendingReceipts.popFirst() {
            toast = Toast(text: "讀收據中…", note: nil)
            if let g = await ReceiptReader.read(photo: name) {
                toast = nil
                openReceipt(g, photo: name)
                return
            }
            toast = nil
        }
        if let hit = await DrawerAI.sweep(in: context) {
            let t = Toast(text: "幫你把「\(hit.0.headline.prefix(12))」放到「\(hit.1.name)」", note: hit.0)
            toast = t
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if toast?.id == t.id { toast = nil }
        }
    }

    private func openReceipt(_ g: ReceiptGuess, photo: String?) {
        let buy = notes.filter { $0.drawer?.hasRole(.shopping) ?? false }
        receiptCard = ReceiptCard(photo: photo, guess: g, matches: ReceiptReader.matches(items: g.items, in: buy), projectID: nil)
    }

    private func showPlainToast(_ text: String) {
        WidgetSync.refresh(context)
        let t = Toast(text: text, note: nil)
        toast = t
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if toast?.id == t.id { toast = nil }
        }
    }

    private func showMoneyToast(_ e: Expense) {
        let t = Toast(text: "記了一筆 \(e.title) \(MoneyText.amount(e.amount))・\(e.category.name)", note: nil)
        toast = t
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if toast?.id == t.id { toast = nil }
        }
    }

    /// 輸入框上方：「看起來是支出：咖啡 $65・吃的・改」。按送出才記；按 ✕ 當一般筆記。
    private func spendChip(_ g: MoneyParser.Spend) -> some View {
        HStack(spacing: 8) {
            IconView(ref: g.category.icon, size: 20)
            Text("看起來是支出：\(g.title) \(MoneyText.amount(g.amount))・\(g.category.name)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button("改") {
                var d = ExpenseDraft()
                d.amount = g.amount; d.title = g.title; d.category = g.category
                editSpend = d
            }
            .font(.footnote.weight(.bold))
            .foregroundStyle(.orange)
            Button {
                spendDismissedFor = input
                spendGuess = nil
            } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Theme.secondary)
            }
            .accessibilityLabel("不是支出")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.green.opacity(0.18), in: Capsule())
        .accessibilityIdentifier("today.spendChip")
    }

    // MARK: - 本月花費小卡

    @ViewBuilder
    private var spendCard: some View {
        let budget = MoneySettings.monthlyBudget
        let range = SpendStats.monthRange(Date())
        let month = expenses.filter { !$0.isGone && $0.date >= range.start && $0.date < range.end }
        if budget > 0 || !expenses.isEmpty {
            let spent = MoneyOps.spent(month)
            Button { showSpend = true } label: {
                HStack(spacing: 12) {
                    IconView(ref: IconRef.emoji("money_bag"), size: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("這個月花了 \(MoneyText.amount(spent))")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        if budget > 0 {
                            let left = budget - spent
                            Text(left >= 0 ? "還剩 \(MoneyText.amount(left))" : "超出 \(MoneyText.amount(-left))")
                                .font(.caption).foregroundStyle(left >= 0 ? Theme.secondary : .red)
                        } else {
                            Text("點這裡看花費、設預算").font(.caption).foregroundStyle(Theme.secondary)
                        }
                    }
                    Spacer()
                    if budget > 0 {
                        ProgressView(value: min(1, Double(spent) / Double(budget)))
                            .tint(spent > budget ? .red : .green)
                            .frame(width: 60)
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.tertiary)
                }
                .padding(14)
                .cardStyle(tint: .green)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.spendCard")
        }
    }

    private func saveText(_ raw: String) {
        let outcome = Capture.save(text: raw, in: context)
        WidgetSync.refresh(context)
        showToast(for: outcome)
        if let note = outcome.note, note.kindRaw == "url" {
            Task {
                await Capture.enrich(note, in: context)
                await refineDrawer(note)
            }
        } else if let note = outcome.note {
            Task { await refineDrawer(note) }
        }
    }

    /// B3：關鍵字沒把握 → 問 AI；換了抽屜就提示（可以按「改抽屜」）。
    private func refineDrawer(_ note: Note) async {
        guard let d = await DrawerAI.refine(note, in: context) else { return }
        let t = Toast(text: "幫你放到「\(d.name)」", note: note)
        toast = t
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        if toast?.id == t.id { toast = nil }
    }

    private func showToast(for outcome: CaptureOutcome) {
        var text = ""
        if let todo = outcome.todo, let due = todo.dueDate {
            text = "已加入待辦・\(DateText.relative(due))"
            if let note = outcome.note { text += "，並存進「\(note.drawer.displayName)」" }
        } else if let note = outcome.note {
            text = "已存進「\(note.drawer.displayName)」"
        }
        guard !text.isEmpty else { return }
        let t = Toast(text: text, note: outcome.note)
        toast = t
        Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if toast?.id == t.id { toast = nil }
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        var datas: [Data] = []
        for item in items {
            if let d = try? await item.loadTransferable(type: Data.self) { datas.append(d) }
        }
        photoItems = []
        guard !datas.isEmpty else { return }
        toast = Toast(text: "辨識截圖文字中…", note: nil)
        let outcome = await Capture.savePhotos(datas, in: context)
        WidgetSync.refresh(context)
        showToast(for: outcome)
    }

    // MARK: - 剪貼簿：開 App 時問要不要存剛剛複製的

    private func checkClipboard() {
        // C2：剛「交給 AI」→ 複製回來的多半是 AI 回覆
        aiPaste = Handoff.pending()
        let pb = UIPasteboard.general
        let last = UserDefaults.standard.integer(forKey: Self.clipKey)
        if pb.changeCount != last && (pb.hasStrings || pb.hasURLs) { clipboardPending = true }
    }

    private func dismissClipboard(save: Bool) {
        let pb = UIPasteboard.general
        UserDefaults.standard.set(pb.changeCount, forKey: Self.clipKey)
        clipboardPending = false
        guard save else { return }
        let text = pb.string ?? pb.url?.absoluteString ?? ""
        if !text.isEmpty { saveText(text) }
    }

    private func aiPasteBanner(_ r: HandoffRecord) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(.orange)
            Text("AI 的回覆回來了？放進《\(r.title)》").font(.footnote).foregroundStyle(.white).lineLimit(2)
            Spacer(minLength: 0)
            Button("略過") {
                Handoff.markHandled()
                UserDefaults.standard.set(UIPasteboard.general.changeCount, forKey: Self.clipKey)
                aiPaste = nil
                clipboardPending = false
            }
            .font(.footnote).foregroundStyle(Theme.secondary)
            Button("看看") {
                aiPaste = nil
                clipboardPending = false
                UserDefaults.standard.set(UIPasteboard.general.changeCount, forKey: Self.clipKey)
                guard let rec = Handoff.pending() else { return }
                let text = UIPasteboard.general.string ?? ""
                if !text.isEmpty { pasteBack = PasteBackItem(record: rec, text: text) }
            }
            .font(.footnote.weight(.bold)).foregroundStyle(.orange)
            .accessibilityIdentifier("today.aiPaste")
        }
        .padding(12)
        .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var clipboardBanner: some View {
        HStack(spacing: 10) {
            IconView(ref: IconRef.emoji("clipboard"), size: 26)
            Text("要存剛剛複製的內容嗎？").font(.footnote).foregroundStyle(.white)
            Spacer(minLength: 0)
            Button("略過") { dismissClipboard(save: false) }
                .font(.footnote).foregroundStyle(Theme.secondary)
            Button("存起來") { dismissClipboard(save: true) }
                .font(.footnote.weight(.bold)).foregroundStyle(.orange)
        }
        .padding(12)
        .background(Theme.card2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func toastView(_ t: Toast) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(t.text).font(.footnote).foregroundStyle(.white)
            Spacer(minLength: 0)
            if let note = t.note {
                Menu {
                    ForEach(drawers) { d in
                        Button {
                            note.drawer = d
                            try? context.save()
                            toast = Toast(text: "已改放「\(d.name)」", note: note)
                        } label: {
                            IconLabel(title: d.name, ref: d.icon)
                        }
                    }
                } label: {
                    Text("改抽屜").font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                }
            }
        }
        .padding(12)
        .background(Theme.card2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 週條

    private var weekDays: [Date] {
        let today = cal.startOfDay(for: Date())
        guard let start = cal.dateInterval(of: .weekOfYear, for: today)?.start else { return [] }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    private var weekStrip: some View {
        HStack(spacing: 8) {
            ForEach(Array(weekDays.enumerated()), id: \.offset) { _, day in
                let selected = cal.isDate(day, inSameDayAs: selectedDay)
                let isToday = cal.isDateInToday(day)
                let count = todos.filter { t in
                    guard let d = t.dueDate, !t.isDone else { return false }
                    return cal.isDate(d, inSameDayAs: day)
                }.count + dayMilestones(day).count + dayDeadlines(day).count
                Button {
                    selectedDay = day
                } label: {
                    VStack(spacing: 6) {
                        Text(weekdayLabel(day))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.secondary)
                        Text("\(cal.component(.day, from: day))")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(isToday ? Color.orange : .white)
                        // 忙碌條：這天有幾件事（0～3 格亮橘）
                        HStack(spacing: 2) {
                            ForEach(0..<3, id: \.self) { i in
                                Capsule()
                                    .fill(i < count ? Color.orange : Color.white.opacity(0.15))
                                    .frame(width: 6, height: 3)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(selected ? 0.12 : 0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isToday ? Color.orange : Color.white.opacity(selected ? 0.35 : 0.1), lineWidth: isToday ? 1.5 : 0.5)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func weekdayLabel(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hant_TW")
        f.dateFormat = "EEEEE"
        return f.string(from: date)
    }

    // MARK: - 當天的事

    private var dayTodos: [TodoItem] {
        let isToday = cal.isDateInToday(selectedDay)
        return todos.filter { t in
            guard let d = t.dueDate else { return isToday && !t.isDone }
            if cal.isDate(d, inSameDayAs: selectedDay) { return true }
            return isToday && d < selectedDay && !t.isDone // 過期未完成的留在今天
        }
        // 沒完成的排前面、已完成（劃掉）的排最後；同一組內照時間
        .sorted { a, b in
            if a.isDone != b.isDone { return !a.isDone }
            return (a.dueDate ?? .distantPast) < (b.dueDate ?? .distantPast)
        }
    }

    private var todoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(cal.isDateInToday(selectedDay) ? "今天的事" : "\(DateText.md(selectedDay)) 的事")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)

            if dayTodos.isEmpty {
                HStack(spacing: 14) {
                    IconView(ref: IconRef.emoji("couch"), size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(cal.isDateInToday(selectedDay) ? "今天沒事，可以耍廢" : "這天沒有待辦")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text("輸入「週五交報告」這類句子，會自動排進來。")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(dayTodos) { todo in
                            TodoCard(todo: todo) {
                                toggle(todo)
                            } onDelete: {
                                TodoOps.delete(todo, in: context)
                            }
                            .onTapGesture { detailTodo = todo }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 專案：當天的里程碑、期限，與進行中的專案

    private func dayMilestones(_ day: Date) -> [Milestone] {
        projects.filter { !$0.finished }.flatMap { $0.liveMilestones }
            .filter { !$0.done && cal.isDate($0.date, inSameDayAs: day) }
            .sorted { $0.date < $1.date }
    }

    private func dayDeadlines(_ day: Date) -> [Project] {
        projects.filter { p in
            guard !p.finished, let d = p.deadline else { return false }
            return cal.isDate(d, inSameDayAs: day)
        }
    }

    @ViewBuilder private var projectDaySection: some View {
        // 今天到期、已在最上方「逾期未完成」區塊的里程碑，這裡不再重複列
        let shown = Set(overdueMilestones.map(\.id))
        let ms = dayMilestones(selectedDay).filter { !shown.contains($0.id) }
        let dls = dayDeadlines(selectedDay)
        if !ms.isEmpty || !dls.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("專案").font(.title3.weight(.bold)).foregroundStyle(.white)
                ForEach(dls) { p in
                    NavigationLink { ProjectDetailView(project: p) } label: {
                        HStack(spacing: 12) {
                            IconView(ref: p.icon, size: 34)
                            Text("\(p.name) \(p.deadlineLabel)").font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "flag.fill").foregroundStyle(.orange)
                        }
                        .padding(14)
                        .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                ForEach(ms) { m in
                    if let p = m.project {
                        NavigationLink { ProjectDetailView(project: p) } label: {
                            HStack(spacing: 12) {
                                IconView(ref: m.icon, size: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.title).font(.subheadline.weight(.semibold))
                                    Text(p.name + (m.tentative ? "・暫訂" : "")).font(.caption).foregroundStyle(Theme.secondary)
                                }
                                Spacer()
                            }
                            .padding(14)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 逾期未完成（只算開了逾期提醒的專案）

    private var overdueMilestones: [Milestone] {
        let now = Date()
        return projects.flatMap { $0.dueMilestones(now: now) }
    }

    @ViewBuilder private var overdueSection: some View {
        let ms = overdueMilestones
        let v = OverdueList.visible(ms, expanded: overdueExpanded)
        if !ms.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("逾期未完成").font(.title3.weight(.bold)).foregroundStyle(.white)
                    Text("\(ms.count)")
                        .font(.caption.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Color.red, in: Capsule())
                }
                ForEach(v.shown) { m in overdueRow(m) }
                if OverdueList.canCollapse(ms) {
                    Button {
                        withAnimation { overdueExpanded.toggle() }
                    } label: {
                        Label(overdueExpanded ? "收起" : "還有 \(v.hidden) 個",
                              systemImage: overdueExpanded ? "chevron.up" : "chevron.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .animation(.default, value: v.shown.map(\.id))
        }
    }

    private func overdueRow(_ m: Milestone) -> some View {
        let days = m.overdueDays() ?? 0
        return HStack(spacing: 12) {
            NavigationLink {
                if let p = m.project { ProjectDetailView(project: p) }
            } label: {
                HStack(spacing: 12) {
                    IconView(ref: m.icon, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        HStack(spacing: 6) {
                            Text(m.project?.name ?? "").foregroundStyle(Theme.secondary).lineLimit(1)
                            Text(days > 0 ? "逾期 \(days) 天" : "今天到期")
                                .fontWeight(.semibold)
                                .foregroundStyle(days > 0 ? Color.red : Color.orange)
                        }
                        .font(.caption)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { completeMilestone(m) } label: {
                Text("完成")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(days > 0 ? Color.red.opacity(0.18) : Color.orange.opacity(0.18),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func completeMilestone(_ m: Milestone) {
        guard !m.isGone else { return }
        m.done = true
        m.doneAt = Date()
        try? context.save()
        WidgetSync.refresh(context)
        Task { await ReviewScheduler.reschedule(context) }
    }

    @ViewBuilder private var activeProjectsRow: some View {
        let active = projects.filter { !$0.finished }
        if !active.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("進行中的專案").font(.title3.weight(.bold)).foregroundStyle(.white)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(active) { p in
                            NavigationLink { ProjectDetailView(project: p) } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    IconView(ref: p.icon, size: 36)
                                    Text(p.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    ProgressView(value: p.progress).tint(Theme.accent)
                                    if let d = p.daysToDeadline {
                                        Text(d >= 0 ? "還有 \(d) 天" : "已過 \(-d) 天")
                                            .font(.caption).foregroundStyle(d <= 7 ? Color.orange : Theme.secondary)
                                    }
                                }
                                .frame(width: 150, alignment: .leading)
                                .padding(14)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func toggle(_ todo: TodoItem) {
        TodoOps.setDone(todo, !todo.isDone, in: context)
    }

    // MARK: - 今天翻到一則

    /// 每天固定翻同一則：舊的優先（超過一天的），沒有就用全部。
    private var dailyPick: Note? {
        let cal = Calendar.current
        let old = notes.filter { !$0.archived && !cal.isDateInToday($0.createdAt) }
        let pool = old.isEmpty ? notes.filter { !$0.archived } : old
        guard !pool.isEmpty else { return nil }
        let dayNumber = cal.ordinality(of: .day, in: .era, for: Date()) ?? 0
        return pool[dayNumber % pool.count]
    }

    @ViewBuilder
    private var discoverSection: some View {
        if let pick = dailyPick {
            VStack(alignment: .leading, spacing: 10) {
                Text("今天翻到一則")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Button {
                    if pick.kindRaw == "url" || pick.kindRaw == "pdf" { detailNote = pick } else { editingNote = pick }
                } label: {
                    NoteCard(note: pick)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 抽屜

    private var drawerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("抽屜")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(drawers) { d in
                        NavigationLink {
                            DrawerDetailView(drawer: d)
                        } label: {
                            DrawerTile(drawer: d)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct TodoCard: View {
    let todo: TodoItem
    let onToggle: () -> Void
    let onDelete: () -> Void

    var body: some View {
        if todo.isGone { EmptyView() } else { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let d = todo.dueDate {
                    Text(todo.hasTime ? DateText.time(d) : DateText.relative(d))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(overdue ? Color.red : Theme.secondary)
                }
                Spacer()
                Button(action: onToggle) {
                    Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(todo.isDone ? Color.green : Theme.secondary)
                }
                .buttonStyle(.plain)
            }
            Text(todo.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(todo.isDone ? Theme.tertiary : .white)
                .strikethrough(todo.isDone)
                .lineLimit(4)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(width: 160, height: 120, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contextMenu {
            Button(action: onToggle) { Label(todo.isDone ? "取消完成" : "完成", systemImage: "checkmark.circle") }
            Button(role: .destructive, action: onDelete) { Label("刪除", systemImage: "trash") }
        }
    }

    private var overdue: Bool {
        guard let d = todo.dueDate, !todo.isDone else { return false }
        return d < Calendar.current.startOfDay(for: Date())
    }
}
