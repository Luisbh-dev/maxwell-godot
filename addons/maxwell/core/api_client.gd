@tool
extends Node
## Streaming client for the MiniMax OpenAI-compatible Chat Completions API.
##
## HTTPRequest only hands back the full body, so this drives an HTTPClient by
## hand and parses the Server-Sent Events as they arrive.

signal content_delta(text: String)
signal reasoning_delta(text: String)
## `message` is the complete assistant message, ready to append to the history.
signal completed(message: Dictionary, usage: Dictionary, finish_reason: String)
signal failed(error: String)
## A tool call is being written by the model: its name and how many
## characters of arguments have arrived so far.
signal tool_call_progress(tool_name: String, argument_chars: int)

## HTTP status of the last response, 0 if the server was never reached.
var last_status_code := 0
## True once any part of the answer has been streamed out.
var streamed_anything := false

enum State { IDLE, CONNECTING, REQUESTING, READING }

const IDLE_TIMEOUT_SEC := 120.0
## On Windows the engine takes 30 seconds to notice that nobody answers.
const CONNECT_TIMEOUT_SEC := 10.0

var _http: HTTPClient
var _state: State = State.IDLE
var _path := ""
var _headers := PackedStringArray()
var _body := ""
var _buffer := PackedByteArray()
var _raw := ""
var _saw_event := false
var _response_code := 0
var _last_activity := 0.0

var _content := ""
var _reasoning := ""
var _tool_calls: Array = []
var _usage := {}
var _finish_reason := ""


func _ready() -> void:
	set_process(false)


func is_busy() -> bool:
	return _state != State.IDLE


func start(base_url: String, api_key: String, payload: Dictionary) -> void:
	cancel()
	var url := _parse_url(base_url.trim_suffix("/") + "/chat/completions")
	if url.is_empty():
		failed.emit("Invalid base URL: %s" % base_url)
		return

	_path = url.path
	_headers = PackedStringArray([
		"Content-Type: application/json",
		"Accept: text/event-stream",
		"Authorization: Bearer " + api_key,
	])
	_body = JSON.stringify(payload)
	_buffer = PackedByteArray()
	_raw = ""
	_saw_event = false
	_response_code = 0
	last_status_code = 0
	streamed_anything = false
	_content = ""
	_reasoning = ""
	_tool_calls = []
	_usage = {}
	_finish_reason = ""

	_http = HTTPClient.new()
	var tls: TLSOptions = TLSOptions.client() if url.tls else null
	var err := _http.connect_to_host(url.host, url.port, tls)
	if err != OK:
		_http = null
		failed.emit("Could not connect to %s (%s)." % [url.host, error_string(err)])
		return
	_state = State.CONNECTING
	_touch()
	set_process(true)


func cancel() -> void:
	if _http:
		_http.close()
		_http = null
	_state = State.IDLE
	set_process(false)


func _process(_delta: float) -> void:
	if _state == State.IDLE or _http == null:
		return
	if Time.get_ticks_msec() / 1000.0 - _last_activity > IDLE_TIMEOUT_SEC:
		_fail("The request timed out.")
		return

	_http.poll()
	var status := _http.get_status()

	match _state:
		State.CONNECTING:
			if status == HTTPClient.STATUS_CONNECTED:
				var err := _http.request(HTTPClient.METHOD_POST, _path, _headers, _body)
				if err != OK:
					_fail("Could not send the request (%s)." % error_string(err))
					return
				_state = State.REQUESTING
				_touch()
			elif status != HTTPClient.STATUS_RESOLVING and status != HTTPClient.STATUS_CONNECTING:
				_fail(_status_error(status))
			elif Time.get_ticks_msec() / 1000.0 - _last_activity > CONNECT_TIMEOUT_SEC:
				_fail(_status_error(HTTPClient.STATUS_CANT_CONNECT))
		State.REQUESTING:
			if status == HTTPClient.STATUS_BODY or status == HTTPClient.STATUS_CONNECTED:
				_response_code = _http.get_response_code()
				last_status_code = _response_code
				_state = State.READING
				_touch()
				if status == HTTPClient.STATUS_CONNECTED:
					_finish()
			elif status != HTTPClient.STATUS_REQUESTING:
				_fail(_status_error(status))
		State.READING:
			while _http != null and _http.get_status() == HTTPClient.STATUS_BODY:
				var chunk := _http.read_response_body_chunk()
				if chunk.is_empty():
					break
				_touch()
				_buffer.append_array(chunk)
				_drain_lines()
			if _http != null and _http.get_status() != HTTPClient.STATUS_BODY:
				_finish()


func _touch() -> void:
	_last_activity = Time.get_ticks_msec() / 1000.0


## Splits on raw newline bytes before decoding, so a multi-byte character cut
## in half by a chunk boundary is never decoded early.
func _drain_lines() -> void:
	while _state == State.READING:
		var nl := _buffer.find(10)
		if nl == -1:
			return
		var line := _buffer.slice(0, nl).get_string_from_utf8()
		_buffer = _buffer.slice(nl + 1)
		_handle_line(line.strip_edges())


func _handle_line(line: String) -> void:
	if line.is_empty():
		return
	if _response_code != 200 or not line.begins_with("data:"):
		if not line.begins_with(":") and not line.begins_with("event:"):
			_raw += line + "\n"
		return
	var data := line.substr(5).strip_edges()
	if data == "[DONE]":
		return
	var parsed: Variant = JSON.parse_string(data)
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	_saw_event = true
	_handle_event(parsed)


func _handle_event(event: Dictionary) -> void:
	var api_error := _extract_error(event)
	if not api_error.is_empty():
		_fail(api_error)
		return

	if typeof(event.get("usage")) == TYPE_DICTIONARY:
		_usage = event["usage"]

	var choices: Variant = event.get("choices")
	if typeof(choices) != TYPE_ARRAY or choices.is_empty():
		return
	var choice: Dictionary = choices[0]
	if choice.get("finish_reason") != null:
		_finish_reason = str(choice["finish_reason"])

	var delta: Variant = choice.get("delta")
	if typeof(delta) != TYPE_DICTIONARY:
		return

	var reasoning: Variant = delta.get("reasoning_content")
	if typeof(reasoning) == TYPE_STRING and not reasoning.is_empty():
		_reasoning += reasoning
		streamed_anything = true
		reasoning_delta.emit(reasoning)

	var content: Variant = delta.get("content")
	if typeof(content) == TYPE_STRING and not content.is_empty():
		_content += content
		streamed_anything = true
		content_delta.emit(content)

	var calls: Variant = delta.get("tool_calls")
	if typeof(calls) == TYPE_ARRAY:
		for call in calls:
			if typeof(call) == TYPE_DICTIONARY:
				_merge_tool_call(call)


## Tool calls stream as fragments keyed by `index`; the arguments JSON arrives
## in pieces that have to be concatenated.
func _merge_tool_call(fragment: Dictionary) -> void:
	var index := _tool_calls.size() - 1
	if fragment.get("index") != null:
		index = int(fragment["index"])
	elif typeof(fragment.get("id")) == TYPE_STRING and not fragment["id"].is_empty():
		index = _tool_calls.size()
	index = maxi(index, 0)
	while _tool_calls.size() <= index:
		_tool_calls.append({"id": "", "type": "function", "function": {"name": "", "arguments": ""}})
	var call: Dictionary = _tool_calls[index]
	if typeof(fragment.get("id")) == TYPE_STRING and not fragment["id"].is_empty():
		call["id"] = fragment["id"]
	var fn: Variant = fragment.get("function")
	if typeof(fn) == TYPE_DICTIONARY:
		if typeof(fn.get("name")) == TYPE_STRING:
			call["function"]["name"] += fn["name"]
		if typeof(fn.get("arguments")) == TYPE_STRING:
			call["function"]["arguments"] += fn["arguments"]
	streamed_anything = true
	tool_call_progress.emit(call["function"]["name"], call["function"]["arguments"].length())


func _finish() -> void:
	if not _buffer.is_empty():
		_buffer.append(10)
		_drain_lines()
	if _state == State.IDLE:
		return  # A late event already reported an error.

	if _response_code != 200:
		_fail(_http_error(_response_code, _raw))
		return

	# Some gateways answer with a plain JSON body even when `stream` is set.
	if not _saw_event:
		var parsed: Variant = JSON.parse_string(_raw)
		if typeof(parsed) != TYPE_DICTIONARY:
			_fail("The server returned an empty or unreadable response.")
			return
		var api_error := _extract_error(parsed)
		if not api_error.is_empty():
			_fail(api_error)
			return
		var choices: Variant = parsed.get("choices")
		if typeof(choices) != TYPE_ARRAY or choices.is_empty() or typeof(choices[0].get("message")) != TYPE_DICTIONARY:
			_fail("The server returned a response without any message.")
			return
		var message: Dictionary = choices[0]["message"]
		message["role"] = "assistant"
		if typeof(message.get("content")) == TYPE_STRING and not message["content"].is_empty():
			content_delta.emit(message["content"])
		var plain_usage: Dictionary = parsed["usage"] if typeof(parsed.get("usage")) == TYPE_DICTIONARY else {}
		var reason := str(choices[0].get("finish_reason", "stop"))
		cancel()
		completed.emit(message, plain_usage, reason)
		return

	var message := {"role": "assistant", "content": _content}
	if not _reasoning.is_empty():
		message["reasoning_content"] = _reasoning
	if not _tool_calls.is_empty():
		for i in _tool_calls.size():
			if str(_tool_calls[i]["id"]).is_empty():
				_tool_calls[i]["id"] = "call_%d_%d" % [Time.get_ticks_msec(), i]
		message["tool_calls"] = _tool_calls
	var usage := _usage
	var finish_reason := _finish_reason
	cancel()
	completed.emit(message, usage, finish_reason)


func _fail(error: String) -> void:
	cancel()
	failed.emit(error)


## Covers both the OpenAI-style `error` object and MiniMax's `base_resp`.
static func _extract_error(data: Dictionary) -> String:
	var err: Variant = data.get("error")
	if typeof(err) == TYPE_DICTIONARY:
		return str(err.get("message", err))
	if typeof(err) == TYPE_STRING and not err.is_empty():
		return err
	var base: Variant = data.get("base_resp")
	if typeof(base) == TYPE_DICTIONARY and int(base.get("status_code", 0)) != 0:
		return "%s (code %d)" % [str(base.get("status_msg", "API error")), int(base["status_code"])]
	return ""


static func _http_error(code: int, raw: String) -> String:
	var detail := raw.strip_edges()
	var parsed: Variant = JSON.parse_string(detail)
	if typeof(parsed) == TYPE_DICTIONARY:
		var api_error := _extract_error(parsed)
		if not api_error.is_empty():
			detail = api_error
	if detail.length() > 400:
		detail = detail.substr(0, 400) + "…"
	var hint := ""
	if code == 401 or code == 403:
		hint = " Check the API key in the Maxwell settings. M Plan keys and pay-as-you-go keys are not interchangeable, and M Plan keys do not work on the US endpoint."
	elif code == 429:
		hint = " Rate limit or plan quota reached."
	return "HTTP %d: %s%s" % [code, detail if not detail.is_empty() else "no details", hint]


static func _status_error(status: int) -> String:
	match status:
		HTTPClient.STATUS_CANT_RESOLVE:
			return "Could not resolve the API host. Check your connection and the base URL."
		HTTPClient.STATUS_CANT_CONNECT:
			return "Could not connect to the API host."
		HTTPClient.STATUS_CONNECTION_ERROR:
			return "The connection was lost."
		HTTPClient.STATUS_TLS_HANDSHAKE_ERROR:
			return "TLS handshake failed."
	return "Unexpected connection state (%d)." % status


## Returns {tls, host, port, path}, or an empty dictionary if the URL is invalid.
static func _parse_url(url: String) -> Dictionary:
	var tls := true
	var rest := url
	if url.begins_with("https://"):
		rest = url.substr(8)
	elif url.begins_with("http://"):
		rest = url.substr(7)
		tls = false
	else:
		return {}
	var slash := rest.find("/")
	var host_port := rest if slash == -1 else rest.substr(0, slash)
	var path := "/" if slash == -1 else rest.substr(slash)
	var host := host_port
	var port := 443 if tls else 80
	var colon := host_port.rfind(":")
	if colon != -1:
		host = host_port.substr(0, colon)
		port = host_port.substr(colon + 1).to_int()
	if host.is_empty() or port <= 0:
		return {}
	return {"tls": tls, "host": host, "port": port, "path": path}
