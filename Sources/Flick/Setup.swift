import AppKit
import AVFoundation
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// Everything Flick needs, and how to get it.
@MainActor @Observable
final class Checks {
    var way = Claude.way { didSet { if way != oldValue { Claude.way = way } } }
    /// The Claude plan Claude Code is signed in with, nil when it isn't.
    var plan: String?
    var keyed = false
    var installed = true
    var installing = false
    var checking = false
    var trouble = ""
    var signingIn: Process?

    var access = false
    var screen = false
    var mic = false
    var micDenied = false

    var model = false
    /// Bytes so far, nil when nothing is being downloaded.
    var got: Int64?
    var pace = 0.0
    var proving = false
    var problem = ""

    var claude: Bool { way == .key ? keyed : plan != nil }
    var ready: Bool { claude && access }
    var planName: String { plan.map { $0.isEmpty ? "your Claude account" : "your \($0.prefix(1).uppercased() + $0.dropFirst()) plan" } ?? "" }

    /// Tests put in what they want to see.
    @ObservationIgnored var pretend = false

    func refresh() async { look(); await ask() }

    /// The quick ones.
    func look() {
        if pretend { return }
        installed = Claude.path != nil
        keyed = Claude.Key.value != nil
        access = AXIsProcessTrusted()
        let m = AVCaptureDevice.authorizationStatus(for: .audio)
        mic = m == .authorized; micDenied = m == .denied || m == .restricted
        screen = CGPreflightScreenCaptureAccess()
        model = Voice.installed
    }

    /// Asks Claude Code, which takes a moment. Until then nobody knows.
    var asked = false
    func ask() async {
        if pretend { return }
        plan = await Claude.plan(); asked = true
        if plan != nil, let p = signingIn { if p.isRunning { p.terminate() }; signingIn = nil }
        if let p = signingIn, !p.isRunning { signingIn = nil }
    }

    // MARK: Claude

    func signIn() {
        trouble = ""
        if let p = signingIn, p.isRunning { p.terminate() }
        signingIn = Claude.signIn()
        if signingIn == nil { trouble = "Claude Code didn’t start. Try installing it again." }
    }

    func installClaude() {
        guard !installing else { return }
        installing = true; trouble = ""
        Task {
            let ok = await Task.detached {
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = ["-c", Claude.installer]
                p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { return false }
                p.waitUntilExit()
                return p.terminationStatus == 0
            }.value
            look(); installing = false
            if !ok || !installed { trouble = "That didn’t work. Check your connection and try again." }
        }
    }

    func use(key: String) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !checking, !k.isEmpty else { return }
        checking = true; trouble = ""
        Task {
            if let why = await Claude.Key.check(k) { trouble = why }
            else if !Claude.Key.save(k) { trouble = "The Keychain didn’t accept it. Unlock it and try again." }
            look(); checking = false
        }
    }
    func dropKey() { Claude.Key.save(nil); look() }

    // MARK: Permissions

    func askAccess() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
    func askMic() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { AVCaptureDevice.requestAccess(for: .audio) { _ in Task { @MainActor in self.look() } } }
        else { pane("Privacy_Microphone") }
    }
    func askScreen() { if !CGRequestScreenCaptureAccess() { pane("Privacy_ScreenCapture") } }
    private func pane(_ p: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(p)")!) }

    // MARK: Voice model

    private var resume: Data?

    func getModel() {
        guard got == nil, !proving else { return }
        problem = ""
        let free = (try? Claude.home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        if free < Int64(Voice.bytes) * 2 { problem = "Your Mac is almost full. Make about 1.2 GB of space and try again."; return }
        got = 0; pace = 0
        Task {
            do {
                var last = (Date(), Int64(0))
                let f = Fetch { n in Task { @MainActor in
                    let s = Date().timeIntervalSince(last.0)
                    if s > 0.5 { let now = Double(n - last.1) / s; self.pace = self.pace == 0 ? now : self.pace * 0.8 + now * 0.2; last = (Date(), n) }
                    if self.got != nil { self.got = n }
                } }
                let part = try await f.run(Voice.source, resume)
                resume = nil; got = nil
                try await adopt(part, move: true)
            } catch {
                resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
                problem = (error as? Miss)?.why ?? (resume == nil ? "The download failed. Check your connection and try again." : "The connection dropped. Continue where it stopped.")
            }
            got = nil; look()
        }
    }

    /// For people who already have the file somewhere.
    func pickModel() {
        let p = NSOpenPanel()
        p.message = "Choose ggml-large-v3-turbo-q5_0.bin"; p.allowedContentTypes = [.data]
        guard p.runModal() == .OK, let u = p.url else { return }
        problem = ""
        Task { do { try await adopt(u, move: false) } catch { problem = (error as? Miss)?.why ?? "That file can’t be read." } }
    }

    /// Only the exact file counts. Anything else could be damaged, or something else entirely.
    func adopt(_ u: URL, move: Bool) async throws {
        proving = true; defer { proving = false }
        try await Task.detached {
            var h = SHA256(); let f = try FileHandle(forReadingFrom: u)
            while let c = try f.read(upToCount: 1 << 22), !c.isEmpty { h.update(data: c) }
            guard h.finalize().map({ String(format: "%02x", $0) }).joined() == Voice.sha256 else {
                if move { try? FileManager.default.removeItem(at: u) }
                throw Miss(move ? "The download was damaged. Try again." : "That’s a different file. Flick needs ggml-large-v3-turbo-q5_0.bin.")
            }
            try? FileManager.default.removeItem(at: Voice.file)
            if move { try FileManager.default.moveItem(at: u, to: Voice.file) } else { try FileManager.default.copyItem(at: u, to: Voice.file) }
        }.value
        look()
    }
}

private final class Fetch: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let tick: @Sendable (Int64) -> Void
    var done: CheckedContinuation<URL, Error>?
    init(_ t: @escaping @Sendable (Int64) -> Void) { tick = t }
    func run(_ u: URL, _ resume: Data?) async throws -> URL {
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { s.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { done = $0; (resume.map { s.downloadTask(withResumeData: $0) } ?? s.downloadTask(with: u)).resume() }
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite _: Int64) { tick(w) }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo u: URL) {
        if let c = (t.response as? HTTPURLResponse)?.statusCode, c >= 400 { done?.resume(throwing: Miss("The download isn’t available right now (\(c)). Try again later.")); done = nil; return }
        let keep = Claude.home.appendingPathComponent("download.part")
        try? FileManager.default.removeItem(at: keep)
        do { try FileManager.default.moveItem(at: u, to: keep); done?.resume(returning: keep) } catch { done?.resume(throwing: error) }
        done = nil
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { if let e { done?.resume(throwing: e); done = nil } }
}

/// Listens to nothing but how loud it is, so the flame can dance to the user's voice.
final class Meter: @unchecked Sendable {
    private var engine: AVAudioEngine?
    private let now = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    var level: Float { fake ?? now.pointee }
    var fake: Float?
    init() { now.initialize(to: 0) }
    deinit { stop(); now.deallocate() }
    func start() {
        guard engine == nil, fake == nil else { return }
        let e = AVAudioEngine(), i = e.inputNode, f = i.outputFormat(forBus: 0)
        guard f.sampleRate > 0 else { return }
        i.installTap(onBus: 0, bufferSize: 1024, format: f) { [now] b, _ in
            guard let p = b.floatChannelData?[0] else { return }
            let v = min(1, Voice.loud(Array(UnsafeBufferPointer(start: p, count: Int(b.frameLength)))[...]) * 9)
            now.pointee = max(v < 0.05 ? 0 : v, now.pointee * 0.8)
        }
        e.prepare()
        if (try? e.start()) != nil { engine = e } else { i.removeTap(onBus: 0) }
    }
    func stop() { engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil; now.pointee = 0 }
}

/// Where the user is in the setup, and what the flame and the hum make of it.
@MainActor @Observable
final class Guide {
    enum Page: Int, CaseIterable { case hello, claude, voice, mic, hands, call, go, all }
    static let steps: [Page] = [.claude, .voice, .mic, .hands, .call, .go]
    enum Change { case option(Bool), always(Bool), named(Bool), login(Bool), page, close }

    let c: Checks
    @ObservationIgnored let flame = Flame()
    @ObservationIgnored let hum = Hum()
    @ObservationIgnored let meter = Meter()
    @ObservationIgnored var tell: (Change) -> Void = { _ in }
    /// The user's voice while the shortcut is held.
    @ObservationIgnored var voice: () -> Float = { 0 }

    var page: Page = .hello
    /// Steps that were looked at and are fine. Each one is a part of the flame.
    var lit: Set<Page> = []
    var option = false
    var always = false
    var named = false
    var login = false
    /// The shortcut is pressed right now, was pressed once, and got something done.
    var down = false
    var felt = false
    var tried = false
    var front = true
    /// The whole way through, or just one thing to change.
    var tour = true
    /// Always listening is on, so the hum has to be quiet.
    var busy = false
    var muted = false { didSet { hum.muted = muted; Claude.prefs.set(muted, forKey: "muted") } }

    var hotkey: String { option ? "⌥ Space" : "⌃ Space" }

    init(_ c: Checks) {
        self.c = c
        flame.level = { [weak self] in
            guard let self else { return 0 }
            switch page {
            case .mic: return meter.level
            case .go where !tried: return voice()
            default: return muted || hum.volume == 0 ? 0.26 + 0.12 * sin(Float(CACurrentMediaTime().truncatingRemainder(dividingBy: 1000)) * 0.7) : hum.level
            }
        }
    }

    func ok(_ p: Page) -> Bool {
        switch p {
        case .claude: c.claude
        case .voice: c.model
        case .mic: c.mic
        case .hands: c.access
        case .call: felt || lit.contains(.call)
        case .go: tried
        default: true
        }
    }

    func open(_ p: Page) {
        muted = Claude.prefs.bool(forKey: "muted")
        lit = []; tour = p != .all
        flame.jump = true; flame.cold = p == .hello
        page = p; settle()
    }
    func go(_ p: Page) { withAnimation(.smooth(duration: 0.55)) { page = p }; tell(.page); settle() }
    func next() { if page == .call { withAnimation { _ = lit.insert(.call) } }; go(Page(rawValue: page.rawValue + 1) ?? .all) }
    func back() { go(Page(rawValue: page.rawValue - 1) ?? .hello) }

    /// Called whenever something may have changed.
    func settle() {
        // Steps behind this one, also when macOS restarted the app or a download finished later.
        for s in Guide.steps where s.rawValue < page.rawValue {
            let fine = s == .call || (page == .all && s == .go) || ok(s)
            if fine != lit.contains(s) { withAnimation(.smooth(duration: 0.4)) { if fine { _ = lit.insert(s) } else { lit.remove(s) } } }
        }
        if Guide.steps.contains(page), ok(page), !lit.contains(page) {
            withAnimation(.smooth(duration: 0.4)) { _ = lit.insert(page) }
            flame.flare()
            if page == .go { hum.finale() } else { hum.chime(lit.count) }
        }
        hum.voices = page == .hello ? 3 : 1 + min(5, lit.count)
        let loud: Float = switch page { case .hello: 1; case .claude, .voice, .hands: 0.7; case .call: 0.5; case .go: tried ? 0.6 : 0; case .mic, .all: 0 }
        hum.volume = busy || !tour ? 0 : front ? loud : loud * 0.3
        if page == .mic, c.mic, !busy { meter.start() } else { meter.stop() }

        let middle = page == .hello || (page == .go && tried)
        flame.at = middle ? CGPoint(x: 450, y: 214) : CGPoint(x: 232, y: 276)
        flame.size = middle ? 214 : 196
        flame.heat = page == .hello ? 1 : 0.13 + 0.87 * Float(lit.count) / Float(Guide.steps.count)
        flame.ring = page == .voice ? c.got.map { Float($0) / Float(Voice.bytes) } ?? (c.proving ? 1 : -1) : -1
    }

    func close() { hum.volume = 0; hum.stop(); meter.stop() }
}

// MARK: - Screens

struct TourView: View {
    /// The setup's window. Tests use the same one, as a panel that never takes the keyboard.
    static func window(_ g: Guide, _ kind: NSWindow.Type = NSWindow.self, _ more: NSWindow.StyleMask = []) -> NSWindow {
        // Full size from the start. A Metal layer that begins at nothing is drawn but never shown.
        let w = kind.init(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: more.union([.titled, .closable, .fullSizeContentView]), backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden; w.title = "Flick"
        w.isReleasedWhenClosed = false; w.isMovableByWindowBackground = true
        w.backgroundColor = NSColor(white: 0.034, alpha: 1)
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true; w.standardWindowButton(.zoomButton)?.isHidden = true
        // The title bar is see-through and lies on top. It must not add to the height.
        let v = NSHostingView(rootView: TourView(g: g))
        v.sizingOptions = []; v.safeAreaRegions = []
        w.contentView = v
        w.setContentSize(NSSize(width: 900, height: 600)); w.center()
        return w
    }

    @Bindable var g: Guide
    @State private var act = 0
    @State private var key = ""
    private var c: Checks { g.c }

    var body: some View {
        ZStack {
            EmberView(flame: g.flame).accessibilityHidden(true)
            Group {
                switch g.page {
                case .hello: hello
                case .go where g.tried: finished
                default: side.frame(width: 410, alignment: .leading).frame(maxHeight: .infinity).padding(.bottom, 40).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 56)
                }
            }
            .id(g.tried && g.page == .go ? 99 : g.page.rawValue)
            .transition(.asymmetric(insertion: .modifier(active: Mist(1), identity: Mist(0)).animation(.smooth(duration: 0.55).delay(0.16)), removal: .modifier(active: Mist(-1), identity: Mist(0)).animation(.easeIn(duration: 0.18))))
            foot
            sound
        }
        .frame(width: 900, height: 600)
        .background(Color(white: 0.034))
        .environment(\.colorScheme, .dark).foregroundStyle(.white).font(.system(size: 14))
        .ignoresSafeArea()
        .task {
            // Permissions change outside the app, so keep looking.
            var n = 0
            while !Task.isCancelled {
                c.look(); g.settle()
                if n % 3 == 0, g.page == .claude || g.page == .all || n == 0 { await c.ask(); g.settle() }
                n += 1; try? await Task.sleep(for: .milliseconds(500))
            }
        }
        .onChange(of: c.got) { g.settle() }
        .onChange(of: g.tried) { withAnimation(.smooth(duration: 0.6)) { g.settle() } }
    }

    // MARK: Hello

    private var hello: some View {
        VStack(spacing: 0) {
            Spacer()
            Text("Hi. I’m Flick.").font(.system(size: 44, weight: .semibold)).tracking(-0.8).modifier(Mist(act > 0 ? 0 : 1))
            Text("Say what you want. Your Mac does it.").font(.system(size: 18)).foregroundStyle(.white.opacity(0.62)).padding(.top, 10).modifier(Mist(act > 1 ? 0 : 1))
            Button("Set me up") { g.next() }.buttonStyle(Solid(big: true)).keyboardShortcut(.defaultAction).padding(.top, 30).modifier(Mist(act > 2 ? 0 : 1))
            Text("About two minutes").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.42)).padding(.top, 12).modifier(Mist(act > 2 ? 0 : 1))
        }
        .padding(.bottom, 52).frame(maxWidth: .infinity)
        .task {
            // The flame catches first, then the words arrive one after the other.
            for (wait, a) in [(1500, 1), (900, 2), (900, 3)] where act < a { try? await Task.sleep(for: .milliseconds(wait)); withAnimation(.smooth(duration: 0.9)) { act = a } }
        }
    }

    // MARK: Steps

    @ViewBuilder private var side: some View {
        switch g.page {
        case .claude: claude
        case .voice: voice
        case .mic: mic
        case .hands: hands
        case .call: call
        case .go: go
        default: all
        }
    }

    private func head(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(a).font(.system(size: 31, weight: .semibold)).tracking(-0.5).fixedSize(horizontal: false, vertical: true)
            Text(b).font(.system(size: 15)).foregroundStyle(.white.opacity(0.62)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }.padding(.bottom, 24).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private var claude: some View {
        VStack(alignment: .leading, spacing: 0) {
            head("Connect Claude", "Claude is the brain. Use the plan you already pay for, or an API key.")
            HStack(spacing: 10) {
                Card(name: "Claude plan", why: "Pro, Max or Team, through Claude Code", on: c.way == .plan) { pick(.plan) }
                Card(name: "API key", why: "Pay for what you use, nothing to install", on: c.way == .key) { pick(.key) }
            }.fixedSize(horizontal: false, vertical: true)
            Group { if c.way == .plan { plan } else { apiKey } }.padding(.top, 18).frame(height: 128, alignment: .top)
        }
    }
    private func pick(_ w: Claude.Way) { withAnimation(.smooth(duration: 0.25)) { c.way = w; c.trouble = "" }; g.lit.remove(.claude); g.settle() }

    @ViewBuilder private var plan: some View {
        if !c.asked { Wait("Checking") }
        else if c.plan != nil { Fine("Connected with \(c.planName)", "Flick asks Claude Code on this Mac and never sees your login.") }
        else if !c.installed {
            Ask("Claude Code isn’t on this Mac yet", c.trouble.isEmpty ? "This runs Anthropic’s own installer. It takes about a minute." : c.trouble, bad: !c.trouble.isEmpty) {
                if c.installing { Wait("Installing") } else { Button("Install Claude Code") { c.installClaude() }.buttonStyle(Solid()) }
            }
        } else {
            Ask(c.signingIn == nil ? "Claude Code is here, but not signed in" : "Finish in your browser", !c.trouble.isEmpty ? c.trouble : c.signingIn == nil ? "You sign in to Claude Code itself. Flick never sees your login." : "This page moves on by itself when you’re done.", bad: !c.trouble.isEmpty) {
                HStack(spacing: 14) {
                    if c.signingIn != nil { Wait("Waiting") }
                    Button(c.signingIn == nil ? "Sign in to Claude Code" : "Open it again") { c.signIn() }.buttonStyle(Solid(quiet: c.signingIn != nil))
                }
            }
        }
    }

    @ViewBuilder private var apiKey: some View {
        if c.keyed {
            VStack(alignment: .leading, spacing: 12) {
                Fine("Your API key works", "It’s in this Mac’s Keychain and only goes to Anthropic.")
                Button("Use another key") { c.dropKey(); key = ""; g.lit.remove(.claude); g.settle() }.buttonStyle(Quiet())
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    SecureField("sk-ant-…", text: $key).textFieldStyle(.plain).font(.system(size: 14, design: .monospaced)).onSubmit { c.use(key: key) }
                        .padding(.horizontal, 14).frame(height: 40).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.14))).accessibilityLabel("Claude API key")
                    if c.checking { Wait("Checking").frame(width: 92) } else { Button("Connect") { c.use(key: key) }.buttonStyle(Solid()).disabled(key.isEmpty).opacity(key.isEmpty ? 0.4 : 1) }
                }
                if c.trouble.isEmpty { Link("Create a key in the Claude Console", destination: URL(string: "https://platform.claude.com/settings/keys")!).font(.system(size: 13)).foregroundStyle(Look.ember) }
                else { Text(c.trouble).font(.system(size: 13)).foregroundStyle(Color(red: 1, green: 0.5, blue: 0.45)).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    private var voice: some View {
        VStack(alignment: .leading, spacing: 0) {
            head("Give it ears", "Whisper turns speech into text right here. Your voice never leaves this Mac.")
            Group {
                if c.model { Fine("Whisper is on this Mac", "The large turbo model, for almost any language.") }
                else if c.proving { Ask("Checking the file", "Making sure every byte is right.") { Wait("One moment") } }
                else if let got = c.got {
                    Ask("\(Int(Double(got) / Double(Voice.bytes) * 100))%", Checks.left(got, c.pace)) {
                        Text("You can go on. It keeps downloading.").font(.system(size: 13)).foregroundStyle(.white.opacity(0.5))
                    }.monospacedDigit()
                } else {
                    Ask("The voice model isn’t here yet", c.problem.isEmpty ? "One download of 574 MB, then it works without internet." : c.problem, bad: !c.problem.isEmpty) {
                        HStack(spacing: 16) {
                            Button(c.problem.isEmpty ? "Download" : "Try again") { c.getModel(); g.settle() }.buttonStyle(Solid())
                            Button("I have the file") { c.pickModel() }.buttonStyle(Quiet())
                        }
                    }
                }
            }.frame(height: 128, alignment: .top)
        }
    }

    private var mic: some View {
        VStack(alignment: .leading, spacing: 0) {
            head(c.mic ? "Now you. Say hi." : "Let it hear you", c.mic ? "Or hum along. The flame follows your voice." : "Flick listens while you hold the shortcut, or all the time if you want that.")
            Group {
                if c.mic { Fine("The microphone is on", "Sound is turned into text here and then forgotten.") }
                else { Ask(c.micDenied ? "The microphone is switched off for Flick" : "macOS will ask you once", c.micDenied ? "Switch Flick on in the list that opens." : "Without it you can still type.") { Button(c.micDenied ? "Open System Settings" : "Turn on microphone") { c.askMic() }.buttonStyle(Solid()) } }
            }.frame(height: 128, alignment: .top)
        }
    }

    private var hands: some View {
        VStack(alignment: .leading, spacing: 0) {
            head("Give it hands", "macOS asks you to allow this yourself. Flick stops the moment you press esc.")
            VStack(spacing: 0) {
                Need(name: "Accessibility", why: "Read windows, click and type", ok: c.access) { c.askAccess() }
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                Need(name: "Screen Recording", why: "Lets Claude see the window too, not only read it", ok: c.screen) { c.askScreen() }
            }
            if !c.access { Demo().padding(.top, 16) }
        }
    }

    private var call: some View {
        VStack(alignment: .leading, spacing: 0) {
            head("Call it", g.felt ? "That’s the one. Hold it to speak, tap it to type." : "Press the shortcut once to feel it.")
            HStack(spacing: 8) {
                Cap(g.option ? "⌥" : "⌃", g.option ? "option" : "control", 66, g.down); Cap("", "space", 176, g.down)
                Spacer()
                Button(g.option ? "Use ⌃ Space" : "Use ⌥ Space") { g.option.toggle(); g.felt = false; g.tell(.option(g.option)) }.buttonStyle(Quiet())
            }.padding(.bottom, 22)
            HStack(spacing: 10) {
                Card(name: "Hold to speak", why: "It only listens while you press", on: !g.always) { withAnimation(.smooth(duration: 0.25)) { g.always = false } }
                Card(name: "Always listen", why: c.mic && c.model ? "Just talk, hands free" : "Needs the voice model and microphone", on: g.always) { if c.mic, c.model { withAnimation(.smooth(duration: 0.25)) { g.always = true } } }
                    .opacity(c.mic && c.model ? 1 : 0.45)
            }.fixedSize(horizontal: false, vertical: true)
            Group {
                if g.always {
                    Toggle(isOn: Binding { g.named } set: { g.named = $0; g.tell(.named($0)) }) {
                        VStack(alignment: .leading, spacing: 2) { Text("Only when I say “Flick”"); Text(g.named ? "Ignores talk that isn’t for it" : "Off: everything you say is a command").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.55)) }.padding(.vertical, 6)
                    }.toggleStyle(Switch()).padding(.horizontal, -10)
                }
            }.frame(height: 62, alignment: .bottom)
        }
    }

    private var speaks: Bool { c.mic && c.model }
    private var go: some View {
        VStack(alignment: .leading, spacing: 0) {
            head("Try it", speaks ? g.always ? "It’s listening. Just say:" : "Hold \(g.hotkey) and say:" : "Tap \(g.hotkey), type this and press return:")
            VStack(alignment: .leading, spacing: 6) {
                Text(g.always && g.named ? "“Flick, open Calculator”" : "“Open Calculator”").font(.system(size: 27, weight: .medium)).tracking(-0.3)
                Text("or anything else you’d like done").font(.system(size: 13)).foregroundStyle(.white.opacity(0.5))
            }.padding(.horizontal, 20).padding(.vertical, 18).frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1)))
            if !c.ready {
                Text(c.claude ? "It needs Accessibility first. Go back to turn it on." : "It needs Claude first. Go back to connect it.").font(.system(size: 13)).foregroundStyle(Look.ember).padding(.top, 14)
            }
        }
    }

    private var finished: some View {
        VStack(spacing: 0) {
            Spacer()
            Text("You’re all set.").font(.system(size: 40, weight: .semibold)).tracking(-0.7)
            Text(g.always ? "It keeps listening. Its spark lives in your menu bar." : "Hold \(g.hotkey) anywhere. The spark lives in your menu bar.").font(.system(size: 16)).foregroundStyle(.white.opacity(0.62)).padding(.top, 10)
            Toggle("Open Flick at login", isOn: Binding { g.login } set: { g.login = $0; g.tell(.login($0)) }).toggleStyle(Switch()).frame(width: 230).padding(.top, 20)
            Button("Done") { g.tell(.close) }.buttonStyle(Solid(big: true)).keyboardShortcut(.defaultAction).padding(.top, 14)
        }.padding(.bottom, 56).frame(maxWidth: .infinity)
    }

    private var all: some View {
        VStack(alignment: .leading, spacing: 0) {
            head(c.ready ? c.model && c.mic ? "Everything works" : "Ready for typing" : c.asked ? "Something is missing" : "One moment",
                 c.ready ? c.model && c.mic ? "Change any of it here." : "Turn on what’s missing below to speak to it." : c.asked ? "Pick what’s not on yet." : "Checking what’s on.")
            VStack(spacing: 0) {
                line("Claude", c.claude ? c.way == .key ? "Your API key" : c.planName.prefix(1).uppercased() + c.planName.dropFirst() : "Not connected", c.claude, .claude)
                line("Voice", c.model ? "Whisper, on this Mac" : "Not downloaded", c.model, .voice)
                line("Microphone", c.mic ? "On" : "Off", c.mic, .mic)
                line("Use the Mac", c.access ? c.screen ? "On" : "On, without Screen Recording" : "Off", c.access, .hands)
                line("Shortcut", g.hotkey, true, .call)
            }
            Button("Play the intro again") { act = 0; g.lit = []; g.tried = false; g.tour = true; g.flame.cold = true; g.go(.hello) }.buttonStyle(Quiet()).padding(.top, 18)
        }
    }
    private func line(_ a: String, _ b: String, _ ok: Bool, _ p: Guide.Page) -> some View {
        Button { g.go(p) } label: {
            HStack(spacing: 10) {
                Circle().fill(ok ? AnyShapeStyle(Look.ember) : AnyShapeStyle(.white.opacity(0.2))).frame(width: 7, height: 7)
                Text(a)
                Spacer()
                Text(b).foregroundStyle(.white.opacity(0.55))
                Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.white.opacity(0.35))
            }.frame(height: 26)
        }.buttonStyle(Row()).padding(.horizontal, -10)
    }

    // MARK: Around it

    @ViewBuilder private var foot: some View {
        if !g.tour, g.page != .all {
            Button("Done") { g.go(.all) }.buttonStyle(Solid()).keyboardShortcut(.defaultAction).padding(.horizontal, 30).padding(.bottom, 26).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        } else if Guide.steps.contains(g.page), !(g.page == .go && g.tried) {
            HStack {
                Button { g.back() } label: { Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold)).frame(width: 34, height: 34).contentShape(Circle()) }.buttonStyle(Quiet()).accessibilityLabel("Back")
                Spacer()
                let on = g.page == .call || g.ok(g.page)
                if g.page == .go { Button("Finish without trying") { g.tell(.close) }.buttonStyle(Quiet()) }
                else if on { Button("Continue") { g.next() }.buttonStyle(Solid()).keyboardShortcut(.defaultAction).transition(.scale(scale: 0.9).combined(with: .opacity)) }
                else { Button(g.page == .voice && c.got != nil ? "Go on meanwhile" : "Later") { g.next() }.buttonStyle(Quiet()) }
            }
            .overlay {
                HStack(spacing: 7) {
                    ForEach(Guide.steps, id: \.self) { s in
                        Capsule().fill(g.lit.contains(s) ? AnyShapeStyle(Look.ember) : AnyShapeStyle(.white.opacity(s == g.page ? 0.55 : 0.2))).frame(width: s == g.page ? 22 : 7, height: 7)
                    }
                }.animation(.smooth(duration: 0.35), value: g.page).accessibilityElement().accessibilityLabel("Step \((Guide.steps.firstIndex(of: g.page) ?? 0) + 1) of \(Guide.steps.count)")
            }
            .padding(.horizontal, 30).padding(.bottom, 26).frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private var sound: some View {
        Button { g.muted.toggle() } label: { Image(systemName: g.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 13)).frame(width: 34, height: 34).contentShape(Circle()) }
            .buttonStyle(Quiet()).accessibilityLabel(g.muted ? "Turn the hum on" : "Turn the hum off")
            .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

extension Checks {
    static func left(_ got: Int64, _ pace: Double) -> String {
        let a = "\(got / 1_000_000) of \(Voice.bytes / 1_000_000) MB"
        guard pace > 50_000 else { return a }
        let s = Double(Int64(Voice.bytes) - got) / pace
        return a + (s < 8 ? ", almost there" : s < 90 ? ", \(Int(s / 5) * 5 + 5) seconds left" : ", \(Int((s / 60).rounded())) minutes left")
    }
}

// MARK: - Pieces

/// Words come out of the haze and go back into it.
private struct Mist: ViewModifier {
    var k: Double
    init(_ k: Double) { self.k = k }
    func body(content: Content) -> some View { content.opacity(1 - abs(k)).blur(radius: abs(k) * 9).offset(y: k * 12) }
}

private struct Solid: ButtonStyle {
    var big = false, quiet = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: big ? 16 : 14, weight: .semibold)).foregroundStyle(quiet ? .white : .black)
            .padding(.horizontal, big ? 28 : 18).frame(height: big ? 46 : 38)
            .background(quiet ? AnyShapeStyle(.white.opacity(0.12)) : AnyShapeStyle(.white), in: Capsule())
            .scaleEffect(c.isPressed ? 0.96 : 1).animation(.snappy(duration: 0.15), value: c.isPressed).contentShape(Capsule()).fixedSize()
    }
}
private struct Quiet: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13.5, weight: .medium)).foregroundStyle(.white.opacity(c.isPressed ? 1 : over ? 0.9 : 0.58)).contentShape(Rectangle()).onHover { over = $0 }
    }
}

private struct Card: View {
    let name: String, why: String, on: Bool, go: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: 5) {
                HStack { Text(name).font(.system(size: 15, weight: .semibold)); Spacer(); Circle().strokeBorder(on ? Look.ember : .white.opacity(0.25), lineWidth: on ? 5 : 1.5).frame(width: 16, height: 16) }
                Text(why).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.58)).lineSpacing(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.white.opacity(on ? 0.09 : over ? 0.065 : 0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? Look.ember.opacity(0.75) : .white.opacity(0.1), lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct Fine: View {
    let a: String, b: String
    init(_ a: String, _ b: String) { self.a = a; self.b = b }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.black).frame(width: 22, height: 22).background(Look.ember, in: Circle())
            VStack(alignment: .leading, spacing: 3) { Text(a).font(.system(size: 15, weight: .medium)); Text(b).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true) }
        }.transition(.opacity).accessibilityElement(children: .combine)
    }
}

private struct Ask<A: View>: View {
    let a: String, b: String, bad: Bool, act: A
    init(_ a: String, _ b: String, bad: Bool = false, @ViewBuilder _ act: () -> A) { self.a = a; self.b = b; self.bad = bad; self.act = act() }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(a).font(.system(size: 15, weight: .medium))
                Text(b).font(.system(size: 13)).foregroundStyle(bad ? Color(red: 1, green: 0.5, blue: 0.45) : .white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
            }
            act
        }
    }
}

private struct Wait: View {
    let t: String
    init(_ t: String) { self.t = t }
    var body: some View { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(t).font(.system(size: 13.5)).foregroundStyle(.white.opacity(0.7)) }.frame(height: 38) }
}

private struct Need: View {
    let name: String, why: String, ok: Bool, go: () -> Void
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) { Text(name).font(.system(size: 15, weight: .medium)); Text(why).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55)) }
            Spacer()
            if ok { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.black).frame(width: 22, height: 22).background(Look.ember, in: Circle()).accessibilityLabel("On") }
            else { Button("Turn on", action: go).buttonStyle(Solid(quiet: true)) }
        }.frame(height: 66)
    }
}

private struct Cap: View {
    let sign: String, name: String, width: CGFloat, down: Bool
    init(_ s: String, _ n: String, _ w: CGFloat, _ d: Bool) { sign = s; name = n; width = w; down = d }
    var body: some View {
        VStack(alignment: .trailing) { Text(sign).font(.system(size: 15)); Spacer(minLength: 0); Text(name).font(.system(size: 11.5)).frame(maxWidth: .infinity, alignment: sign.isEmpty ? .center : .leading) }
            .foregroundStyle(down ? .black : .white.opacity(0.8)).padding(9).frame(width: width, height: 58)
            .background(down ? AnyShapeStyle(Look.ember) : AnyShapeStyle(.white.opacity(0.08)), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.16)))
            .shadow(color: down ? Look.ember.opacity(0.55) : .clear, radius: 16)
            .offset(y: down ? 2 : 0).animation(.snappy(duration: 0.1), value: down).accessibilityElement().accessibilityLabel(name)
    }
}

/// Shows which switch to flip in System Settings.
private struct Demo: View {
    var body: some View {
        PhaseAnimator([0, 1, 2, 3]) { p in
            HStack(spacing: 10) {
                Image(nsImage: Look.mark).resizable().interpolation(.high).scaledToFit().frame(width: 22, height: 22)
                Text("Flick").font(.system(size: 13.5))
                Spacer()
                Capsule().fill(p >= 2 ? Color(red: 0.2, green: 0.78, blue: 0.35) : .white.opacity(0.18)).frame(width: 34, height: 20)
                    .overlay(alignment: p >= 2 ? .trailing : .leading) { Circle().fill(.white).padding(2) }
            }
            .padding(.horizontal, 14).frame(height: 44).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.09)))
            .overlay(alignment: .trailing) {
                Path(Look.pointer(13)).fill(Look.ember).stroke(Look.ember, style: StrokeStyle(lineWidth: 3, lineJoin: .round)).frame(width: 14, height: 14)
                    .offset(x: p == 0 ? -110 : -22, y: p == 0 ? 26 : 7)
            }
        } animation: { p in switch p { case 1: .smooth(duration: 0.8).delay(0.6); case 2: .snappy(duration: 0.2).delay(0.15); case 3: .linear(duration: 1.6); default: .smooth(duration: 0.4) } }
        .accessibilityLabel("Find Flick in the list and switch it on")
    }
}
