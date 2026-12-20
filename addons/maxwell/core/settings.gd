@tool
extends RefCounted
## Maxwell settings. Everything is stored in the EditorSettings (per user,
## outside the project folder) so the API key is never committed with a project.

const PREFIX := "maxwell/"

const BASE_URL_GLOBAL := "https://api.minimax.io/v1"
const BASE_URL_US := "https://api-us.minimax.io/v1"

## Models served by the MiniMax API. `m_plan` marks the ones included in every
## M Plan tier; the others need a pay-as-you-go key.
const MODELS := [
	{"id": "MiniMax-M4", "label": "MiniMax M4", "m_plan": true},
	{"id": "DeepSeek-Flash", "label": "DeepSeek V4.1 Flash", "m_plan": true},
	{"id": "MiniMax-M3.1-Flash", "label": "MiniMax M3.1 Flash", "m_plan": true},
	{"id": "MiniMax-M4-Highspeed", "label": "MiniMax M4 Highspeed (pay-as-you-go)", "m_plan": false},
]

const EFFORTS := ["none", "low", "medium", "high", "xhigh", "max"]

const DEFAULTS := {
	"api_key": "",
	"base_url": BASE_URL_GLOBAL,
	"model": "MiniMax-M4",
	"custom_model": "",
	"reasoning_effort": "medium",
	"auto_approve": false,
	"max_output_tokens": 0,
}


static func get_value(key: String) -> Variant:
	var es := EditorInterface.get_editor_settings()
	var full := PREFIX + key
	if es.has_setting(full):
		return es.get_setting(full)
	return DEFAULTS.get(key)


static func set_value(key: String, value: Variant) -> void:
	EditorInterface.get_editor_settings().set_setting(PREFIX + key, value)


## The key saved in the editor, or the MINIMAX_API_KEY environment variable.
static func get_api_key() -> String:
	var key := str(get_value("api_key")).strip_edges()
	if key.is_empty():
		key = OS.get_environment("MINIMAX_API_KEY").strip_edges()
	return key


## Snapshot of everything a request needs.
static func get_config() -> Dictionary:
	return {
		"api_key": get_api_key(),
		"base_url": str(get_value("base_url")).strip_edges().trim_suffix("/"),
		"model": str(get_value("model")),
		"reasoning_effort": str(get_value("reasoning_effort")),
		"auto_approve": bool(get_value("auto_approve")),
		"max_output_tokens": int(get_value("max_output_tokens")),
	}


## MiniMax models reject "none" (they always think); DeepSeek accepts it.
static func effective_effort(model: String, effort: String) -> String:
	if effort == "none" and not model.begins_with("DeepSeek"):
		return "low"
	return effort
