import SwiftUI
import AVFoundation
import Speech

/// 選配：課堂錄音在手機上轉成逐字稿（離線、免費），放進筆記可以搜尋、交給 AI 時一起附上。
/// iOS 26 用 SpeechAnalyzer；舊系統用 SFSpeechRecognizer（要能本機辨識才做，不上傳）。
enum ClassTranscriber {
    static let locale = Locale(identifier: "zh-TW")

    /// 設定頁診斷用：這支手機能不能本機轉繁中。
    static func supportText() async -> String {
        if #available(iOS 26.0, *) {
            if await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil { return "可以（iOS 26 本機模型）" }
        }
        if let r = SFSpeechRecognizer(locale: locale), r.supportsOnDeviceRecognition { return "可以（舊版本機辨識）" }
        return "這支手機不支援繁中本機辨識"
    }

    @MainActor
    static func transcribe(_ url: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> String {
        if #available(iOS 26.0, *) {
            if let t = try await analyzer(url, progress: progress) { return t }
        }
        return try await legacy(url, progress: progress)
    }

    // MARK: - iOS 26：SpeechAnalyzer（把檔案一段一段餵進去）

    @available(iOS 26.0, *)
    @MainActor
    private static func analyzer(_ url: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> String? {
        guard let loc = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return nil }
        let transcriber = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await req.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return nil }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)

        let collector = Task { () -> String in
            var text = ""
            do {
                for try await r in transcriber.results where r.isFinal {
                    text += String(r.text.characters)
                }
            } catch {}
            return text
        }

        let file = try AVAudioFile(forReading: url)
        let inFormat = file.processingFormat
        let converter = inFormat == format ? nil : AVAudioConverter(from: inFormat, to: format)
        let total = Double(max(file.length, 1))
        let chunk: AVAudioFrameCount = 32_768
        while file.framePosition < file.length {
            try Task.checkCancellation()
            guard let buf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: chunk) else { break }
            try file.read(into: buf, frameCount: chunk)
            if buf.frameLength == 0 { break }
            if let b = AnalyzerBackend.convert(buf, to: format, with: converter) { cont.yield(AnalyzerInput(buffer: b)) }
            progress(min(0.99, Double(file.framePosition) / total))
            await Task.yield()
        }
        cont.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        let text = await collector.value
        progress(1)
        return text
    }

    // MARK: - 舊系統

    @MainActor
    private static func legacy(_ url: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> String {
        let ok: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard ok else { throw TranscribeError.permission }
        guard let r = SFSpeechRecognizer(locale: locale), r.isAvailable, r.supportsOnDeviceRecognition else { throw TranscribeError.unsupported }
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.requiresOnDeviceRecognition = true
        req.addsPunctuation = true
        req.shouldReportPartialResults = false
        progress(0.1)
        let box = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
                box.task = r.recognitionTask(with: req) { result, error in
                    if let result, result.isFinal {
                        box.finish { c.resume(returning: result.bestTranscription.formattedString) }
                    } else if let error {
                        box.finish { c.resume(throwing: error) }
                    }
                }
            }
        } onCancel: {
            box.task?.cancel()
        }
    }
}

/// 辨識的 callback 可能來好幾次，只讓第一次結束 continuation。
final class TaskBox: @unchecked Sendable {
    var task: SFSpeechRecognitionTask?
    private var done = false
    private let lock = NSLock()

    func finish(_ f: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        f()
    }
}

enum TranscribeError: LocalizedError {
    case permission, unsupported
    var errorDescription: String? {
        switch self {
        case .permission: return "要在「設定 → 懶人待辦」打開語音辨識"
        case .unsupported: return "這支手機不支援繁體中文的本機轉文字（不會上傳錄音，所以沒有轉）"
        }
    }
}

struct TranscribeJob: Identifiable {
    let id = UUID()
    let file: String
}

/// 轉文字中的畫面：進度、可以取消；轉完把逐字稿交給編輯器。
struct TranscribeSheet: View {
    let file: String
    var onDone: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var progress: Double = 0
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "text.bubble").font(.system(size: 40)).foregroundStyle(.orange)
            Text("本機轉文字中…").font(.headline)
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            } else {
                ProgressView(value: progress).tint(.orange)
                Text("\(Int(progress * 100))%・在手機上轉，不會上傳。請留在這個畫面，大約要錄音長度的幾分之一時間。")
                    .font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            }
            Button(error == nil ? "取消" : "關閉") {
                task?.cancel()
                dismiss()
            }
        }
        .padding(28)
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(error == nil)
        .onAppear {
            guard task == nil else { return }
            task = Task {
                guard let url = AudioStore.url(file) else { error = "找不到錄音檔"; return }
                do {
                    let text = try await ClassTranscriber.transcribe(url) { progress = $0 }
                    guard !Task.isCancelled else { return }
                    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if clean.isEmpty { error = "沒有轉出文字（可能太小聲或語言不支援）"; return }
                    onDone(clean)
                    dismiss()
                } catch is CancellationError {
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
        .onDisappear { task?.cancel() }
    }
}
