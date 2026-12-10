import Foundation
import AVFoundation
import ActivityKit
import SwiftUI
import SwiftData
import UIKit

/// 錄音檔放在 App Group 的 Audio/ 資料夾。上課中分段存在 Audio/<上課 id>/seg-000.m4a，下課接成 Audio/<上課 id>.m4a。
enum AudioStore {
    static var directory: URL? {
        guard let base = SharedStore.containerURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let dir = base.appendingPathComponent("Audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func url(_ name: String) -> URL? {
        guard let u = directory?.appendingPathComponent(name), FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }

    static func sessionDir(_ id: UUID) -> URL? {
        guard let d = directory?.appendingPathComponent(id.uuidString, isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func delete(_ name: String) {
        guard let u = directory?.appendingPathComponent(name) else { return }
        try? FileManager.default.removeItem(at: u)
        // 分段的檔案（<id>/seg-000.m4a）：資料夾空了就一起清
        let parent = u.deletingLastPathComponent()
        if parent != directory, (try? FileManager.default.contentsOfDirectory(atPath: parent.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: parent)
        }
    }

    static func totalBytes() -> Int {
        guard let d = directory,
              let e = FileManager.default.enumerator(at: d, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let u as URL in e {
            total += (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    /// 筆記裡用到的錄音檔名。
    static func files(in blocks: [Block]) -> [String] {
        blocks.flattened.filter { $0.type == .audio }.compactMap(\.url)
    }

    /// 把分段接成一個檔；成功回傳總秒數。
    static func merge(_ urls: [URL], to out: URL) async -> Double? {
        let comp = AVMutableComposition()
        guard let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        var cursor = CMTime.zero
        for u in urls {
            let asset = AVURLAsset(url: u)
            guard let t = try? await asset.loadTracks(withMediaType: .audio).first,
                  let dur = try? await asset.load(.duration), dur.seconds > 0.2 else { continue }
            do {
                try track.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: t, at: cursor)
                cursor = CMTimeAdd(cursor, dur)
            } catch { continue }
        }
        guard cursor.seconds > 0 else { return nil }
        // 先試不重新編碼（快），不行再轉一次
        for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
            try? FileManager.default.removeItem(at: out)
            guard let ex = AVAssetExportSession(asset: comp, presetName: preset) else { continue }
            ex.outputURL = out
            ex.outputFileType = .m4a
            await ex.export()
            if ex.status == .completed { return cursor.seconds }
        }
        try? FileManager.default.removeItem(at: out)
        return nil
    }

    static func duration(_ url: URL) async -> Double? {
        guard let d = try? await AVURLAsset(url: url).load(.duration), d.seconds.isFinite, d.seconds > 0 else { return nil }
        return d.seconds
    }
}

/// 一堂課（錄音中或被系統關掉還沒整理的）。存在 UserDefaults，App 被殺掉重開也接得回來。
struct ClassSession: Codable, Equatable {
    var id = UUID()
    var courseID: UUID?
    var courseName: String
    var startedAt: Date
    var segments: [String] = []        // 「<id>/seg-000.m4a」
    var doneDuration: Double = 0       // 已經結束的分段加起來幾秒
    var marks: [ClassMark] = []
    var paused = false
}

/// 課堂模式的錄音：背景繼續錄（滑 IG、看影片、鎖螢幕都不停）、每 5 分鐘切一段防當機、來電後自動接著錄。
@MainActor
final class ClassRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    static let shared = ClassRecorder()

    @Published private(set) var session: ClassSession?
    @Published private(set) var isRecording = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: 48)
    @Published var showUI = false
    @Published var openCamera = false
    @Published var error: String?
    @Published private(set) var finishing = false
    /// 下課後建好的筆記（RootView 打開它）
    @Published var finishedNote: Note?

    static let segmentLength: Double = 300
    private static let saveKey = "lazytodo.class.session"

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var interrupted = false
    private var activity: Activity<ClassActivityAttributes>?

    override init() {
        super.init()
        if let d = UserDefaults.standard.data(forKey: Self.saveKey),
           let s = try? JSONDecoder().decode(ClassSession.self, from: d) {
            session = s
            elapsed = s.doneDuration
            Task { await recover() }
        }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onInterruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        nc.addObserver(self, selector: #selector(onMediaReset), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    var currentElapsed: Double { (session?.doneDuration ?? 0) + (recorder?.currentTime ?? 0) }
    var stars: Int { session?.marks.filter { $0.kind == "star" }.count ?? 0 }
    var photos: Int { session?.marks.filter { $0.kind == "photo" }.count ?? 0 }

    // MARK: - 開始／暫停／繼續

    func start(courseID: UUID?, courseName: String) async {
        if session != nil { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "要在「設定 → 懶人待辦」打開麥克風，才能上課錄音"
            return
        }
        session = ClassSession(courseID: courseID, courseName: courseName, startedAt: Date())
        elapsed = 0
        levels = Array(repeating: 0, count: 48)
        persist()
        do {
            try activateAudio()
            try startSegment()
        } catch {
            self.error = "沒辦法開始錄音：\(error.localizedDescription)"
            discardEmptySession()
            return
        }
        _ = ClassBridge.takeStars()   // 之前殘留的不算
        startTimer()
        startActivity()
    }

    /// 打開課堂畫面（今日頁「上課」、捷徑、控制中心、動態島）。
    var preselectCourse: UUID?
    func open(course: UUID? = nil, camera: Bool = false) {
        preselectCourse = course
        if camera && session != nil { openCamera = true }
        showUI = true
    }

    func pause() {
        guard isRecording else { return }
        closeSegment()
        session?.paused = true
        isRecording = false
        persist()
        updateActivity()
    }

    func resume() {
        guard session != nil, !isRecording else { return }
        do {
            try activateAudio()
            try startSegment()
            session?.paused = false
            persist()
            startTimer()
            if activity == nil { startActivity() } else { updateActivity() }
        } catch {
            self.error = "沒辦法繼續錄音：\(error.localizedDescription)"
        }
    }

    // MARK: - 記重點、拍簡報、打一句

    func addStar() { addMark(ClassMark(kind: "star", t: currentElapsed)) }

    func addText(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        addMark(ClassMark(kind: "text", t: currentElapsed, text: t))
    }

    func addPhoto(_ image: UIImage) {
        let t = currentElapsed
        guard let data = image.jpegData(compressionQuality: 0.9), let name = PhotoStore.save(data: data) else { return }
        let mark = ClassMark(kind: "photo", t: t, photo: name)
        addMark(mark)
        // 背景做文字辨識（之後可以搜尋、交給 AI 時一起附上）
        Task {
            let text = await OCR.recognize(image)
            guard !text.isEmpty, var s = session, let i = s.marks.firstIndex(where: { $0.id == mark.id }) else { return }
            s.marks[i].text = text
            session = s
            persist()
        }
    }

    func removeMark(_ id: UUID) {
        session?.marks.removeAll { $0.id == id }
        persist()
        updateActivity()
    }

    private func addMark(_ m: ClassMark) {
        guard session != nil else { return }
        session?.marks.append(m)
        persist()
        updateActivity()
    }

    // MARK: - 下課

    /// 停止錄音、把分段接成一個檔、建一則課堂筆記（掛在課程專案下）。
    @discardableResult
    func finish(context: ModelContext) async -> Note? {
        guard var s = session, !finishing else { return nil }
        finishing = true
        defer { finishing = false }
        let bg = UIApplication.shared.beginBackgroundTask(withName: "class.finish")
        defer { UIApplication.shared.endBackgroundTask(bg) }

        if isRecording { closeSegment() }
        isRecording = false
        timer?.invalidate()
        timer = nil
        consumeBridgeStars()
        s = session ?? s
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        await endActivity()

        // 接檔
        var files: [String] = []
        var duration = s.doneDuration
        let segURLs = s.segments.compactMap { AudioStore.url($0) }
        if !segURLs.isEmpty, let dir = AudioStore.directory {
            let name = s.id.uuidString + ".m4a"
            if let d = await AudioStore.merge(segURLs, to: dir.appendingPathComponent(name)) {
                files = [name]
                duration = d
                for seg in s.segments { AudioStore.delete(seg) }
            } else {
                files = s.segments.filter { AudioStore.url($0) != nil }   // 接不起來：保留分段，一段一個播放器
            }
        }

        let note = ClassNoteBuilder.make(session: s, files: files, duration: duration, context: context)
        session = nil
        elapsed = 0
        UserDefaults.standard.removeObject(forKey: Self.saveKey)
        showUI = false
        finishedNote = note
        return note
    }

    /// 不要這堂（連錄音一起刪）。
    func discard() async {
        if isRecording { closeSegment() }
        isRecording = false
        timer?.invalidate()
        timer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        await endActivity()
        if let s = session {
            for seg in s.segments { AudioStore.delete(seg) }
            for m in s.marks { if let p = m.photo { PhotoStore.delete(p) } }
        }
        session = nil
        elapsed = 0
        UserDefaults.standard.removeObject(forKey: Self.saveKey)
        showUI = false
    }

    // MARK: - 內部

    private func activateAudio() throws {
        let a = AVAudioSession.sharedInstance()
        // mixWithOthers：別的 App 放影片、音樂不會讓錄音停下來（但聲音會被錄進去）
        try a.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try a.setActive(true)
    }

    private func startSegment() throws {
        guard let s = session, let dir = AudioStore.sessionDir(s.id) else { throw ClassError.noStorage }
        let file = String(format: "seg-%03d.m4a", s.segments.count)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        let r = try AVAudioRecorder(url: dir.appendingPathComponent(file), settings: settings)
        r.delegate = self
        r.isMeteringEnabled = true
        guard r.record() else { throw ClassError.cannotRecord }
        recorder = r
        session?.segments.append(s.id.uuidString + "/" + file)
        isRecording = true
        persist()
    }

    /// 結束目前這一段（檔案寫完整），秒數加進 doneDuration。
    private func closeSegment() {
        guard let r = recorder else { return }
        let d = r.currentTime
        r.stop()
        recorder = nil
        session?.doneDuration += d
        elapsed = session?.doneDuration ?? elapsed
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        consumeBridgeStars()
        guard isRecording, let r = recorder else { return }
        r.updateMeters()
        let db = r.averagePower(forChannel: 0)            // -160…0
        let level = Float(max(0, min(1, (db + 55) / 55)))
        levels.removeFirst()
        levels.append(level)
        elapsed = currentElapsed
        if r.currentTime >= Self.segmentLength {
            closeSegment()
            do { try startSegment() } catch {
                isRecording = false
                session?.paused = true
                persist()
                updateActivity()
            }
        }
    }

    /// 動態島「★ 重點」、捷徑按的：換算成錄音的秒數。
    private func consumeBridgeStars() {
        let dates = ClassBridge.takeStars()
        guard !dates.isEmpty, session != nil else { return }
        let now = Date()
        for d in dates {
            session?.marks.append(ClassMark(kind: "star", t: max(0, currentElapsed - now.timeIntervalSince(d))))
        }
        persist()
        updateActivity()
    }

    @objc nonisolated private func onInterruption(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        Task { @MainActor in
            switch type {
            case .began:
                // 來電、鬧鐘：先把這段收好
                if isRecording { pause(); interrupted = true }
            case .ended:
                if interrupted {
                    interrupted = false
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    resume()
                }
            @unknown default:
                break
            }
        }
    }

    @objc nonisolated private func onMediaReset() {
        Task { @MainActor in
            guard isRecording else { return }
            recorder = nil          // 舊的錄音器已經失效
            isRecording = false
            resume()
        }
    }

    /// App 被系統關掉後重開：分段檔還在，重算已錄的秒數（最後一段沒寫完可能讀不到，就跳過）。
    private func recover() async {
        for a in Activity<ClassActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
        guard var s = session else { return }
        var total = 0.0
        var kept: [String] = []
        for seg in s.segments {
            if let u = AudioStore.url(seg), let d = await AudioStore.duration(u) {
                total += d
                kept.append(seg)
            }
        }
        s.segments = kept
        s.doneDuration = total
        s.paused = true
        session = s
        elapsed = total
        persist()
    }

    private func discardEmptySession() {
        if let s = session { for seg in s.segments { AudioStore.delete(seg) } }
        session = nil
        isRecording = false
        UserDefaults.standard.removeObject(forKey: Self.saveKey)
    }

    private func persist() {
        guard let s = session else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: Self.saveKey)
    }

    // MARK: - 即時動態

    private func contentState() -> ClassActivityAttributes.ContentState {
        let e = currentElapsed
        return .init(since: Date().addingTimeInterval(-e), paused: !isRecording, elapsed: e, stars: stars, photos: photos)
    }

    private func startActivity() {
        guard activity == nil, let s = session, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        activity = try? Activity.request(attributes: ClassActivityAttributes(courseName: s.courseName),
                                         content: .init(state: contentState(), staleDate: nil), pushType: nil)
    }

    private func updateActivity() {
        guard let a = activity else { return }
        let st = contentState()
        Task { await a.update(.init(state: st, staleDate: nil)) }
    }

    private func endActivity() async {
        if let a = activity { await a.end(nil, dismissalPolicy: .immediate) }
        activity = nil
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {}
}

enum ClassError: LocalizedError {
    case noStorage, cannotRecord
    var errorDescription: String? {
        switch self {
        case .noStorage: return "找不到存錄音的地方"
        case .cannotRecord: return "麥克風沒有開始錄（可能被別的 App 佔用）"
        }
    }
}
