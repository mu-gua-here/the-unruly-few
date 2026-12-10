extends CanvasLayer
## Minecraft-style row of 10 small rounded slots at the bottom of the screen (nodes live in scenes/ui/inventory_bar.tscn).
## Build mode: the structures of the current page (keys 1-9 and 0 pick them).
## Outside build mode: a held tool if there is one (it takes slot 1), otherwise every carried item gets a slot of its own
## (no stacking), shown as its icon. Logs and fruit can be carried together. Empty slots are selectable too.

const SLOT_COUNT := 10

## Hides the whole bar in play mode while nothing is held. Off = the empty slots stay on screen.
@export var hide_when_empty := false

## resource_type -> icon shown in the slot instead of text (set in the scene). Types without an icon fall back to their name.
@export var item_icons: Dictionary = {}

@onready var _bar: HBoxContainer = $Bar
@onready var _zone_actions: HBoxContainer = %ZoneEditActions
@onready var _confirm_button: Button = %ConfirmButton
@onready var _cancel_button: Button = %CancelButton
@onready var _add_button: Button = %AddButton
@onready var _erase_button: Button = %EraseButton

var _slots: Array[InventorySlot] = []
var _zone_page := 0 # which page of 10 zones the slots show while zone tiles are being picked
var _was_zone_editing := false
var _carried_slots: Array = [] # fixed-index slots (ResourceProp or null) so removing an item leaves its slot empty instead of shifting later items forward
var _last_signature := ""
var _active_slot := 0 # outside build mode: which slot is active, filled or not (build mode uses builder.index instead)
var _mesh_thumbnails: Dictionary = {} # int (MeshLibrary item_id) -> ViewportTexture


func _ready() -> void:
	_carried_slots.resize(SLOT_COUNT)
	_carried_slots.fill(null)
	for i in SLOT_COUNT:
		var slot := _bar.get_child(i) as InventorySlot
		slot.pressed.connect(_on_slot_pressed.bind(i))
		_slots.append(slot)
	_confirm_button.pressed.connect(_on_zone_confirm_pressed)
	_cancel_button.pressed.connect(_on_zone_cancel_pressed)
	_add_button.pressed.connect(_on_zone_brush_pressed.bind(false))
	_erase_button.pressed.connect(_on_zone_brush_pressed.bind(true))


func _process(_delta: float) -> void:
	var input_blocked := Globals.is_gameplay_input_blocked()
	var builder := Globals.builder as Builder
	var player = Globals.player
	var zone_editing := builder != null and builder.zone_edit_type != ZoneMap.Type.NONE
	var building := builder != null and builder.build_mode and not builder.delete_mode and not zone_editing
	var held_tool := "" if zone_editing else _held_tool(player)
	var carried: Array[String] = _sync_carried_slots(player if (not building and not zone_editing and held_tool == "") else null)
	var has_carried := carried.any(func(t: String) -> bool: return t != "")
	_zone_actions.visible = zone_editing
	if zone_editing:
		_update_zone_page(builder)
		_add_button.set_pressed_no_signal(not builder.zone_edit_erase)
		_erase_button.set_pressed_no_signal(builder.zone_edit_erase)
	_was_zone_editing = zone_editing
	var loading := get_tree().get_nodes_in_group("loading_screen").any(func(n: Node) -> bool: return n.has_method("is_showing") and bool(n.call("is_showing")))
	visible = not loading and (zone_editing or building or held_tool != "" or has_carried or not hide_when_empty)

	# Number keys 1-9 and 0 pick a slot. In build mode the builder already handles them (structure selection).
	if not building and not input_blocked:
		for i in SLOT_COUNT:
			if Input.is_action_just_pressed("selection_%d" % i):
				_select(i)

	var signature := _signature(builder, building, held_tool, carried)
	if signature == _last_signature:
		return
	_last_signature = signature
	_rebuild(builder, building, held_tool, carried)


func _signature(builder: Builder, building: bool, held_tool: String, carried: Array[String]) -> String:
	if builder != null and builder.zone_edit_type != ZoneMap.Type.NONE:
		var labels := ""
		for t in ZoneMap.zone_types():
			labels += "%d:%s:%s;" % [t, ZoneMap.label(t), ZoneMap.color(t).to_html()]
		return "zone|%d|%d|%s" % [builder.zone_edit_type, _zone_page, labels]
	if building:
		var start := builder.hotbar_page * SLOT_COUNT
		var unlocked := ""
		for i in SLOT_COUNT:
			unlocked += "1" if (start + i < builder._hotbar_count and builder.is_unlocked(start + i)) else "0"
		return "build|%s|%d|%d|%d|%s" % [builder.world != null, builder.hotbar_page, builder.index, builder._hotbar_count, unlocked]
	if held_tool != "":
		return "tool|%d|%s" % [_active_slot, held_tool]
	return "carry|%d|%s" % [_active_slot, ",".join(carried)]


# A tool in hand (the shovel...). The player is expected to expose `held_tool` (String, "" = empty hands); until it does,
# this stays "" and the bar just shows carried items.
func _held_tool(player) -> String:
	if player == null:
		return ""
	var value = player.get("held_tool")
	return String(value) if value != null else ""


# Keeps each carried item in its assigned slot index (0..SLOT_COUNT-1) so removing an item leaves its slot empty
# instead of shifting later items forward.
func _sync_carried_slots(player) -> Array[String]:
	var active_props: Array = []
	if player != null and player.has_method("_carried_props"):
		for item in player._carried_props(Globals.online_client):
			if is_instance_valid(item):
				active_props.append(item)

	for i in SLOT_COUNT:
		var existing = _carried_slots[i]
		if existing != null and (not is_instance_valid(existing) or not active_props.has(existing)):
			_carried_slots[i] = null

	for item in active_props:
		if _carried_slots.has(item):
			continue
		var empty_idx := _carried_slots.find(null)
		if empty_idx >= 0:
			_carried_slots[empty_idx] = item

	var types: Array[String] = []
	types.resize(SLOT_COUNT)
	for i in SLOT_COUNT:
		var prop = _carried_slots[i]
		types[i] = String(prop.get_meta("resource_type", "item")) if prop != null and is_instance_valid(prop) else ""
	return types


func _rebuild(builder: Builder, building: bool, held_tool: String, carried: Array[String]) -> void:
	# Picking a zone's tiles by hand: the slots are the zones (like structures when building); Add / Erase / Confirm / Cancel
	# are the buttons above the bar
	if builder != null and builder.zone_edit_type != ZoneMap.Type.NONE:
		var types := ZoneMap.zone_types()
		var zone_start := _zone_page * SLOT_COUNT
		for i in SLOT_COUNT:
			var number := (i + 1) % 10
			if zone_start + i >= types.size():
				_slots[i].show_empty(number, false)
			else:
				var zone: int = types[zone_start + i]
				_slots[i].show_item(number, ZoneMap.label(zone), 0, zone == builder.zone_edit_type, false, null, ZoneMap.color(zone))
		return
	if building:
		var start := builder.hotbar_page * SLOT_COUNT
		for i in SLOT_COUNT:
			var s := start + i
			if s >= builder._hotbar_count:
				_slots[i].show_empty((i + 1) % 10, false)
			else:
				_slots[i].show_item((i + 1) % 10, builder.structures[s].get_display_name().capitalize(), 0, s == builder.index, not builder.is_unlocked(s), _building_icon(builder, s))
		return

	for i in SLOT_COUNT:
		var number := (i + 1) % 10
		var selected := i == _active_slot
		if held_tool != "" and i == 0:
			_slots[i].show_item(number, held_tool.capitalize(), 0, selected)
		elif held_tool == "" and carried[i] != "":
			var rtype: String = carried[i]
			_slots[i].show_item(number, "Log" if rtype == "wood" else rtype.capitalize(), 0, selected, false, item_icons.get(rtype) as Texture2D)
		else:
			_slots[i].show_empty(number, selected)


func _building_icon(builder: Builder, structure_index: int) -> Texture2D:
	var lib: MeshLibrary = builder.world.mesh_library if builder.world != null else null
	var item_id: int = builder._item_ids[structure_index] if structure_index < builder._item_ids.size() else GridMap.INVALID_CELL_ITEM
	if lib != null and item_id != GridMap.INVALID_CELL_ITEM:
		if _mesh_thumbnails.has(item_id):
			return _mesh_thumbnails[item_id]
		var mesh := lib.get_item_mesh(item_id)
		if mesh != null:
			var vp := BuildMenu.make_mesh_viewport(mesh, 256, 0.5)
			add_child(vp)
			var tex := vp.get_texture()
			_mesh_thumbnails[item_id] = tex
			return tex
	return builder.structures[structure_index].icon


# Clicking a slot does the same as its number key
func _on_slot_pressed(slot_index: int) -> void:
	_select(slot_index)


func _select(slot_index: int) -> void:
	var builder := Globals.builder as Builder
	if builder != null and builder.zone_edit_type != ZoneMap.Type.NONE:
		var types := ZoneMap.zone_types()
		var zone_index := _zone_page * SLOT_COUNT + slot_index
		if zone_index < types.size() and types[zone_index] != builder.zone_edit_type:
			builder.switch_zone_edit(types[zone_index])
			Audio.play("sounds/toggle.ogg", -30)
		return
	if builder != null and builder.build_mode and not builder.delete_mode:
		builder.select_structure(builder.hotbar_page * SLOT_COUNT + slot_index)
	elif slot_index != _active_slot:
		_active_slot = slot_index
		Audio.play("sounds/toggle.ogg", -30)


# Zone slots are paged like the structure hotbar: the zone being edited decides the page when picking starts, then the
# page keys flip through more than 10 zones
func _update_zone_page(builder: Builder) -> void:
	var types := ZoneMap.zone_types()
	var page_count := maxi(ceili(float(types.size()) / SLOT_COUNT), 1)
	if not _was_zone_editing:
		@warning_ignore("integer_division")
		_zone_page = maxi(types.find(builder.zone_edit_type), 0) / SLOT_COUNT
	if Input.is_action_just_pressed("hotbar_page_next"):
		_zone_page = wrapi(_zone_page + 1, 0, page_count)
		Audio.play("sounds/toggle.ogg", -30)
	if Input.is_action_just_pressed("hotbar_page_prev"):
		_zone_page = wrapi(_zone_page - 1, 0, page_count)
		Audio.play("sounds/toggle.ogg", -30)
	_zone_page = clampi(_zone_page, 0, page_count - 1)


func _on_zone_brush_pressed(erase: bool) -> void:
	var builder := Globals.builder as Builder
	if builder != null and builder.zone_edit_type != ZoneMap.Type.NONE:
		builder.zone_edit_erase = erase
		Audio.play("sounds/toggle.ogg", -30)


func _on_zone_confirm_pressed() -> void:
	var builder := Globals.builder as Builder
	if builder != null and builder.zone_edit_type != ZoneMap.Type.NONE:
		builder.end_zone_edit()
		Audio.play("sounds/toggle.ogg", -30)


func _on_zone_cancel_pressed() -> void:
	var builder := Globals.builder as Builder
	if builder != null and builder.zone_edit_type != ZoneMap.Type.NONE:
		builder.cancel_zone_edit()
		Audio.play("sounds/toggle.ogg", -30)
