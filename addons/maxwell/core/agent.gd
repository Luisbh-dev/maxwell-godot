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

signal _approval_decided(approved: bool)

const ApiClient := preload("res://addons/maxwell/core/api_client.gd")
const Tools := preload("res://addons/maxwell/core/tools.gd")
const Settings := preload("res://addons/maxwell/core/settings.gd")

const MAX_STEPS_PER_TURN := 40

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
## Tools the user chose to always allow during this session.
var session_allowed := {}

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


func _ready() -> void:
	_client = ApiClient.new()
	add_child(_client)
	_client.reasoning_delta.connect(func(text: String) -> void:
		if not _compacting:
			reasoning_delta.emit(text))
	_client.content_delta.connect(func(text: String) -> void:
		if not _compacting:
			content_delta.emit(text))
	_client.completed.connect(_on_completed)
	_client.failed.connect(_on_failed)


func is_busy() -> bool:
	return _busy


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
	_messages.append({"role": "user", "content": text})
	_busy = true
	_steps = 0
	_run_id += 1
	_request()


## Stops the current turn. Whatever already happened stays in the history.
func stop() -> void:
	if not _busy:
		return
	_run_id += 1
	_client.cancel()
	_end_compaction_state()
	_repair_history()
	_busy = false
	_approval_decided.emit(false)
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
		"messages": [{"role": "system", "content": _system_prompt()}] + _messages,
		"tools": Tools.definitions(),
		"stream": true,
		"stream_options": {"include_usage": true},
	}
	var effort := Settings.effective_effort(model, str(config["reasoning_effort"]))
	if effort in Settings.EFFORTS:
		payload["reasoning_effort"] = effort
	if int(config["max_output_tokens"]) > 0:
		payload["max_completion_tokens"] = int(config["max_output_tokens"])
	_client.start(str(config["base_url"]), str(config["api_key"]), payload)


func _on_completed(message: Dictionary, usage: Dictionary, finish_reason: String) -> void:
	if _compacting:
		_finish_compaction(str(message.get("content", "")).strip_edges())
		return
	if not usage.is_empty():
		_context_tokens = int(usage.get("prompt_tokens", 0)) + int(usage.get("completion_tokens", 0))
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
		turn_finished.emit()
		return

	var run := _run_id
	for call in calls:
		await _run_tool(call, run)
		if run != _run_id:
			return  # Stopped while a tool was waiting.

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

	if result.is_empty() and Tools.is_mutating(tool_name) and not _is_pre_approved(tool_name):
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

	if result.is_empty():
		result = Tools.execute(tool_name, args)

	_messages.append({"role": "tool", "tool_call_id": call_id, "content": result})
	tool_finished.emit(call_id, tool_name, result)


func _is_pre_approved(tool_name: String) -> bool:
	return bool(_config()["auto_approve"]) or session_allowed.has(tool_name)


func _on_failed(error: String) -> void:
	if _compacting:
		error = "Could not compact the conversation: " + error
		# Put back what was set aside, so nothing is lost.
		_messages.append_array(_kept_after_compaction)
		_end_compaction_state()
		compaction_finished.emit(false)
	_repair_history()
	_busy = false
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
		var content := str(message.get("content", "")).strip_edges()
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
		chars += str(message.get("content", "")).length() + str(message.get("reasoning_content", "")).length()
		if typeof(message.get("tool_calls")) == TYPE_ARRAY:
			chars += JSON.stringify(message["tool_calls"]).length()
	return chars / 3


func _system_prompt() -> String:
	var version: String = Engine.get_version_info().get("string", "4")
	var lines: Array[String] = [
		"You are Maxwell, an AI agent working inside the Godot editor on the user's project. You act through tools: you can read and write project files, inspect and edit the open scene, look up the engine's class reference, and run the project.",
		"",
		"Environment:",
		"- Godot %s. Write GDScript for this version (Godot 4 syntax: @export, @onready, signal.connect(callable), await, typed variables). Never use Godot 3 syntax." % version,
		"- Project: %s" % ProjectSettings.get_setting("application/config/name", "(unnamed)"),
	]
	var root := EditorInterface.get_edited_scene_root()
	if root:
		lines.append("- Scene open in the editor: %s (root: %s, %s)" % [root.scene_file_path if not root.scene_file_path.is_empty() else "(unsaved)", root.name, root.get_class()])
	else:
		lines.append("- No scene is open in the editor.")
	var script_editor := EditorInterface.get_script_editor()
	if script_editor and script_editor.get_current_script():
		lines.append("- Script open in the script editor: %s" % script_editor.get_current_script().resource_path)
	var selected := EditorInterface.get_selection().get_selected_nodes()
	if root and not selected.is_empty():
		var paths: Array[String] = []
		for node in selected.slice(0, 10):
			paths.append("." if node == root else str(root.get_path_to(node)))
		lines.append("- Selected nodes: %s" % ", ".join(paths))
	lines.append_array([
		"",
		"How to work:",
		"- Look before you change: read the relevant files or the scene tree first instead of assuming what they contain.",
		"- When you are not certain a class, method, property or signal exists in this Godot version, check it with get_class_info rather than guessing.",
		"- Prefer edit_file for changes to existing files; use write_file for new files or full rewrites.",
		"- Edit scenes with the scene tools (add_node, set_node_property, attach_script) rather than by rewriting .tscn files as text, and call save_scene when you are done with a scene.",
		"- After writing a script you are told whether it parses. If it does not, fix it before moving on.",
		"- Build scenes properly: physics bodies need a collision shape (CollisionShape2D/3D with a shape made by set_node_resource), reusable objects are their own scene added with instantiate_scene, and input goes through actions made with add_input_action.",
		"- To test, call run_scene and then get_game_output: it lets the game run a few seconds, stops it and returns what it printed and any errors with their script and line. You cannot see the game window or press keys in it, so ask the user about anything visual or interactive.",
		"- Actions that change the project may need the user's approval. If one is rejected, do not retry it; ask what they want instead.",
		"- Do the task that was asked, then stop and summarize briefly what you changed. Reply in the user's language. Use Markdown; put code in fenced blocks.",
	])
	return "\n".join(lines)
