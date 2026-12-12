"""The panel's brain, without bpy: one conversation, one runtime, one transport.

`Session` owns what draw() reads (the evaluated tree and the field specs) and what the
operators and timer drive (generate / stop / dispatch / pump). Blender specifics are
injected: a slot store (`slots.BpySlots` or `MemorySlots`), a redraw callback and a
confirmation provider. That keeps the streaming and write-back logic testable headless.

Main-thread only. The LLM worker thread talks to the session through the transport's queue;
`pump()` (called by a `bpy.app.timers` callback) polls it, which is the only place chunks
enter the runtime. Chunks that arrive between two pumps are pushed as one, and the tree is
evaluated and the panel redrawn at most once per pump.
"""
from __future__ import annotations

import os
import time
from typing import Any, Callable

from ..conversation import Conversation, offline_sample
from ..core.library import Library
from ..core.query_manager import Pending
from ..core.runtime import Runtime
from ..net import providers
from ..net.replay import ReplayClient
from ..tools_core import HostTools, specs as tool_specs
from . import view

PACKAGE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIBRARY_PATH = os.path.join(PACKAGE_DIR, "libraries", "openui-blender.library.json")
SAMPLES_DIR = os.path.join(PACKAGE_DIR, "samples")
CONFIRM_TIMEOUT = 120.0  # seconds before an unanswered confirmation counts as declined
MAX_SLOTS = 512

OK, BUSY, ERR = "ok", "busy", "error"


def list_samples(directory: str = SAMPLES_DIR) -> list[str]:
    """Names of the recorded streams (samples/<name>.stream.json)."""
    try:
        names = sorted(f[:-len(".stream.json")] for f in os.listdir(directory) if f.endswith(".stream.json"))
    except OSError:
        return []
    return names


class MemorySlots:
    """Slot store without Blender: values in a dict. Used by headless tests; the Blender
    version is `slots.BpySlots`. `edit()` plays the part of the user changing a widget."""

    def __init__(self) -> None:
        self.session: "Session | None" = None
        self.values: dict[str, Any] = {}
        self.specs: dict[str, dict] = {}
        self.created: list[str] = []

    def sync(self, fields: dict[str, dict]) -> None:
        for k, spec in fields.items():
            if k not in self.values:
                self.created.append(k)
            self.specs[k] = spec
            self.values[k] = spec["value"]

    def ref(self, key: str) -> Any:
        return key if key in self.values else None

    def value_of(self, key: str) -> Any:
        return self.values.get(key)

    def clear(self) -> None:
        self.values.clear()
        self.specs.clear()

    def edit(self, key: str, value: Any) -> None:
        self.values[key] = value
        if self.session is not None:
            self.session.slot_edited(key, value)


class Session:
    def __init__(self, slots: Any = None, library: Library | None = None) -> None:
        self.lib = library or Library.load_file(LIBRARY_PATH)
        self.slots = slots if slots is not None else MemorySlots()
        if hasattr(self.slots, "session"):
            self.slots.session = self
        self.backend: Any = None
        self.tools: HostTools | None = None
        self.conv = Conversation(self.lib, tool_specs())
        self.rt: Runtime | None = None
        self.transport: Any = None
        self.output = ""
        self._chunks: list[str] = []
        self._output_dirty = False
        self._finished = False

        self.tree: dict | None = None
        self.runtime_errors: list = []
        self.fields: dict[str, dict] = {}
        self.actions: dict[str, dict] = {}   # key -> {"label", "form", "action"}, rebuilt by every draw
        self.ui: dict[str, Any] = {}         # tab selections and accordion state, by component key
        self.dirty = False
        self.status = ("Ready", OK)
        self.pending_url = ""
        self.last_event: dict | None = None

        # Host hooks (set by the Blender glue; tests replace them)
        self.settings: Callable[[], dict] = lambda: {"offline": True, "sample": "", "share_context": True,
                                                      "endpoint": "", "model": "", "api_key": "", "provider": "custom"}
        self.redraw: Callable[[], None] = lambda: None
        self.set_prompt: Callable[[str], None] = lambda text: None
        self.samples_dir = SAMPLES_DIR
        self.replay_speed = 1.0
        self.record_to = ""   # when set, a live stream is saved here (replayable *.stream.json)
        self.confirm_provider: Callable[[str], Pending] | None = None

        self._need_redraw = False
        self._confirm: Pending | None = None
        self._confirm_at = 0.0
        self._last_pump = time.monotonic()

    # Host tools

    def set_backend(self, backend: Any) -> None:
        self.backend = backend
        self.tools = HostTools(backend)
        self.tools.confirm = self.ask_confirm
        if self.rt is not None:
            self.rt.tools = self.tools.tool_map()

    def ask_confirm(self, text: str) -> Pending:
        """Confirmation for the first write of a generation: a modal popup in Blender."""
        if self._confirm is not None and not self._confirm.done:
            return self._confirm
        p = Pending()
        self._confirm = p
        self._confirm_at = time.monotonic()
        if self.confirm_provider is None:
            p.resolve(False)
        else:
            try:
                self.confirm_provider(text)
            except Exception as exc:  # popup could not open: decline, never apply silently
                self.set_status("confirmation unavailable: %s" % exc, ERR)
                p.resolve(False)
        return p

    def answer_confirm(self, yes: bool) -> None:
        if self._confirm is not None:
            self._confirm.resolve(bool(yes))

    # Status

    def set_status(self, text: str, level: str = OK) -> None:
        self.status = (text, level)
        self._need_redraw = True

    @property
    def busy(self) -> bool:
        return self.transport is not None

    @property
    def streaming(self) -> bool:
        return self.rt is not None and self.rt.streaming

    def idle_status(self) -> None:
        s = self.settings()
        if s.get("offline", True):
            self.set_status("offline (recorded samples)", OK)
        else:
            p = providers.get(s.get("provider", "custom"))
            custom = p.id == "custom"
            self.set_status("%s @ %s" % ((s.get("model") if custom else p.model), (s.get("endpoint") if custom else p.base_url)), OK)

    # Runtime

    def new_runtime(self) -> Runtime:
        if self.rt is not None:
            self.rt.dispose()
        self.rt = Runtime(self.lib)
        if self.tools is not None:
            self.rt.tools = self.tools.tool_map()
        self.rt.tree_changed.connect(self._on_tree_changed)
        self.rt.host_event.connect(self._on_host_event)
        self.tree = None
        self.runtime_errors = []
        self.fields = {}
        self.actions = {}
        self.ui = {}
        self.slots.clear()
        self.dirty = True
        return self.rt

    def _on_tree_changed(self) -> None:
        self.dirty = True

    def load_source(self, text: str) -> None:
        """Show a finished program (no model involved), e.g. a saved or edited source."""
        self.new_runtime()
        self.conv.reset()
        self.conv.source = text
        assert self.rt is not None
        self.rt.set_source(text, False)
        self.refresh()

    def refresh(self) -> None:
        """Evaluate the tree, find the input fields and push their values into the slots."""
        if self.rt is None:
            return
        self.dirty = False
        out = self.rt.evaluate_tree()
        self.tree = out["tree"]
        self.runtime_errors = out["errors"]
        fields = view.collect_fields(self.tree, self.rt, self.rt.streaming)
        if len(fields) > MAX_SLOTS:
            fields = dict(list(fields.items())[:MAX_SLOTS])
        self.fields = fields
        self.slots.sync(fields)
        self._need_redraw = True

    def diagnostics(self) -> list[dict]:
        if self.rt is None:
            return []
        return self.rt.get_errors(self.runtime_errors)

    def source(self) -> str:
        """Program text of the stream so far (the model output merged into the program)."""
        if self.busy:
            return self.conv.program_for(self.output, False)
        return self.conv.source

    # Generation

    def _make_transport(self, prompt: str) -> Any:
        s = self.settings()
        if s.get("offline", True):
            name = s.get("sample", "") or offline_sample(prompt, self.conv.source) or "object_tuning"
            path = os.path.join(self.samples_dir, name + ".stream.json")
            r = ReplayClient()
            r.speed = self.replay_speed
            if not r.load_path(path):
                self.set_status("missing sample " + str(name), ERR)
                return None
            return r
        pid = s.get("provider", "custom")
        c = providers.make_client(pid, s.get("endpoint", ""), s.get("model", ""), s.get("api_key", ""))
        if c.api_key == "":
            env = providers.get(pid).key_env
            self.set_status("no API key: set one in the add-on preferences, or OPENUI_API_KEY%s, or enable Offline mode"
                            % (" / " + env if env else ""), ERR)
            return None
        c.record = self.record_to != ""
        return c

    def context(self) -> Any:
        """Selection summary sent along with the prompt (when sharing is on)."""
        if not self.settings().get("share_context", True) or self.tools is None:
            return None
        sel = self.tools.get_selection()
        return sel if isinstance(sel, dict) and sel.get("count", 0) > 0 else None

    def generate(self, prompt: str) -> bool:
        prompt = prompt.strip()
        if prompt == "" or self.busy:
            return False
        transport = self._make_transport(prompt)
        if transport is None:
            return False
        if self.tools is not None:
            self.tools.begin_generation()
        msgs = self.conv.begin(prompt, self.context())
        if not self.conv.is_edit() or self.rt is None:
            self.new_runtime()
        self.output = ""
        self._chunks = []
        self._output_dirty = False
        self._finished = False
        self.transport = transport
        transport.delta.connect(self._on_delta)
        transport.finished.connect(self._on_finished)
        transport.failed.connect(self._on_failed)
        transport.start(msgs)
        self.set_status("streaming...", BUSY)
        return True

    def _on_delta(self, text: str) -> None:
        self.output += text
        self._chunks.append(text)
        self._output_dirty = True

    def _flush(self) -> None:
        """Hand everything received since the last pump to the runtime in one call."""
        if not self._output_dirty or self.rt is None:
            return
        self._output_dirty = False
        if self.conv.is_edit():
            self.rt.set_source(self.conv.program_for(self.output, False), True)
        else:
            self.rt.push_chunk("".join(self._chunks), False)
        self._chunks = []

    def _on_finished(self, _full: str) -> None:
        self._flush()
        save = getattr(self.transport, "save_recording", None)
        if self.record_to and save is not None:
            save(self.record_to)
        program = self.conv.finish(self.output)
        assert self.rt is not None
        if self.conv.is_edit():
            self.rt.set_source(program, False)
        else:
            self.rt.push_chunk("", True)
        self._end_stream()
        self.idle_status()

    def _on_failed(self, message: str) -> None:
        self._flush()
        self._end_stream()
        self.set_status("error: " + message, ERR)

    def stop(self) -> None:
        if self.transport is None:
            return
        self.transport.cancel()
        self._chunks = []
        self._output_dirty = False
        program = self.conv.program_for(self.output, True)
        if self.rt is not None:
            self.rt.set_source(program, False)  # show what arrived, finished
        self._end_stream()
        self.answer_confirm(False)
        self.set_status("stopped", BUSY)

    def _end_stream(self) -> None:
        t = self.transport
        self.transport = None
        if t is not None:
            t.delta.disconnect(self._on_delta)
            t.finished.disconnect(self._on_finished)
            t.failed.disconnect(self._on_failed)
        self._need_redraw = True

    def new_conversation(self) -> None:
        if self.busy:
            self.stop()
        self.conv.reset()
        if self.rt is not None:
            self.rt.dispose()
        self.rt = None
        self.tree = None
        self.runtime_errors = []
        self.fields = {}
        self.actions = {}
        self.ui = {}
        self.slots.clear()
        self.output = ""
        self.idle_status()

    def send_fixes(self) -> bool:
        errors = [{"code": e.get("code"), "statementId": e.get("statementId"), "message": e.get("message"), "hint": e.get("hint")}
                  for e in self.diagnostics() if e.get("severity") != "warning"]
        if not errors or not self.conv.has_program():
            return False
        import json
        return self.generate("Fix these errors in the program. Output only the corrected statements.\n"
                             + json.dumps(errors, ensure_ascii=False, separators=(",", ":")))

    # Events from the program

    def _on_host_event(self, event: dict) -> None:
        self.last_event = event
        t = event.get("type")
        if t == "continue_conversation":  # a ToAssistant button: let the user send it
            self.set_prompt(str(event.get("humanFriendlyMessage", "")))
        elif t == "open_url":
            url = str((event.get("params") or {}).get("url", ""))
            if url.startswith(("http://", "https://")):
                self.pending_url = url  # the panel asks before opening
            else:
                self.set_status("blocked a link that is not http(s)", ERR)
                return
        self.set_status("event: %s" % t, OK)

    # Interaction (called by operators and slot callbacks)

    def dispatch(self, key: str) -> bool:
        """Run the action plan of the Button drawn under `key`."""
        a = self.actions.get(key)
        if a is None or self.rt is None or self.rt.streaming:
            return False
        self.rt.trigger_action(a["label"], a["form"], a["action"])
        return True

    def slot_edited(self, key: str, value: Any) -> None:
        """A widget changed `key`: write it to the runtime (which updates every reader)."""
        spec = self.fields.get(key)
        rt = self.rt
        if spec is None or rt is None or rt.streaming:
            return
        w = spec["wspec"]
        t = spec["type"]
        if t in (view.STR, view.PWD):
            v: Any = str(value)
        elif t == view.NUM:
            v = [float(value)]
        elif t == view.ENUM:
            if value == view.NONE_ITEM:
                return
            v = str(value)
        else:  # BOOL: a group stores one record of all its items
            rec = {}
            for sib in spec["siblings"]:
                s = self.fields.get(sib)
                if s is not None:
                    rec[s["item"]] = bool(self.slots.value_of(sib))
            rec[spec["item"]] = bool(value)
            v = rec
        if w["binding"] is not None:
            rt.set_binding(w["binding"], v)
        else:
            rt.set_field_value(w["form"], w["ctype"], w["name"], v)

    # Main loop

    def pump(self, dt: float | None = None) -> bool:
        """One step of the main-thread timer. Returns True while there is more to do soon."""
        now = time.monotonic()
        if dt is None:
            dt = min(now - self._last_pump, 1.0)
        self._last_pump = now
        if self.transport is not None:
            self.transport.poll()
        self._flush()
        if self.rt is not None:
            self.rt.tick(dt)
        if self._confirm is not None and not self._confirm.done and now - self._confirm_at > CONFIRM_TIMEOUT:
            self._confirm.resolve(False)
        if self.dirty and self.rt is not None:
            self.refresh()
        if self._need_redraw:
            self._need_redraw = False
            self.redraw()
        return self.busy or self.dirty
