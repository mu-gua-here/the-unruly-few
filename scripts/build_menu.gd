extends Node
class_name BuildMenu

## Build menu (B): two tabs — Buildings (pick a structure to enter quick placement) and Zones (manage/paint zones).
## Number keys 1 and 2 switch tabs while open (unless typing in a text box). Closes with B, Esc, pause key, or clicking outside.

const PAUSE_ACTION := &"pause_menu"
const TOGGLE_ACTION := &"build_toggle"
const EDITOR_SCALE := 0.75
const REFRESH_EVERY := 0.5

const BUILDINGS_SUBTITLE := "Pick a structure to enter quick placement (or press N in-world to toggle quick placement)."
const ZONES_SUBTITLE := "Zones are named areas of the settlement. Pick one and select tiles in the world, or press Z while in quick placement."

@onready var _layer: CanvasLayer = %Layer
@onready var _dim: ColorRect = %Dim
@onready var _center: Control = $Layer/Center
@onready var _title: Label = %Title
@onready var _subtitle: Label = %Subtitle
@onready var _close_button: Button = %CloseButton
@onready var _tabs: TabContainer = %Tabs
@onready var _buildings_tab: HBoxContainer = %Buildings
@onready var _building_list: ItemList = %BuildingList
@onready var _building_name: Label = %BuildingName
@onready var _building_details: RichTextLabel = %BuildingDetails
@onready var _place_button: Button = %PlaceButton
@onready var _demolish_button: Button = %DemolishButton
@onready var _zone_tab: ZonePolicyTab = %Zones

var _prev_mouse_mode := Input.MOUSE_MODE_VISIBLE
var _was_shift_locked := false
var _selected_index := 0
var _refresh_timer := 0.0


func _ready() -> void:
	add_to_group("build_menu")
	add_to_group("gameplay_input_blocker")
	_layer.visible = false
	_center.scale = Vector2.ONE * EDITOR_SCALE
	_center.resized.connect(_update_center_pivot)
	_update_center_pivot.call_deferred()

	PolicyCatalog.tint(_title, PolicyCatalog.COLOR_KEYWORD)
	PolicyCatalog.tint(_building_name, PolicyCatalog.COLOR_NAME)
	PolicyCatalog.tint(_place_button, PolicyCatalog.COLOR_GOOD)
	PolicyCatalog.tint(_demolish_button, PolicyCatalog.COLOR_NO)

	_dim.gui_input.connect(_on_dim_gui_input)
	_close_button.pressed.connect(close)
	_tabs.tab_changed.connect(_on_tab_changed)
	_building_list.item_selected.connect(_on_building_selected)
	_building_list.item_activated.connect(_on_building_activated)
	_place_button.pressed.connect(_on_place_pressed)
	_demolish_button.pressed.connect(_on_demolish_pressed)
	_zone_tab.pick_requested.connect(_on_zone_pick_requested)


func _update_center_pivot() -> void:
	_center.pivot_offset = _center.size * 0.5


func _view() -> Node:
	return get_tree().get_first_node_in_group("view")


func is_open() -> bool:
	return _layer.visible


func open() -> void:
	if is_open():
		return
	for blocker in get_tree().get_nodes_in_group("gameplay_input_blocker"):
		if blocker != self and blocker.has_method("is_open") and bool(blocker.call("is_open")):
			return
	_prev_mouse_mode = Input.mouse_mode
	var view := _view()
	_was_shift_locked = view != null and bool(view.get("shift_locked"))
	Globals.cancel_gameplay_input()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var builder := Globals.builder as Builder
	if builder != null:
		_selected_index = clampi(builder.index, 0, maxi(builder._hotbar_count - 1, 0))
	_rebuild_buildings()
	_layer.visible = true
	_set_paused(true)
	_on_tab_changed(_tabs.current_tab)
	_refresh_timer = REFRESH_EVERY


func close() -> void:
	if not is_open():
		return
	_zone_tab.set_active(false)
	_layer.visible = false
	_set_paused(false)
	var view := _view()
	if _was_shift_locked and view != null and view.has_method("set_shift_lock"):
		view.call("set_shift_lock", true)
	else:
		Input.mouse_mode = _prev_mouse_mode


func toggle() -> void:
	if is_open():
		close()
	elif not get_tree().paused and not Globals.is_gameplay_input_blocked():
		open()


func _set_paused(on: bool) -> void:
	if Globals.online_client or Globals.hosting_world:
		return
	get_tree().paused = on


func _on_tab_changed(_index: int) -> void:
	var current := _tabs.get_current_tab_control()
	_zone_tab.set_active(is_open() and current == _zone_tab)
	if current == _zone_tab:
		_subtitle.text = ZONES_SUBTITLE
	else:
		_subtitle.text = BUILDINGS_SUBTITLE
		_rebuild_buildings()


func _on_zone_pick_requested(zone: int) -> void:
	close()
	var builder := Globals.builder as Builder
	if builder != null:
		builder.begin_zone_edit(zone)


func _on_dim_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		close()


func _input(event: InputEvent) -> void:
	if not is_open() or not event is InputEventKey or not event.pressed or event.echo:
		return
	var focus_owner := get_viewport().gui_get_focus_owner()
	var typing := focus_owner is LineEdit or focus_owner is TextEdit
	if not typing:
		var tab_idx := _tab_index_for_key(event as InputEventKey)
		if tab_idx >= 0 and tab_idx < _tabs.get_tab_count():
			_tabs.current_tab = tab_idx
			get_viewport().set_input_as_handled()
			return
		if _tabs.get_current_tab_control() == _buildings_tab and (event.is_action_pressed("ui_accept")):
			_on_place_pressed()
			get_viewport().set_input_as_handled()
			return
	if event.is_action_pressed("ui_cancel") or (not typing and (event.is_action_pressed(PAUSE_ACTION) or event.is_action_pressed(TOGGLE_ACTION))):
		close()
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if is_open():
		get_viewport().set_input_as_handled()
		return
	if not event is InputEventKey or not event.pressed or event.echo or not event.is_action_pressed(TOGGLE_ACTION):
		return
	var builder := Globals.builder as Builder
	if builder != null and builder.zone_edit_type != ZoneMap.Type.NONE:
		return # Builder handles B confirming zone edit
	if get_tree().paused or Globals.is_gameplay_input_blocked():
		return
	get_viewport().set_input_as_handled()
	open()


func _process(delta: float) -> void:
	if not is_open():
		return
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = REFRESH_EVERY
	_zone_tab.refresh_counts()
	if _tabs.get_current_tab_control() == _buildings_tab:
		_update_building_details()


func _tab_index_for_key(event: InputEventKey) -> int:
	if event.alt_pressed or event.ctrl_pressed or event.meta_pressed:
		return -1
	match event.keycode:
		KEY_1, KEY_KP_1:
			return 0
		KEY_2, KEY_KP_2:
			return 1
	return -1


func _rebuild_buildings() -> void:
	_building_list.clear()
	var builder := Globals.builder as Builder
	if builder == null or builder._hotbar_count <= 0:
		_building_name.text = "No structures available"
		_building_details.text = ""
		_place_button.disabled = true
		return
	for i in builder._hotbar_count:
		var structure: Structure = builder.structures[i]
		var label := "%d. %s" % [i + 1, structure.get_display_name().capitalize()]
		var unlocked := builder.is_unlocked(i)
		if not unlocked:
			label += "  [locked]"
		var idx := _building_list.add_item(label)
		_building_list.set_item_custom_fg_color(idx, PolicyCatalog.COLOR_NAME if unlocked else PolicyCatalog.COLOR_MUTED)
	_selected_index = clampi(_selected_index, 0, builder._hotbar_count - 1)
	_building_list.select(_selected_index)
	_update_building_details()


func _on_building_selected(index: int) -> void:
	_selected_index = index
	_update_building_details()


func _on_building_activated(index: int) -> void:
	_selected_index = index
	_on_place_pressed()


func _update_building_details() -> void:
	var builder := Globals.builder as Builder
	if builder == null or _selected_index < 0 or _selected_index >= builder._hotbar_count:
		_place_button.disabled = true
		return
	var structure: Structure = builder.structures[_selected_index]
	var unlocked := builder.is_unlocked(_selected_index)
	_building_name.text = structure.get_display_name().capitalize()
	var lines: Array[String] = []
	if not structure.build_cost.is_empty():
		var parts: Array[String] = []
		for key in structure.build_cost.keys():
			var needed: int = structure.build_cost[key]
			var have: int = int(builder.map.stockpile.get(key, 0)) if builder.map != null else 0
			var color := PolicyCatalog.COLOR_GOOD if have >= needed else PolicyCatalog.COLOR_WARN
			parts.append("%s %s/%d" % [String(key).capitalize(), PolicyCatalog.paint(str(have), color, true), needed])
		lines.append("Cost: " + ", ".join(parts))
	elif structure.gatherable:
		lines.append("Type: Plant (placed directly)")
	else:
		lines.append("Cost: Free")
	if not unlocked:
		lines.append(PolicyCatalog.paint("Locked: " + builder._unlock_text(structure), PolicyCatalog.COLOR_WARN, true))
	_building_details.text = "\n".join(lines)
	_place_button.disabled = false


func _on_place_pressed() -> void:
	var builder := Globals.builder as Builder
	if builder == null:
		return
	builder.select_structure(_selected_index)
	close()
	builder.enter_quick_build()


func _on_demolish_pressed() -> void:
	var builder := Globals.builder as Builder
	if builder == null:
		return
	close()
	builder.enter_demolish_mode()
