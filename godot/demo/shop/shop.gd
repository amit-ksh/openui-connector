## A tiny in-game shop. The only OpenUI-specific code is in `_ready()` (register tools,
## listen for events) and `_on_talk()` (ask for the UI). Everything the shopkeeper's
## window shows is streamed in as OpenUI Lang and drawn with the game's own Theme.
##
## Runs with no API key: the surface replays `shop.stream.json`. Set OPENUI_API_KEY (and the
## surface's base_url/model) to let a real model write the shop instead.
extends Control

const START_GOLD := 250

var gold := START_GOLD
var level := 7
var items := [
	{"id": "longbow", "name": "Yew Longbow", "price": 180, "stock": 1, "description": "Pulls true at 80 paces. Ranger favourite."},
	{"id": "arrows", "name": "Oak Arrows x20", "price": 25, "stock": 6, "description": "Straight shafts, goose-feather fletching."},
	{"id": "cloak", "name": "Cloak of Leaves", "price": 90, "stock": 2, "description": "Hard to spot among trees."},
	{"id": "potion", "name": "Healing Draught", "price": 35, "stock": 4, "description": "Tastes of mint. Restores 40 health."},
	{"id": "boots", "name": "Trail Boots", "price": 60, "stock": 0, "description": "Sold out until the cobbler returns."},
]

@onready var _gold_label: Label = $Hud/GoldLabel
@onready var _talk: Button = $TalkButton
@onready var _panel: PanelContainer = $ShopPanel
@onready var _status: Label = $ShopPanel/Column/Bar/Status
@onready var _close: Button = $ShopPanel/Column/Bar/CloseButton
@onready var _bubble: Label = $Bubble
@onready var _surface: OpenUISurface = $ShopPanel/Column/Surface


func _ready() -> void:
	theme = ShopTheme.make()
	for who in ["World/Npc", "World/Player"]:
		_make_head(get_node(who + "/Head"))
	_update_hud()

	# Tools: the only door between generated UI and game state.
	_surface.register_tool("get_inventory", _get_inventory, {
		"description": "List the shop's items (id, name, price in gold, stock, description).",
		"outputSchema": {"type": "object", "properties": {"items": {"type": "array", "items": {"type": "object", "properties": {
			"id": {"type": "string"}, "name": {"type": "string"}, "price": {"type": "number"},
			"stock": {"type": "number"}, "description": {"type": "string"}}}}}}})
	_surface.register_tool("get_gold", _get_gold, {
		"description": "The player's gold.",
		"outputSchema": {"type": "object", "properties": {"gold": {"type": "number"}}}})
	_surface.register_tool("buy_item", _buy_item, {
		"description": "Buy one unit of an item. Fails when gold or stock is short.",
		"inputSchema": {"type": "object", "properties": {"item_id": {"type": "string"}}, "required": ["item_id"]},
		"outputSchema": {"type": "object", "properties": {"ok": {"type": "boolean"}, "gold": {"type": "number"}, "message": {"type": "string"}}}},
		OpenUISurface.RISK_MEDIUM)
	_surface.register_action("Haggle", _on_haggle, {
		"description": "The player haggles over an item.",
		"params": {"type": "object", "properties": {"item": {"type": "string", "description": "The item's name as a string, e.g. @Haggle(it.name)."}}, "required": ["item"]}})
	_surface.extra_rules = "This is a fantasy game shop. Show every item as a Card with Buy and Haggle buttons (haggle with the item name: @Haggle(it.name)). The player is a level %d ranger." % level
	_surface.generation_started.connect(func(_p: String) -> void: _status.text = "Brom is arranging his wares...")
	_surface.generation_finished.connect(func(_s: String) -> void: _status.text = "")
	_surface.generation_failed.connect(func(m: String) -> void: _status.text = "Failed: " + m)

	_talk.pressed.connect(_on_talk)
	_close.pressed.connect(_on_close)
	_talk.grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and _panel.visible:
		_on_close()
		get_viewport().set_input_as_handled()


func _on_talk() -> void:
	_panel.show()
	_bubble.text = "Brom: Welcome, ranger!"
	if _surface.source == "":
		_surface.generate("Show the shop for a level %d ranger" % level)
	else:
		_surface.focus_first()


func _on_close() -> void:
	_panel.hide()
	_bubble.text = "Brom: Come back soon."
	_talk.grab_focus()


func _on_haggle(event: Dictionary) -> void:
	_bubble.text = "Brom: %s? Not a copper less, ranger." % event["params"].get("item", "That")


# ── Tools ───────────────────────────────────────────────────────────────────

func _get_inventory(_args: Dictionary) -> Dictionary:
	var out: Array = []
	for it in items:
		out.append(it.duplicate())
	return {"items": out}


func _get_gold(_args: Dictionary) -> Dictionary:
	return {"gold": gold}


func _buy_item(args: Dictionary) -> Variant:
	var id := str(args.get("item_id", ""))  # model-supplied: may be null
	for it in items:
		if it["id"] != id:
			continue
		if it["stock"] <= 0:
			return OUIRuntime.ToolError.new("%s is sold out." % it["name"])
		if gold < it["price"]:
			return OUIRuntime.ToolError.new("Not enough gold for %s (need %d, have %d)." % [it["name"], it["price"], gold])
		gold -= int(it["price"])
		it["stock"] = int(it["stock"]) - 1
		_update_hud()
		_bubble.text = "Brom: A fine choice!"
		return {"ok": true, "gold": gold, "message": "Sold: %s for %dg." % [it["name"], it["price"]]}
	return OUIRuntime.ToolError.new("Unknown item: " + id)


func _update_hud() -> void:
	_gold_label.text = "Gold: %d" % gold


## Round head polygon for the two characters.
func _make_head(p: Polygon2D) -> void:
	var pts := PackedVector2Array()
	for i in 20:
		pts.append(Vector2.from_angle(TAU * i / 20.0) * 14.0)
	p.polygon = pts
