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
	{"id": "MiniMax-M4", "label": "MiniMax M4", "m_plan": true, "context": 1000000},
	{"id": "DeepSeek-Flash", "label": "DeepSeek V4.1 Flash", "m_plan": true, "context": 1000000},
	{"id": "MiniMax-M3.1-Flash", "label": "MiniMax M3.1 Flash", "m_plan": true, "context": 1000000},
	{"id": "MiniMax-M4-Highspeed", "label": "MiniMax M4 Highspeed (pay-as-you-go)", "m_plan": false, "context": 1000000},
]

## Context budgets the user can pick from, up to what the model accepts.
## The conversation is compacted when it gets close to the chosen budget: a
## smaller one keeps requests cheap and fast, a larger one remembers more.
const CONTEXT_SIZES := [64000, 128000, 200000, 400000, 1000000]
const DEFAULT_MODEL_CONTEXT := 1000000
## Compact once the conversation fills this share of the budget.
const COMPACT_AT := 0.8

const EFFORTS := ["none", "low", "medium", "high", "xhigh", "max"]

const DEFAULTS := {
	"api_key": "",
	"base_url": BASE_URL_GLOBAL,
	"model": "MiniMax-M4",
	"custom_model": "",
	"reasoning_effort": "medium",
	"context_window": 200000,
	"auto_approve": false,
	"max_output_tokens": 0,
	"mode": "agent",
	"web_search": true,
	"subagents": true,
	"subagent_model": "DeepSeek-Flash",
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
		"context_window": context_budget(str(get_value("model"))),
		"auto_approve": bool(get_value("auto_approve")),
		"max_output_tokens": int(get_value("max_output_tokens")),
		"mode": str(get_value("mode")),
		"web_search": bool(get_value("web_search")),
		"subagents": bool(get_value("subagents")),
		"subagent_model": str(get_value("subagent_model")),
	}


## MiniMax models reject "none" (they always think); DeepSeek accepts it.
static func effective_effort(model: String, effort: String) -> String:
	if effort == "none" and not model.begins_with("DeepSeek"):
		return "low"
	return effort


## The largest context the model accepts. Unknown models are assumed to take
## the largest size on offer.
static func model_context(model: String) -> int:
	for entry in MODELS:
		if entry["id"] == model:
			return int(entry["context"])
	return DEFAULT_MODEL_CONTEXT


## The context budget in effect: the user's choice, capped by the model.
static func context_budget(model: String) -> int:
	return mini(int(get_value("context_window")), model_context(model))
