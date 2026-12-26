@tool
extends VBoxContainer
## The Maxwell dock: conversation, model picker, approvals and settings.

const Agent := preload("res://addons/maxwell/core/agent.gd")
const Settings := preload("res://addons/maxwell/core/settings.gd")
const Tools := preload("res://addons/maxwell/core/tools.gd")
const Markdown := preload("res://addons/maxwell/ui/markdown.gd")
const CodeView := preload("res://addons/maxwell/ui/code_view.gd")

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
var _subagents_check: CheckBox
var _subagent_model_picker: OptionButton
var _revert_button: Button
var _changes_card: Control
var _context_label: Label
## Rows of capture_view calls whose picture has not been shown yet, used
## when a saved chat is loaded.
var _capture_rows: Array[String] = []
var _loading := false
## The box consecutive tool rows are stacked in, so they sit close together.
var _tool_group: VBoxContainer
var _context_bar: ProgressBar
var _jump_button: Button
var _activity_icon: TextureRect
var _spinner: Array[Texture2D] = []
var _spinner_frame := -1
var _turn_started := 0
var _turn_actions := 0
## Pictures waiting to go with the next message, as JPEG data.
var _attachments: Array[PackedByteArray] = []
var _attachment_strip: HFlowContainer
var _attach_button: Button
## The notice about errors in the user's last run of the game.
var _error_card: PanelContainer
var _error_text: RichTextLabel
var _game_errors: Array = []
## Counts the runs of the game, to ignore a log read after a newer run began.
var _game_run := 0

const MAX_ATTACHMENTS := 4
const IMAGE_EXTENSIONS := ["png", "jpg", "jpeg", "webp", "bmp", "tga", "svg"]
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
	# The dock's texts are English only; without this the editor translates
	# the few words it happens to know ("Send", "Stop") and leaves the rest.
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_scale = EditorInterface.get_editor_scale()
	var editor_theme := EditorInterface.get_editor_theme()
	if editor_theme:
		for frame in range(1, 9):
			if editor_theme.has_icon("Progress%d" % frame, "EditorIcons"):
				_spinner.append(editor_theme.get_icon("Progress%d" % frame, "EditorIcons"))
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
	_agent.image_captured.connect(_on_image_captured)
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
		_render(_answer_label, _answer_text)
		_answer_dirty = false
	if _thinking_dirty and _thinking_label:
		_thinking_label.text = _thinking_text
		_thinking_dirty = false
	# Turn the spinners of whatever is still working.
	if not _spinner.is_empty() and _agent.is_busy():
		var frame := int(Time.get_ticks_msec() / 80) % _spinner.size()
		if frame != _spinner_frame:
			_spinner_frame = frame
			_activity_icon.texture = _spinner[frame]
			for call_id in _tool_rows:
				if _tool_rows[call_id]["state"] == "running":
					_tool_rows[call_id]["button"].icon = _spinner[frame]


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

	# The log fills a plain Control so a button can float over its corner.
	var log_area := Control.new()
	log_area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_area.clip_contents = true
	add_child(log_area)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	log_area.add_child(_scroll)
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_jump_button = Button.new()
	_set_icon(_jump_button, "MoveDown", "↓")
	_jump_button.tooltip_text = "Jump to the latest message"
	_jump_button.visible = false
	_jump_button.pressed.connect(func() -> void:
		_stick_to_bottom = true
		_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value))
	log_area.add_child(_jump_button)
	_jump_button.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_jump_button.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_jump_button.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_jump_button.offset_left = -18 * _scale
	_jump_button.offset_right = -18 * _scale
	_jump_button.offset_top = -8 * _scale
	_jump_button.offset_bottom = -8 * _scale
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

	# How full the context is, as a thin bar under the status line.
	_context_bar = ProgressBar.new()
	_context_bar.show_percentage = false
	_context_bar.custom_minimum_size.y = maxf(2.0, 3.0 * _scale)
	_context_bar.max_value = 1.0
	_context_bar.step = 0.001
	_context_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bar_back := StyleBoxFlat.new()
	bar_back.bg_color = Color(1, 1, 1, 0.07)
	_context_bar.add_theme_stylebox_override("background", bar_back)
	_context_bar.visible = false
	add_child(_context_bar)

	var activity_row := HBoxContainer.new()
	add_child(activity_row)
	_activity_icon = TextureRect.new()
	_activity_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	_activity_icon.modulate = _accent
	_activity_icon.visible = false
	activity_row.add_child(_activity_icon)
	_activity = Label.new()
	_activity.add_theme_color_override("font_color", _accent)
	_activity.add_theme_font_size_override("font_size", int(12 * _scale))
	_activity.clip_text = true
	_activity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_activity.visible = false
	activity_row.add_child(_activity)

	_build_error_card()

	var context_row := HBoxContainer.new()
	add_child(context_row)
	_context_label = Label.new()
	_context_label.add_theme_color_override("font_color", _dim)
	_context_label.add_theme_font_size_override("font_size", int(11 * _scale))
	_context_label.clip_text = true
	_context_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_context_label.mouse_filter = Control.MOUSE_FILTER_STOP
	_context_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	context_row.add_child(_context_label)
	_attach_button = Button.new()
	_attach_button.flat = true
	_attach_button.text = "Attach"
	_set_icon(_attach_button, "Image", "Attach")
	_attach_button.add_theme_font_size_override("font_size", int(11 * _scale))
	_attach_button.tooltip_text = "Attach pictures to your message.\nYou can also paste one with Ctrl+V, or drag files here from the FileSystem dock."
	_attach_button.pressed.connect(_on_attach_pressed)
	context_row.add_child(_attach_button)

	_attachment_strip = HFlowContainer.new()
	_attachment_strip.visible = false
	add_child(_attachment_strip)
	var context_timer := Timer.new()
	context_timer.wait_time = 0.5
	context_timer.autostart = true
	context_timer.timeout.connect(_update_context_label)
	add_child(context_timer)

	var input_row := HBoxContainer.new()
	add_child(input_row)

	_input = TextEdit.new()
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.custom_minimum_size.y = 72 * _scale
	_input.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_input.placeholder_text = "Ask Maxwell to build, fix or explain something…\nEnter to send, Shift+Enter for a new line."
	_input.gui_input.connect(_on_input_gui_input)
	_input.set_drag_forwarding(Callable(), _can_drop_on_input, _drop_on_input)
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

	grid.add_child(_caption("Sub-agents"))
	_subagents_check = CheckBox.new()
	_subagents_check.text = "Let Maxwell hand long tasks to a sub-agent"
	_subagents_check.tooltip_text = "A sub-agent works on one task with a context of its own and reports back,\nso long jobs do not fill up the main conversation."
	grid.add_child(_subagents_check)

	grid.add_child(_caption("Sub-agent model"))
	_subagent_model_picker = OptionButton.new()
	_subagent_model_picker.tooltip_text = "The model sub-agents run on. A fast one keeps delegated work quick and cheap."
	grid.add_child(_subagent_model_picker)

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
	_subagents_check.button_pressed = bool(Settings.get_value("subagents"))
	_subagent_model_picker.clear()
	var sub_model := str(Settings.get_value("subagent_model"))
	var sub_ids: Array[String] = []
	_subagent_model_picker.add_item("Same as the main model")
	sub_ids.append("")
	for entry in Settings.MODELS:
		_subagent_model_picker.add_item(str(entry["label"]))
		sub_ids.append(str(entry["id"]))
	var extra := str(Settings.get_value("custom_model")).strip_edges()
	for id: String in [extra, sub_model]:
		if not id.is_empty() and not id in sub_ids:
			_subagent_model_picker.add_item(id)
			sub_ids.append(id)
	_subagent_model_picker.set_meta("ids", sub_ids)
	_subagent_model_picker.select(maxi(sub_ids.find(sub_model), 0))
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
	Settings.set_value("subagents", _subagents_check.button_pressed)
	var sub_ids: Array = _subagent_model_picker.get_meta("ids", [""])
	Settings.set_value("subagent_model", str(sub_ids[clampi(_subagent_model_picker.selected, 0, sub_ids.size() - 1)]))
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
	_activity_icon.visible = _activity.visible and not _spinner.is_empty() and text != "Waiting for your approval"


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

const SUGGESTIONS := [
	"Explain how the open scene is built",
	"Review the open script and point out problems",
	"Run the project and fix any errors",
	"Add WASD movement to the selected node",
]


func _show_welcome() -> void:
	if not _agent.has_api_key():
		_show_key_prompt()
	else:
		_add_note("Maxwell is ready. It can read and edit your scripts and scenes, look up the class reference and run the project. Changes are shown to you for approval first.", _dim)
		var ideas := HFlowContainer.new()
		_log.add_child(ideas)
		for idea: String in SUGGESTIONS:
			var button := Button.new()
			button.text = idea
			button.tooltip_text = "Put this in the message box."
			button.add_theme_font_size_override("font_size", int(12 * _scale))
			button.pressed.connect(func() -> void:
				_input.text = idea
				_input.set_caret_column(idea.length())
				_input.grab_focus())
			ideas.add_child(button)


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
	_changes_card = null
	_capture_rows.clear()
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
	_tool_group = null
	_end_stream_widgets()


func _on_input_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		# A copied picture; text wins when the clipboard holds both.
		if event.is_action_pressed("ui_paste") and DisplayServer.clipboard_has_image() and DisplayServer.clipboard_get().is_empty():
			_input.accept_event()
			_attach_image(DisplayServer.clipboard_get_image())
			return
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
	if text.is_empty() and _attachments.is_empty():
		return
	if not _agent.has_api_key():
		# Keep what they typed; ask for the key first.
		_show_key_prompt()
		_key_prompt_edit.grab_focus()
		return
	_input.text = ""
	var images := _attachments.duplicate()
	_attachments.clear()
	_refresh_attachments()
	_send_message(text, images)


func _send_message(text: String, images: Array = []) -> void:
	_remove_key_prompt()
	_add_user_message(text, images)
	_stick_to_bottom = true
	_turn_started = Time.get_ticks_msec()
	_turn_actions = 0
	_set_busy(true)
	_agent.send(text, images)


# --- Pictures attached by the user ------------------------------------------

func _attach_image(image: Image) -> void:
	if _attachments.size() >= MAX_ATTACHMENTS:
		_toast("a message can carry up to %d pictures." % MAX_ATTACHMENTS)
		return
	var encoded := Tools.encode_user_image(image)
	if encoded.has("error"):
		_toast("that picture could not be attached: %s" % encoded["error"])
		return
	_attachments.append(encoded["jpeg"])
	_refresh_attachments()


func _attach_file(path: String) -> void:
	# Read from disk rather than as an imported resource, so it works for any
	# file and shows the picture as it was made.
	var image := Image.load_from_file(ProjectSettings.globalize_path(path))
	if image == null:
		_toast("%s could not be read as a picture." % path.get_file())
		return
	_attach_image(image)


func _refresh_attachments() -> void:
	for child in _attachment_strip.get_children():
		child.queue_free()
	for index in _attachments.size():
		var thumb := _make_thumbnail(_attachments[index], 56, "Click to enlarge.")
		if thumb == null:
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 0)
		row.add_child(thumb)
		var remove := Button.new()
		remove.flat = true
		remove.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_set_icon(remove, "Close", "x")
		remove.tooltip_text = "Do not send this picture"
		remove.pressed.connect(func() -> void:
			_attachments.remove_at(index)
			_refresh_attachments())
		row.add_child(remove)
		_attachment_strip.add_child(row)
	_attachment_strip.visible = not _attachments.is_empty()


## A clickable preview of a picture, `height` tall before editor scaling.
func _make_thumbnail(jpeg: PackedByteArray, height: float, tooltip: String) -> TextureButton:
	var image := Image.new()
	if image.load_jpg_from_buffer(jpeg) != OK:
		return null
	var texture := ImageTexture.create_from_image(image)
	var thumb := TextureButton.new()
	thumb.texture_normal = texture
	thumb.ignore_texture_size = true
	thumb.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT
	thumb.custom_minimum_size = Vector2(minf(height * image.get_width() / image.get_height(), 240.0), height) * _scale
	thumb.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	thumb.tooltip_text = tooltip
	thumb.pressed.connect(func() -> void: _show_image(texture, "Attached picture"))
	return thumb


func _on_attach_pressed() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.use_native_dialog = true
	dialog.title = "Attach Pictures"
	dialog.filters = PackedStringArray(["*." + ", *.".join(IMAGE_EXTENSIONS) + ";Pictures"])
	add_child(dialog)
	dialog.files_selected.connect(func(paths: PackedStringArray) -> void:
		for path in paths:
			_attach_file(path)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered_ratio(0.6)


func _can_drop_on_input(_at: Vector2, data: Variant) -> bool:
	return typeof(data) == TYPE_DICTIONARY and data.get("type", "") in ["files", "files_and_dirs"]


## Files dragged from the FileSystem dock: pictures are attached, anything
## else has its path written into the message.
func _drop_on_input(_at: Vector2, data: Variant) -> void:
	var paths: Array[String] = []
	for path: String in data.get("files", []):
		if path.get_extension().to_lower() in IMAGE_EXTENSIONS:
			_attach_file(path)
		else:
			paths.append(path)
	if not paths.is_empty():
		_input.insert_text_at_caret(" ".join(paths) + " ")
	_input.grab_focus()


# --- Errors in the user's own runs of the game ------------------------------

func _build_error_card() -> void:
	_error_card = PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(_error_color, 0.13)
	style.set_corner_radius_all(int(6 * _scale))
	style.set_content_margin_all(8 * _scale)
	_error_card.add_theme_stylebox_override("panel", style)
	_error_card.visible = false
	add_child(_error_card)
	var column := VBoxContainer.new()
	_error_card.add_child(column)
	_error_text = _make_rich_label()
	_error_text.add_theme_font_size_override("normal_font_size", int(13 * _scale))
	column.add_child(_error_text)
	var buttons := HFlowContainer.new()
	column.add_child(buttons)
	var fix := Button.new()
	fix.text = "Fix this error"
	fix.tooltip_text = "Send the error to Maxwell, with its script, line and call stack."
	fix.pressed.connect(_on_fix_error_pressed)
	buttons.add_child(fix)
	var dismiss := Button.new()
	dismiss.flat = true
	dismiss.text = "Dismiss"
	dismiss.pressed.connect(func() -> void: _error_card.visible = false)
	buttons.add_child(dismiss)


## The plugin calls these as the debugger session of a running game changes.
func on_game_started() -> void:
	_game_run += 1
	_game_errors = []
	_error_card.visible = false


## An error paused the game in the debugger. Its log is only written when it
## closes, so what went wrong is not known yet.
func on_game_paused_by_error() -> void:
	if _agent.is_busy() or Tools.game_log_path().is_empty():
		return
	_game_errors = []
	_error_text.text = "[b]The game is paused on an error.[/b]\nFixing it stops the game first."
	_error_card.visible = true


func on_game_stopped() -> void:
	# While Maxwell is working, the run is most likely its own test, and it
	# reads the output itself.
	if _agent.is_busy():
		_error_card.visible = false
		return
	await _read_game_errors()


## Reads the errors of the run that just ended and shows the notice.
func _read_game_errors() -> void:
	var run := _game_run
	await get_tree().create_timer(0.8).timeout
	if run != _game_run or _agent.is_busy():
		return
	var path := Tools.game_log_path()
	_game_errors = Tools.parse_game_errors(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else []
	_error_card.visible = not _game_errors.is_empty()
	if _game_errors.is_empty():
		return
	var first: Dictionary = _game_errors[0]
	var lines: Array[String] = ["[b]Error in the last run[/b]"]
	if _game_errors.size() > 1:
		lines[0] = "[b]%d errors in the last run[/b]" % _game_errors.size()
	lines.append(CodeView.escape(str(first["text"]).left(300)))
	if not str(first["path"]).is_empty():
		var place := "%s:%d" % [first["path"], first["line"]]
		lines.append("[url=%s]%s[/url]" % [place, place.trim_prefix("res://")])
	_error_text.text = "\n".join(lines)


func _on_fix_error_pressed() -> void:
	if _agent.is_busy():
		_toast("wait until the current turn is over.")
		return
	if not _agent.has_api_key():
		_show_key_prompt()
		_key_prompt_edit.grab_focus()
		return
	if EditorInterface.is_playing_scene():
		EditorInterface.stop_playing_scene()
	if _game_errors.is_empty():
		await _read_game_errors()
		if _game_errors.is_empty():
			_error_card.visible = false
			_toast("the game's log does not show an error in the project's files.")
			return
		if _agent.is_busy():
			return
	_error_card.visible = false
	_send_message(_error_report(_game_errors))


const MAX_ERRORS_SENT := 5

## The message that asks Maxwell to fix the errors of a run.
static func _error_report(errors: Array) -> String:
	var parts: Array[String] = ["Fix this error from the last run of the game:" if errors.size() == 1 else "Fix these errors from the last run of the game. Later ones may be caused by the first:"]
	for error: Dictionary in errors.slice(0, MAX_ERRORS_SENT):
		var block := str(error["block"]).left(2000)
		if int(error["count"]) > 1:
			block += "\n(logged %d times)" % error["count"]
		parts.append(block)
	if errors.size() > MAX_ERRORS_SENT:
		parts.append("(%d more errors not shown)" % (errors.size() - MAX_ERRORS_SENT))
	return "\n\n".join(parts)


func _set_busy(busy: bool) -> void:
	_send.text = "Stop" if busy else "Send"
	if busy:
		_send.add_theme_color_override("font_color", _error_color)
	else:
		_send.remove_theme_color_override("font_color")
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
		_changes_card = null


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
		_render(_answer_label, _answer_text.strip_edges())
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
	# Rows that follow one another share a box with no gaps between them.
	if not is_instance_valid(_tool_group) or _log.get_child_count() == 0 or _log.get_child(-1) != _tool_group:
		_tool_group = VBoxContainer.new()
		_tool_group.add_theme_constant_override("separation", 0)
		_log.add_child(_tool_group)
	var box := VBoxContainer.new()
	# What a sub-agent does is listed, indented, under the call that started it.
	var parent_id := call_id.get_slice(_agent.SUB_SEPARATOR, 0)
	if _agent.SUB_SEPARATOR in call_id and _tool_rows.has(parent_id):
		var parent_row: Dictionary = _tool_rows[parent_id]
		if parent_row.get("nested") == null:
			var indent := MarginContainer.new()
			indent.add_theme_constant_override("margin_left", int(18 * _scale))
			var nested := VBoxContainer.new()
			nested.add_theme_constant_override("separation", 0)
			indent.add_child(nested)
			parent_row["details"].add_child(indent)
			parent_row["nested"] = nested
		parent_row["nested"].add_child(box)
		parent_row["details"].visible = true
	else:
		_tool_group.add_child(box)
	if tool_name == "run_subagent" and not _loading:
		var sub_model := str(Settings.get_value("subagent_model"))
		if sub_model.is_empty():
			sub_model = str(Settings.get_value("model"))
		summary = summary.replace("sub-agent  ", "sub-agent (%s)  " % sub_model)
	if not _loading:
		_turn_actions += 1

	var line := HBoxContainer.new()
	box.add_child(line)
	var button := Button.new()
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.clip_text = true
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.text = summary
	button.tooltip_text = summary + "\nClick to show or hide the details."
	button.add_theme_font_size_override("font_size", int(13 * _scale))
	button.add_theme_constant_override("h_separation", int(6 * _scale))
	for state in ["normal", "pressed", "focus", "hover"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color(1, 1, 1, 0.06 if state == "hover" else 0.0)
		style.set_corner_radius_all(int(4 * _scale))
		style.set_content_margin_all(3 * _scale)
		button.add_theme_stylebox_override(state, style)
	line.add_child(button)

	# What the call changes, worked out before it runs.
	var diff := "" if _loading and tool_name == "write_file" else _diff_for(tool_name, args)
	if not diff.is_empty():
		var counts := CodeView.stats(_last_diff_ops)
		var stat := RichTextLabel.new()
		stat.bbcode_enabled = true
		stat.fit_content = true
		stat.autowrap_mode = TextServer.AUTOWRAP_OFF
		stat.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stat.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		stat.add_theme_font_size_override("normal_font_size", int(12 * _scale))
		stat.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		stat.text = "[color=#%s]+%d[/color] [color=#%s]−%d[/color]" % [_success_color.to_html(false), counts.x, _error_color.to_html(false), counts.y]
		line.add_child(stat)

	var target := "" if tool_name == "delete_file" else _target_of(args)
	if not target.is_empty():
		var open := Button.new()
		open.flat = true
		_set_icon(open, "ExternalLink", "↗")
		open.tooltip_text = "Show %s in the editor" % target
		open.add_theme_color_override("icon_normal_color", _dim)
		open.pressed.connect(func() -> void: _open_target(target))
		line.add_child(open)

	var details := VBoxContainer.new()
	details.visible = false
	box.add_child(details)
	if not diff.is_empty():
		details.add_child(_make_code_label(diff))
	var result := Label.new()
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	result.add_theme_color_override("font_color", _dim)
	result.add_theme_font_size_override("font_size", int(12 * _scale))
	details.add_child(result)
	button.pressed.connect(func() -> void: details.visible = not details.visible)

	_tool_rows[call_id] = {"box": box, "button": button, "result": result, "details": details, "approval": null, "summary": summary, "diff": diff, "tool": tool_name, "state": ""}
	_set_row_state(_tool_rows[call_id], "running")


## Shows where a tool call stands with an icon: running, asking, done,
## failed or skipped.
func _set_row_state(row: Dictionary, state: String) -> void:
	row["state"] = state
	var button: Button = row["button"]
	var icons := {"asking": "StatusWarning", "done": "StatusSuccess", "failed": "StatusError"}
	var marks := {"running": "…  ", "asking": "?  ", "done": "✓  ", "failed": "✗  ", "skipped": "–  "}
	var colors := {"asking": _accent, "failed": _error_color}
	var color: Color = colors.get(state, _dim)
	button.add_theme_color_override("font_color", color)
	button.add_theme_color_override("font_hover_color", color.lightened(0.2))
	var editor_theme := EditorInterface.get_editor_theme()
	if state == "running" and not _spinner.is_empty():
		button.icon = _spinner[0]
	elif editor_theme and icons.has(state) and editor_theme.has_icon(icons[state], "EditorIcons"):
		button.icon = editor_theme.get_icon(icons[state], "EditorIcons")
	else:
		button.icon = null
		button.text = str(marks[state]) + str(row["summary"])
		return
	button.text = str(row["summary"])
	# Finished rows fade back; the one that needs attention keeps its color.
	button.add_theme_color_override("icon_normal_color", Color(1, 1, 1, 0.6) if state in ["done", "skipped"] else Color.WHITE)


## The file or node a tool call is about, for the "show in editor" button:
## a res:// path, or "node:<path>" for a node of the open scene.
func _target_of(args: Dictionary) -> String:
	if args.has("new_path"):
		return str(args["new_path"])
	for key in ["path", "script_path", "scene_path"]:
		if str(args.get(key, "")).begins_with("res://") and not str(args[key]).ends_with("/"):
			return str(args[key])
	if args.has("node_path"):
		return "node:" + str(args["node_path"])
	return ""


## Opens a project file in the right editor (optionally at a line, written
## as res://file.gd:12), or selects a node of the open scene.
func _open_target(target: String) -> void:
	if target.begins_with("node:"):
		var root := EditorInterface.get_edited_scene_root()
		var node := root.get_node_or_null(target.trim_prefix("node:")) if root else null
		if node == null:
			_toast("That node is not in the open scene.")
			return
		EditorInterface.get_selection().clear()
		EditorInterface.get_selection().add_node(node)
		EditorInterface.edit_node(node)
		return
	var path := target
	var line := -1
	var colon := target.rfind(":")
	if colon > 5 and target.substr(colon + 1).is_valid_int():
		path = target.left(colon)
		line = int(target.substr(colon + 1))
	if DirAccess.dir_exists_absolute(path):
		EditorInterface.get_file_system_dock().navigate_to_path(path)
		return
	if not FileAccess.file_exists(path):
		_toast("%s does not exist." % path)
		return
	var extension := path.get_extension().to_lower()
	if extension in ["tscn", "scn"]:
		EditorInterface.open_scene_from_path(path)
	elif extension in ["gd", "cs", "gdshader"] and ResourceLoader.exists(path):
		var resource := load(path)
		if resource is Script:
			EditorInterface.edit_script(resource, line)
			EditorInterface.set_main_screen_editor("Script")
		else:
			EditorInterface.edit_resource(resource)
	else:
		EditorInterface.get_file_system_dock().navigate_to_path(path)
		if extension in ["tres", "res"] and ResourceLoader.exists(path):
			EditorInterface.edit_resource(load(path))


func _toast(text: String) -> void:
	var toaster := EditorInterface.get_editor_toaster()
	if toaster:
		toaster.push_toast("Maxwell: " + text)


var _last_diff_ops: Array = []


## What a file-writing call will change, as a colored diff. Empty for other
## tools and when nothing would change.
func _diff_for(tool_name: String, args: Dictionary) -> String:
	var path := str(args.get("path", ""))
	var gdscript := path.get_extension().to_lower() == "gd"
	match tool_name:
		"write_file":
			var current := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
			_last_diff_ops = CodeView.diff(current, str(args.get("content", "")))
		"edit_file":
			_last_diff_ops = CodeView.diff(str(args.get("old_text", "")), str(args.get("new_text", "")))
		_:
			return ""
	if CodeView.stats(_last_diff_ops) == Vector2i.ZERO:
		return ""
	return CodeView.diff_bbcode(_last_diff_ops, gdscript)


## A read-only block of colored code, in the editor's code font.
func _make_code_label(bbcode: String) -> Control:
	var label := _make_rich_label()
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.add_theme_font_size_override("mono_font_size", int(12 * _scale))
	label.text = bbcode
	# Code is not wrapped. It scrolls sideways in a box of its own: otherwise
	# one long line would make the whole chat wider than the dock.
	var box := ScrollContainer.new()
	box.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(label)
	return box


func _on_approval_requested(call_id: String, tool_name: String, args: Dictionary) -> void:
	if not _tool_rows.has(call_id):
		_agent.resolve_approval(false)
		return
	var row: Dictionary = _tool_rows[call_id]
	_set_row_state(row, "asking")

	var panel := VBoxContainer.new()
	row["box"].add_child(panel)
	row["approval"] = panel

	# The diff of a file change is in the row's details: open them so the
	# user sees what they are approving.
	if not str(row["diff"]).is_empty():
		row["details"].visible = true

	var consequences := _approval_note(tool_name, args)
	if not consequences.is_empty():
		var note := Label.new()
		note.text = consequences
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.add_theme_color_override("font_color", _dim)
		note.add_theme_font_size_override("font_size", int(12 * _scale))
		panel.add_child(note)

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


## What deleting or moving a file will affect, for the approval prompt.
func _approval_note(tool_name: String, args: Dictionary) -> String:
	if not tool_name in ["delete_file", "move_file"]:
		return ""
	var used_by: Array[String] = Tools.find_references(str(args.get("path", "")))
	var listed := ", ".join(used_by.slice(0, 6)) + (" and %d more" % (used_by.size() - 6) if used_by.size() > 6 else "")
	if tool_name == "move_file":
		return "Nothing refers to it by path." if used_by.is_empty() else "Will also update: %s" % listed
	return "Goes to the system trash. " + ("Nothing else refers to it." if used_by.is_empty() else "Still used by: %s" % listed)


func _on_tool_finished(call_id: String, _tool_name: String, result: String) -> void:
	if not _tool_rows.has(call_id):
		return
	var row: Dictionary = _tool_rows[call_id]
	if row["approval"]:
		row["approval"].queue_free()
		row["approval"] = null
	var failed := result.begins_with("Error") or result.begins_with("The user rejected") or " WARNING:" in result
	_set_row_state(row, "failed" if failed else "done")
	row["result"].text = result if result.length() <= 1500 else result.left(1500) + "…"
	row["result"].visible = not row["result"].text.is_empty()
	row["details"].visible = failed
	if str(row["tool"]) == "capture_view" and result.begins_with("Captured"):
		_capture_rows.append(call_id)


## Shows the picture the model was sent under the call that took it. Click
## it to see it full size.
func _on_image_captured(call_id: String, jpeg: PackedByteArray) -> void:
	_capture_rows.erase(call_id)
	if not _tool_rows.has(call_id):
		return
	var image := Image.new()
	if image.load_jpg_from_buffer(jpeg) != OK:
		return
	var texture := ImageTexture.create_from_image(image)
	var thumb := TextureButton.new()
	thumb.texture_normal = texture
	thumb.ignore_texture_size = true
	thumb.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT
	thumb.custom_minimum_size = Vector2(0, 150 * _scale)
	thumb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	thumb.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	thumb.tooltip_text = "What Maxwell saw (%dx%d). Click to enlarge." % [image.get_width(), image.get_height()]
	thumb.pressed.connect(func() -> void: _show_image(texture))
	var box: VBoxContainer = _tool_rows[call_id]["box"]
	box.add_child(thumb)
	box.move_child(thumb, 1)


func _show_image(texture: Texture2D, title := "What Maxwell saw") -> void:
	var window := AcceptDialog.new()
	window.title = title
	window.ok_button_text = "Close"
	var view := TextureRect.new()
	view.texture = texture
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var screen := Vector2(DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen()).size) * 0.8
	var fit := Vector2(texture.get_size()) * minf(1.0, minf(screen.x / texture.get_width(), screen.y / texture.get_height()))
	view.custom_minimum_size = fit
	window.add_child(view)
	add_child(window)
	window.confirmed.connect(window.queue_free)
	window.canceled.connect(window.queue_free)
	window.popup_centered()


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
		if row["state"] in ["asking", "running"]:
			_set_row_state(row, "skipped")
	_end_stream_widgets()
	_set_busy(false)
	if _turn_actions > 0 and _turn_started > 0:
		var seconds := (Time.get_ticks_msec() - _turn_started) / 1000.0
		var took := ("%d s" % roundi(seconds)) if seconds < 90 else "%d min %d s" % [int(seconds) / 60, int(seconds) % 60]
		var footer := _add_note("%d action%s in %s" % [_turn_actions, "" if _turn_actions == 1 else "s", took], _dim)
		footer.add_theme_font_size_override("font_size", int(11 * _scale))
	_turn_started = 0
	_offer_revert()
	_update_status()
	_save_chat()
	_refresh_quota()


## After a turn that changed files, lists them (click one to open it) and
## offers to put them back as they were.
func _offer_revert() -> void:
	var files := Tools.checkpoint_files()
	if files.is_empty():
		return
	var card := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(1, 1, 1, 0.04)
	style.set_corner_radius_all(int(6 * _scale))
	style.set_content_margin_all(8 * _scale)
	card.add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	card.add_child(column)

	var list := _make_rich_label()
	var lines: Array[String] = ["[color=#%s]Changed %d file%s this turn[/color]" % [_dim.to_html(), files.size(), "" if files.size() == 1 else "s"]]
	for file: String in files:
		var gone := not FileAccess.file_exists(file)
		lines.append("  %s" % (("[s]%s[/s]" % file) if gone else ("[url=%s]%s[/url]" % [file, file.trim_prefix("res://")])))
	list.text = "\n".join(lines)
	column.add_child(list)

	_revert_button = Button.new()
	_revert_button.text = "↶  Revert these changes"
	_revert_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_revert_button.tooltip_text = "Put these files back the way they were before this turn.\nScene edits (nodes, properties) are undone with Ctrl+Z instead."
	_revert_button.pressed.connect(_on_revert_pressed)
	column.add_child(_revert_button)
	_changes_card = card
	_revert_button.tree_exiting.connect(func() -> void:
		if is_instance_valid(card) and not card.is_queued_for_deletion():
			card.queue_free())
	_log.add_child(card)


func _on_revert_pressed() -> void:
	if _agent.is_busy():
		return
	for file in Tools.checkpoint_files():
		if Tools.is_unsaved(file):
			_toast("%s has unsaved changes. Save or undo them, then revert." % file)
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
	label.meta_clicked.connect(func(meta: Variant) -> void: _on_link_clicked(label, str(meta)))
	return label


## Writes Markdown into a label, remembering its code blocks for the Copy
## and Insert links.
func _render(label: RichTextLabel, markdown: String) -> void:
	var blocks: Array = []
	label.text = Markdown.to_bbcode(markdown, _accent, blocks)
	label.set_meta("code_blocks", blocks)


func _on_link_clicked(label: RichTextLabel, link: String) -> void:
	if link.begins_with("res://"):
		_open_target(link)
	elif link.begins_with("copy:") or link.begins_with("insert:"):
		var blocks: Array = label.get_meta("code_blocks", [])
		var index := int(link.get_slice(":", 1))
		if index < 0 or index >= blocks.size():
			return
		if link.begins_with("copy:"):
			DisplayServer.clipboard_set(str(blocks[index]))
			_toast("Code copied.")
			return
		var script_editor := EditorInterface.get_script_editor()
		var current := script_editor.get_current_editor() if script_editor else null
		var code := current.get_base_editor() as CodeEdit if current else null
		if code == null:
			_toast("Open a script first to insert code into it.")
			return
		code.begin_complex_operation()
		code.insert_text_at_caret(str(blocks[index]) + "\n")
		code.end_complex_operation()
		EditorInterface.set_main_screen_editor("Script")
	else:
		OS.shell_open(link)


## Says under the message box what Maxwell is sent about the editor with the
## next message.
func _update_context_label() -> void:
	if not is_visible_in_tree():
		return
	var parts: Array[String] = []
	var tips: Array[String] = []
	var root := EditorInterface.get_edited_scene_root()
	if root:
		parts.append(root.scene_file_path.get_file() if not root.scene_file_path.is_empty() else "unsaved scene")
		tips.append("Open scene: %s" % (root.scene_file_path if not root.scene_file_path.is_empty() else "(unsaved)"))
		var selected := EditorInterface.get_selection().get_selected_nodes()
		if selected.size() == 1:
			parts.append("%s selected" % selected[0].name)
		elif selected.size() > 1:
			parts.append("%d nodes selected" % selected.size())
		if not selected.is_empty():
			var names: Array[String] = []
			for node in selected.slice(0, 10):
				names.append(str(node.name))
			tips.append("Selected nodes: %s" % ", ".join(names))
	var script_editor := EditorInterface.get_script_editor()
	if script_editor and script_editor.get_current_script():
		var script_path := script_editor.get_current_script().resource_path
		var current := script_editor.get_current_editor()
		var code := current.get_base_editor() as CodeEdit if current else null
		var where := script_path.get_file()
		if code:
			where += ":%d" % (code.get_caret_line() + 1)
			if not code.get_selected_text().strip_edges().is_empty():
				var count := code.get_selection_to_line() - code.get_selection_from_line() + 1
				where += " (%d line%s selected)" % [count, "" if count == 1 else "s"]
				tips.append("The selected code is sent with your message.")
		parts.append(where)
		tips.append("Open script: %s" % script_path)
	_context_label.text = ("Sees: " + "  ·  ".join(parts)) if not parts.is_empty() else ""
	_context_label.tooltip_text = "What Maxwell is told about the editor with your next message.\n" + "\n".join(tips)


func _add_user_message(text: String, images: Array = []) -> void:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(_accent, 0.16)
	style.set_corner_radius_all(int(6 * _scale))
	style.set_content_margin_all(8 * _scale)
	panel.add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	panel.add_child(column)
	if not images.is_empty():
		var pictures := HFlowContainer.new()
		column.add_child(pictures)
		for jpeg: PackedByteArray in images:
			var thumb := _make_thumbnail(jpeg, 90, "Click to enlarge.")
			if thumb:
				pictures.add_child(thumb)
	if not text.is_empty():
		var label := Label.new()
		label.text = text
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		column.add_child(label)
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
	_jump_button.visible = not _stick_to_bottom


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
	var fill := clampf(float(used) / maxi(budget, 1), 0.0, 1.0)
	_context_bar.value = fill
	_context_bar.visible = used > 0
	_context_bar.tooltip_text = "\n".join(tips)
	var bar_fill := StyleBoxFlat.new()
	bar_fill.bg_color = _error_color if fill >= Settings.COMPACT_AT else (Color(1.0, 0.8, 0.3) if fill >= 0.6 else _accent)
	_context_bar.add_theme_stylebox_override("fill", bar_fill)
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
const JPEG_URL := "data:image/jpeg;base64,"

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
	var messages: Array = _agent.get_history()
	_store_pictures(_chat_id, messages)
	var title := ""
	for message in messages:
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


static func _pictures_dir(id: String) -> String:
	return _chats_dir().path_join(id + "_pictures")


## Writes the pictures in the messages to files of their own next to the
## chat, and leaves the file name in their place. Pictures the chat no longer
## uses are removed.
static func _store_pictures(id: String, messages: Array) -> void:
	var folder := _pictures_dir(id)
	var used := {}
	for message: Dictionary in messages:
		if typeof(message.get("content")) != TYPE_ARRAY:
			continue
		for part: Dictionary in message["content"]:
			if part.get("type") != "image_url":
				continue
			var url := str(part["image_url"].get("url", ""))
			if not url.begins_with(JPEG_URL):
				continue
			var file_name := url.md5_text() + ".jpg"
			var path := folder.path_join(file_name)
			if not FileAccess.file_exists(path):
				DirAccess.make_dir_recursive_absolute(folder)
				var file := FileAccess.open(path, FileAccess.WRITE)
				if file == null:
					continue
				file.store_buffer(Marshalls.base64_to_raw(url.trim_prefix(JPEG_URL)))
				file.close()
			used[file_name] = true
			part["image_url"] = {"url": "file:" + file_name}
	if DirAccess.dir_exists_absolute(folder):
		for file_name in DirAccess.get_files_at(folder):
			if file_name.get_extension() == "jpg" and not used.has(file_name):
				DirAccess.remove_absolute(folder.path_join(file_name))


## The reverse of _store_pictures, for a chat read from disk.
static func _restore_pictures(id: String, messages: Array) -> void:
	for message: Dictionary in messages:
		if typeof(message.get("content")) != TYPE_ARRAY:
			continue
		var parts: Array = []
		for part: Variant in message["content"]:
			if typeof(part) != TYPE_DICTIONARY:
				continue
			if part.get("type") == "image_url":
				var url := str(part.get("image_url", {}).get("url", ""))
				if url.begins_with("file:"):
					var path := _pictures_dir(id).path_join(url.trim_prefix("file:").get_file())
					var jpeg := FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
					if jpeg.is_empty():
						part = {"type": "text", "text": "[a picture that is no longer available]"}
					else:
						part = {"type": "image_url", "image_url": {"url": JPEG_URL + Marshalls.raw_to_base64(jpeg)}}
			parts.append(part)
		message["content"] = parts


## The pictures in a message, as JPEG data.
static func _pictures_of(content: Variant) -> Array:
	var pictures: Array = []
	if typeof(content) == TYPE_ARRAY:
		for part: Variant in content:
			if typeof(part) == TYPE_DICTIONARY and part.get("type") == "image_url":
				var url := str(part.get("image_url", {}).get("url", ""))
				if url.begins_with(JPEG_URL):
					pictures.append(Marshalls.base64_to_raw(url.trim_prefix(JPEG_URL)))
	return pictures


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
		_store_pictures(_chat_id, [])
		DirAccess.remove_absolute(_pictures_dir(_chat_id))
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

	_restore_pictures(chat_id, messages)
	_start_blank_chat()
	_chat_id = chat_id
	_agent.set_history(messages, int(parsed.get("context_tokens", 0)))
	_loading = true
	for message in _agent.get_history():
		var content: String = _agent.visible_text(message.get("content")).strip_edges()
		match message["role"]:
			"user":
				if content.begins_with(_agent.SUMMARY_HEADER.strip_edges()):
					_add_note("The earlier conversation was compacted into a summary.", _dim)
				elif content.begins_with("[Screenshot"):
					# The pictures belong to the capture_view rows above, in order.
					for jpeg: PackedByteArray in _pictures_of(message.get("content")):
						if not _capture_rows.is_empty():
							_on_image_captured(_capture_rows[0], jpeg)
					_capture_rows.clear()
				else:
					_add_user_message(content, _pictures_of(message.get("content")))
			"assistant":
				if not content.is_empty():
					var label := _make_rich_label()
					_render(label, content)
					_log.add_child(label)
				if typeof(message.get("tool_calls")) == TYPE_ARRAY:
					for call in message["tool_calls"]:
						var fn: Dictionary = call.get("function", {})
						var args: Variant = JSON.parse_string(str(fn.get("arguments", "{}")))
						_on_tool_started(str(call.get("id", "")), str(fn.get("name", "")), args if typeof(args) == TYPE_DICTIONARY else {})
			"tool":
				_on_tool_finished(str(message.get("tool_call_id", "")), "", content)
	_loading = false
	_stick_to_bottom = true
	_update_status()
	return true
