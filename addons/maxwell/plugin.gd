@tool
extends EditorPlugin

const ChatDock := preload("res://addons/maxwell/ui/chat_dock.gd")

var _dock: Control
var _watcher: GameWatcher


## Tells the dock when a game started from the editor runs, stops on an error
## and ends.
class GameWatcher extends EditorDebuggerPlugin:
	var dock: Control

	func _setup_session(session_id: int) -> void:
		var session := get_session(session_id)
		session.started.connect(func() -> void:
			if is_instance_valid(dock):
				dock.on_game_started())
		session.stopped.connect(func() -> void:
			if is_instance_valid(dock):
				dock.on_game_stopped())
		# Breakpoints can be continued from; errors cannot.
		session.breaked.connect(func(can_continue: bool) -> void:
			if not can_continue and is_instance_valid(dock):
				dock.on_game_paused_by_error())


func _enter_tree() -> void:
	_dock = ChatDock.new()
	_dock.name = "Maxwell"
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)
	_watcher = GameWatcher.new()
	_watcher.dock = _dock
	add_debugger_plugin(_watcher)


func _exit_tree() -> void:
	if _watcher:
		remove_debugger_plugin(_watcher)
		_watcher = null
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null
