import Accelerate
import AVFoundation
import SoundAnalysis
import whisper

/// Whisper large-v3-turbo on the GPU. Whisper isn't a streaming model, so two things make it feel live:
/// its 30 second window is cut to the length of the clip, and it transcribes while the user is still talking.
final class Voice: @unchecked Sendable {
    static let file = Claude.home.appendingPathComponent("whisper-large-v3-turbo-q5.bin")
    static var source = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin")!
    static let bytes = 574_041_195
    static let sha256 = "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"
    static var installed: Bool { ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int) == bytes }

    var onLevel: (Float) -> Void = { _ in }
    var onText: (String) -> Void = { _ in }

    private let queue = DispatchQueue(label: "flick.whisper", qos: .userInteractive)
    private var ctx: OpaquePointer?
    private var unload: DispatchWorkItem?

    private var engine: AVAudioEngine?
    private let lock = NSLock()
    private var samples: [Float] = []
    private var listening = false
    private let abort = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
    private var draft: (text: String, upTo: Int)?

    init() { abort.initialize(to: false) }

    // MARK: Microphone

    /// Push to talk: everything between key down and key up.
    func start() throws {
        lock.withLock { samples.removeAll(keepingCapacity: true); listening = true; draft = nil }
        queue.async { self.load() }
        try open(shared: false) { [weak self] chunk in
            guard let self else { return }
            lock.withLock { if self.listening { self.samples += chunk } }
        }
        queue.async { self.preview() }
    }

    /// `shared` removes the Mac's own sound from the microphone, so a video playing here is not taken for a person.
    private func open(shared: Bool, _ each: @escaping ([Float]) -> Void) throws {
        shut()
        let e = AVAudioEngine()
        let input = e.inputNode
        if shared, (try? input.setVoiceProcessingEnabled(true)) != nil {
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let from = input.outputFormat(forBus: 0)
        // Echo removal hands over several channels. The cleaned voice is the first one.
        guard from.sampleRate > 0, let one = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: from.sampleRate, channels: 1, interleaved: false),
              let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: one, to: to) else { throw Miss("no microphone found") }
        input.installTap(onBus: 0, bufferSize: 1024, format: from) { [weak self] buf, _ in
            guard let self, let src = buf.floatChannelData?[0], let mono = AVAudioPCMBuffer(pcmFormat: one, frameCapacity: buf.frameLength) else { return }
            mono.frameLength = buf.frameLength
            mono.floatChannelData![0].update(from: src, count: Int(buf.frameLength))
            let n = AVAudioFrameCount(Double(buf.frameLength) * 16000 / from.sampleRate) + 32
            guard let o = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: n) else { return }
            var given = false
            conv.convert(to: o, error: nil) { _, s in
                if given { s.pointee = .noDataNow; return nil }
                given = true; s.pointee = .haveData; return mono
            }
            guard let p = o.floatChannelData?[0], o.frameLength > 0 else { return }
            let chunk = Array(UnsafeBufferPointer(start: p, count: Int(o.frameLength)))
            each(chunk)
            onLevel(Voice.loud(chunk[...]))
        }
        e.prepare()
        try e.start()
        engine = e
    }

    private func shut() { engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil }

    // MARK: Always listening

    private var room = Room()
    private(set) var free = false
    var running: Bool { engine?.isRunning == true }

    /// Stays on and hands over each thing said, one utterance at a time. Audio is dropped as soon as it is text.
    func listen(shared: Bool = true, start: @escaping () -> Void, heard: @escaping (_ text: String, _ loud: Float, _ held: Bool) -> Void) throws {
        free = true
        room = Room()
        queue.async { self.load() }
        try open(shared: shared) { [weak self] chunk in
            guard let self else { return }
            switch lock.withLock({ self.room.feed(chunk) }) {
            case .began: start()
            case .ended(let s, let loud, let held): hearLater(s, loud, held, heard)
            case .quiet: break
            }
        }
        finish = { [weak self] in
            guard let self, case .ended(let s, let loud, let held) = lock.withLock({ self.room.cut() }) else { return false }
            hearLater(s, loud, held, heard); return true
        }
    }
    private var finish: (() -> Bool)?

    /// Holding the shortcut while always listening means "this one is for you".
    func hold() { lock.withLock { room.hold() } }
    @discardableResult func letGo() -> Bool { finish?() ?? false }
    func forget() { lock.withLock { room = Room() } }

    func deafen() { free = false; finish = nil; shut(); rest() }

    private func hearLater(_ s: [Float], _ loud: Float, _ held: Bool, _ heard: @escaping (String, Float, Bool) -> Void) {
        queue.async {
            // Typing, coughs, music and fans stop here. Whisper turns noise into words, so it only gets to hear voices.
            guard held || Voice.spoken(s) > 0.5 else { heard("", loud, held); return }
            self.load(); heard(self.hear(s, name: true), loud, held)
        }
    }

    /// Stops the microphone and returns what was said.
    func stop() async -> String {
        // The last syllable is still in the audio buffer when the key goes up.
        try? await Task.sleep(for: .milliseconds(70))
        shut()
        let s = lock.withLock { listening = false; return samples }
        // Nothing but silence since the last live pass: its text is already final.
        if let d = lock.withLock({ draft }), s.count - d.upTo < 16000 * 2, Voice.loud(s[min(d.upTo, s.count)...]) < 0.006 { rest(); return d.text }
        abort.pointee = true
        return await withCheckedContinuation { c in
            queue.async {
                self.abort.pointee = false
                self.load()
                let t = self.hear(s)
                self.rest()
                c.resume(returning: t)
            }
        }
    }

    func cancel() {
        shut()
        lock.withLock { listening = false }
        abort.pointee = true
        queue.async { self.abort.pointee = false }
        rest()
    }

    private func preview() {
        guard lock.withLock({ listening }) else { return }
        let s = lock.withLock { samples }
        // Under a second there is too little to go on and Whisper guesses words nobody said.
        if s.count > 16000, s.count - (lock.withLock { draft?.upTo } ?? 0) > 16000 / 4 {
            load()
            let t = hear(s)
            if lock.withLock({ listening }), !abort.pointee {
                lock.withLock { draft = (t, s.count) }
                if !t.isEmpty { onText(t) }
            }
        }
        queue.asyncAfter(deadline: .now() + 0.12) { self.preview() }
    }

    // MARK: Whisper

    /// The first load after a restart takes a few seconds. Doing it at launch hides that.
    func warm() { queue.async { self.load(); if !self.lock.withLock({ self.listening }) { self.release() } } }

    private func load() {
        unload?.cancel()
        guard ctx == nil, Voice.installed else { return }
        whisper_log_set({ _, _, _ in }, nil)
        var c = whisper_context_default_params()
        c.use_gpu = true
        c.flash_attn = true
        ctx = whisper_init_from_file_with_params(Voice.file.path, c)
    }

    /// Gives the memory back after a few quiet minutes. Loading again takes about a quarter of a second.
    private func rest() {
        unload?.cancel()
        if free { return }
        let w = DispatchWorkItem { self.release() }
        unload = w
        queue.asyncAfter(deadline: .now() + 300, execute: w)
    }
    private func release() { if let ctx { whisper_free(ctx) }; ctx = nil }
    func shutdown() { abort.pointee = true; queue.sync { self.release() } }

    /// `name` is for always listening, which starts with the safer window.
    func hear(_ s: [Float], name: Bool = false) -> String {
        guard ctx != nil, s.count > 16000 / 4, Voice.peak(s) > 0.008 else { return "" }
        let secs = Double(s.count) / 16000
        // Always listening has no preview to hide a retry behind, so it starts with the safer window: a steady 0.4 s.
        let quick = pass(s, window: secs > 26 ? 0 : min(1500, max(name ? 512 : 0, Int32((secs + 2) * 50))), secs, name)
        // The short window sometimes says things twice, and doing something twice is the worst kind of mistake.
        // Those get a second pass with more room (0.4 s), and the full window (1.5 s) only if that repeats too.
        guard secs <= 26, Voice.repeats(quick) else { return quick }
        let again = pass(s, window: min(1500, max(name ? 768 : 512, Int32((secs + 5) * 50))), secs, name)
        return Voice.repeats(again) ? pass(s, window: 0, secs, name) : again
    }

    private func pass(_ s: [Float], window: Int32, _ secs: Double, _ name: Bool) -> String {
        guard let ctx else { return "" }
        var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        p.print_progress = false; p.print_realtime = false; p.print_timestamps = false; p.print_special = false
        // Timing marks stay on. Without them the short window makes Whisper loop on short phrases ("Hello. Hello. Hello.").
        p.no_timestamps = false; p.no_context = true; p.suppress_nst = true
        p.temperature_inc = 0
        p.n_threads = 4
        p.audio_ctx = window
        p.single_segment = secs <= 26
        // Nobody says more words than this in that time, so a runaway stops early.
        if secs <= 26 { p.max_tokens = Int32(secs * 9) + 16 }
        p.abort_callback = { $0!.assumingMemoryBound(to: Bool.self).pointee }
        p.abort_callback_user_data = UnsafeMutableRawPointer(abort)
        // Never give Whisper an example sentence here. It says it back when it hears only noise, and Flick would obey.
        let ok = "en".withCString { l in
            p.language = l
            return s.withUnsafeBufferPointer { whisper_full(ctx, p, $0.baseAddress, Int32($0.count)) }
        }
        guard ok == 0 else { return "" }
        let t = (0..<whisper_full_n_segments(ctx)).filter { whisper_full_get_segment_no_speech_prob(ctx, $0) < 0.7 }
            .map { String(cString: whisper_full_get_segment_text(ctx, $0)) }.joined()
        return t.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|♪"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// How sure macOS is that there is a voice in this, from 0 to 1. Its built-in sound classifier, on this Mac.
    static func spoken(_ s: [Float]) -> Double {
        let n = max(s.count, 16000)
        guard let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n)),
              let r = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return 0 }
        b.frameLength = AVAudioFrameCount(n)
        for i in 0..<n { b.floatChannelData![0][i] = i < s.count ? s[i] : 0 }
        r.windowDuration = CMTime(seconds: 0.975, preferredTimescale: 16000); r.overlapFactor = 0.5
        final class Ear: NSObject, SNResultsObserving {
            var best = 0.0
            func request(_: SNRequest, didProduce x: SNResult) {
                guard let x = x as? SNClassificationResult else { return }
                best = max(best, ["speech", "whispering", "shout"].compactMap { x.classification(forIdentifier: $0)?.confidence }.max() ?? 0)
            }
        }
        let ear = Ear(), a = SNAudioStreamAnalyzer(format: f)
        guard (try? a.add(r, withObserver: ear)) != nil else { return 0 }
        a.analyze(b, atAudioFramePosition: 0); a.completeAnalysis()
        return ear.best
    }

    /// True if any word or run of words is said twice in a row.
    static func repeats(_ t: String) -> Bool {
        let w = t.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }
        guard w.count > 1 else { return false }
        for n in 1...(w.count / 2) {
            for i in 0...(w.count - 2 * n) where w[i..<i + n].elementsEqual(w[i + n..<i + 2 * n]) { return true }
        }
        return false
    }

    func hear(file: String) async -> String {
        let s = Voice.samples(file)
        return await withCheckedContinuation { c in queue.async { self.load(); c.resume(returning: self.hear(s)) } }
    }

    func hear(samples s: [Float]) async -> String {
        await withCheckedContinuation { c in queue.async { self.load(); c.resume(returning: self.hear(s, name: true)) } }
    }

    func live(file: String) async -> [String] {
        let s = Voice.samples(file)
        return await withCheckedContinuation { c in queue.async {
            self.load()
            c.resume(returning: stride(from: 16000, through: s.count, by: 6400).map { self.hear(Array(s[..<$0])) })
        } }
    }

    static func samples(_ file: String) -> [Float] {
        guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: file), commonFormat: .pcmFormatFloat32, interleaved: false),
              let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: b)) != nil else { return [] }
        return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
    }

    static func loud(_ s: ArraySlice<Float>) -> Float {
        guard !s.isEmpty else { return 0 }
        return s.withUnsafeBufferPointer { b in var r: Float = 0; vDSP_rmsqv(b.baseAddress!, 1, &r, vDSP_Length(b.count)); return r }
    }
    private static func peak(_ s: [Float]) -> Float {
        var top: Float = 0
        for i in stride(from: 0, to: s.count, by: 1600) { top = max(top, loud(s[i..<min(i + 1600, s.count)])) }
        return top
    }
}
