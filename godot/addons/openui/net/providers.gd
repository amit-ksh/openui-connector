## Provider presets for OpenAI-compatible chat endpoints.
##
## A preset fixes base URL, model, `max_tokens` and extra request-body fields. API key lookup
## order: explicit setting -> OPENUI_API_KEY -> the preset's own variable (NEBIUS_API_KEY,
## OPENAI_API_KEY). Keys are never stored here.
##
##   var llm := OUIProviders.make_client("nebius_flash")      # key from the environment
##
## Why `max_tokens` is 12000: reasoning models spend thousands of hidden tokens before the first
## visible one, and a small limit can end the reply empty. The Nebius presets also switch the
## reasoning off (`chat_template_kwargs.thinking = false`), which cuts time-to-first-widget from
## 10-50 s to about 1.5 s.
class_name OUIProviders
extends RefCounted

const NEBIUS_URL := "https://api.tokenfactory.nebius.com/v1"
const DEFAULT_ID := "nebius_flash"
const CUSTOM_ID := "custom"

const PRESETS: Array[Dictionary] = [
	{"id": "nebius_flash", "label": "Nebius (DeepSeek V4.1 Flash, fast)", "base_url": NEBIUS_URL,
		"model": "deepseek-ai/DeepSeek-V4.1-Flash-1017-fast", "max_tokens": 12000,
		"extra_body": {"chat_template_kwargs": {"thinking": false}}, "key_env": "NEBIUS_API_KEY"},
	{"id": "nebius_pro", "label": "Nebius (DeepSeek V4 Pro)", "base_url": NEBIUS_URL,
		"model": "deepseek-ai/DeepSeek-V4-Pro-0813", "max_tokens": 12000,
		"extra_body": {"chat_template_kwargs": {"thinking": false}}, "key_env": "NEBIUS_API_KEY"},
	{"id": "openai", "label": "OpenAI", "base_url": "https://api.openai.com/v1",
		"model": "gpt-4o-mini", "max_tokens": 12000, "extra_body": {}, "key_env": "OPENAI_API_KEY"},
	{"id": "custom", "label": "Custom", "base_url": "", "model": "", "max_tokens": 0,
		"extra_body": {}, "key_env": ""},
]


static func ids() -> PackedStringArray:
	var out := PackedStringArray()
	for p in PRESETS:
		out.append(p["id"])
	return out


## The preset with this id; an unknown id gives Custom.
static func get_preset(id: String) -> Dictionary:
	for p in PRESETS:
		if p["id"] == id:
			return p
	return PRESETS[PRESETS.size() - 1]


## explicit -> OPENUI_API_KEY -> the preset's variable. Empty string when none is set.
static func resolve_api_key(explicit: String = "", id: String = "") -> String:
	if explicit != "":
		return explicit
	var k := OS.get_environment("OPENUI_API_KEY")
	if k != "":
		return k
	var env := String(get_preset(id)["key_env"])
	return OS.get_environment(env) if env != "" else ""


## An OUILLMClient for the preset. `base_url` / `model` are only used by Custom.
static func make_client(id: String, base_url := "", model := "", api_key := "") -> OUILLMClient:
	var p := get_preset(id)
	var custom: bool = p["id"] == CUSTOM_ID
	var c := OUILLMClient.new()
	var url := base_url if custom else String(p["base_url"])
	if url != "":
		c.base_url = url
	c.model = (model if custom else String(p["model"]))
	if c.model == "":
		c.model = "gpt-4o-mini"
	c.max_tokens = int(p["max_tokens"])
	c.extra_body = (p["extra_body"] as Dictionary).duplicate(true)
	c.api_key = resolve_api_key(api_key, id)
	return c
