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
signal turn_finished
signal failed(error: String)

signal _approval_decided(approved: bool)

const ApiClient := preload("res://addons/maxwell/core/api_client.gd")
const Tools := preload("res://addons/maxwell/core/tools.gd")
const Settings := preload("res://addons/maxwell/core/settings.gd")

const MAX_STEPS_PER_TURN := 40

## When set, used instead of the editor settings (for tests).
var config_override := {}
## Tools the user chose to always allow during this session.
var session_allowed := {}

var _client: Node
var _messages: Array = []
var _busy := false
var _steps := 0
var _run_id := 0


func _ready() -> void:
	_client = ApiClient.new()
	add_child(_client)
	_client.reasoning_delta.connect(func(text: String) -> void: reasoning_delta.emit(text))
	_client.content_delta.connect(func(text: String) -> void: content_delta.emit(text))
	_client.completed.connect(_on_completed)
	_client.failed.connect(_on_failed)


func is_busy() -> bool:
	return _busy


func has_history() -> bool:
	return not _messages.is_empty()


func reset() -> void:
	stop()
	_messages.clear()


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
		_on_failed("No API key set. Open the Maxwell settings (gear button) and paste your MiniMax API key.")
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

	if result.is_empty():
		result = Tools.execute(tool_name, args)

	_messages.append({"role": "tool", "tool_call_id": call_id, "content": result})
	tool_finished.emit(call_id, tool_name, result)


func _is_pre_approved(tool_name: String) -> bool:
	return bool(_config()["auto_approve"]) or session_allowed.has(tool_name)


func _on_failed(error: String) -> void:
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
		"- You cannot see the running game or the Output panel. When something needs testing, say what to try and ask the user what they saw.",
		"- Actions that change the project may need the user's approval. If one is rejected, do not retry it; ask what they want instead.",
		"- Do the task that was asked, then stop and summarize briefly what you changed. Reply in the user's language. Use Markdown; put code in fenced blocks.",
	])
	return "\n".join(lines)
