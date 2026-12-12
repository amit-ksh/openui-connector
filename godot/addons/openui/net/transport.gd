## Common interface of the streaming transports (live LLM and offline replay).
## A host creates one, connects the signals, calls start(), then calls poll()
## every frame from _process() until is_active() is false.
##
## Why RefCounted and not Node: no scene-tree dependency, so it works inside
## editor plugins, tests and game code alike. The host owns the polling loop.
class_name OUITransport
extends RefCounted

## A chunk of streamed text (already UTF-8 decoded, never a partial code point).
signal delta(text: String)
## The stream ended normally. `full_text` is the concatenation of all deltas.
signal finished(full_text: String)
## The stream failed or timed out; no further signals follow for this session.
signal failed(message: String)

## Id of the current session. Incremented by every start(); 0 before the first.
var session_id: int = 0
## Text received so far in the current session.
var full_text: String = ""


## Begin a request (or a replay). Cancels a running session. Returns the new session id.
func start(_messages: Array) -> int:
	return session_id


## Advance the transport; call once per frame.
func poll() -> void:
	pass


## Abort the running session. No signal is emitted.
func cancel() -> void:
	pass


func is_active() -> bool:
	return false
