"""Streaming client for OpenAI-compatible Chat Completions (`stream: true`, SSE).

Network I/O runs on a worker thread (``http.client``, stdlib) and talks to the
caller only through a ``queue.Queue``; the host drains it from its main thread:

    llm = LLMClient()
    llm.base_url = "https://api.openai.com/v1"
    llm.model = "gpt-4o-mini"
    llm.api_key = resolve_api_key()          # env OPENUI_API_KEY
    llm.delta.connect(lambda t: parser.push(t))
    llm.start(messages.build(system_prompt, turns))
    # every ~50 ms on the main thread (bpy.app.timers): llm.poll()

The worker never touches ``bpy`` nor the signals; ``poll()`` turns queued events
into ``delta`` / ``finished`` / ``failed`` signals on the polling thread. The API
key is never logged and is only stored on the instance.
"""
from __future__ import annotations

import http.client
import json
import os
import queue
import socket
import ssl
import threading
import time
from typing import Any
from urllib.parse import urlsplit

from . import sse
from .transport import Transport

USER_AGENT = "openui-blender"


def resolve_api_key(explicit: str = "") -> str:
    """Key from the host if given, else the OPENUI_API_KEY environment variable."""
    return explicit if explicit != "" else os.environ.get("OPENUI_API_KEY", "")


def parse_base_url(url: str) -> dict:
    """Split "https://host:port/prefix" into {tls, host, port, path}. Empty host on error."""
    s = url.strip()
    if s.startswith("https://"):
        tls = True
    elif s.startswith("http://"):
        tls = False
    else:
        return {"tls": True, "host": "", "port": 0, "path": ""}
    parts = urlsplit(s)
    host = parts.hostname or ""
    try:
        port = parts.port or (443 if tls else 80)
    except ValueError:
        return {"tls": tls, "host": "", "port": 0, "path": ""}
    return {"tls": tls, "host": host, "port": port, "path": parts.path.rstrip("/")}


def error_message(body: str) -> str:
    try:
        j = json.loads(body)
    except ValueError:
        j = None
    if isinstance(j, dict):
        e = j.get("error")
        if isinstance(e, dict) and e.get("message") is not None:
            return str(e["message"])
        if isinstance(e, str):
            return e
    return body.strip()[:500]


class _Cancelled(Exception):
    pass


class _ConnectError(Exception):
    pass


class LLMClient(Transport):
    def __init__(self) -> None:
        super().__init__()
        self.base_url = "https://api.openai.com/v1"
        self.model = ""
        self.api_key = ""
        self.headers: dict[str, str] = {}      # extra request headers
        self.temperature = -1.0                # < 0 leaves the provider default
        self.max_tokens = 0                    # <= 0 leaves the provider default
        self.extra_body: dict[str, Any] = {}   # merged into the request body last
        self.timeout_sec = 30.0                # seconds without any progress before the request fails
        self.connect_retries = 1               # failed connection attempts retried this often
        self.record = False                    # append every delta to `recording` ({"t": ms, "text": ...})
        self.recording: list[dict] = []
        self.events: "queue.Queue[tuple]" = queue.Queue()  # worker -> main thread
        self._thread: threading.Thread | None = None
        self._cancel: threading.Event | None = None
        self._conn: http.client.HTTPConnection | None = None
        self._active = False
        self._t0 = 0.0

    # request building

    def build_body(self, messages: list) -> str:
        b: dict[str, Any] = {"model": self.model, "messages": messages, "stream": True}
        if self.temperature >= 0.0:
            b["temperature"] = self.temperature
        if self.max_tokens > 0:
            b["max_tokens"] = self.max_tokens
        for k, v in self.extra_body.items():
            b[k] = v
        return json.dumps(b, ensure_ascii=False, separators=(",", ":"))

    def build_headers(self) -> dict[str, str]:
        h = {"Content-Type": "application/json", "Accept": "text/event-stream", "User-Agent": USER_AGENT}
        if self.api_key != "":
            h["Authorization"] = "Bearer " + self.api_key
        h.update(self.headers)
        return h

    # control

    def is_active(self) -> bool:
        return self._active

    def start(self, messages: list | None = None) -> int:
        self.cancel()
        self.session_id += 1
        self.full_text = ""
        self.recording = []
        self._drain()
        u = parse_base_url(self.base_url)
        if u["host"] == "":
            self.failed.emit("Invalid base URL: " + self.base_url)
            return self.session_id
        self._t0 = time.monotonic()
        self._cancel = threading.Event()
        self._active = True
        body = self.build_body(messages or []).encode("utf-8")
        t = threading.Thread(target=self._worker, name="openui-llm",
                             args=(self.session_id, self._cancel, u, body, self.build_headers(),
                                   self.timeout_sec, self.connect_retries), daemon=True)
        self._thread = t
        t.start()
        return self.session_id

    def cancel(self) -> None:
        """Abort the running session. No signal is emitted."""
        if self._cancel is not None:
            self._cancel.set()
        conn = self._conn
        self._conn = None
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass
        self._active = False
        self._cancel = None

    def _drain(self) -> None:
        try:
            while True:
                self.events.get_nowait()
        except queue.Empty:
            pass

    def save_recording(self, path: str) -> None:
        """Write `recording` as a replayable stream file ([{"t": ms, "text": "..."}])."""
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            json.dump(self.recording, f, ensure_ascii=False, indent="\t")

    # main-thread side

    def poll(self) -> None:
        """Drain the worker queue and emit signals. Call from the main thread."""
        sid = self.session_id
        while True:
            try:
                ev = self.events.get_nowait()
            except queue.Empty:
                return
            kind, ev_sid, payload = ev
            if ev_sid != sid or not self._active:
                continue  # stale (cancelled or superseded session)
            if kind == "delta":
                self.full_text += payload
                if self.record:
                    self.recording.append({"t": int((time.monotonic() - self._t0) * 1000), "text": payload})
                self.delta.emit(payload)
            elif kind == "finished":
                text = self.full_text
                self._active = False
                self._conn = None
                self.finished.emit(text)
                return
            elif kind == "failed":
                self._active = False
                self._conn = None
                self.failed.emit(payload)
                return
            if sid != self.session_id or not self._active:
                return

    # worker thread (never touches bpy, signals or self.full_text)

    def _worker(self, sid: int, cancel: threading.Event, u: dict, body: bytes, headers: dict,
                timeout: float, retries: int) -> None:
        def put(kind: str, payload: Any = "") -> None:
            if not cancel.is_set():
                self.events.put((kind, sid, payload))
        try:
            conn = self._connect(sid, cancel, u, timeout, retries)
            conn.request("POST", u["path"] + "/chat/completions", body=body, headers=headers)
            resp = conn.getresponse()
            parser = sse.SSEParser()
            first = True
            plain = False
            raw = bytearray()
            while True:
                if cancel.is_set():
                    return
                chunk = resp.read1(4096)
                if not chunk:
                    break
                if resp.status >= 400:
                    raw.extend(chunk)
                    continue
                if first:
                    first = False
                    plain = chunk[:1] == b"{"  # plain JSON reply or error instead of SSE
                if plain:
                    raw.extend(chunk)
                    continue
                for ev in parser.feed(chunk):
                    if self._handle_event(ev, put):
                        return
            if cancel.is_set():
                return
            if resp.status >= 400:
                put("failed", "HTTP %d: %s" % (resp.status, error_message(raw.decode("utf-8", "replace"))))
                return
            if plain:
                e = sse.parse_event(raw.decode("utf-8", "replace"))
                if e["error"] != "":
                    put("failed", e["error"])
                    return
                if e["text"] != "":
                    put("delta", e["text"])
            else:
                for ev in parser.finish():
                    if self._handle_event(ev, put):
                        return
            put("finished")
        except (socket.timeout, TimeoutError):
            put("failed", "Timed out after %.0f s without data" % timeout)
        except _Cancelled:
            return
        except _ConnectError as exc:
            put("failed", str(exc))
        except (OSError, http.client.HTTPException, ssl.SSLError) as exc:
            put("failed", "Connection lost: %s" % (exc,))
        except Exception as exc:  # never let the worker die silently
            put("failed", "Request failed: %s" % (exc,))
        finally:
            try:
                if self._conn is not None and self.session_id == sid:
                    self._conn.close()
            except Exception:
                pass

    def _connect(self, sid: int, cancel: threading.Event, u: dict, timeout: float, retries: int) -> http.client.HTTPConnection:
        left = retries
        while True:
            if cancel.is_set():
                raise _Cancelled()
            if u["tls"]:
                conn: http.client.HTTPConnection = http.client.HTTPSConnection(
                    u["host"], u["port"], timeout=timeout, context=ssl.create_default_context())
            else:
                conn = http.client.HTTPConnection(u["host"], u["port"], timeout=timeout)
            self._conn = conn
            try:
                conn.connect()
                return conn
            except (OSError, ssl.SSLError) as exc:
                conn.close()
                if left > 0 and not cancel.is_set():
                    left -= 1
                    continue
                raise _ConnectError("Cannot connect to %s (%s)" % (u["host"], exc))

    @staticmethod
    def _handle_event(data: str, put: Any) -> bool:
        """Returns True when the stream is over (error or [DONE])."""
        e = sse.parse_event(data)
        if e["error"] != "":
            put("failed", e["error"])
            return True
        if e["done"]:
            put("finished")
            return True
        if e["text"] != "":
            put("delta", e["text"])
        return False
