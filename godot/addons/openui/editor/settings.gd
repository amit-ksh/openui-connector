@tool
## Dock settings, stored in EditorSettings (per user, outside the project), never in res://.
## The API key is stored there too; if empty, the OPENUI_API_KEY environment variable is used.
##
## `store` is any object with has_setting / get_setting / set_setting (EditorSettings
## in the editor, a fake in tests).
class_name OUIEditorSettings
extends RefCounted

const KEY_PROVIDER := "openui/provider"
const KEY_ENDPOINT := "openui/endpoint"
const KEY_MODEL := "openui/model"
const KEY_API_KEY := "openui/api_key"
const KEY_OFFLINE := "openui/offline"
const KEY_SHARE := "openui/share_context"

const DEFAULTS := {
	KEY_PROVIDER: OUIProviders.DEFAULT_ID,
	KEY_ENDPOINT: "https://api.openai.com/v1",
	KEY_MODEL: "gpt-4o-mini",
	KEY_API_KEY: "",
	KEY_OFFLINE: true,  # works with zero configuration
	KEY_SHARE: true,
}

var store: Object


func _init(settings_store: Object) -> void:
	store = settings_store


func get_value(key: String) -> Variant:
	if store != null and store.has_setting(key):
		return store.get_setting(key)
	return DEFAULTS[key]


func set_value(key: String, value: Variant) -> void:
	assert(DEFAULTS.has(key), "unknown setting " + key)
	if store != null:
		store.set_setting(key, value)


## The key to send: the stored one, else OPENUI_API_KEY, else the provider's own variable.
func api_key() -> String:
	return OUIProviders.resolve_api_key(String(get_value(KEY_API_KEY)), String(get_value(KEY_PROVIDER)))


## Live transport for the current settings (not started).
func make_llm_client() -> OUILLMClient:
	return OUIProviders.make_client(String(get_value(KEY_PROVIDER)), String(get_value(KEY_ENDPOINT)),
			String(get_value(KEY_MODEL)), String(get_value(KEY_API_KEY)))


## "model @ endpoint" of the provider in effect, for the status line.
func describe() -> String:
	var p := OUIProviders.get_preset(String(get_value(KEY_PROVIDER)))
	if p["id"] == OUIProviders.CUSTOM_ID:
		return "%s @ %s" % [get_value(KEY_MODEL), get_value(KEY_ENDPOINT)]
	return "%s @ %s" % [p["model"], p["base_url"]]
