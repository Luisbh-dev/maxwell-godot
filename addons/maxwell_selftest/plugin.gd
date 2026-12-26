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
	if not OS.get_environment("MAXWELL_FILES").is_empty():
		_files_test.call_deferred()
		return
	if not OS.get_environment("MAXWELL_RESHOT").is_empty():
		_reshot.call_deferred(OS.get_environment("MAXWELL_RESHOT"))
		return
	if not OS.get_environment("MAXWELL_STORE_CHANGES").is_empty():
		_store_shots_changes.call_deferred(OS.get_environment("MAXWELL_STORE_CHANGES"))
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
	if not OS.get_environment("MAXWELL_SHOT_ERRORS").is_empty():
		_shoot_errors.call_deferred(base_url, OS.get_environment("MAXWELL_SHOT_ERRORS"))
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


## Store pictures of a real session on the finished platformer: approving a
## diff, the result, and an error in the user's own run being fixed.
func _store_shots_changes(out_dir: String) -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1760, 990))
	DisplayServer.window_set_position(DisplayServer.screen_get_usable_rect().position + Vector2i(40, 20))
	for i in 150:
		await get_tree().process_frame
	var dock := EditorInterface.get_base_control().find_child("Maxwell", true, false) as Control
	dock.get_parent().call("make_visible")
	dock.call("_on_new_chat")
	EditorInterface.open_scene_from_path("res://scenes/main.tscn")
	EditorInterface.edit_script(load("res://scripts/player.gd"))
	EditorInterface.set_main_screen_editor("Script")
	var agent: Node = dock.get("_agent")
	var asked := [0]
	var problems: Array[String] = []
	agent.failed.connect(func(error: String) -> void: problems.append(error))
	agent.approval_requested.connect(func(_id: String, _tool: String, _args: Dictionary) -> void:
		asked[0] += 1
		for i in 20:
			await get_tree().process_frame
		if asked[0] == 1:
			await _save_window(out_dir.path_join("01_approval.png"))
		for button in dock.find_children("*", "Button", true, false):
			if button.text == "Allow all actions" and button.is_visible_in_tree():
				button.pressed.emit()
				break)
	dock.get("_input").text = "Give the player a double jump: a second jump in the air, once until it lands again. Then look at the level and tell me if the top platform can now be reached straight from the floor."
	dock.call("_submit")
	await agent.turn_finished
	EditorInterface.stop_playing_scene()
	EditorInterface.set_main_screen_editor("2D")
	await _settle()
	await _save_window(out_dir.path_join("02_result.png"))

	# A mistake in a script of the user's, and their own run of the game.
	dock.call("_on_new_chat")
	var goal := FileAccess.open("res://scripts/goal.gd", FileAccess.WRITE)
	goal.store_string("extends Area2D\n\n@export var next_level: PackedScene\n\nvar label: Label\n\n\nfunc _ready() -> void:\n\tbody_entered.connect(_on_body_entered)\n\tlabel.text = \"Reach the top!\"\n\n\nfunc _on_body_entered(_body: Node2D) -> void:\n\tlabel.text = \"You made it!\"\n")
	goal.close()
	var scene := FileAccess.open("res://scenes/goal.tscn", FileAccess.WRITE)
	scene.store_string("[gd_scene load_steps=3 format=3]\n\n[ext_resource type=\"Script\" path=\"res://scripts/goal.gd\" id=\"1\"]\n\n[sub_resource type=\"RectangleShape2D\" id=\"2\"]\nsize = Vector2(48, 48)\n\n[node name=\"Goal\" type=\"Area2D\"]\nscript = ExtResource(\"1\")\n\n[node name=\"CollisionShape2D\" type=\"CollisionShape2D\" parent=\".\"]\nshape = SubResource(\"2\")\n\n[node name=\"Label\" type=\"Label\" parent=\".\"]\noffset_left = -60.0\noffset_top = -56.0\noffset_right = 60.0\noffset_bottom = -30.0\n")
	scene.close()
	EditorInterface.get_resource_filesystem().scan()
	await _settle()
	EditorInterface.open_scene_from_path("res://scenes/goal.tscn")
	await _settle()
	EditorInterface.play_custom_scene("res://scenes/goal.tscn")
	var card: Control = dock.get("_error_card")
	var deadline := Time.get_ticks_msec() + 15000
	while not card.visible and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	EditorInterface.stop_playing_scene()
	deadline = Time.get_ticks_msec() + 6000
	while dock.get("_game_errors").is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await _settle()
	await _save_window(out_dir.path_join("03_error.png"))
	for button: Button in card.find_children("*", "Button", true, false):
		if button.text == "Fix this error":
			button.pressed.emit()
	await agent.turn_finished
	EditorInterface.stop_playing_scene()
	await _settle()
	await _save_window(out_dir.path_join("04_fixed.png"))
	print("STORE DONE approvals=%d problems=%s window=%s" % [asked[0], str(problems), DisplayServer.window_get_size()])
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


## Tests deleting and moving files, reading the game's errors and storing
## pictures. Needs no server. Puts a few small files in the system trash.
func _files_test() -> void:
	for i in 60:
		await get_tree().process_frame
	_wipe()
	var project_file := FileAccess.get_file_as_string("res://project.godot")
	var dir := TEST_DIR + "/mv"
	var script_text := "class_name SelftestEnemy\nextends Node2D\n\n@export var speed := 10\n"
	var notes_text := "%s/enemy.gd and %s/enemy.gdshader, then (%s/enemy.gd).\n" % [dir, dir, dir]
	_check(Tools.execute("write_file", {"path": dir + "/enemy.gd", "content": script_text}).begins_with("Created"), "write enemy.gd")
	Tools.execute("write_file", {"path": dir + "/notes.txt", "content": notes_text})
	Tools.execute("create_scene", {"path": dir + "/level.tscn", "root_type": "Node2D", "root_name": "Level"})
	await _settle()
	Tools.execute("attach_script", {"node_path": ".", "script_path": dir + "/enemy.gd"})
	Tools.execute("save_scene", {})
	Tools.execute("add_autoload", {"name": "SelftestAuto", "path": dir + "/enemy.gd"})
	await _settle()
	var scene_text := FileAccess.get_file_as_string(dir + "/level.tscn")
	_check("enemy.gd" in scene_text, "setup: the scene does not use the script:\n%s" % scene_text)

	_check(Tools.execute("search_files", {"query": "SPEED", "path": dir + "/enemy.gd"}) == dir + "/enemy.gd:4: @export var speed := 10", "searching in one file: %s" % Tools.execute("search_files", {"query": "SPEED", "path": dir + "/enemy.gd"}))

	# Moving a script that an open scene, a text file and an autoload use.
	Tools.begin_checkpoint()
	var target := dir + "/actors/foe.gd"
	var used_by := Tools.find_references(dir + "/enemy.gd")
	_check(dir + "/level.tscn" in used_by and dir + "/notes.txt" in used_by and "project setting autoload/SelftestAuto" in used_by and used_by.size() == 3, "references: %s" % str(used_by))
	Tools.execute("set_node_property", {"node_path": ".", "property": "position", "value": "Vector2(5, 5)"})
	await _settle()
	var refused := Tools.execute("move_file", {"path": dir + "/enemy.gd", "new_path": target})
	_check("unsaved changes" in refused and FileAccess.file_exists(dir + "/enemy.gd"), "moving under an unsaved scene: %s" % refused)
	Tools.execute("save_scene", {})
	await _settle()
	scene_text = FileAccess.get_file_as_string(dir + "/level.tscn")
	Tools.begin_checkpoint()
	var moved := Tools.execute("move_file", {"path": dir + "/enemy.gd", "new_path": target})
	await _settle()
	_check(moved.begins_with("Moved") and FileAccess.file_exists(target) and FileAccess.file_exists(target + ".uid") and not FileAccess.file_exists(dir + "/enemy.gd") and not FileAccess.file_exists(dir + "/enemy.gd.uid"), "move: %s" % moved)
	_check(FileAccess.get_file_as_string(dir + "/notes.txt") == "%s and %s/enemy.gdshader, then (%s).\n" % [target, dir, target], "notes after the move: %s" % FileAccess.get_file_as_string(dir + "/notes.txt"))
	_check(target in FileAccess.get_file_as_string(dir + "/level.tscn"), "the scene file was not updated")
	_check(ProjectSettings.get_setting("autoload/SelftestAuto") == "*" + target, "autoload after the move: %s" % ProjectSettings.get_setting("autoload/SelftestAuto"))
	var root := EditorInterface.get_edited_scene_root()
	_check(root != null and root.scene_file_path == dir + "/level.tscn" and root.get_script() != null and root.get_script().resource_path == target, "the open scene does not use the moved script")
	Tools.execute("save_scene", {})
	await _settle()
	_check(target in FileAccess.get_file_as_string(dir + "/level.tscn") and not "enemy.gd" in FileAccess.get_file_as_string(dir + "/level.tscn"), "saving the scene brought the old path back")

	# Renaming the open scene itself.
	var renamed := Tools.execute("move_file", {"path": dir + "/level.tscn", "new_path": dir + "/stage.tscn"})
	await _settle()
	root = EditorInterface.get_edited_scene_root()
	_check(renamed.begins_with("Moved") and root != null and root.scene_file_path == dir + "/stage.tscn", "renaming the open scene: %s, open: %s" % [renamed, root.scene_file_path if root else "none"])
	Tools.execute("save_scene", {})
	await _settle()
	_check(not FileAccess.file_exists(dir + "/level.tscn") and FileAccess.file_exists(dir + "/stage.tscn"), "saving the renamed scene wrote to the old path")

	# And everything back.
	var files := Tools.checkpoint_files()
	_check(not files.has(target + ".uid") and files.has("res://project.godot") and files.has(target), "checkpoint after moves: %s" % str(files))
	Tools.revert_checkpoint()
	await _settle()
	_check(FileAccess.get_file_as_string(dir + "/enemy.gd") == script_text and FileAccess.file_exists(dir + "/enemy.gd.uid") and not FileAccess.file_exists(target) and not FileAccess.file_exists(dir + "/stage.tscn"), "revert of the moves")
	_check(FileAccess.get_file_as_string(dir + "/notes.txt") == notes_text and FileAccess.get_file_as_string(dir + "/level.tscn") == scene_text, "revert of the updated files")
	_check(ProjectSettings.get_setting("autoload/SelftestAuto") == "*" + dir + "/enemy.gd", "revert of the autoload")
	root = EditorInterface.get_edited_scene_root()
	_check(root != null and root.scene_file_path == dir + "/level.tscn" and root.get_script() != null and root.get_script().resource_path == dir + "/enemy.gd", "the open scene after the revert: %s" % (root.scene_file_path if root else "none"))

	# Scripts open in the script editor follow what happens on disk.
	Tools.begin_checkpoint()
	EditorInterface.edit_script(load(dir + "/enemy.gd"))
	await _settle()
	var edited := Tools.execute("edit_file", {"path": dir + "/enemy.gd", "old_text": "speed := 10", "new_text": "speed := 99"})
	await _settle()
	_check(edited.ends_with("parses without errors."), "editing a script with a class name: %s" % edited)
	_check("speed := 99" in _open_code() and not Tools.is_unsaved(dir + "/enemy.gd"), "the script editor does not show the edit:\n%s" % _open_code())
	Tools.revert_checkpoint()
	await _settle()
	_check("speed := 10" in _open_code(), "the script editor does not show the revert:\n%s" % _open_code())
	var code := EditorInterface.get_script_editor().get_current_editor().get_base_editor() as CodeEdit
	code.set_caret_line(0)
	code.insert_text_at_caret("# typed by the user\n")
	await _settle()
	for attempt in [Tools.execute("edit_file", {"path": dir + "/enemy.gd", "old_text": "speed := 10", "new_text": "speed := 99"}), Tools.execute("write_file", {"path": dir + "/enemy.gd", "content": "x"}), Tools.execute("delete_file", {"path": dir + "/enemy.gd"}), Tools.execute("move_file", {"path": dir + "/enemy.gd", "new_path": target})]:
		_check("unsaved changes" in attempt, "unsaved text in the script editor was overwritten: %s" % attempt)
	_check("typed by the user" in _open_code() and FileAccess.get_file_as_string(dir + "/enemy.gd") == script_text, "the user's unsaved text was lost")
	code.undo()
	await _settle()
	_check(not Tools.is_unsaved(dir + "/enemy.gd"), "undoing did not clear the unsaved mark")

	# The syntax check with class names and autoloads, right and wrong.
	Tools.begin_checkpoint()
	var good := Tools.execute("write_file", {"path": dir + "/user.gd", "content": "class_name SelftestUser\nextends Node\n\n\nfunc me() -> SelftestUser:\n\tSelftestAuto.speed += 1\n\treturn self\n"})
	await _settle()
	good = Tools.execute("edit_file", {"path": dir + "/user.gd", "old_text": "+= 1", "new_text": "+= 2"})
	_check(good.ends_with("parses without errors."), "a correct script with a class name and an autoload: %s" % good)
	var bad := Tools.execute("edit_file", {"path": dir + "/user.gd", "old_text": "+= 2", "new_text": "+= nope"})
	_check("WARNING" in bad and "user.gd line 6" in bad and "nope" in bad and not "hides a global" in bad and not "SelftestAuto" in bad, "a wrong script with a class name: %s" % bad)
	Tools.revert_checkpoint()
	await _settle()

	# Deleting: a file in use, the open scene, folders.
	Tools.begin_checkpoint()
	var deleted := Tools.execute("delete_file", {"path": dir + "/level.tscn"})
	await _settle()
	_check(deleted.begins_with("Moved") and not FileAccess.file_exists(dir + "/level.tscn") and not dir + "/level.tscn" in EditorInterface.get_open_scenes(), "deleting the open scene: %s, open: %s" % [deleted, str(EditorInterface.get_open_scenes())])
	deleted = Tools.execute("delete_file", {"path": dir + "/enemy.gd"})
	_check("autoload/SelftestAuto" in deleted and "notes.txt" in deleted and not FileAccess.file_exists(dir + "/enemy.gd") and not FileAccess.file_exists(dir + "/enemy.gd.uid"), "deleting the script: %s" % deleted)
	_check("Delete the files first" in Tools.execute("delete_file", {"path": dir}), "a folder with files was deleted")
	Tools.execute("delete_file", {"path": dir + "/notes.txt"})
	Tools.execute("delete_file", {"path": dir + "/actors"})
	_check("empty folder" in Tools.execute("delete_file", {"path": dir}) and not DirAccess.dir_exists_absolute(dir), "deleting the empty folder")
	var reverted := Tools.revert_checkpoint()
	await _settle()
	_check(reverted.size() == 3 and FileAccess.get_file_as_string(dir + "/enemy.gd") == script_text and FileAccess.file_exists(dir + "/enemy.gd.uid") and FileAccess.get_file_as_string(dir + "/level.tscn") == scene_text, "revert of the deletions: %s" % str(reverted))

	# Things that must stay where they are.
	for path in ["res://project.godot", "res://addons/maxwell/plugin.gd", "res://Addons/Maxwell/plugin.gd", "res://.godot/editor", "res://.gitignore", dir + "/enemy.gd.uid", "res://../outside.txt", "res://"]:
		_check(Tools.execute("delete_file", {"path": path}).begins_with("Error"), "delete_file accepted %s" % path)
		_check(Tools.execute("move_file", {"path": path, "new_path": dir + "/x.gd"}).begins_with("Error"), "move_file accepted %s" % path)
	_check(Tools.execute("move_file", {"path": dir + "/enemy.gd", "new_path": "res://addons/maxwell/x.gd"}).begins_with("Error"), "move_file into the plugin")
	_check(Tools.execute("move_file", {"path": dir + "/enemy.gd", "new_path": dir + "/level.tscn"}).begins_with("Error"), "move_file over a file")
	_check(Tools.execute("write_file", {"path": "res://Addons/Maxwell/x.gd", "content": ""}).begins_with("Error"), "write_file into the plugin with another case")
	_check(FileAccess.file_exists("res://addons/maxwell/plugin.gd") and FileAccess.file_exists("res://project.godot"), "a protected file is gone")

	# The game's log.
	var log_text := "Godot Engine v4.7\nhello\nERROR: pushed problem\n   at: push_error (core/variant/variant_utility.cpp:1023)\n   GDScript backtrace (most recent call first):\n       [0] _ready (res://main.gd:4)\nWARNING: careful\n   at: push_warning (core/x.cpp:1)\n       [0] _ready (res://main.gd:5)\n"
	for i in 3:
		log_text += "SCRIPT ERROR: Cannot call method 'queue_free' on a null value.\n   at: _process (res://actors/foe.gd:7)\n   GDScript backtrace (most recent call first):\n       [0] _process (res://actors/foe.gd:7)\nprinted\n"
	log_text += "ERROR: 3 resources still in use at exit.\n   at: clear (core/io/resource.cpp:800)\n"
	var errors := Tools.parse_game_errors(log_text)
	_check(errors.size() == 2 and errors[0]["path"] == "res://main.gd" and errors[0]["line"] == 4 and errors[1]["path"] == "res://actors/foe.gd" and errors[1]["count"] == 3 and not "printed" in errors[1]["block"], "game errors: %s" % str(errors))

	# Pictures: transparency, and keeping them with a saved chat.
	var picture := Image.create_empty(64, 32, false, Image.FORMAT_RGBA8)
	picture.fill_rect(Rect2i(0, 0, 32, 32), Color.RED)
	var encoded := Tools.encode_user_image(picture)
	var decoded := Image.new()
	_check(decoded.load_jpg_from_buffer(encoded["jpeg"]) == OK and decoded.get_pixel(8, 16).r > 0.9 and absf(decoded.get_pixel(56, 16).g - 0.5) < 0.05, "encoded picture")
	var ChatDock := load("res://addons/maxwell/ui/chat_dock.gd")
	var url := "data:image/jpeg;base64," + Marshalls.raw_to_base64(encoded["jpeg"])
	var original := [{"role": "user", "content": [{"type": "text", "text": "look"}, {"type": "image_url", "image_url": {"url": url}}]}, {"role": "assistant", "content": "ok"}]
	var saved := original.duplicate(true)
	ChatDock._store_pictures("selftest", saved)
	_check(str(saved[0]["content"][1]["image_url"]["url"]).begins_with("file:"), "the picture was left inside the chat")
	ChatDock._restore_pictures("selftest", saved)
	_check(saved == original, "the picture did not come back the same")
	ChatDock._store_pictures("selftest", [])
	_check(DirAccess.get_files_at(ChatDock._pictures_dir("selftest")).is_empty(), "an unused picture was kept")
	DirAccess.remove_absolute(ChatDock._pictures_dir("selftest"))

	Tools.begin_checkpoint()
	_wipe()
	ProjectSettings.clear("autoload/SelftestAuto")
	var restore := FileAccess.open("res://project.godot", FileAccess.WRITE)
	restore.store_string(project_file)
	restore.close()
	print("FILES %s" % ("PASS" if _failures.is_empty() else "FAIL (%d)" % _failures.size()))
	for failure in _failures:
		print("  - " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _open_code() -> String:
	var editor := EditorInterface.get_script_editor().get_current_editor()
	return (editor.get_base_editor() as CodeEdit).text if editor else ""


## Gives the editor time to finish what a tool set in motion.
func _settle() -> void:
	for i in 20:
		await get_tree().process_frame
	while EditorInterface.get_resource_filesystem().is_scanning():
		await get_tree().process_frame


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
	if OS.get_environment("MAXWELL_LIVE_TASK") == "features":
		# A picture from the user, a rename, a deletion and an error report.
		_write_broken_scene()
		Tools.execute("write_file", {"path": TEST_DIR + "/scratch_notes.txt", "content": "temporary\n"})
		await _settle()
		var sketch := Image.create_empty(480, 270, false, Image.FORMAT_RGBA8)
		sketch.fill(Color.WHITE)
		sketch.fill_rect(Rect2i(40, 60, 120, 120), Color.RED)
		sketch.fill_rect(Rect2i(300, 100, 140, 60), Color.BLUE)
		_agent.send("Describe the attached sketch in one sentence (shapes, colors, positions). Then rename %s/turret.gd to %s/aiming_turret.gd, and delete %s/scratch_notes.txt." % [TEST_DIR, TEST_DIR, TEST_DIR], [Tools.encode_user_image(sketch)["jpeg"]])
		await _agent.turn_finished
		_check("red" in _content.to_lower() and "blue" in _content.to_lower(), "the sketch was not described: %s" % _content)
		_check(FileAccess.file_exists(TEST_DIR + "/aiming_turret.gd") and not FileAccess.file_exists(TEST_DIR + "/turret.gd") and "aiming_turret.gd" in FileAccess.get_file_as_string(TEST_DIR + "/turret.tscn"), "the script was not renamed everywhere")
		_check(not FileAccess.file_exists(TEST_DIR + "/scratch_notes.txt"), "the notes were not deleted")
		print("  reply 1: %s" % _content.strip_edges().right(500).replace("\n", " | "))
		_content = ""
		ProjectSettings.set_setting("editor/run/main_run_args", "--headless")
		EditorInterface.play_custom_scene(TEST_DIR + "/turret.tscn")
		await get_tree().create_timer(5.0).timeout
		EditorInterface.stop_playing_scene()
		await get_tree().create_timer(1.0).timeout
		var logged := Tools.parse_game_errors(FileAccess.get_file_as_string(Tools.game_log_path()))
		_check(logged.size() == 1 and logged[0]["path"] == TEST_DIR + "/aiming_turret.gd", "errors read from the game: %s" % str(logged))
		_agent.send(load("res://addons/maxwell/ui/chat_dock.gd")._error_report(logged))
		await _agent.turn_finished
		EditorInterface.play_custom_scene(TEST_DIR + "/turret.tscn")
		await get_tree().create_timer(5.0).timeout
		EditorInterface.stop_playing_scene()
		await get_tree().create_timer(1.0).timeout
		logged = Tools.parse_game_errors(FileAccess.get_file_as_string(Tools.game_log_path()))
		_check(_errors.is_empty() and logged.is_empty(), "after the fix: %s %s" % [str(_errors), str(logged)])
		print("  reply 2: %s" % _content.strip_edges().right(500).replace("\n", " | "))
		_wipe()
		print("LIVE %s features %s in %.1f s" % [model, "PASS" if _failures.is_empty() else "FAIL: " + str(_failures), (Time.get_ticks_msec() - started) / 1000.0])
		get_tree().quit(0 if _failures.is_empty() else 1)
		return
	if OS.get_environment("MAXWELL_LIVE_TASK") == "subagent":
		_agent.config_override["subagents"] = true
		_agent.config_override["subagent_model"] = "DeepSeek-Flash"
		var nested := [0]
		_agent.tool_finished.connect(func(id: String, _tool: String, _result: String) -> void:
			if "/" in id:
				nested[0] += 1)
		_agent.send("Use a sub-agent for this, do not do it yourself: have it create res://_selftest/enemy.gd, a CharacterBody2D script that patrols left and right between two x positions at an exported speed, and confirm the script has no errors. When it reports back, tell me in one sentence what it made, and say which model the sub-agent ran on.")
		await _agent.turn_finished
		_check(_errors.is_empty(), "errors: %s" % str(_errors))
		var report := ""
		for message in _agent.get_history():
			if message.get("role") == "tool" and str(message.get("content")).begins_with("Sub-agent report"):
				report = str(message["content"])
		_check(report.begins_with("Sub-agent report (DeepSeek-Flash"), "no sub-agent report in the history: %s" % report.left(200))
		_check(nested[0] > 0, "the sub-agent ran no tools")
		_check("CharacterBody2D" in FileAccess.get_file_as_string(TEST_DIR + "/enemy.gd"), "enemy.gd was not written")
		print("  usage: %s, seconds: %.1f, sub-agent tool calls: %d" % [str(_usage), (Time.get_ticks_msec() - started) / 1000.0, nested[0]])
		print("  report: %s" % report.left(500).replace("\n", " | "))
		print("  reply: %s" % _content.strip_edges().right(400).replace("\n", " | "))
		_wipe()
		print("LIVE %s subagent %s" % [model, "PASS" if _failures.is_empty() else "FAIL: " + str(_failures)])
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
	# A turn that hands work to a sub-agent: its steps are nested under the call.
	dock.get("_input").text = "DELEGATE this to a sub-agent."
	dock.call("_submit")
	await agent.turn_finished
	var rows: Dictionary = dock.get("_tool_rows")
	var nested_ok: bool = rows.has("call_d1") and rows.has("call_d1/call_s2") and rows["call_d1"].get("nested") != null and rows["call_d1"]["nested"].get_child_count() == 2 and not rows["call_d1"]["details"].visible
	print("SHOT sub-agent rows nested=%s" % nested_ok)
	if rows.has("call_d1"):
		rows["call_d1"]["details"].visible = true
	for i in 20:
		await get_tree().process_frame
	await _save_shot(dock, out_dir.path_join("subagent.png"))
	print("SHOT approvals asked=%d (expected 3)" % asked[0])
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


const BROKEN_SCRIPT := "extends Node2D\n\nvar target: Node2D\n\n\nfunc _ready() -> void:\n\tprint(\"level started\")\n\taim()\n\n\nfunc aim() -> void:\n\tlook_at(target.global_position)\n"


func _write_broken_scene() -> void:
	Tools.execute("write_file", {"path": TEST_DIR + "/turret.gd", "content": BROKEN_SCRIPT})
	Tools.execute("write_file", {"path": TEST_DIR + "/turret.tscn", "content": "[gd_scene load_steps=2 format=3]\n\n[ext_resource type=\"Script\" path=\"%s/turret.gd\" id=\"1\"]\n\n[node name=\"Turret\" type=\"Node2D\"]\nscript = ExtResource(\"1\")\n" % TEST_DIR})


## Drives the real dock with attached pictures, the approval of a deletion
## and a game that stops on an error, saving a screenshot of each.
func _shoot_errors(base_url: String, out_dir: String) -> void:
	for i in 90:
		await get_tree().process_frame
	_wipe()
	await _mock_reset(base_url)
	var dock := EditorInterface.get_base_control().find_child("Maxwell", true, false) as Control
	if dock.get_parent().has_method("make_visible"):
		dock.get_parent().call("make_visible")
	dock.call("_on_new_chat")
	var agent: Node = dock.get("_agent")
	agent.config_override = {
		"api_key": "test-key", "base_url": base_url, "model": "MiniMax-M4",
		"reasoning_effort": "medium", "auto_approve": true, "max_output_tokens": 0, "mode": "ask",
	}
	_write_broken_scene()
	var sketch := Image.create_empty(320, 180, false, Image.FORMAT_RGBA8)
	sketch.fill_rect(Rect2i(20, 120, 280, 30), Color.SEA_GREEN)
	sketch.fill_rect(Rect2i(60, 70, 40, 50), Color.TOMATO)
	sketch.save_png(ProjectSettings.globalize_path(TEST_DIR + "/sketch.png"))
	await _settle()

	# Dropping files: the picture is attached, the script's path is written.
	var drop := {"type": "files", "files": PackedStringArray([TEST_DIR + "/sketch.png", TEST_DIR + "/turret.gd"])}
	_check(dock.call("_can_drop_on_input", Vector2.ZERO, drop), "files cannot be dropped on the message box")
	dock.get("_input").text = "Lay the level out like this and use "
	dock.get("_input").set_caret_column(1000)
	dock.call("_drop_on_input", Vector2.ZERO, drop)
	_check(dock.get("_attachments").size() == 1 and dock.get("_input").text.strip_edges().ends_with(TEST_DIR + "/turret.gd"), "drop: %s" % dock.get("_input").text)
	await _settle()
	await _save_shot(dock, out_dir.path_join("attach.png"))
	dock.call("_submit")
	await agent.turn_finished
	_check(dock.get("_attachments").is_empty() and typeof(agent.get_history()[0]["content"]) == TYPE_ARRAY, "the picture was not sent")

	# A long line of code must not make the chat wider than the dock.
	dock.call("_start_blank_chat")
	dock.call("_on_tool_started", "w1", "write_file", {"path": TEST_DIR + "/wide.gd", "content": "var wide := \"%s\"\n" % "x".repeat(400)})
	dock.get("_tool_rows")["w1"]["details"].visible = true
	await _settle()
	_check(dock.get("_log").size.x <= dock.get("_scroll").size.x + 1.0, "a long line made the chat %d wide in a dock of %d" % [dock.get("_log").size.x, dock.get("_scroll").size.x])
	await _save_shot(dock, out_dir.path_join("wide.png"))

	# What the approval of a deletion looks like.
	dock.call("_start_blank_chat")
	dock.call("_add_user_message", "Get rid of the old turret script.")
	dock.call("_on_tool_started", "x1", "delete_file", {"path": TEST_DIR + "/turret.gd"})
	dock.call("_on_approval_requested", "x1", "delete_file", {"path": TEST_DIR + "/turret.gd"})
	dock.call("_on_tool_started", "x2", "move_file", {"path": TEST_DIR + "/turret.gd", "new_path": TEST_DIR + "/actors/turret.gd"})
	dock.call("_on_approval_requested", "x2", "move_file", {"path": TEST_DIR + "/turret.gd", "new_path": TEST_DIR + "/actors/turret.gd"})
	await _settle()
	await _save_shot(dock, out_dir.path_join("delete.png"))

	# The game stops on an error: the notice, then the button.
	dock.call("_start_blank_chat")
	var card: Control = dock.get("_error_card")
	ProjectSettings.set_setting("editor/run/main_run_args", "--headless")
	EditorInterface.play_custom_scene(TEST_DIR + "/turret.tscn")
	var deadline := Time.get_ticks_msec() + 15000
	while not card.visible and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	_check(card.visible and "paused" in dock.get("_error_text").get_parsed_text(), "no notice while the game is paused on the error")
	await _save_shot(dock, out_dir.path_join("error_paused.png"))
	EditorInterface.stop_playing_scene()
	deadline = Time.get_ticks_msec() + 6000
	while dock.get("_game_errors").is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	for i in 5:
		await get_tree().process_frame
	_check(card.visible and "turret.gd:12" in dock.get("_error_text").get_parsed_text(), "notice after the game stopped: %s" % dock.get("_error_text").get_parsed_text())
	await _save_shot(dock, out_dir.path_join("error.png"))

	# Again, this time pressing the button while the game is still paused.
	EditorInterface.play_custom_scene(TEST_DIR + "/turret.tscn")
	deadline = Time.get_ticks_msec() + 15000
	while not ("paused" in dock.get("_error_text").get_parsed_text() and card.visible) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	for button: Button in card.find_children("*", "Button", true, false):
		if button.text == "Fix this error":
			button.pressed.emit()
	await agent.turn_finished
	var sent: String = Agent.visible_text(agent.get_history()[0]["content"])
	_check(sent.begins_with("Fix this error") and "SCRIPT ERROR" in sent and "turret.gd:12" in sent and not card.visible and not EditorInterface.is_playing_scene(), "the message sent by the button: %s" % sent)
	await _settle()
	await _save_shot(dock, out_dir.path_join("fix.png"))

	# Chats with pictures come back with them.
	var with_picture := ""
	for chat: Dictionary in dock.call("_list_chats"):
		if str(chat["title"]).begins_with("Lay the level out"):
			with_picture = chat["id"]
	var reopened: bool = dock.call("_load_chat", with_picture)
	await _settle()  # The rows of the previous chat are gone by the next frame.
	_check(reopened and dock.get("_log").get_child(0).find_children("*", "TextureButton", true, false).size() == 1 and typeof(agent.get_history()[0]["content"]) == TYPE_ARRAY, "the picture is missing from the reopened chat (opened: %s)" % reopened)
	await _save_shot(dock, out_dir.path_join("reopened.png"))
	dock.call("_on_history_item", 100000)
	_check(not DirAccess.dir_exists_absolute(dock.call("_pictures_dir", with_picture)), "deleting the chat left its pictures behind")
	_wipe()
	print("ERRORSHOT %s" % ("PASS" if _failures.is_empty() else "FAIL (%d)" % _failures.size()))
	for failure in _failures:
		print("  - " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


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
	_section("A full agent turn")
	_agent.send("Make me a player.")
	await _agent.turn_finished

	_check(_errors.is_empty(), "turn reported errors: %s" % str(_errors))
	_check(_results.size() == 29, "expected 29 tool results, got %d" % _results.size())
	_check("Mock result for Godot 4 CharacterBody2D" in _result("call_c14") and "https://example.com/doc" in _result("call_c14"), "web_search: %s" % _result("call_c14"))
	_check("without a window" in _result("call_c15"), "capture_view when headless: %s" % _result("call_c15"))
	_check("\"editorState\":true" in await _mock_get(base_url, "/stats"), "the editor state block was not sent")
	_check(str(ProjectSettings.get_setting("application/config/name")) in _result("call_a1"), "get_project_info: %s" % _result("call_a1"))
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
	_check("[b]Player[/b]" in bbcode and "[code]speed[/code]" in bbcode and "[/color] a := [lb][color=#" in bbcode, "markdown: %s" % bbcode)
	var blocks: Array = []
	var linked := Markdown.to_bbcode("Open `res://a/b.gd:12` or res://main.tscn.\n```gdscript\nvar a = [1]\n```", Color.WHITE, blocks)
	_check("[url=res://a/b.gd:12]" in linked and "[url=res://main.tscn]res://main.tscn[/url]." in linked and "[url=copy:0]" in linked and blocks == ["var a = [1]"], "markdown links: %s" % linked)
	var CodeView := load("res://addons/maxwell/ui/code_view.gd")
	var ops: Array = CodeView.diff("a\nb\nc\nd", "a\nX\nc\nd\ne")
	_check(CodeView.stats(ops) == Vector2i(2, 1) and ops.size() == 6, "diff: %s" % str(ops))
	_check(CodeView.stats(CodeView.diff("", "x\ny")) == Vector2i(2, 0) and CodeView.stats(CodeView.diff("same", "same")) == Vector2i.ZERO, "diff of new and unchanged text")
	var colored: String = CodeView.diff_bbcode(ops, true)
	_check("[bgcolor=#%s]+ X" % CodeView.ADDED_BG in colored and "[bgcolor=#%s]- b" % CodeView.REMOVED_BG in colored, "diff bbcode: %s" % colored)

	# --- Rejecting an approval, then stopping mid-approval ------------------
	_section("Rejecting an approval, then stopping mid-approval")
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
	_section("Compaction: automatic in the middle of a turn, then by hand")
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
	_section("Ask mode is read-only")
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
	_check(str(ProjectSettings.get_setting("application/config/name")) in _result("call_a1"), "ask mode blocked a read: %s" % _result("call_a1"))
	_check(not DirAccess.dir_exists_absolute(TEST_DIR) and not ProjectSettings.has_setting("input/selftest_jump"), "ask mode changed the project")
	reject_agent.config_override["mode"] = "agent"

	# --- Sub-agents ---------------------------------------------------------
	_section("Sub-agents")
	await _mock_reset(base_url)
	_wipe()
	reject_agent.reset()
	_errors.clear()
	_results.clear()
	_content = ""
	reject_agent.config_override["subagent_model"] = "DeepSeek-Flash"
	reject_agent.send("DELEGATE this to a sub-agent.")
	await reject_agent.turn_finished
	var sub_stats := await _mock_get(base_url, "/stats")
	_check(_errors.is_empty(), "sub-agent turn failed: %s" % str(_errors))
	_check(_result("call_d1").begins_with("Sub-agent report (DeepSeek-Flash, 1 step):") and "SUB REPORT" in _result("call_d1"), "sub-agent report: %s" % _result("call_d1"))
	_check(_results.has("call_d1/call_s1") and _result("call_d1/call_s2").begins_with("Created"), "sub-agent tool calls were not reported through the parent: %s" % str(_results.keys()))
	_check(FileAccess.file_exists(TEST_DIR + "/sub.gd") and TEST_DIR + "/sub.gd" in Tools.checkpoint_files(), "sub-agent file missing or not in the checkpoint")
	_check("Main done." in _content, "main agent did not finish after the sub-agent: %s" % _content)
	_check("\"subModel\":\"DeepSeek-Flash\"" in sub_stats and "\"subCouldDelegate\":false" in sub_stats and "\"mainCouldDelegate\":true" in sub_stats, "sub-agent request: %s" % sub_stats)
	_check(reject_agent.get_child_count() == 2, "the sub-agent was not freed: %d children" % reject_agent.get_child_count())

	# Stopping while the sub-agent waits for an approval stops both.
	_wipe()
	reject_agent.reset()
	_results.clear()
	reject_agent.config_override["auto_approve"] = false
	var sub_asked: Array[String] = []
	reject_agent.approval_requested.connect(func(id: String, _tool: String, _args: Dictionary) -> void:
		sub_asked.append(id)
		reject_agent.stop.call_deferred())
	reject_agent.send("DELEGATE again.")
	await reject_agent.turn_finished
	await get_tree().process_frame
	_check(sub_asked == ["call_d1/call_s2"], "sub-agent approval ids: %s" % str(sub_asked))
	_check(not reject_agent.is_busy() and not FileAccess.file_exists(TEST_DIR + "/sub.gd"), "stopping did not stop the sub-agent")
	for connection in reject_agent.approval_requested.get_connections():
		reject_agent.approval_requested.disconnect(connection["callable"])
	reject_agent.config_override["auto_approve"] = true
	# With sub-agents turned off the tool is not offered.
	reject_agent.config_override["subagents"] = false
	reject_agent.reset()
	reject_agent.send("DELEGATE once more.")
	await reject_agent.turn_finished
	_check("\"mainCouldDelegate\":false" in await _mock_get(base_url, "/stats"), "run_subagent was offered with sub-agents off")
	reject_agent.config_override["subagents"] = true

	# --- Pictures attached by the user --------------------------------------
	_section("Pictures attached by the user")
	await _mock_reset(base_url)
	reject_agent.reset()
	_errors.clear()
	var attached := Image.create_empty(40, 40, false, Image.FORMAT_RGB8)
	attached.fill(Color.RED)
	reject_agent.config_override["mode"] = "ask"
	reject_agent.send("What is in this picture?", [Tools.encode_user_image(attached)["jpeg"]])
	await reject_agent.turn_finished
	reject_agent.config_override["mode"] = "agent"
	var with_picture: Dictionary = reject_agent.get_history()[0]
	_check(_errors.is_empty() and typeof(with_picture["content"]) == TYPE_ARRAY and with_picture["content"].size() == 2, "a message with a picture failed: %s" % str(_errors))
	_check(Agent.visible_text(with_picture["content"]) == "What is in this picture?", "visible text of a message with a picture: %s" % Agent.visible_text(with_picture["content"]))
	_check(not "\"images\":0" in await _mock_get(base_url, "/stats"), "the mock did not get the picture")

	# --- A temporary server error is retried -------------------------------
	_section("A temporary server error is retried")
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
	_section("A bad key")
	reject_agent.reset()
	_errors.clear()
	reject_agent.config_override["api_key"] = "wrong"
	reject_agent.send("Hello")
	await reject_agent.turn_finished
	_check(_errors.size() == 1 and "HTTP 401: invalid api key" in _errors[0], "bad key error: %s" % str(_errors))

	# --- Nobody listening ---------------------------------------------------
	_section("Nobody listening")
	_errors.clear()
	reject_agent.reset()
	reject_agent.config_override["base_url"] = "http://127.0.0.1:1/v1"
	reject_agent.send("Hello")
	await reject_agent.turn_finished
	_check(_errors.size() == 1 and "connect" in _errors[0].to_lower(), "connection failure error: %s" % str(_errors))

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


## Marks where the test is, so a slow or stuck part is easy to find.
func _section(title: String) -> void:
	print("[%6.1fs] %s" % [Time.get_ticks_msec() / 1000.0, title])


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


func _wipe(folder: String = TEST_DIR) -> void:
	if not folder.begins_with(TEST_DIR) or not DirAccess.dir_exists_absolute(folder):
		return
	for sub in DirAccess.get_directories_at(folder):
		_wipe(folder.path_join(sub))
	for file in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(file))
	DirAccess.remove_absolute(folder)
