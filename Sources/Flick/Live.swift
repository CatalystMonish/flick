import AVFoundation
import Speech

/// The Mac's own dictation, on this Mac. It writes each word about a third of a second after it is said, which Whisper can't.
/// It hears a little worse, so it only starts things early and gives Claude a second opinion. Whisper has the last word.
final class Live: @unchecked Sendable {
    /// Everything it has heard of this sentence so far, each time that changes.
    var onText: (String) -> Void = { _ in }

    private let lock = NSLock()
    private var feed: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzer: SpeechAnalyzer?, reader: Task<Void, Never>?
    private var fed = 0, from = 0
    private var done: [(at: Int, text: String)] = [], now: (at: Int, text: String)?
    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!

    var ready: Bool { lock.withLock { feed != nil } }
    /// What it heard of the current sentence.
    var text: String { lock.withLock { joined } }
    private var joined: String {
        (done + (now.map { [$0] } ?? [])).filter { $0.at >= from - 1600 }.map(\.text).joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Starts it, or starts it again with new names. Without it everything still works, only later.
    func open(_ names: [String]) async {
        close()
        guard await DictationTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == "en-US" }) else { return }
        let t = DictationTranscriber(locale: Locale(identifier: "en_US"), contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange])
        let a = SpeechAnalyzer(modules: [t], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        let c = AnalysisContext()
        c.contextualStrings[.general] = names
        let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
        do {
            try await a.setContext(c)
            try await a.prepareToAnalyze(in: Live.format)
            try await a.start(inputSequence: stream)
        } catch { return }
        let reader = Task { [weak self] in
            do {
                for try await r in t.results {
                    guard let self else { return }
                    let at = Int(max(0, r.range.start.seconds.isFinite ? r.range.start.seconds : 0) * 16000), s = String(r.text.characters)
                    let (text, new) = lock.withLock { () -> (String, Bool) in
                        let before = joined
                        if r.isFinal { done.append((at, s)); now = nil } else { now = (at, s) }
                        return (joined, joined != before)
                    }
                    if new { onText(text) }
                }
            } catch {}
            // It stopped by itself. The next sentence goes without it.
            self?.lock.withLock { self?.feed = nil }
        }
        lock.withLock { analyzer = a; self.feed = feed; self.reader = reader; fed = 0; from = 0; done = []; now = nil }
    }

    /// A sentence begins, or goes on after a pause.
    func begin(_ s: [Float], new: Bool) {
        lock.withLock { if new { from = fed; done = []; now = nil } }
        add(s)
    }

    func add(_ s: [Float]) {
        guard !s.isEmpty, let f = lock.withLock({ () -> AsyncStream<AnalyzerInput>.Continuation? in fed += feed == nil ? 0 : s.count; return feed }),
              let b = AVAudioPCMBuffer(pcmFormat: Live.format, frameCapacity: AVAudioFrameCount(s.count)) else { return }
        b.frameLength = AVAudioFrameCount(s.count)
        for i in s.indices { b.int16ChannelData![0][i] = Int16(max(-1, min(1, s[i])) * 32767) }
        f.yield(AnalyzerInput(buffer: b))
    }

    /// The sentence is over. Settles it, so nothing old is dragged into the next one.
    func end() {
        guard let a = lock.withLock({ feed == nil ? nil : analyzer }) else { return }
        Task { try? await a.finalize(through: nil) }
    }

    func close() {
        let (a, f, r) = lock.withLock { () -> (SpeechAnalyzer?, AsyncStream<AnalyzerInput>.Continuation?, Task<Void, Never>?) in
            defer { analyzer = nil; feed = nil; reader = nil; done = []; now = nil }
            return (analyzer, feed, reader)
        }
        f?.finish(); r?.cancel()
        if let a { Task { await a.cancelAndFinishNow() } }
    }
}
