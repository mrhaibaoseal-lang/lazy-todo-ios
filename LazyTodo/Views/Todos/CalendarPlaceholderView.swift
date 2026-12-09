import SwiftUI

/// 行事曆分頁（整月行事曆在下一個 PR 做）。
struct CalendarPlaceholderView: View {
    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 10) {
                IconView(ref: IconRef.emoji("calendar"), size: 64)
                Text("行事曆").font(.title2.bold()).foregroundStyle(.white)
                Text("整月行事曆即將推出").font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
    }
}
