import SwiftUI
import SwiftData

/// 設定 → 自動備份：列出最近幾份、現在備份、從某一份補回。
struct AutoBackupListView: View {
    @Environment(\.modelContext) private var context
    @ObservedObject private var auto = AutoBackup.shared
    @State private var confirmRestore: AutoBackup.Item?
    @State private var message: String?

    static func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "M/d HH:mm"
        return f.string(from: d)
    }

    var body: some View {
        List {
            Section {
                Button {
                    let ok = auto.backup(context, reason: "手動") != nil
                    message = ok ? "備份好了" : "備份失敗"
                } label: {
                    Label(auto.working ? "備份中…" : "現在備份一份", systemImage: "arrow.clockwise.icloud")
                }
                .disabled(auto.working)
                if let r = auto.pendingUpdate {
                    Button {
                        AutoBackup.openFeather()
                    } label: {
                        Label("有新版 \(r)，打開 Feather 更新", systemImage: "arrow.down.app")
                    }
                }
            } footer: {
                Text("目前版本 \(AutoBackup.currentVersion)（\(AutoBackup.currentBuild)）。查到新版時會先自動備份並提醒你，切去 Feather 安裝時會再補一份最新的；平常每天也會備份一份。只留最近 \(AutoBackup.keep) 份（資料最多的那份一定保留）。")
            }

            Section {
                if auto.items.isEmpty {
                    Text("還沒有自動備份").foregroundStyle(.secondary)
                }
                ForEach(auto.items) { item in
                    Button {
                        confirmRestore = item
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(Self.dateText(item.info.createdAt)).font(.body.weight(.semibold))
                                Text(item.info.reason).font(.footnote).foregroundStyle(.secondary)
                                Spacer()
                                Text("版本 \(item.info.build)").font(.footnote).foregroundStyle(.secondary)
                            }
                            Text(item.info.summary).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .tint(.primary)
                    .swipeActions {
                        Button(role: .destructive) { auto.delete(item) } label: { Label("刪除", systemImage: "trash") }
                    }
                }
            } header: {
                Text("最近的備份")
            } footer: {
                Text("點一份可以從它補回缺少的資料（只補回、不會覆蓋或刪掉現在的）。備份也在「檔案」App →「我的 iPhone」→「金魚腦」→「金魚腦備份」→「自動備份」，可以整個資料夾複製到電腦。刪掉 App 會連這裡的備份一起刪，重要時記得另外存一份。")
            }
        }
        .navigationTitle("自動備份")
        .onAppear { auto.reload() }
        .confirmationDialog("從這份備份補回？", isPresented: Binding(get: { confirmRestore != nil }, set: { if !$0 { confirmRestore = nil } }), presenting: confirmRestore) { item in
            Button("補回缺少的資料") {
                message = auto.restore(item, into: context)
            }
        } message: { item in
            Text("\(Self.dateText(item.info.createdAt))：\(item.info.summary)。現有的資料不會被改或刪。")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        }
    }
}
