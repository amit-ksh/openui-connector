"""Offline tests for the net/ layer (no external network): SSE parser (split mid-line
and mid-code-point), event parsing, URL/body building, stored messages, replay, and an
end-to-end streaming request against a loopback HTTP server on 127.0.0.1.

    python blender/tests/run_net.py
"""
from __future__ import annotations

import json
import socketserver
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

import os as _os, sys as _sys
_sys.path.insert(0, _os.path.dirname(_os.path.abspath(__file__)))
import _common  # noqa: E402,F401
from _common import finish

from openui_blender.net import llm_client, messages, providers, sse
from openui_blender.net.llm_client import LLMClient
from openui_blender.net.replay import ReplayClient

passed = 0
total = 0


def check(name: str, cond: bool, detail: str = "") -> None:
    global passed, total
    total += 1
    if cond:
        passed += 1
    else:
        print("FAIL", name, detail)


def collect_texts(events: list[str]) -> str:
    return "".join(sse.parse_event(e)["text"] for e in events)


def test_sse_split_everywhere() -> None:
    text = "héllo wörld — 日本語 😀 done"
    stream = ""
    for ch in ["héllo ", "wörld — ", "日本語 ", "😀", " done"]:
        stream += "data: " + json.dumps({"choices": [{"delta": {"content": ch}}]}, ensure_ascii=False) + "\n\n"
    stream += "data: [DONE]\n\n"
    data = stream.encode("utf-8")
    for size in (1, 2, 3, 5, 7, 4096):
        p = sse.SSEParser()
        events: list[str] = []
        for i in range(0, len(data), size):
            events += p.feed(data[i:i + size])
        events += p.finish()
        check("sse split %d: event count" % size, len(events) == 6, str(len(events)))
        check("sse split %d: text intact" % size, collect_texts(events) == text, collect_texts(events))
        check("sse split %d: DONE last" % size, events[-1] == "[DONE]")


def test_sse_misc() -> None:
    p = sse.SSEParser()
    ev = p.feed(b": keep-alive\r\nevent: message\r\ndata:no-space\r\ndata: second\r\n\r\ndata: x\n\n")
    check("sse crlf/comment/multiline data", ev == ["no-space\nsecond", "x"], str(ev))
    p = sse.SSEParser()
    check("sse no event before blank line", p.feed(b"data: a\n") == [])
    check("sse finish flushes", p.finish() == ["a"])
    p = sse.SSEParser()
    p.feed(b"data: tail")
    check("sse finish flushes unterminated line", p.finish() == ["tail"])


def test_parse_event() -> None:
    e = sse.parse_event('{"choices":[{"delta":{"content":"hi"}}]}')
    check("event text", e["text"] == "hi" and not e["done"])
    e = sse.parse_event('{"choices":[{"delta":{"role":"assistant","content":null}}]}')
    check("event null content", e["text"] == "")
    e = sse.parse_event('{"choices":[]}')
    check("event empty choices", e["text"] == "" and e["error"] == "")
    check("event done", sse.parse_event(" [DONE] ")["done"])
    e = sse.parse_event('{"error":{"message":"bad key"}}')
    check("event error", e["error"] == "bad key")
    e = sse.parse_event('{"choices":[{"message":{"content":"whole"}}]}')
    check("event non-streaming message", e["text"] == "whole")
    check("event garbage ignored", sse.parse_event("not json")["text"] == "")


def test_url_and_body() -> None:
    u = llm_client.parse_base_url("https://api.example.com/v1/")
    check("url https", u == {"tls": True, "host": "api.example.com", "port": 443, "path": "/v1"}, str(u))
    u = llm_client.parse_base_url("http://localhost:11434/v1")
    check("url http port", u == {"tls": False, "host": "localhost", "port": 11434, "path": "/v1"}, str(u))
    u = llm_client.parse_base_url("http://[::1]:8080")
    check("url ipv6", u["host"] == "::1" and u["port"] == 8080 and u["path"] == "", str(u))
    check("url invalid", llm_client.parse_base_url("ftp://x")["host"] == "")
    c = LLMClient()
    c.model = "m"
    c.temperature = 0.2
    c.max_tokens = 100
    c.extra_body = {"top_p": 0.9}
    b = json.loads(c.build_body([{"role": "user", "content": "hi"}]))
    check("body fields", b["model"] == "m" and b["stream"] is True and b["max_tokens"] == 100
          and b["top_p"] == 0.9 and b["temperature"] == 0.2)
    c.api_key = "k"
    c.headers = {"X-A": "b"}
    h = c.build_headers()
    check("headers", h["Authorization"] == "Bearer k" and h["X-A"] == "b" and h["Content-Type"] == "application/json")
    c.api_key = ""
    check("no auth header without key", "Authorization" not in c.build_headers())
    check("explicit key wins", llm_client.resolve_api_key("abc") == "abc")


def test_providers() -> None:
    import os
    ids = [p.id for p in providers.PRESETS]
    check("presets listed", ids[0] == "nebius_flash" and "nebius_pro" in ids and "openai" in ids and ids[-1] == "custom", str(ids))
    old = {k: os.environ.pop(k, None) for k in ("OPENUI_API_KEY", "NEBIUS_API_KEY", "OPENAI_API_KEY")}
    try:
        c = providers.make_client("nebius_flash", endpoint="http://ignored", model="ignored")
        b = json.loads(c.build_body([]))
        check("nebius preset url/model", c.base_url == "https://api.tokenfactory.nebius.com/v1"
              and c.model == "deepseek-ai/DeepSeek-V4.1-Flash-1017-fast", c.base_url + " " + c.model)
        check("nebius preset body", b["max_tokens"] == 12000 and b["chat_template_kwargs"] == {"thinking": False}, str(b))
        check("preset extra_body is a copy", providers.get("nebius_flash").extra_body["chat_template_kwargs"] == {"thinking": False}
              and c.extra_body is not providers.get("nebius_flash").extra_body)
        check("openai preset has no extra body", json.loads(providers.make_client("openai").build_body([])).get("chat_template_kwargs") is None)
        c = providers.make_client("custom", "http://localhost:1/v1", "m")
        check("custom uses the given endpoint", c.base_url == "http://localhost:1/v1" and c.model == "m" and c.max_tokens == 0)
        check("no key anywhere", providers.make_client("nebius_pro").api_key == "")
        os.environ["NEBIUS_API_KEY"] = "nk"
        os.environ["OPENAI_API_KEY"] = "ok"
        check("provider env key", providers.resolve_api_key("", "nebius_pro") == "nk" and providers.resolve_api_key("", "openai") == "ok"
              and providers.resolve_api_key("", "custom") == "")
        os.environ["OPENUI_API_KEY"] = "gen"
        check("OPENUI_API_KEY beats provider env", providers.resolve_api_key("", "nebius_flash") == "gen")
        check("explicit key beats env", providers.resolve_api_key("exp", "nebius_flash") == "exp")
    finally:
        for k, v in old.items():
            os.environ.pop(k, None)
            if v is not None:
                os.environ[k] = v


def test_messages() -> None:
    stored = messages.wrap_stored("root = A()", "demo lib", "1.0.0")
    check("wrap_stored", stored == "]]>openui:content?library=demo+lib%401.0.0\nroot = A()\n]]>openui:end", stored)
    check("assistant strips markers", messages.assistant_for_model(stored) == "root = A()")
    multi = "]]>openui:content\nold\n]]>openui:context\n{}\n]]>openui:end\n]]>openui:content\nnew\nline2\n]]>openui:context\n{\"a\":1}"
    check("last content wins, context dropped", messages.assistant_for_model(multi) == "new\nline2")
    check("mid-line content marker",
          messages.assistant_for_model("root = A(\n]]>openui:content\nroot = B()") == "root = B()")
    check("plain text untouched", messages.assistant_for_model("root = A()\n") == "root = A()\n")
    u = messages.wrap_user_action("Save", {"note": "x"}, {"id": 42.0})
    check("wrap_user_action", u == "]]>openui:content\nSave\n]]>openui:context\n[\"User clicked: Save\",{\"note\":\"x\"},{\"id\":42}]", u)
    check("user for model", messages.user_for_model(u)
          == "Save\ncontext and form values = [\"User clicked: Save\",{\"note\":\"x\"},{\"id\":42}]")
    m = messages.build("SYS", [{"role": "user", "content": "make ui"}, {"role": "assistant", "content": stored},
                               {"role": "user", "content": u}])
    check("build order", len(m) == 4 and m[0]["role"] == "system" and m[1]["content"] == "make ui"
          and m[2]["content"] == "root = A()" and m[3]["role"] == "user")


def test_replay() -> None:
    r = ReplayClient()
    r.load_events([{"t": 0, "text": "ab"}, {"t": 50, "text": "c"}, {"t": 80, "text": "😀"}])
    got: list[str] = []
    fin: list[str] = []
    r.delta.connect(got.append)
    r.finished.connect(fin.append)
    r.start()
    r.poll()
    check("replay first delta immediate", got == ["ab"], str(got))
    t0 = time.monotonic()
    while r.is_active() and time.monotonic() - t0 < 2:
        time.sleep(0.005)
        r.poll()
    check("replay complete", got == ["ab", "c", "😀"] and fin == ["abc😀"], str(got))
    check("replay timing honoured", time.monotonic() - t0 >= 0.07, str(time.monotonic() - t0))
    r.speed = 0
    got.clear()
    r.start()
    r.poll()
    check("replay speed 0 flushes", len(got) == 3 and not r.is_active())
    r.start()
    r.cancel()
    r.poll()
    check("replay cancel", not r.is_active())
    empty = ReplayClient()
    errs: list[str] = []
    empty.failed.connect(errs.append)
    empty.start()
    check("replay empty fails", len(errs) == 1)


# loopback end-to-end

class _Server(socketserver.ThreadingMixIn, HTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address) -> None:  # clients abort on purpose (timeout, cancel)
        pass


def _sse_pieces() -> list[bytes]:
    sse_text = ""
    for t in ["Gr", "üße ", "日本語", "😀", "!"]:
        sse_text += "data: " + json.dumps({"choices": [{"delta": {"content": t}}]}, ensure_ascii=False) + "\n\n"
    sse_text += "data: [DONE]\n\n"
    data = sse_text.encode("utf-8")
    step = 11  # odd size: guaranteed to split multi-byte sequences and lines
    return [data[i:i + step] for i in range(0, len(data), step)]


seen_request: dict = {}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a) -> None:  # silence
        pass

    def do_POST(self) -> None:
        n = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(n)
        if self.path.startswith("/err"):
            payload = b'{"error":{"message":"Invalid API key"}}'
            self.send_response(401)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(payload)
            return
        if self.path.startswith("/sse_err"):  # HTTP 200, error object inside the event stream
            payload = b'data: {"error": {"message": "Insufficient credits", "code": 402}}\n\n'
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(payload)
            return
        if self.path.startswith("/hang"):
            time.sleep(1.5)
            return
        seen_request.update({"line": self.requestline, "auth": self.headers.get("Authorization"), "body": body})
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        for part in _sse_pieces():
            self.wfile.write(b"%x\r\n" % len(part) + part + b"\r\n")
            self.wfile.flush()
            time.sleep(0.01)
        self.wfile.write(b"0\r\n\r\n")


def _run_client(client: LLMClient, limit: float = 8.0) -> None:
    t0 = time.monotonic()
    while client.is_active() and time.monotonic() - t0 < limit:
        client.poll()
        time.sleep(0.002)


def test_loopback() -> None:
    srv = _Server(("127.0.0.1", 0), Handler)
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        client = LLMClient()
        client.base_url = "http://127.0.0.1:%d/v1" % port
        client.model = "test"
        client.api_key = "secret"
        client.record = True
        deltas: list[str] = []
        result = {"finished": "", "failed": ""}
        client.delta.connect(deltas.append)
        client.finished.connect(lambda t: result.update(finished=t))
        client.failed.connect(lambda m: result.update(failed=m))
        client.start([{"role": "user", "content": "hi"}])
        _run_client(client)
        check("loopback request line", seen_request.get("line", "").startswith("POST /v1/chat/completions HTTP/1.1"),
              str(seen_request.get("line")))
        check("loopback auth header", seen_request.get("auth") == "Bearer secret")
        check("loopback body is stream json", b'"stream":true' in seen_request.get("body", b""))
        check("loopback no failure", result["failed"] == "", result["failed"])
        check("loopback finished text", result["finished"] == "Grüße 日本語😀!", result["finished"])
        check("loopback deltas", "".join(deltas) == "Grüße 日本語😀!" and len(deltas) == 5, str(deltas))
        check("loopback recorded", len(client.recording) == 5 and "t" in client.recording[0])
        check("loopback client idle", not client.is_active())

        # HTTP error
        failures: list[str] = []
        c2 = LLMClient()
        c2.base_url = "http://127.0.0.1:%d/err" % port
        c2.model = "x"
        c2.failed.connect(failures.append)
        c2.start([])
        _run_client(c2)
        check("http 401 reported", len(failures) == 1 and "401" in failures[0] and "Invalid API key" in failures[0],
              str(failures))

        # Error object inside a 200 event stream (some providers do this)
        failures = []
        finished: list[str] = []
        c2b = LLMClient()
        c2b.base_url = "http://127.0.0.1:%d/sse_err" % port
        c2b.model = "x"
        c2b.failed.connect(failures.append)
        c2b.finished.connect(finished.append)
        c2b.start([])
        _run_client(c2b)
        check("in-stream error reported as failure", failures == ["Insufficient credits"] and not finished, str(failures))

        # Timeout: server accepts but does not answer within the window.
        failures = []
        c3 = LLMClient()
        c3.base_url = "http://127.0.0.1:%d/hang" % port
        c3.model = "x"
        c3.timeout_sec = 0.3
        c3.failed.connect(failures.append)
        c3.start([])
        _run_client(c3)
        check("timeout reported", len(failures) == 1 and "Timed out" in failures[0], str(failures))

        # Cancel mid-stream: no further signals.
        got: list[str] = []
        fails: list[str] = []
        c4 = LLMClient()
        c4.base_url = "http://127.0.0.1:%d/v1" % port
        c4.model = "x"
        c4.delta.connect(got.append)
        c4.failed.connect(fails.append)
        c4.start([])
        t0 = time.monotonic()
        while not got and time.monotonic() - t0 < 5:
            c4.poll()
            time.sleep(0.002)
        c4.cancel()
        n = len(got)
        time.sleep(0.3)
        c4.poll()
        check("cancel stops signals", len(got) == n and not fails and not c4.is_active(), str((n, len(got), fails)))
    finally:
        srv.shutdown()
        srv.server_close()

    # Unreachable port: connect failure after one retry.
    failures = []
    c5 = LLMClient()
    c5.base_url = "http://127.0.0.1:1"
    c5.model = "x"
    c5.failed.connect(failures.append)
    c5.start([])
    _run_client(c5)
    check("connect failure reported", len(failures) == 1, str(failures))
    bad = LLMClient()
    bad.base_url = "nope"
    errs: list[str] = []
    bad.failed.connect(errs.append)
    bad.start([])
    check("invalid base url fails", len(errs) == 1 and not bad.is_active())


def main() -> None:
    test_sse_split_everywhere()
    test_sse_misc()
    test_parse_event()
    test_url_and_body()
    test_providers()
    test_messages()
    test_replay()
    test_loopback()
    print("net %d/%d" % (passed, total))
    finish(passed == total)


if __name__ == "__main__":
    main()
