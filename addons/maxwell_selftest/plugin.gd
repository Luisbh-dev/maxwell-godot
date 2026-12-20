@tool
extends EditorPlugin
## Development-only end-to-end test. Does nothing unless the MAXWELL_SELFTEST
## environment variable holds the base URL of tests/mock_server.js, e.g.
## http://127.0.0.1:8765/v1. Prints SELFTEST PASS or SELFTEST FAIL and quits.

const Agent := preload("res://addons/maxwell/core/agent.gd")
const Markdown := preload("res://addons/maxwell/ui/markdown.gd")

const TEST_DIR := "res://_selftest"

var _agent: Node
var _failures: Array[String] = []
var _results := {}
var _approvals: Array[String] = []
var _content := ""
var _reasoning := ""
var _errors: Array[String] = []
var _usage := {}


func _enter_tree() -> void:
	if not OS.get_environment("MAXWELL_LIVE").is_empty():
		_live.call_deferred(OS.get_environment("MAXWELL_LIVE"))
		return
	var base_url := OS.get_environment("MAXWELL_SELFTEST")
	if base_url.is_empty():
		return
	if not OS.get_environment("MAXWELL_SHOT").is_empty():
		_shoot.call_deferred(base_url, OS.get_environment("MAXWELL_SHOT"))
		return
	_run.call_deferred(base_url)


## Runs one real task against the live MiniMax API with the given model. Needs
## MINIMAX_API_KEY in the environment. Uses a little of your quota.
func _live(model: String) -> void:
	for i in 30:
		await get_tree().process_frame
	_wipe()
	_agent = Agent.new()
	add_child(_agent)
	_agent.config_override = {
		"api_key": OS.get_environment("MINIMAX_API_KEY"), "base_url": "https://api.minimax.io/v1",
		"model": model, "reasoning_effort": "low", "auto_approve": true, "max_output_tokens": 0,
	}
	_agent.content_delta.connect(func(text: String) -> void: _content += text)
	_agent.reasoning_delta.connect(func(text: String) -> void: _reasoning += text)
	_agent.tool_finished.connect(func(_id: String, tool_name: String, result: String) -> void:
		print("  tool %s -> %s" % [tool_name, result.left(110).replace("\n", " | ")]))
	_agent.failed.connect(func(error: String) -> void: _errors.append(error))
	_agent.usage_updated.connect(func(usage: Dictionary) -> void: _usage = usage)
	var started := Time.get_ticks_msec()
	_agent.send("Create a new scene at res://_selftest/live.tscn with a Node2D root named Main. Add a Sprite2D child called Hero at position (64, 32). Write a script res://_selftest/hero.gd that extends Sprite2D and rotates the sprite over time with an exported speed, attach it to Hero, and save the scene.")
	await _agent.turn_finished

	_check(_errors.is_empty(), "errors: %s" % str(_errors))
	var root := EditorInterface.get_edited_scene_root()
	_check(root != null and root.scene_file_path == TEST_DIR + "/live.tscn" and root.name == "Main", "scene root is wrong")
	var hero: Sprite2D = root.get_node_or_null("Hero") as Sprite2D if root else null
	_check(hero != null, "Hero node missing")
	if hero:
		_check(hero.position == Vector2(64, 32), "Hero.position = %s" % hero.position)
		_check(hero.get_script() != null and hero.get_script().resource_path == TEST_DIR + "/hero.gd", "Hero script missing")
	var source := FileAccess.get_file_as_string(TEST_DIR + "/hero.gd")
	_check("extends Sprite2D" in source and "@export" in source, "hero.gd:\n%s" % source)
	_check("[node name=\"Hero\" type=\"Sprite2D\"" in FileAccess.get_file_as_string(TEST_DIR + "/live.tscn"), "scene was not saved with Hero")

	print("  reasoning chars: %d, usage: %s, seconds: %.1f" % [_reasoning.length(), str(_usage), (Time.get_ticks_msec() - started) / 1000.0])
	print("  reply: %s" % _content.strip_edges().left(300).replace("\n", " | "))
	print("  hero.gd: %s" % source.strip_edges().replace("\n", " | "))
	_wipe()
	print("LIVE %s %s" % [model, "PASS" if _failures.is_empty() else "FAIL: " + str(_failures)])
	get_tree().quit(0 if _failures.is_empty() else 1)


## Drives the real dock through a scripted turn and saves two screenshots of
## it: one while an approval is pending and one when the turn is over.
func _shoot(base_url: String, out_dir: String) -> void:
	for i in 120:
		await get_tree().process_frame
	_wipe()
	await _mock_reset(base_url)
	var dock := EditorInterface.get_base_control().find_child("Maxwell", true, false) as Control
	if dock == null:
		print("SHOT FAIL: dock not found")
		get_tree().quit(1)
		return
	# Godot 4.6+ wraps dock controls in an EditorDock; older versions put
	# them straight into a TabContainer.
	var holder := dock.get_parent()
	if holder.has_method("make_visible"):
		holder.call("make_visible")
	elif holder is TabContainer:
		holder.current_tab = holder.get_tab_idx_from_control(dock)
	for i in 10:
		await get_tree().process_frame
	var agent: Node = dock.get("_agent")
	agent.config_override = {
		"api_key": "test-key", "base_url": base_url, "model": "MiniMax-M4",
		"reasoning_effort": "medium", "auto_approve": false, "max_output_tokens": 0,
	}
	var asked := [0]
	agent.approval_requested.connect(func(_id: String, _tool: String, _args: Dictionary) -> void:
		asked[0] += 1
		if asked[0] != 2:
			agent.resolve_approval.call_deferred(true)
			return
		for i in 20:
			await get_tree().process_frame
		await _save_shot(dock, out_dir.path_join("approval.png"))
		agent.config_override["auto_approve"] = true
		agent.resolve_approval(true))
	dock.get("_input").text = "Add a player sprite that moves to the right."
	dock.call("_submit")
	await agent.turn_finished
	for i in 20:
		await get_tree().process_frame
	await _save_shot(dock, out_dir.path_join("finished.png"))
	_wipe()
	print("SHOT DONE parent=%s size=%s" % [dock.get_parent().get_class(), dock.size])
	get_tree().quit(0)


func _save_shot(dock: Control, path: String) -> void:
	await RenderingServer.frame_post_draw
	var image := dock.get_viewport().get_texture().get_image()
	var rect := Rect2i(dock.get_global_rect()).grow(6).intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	image.get_region(rect).save_png(path)


func _run(base_url: String) -> void:
	for i in 30:
		await get_tree().process_frame
	_wipe()

	_agent = Agent.new()
	add_child(_agent)
	_agent.config_override = {
		"api_key": "test-key", "base_url": base_url, "model": "MiniMax-M4",
		"reasoning_effort": "none", "auto_approve": false, "max_output_tokens": 0,
	}
	_agent.content_delta.connect(func(text: String) -> void: _content += text)
	_agent.reasoning_delta.connect(func(text: String) -> void: _reasoning += text)
	_agent.tool_finished.connect(func(id: String, _n: String, result: String) -> void: _results[id] = result)
	_agent.failed.connect(func(error: String) -> void: _errors.append(error))
	_agent.usage_updated.connect(func(usage: Dictionary) -> void: _usage = usage)
	_agent.approval_requested.connect(func(_id: String, tool_name: String, _args: Dictionary) -> void:
		_approvals.append(tool_name)
		_agent.resolve_approval.call_deferred(true))

	# --- A full agent turn -------------------------------------------------
	_agent.send("Make me a player.")
	await _agent.turn_finished

	_check(_errors.is_empty(), "turn reported errors: %s" % str(_errors))
	_check(_results.size() == 14, "expected 14 tool results, got %d" % _results.size())
	_check("Maxwell Dev" in _result("call_a1"), "get_project_info: %s" % _result("call_a1"))
	_check(_result("call_a2").begins_with("Created and opened"), "create_scene: %s" % _result("call_a2"))
	_check("parses without errors" in _result("call_a3"), "write_file: %s" % _result("call_a3"))
	_check(_result("call_b1").begins_with("Added Player"), "add_node: %s" % _result("call_b1"))
	_check(_result("call_b2").begins_with("Set Player.position"), "set_node_property: %s" % _result("call_b2"))
	_check(_result("call_b3").begins_with("Attached"), "attach_script: %s" % _result("call_b3"))
	_check(_result("call_b4").begins_with("Edited"), "edit_file: %s" % _result("call_b4"))
	_check("Player (Sprite2D)  script=res://_selftest/player.gd" in _result("call_b5"), "get_scene_tree: %s" % _result("call_b5"))
	_check("frame_coords" in _result("call_b6"), "get_class_info: %s" % _result("call_b6"))
	_check("320.0" in _result("call_b7"), "read_file: %s" % _result("call_b7"))
	_check("player.gd:3:" in _result("call_b8"), "search_files: %s" % _result("call_b8"))
	_check("not method calls" in _result("call_b9"), "method call in a value was not refused: %s" % _result("call_b9"))
	_check("protected" in _result("call_b10"), "write into the addon was not refused: %s" % _result("call_b10"))
	_check(_result("call_b11").begins_with("Saved"), "save_scene: %s" % _result("call_b11"))

	var expected_approvals := ["create_scene", "write_file", "add_node", "set_node_property", "attach_script", "edit_file", "set_node_property", "write_file", "save_scene"]
	_check(_approvals == expected_approvals, "approvals asked: %s" % str(_approvals))
	_check(_reasoning == "The user wants a player. I will create the scene and the script.Now the node.", "reasoning: %s" % _reasoning)
	_check(_content.ends_with("¡a jugar! ñ€😀\n\n```gdscript\nvar a := [1, 2]\n```\n"), "content was mangled: %s" % _content)
	_check(int(_usage.get("prompt_tokens", 0)) == 1234, "usage: %s" % str(_usage))

	var root := EditorInterface.get_edited_scene_root()
	_check(root != null and root.scene_file_path == TEST_DIR + "/level.tscn", "the new scene is not the open one")
	if root:
		var player := root.get_node_or_null("Player") as Sprite2D
		_check(player != null, "Player node missing")
		if player:
			_check(player.position == Vector2(100, 50), "Player.position = %s" % player.position)
			_check(player.get_script() != null, "Player has no script")
	var saved := FileAccess.get_file_as_string(TEST_DIR + "/level.tscn")
	_check("[node name=\"Player\" type=\"Sprite2D\"" in saved, "saved scene has no Player:\n%s" % saved)

	var bbcode := Markdown.to_bbcode(_content)
	_check("[b]Player[/b]" in bbcode and "[code]speed[/code]" in bbcode and "var a := [lb]1, 2]" in bbcode, "markdown: %s" % bbcode)

	# --- Rejecting an approval, then stopping mid-approval ------------------
	await _mock_reset(base_url)
	_agent.reset()
	_results.clear()
	_errors.clear()
	var reject_agent := _agent
	for connection in reject_agent.approval_requested.get_connections():
		reject_agent.approval_requested.disconnect(connection["callable"])
	var asked := [0]
	reject_agent.approval_requested.connect(func(_id: String, _tool: String, _args: Dictionary) -> void:
		asked[0] += 1
		if asked[0] == 1:
			reject_agent.resolve_approval.call_deferred(false)
		else:
			reject_agent.stop.call_deferred())
	_wipe()
	reject_agent.send("Again, but I will say no.")
	await reject_agent.turn_finished
	_check("rejected" in _result("call_a2"), "rejection was not reported to the model: %s" % _result("call_a2"))
	_check(not FileAccess.file_exists(TEST_DIR + "/level.tscn"), "a rejected create_scene still ran")
	_check(not FileAccess.file_exists(TEST_DIR + "/player.gd"), "a stopped write_file still ran")
	_check(not reject_agent.is_busy(), "agent still busy after stop")

	# The history must still be valid after the stop: the mock validates it.
	for connection in reject_agent.approval_requested.get_connections():
		reject_agent.approval_requested.disconnect(connection["callable"])
	reject_agent.config_override["auto_approve"] = true
	reject_agent.send("Carry on.")
	await reject_agent.turn_finished
	_check(_errors.is_empty(), "turn after a stop failed: %s" % str(_errors))

	# --- A bad key ----------------------------------------------------------
	reject_agent.reset()
	_errors.clear()
	reject_agent.config_override["api_key"] = "wrong"
	reject_agent.send("Hello")
	await reject_agent.turn_finished
	_check(_errors.size() == 1 and "HTTP 401: invalid api key" in _errors[0], "bad key error: %s" % str(_errors))

	# --- Nobody listening ---------------------------------------------------
	_errors.clear()
	reject_agent.reset()
	reject_agent.config_override["base_url"] = "http://127.0.0.1:1/v1"
	reject_agent.send("Hello")
	await reject_agent.turn_finished
	_check(_errors.size() == 1, "connection failure error: %s" % str(_errors))

	_wipe()
	if _failures.is_empty():
		print("SELFTEST PASS")
	else:
		print("SELFTEST FAIL (%d)" % _failures.size())
		for failure in _failures:
			print("  - " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _result(call_id: String) -> String:
	return str(_results.get(call_id, "(no result)"))


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _mock_reset(base_url: String) -> void:
	var request := HTTPRequest.new()
	add_child(request)
	request.request(base_url.trim_suffix("/v1") + "/reset")
	await request.request_completed
	request.queue_free()


func _wipe() -> void:
	var dir := DirAccess.open(TEST_DIR)
	if dir == null:
		return
	for file in dir.get_files():
		dir.remove(file)
	DirAccess.remove_absolute(TEST_DIR)
