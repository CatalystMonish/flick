import AVFoundation

/// The setup's sound: someone humming with closed lips. Every finished step adds a voice to the chord. Made here, there is no audio file.
@MainActor
final class Hum {
    private let synth = Synth()
    private var engine: AVAudioEngine?
    private var rest: Task<Void, Never>?
    private var watch: Any?
    var muted = false { didSet { apply() } }
    /// 0 is silence. One voice from the start, up to six.
    var volume: Float = 0 { didSet { apply() } }
    var voices = 1 { didSet { synth.dial[1] = Float(voices) } }
    /// How loud it is right now, 0 to 1. The flame moves with it, also when the sound is off.
    var level: Float { synth.dial[2] * (engine == nil ? 0 : 1) }

    func chime(_ n: Int) { synth.dial[3] = Float(n) }
    func finale() { synth.dial[3] = 100 }

    private func apply() {
        let v = muted ? 0 : volume
        synth.dial[0] = v
        rest?.cancel()
        if v > 0 { start() } else { rest = Task { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { stop() } } }
    }

    private func start() {
        guard engine == nil else { return }
        let e = AVAudioEngine()
        synth.attach(e)
        e.prepare()
        guard (try? e.start()) != nil else { return }
        engine = e
        // Headphones were plugged in or taken out.
        watch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.stop(); if !self.muted, self.volume > 0 { self.start() } }
        }
    }
    func stop() {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil; engine?.stop(); engine = nil
    }

    /// Writes it to a file instead of playing it: silence, then a voice every two seconds, then the finale.
    static func write(_ to: URL) throws {
        let e = AVAudioEngine(), s = Synth(), f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        try e.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 2400)
        s.attach(e); try e.start()
        let out = try AVAudioFile(forWriting: to, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16])
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 2400)!
        for i in 0..<(20 * 23) {
            let t = Double(i) / 20
            s.dial[0] = t < 18.5 ? 1 : 0
            if i % 40 == 0, t >= 5, t <= 13 { s.dial[1] += 1; s.dial[3] = s.dial[1] }
            if i == 310 { s.dial[3] = 100 }
            if i == 0 { s.dial[1] = 1 }
            guard try e.renderOffline(2400, to: b) == .success else { continue }
            try out.write(from: b)
        }
    }

    private final class Synth: @unchecked Sendable {
        /// volume, voices, level, bell. Single floats, so the audio thread never waits for anyone.
        let dial = UnsafeMutablePointer<Float>.allocate(capacity: 4)
        private let rate: Float = 48000
        /// D major with an added ninth, low to high.
        private let notes: [Float] = [146.83, 220, 293.66, 369.99, 440, 659.26]
        private let gains: [Float] = [0.30, 0.20, 0.17, 0.12, 0.09, 0.05]
        private let wave: [Float]
        private var amp = [Float](repeating: 0, count: 6), age = [Float](repeating: 0, count: 6)
        private var left = [Float](repeating: 0, count: 6), right = [Float](repeating: 0.37, count: 6)
        private var vol: Float = 0, time: Float = 0, soft: (Float, Float) = (0, 0)
        private var bells: [(f: Float, t: Float, a: Float)] = []

        init() {
            dial.initialize(repeating: 0, count: 4); dial[1] = 1
            // Closed lips let the low overtones through and little else.
            let parts: [Float] = [1, 0.46, 0.2, 0.09, 0.05, 0.02]
            wave = (0...2048).map { i in parts.enumerated().reduce(0) { $0 + $1.element * sin(2 * .pi * Float(i % 2048) / 2048 * Float($1.offset + 1)) } }
            bells.reserveCapacity(16)
        }
        deinit { dial.deallocate() }

        func attach(_ e: AVAudioEngine) {
            let f = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!
            let node = AVAudioSourceNode(format: f) { [self] _, _, n, list in
                let b = UnsafeMutableAudioBufferListPointer(list)
                fill(b[0].mData!.assumingMemoryBound(to: Float.self), b[1].mData!.assumingMemoryBound(to: Float.self), Int(n))
                return noErr
            }
            let room = AVAudioUnitReverb(); room.loadFactoryPreset(.largeHall2); room.wetDryMix = 34
            e.attach(node); e.attach(room)
            e.connect(node, to: room, format: f); e.connect(room, to: e.mainMixerNode, format: f)
        }

        private func look(_ p: Float) -> Float {
            let x = p * 2048, i = Int(x), k = x - Float(i)
            return wave[i] * (1 - k) + wave[i + 1] * k
        }

        private func fill(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
            if dial[3] > 0 {
                let b = Int(dial[3]); dial[3] = 0
                if b == 100 { for (i, f) in [587.33, 739.99, 880, 1174.66, 1479.98, 1760].enumerated() { bells.append((Float(f), Float(i) * -0.11, 0.11)) } }
                else { let f = [587.33, 659.26, 739.99, 880, 987.77, 1174.66][max(0, b - 1) % 6]; bells.append((Float(f), 0, 0.1)); bells.append((Float(f) * 1.5, -0.09, 0.06)) }
            }
            let up = 1 / (rate * 1.1), down = 1 / (rate * 0.45), want = dial[0], on = Int(dial[1]), dt = 1 / rate
            var peak: Float = 0
            for i in 0..<n {
                vol += (want - vol) * (want > vol ? up : down)
                time += dt; if time > 3600 { time -= 3600 }
                // Breathing, about nine seconds in and out.
                let breath = 0.74 + 0.26 * sin(2 * .pi * 0.11 * time)
                var a: Float = 0, b: Float = 0
                for v in 0..<6 {
                    let goal: Float = v < on ? gains[v] : 0
                    if goal > 0 { age[v] += dt } else if amp[v] < 0.001 { age[v] = 0 }
                    amp[v] += (goal - amp[v]) * up * 1.6
                    guard amp[v] > 0.0005 else { continue }
                    // People slide up into a note and only then let it waver.
                    let slide = -0.085 * exp(-age[v] * 4.5), waver = 0.0032 * min(1, age[v] * 0.5) * sin(2 * .pi * (4.7 + Float(v) * 0.23) * time + Float(v))
                    let step = notes[v] * (1 + slide + waver) * dt
                    left[v] += step * 1.0011; right[v] += step * 0.9989
                    if left[v] >= 1 { left[v] -= 1 }; if right[v] >= 1 { right[v] -= 1 }
                    let tilt: Float = v % 2 == 0 ? 0.12 : -0.12
                    a += look(left[v]) * amp[v] * (1 + tilt); b += look(right[v]) * amp[v] * (1 - tilt)
                }
                soft.0 += (a - soft.0) * 0.16; soft.1 += (b - soft.1) * 0.16
                a = soft.0 * vol * breath; b = soft.1 * vol * breath
                peak = max(peak, abs(a))
                for k in bells.indices {
                    bells[k].t += dt
                    let t = bells[k].t; guard t > 0 else { continue }
                    let w = 2 * .pi * bells[k].f * t, s = (sin(w) * exp(-t * 2.4) + 0.35 * sin(w * 2.76) * exp(-t * 7)) * min(1, t * 250) * bells[k].a * vol
                    a += s * (k % 2 == 0 ? 1 : 0.7); b += s * (k % 2 == 0 ? 0.7 : 1)
                }
                l[i] = a * 0.5; r[i] = b * 0.5
            }
            bells.removeAll { $0.t > 3 }
            dial[2] = max(min(1, peak * 2.4), dial[2] * 0.9)
        }
    }
}
