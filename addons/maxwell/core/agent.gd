@tool
extends Node
## The agent loop: sends the conversation to the model, runs the tools it asks
## for (after approval when they change something) and repeats until the model
## answers without calling a tool.

signal reasoning_delta(text: String)
signal content_delta(text: String)
## A model response finished streaming. More may follow if it called tools.
signal message_finished(message: Dictionary)
signal tool_started(call_id: String, tool_name: String, args: Dictionary)
signal tool_finished(call_id: String, tool_name: String, result: String)
## Emitted for a tool that changes something; answer with resolve_approval().
signal approval_requested(call_id: String, tool_name: String, args: Dictionary)
signal usage_updated(usage: Dictionary)
## The history is being summarized to fit the context budget.
signal compaction_started
signal compaction_finished(succeeded: bool)
signal turn_finished
signal failed(error: String)
## What the agent is doing right now, for a status indicator. "" when idle.
signal activity_changed(text: String)

signal _approval_decided(approved: bool)
signal _async_done(result: Variant)

const ApiClient := preload("res://addons/maxwell/core/api_client.gd")
const Tools := preload("res://addons/maxwell/core/tools.gd")
const Settings := preload("res://addons/maxwell/core/settings.gd")

## A safety net against a model stuck in a loop, not a budget: a real task
## (build a level, test it, fix it) easily takes a hundred steps.
const MAX_STEPS_PER_TURN := 200
const MAX_RETRIES := 2
## HTTP codes worth trying again: rate limits and server-side trouble.
const RETRYABLE_CODES := [0, 408, 429, 500, 502, 503, 504, 529]
const SEARCH_PATH := "/v1/coding_plan/search"
const PROJECT_INSTRUCTIONS := "res://MAXWELL.md"
const EDITOR_STATE_OPEN := "\n\n<editor_state>\n"
const EDITOR_STATE_CLOSE := "\n</editor_state>"

const COMPACT_PROMPT := """You are compacting the history of a working session between a user and Maxwell, an AI agent inside the Godot editor, so the session can continue with less context. Write a summary that lets the agent carry on without the original messages. Include:
- What the user asked for, in their words where it matters, and any preferences or constraints they gave.
- What was done: every file and scene created or changed (with res:// paths), node names and paths, signals connected, project settings changed.
- Facts learned about the project that were needed: structure, important classes, functions and names.
- Problems hit and how they were solved, including errors still open.
- What was in progress and what remains to be done, in order.
Be specific and complete rather than short, but leave out pleasantries and tool-call mechanics. Write it in the language the user was using. Output only the summary."""
const SUMMARY_HEADER := "[The earlier part of this conversation was compacted to save context. Summary of it:]\n\n"

## When set, used instead of the editor settings (for tests).
var config_override := {}
## Tools the user chose to always allow during this chat. The ALLOW_ALL key
## stands for every tool.
var session_allowed := {}
const ALLOW_ALL := "*"

var _client: Node
var _messages: Array = []
var _busy := false
var _steps := 0
var _run_id := 0
var _context_tokens := 0
var _compacting := false
var _manual_compaction := false
var _kept_after_compaction: Array = []
var _resume_after_compaction := false
var _retries := 0
var _http: HTTPRequest
## Screenshots taken by tools in the current step, sent after their results.
var _pending_images: Array = []
## Things that happened outside the chat that the model should hear about
## with the next message (for example, the user reverting its changes).
var _pending_notes: PackedStringArray = []


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.timeout = 30.0
	add_child(_http)
	_http.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
		_async_done.emit({"result": result, "code": code, "body": body}))
	_client = ApiClient.new()
	add_child(_client)
	_client.reasoning_delta.connect(func(text: String) -> void:
		if not _compacting:
			reasoning_delta.emit(text))
	_client.content_delta.connect(func(text: String) -> void:
		if not _compacting:
			content_delta.emit(text))
	_client.reasoning_delta.connect(func(_text: String) -> void:
		if not _compacting:
			activity_changed.emit("Thinking…"))
	_client.content_delta.connect(func(_text: String) -> void:
		if not _compacting:
			activity_changed.emit("Writing…"))
	_client.tool_call_progress.connect(func(tool_name: String, chars: int) -> void:
		activity_changed.emit("Preparing %s… (%d characters)" % [tool_name, chars] if chars > 200 else "Preparing %s…" % tool_name))
	_client.completed.connect(_on_completed)
	_client.failed.connect(_on_client_failed)


func is_busy() -> bool:
	return _busy


func has_api_key() -> bool:
	return not str(_config()["api_key"]).is_empty()


func has_history() -> bool:
	return not _messages.is_empty()


func reset() -> void:
	stop()
	_messages.clear()
	_context_tokens = 0


## Tokens the conversation takes up, as last reported by the API.
func context_tokens() -> int:
	return _context_tokens


func get_history() -> Array:
	return _messages.duplicate(true)


## Restores a saved conversation.
func set_history(messages: Array, context_tokens_used: int = 0) -> void:
	stop()
	_messages = messages.duplicate(true)
	_repair_history()
	_context_tokens = context_tokens_used if context_tokens_used > 0 else _estimate_tokens()


## Summarizes the conversation now, without waiting for the budget to fill.
func compact() -> void:
	if _busy or _messages.size() < 2:
		return
	_busy = true
	_run_id += 1
	_manual_compaction = true
	_start_compaction()


func send(text: String) -> void:
	if _busy:
		return
	var content := text
	if not _pending_notes.is_empty():
		content = "[%s]\n\n%s" % [" ".join(_pending_notes), text]
		_pending_notes = []
	# What the editor looks like right now travels with the message instead
	# of in the system prompt, so the system prompt never changes and the
	# API can keep the whole conversation in its prompt cache.
	_messages.append({"role": "user", "content": content + EDITOR_STATE_OPEN + _editor_state() + EDITOR_STATE_CLOSE})
	Tools.begin_checkpoint()
	_busy = true
	_steps = 0
	_retries = 0
	_run_id += 1
	_request()


## Tells the model about something with the next message the user sends.
func add_note(note: String) -> void:
	_pending_notes.append(note)


## A user message as the user typed it, without the editor state block.
static func visible_text(content: Variant) -> String:
	var text := text_of(content)
	var at := text.find(EDITOR_STATE_OPEN)
	return text if at == -1 else text.substr(0, at)


## Message content as plain text: images in it become a short placeholder.
static func text_of(content: Variant) -> String:
	if typeof(content) != TYPE_ARRAY:
		return str(content) if content != null else ""
	var parts: Array[String] = []
	for part in content:
		if typeof(part) != TYPE_DICTIONARY:
			continue
		if part.get("type") == "text":
			parts.append(str(part.get("text", "")))
		elif part.get("type") == "image_url":
			parts.append("[image]")
	return "\n".join(parts)


## Stops the current turn. Whatever already happened stays in the history.
func stop() -> void:
	if not _busy:
		return
	_run_id += 1
	_client.cancel()
	_http.cancel_request()
	_pending_images = []
	_end_compaction_state()
	_repair_history()
	_busy = false
	_approval_decided.emit(false)
	_async_done.emit(null)
	activity_changed.emit("")
	turn_finished.emit()


func resolve_approval(approved: bool) -> void:
	_approval_decided.emit(approved)


func _config() -> Dictionary:
	return config_override if not config_override.is_empty() else Settings.get_config()


func _request() -> void:
	var config := _config()
	if str(config["api_key"]).is_empty():
		_on_failed("No API key set. Open the Maxwell settings (tools button) and paste your MiniMax API key.")
		return
	var budget := int(config.get("context_window", 0))
	if budget > 0 and _messages.size() > 3 and _context_tokens > budget * Settings.COMPACT_AT:
		_start_compaction()
		return
	var model := str(config["model"])
	var payload := {
		"model": model,
		"messages": [{"role": "system", "content": _system_prompt(config)}] + _messages,
		"tools": Tools.definitions(_is_ask_mode(), bool(config.get("web_search", true))),
		"stream": true,
		"stream_options": {"include_usage": true},
	}
	var effort := Settings.effective_effort(model, str(config["reasoning_effort"]))
	if effort in Settings.EFFORTS:
		payload["reasoning_effort"] = effort
	if int(config["max_output_tokens"]) > 0:
		payload["max_completion_tokens"] = int(config["max_output_tokens"])
	if _retries == 0:
		activity_changed.emit("Waiting for the model…")
	_client.start(str(config["base_url"]), str(config["api_key"]), payload)


func _is_ask_mode() -> bool:
	return str(_config().get("mode", "agent")) == "ask"


func _on_completed(message: Dictionary, usage: Dictionary, finish_reason: String) -> void:
	if _compacting:
		_finish_compaction(str(message.get("content", "")).strip_edges())
		return
	if not usage.is_empty():
		_context_tokens = int(usage.get("prompt_tokens", 0)) + int(usage.get("completion_tokens", 0))
	_retries = 0
	# The complete message goes back as is: the API needs reasoning_content
	# and tool_calls returned untouched to keep its train of thought.
	_messages.append(message)
	if not usage.is_empty():
		usage_updated.emit(usage)
	message_finished.emit(message)

	var calls: Variant = message.get("tool_calls")
	if typeof(calls) != TYPE_ARRAY or calls.is_empty():
		if finish_reason == "length":
			failed.emit("The response was cut off because it hit the output token limit.")
		_busy = false
		activity_changed.emit("")
		turn_finished.emit()
		return

	var run := _run_id
	_pending_images = []
	for call in calls:
		await _run_tool(call, run)
		if run != _run_id:
			return  # Stopped while a tool was waiting.

	# Tool results can only be text, and they have to follow the call with
	# nothing in between, so screenshots go in a message of their own after.
	if not _pending_images.is_empty():
		var parts: Array = [{"type": "text", "text": "[Screenshot%s taken by capture_view, in the order requested.]" % ("s" if _pending_images.size() > 1 else "")}]
		for jpeg in _pending_images:
			parts.append({"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + Marshalls.raw_to_base64(jpeg)}})
		_messages.append({"role": "user", "content": parts})
		_pending_images = []

	_steps += 1
	if _steps >= MAX_STEPS_PER_TURN:
		_on_failed("Stopped after %d steps in a row. Send another message to continue." % MAX_STEPS_PER_TURN)
		return
	_request()


func _run_tool(call: Dictionary, run: int) -> void:
	var call_id := str(call.get("id", ""))
	var fn: Dictionary = call.get("function", {})
	var tool_name := str(fn.get("name", ""))
	var raw_args := str(fn.get("arguments", "")).strip_edges()
	var args := {}
	var result := ""

	var parsed: Variant = JSON.parse_string(raw_args if not raw_args.is_empty() else "{}")
	if typeof(parsed) != TYPE_DICTIONARY:
		result = "Error: the tool arguments were not valid JSON. Call the tool again with a valid JSON object."
	else:
		args = parsed

	tool_started.emit(call_id, tool_name, args)
	activity_changed.emit("Running %s…" % tool_name)

	if result.is_empty() and Tools.is_mutating(tool_name) and _is_ask_mode():
		result = "Error: Maxwell is in Ask mode, which is read-only. Explain what you would change and tell the user to switch to Agent mode if they want you to do it."

	if result.is_empty() and Tools.is_mutating(tool_name) and not _is_pre_approved(tool_name):
		activity_changed.emit("Waiting for your approval")
		approval_requested.emit(call_id, tool_name, args)
		var approved: bool = await _approval_decided
		if run != _run_id:
			return
		if not approved:
			result = "The user rejected this action. Do not retry it; ask them what they would like instead."

	if result.is_empty() and tool_name == "get_game_output":
		# Let the game run for a bit, then stop it: it only writes its log to
		# disk when it closes.
		var wait := clampf(float(args.get("wait_seconds", 3.0)), 0.0, 20.0)
		if wait > 0.0 and EditorInterface.is_playing_scene():
			await get_tree().create_timer(wait).timeout
			if run != _run_id:
				return
		if EditorInterface.is_playing_scene() and not bool(args.get("keep_running", false)):
			EditorInterface.stop_playing_scene()
			await get_tree().create_timer(0.8).timeout
			if run != _run_id:
				return

	if result.is_empty() and tool_name in Tools.ASYNC:
		if tool_name == "capture_view":
			result = await _capture_view(args)
		else:
			result = await _web_search(args)
		if run != _run_id:
			return

	if result.is_empty():
		result = Tools.execute(tool_name, args)

	_messages.append({"role": "tool", "tool_call_id": call_id, "content": result})
	tool_finished.emit(call_id, tool_name, result)


func _is_pre_approved(tool_name: String) -> bool:
	return bool(_config()["auto_approve"]) or session_allowed.has(tool_name) or session_allowed.has(ALLOW_ALL)


func _capture_view(args: Dictionary) -> String:
	var view := str(args.get("view", "scene")).to_lower()
	if DisplayServer.get_name() == "headless":
		return "Error: the editor is running without a window, so nothing can be drawn or captured."
	var image: Image = null
	var note := ""
	if view == "editor":
		# Draw a fresh frame so the capture shows the edits just made. The
		# editor only repaints when something changes, so waiting for its
		# next frame can take a long time; ask for one instead.
		await get_tree().process_frame
		RenderingServer.force_draw(false)
		image = Tools.grab_editor_window()
	else:
		view = "scene"
		var root := EditorInterface.get_edited_scene_root()
		if root == null:
			return "Error: no scene is open in the editor."
		var rendered: Dictionary = await _render_scene(root)
		if rendered.has("error"):
			return "Error: " + str(rendered["error"])
		image = rendered["image"]
		note = str(rendered["note"])
	var shot := Tools.encode_image(image)
	if shot.has("error"):
		return "Error: " + str(shot["error"])
	_pending_images.append(shot["jpeg"])
	var size: Vector2i = shot["size"]
	return "Captured the %s (%dx%d).%s The image follows these tool results." % [view, size.x, size.y, note]


## Draws a copy of the open scene in an off-screen viewport of the game's
## size. The copy's scripts do not run (the editor gives non-tool scripts no
## behavior), so this shows the scene as it is laid out.
func _render_scene(root: Node) -> Dictionary:
	var packed := PackedScene.new()
	if packed.pack(root) != OK:
		return {"error": "the scene could not be copied for rendering."}
	var copy := packed.instantiate()
	if copy == null:
		return {"error": "the scene could not be copied for rendering."}
	var viewport := SubViewport.new()
	viewport.size = Vector2i(
		clampi(int(ProjectSettings.get_setting("display/window/size/viewport_width", 1152)), 64, 2560),
		clampi(int(ProjectSettings.get_setting("display/window/size/viewport_height", 648)), 64, 2560))
	viewport.own_world_3d = true
	viewport.transparent_bg = false
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_hide_editor_drawings(copy)
	viewport.add_child(copy)
	add_child(viewport)

	var note := ""
	var camera_2d := _first_of(copy, "Camera2D") as Camera2D
	if camera_2d:
		# A Camera2D does nothing inside the editor, so frame the view by hand
		# the way it would when the game starts (limits and smoothing aside).
		var zoom := camera_2d.zoom
		var origin := camera_2d.global_position
		if camera_2d.anchor_mode == Camera2D.ANCHOR_MODE_DRAG_CENTER:
			origin -= Vector2(viewport.size) / (2.0 * zoom)
		viewport.canvas_transform = Transform2D(0.0, zoom, 0.0, -origin * zoom)
		note = " Framed on the Camera2D '%s'." % camera_2d.name
	elif _first_of(copy, "Node3D") != null and _first_of(copy, "Camera3D") == null:
		note = " The scene has 3D nodes but no Camera3D, so its 3D content is not visible."

	# Two frames for the copy to settle (layout, fonts), then draw now rather
	# than wait for the editor, which only repaints when something changes.
	for i in 2:
		await get_tree().process_frame
		RenderingServer.force_draw(false)
	var image := viewport.get_texture().get_image()
	viewport.queue_free()
	return {"image": image, "note": note}


## Inside the editor, helper nodes draw themselves so they can be seen and
## edited: collision shapes as tinted overlays, cameras as a frame, paths as
## lines. The game shows none of that, so the render must not either. Making
## only the node's own drawing transparent leaves its children untouched.
const EDITOR_ONLY_DRAWINGS := [
	"CollisionShape2D", "CollisionPolygon2D", "Camera2D", "Path2D", "Marker2D",
	"RayCast2D", "ShapeCast2D", "NavigationRegion2D", "NavigationLink2D",
	"NavigationObstacle2D", "LightOccluder2D", "VisibleOnScreenNotifier2D", "Joint2D",
]


static func _hide_editor_drawings(node: Node) -> void:
	if node is CanvasItem:
		for type in EDITOR_ONLY_DRAWINGS:
			if node.is_class(type):
				node.self_modulate = Color(1, 1, 1, 0)
				break
	for child in node.get_children():
		_hide_editor_drawings(child)


static func _first_of(node: Node, type: String) -> Node:
	if node.is_class(type):
		return node
	for child in node.get_children():
		var found := _first_of(child, type)
		if found:
			return found
	return null


func _web_search(args: Dictionary) -> String:
	var query := str(args.get("query", "")).strip_edges()
	if query.is_empty():
		return "Error: query is empty."
	var config := _config()
	var base_url := str(config["base_url"])
	var path_start := base_url.find("/", base_url.find("://") + 3)
	var origin := base_url if path_start == -1 else base_url.substr(0, path_start)
	var headers := PackedStringArray(["Content-Type: application/json", "Authorization: Bearer " + str(config["api_key"])])
	var err := _http.request(origin + SEARCH_PATH, headers, HTTPClient.METHOD_POST, JSON.stringify({"q": query}))
	if err != OK:
		return "Error: could not start the search (%s)." % error_string(err)
	var response: Variant = await _async_done
	if typeof(response) != TYPE_DICTIONARY:
		return "Cancelled."
	if response["result"] != HTTPRequest.RESULT_SUCCESS:
		return "Error: the search request failed. Check the connection."
	var parsed: Variant = JSON.parse_string(response["body"].get_string_from_utf8())
	if response["code"] != 200 or typeof(parsed) != TYPE_DICTIONARY:
		return "Error: web search is not available with this API key or endpoint (HTTP %d). It is included with MiniMax M Plan keys. Carry on without it." % response["code"]
	return Tools.format_search_results(parsed)


## A failed request is retried a couple of times when the cause looks
## temporary and nothing of the answer has been shown yet.
func _on_client_failed(error: String) -> void:
	if not _compacting and _retries < MAX_RETRIES and not _client.streamed_anything and _client.last_status_code in RETRYABLE_CODES:
		_retries += 1
		var run := _run_id
		activity_changed.emit("The request failed, trying again (%d of %d)…" % [_retries, MAX_RETRIES])
		await get_tree().create_timer(2.0 * _retries).timeout
		if run == _run_id:
			_request()
		return
	_on_failed(error)


func _on_failed(error: String) -> void:
	if _compacting:
		error = "Could not compact the conversation: " + error
		# Put back what was set aside, so nothing is lost.
		_messages.append_array(_kept_after_compaction)
		_end_compaction_state()
		compaction_finished.emit(false)
	_repair_history()
	_busy = false
	activity_changed.emit("")
	failed.emit(error)
	turn_finished.emit()


## Every tool call must be followed by its result or the API rejects the next
## request. After a stop or an error, fill in the ones that never ran.
func _repair_history() -> void:
	var answered := {}
	var pending: Array = []
	for message in _messages:
		if message["role"] == "tool":
			answered[message["tool_call_id"]] = true
		elif message["role"] == "assistant" and typeof(message.get("tool_calls")) == TYPE_ARRAY:
			pending = message["tool_calls"]
	for call in pending:
		if not answered.has(call["id"]):
			_messages.append({"role": "tool", "tool_call_id": call["id"], "content": "Cancelled by the user before it ran."})


# --- Compaction -------------------------------------------------------------

## Replaces the history with a summary written by the model. A user message
## still waiting for its answer is set aside and put back after the summary.
func _start_compaction() -> void:
	var config := _config()
	_kept_after_compaction = []
	_resume_after_compaction = false
	if not _messages.is_empty():
		var last: Dictionary = _messages[-1]
		if last["role"] == "user":
			_kept_after_compaction = [_messages.pop_back()]
		elif last["role"] == "tool":
			_resume_after_compaction = true
	_compacting = true
	activity_changed.emit("Compacting the conversation…")
	compaction_started.emit()
	var model := str(config["model"])
	var payload := {
		"model": model,
		"messages": [
			{"role": "system", "content": COMPACT_PROMPT},
			{"role": "user", "content": "Here is the session so far:\n\n" + _transcript()},
		],
		"stream": true,
		"stream_options": {"include_usage": true},
		"reasoning_effort": Settings.effective_effort(model, "low"),
	}
	_client.start(str(config["base_url"]), str(config["api_key"]), payload)


func _finish_compaction(summary: String) -> void:
	if summary.is_empty():
		_on_failed("the model returned an empty summary.")
		return
	var resume := _resume_after_compaction
	var kept := _kept_after_compaction
	var manual := _manual_compaction
	_end_compaction_state()

	var text := SUMMARY_HEADER + summary
	if resume:
		text += "\n\nYou were in the middle of the task when the history was compacted. Continue from where you left off."
	_messages = [{"role": "user", "content": text}]
	if not resume:
		_messages.append({"role": "assistant", "content": "Understood. I have the context and will continue from here."})
	_messages.append_array(kept)
	_context_tokens = _estimate_tokens()
	compaction_finished.emit(true)

	if manual:
		_busy = false
		activity_changed.emit("")
		turn_finished.emit()
	else:
		_request()


func _end_compaction_state() -> void:
	_compacting = false
	_manual_compaction = false
	_kept_after_compaction = []
	_resume_after_compaction = false


## The history as plain text for the summarizer, with long tool output cut.
func _transcript() -> String:
	var parts: Array[String] = []
	for message in _messages:
		var content := text_of(message.get("content")).strip_edges()
		match message["role"]:
			"user":
				parts.append("USER:\n" + content)
			"assistant":
				if not content.is_empty():
					parts.append("MAXWELL:\n" + content)
				if typeof(message.get("tool_calls")) == TYPE_ARRAY:
					for call in message["tool_calls"]:
						var fn: Dictionary = call.get("function", {})
						parts.append("MAXWELL CALLED TOOL %s: %s" % [fn.get("name", "?"), _clip(str(fn.get("arguments", "")), 1500)])
			"tool":
				parts.append("TOOL RESULT:\n" + _clip(content, 2000))
	var text := "\n\n".join(parts)
	# Far beyond any budget: keep the most recent part.
	if text.length() > 1500000:
		text = "(the oldest part of the session was dropped)\n\n" + text.right(1500000)
	return text


static func _clip(text: String, limit: int) -> String:
	if text.length() <= limit:
		return text
	return text.left(limit) + " … (%d more characters)" % (text.length() - limit)


## Rough size of the history, for when the API has not reported one yet.
func _estimate_tokens() -> int:
	var chars := 0
	for message in _messages:
		var content: Variant = message.get("content")
		chars += text_of(content).length() + str(message.get("reasoning_content", "")).length()
		if typeof(content) == TYPE_ARRAY:
			chars += 3000 * (content.size() - 1)  # Roughly what an image costs.
		if typeof(message.get("tool_calls")) == TYPE_ARRAY:
			chars += JSON.stringify(message["tool_calls"]).length()
	return chars / 3


## Fixed for the whole conversation (see send() for why).
func _system_prompt(config: Dictionary) -> String:
	var version: String = Engine.get_version_info().get("string", "4")
	var lines: Array[String] = [
		"You are Maxwell, an AI agent working inside the Godot editor on the user's project. You act through tools: you can read and write project files, inspect and edit the open scene, look up the engine's class reference, take screenshots of the editor, and run the project.",
		"",
		"Environment:",
		"- Godot %s. Write GDScript for this version (Godot 4 syntax: @export, @onready, signal.connect(callable), await, typed variables). Never use Godot 3 syntax." % version,
		"- Project: %s" % ProjectSettings.get_setting("application/config/name", "(unnamed)"),
		"- Each user message ends with an <editor_state> block added by the editor: the scene and script they have open, their selection. Use it to understand what \"this\" or \"here\" refers to. It is not written by the user.",
		"",
		"How to work:",
		"- Look before you change: read the relevant files or the scene tree first instead of assuming what they contain.",
		"- When you are not certain a class, method, property or signal exists in this Godot version, check it with get_class_info rather than guessing.",
		"- Prefer edit_file for changes to existing files; use write_file for new files or full rewrites.",
		"- Edit scenes with the scene tools (add_node, set_node_property, attach_script) rather than by rewriting .tscn files as text, and call save_scene when you are done with a scene.",
		"- After writing a script you are told whether it parses, with the errors and their lines. Fix them before moving on.",
		"- Build scenes properly: physics bodies need a collision shape (CollisionShape2D/3D with a shape made by set_node_resource), reusable objects are their own scene added with instantiate_scene, and input goes through actions made with add_input_action.",
		"- To test, call run_scene and then get_game_output: it lets the game run a few seconds, stops it and returns what it printed and any errors with their script and line. You cannot see the game window or press keys in it, so ask the user about anything interactive.",
		"- When how something looks matters (layout, UI, positions, sizes, colors), check your work with capture_view instead of assuming.",
		"- Actions that change the project may need the user's approval. If one is rejected, do not retry it; ask what they want instead.",
		"- Do the task that was asked, then stop and summarize briefly what you changed. Reply in the user's language. Use Markdown; put code in fenced blocks.",
	]
	if str(config.get("mode", "agent")) == "ask":
		lines.append_array([
			"",
			"You are in Ask mode: read-only. You can inspect the project to answer questions, explain code and propose changes, but you have no tools that modify anything. If the user wants something changed, describe exactly what you would do and tell them to switch to Agent mode.",
		])
	if FileAccess.file_exists(PROJECT_INSTRUCTIONS):
		var instructions := FileAccess.get_file_as_string(PROJECT_INSTRUCTIONS).strip_edges()
		if not instructions.is_empty():
			lines.append_array([
				"",
				"Instructions the user wrote for this project (%s). Follow them:" % PROJECT_INSTRUCTIONS,
				instructions.left(20000),
			])
	return "\n".join(lines)


## The scene, script and selection the user has in front of them.
func _editor_state() -> String:
	var lines: Array[String] = []
	var root := EditorInterface.get_edited_scene_root()
	if root:
		lines.append("Open scene: %s (root: %s, %s)" % [root.scene_file_path if not root.scene_file_path.is_empty() else "(unsaved)", root.name, root.get_class()])
		var selected := EditorInterface.get_selection().get_selected_nodes()
		if not selected.is_empty():
			var paths: Array[String] = []
			for node in selected.slice(0, 10):
				paths.append("." if node == root else str(root.get_path_to(node)))
			lines.append("Selected nodes: %s" % ", ".join(paths))
	else:
		lines.append("Open scene: none")
	var script_editor := EditorInterface.get_script_editor()
	if script_editor and script_editor.get_current_script():
		lines.append("Script open in the script editor: %s" % script_editor.get_current_script().resource_path)
		var current := script_editor.get_current_editor()
		var code := current.get_base_editor() as CodeEdit if current else null
		if code:
			lines.append("Cursor at line %d" % (code.get_caret_line() + 1))
			var selection := code.get_selected_text()
			if not selection.strip_edges().is_empty():
				lines.append("Selected code (lines %d-%d):\n%s" % [code.get_selection_from_line() + 1, code.get_selection_to_line() + 1, selection.left(4000)])
	return "\n".join(lines)
