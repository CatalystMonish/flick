"""Stands in for the Claude API and the model download, for `Flick --parts http://127.0.0.1:<port>`.

usage: python3 checks/server.py <port> <path to the voice model>
"""
import json, os, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MODEL = sys.argv[2]
SIZE = os.path.getsize(MODEL)
seen = {"busy": 0, "model": 0}


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a): pass

    def answer(self, code, body, **head):
        d = json.dumps(body).encode()
        self.send_response(code)
        for k, v in head.items(): self.send_header(k.replace("_", "-"), v)
        self.send_header("content-length", str(len(d))); self.end_headers(); self.wfile.write(d)

    def error(self, code, kind, msg, details=None, **head):
        e = {"type": kind, "message": msg}
        if details: e["details"] = details
        self.answer(code, {"type": "error", "error": e}, **head)

    def do_GET(self):
        if self.path == "/v1/models":
            k = self.headers.get("x-api-key")
            if self.headers.get("anthropic-version") != "2026-10-21": return self.error(400, "invalid_request_error", "version")
            if k == "sk-ant-away": return self.answer(307, {}, location="/elsewhere")
            return self.answer(200, {"data": []}) if k == "sk-ant-good" else self.error(401, "authentication_error", "invalid x-api-key")
        if self.path == "/elsewhere": return self.answer(200, {"data": []})
        if self.path == "/model": return self.model()
        if self.path == "/damaged": return self.answer(200, {"not": "a model"})
        self.error(404, "not_found_error", "nope")

    def model(self):
        seen["model"] += 1
        a = int(self.headers.get("range", "bytes=0-")[6:].split("-")[0])
        self.send_response(206 if a else 200)
        if a: self.send_header("content-range", f"bytes {a}-{SIZE - 1}/{SIZE}")
        for k, v in [("accept-ranges", "bytes"), ("etag", '"model-1"'), ("last-modified", "Mon, 01 Jun 2026 00:00:00 GMT"), ("content-type", "application/octet-stream"), ("content-length", str(SIZE - a))]: self.send_header(k, v)
        self.end_headers()
        print("model from byte", a, flush=True)
        end = 200_000_000 if seen["model"] == 1 else SIZE
        with open(MODEL, "rb") as f:
            f.seek(a)
            while a < end:
                b = f.read(min(1 << 20, end - a)); self.wfile.write(b); a += len(b)
        if end < SIZE: self.close_connection = True

    def do_POST(self):
        r = json.loads(self.rfile.read(int(self.headers["content-length"])))
        m, fast = r["messages"], "haiku" in r["model"]
        word = m[-1]["content"][-1]["text"]
        wrong = [w for w, ok in {
            "key": self.headers.get("x-api-key") == "sk-ant-good",
            "version": self.headers.get("anthropic-version") == "2026-10-21",
            "sampling": not {"temperature", "top_p", "top_k", "thinking"} & set(r),
            "stream": r.get("stream") is True, "effort": r.get("output_config") == {"effort": "low"},
            "system": r["system"][0]["cache_control"] == {"type": "ephemeral"} and len(r["system"][0]["text"]) > 1000,
            "fallbacks": (r.get("fallbacks") == "default") == (not fast) and ("server-side-fallback-2026-07-01" in self.headers.get("anthropic-beta", "")) == (not fast),
            "turns": [x["role"] for x in m] == ["user", "assistant"] * (len(m) // 2) + ["user"],
        }.items() if not ok]
        if wrong: return self.error(400, "invalid_request_error", "wrong: " + ", ".join(wrong))
        if word == "busy":
            seen["busy"] += 1
            if seen["busy"] < 3: return self.error(529, "overloaded_error", "Overloaded", retry_after="0")
        if word == "budget": return self.error(429, "rate_limit_error", "limits", {"error_code": "enforced_spend_limit_reached"})
        if word == "noretry": return self.error(500, "api_error", "broken", x_should_retry="false")

        self.send_response(200); self.send_header("content-type", "text/event-stream"); self.send_header("connection", "close"); self.end_headers()
        self.close_connection = True

        def ev(t, **k):
            self.wfile.write(f"event: {t}\ndata: {json.dumps({'type': t, **k}, ensure_ascii=False)}\n\n".encode()); self.wfile.flush()

        def block(i, start, *deltas):
            ev("content_block_start", index=i, content_block=start)
            for d in deltas: ev("content_block_delta", index=i, delta=d); time.sleep(0.01)
            ev("content_block_stop", index=i)

        def text(i, *parts): block(i, {"type": "text", "text": ""}, *[{"type": "text_delta", "text": p} for p in parts])

        def think(i, sign): block(i, {"type": "thinking", "thinking": "", "signature": ""}, {"type": "thinking_delta", "thinking": ""}, {"type": "signature_delta", "signature": sign[:3]}, {"type": "signature_delta", "signature": sign[3:]})

        def end(why): ev("message_delta", delta={"stop_reason": why}, usage={"output_tokens": 1}); ev("message_stop")

        ev("message_start", message={"id": "m", "role": "assistant", "content": []}); ev("ping")
        if word == "lines":
            think(0, "sig-one"); ev("something_new", index=9); text(1, "open No", "tes\ntype 3 Grü", "ße 👋\n", "done"); end("end_turn")
        elif word == "again":
            first = m[0]["content"][-1]["text"]
            want = [{"type": "thinking", "thinking": "", "signature": "sig-one"}, {"type": "text", "text": "open Notes\ntype 3 Grüße 👋\ndone"}] if first == "lines" else [{"type": "text", "text": "open "}, {"type": "fallback", "from": "a", "to": "b"}, {"type": "thinking", "thinking": "", "signature": "sig-two"}, {"type": "text", "text": "Mail"}]
            text(0, "history ok" if m[1]["content"] == want else "history wrong " + json.dumps(m[1]["content"])); end("end_turn")
        elif word == "fallback":
            think(0, "sig-one"); text(1, "open "); block(2, {"type": "fallback", "from": "a", "to": "b"}); think(3, "sig-two"); text(4, "Mail"); end("end_turn")
        elif word == "refuse": end("refusal")
        elif word == "busy": text(0, "back again"); end("end_turn")
        elif word == "event": text(0, "open A\n"); ev("error", error={"type": "overloaded_error", "message": "Overloaded"})
        elif word == "cut": text(0, "open A\nopen")
        elif word == "slow":
            try:
                for _ in range(50): ev("ping"); time.sleep(0.1)
                end("end_turn")
            except OSError: pass


ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
