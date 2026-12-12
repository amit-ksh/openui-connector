## Offline tests for the net/ transport layer (no external network).
##
##   godot --headless --path godot --script res://tests/transport_runner.gd
##
## Covers the SSE parser (chunks split mid-line and mid-code-point), the stored
## message helpers, request building, replay timing and an end-to-end streaming
## request against a loopback HTTP server on 127.0.0.1.
extends SceneTree

var passed := 0
var total := 0


func check(name: String, cond: bool, detail: String = "") -> void:
	total += 1
	if cond:
		passed += 1
	else:
		print("FAIL ", name, " ", detail)


func _init() -> void:
	test_sse_split_everywhere()
	test_sse_misc()
	test_parse_event()
	test_url_and_body()
	test_messages()
	test_replay()
	test_loopback()
	print("transport %d/%d" % [passed, total])
	quit(0 if passed == total else 1)


func _collect_texts(events: Array) -> String:
	var s := ""
	for e in events:
		s += OUISSEParser.parse_event(e)["text"]
	return s


func test_sse_split_everywhere() -> void:
	var text := "héllo wörld — 日本語 😀 done"
	var stream := ""
	for ch in ["héllo ", "wörld — ", "日本語 ", "😀", " done"]:
		stream += "data: " + JSON.stringify({"choices": [{"delta": {"content": ch}}]}) + "\n\n"
	stream += "data: [DONE]\n\n"
	var bytes := stream.to_utf8_buffer()
	# Split into 1-byte chunks (breaks every multi-byte char and every line) and 2/3/5-byte chunks.
	for size in [1, 2, 3, 5, 7, 4096]:
		var p := OUISSEParser.new()
		var events: Array[String] = []
		var i := 0
		while i < bytes.size():
			events.append_array(p.feed(bytes.slice(i, i + size)))
			i += size
		events.append_array(p.finish())
		check("sse split %d: event count" % size, events.size() == 6, str(events.size()))
		check("sse split %d: text intact" % size, _collect_texts(events) == text, _collect_texts(events))
		check("sse split %d: DONE last" % size, events[events.size() - 1] == "[DONE]")


func test_sse_misc() -> void:
	var p := OUISSEParser.new()
	var ev := p.feed(": keep-alive\r\nevent: message\r\ndata:no-space\r\ndata: second\r\n\r\ndata: x\n\n".to_utf8_buffer())
	check("sse crlf/comment/multiline data", ev == ["no-space\nsecond", "x"], str(ev))
	p = OUISSEParser.new()
	check("sse no event before blank line", p.feed("data: a\n".to_utf8_buffer()).is_empty())
	check("sse finish flushes", p.finish() == ["a"])
	p = OUISSEParser.new()
	p.feed("data: tail".to_utf8_buffer())
	check("sse finish flushes unterminated line", p.finish() == ["tail"])


func test_parse_event() -> void:
	var e := OUISSEParser.parse_event('{"choices":[{"delta":{"content":"hi"}}]}')
	check("event text", e["text"] == "hi" and not e["done"])
	e = OUISSEParser.parse_event('{"choices":[{"delta":{"role":"assistant","content":null}}]}')
	check("event null content", e["text"] == "")
	e = OUISSEParser.parse_event('{"choices":[]}')
	check("event empty choices", e["text"] == "" and e["error"] == "")
	check("event done", OUISSEParser.parse_event(" [DONE] ")["done"])
	e = OUISSEParser.parse_event('{"error":{"message":"bad key"}}')
	check("event error", e["error"] == "bad key")
	e = OUISSEParser.parse_event('{"choices":[{"message":{"content":"whole"}}]}')
	check("event non-streaming message", e["text"] == "whole")
	check("event garbage ignored", OUISSEParser.parse_event("not json")["text"] == "")


func test_url_and_body() -> void:
	var u := OUILLMClient.parse_base_url("https://api.example.com/v1/")
	check("url https", u == {"tls": true, "host": "api.example.com", "port": 443, "path": "/v1"}, str(u))
	u = OUILLMClient.parse_base_url("http://localhost:11434/v1")
	check("url http port", u == {"tls": false, "host": "localhost", "port": 11434, "path": "/v1"}, str(u))
	u = OUILLMClient.parse_base_url("http://[::1]:8080")
	check("url ipv6", u["host"] == "::1" and u["port"] == 8080 and u["path"] == "", str(u))
	check("url invalid", OUILLMClient.parse_base_url("ftp://x")["host"] == "")
	var c := OUILLMClient.new()
	c.model = "m"
	c.temperature = 0.2
	c.max_tokens = 100
	c.extra_body = {"top_p": 0.9}
	var b: Dictionary = JSON.parse_string(c.build_body([{"role": "user", "content": "hi"}]))
	check("body fields", b["model"] == "m" and b["stream"] == true and b["max_tokens"] == 100 and b["top_p"] == 0.9 and b["temperature"] == 0.2)
	c.api_key = "k"
	c.headers = {"X-A": "b"}
	var h := c.build_headers()
	check("headers", h.has("Authorization: Bearer k") and h.has("X-A: b") and h.has("Content-Type: application/json"))
	c.api_key = ""
	check("no auth header without key", not "Authorization: Bearer " in "\n".join(c.build_headers()))
	check("explicit key wins", OUILLMClient.resolve_api_key("abc") == "abc")


func test_messages() -> void:
	var stored := OUIMessages.wrap_stored("root = A()", "demo lib", "1.0.0")
	check("wrap_stored", stored == "]]>openui:content?library=demo+lib%401.0.0\nroot = A()\n]]>openui:end", stored)
	check("assistant strips markers", OUIMessages.assistant_for_model(stored) == "root = A()")
	var multi := "]]>openui:content\nold\n]]>openui:context\n{}\n]]>openui:end\n]]>openui:content\nnew\nline2\n]]>openui:context\n{\"a\":1}"
	check("last content wins, context dropped", OUIMessages.assistant_for_model(multi) == "new\nline2")
	check("mid-line content marker", OUIMessages.assistant_for_model("root = A(\n]]>openui:content\nroot = B()") == "root = B()")
	check("plain text untouched", OUIMessages.assistant_for_model("root = A()\n") == "root = A()\n")
	var u := OUIMessages.wrap_user_action("Save", {"note": "x"}, {"id": 42.0})
	check("wrap_user_action", u == "]]>openui:content\nSave\n]]>openui:context\n[\"User clicked: Save\",{\"note\":\"x\"},{\"id\":42}]", u)
	check("user for model", OUIMessages.user_for_model(u) == "Save\ncontext and form values = [\"User clicked: Save\",{\"note\":\"x\"},{\"id\":42}]")
	var m := OUIMessages.build("SYS", [{"role": "user", "content": "make ui"}, {"role": "assistant", "content": stored}, {"role": "user", "content": u}])
	check("build order", m.size() == 4 and m[0]["role"] == "system" and m[1]["content"] == "make ui" and m[2]["content"] == "root = A()" and m[3]["role"] == "user")


func test_replay() -> void:
	var r := OUIReplayClient.new()
	r.load_events([{"t": 0, "text": "ab"}, {"t": 50, "text": "c"}, {"t": 80, "text": "😀"}])
	var got: Array[String] = []
	var fin: Array[String] = []
	r.delta.connect(func(t: String) -> void: got.append(t))
	r.finished.connect(func(t: String) -> void: fin.append(t))
	r.start()
	r.poll()
	check("replay first delta immediate", got == ["ab"], str(got))
	var t0 := Time.get_ticks_msec()
	while r.is_active() and Time.get_ticks_msec() - t0 < 2000:
		OS.delay_msec(5)
		r.poll()
	check("replay complete", got == ["ab", "c", "😀"] and fin == ["abc😀"], str(got))
	check("replay timing honoured", Time.get_ticks_msec() - t0 >= 70, str(Time.get_ticks_msec() - t0))
	r.speed = 0
	got.clear()
	r.start()
	r.poll()
	check("replay speed 0 flushes", got.size() == 3 and not r.is_active())
	r.start()
	r.cancel()
	r.poll()
	check("replay cancel", not r.is_active())
	var empty := OUIReplayClient.new()
	var errs: Array[String] = []
	empty.failed.connect(func(m: String) -> void: errs.append(m))
	empty.start()
	check("replay empty fails", errs.size() == 1)


# ── loopback end-to-end ────────────────────────────────────────────────────

func test_loopback() -> void:
	var server := TCPServer.new()
	var port := 0
	for p in range(38211, 38260):
		if server.listen(p, "127.0.0.1") == OK:
			port = p
			break
	check("loopback listen", port != 0)
	if port == 0:
		return
	var pieces := _server_script()
	var client := OUILLMClient.new()
	client.base_url = "http://127.0.0.1:%d/v1" % port
	client.model = "test"
	client.api_key = "secret"
	client.record = true
	var deltas: Array[String] = []
	var result := {"finished": "", "failed": ""}
	client.delta.connect(func(t: String) -> void: deltas.append(t))
	client.finished.connect(func(t: String) -> void: result["finished"] = t)
	client.failed.connect(func(m: String) -> void: result["failed"] = m)
	client.start([{"role": "user", "content": "hi"}])

	var conn: StreamPeerTCP = null
	var req := PackedByteArray()
	var sent := 0
	var last_send := 0
	var t0 := Time.get_ticks_msec()
	while client.is_active() and Time.get_ticks_msec() - t0 < 8000:
		client.poll()
		if conn == null and server.is_connection_available():
			conn = server.take_connection()
		if conn != null:
			conn.poll()
			if not _request_done(req):
				var avail := conn.get_available_bytes()
				if avail > 0:
					req.append_array(conn.get_data(avail)[1])
			if _request_done(req) and sent < pieces.size() and Time.get_ticks_msec() - last_send >= 15:
				conn.put_data(pieces[sent])
				sent += 1
				last_send = Time.get_ticks_msec()
		OS.delay_msec(2)
	var request_text := req.get_string_from_utf8()
	check("loopback request line", request_text.begins_with("POST /v1/chat/completions HTTP/1.1"), request_text.left(60))
	check("loopback auth header", request_text.contains("Authorization: Bearer secret"))
	check("loopback body is stream json", request_text.contains('"stream":true'))
	check("loopback no failure", result["failed"] == "", result["failed"])
	check("loopback finished text", result["finished"] == "Grüße 日本語😀!", result["finished"])
	check("loopback deltas", "".join(deltas) == "Grüße 日本語😀!" and deltas.size() == 5, str(deltas))
	check("loopback recorded", client.recording.size() == 5 and client.recording[0].has("t"))
	check("loopback client idle", not client.is_active())
	if conn != null:
		conn.disconnect_from_host()
	server.stop()
	_test_http_error()
	_test_sse_error()
	_test_providers()


## Chunked SSE response; the stream is cut inside multi-byte characters across HTTP chunks.
func _server_script() -> Array:
	var sse := ""
	for t in ["Gr", "üße ", "日本語", "😀", "!"]:
		sse += "data: " + JSON.stringify({"choices": [{"delta": {"content": t}}]}) + "\n\n"
	sse += "data: [DONE]\n\n"
	var data := sse.to_utf8_buffer()
	var out: Array = ["HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n".to_utf8_buffer()]
	var i := 0
	var step := 11  # odd size: guaranteed to split multi-byte sequences and lines
	while i < data.size():
		var part := data.slice(i, i + step)
		var chunk := ("%x\r\n" % part.size()).to_utf8_buffer()
		chunk.append_array(part)
		chunk.append_array("\r\n".to_utf8_buffer())
		out.append(chunk)
		i += step
	out.append("0\r\n\r\n".to_utf8_buffer())
	return out


func _request_done(req: PackedByteArray) -> bool:
	var s := req.get_string_from_utf8()
	var i := s.find("\r\n\r\n")
	if i < 0:
		return false
	var m := RegEx.create_from_string("(?i)content-length: *(\\d+)").search(s)
	var need := int(m.get_string(1)) if m else 0
	return req.size() - (s.substr(0, i + 4).to_utf8_buffer().size()) >= need


func _test_http_error() -> void:
	var server := TCPServer.new()
	var port := 0
	for p in range(38300, 38340):
		if server.listen(p, "127.0.0.1") == OK:
			port = p
			break
	var client := OUILLMClient.new()
	client.base_url = "http://127.0.0.1:%d" % port
	client.model = "x"
	var failures: Array[String] = []
	client.failed.connect(func(m: String) -> void: failures.append(m))
	client.start([])
	var conn: StreamPeerTCP = null
	var req := PackedByteArray()
	var replied := false
	var t0 := Time.get_ticks_msec()
	while client.is_active() and Time.get_ticks_msec() - t0 < 5000:
		client.poll()
		if conn == null and server.is_connection_available():
			conn = server.take_connection()
		if conn != null and not replied:
			conn.poll()
			var avail := conn.get_available_bytes()
			if avail > 0:
				req.append_array(conn.get_data(avail)[1])
			if _request_done(req):
				var body := '{"error":{"message":"Invalid API key"}}'
				conn.put_data(("HTTP/1.1 401 Unauthorized\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [body.length(), body]).to_utf8_buffer())
				replied = true
		OS.delay_msec(2)
	check("http 401 reported", failures.size() == 1 and failures[0].contains("401") and failures[0].contains("Invalid API key"), str(failures))
	# Timeout: server accepts but never answers.
	client.timeout_sec = 0.3
	failures.clear()
	client.start([])
	t0 = Time.get_ticks_msec()
	var conn2: StreamPeerTCP = null
	while client.is_active() and Time.get_ticks_msec() - t0 < 5000:
		client.poll()
		if conn2 == null and server.is_connection_available():
			conn2 = server.take_connection()
		OS.delay_msec(2)
	check("timeout reported", failures.size() == 1 and failures[0].contains("Timed out"), str(failures))
	# Unreachable port: connect failure after one retry.
	client.base_url = "http://127.0.0.1:1"
	failures.clear()
	client.start([])
	t0 = Time.get_ticks_msec()
	while client.is_active() and Time.get_ticks_msec() - t0 < 5000:
		client.poll()
		OS.delay_msec(2)
	check("connect failure reported", failures.size() == 1, str(failures))
	server.stop()


## HTTP 200 whose event stream carries an error object (some providers do this) must fail.
func _test_sse_error() -> void:
	var server := TCPServer.new()
	var port := 0
	for p in range(38341, 38380):
		if server.listen(p, "127.0.0.1") == OK:
			port = p
			break
	var client := OUILLMClient.new()
	client.base_url = "http://127.0.0.1:%d" % port
	client.model = "x"
	var failures: Array[String] = []
	var finished: Array[String] = []
	client.failed.connect(func(m: String) -> void: failures.append(m))
	client.finished.connect(func(t: String) -> void: finished.append(t))
	client.start([])
	var conn: StreamPeerTCP = null
	var req := PackedByteArray()
	var replied := false
	var t0 := Time.get_ticks_msec()
	while client.is_active() and Time.get_ticks_msec() - t0 < 5000:
		client.poll()
		if conn == null and server.is_connection_available():
			conn = server.take_connection()
		if conn != null and not replied:
			conn.poll()
			var avail := conn.get_available_bytes()
			if avail > 0:
				req.append_array(conn.get_data(avail)[1])
			if _request_done(req):
				var body := 'data: {"error": {"message": "Insufficient credits", "code": 402}}\n\n'
				conn.put_data(("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [body.length(), body]).to_utf8_buffer())
				replied = true
		OS.delay_msec(2)
	check("in-stream error reported as failure", failures == ["Insufficient credits"] and finished.is_empty(), str(failures))
	server.stop()


func _test_providers() -> void:
	check("presets listed", OUIProviders.ids() == PackedStringArray(["nebius_flash", "nebius_pro", "openai", "custom"]))
	var c := OUIProviders.make_client("nebius_flash", "http://ignored", "ignored")
	var b: Dictionary = JSON.parse_string(c.build_body([]))
	check("nebius preset url/model", c.base_url == "https://api.tokenfactory.nebius.com/v1" and c.model == "deepseek-ai/DeepSeek-V4.1-Flash-1017-fast")
	check("nebius preset body", int(b["max_tokens"]) == 12000 and b["chat_template_kwargs"] == {"thinking": false}, str(b))
	c.extra_body["x"] = 1
	check("preset extra_body is a copy", not (OUIProviders.get_preset("nebius_flash")["extra_body"] as Dictionary).has("x"))
	check("openai preset has no extra body", not JSON.parse_string(OUIProviders.make_client("openai").build_body([])).has("chat_template_kwargs"))
	c = OUIProviders.make_client("custom", "http://localhost:1/v1", "m")
	check("custom uses the given endpoint", c.base_url == "http://localhost:1/v1" and c.model == "m" and c.max_tokens == 0)
	check("explicit key beats env", OUIProviders.resolve_api_key("exp", "nebius_flash") == "exp")
	# The env lookup order is covered by the Python host's tests; here only unset variables are checked.
	if OS.get_environment("OPENUI_API_KEY") == "" and OS.get_environment("NEBIUS_API_KEY") == "":
		check("no key anywhere", OUIProviders.resolve_api_key("", "nebius_pro") == "")
