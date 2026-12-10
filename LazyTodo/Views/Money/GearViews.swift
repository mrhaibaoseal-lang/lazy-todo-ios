import SwiftUI
import SwiftData

// MARK: - 器材單一行的小元件

/// 狀態鈕：要帶 → 已裝箱 → 收工帶回。
struct GearStatusButton: View {
    @Binding var block: Block

    private var status: String { block.gear?.status ?? "need" }

    var body: some View {
        Button {
            var g = block.gear ?? GearInfo()
            g.status = status == "need" ? "packed" : (status == "packed" ? "back" : "need")
            block.gear = g
        } label: {
            Image(systemName: status == "packed" ? "shippingbox.fill" : (status == "back" ? "checkmark.circle.fill" : "circle"))
                .font(.title3)
                .foregroundStyle(status == "packed" ? Color.orange : (status == "back" ? Color.green : Theme.secondary))
                .frame(width: 26)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("gear.status")
        .accessibilityLabel(status == "packed" ? "已裝箱" : (status == "back" ? "已帶回" : "要帶"))
    }
}

/// 右邊的標籤：自己／借／租／要買（點了改）＋詳細。
struct GearTagMenu: View {
    @Binding var block: Block
    var onDetail: () -> Void

    private var g: GearInfo { block.gear ?? GearInfo() }

    private var color: Color {
        switch g.ownership {
        case "borrow": return .teal
        case "rent": return .purple
        case "buy": return .orange
        default: return Theme.secondary
        }
    }

    var body: some View {
        Menu {
            ForEach(["own", "borrow", "rent", "buy"], id: \.self) { o in
                Button {
                    var x = g
                    x.ownership = o
                    block.gear = x
                    if o != "own" { onDetail() }
                } label: {
                    if g.ownership == o { Label(GearInfo.ownershipName(o), systemImage: "checkmark") } else { Text(GearInfo.ownershipName(o)) }
                }
            }
            Divider()
            Button(action: onDetail) { Label("詳細（借租、押金、歸還日）", systemImage: "slider.horizontal.3") }
        } label: {
            HStack(spacing: 3) {
                Text(GearInfo.ownershipName(g.ownership))
                if g.ownership == "rent", g.rentTotal > 0 { Text(MoneyText.amount(g.rentTotal)).monospacedDigit() }
                if g.isBorrowedOrRented, g.returned { Image(systemName: "checkmark") }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.18), in: Capsule())
        }
        .accessibilityIdentifier("gear.tag")
    }
}

// MARK: - 器材詳細

struct GearEditSheet: View {
    @Binding var block: Block
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var g = GearInfo()
    @State private var name = ""
    @State private var rentText = ""
    @State private var depositText = ""
    @State private var hasReturnDate = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("器材名稱", text: $name)
                    Picker("分組", selection: $g.group) {
                        ForEach(GearGroup.all, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("來源", selection: $g.ownership) {
                        ForEach(["own", "borrow", "rent", "buy"], id: \.self) { Text(GearInfo.ownershipName($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("狀態", selection: $g.status) {
                        Text("要帶").tag("need"); Text("已裝箱").tag("packed"); Text("帶回了").tag("back")
                    }
                    .pickerStyle(.segmented)
                }

                if g.isBorrowedOrRented {
                    Section {
                        TextField(g.ownership == "rent" ? "哪家租的" : "跟誰借", text: $g.lender)
                        if g.ownership == "rent" {
                            HStack {
                                Text("一天租金 $")
                                TextField("0", text: $rentText).keyboardType(.numberPad)
                            }
                            Stepper("租 \(g.rentDays) 天", value: $g.rentDays, in: 1...60)
                            if let r = Int(rentText), r > 0 {
                                Text("租金 \(MoneyText.amount(r * g.rentDays))，會自動記成「器材租借」支出")
                                    .font(.caption).foregroundStyle(Theme.secondary)
                            }
                        }
                        HStack {
                            Text("押金 $")
                            TextField("0（沒有就空著）", text: $depositText).keyboardType(.numberPad)
                        }
                        Toggle("要還的日期", isOn: $hasReturnDate)
                        if hasReturnDate {
                            DatePicker("歸還日", selection: Binding(get: { g.returnDate ?? defaultReturn }, set: { g.returnDate = $0 }),
                                       displayedComponents: .date)
                        }
                        Toggle("已歸還", isOn: $g.returned)
                    } header: {
                        Text(g.ownership == "rent" ? "租" : "借")
                    } footer: {
                        Text("有歸還日會自動變成一件待辦（帶提醒），按「已歸還」待辦就完成、押金標成已退回。")
                    }
                }

                Section {
                    if g.ownership == "buy" {
                        Button {
                            _ = GearOps.addToShopping(name.isEmpty ? "器材" : name, in: context)
                            message = "已加到「要買」抽屜的「要買的器材」"
                        } label: { Label("加到要買清單", systemImage: "cart.badge.plus") }
                    }
                    if g.itemID == nil {
                        Button {
                            commit()
                            let item = GearOps.saveToLibrary(block, in: context)
                            g.itemID = item.id
                            block.gear = g
                            message = "已存進器材庫，下次可以直接帶入"
                        } label: { Label("存進器材庫", systemImage: "archivebox") }
                    }
                }
                if let m = message {
                    Text(m).font(.footnote).foregroundStyle(.green)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("器材")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("好") { commit(); dismiss() }.bold()
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            g = block.gear ?? GearInfo()
            if g.group.isEmpty { g.group = GearGroup.guess(block.text) }
            name = block.text
            rentText = g.rentPerDay > 0 ? "\(g.rentPerDay)" : ""
            depositText = g.deposit > 0 ? "\(g.deposit)" : ""
            hasReturnDate = g.returnDate != nil
        }
    }

    private var defaultReturn: Date {
        Calendar.current.date(byAdding: .day, value: 3, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }

    private func commit() {
        g.rentPerDay = Int(rentText.filter(\.isNumber)) ?? 0
        g.deposit = Int(depositText.filter(\.isNumber)) ?? 0
        if hasReturnDate { if g.returnDate == nil { g.returnDate = defaultReturn } } else { g.returnDate = nil }
        if g.returned && g.status == "need" { g.status = "back" }
        block.text = name
        block.gear = g
    }
}

// MARK: - 器材單摘要卡（筆記上方）

struct GearSummaryCard: View {
    let lines: [Block]
    @Binding var filter: String?
    var onLibrary: () -> Void
    var onKit: () -> Void

    private func count(_ s: String) -> Int { lines.filter { ($0.gear?.status ?? "need") == s }.count }

    var body: some View {
        let borrowed = lines.filter { ($0.gear ?? GearInfo()).isBorrowedOrRented && !($0.gear?.returned ?? false) }
        let rent = borrowed.reduce(0) { $0 + ($1.gear?.rentTotal ?? 0) }
        let deposit = borrowed.reduce(0) { $0 + ($1.gear?.deposit ?? 0) }
        let due = borrowed.compactMap { $0.gear?.returnDate }.min()
        let buy = lines.filter { $0.gear?.ownership == "buy" }.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                seg("全部", lines.count, nil)
                seg("要帶", count("need"), "need")
                seg("已裝箱", count("packed"), "packed")
                seg("帶回", count("back"), "back")
            }
            if !borrowed.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    IconView(ref: IconRef.emoji("alarm"), size: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("借租的 \(borrowed.count) 件" + (due.map { "，\(DateText.md($0)) 前要還" } ?? ""))
                            .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        let parts = [rent > 0 ? "租金 \(MoneyText.amount(rent))" : nil, deposit > 0 ? "押金 \(MoneyText.amount(deposit))" : nil].compactMap { $0 }
                        if !parts.isEmpty { Text(parts.joined(separator: "・")).font(.caption).foregroundStyle(Theme.secondary) }
                    }
                }
            }
            if buy > 0 {
                Text("還有 \(buy) 件要買（點標籤 →「加到要買清單」）").font(.caption).foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                pill("帶入套組", icon: "square.stack.3d.down.right", action: onKit)
                pill("器材庫", icon: "archivebox", action: onLibrary)
            }
        }
        .padding(16)
        .cardStyle(tint: .purple)
    }

    private func seg(_ title: String, _ n: Int, _ key: String?) -> some View {
        let on = filter == key
        return Button { filter = key } label: {
            VStack(spacing: 2) {
                Text("\(n)").font(.headline.monospacedDigit())
                Text(title).font(.caption2)
            }
            .foregroundStyle(on ? .black : .white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(on ? Color.white : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func pill(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 帶入套組／器材

struct GearPickSheet: View {
    var onPick: ([Block]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \GearItem.sortIndex) private var items: [GearItem]
    @Query(sort: \GearKit.createdAt) private var kits: [GearKit]
    @State private var chosen: Set<UUID> = []
    @State private var showLibrary = false

    var body: some View {
        NavigationStack {
            List {
                if !kits.isEmpty {
                    Section("套組（一次帶入一組）") {
                        ForEach(kits) { k in
                            Button {
                                onPick(k.itemIDs.compactMap { id in items.first { $0.id == id } }.map(GearOps.block(from:)))
                                dismiss()
                            } label: {
                                HStack {
                                    IconView(ref: k.icon, size: 26)
                                    Text(k.name).foregroundStyle(.white)
                                    Spacer()
                                    Text("\(k.itemIDs.count) 件").foregroundStyle(Theme.secondary)
                                }
                            }
                        }
                    }
                }
                ForEach(GearGroup.all, id: \.self) { grp in
                    let list = items.filter { $0.group == grp }
                    if !list.isEmpty {
                        Section(grp) {
                            ForEach(list) { it in
                                Button {
                                    if chosen.contains(it.id) { chosen.remove(it.id) } else { chosen.insert(it.id) }
                                } label: {
                                    HStack {
                                        Image(systemName: chosen.contains(it.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(chosen.contains(it.id) ? Theme.accent : Theme.secondary)
                                        IconView(ref: it.icon, size: 24)
                                        Text(it.name).foregroundStyle(.white)
                                        Spacer()
                                        if !it.owned { Text(GearInfo.ownershipName(it.defaultOwnership)).font(.caption).foregroundStyle(Theme.secondary) }
                                    }
                                }
                            }
                        }
                    }
                }
                if items.isEmpty {
                    Section {
                        Text("器材庫還是空的。在器材單的一行點標籤 →「詳細」→「存進器材庫」，或到器材庫新增。")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                        Button("打開器材庫") { showLibrary = true }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("帶入器材")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入 \(chosen.count) 件") {
                        onPick(items.filter { chosen.contains($0.id) }.map(GearOps.block(from:)))
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
            .sheet(isPresented: $showLibrary) { GearLibraryView() }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 器材庫

struct GearLibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \GearItem.sortIndex) private var items: [GearItem]
    @Query(sort: \GearKit.createdAt) private var kits: [GearKit]
    @State private var editing: GearItem?
    @State private var adding = false
    @State private var newKit = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(kits) { k in
                        HStack {
                            IconView(ref: k.icon, size: 26)
                            VStack(alignment: .leading) {
                                Text(k.name).foregroundStyle(.white)
                                Text(k.itemIDs.compactMap { id in items.first { $0.id == id }?.name }.joined(separator: "、"))
                                    .font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                let x = k
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { context.delete(x); try? context.save() }
                            } label: { Label("刪除", systemImage: "trash") }
                        }
                    }
                    Button { newKit = true } label: { Label("新增套組", systemImage: "plus") }
                        .disabled(items.isEmpty)
                } header: { Text("套組") }

                ForEach(GearGroup.all, id: \.self) { grp in
                    let list = items.filter { $0.group == grp }
                    if !list.isEmpty {
                        Section(grp) {
                            ForEach(list) { it in
                                Button { editing = it } label: {
                                    HStack {
                                        IconView(ref: it.icon, size: 26)
                                        Text(it.name).foregroundStyle(.white)
                                        Spacer()
                                        Text(it.owned ? "自己的" : GearInfo.ownershipName(it.defaultOwnership) + (it.defaultLender.isEmpty ? "" : "・\(it.defaultLender)"))
                                            .font(.caption).foregroundStyle(Theme.secondary)
                                    }
                                }
                                .swipeActions {
                                    Button(role: .destructive) {
                                        let x = it
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { context.delete(x); try? context.save() }
                                    } label: { Label("刪除", systemImage: "trash") }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("器材庫")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .accessibilityIdentifier("gearLibrary.add")
                }
            }
            .sheet(item: $editing) { GearItemEditSheet(item: $0) }
            .sheet(isPresented: $adding) { GearItemEditSheet(item: nil) }
            .sheet(isPresented: $newKit) { GearKitEditSheet() }
        }
        .preferredColorScheme(.dark)
    }
}

struct GearItemEditSheet: View {
    var item: GearItem?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var all: [GearItem]
    @State private var name = ""
    @State private var group = "攝影"
    @State private var icon = GearGroup.icon("攝影")
    @State private var ownership = "own"
    @State private var lender = ""
    @State private var rentText = ""
    @State private var depositText = ""
    @State private var showIcon = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Button { showIcon = true } label: { IconView(ref: icon, size: 34) }.buttonStyle(.plain)
                        TextField("名稱，例如 FX3、Rode 麥克風", text: $name)
                            .accessibilityIdentifier("gearItem.name")
                    }
                    Picker("分組", selection: $group) { ForEach(GearGroup.all, id: \.self) { Text($0).tag($0) } }
                    Picker("通常", selection: $ownership) {
                        Text("自己的").tag("own"); Text("借").tag("borrow"); Text("租").tag("rent")
                    }
                    .pickerStyle(.segmented)
                }
                if ownership != "own" {
                    Section {
                        TextField(ownership == "rent" ? "哪家租" : "跟誰借", text: $lender)
                        if ownership == "rent" {
                            HStack { Text("一天租金 $"); TextField("0", text: $rentText).keyboardType(.numberPad) }
                        }
                        HStack { Text("押金 $"); TextField("0", text: $depositText).keyboardType(.numberPad) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(item == nil ? "新增器材" : "編輯器材")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存") { save() }.bold()
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("gearItem.save")
                }
            }
            .sheet(isPresented: $showIcon) { IconPickerSheet { icon = $0 } }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard let it = item else { return }
            name = it.name; group = it.group; icon = it.icon
            ownership = it.owned ? "own" : it.defaultOwnership
            lender = it.defaultLender
            rentText = it.rentPerDay > 0 ? "\(it.rentPerDay)" : ""
            depositText = it.deposit > 0 ? "\(it.deposit)" : ""
        }
        .onChange(of: name) { _, n in
            if item == nil { group = GearGroup.guess(n) }
        }
        .onChange(of: group) { old, g in
            if icon == GearGroup.icon(old) { icon = GearGroup.icon(g) }
        }
    }

    private func save() {
        let it: GearItem
        if let x = item { it = x } else {
            it = GearItem(name: name)
            it.sortIndex = all.count
            context.insert(it)
        }
        it.name = name.trimmingCharacters(in: .whitespaces)
        it.group = group
        it.icon = icon
        it.owned = ownership == "own"
        it.defaultOwnership = ownership
        it.defaultLender = lender
        it.rentPerDay = Int(rentText.filter(\.isNumber)) ?? 0
        it.deposit = Int(depositText.filter(\.isNumber)) ?? 0
        try? context.save()
        dismiss()
    }
}

struct GearKitEditSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \GearItem.sortIndex) private var items: [GearItem]
    @State private var name = ""
    @State private var chosen: [UUID] = []

    var body: some View {
        NavigationStack {
            List {
                Section { TextField("套組名稱，例如「訪談組」", text: $name) }
                Section("包含") {
                    ForEach(items) { it in
                        Button {
                            if chosen.contains(it.id) { chosen.removeAll { $0 == it.id } } else { chosen.append(it.id) }
                        } label: {
                            HStack {
                                Image(systemName: chosen.contains(it.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(chosen.contains(it.id) ? Theme.accent : Theme.secondary)
                                IconView(ref: it.icon, size: 24)
                                Text(it.name).foregroundStyle(.white)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("新增套組")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存") {
                        context.insert(GearKit(name: name.trimmingCharacters(in: .whitespaces), itemIDs: chosen))
                        try? context.save()
                        dismiss()
                    }
                    .bold()
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || chosen.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
