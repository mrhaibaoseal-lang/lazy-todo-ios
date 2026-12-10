import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

/// 課堂模式的即時動態：動態島／鎖定畫面顯示計時，按鈕「★ 重點」（不開 App）、「拍簡報」（開 App 相機）。
struct ClassLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ClassActivityAttributes.self) { ctx in
            // 鎖定畫面
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: ctx.state.paused ? "pause.circle.fill" : "record.circle.fill")
                        .foregroundStyle(ctx.state.paused ? .orange : .red)
                    Text(ctx.attributes.courseName).font(.headline).lineLimit(1)
                    Spacer()
                    ClassTimerText(state: ctx.state).font(.title2.weight(.bold).monospacedDigit())
                }
                HStack(spacing: 10) {
                    Button(intent: ClassStarIntent()) {
                        Label("★ 重點 \(ctx.state.stars)", systemImage: "star.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .tint(.yellow)
                    Link(destination: URL(string: "lazytodo://class/camera")!) {
                        Label("拍簡報 \(ctx.state.photos)", systemImage: "camera.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(Color.orange.opacity(0.25), in: Capsule())
                    }
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(16)
            .activityBackgroundTint(Color.black.opacity(0.75))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(ctx.attributes.courseName, systemImage: "graduationcap.fill")
                        .font(.caption).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ClassTimerText(state: ctx.state).font(.headline.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 10) {
                        Button(intent: ClassStarIntent()) {
                            Label("★ 重點", systemImage: "star.fill").frame(maxWidth: .infinity)
                        }
                        .tint(.yellow)
                        Link(destination: URL(string: "lazytodo://class/camera")!) {
                            Label("拍簡報", systemImage: "camera.fill")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(Color.orange.opacity(0.3), in: Capsule())
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                }
            } compactLeading: {
                Image(systemName: ctx.state.paused ? "pause.fill" : "record.circle.fill")
                    .foregroundStyle(ctx.state.paused ? .orange : .red)
            } compactTrailing: {
                ClassTimerText(state: ctx.state).monospacedDigit().frame(maxWidth: 56)
            } minimal: {
                Image(systemName: "record.circle.fill").foregroundStyle(.red)
            }
            .widgetURL(URL(string: "lazytodo://class"))
        }
    }
}

/// 錄音中自己跳秒；暫停時顯示固定時間。
struct ClassTimerText: View {
    let state: ClassActivityAttributes.ContentState

    var body: some View {
        if state.paused {
            Text(Self.format(state.elapsed))
        } else {
            Text(timerInterval: state.since...Date.distantFuture, countsDown: false)
        }
    }

    static func format(_ s: Double) -> String {
        let t = max(0, Int(s))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }
}

// MARK: - 控制中心按鈕（iOS 18）：上課

@available(iOS 18.0, *)
struct ClassControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ClassControl") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "lazytodo://class")!)) {
                Label("上課", systemImage: "graduationcap")
            }
        }
        .displayName("上課")
        .description("打開懶人待辦的課堂模式（背景錄音）")
    }
}
