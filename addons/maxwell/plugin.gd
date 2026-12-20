@tool
extends EditorPlugin

const ChatDock := preload("res://addons/maxwell/ui/chat_dock.gd")

var _dock: Control


func _enter_tree() -> void:
	_dock = ChatDock.new()
	_dock.name = "Maxwell"
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)


func _exit_tree() -> void:
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null
