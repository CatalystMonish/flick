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
        if !along.ready { write() }
        along.begin([], new: true)
        queue.async { self.load() }
        try open(shared: false) { [weak self] chunk in
            guard let self else { return }
            lock.withLock { if self.listening { self.samples += chunk } }
            along.add(chunk)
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
    /// `also` is what the Mac's own dictation made of it, when that is something else.
    typealias Said = (_ text: String, _ also: String, _ loud: Float, _ held: Bool, _ at: Date) -> Void
    /// Writes along while the user is still speaking.
    let along = Live()
    private struct Part { var id = 0, s: [Float] = [], tail: [Float] = [], loud: Float = 0, held = false, at = Date(), text: String?, done = Date() }
    /// Said but not handed over yet. If the user goes on talking it grows. Only a voice can hold it up, never a noise.
    private var waiting: Part?
    private var parts = 0, began = Date(), looked = 0, voiced = false, checking = false, working = false
    /// Tells voices from other sounds, apart from Whisper so neither waits for the other.
    private let ear = DispatchQueue(label: "flick.ear", qos: .userInteractive)
    /// True while a task runs. Then "stop" has to get through, whatever else is making a noise.
    var busy: Bool { get { lock.withLock { working } } set { lock.withLock { working = newValue } } }
    private(set) var free = false
    var running: Bool { engine?.isRunning == true }

    /// Stays on and hands over each thing said, one utterance at a time. Audio is dropped as soon as it is text.
    /// `at` is when the user started saying it.
    func listen(shared: Bool = true, start: @escaping () -> Void, heard: @escaping Said) throws {
        free = true
        room = Room()
        queue.async { self.load(); _ = self.names; _ = Names.plain("ready") }
        write()
        try open(shared: shared, take(start, heard))
        finish = { [weak self] in
            guard let self else { return false }
            if case .ended(let s, let loud, let held) = lock.withLock({ self.room.cut() }) { ended(s, loud, held, heard); return true }
            return lock.withLock { self.waiting != nil }
        }
    }

    /// Gets the live listener ready with the names of today.
    func write() { Task.detached { [along] in await along.open(Array(Names.list().prefix(100))) } }

    /// What happens to each bit of sound. The tests call this with a recording.
    func take(_ start: @escaping () -> Void, _ heard: @escaping Said) -> ([Float]) -> Void {
        { [weak self] chunk in
            guard let self else { return }
            let (e, n) = lock.withLock { (self.room.feed(chunk), self.room.length) }
            if case .began = e {} else if n > 0 { along.add(chunk) }
            switch e {
            case .began:
                let (s, new) = lock.withLock { (self.room.current, self.waiting == nil) }
                along.begin(s, new: new)
                lock.withLock { self.looked = 0; self.voiced = false; if self.waiting == nil { self.began = Date() } }
                start()
            case .ended(let s, let loud, let held): along.add(chunk); along.end(); ended(s, loud, held, heard)
            case .nothing: if lock.withLock({ self.waiting == nil }) { heard("", "", 0, false, Date()) }
            case .quiet:
                // A sound that goes on: music, a game, or a long sentence.
                if n - lock.withLock({ self.looked }) > 16000 * 6 / 10, n > 16000 * 8 / 10 { lock.withLock { self.looked = n }; glance(heard) }
            }
        }
    }
    private var finish: (() -> Bool)?

    /// Holding the shortcut while always listening means "this one is for you".
    func hold() { lock.withLock { room.hold() } }
    @discardableResult func letGo() -> Bool { finish?() ?? false }
    func forget() { lock.withLock { room = Room(); waiting = nil } }

    func deafen() { free = false; finish = nil; shut(); along.close(); lock.withLock { waiting = nil }; rest() }

    /// Looks into a sound that hasn't ended. With music on there is never a silence, so the voice ending has to count as the end.
    private func glance(_ heard: @escaping Said) {
        ear.async {
            let s = self.lock.withLock { self.room.current }
            guard s.count > 16000 / 2 else { return }
            let v = Voice.spoken(Array(s.suffix(16000)))
            if v > 0.5 {
                let look = self.lock.withLock { () -> Bool in self.voiced = true; if self.working, !self.checking { self.checking = true; return true }; return false }
                if look { self.queue.async {
                    self.load()
                    let t = self.quick(Array(s.suffix(16000 * 5 / 2)))
                    self.lock.withLock { self.checking = false }
                    if Gate.stops(t) { self.lock.withLock { self.room = Room(); self.waiting = nil }; heard(t, "", Voice.loud(s.suffix(16000)), false, Date()) }
                } }
            } else if v < 0.3, self.lock.withLock({ self.voiced }), case .ended(let u, let loud, let held) = self.lock.withLock({ self.voiced = false; return self.room.cut() }) {
                self.ended(u, loud, held, heard)
            }
        }
    }

    private func ended(_ s: [Float], _ loud: Float, _ held: Bool, _ heard: @escaping Said) {
        ear.async {
            // Typing, coughs, music and game sounds stop here. Whisper turns noise into words, so it only gets to hear voices.
            guard held || Voice.spoken(s) > 0.5 else { if self.lock.withLock({ self.waiting == nil }) { heard("", "", loud, held, Date()) }; return }
            let (id, more) = self.lock.withLock { () -> (Int, Bool) in
                let w = self.waiting
                self.parts += 1
                self.waiting = Part(id: self.parts, s: (w?.s ?? []) + s, tail: s, loud: max(w?.loud ?? 0, loud), held: held || w?.held == true, at: w?.at ?? self.began)
                return (self.parts, w != nil)
            }
            if more { self.abort.pointee = true; self.queue.async { self.abort.pointee = false } }
            self.queue.async {
                guard let w = self.lock.withLock({ self.waiting?.id == id ? self.waiting : nil }) else { return }
                self.load()
                if self.busy, w.tail.count < 16000 * 2, case let t = self.quick(w.tail), Gate.stops(t) { self.lock.withLock { self.waiting = nil }; heard(t, "", w.loud, w.held, w.at); return }
                let t = self.hear(w.s)
                guard self.lock.withLock({ guard self.waiting?.id == id else { return false }; self.waiting?.text = t; self.waiting?.done = Date(); return true }) else { return }
                self.settle(id, heard)
            }
        }
    }

    /// Hands it over, unless the user is still talking or stopped in the middle of a thought.
    private func settle(_ id: Int, _ heard: @escaping Said, after: Double = 0) {
        ear.asyncAfter(deadline: .now() + after) {
            guard let w = self.lock.withLock({ self.waiting?.id == id ? self.waiting : nil }), let t = w.text else { return }
            let now = self.lock.withLock { self.room.current }, late = Date().timeIntervalSince(w.done)
            if !w.held, late < 4, w.s.count < 16000 * 20 {
                if !now.isEmpty, now.count < 16000 * 6 / 10 || Voice.spoken(Array(now.suffix(16000))) > 0.5 { self.settle(id, heard, after: 0.15); return }
                if late < 1, Voice.hangs(t) { self.settle(id, heard, after: 0.1); return }
            }
            guard self.lock.withLock({ guard self.waiting?.id == id else { return false }; self.waiting = nil; return true }) else { return }
            let also = self.along.text
            self.along.end()
            heard(t, Voice.words(also) == Voice.words(t) ? "" : also, w.loud, w.held, w.at)
        }
    }

    /// "Open my shopping list and" is not finished.
    static func hangs(_ t: String) -> Bool {
        ["and", "or", "but", "the", "a", "an", "with", "my", "then", "because", "if", "um", "uh", "to", "of", "from", "so"].contains(words(t).last ?? "")
    }

    /// Only to find out whether it was "stop". Fast, and not for anything else.
    private func quick(_ s: [Float]) -> String {
        guard ctx != nil, s.count > 16000 / 4 else { return "" }
        return pass(s, window: 512, Double(s.count) / 16000, "")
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

    /// Whisper gets the user's names and enough room to use them. With the names but a short window it repeats itself.
    func hear(_ s: [Float]) -> String {
        guard ctx != nil, s.count > 16000 / 4, Voice.peak(s) > 0.008 else { return "" }
        let secs = Double(s.count) / 16000
        // Most sentences are clear at once. Only the others are worth the longer listen, with the names and a wide window.
        if Voice.quickly, secs < 9 {
            let t = pass(s, window: 512, secs, "")
            // A word that isn't in the dictionary is probably a name, heard wrong.
            // With the Mac's own version next to it, Claude can work out a name from the two faster than Whisper can hear it again.
            if abort.pointee || (!Voice.repeats(t) && (!along.text.isEmpty || sure > Voice.enough && Voice.words(t).allSatisfy { Names.plain($0[...]) })) { return t }
        }
        let room = secs > 26 ? 0 : min(1500, max(Voice.window, Int32((secs + 2) * 50)))
        let t = pass(s, window: room, secs, names)
        // The names alone, or something said twice, is Whisper talking to itself. Then it listens again without them.
        guard !abort.pointee, secs <= 26, Voice.repeats(t) || echo(t) else { return t }
        let again = pass(s, window: room, secs, "")
        return Voice.repeats(again) ? pass(s, window: 0, secs, "") : again
    }
    static var window: Int32 = 1000
    static var quickly = true, enough = 0.45
    /// How sure Whisper was of the word it was least sure of, from 0 to 1.
    private(set) var sure = 0.0

    private var hint: (text: String, words: Set<String>, at: Date) = ("", [], .distantPast)
    private var names: String {
        // Made again when the memory changes, or after an hour.
        let changed = (try? FileManager.default.attributesOfItem(atPath: Memory.file.path))?[.modificationDate] as? Date ?? .distantPast
        if changed > hint.at || Date().timeIntervalSince(hint.at) > 3600, let ctx {
            var l: [String] = []
            for n in Names.list() { if whisper_token_count(ctx, (l + [n]).joined(separator: ", ")) > 180 { break }; l.append(n) }
            hint = (l.joined(separator: ", "), Set(l.flatMap(Voice.words)), Date())
        }
        return hint.text
    }
    /// Three or more of the names and nothing else. A person says at least one other word.
    private func echo(_ t: String) -> Bool { let w = Voice.words(t); return w.count > 2 && w.allSatisfy(hint.words.contains) }
    private static func words(_ t: String) -> [String] { t.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init) }

    private func pass(_ s: [Float], window: Int32, _ secs: Double, _ names: String) -> String {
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
        // Only names here, never a sentence. Whisper says it back when it hears only noise, and Flick would obey.
        let ok = "en".withCString { l in names.withCString { n in
            p.language = l
            if !names.isEmpty { p.initial_prompt = n }
            return s.withUnsafeBufferPointer { whisper_full(ctx, p, $0.baseAddress, Int32($0.count)) }
        } }
        guard ok == 0 else { sure = 0; return "" }
        sure = least()
        let t = (0..<whisper_full_n_segments(ctx)).filter { whisper_full_get_segment_no_speech_prob(ctx, $0) < 0.7 }
            .map { String(cString: whisper_full_get_segment_text(ctx, $0)) }.joined()
        return t.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|♪"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func least() -> Double {
        guard let ctx else { return 0 }
        let end = whisper_token_eot(ctx)
        var low = 1.0, word = 1.0
        for g in 0..<whisper_full_n_segments(ctx) {
            for i in 0..<whisper_full_n_tokens(ctx, g) where whisper_full_get_token_id(ctx, g, i) < end {
                let t = String(cString: whisper_full_get_token_text(ctx, g, i))
                guard t.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                // A long word is made of pieces, and one bad piece spoils it.
                let p = Double(whisper_full_get_token_p(ctx, g, i))
                word = t.hasPrefix(" ") ? p : min(word, p)
                // "Flick" is never sure. What is made of it is decided later.
                if low == 1, t.lowercased().hasSuffix("lick") { continue }
                low = min(low, word)
            }
        }
        return low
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

    /// The dictation's version of what was just said, if it differs.
    func second(_ t: String) -> String { let a = along.text; along.end(); return Voice.words(a) == Voice.words(t) ? "" : a }

    /// True if any word or run of words is said twice in a row.
    static func repeats(_ t: String) -> Bool {
        let w = words(t)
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
        await withCheckedContinuation { c in queue.async { self.load(); c.resume(returning: self.hear(s)) } }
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
