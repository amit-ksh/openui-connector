## Streaming client for OpenAI-compatible Chat Completions (`stream: true`, SSE).
##
## Built on HTTPClient (HTTPRequest would buffer the whole body) and polled by the
## host once per frame:
##
##   var llm := OUILLMClient.new()
##   llm.base_url = "https://api.openai.com/v1"
##   llm.model = "gpt-4o-mini"
##   llm.api_key = OUILLMClient.resolve_api_key()   # env OPENUI_API_KEY
##   llm.delta.connect(func(t): parser.push(t))
##   llm.start(OUIMessages.build(system_prompt, turns))
##   # in _process: llm.poll()
##
## The API key is never stored by this class beyond the instance and is never logged.
## Hosts load it from OPENUI_API_KEY or their own settings store, not from res://.
class_name OUILLMClient
extends OUITransport

enum State { IDLE, CONNECTING, REQUESTING, BODY }

var base_url := "https://api.openai.com/v1"
var model := ""
var api_key := ""
## Extra request headers, e.g. {"HTTP-Referer": "..."}.
var headers := {}
var temperature := -1.0  ## < 0 leaves the provider default.
var max_tokens := 0  ## <= 0 leaves the provider default.
## Merged into the request body last (provider specific options).
var extra_body := {}
## Seconds without any progress before the request fails.
var timeout_sec := 30.0
## Connection attempts that fail before the request was sent are retried this often.
var connect_retries := 1
## When true every delta is appended to `recording` ({"t": ms, "text": ...}).
var record := false
var recording: Array = []

var _http: HTTPClient
var _state := State.IDLE
var _body := ""
var _tls := false
var _host := ""
var _port := 443
var _path := ""
var _parser: OUISSEParser
var _last_activity := 0
var _t0 := 0
var _retries_left := 0
var _code := 0
var _error_body := PackedByteArray()
var _raw_json := PackedByteArray()  # non-SSE (plain JSON) reply
var _first_byte := true
var _plain_json := false


## Key from the host if given, else the OPENUI_API_KEY environment variable.
static func resolve_api_key(explicit: String = "") -> String:
	return explicit if explicit != "" else OS.get_environment("OPENUI_API_KEY")


## Split "https://host:port/prefix" into {tls, host, port, path}. Empty host on error.
static func parse_base_url(url: String) -> Dictionary:
	var s := url.strip_edges()
	var tls := true
	if s.begins_with("https://"):
		s = s.substr(8)
	elif s.begins_with("http://"):
		s = s.substr(7)
		tls = false
	else:
		return {"tls": tls, "host": "", "port": 0, "path": ""}
	var slash := s.find("/")
	var authority := s if slash < 0 else s.substr(0, slash)
	var path := "" if slash < 0 else s.substr(slash)
	var host := authority
	var port := 443 if tls else 80
	if authority.begins_with("["):  # IPv6 literal
		var close := authority.find("]")
		host = authority.substr(1, close - 1)
		if authority.length() > close + 2 and authority[close + 1] == ":":
			port = authority.substr(close + 2).to_int()
	elif authority.contains(":"):
		host = authority.get_slice(":", 0)
		port = authority.get_slice(":", 1).to_int()
	return {"tls": tls, "host": host, "port": port, "path": path.rstrip("/")}


## JSON request body for the given messages.
func build_body(messages: Array) -> String:
	var b := {"model": model, "messages": messages, "stream": true}
	if temperature >= 0.0:
		b["temperature"] = temperature
	if max_tokens > 0:
		b["max_tokens"] = max_tokens
	for k in extra_body:
		b[k] = extra_body[k]
	return JSON.stringify(b)


func build_headers() -> PackedStringArray:
	var h := PackedStringArray(["Content-Type: application/json", "Accept: text/event-stream", "User-Agent: openui-godot"])
	if api_key != "":
		h.append("Authorization: Bearer " + api_key)
	for k in headers:
		h.append("%s: %s" % [k, headers[k]])
	return h


func is_active() -> bool:
	return _state != State.IDLE


func start(messages: Array) -> int:
	cancel()
	session_id += 1
	full_text = ""
	recording = []
	var u := parse_base_url(base_url)
	if u["host"] == "":
		_fail_now("Invalid base URL: " + base_url)
		return session_id
	_tls = u["tls"]
	_host = u["host"]
	_port = u["port"]
	_path = String(u["path"]) + "/chat/completions"
	_body = build_body(messages)
	_parser = OUISSEParser.new()
	_code = 0
	_error_body = PackedByteArray()
	_raw_json = PackedByteArray()
	_first_byte = true
	_plain_json = false
	_retries_left = connect_retries
	_t0 = Time.get_ticks_msec()
	_connect()
	return session_id


func cancel() -> void:
	if _http != null:
		_http.close()
	_http = null
	_state = State.IDLE


## Write `recording` as a replayable stream file ([{"t": ms, "text": "..."}]).
func save_recording(path: String) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(recording, "\t"))
	return OK


func _connect() -> void:
	_http = HTTPClient.new()
	var err := _http.connect_to_host(_host, _port, TLSOptions.client() if _tls else null)
	if err != OK:
		_fail_now("Cannot connect to %s: %s" % [_host, error_string(err)])
		return
	_state = State.CONNECTING
	_touch()


func _touch() -> void:
	_last_activity = Time.get_ticks_msec()


func poll() -> void:
	if _state == State.IDLE:
		return
	var sid := session_id
	_http.poll()
	var st := _http.get_status()
	match _state:
		State.CONNECTING:
			match st:
				HTTPClient.STATUS_CONNECTED:
					var err := _http.request(HTTPClient.METHOD_POST, _path, build_headers(), _body)
					if err != OK:
						_fail_now("Request failed: " + error_string(err))
						return
					_state = State.REQUESTING
					_touch()
				HTTPClient.STATUS_CANT_RESOLVE, HTTPClient.STATUS_CANT_CONNECT, HTTPClient.STATUS_CONNECTION_ERROR, HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
					if _retries_left > 0:
						_retries_left -= 1
						_http.close()
						_connect()
					else:
						_fail_now("Cannot connect to %s (%s)" % [_host, _status_name(st)])
						return
		State.REQUESTING:
			if st == HTTPClient.STATUS_BODY or (st == HTTPClient.STATUS_CONNECTED and _http.has_response()):
				_code = _http.get_response_code()
				_state = State.BODY
				_touch()
			elif st != HTTPClient.STATUS_REQUESTING:
				_fail_now("Connection lost before a response (%s)" % _status_name(st))
				return
	if _state == State.BODY:
		_read_body(sid)
		if sid != session_id or _state == State.IDLE:
			return
		st = _http.get_status()
		if st != HTTPClient.STATUS_BODY:
			_end_of_body()
			return
	if _state != State.IDLE and Time.get_ticks_msec() - _last_activity > int(timeout_sec * 1000.0):
		_fail_now("Timed out after %.0f s without data" % timeout_sec)


func _read_body(sid: int) -> void:
	for _i in 16:
		if _http.get_status() != HTTPClient.STATUS_BODY:
			return
		var chunk := _http.read_response_body_chunk()
		if chunk.is_empty():
			return
		_touch()
		_on_bytes(chunk)
		if sid != session_id or _state == State.IDLE:
			return


func _on_bytes(chunk: PackedByteArray) -> void:
	if _code >= 400:
		_error_body.append_array(chunk)
		return
	if _first_byte:
		_first_byte = false
		_plain_json = chunk[0] == 123  # '{': plain JSON reply or error instead of SSE
	if _plain_json:
		_raw_json.append_array(chunk)
		return
	feed_bytes(chunk)


## Feed raw stream bytes (also the entry point for offline tests).
func feed_bytes(chunk: PackedByteArray) -> void:
	var sid := session_id
	for ev in _parser.feed(chunk):
		_handle_event(ev)
		if sid != session_id or _state == State.IDLE:
			return


func _handle_event(data: String) -> void:
	var e := OUISSEParser.parse_event(data)
	if e["error"] != "":
		_fail_now(e["error"])
	elif e["done"]:
		_finish()
	elif e["text"] != "":
		_emit_delta(e["text"])


func _emit_delta(text: String) -> void:
	full_text += text
	if record:
		recording.append({"t": Time.get_ticks_msec() - _t0, "text": text})
	delta.emit(text)


func _end_of_body() -> void:
	if _code >= 400:
		_fail_now("HTTP %d: %s" % [_code, _error_message(_error_body.get_string_from_utf8())])
		return
	var sid := session_id
	if _plain_json:
		var e := OUISSEParser.parse_event(_raw_json.get_string_from_utf8())
		if e["error"] != "":
			_fail_now(e["error"])
			return
		if e["text"] != "":
			_emit_delta(e["text"])
	else:
		for ev in _parser.finish():
			_handle_event(ev)
			if sid != session_id or _state == State.IDLE:
				return
	_finish()


func _finish() -> void:
	if _state == State.IDLE:
		return
	var text := full_text
	cancel()
	finished.emit(text)


func _fail_now(message: String) -> void:
	cancel()
	failed.emit(message)


static func _error_message(body: String) -> String:
	var j: Variant = JSON.parse_string(body)
	if j is Dictionary and j.get("error") is Dictionary and j["error"].get("message") != null:
		return String(j["error"]["message"])
	if j is Dictionary and j.get("error") is String:
		return j["error"]
	return body.strip_edges().left(500)


static func _status_name(st: int) -> String:
	match st:
		HTTPClient.STATUS_CANT_RESOLVE:
			return "cannot resolve host"
		HTTPClient.STATUS_CANT_CONNECT:
			return "cannot connect"
		HTTPClient.STATUS_CONNECTION_ERROR:
			return "connection error"
		HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
			return "TLS handshake error"
		HTTPClient.STATUS_DISCONNECTED:
			return "disconnected"
	return "status %d" % st
