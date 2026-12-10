import SwiftUI
import AVFoundation

/// 課堂錄音的播放器（全 App 一個）：音訊區塊、時間標籤 ▶、底部迷你播放器都用它。
@MainActor
final class ClassAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = ClassAudioPlayer()

    @Published private(set) var file: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var rate: Float = 1
    @Published var error: String?

    static let rates: [Float] = [1, 1.25, 1.5, 2]

    private var player: AVAudioPlayer?
    private var timer: Timer?

    @discardableResult
    private func load(_ name: String) -> Bool {
        if file == name, player != nil { return true }
        stop()
        guard let url = AudioStore.url(name) else { error = "找不到這個錄音檔"; return false }
        do {
            // 上課錄音中就不改音訊設定（不然會打斷錄音）
            if !ClassRecorder.shared.isRecording {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
                try AVAudioSession.sharedInstance().setActive(true)
            }
            let p = try AVAudioPlayer(contentsOf: url)
            p.enableRate = true
            p.rate = rate
            p.delegate = self
            p.prepareToPlay()
            player = p
            file = name
            duration = p.duration
            time = 0
            return true
        } catch {
            self.error = "錄音檔打不開：\(error.localizedDescription)"
            return false
        }
    }

    func play(file name: String, at seconds: Double? = nil) {
        guard load(name), let p = player else { return }
        if let s = seconds { p.currentTime = max(0, min(s, max(0, p.duration - 0.5))) }
        p.play()
        isPlaying = true
        time = p.currentTime
        startTimer()
    }

    func toggle(file name: String) {
        if file == name, isPlaying { pause() } else { play(file: name) }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        if let p = player { time = p.currentTime }
    }

    func seek(_ seconds: Double) {
        guard let p = player else { return }
        p.currentTime = max(0, min(seconds, p.duration))
        time = p.currentTime
    }

    func skip(_ delta: Double) { seek(time + delta) }

    func cycleRate() {
        let i = Self.rates.firstIndex(of: rate) ?? 0
        rate = Self.rates[(i + 1) % Self.rates.count]
        player?.rate = rate
    }

    func stop() {
        player?.stop()
        player = nil
        timer?.invalidate()
        timer = nil
        isPlaying = false
        file = nil
        time = 0
        duration = 0
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let p = self.player else { return }
                self.time = p.currentTime
                if !p.isPlaying && self.isPlaying { self.isPlaying = false }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.isPlaying = false }
    }

    static func rateText(_ r: Float) -> String {
        r == 1 ? "1×" : String(format: "%g×", r)
    }
}

// MARK: - 編輯器傳給音訊區塊、時間標籤的東西

struct ClassNoteActions {
    var handoff: (() -> Void)?
    var transcribe: ((String) -> Void)?
}

private struct ClassNoteActionsKey: EnvironmentKey {
    static let defaultValue = ClassNoteActions()
}

private struct NoteAudioFileKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var classNoteActions: ClassNoteActions {
        get { self[ClassNoteActionsKey.self] }
        set { self[ClassNoteActionsKey.self] = newValue }
    }

    /// 這則筆記的錄音檔（時間標籤 ▶ 跳到哪個檔）
    var noteAudioFile: String? {
        get { self[NoteAudioFileKey.self] }
        set { self[NoteAudioFileKey.self] = newValue }
    }
}

// MARK: - 音訊區塊

/// 課堂錄音：播放、進度條上標出簡報（白線）和重點（黃線），點了跳過去、倍速；主按鈕「交給 AI 整理」。
struct AudioBlockView: View {
    @Binding var block: Block
    var onDelete: () -> Void
    @ObservedObject private var player = ClassAudioPlayer.shared
    @Environment(\.classNoteActions) private var actions
    @State private var confirmDelete = false
    @State private var shareItems: [Any]?

    private var file: String? { block.url }
    private var exists: Bool { file.flatMap { AudioStore.url($0) } != nil }
    private var mine: Bool { file != nil && player.file == file }
    private var total: Double { mine && player.duration > 0 ? player.duration : (block.duration ?? 0) }
    private var now: Double { mine ? player.time : 0 }
    private var marks: [ClassMark] { block.audioMarks ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(.orange)
                Text(block.text.isEmpty ? "錄音" : block.text).font(.headline).foregroundStyle(.white)
                Spacer()
                if total > 0 { Text(TimeTag.format(total)).font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary) }
                menu
            }
            if exists, let file {
                HStack(spacing: 12) {
                    Button { player.toggle(file: file) } label: {
                        Image(systemName: mine && player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("audio.play")
                    VStack(spacing: 6) {
                        bar(file)
                        HStack {
                            Text(TimeTag.format(now)).monospacedDigit()
                            Spacer()
                            Button { player.skip(-15) } label: { Image(systemName: "gobackward.15") }
                                .buttonStyle(.plain).disabled(!mine)
                            Button { player.skip(15) } label: { Image(systemName: "goforward.15") }
                                .buttonStyle(.plain).disabled(!mine)
                            Button { player.cycleRate() } label: { Text(ClassAudioPlayer.rateText(player.rate)).frame(minWidth: 30) }
                                .buttonStyle(.plain)
                        }
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                    }
                }
                let photos = marks.filter { $0.kind == "photo" }.count
                let stars = marks.filter { $0.kind == "star" }.count
                if photos + stars > 0 {
                    HStack(spacing: 12) {
                        if photos > 0 { Label("簡報 \(photos)", systemImage: "photo").foregroundStyle(.white.opacity(0.8)) }
                        if stars > 0 { Label("重點 \(stars)", systemImage: "star.fill").foregroundStyle(.yellow) }
                    }
                    .font(.caption)
                }
            } else {
                Label("錄音檔已刪除（筆記保留）", systemImage: "waveform.slash").font(.footnote).foregroundStyle(Theme.secondary)
            }
            if let h = actions.handoff {
                Button(action: h) {
                    Label("交給 AI 整理", systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("audio.handoff")
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .confirmationDialog("刪除錄音檔？筆記、照片、時間軸都會留著。", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("刪除錄音", role: .destructive) {
                if let f = file {
                    if player.file == f { player.stop() }
                    AudioStore.delete(f)
                }
                onDelete()
            }
        }
        .sheet(isPresented: Binding(get: { shareItems != nil }, set: { if !$0 { shareItems = nil } })) {
            ActivityView(items: shareItems ?? [])
        }
    }

    private var menu: some View {
        Menu {
            if exists, let f = file {
                if let t = actions.transcribe {
                    Button { t(f) } label: { Label("本機轉文字（選配，可搜尋）", systemImage: "text.bubble") }
                }
                Button {
                    if let u = AudioStore.url(f) { shareItems = [u] }
                } label: { Label("分享錄音檔", systemImage: "square.and.arrow.up") }
            }
            Button(role: .destructive) { confirmDelete = true } label: {
                Label("刪除錄音只留筆記", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle").foregroundStyle(Theme.secondary)
        }
    }

    /// 進度條：白線＝簡報、黃線＝重點；點哪裡跳哪裡。
    private func bar(_ file: String) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let len = max(total, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12)).frame(height: 6)
                Capsule().fill(Color.orange).frame(width: max(0, min(w, w * now / len)), height: 6)
                ForEach(marks.filter { $0.kind != "text" }) { m in
                    Rectangle()
                        .fill(m.kind == "star" ? Color.yellow : Color.white.opacity(0.85))
                        .frame(width: 2, height: 16)
                        .offset(x: max(0, min(w - 2, w * m.t / len)))
                }
            }
            .frame(height: 18)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                guard total > 0 else { return }
                let t = Double(max(0, min(1, v.location.x / w))) * total
                if mine { player.seek(t) } else { player.play(file: file, at: t) }
            })
        }
        .frame(height: 18)
    }
}

// MARK: - 底部玻璃迷你播放器

struct ClassMiniPlayer: View {
    @ObservedObject private var player = ClassAudioPlayer.shared

    var body: some View {
        if let f = player.file {
            HStack(spacing: 14) {
                Button { player.toggle(file: f) } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3)
                }
                Button { player.skip(-15) } label: { Image(systemName: "gobackward.15") }
                Text("\(TimeTag.format(player.time)) / \(TimeTag.format(player.duration))")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.white)
                Button { player.skip(15) } label: { Image(systemName: "goforward.15") }
                Button { player.cycleRate() } label: { Text(ClassAudioPlayer.rateText(player.rate)).font(.footnote.weight(.semibold)) }
                Button { player.stop() } label: { Image(systemName: "xmark").font(.footnote) }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.orange)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .glass(Capsule())
            .padding(.bottom, 8)
            .accessibilityIdentifier("miniPlayer")
        }
    }
}
