@tool
extends VBoxContainer
## The Maxwell dock: conversation, model picker, approvals and settings.

const Agent := preload("res://addons/maxwell/core/agent.gd")
const Settings := preload("res://addons/maxwell/core/settings.gd")
const Tools := preload("res://addons/maxwell/core/tools.gd")
const Markdown := preload("res://addons/maxwell/ui/markdown.gd")

const QUOTA_PATH := "/backend/account/token_plan/remains_percent"
const KEY_URL := "https://platform.minimax.io/"

var _agent: Node
var _quota_request: HTTPRequest

var _model_picker: OptionButton
var _effort_picker: OptionButton
var _context_picker: OptionButton
var _compact_button: Button
var _mode_picker: OptionButton
var _activity: Label
var _web_search_check: CheckBox
var _revert_button: Button
var _history_button: MenuButton
var _key_prompt: Control
var _key_prompt_edit: LineEdit
## Id of the conversation on screen; also its file name on disk.
var _chat_id := ""
var _scroll: ScrollContainer
var _log: VBoxContainer
var _status: Label
var _input: TextEdit
var _send: Button
var _settings_dialog: AcceptDialog

var _key_edit: LineEdit
var _endpoint_picker: OptionButton
var _custom_url_edit: LineEdit
var _custom_model_edit: LineEdit
var _auto_approve_check: CheckBox
var _max_tokens_spin: SpinBox

var _scale := 1.0
var _accent := Color(0.4, 0.7, 1.0)
var _dim := Color(1, 1, 1, 0.55)
var _error_color := Color(1.0, 0.45, 0.4)
var _success_color := Color(0.45, 0.9, 0.55)

# Widgets of the response being streamed.
var _answer_label: RichTextLabel
var _answer_text := ""
var _answer_dirty := false
var _thinking_button: Button
var _thinking_label: Label
var _thinking_text := ""
var _thinking_dirty := false

# call_id -> {"button": Button, "result": Label, "approval": Control, "summary": String}
var _tool_rows := {}
var _stick_to_bottom := true
var _last_usage := {}
var _quota_text := ""
var _compacting_note: Label


func _ready() -> void:
	_scale = EditorInterface.get_editor_scale()
	var editor_theme := EditorInterface.get_editor_theme()
	if editor_theme:
		if editor_theme.has_color("accent_color", "Editor"):
			_accent = editor_theme.get_color("accent_color", "Editor")
		if editor_theme.has_color("error_color", "Editor"):
			_error_color = editor_theme.get_color("error_color", "Editor")
		if editor_theme.has_color("success_color", "Editor"):
			_success_color = editor_theme.get_color("success_color", "Editor")

	_agent = Agent.new()
	add_child(_agent)
	_agent.reasoning_delta.connect(_on_reasoning_delta)
	_agent.content_delta.connect(_on_content_delta)
	_agent.message_finished.connect(_on_message_finished)
	_agent.tool_started.connect(_on_tool_started)
	_agent.tool_finished.connect(_on_tool_finished)
	_agent.approval_requested.connect(_on_approval_requested)
	_agent.usage_updated.connect(_on_usage_updated)
	_agent.turn_finished.connect(_on_turn_finished)
	_agent.failed.connect(_on_failed)
	_agent.compaction_started.connect(_on_compaction_started)
	_agent.compaction_finished.connect(_on_compaction_finished)
	_agent.activity_changed.connect(_on_activity_changed)
	# Save after every step, not only at the end of a turn, so closing the
	# editor in the middle of a task does not lose the conversation.
	_agent.message_finished.connect(func(_message: Dictionary) -> void: _save_chat())
	_agent.tool_finished.connect(func(_id: String, _tool: String, _result: String) -> void: _save_chat())

	_quota_request = HTTPRequest.new()
	_quota_request.timeout = 15.0
	add_child(_quota_request)
	_quota_request.request_completed.connect(_on_quota_completed)

	_build_ui()
	_build_settings_dialog()
	_refresh_pickers()
	_migrate_single_chat()
	var chats := _list_chats()
	if chats.is_empty() or not _load_chat(chats[0]["id"]):
		_chat_id = _new_chat_id()
		_show_welcome()
	_update_status()
	_refresh_quota()


func _process(_delta: float) -> void:
	if _answer_dirty and _answer_label:
		_answer_label.text = Markdown.to_bbcode(_answer_text, _accent)
		_answer_dirty = false
	if _thinking_dirty and _thinking_label:
		_thinking_label.text = _thinking_text
		_thinking_dirty = false


# --- Layout -----------------------------------------------------------------

func _build_ui() -> void:
	custom_minimum_size = Vector2(260, 300) * _scale

	var header := HBoxContainer.new()
	add_child(header)

	_model_picker = OptionButton.new()
	_model_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_model_picker.clip_text = true
	_model_picker.tooltip_text = "Model"
	_model_picker.item_selected.connect(_on_model_selected)
	header.add_child(_model_picker)

	_effort_picker = OptionButton.new()
	_effort_picker.tooltip_text = "Reasoning effort. Higher is smarter but slower and uses more of your quota.\n\"none\" turns thinking off and only applies to DeepSeek; MiniMax models use \"low\" instead."
	for effort in Settings.EFFORTS:
		_effort_picker.add_item(effort)
	_effort_picker.item_selected.connect(_on_effort_selected)
	header.add_child(_effort_picker)

	_context_picker = OptionButton.new()
	_context_picker.tooltip_text = "Context budget: how much of the conversation the model is sent.\nWhen the conversation gets close to it, Maxwell compacts the older part into a summary.\nA smaller budget is cheaper and faster; a larger one remembers more detail."
	_context_picker.item_selected.connect(_on_context_selected)
	header.add_child(_context_picker)

	_history_button = MenuButton.new()
	_history_button.flat = false
	_history_button.tooltip_text = "Previous chats in this project"
	_set_icon(_history_button, "History", "Chats")
	_history_button.about_to_popup.connect(_fill_history_menu)
	_history_button.get_popup().id_pressed.connect(_on_history_item)
	header.add_child(_history_button)

	var new_chat := Button.new()
	new_chat.tooltip_text = "New chat. The current one stays in the history."
	_set_icon(new_chat, "New", "New")
	new_chat.pressed.connect(_on_new_chat)
	header.add_child(new_chat)

	var settings := Button.new()
	settings.tooltip_text = "Maxwell settings"
	_set_icon(settings, "Tools", "Settings")
	settings.pressed.connect(_open_settings)
	header.add_child(settings)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	var bar := _scroll.get_v_scroll_bar()
	bar.changed.connect(_on_scroll_range_changed)
	bar.value_changed.connect(_on_scroll_value_changed)

	_log = VBoxContainer.new()
	_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log.add_theme_constant_override("separation", int(8 * _scale))
	_scroll.add_child(_log)

	var status_row := HBoxContainer.new()
	add_child(status_row)

	_status = Label.new()
	_status.add_theme_color_override("font_color", _dim)
	_status.add_theme_font_size_override("font_size", int(11 * _scale))
	_status.clip_text = true
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_row.add_child(_status)

	_compact_button = Button.new()
	_compact_button.flat = true
	_compact_button.text = "Compact"
	_compact_button.tooltip_text = "Summarize the conversation so far to free up context."
	_compact_button.add_theme_font_size_override("font_size", int(11 * _scale))
	_compact_button.pressed.connect(_on_compact_pressed)
	status_row.add_child(_compact_button)

	_activity = Label.new()
	_activity.add_theme_color_override("font_color", _accent)
	_activity.add_theme_font_size_override("font_size", int(12 * _scale))
	_activity.clip_text = true
	_activity.visible = false
	add_child(_activity)

	var input_row := HBoxContainer.new()
	add_child(input_row)

	_input = TextEdit.new()
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.custom_minimum_size.y = 72 * _scale
	_input.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_input.placeholder_text = "Ask Maxwell to build, fix or explain something…\nEnter to send, Shift+Enter for a new line."
	_input.gui_input.connect(_on_input_gui_input)
	input_row.add_child(_input)

	var side := VBoxContainer.new()
	input_row.add_child(side)

	_mode_picker = OptionButton.new()
	_mode_picker.add_item("Agent")
	_mode_picker.add_item("Ask")
	_mode_picker.tooltip_text = "Agent: Maxwell can change your project (asking first unless you turned approvals off).\nAsk: read-only. It can look at the project and answer, but not change anything."
	_mode_picker.item_selected.connect(_on_mode_selected)
	side.add_child(_mode_picker)

	_send = Button.new()
	_send.text = "Send"
	_send.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_send.pressed.connect(_on_send_pressed)
	side.add_child(_send)


func _set_icon(button: Button, icon_name: String, fallback_text: String) -> void:
	var editor_theme := EditorInterface.get_editor_theme()
	if editor_theme and editor_theme.has_icon(icon_name, "EditorIcons"):
		button.icon = editor_theme.get_icon(icon_name, "EditorIcons")
	else:
		button.text = fallback_text


func _build_settings_dialog() -> void:
	_settings_dialog = AcceptDialog.new()
	_settings_dialog.title = "Maxwell Settings"
	_settings_dialog.ok_button_text = "Save"
	_settings_dialog.add_cancel_button("Cancel")
	_settings_dialog.confirmed.connect(_save_settings)
	add_child(_settings_dialog)

	var box := VBoxContainer.new()
	box.custom_minimum_size.x = 460 * _scale
	_settings_dialog.add_child(box)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", int(12 * _scale))
	grid.add_theme_constant_override("v_separation", int(8 * _scale))
	box.add_child(grid)

	grid.add_child(_caption("MiniMax API key"))
	_key_edit = LineEdit.new()
	_key_edit.secret = true
	_key_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_key_edit.placeholder_text = "Pay-as-you-go or M Plan key"
	grid.add_child(_key_edit)

	grid.add_child(_caption("Endpoint"))
	_endpoint_picker = OptionButton.new()
	_endpoint_picker.add_item("Global (api.minimax.io)")
	_endpoint_picker.add_item("US (api-us.minimax.io) — pay-as-you-go keys only")
	_endpoint_picker.add_item("Custom")
	_endpoint_picker.item_selected.connect(func(_index: int) -> void: _update_custom_url_state())
	grid.add_child(_endpoint_picker)

	grid.add_child(_caption("Custom base URL"))
	_custom_url_edit = LineEdit.new()
	_custom_url_edit.placeholder_text = "https://…/v1"
	grid.add_child(_custom_url_edit)

	grid.add_child(_caption("Extra model ID"))
	_custom_model_edit = LineEdit.new()
	_custom_model_edit.placeholder_text = "Optional. Adds a model to the picker."
	grid.add_child(_custom_model_edit)

	grid.add_child(_caption("Max output tokens"))
	_max_tokens_spin = SpinBox.new()
	_max_tokens_spin.min_value = 0
	_max_tokens_spin.max_value = 512000
	_max_tokens_spin.step = 1024
	_max_tokens_spin.tooltip_text = "0 uses the model's default. Thinking tokens count toward this limit."
	grid.add_child(_max_tokens_spin)

	grid.add_child(_caption("Web search"))
	_web_search_check = CheckBox.new()
	_web_search_check.text = "Let Maxwell search the web (needs an M Plan key)"
	grid.add_child(_web_search_check)

	grid.add_child(_caption("Approvals"))
	_auto_approve_check = CheckBox.new()
	_auto_approve_check.text = "Let Maxwell change files and scenes without asking"
	grid.add_child(_auto_approve_check)

	# A wrapping label with no width of its own asks for one word per line,
	# which makes the dialog as tall as the screen. Give it a width.
	var note := Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size.x = 460 * _scale
	note.add_theme_color_override("font_color", _dim)
	note.text = "The key is saved in your editor settings on this computer, never inside the project. It is only sent to the endpoint above. You can also set the MINIMAX_API_KEY environment variable instead."
	box.add_child(note)

	var link := LinkButton.new()
	link.text = "Get an API key or an M Plan subscription at platform.minimax.io"
	link.uri = KEY_URL
	box.add_child(link)


func _caption(text: String) -> Label:
	var label := Label.new()
	label.text = text
	return label


func _update_custom_url_state() -> void:
	_custom_url_edit.editable = _endpoint_picker.selected == 2


func _open_settings() -> void:
	_key_edit.text = str(Settings.get_value("api_key"))
	var base_url := str(Settings.get_value("base_url"))
	if base_url == Settings.BASE_URL_GLOBAL:
		_endpoint_picker.select(0)
		_custom_url_edit.text = ""
	elif base_url == Settings.BASE_URL_US:
		_endpoint_picker.select(1)
		_custom_url_edit.text = ""
	else:
		_endpoint_picker.select(2)
		_custom_url_edit.text = base_url
	_update_custom_url_state()
	_custom_model_edit.text = str(Settings.get_value("custom_model"))
	_max_tokens_spin.value = int(Settings.get_value("max_output_tokens"))
	_auto_approve_check.button_pressed = bool(Settings.get_value("auto_approve"))
	_web_search_check.button_pressed = bool(Settings.get_value("web_search"))
	# Start from the smallest size that fits, so it never opens oversized.
	_settings_dialog.reset_size()
	_settings_dialog.popup_centered(Vector2i(int(500 * _scale), 0))


func _save_settings() -> void:
	Settings.set_value("api_key", _key_edit.text.strip_edges())
	var base_url := Settings.BASE_URL_GLOBAL
	if _endpoint_picker.selected == 1:
		base_url = Settings.BASE_URL_US
	elif _endpoint_picker.selected == 2 and not _custom_url_edit.text.strip_edges().is_empty():
		base_url = _custom_url_edit.text.strip_edges().trim_suffix("/")
	Settings.set_value("base_url", base_url)
	Settings.set_value("custom_model", _custom_model_edit.text.strip_edges())
	Settings.set_value("max_output_tokens", int(_max_tokens_spin.value))
	Settings.set_value("auto_approve", _auto_approve_check.button_pressed)
	Settings.set_value("web_search", _web_search_check.button_pressed)
	_refresh_pickers()
	_refresh_quota()
	if not _agent.has_history():
		_clear_log()
		_show_welcome()
	elif not Settings.get_api_key().is_empty():
		_remove_key_prompt()


# --- Pickers ----------------------------------------------------------------

func _refresh_pickers() -> void:
	_model_picker.clear()
	var current := str(Settings.get_value("model"))
	var custom := str(Settings.get_value("custom_model"))
	var ids: Array[String] = []
	for model in Settings.MODELS:
		_model_picker.add_item(model["label"])
		_model_picker.set_item_metadata(_model_picker.item_count - 1, model["id"])
		ids.append(model["id"])
	for extra in [custom, current]:
		if not extra.is_empty() and not extra in ids:
			_model_picker.add_item(extra)
			_model_picker.set_item_metadata(_model_picker.item_count - 1, extra)
			ids.append(extra)
	_model_picker.select(maxi(ids.find(current), 0))
	_effort_picker.select(maxi(Settings.EFFORTS.find(str(Settings.get_value("reasoning_effort"))), 0))
	_mode_picker.select(1 if str(Settings.get_value("mode")) == "ask" else 0)
	_refresh_context_picker()


func _on_mode_selected(index: int) -> void:
	Settings.set_value("mode", "ask" if index == 1 else "agent")


func _on_activity_changed(text: String) -> void:
	_activity.text = text
	_activity.visible = not text.is_empty()


## Offers the context sizes the selected model accepts.
func _refresh_context_picker() -> void:
	var limit := Settings.model_context(str(Settings.get_value("model")))
	var budget := Settings.context_budget(str(Settings.get_value("model")))
	_context_picker.clear()
	var selected := 0
	for size in Settings.CONTEXT_SIZES:
		if size > limit:
			continue
		_context_picker.add_item(_compact(size))
		_context_picker.set_item_metadata(_context_picker.item_count - 1, size)
		if size <= budget:
			selected = _context_picker.item_count - 1
	_context_picker.select(selected)


func _on_model_selected(index: int) -> void:
	Settings.set_value("model", str(_model_picker.get_item_metadata(index)))
	_refresh_context_picker()
	_update_status()


func _on_context_selected(index: int) -> void:
	Settings.set_value("context_window", int(_context_picker.get_item_metadata(index)))
	_update_status()


func _on_effort_selected(index: int) -> void:
	Settings.set_value("reasoning_effort", Settings.EFFORTS[index])


# --- Conversation -----------------------------------------------------------

func _show_welcome() -> void:
	if not _agent.has_api_key():
		_show_key_prompt()
	else:
		_add_note("Maxwell is ready. It can read and edit your scripts and scenes, look up the class reference and run the project. Changes are shown to you for approval first.", _dim)


## Starts an empty conversation. The one on screen is already saved and
## stays in the history.
func _on_new_chat() -> void:
	_start_blank_chat()
	_show_welcome()


func _start_blank_chat() -> void:
	_agent.reset()
	_agent.session_allowed.clear()
	Tools.begin_checkpoint()
	_revert_button = null
	_chat_id = _new_chat_id()
	_clear_log()
	_last_usage = {}
	_update_status()
	_set_busy(false)


## Asks for the API key right in the chat, so a new user does not have to
## find the settings first.
func _show_key_prompt() -> void:
	if _key_prompt:
		return
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(_accent, 0.12)
	style.set_corner_radius_all(int(6 * _scale))
	style.set_content_margin_all(10 * _scale)
	panel.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", int(8 * _scale))
	panel.add_child(box)

	var intro := Label.new()
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.text = "Welcome to Maxwell. Paste your MiniMax API key to get started. A pay-as-you-go key or an M Plan key both work."
	box.add_child(intro)

	var row := HBoxContainer.new()
	box.add_child(row)
	_key_prompt_edit = LineEdit.new()
	_key_prompt_edit.secret = true
	_key_prompt_edit.placeholder_text = "MiniMax API key"
	_key_prompt_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_key_prompt_edit.text_submitted.connect(func(_text: String) -> void: _on_key_prompt_saved())
	row.add_child(_key_prompt_edit)
	var save := Button.new()
	save.text = "Save"
	save.pressed.connect(_on_key_prompt_saved)
	row.add_child(save)

	var hint := Label.new()
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", _dim)
	hint.add_theme_font_size_override("font_size", int(12 * _scale))
	hint.text = "It is saved in your editor settings on this computer, never inside the project."
	box.add_child(hint)
	var link := LinkButton.new()
	link.text = "Get a key at platform.minimax.io"
	link.uri = KEY_URL
	box.add_child(link)

	_key_prompt = panel
	_log.add_child(panel)


func _on_key_prompt_saved() -> void:
	var key := _key_prompt_edit.text.strip_edges()
	if key.is_empty():
		return
	Settings.set_value("api_key", key)
	_remove_key_prompt()
	_add_note("Key saved. Maxwell is ready: it can read and edit your scripts and scenes, look up the class reference and run the project. Changes are shown to you for approval first.", _dim)
	_refresh_quota()
	_input.grab_focus()


func _remove_key_prompt() -> void:
	if _key_prompt:
		_key_prompt.queue_free()
	_key_prompt = null
	_key_prompt_edit = null


func _clear_log() -> void:
	for child in _log.get_children():
		child.queue_free()
	_key_prompt = null
	_key_prompt_edit = null
	_tool_rows.clear()
	_end_stream_widgets()


func _on_input_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode in [KEY_ENTER, KEY_KP_ENTER] and not event.shift_pressed:
			_input.accept_event()
			if not _agent.is_busy():
				_submit()


func _on_send_pressed() -> void:
	if _agent.is_busy():
		_agent.stop()
	else:
		_submit()


func _submit() -> void:
	var text := _input.text.strip_edges()
	if text.is_empty():
		return
	if not _agent.has_api_key():
		# Keep what they typed; ask for the key first.
		_show_key_prompt()
		_key_prompt_edit.grab_focus()
		return
	_remove_key_prompt()
	_input.text = ""
	_add_user_message(text)
	_stick_to_bottom = true
	_set_busy(true)
	_agent.send(text)


func _set_busy(busy: bool) -> void:
	_send.text = "Stop" if busy else "Send"
	_model_picker.disabled = busy
	_effort_picker.disabled = busy
	_context_picker.disabled = busy
	_compact_button.disabled = busy
	_history_button.disabled = busy
	_mode_picker.disabled = busy
	if busy and _revert_button:
		# A new turn starts a new checkpoint; the old one can no longer be undone.
		_revert_button.queue_free()
		_revert_button = null


func _on_reasoning_delta(text: String) -> void:
	if _thinking_button == null:
		_thinking_button = Button.new()
		_thinking_button.flat = true
		_thinking_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_thinking_button.text = "Thinking…"
		_thinking_button.tooltip_text = "Click to show or hide the model's reasoning"
		_thinking_button.add_theme_color_override("font_color", _dim)
		_log.add_child(_thinking_button)
		_thinking_label = Label.new()
		_thinking_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_thinking_label.add_theme_color_override("font_color", _dim)
		_thinking_label.add_theme_font_size_override("font_size", int(12 * _scale))
		_thinking_label.visible = false
		_log.add_child(_thinking_label)
		var label := _thinking_label
		var button := _thinking_button
		_set_fold_arrow(button, false)
		_thinking_button.pressed.connect(func() -> void:
			label.visible = not label.visible
			_set_fold_arrow(button, label.visible))
		_thinking_text = ""
	_thinking_text += text
	_thinking_dirty = true


func _on_content_delta(text: String) -> void:
	if _answer_label == null:
		_answer_label = _make_rich_label()
		_log.add_child(_answer_label)
		_answer_text = ""
	_answer_text += text
	_answer_dirty = true


func _on_message_finished(_message: Dictionary) -> void:
	if _answer_label:
		_answer_label.text = Markdown.to_bbcode(_answer_text.strip_edges(), _accent)
	if _thinking_button:
		_thinking_button.text = "Thought for a moment"
		_thinking_label.text = _thinking_text.strip_edges()
	_end_stream_widgets()


## Puts the tree-style arrow on a row that can be unfolded: pointing right
## when closed, down when open.
func _set_fold_arrow(button: Button, open: bool) -> void:
	var editor_theme := EditorInterface.get_editor_theme()
	var icon_name := "GuiTreeArrowDown" if open else "GuiTreeArrowRight"
	if editor_theme and editor_theme.has_icon(icon_name, "EditorIcons"):
		button.icon = editor_theme.get_icon(icon_name, "EditorIcons")
		button.add_theme_color_override("icon_normal_color", _dim)
	else:
		var caption := button.text.trim_prefix("▾ ").trim_prefix("▸ ")
		button.text = ("▾ " if open else "▸ ") + caption


func _end_stream_widgets() -> void:
	_answer_label = null
	_answer_text = ""
	_answer_dirty = false
	_thinking_button = null
	_thinking_label = null
	_thinking_text = ""
	_thinking_dirty = false


func _on_tool_started(call_id: String, tool_name: String, args: Dictionary) -> void:
	var summary := Tools.summarize(tool_name, args)
	var box := VBoxContainer.new()
	_log.add_child(box)

	var button := Button.new()
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.clip_text = true
	button.text = "…  " + summary
	button.tooltip_text = summary
	button.add_theme_color_override("font_color", _dim)
	box.add_child(button)

	var result := Label.new()
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	result.add_theme_color_override("font_color", _dim)
	result.add_theme_font_size_override("font_size", int(12 * _scale))
	result.visible = false
	box.add_child(result)
	button.pressed.connect(func() -> void: result.visible = not result.visible and not result.text.is_empty())

	_tool_rows[call_id] = {"box": box, "button": button, "result": result, "approval": null, "summary": summary}


func _on_approval_requested(call_id: String, tool_name: String, args: Dictionary) -> void:
	if not _tool_rows.has(call_id):
		_agent.resolve_approval(false)
		return
	var row: Dictionary = _tool_rows[call_id]
	row["button"].text = "?  " + row["summary"]
	row["button"].add_theme_color_override("font_color", _accent)

	var panel := VBoxContainer.new()
	row["box"].add_child(panel)
	row["approval"] = panel

	var preview := _approval_preview(tool_name, args)
	if not preview.is_empty():
		var preview_label := Label.new()
		preview_label.text = preview
		preview_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		preview_label.max_lines_visible = 14
		preview_label.add_theme_font_size_override("font_size", int(12 * _scale))
		var editor_theme := EditorInterface.get_editor_theme()
		if editor_theme and editor_theme.has_font("source", "EditorFonts"):
			preview_label.add_theme_font_override("font", editor_theme.get_font("source", "EditorFonts"))
		panel.add_child(preview_label)

	# A flow container, so the buttons wrap onto a second line in a narrow dock.
	var buttons := HFlowContainer.new()
	panel.add_child(buttons)
	var allow := Button.new()
	allow.text = "Allow"
	allow.pressed.connect(func() -> void: _agent.resolve_approval(true))
	buttons.add_child(allow)
	var always := Button.new()
	always.text = "Always allow %s" % tool_name
	always.tooltip_text = "Stop asking for this tool until you start a new chat."
	always.pressed.connect(func() -> void:
		_agent.session_allowed[tool_name] = true
		_agent.resolve_approval(true))
	buttons.add_child(always)
	var allow_all := Button.new()
	allow_all.text = "Allow all actions"
	allow_all.tooltip_text = "Let Maxwell make any change without asking, until you start a new chat.\nTo make this permanent, turn approvals off in the settings."
	allow_all.pressed.connect(func() -> void:
		_agent.session_allowed[_agent.ALLOW_ALL] = true
		_agent.resolve_approval(true))
	buttons.add_child(allow_all)
	var reject := Button.new()
	reject.text = "Reject"
	reject.pressed.connect(func() -> void: _agent.resolve_approval(false))
	buttons.add_child(reject)


## What the user is being asked to approve, in enough detail to decide.
func _approval_preview(tool_name: String, args: Dictionary) -> String:
	match tool_name:
		"write_file":
			return str(args.get("content", "")).replace("\t", "    ")
		"edit_file":
			var lines: Array[String] = []
			for line in str(args.get("old_text", "")).split("\n"):
				lines.append("- " + line)
			for line in str(args.get("new_text", "")).split("\n"):
				lines.append("+ " + line)
			return "\n".join(lines).replace("\t", "    ")
	return ""


func _on_tool_finished(call_id: String, _tool_name: String, result: String) -> void:
	if not _tool_rows.has(call_id):
		return
	var row: Dictionary = _tool_rows[call_id]
	if row["approval"]:
		row["approval"].queue_free()
		row["approval"] = null
	var failed := result.begins_with("Error") or result.begins_with("The user rejected") or " WARNING:" in result
	row["button"].text = ("✗  " if failed else "✓  ") + row["summary"]
	row["button"].add_theme_color_override("font_color", _error_color if failed else _dim)
	row["result"].text = result if result.length() <= 1500 else result.left(1500) + "…"
	row["result"].visible = failed


func _on_usage_updated(usage: Dictionary) -> void:
	_last_usage = usage
	_update_status()


func _on_compact_pressed() -> void:
	if _agent.is_busy() or not _agent.has_history():
		return
	_set_busy(true)
	_agent.compact()


func _on_compaction_started() -> void:
	_end_stream_widgets()
	_compacting_note = _add_note("Compacting the conversation to free up context…", _dim)


func _on_compaction_finished(succeeded: bool) -> void:
	if _compacting_note:
		if succeeded:
			_compacting_note.text = "The earlier conversation was compacted into a summary. Maxwell keeps the important details, but not every message."
		else:
			_compacting_note.queue_free()
		_compacting_note = null
	_update_status()


func _on_failed(error: String) -> void:
	_end_stream_widgets()
	_add_note(error, _error_color)


func _on_turn_finished() -> void:
	for call_id in _tool_rows:
		var row: Dictionary = _tool_rows[call_id]
		if row["approval"]:
			row["approval"].queue_free()
			row["approval"] = null
		if row["button"].text.begins_with("?") or row["button"].text.begins_with("…"):
			row["button"].text = "–  " + row["summary"]
			row["button"].add_theme_color_override("font_color", _dim)
	_end_stream_widgets()
	_set_busy(false)
	_offer_revert()
	_update_status()
	_save_chat()
	_refresh_quota()


## After a turn that changed files, offers to put them back as they were.
func _offer_revert() -> void:
	var files := Tools.checkpoint_files()
	if files.is_empty():
		return
	_revert_button = Button.new()
	_revert_button.flat = true
	_revert_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_revert_button.text = "↶  Revert file changes (%d file%s)" % [files.size(), "" if files.size() == 1 else "s"]
	_revert_button.tooltip_text = "Put these files back the way they were before this turn:\n%s\n\nScene edits (nodes, properties) are undone with Ctrl+Z instead." % "\n".join(files)
	_revert_button.add_theme_color_override("font_color", _dim)
	_revert_button.pressed.connect(_on_revert_pressed)
	_log.add_child(_revert_button)


func _on_revert_pressed() -> void:
	if _agent.is_busy():
		return
	var reverted := Tools.revert_checkpoint()
	if _revert_button:
		_revert_button.queue_free()
		_revert_button = null
	if reverted.is_empty():
		return
	_agent.add_note("Note from the editor: the user reverted the file changes of your previous turn, so these files are back to how they were before it (files it created are gone): %s." % ", ".join(reverted))
	_add_note("Reverted %d file%s: %s" % [reverted.size(), "" if reverted.size() == 1 else "s", ", ".join(reverted)], _dim)


# --- Message widgets --------------------------------------------------------

func _make_rich_label() -> RichTextLabel:
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.selection_enabled = true
	label.context_menu_enabled = true
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	var editor_theme := EditorInterface.get_editor_theme()
	if editor_theme and editor_theme.has_font("source", "EditorFonts"):
		label.add_theme_font_override("mono_font", editor_theme.get_font("source", "EditorFonts"))
	label.meta_clicked.connect(func(meta: Variant) -> void: OS.shell_open(str(meta)))
	return label


func _add_user_message(text: String) -> void:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(_accent, 0.16)
	style.set_corner_radius_all(int(6 * _scale))
	style.set_content_margin_all(8 * _scale)
	panel.add_theme_stylebox_override("panel", style)
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(label)
	_log.add_child(panel)


func _add_note(text: String, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", color)
	_log.add_child(label)
	return label


func _on_scroll_range_changed() -> void:
	if _stick_to_bottom:
		var bar := _scroll.get_v_scroll_bar()
		_scroll.scroll_vertical = int(bar.max_value)


func _on_scroll_value_changed(value: float) -> void:
	var bar := _scroll.get_v_scroll_bar()
	_stick_to_bottom = value >= bar.max_value - bar.page - 24.0 * _scale


# --- Status line and M Plan quota -------------------------------------------

func _update_status() -> void:
	var parts: Array[String] = []
	var tips: Array[String] = []
	var used: int = _agent.context_tokens()
	var budget := Settings.context_budget(str(Settings.get_value("model")))
	if used > 0:
		parts.append("Context %s / %s (%d%%)" % [_compact(used), _compact(budget), roundi(100.0 * used / maxi(budget, 1))])
		tips.append("Context: %d of %d tokens. Compacts automatically at %d%%." % [used, budget, int(Settings.COMPACT_AT * 100)])
	var prompt := int(_last_usage.get("prompt_tokens", 0))
	if prompt > 0:
		var details: Variant = _last_usage.get("prompt_tokens_details")
		var cached := int(details.get("cached_tokens", 0)) if typeof(details) == TYPE_DICTIONARY else 0
		parts.append("cache %d%%" % roundi(100.0 * cached / prompt))
		tips.append("Cache hit: %d of the %d input tokens of the last request were read from the prompt cache, which is cheaper and faster." % [cached, prompt])
		tips.append("Last reply: %d output tokens." % int(_last_usage.get("completion_tokens", 0)))
	if not _quota_text.is_empty():
		parts.append(_quota_text)
	_status.text = "  ·  ".join(parts)
	_status.tooltip_text = "\n".join(tips)
	_compact_button.visible = _agent.has_history()


static func _compact(value: int) -> String:
	if value >= 1000000:
		return ("%dM" % (value / 1000000)) if value % 1000000 == 0 else "%.1fM" % (value / 1000000.0)
	if value >= 1000:
		return ("%dk" % (value / 1000)) if value % 1000 == 0 else "%.1fk" % (value / 1000.0)
	return str(value)


## Asks MiniMax how much of the M Plan allowance is used. Pay-as-you-go keys
## get an error back, in which case the quota is simply not shown.
func _refresh_quota() -> void:
	var key := Settings.get_api_key()
	var base_url := str(Settings.get_value("base_url"))
	var scheme_end := base_url.find("://")
	if key.is_empty() or scheme_end == -1:
		_quota_text = ""
		_update_status()
		return
	if _quota_request.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	var path_start := base_url.find("/", scheme_end + 3)
	var origin := base_url if path_start == -1 else base_url.substr(0, path_start)
	_quota_request.request(origin + QUOTA_PATH, PackedStringArray(["Authorization: Bearer " + key]))


func _on_quota_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_quota_text = ""
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
		if typeof(parsed) == TYPE_DICTIONARY and typeof(parsed.get("model_remains")) == TYPE_ARRAY:
			var base: Variant = parsed.get("base_resp")
			var ok := typeof(base) != TYPE_DICTIONARY or int(base.get("status_code", 0)) == 0
			if ok and not parsed["model_remains"].is_empty():
				_quota_text = _format_quota(parsed["model_remains"][0])
	_update_status()


static func _format_quota(entry: Dictionary) -> String:
	if int(entry.get("current_interval_status", 1)) == 3:
		return "M Plan: no limit"
	var text := "M Plan: %s used" % str(entry.get("current_interval_used_percent", "?"))
	var remains_ms := int(entry.get("remains_time", 0))
	if remains_ms > 0:
		var minutes := remains_ms / 60000
		text += " (resets in %s)" % ("%dh %dm" % [minutes / 60, minutes % 60] if minutes >= 60 else "%dm" % maxi(minutes, 1))
	if entry.has("current_weekly_used_percent"):
		text += ", week %s" % str(entry["current_weekly_used_percent"])
	if int(entry.get("current_interval_status", 1)) == 2 or int(entry.get("current_weekly_status", 1)) == 2:
		text += " — quota exhausted"
	return text


# --- Saved conversations ----------------------------------------------------

const MAX_CHATS_LISTED := 40
const MENU_DELETE := 100000

## Chats are kept per project in the editor's own data folder (.godot), one
## file each, so they survive an editor restart and stay out of version control.
static func _chats_dir() -> String:
	return EditorInterface.get_editor_paths().get_project_settings_dir().path_join("maxwell_chats")


static func _chat_file(id: String) -> String:
	return _chats_dir().path_join(id + ".json")


static func _new_chat_id() -> String:
	return "%d_%04d" % [int(Time.get_unix_time_from_system()), randi() % 10000]


## Versions before 0.4 kept a single chat in one file; bring it along.
static func _migrate_single_chat() -> void:
	var old := EditorInterface.get_editor_paths().get_project_settings_dir().path_join("maxwell_chat.json")
	if not FileAccess.file_exists(old):
		return
	DirAccess.make_dir_recursive_absolute(_chats_dir())
	DirAccess.rename_absolute(old, _chat_file(_new_chat_id()))


func _save_chat() -> void:
	if not _agent.has_history() or _chat_id.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(_chats_dir())
	var file := FileAccess.open(_chat_file(_chat_id), FileAccess.WRITE)
	if file == null:
		return
	# Screenshots are dropped from the saved copy to keep the file small.
	var messages: Array = _agent.get_history()
	var title := ""
	for message in messages:
		if typeof(message.get("content")) == TYPE_ARRAY:
			message["content"] = _agent.text_of(message["content"]).replace("[image]", "[a screenshot that is no longer available]")
		if title.is_empty() and message["role"] == "user":
			var text: String = _agent.visible_text(message["content"]).strip_edges()
			if not text.begins_with(_agent.SUMMARY_HEADER.strip_edges()):
				title = text.get_slice("\n", 0).left(60)
	file.store_string(JSON.stringify({
		"version": 2,
		"title": title if not title.is_empty() else "Untitled chat",
		"updated": int(Time.get_unix_time_from_system()),
		"messages": messages,
		"context_tokens": _agent.context_tokens(),
	}))
	file.close()


## Every saved chat as {id, title, updated}, most recent first.
static func _list_chats() -> Array:
	var chats: Array = []
	var dir := DirAccess.open(_chats_dir())
	if dir == null:
		return chats
	for file_name in dir.get_files():
		if file_name.get_extension() != "json":
			continue
		var path := _chats_dir().path_join(file_name)
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if typeof(parsed) != TYPE_DICTIONARY or typeof(parsed.get("messages")) != TYPE_ARRAY or parsed["messages"].is_empty():
			continue
		var updated := int(parsed.get("updated", 0))
		if updated == 0:
			updated = int(FileAccess.get_modified_time(path))
		chats.append({"id": file_name.get_basename(), "title": str(parsed.get("title", "Chat")), "updated": updated})
	chats.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["updated"] > b["updated"])
	return chats


func _fill_history_menu() -> void:
	var menu := _history_button.get_popup()
	menu.clear()
	var chats := _list_chats()
	if chats.is_empty():
		menu.add_item("No saved chats yet")
		menu.set_item_disabled(0, true)
		return
	for i in mini(chats.size(), MAX_CHATS_LISTED):
		var chat: Dictionary = chats[i]
		menu.add_radio_check_item("%s   ·   %s" % [chat["title"], _when(chat["updated"])], i)
		menu.set_item_metadata(i, chat["id"])
		menu.set_item_checked(i, chat["id"] == _chat_id)
	if _agent.has_history():
		menu.add_separator()
		menu.add_item("Delete the current chat", MENU_DELETE)


func _on_history_item(id: int) -> void:
	if _agent.is_busy():
		return
	var menu := _history_button.get_popup()
	if id == MENU_DELETE:
		var path := _chat_file(_chat_id)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		_on_new_chat()
		return
	var chat_id := str(menu.get_item_metadata(menu.get_item_index(id)))
	if chat_id == _chat_id:
		return
	if not _load_chat(chat_id):
		_add_note("That chat could not be opened.", _error_color)


static func _when(unix_time: int) -> String:
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var then := Time.get_datetime_dict_from_unix_time(unix_time + bias)
	var now := Time.get_datetime_dict_from_unix_time(int(Time.get_unix_time_from_system()) + bias)
	var clock := "%02d:%02d" % [then["hour"], then["minute"]]
	if then["year"] == now["year"] and then["month"] == now["month"] and then["day"] == now["day"]:
		return "today %s" % clock
	return "%04d-%02d-%02d %s" % [then["year"], then["month"], then["day"], clock]


## Opens a saved chat and draws it. Returns false if it could not be read,
## leaving the chat on screen untouched.
func _load_chat(chat_id: String) -> bool:
	var path := _chat_file(chat_id)
	if not FileAccess.file_exists(path):
		return false
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY or typeof(parsed.get("messages")) != TYPE_ARRAY or parsed["messages"].is_empty():
		return false
	var messages: Array = parsed["messages"]
	for message in messages:
		if typeof(message) != TYPE_DICTIONARY or not message.has("role"):
			return false

	_start_blank_chat()
	_chat_id = chat_id
	_agent.set_history(messages, int(parsed.get("context_tokens", 0)))
	for message in _agent.get_history():
		var content: String = _agent.visible_text(message.get("content")).strip_edges()
		match message["role"]:
			"user":
				if content.begins_with(_agent.SUMMARY_HEADER.strip_edges()):
					_add_note("The earlier conversation was compacted into a summary.", _dim)
				elif content.begins_with("[Screenshot"):
					pass  # The capture_view row above already shows it happened.
				else:
					_add_user_message(content)
			"assistant":
				if not content.is_empty():
					var label := _make_rich_label()
					label.text = Markdown.to_bbcode(content, _accent)
					_log.add_child(label)
				if typeof(message.get("tool_calls")) == TYPE_ARRAY:
					for call in message["tool_calls"]:
						var fn: Dictionary = call.get("function", {})
						var args: Variant = JSON.parse_string(str(fn.get("arguments", "{}")))
						_on_tool_started(str(call.get("id", "")), str(fn.get("name", "")), args if typeof(args) == TYPE_DICTIONARY else {})
			"tool":
				_on_tool_finished(str(message.get("tool_call_id", "")), "", content)
	_stick_to_bottom = true
	_update_status()
	return true
