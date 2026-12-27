import Foundation
import Security

/// The user's own API key. It lives in the Mac's Keychain and only ever goes to api.anthropic.com.
extension Claude {
    enum Key {
        static var service = "com.catalystmeher.flick.key"
        private static var base: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "Claude API key"] }
        /// Read from the Keychain once. Tests put their own in here.
        static var known: String??

        static var value: String? {
            if let known { return known }
            var q = base, r: AnyObject?
            q[kSecReturnData] = true
            let k = SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess ? (r as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil
            known = .some(k)
            return k
        }
        @discardableResult static func save(_ k: String?) -> Bool {
            SecItemDelete(base as CFDictionary)
            known = nil
            guard let k else { return true }
            var q = base
            q[kSecValueData] = Data(k.utf8); q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly; q[kSecAttrLabel] = "Flick, Claude API key"
            return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
        }

        /// Asks for the list of models, which is free. Returns what is wrong, or nothing when the key works.
        static func check(_ k: String) async -> String? {
            guard k.hasPrefix("sk-ant-") else { return "That doesn't look like a Claude API key. They start with sk-ant-." }
            var r = URLRequest(url: Direct.base.appending(path: "v1/models")); r.timeoutInterval = 15
            Direct.sign(&r, k)
            guard let (d, a) = try? await Direct.net.data(for: r), let code = (a as? HTTPURLResponse)?.statusCode else { return "Couldn't reach Claude. Check your connection." }
            return code == 200 ? nil : Direct.why(code, d)
        }
    }

    /// The Messages API without anything in between.
    final class Direct: Talk, @unchecked Sendable {
        static var base = URL(string: "https://api.anthropic.com")!
        /// One connection, kept open, so the second request starts at once.
        static let net: URLSession = {
            let c = URLSessionConfiguration.ephemeral
            c.timeoutIntervalForRequest = 60; c.waitsForConnectivity = false
            return URLSession(configuration: c, delegate: Stay(), delegateQueue: nil)
        }()
        /// Never follows a redirect, so the key can't travel to another address.
        private final class Stay: NSObject, URLSessionTaskDelegate {
            func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest, completionHandler done: @escaping (URLRequest?) -> Void) { done(nil) }
        }
        static func sign(_ r: inout URLRequest, _ key: String) {
            r.setValue(key, forHTTPHeaderField: "x-api-key")
            r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            r.setValue("application/json", forHTTPHeaderField: "content-type")
        }

        let speed: Speed
        private let key: String
        private let lock = NSLock()
        /// Only ever added to. Claude's thinking is tied to the exact conversation before it.
        private var past: [[String: Any]] = []
        private var task: Task<Void, Never>?
        private var open = true

        init?(_ speed: Speed) {
            guard let k = Key.value else { return nil }
            self.speed = speed; key = k
            // Shakes hands with the server while the user is still speaking.
            var r = URLRequest(url: Direct.base.appending(path: "v1/models")); Direct.sign(&r, k)
            Direct.net.dataTask(with: r).resume()
        }

        var alive: Bool { lock.withLock { open } }
        func close() { lock.withLock { open = false; task?.cancel(); task = nil } }
        deinit { task?.cancel() }

        func send(_ text: String, jpeg: Data?) -> AsyncThrowingStream<String, Error> {
            var parts: [[String: Any]] = []
            if let jpeg { parts.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]]) }
            parts.append(["type": "text", "text": text])
            let me: [String: Any] = ["role": "user", "content": parts]
            return AsyncThrowingStream { c in
                let t = Task { [weak self] in
                    do {
                        guard let self else { throw CancellationError() }
                        let answer = try await ask(lock.withLock { self.past } + [me]) { c.yield($0) }
                        lock.withLock { self.past += [me, ["role": "assistant", "content": answer]] }
                        c.finish()
                    } catch let e as URLError where e.code != .cancelled { c.finish(throwing: Miss("Couldn't reach Claude. Check your connection.")) }
                    catch { c.finish(throwing: error) }
                }
                lock.withLock { task = t }
                c.onTermination = { if case .cancelled = $0 { t.cancel() } }
            }
        }

        private func body(_ messages: [[String: Any]]) -> [String: Any] {
            var b: [String: Any] = [
                "model": speed.rawValue, "max_tokens": 16000, "stream": true, "output_config": ["effort": "low"], "messages": messages,
                // The rules are the same every time, so they are read from the cache.
                "system": [["type": "text", "text": Claude.rules, "cache_control": ["type": "ephemeral"]]],
                "cache_control": ["type": "ephemeral"],
            ]
            // When a safety check stops one of these by mistake, another Claude model answers in the same request.
            if speed != .fast { b["fallbacks"] = "default" }
            return b
        }

        private func ask(_ messages: [[String: Any]], _ line: (String) -> Void) async throws -> [[String: Any]] {
            var r = URLRequest(url: Direct.base.appending(path: "v1/messages")); r.httpMethod = "POST"
            Direct.sign(&r, key)
            if speed != .fast { r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
            r.httpBody = try JSONSerialization.data(withJSONObject: body(messages))
            for wait in [0.8, 2.0, nil] as [Double?] {
                let (bytes, a) = try await Direct.net.bytes(for: r)
                let h = a as? HTTPURLResponse, code = h?.statusCode ?? 0
                if code == 200 { return try await read(bytes, line) }
                var d = Data(); for try await b in bytes { d.append(b) }
                // The server says whether trying again helps, and when. Nobody waits here longer than a few seconds.
                let ask = h?.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? wait ?? 0
                let again = h?.value(forHTTPHeaderField: "x-should-retry").map { $0 == "true" } ?? (code == 408 || code == 409 || code == 429 || code >= 500)
                if wait != nil, again, ask <= 6, Direct.code(d) != "enforced_spend_limit_reached" { try await Task.sleep(for: .seconds(ask)); continue }
                throw Miss(Direct.why(code, d))
            }
            throw CancellationError()
        }

        private func read(_ bytes: URLSession.AsyncBytes, _ line: (String) -> Void) async throws -> [[String: Any]] {
            var blocks: [Int: [String: Any]] = [:], rest = "", stop = ""
            func add(_ i: Int, _ k: String, _ v: Any?) { if let v = v as? String { let old = blocks[i]?[k] as? String ?? ""; blocks[i]?[k] = old + v } }
            for try await l in bytes.lines where l.hasPrefix("data:") {
                guard let e = (try? JSONSerialization.jsonObject(with: Data(l.dropFirst(5).utf8))) as? [String: Any] else { continue }
                let i = e["index"] as? Int ?? 0
                switch e["type"] as? String {
                case "content_block_start": blocks[i] = e["content_block"] as? [String: Any]
                case "content_block_delta":
                    let d = e["delta"] as? [String: Any] ?? [:]
                    add(i, "thinking", d["thinking"]); add(i, "signature", d["signature"]); add(i, "text", d["text"])
                    guard let t = d["text"] as? String else { continue }
                    rest += t
                    while let nl = rest.firstIndex(of: "\n") { line(String(rest[..<nl])); rest = String(rest[rest.index(after: nl)...]) }
                case "message_delta": stop = (e["delta"] as? [String: Any])?["stop_reason"] as? String ?? stop
                case "error": throw Miss((e["error"] as? [String: Any])?["message"] as? String ?? "Claude stopped unexpectedly")
                default: break
                }
            }
            if stop.isEmpty { throw Miss("The connection to Claude broke off. Try again.") }
            if stop == "refusal" { throw Miss("Claude declined this one.") }
            if stop == "model_context_window_exceeded" { throw Miss("This got too long for one conversation. Try again.") }
            if !rest.isEmpty { line(rest) }
            let all = blocks.sorted { $0.key < $1.key }.map(\.value)
            // After another model took over, the first model's unfinished thinking stays out.
            guard let turn = all.lastIndex(where: { $0["type"] as? String == "fallback" }) else { return all }
            return all.enumerated().filter { $0.offset >= turn || ["text", "fallback"].contains($0.element["type"] as? String ?? "") }.map(\.element)
        }

        private static func error(_ d: Data) -> [String: Any]? { ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["error"] as? [String: Any] }
        private static func code(_ d: Data) -> String? { (error(d)?["details"] as? [String: Any])?["error_code"] as? String }

        static func why(_ code: Int, _ d: Data) -> String {
            let said = error(d)?["message"] as? String ?? ""
            if self.code(d) == "enforced_spend_limit_reached" { return "Your API account has used up its budget for this month." }
            switch code {
            case 401: return "Claude didn't accept this API key."
            case 402: return "Your API account needs a payment. Check Billing in the Claude Console."
            case 403: return "This API key isn't allowed to do that. \(said)"
            case 429: return "Your API key has reached its limit. Try again in a moment."
            case 500...: return "Claude is busy right now. Try again in a moment."
            default: return said.isEmpty ? "Claude returned an error (\(code))." : said
            }
        }
    }
}
