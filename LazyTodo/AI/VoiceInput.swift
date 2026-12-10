import SwiftUI
import AVFoundation
import Speech

/// B5 語音記一筆：按住說話、放開結束。
/// iOS 26 用 SpeechAnalyzer（本機）；舊系統或不支援繁中時退回 SFSpeechRecognizer（zh-TW，能本機就本機）。
@MainActor
final class VoiceRecorder: ObservableObject {
    @Published var isRecording = false
    @Published var text = ""
    @Published var error: String?

    private let audio = AVAudioEngine()
    private var backend: VoiceBackend?
    private var startTask: Task<Void, Never>?

    static let locale = Locale(identifier: "zh-TW")

    func start() {
        guard !isRecording else { return }
        error = nil
        text = ""
        isRecording = true
        startTask = Task {
            guard await Self.askPermissions() else {
                error = "要在「設定 → 懶人待辦」打開麥克風和語音辨識"
                isRecording = false
                return
            }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
                try session.setActive(true, options: .notifyOthersOnDeactivation)
                var b: VoiceBackend?
                if #available(iOS 26.0, *) {
                    b = await AnalyzerBackend.make(locale: Self.locale) { [weak self] t in self?.text = t }
                }
                if b == nil { b = LegacyBackend(locale: Self.locale) { [weak self] t in self?.text = t } }
                guard let b else { throw VoiceError.unsupported }
                backend = b
                try await b.start(audio: audio)
                if !isRecording { _ = await finish() } // 開好之前就放開了
            } catch {
                self.error = "語音辨識不能用：\(error.localizedDescription)"
                isRecording = false
                cleanupAudio()
            }
        }
    }

    /// 放開：停止錄音，回傳最後的文字。
    @discardableResult
    func stop() async -> String {
        guard isRecording else { return text }
        isRecording = false
        await startTask?.value
        return await finish()
    }

    private func finish() async -> String {
        if let b = backend {
            let t = await b.stop(audio: audio)
            if !t.isEmpty { text = t }
        }
        backend = nil
        cleanupAudio()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func cleanupAudio() {
        if audio.isRunning { audio.stop() }
        audio.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static func askPermissions() async -> Bool {
        let mic = await AVAudioApplication.requestRecordPermission()
        let speech: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        return mic && speech
    }
}

enum VoiceError: LocalizedError {
    case unsupported, noFormat
    var errorDescription: String? {
        switch self {
        case .unsupported: return "這支手機不支援繁體中文語音辨識"
        case .noFormat: return "麥克風格式不支援"
        }
    }
}

@MainActor
protocol VoiceBackend: AnyObject {
    func start(audio: AVAudioEngine) async throws
    func stop(audio: AVAudioEngine) async -> String
}

// MARK: - 舊系統：SFSpeechRecognizer

@MainActor
final class LegacyBackend: VoiceBackend {
    private let recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var latest = ""
    private var finished = false
    private let onText: @MainActor (String) -> Void

    init(locale: Locale, onText: @escaping @MainActor (String) -> Void) {
        recognizer = SFSpeechRecognizer(locale: locale)
        self.onText = onText
    }

    func start(audio: AVAudioEngine) async throws {
        guard let recognizer, recognizer.isAvailable else { throw VoiceError.unsupported }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.addsPunctuation = true
        request = req
        task = recognizer.recognitionTask(with: req, resultHandler: Self.handler { [weak self] t, done in
            guard let self else { return }
            if let t { self.latest = t; self.onText(t) }
            if done { self.finished = true }
        })
        let input = audio.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tap(req))
        audio.prepare()
        try audio.start()
    }

    nonisolated static func tap(_ req: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in req.append(buffer) }
    }

    /// 辨識結果在背景執行緒回來：轉回主執行緒再交給 `deliver`。
    nonisolated static func handler(_ deliver: @escaping @MainActor (String?, Bool) -> Void) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            let t = result?.bestTranscription.formattedString
            let done = (result?.isFinal ?? false) || error != nil
            Task { @MainActor in deliver(t, done) }
        }
    }

    func stop(audio: AVAudioEngine) async -> String {
        audio.stop()
        audio.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        // 等最後的結果（最多 1.5 秒）
        for _ in 0..<15 where !finished {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        task?.cancel()
        return latest
    }
}

// MARK: - iOS 26：SpeechAnalyzer（本機）

@available(iOS 26.0, *)
@MainActor
final class AnalyzerBackend: VoiceBackend {
    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private var finalized = ""
    private var volatile = ""
    private let onText: @MainActor (String) -> Void

    private init(transcriber: SpeechTranscriber, format: AVAudioFormat, onText: @escaping @MainActor (String) -> Void) {
        self.transcriber = transcriber
        self.analyzer = SpeechAnalyzer(modules: [transcriber])
        self.format = format
        self.onText = onText
    }

    /// 不支援繁中或模型裝不起來就回 nil（改用舊的）。
    static func make(locale: Locale, onText: @escaping @MainActor (String) -> Void) async -> AnalyzerBackend? {
        guard let loc = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return nil }
        let t = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        do {
            if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
                try await req.downloadAndInstall()
            }
        } catch {
            return nil
        }
        guard let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else { return nil }
        return AnalyzerBackend(transcriber: t, format: f, onText: onText)
    }

    private var current: String { finalized + volatile }

    func start(audio: AVAudioEngine) async throws {
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        input = cont
        try await analyzer.start(inputSequence: stream)
        let transcriber = self.transcriber
        results = Task { @MainActor [weak self] in
            do {
                for try await r in transcriber.results {
                    let s = String(r.text.characters)
                    guard let self else { return }
                    if r.isFinal { self.finalized += s; self.volatile = "" } else { self.volatile = s }
                    self.onText(self.current)
                }
            } catch {}
        }

        let node = audio.inputNode
        let inFormat = node.outputFormat(forBus: 0)
        let target = format
        let converter = inFormat == target ? nil : AVAudioConverter(from: inFormat, to: target)
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: 4096, format: inFormat, block: Self.tap(cont, target: target, converter: converter))
        audio.prepare()
        try audio.start()
    }

    func stop(audio: AVAudioEngine) async -> String {
        audio.stop()
        audio.inputNode.removeTap(onBus: 0)
        input?.finish()
        input = nil
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        // 等最後一段變成定稿（最多 2 秒）
        for _ in 0..<20 where !volatile.isEmpty || finalized.isEmpty {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        results?.cancel()
        return current
    }

    nonisolated static func tap(_ cont: AsyncStream<AnalyzerInput>.Continuation, target: AVAudioFormat, converter: AVAudioConverter?) -> AVAudioNodeTapBlock {
        { buffer, _ in
            if let b = convert(buffer, to: target, with: converter) { cont.yield(AnalyzerInput(buffer: b)) }
        }
    }

    nonisolated static func convert(_ buffer: AVAudioPCMBuffer, to target: AVAudioFormat, with converter: AVAudioConverter?) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        let fed = FedFlag()
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed.value { status.pointee = .noDataNow; return nil }
            fed.value = true
            status.pointee = .haveData
            return buffer
        }
        return err == nil ? out : nil
    }
}

// MARK: - 麥克風按鈕

/// 按住說話、放開結束；說完把文字交給 `onText`（放進輸入框）。
struct MicButton: View {
    @StateObject private var rec = VoiceRecorder()
    @Binding var liveText: String
    var onText: (String) -> Void
    @State private var before = ""

    var body: some View {
        Image(systemName: rec.isRecording ? "waveform.circle.fill" : "mic.fill")
            .font(.system(size: rec.isRecording ? 30 : 20))
            .foregroundStyle(rec.isRecording ? Color.red : Theme.secondary)
            .frame(width: 32, height: 34)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !rec.isRecording {
                            before = liveText
                            rec.start()
                        }
                    }
                    .onEnded { _ in
                        Task {
                            let t = await rec.stop()
                            if !t.isEmpty { onText(t) } else { liveText = before }
                        }
                    }
            )
            .onChange(of: rec.text) { _, t in
                if rec.isRecording, !t.isEmpty { liveText = before.isEmpty ? t : before + " " + t }
            }
            .alert(rec.error ?? "", isPresented: Binding(get: { rec.error != nil }, set: { if !$0 { rec.error = nil } })) {
                Button("好") { rec.error = nil }
            }
            .accessibilityLabel("按住說話")
            .accessibilityIdentifier("voice.mic")
    }
}

/// 轉檔時「這段已經餵過了」的旗標（closure 不能改外面的 var）。
final class FedFlag: @unchecked Sendable {
    var value = false
}
