@tool
extends EditorPlugin
## Development-only end-to-end test. Does nothing unless the MAXWELL_SELFTEST
## environment variable holds the base URL of tests/mock_server.js, e.g.
## http://127.0.0.1:8765/v1. Prints SELFTEST PASS or SELFTEST FAIL and quits.

const Agent := preload("res://addons/maxwell/core/agent.gd")
const Markdown := preload("res://addons/maxwell/ui/markdown.gd")
const Tools := preload("res://addons/maxwell/core/tools.gd")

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
	if not OS.get_environment("MAXWELL_RESHOT").is_empty():
		_reshot.call_deferred(OS.get_environment("MAXWELL_RESHOT"))
		return
	if not OS.get_environment("MAXWELL_STORE").is_empty():
		_store_shots.call_deferred(OS.get_environment("MAXWELL_STORE"))
		return
	if not OS.get_environment("MAXWELL_DIALOG").is_empty():
		_measure_dialog.call_deferred()
		return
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


## Takes the store screenshots from a real session against the live API:
## the whole editor window while an approval is pending, after the task, and
## after the agent has looked at the scene. Needs MINIMAX_API_KEY.
func _store_shots(out_dir: String) -> void:
	# A 16:9 window, whatever size the editor remembers from last time.
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1760, 990))
	DisplayServer.window_set_position(DisplayServer.screen_get_usable_rect().position + Vector2i(40, 20))
	for i in 150:
		await get_tree().process_frame
	var dock := EditorInterface.get_base_control().find_child("Maxwell", true, false) as Control
	var holder := dock.get_parent()
	if holder.has_method("make_visible"):
		holder.call("make_visible")
	dock.call("_on_new_chat")
	var agent: Node = dock.get("_agent")
	var asked := [0]
	agent.approval_requested.connect(func(_id: String, _tool: String, _args: Dictionary) -> void:
		asked[0] += 1
		if asked[0] > 1:
			return
		for i in 20:
			await get_tree().process_frame
		await _save_window(out_dir.path_join("01_approval.png"))
		for button in dock.find_children("*", "Button", true, false):
			if button.text == "Allow all actions" and button.is_visible_in_tree():
				button.pressed.emit()
				break)
	# Nothing is printed while it runs: the Output panel is in the pictures.
	var problems: Array[String] = []
	var tools_used := [0]
	agent.failed.connect(func(error: String) -> void: problems.append(error))
	agent.tool_finished.connect(func(_id: String, _tool: String, _result: String) -> void: tools_used[0] += 1)

	dock.get("_input").text = "Make a small 2D platformer level: a player I can move with A/D and jump with Space, a floor and three platforms at different heights. Use simple colored rectangles for now. Then run it and check that it starts without errors."
	dock.call("_submit")
	await agent.turn_finished
	EditorInterface.stop_playing_scene()
	EditorInterface.set_main_screen_editor("2D")
	for i in 40:
		await get_tree().process_frame
	await _save_window(out_dir.path_join("02_built.png"))

	dock.get("_input").text = "Look at the scene and tell me if anything overlaps or looks off."
	dock.call("_submit")
	await agent.turn_finished
	for i in 40:
		await get_tree().process_frame
	await _save_window(out_dir.path_join("03_looked.png"))
	print("STORE DONE approvals=%d tools=%d problems=%s window=%s" % [asked[0], tools_used[0], str(problems), DisplayServer.window_get_size()])
	get_tree().quit(0)


## Retakes the picture of a finished session without running it again: the
## chat comes back from the history and the scene from the editor's layout.
func _reshot(out_dir: String) -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1760, 990))
	DisplayServer.window_set_position(DisplayServer.screen_get_usable_rect().position + Vector2i(40, 20))
	for i in 150:
		await get_tree().process_frame
	var dock := EditorInterface.get_base_control().find_child("Maxwell", true, false) as Control
	var holder := dock.get_parent()
	if holder.has_method("make_visible"):
		holder.call("make_visible")
	EditorInterface.open_scene_from_path("res://scenes/main.tscn")
	EditorInterface.set_main_screen_editor("2D")
	for i in 60:
		await get_tree().process_frame
	await _save_window(out_dir.path_join("02_result.png"))
	var rendered: Dictionary = await dock.get("_agent").call("_render_scene", EditorInterface.get_edited_scene_root())
	if rendered.has("image"):
		rendered["image"].save_png(out_dir.path_join("scene_render.png"))
	print("RESHOT DONE history=%d" % dock.get("_agent").get_history().size())
	get_tree().quit(0)


func _save_window(path: String) -> void:
	await get_tree().process_frame
	RenderingServer.force_draw(false)
	EditorInterface.get_base_control().get_viewport().get_texture().get_image().save_png(path)


## Opens the settings dialog and reports its size next to the screen's.
func _measure_dialog() -> void:
	for i in 90:
		await get_tree().process_frame
	var dock := EditorInterface.get_base_control().find_child("Maxwell", true, false) as Control
	dock.call("_open_settings")
	for i in 30:
		await get_tree().process_frame
	var dialog: AcceptDialog = dock.get("_settings_dialog")
	var screen := DisplayServer.screen_get_usable_rect(dialog.current_screen)
	var fits := screen.encloses(Rect2i(dialog.position, dialog.size))
	print("DIALOG size=%s position=%s screen=%s scale=%s fits=%s ok_visible=%s" % [dialog.size, dialog.position, screen, EditorInterface.get_editor_scale(), fits, dialog.get_ok_button().is_visible_in_tree()])
	dialog.hide()
	get_tree().quit(0 if fits and dialog.size.y < screen.size.y * 0.7 else 1)


## Runs one real task against the live MiniMax API with the given model. Needs
## MINIMAX_API_KEY in the environment. Uses a little of your quota.
func _live(model: String) -> void:
	for i in 30:
		await get_tree().process_frame
	_wipe()
	var project_file := FileAccess.get_file_as_string("res://project.godot")
	_agent = Agent.new()
	add_child(_agent)
	_agent.config_override = {
		"api_key": OS.get_environment("MINIMAX_API_KEY"), "base_url": "https://api.minimax.io/v1",
		"model": model, "reasoning_effort": "low", "auto_approve": true, "max_output_tokens": 0,
		"context_window": OS.get_environment("MAXWELL_LIVE_CONTEXT").to_int(),
	}
	var compactions := [0]
	_agent.compaction_finished.connect(func(ok: bool) -> void:
		compactions[0] += 1
		print("  compaction ok=%s -> %s" % [ok, str(_agent.get_history()[0]["content"]).left(260).replace("\n", " | ")]))
	_agent.content_delta.connect(func(text: String) -> void: _content += text)
	_agent.reasoning_delta.connect(func(text: String) -> void: _reasoning += text)
	_agent.tool_finished.connect(func(_id: String, tool_name: String, result: String) -> void:
		print("  tool %s -> %s" % [tool_name, result.left(150).replace("\n", " | ")]))
	_agent.failed.connect(func(error: String) -> void: _errors.append(error))
	_agent.usage_updated.connect(func(usage: Dictionary) -> void: _usage = usage)
	var started := Time.get_ticks_msec()
	var last_activity := [""]
	_agent.activity_changed.connect(func(text: String) -> void:
		var kind := text.get_slice("…", 0).get_slice(" (", 0)
		if kind != last_activity[0]:
			last_activity[0] = kind
			print("  [%5.1fs] %s" % [(Time.get_ticks_msec() - started) / 1000.0, text]))
	if OS.get_environment("MAXWELL_LIVE_TASK") == "vision":
		_agent.send("Create a scene res://_selftest/look.tscn with a Control root named Screen. Add a ColorRect called Box, 300x150 at position (80, 60), pure red, and a Label called Title at (80, 240) with the text HELLO MAXWELL. Save it. Then take a picture of the scene and tell me exactly what you see in it (colors and any text). Finally search the web for the Godot 4 Label class documentation and give me the first link.")
		await _agent.turn_finished
		_check(_errors.is_empty(), "errors: %s" % str(_errors))
		var images := 0
		for message in _agent.get_history():
			if typeof(message.get("content")) == TYPE_ARRAY:
				images += 1
		_check(images == 1, "expected one screenshot message, got %d" % images)
		_check("red" in _content.to_lower() and "HELLO MAXWELL" in _content and "http" in _content, "the reply does not describe the picture or give a link")
		for message in _agent.get_history():
			if typeof(message.get("content")) == TYPE_ARRAY:
				var url: String = message["content"][1]["image_url"]["url"]
				var out := FileAccess.open(OS.get_environment("MAXWELL_SHOT_DIR").path_join("capture_scene.jpg"), FileAccess.WRITE)
				out.store_buffer(Marshalls.base64_to_raw(url.get_slice(",", 1)))
				out.close()
		print("  usage: %s, seconds: %.1f" % [str(_usage), (Time.get_ticks_msec() - started) / 1000.0])
		print("  reply: %s" % _content.strip_edges().right(700).replace("\n", " | "))
		_wipe()
		print("LIVE %s vision %s" % [model, "PASS" if _failures.is_empty() else "FAIL: " + str(_failures)])
		get_tree().quit(0 if _failures.is_empty() else 1)
		return
	_agent.send("Build a tiny test in res://_selftest: a scene live.tscn with a Node2D root named Main containing a CharacterBody2D called Hero with a 32x32 rectangle collision shape. Create input actions move_left (A) and move_right (D). Write hero.gd so Hero moves horizontally with those actions and prints HERO_READY when it starts, and attach it. Save the scene, run it, check the game output to confirm HERO_READY was printed and there are no errors, then stop the game.")
	await _agent.turn_finished

	_check(_errors.is_empty(), "errors: %s" % str(_errors))
	var saved := FileAccess.get_file_as_string(TEST_DIR + "/live.tscn")
	_check("type=\"CharacterBody2D\"" in saved and "RectangleShape2D" in saved and "size = Vector2(32, 32)" in saved, "scene:\n%s" % saved)
	_check("hero.gd" in saved, "script not attached in the saved scene")
	_check(ProjectSettings.has_setting("input/move_left") and ProjectSettings.has_setting("input/move_right"), "input actions missing")
	var source := FileAccess.get_file_as_string(TEST_DIR + "/hero.gd")
	_check("HERO_READY" in source and "move_left" in source, "hero.gd:\n%s" % source)
	_check(not EditorInterface.is_playing_scene(), "the game was left running")
	if OS.get_environment("MAXWELL_LIVE_CONTEXT").to_int() > 0:
		_check(compactions[0] > 0, "the small context budget never triggered a compaction")

	print("  usage: %s, seconds: %.1f, compactions: %d" % [str(_usage), (Time.get_ticks_msec() - started) / 1000.0, compactions[0]])
	print("  reply: %s" % _content.strip_edges().right(400).replace("\n", " | "))
	EditorInterface.stop_playing_scene()
	_wipe()
	for action in ["move_left", "move_right"]:
		ProjectSettings.clear("input/" + action)
	var restore := FileAccess.open("res://project.godot", FileAccess.WRITE)
	restore.store_string(project_file)
	restore.close()
	print("LIVE %s %s" % [model, "PASS" if _failures.is_empty() else "FAIL: " + str(_failures)])
	get_tree().quit(0 if _failures.is_empty() else 1)


## Drives the real dock through a scripted turn and saves two screenshots of
## it: one while an approval is pending and one when the turn is over.
func _shoot(base_url: String, out_dir: String) -> void:
	for i in 120:
		await get_tree().process_frame
	_wipe()
	var project_file := FileAccess.get_file_as_string("res://project.godot")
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
	dock.call("_on_new_chat")
	var agent: Node = dock.get("_agent")
	# Without a key, sending must ask for one in the chat and keep the text.
	if not agent.has_api_key():
		dock.get("_input").text = "Hello"
		dock.call("_submit")
		for i in 20:
			await get_tree().process_frame
		var prompt_shown: bool = dock.get("_key_prompt") != null and dock.get("_input").text == "Hello" and not agent.is_busy()
		await _save_shot(dock, out_dir.path_join("keyprompt.png"))
		print("SHOT key prompt shown=%s" % prompt_shown)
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
		# Unfold the first reasoning block, to check its arrow and text.
		for child in dock.get("_log").get_children():
			if child is Button and "Thought" in child.text:
				child.pressed.emit()
				break
		print("SHOT saved mid-turn=%s" % FileAccess.file_exists(dock.call("_chat_file", dock.get("_chat_id"))))
		for i in 5:
			await get_tree().process_frame
		await _save_shot(dock, out_dir.path_join("approval.png"))
		# Press "Allow all actions": nothing after this may ask again.
		var pressed := false
		for button in dock.find_children("*", "Button", true, false):
			if button.text == "Allow all actions" and button.is_visible_in_tree():
				button.pressed.emit()
				pressed = true
				break
		print("SHOT allow-all pressed=%s" % pressed))
	dock.get("_input").text = "Add a player sprite that moves to the right."
	dock.call("_submit")
	await agent.turn_finished
	for i in 20:
		await get_tree().process_frame
	await _save_shot(dock, out_dir.path_join("finished.png"))
	# The chat must come back from disk the way it was.
	var rows_before: int = dock.get("_log").get_child_count()
	var first_chat: String = dock.get("_chat_id")
	dock.call("_on_new_chat")
	var listed: Array = dock.call("_list_chats")
	for i in 5:
		await get_tree().process_frame
	var restored: bool = dock.get("_chat_id") != first_chat and listed.size() >= 1 and listed[0]["id"] == first_chat and dock.call("_load_chat", first_chat)
	print("SHOT chats listed=%d title=%s" % [listed.size(), listed[0]["title"] if not listed.is_empty() else "-"])
	for i in 20:
		await get_tree().process_frame
	await _save_shot(dock, out_dir.path_join("restored.png"))
	print("SHOT approvals asked=%d (expected 2)" % asked[0])
	print("SHOT restore=%s rows before=%d after=%d history=%d stats=%s" % [restored, rows_before, dock.get("_log").get_child_count(), agent.get_history().size(), await _mock_get(base_url, "/stats")])
	# Leave no test chat behind in the history.
	dock.call("_on_history_item", 100000)
	print("SHOT chats after delete=%d" % (dock.call("_list_chats") as Array).size())
	ProjectSettings.clear("input/selftest_jump")
	var restore := FileAccess.open("res://project.godot", FileAccess.WRITE)
	restore.store_string(project_file)
	restore.close()
	_wipe()
	print("SHOT DONE parent=%s size=%s" % [dock.get_parent().get_class(), dock.size])
	get_tree().quit(0)


func _save_shot(dock: Control, path: String) -> void:
	# An idle editor does not repaint on its own, so ask for a frame.
	await get_tree().process_frame
	RenderingServer.force_draw(false)
	var image := dock.get_viewport().get_texture().get_image()
	var rect := Rect2i(dock.get_global_rect()).grow(6).intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	image.get_region(rect).save_png(path)


func _run(base_url: String) -> void:
	for i in 30:
		await get_tree().process_frame
	_wipe()
	# The test adds an input action; put the project file back afterwards.
	var project_file := FileAccess.get_file_as_string("res://project.godot")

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
	_check(_results.size() == 29, "expected 29 tool results, got %d" % _results.size())
	_check("Mock result for Godot 4 CharacterBody2D" in _result("call_c14") and "https://example.com/doc" in _result("call_c14"), "web_search: %s" % _result("call_c14"))
	_check("without a window" in _result("call_c15"), "capture_view when headless: %s" % _result("call_c15"))
	_check("\"editorState\":true" in await _mock_get(base_url, "/stats"), "the editor state block was not sent")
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

	_check("bad.gd line 4: Cannot assign a value of type" in _result("call_c1") and "bad.gd line 5: Identifier \"undefined_thing\"" in _result("call_c1"), "parse error details: %s" % _result("call_c1"))
	_check(_result("call_c4").begins_with("Set Zone/Shape.shape to a new RectangleShape2D"), "set_node_resource: %s" % _result("call_c4"))
	_check(_result("call_c5").begins_with("Connected Zone.body_entered to Player._on_zone_body_entered()") and "does not define" in _result("call_c5"), "connect_signal: %s" % _result("call_c5"))
	_check("Its path is now Trigger" in _result("call_c6"), "rename_node: %s" % _result("call_c6"))
	_check("Its path is now Group/Trigger" in _result("call_c8"), "move_node: %s" % _result("call_c8"))
	_check(_result("call_c9") == "Added input action 'selftest_jump' bound to Space, mouse left.", "add_input_action: %s" % _result("call_c9"))
	_check(_result("call_c11").begins_with("Added an instance of res://_selftest/coin.tscn at Coin1"), "instantiate_scene: %s" % _result("call_c11"))
	_check(_result("call_c12").begins_with("Saved"), "second save_scene: %s" % _result("call_c12"))
	_check("The game is not running." in _result("call_c13"), "get_game_output: %s" % _result("call_c13"))
	_check(ProjectSettings.has_setting("input/selftest_jump"), "input action was not stored")

	var expected_approvals := ["create_scene", "write_file", "add_node", "set_node_property", "attach_script", "edit_file", "set_node_property", "write_file", "save_scene",
		"write_file", "add_node", "add_node", "set_node_resource", "connect_signal", "rename_node", "add_node", "move_node", "add_input_action", "write_file", "instantiate_scene", "save_scene"]
	_check(_approvals == expected_approvals, "approvals asked: %s" % str(_approvals))
	_check(_reasoning == "The user wants a player. I will create the scene and the script.Now the node.More scene work.", "reasoning: %s" % _reasoning)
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
	_check("[node name=\"Shape\" type=\"CollisionShape2D\" parent=\"Group/Trigger\"" in saved, "moved subtree was not saved:\n%s" % saved)
	_check("[sub_resource type=\"RectangleShape2D\"" in saved and "size = Vector2(32, 64)" in saved, "shape resource was not saved:\n%s" % saved)
	_check("[connection signal=\"body_entered\" from=\"Group/Trigger\" to=\"Player\" method=\"_on_zone_body_entered\"]" in saved, "connection was not saved:\n%s" % saved)
	_check("[node name=\"Coin1\" parent=\".\"" in saved and "instance=ExtResource(" in saved, "instance was not saved:\n%s" % saved)

	# Reverting the turn's file changes.
	var changed := Tools.checkpoint_files()
	_check(changed.size() == 4 and TEST_DIR + "/player.gd" in changed and TEST_DIR + "/level.tscn" in changed, "checkpoint files: %s" % str(changed))
	var reverted := Tools.revert_checkpoint()
	_check(reverted.size() == 4 and not FileAccess.file_exists(TEST_DIR + "/player.gd") and not FileAccess.file_exists(TEST_DIR + "/coin.tscn"), "revert left files behind: %s" % str(reverted))
	_agent.send("x")
	_check(Tools.checkpoint_files().is_empty(), "a new turn did not start a new checkpoint")
	_agent.stop()

	var table := Markdown.to_bbcode("Sizes:\n| Name | Size |\n|---|:--:|\n| `Floor` | 10 |\n| Wall |\nDone")
	_check(table == "Sizes:\n[table=2][cell padding=0,2,16,2][b]Name[/b][/cell][cell padding=0,2,16,2][b]Size[/b][/cell][cell padding=0,2,16,2][color=#99ccff][code]Floor[/code][/color][/cell][cell padding=0,2,16,2]10[/cell][cell padding=0,2,16,2]Wall[/cell][cell padding=0,2,16,2][/cell][/table]\nDone", "markdown table: %s" % table)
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

	# --- Compaction: automatic in the middle of a turn, then by hand -------
	await _mock_reset(base_url)
	_wipe()
	reject_agent.reset()
	_errors.clear()
	_content = ""
	var compactions := [0, 0]
	reject_agent.compaction_started.connect(func() -> void: compactions[0] += 1)
	reject_agent.compaction_finished.connect(func(ok: bool) -> void: compactions[1] += 1 if ok else 0)
	reject_agent.config_override["context_window"] = 1000  # The mock reports 1290 tokens used.
	reject_agent.send("Make me a player.")
	await reject_agent.turn_finished
	_check(_errors.is_empty(), "turn with compaction failed: %s" % str(_errors))
	_check(compactions[0] >= 2 and compactions[0] == compactions[1], "compactions started/finished: %s" % str(compactions))
	_check(not "SUMMARY" in _content and _content.ends_with("```\n"), "summary leaked into the reply or the turn did not finish: %s" % _content)
	_check(FileAccess.file_exists(TEST_DIR + "/coin.tscn"), "the turn did not continue after compacting")
	reject_agent.config_override["context_window"] = 0
	reject_agent.compact()
	await reject_agent.turn_finished
	var history: Array = reject_agent.get_history()
	_check(history.size() == 2 and "SUMMARY: the user asked for a player" in str(history[0]["content"]) and history[1]["role"] == "assistant", "manual compaction history: %s" % str(history))
	reject_agent.send("And now?")
	await reject_agent.turn_finished
	_check(_errors.is_empty(), "turn after manual compaction failed: %s" % str(_errors))

	# --- Ask mode is read-only ---------------------------------------------
	await _mock_reset(base_url)
	_wipe()
	reject_agent.reset()
	_errors.clear()
	_results.clear()
	ProjectSettings.clear("input/selftest_jump")  # Left over from the turns above.
	reject_agent.config_override["mode"] = "ask"
	reject_agent.send("What is in this project?")
	await reject_agent.turn_finished
	_check(_errors.is_empty(), "ask turn failed: %s" % str(_errors))
	_check("Ask mode" in _result("call_a2") and "Ask mode" in _result("call_c9"), "ask mode let a change through: %s" % _result("call_a2"))
	_check("Maxwell Dev" in _result("call_a1"), "ask mode blocked a read: %s" % _result("call_a1"))
	_check(not DirAccess.dir_exists_absolute(TEST_DIR) and not ProjectSettings.has_setting("input/selftest_jump"), "ask mode changed the project")
	reject_agent.config_override["mode"] = "agent"

	# --- A temporary server error is retried -------------------------------
	await _mock_reset(base_url)
	await _mock_get(base_url, "/fail-next")
	reject_agent.reset()
	_errors.clear()
	var retry_notices := [0]
	reject_agent.activity_changed.connect(func(text: String) -> void:
		if "trying again" in text:
			retry_notices[0] += 1)
	reject_agent.send("Make me a player.")
	await reject_agent.turn_finished
	_check(_errors.is_empty() and retry_notices[0] == 1, "retry: errors=%s notices=%d" % [str(_errors), retry_notices[0]])
	_check("\"retried\":1" in await _mock_get(base_url, "/stats"), "the mock did not see the retry")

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
	ProjectSettings.clear("input/selftest_jump")
	var restore := FileAccess.open("res://project.godot", FileAccess.WRITE)
	restore.store_string(project_file)
	restore.close()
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
	await _mock_get(base_url, "/reset")


func _mock_get(base_url: String, path: String) -> String:
	var request := HTTPRequest.new()
	add_child(request)
	request.request(base_url.trim_suffix("/v1") + path)
	var response: Array = await request.request_completed
	request.queue_free()
	return (response[3] as PackedByteArray).get_string_from_utf8()


func _wipe() -> void:
	var dir := DirAccess.open(TEST_DIR)
	if dir == null:
		return
	for file in dir.get_files():
		dir.remove(file)
	DirAccess.remove_absolute(TEST_DIR)
